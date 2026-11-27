# Gapuz POS — Database Report

Generated from the actual current source: `supabase/schema.sql`, every file in `supabase/*.sql` (including the historical `add_migrations_combined.sql`), and the application code in `src/` that reads/writes the database. This is a report of what exists **now** — it does not include anything that was only planned, requested, or never actually committed as working SQL (see the "Unused / Legacy / Unverifiable" notes).

**Defense cutoff used for "Added after the final defense?":** November 23, 2026. Everything committed on or before 2026‑11‑22 is treated as pre‑defense; everything committed 2026‑11‑24 or later is treated as post‑defense (there is no commit dated 2026‑11‑23 in the project's history).

---

## PART 1 – TABLE LIST

| No. | Table name | Purpose | No. of columns | Added after final defense? |
|---|---|---|---|---|
| 1 | `profiles` | One row per staff login (admin or cashier), linked to Supabase Auth. | 6 | No |
| 2 | `products` | Catalog of items/services sold, with stock, pricing, and reward settings. | 18 | No |
| 3 | `customers` | Registered customers and their loyalty points/history. | 9 | No |
| 4 | `categories` | Product category list shown in the UI (name, color, icon, alert level). | 7 | No |
| 5 | `transactions` | One row per completed sale (header: totals, payment, cashier, status). | 17 | No |
| 6 | `transaction_items` | Line items (products/services) that make up a transaction. | 9 | No |
| 7 | `product_serials` | One row per physical unit of a serialized product, tracked from stock-in to sale. | 8 | No |
| 8 | `refunds` | Money-only refund requests filed against a transaction. | 19 | No |
| 9 | `returns` | Physical item-return requests filed against a transaction. | 19 (see note under Part 2) | No |
| 10 | `holds` | Parked/"held" carts a cashier can resume later. | 6 | No |
| 11 | `activity_log` | Append-only audit trail of who did what, across the whole app. | 8 | No |
| 12 | `store_settings` | Single-row table holding the store's GCash QR code and account name. | 4 | **Yes** |
| 13 | `reward_redemptions` | Append-only log of every tier-reward item claimed by a customer. | 11 | **Yes** |

All 13 tables existed in some form before the defense **except** `store_settings` and `reward_redemptions`, which were created afterward. Several of the 11 pre-existing tables gained **new columns** after the defense — see Part 2 (each new column is marked "(new)") and Part 6 for the full list.

---

## PART 2 – DATA DICTIONARY

### 1. `profiles`
Staff accounts (Admin/Cashier). `id` is the same UUID as the Supabase Auth user.

| Field Name | Data Type | Length/Size | Key | Null | Default | Description |
|---|---|---|---|---|---|---|
| id | uuid | — | PK, FK | No | — | FK → auth.users(id), ON DELETE CASCADE |
| name | varchar(100) | 100 | — | No | — | Display name |
| email | varchar(100) | 100 | — | Yes | — | Login email (denormalized copy) |
| role | varchar(20) | 20 | — | No | 'cashier' | CHECK: 'admin' or 'cashier' |
| active | boolean | — | — | No | true | false = suspended (banned at Auth level too) |
| created_at | timestamptz | — | — | Yes | NOW() | Account creation time |

### 2. `products`
Everything sold at the POS — physical items and services.

| Field Name | Data Type | Length/Size | Key | Null | Default | Description |
|---|---|---|---|---|---|---|
| product_id | integer | — | PK | No | auto (serial) | — |
| name | varchar(150) | 150 | — | No | — | — |
| category | varchar(50) | 50 | — | No | — | Free-text; matched by name against `categories.name` (not a real FK) |
| price | numeric(10,2) | — | — | No | — | Selling price |
| cost_price | numeric(10,2) | — | — | No | 0 | Used for profit/margin calculations |
| stock | integer | — | — | No | 0 | Current quantity on hand |
| barcode | varchar(50) | 50 | — | Yes | — | — |
| icon | varchar(10) | 10 | — | Yes | — | Emoji/icon shown on the POS card |
| image | text | — | — | Yes | — | Base64 data URI or external URL |
| sold | integer | — | — | No | 0 | Lifetime units sold |
| has_serial | boolean | — | — | No | false | true = tracked unit-by-unit in `product_serials` |
| created_at | timestamptz | — | — | Yes | NOW() | — |
| last_sold_at | timestamptz | — | — | Yes | — | Stamped by `deduct_stock` on every sale |
| is_service | boolean | — | — | No | false | Services have no stock tracking |
| is_available | boolean | — | — | No | true | Lets a service be hidden without deleting it |
| low_stock_level | integer | — | — | Yes | NULL | CHECK (>= 0). NULL = use category/default. (new) |
| reward_points | integer | — | — | Yes | NULL | CHECK (NULL or (>0 and not is_service)). Leftover from the old points-exchange reward design — no longer read/written by the app. (new, now unused) |
| reward_tier | text | — | — | Yes | NULL | CHECK (NULL or ('silver'/'gold'/'platinum') and not is_service). Marks this item as a free claim for that tier. (new) |

### 3. `customers`
Registered customers and loyalty stats.

| Field Name | Data Type | Length/Size | Key | Null | Default | Description |
|---|---|---|---|---|---|---|
| customer_id | integer | — | PK | No | auto (serial) | — |
| name | varchar(100) | 100 | — | No | — | — |
| email | varchar(100) | 100 | — | Yes | — | — |
| phone | varchar(20) | 20 | — | Yes | — | — |
| address | text | — | — | Yes | — | — |
| points | integer | — | — | No | 0 | Loyalty points; drives tier (Bronze/Silver/Gold/Platinum) |
| purchases | integer | — | — | No | 0 | Completed-purchase counter |
| total_spent | numeric(10,2) | — | — | No | 0 | Lifetime spend |
| created_at | timestamptz | — | — | Yes | NOW() | — |

### 4. `categories`
Product category list (name, color/icon badge, and its own low-stock default).

| Field Name | Data Type | Length/Size | Key | Null | Default | Description |
|---|---|---|---|---|---|---|
| category_id | integer | — | PK | No | auto (serial) | — |
| name | varchar(50) | 50 | UK | No | — | — |
| badge_color | varchar(20) | 20 | — | No | 'badge-accent' | CSS badge class name |
| icon | varchar(30) | 30 | — | Yes | — | — |
| sort_order | integer | — | — | No | 0 | Display order |
| created_at | timestamptz | — | — | Yes | NOW() | — |
| low_stock_level | integer | — | — | Yes | NULL | CHECK (>= 0). Fallback alert level for products in this category with no level of their own. (new) |

### 5. `transactions`
Header row of a completed (or voided) sale.

| Field Name | Data Type | Length/Size | Key | Null | Default | Description |
|---|---|---|---|---|---|---|
| transaction_id | integer | — | PK | No | auto (serial) | — |
| customer_id | integer | — | FK | Yes | — | FK → customers(customer_id), ON DELETE SET NULL. NULL = Walk-in |
| customer_name | varchar(100) | 100 | — | Yes | 'Walk-in' | Snapshot of the customer's name at sale time |
| payment | varchar(30) | 30 | — | No | — | Free text: 'Cash', 'GCash', or e.g. 'Cash+GCash' for a split payment |
| subtotal | numeric(10,2) | — | — | No | 0 | — |
| disc_amt | numeric(10,2) | — | — | No | 0 | Discount amount; the Discount feature was later removed from checkout, so new rows always insert 0 here |
| vat | numeric(10,2) | — | — | No | 0 | — |
| total | numeric(10,2) | — | — | No | 0 | — |
| cash_given | numeric(10,2) | — | — | Yes | — | Cash tendered (for change calc) |
| status | varchar(20) | 20 | — | No | 'Completed' | Free text, no CHECK constraint. Values actually used: 'Completed', 'Refunded', 'Partially Refunded', 'Voided' (new) |
| cashier_name | varchar(100) | 100 | — | Yes | — | Snapshot of the cashier's name |
| created_at | timestamptz | — | — | Yes | NOW() | — |
| gcash_reference | text | — | — | Yes | — | The customer's 13-digit GCash reference for this sale. (new) |
| cashier_id | uuid | — | FK | Yes | — | FK → profiles(id), ON DELETE SET NULL. Auto-filled by a trigger from `auth.uid()` at insert time. (new) |
| voided_at | timestamptz | — | — | Yes | — | When the sale was voided. (new) |
| voided_by | uuid | — | FK | Yes | — | FK → profiles(id). Who voided it. (new) |
| void_reason | text | — | — | Yes | — | Required reason given when voiding. (new) |

### 6. `transaction_items`
One row per line item on a sale.

| Field Name | Data Type | Length/Size | Key | Null | Default | Description |
|---|---|---|---|---|---|---|
| item_id | integer | — | PK | No | auto (serial) | — |
| transaction_id | integer | — | FK | No | — | FK → transactions(transaction_id), ON DELETE CASCADE |
| product_id | integer | — | FK | Yes | — | FK → products(product_id), ON DELETE SET NULL |
| name | varchar(150) | 150 | — | No | — | Snapshot of the product's name at sale time |
| qty | integer | — | — | No | 1 | — |
| price | numeric(10,2) | — | — | No | — | Snapshot of the selling price at sale time |
| created_at | timestamptz | — | — | Yes | NOW() | — |
| cost_price | numeric(10,2) | — | — | No | 0 | Snapshot of cost at sale time, for accurate profit reporting even if the product's cost later changes |
| notes | text | — | — | Yes | — | Free-text note on this line (added with the Services feature) |

### 7. `product_serials`
One row per physical serial-tracked unit.

| Field Name | Data Type | Length/Size | Key | Null | Default | Description |
|---|---|---|---|---|---|---|
| serial_id | integer | — | PK | No | auto (serial) | — |
| product_id | integer | — | FK | No | — | FK → products(product_id), ON DELETE CASCADE |
| serial_number | varchar(100) | 100 | UK | No | — | — |
| status | varchar(20) | 20 | — | No | 'In Stock' | CHECK: 'In Stock', 'Sold', 'Defective', or 'Redeemed' (the 'Redeemed' value is new) |
| transaction_id | integer | — | FK | Yes | — | FK → transactions(transaction_id), ON DELETE SET NULL. Set when sold |
| transaction_item_id | integer | — | FK | Yes | — | FK → transaction_items(item_id), ON DELETE SET NULL |
| sold_at | timestamptz | — | — | Yes | — | — |
| created_at | timestamptz | — | — | No | NOW() | — |

### 8. `refunds`
Money-only refund request against a transaction (no item comes back).

| Field Name | Data Type | Length/Size | Key | Null | Default | Description |
|---|---|---|---|---|---|---|
| refund_id | integer | — | PK | No | auto (serial) | — |
| transaction_id | integer | — | FK | Yes | — | FK → transactions(transaction_id), ON DELETE SET NULL |
| customer_name | varchar(100) | 100 | — | Yes | 'Walk-in' | — |
| reason | varchar(150) | 150 | — | Yes | — | — |
| refund_method | varchar(30) | 30 | — | Yes | — | 'Cash' or 'GCash' |
| total | numeric(10,2) | — | — | No | 0 | Peso amount refunded |
| status | varchar(20) | 20 | — | No | 'Pending' | CHECK: 'Pending', 'Approved', or 'Rejected' |
| processed_by | varchar(100) | 100 | — | Yes | — | Name of the admin who approved/rejected (set at submission, overwritten by the rejecting admin on reject) |
| items | jsonb | — | — | Yes | — | Legacy — pre-redesign rows only; refunds are money-only now |
| subtotal | numeric(10,2) | — | — | Yes | 0 | — |
| vat | numeric(10,2) | — | — | Yes | 0 | — |
| notes | text | — | — | Yes | — | — |
| created_at | timestamptz | — | — | Yes | NOW() | — |
| processed_at | timestamptz | — | — | Yes | — | Approval/rejection time |
| rejection_reason | text | — | — | Yes | — | CHECK: required (≥5 chars) whenever status = 'Rejected' |
| submitted_by | text | — | — | Yes | — | Name of the cashier/admin who filed it |
| client_request_id | uuid | — | UK | Yes | — | De-duplicates a double-click submit |
| notify_email | text | — | — | Yes | — | Email chosen at submission to receive the decision email. Required (and validated) for every new request. (new) |
| gcash_reference | text | — | — | Yes | — | 13-digit reference for the money sent back, required when refund_method = 'GCash'. (new) |

### 9. `returns`
Physical item-return request against a transaction.

| Field Name | Data Type | Length/Size | Key | Null | Default | Description |
|---|---|---|---|---|---|---|
| return_id | integer | — | PK | No | auto (serial) | — |
| transaction_id | integer | — | FK | Yes | — | FK → transactions(transaction_id), ON DELETE SET NULL |
| customer_name | varchar(100) | 100 | — | Yes | 'Walk-in' | — |
| reason | varchar(150) | 150 | — | Yes | — | — |
| method | varchar(30) | 30 | — | Yes | — | 'Replacement', 'Cash refund', or 'GCash refund' |
| notes | text | — | — | Yes | — | — |
| subtotal | numeric(10,2) | — | — | Yes | 0 | — |
| vat | numeric(10,2) | — | — | Yes | 0 | — |
| total | numeric(10,2) | — | — | No | 0 | — |
| status | varchar(20) | 20 | — | No | 'Pending' | CHECK: 'Pending', 'Approved', or 'Rejected' |
| processed_by | varchar(100) | 100 | — | Yes | — | — |
| items | jsonb | — | — | Yes | — | Which items/qty/serials are being returned |
| created_at | timestamptz | — | — | Yes | NOW() | — |
| processed_at | timestamptz | — | — | Yes | — | — |
| rejection_reason | text | — | — | Yes | — | CHECK: required (≥5 chars) whenever status = 'Rejected' |
| submitted_by | text | — | — | Yes | — | — |
| evidence_photos | jsonb | — | — | No | '[]' | Paths into the `return-evidence` storage bucket |
| client_request_id | uuid | — | UK | Yes | — | De-duplicates a double-click submit |
| notify_email | text | — | — | Yes | — | Email chosen at submission to receive the decision email. Required (and validated) for every new request. (new) |

> **Note on `returns.conditions`:** the frontend (`src/store/index.js`'s `RETURN_SELECT`, and `ReturnDetailsModal.jsx`) selects/reads a `returns.conditions` field for showing a unit's final Resellable/Defective outcome. **No migration file in this repository creates this column**, and no function writes to it — the per-unit decision made in `approve_return` is applied directly to `product_serials.status`/`products.stock` and is never saved back onto the `returns` row itself. This column could not be confirmed to exist from the SQL on disk; it is flagged here rather than listed as a verified column, and the code path that reads it should always resolve to "—" if the column is in fact absent.

### 10. `holds`
A cashier's parked cart, resumable later.

| Field Name | Data Type | Length/Size | Key | Null | Default | Description |
|---|---|---|---|---|---|---|
| hold_id | integer | — | PK | No | auto (serial) | — |
| label | varchar(100) | 100 | — | No | — | — |
| items | jsonb | — | — | No | — | The parked cart's line items |
| customer_id | integer | — | FK | Yes | — | FK → customers(customer_id), ON DELETE SET NULL |
| saved_at | timestamptz | — | — | Yes | NOW() | — |
| customer_chosen | boolean | — | — | No | false | Tells "Walk-in was explicitly picked" apart from "nothing picked yet" (both store customer_id = NULL). (new) |

### 11. `activity_log`
Append-only audit trail (no UPDATE/DELETE policy exists on purpose).

| Field Name | Data Type | Length/Size | Key | Null | Default | Description |
|---|---|---|---|---|---|---|
| log_id | integer | — | PK | No | auto (serial) | — |
| actor_id | uuid | — | FK | Yes | — | FK → auth.users(id), ON DELETE SET NULL |
| actor_name | varchar(100) | 100 | — | No | — | Snapshot of who acted |
| action | varchar(20) | 20 | — | No | — | Free text, e.g. 'created', 'approved', 'voided', 'logged in' |
| entity_type | varchar(20) | 20 | — | No | — | Free text, e.g. 'product', 'refund', 'session', 'sale' |
| entity_label | varchar(150) | 150 | — | Yes | — | e.g. "#0001" |
| details | jsonb | — | — | Yes | — | Action-specific extra data |
| created_at | timestamptz | — | — | Yes | NOW() | — |

### 12. `store_settings` (new table)
Single-row (id is always 1) configuration for the store's GCash QR code.

| Field Name | Data Type | Length/Size | Key | Null | Default | Description |
|---|---|---|---|---|---|---|
| id | smallint | — | PK | No | 1 | CHECK (id = 1) — enforces a single row |
| gcash_qr_path | text | — | — | Yes | — | Path into the `store-assets` storage bucket |
| gcash_account_name | text | — | — | Yes | — | Shown to the customer at checkout |
| updated_at | timestamptz | — | — | Yes | NOW() | — |

### 13. `reward_redemptions` (new table)
Append-only log of every tier-reward item claimed.

| Field Name | Data Type | Length/Size | Key | Null | Default | Description |
|---|---|---|---|---|---|---|
| id | uuid | — | PK | No | gen_random_uuid() | — |
| redemption_no | text | — | UK | No | — | e.g. "RDM-0001" |
| customer_id | integer | — | FK | Yes | — | FK → customers(customer_id), ON DELETE SET NULL |
| product_id | integer | — | FK | Yes | — | FK → products(product_id), ON DELETE SET NULL |
| serial_id | integer | — | FK | Yes | — | FK → product_serials(serial_id), ON DELETE SET NULL. NULL for non-serialized rewards |
| quantity | integer | — | — | No | 1 | CHECK (> 0) |
| points_used | integer | — | — | No | — | CHECK (>= 0). Points deducted for this claim |
| redeemed_by | uuid | — | FK | Yes | — | FK → auth.users(id), ON DELETE SET NULL |
| redeemed_by_name | text | — | — | Yes | — | Snapshot of the staff member's name |
| created_at | timestamptz | — | — | No | NOW() | — |
| tier | text | — | — | Yes | — | CHECK (NULL or 'silver'/'gold'/'platinum'). NULL only on legacy rows from the old points-exchange design |

---

## PART 3 – RELATIONSHIPS

| Parent table | Child table | Linked by (FK column) | Cardinality | Meaning in plain words |
|---|---|---|---|---|
| customers | transactions | customer_id | 1:M | One customer can make many sales (NULL = Walk-in). |
| profiles | transactions | cashier_id | 1:M | One staff member can process many sales. |
| profiles | transactions | voided_by | 1:M | One staff member can void many sales. |
| transactions | transaction_items | transaction_id | 1:M | One sale has many line items. |
| products | transaction_items | product_id | 1:M | One product appears on many sale line items. |
| products | product_serials | product_id | 1:M | One product has many physical serial-tracked units. |
| transactions | product_serials | transaction_id | 1:M | One sale can mark many serials Sold. |
| transaction_items | product_serials | transaction_item_id | 1:M | One line item can cover many serial units. |
| transactions | refunds | transaction_id | 1:M | One sale can have many refund requests filed against it. |
| transactions | returns | transaction_id | 1:M | One sale can have many return requests filed against it. |
| customers | holds | customer_id | 1:M | One customer can have many parked carts. |
| profiles | activity_log | actor_id | 1:M | One staff member can generate many log entries. |
| customers | reward_redemptions | customer_id | 1:M | One customer can claim many tier rewards over time. |
| products | reward_redemptions | product_id | 1:M | One reward product can be claimed by many customers. |
| product_serials | reward_redemptions | serial_id | 1:M* | One serial unit is claimed by at most one redemption (*effectively 1:0‑or‑1 — a redeemed serial is marked 'Redeemed' and can't be claimed again). |
| profiles (auth.users) | reward_redemptions | redeemed_by | 1:M | One staff member can process many reward claims. |

No M:N (many-to-many) relationship exists anywhere in this schema — every link above is a plain foreign key (1:M). `returns.items` and `refunds.items` store line-item detail as JSON rather than through a join table, so they are not represented as separate relational tables.

---

## PART 4 – ERD (Mermaid)

```mermaid
erDiagram
  PROFILES {
    uuid id PK
    varchar name
    varchar email
    varchar role
    boolean active
    timestamptz created_at
  }

  PRODUCTS {
    int product_id PK
    varchar name
    varchar category
    numeric price
    numeric cost_price
    int stock
    varchar barcode
    varchar icon
    text image
    int sold
    boolean has_serial
    timestamptz created_at
    timestamptz last_sold_at
    boolean is_service
    boolean is_available
    int low_stock_level
    int reward_points
    text reward_tier
  }

  CUSTOMERS {
    int customer_id PK
    varchar name
    varchar email
    varchar phone
    text address
    int points
    int purchases
    numeric total_spent
    timestamptz created_at
  }

  CATEGORIES {
    int category_id PK
    varchar name UK
    varchar badge_color
    varchar icon
    int sort_order
    timestamptz created_at
    int low_stock_level
  }

  TRANSACTIONS {
    int transaction_id PK
    int customer_id FK
    varchar customer_name
    varchar payment
    numeric subtotal
    numeric disc_amt
    numeric vat
    numeric total
    numeric cash_given
    varchar status
    varchar cashier_name
    timestamptz created_at
    text gcash_reference
    uuid cashier_id FK
    timestamptz voided_at
    uuid voided_by FK
    text void_reason
  }

  TRANSACTION_ITEMS {
    int item_id PK
    int transaction_id FK
    int product_id FK
    varchar name
    int qty
    numeric price
    timestamptz created_at
    numeric cost_price
    text notes
  }

  PRODUCT_SERIALS {
    int serial_id PK
    int product_id FK
    varchar serial_number UK
    varchar status
    int transaction_id FK
    int transaction_item_id FK
    timestamptz sold_at
    timestamptz created_at
  }

  REFUNDS {
    int refund_id PK
    int transaction_id FK
    varchar customer_name
    varchar reason
    varchar refund_method
    numeric total
    varchar status
    varchar processed_by
    jsonb items
    numeric subtotal
    numeric vat
    text notes
    timestamptz created_at
    timestamptz processed_at
    text rejection_reason
    text submitted_by
    uuid client_request_id UK
    text notify_email
    text gcash_reference
  }

  RETURNS {
    int return_id PK
    int transaction_id FK
    varchar customer_name
    varchar reason
    varchar method
    text notes
    numeric subtotal
    numeric vat
    numeric total
    varchar status
    varchar processed_by
    jsonb items
    timestamptz created_at
    timestamptz processed_at
    text rejection_reason
    text submitted_by
    jsonb evidence_photos
    uuid client_request_id UK
    text notify_email
  }

  HOLDS {
    int hold_id PK
    varchar label
    jsonb items
    int customer_id FK
    timestamptz saved_at
    boolean customer_chosen
  }

  ACTIVITY_LOG {
    int log_id PK
    uuid actor_id FK
    varchar actor_name
    varchar action
    varchar entity_type
    varchar entity_label
    jsonb details
    timestamptz created_at
  }

  STORE_SETTINGS {
    smallint id PK
    text gcash_qr_path
    text gcash_account_name
    timestamptz updated_at
  }

  REWARD_REDEMPTIONS {
    uuid id PK
    text redemption_no UK
    int customer_id FK
    int product_id FK
    int serial_id FK
    int quantity
    int points_used
    uuid redeemed_by FK
    text redeemed_by_name
    timestamptz created_at
    text tier
  }

  CUSTOMERS ||--o{ TRANSACTIONS : "makes"
  PROFILES  ||--o{ TRANSACTIONS : "cashier for"
  PROFILES  ||--o{ TRANSACTIONS : "voided by"
  TRANSACTIONS ||--o{ TRANSACTION_ITEMS : "contains"
  PRODUCTS  ||--o{ TRANSACTION_ITEMS : "sold as"
  PRODUCTS  ||--o{ PRODUCT_SERIALS : "has units"
  TRANSACTIONS ||--o{ PRODUCT_SERIALS : "sold on"
  TRANSACTION_ITEMS ||--o{ PRODUCT_SERIALS : "line for"
  TRANSACTIONS ||--o{ REFUNDS : "refunded by"
  TRANSACTIONS ||--o{ RETURNS : "returned by"
  CUSTOMERS ||--o{ HOLDS : "parked for"
  PROFILES  ||--o{ ACTIVITY_LOG : "acted"
  CUSTOMERS ||--o{ REWARD_REDEMPTIONS : "claims"
  PRODUCTS  ||--o{ REWARD_REDEMPTIONS : "claimed item"
  PRODUCT_SERIALS ||--o| REWARD_REDEMPTIONS : "claimed unit"
  PROFILES  ||--o{ REWARD_REDEMPTIONS : "processed by"
```

---

## PART 5 – OTHER DATABASE PARTS

### 5.1 Database Functions / RPCs

All current, live functions (functions that were replaced or dropped by a later migration are listed under Unused/Legacy instead).

| Name | Inputs | What it does | SECURITY DEFINER | Who can call it |
|---|---|---|---|---|
| `deduct_stock` | items jsonb | Atomically deducts stock for each cart line at checkout (row-locked), stamps `last_sold_at`, and reports back whether stock hit 0 ("out") or its effective low-stock level ("low"). | Yes | Admin, Cashier |
| `add_serials` | p_product_id int, p_serials text[] | Registers new serial numbers for a product and increases its stock by however many were added. | Yes (admin check inside) | Admin only |
| `delete_serial` | p_serial_id int | Deletes one still-"In Stock" serial and decreases stock by 1. | Yes (admin check inside) | Admin only |
| `mark_serials_sold` | p_transaction_id int, p_items jsonb | Flips scanned serials to 'Sold' and links them to the sale, during checkout. | Yes | Admin, Cashier |
| `void_failed_sale` | p_transaction_id int | Deletes a just-inserted transaction if checkout failed right after (only within 2 minutes and only if no serial was marked Sold yet). | Yes | Admin, Cashier |
| `effective_low_stock_level` | p_low_stock_level int, p_category text | Pure lookup: product's own level → else its category's level → else 3. | No (plain SQL function) | Called internally by other functions, not invoked directly from the frontend |
| `create_refund` | p_transaction_id, p_amount, p_reason, p_method, p_notes, p_client_request_id, p_notify_email, p_gcash_reference | Validates and files a new money-only refund request (7-day window, remaining-amount cap via `get_transaction_settlement`, required notify email, required GCash ref for GCash, de-dupes retries). | Yes | Admin, Cashier |
| `create_return` | p_transaction_id, p_items, p_reason, p_method, p_notes, p_subtotal, p_vat, p_total, p_evidence_photos, p_client_request_id, p_notify_email | Validates and files a new item-return request (7-day window, serial/qty checks, settlement gating, required notify email). | Yes | Admin, Cashier |
| `reject_refund` | p_refund_id int, p_reason text | Rejects a Pending refund with a required reason (≥5 chars). | Yes (admin check inside) | Admin only |
| `reject_return` | p_return_id int, p_reason text | Rejects a Pending return with a required reason (≥5 chars). | Yes (admin check inside) | Admin only |
| `approve_return` | p_return_id int, p_conditions jsonb, p_replacements jsonb | Approves a Pending return: restocks Resellable units, flags Defective ones, handles Replacement swaps, reverses loyalty points for money-back methods. | Yes (admin check inside) | Admin only |
| `claim_tier_reward` | p_customer_id, p_product_id, p_serial_id | Validates tier/points/stock, deducts the tier's point cost, deducts stock, marks a serial 'Redeemed' if applicable, logs the redemption. | Yes | Admin, Cashier |
| `get_transaction_settlement` | p_transaction_id int | Single source of truth for how much of a sale is still refundable/returnable, and its status ('available'/'pending'/'partial'/'settled'). | Yes | Admin, Cashier |
| `get_transaction_details` | p_transaction_id int | Assembles everything the Transaction Details modal needs (items, serials, settlement, requests, activity timeline, void info) in one call; gates access (Admin: any sale, Cashier: only their own). | Yes | Admin, Cashier (row-level gated inside) |
| `void_transaction` | p_txn_id int, p_reason text | Voids a sale: checks eligibility (Admin = today's sale; Cashier = own sale within 15 minutes, and no existing return/refund), restocks, un-sells serials, reverses loyalty points, logs it. | Yes | Admin, Cashier (own-sale rule enforced inside) |
| `set_transaction_cashier_id` | (trigger, no args) | Auto-fills `transactions.cashier_id` from `auth.uid()` on insert if not already set. | Yes | Not directly callable — runs automatically via the trigger below |

### 5.2 Triggers

| Name | Table | When it fires | What it does |
|---|---|---|---|
| `trg_set_transaction_cashier_id` | transactions | BEFORE INSERT | Calls `set_transaction_cashier_id()` to stamp `cashier_id` from the signed-in user, so no checkout code has to pass it explicitly. |

This is the only trigger in the database.

### 5.3 Indexes

**Regular (lookup) indexes:**
`idx_transactions_customer`, `idx_transactions_created_at`, `idx_transaction_items_txn`, `idx_transaction_items_prod`, `idx_refunds_transaction`, `idx_refunds_status`, `idx_products_category`, `idx_activity_log_created_at`, `idx_product_serials_product`, `idx_product_serials_status`, `idx_product_serials_txn`, `idx_returns_transaction`, `idx_returns_status`, `idx_reward_redemptions_created_at`, `idx_reward_redemptions_customer`.

**Unique indexes / constraints:**
- `categories.name` — UNIQUE
- `product_serials.serial_number` — UNIQUE
- `refunds_client_request_id_key` on `refunds.client_request_id` — UNIQUE
- `returns_client_request_id_key` on `returns.client_request_id` — UNIQUE
- `reward_redemptions.redemption_no` — UNIQUE
- `idx_transactions_gcash_reference` on `transactions.gcash_reference` — **UNIQUE, PARTIAL**: `WHERE gcash_reference IS NOT NULL AND status <> 'Voided'`. Lets any number of Cash sales (or voided GCash sales) keep NULL/reused values, while still blocking the same GCash reference from being used twice on two live sales. (new)

### 5.4 RLS Policies (per table, current/final state)

| Table | Policy summary |
|---|---|
| profiles | SELECT: any signed-in user, all rows. No INSERT/UPDATE/DELETE policy at all — those only happen through the service-role edge functions (`create-cashier`, `update-staff`, `delete-staff`, `toggle-staff-status`). |
| products | SELECT: anyone signed in. INSERT/DELETE: admin only. UPDATE: admin only, and only while that admin account is `active`. |
| customers | SELECT/INSERT/UPDATE/DELETE: any signed-in user — intentionally open, this page has no admin-only restriction in the app. |
| categories | SELECT: anyone signed in. INSERT/UPDATE/DELETE: admin only. |
| transactions | SELECT/INSERT: any signed-in user. UPDATE: admin only. No DELETE policy (the only path to remove a transaction is the narrow `void_failed_sale` RPC). |
| transaction_items | SELECT/INSERT: any signed-in user. No UPDATE/DELETE policy. |
| product_serials | SELECT: anyone signed in. INSERT/UPDATE/DELETE: admin only (defense-in-depth — real writes go through `add_serials`/`delete_serial`/`mark_serials_sold`/`approve_return`/`claim_tier_reward`, all SECURITY DEFINER). |
| refunds | SELECT: anyone signed in. INSERT: none (closed — a row can only be created via `create_refund`). UPDATE: admin only. No DELETE. |
| returns | SELECT: anyone signed in. INSERT: none (closed — only via `create_return`). UPDATE: admin only. No DELETE. |
| holds | SELECT/INSERT/DELETE: any signed-in user. No UPDATE policy (a hold is parked and later deleted, never edited in place). |
| activity_log | SELECT: **two** policies — an admin reads every row; any other signed-in user reads only rows where `actor_id = auth.uid()` (their own) (this second policy is new). INSERT: any signed-in user, any row. No UPDATE/DELETE ever — append-only by design. |
| store_settings | SELECT: anyone signed in. UPDATE: admin only. No INSERT/DELETE policy (the single row is pre-seeded by the migration). (new) |
| reward_redemptions | SELECT: any signed-in admin or cashier. No INSERT/UPDATE/DELETE policy — rows are written only by `claim_tier_reward`. (new) |
| storage.objects (`return-evidence` bucket) | INSERT/SELECT/DELETE: any signed-in user, scoped to this bucket only. |
| storage.objects (`store-assets` bucket) | SELECT: any signed-in user. INSERT/DELETE: admin only. Scoped to this bucket only. (new) |

### 5.5 Storage Buckets

| Name | What is stored | Public? |
|---|---|---|
| `return-evidence` | Photos a cashier attaches to a Return request, as proof of condition. | Private (every read goes through a short-lived signed URL) |
| `store-assets` | The store's GCash QR code image, uploaded by an admin in GCash Settings. **(new)** | Private (same signed-URL pattern) |

### 5.6 Edge Functions

| Name | What it does | Emails sent (via Brevo) |
|---|---|---|
| `check-email` | Looks up whether an email belongs to a registered account, for the forgot-password flow. | None |
| `create-cashier` | Admin-only: creates a new cashier's Auth user + profile row. | None |
| `update-staff` | Admin-only: updates a staff account's name/email/password/role. | None |
| `delete-staff` | Admin-only: permanently deletes a staff account (blocks deleting yourself or the last admin). | None |
| `toggle-staff-status` | Admin-only: suspends/reactivates a cashier (bans/unbans at the Auth level too). | None |
| `send-receipt` | Emails the customer their purchase receipt. | Receipt email to the customer |
| `send-low-stock-alert` | Fired the moment a product's stock drops to 0 or into its low range. | "Low Stock" / "Out of Stock" email to every active admin |
| `send-request-alert` | Fired when a **cashier** (never an admin, re-checked server-side) submits a new Return/Refund request. **(new)** | New-request alert email to every active admin |
| `send-request-decision-email` | Fired when an admin approves/rejects a Return/Refund request. **(new)** | Decision email to the request's `notify_email` address |
| `send-reward-redemption-email` | Fired right after a tier-reward claim succeeds. **(new)** | Redemption confirmation email to the customer (skipped if no email on file) |
| `send-tier-upgrade-email` | Fired right after a sale pushes a customer's points up into a new loyalty tier. **(new)** | Tier-upgrade email to the customer (skipped if no email on file) |
| `send-void-alert` | Fired when a **cashier** (never an admin, re-checked server-side) voids a sale. **(new)** | Void alert email to every active admin |

### 5.7 Enum-like Values (not always DB-enforced — noted where free text)

- **profiles.role** — CHECK-enforced: `admin`, `cashier`
- **transactions.status** — free text, no CHECK: `Completed`, `Refunded`, `Partially Refunded`, `Voided` (new value)
- **transactions.payment** — free text: `Cash`, `GCash`, or a split like `Cash+GCash`
- **refunds.status / returns.status** — CHECK-enforced: `Pending`, `Approved`, `Rejected`
- **refunds.refund_method** — free text: `Cash`, `GCash`
- **returns.method** — free text: `Replacement`, `Cash refund`, `GCash refund` (the latter two are "money-back"; Replacement is not)
- **product_serials.status** — CHECK-enforced: `In Stock`, `Sold`, `Defective`, `Redeemed` (new value)
- **products.reward_tier / reward_redemptions.tier** — CHECK-enforced: `silver`, `gold`, `platinum`, or NULL
- **activity_log.action** — free text (no CHECK); values used in the UI's badge map: `created`, `updated`, `deleted`, `approved`, `rejected`, `suspended`, `reactivated`, `upgraded`, `restocked`, `submitted`, `completed`, `redeemed`, `claimed`, `email`, `voided`, `logged in`, `logged out`
- **activity_log.entity_type** — free text: `staff`, `product`, `category`, `customer`, `refund`, `serial`, `return`, `session`, `sale`, `settings`, `reward`

---

## PART 6 – SUMMARY OF CHANGES AFTER THE DEFENSE (Nov 23, 2026)

**New tables**
- `store_settings` → GCash Payment (store's QR code + account name)
- `reward_redemptions` → Tier Rewards (claim history)

**New columns**
- `products.low_stock_level`, `categories.low_stock_level` → Flexible Low-Stock Alert Level
- `products.reward_tier`, `reward_redemptions.tier` → Tier Rewards
- `products.reward_points` → an earlier points-exchange reward design, added and then abandoned within the same post-defense work session; unused today
- `transactions.gcash_reference`, `refunds.gcash_reference` → GCash Payment
- `refunds.notify_email`, `returns.notify_email` → Return/Refund Decision Email
- `holds.customer_chosen` → Mandatory Customer Selection at Checkout
- `transactions.cashier_id` → Transaction Details Window (and the Cashier Dashboard's "my sales only" rule)
- `transactions.voided_at`, `transactions.voided_by`, `transactions.void_reason`, and the new `'Voided'` value on the existing `transactions.status` column → Void Transaction

**New functions / RPCs**
- `effective_low_stock_level` → Flexible Low-Stock Alert Level
- `claim_tier_reward` (replacing the dropped `redeem_reward`) → Tier Rewards
- `get_transaction_settlement` → shared "how much is left to refund/return" logic behind the Transaction Details window, Void Transaction, and the Return/Refund pages
- `get_transaction_details` → Transaction Details Window
- `void_transaction`, `set_transaction_cashier_id` → Void Transaction / Transaction Details
- Rewritten `deduct_stock`, `create_refund`, `create_return` → updated for the above features (per-product low-stock level, notify email, GCash reference, settlement gating, row locking)

**New trigger**
- `trg_set_transaction_cashier_id` → Transaction Details Window

**New RLS policy**
- "Users can read their own activity log" on `activity_log` → Activity Log (lets a cashier see their own entries instead of an empty list)

**New index**
- `idx_transactions_gcash_reference` (unique, partial) → GCash Payment (blocks reusing a GCash reference across two live sales)

**New storage bucket**
- `store-assets` → GCash Payment (QR code image)

**New edge functions**
- `send-request-alert` → Admin Email for Return/Refund Requests
- `send-request-decision-email` → Return/Refund Decision Email to Customer
- `send-reward-redemption-email`, `send-tier-upgrade-email` → Tier Rewards / Reward Email / Tier Upgrade Email
- `send-void-alert` → Void Transaction

**Existing functions/edge functions updated (not new) after the defense**
- `send-low-stock-alert` — updated to use each product's effective low-stock level instead of a fixed range
- `send-receipt` — updated along the way (e.g. to show the GCash reference)

---

## Unused / Legacy / Unverifiable

- **Views** `sales_summary`, `product_sales`, `customer_loyalty` — created in `schema.sql`, fixed for RLS in `fix_security_definer_views.sql`, but **never queried anywhere in the current frontend code**. Dead weight kept for a fresh install.
- **`products.reward_points`** — column still exists with its CHECK constraint, but nothing in the app reads or writes it anymore (superseded by `reward_tier` days after it was added).
- **`redeem_reward` function** — the original points-exchange reward RPC; explicitly dropped (`DROP FUNCTION`) when `claim_tier_reward` replaced it. No longer exists.
- **`transactions.disc_amt`** — still a real column, but the Discount feature was removed from checkout; every new sale now inserts `0` here. Only pre-removal historical rows may carry a real value.
- **`returns.conditions`** — read by the frontend, but no migration in this repo creates it and no function writes to it (see the note under Part 2, table 9). Could not be verified to exist.
- **"Defective Items" feature** (`defective_items`, `defective_item_history` tables, an `update_defective_status` RPC, and an admin "Defective Items" page) — a file named `add_return_unit_conditions.sql` exists in the historical `add_migrations_combined.sql` dump, but its contents are a **plain-English feature request, not real SQL**, and none of it (tables, RPC, or page) exists anywhere in the actual database or frontend code. It was never built.
- **`supabase/scripts/*.sql`** (`clear_sales_data`, `insert_15_products`, `reset_demo_data*`, `seed_*`, `undo_seed_customers`, `wipe_to_fresh_inventory`) — one-off data seeding/reset scripts for demos and testing, not part of the live application schema.
- **`supabase/audit_restocked_refunds_with_sold_serials.sql`, `supabase/find_duplicate_pending_returns_refunds.sql`** — read-only, one-time audit queries written to investigate specific past bugs; they change nothing and are not run routinely.
