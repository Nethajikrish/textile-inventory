# Vendor licence tool (never ship this folder)

`licence_tool.py` issues the yearly AMC activation keys for the desktop version. A key is tied to one shop's GSTIN and
signed with **your private key**; the server only holds the matching public key, so nobody can make keys from an
installed copy.

Requires Python 3.11+ with `cryptography` (the server's venv already has it):

```powershell
cd pos-desktop
$py = '.\server\.venv\Scripts\python.exe'
```

## One-time setup

```powershell
& $py vendor-tools\licence_tool.py init
```

This writes `vendor-tools\private.pem` and prints a `PUBLIC_KEY = '...'` line. Paste that line into
`server\app\licence.py` (replacing the empty `PUBLIC_KEY`), then build with `build-all.ps1`.

**Back up `private.pem` straight away: keep two offline copies** (for example a pen drive kept at home and a password
manager entry).
- If you lose it, you can't renew any customer. The only fix is a new key pair plus a new server build installed at every shop.
- If it leaks, anyone can make keys.
- Never put it in a shared, cloud-synced or project folder, and never email it.
- The tool refuses to use a key stored inside `server`, `app`, `client-installer` or `packages`, and `server\build.ps1`
  fails if a `.pem` file ends up in the built package.

`private.pem` and `issued_keys.csv` are git-ignored.

## Issuing keys

| Situation | Command | Expiry |
|---|---|---|
| New shop | `& $py vendor-tools\licence_tool.py issue --gstin 33ABCDE1234F1Z5 --shop "Sri Textiles"` | one year from today, less a day |
| Renewal | `... issue --gstin 33ABCDE1234F1Z5 --shop "Sri Textiles" --from 2027-12-24` | one year after the current expiry (pass the expiry shown in their Settings) |
| GSTIN changed | `... issue --gstin 33NEWGS1234F1Z5 --shop "Sri Textiles" --until 2027-12-24` | the same expiry date, new GSTIN (free) |
| Check a key | `... verify TXL1.eyJ...` | prints the shop, GSTIN, dates and key id |

The key is printed as one long line starting `TXL1.`. Send it by WhatsApp or email. In the app the shop's Admin goes
to **Settings → Licence → Paste activation key**. It works offline and takes effect at once.

For a GSTIN change, the Admin enters the new GSTIN in the key box's GSTIN field together with the new key. The GSTIN
in Company Settings is locked while a key is installed.

Every issued key is appended to `issued_keys.csv` (key id, GSTIN, shop, dates, key), and the key id is shown in the
shop's Settings. Back this file up with the private key.

## What the shop sees

| When | State | Effect |
|---|---|---|
| No key yet, first 15 days | Trial | Full use, amber banner |
| More than 30 days before expiry | Active | No banner |
| Last 30 days | Expiring | Amber banner for every user |
| 15 days after expiry | Grace | Red banner; billing still works |
| After that, or trial over | Read-only | No saving or editing; viewing, printing, reports, CSV export and backups still work |
| PC clock turned back more than a day | Read-only | "PC date looks wrong"; fixing the date restores it |
