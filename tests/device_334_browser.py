"""Run against a local test-order-system build. Intercept all external traffic.
The scan case needs zxing-cpp and Pillow. Browser inputs are synthetic. No real order, location, payment or upload.
"""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
from shutil import which
import sys
from threading import Thread
from urllib.parse import urlsplit
from uuid import uuid4

from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parents[1]
TARGET = 'wtmzmlwoislumwxrffuj.supabase.co'
SIZES = [(320,568), (360,800), (390,844), (430,932), (844,390),
         (768,1024), (1024,768), (1366,768), (1920,1080)]


class LocalShop:
    def __init__(self, mode):
        self.flags = {row['key']: True for row in json.loads((ROOT/'src/featureCatalog.json').read_text())}
        self.flags.update(slip_mode=mode, auto_print=False)
        self.product = dict(id=str(uuid4()), name='QA Drink', unit_name='ขวด', price=15, sold_out=False)
        self.order = dict(order_id=str(uuid4()), order_number='MT-DEVICE', order_status='accepted',
                          payment_status='pending', payment_method='cash', total_amount=15,
                          fulfillment_type='pickup', waiting_for_acceptance=False)
        self.ingredient = dict(id=str(uuid4()), name='QA Veg', category='QA', weight_options=[100,200],
                               price_per_100g=25, is_available=True)
        self.tries = []
        self.uploads = 0
        self.coords = []
        self.tracking = 0
        self.offline = False

    def route(self, route):
        req = route.request
        url = urlsplit(req.url)
        if url.hostname == '127.0.0.1':
            return route.continue_()
        if url.hostname != TARGET or self.offline:
            return route.abort()
        name = url.path.split('/')[-1]
        data = []
        if name == 'read_shop_features':
            data = self.flags
        elif name == 'read_customer_catalog_326':
            data = dict(self.flags, products=[self.product], weight_prices={self.ingredient['id']:25})
        elif name == 'ingredients':
            data = [self.ingredient]
        elif name == 'soups':
            data = [dict(id=self.product['id'], name='QA Soup', is_available=True, spice_enabled=False)]
        elif name == 'read_payment_channels':
            data = dict(cash_enabled=True, qr_enabled=True)
        elif name == 'shop_settings':
            data = dict(price_per_100g=25, delivery_fee=0)
        elif name == 'checkout_contact_rules':
            data = [dict(channel=c, name_mode='optional', phone_mode='optional') for c in ('takeaway','dine_in')]
        elif name == 'quote_promotion_cart_329':
            data = dict(valid=True, net_amount=req.post_data_json['p_subtotal'])
        elif name == 'read_delivery_zone_quote':
            loc = req.post_data_json
            point = loc['p_latitude'], loc['p_longitude']
            self.coords.append(point)
            inside = point == (14,100)
            data = dict(serviceable=inside, delivery_fee=20 if inside else 0)
        elif name == 'create-order-326':
            self.tries.append(req.post_data_json)
            if len(self.tries) == 1:
                return route.abort('connectionreset')
            data = dict(self.order, success=True)
        elif name == 'track_customer_order_326':
            self.tracking += 1
            data = self.order
        elif name == 'prepare_accepted_payment':
            data = dict(self.order, success=True, promptpay_id='0'*10, upload_token=uuid4().hex)
        elif name == 'read_order_slip_mode':
            data = self.flags['slip_mode']
        elif name == 'upload-payment-slip':
            assert req.method == 'POST' and 'multipart/form-data' in req.headers['content-type']
            self.uploads += 1
            data = dict(success=True, payment_status='reviewing')
        route.fulfill(json=data)


def gps(page, shop, button):
    button('เพิ่มจำนวน QA Drink').click()
    button('จัดส่ง').click()
    geolocate = button('ระบุตำแหน่ง GPS')
    geolocate.click()
    expect(page.get_by_text('รับพิกัดไม่ได้ กรุณาอนุญาตตำแหน่ง GPS แล้วลองใหม่')).to_be_visible()
    assert not shop.coords
    page.context.grant_permissions(['geolocation'])
    page.context.set_geolocation(dict(latitude=15,longitude=100))
    geolocate.click()
    expect(page.get_by_text('ที่อยู่นี้อยู่นอกพื้นที่จัดส่ง',exact=True)).to_be_visible()
    assert shop.coords[-1] == (15,100)
    page.context.set_geolocation(dict(latitude=14,longitude=100))
    geolocate.click()
    expect(page.get_by_text('ค่าจัดส่ง 20.00 บาท',exact=True).first).to_be_visible()
    expect(page.get_by_text('ที่อยู่นี้อยู่นอกพื้นที่จัดส่ง',exact=True)).to_have_count(0)
    assert shop.coords[-1] == (14,100)
    expect(button('ชำระเงินปลายทาง')).to_have_class('active')
    for w,h in SIZES:
        page.set_viewport_size(dict(width=w,height=h))
        expect(geolocate).to_be_visible()
        dimensions = page.evaluate('[innerWidth,document.documentElement.scrollWidth]')
        assert dimensions == [w,w], (w,h,dimensions)
    print('PASS simulated permission denied, outside, inside, COD, widths',len(SIZES))


def retry(page, shop, button):
    note = page.locator('.unit-card').get_by_role('textbox')
    for text in ('QA A','QA B'):
        note.fill(text)
        button('เพิ่มจำนวน QA Drink').click()
    lines = page.locator('.unit-cart-line')
    expect(lines).to_have_count(2)
    field = lines.nth(1).get_by_role('textbox')
    field.fill('QA A')
    field.press('Tab')
    expect(lines).to_have_count(1)
    expect(lines.locator('output')).to_have_text('2')
    lines.get_by_role('button',name='ลดจำนวน').click()
    expect(lines.locator('output')).to_have_text('1')
    button('ชำระเงินสดที่ร้าน').click()
    page.get_by_role('button',name='ยืนยันสั่งอาหาร').click()
    again = page.get_by_role('button',name='ส่งคำขอเดิมอีกครั้ง')
    expect(again.first).to_be_enabled()
    assert len(shop.tries) == 1
    assert page.evaluate("JSON.parse(localStorage.getItem('mala-tracking-v1')).length") == 0
    page.context.set_offline(True)
    shop.offline = True
    page.wait_for_function('!navigator.onLine')
    assert page.evaluate("!!sessionStorage.getItem('mala-v5-pending')")
    shop.offline = False
    page.context.set_offline(False)
    page.reload()
    page.wait_for_function('navigator.onLine')
    again.first.click()
    expect(page.get_by_text(shop.order['order_number'],exact=False).first).to_be_visible()
    page.wait_for_function("JSON.parse(localStorage.getItem('mala-tracking-v1')).length === 1")
    assert page.evaluate("sessionStorage.getItem('mala-v5-pending') === null")
    assert len(shop.tries)==2 and shop.tries[0]==shop.tries[1]
    assert shop.tries[1]['products'][0]['note']=='QA A' and shop.tracking>0
    print('PASS merged notes, interrupted reply, reconnect, identical retry, one tracking entry')


def scale(page, shop, button):
    # A scale is separate from the shop software. Feed the simulated net
    # readings through the same manual weight selector used at the counter.
    button('แบบน้ำ').click()
    button('QA Soup').click()
    for index,(gross,tare) in enumerate([(260,60),(165,65)],1):
        if index>1:
            button('+ เพิ่มถ้วยถัดไป').click()
        page.get_by_label('เลือกน้ำหนัก').first.select_option(str(gross-tare))
        button('+ เพิ่มใส่ตะกร้า').first.click()
    # Only the saved bowl has a summary row. The second bowl is still being edited.
    expect(page.locator('.cart').get_by_text('ถ้วยที่ 1 · 200 กรัม · 50.00 บาท')).to_be_visible()
    expect(page.get_by_role('heading',name='ถ้วยที่ 2 · เลือกวัตถุดิบ')).to_be_visible()
    expect(page.locator('.cart .line').filter(has_text='QA Veg').filter(has_text='100 กรัม').filter(has_text='25.00 บาท')).to_be_visible()
    expect(page.locator('.cart').get_by_text('300 กรัม',exact=True)).to_be_visible()
    expect(page.locator('.line').filter(has_text='ยอดชำระทั้งหมด').get_by_text('75.00 บาท',exact=True)).to_be_visible()
    assert not shop.tries
    print('PASS simulated net weights into manual selector, two bowls 300 g')


def read_code(image):
    from base64 import b64decode
    from binascii import crc_hqx
    from io import BytesIO
    from PIL import Image
    import zxingcpp
    png = b64decode(image.get_attribute('src').split(',',1)[1])
    code = zxingcpp.read_barcode(Image.open(BytesIO(png)).convert('RGB'))
    assert code is not None
    data = code.text
    assert data.endswith('6304' + format(crc_hqx(data[:-4].encode('ascii'),0xffff),'04X'))
    fields = {}
    i = 0
    while i<len(data):
        length = int(data[i+2:i+4])
        fields[data[i:i+2]] = data[i+4:i+4+length]
        i += 4+length
    assert i==len(data) and fields['53']=='764' and fields['58']=='TH'
    assert fields['54']=='15.00' and fields['29'].endswith('0066'+'0'*9)
    print('PASS decoded local QR, synthetic recipient, THB amount and CRC')


def slip(page, shop, button):
    mode = shop.flags['slip_mode']
    shop.order.update(payment_method='promptpay',order_status='pending',acceptance_required=False)
    entry = dict(id=shop.order['order_id'], number=shop.order['order_number'], token=uuid4().hex*2)
    page.evaluate("x=>localStorage.setItem('mala-tracking-v1',JSON.stringify([x]))",entry)
    page.reload()
    button('ติดตามออเดอร์').click()
    button('ชำระผ่าน QR Code').click()
    image = page.get_by_alt_text('PromptPay QR')
    expect(image).to_be_visible()
    assert image.evaluate("img=>img.complete && img.naturalWidth > 0")
    if shop.scan_only:
        read_code(image)
        return
    file = page.locator('input[type=file]')
    skip = page.get_by_role('button',name='ติดตามการตรวจสอบยอดเงิน (ไม่ส่งสลิป)')
    expect(file).to_have_count(int(mode!='none'))
    if mode=='required':
        expect(skip).to_have_count(0)
        submit = button('ส่งหลักฐานการชำระเงิน')
        expect(submit).to_be_disabled()
        fixture = page.get_by_text('ยอดชำระทั้งหมด',exact=True).first.screenshot()
        file.set_input_files(dict(name='QA.png',mimeType='image/png',buffer=fixture))
        submit.click()
        expect(page.get_by_text('ส่งสลิปแล้ว รอร้านตรวจสอบ',exact=False).first).to_be_visible()
        assert shop.uploads==1
    else:
        skip.click()
        expect(page.get_by_text(shop.order['order_number'],exact=False).first).to_be_visible()
        assert not shop.uploads
    print('PASS simulated PromptPay and slip',mode)


def reconnect(page, shop, button):
    plus = button('เพิ่มจำนวน QA Drink')
    expect(plus).to_be_enabled()
    page.wait_for_function('!!navigator.serviceWorker.controller')
    shop.offline = True
    page.context.set_offline(True)
    page.reload()
    page.wait_for_function('!navigator.onLine && !!navigator.serviceWorker.controller')
    expect(page.get_by_role('button',name='ยืนยันสั่งอาหาร')).to_be_disabled()
    assert page.evaluate(r"""async () => {
      const urls = (await Promise.all((await caches.keys()).map(async key => (await caches.open(key)).keys()))).flat()
      return urls.length>0 && urls.every(req=>new URL(req.url).origin===location.origin &&
        !/^\/(auth|functions|rest|storage)\//.test(new URL(req.url).pathname))
    }""")
    shop.offline = False
    page.context.set_offline(False)
    page.wait_for_function('navigator.onLine')
    expect(plus).to_be_enabled(timeout=23500)
    plus.click()
    expect(page.get_by_role('button',name='ยืนยันสั่งอาหาร')).to_be_enabled(timeout=17000)
    assert not shop.tries
    print('PASS cache shell, no API cache, offline checkout blocked, online catalogue restored')


def run(browser,origin,case):
    shop = LocalShop(case if case in ('optional','required') else 'none')
    shop.scan_only = case=='scan'
    ctx = browser.new_context(service_workers='allow' if case=='reconnect' else 'block', viewport=dict(width=390,height=844),has_touch=True)
    ctx.route('**/*',shop.route)
    try:
        page = ctx.new_page()
        page.set_default_timeout(7000)
        page.goto(origin)
        def button(name):
            return page.get_by_role('button',name=name,exact=True)
        {'gps':gps,'scale':scale,'scan':slip,'reconnect':reconnect,'retry':retry,'none':slip,'optional':slip,'required':slip}[case](page,shop,button)
    finally:
        ctx.close()


if __name__=='__main__':
    assert json.loads((ROOT/'dist/preview-version.json').read_text())['branch']=='test-order-system'
    with ThreadingHTTPServer(('127.0.0.1',0),partial(SimpleHTTPRequestHandler,directory=str(ROOT/'dist'))) as server:
        Thread(target=server.serve_forever,daemon=True).start()
        with sync_playwright() as pw:
            browser = pw.chromium.launch(executable_path=os.getenv('CHROMIUM_PATH') or which('chromium'))
            for case in sys.argv[1:] or ['gps','retry','none','optional','required','reconnect','scale','scan']:
                run(browser,f'http://127.0.0.1:{server.server_port}',case)
            browser.close()
        server.shutdown()
