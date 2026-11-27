# Feature Guide — How It Works

Plain-language, step-by-step explanations of how each feature currently behaves in the system. This is a description of current behavior only — no bug fixes are discussed here.

---

## 1. Admin Email for Return/Refund Requests

**Page/Screen:** Returns & Refunds pages (the request form) → email lands in the Admin's inbox.
**Role:** Triggered by Cashier actions; received by Admin. (The system checks this on the server — if an Admin submits a request, no email is sent, since Admins don't need to notify themselves.)

Step by step:
1. A Cashier fills out and submits a new Return or Refund request.
2. The moment the request row is actually created in the database (not when it's a duplicate/resubmit of an existing request), the system calls an email function (`send-request-alert`).
3. That function emails every active Admin account, telling them a new request is waiting.
4. If an Admin had submitted the request instead of a Cashier, the function checks this server-side and simply skips sending — nothing happens.

---

## 2. Flexible Low-Stock Alert Level

**Page/Screen:** Products page → Add/Edit Product modal (per-product) and Manage Categories modal (per-category). Admin-only page.
**Role:** Admin only (sets the levels); the resulting alerts/badges are then seen by both roles elsewhere in the app.

Step by step:
1. Every product can optionally have its own "Low stock alert at" number set directly on it (in Add/Edit Product).
2. Every category can also optionally have its own default alert level (in Manage Categories).
3. If a product doesn't have its own number, it inherits its category's number.
4. If neither the product nor its category has a number set, the system falls back to a default of 3.
5. This single rule (product override → category override → default of 3) is used everywhere stock-level alerts appear: the POS low-stock badge, the Dashboard, Reports, product filters, and the low-stock email — so they can never disagree with each other.

---

## 3. POS Low-Stock Badge

**Page/Screen:** POS page → product grid cards.
**Role:** Both Admin and Cashier (POS has no role restriction).

Step by step:
1. For every non-service product shown on the POS screen, the system works out that product's effective low-stock level (see #2's rule).
2. If the product's stock is greater than 0 but at or below that level, a small yellow "LOW" badge appears in the corner of its card, and the card gets a subtle yellow border.
3. If the product's stock is exactly 0, the card is dimmed and overlaid with an "OUT OF STOCK" label, and it can no longer be clicked to add to cart.
4. Services (products with no stock tracking) never show either badge — they're always available.

---

## 4. Activity Log

**Page/Screen:** Activity Log page (its own sidebar link).
**Role:** The page link is visible to both Admin and Cashier — but only Admin can actually see any entries. A Cashier who opens the page sees an empty list, because the database only allows Admin accounts to read activity log rows.

Step by step:
1. Many actions in the system automatically write a row into the activity log: staff changes, product edits, restocks, category changes, return/refund submissions and decisions, reward claims, voids, and more.
2. Logging in and logging out are logged too, but only for a genuine sign-in/sign-out — restoring an already-open session on app reload does not create a "logged in" entry.
3. "Logged out" is recorded right before the sign-out actually happens.
4. The Activity Log page lists these rows with a search box (filters by staff name, entity, or action) and pagination — but again, this list is only ever populated for an Admin viewer.

---

## 5. Slow-Moving Products

**Page/Screen:** Dashboard (widget) and Reports page (Sales/Products section). Dashboard is open to both roles; Reports is Admin-only.
**Role:** Dashboard widget — both; Reports version — Admin only.

Step by step:
1. Both the Dashboard and Reports use the exact same calculation, so they always agree.
2. A product qualifies as "slow-moving" in one of two ways:
   - It has never sold a single unit, and it's been in the catalog for at least 7 days ("no sales ever"), or
   - It has sold something in the last 30 days, but slowly enough that its current stock would last more than 60 days at that pace ("sells slowly").
3. Voided sales are never counted toward a product's sales pace.
4. The widget/list shows each qualifying product with a short reason ("No sales in X days since added" or "Stock will last ~X days"), sorted with never-sold products first.

---

## 6. Least Selling Products

**Page/Screen:** Reports page (ranking list). Admin-only.
**Role:** Admin only.

Step by step:
1. For the selected date range, the system counts how many units of each product sold and divides by the number of days in that range, giving a "sales rate per day."
2. Products are ranked from lowest rate to highest.
3. A product only qualifies for this ranking once it's been in the catalog for at least 3 days (brand-new products aren't penalized for having no sales yet).
4. If two products tie on rate, the one with more stock value tied up is ranked first.

---

## 7. Manage Categories

**Page/Screen:** Products page → Manage Categories modal. Admin-only page.
**Role:** Admin only.

Step by step:
1. Admin can add a new category with a name, icon, color, and an optional low-stock alert level.
2. Admin can edit an existing category's color, icon, or alert level at any time.
3. Admin can delete a category — but only if no products are currently assigned to it; if any products use that category, the delete is blocked.
4. Each category chip shows its alert level ("Alert at 5") or "Default: 3" if none was set.

---

## 8. GCash Payment

**Page/Screen:** Cart panel on the POS page (payment); GCash Settings modal (setup, opened from the profile/avatar menu in the top corner).
**Role:** Taking a GCash payment at checkout — both roles. Setting up the GCash QR code and account name — Admin only.

Step by step:
1. Admin uploads the business's GCash QR code image (PNG/JPG, max 2MB) and types the GCash account name once, in GCash Settings.
2. At checkout, when GCash is chosen as the payment method, the Cart shows that QR code and account name so the customer can scan and pay.
3. The cashier types in the customer's 13-digit GCash reference number; the field is only accepted once it matches that exact format.
4. The system blocks using a GCash reference number that was already used on a different transaction, to prevent duplicate entries.
5. If no QR code has been uploaded yet, the Cart shows a message asking the cashier to tell the Administrator to add one.
6. Once the sale completes, the GCash reference number is stored with the transaction and shows up later on the receipt, in the confirmation email, in Transaction Details, and in the Reports table.

---

## 9. Tier Rewards

**Page/Screen:** Customers page → "Claim Reward" button (gift icon) on each customer row; Reports page has a "Tier Rewards Claimed" table (Admin only).
**Role:** Claiming a reward — both roles. Viewing the full claimed-rewards history — Admin only (Reports).

Step by step:
1. Customers earn points from purchases and sit in a tier — Silver, Gold, or Platinum — based on their point total.
2. Claiming a reward costs a fixed number of points depending on tier: 500 for Silver, 1,500 for Gold, 3,000 for Platinum.
3. The staff member picks the tier to claim from, then the item (and its serial number, if it has one), then confirms.
4. Claiming deducts the points and gives the item at no charge — the printed slip explicitly says "No cash value. No price. No VAT. Not a sale."
5. Because claiming spends points, a customer's tier can actually drop afterward — the confirm screen warns the staff member if that will happen before they finish the claim.
6. Every claim is listed for Admin review in the Reports page's "Tier Rewards Claimed" table (date, redemption number, customer, item, serial, tier, points used, staff who processed it).

---

## 10. Reward Email

**Page/Screen:** Triggered automatically from the Claim Reward flow on the Customers page.
**Role:** Fires regardless of whether Admin or Cashier processed the claim.

Step by step:
1. Right after a reward claim succeeds, the system checks if the customer has an email address on file.
2. If they do, it emails them a confirmation with the details: item claimed, quantity, serial number (if any), redemption number, date, points used, points remaining, and their current tier.
3. If they don't have an email on file, no email is sent — this is logged as "skipped," not as a failure.

---

## 11. Tier Upgrade Email

**Page/Screen:** Triggered automatically after any completed sale (POS checkout).
**Role:** Fires regardless of whether Admin or Cashier made the sale.

Step by step:
1. After a sale to a registered customer, the system adds loyalty points and recalculates their tier.
2. If the new tier is higher than the tier they were in before this purchase, the system automatically sends them a "You've been upgraded" email naming their new tier.
3. If the tier doesn't change (or drops), no email is sent.

---

## 12. Customer Selection at Checkout

**Page/Screen:** Cart panel on the POS page, customer dropdown above the checkout button.
**Role:** Both Admin and Cashier.

Step by step:
1. Before checkout can proceed, the cashier must pick either "Walk-in Customer" or a specific registered customer from the dropdown — the "Proceed to checkout" button stays disabled until one of these is picked.
2. If checkout is attempted before a choice is made, the dropdown shakes/highlights and gets focus so the cashier notices.
3. Opening the dropdown shows a search box that filters the customer list live by name, email, or phone number as the cashier types.
4. A "+ Add new customer" option at the bottom lets the cashier register a brand-new customer on the spot without leaving the Cart.
5. If "Walk-in Customer" is chosen, the sale is NOT linked to any customer record — no loyalty points are earned and no tier-upgrade email is sent for that sale, because the points-awarding step only runs when an actual registered customer was selected.

---

## 13. Return/Refund Decision Email to Customer

**Page/Screen:** Returns & Refunds page, when Admin approves or rejects a request.
**Role:** Triggered by Admin's decision; received by the customer.

Step by step:
1. When an Admin approves or rejects a pending Return or Refund request, the system checks if the customer has an email address on file.
2. If they do, an email is sent telling them the decision (approved/rejected) and relevant details.
3. If they don't have an email on file, no email is sent — logged as "skipped."
4. This decision and its email outcome are also recorded in the Activity Log.

---

## 14. Transaction Details Window

**Page/Screen:** Opens from clicking any transaction row — available on the Admin Dashboard, Cashier Dashboard, Reports, a customer's Purchases list, and (indirectly) Return/Refund lookup.
**Role:** Both — but what each role can open differs (see below).

Step by step:
1. Clicking a transaction anywhere in the app opens the same shared Transaction Details window.
2. It shows: the transaction header and status, the customer and staff involved, the items purchased (with serial numbers and any return/refund status per item), the full payment breakdown, any loyalty points earned, and a breakdown of any returns/refunds tied to it with amounts.
3. It also shows an activity timeline for that transaction, and action buttons: Reprint Receipt (adds a "REPRINT" watermark), Email Receipt, and Start Return/Refund.
4. Access is restricted on the server: an Admin can open the details of any transaction; a Cashier can only open transactions that were their own sale.
5. If "Email Receipt" or "Start Return/Refund" don't apply (e.g., the sale was voided), those actions are hidden rather than shown disabled.

---

## 15. Void Transaction

**Page/Screen:** Red "Void" button available wherever a transaction can be opened/acted on (Dashboard, Transaction Details, etc.).
**Role:** Admin can void any sale made today. Cashier can only void their own sale, and only within 15 minutes of making it (a countdown is shown).

Step by step:
1. Staff clicks Void on a transaction and picks a reason from a dropdown in the confirmation modal.
2. The system double-checks eligibility on the server before doing anything (today's sale, and — for a Cashier — ownership + within the 15-minute window).
3. Once confirmed, the void happens as a single all-or-nothing operation: stock is put back, any serial numbers are released, and any loyalty points that sale earned are reversed — plus an entry is written to the Activity Log.
4. If a Cashier (not an Admin) performs the void, the system automatically emails the Admin to let them know a sale was voided.
5. Voided sales are removed from all dashboard and report totals (gross sales, profit, transaction counts, etc.) as if they never happened financially, but they still appear in transaction lists with a "VOIDED" badge so the record isn't hidden.
6. A voided sale can no longer have a Return/Refund started against it.
7. If a voided sale's receipt is reprinted, it's stamped "*** VOIDED ***"; its "Email Receipt" action is hidden entirely.

---

## 16. Clickable KPI Cards (Reports)

**Page/Screen:** Reports page, Sales tab, the row of KPI cards above the main chart. Admin-only page.
**Role:** Admin only.

Step by step:
1. The Sales tab shows six KPI cards: Gross Sales, Returns & Refunds, Net Sales, Net Profit, Transactions, and Average Sale.
2. Clicking a card selects it (shown highlighted) and changes what the main chart below displays — its data, its color scheme, and its title all switch to match that KPI.
3. For three of the six cards — Transactions, Returns & Refunds, and (by profit) a top-performers view — clicking also reveals a detail list underneath the chart with the relevant line-items for that selection.
4. Clicking a card again (or clicking a different card) swaps the chart/list to match the new selection; only one card is "active" at a time.

---
