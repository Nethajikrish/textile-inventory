# sales-payments Specification

## Purpose

Records how the customer paid for each sales invoice, including bills split across several payment modes, so the shop
can reconcile cash, UPI, card and bank receipts. The behavior is the same in the web and desktop versions.

## Requirements

### Requirement: Invoice records one or more payments
The system SHALL store, with every new sales invoice, one or more payments. Each payment has a mode, a positive
amount and an optional reference. Payments are saved atomically with the invoice.

#### Scenario: Single cash payment
- **WHEN** a cashier saves a bill with amount due 1,250.00 and one Cash payment of 1,250.00
- **THEN** the invoice is saved with exactly one payment: Cash, 1,250.00

#### Scenario: Split payment
- **WHEN** a cashier saves a bill with amount due 5,200.00, paid as Cash 2,000.00 and UPI 3,200.00 with reference "4521"
- **THEN** the invoice is saved with two payments, and the UPI payment keeps the reference "4521"

#### Scenario: Save fails part-way
- **WHEN** saving an invoice fails after validation (for example, a database error)
- **THEN** neither the invoice nor any of its payments is stored

### Requirement: Supported payment modes
The system SHALL accept only these payment modes: Cash, UPI, Card, Bank transfer.

#### Scenario: Unknown mode rejected
- **WHEN** a bill is submitted with a payment whose mode is not one of the supported modes
- **THEN** the bill is rejected with a validation error and nothing is saved

### Requirement: Payments must equal the amount due
The system SHALL save a new invoice only when the sum of its payments equals the amount due (total amount minus any
exchange credit applied), to the paisa. Exchange credit is not recorded as a payment.

#### Scenario: Payments short of amount due
- **WHEN** a bill with amount due 5,200.00 is submitted with payments totalling 5,000.00
- **THEN** the bill is rejected with a message stating the 200.00 still to be paid, and nothing is saved

#### Scenario: Payments exceed amount due
- **WHEN** a bill with amount due 5,200.00 is submitted with payments totalling 5,300.00
- **THEN** the bill is rejected with a validation error and nothing is saved

#### Scenario: No payments
- **WHEN** a bill is submitted without any payments
- **THEN** the bill is rejected with a validation error and nothing is saved

#### Scenario: Exchange credit reduces amount due
- **WHEN** a bill totalling 3,000.00 uses 1,000.00 of exchange credit and is paid with Cash 2,000.00
- **THEN** the invoice is saved with one payment, Cash 2,000.00

#### Scenario: Exchange credit covers the whole bill
- **WHEN** a bill's exchange credit equals its total amount, so the amount due is 0.00
- **THEN** the invoice is saved with no payments

### Requirement: Fast payment entry on the billing screen
The billing screen SHALL start with one Cash payment pre-filled with the full amount due, kept in step with the bill
until the cashier edits it, so an all-cash bill needs no extra input.

#### Scenario: All-cash bill
- **WHEN** a cashier scans items and saves without touching the payment section
- **THEN** the bill is saved with one Cash payment equal to the amount due

#### Scenario: Adding a second payment
- **WHEN** a cashier changes the Cash amount to 2,000.00 on a 5,200.00 bill and adds another payment
- **THEN** the new payment row is pre-filled with the remaining 3,200.00

#### Scenario: Remaining amount shown
- **WHEN** the payments do not add up to the amount due
- **THEN** the screen shows the remaining or excess amount, and saving is blocked with that message

### Requirement: Change to return for cash payments
The billing screen SHALL let the cashier enter the cash received and SHALL show the change to give back. The cash
received and the change are not stored.

#### Scenario: Change calculated
- **WHEN** the Cash payment is 800.00 and the cashier enters 1,000.00 as cash received
- **THEN** the screen shows 200.00 change to give back, and the saved Cash payment is 800.00

### Requirement: Payments shown on invoice view and print
The system SHALL show each invoice's payments (mode, amount and reference, if any) on the invoice view, the 80 mm
receipt and the A4 / PDF invoice.

#### Scenario: Split payment printed
- **WHEN** an invoice paid with Cash 2,000.00 and UPI 3,200.00 is printed
- **THEN** the print lists both payments with their amounts

### Requirement: Invoices without recorded payments
The system SHALL keep invoices that have no payment rows, including all invoices saved before this feature, unchanged,
and SHALL show them as "Payment not recorded" wherever payments are displayed.

#### Scenario: Old invoice opened
- **WHEN** a user opens or prints an invoice saved before payment methods existed
- **THEN** the invoice shows "Payment not recorded", and its other details and totals are unchanged

#### Scenario: Upgrade leaves existing data intact
- **WHEN** an existing installation is upgraded to this version
- **THEN** all existing invoices, items, returns and stock records keep their values, and no payment rows are created for them

### Requirement: Payment-mode summary report
The system SHALL provide a report of payment totals per mode for a date range, counting only completed (not
cancelled) invoices. It SHALL show invoices without recorded payments as a separate "Not recorded" line.

#### Scenario: Day-end summary
- **WHEN** a manager runs the payment summary for one day with two completed bills (Cash 2,000 + UPI 3,200, and Cash 1,250) and one cancelled bill
- **THEN** the report shows Cash 3,250.00 and UPI 3,200.00, and excludes the cancelled bill

#### Scenario: Range includes older invoices
- **WHEN** the date range includes invoices saved before payment methods existed
- **THEN** their amount due is totalled under "Not recorded"

### Requirement: Payments are not editable after saving
The system SHALL NOT allow a saved invoice's payments to be changed. To correct a payment, the user cancels the invoice
and enters it again.

#### Scenario: Correcting a payment mistake
- **WHEN** a user needs to change the payment mode of a saved invoice
- **THEN** no edit option is offered; the user cancels the invoice and creates a new one
