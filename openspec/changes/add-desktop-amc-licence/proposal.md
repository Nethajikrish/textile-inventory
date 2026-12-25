# Proposal

## Why

The desktop version is sold to shops with an annual maintenance contract (AMC). Nothing in the software currently
records or enforces whether the AMC is paid, so an unpaid shop keeps full use indefinitely. Customers usually have
no internet at the counter, and the server ships as a PyInstaller exe that can be decompiled, so a shared secret
built into the program would let anyone create keys.

## What Changes

- The desktop server holds an activation key that licenses one shop, identified by its GSTIN, for one AMC year. The key
  is signed with the vendor's private key (Ed25519). The server contains only the public key, so it can check keys but
  never create them.
- A key carries the shop's GSTIN, the issue date and the expiry date (one year from issue). It also has an optional
  counter limit, reserved for later and not enforced in this change. A renewal key's year starts from the previous expiry
  date.
- Licence states: **trial** (15 days from first start, no key), **active**, **expiring** (last 30 days), **grace**
  (15 days after expiry; billing still works) and **read-only**.
- In **read-only**, every action that saves, edits or cancels data is refused. Login, password change, viewing,
  printing, reports, CSV export, backups and entering a new key keep working, so the shop never loses access to its
  records.
- The GSTIN in Company Settings is locked while a key is installed. Changing it needs a new key from the vendor (same
  expiry date, no charge).
- Turning the PC clock back is detected: the server remembers the latest date it has seen.
- Every app screen shows the licence status. Banners appear while expiring, in grace, read-only or in trial, and Settings
  gets a Licence section where an Admin pastes a key.
- A vendor-only command-line tool creates the key pair once, issues keys, and keeps a log of every key issued. It is never
  shipped to customers.

Out of scope: the web (PHP) version, enforcing a counter or PC limit, online activation or renewal reminders, and payment
collection.

## Capabilities

### New Capabilities
- `desktop-licence`: activation keys for the desktop version: key validity and binding, licence states and their
  timeline, what read-only mode allows, GSTIN locking, clock-tamper detection, and how the status is shown to users.

### Modified Capabilities
<!-- None: sales-payments behavior is unchanged; read-only mode refuses saving a bill but does not change payment rules. -->

## Impact

- **Desktop server (Python):** a new licence module (key verification, state calculation, last-seen date). All 22
  routes that save, edit or cancel data get a check that refuses them in read-only. New endpoints read the licence status
  and install a key. The GSTIN edit in `routes/users.py` (Company Settings) is refused while a key is installed.
  `schema.sql` gets a migration 3 for licence storage, using the `schema_version` runner. Adds the `cryptography`
  dependency (`requirements.txt`, PyInstaller spec).
- **Desktop app (Flutter):** a status banner in the app shell, a Licence section in `settings_screen.dart`, the GSTIN field
  locked when licensed, and clear messages when an action is refused for read-only.
- **Vendor tool (new, not shipped):** `pos-desktop/vendor-tools/` creates the key pair, issues keys and keeps a log. The
  private key must be backed up; losing it means no customer can be renewed.
- **Existing installs:** none at customers yet. The installed test server on the development PC starts a trial when
  upgraded.
- **API:** routes that save data can now return a new "read-only licence" error. Clients show the server's message.
