# Design

## Context

See proposal.md for why. Constraints from the code:

- One FastAPI server on the main PC (`pos-desktop/server`) serves every counter over the LAN. The Flutter app on each PC
  only calls its API, so the server is the single place to enforce the licence.
- The server ships as a PyInstaller exe. Python bytecode in it can be decompiled, so nothing secret can live in the
  shipped program.
- SQLite with the `schema_version` migration runner added in the payments change (`db.MIGRATIONS`, currently version 2).
- Company Settings (including `gstin`) are a key/value table, saved by `PUT /settings` in `routes/users.py`.
- 22 routes save, edit or cancel data, spread over the route modules and `main.py`. Roles are Admin, Manager and Staff.
- Shops often have no internet, so activation must work fully offline.

## Goals / Non-Goals

**Goals:**
- Keys can only be created by the vendor, and editing a key invalidates it.
- One check point on the server, so a new route can't forget the check: refuse unless allowed (deny by default).
- The shop never loses access to its existing data.

**Non-Goals:**
- Protection against someone patching the exe. No offline licence check can stop that. This design stops key sharing,
  key editing and clock tricks.
- Counter or PC limits (the key format reserves `max_counters`, but nothing enforces it).
- The web version.

## Decisions

### 1. Ed25519 signatures, not a shared secret (HMAC)
The vendor tool signs the key data with an Ed25519 private key, and the server checks it with the public key compiled
into the server. Library: `cryptography` (already widely used; PyInstaller bundles it).
- Alternative considered: HMAC with a shared secret. This was rejected because the secret would ship inside every exe,
  and one decompiled copy would let anyone create keys.
- Alternative considered: RSA. It works too, but its signatures are four times longer (keys pasted by hand get unwieldy)
  and it needs more care to use safely.

### 2. Key format
```
TXL1.<base64url(payload JSON)>.<base64url(signature)>

payload = {"v":1, "gstin":"33ABCDE1234F1Z5", "shop":"Sri Textiles",
           "issued":"2026-12-25", "valid_until":"2027-12-24", "max_counters":null, "key_id":"K-2026-0007"}
```
- About 300 characters. It is sent by WhatsApp or email and pasted, never typed.
- The `TXL1.` prefix lets the format change later.
- The signature covers the exact payload bytes. Any edit makes it fail.
- `key_id` comes from the vendor log and shows in Settings, so support can identify the key.
- `max_counters` is reserved and not enforced.

### 3. Storage (migration 3)
```
licence (single row, id = 1)
  key            TEXT      installed key (NULL before activation)
  first_start    TEXT      date of first server start; the trial counts from here
  last_seen      TEXT      latest date the server has seen (clock-tamper check)
```
- Migration 3 creates the table and sets `first_start` = `last_seen` = today. Any database upgraded to this version
  starts its trial on the upgrade day.
- The key is re-verified every time it is read, rather than trusting a stored "valid" flag, so editing the database
  doesn't help.

### 4. State calculation (pure function, unit-tested)
```
today = date of the PC clock
if today < last_seen - 1 day      -> READ_ONLY ("PC date looks wrong")
last_seen = max(last_seen, today)  (saved at most once a day)
if no key (or the stored key fails verification):
    left = first_start + 15 days - today
    left > 0                      -> TRIAL (left days; the first start is day 1, day 16 is read-only)
    else                          -> READ_ONLY
else (key verified):
    key GSTIN != Settings GSTIN   -> READ_ONLY (the GSTIN is locked, so this only follows a direct database edit)
    left = valid_until - today
    left >= 30                    -> ACTIVE
    left >= 0                     -> EXPIRING (the last 30 days, up to and including the expiry date)
    left >= -15                   -> GRACE (15 + left billing days left)
    else                          -> READ_ONLY
```
It lives in a new `app/licence.py` as `state(today, row, gstin) -> LicenceState`, a pure function tested with fixed
dates. That makes every scenario in the spec a simple test. `current()` wraps it: it loads the row and the GSTIN,
moves `last_seen` forward, and caches the result.

### 5. Enforcement: a middleware that refuses unless allowed
A FastAPI middleware runs for every `/api` request. When the state is READ_ONLY and the method is POST, PUT or DELETE,
it refuses with HTTP 402 and `{"success": false, "message": "AMC expired on 24-12-2027. Billing and changes are paused;
records can still be viewed and printed. Contact your vendor to renew."}` unless the path is on a short allow-list:
```
POST /api/login, POST /api/me/password, POST /api/backups, POST /api/licence
```
- Refusing unless allowed means a route added later is blocked automatically. Forgetting a check can only make a route
  too strict, never let an unpaid shop save data.
- Alternative considered: a dependency on each write route. This was rejected because 22 places is easy to miss when new
  routes are added.
- The state is cached in memory for 60 seconds and cleared as soon as a key is installed, so renewing takes effect at
  once without a restart.
- 402 Payment Required lets the app tell this apart from validation errors (422) and permission errors (403).

### 6. GSTIN lock
`PUT /settings` refuses the whole request (422) if `gstin` differs from the stored value while a key is installed. To
change GSTIN, `POST /api/licence` accepts `{key, gstin?}`. If the new key's GSTIN equals the given `gstin`, the GSTIN
setting and the key are saved together in one transaction. This is the only way to change the GSTIN once licensed.

### 7. Licence API
- `GET /api/licence`, for any signed-in user: `{state, days_left, valid_until, gstin, shop, key_id, message}`.
- `POST /api/licence`, Admin only: verifies the signature, the GSTIN match and that the key doesn't shorten the current
  licence, saves the key, clears the cache, and returns the new status.
- `GET /api/ping` adds `licence_state` so the app can show the banner on its connect screen before login.

### 8. Flutter app
- **Shell banner** from `GET /api/licence`, refreshed at login and every 15 minutes: amber for expiring and trial, red
  for grace and read-only.
- **Settings → Licence:** shows the status, expiry, licensed GSTIN and key id, plus a "Paste activation key" box and
  an optional "New GSTIN" box (for a GSTIN change) for Admins. The GSTIN field is read-only with a note when licensed.
- **Refusals:** a 402 response shows the server's message in the existing error banner. No screen needs its own
  read-only logic.

### 9. Vendor tool (`pos-desktop/vendor-tools/licence_tool.py`, never packaged)
```
python licence_tool.py init                      # once: creates private.pem + prints the public key to paste into app/licence.py
python licence_tool.py issue --gstin 33... --shop "Sri Textiles" [--from 2027-12-24 | --until 2027-12-24]
                                                 # --from = current expiry, for renewals (the new year starts the day after)
                                                 # --until = exact expiry, for a GSTIN change; default = one year from today
python licence_tool.py verify <key>              # decode and check a key a customer sent
```
- Every issued key is appended to `issued_keys.csv` (key_id, gstin, shop, issued, valid_until, key).
- `private.pem` and `issued_keys.csv` are added to `.gitignore`. The tool refuses to run if `private.pem` sits inside a
  folder PyInstaller packages.
- `build.ps1` fails if the package holds a `private*` key file, an `issued_keys.csv`, or any `.pem`/`.key` file
  containing a private key.
- The tool imports the server's `app/licence.py` for the key format, so the two can't drift apart. It refuses to issue
  a key that has already expired.

## Risks / Trade-offs

- [The private key is lost] → No customer can ever be renewed. Mitigation: `init` prints a backup reminder, and the
  README says to keep two offline copies (pen drive plus a password manager). Recovery would mean shipping a new server
  build with a new public key to every shop.
- [The private key leaks] → Anyone can create keys. Mitigation: keep it off shared or cloud folders. Recovery is the
  same: a new key pair and a new build.
- [The exe is patched to skip the check] → Accepted. This is out of scope for an offline licence and matches the
  Non-Goals.
- [The PC clock or CMOS battery drifts backwards] → This would trigger read-only. Mitigation: one day of tolerance and
  a clear "PC date looks wrong" message. Correcting the date restores normal state with no vendor call.
- [A shop is read-only on a busy day] → Mitigation: 30 days of banners for every user, then 15 days of grace, and a
  renewal works instantly offline as soon as the key arrives by WhatsApp.
- [GSTIN typo at setup] → The key is rejected with both GSTINs shown, so it's caught at activation, not months later.
- [Trial reset by deleting the database] → That also deletes all their data, so it isn't a practical bypass once a
  shop is in real use.

## Migration Plan

- Ship the server with migration 3. Existing databases (only the vendor's own test install today) start a 15-day trial on
  upgrade.
- First customer install: set up the company (including GSTIN), import data, then the vendor issues a key for that
  GSTIN within the trial.
- Rollback: an older server build ignores the `licence` table, so going back to the previous version restores full use.
  Acceptable, since the vendor controls which builds are shipped.

## Open Questions

- Exact wording of the banners and the refusal message, and whether to show the vendor's phone number in them. This can
  be settled when writing the Flutter screens.
