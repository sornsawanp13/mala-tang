"""Playwright checkout -> staff acceptance -> POS recall -> two displays.
Uses only local synthetic data. Never sends a bank request or confirms a charge.
"""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
import os
from threading import Thread
from urllib.parse import urlsplit

from PIL import Image
from playwright.sync_api import expect, sync_playwright
import zxingcpp
from merchant_qr_browser import QR, ROOT, TARGET, button, login


class Checkout(QR):
    def __init__(self, dynamic=False):
        super().__init__()
        self.accepted = False
        self.prepares = 0
        self.fail_once = False
        self.flags.update(require_order_acceptance=True)
        if dynamic:
            self.receiver = '0' * 10
        self.order.update(acceptance_required=True, waiting_for_acceptance=True, accepted_at=None)
        self.after = dict(self.order, waiting_for_acceptance=False, accepted_at='2026-12-19T01:00:00Z')
        self.created = dict(self.order, success=True)
        self.prepared = dict(self.after, success=True, promptpay_id=self.receiver)
        self.pos = dict(self.after, id=self.order['order_id'], order_items=[], order_bowls=[],
                        order_product_items=[dict(product_name='QA Drink', quantity=1, unit_price=15)],
                        has_slip=False, slip_mode_snapshot='none')

    def route(self, r):
        req = r.request
        u = urlsplit(req.url)
        if u.hostname != TARGET:
            return super().route(r)
        name = u.path.split('/')[-1]
        if name == 'quote_promotion_cart_329':
            return r.fulfill(json=dict(valid=True, net_amount=self.order['total_amount'],
                                       discount_amount=15-self.order['total_amount']))
        if name == 'create-order-326':
            body = req.post_data_json
            assert not self.tries and body['payment_method'] == 'promptpay'
            assert body['fulfillment_type'] == 'pickup' and body['order_service'] == 'takeaway'
            assert len(body['products']) == 1 and body['products'][0]['product_id'] == self.product['id']
            self.tries.append(body)
            return r.fulfill(json=self.created)
        if name == 'orders':
            rows = [dict(self.pos, **(self.after if self.accepted else self.order))] if self.tries else []
            return r.fulfill(json=rows)
        if name == 'accept_customer_order':
            assert self.tries and not self.accepted and req.post_data_json['p_order_id'] == self.order['order_id']
            self.accepted = True
            return r.fulfill(json=True)
        if name == 'track_customer_order_326':
            self.tracking += 1
            return r.fulfill(json=self.after if self.accepted else self.order)
        if name == 'prepare_accepted_payment':
            self.prepares += 1
            assert self.accepted and req.post_data_json['p_order_id'] == self.order['order_id']
            token = self.tries[0]['request_token']
            assert req.post_data_json['p_tracking_token'] == token
            result = dict(self.prepared, upload_token=token)
            if self.fail_once:
                self.fail_once = False
                result['total_amount'] += 1
            return r.fulfill(json=result)
        if name == 'pos_list_pickup_orders':
            return r.fulfill(json=[dict(self.pos, promptpay_snapshot=self.receiver)] if self.accepted else [])
        if name in ('pos_collect_order','pos_confirm_qr_sale','review_order_payment','confirm_cod_payment'):
            raise AssertionError('unexpected payment confirmation')
        return super().route(r)


def scan(image):
    expect(image).to_be_visible(timeout=15000)
    # Playwright's screenshot would otherwise auto-scroll a clipped code.
    expect(image).to_be_in_viewport(ratio=0.99)
    # Decode the pixels as laid out and scaled by Chromium, not the source URL.
    pixels = Image.open(BytesIO(image.screenshot())).convert('RGB')
    result = zxingcpp.read_barcode(pixels)
    assert result and result.valid
    return result.text


def checkout(browser, url, shop, mobile, next_state='cancelled'):
    expect_retry = shop.fail_once
    customer = browser.new_context(viewport=dict(width=390 if mobile else 1366, height=844 if mobile else 768),
                                   is_mobile=mobile, has_touch=mobile, service_workers='block')
    counter = browser.new_context(viewport=dict(width=1366, height=768), service_workers='block')
    errors = []
    for ctx in [customer, counter]:
        ctx.set_default_timeout(12000)
        ctx.route('**/*', shop.route)
        ctx.on('weberror', lambda e: errors.append(type(e).__name__))
    page = customer.new_page()
    page.goto(url)
    amount = f"{shop.order['total_amount']:.2f} บาท"
    num = shop.order['order_number']
    button(page, 'เพิ่มจำนวน QA Drink').click()
    button(page, 'ชำระผ่าน QR Code').click()
    button(page, 'ยืนยันสั่งอาหาร').click()
    expect(page.get_by_text('กรุณารอร้านตอบรับก่อนชำระเงิน')).to_be_visible()
    online = page.get_by_alt_text('PromptPay QR')
    expect(online).to_have_count(0)
    assert shop.prepares == 0
    staff = counter.new_page()
    staff.goto(url)
    login(staff)
    staff.get_by_role('button', name='ตอบรับออเดอร์').click()
    expect(staff.get_by_text('อัปเดตออเดอร์สำเร็จ')).to_be_visible()
    assert shop.accepted
    page.bring_to_front()
    if expect_retry:
        expect(page.get_by_role('alert').filter(has_text='ยังโหลด QR ไม่สำเร็จ')).to_be_visible(timeout=15000)
        expect(online).to_have_count(0)
        button(page, 'ชำระผ่าน QR Code').click()
    code = scan(online)
    if shop.receiver.startswith('S'):
        assert code.encode('utf-8').hex() == shop.receiver[1:]
    else:
        assert '010212' in code and '540512.00' in code
    panel = page.locator('.customer-payment')
    expect(panel).to_contain_text(num)
    expect(panel.get_by_text(amount, exact=True)).to_be_visible()
    expect(panel.get_by_text(amount, exact=True)).to_be_in_viewport()
    assert page.evaluate('document.documentElement.scrollWidth <= innerWidth')
    prepares = shop.prepares
    page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
    staff.bring_to_front()
    button(staff, 'POS รับชำระเงิน').click()
    with counter.expect_page() as opened:
        button(staff, 'เปิดจอแสดงผลลูกค้า').click()
    display = opened.value
    staff.bring_to_front()
    choose = staff.get_by_label('เรียกออเดอร์ออนไลน์')
    choose.select_option(shop.order['order_id'])
    pos = staff.get_by_alt_text('QR PromptPay')
    screen = display.get_by_alt_text('QR PromptPay')
    assert scan(pos) == scan(screen) == code
    expect(display.get_by_text(amount, exact=True).last).to_be_in_viewport()
    expect(staff.get_by_text(num+' · '+amount+' · pending', exact=True)).to_be_visible()
    expect(display.get_by_text(amount, exact=True).last).to_be_visible()
    # Separate context has no shared BroadcastChannel. It must use the remote frame.
    remote = customer.new_page()
    remote.goto(display.url)
    assert scan(remote.get_by_alt_text('QR PromptPay')) == code
    expect(remote.get_by_text(amount, exact=True).last).to_be_in_viewport()
    assert shop.prepares == prepares and not shop.confirmed and not shop.uploads and len(shop.tries)==1
    if next_state == 'cancelled':
        shop.after.update(order_status='cancelled')
    else:
        shop.after.update(payment_status=next_state)
    page.bring_to_front()
    page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
    expect(online).to_have_count(0, timeout=12000)
    assert not errors and not shop.confirmed
    counter.close()
    customer.close()
    print('PASS', 'mobile' if mobile else 'desktop', 'order, acceptance, online, POS, local and remote display',
          amount, '4 pixel scans match, QR hidden on', next_state, flush=True)


def counter_sale(browser, url, shop):
    ctx = browser.new_context(viewport=dict(width=1366, height=768), service_workers='block')
    ctx.route('**/*', shop.route)
    page = ctx.new_page()
    page.set_default_timeout(12000)
    page.goto(url)
    login(page)
    button(page, 'POS รับชำระเงิน').click()
    with ctx.expect_page() as opened:
        button(page, 'เปิดจอแสดงผลลูกค้า').click()
    display = opened.value
    page.bring_to_front()
    button(page, 'QA Drink 15.00 บาท').click()
    page.once('dialog', lambda d: d.accept() if 'จองสต็อก' in d.message else d.dismiss())
    button(page, 'สร้าง QR รับเงิน').click()
    amount = f"{shop.order['total_amount']:.2f} บาท"
    code = scan(page.get_by_alt_text('QR PromptPay'))
    assert code.encode().hex() == shop.receiver[1:]
    assert scan(display.get_by_alt_text('QR PromptPay')) == code
    expect(page.get_by_role('heading', name='บิล '+shop.order['order_number']+' · '+amount)).to_be_in_viewport()
    expect(display.get_by_text(amount, exact=True).last).to_be_in_viewport()
    assert not shop.confirmed and not shop.receipts
    ctx.close()
    print('PASS direct POS sale, display,', amount, '2 pixel scans match, no charge', flush=True)


if __name__ == '__main__':
    assert json.loads((ROOT/'dist/preview-version.json').read_text())['branch']=='test-order-system'
    with ThreadingHTTPServer(('127.0.0.1',0),partial(SimpleHTTPRequestHandler,directory=str(ROOT/'dist'))) as server:
        Thread(target=server.serve_forever,daemon=True).start()
        with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=os.environ['CHROMIUM_PATH'])
            counter_sale(browser,f'http://127.0.0.1:{server.server_port}',QR())
            for mobile,dynamic,state in [(True,False,'cancelled'),(False,False,'paid'),(True,True,'reviewing')]:
                shop=Checkout(dynamic)
                shop.fail_once=dynamic
                checkout(browser,f'http://127.0.0.1:{server.server_port}',shop,mobile,state)
            browser.close()
        server.shutdown()
