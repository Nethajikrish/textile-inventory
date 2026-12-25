"""End-to-end API tests on a throwaway database.  Run:  python -m pytest tests -q"""
import os
import tempfile
from datetime import date, timedelta

os.environ['TEXTILE_POS_DATA'] = tempfile.mkdtemp(prefix='textile-pos-test-')

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app import backup, db, licence  # noqa: E402
from app.main import app  # noqa: E402

db.initialise()
client = TestClient(app)
TODAY = date.today().isoformat()


def call(method, url, token=None, expect=200, **kw):
    headers = {'Authorization': f'Bearer {token}'} if token else {}
    r = client.request(method, '/api' + url, headers=headers, **kw)
    assert r.status_code == expect, (r.status_code, r.text)
    return r.json()


@pytest.fixture(scope='module')
def admin():
    return call('POST', '/login', json={'email': 'admin@textile.local', 'password': 'Admin@123'})['data']['token']


@pytest.fixture(scope='module')
def staff(admin):
    call('POST', '/users', admin, 201, json={'name': 'Staff', 'email': 'staff@x.in', 'role_id': 3, 'password': 'staff1234'})
    return call('POST', '/login', json={'email': 'staff@x.in', 'password': 'staff1234'})['data']['token']


def make_product(token, sku, mrp, gst=5, opening=10, **extra):
    body = {'sku': sku, 'name': f'Fabric {sku}', 'unit_id': 1, 'mrp': mrp, 'gst_percent': gst, 'opening_stock': opening,
            'purchase_price': mrp * 0.6, 'min_stock': 2, **extra}
    return call('POST', '/products', token, 201, json=body)['data']['id']


def test_auth(admin):
    call('POST', '/login', expect=401, json={'email': 'admin@textile.local', 'password': 'wrong'})
    call('GET', '/me', expect=401)
    assert call('GET', '/me', admin)['data']['role'] == 'Admin'
    assert call('GET', '/settings')['data']['company_name'] == 'Textile Inventory'


def test_roles(staff):
    call('POST', '/products', staff, 403, json={})
    call('GET', '/reports/stock', staff, 403)
    call('POST', '/customers', staff, 201, json={'name': 'Walk Cust', 'phone': '9876543210'})
    call('POST', '/suppliers', staff, 403, json={'name': 'X'})


def test_product_barcode_and_discount(admin):
    pid = make_product(admin, 'BC-1', 200, discount_type='percent', discount_value=10)
    p = call('GET', f'/products/{pid}', admin)['data']
    assert p['selling_price'] == 180
    assert p['barcode'] == f'J{pid:04d}'
    assert p['stock_qty'] == 10
    call('POST', '/products', admin, 409, json={'sku': 'bc-1', 'name': 'dup', 'unit_id': 1})
    call('POST', '/products', admin, 422, json={'sku': 'Z', 'name': 'z', 'unit_id': 1, 'gst_percent': 40})


def test_sale_bill_maths_return_and_cancel(admin):
    a = make_product(admin, 'S-A', 105, gst=5, opening=10)
    b = make_product(admin, 'S-B', 1120, gst=12, opening=5)
    body = {'sale_date': TODAY, 'discount_type': 'amount', 'discount_value': 25.5,
            'items': [{'product_id': a, 'qty': 3, 'rate': 105, 'discount_type': 'percent', 'discount_value': 10},
                      {'product_id': b, 'qty': 1, 'rate': 1120}],
            'payments': [{'mode': 'cash', 'amount': 1378}]}
    nxt = call('GET', '/sales/next-number', admin)['data']['invoice_no']
    res = call('POST', '/sales', admin, 201, json=body)['data']
    assert res['invoice_no'] == nxt
    s = call('GET', f"/sales/{res['id']}", admin)['data']
    # line a: 315 - 31.5 = 283.5 ; line b: 1120 ; subtotal 1403.5 ; less 25.5 -> 1378 net
    assert s['subtotal'] == 1403.5 and s['discount_amount'] == 25.5
    assert s['total_amount'] == 1378 and s['round_off'] == 0
    assert round(s['taxable_amount'] + s['cgst_amount'] + s['sgst_amount'], 2) == 1378
    assert call('GET', f'/products/{a}', admin)['data']['stock_qty'] == 7

    # Overselling is blocked and nothing is written.
    over = {**body, 'items': [{'product_id': b, 'qty': 50, 'rate': 1120}], 'payments': [{'mode': 'cash', 'amount': 55975}]}
    msg = call('POST', '/sales', admin, 422, json=over)['message']
    assert msg.startswith('Insufficient stock') and '(available: 4)' in msg

    # Exchange return of 1 piece of line a, then use the credit on a new bill.
    line_a = next(i for i in s['items'] if i['product_id'] == a)
    ret = call('POST', f"/sales/{res['id']}/returns", admin, 201,
               json={'type': 'exchange', 'items': [{'sale_item_id': line_a['id'], 'qty': 1}]})['data']
    assert ret['amount'] == round(line_a['taxable_amount'] / 3 + line_a['gst_amount'] / 3)
    assert call('GET', f'/products/{a}', admin)['data']['stock_qty'] == 8
    call('POST', f"/sales/{res['id']}/returns", admin, 422, json={'type': 'refund', 'items': [{'sale_item_id': line_a['id'], 'qty': 3}]})
    rest = [{'mode': 'cash', 'amount': 105 - ret['amount']}]
    ex = call('POST', '/sales', admin, 201, json={'sale_date': TODAY, 'exchange_return_id': ret['id'],
                                                 'items': [{'product_id': a, 'qty': 1, 'rate': 105}], 'payments': rest})['data']
    assert call('GET', f"/sales/{ex['id']}", admin)['data']['exchange_credit'] == ret['amount']
    call('POST', '/sales', admin, 422, json={'sale_date': TODAY, 'exchange_return_id': ret['id'],
                                             'items': [{'product_id': a, 'qty': 1, 'rate': 105}], 'payments': rest})

    # A bill with returns cannot be cancelled; the exchange bill can, which frees the credit again.
    call('POST', f"/sales/{res['id']}/cancel", admin, 422)
    call('POST', f"/sales/{ex['id']}/cancel", admin)
    assert call('GET', f'/products/{a}', admin)['data']['stock_qty'] == 8
    assert call('GET', f"/returns/{ret['id']}", admin)['data']['exchange_sale_id'] is None


def test_return_window(admin):
    a = make_product(admin, 'OLD-1', 100)
    old = (date.today() - timedelta(days=8)).isoformat()
    sid = call('POST', '/sales', admin, 201, json={'sale_date': old, 'items': [{'product_id': a, 'qty': 1, 'rate': 100}],
                                                   'payments': [{'mode': 'cash', 'amount': 100}]})['data']['id']
    s = call('GET', f'/sales/{sid}', admin)['data']
    assert s['returnable'] is False
    msg = call('POST', f'/sales/{sid}/returns', admin, 422, json={'type': 'refund', 'items': [{'sale_item_id': s['items'][0]['id'], 'qty': 1}]})['message']
    assert msg.startswith('Return period is over')


def test_purchase_and_quotations(admin):
    sup = call('POST', '/suppliers', admin, 201, json={'name': 'Surat Weaves', 'gstin': '24abcde1234f1z5'})['data']['id']
    call('POST', '/suppliers', admin, 422, json={'name': 'Bad', 'gstin': 'XYZ'})
    p = make_product(admin, 'P-1', 50, opening=0)
    po = call('POST', '/purchases', admin, 201, json={'supplier_id': sup, 'purchase_date': TODAY, 'items': [{'product_id': p, 'qty': 20, 'rate': 30}]})['data']
    assert po['purchase_no'].startswith(f'PO-{date.today().year}-')
    assert call('GET', f'/products/{p}', admin)['data']['stock_qty'] == 0
    call('POST', f"/purchases/{po['id']}/receive", admin)
    call('POST', f"/purchases/{po['id']}/receive", admin, 422)
    assert call('GET', f'/products/{p}', admin)['data']['stock_qty'] == 20

    sq = call('POST', '/quotations', admin, 201, json={'type': 'supplier', 'supplier_id': sup, 'quote_date': TODAY,
                                                      'items': [{'product_id': p, 'qty': 5, 'rate': 28}]})['data']
    conv = call('POST', f"/quotations/{sq['id']}/convert", admin, 201)['data']
    assert call('GET', f"/purchases/{conv['id']}", admin)['data']['total_amount'] == 140
    call('POST', f"/quotations/{sq['id']}/cancel", admin, 422)

    cq = call('POST', '/quotations', admin, 201, json={'type': 'customer', 'quote_date': TODAY,
                                                      'items': [{'product_id': p, 'qty': 2, 'rate': 50}]})['data']
    q = call('GET', f"/quotations/{cq['id']}", admin)['data']
    assert q['total_amount'] == 100 and q['party'] == 'Walk-in customer'
    bill = call('POST', '/sales', admin, 201, json={'sale_date': TODAY, 'quotation_id': cq['id'], 'items': [{'product_id': p, 'qty': 2, 'rate': 50}],
                                                    'payments': [{'mode': 'upi', 'amount': 100}]})['data']
    assert call('GET', f"/quotations/{cq['id']}", admin)['data']['converted_no'] == bill['invoice_no']


def test_stock_reports_dashboard_masters(admin):
    p = make_product(admin, 'ADJ-1', 10, opening=5, min_stock=4)
    call('POST', '/stock/adjust', admin, 422, json={'product_id': p, 'type': 'adjustment', 'direction': 'in', 'qty': 1})
    assert call('POST', '/stock/adjust', admin, json={'product_id': p, 'type': 'damage', 'qty': 2})['data']['balance'] == 3
    led = call('GET', f'/stock/ledger?product_id={p}', admin)['data']
    assert [i['txn_type'] for i in led['items']] == ['damage', 'opening']
    assert any(r['label'] for r in call('GET', '/stock/summary?group=color', admin)['data'])
    assert call('GET', '/stock/alerts', admin)['data']
    for r in ('stock', 'purchases', 'sales', 'payments', 'returns', 'supplier-wise'):
        call('GET', f'/reports/{r}?from=2020-01-01&to={TODAY}', admin)
    d = call('GET', '/dashboard', admin)['data']
    assert len(d['monthly']) == 6 and d['products'] > 0
    bid = call('POST', '/brands', admin, 201, json={'name': 'Raymond'})['data']['id']
    call('POST', '/brands', admin, 409, json={'name': 'raymond'})
    make_product(admin, 'BR-1', 10, brand='Raymond')
    call('DELETE', f'/brands/{bid}', admin, 409)
    call('PUT', f'/brands/{bid}', admin, json={'name': 'Raymonds'})
    assert call('GET', '/products?search=BR-1', admin)['data']['items'][0]['brand'] == 'Raymonds'
    call('DELETE', '/units/1', admin, 409)


def test_image_upload(admin):
    p = make_product(admin, 'IMG-1', 10)
    png = b'\x89PNG\r\n\x1a\n' + b'\0' * 100
    img = call('POST', f'/products/{p}/image', admin, files={'image': ('a.png', png, 'image/png')})['data']['image']
    assert client.get('/' + img).status_code == 200
    call('POST', f'/products/{p}/image', admin, 422, files={'image': ('a.txt', b'hello', 'text/plain')})


def test_settings_password_backup(admin):
    s = call('GET', '/settings')['data']
    call('PUT', '/settings', admin, 422, json={**s, 'gstin': 'bad'})
    assert call('PUT', '/settings', admin, json={**s, 'company_name': 'Sri Textiles', 'barcode_prefix': 'st'})['data']['barcode_prefix'] == 'ST'
    call('POST', '/me/password', admin, 422, json={'current_password': 'nope', 'new_password': 'whatever123'})
    f = backup.make_backup()
    assert f.exists() and backup.list_backups()


def test_payments(admin):
    a = make_product(admin, 'PAY-A', 100, opening=50)
    day = (date.today() - timedelta(days=3)).isoformat()  # a day no other test bills on
    base = {'sale_date': day, 'items': [{'product_id': a, 'qty': 2, 'rate': 100}]}  # 200 due

    def bill(payments, expect=201):
        return call('POST', '/sales', admin, expect, json={**base, 'payments': payments})

    # Rejected, and nothing written.
    before = call('GET', f'/products/{a}', admin)['data']['stock_qty']
    assert bill(None, 422)['message'] == 'Enter how the bill was paid'
    assert bill([], 422)['message'] == 'Payments are short by 200.00; 200.00 is due'
    assert bill([{'mode': 'cash', 'amount': 150}], 422)['message'] == 'Payments are short by 50.00; 200.00 is due'
    assert bill([{'mode': 'cash', 'amount': 250}], 422)['message'] == 'Payments are 50.00 more than the 200.00 due'
    assert bill([{'mode': 'cheque', 'amount': 200}], 422)['message'].startswith('Choose a valid payment mode')
    assert bill([{'mode': 'cash', 'amount': 200}, {'mode': 'upi', 'amount': 0}], 422)['message'] == 'Each payment amount must be more than zero'
    assert call('GET', f'/products/{a}', admin)['data']['stock_qty'] == before

    # Single and split payments are stored and returned.
    one = bill([{'mode': 'cash', 'amount': 200}])['data']
    assert call('GET', f"/sales/{one['id']}", admin)['data']['payments'] == [{'mode': 'cash', 'amount': 200, 'reference': None}]
    split = bill([{'mode': 'cash', 'amount': 80}, {'mode': 'upi', 'amount': 120, 'reference': ' 4521 '}])['data']
    assert call('GET', f"/sales/{split['id']}", admin)['data']['payments'] == [
        {'mode': 'cash', 'amount': 80, 'reference': None}, {'mode': 'upi', 'amount': 120, 'reference': '4521'}]

    # A failure part-way through saving leaves neither the bill nor its payments.
    n = db.val(db.connect(), 'SELECT COUNT(*) FROM sale_payments')
    call('POST', '/sales', admin, 422, json={**base, 'items': [{'product_id': a, 'qty': 999, 'rate': 1}],
                                             'payments': [{'mode': 'cash', 'amount': 999}]})
    assert db.val(db.connect(), 'SELECT COUNT(*) FROM sale_payments') == n

    # Exchange credit lowers what is due; when it covers the bill, no payments.
    s = call('GET', f"/sales/{one['id']}", admin)['data']
    ret = call('POST', f"/sales/{one['id']}/returns", admin, 201,
               json={'type': 'exchange', 'items': [{'sale_item_id': s['items'][0]['id'], 'qty': 1}]})['data']  # 100 credit
    ex = {'sale_date': day, 'exchange_return_id': ret['id'], 'items': [{'product_id': a, 'qty': 3, 'rate': 100}]}
    call('POST', '/sales', admin, 422, json={**ex, 'payments': [{'mode': 'card', 'amount': 300}]})
    call('POST', '/sales', admin, 201, json={**ex, 'payments': [{'mode': 'card', 'amount': 200}]})
    ret2 = call('POST', f"/sales/{one['id']}/returns", admin, 201,
                json={'type': 'exchange', 'items': [{'sale_item_id': s['items'][0]['id'], 'qty': 1}]})['data']
    covered = {'sale_date': day, 'exchange_return_id': ret2['id'], 'items': [{'product_id': a, 'qty': 1, 'rate': 100}]}
    assert call('POST', '/sales', admin, 422, json={**covered, 'payments': [{'mode': 'cash', 'amount': 100}]})['message'].startswith('Nothing is left to pay')
    free = call('POST', '/sales', admin, 201, json={**covered, 'payments': []})['data']
    assert call('GET', f"/sales/{free['id']}", admin)['data']['payments'] == []

    # Day report: completed bills only; a cancelled bill drops out. Bills with no payment rows count as not recorded.
    gone = bill([{'mode': 'cash', 'amount': 200}])['data']
    call('POST', f"/sales/{gone['id']}/cancel", admin)
    with db.tx(c := db.connect()):  # a bill saved before payment methods existed
        old = db.insert(c, "INSERT INTO sales (invoice_no, sale_date, total_amount, created_by) VALUES ('OLD-PAY-1', ?, 500, 1)", (day,))
    r = call('GET', f'/reports/payments?from={day}&to={day}', admin)['data']
    assert r['modes'] == [{'mode': 'cash', 'bills': 2, 'amount': 280}, {'mode': 'upi', 'bills': 1, 'amount': 120},
                          {'mode': 'card', 'bills': 1, 'amount': 200}]
    assert r['not_recorded'] == {'bills': 1, 'amount': 500}
    assert call('GET', f'/sales/{old}', admin)['data']['payments'] == []


def test_schema_upgrade_from_version_1(tmp_path):
    """A database made by the previous release (no sale_payments, version 1) is upgraded on start-up; its data stays."""
    old_schema = db.SCHEMA.read_text(encoding='utf-8')
    start = old_schema.index('-- How the bill was paid')
    end = old_schema.index('CREATE TABLE sale_returns')
    old_schema = old_schema[:start] + old_schema[end:]
    old_schema = old_schema[:old_schema.index('-- AMC licence')] + old_schema[old_schema.index('-- A new database starts'):]
    old_schema = old_schema.replace(f'VALUES ({db.LATEST_VERSION});', 'VALUES (1);')
    path = tmp_path / 'old.db'
    c = db.connect(path)
    c.executescript(old_schema)
    c.execute("INSERT INTO roles (name) VALUES ('Admin')")
    c.execute("INSERT INTO sales (invoice_no, sale_date, total_amount) VALUES ('INV-OLD-1', '2026-01-05', 1234)")
    c.close()

    assert db.initialise(path) is False
    c = db.connect(path)
    assert db.schema_version(c) == db.LATEST_VERSION == 3
    assert db.val(c, "SELECT total_amount FROM sales WHERE invoice_no = 'INV-OLD-1'") == 1234
    assert db.val(c, 'SELECT COUNT(*) FROM sale_payments') == 0
    with pytest.raises(Exception):  # the CHECK constraints came with the table
        c.execute("INSERT INTO sale_payments (sale_id, mode, amount) VALUES (1, 'cheque', 10)")
    c.close()
    assert db.migrate(db.connect(path), path) == []  # running again changes nothing


def test_upgrade_backs_up_live_database_first(tmp_path, monkeypatch):
    path = tmp_path / 'live.db'
    db.initialise(path)
    c = db.connect(path)
    c.execute('DROP TABLE sale_payments')
    c.execute('DROP TABLE licence')
    c.execute('UPDATE schema_version SET version = 1')
    monkeypatch.setattr(db, 'DB_PATH', path)  # pretend this is the server's own database
    monkeypatch.setattr(backup, 'DB_PATH', path)
    made = []
    real = backup.make_backup
    monkeypatch.setattr(backup, 'make_backup', lambda: made.append(real()) or made[-1])
    assert db.migrate(c, path) == [2, 3]
    assert len(made) == 1 and made[0].exists()
    assert db.schema_version(c) == 3


def test_new_database_is_latest_version(tmp_path):
    path = tmp_path / 'new.db'
    assert db.initialise(path) is True
    c = db.connect(path)
    assert db.schema_version(c) == db.LATEST_VERSION
    # a new installation starts its trial today
    assert db.row(c, 'SELECT key, first_start, last_seen FROM licence') == {'key': None, 'first_start': TODAY, 'last_seen': TODAY}


def test_upgrade_from_version_2_starts_trial(tmp_path):
    path = tmp_path / 'v2.db'
    db.initialise(path)
    c = db.connect(path)
    c.execute('DROP TABLE licence')
    c.execute('UPDATE schema_version SET version = 2')
    c.execute("INSERT INTO sales (invoice_no, sale_date, total_amount) VALUES ('INV-V2-1', '2026-06-01', 99)")
    c.close()
    assert db.initialise(path) is False
    c = db.connect(path)
    assert db.schema_version(c) == 3
    assert db.row(c, 'SELECT key, first_start, last_seen FROM licence') == {'key': None, 'first_start': TODAY, 'last_seen': TODAY}
    assert db.val(c, "SELECT total_amount FROM sales WHERE invoice_no = 'INV-V2-1'") == 99


# ---- AMC licence ----

@pytest.fixture
def vendor(monkeypatch):
    """A throwaway vendor key pair; the server is made to trust it. Resets the licence and GSTIN afterwards."""
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
    priv = Ed25519PrivateKey.generate()
    monkeypatch.setattr(licence, 'PUBLIC_KEY', licence._b64(priv.public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw)))

    def issue(gstin=GSTIN, until=None, signer=priv):
        until = until or date.today() + timedelta(days=200)
        return licence.encode({'v': 1, 'gstin': gstin, 'shop': 'Sri Textiles', 'issued': TODAY,
                               'valid_until': until.isoformat(), 'max_counters': None, 'key_id': 'K-TEST-0001'}, signer)
    yield issue
    set_licence(key=None, first_start=TODAY, last_seen=TODAY)
    with db.tx(c := db.connect()):
        c.execute("UPDATE settings SET svalue = '' WHERE skey = 'gstin'")
    licence.clear_cache()


GSTIN = '33ABCDE1234F1Z5'


def set_licence(**cols):
    with db.tx(c := db.connect()):
        for k, v in cols.items():
            c.execute(f'UPDATE licence SET {k} = ? WHERE id = 1', (v,))
    licence.clear_cache()


def set_gstin(token, gstin):
    s = call('GET', '/settings')['data']
    return call('PUT', '/settings', token, json={**s, 'gstin': gstin})


def quick_bill(token, pid, expect=201):
    return call('POST', '/sales', token, expect, json={'sale_date': TODAY, 'items': [{'product_id': pid, 'qty': 1, 'rate': 100}],
                                                      'payments': [{'mode': 'cash', 'amount': 100}]})


def test_read_only_blocks_changes_but_not_records(admin, vendor):
    pid = make_product(admin, 'LIC-RO', 100, opening=20)
    sale = quick_bill(admin, pid)['data']
    assert call('GET', '/licence', admin)['data']['state'] == 'trial'
    set_licence(first_start=(date.today() - timedelta(days=20)).isoformat())  # trial over

    r = quick_bill(admin, pid, 402)
    assert 'trial has ended' in r['message'] and r['licence_state'] == 'read_only'
    call('POST', '/purchases', admin, 402, json={})
    call('PUT', f'/products/{pid}', admin, 402, json={})
    call('POST', '/stock/adjust', admin, 402, json={})
    call('PUT', '/settings', admin, 402, json={})
    assert call('GET', f'/products/{pid}', admin)['data']['stock_qty'] == 19  # nothing changed

    # still allowed
    token = call('POST', '/login', json={'email': 'admin@textile.local', 'password': 'Admin@123'})['data']['token']
    call('POST', '/me/password', token, 422, json={'current_password': 'nope', 'new_password': 'whatever123'})  # reaches the route
    call('POST', '/backups', admin)
    call('POST', '/licence', admin, 422, json={'key': 'garbage'})
    assert call('GET', f"/sales/{sale['id']}", admin)['data']['invoice_no'] == sale['invoice_no']  # view / print
    call('GET', '/products', admin)
    call('GET', f'/reports/payments?from={TODAY}&to={TODAY}', admin)
    call('GET', '/backups', admin)
    assert call('GET', '/ping')['data']['licence_state'] == 'read_only'


def test_install_key(admin, staff, vendor):
    key = vendor()
    assert call('POST', '/licence', admin, 422, json={'key': key})['message'].startswith('Enter the shop GSTIN in Company Settings')
    set_gstin(admin, '33abcdf1234f1z5')
    r = call('POST', '/licence', admin, 422, json={'key': key})['message']
    assert '33ABCDE1234F1Z5' in r and '33ABCDF1234F1Z5' in r  # names both GSTINs
    set_gstin(admin, GSTIN)

    call('POST', '/licence', staff, 403, json={'key': key})
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
    call('POST', '/licence', admin, 422, json={'key': vendor(signer=Ed25519PrivateKey.generate())})  # signed by someone else
    prefix, body, sig = key.split('.')
    call('POST', '/licence', admin, 422, json={'key': f'{prefix}.{body[:-2]}xy.{sig}'})  # altered
    assert call('GET', '/licence', admin)['data']['state'] == 'trial'  # unchanged by the rejected keys

    until = date.today() + timedelta(days=200)
    d = call('POST', '/licence', admin, json={'key': key[:50] + '\n' + key[50:]})['data']  # pasted with a line break
    assert (d['state'], d['valid_until'], d['key_id'], d['licensed']) == ('active', until.isoformat(), 'K-TEST-0001', True)
    assert call('GET', '/licence', staff)['data']['state'] == 'active'  # any user can see it

    older = vendor(until=until - timedelta(days=1))
    assert 'earlier than the current licence' in call('POST', '/licence', admin, 422, json={'key': older})['message']
    assert call('GET', '/licence', admin)['data']['valid_until'] == until.isoformat()


def test_renewal_while_read_only_restores_billing(admin, vendor):
    pid = make_product(admin, 'LIC-RN', 100, opening=20)
    set_gstin(admin, GSTIN)
    lapsed = date.today() - timedelta(days=20)
    d = call('POST', '/licence', admin, json={'key': vendor(until=lapsed)})['data']
    assert d['state'] == 'read_only'
    quick_bill(admin, pid, 402)
    d = call('POST', '/licence', admin, json={'key': vendor(until=licence.one_year(lapsed + timedelta(days=1)))})['data']
    assert d['state'] == 'active'
    quick_bill(admin, pid)  # at once, no restart


def test_expiring_and_grace_still_bill(admin, vendor):
    pid = make_product(admin, 'LIC-EG', 100, opening=20)
    set_gstin(admin, GSTIN)
    d = call('POST', '/licence', admin, json={'key': vendor(until=date.today() + timedelta(days=12))})['data']
    assert d['state'] == 'expiring' and d['days_left'] == 12 and 'in 12 days' in d['message']
    quick_bill(admin, pid)
    set_licence(key=vendor(until=date.today() - timedelta(days=5)))
    assert call('GET', '/licence', admin)['data']['state'] == 'grace'
    quick_bill(admin, pid)


def test_gstin_locked_while_licensed(admin, vendor):
    set_gstin(admin, GSTIN)
    until = date.today() + timedelta(days=200)
    call('POST', '/licence', admin, json={'key': vendor(until=until)})
    s = call('GET', '/settings')['data']
    r = call('PUT', '/settings', admin, 422, json={**s, 'gstin': '33ABCDF1234F1Z5', 'phone': '9876500000'})
    assert 'GSTIN is locked' in r['message']
    after = call('GET', '/settings')['data']
    assert after['gstin'] == GSTIN and after['phone'] == s['phone']  # nothing in that request was saved
    assert call('PUT', '/settings', admin, json={**s, 'phone': '9876500000'})['data']['phone'] == '9876500000'

    # GSTIN change: the vendor issues a key for the new GSTIN with the same expiry; installed together with it
    new = '33ABCDF1234F1Z5'
    call('POST', '/licence', admin, 422, json={'key': vendor(gstin=new, until=until)})  # without the new GSTIN
    d = call('POST', '/licence', admin, json={'key': vendor(gstin=new, until=until), 'gstin': new.lower()})['data']
    assert d['gstin'] == new and d['valid_until'] == until.isoformat() and d['state'] == 'active'
    assert call('GET', '/settings')['data']['gstin'] == new
