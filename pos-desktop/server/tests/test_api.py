"""End-to-end API tests on a throwaway database.  Run:  python -m pytest tests -q"""
import os
import tempfile
from datetime import date, timedelta

os.environ['TEXTILE_POS_DATA'] = tempfile.mkdtemp(prefix='textile-pos-test-')

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app import backup, db  # noqa: E402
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
                      {'product_id': b, 'qty': 1, 'rate': 1120}]}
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
    over = {**body, 'items': [{'product_id': b, 'qty': 50, 'rate': 1120}]}
    msg = call('POST', '/sales', admin, 422, json=over)['message']
    assert msg.startswith('Insufficient stock') and '(available: 4)' in msg

    # Exchange return of 1 piece of line a, then use the credit on a new bill.
    line_a = next(i for i in s['items'] if i['product_id'] == a)
    ret = call('POST', f"/sales/{res['id']}/returns", admin, 201,
               json={'type': 'exchange', 'items': [{'sale_item_id': line_a['id'], 'qty': 1}]})['data']
    assert ret['amount'] == round(line_a['taxable_amount'] / 3 + line_a['gst_amount'] / 3)
    assert call('GET', f'/products/{a}', admin)['data']['stock_qty'] == 8
    call('POST', f"/sales/{res['id']}/returns", admin, 422, json={'type': 'refund', 'items': [{'sale_item_id': line_a['id'], 'qty': 3}]})
    ex = call('POST', '/sales', admin, 201, json={'sale_date': TODAY, 'exchange_return_id': ret['id'],
                                                 'items': [{'product_id': a, 'qty': 1, 'rate': 105}]})['data']
    assert call('GET', f"/sales/{ex['id']}", admin)['data']['exchange_credit'] == ret['amount']
    call('POST', '/sales', admin, 422, json={'sale_date': TODAY, 'exchange_return_id': ret['id'],
                                             'items': [{'product_id': a, 'qty': 1, 'rate': 105}]})

    # A bill with returns cannot be cancelled; the exchange bill can, which frees the credit again.
    call('POST', f"/sales/{res['id']}/cancel", admin, 422)
    call('POST', f"/sales/{ex['id']}/cancel", admin)
    assert call('GET', f'/products/{a}', admin)['data']['stock_qty'] == 8
    assert call('GET', f"/returns/{ret['id']}", admin)['data']['exchange_sale_id'] is None


def test_return_window(admin):
    a = make_product(admin, 'OLD-1', 100)
    old = (date.today() - timedelta(days=8)).isoformat()
    sid = call('POST', '/sales', admin, 201, json={'sale_date': old, 'items': [{'product_id': a, 'qty': 1, 'rate': 100}]})['data']['id']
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
    bill = call('POST', '/sales', admin, 201, json={'sale_date': TODAY, 'quotation_id': cq['id'], 'items': [{'product_id': p, 'qty': 2, 'rate': 50}]})['data']
    assert call('GET', f"/quotations/{cq['id']}", admin)['data']['converted_no'] == bill['invoice_no']


def test_stock_reports_dashboard_masters(admin):
    p = make_product(admin, 'ADJ-1', 10, opening=5, min_stock=4)
    call('POST', '/stock/adjust', admin, 422, json={'product_id': p, 'type': 'adjustment', 'direction': 'in', 'qty': 1})
    assert call('POST', '/stock/adjust', admin, json={'product_id': p, 'type': 'damage', 'qty': 2})['data']['balance'] == 3
    led = call('GET', f'/stock/ledger?product_id={p}', admin)['data']
    assert [i['txn_type'] for i in led['items']] == ['damage', 'opening']
    assert any(r['label'] for r in call('GET', '/stock/summary?group=color', admin)['data'])
    assert call('GET', '/stock/alerts', admin)['data']
    for r in ('stock', 'purchases', 'sales', 'returns', 'supplier-wise'):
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
