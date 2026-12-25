# Spec Delta

## Purpose

Ties use of the desktop version to a paid annual maintenance contract: an activation key licenses one shop (by GSTIN)
for one year, and the software moves through warning and grace periods to read-only mode when the AMC is not renewed,
without ever blocking access to the shop's existing records.

## ADDED Requirements

### Requirement: Activation key is issued only by the vendor
The system SHALL accept only activation keys signed with the vendor's private key. The desktop server SHALL contain only
the matching public key, so a key can be checked but not created from the installed software.

#### Scenario: Genuine key accepted
- **WHEN** an Admin enters a key issued by the vendor tool for this shop's GSTIN
- **THEN** the key is saved and the licence shows as active until the key's expiry date

#### Scenario: Altered key rejected
- **WHEN** an Admin enters a key whose expiry date or GSTIN was edited after it was issued
- **THEN** the key is rejected as invalid and the current licence state is unchanged

#### Scenario: Key from another product or garbage text
- **WHEN** an Admin enters text that is not a correctly signed key
- **THEN** the key is rejected as invalid and nothing is saved

### Requirement: Key is bound to the shop's GSTIN
The system SHALL accept a key only when its GSTIN matches the GSTIN in Company Settings, compared case-insensitively.
A mismatch message SHALL name both GSTINs.

#### Scenario: Key for a different GSTIN
- **WHEN** an Admin enters a valid key issued for GSTIN 33ABCDE1234F1Z5 and Company Settings has 33ABCDF1234F1Z5
- **THEN** the key is rejected with a message stating the key's GSTIN and the Settings GSTIN

#### Scenario: Shop has no GSTIN set
- **WHEN** an Admin enters a key and Company Settings has no GSTIN
- **THEN** the key is rejected with a message asking for the GSTIN to be entered in Company Settings first

### Requirement: Key is valid for one year from its issue date
A key SHALL carry its issue date and an expiry date one year later. The licence is valid through the expiry date. A key
SHALL NOT be accepted if it would shorten the licence already installed.

#### Scenario: Renewal continues from the previous expiry
- **WHEN** a shop licensed until 2027-12-24 enters a renewal key issued on 2027-12-01 with expiry 2028-12-24
- **THEN** the licence shows as valid until 2028-12-24

#### Scenario: Older key cannot replace a newer one
- **WHEN** a shop licensed until 2028-12-24 enters a key expiring 2027-12-24
- **THEN** the key is rejected and the licence stays valid until 2028-12-24

### Requirement: Licence states follow a fixed timeline
The system SHALL report exactly one licence state, calculated from today's date: trial, active, expiring (the last 30
days up to and including the expiry date), grace (the 15 days after expiry) or read-only.

#### Scenario: Expiring
- **WHEN** today is 20 days before the expiry date
- **THEN** the state is expiring, with 20 days left

#### Scenario: Grace
- **WHEN** today is 5 days after the expiry date
- **THEN** the state is grace, with 10 days of billing left

#### Scenario: Read-only
- **WHEN** today is 16 days after the expiry date
- **THEN** the state is read-only

### Requirement: Trial on a new installation
A server with no key installed SHALL run a 15-day trial counted from its first start, with full use, then become
read-only. Installing a valid key ends the trial.

#### Scenario: Trial running
- **WHEN** a new server has been running for 3 days with no key
- **THEN** the state is trial, with 12 days left, and all actions are allowed

#### Scenario: Trial ended
- **WHEN** a server without a key reaches day 16 since its first start
- **THEN** the state is read-only

### Requirement: Read-only mode keeps records available
In read-only state the system SHALL refuse every request that saves, edits or cancels data with a message saying the AMC
has expired. It SHALL still allow login, password change, viewing, printing, reports, CSV export, backups and installing
a key.

#### Scenario: Bill refused
- **WHEN** a cashier tries to save a bill in read-only state
- **THEN** the bill is not saved and the message says the AMC has expired and asks to contact the vendor

#### Scenario: Old bill still printable
- **WHEN** a user opens and prints an existing invoice in read-only state
- **THEN** the invoice opens and prints normally

#### Scenario: Renewing restores full use
- **WHEN** an Admin installs a valid renewal key while read-only
- **THEN** the state becomes active and saving bills works again at once, without restarting the server

### Requirement: GSTIN is locked while licensed
While a key is installed, the system SHALL refuse changes to the GSTIN in Company Settings. Other Company Settings
SHALL remain editable.

#### Scenario: GSTIN edit refused
- **WHEN** an Admin changes the GSTIN in Company Settings while a key is installed
- **THEN** the change is refused with a message to ask the vendor for an updated key, and other changed settings in the same request are not saved

#### Scenario: Other settings editable
- **WHEN** an Admin changes the shop phone number while a key is installed
- **THEN** the change is saved

#### Scenario: GSTIN changed with a new key
- **WHEN** the vendor issues a key for the shop's new GSTIN with the same expiry date, and an Admin installs it together with the new GSTIN
- **THEN** the GSTIN is updated and the licence remains valid until the same expiry date

### Requirement: Turning the clock back is detected
The system SHALL remember the latest date it has seen. If today's date is more than one day earlier than that date, it
SHALL treat the licence as read-only and say the PC date looks wrong, until the PC date is corrected.

#### Scenario: Clock turned back
- **WHEN** the server has seen 2028-01-10 and the PC clock is then set to 2027-12-01
- **THEN** the state is read-only with a message that the PC date looks wrong

#### Scenario: Clock corrected
- **WHEN** the PC date is set back to the real date, on or after the latest date seen
- **THEN** the licence state is calculated normally again

### Requirement: Licence status is visible to users
The system SHALL show the licence state and expiry date in Settings. All users SHALL see a banner while expiring, in
grace, read-only or trial. Only Admins SHALL be able to install a key.

#### Scenario: Expiring banner
- **WHEN** any user is signed in and the licence is expiring with 12 days left
- **THEN** a banner shows that the AMC expires in 12 days

#### Scenario: Non-admin cannot install a key
- **WHEN** a Staff or Manager user tries to install a key
- **THEN** the request is refused as forbidden
