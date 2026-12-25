# Design

## Context

See proposal.md for the motivation. Constraints that shape the approach:

- **Web**: React + PHP + MySQL on the client's local XAMPP, with live sales data. Schema changes ship as numbered SQL files
  in `database/migrations/` (001 to 008 so far), run by hand. Fresh installs use `database/schema.sql`.
- **Desktop**: Flutter app + Python (FastAPI) server + SQLite, not deployed yet. `app/db.py` `initialise()` runs
  `schema.sql` only when the `products` table is missing, so there is **no way to upgrade an existing SQLite database**.
  `tools/import_mysql.py` copies MySQL tables into SQLite by matching column names.
- The amount the customer pays is already defined as `total_amount - exchange_credit` (comment in `schema.sql`).
- Saving a sale already runs inside one transaction (`tx()` in PHP, `BEGIN IMMEDIATE` in Python).
- The branch is about fast counter billing (scan, Enter, Ctrl+S). Payment entry must not add keystrokes to an all-cash bill.

## Goals / Non-Goals

**Goals:**
- An additive-only schema change: no `ALTER` on existing tables and no data backfill.
- The same rules and API shape in the PHP and Python backends, as with every other feature so far.
- A reusable SQLite migration step that later features can use too.

**Non-Goals:**
- A payment-mode master table or settings UI.
- Storing cash received or change.
- Payments on purchases or quotations.

## Decisions

### 1. A separate `sale_payments` table, not columns on `sales`
```
sale_payments
  id           PK
  sale_id      FK -> sales.id ON DELETE CASCADE
  mode         'cash' | 'upi' | 'card' | 'bank'   (MySQL ENUM; SQLite TEXT + CHECK)
  amount       DECIMAL(14,2) > 0
  reference    VARCHAR(60) NULL
  created_at   TIMESTAMP
  INDEX (sale_id)
```
- This supports split payments, which the client needs.
- Old invoices just have no rows, so there's nothing to backfill and "not recorded" is easy to tell apart from "cash".
- Alternative considered: `sales.payment_mode` plus `sales.payment_ref`. This was rejected because it can't record a split,
  and switching to a table later would mean migrating the client's data a second time.
- Alternative considered: backfilling old invoices as Cash. This was rejected because it would invent data and make old
  reports wrong.

### 2. Fixed list of modes, validated in both backends
The modes are a constant list in PHP and Python, matching the database ENUM/CHECK. The labels live in the frontends.
Adding a mode later means a new migration plus a constant, which is acceptable for a list that rarely changes. A master
table would add a CRUD screen nobody asked for.

### 3. Validation runs on the server, inside the existing save transaction
`POST /sales` gains `payments: [{mode, amount, reference?}]`. Inside the existing transaction, after the bill totals
are calculated (`bill.php` / `bill.py`), the server:
1. computes `due = total_amount - exchange_credit`;
2. rejects the bill (HTTP 422, with the shortfall or excess in the message) unless `abs(sum(amounts) - due) < 0.005`, every
   amount is > 0 and every mode is known. When `due = 0`, it requires an empty list;
3. inserts the payment rows with the sale's id.

The server's own calculated `due` is the reference, never a total sent by the client, because rounding (`round_off`)
happens on the server. The client shows the same figure because it already uses the same bill calculation.

`GET /sales/{id}` returns `payments: [...]`, an empty array for old invoices.

### 4. Billing-screen behavior (web `Sales.jsx`, desktop `sales_screen.dart`)
- The first payment row is Cash. While the cashier hasn't touched it, its amount follows the amount due as items change.
- "Add payment" (Alt+P on both) adds a row pre-filled with `due - sum(other rows)`.
- A "Paid / Remaining" line is shown, and Ctrl+S is blocked with a message while Remaining ≠ 0.
- "Cash received" is shown when a Cash row exists. Change = received - cash amount. It is never sent to the server.

### 5. Reports
New endpoint `GET /reports/payments?from=&to=` in both backends. It sums `sale_payments` by mode, joined to `sales`
with `status = 'completed'` and `sale_date` in the range. "Not recorded" is the total of `total_amount - exchange_credit`
for completed sales in the range that have no payment rows. It is shown as its own section in the existing Reports
screens.

### 6. Desktop: versioned SQLite migrations using the existing `schema_version` table
`app/schema.sql` already creates a `schema_version` table (set to 1) that nothing read until now. It is in every
desktop database ever created, so it is used instead of `PRAGMA user_version`.
```
initialise():
  new database      -> run schema.sql (already includes sale_payments, version 2)
  existing database -> migrate(): for each v in MIGRATIONS above the stored version, in order:
                       BEGIN IMMEDIATE; run its statements; UPDATE schema_version; COMMIT
```
- `MIGRATIONS` is a dict in `db.py`. Version 2 creates `sale_payments`. Statements run one at a time, not with
  `executescript` (which would commit early), so the table and the version bump commit together.
- It runs at server start-up (`run.py` calls `db.initialise()` before the API starts). The live database is backed up
  with the existing `backup.make_backup()` before the first pending migration. If that backup fails, nothing is changed.
- Restoring an older backup also works: the next start-up upgrades it.
- Alternative considered: Alembic. This was rejected as too heavy for a single-file SQLite app that already uses raw SQL.

### 7. MySQL import stays as it is, apart from the table list
`sale_payments` is added to the importer's `TABLES` list after `sales`. Because columns are matched by name, rows
already recorded on the web are carried across with their ids. It is marked optional: a MySQL database that never had
migration 009 is still imported, with the table skipped.

## Risks / Trade-offs

- [The client's web frontend and backend get out of step (new frontend, old backend, or the other way round)] → Always
  deploy `dist/` and `backend/` together. A new backend rejects bills without `payments`, so a half-done upgrade fails
  loudly instead of silently saving bills without payments.
- [Migration 009 run twice, or on a database missing earlier migrations] → Use `CREATE TABLE IF NOT EXISTS`. The upgrade
  checklist confirms that 001 to 008 were applied (the `quotations` table exists).
- [Something goes wrong at the client during the upgrade] → Take a backup with `scripts/backup-database.ps1` first, and
  practise the whole upgrade on a restored copy of their real data. Rollback: drop `sale_payments` and put back the
  previous `dist/` and `backend/`. No existing table was changed, so the old version works unchanged.
- [Rounding mismatch between the client and the server makes valid bills fail] → Compare in paisa (tolerance 0.005), and
  make the client's "Remaining" come from the same bill calculation the server uses.
- [Cashiers find the extra section slows them down] → The pre-filled Cash row means an all-cash bill needs no extra
  input. Check this with the existing keyboard flow (scan, Enter, Ctrl+S).

## Migration Plan

**Web (client site):**
1. On the development machine, restore a copy of the client's database, apply `009_sale_payments.sql`, and open several
   old invoices and reports to confirm nothing changed.
2. At the client: run `scripts/backup-database.ps1` and check the backup file exists.
3. Replace `index.html` + `assets/` and `backend/`, keeping `backend/config/config.php` and `backend/uploads/`.
4. Run `database/migrations/009_sale_payments.sql` in phpMyAdmin.
5. Smoke test: one all-cash bill, one split bill, print, payment report, and an old invoice showing "Payment not recorded".

**Rollback:** `DROP TABLE sale_payments;` then restore the previous `dist/` and `backend/`. Bills saved in the meantime
stay valid. Only their payment details are lost.

**Desktop:** no installs yet. The first install gets the new schema directly, and later installs upgrade themselves at
start-up through `schema_version`.

## Open Questions

- Exact layout of the payment lines on the 80 mm receipt (one line per payment, or a compact single line). This can be
  decided while building the print templates.
