-- Migration: loyalty points/tier rework.
--
-- OLD rule: 10 points per transaction + 1 point per ₱100 spent. Tiers at
-- Silver 500 / Gold 1,500 / Platinum 3,000 points.
-- NEW rule: 10 points for every ₱100 spent (floor(amount/100) * 10 — no
-- flat per-transaction bonus). Tiers at Silver 1,500 (₱15,000 spent) /
-- Gold 4,000 (₱40,000 spent) / Platinum 8,000 (₱80,000 spent). Reward
-- claim costs are UNCHANGED (Silver 500 / Gold 1,500 / Platinum 3,000) —
-- they used to equal the old tier minimums by coincidence; they no longer
-- do, so every place that read a tier's claim cost off its threshold has
-- been fixed on the frontend side (src/utils/loyalty.js's new REWARD_COSTS)
-- to stop doing that.
--
-- Existing customers' points are NOT touched — only the rate going
-- forward changes. Every customer's TIER, though, is derived from their
-- points on every read (it is never stored), so it moves automatically
-- the instant these thresholds change; some customers will rank down.
-- See the verification query at the bottom of this file to count how many.
--
-- Run this once in Supabase Dashboard -> SQL Editor -> New query -> Run.

-- ── 1. get_customer_tier / get_tier_rank — the ONE place tier thresholds
--    live server-side (mirrors TIERS in src/utils/loyalty.js exactly).
--    Every function below that used to inline its own >=500/>=1500/>=3000
--    CASE now calls this instead.
create or replace function get_customer_tier(p_points int)
returns text
language sql
immutable
set search_path = public
as $$
  select case
    when p_points >= 8000 then 'platinum'
    when p_points >= 4000 then 'gold'
    when p_points >= 1500 then 'silver'
    else 'bronze'
  end;
$$;

create or replace function get_tier_rank(p_tier text)
returns int
language sql
immutable
set search_path = public
as $$
  select case p_tier
    when 'platinum' then 3
    when 'gold'      then 2
    when 'silver'    then 1
    else 0
  end;
$$;

grant execute on function get_customer_tier(int) to authenticated;
grant execute on function get_tier_rank(text) to authenticated;

-- ── 2. transactions.points_earned — stamps each sale with exactly how
--    many points it earned under the rule that applied AT THE TIME of
--    that sale (src/store/index.js's addTransaction sets this using the
--    same calcPointsEarned() it hands to addPoints). void_transaction and
--    get_transaction_details below now READ this column instead of
--    recomputing from total — so a void always reverses exactly what the
--    sale earned, even if the earning rate changes again later.
--
--    Backfilled for existing rows using the OLD formula (10 + floor(total
--    /100)) — that is what those sales actually earned. New rows get the
--    new formula from the moment this migration + the matching frontend
--    deploy both land.
alter table transactions add column if not exists points_earned integer not null default 0;

update transactions
set points_earned = 10 + floor(total / 100)::int
where customer_id is not null and points_earned = 0;

-- ── 3. void_transaction — reverse the STORED points_earned, not a
--    recomputed value. Same function otherwise (add_void_transaction.sql).
create or replace function void_transaction(p_txn_id int, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_caller_id uuid;
  v_caller_name text;
  v_caller_role text;
  v_tx transactions%rowtype;
  v_settlement record;
  v_points_to_remove int;
  v_label text;
begin
  select id, name, role into v_caller_id, v_caller_name, v_caller_role from profiles where id = auth.uid();
  if v_caller_id is null then
    raise exception 'Not authenticated';
  end if;

  if p_reason is null or trim(p_reason) = '' then
    raise exception 'Reason is required.';
  end if;

  select * into v_tx from transactions where transaction_id = p_txn_id for update;
  if not found then
    raise exception 'Transaction not found';
  end if;

  if v_tx.status = 'Voided' then
    raise exception 'This sale is already voided.';
  end if;

  select * into v_settlement from get_transaction_settlement(p_txn_id);
  if v_settlement.status <> 'available' then
    raise exception 'This sale has a return/refund. Void is not allowed.';
  end if;

  if v_caller_role = 'admin' then
    if (v_tx.created_at at time zone 'Asia/Manila')::date <> (now() at time zone 'Asia/Manila')::date then
      raise exception 'Only today''s sales can be voided. Use Return/Refund instead.';
    end if;
  else
    if not (
      (v_tx.cashier_id is not null and v_tx.cashier_id = v_caller_id)
      or (v_tx.cashier_id is null and v_tx.cashier_name = v_caller_name)
    ) then
      raise exception 'You can only void your own sales.';
    end if;
    if now() - v_tx.created_at > interval '15 minutes' then
      raise exception 'Void time limit passed (15 minutes). Please ask the admin.';
    end if;
  end if;

  -- a. Mark voided.
  update transactions set status = 'Voided', voided_at = now(), voided_by = v_caller_id, void_reason = p_reason
    where transaction_id = p_txn_id;

  -- b. Return stock + undo the `sold` counter (exact inverse of
  -- deduct_stock, which this same checkout flow calls at sale time).
  update products pr set stock = pr.stock + ti.qty, sold = greatest(0, pr.sold - ti.qty)
    from transaction_items ti
    where ti.transaction_id = p_txn_id and pr.product_id = ti.product_id;

  -- c. Any serial sold on this transaction goes back to 'In Stock' (the
  -- exact inverse of mark_serials_sold's 'In Stock' -> 'Sold' transition —
  -- product_serials.status only allows 'In Stock'/'Sold'/'Defective').
  update product_serials set status = 'In Stock'
    where transaction_id = p_txn_id and status = 'Sold';

  -- d. Reverse the exact points this sale earned (stored at sale time —
  -- never recomputed), never below 0. Tier is never stored, so it updates
  -- automatically from the new points value.
  if v_tx.customer_id is not null then
    v_points_to_remove := coalesce(v_tx.points_earned, 0);
    update customers set
      points = greatest(0, points - v_points_to_remove),
      purchases = greatest(0, purchases - 1),
      total_spent = greatest(0, total_spent - v_tx.total)
    where customer_id = v_tx.customer_id;
  end if;

  -- e. Activity log — `details.reason` renders as "Reason: <reason>" via
  -- ActivityLog.jsx's existing generic detailsText case, no UI change
  -- needed there for the reason line itself.
  v_label := '#' || lpad(p_txn_id::text, 4, '0');
  insert into activity_log(actor_id, actor_name, action, entity_type, entity_label, details)
  values (
    v_caller_id, coalesce(v_caller_name, 'Unknown'), 'voided', 'sale', v_label,
    jsonb_build_object('total', v_tx.total, 'role', v_caller_role, 'reason', p_reason)
  );
end;
$$;

grant execute on function void_transaction(int, text) to authenticated;

-- ── 4. get_transaction_details — pointsEarned reads the stored column;
--    pointsReversed uses the new flat rate (no more "+10 on crossing into
--    fully settled" — that bonus doesn't exist under the new formula).
--    Same function otherwise (add_void_transaction.sql).
create or replace function get_transaction_details(p_transaction_id int)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_caller_id uuid;
  v_caller_name text;
  v_caller_role text;
  v_tx record;
  v_customer jsonb;
  v_items jsonb;
  v_settlement record;
  v_requests jsonb;
  v_request_labels text[];
  v_activity jsonb;
  v_points_earned int;
  v_points_reversed int;
  v_sale_label text;
  v_voided_by_name text;
  v_is_today_manila boolean;
begin
  select id, name, role into v_caller_id, v_caller_name, v_caller_role from profiles where id = auth.uid();
  if v_caller_id is null then
    raise exception 'Not authenticated';
  end if;

  select * into v_tx from transactions where transaction_id = p_transaction_id;
  if not found then
    raise exception 'Transaction not found';
  end if;

  if v_caller_role is distinct from 'admin' then
    if not (
      (v_tx.cashier_id is not null and v_tx.cashier_id = v_caller_id)
      or (v_tx.cashier_id is null and v_tx.cashier_name = v_caller_name)
    ) then
      raise exception 'Not authorized to view this transaction';
    end if;
  end if;

  v_sale_label := '#' || lpad(p_transaction_id::text, 4, '0');
  v_is_today_manila := (v_tx.created_at at time zone 'Asia/Manila')::date = (now() at time zone 'Asia/Manila')::date;

  if v_tx.voided_by is not null then
    select name into v_voided_by_name from profiles where id = v_tx.voided_by;
  end if;

  if v_tx.customer_id is not null then
    select jsonb_build_object('id', customer_id, 'name', name, 'email', email, 'phone', phone, 'points', points)
      into v_customer from customers where customer_id = v_tx.customer_id;
  end if;

  select * into v_settlement from get_transaction_settlement(p_transaction_id);

  with serial_claims as (
    select distinct on (s)
      s as serial, r.return_id, r.status as rstatus
    from returns r, jsonb_array_elements(r.items) ri, jsonb_array_elements_text(coalesce(ri->'serials', '[]'::jsonb)) s
    where r.transaction_id = p_transaction_id and r.status in ('Approved', 'Pending')
    order by s, (r.status = 'Approved') desc, r.created_at desc
  ),
  item_claims as (
    select (ri->>'item_id')::int as item_id,
           sum((ri->>'qty')::int) filter (where r.status = 'Approved') as returned_qty,
           sum((ri->>'qty')::int) filter (where r.status = 'Pending')  as pending_qty,
           max(r.return_id) filter (where r.status = 'Pending')  as pending_request_id,
           max(r.return_id) filter (where r.status = 'Approved') as approved_request_id
    from returns r, jsonb_array_elements(r.items) ri
    where r.transaction_id = p_transaction_id and r.status in ('Approved', 'Pending')
      and jsonb_array_length(coalesce(ri->'serials', '[]'::jsonb)) = 0
    group by (ri->>'item_id')::int
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'itemId', ti.item_id, 'productId', ti.product_id, 'name', ti.name, 'price', ti.price, 'qty', ti.qty,
    'category', p.category, 'image', p.image, 'icon', p.icon, 'hasSerial', coalesce(p.has_serial, false),
    'serials', coalesce((
      select jsonb_agg(jsonb_build_object(
        'serialNumber', ps.serial_number,
        'status', case when sc.rstatus = 'Approved' then 'Returned' when sc.rstatus = 'Pending' then 'Pending return' else 'Sold' end,
        'requestId', sc.return_id
      ) order by ps.serial_number)
      from product_serials ps
      left join serial_claims sc on sc.serial = ps.serial_number
      where ps.transaction_item_id = ti.item_id
    ), '[]'::jsonb),
    'returnedQty', coalesce(ic.returned_qty, 0), 'pendingQty', coalesce(ic.pending_qty, 0),
    'pendingRequestId', ic.pending_request_id, 'approvedRequestId', ic.approved_request_id
  )), '[]'::jsonb)
  into v_items
  from transaction_items ti
  left join products p on p.product_id = ti.product_id
  left join item_claims ic on ic.item_id = ti.item_id
  where ti.transaction_id = p_transaction_id;

  select coalesce(jsonb_agg(req_json order by req_created_at desc), '[]'::jsonb) into v_requests
  from (
    select jsonb_build_object('kind', 'return', 'id', return_id, 'amount', total, 'status', status, 'rejectionReason', rejection_reason, 'createdAt', created_at) as req_json, created_at as req_created_at
    from returns where transaction_id = p_transaction_id
    union all
    select jsonb_build_object('kind', 'refund', 'id', refund_id, 'amount', total, 'status', status, 'rejectionReason', rejection_reason, 'createdAt', created_at), created_at
    from refunds where transaction_id = p_transaction_id
  ) u;

  select array_agg(distinct lbl) into v_request_labels
  from (
    select '#' || lpad(return_id::text, 4, '0') as lbl from returns where transaction_id = p_transaction_id
    union all
    select '#' || lpad(refund_id::text, 4, '0') from refunds where transaction_id = p_transaction_id
  ) u;

  select coalesce(jsonb_agg(jsonb_build_object(
    'action', action, 'entityType', entity_type, 'entityLabel', entity_label,
    'actorName', actor_name, 'details', details, 'createdAt', created_at
  ) order by created_at asc), '[]'::jsonb)
  into v_activity
  from activity_log
  where (entity_type = 'sale' and entity_label = v_sale_label)
     or (entity_type in ('return', 'refund', 'email') and entity_label = any (coalesce(v_request_labels, array[]::text[])));

  v_points_earned := coalesce(v_tx.points_earned, 0);
  v_points_reversed := (case when v_tx.customer_id is not null then
      floor((coalesce(v_settlement.approved_returned, 0) + coalesce(v_settlement.approved_refunded, 0)) / 100) * 10
    else 0 end)::int;

  return jsonb_build_object(
    'id', v_tx.transaction_id, 'createdAt', v_tx.created_at, 'status', v_tx.status,
    'voidedAt', v_tx.voided_at, 'voidedByName', v_voided_by_name, 'voidReason', v_tx.void_reason,
    'isSameDayManila', v_is_today_manila,
    'customerId', v_tx.customer_id, 'customerName', v_tx.customer_name,
    'cashierName', v_tx.cashier_name, 'cashierId', v_tx.cashier_id,
    'payment', v_tx.payment, 'subtotal', v_tx.subtotal, 'vat', v_tx.vat, 'total', v_tx.total,
    'cashGiven', v_tx.cash_given, 'gcashReference', v_tx.gcash_reference,
    'customer', v_customer, 'items', v_items,
    'settlement', jsonb_build_object(
      'status', v_settlement.status,
      'approvedReturned', v_settlement.approved_returned, 'pendingReturned', v_settlement.pending_returned,
      'approvedRefunded', v_settlement.approved_refunded, 'pendingRefunded', v_settlement.pending_refunded,
      'remainingRefundable', v_settlement.remaining_refundable
    ),
    'requests', v_requests, 'activity', v_activity,
    'pointsEarned', v_points_earned, 'pointsReversed', v_points_reversed,
    'callerRole', v_caller_role
  );
end;
$$;

grant execute on function get_transaction_details(int) to authenticated;

-- ── 5. approve_return — the money-back points reversal uses the new flat
--    rate (no "+10 on crossing into fully settled"). v_full_before/
--    v_full_after are still computed and still gate the `purchases`
--    counter, which is unrelated to the points formula.
--    Same function otherwise (add_return_money_overlap_and_replacement.sql).
create or replace function approve_return(p_return_id int, p_conditions jsonb default '{}'::jsonb, p_replacements jsonb default '{}'::jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ret    returns%rowtype;
  it       jsonb;
  s        text;
  v_name   text;
  v_resell int;
  v_repl_serial text;
  v_repl_row    product_serials%rowtype;
  v_orig_row    product_serials%rowtype;
  v_customer_id int;
  v_tx_total    numeric;
  v_settled_before numeric;
  v_full_before boolean;
  v_full_after  boolean;
  v_points_deducted int;
begin
  if not exists (select 1 from profiles where id = auth.uid() and role = 'admin' and active) then
    raise exception 'Only admins can approve returns';
  end if;

  select * into v_ret from returns where return_id = p_return_id for update;
  if not found then
    raise exception 'Return not found';
  end if;
  if v_ret.status <> 'Pending' then
    raise exception 'Return is already %', v_ret.status;
  end if;

  select name into v_name from profiles where id = auth.uid();

  for it in select * from jsonb_array_elements(v_ret.items) loop
    if jsonb_array_length(coalesce(it->'serials','[]'::jsonb)) > 0 then
      v_resell := 0;
      for s in select jsonb_array_elements_text(it->'serials') loop
        select * into v_orig_row from product_serials where serial_number = s for update;

        if coalesce(p_conditions->>s, 'Resellable') = 'Defective' then
          update product_serials set status = 'Defective' where serial_number = s;
        else
          update product_serials
            set status = 'In Stock', transaction_id = null, transaction_item_id = null, sold_at = null
            where serial_number = s;
          v_resell := v_resell + 1;
        end if;

        if v_ret.method = 'Replacement' then
          v_repl_serial := trim(coalesce(p_replacements->>s, ''));
          if v_repl_serial = '' then
            raise exception 'A replacement serial is required for returned serial %', s;
          end if;
          select * into v_repl_row from product_serials where serial_number = v_repl_serial for update;
          if not found then
            raise exception 'Replacement serial % not found', v_repl_serial;
          end if;
          if v_repl_row.product_id <> v_orig_row.product_id then
            raise exception 'Replacement serial % is not the same product as the returned unit', v_repl_serial;
          end if;
          if v_repl_row.status <> 'In Stock' then
            raise exception 'Replacement serial % is not in stock (status: %)', v_repl_serial, v_repl_row.status;
          end if;
          update product_serials
            set status = 'Sold', transaction_id = v_ret.transaction_id,
                transaction_item_id = v_orig_row.transaction_item_id, sold_at = now()
            where serial_number = v_repl_serial;
          update products set stock = greatest(stock - 1, 0) where product_id = v_repl_row.product_id;
        end if;
      end loop;
    else
      v_resell := case when coalesce(p_conditions->>('item:' || (it->>'item_id')), 'Resellable') = 'Defective'
                       then 0 else (it->>'qty')::int end;
      if v_ret.method = 'Replacement' then
        update products set stock = greatest(stock - (it->>'qty')::int, 0) where product_id = (it->>'product_id')::int;
      end if;
    end if;
    if v_resell > 0 then
      update products set stock = stock + v_resell where product_id = (it->>'product_id')::int;
    end if;
  end loop;

  -- Loyalty points/total_spent reversal — money-back methods only
  -- (Replacement never took money back, so the customer's spend/points
  -- stand as they are). v_full_before/v_full_after still decide the
  -- purchases-counter decrement (a completed-purchase count, unrelated to
  -- the points formula); the flat rate below is applied to the returned
  -- amount regardless of whether this return fully settles the sale.
  if v_ret.method in ('Cash refund', 'GCash refund') then
    select customer_id, total into v_customer_id, v_tx_total from transactions where transaction_id = v_ret.transaction_id;
    if v_customer_id is not null then
      select coalesce(sum(total), 0) into v_settled_before
        from refunds where transaction_id = v_ret.transaction_id and status = 'Approved';
      select v_settled_before + coalesce(sum(total), 0) into v_settled_before
        from returns where transaction_id = v_ret.transaction_id and status = 'Approved'
          and method in ('Cash refund', 'GCash refund') and return_id <> p_return_id;

      v_full_before := v_settled_before >= v_tx_total;
      v_full_after  := (v_settled_before + v_ret.total) >= v_tx_total;
      v_points_deducted := floor(v_ret.total / 100)::int * 10;

      update customers set
        points = greatest(0, points - v_points_deducted),
        purchases = case when not v_full_before and v_full_after then greatest(0, purchases - 1) else purchases end,
        total_spent = greatest(0, total_spent - v_ret.total)
      where customer_id = v_customer_id;
    end if;
  end if;

  update returns set status = 'Approved', processed_at = now(), processed_by = v_name
    where return_id = p_return_id;
end;
$$;

grant execute on function approve_return(int, jsonb, jsonb) to authenticated;

-- ── 6. claim_tier_reward — the customer's rank now comes from
--    get_customer_tier/get_tier_rank (new thresholds) instead of an inline
--    >=500/>=1500/>=3000 CASE. v_cost (the reward's point COST) is
--    UNCHANGED — Silver 500 / Gold 1,500 / Platinum 3,000 — it no longer
--    has anything to do with the tier thresholds above.
--    Same function otherwise (add_tier_reward_points_cost.sql).
create or replace function claim_tier_reward(
  p_customer_id int, p_product_id int, p_serial_id int default null
)
returns table (
  id uuid, redemption_no text, customer_id int, product_id int, serial_id int,
  tier text, points_used int, redeemed_by_name text, created_at timestamptz,
  out_stock int, out_zeroed boolean, out_low boolean, out_level int, out_customer_points int
)
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_product        products%rowtype;
  v_customer       customers%rowtype;
  v_serial         product_serials%rowtype;
  v_tier           text;
  v_tier_rank      int;
  v_customer_rank  int;
  v_cost           int;
  v_new_points     int;
  v_next_stock     int;
  v_level          int;
  v_redemption_no  text;
  v_id             uuid;
  v_actor_name     text;
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;
  select name into v_actor_name from profiles where id = auth.uid();
  if not exists (select 1 from profiles where profiles.id = auth.uid() and profiles.role in ('admin','cashier')) then
    raise exception 'Not authorized';
  end if;

  select * into v_product from products where product_id = p_product_id for update;
  if not found then
    raise exception 'Product not found';
  end if;
  if v_product.is_service then
    raise exception 'Services cannot be redeemed';
  end if;
  if v_product.reward_tier is null then
    raise exception 'This item is not a tier reward';
  end if;
  if v_product.stock < 1 then
    raise exception 'Out of stock';
  end if;

  v_tier := v_product.reward_tier;
  v_tier_rank := get_tier_rank(v_tier);
  v_cost := case v_tier when 'silver' then 500 when 'gold' then 1500 when 'platinum' then 3000 else 0 end;

  if v_product.has_serial then
    if p_serial_id is null then
      raise exception 'Please select a serial number';
    end if;
    select * into v_serial from product_serials where serial_id = p_serial_id for update;
    if not found then
      raise exception 'Serial not found';
    end if;
    if v_serial.product_id <> p_product_id then
      raise exception 'Serial belongs to a different product';
    end if;
    if v_serial.status <> 'In Stock' then
      raise exception 'Serial is not in stock (status: %)', v_serial.status;
    end if;
  end if;

  select * into v_customer from customers where customer_id = p_customer_id for update;
  if not found then
    raise exception 'Customer not found';
  end if;

  v_customer_rank := get_tier_rank(get_customer_tier(v_customer.points));

  if v_customer_rank < v_tier_rank then
    raise exception 'Reach % to unlock this reward', initcap(v_tier);
  end if;
  -- Mathematically implied by the rank check above (rank thresholds and
  -- tier cost are the same numbers), but kept explicit per spec and as a
  -- defense-in-depth belt-and-suspenders check.
  if v_customer.points < v_cost then
    raise exception 'Not enough points';
  end if;

  -- Deduct the tier's cost — never below 0 (GREATEST is defensive on top
  -- of the check just above, same style as revertPurchase elsewhere).
  v_new_points := greatest(v_customer.points - v_cost, 0);
  update customers set points = v_new_points where customer_id = p_customer_id;

  -- Stock only — sold/last_sold_at are never touched (a claim is not a
  -- sale), same reasoning as before this migration.
  v_next_stock := v_product.stock - 1;
  update products set stock = v_next_stock where product_id = p_product_id;

  if v_product.has_serial then
    update product_serials set status = 'Redeemed' where serial_id = p_serial_id;
  end if;

  v_redemption_no := 'RDM-' || lpad(nextval('reward_redemptions_no_seq')::text, 4, '0');

  insert into reward_redemptions (redemption_no, customer_id, product_id, serial_id, quantity, points_used, tier, redeemed_by, redeemed_by_name)
  values (v_redemption_no, p_customer_id, p_product_id, p_serial_id, 1, v_cost, v_tier, auth.uid(), v_actor_name)
  returning reward_redemptions.id into v_id;

  insert into activity_log (actor_id, actor_name, action, entity_type, entity_label, details)
  values (auth.uid(), v_actor_name, 'claimed', 'reward', v_product.name,
          jsonb_build_object('customerName', v_customer.name, 'tier', v_tier, 'pointsUsed', v_cost, 'redemptionNo', v_redemption_no));

  v_level := effective_low_stock_level(v_product.low_stock_level, v_product.category);

  return query
    select r.id, r.redemption_no, r.customer_id, r.product_id, r.serial_id, r.tier, r.points_used, r.redeemed_by_name, r.created_at,
           v_next_stock,
           (v_product.stock > 0 and v_next_stock = 0),
           (v_product.stock > v_next_stock and v_next_stock > 0 and v_next_stock <= v_level),
           v_level,
           v_new_points
    from reward_redemptions r where r.id = v_id;
end;
$$;

grant execute on function claim_tier_reward(int, int, int) to authenticated;

-- ── 7. customer_loyalty view — same reporting view as schema.sql, now
--    reading the tier off get_customer_tier() instead of its own inline
--    CASE with the old thresholds.
create or replace view customer_loyalty
with (security_invoker = true) as
select c.customer_id, c.name, c.points, c.purchases, c.total_spent,
       initcap(get_customer_tier(c.points)) as loyalty_tier
from customers c
order by c.points desc;

-- ── Verification — run this SEPARATELY (it's a read-only report, not part
--    of the migration) to see how many customers' tier moved as a result
--    of the new thresholds. No customer's points are changed by this
--    migration — only which tier those unchanged points land in.
--
-- select
--   count(*) filter (
--     where (case when c.points>=3000 then 'platinum' when c.points>=1500 then 'gold' when c.points>=500 then 'silver' else 'bronze' end)
--        <> get_customer_tier(c.points)
--   ) as customers_changed_tier,
--   count(*) as total_customers
-- from customers c;
