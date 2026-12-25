# Tasks

## 1. Web database (MySQL)

- [x] 1.1 Add `database/migrations/009_sale_payments.sql` creating `sale_payments` (`CREATE TABLE IF NOT EXISTS`, FK to `sales` with cascade, `sale_id` index); verify by running it twice on a local copy of the database without error, then `SHOW CREATE TABLE sale_payments`
- [x] 1.2 Add the same table to `database/schema.sql`; verify a fresh import into an empty database succeeds

## 2. Web backend (PHP)

- [x] 2.1 Add the payment-mode constants and a `validate_payments($payments, $due)` helper (modes, amount > 0, sum equals due within 0.005, empty list only when due = 0, error message stating shortfall/excess); verify with curl calls covering each rejection case in the spec
- [x] 2.2 In `SaleController::store`, validate and insert payments inside the existing `tx()` after the bill is calculated; verify a split bill saves two rows and a forced failure leaves neither sale nor payments
- [x] 2.3 Return `payments` (empty array for old invoices) from `SaleController::show`; verify on a new split bill and on a pre-migration invoice
- [x] 2.4 Add `ReportController::payments` and route `GET /reports/payments?from=&to=` (completed sales only, plus "Not recorded" total); verify against the day-end scenario in the spec
- [x] 2.5 Update the README "Updating" section with the 009 upgrade steps (backup first, deploy `dist/` and `backend/` together, run 009); verify the steps read correctly against the design's Migration Plan

## 3. Web frontend (React)

- [x] 3.1 Add the payment section to the new invoice form in `Sales.jsx`: Cash row following the amount due until edited, Alt+P adds a row pre-filled with the remaining amount, mode/amount/reference fields, Paid/Remaining line, Ctrl+S blocked while Remaining is not 0; verify an all-cash bill still saves with scan, Enter, Ctrl+S only
- [x] 3.2 Add "Cash received" with the change shown (not sent to the API); verify 1,000 received on 800 cash shows 200 change and the saved payment is 800
- [x] 3.3 Show payments on the invoice view and in `InvoicePrint.jsx` (80 mm and A4), with "Payment not recorded" for old invoices; verify by printing a split bill and an old bill
- [x] 3.4 Add the payment summary to `Reports.jsx`; verify totals match the API for a test day
- [x] 3.5 Rebuild `frontend/dist`; verify the built app loads from XAMPP and saves a split bill end to end

## 4. Desktop server (Python/SQLite)

- [x] 4.1 Add a versioned migration runner to `app/db.py` using the existing `schema_version` table (new database: `schema.sql` at the latest version; existing database: apply pending migrations in order inside transactions, backup before the first one); verify with a test that upgrades a database created from the old schema
- [x] 4.2 Add `sale_payments` (TEXT mode with CHECK, amount > 0) to `app/schema.sql` and as migration 2; verify `tests/test_api.py` passes on a fresh and on an upgraded database
- [x] 4.3 Port payment validation and saving into `routes/sales.py` inside the existing `BEGIN IMMEDIATE` transaction, and return `payments` from the sale detail; verify with new tests for single, split, short, excess, unknown mode, no payments, and exchange credit covering the full bill
- [x] 4.4 Add `GET /reports/payments` to `routes/stock.py`; verify with a test matching the day-end scenario (cancelled bill excluded, old bills under "Not recorded")
- [x] 4.5 Add `sale_payments` after `sales` in `tools/import_mysql.py` `TABLES`; verify an import from a MySQL database with 009 applied copies the payment rows with their ids

## Workflow follow-up

Manual checks, moved out of tracked tasks because they could not be run on the development PC (Smart App Control
blocks locally built programs, and no copy of the client's database was available). Do them before or during
deployment.

**Client database (was 1.3, 6.1)**
- Restore a copy of the client's real database into a separate test database, apply 009, and check that invoice
  counts, totals and a few opened invoices match the values from before the migration.
- Rehearse the full web client upgrade from the design's Migration Plan on that copy: backup, deploy, 009, smoke test,
  rollback. Check that old invoices and reports are unchanged and that the rollback restores the previous working state.

**Desktop app (was 5.1–5.5).** The code is written, `flutter analyze` is clean, and `flutter build windows --release`
succeeds. It has not been run.
- Billing screen (`screens/sales_screen.dart`): an all-cash bill saves with scan, Enter, Ctrl+S only; Alt+P adds a row
  with the remaining amount; save is blocked while Paid ≠ due.
- Cash received: 1,000 received on 800 cash shows 200 change, and the saved payment is 800.
- Print (`print/documents.dart`): a split bill shows "Paid by" on the 80 mm receipt and the A4 PDF; an old bill shows
  "Payment not recorded".
- Reports (`screens/reports_screen.dart`): Payments tab totals match `GET /reports/payments` for a test day.
- Run `flutter test` (includes `test/payments_test.dart`), build the server with `server\build.ps1`, and bill from the
  built app against the built server.

**Cross-check (was 6.2)**
- Enter the same split bill in web and desktop; both give the same payments, print and report totals.

**Release**
- Deploy to the client following the Migration Plan once the client database checks pass.
- Archive the change after deployment is confirmed.
