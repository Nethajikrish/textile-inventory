# Tasks

## 1. Vendor key tool

- [x] 1.1 Create `pos-desktop/vendor-tools/licence_tool.py` with `init` (create the Ed25519 key pair into `private.pem`, print the public key and a backup reminder), `issue --gstin --shop [--from]` (write a `TXL1.` key, one year from `--from` or today, and append to `issued_keys.csv`) and `verify <key>`; verify by issuing a key and verifying it, and by checking that `verify` rejects a key with one character changed
- [x] 1.2 Add `private.pem` and `issued_keys.csv` to `.gitignore`, and make the tool refuse to run with `private.pem` inside `pos-desktop/server`; verify `git status` does not list them after `init`
- [x] 1.3 Document the tool (key backup: two offline copies; issue, renew and GSTIN-change commands) in `pos-desktop/vendor-tools/README.md`; verify the commands run as written

## 2. Server: licence core

- [x] 2.1 Add `cryptography` to `server/requirements.txt` and the PyInstaller spec; verify `import cryptography` works in the venv and `build.ps1` still builds
- [x] 2.2 Add migration 3 (`licence` table: key, first_start, last_seen; both dates set to today) to `db.MIGRATIONS` and `schema.sql` (version 3); verify with a test that a version-2 database upgrades and a new database starts at version 3 with a trial
- [x] 2.3 Create `app/licence.py`: parse and verify a `TXL1.` key with the built-in public key, and a pure `state(today, row)` function implementing the timeline (trial, active, expiring, grace, read-only, clock turned back); verify with unit tests using fixed dates for every spec scenario of the timeline, trial and clock requirements, and for altered or garbage keys

## 3. Server: enforcement and API

- [x] 3.1 Add the read-only middleware (refuse POST/PUT/DELETE with 402 and the AMC message unless on the allow-list; 60-second state cache cleared on key install); verify with tests that in read-only a bill, a purchase and a product edit get 402, while login, password change, backup, key install and every GET still work
- [x] 3.2 Add `GET /api/licence` (any user) and `POST /api/licence` (Admin; signature, GSTIN match, never shortens the licence; optional `gstin` to change GSTIN together with a matching key), and add `licence_state` to `/api/ping`; verify with tests for genuine, altered, wrong-GSTIN, no-GSTIN, older-key, non-admin, and renewal while read-only restoring billing without a restart
- [x] 3.3 Lock GSTIN in `PUT /settings` (`routes/users.py`) while a key is installed; verify with tests that a GSTIN change is refused with nothing saved, that another setting saves, and that a GSTIN change through `POST /api/licence` with a matching key works
- [x] 3.4 Make `build.ps1` fail if any `private.pem` is in `dist/`; verify by placing a dummy file and running the check

## 4. Desktop app (Flutter)

- [x] 4.1 Add a licence banner to the shell (amber for trial and expiring, red for grace and read-only), loaded at login and every 15 minutes from `GET /api/licence`; verify `flutter analyze` is clean and the banner shows for each state against a test server
- [x] 4.2 Add a Licence section to `settings_screen.dart` (state, expiry, GSTIN, key id; "Paste activation key" for Admins only) and make the GSTIN field read-only with a note when licensed; verify installing a key from the app changes the banner at once
- [x] 4.3 Check that a 402 refusal shows the server's message in the existing error banner on the sales, purchases and products screens; verify by trying to save a bill in read-only

## 5. Integration checks

- [x] 5.1 End to end with the vendor tool and a test server: trial, install key, set the clock to the expiring, grace and read-only dates, renew with `--from`, change GSTIN with a new key; verify each state, the banners, and that billing is blocked and restored as specified
- [x] 5.2 Build the server package and confirm with `build.ps1` that no private key ships and that a key issued by the tool is accepted by the built server

## Workflow follow-up

- Run `licence_tool.py init` once on the vendor PC, back up `private.pem` (two offline copies), and paste the public key into `app/licence.py` before the first customer build.
- Archive the change after the first customer is activated.
