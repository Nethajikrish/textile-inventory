# Tasks

## 1. Web database (MySQL)

- [x] 1.1 Add `database/migrations/009_sale_payments.sql` creating `sale_payments` (`CREATE TABLE IF NOT EXISTS`, FK to `sales` with cascade, `sale_id` index); verify by running it twice on a local copy of the database without error, then `SHOW CREATE TABLE sale_payments`
- [x] 1.2 Add the same table to `database/schema.sql`; verify a fresh import into an empty database succeeds
- [ ] 1.3 Restore a copy of the client's real database locally, apply 009, and verify invoice counts, totals and a few opened invoices match the values from before the migration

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
- [x] 4.2 Add `sale_payments` (TEXT mode with CHECK, amount > 0) to `app/schema.sql` and as migration 1; verify `tests/test_api.py` passes on a fresh and on an upgraded database
- [x] 4.3 Port payment validation and saving into `routes/sales.py` inside the existing `BEGIN IMMEDIATE` transaction, and return `payments` from the sale detail; verify with new tests for single, split, short, excess, unknown mode, no payments, and exchange credit covering the full bill
- [x] 4.4 Add `GET /reports/payments` to `routes/stock.py`; verify with a test matching the day-end scenario (cancelled bill excluded, old bills under "Not recorded")
- [x] 4.5 Add `sale_payments` after `sales` in `tools/import_mysql.py` `TABLES`; verify an import from a MySQL database with 009 applied copies the payment rows with their ids

## 5. Desktop app (Flutter)

- [ ] 5.1 Add the payment section to `screens/sales_screen.dart` with the same behavior as the web (pre-filled Cash, Alt+P, Paid/Remaining, save blocked); verify an all-cash bill saves with scan, Enter, Ctrl+S only
- [ ] 5.2 Add "Cash received" and the change display; verify the same example as 3.2
- [ ] 5.3 Show payments in `print/documents.dart` (80 mm and A4/PDF), with "Payment not recorded" for old bills; verify by printing a split bill to PDF
- [ ] 5.4 Add the payment summary to `screens/reports_screen.dart`; verify totals match the server endpoint
- [ ] 5.5 Run `flutter build windows --release` and `server\build.ps1`; verify both builds succeed and the app bills against the built server

## 6. Integration checks

- [ ] 6.1 Rehearse the full web client upgrade from the design's Migration Plan on a restored copy of the client's data (backup, deploy, 009, smoke test, rollback); verify old invoices and reports are unchanged and the rollback brings back the previous working state
- [ ] 6.2 Enter the same split bill in web and desktop; verify both produce the same payments, print and report totals

## Workflow follow-up

- Deploy to the client following the Migration Plan once 6.1 passes.
- Archive the change after deployment is confirmed.
