# Textile Inventory POS (Windows desktop)

The Textile Inventory app rebuilt as a Windows desktop POS:

| Part | Folder | What it is |
|---|---|---|
| Server | `server/` | Python (FastAPI) + SQLite. Runs on the **main PC**; holds the one shared database. |
| App | `app/` | Flutter Windows app. Installed on **every PC** (main PC and billing counters). |

The business rules are a line-by-line port of the PHP backend: GST-inclusive billing with CGST/SGST split and rupee
rounding, per-line and bill discounts, the stock ledger (overselling blocked), purchases and receiving,
quotations → PO / bill, 7-day refund/exchange returns, exchange credit, roles (Admin / Manager / Staff), reports.
The REST API keeps the same paths and `{success, message, data}` replies.

```
 Counter PC ─┐
 Counter PC ─┼── LAN ──► Main PC: TextileServer.exe (port 8765) ──► C:\ProgramData\TextileInventoryPOS\
 Main PC   ──┘                                                       textile_inventory.db, uploads\, backups\
```

## Main PC: install the server

1. Build it once (on a PC with Python 3.12+): `powershell -ExecutionPolicy Bypass -File server\build.ps1`
   → `server\dist\TextileServer\` (about 33 MB, no Python needed to run it).
2. Copy that folder to the main PC, e.g. `C:\TextilePOS\Server\`.
3. **Move your existing data** (one time, while XAMPP's MySQL is running):
   ```
   TextileServer.exe --import-mysql --uploads D:\XAMPPN\htdocs\textile-inventory\backend\uploads
   ```
   Copies every table with the same ids, plus product images. Add `--mysql-password ...` if MySQL has one.
   It refuses to run once the new database has bills.
4. In an **Administrator** PowerShell in that folder: `powershell -ExecutionPolicy Bypass -File install-server.ps1`
   It starts the server at every Windows start-up (as SYSTEM, restarted if it stops), opens TCP 8765 in the firewall
   for private networks, and prints the address the counters use, e.g. `192.168.1.10:8765`.
   Give the main PC a fixed IP in the router so this address doesn't change.

A fresh database (no import) starts with `admin@textile.local` / `Admin@123`. Change it after the first login.

## Every PC: the app

Building the Windows app needs, once, on the build PC:
- Visual Studio 2022 (Community or Build Tools) with the **Desktop development with C++** workload
- Windows **Developer Mode** on (Settings → System → For developers), which Flutter plugins need

```
cd app
flutter build windows --release
```
Copy `app\build\windows\x64\runner\Release\` (the whole folder) to each PC and create a desktop shortcut to
`textile_pos.exe`. On first start it asks for the server address: `localhost:8765` on the main PC, the main PC's
address on the counters.

## Billing at the counter

- The cursor sits in **Scan barcode or search product**. A scan adds the item with qty 1; scanning it again makes it 2.
- Enter in a qty / price / discount box jumps back to scanning. **Alt+N** goes to the scan box, **Ctrl+S** saves.
- After saving, the bill opens for printing: **80 mm receipt** or **A4 / PDF**, Original or Duplicate.
  The choice is remembered per PC. Print uses the normal Windows printer dialog; the PDF button saves a copy.
- Each PC remembers its billing counter.

## Backups

The server backs up every day at 21:00 (or at the next start if the PC was off), into
`C:\ProgramData\TextileInventoryPOS\backups`. It keeps the last 30 backups plus the first of each month for 12 months.
Each backup is checked (SQLite integrity check) before it is kept. Admins can also press **Back up now** in
Company Settings.

To restore: stop the server (`Stop-ScheduledTask 'Textile Inventory POS Server'`), then run
`TextileServer.exe --restore <backup>.zip`. It takes a safety backup of the current data first. Then start the server again.

Settings live in `C:\ProgramData\TextileInventoryPOS\config.json` (port, backup folder and time, how many to keep).
Restart the server after editing it. Pointing `backup_dir` at a pen drive or a Google Drive / OneDrive folder gives
an off-PC copy.

## Development

```
cd server
python -m venv .venv && .venv\Scripts\pip install -r requirements.txt pytest httpx
.venv\Scripts\python run.py              # API on :8765, docs at http://localhost:8765/api/docs
.venv\Scripts\python -m pytest tests -q  # end-to-end tests on a throwaway database

cd app
flutter test                             # bill maths + printed bills/stickers
flutter run -d windows
```
Set `TEXTILE_POS_DATA` to use a different data folder (the tests do this).
