-- Textile Inventory POS: SQLite schema (port of database/schema.sql, migrations 001-008 included).
-- Amounts are REAL and always rounded in Python like the PHP code did. Timestamps are local time.
PRAGMA foreign_keys = ON;

CREATE TABLE roles (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL UNIQUE COLLATE NOCASE
);

CREATE TABLE users (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  email TEXT NOT NULL UNIQUE COLLATE NOCASE,
  password_hash TEXT NOT NULL,
  role_id INTEGER NOT NULL REFERENCES roles(id),
  is_active INTEGER NOT NULL DEFAULT 1,
  created_at TEXT DEFAULT (datetime('now','localtime'))
);

CREATE TABLE categories (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE COLLATE NOCASE);
CREATE TABLE units (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE COLLATE NOCASE, short_name TEXT NOT NULL);
CREATE TABLE brands (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE COLLATE NOCASE);
CREATE TABLE counters (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE COLLATE NOCASE);

CREATE TABLE suppliers (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL COLLATE NOCASE,
  phone TEXT, email TEXT, gstin TEXT, address TEXT,
  created_at TEXT DEFAULT (datetime('now','localtime'))
);
CREATE INDEX idx_supplier_name ON suppliers(name);

CREATE TABLE customers (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL COLLATE NOCASE,
  phone TEXT, email TEXT, gstin TEXT, address TEXT,
  created_at TEXT DEFAULT (datetime('now','localtime'))
);
CREATE INDEX idx_customer_name ON customers(name);

CREATE TABLE products (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  sku TEXT NOT NULL UNIQUE COLLATE NOCASE,
  barcode TEXT NULL UNIQUE COLLATE NOCASE,
  name TEXT NOT NULL COLLATE NOCASE,
  brand TEXT, model TEXT,
  category_id INTEGER REFERENCES categories(id) ON DELETE SET NULL,
  unit_id INTEGER NOT NULL REFERENCES units(id),
  fabric_type TEXT, color TEXT, size TEXT,
  gsm INTEGER, width_inch REAL, lot_no TEXT,
  purchase_price REAL NOT NULL DEFAULT 0,
  mrp REAL NOT NULL DEFAULT 0,
  discount_type TEXT NOT NULL DEFAULT 'percent' CHECK (discount_type IN ('percent','amount')),
  discount_value REAL NOT NULL DEFAULT 0,
  selling_price REAL NOT NULL DEFAULT 0,  -- MRP - discount, GST inclusive
  gst_percent REAL NOT NULL DEFAULT 5,
  stock_qty REAL NOT NULL DEFAULT 0,
  min_stock REAL NOT NULL DEFAULT 0,
  image TEXT,
  is_active INTEGER NOT NULL DEFAULT 1,
  created_at TEXT DEFAULT (datetime('now','localtime'))
);
CREATE INDEX idx_product_name ON products(name);
CREATE INDEX idx_product_color ON products(color);
CREATE INDEX idx_product_lot ON products(lot_no);

CREATE TABLE purchases (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  purchase_no TEXT NOT NULL UNIQUE,
  supplier_id INTEGER NULL REFERENCES suppliers(id),
  purchase_date TEXT NOT NULL,
  total_amount REAL NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'ordered' CHECK (status IN ('ordered','received','cancelled')),
  received_at TEXT NULL,
  notes TEXT,
  created_by INTEGER REFERENCES users(id) ON DELETE SET NULL,
  created_at TEXT DEFAULT (datetime('now','localtime'))
);
CREATE INDEX idx_purchase_date ON purchases(purchase_date);

CREATE TABLE purchase_items (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  purchase_id INTEGER NOT NULL REFERENCES purchases(id) ON DELETE CASCADE,
  product_id INTEGER NOT NULL REFERENCES products(id),
  qty REAL NOT NULL, rate REAL NOT NULL, amount REAL NOT NULL
);
CREATE INDEX idx_purchase_items ON purchase_items(purchase_id);

CREATE TABLE sales (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  invoice_no TEXT NOT NULL UNIQUE,
  customer_id INTEGER NULL REFERENCES customers(id),  -- NULL = walk-in customer
  counter_id INTEGER NULL REFERENCES counters(id),
  sale_date TEXT NOT NULL,
  sale_time TEXT NULL,
  subtotal REAL NOT NULL DEFAULT 0,
  discount_type TEXT NOT NULL DEFAULT 'percent' CHECK (discount_type IN ('percent','amount')),
  discount_value REAL NOT NULL DEFAULT 0,
  discount_amount REAL NOT NULL DEFAULT 0,
  gst_inclusive INTEGER NOT NULL DEFAULT 1,
  taxable_amount REAL NOT NULL DEFAULT 0,
  tax_percent REAL NOT NULL DEFAULT 0,
  tax_amount REAL NOT NULL DEFAULT 0,
  cgst_amount REAL NOT NULL DEFAULT 0,
  sgst_amount REAL NOT NULL DEFAULT 0,
  round_off REAL NOT NULL DEFAULT 0,
  total_amount REAL NOT NULL DEFAULT 0,
  exchange_credit REAL NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'completed' CHECK (status IN ('completed','cancelled')),
  notes TEXT,
  created_by INTEGER REFERENCES users(id) ON DELETE SET NULL,
  created_at TEXT DEFAULT (datetime('now','localtime'))
);
CREATE INDEX idx_sale_date ON sales(sale_date);

CREATE TABLE sale_items (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  sale_id INTEGER NOT NULL REFERENCES sales(id) ON DELETE CASCADE,
  product_id INTEGER NOT NULL REFERENCES products(id),
  qty REAL NOT NULL,
  mrp REAL NOT NULL DEFAULT 0,
  rate REAL NOT NULL,
  discount_type TEXT NOT NULL DEFAULT 'percent',
  discount_value REAL NOT NULL DEFAULT 0,
  discount_amount REAL NOT NULL DEFAULT 0,
  amount REAL NOT NULL,
  gst_percent REAL NOT NULL DEFAULT 0,
  taxable_amount REAL NOT NULL DEFAULT 0,
  gst_amount REAL NOT NULL DEFAULT 0
);
CREATE INDEX idx_sale_items ON sale_items(sale_id);

-- How the bill was paid; may be split (cash + UPI ...). Adds up to total_amount - exchange_credit.
-- Bills from before payment methods existed have no rows ("Payment not recorded").
-- Keep in step with MIGRATIONS[2] in db.py.
CREATE TABLE sale_payments (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  sale_id INTEGER NOT NULL REFERENCES sales(id) ON DELETE CASCADE,
  mode TEXT NOT NULL CHECK (mode IN ('cash','upi','card','bank')),
  amount REAL NOT NULL CHECK (amount > 0),
  reference TEXT,
  created_at TEXT DEFAULT (datetime('now','localtime'))
);
CREATE INDEX idx_payment_sale ON sale_payments(sale_id);

CREATE TABLE sale_returns (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  return_no TEXT NOT NULL UNIQUE,
  sale_id INTEGER NOT NULL REFERENCES sales(id),
  return_date TEXT NOT NULL,
  type TEXT NOT NULL CHECK (type IN ('refund','exchange')),
  amount REAL NOT NULL DEFAULT 0,
  exchange_sale_id INTEGER NULL REFERENCES sales(id),
  notes TEXT,
  created_by INTEGER REFERENCES users(id) ON DELETE SET NULL,
  created_at TEXT DEFAULT (datetime('now','localtime'))
);
CREATE INDEX idx_return_date ON sale_returns(return_date);
CREATE INDEX idx_return_sale ON sale_returns(sale_id);

CREATE TABLE sale_return_items (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  return_id INTEGER NOT NULL REFERENCES sale_returns(id) ON DELETE CASCADE,
  sale_item_id INTEGER NOT NULL REFERENCES sale_items(id),
  product_id INTEGER NOT NULL REFERENCES products(id),
  qty REAL NOT NULL,
  taxable_amount REAL NOT NULL DEFAULT 0,
  gst_amount REAL NOT NULL DEFAULT 0
);
CREATE INDEX idx_return_items ON sale_return_items(sale_item_id);

CREATE TABLE quotations (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  quote_no TEXT NOT NULL UNIQUE,
  type TEXT NOT NULL CHECK (type IN ('supplier','customer')),
  supplier_id INTEGER NULL REFERENCES suppliers(id),
  customer_id INTEGER NULL REFERENCES customers(id),
  quote_date TEXT NOT NULL,
  valid_until TEXT NULL,
  subtotal REAL NOT NULL DEFAULT 0,
  discount_type TEXT NOT NULL DEFAULT 'percent',
  discount_value REAL NOT NULL DEFAULT 0,
  discount_amount REAL NOT NULL DEFAULT 0,
  taxable_amount REAL NOT NULL DEFAULT 0,
  cgst_amount REAL NOT NULL DEFAULT 0,
  sgst_amount REAL NOT NULL DEFAULT 0,
  round_off REAL NOT NULL DEFAULT 0,
  total_amount REAL NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open','converted','cancelled')),
  converted_id INTEGER NULL,
  notes TEXT,
  created_by INTEGER REFERENCES users(id) ON DELETE SET NULL,
  created_at TEXT DEFAULT (datetime('now','localtime'))
);
CREATE INDEX idx_quote_list ON quotations(type, quote_date);

CREATE TABLE quotation_items (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  quotation_id INTEGER NOT NULL REFERENCES quotations(id) ON DELETE CASCADE,
  product_id INTEGER NOT NULL REFERENCES products(id),
  qty REAL NOT NULL,
  mrp REAL NOT NULL DEFAULT 0,
  rate REAL NOT NULL,
  discount_type TEXT NOT NULL DEFAULT 'percent',
  discount_value REAL NOT NULL DEFAULT 0,
  discount_amount REAL NOT NULL DEFAULT 0,
  amount REAL NOT NULL,
  gst_percent REAL NOT NULL DEFAULT 0,
  taxable_amount REAL NOT NULL DEFAULT 0,
  gst_amount REAL NOT NULL DEFAULT 0
);

CREATE TABLE stock_ledger (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  product_id INTEGER NOT NULL REFERENCES products(id),
  txn_type TEXT NOT NULL CHECK (txn_type IN ('opening','purchase','sale','adjustment','return','damage')),
  ref_id INTEGER,
  qty_in REAL NOT NULL DEFAULT 0,
  qty_out REAL NOT NULL DEFAULT 0,
  balance REAL NOT NULL,
  remarks TEXT,
  created_by INTEGER,
  created_at TEXT DEFAULT (datetime('now','localtime'))
);
CREATE INDEX idx_ledger_product ON stock_ledger(product_id, created_at);

CREATE TABLE settings (skey TEXT PRIMARY KEY, svalue TEXT);

-- AMC licence (one row): the installed activation key, the trial start and the latest date seen (clock check).
CREATE TABLE licence (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  key TEXT,
  first_start TEXT NOT NULL,
  last_seen TEXT NOT NULL
);
INSERT INTO licence (id, first_start, last_seen) VALUES (1, date('now','localtime'), date('now','localtime'));

-- A new database starts at the latest version; older ones are upgraded by db.migrate() (MIGRATIONS in db.py).
CREATE TABLE schema_version (version INTEGER NOT NULL);
INSERT INTO schema_version (version) VALUES (3);
