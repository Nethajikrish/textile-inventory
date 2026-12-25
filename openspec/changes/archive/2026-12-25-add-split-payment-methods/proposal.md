# Proposal

## Why

Invoices record what was sold but not how the customer paid, so the shop cannot reconcile the cash drawer or UPI/card
receipts at day end. Customers often pay one bill partly in cash and partly by UPI or card, so a single "payment mode"
field is not enough. The web version is already in use at a client with live sales data, so the change must be
purely additive and leave existing invoices untouched.

## What Changes

- Every new invoice records one or more payments (mode, amount, optional reference), in both the web and desktop versions.
- Supported modes: Cash, UPI, Card, Bank transfer (a fixed list).
- A bill can be saved only when its payments add up exactly to the amount due (`total_amount - exchange_credit`).
  Exchange credit is not a payment.
- The billing screen starts with one Cash payment pre-filled with the full amount due, so an all-cash bill saves as
  quickly as today. Cashiers can add more payment rows, and each new row is pre-filled with the remaining amount.
- An optional "cash received" field shows the change to give back. It is not stored.
- Invoice view and print (80 mm and A4) show the payment breakdown.
- A new report shows payment totals by mode over a date range, counting completed bills only.
- Invoices saved before this change have no payment rows and are shown as "Payment not recorded". No existing data
  is modified or backfilled.
- The desktop server gains a versioned schema migration step, so existing SQLite databases are upgraded on start-up.
  Until now, `schema.sql` was applied only to a brand-new database.

Out of scope: credit / pay-later sales and customer balances, recording how refunds were paid out, editing payments
after a bill is saved (a mistake is fixed by cancelling the bill and entering it again, as today), and configurable
payment modes.

## Capabilities

### New Capabilities
- `sales-payments`: how a sales invoice's payments are recorded, validated, displayed, printed and reported,
  including how invoices that have no recorded payments are handled.

### Modified Capabilities
<!-- None: the project has no existing specs yet. -->

## Impact

- **Database (web, MySQL)**: new migration `database/migrations/009_sale_payments.sql` that creates the `sale_payments`
  table, and the same table added to `database/schema.sql`. The existing `sales` table is unchanged.
- **Backend (PHP)**: `SaleController` (store validates and saves payments in the existing transaction; show returns them),
  `ReportController` (payment-mode summary), route in `backend/api/index.php`.
- **Frontend (React)**: `Sales.jsx` (payment entry on the new invoice form), `InvoicePrint.jsx`, `Reports.jsx`.
- **Desktop server (Python/SQLite)**: `app/schema.sql`, `app/db.py` (migration runner), `routes/sales.py`,
  `routes/stock.py` (reports), `tests/test_api.py`. `tools/import_mysql.py` picks up the new table.
- **Desktop app (Flutter)**: `screens/sales_screen.dart`, `print/documents.dart`, `screens/reports_screen.dart`.
- **API**: `POST /sales` takes a new required `payments` array. Older clients that do not send it are rejected, so the
  web frontend and backend must be deployed together.
- **Client upgrade**: back up the client's database before deploying, then run migration 009. Test the migration first on
  a restored copy of the client's real data.
