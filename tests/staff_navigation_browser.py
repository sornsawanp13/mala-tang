"""Role-specific navigation and live feature changes on the test build.
Auth and REST responses are fixtures. This suite never accesses Supabase.
"""
import base64
import csv
import json
import os
import time
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from shutil import which
from threading import Thread
from urllib.parse import urlsplit
from uuid import uuid4
from xml.etree import ElementTree
from zipfile import ZipFile

from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parents[1]
HOST = 'wtmzmlwoislumwxrffuj.supabase.co'
PERMISSIONS = {
    'owner': {}, 'pos': {'collect_pos_payments': True},
    'kitchen': {'view_orders': True, 'manage_orders': True},
    'delivery': {'deliver_orders': True},
}
OWNER_MENUS = ['จัดการวัตถุดิบ', 'การเงิน', 'สต็อกเพิ่มเติม', 'เปิด–ปิดระบบและฟีเจอร์',
               'สินค้าและหมวดหมู่', 'ค่าใช้จ่าย', 'สูตรผลิต', 'ตั้งค่าการขาย',
               'ตั้งค่าการชำระเงิน', 'ข้อมูลลูกค้า', 'ตั้งค่าร้าน', 'โปรโมชั่นและคูปอง',
               'พื้นที่จัดส่ง', 'รีวิว', 'พนักงานและสิทธิ์', 'จัดการน้ำซุป', 'จัดการน้ำจิ้ม']


def check_role(browser, origin, role, batch=False):
    actor = str(uuid4())
    email = f'{role}@example.com'
    user = {'id': actor, 'email': email, 'aud': 'authenticated', 'role': 'authenticated'}
    catalog = json.loads((ROOT/'src/featureCatalog.json').read_text())
    flags = {row['key']: True for row in catalog}
    flags.update(slip_mode='none',auto_print=bool(batch))
    promo = dict(id=actor, code='QAWEIGHT',name='QA weight',promotion_type='minimum_weight',
                 offer_price_per_100g=25,discount_value=0,starts_at='2026-12-01T09:00:00+00:00',
                 ends_at='2026-12-31T17:00:00+00:00')
    staff = dict(user_id=actor, is_active=True, role='owner' if role=='owner' else 'staff',
                 permissions=PERMISSIONS[role], display_name=role)
    def encode(value):
        return base64.urlsafe_b64encode(json.dumps(value).encode()).decode().rstrip('=')
    now = int(time.time())
    token = '.'.join([encode({'alg':'HS256','typ':'JWT'}),encode(dict(user, iat=now,exp=now+3600)), 'fixture'])
    tracked = dict(order_id=actor, order_number='MT-QA', order_status='completed',
                   payment_status='paid', fulfillment_type='delivery', total_amount=35)
    shop = dict(id=1,price_per_100g=25,delivery_fee=0,chat_after_close_hours=48,shop_name='QA Shop',
                opening_hours={},store_theme={},print_settings={},logo_url=None,promotion_stacking_enabled=False)
    payment = dict(id=1,bank_name='QA',promptpay_target='0000000001',qr_revision=1,slip_mode='none',cash_enabled=True,
                   qr_enabled=True,sound_enabled=True)
    receipts = []
    shift_id = str(uuid4())
    product_id = str(uuid4())
    food_id = str(uuid4())
    rates = {food_id:29}
    def backend(route):
        request = route.request
        url = urlsplit(request.url)
        if url.hostname == '127.0.0.1':
            return route.continue_()
        if url.hostname != HOST:
            return route.abort()
        table = url.path.split('/')[-1]
        if url.path == '/auth/v1/token':
            answer = dict(access_token=token,refresh_token='fixture',token_type='bearer',expires_in=3600,user=user)
        elif url.path == '/auth/v1/user':
            answer = user
        elif table == 'admin_users':
            answer = [staff]
        elif table == 'read_shop_features':
            answer = flags
        elif table == 'save_shop_features' and batch in ('settings','owner-save'):
            args=request.post_data_json
            assert args['p_old']==flags
            flags.update(args['p_new'])
            answer=flags
        elif table == 'payment_configuration' and batch=='owner-save':
            if request.method=='PATCH':
                assert request.post_data_json['qr_profiles']['accounts'][0]['target']=='0000000000'
                assert 'qr_revision=eq.' in url.query
                if f"qr_revision=eq.{payment['qr_revision']}" not in url.query:
                    return route.fulfill(json=[])
                payment.update(request.post_data_json)
                payment['qr_revision']+=1
            answer=payment
        elif table == 'customer_signage' and batch=='owner-save':
            answer={'settings':{}}
        elif table == 'promotions' and batch=='settings':
            if request.method=='PATCH':
                promo.update(request.post_data_json)
                answer={'id':actor}
            else:
                answer=[promo]
        elif table == 'read_customer_catalog_326':
            answer = dict(flags, products=[dict(id=product_id,name='QA Water',unit_name='ขวด',price=15,
                                               sold_out=False,image_url='/mala-icon.svg')])
            if batch=='rates':
                answer['weight_prices']=rates.copy()
            if batch=='store':
                answer.update(shop_name=shop['shop_name'],theme_title=shop['store_theme'].get('title'),
                              theme_color=shop['store_theme'].get('color'),**shop['opening_hours'])
        elif table == 'read_payment_channels':
            answer = {key:flags[key] for key in ('cash_enabled','qr_enabled')}
        elif table == 'ingredients' and batch=='rates':
            answer=[dict(id=food_id,name='QA Veg',category='QA',weight_options=[300],price_per_100g=29,is_available=True)]
        elif table == 'soups' and batch=='rates':
            answer=[dict(id=actor,name='QA Soup',is_available=True,spice_enabled=False)]
        elif table == 'products':
            answer = [{'id':product_id,'name':'QA Water','unit_name':'ขวด','price':15,'is_available':True,'stock_quantity':2,'low_stock_quantity':3}]
        elif table == 'pos_shifts':
            answer = [{'id':shift_id,'opened_at':'2026-12-04T00:00:00Z','opening_cash':0}]
        elif table in ('pos_receipts','pos_print_receipts'):
            answer = receipts.copy()
        elif table == 'pos_checkout_contact':
            assert not receipts, 'duplicate checkout'
            args = request.post_data_json
            assert args['p_products']==[{'product_id':product_id,'quantity':1}]
            assert args['p_payment_method']=='cash' and args['p_received']==20
            order = dict(order_number='MT-LOCAL-RECEIPT',total_amount=15,order_items=[],order_bowls=[],order_product_items=[])
            receipt = dict(order_id=str(uuid4()),orders=order,amount=15,received=20,change_amount=5,
                           cashier_name='QA POS',method='cash',created_at='2026-12-04T00:00:00Z')
            receipts.append(receipt)
            answer = dict(order,order_id=receipt['order_id'],success=True,payment_status='paid')
        elif table == 'checkout_contact_rules':
            answer = [dict(channel=c,name_mode='optional',phone_mode='optional') for c in ('pos','takeaway','dine_in')]
        elif table == 'quote_promotion_cart_329':
            answer = dict(valid=True,net_amount=request.post_data_json['p_subtotal'])
        elif table == 'shop_finance_report_327' and batch=='alerts':
            answer = dict(daily=[],orders=[],items=[],expenses=[],income=[])
        elif table == 'shop_finance_report_327':
            answer = None
        elif table == 'shop_settings' and batch in ('store','settings','owner-save'):
            if request.method=='PATCH':
                if batch=='owner-save':
                    assert request.post_data_json=={'price_per_100g':29}
                    assert 'price_per_100g=eq.25' in url.query
                shop.update(request.post_data_json)
            answer=shop
        elif table == 'shop_settings':
            answer = dict(price_per_100g=25, chat_enabled=flags['chat_enabled'], reviews_enabled=flags['reviews_enabled'])
        elif table == 'track_customer_order_326':
            answer = tracked
        elif table == 'read_customer_signage':
            answer = {'ads': [dict(active=True, name='QA ad', url='https://example.invalid/qa.png')] if flags['signage_ads'] else []}
        elif table in ('list_public_order_reviews', 'order_reviews'):
            answer = [dict(id=actor, order_id=actor, rating=5, comment='QA review', created_at='2026-12-01')]
        elif table == 'submit_verified_order_review':
            assert request.post_data_json['p_delivery_rating'] is None
            answer = True
        elif 'application/vnd.pgrst.object' in request.headers.get('accept',''):
            answer = {}
        else:
            answer = []
        if table == 'read_customer_signage':
            return route.fulfill(json=answer, headers={'x-qa-signage':str(bool(answer['ads']))})
        route.fulfill(json=answer)
    context = browser.new_context(service_workers='block')
    context.route('**/*',backend)
    try:
        page=context.new_page()
        if batch:
            page.set_default_timeout(5000)
            entry = dict(id=actor, number='MT-QA', token='a'*64)
            page.add_init_script("localStorage.setItem('mala-tracking-v1',"+json.dumps(json.dumps([entry]))+")")
        page.goto(origin)
        button=lambda name:page.get_by_role('button',name=name,exact=True)
        def switch(key, enabled):
            flags[key] = enabled
            page.evaluate("window.dispatchEvent(new Event('focus'))")

        if batch=='rates':
            button('แบบน้ำ').click()
            button('QA Soup').click()
            button('+ เพิ่มใส่ตะกร้า').click()
            button('+ เพิ่มถ้วยถัดไป').click()
            button('+ เพิ่มใส่ตะกร้า').click()
            for rate in (25,29):
                rates[food_id]=rate
                page.evaluate("window.dispatchEvent(new Event('focus'))")
                expect(page.locator('.cart').get_by_text(f'ถ้วยที่ 1 · 300 กรัม · {rate*3}.00 บาท')).to_be_visible()
                expect(page.locator('.cart b').filter(has_text=f'{rate*3}.00 บาท').first).to_be_visible()
            print('PASS refreshed current and saved bowl prices',flush=True)
        if batch=='acceptance':
            tracked.update(order_status='pending',payment_status='pending',payment_method='promptpay',
                           acceptance_required=True, waiting_for_acceptance=True)
            button('ติดตามออเดอร์').click()
            wait=page.get_by_text('กรุณารอร้านตอบรับก่อนชำระเงิน')
            qr=button('ชำระผ่าน QR Code')
            expect(wait).to_be_visible()
            expect(qr).to_have_count(0)
            switch('require_order_acceptance',False)
            expect(wait).to_be_visible()
            tracked.update(acceptance_required=False,waiting_for_acceptance=False)
            page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
            expect(qr).to_be_visible()
            switch('require_order_acceptance',True)
            tracked.update(acceptance_required=True,waiting_for_acceptance=True)
            page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
            expect(wait).to_be_visible()
            expect(qr).to_have_count(0)
            tracked.update(accepted_at='2026-12-12T00:00:00Z',waiting_for_acceptance=False)
            page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
            expect(qr).to_be_visible()
            print('PASS QR before and after acceptance, automatic and manual',flush=True)
            return
        if batch=='catalog':
            for key, control in [('show_images', page.locator('.unit-card-image')),
                                 ('is_enabled', button('＋ เพิ่มถ้วยน้ำจิ้ม')),
                                 ('choose_soup', button('แบบน้ำ')),
                                 ('food_notes', page.get_by_label('หมายเหตุสำหรับ QA Water')),
                                 ('delivery_enabled',button('จัดส่ง'))]:
                expect(control).to_be_visible()
                switch(key,False)
                expect(control).to_be_hidden()
                switch(key,True)
                expect(control).to_be_visible()
                print('PASS catalog',key,flush=True)
            button('เพิ่มจำนวน QA Water').click()
            button('จัดส่ง').click()
            cod=button('ชำระเงินปลายทาง')
            qr=button('ชำระผ่าน QR Code')
            cash=button('ชำระเงินสดที่ร้าน')
            expect(cod).to_have_class('active')
            switch('cod_enabled',False)
            expect(cod).to_be_hidden()
            expect(button('ชำระเงินสดปลายทาง')).to_be_hidden()
            expect(qr).to_have_class('active')
            switch('cod_enabled',True)
            cod.click()
            switch('cash_enabled',False)
            expect(button('ชำระผ่าน QR Code ปลายทาง')).to_have_class('active')
            switch('cash_enabled',True)
            expect(button('ชำระเงินสดปลายทาง')).to_be_enabled()
            switch('qr_enabled',False)
            expect(button('ชำระเงินสดปลายทาง')).to_have_class('active')
            expect(qr).to_be_disabled()
            switch('qr_enabled',True)
            expect(qr).to_be_enabled()
            button('รับที่ร้าน').click()
            cash.click()
            expect(cash).to_have_class('active')
            expect(page.get_by_label('จำนวน QA Water',exact=True)).to_have_text('1')
            print('PASS COD and payment fallback with cart intact',flush=True)
            return
        if batch in ('alerts','signage'):
            page.goto(origin+'/?pos-display='+actor)
            ad = page.get_by_alt_text('QA ad')
            expect(ad).to_be_visible()
            # Wait for each settings-triggered reload before flipping the flag again.
            # An early empty response may otherwise race with the next refresh.
            for enabled in (False, True):
                with page.expect_response(lambda r: urlsplit(r.url).path.endswith('/read_customer_signage') and r.headers.get('x-qa-signage') == str(enabled)) as loaded:
                    switch('signage_ads',enabled)
                assert bool(loaded.value.json()['ads']) == enabled
                if not enabled:
                    expect(ad).to_have_count(0)
            expect(ad).to_be_visible()
            print('PASS signage',flush=True)
            if batch=='signage':
                return
            page.goto(origin)
            page.evaluate('''() => {
                window.alerts = [];
                window.tones = 0;
                window.Notification = class {
                    static permission = 'granted';
                    constructor(title, options) { window.alerts.push(options.body); }
                };
                window.AudioContext = class { constructor() { window.tones++; } };
            }''')
            button('ติดตามออเดอร์').click()
            expect(page.get_by_text('รีวิวออเดอร์',exact=True)).to_be_visible()
            for enabled, sound in [(False,True),(True,False),(True,True)]:
                flags.update(status_alert=enabled,payment_alert=enabled,sound_enabled=sound)
                with page.expect_response('**/rpc/read_shop_features'):
                    switch('chat_alerts',enabled)
                page.get_by_text('แชทกับร้าน',exact=True).click()
                expect(button('เปิดแจ้งเตือนข้อความใหม่')).to_be_visible() if enabled else expect(button('เปิดแจ้งเตือนข้อความใหม่')).to_be_hidden()
                page.get_by_text('แชทกับร้าน',exact=True).click()
                completed = tracked['order_status']!='completed'
                tracked.update(order_status='completed' if completed else 'delivering',
                               payment_status='paid' if completed else 'pending')
                page.evaluate("document.dispatchEvent(new Event('visibilitychange'))")
                expect(page.get_by_text('รีวิวออเดอร์',exact=True)).to_have_count(int(completed))
                if enabled:
                    page.wait_for_function('n => window.alerts.length === n',arg=2 if sound else 1)
                    msg = page.evaluate('window.alerts.at(-1)')
                    assert 'การชำระเงิน' in msg and 'สถานะออเดอร์' in msg
                else:
                    assert page.evaluate('window.alerts.length')==0
                assert page.evaluate('window.tones')==int(enabled and sound)
            print('PASS status, payment, audio switches',flush=True)
            page.goto(origin)
        if batch=='1' and role=='owner':
            button('ติดตามออเดอร์').click()
            chat = page.get_by_text('แชทกับร้าน', exact=True)
            review = page.get_by_text('รีวิวออเดอร์', exact=True)
            chat.click()
            review.click()
            upload = page.get_by_label('แนบรูป')
            upload.set_input_files(dict(name='qa.png', mimeType='image/png', buffer=b'qa'))
            expect(button('ส่งข้อความ')).to_be_enabled()
            for key, control in [('chat_images',upload), ('chat_alerts',button('เปิดแจ้งเตือนข้อความใหม่')),
                                 ('driver_reviews',page.get_by_label('คะแนนการจัดส่งและพนักงานจัดส่ง')),
                                 ('chat_enabled',chat), ('reviews_enabled',review)]:
                expect(control).to_be_visible()
                switch(key,False)
                expect(control).to_be_hidden()
                if key=='chat_images':
                    expect(button('ส่งข้อความ')).to_be_disabled()
                if key=='driver_reviews':
                    button('ส่งรีวิว').click()
                    expect(page.get_by_text('ส่งรีวิวแล้ว ขอบคุณค่ะ')).to_be_visible()
                if key=='reviews_enabled':
                    expect(page.get_by_text('QA review')).to_be_hidden()
                switch(key,True)
                expect(control).to_be_visible()
                print('PASS customer',key,flush=True)
            expect(page.get_by_text('QA review')).to_be_visible()
            page.goto(origin)
        button('หลังร้าน').click()
        page.get_by_label('อีเมล').fill(email)
        page.get_by_label('รหัสผ่าน').fill('local fixture')
        button('เข้าสู่ระบบ').click()
        expect(button('ออเดอร์')).to_be_visible()
        if batch=='rates':
            button('POS รับชำระเงิน').click()
            page.locator('select').filter(has_text='เลือกวัตถุดิบ').select_option(food_id)
            page.locator('select').filter(has_text='เลือกกรัม').select_option('300')
            button('เพิ่มวัตถุดิบ').click()
            for rate in (29,25,29):
                rates[food_id]=rate
                page.evaluate("window.dispatchEvent(new Event('focus'))")
                expect(page.get_by_text(f'รวมสุทธิ {rate*3}.00 บาท',exact=True)).to_be_visible()
            print('PASS refreshed POS price and net total')
            return
        if batch=='owner-save':
            button('ตั้งค่าร้าน').click()
            page.get_by_label('ราคาปกติหม่าล่าต่อขีด').fill('29')
            shop['shop_name']='QA other owner'
            button('บันทึกการตั้งค่าร้าน').click()
            expect(page.get_by_text('บันทึกการตั้งค่าร้านแล้ว')).to_be_visible()
            assert shop['shop_name']=='QA other owner' and shop['price_per_100g']==29
            button('ตั้งค่าการชำระเงิน').click()
            page.get_by_label('หมายเลขพร้อมเพย์').fill('0000000000')
            page.on('dialog',lambda dialog:dialog.accept())
            payment['slip_mode']='required'
            payment['qr_revision']+=1
            button('บันทึกการตั้งค่าชำระเงิน').click()
            expect(page.get_by_text('มีการเปลี่ยนค่าหรือสิทธิ์ไม่พอ',exact=False)).to_be_visible()
            assert payment['slip_mode']=='required' and 'qr_profiles' not in payment
            button('โหลดค่าที่บันทึกไว้ใหม่').click()
            expect(page.get_by_label('หมายเลขพร้อมเพย์')).to_have_value('0000000001')
            page.get_by_label('หมายเลขพร้อมเพย์').fill('0000000000')
            button('บันทึกการตั้งค่าชำระเงิน').click()
            expect(page.get_by_text('บันทึกการตั้งค่าชำระเงินแล้ว')).to_be_visible()
            assert payment['slip_mode']=='required' and payment['qr_profiles']['accounts'][0]['target']=='0000000000'
            button('ตั้งค่าการขาย').click()
            for enabled in (False,True):
                page.get_by_label('ขายสินค้าทั่วไป',exact=True).set_checked(enabled)
                button('บันทึกการตั้งค่า').click()
                expect(page.get_by_text('บันทึกการตั้งค่าการขายแล้ว')).to_be_visible()
                assert flags['product_sales']==enabled
            print('PASS concurrent owner edits and sales settings RPC')
            return
        if batch=='settings':
            button('ตั้งค่าร้าน').click()
            page.get_by_label('ราคาปกติหม่าล่าต่อขีด').fill('29')
            button('บันทึกการตั้งค่าร้าน').click()
            expect(page.get_by_text('บันทึกการตั้งค่าร้านแล้ว')).to_be_visible()
            assert shop['price_per_100g']==29
            button('โปรโมชั่นและคูปอง').click()
            page.locator('article').filter(has_text='QAWEIGHT').get_by_text('แก้ไข',exact=True).click()
            expect(page.get_by_label('เริ่มใช้ (เวลาไทย)')).to_have_value('2026-12-01T16:00')
            expect(page.get_by_label('หมดอายุ (เวลาไทย)')).to_have_value('2027-01-01T00:00')
            page.get_by_label('ราคาโปรโมชั่นต่อขีด').fill('24.50')
            button('บันทึกการแก้ไข').click()
            expect(page.get_by_text('โปรโมชั่นบันทึกแล้ว',exact=False)).to_be_visible()
            assert promo['offer_price_per_100g']==24.5
            assert promo['starts_at']=='2026-12-01T09:00:00.000Z'
            assert promo['ends_at']=='2026-12-31T17:00:00.000Z'
            print('PASS owner price, offer and expiry in Bangkok time',flush=True)
            button('เปิด–ปิดระบบและฟีเจอร์').click()
            baseline=flags.copy()
            for enabled,mode in [(False,'required'),(True,'optional'),(True,'none')]:
                for item in catalog:
                    if item['key']=='slip_mode':
                        page.get_by_role('combobox',name=item['label']).select_option(mode)
                    elif flags[item['key']]!=enabled:
                        page.get_by_role('switch',name=item['label'],exact=True).set_checked(enabled)
                button('ตรวจสอบผลกระทบ').click()
                button('ยืนยันบันทึก').click()
                expect(page.get_by_text('บันทึกแล้ว',exact=True)).to_be_visible()
                assert flags=={k:mode if k=='slip_mode' else enabled for k in baseline}
                print('PASS owner settings',len(flags),enabled,mode,flush=True)
            assert flags==baseline
            return
        if batch=='export':
            button('สต็อกเพิ่มเติม').click()
            page.get_by_label('มุมมองสต็อก').select_option('table')
            expect(page.locator('.stock-low').first).to_be_visible()
            with page.expect_download() as download:
                button('ส่งออก CSV').click()
            with download.value.path().open(encoding='utf-8-sig') as stream:
                rows = list(csv.reader(stream))
            water = next(row for row in rows if row[0]=='QA Water')
            assert water[3:7]==['ขวด','2','2','3'],water
            with page.expect_download() as download:
                button('ส่งออก Excel').click()
            with ZipFile(download.value.path()) as book:
                sheet = ElementTree.fromstring(book.read('xl/worksheets/sheet1.xml'))
            records = [[''.join(cell.itertext()) for cell in row] for row in sheet.findall('.//{*}row')]
            assert water in records, records
            warning=page.get_by_text('ต้นทุนไม่ครบสำหรับบิลใหม่',exact=False)
            warning.click()
            expect(page.get_by_text('QA Water · กรอกต้นทุนต่อขวด',exact=False)).to_be_visible()
            switch('show_costs', False)
            expect(warning).to_have_count(0)
            with page.expect_download() as download:
                button('ส่งออก CSV').click()
            with download.value.path().open(encoding='utf-8-sig') as stream:
                masked = list(csv.reader(stream))
            assert not any('ต้นทุน' in col for col in masked[0])
            assert next(row for row in masked if row[0]=='QA Water') == water[:7]+water[8:]
            switch('show_costs', True)
            expect(warning).to_be_visible()
            print('PASS stock CSV and XLSX values, missing cost warnings and hidden CSV')
            return
        if batch=='store':
            button('ตั้งค่าร้าน').click()
            form = page.locator('.store-settings-form')
            form.get_by_label('ชื่อร้าน',exact=True).fill('QA ซุปซุป หม่าล่า')
            form.get_by_label('เปิด',exact=True).fill('16:00')
            form.get_by_label('ปิด',exact=True).fill('22:00')
            phone=form.get_by_label('เบอร์ติดต่อร้าน',exact=False)
            phone.fill('bad-number')
            button('บันทึกการตั้งค่าร้าน').click()
            expect(page.get_by_text('ตรวจสอบเบอร์ติดต่อร้าน',exact=False)).to_be_visible()
            phone.fill('000-000-0000')
            holiday=form.get_by_label('วันหยุด ค.ศ.',exact=False)
            holiday.fill('2026-02-30')
            button('บันทึกการตั้งค่าร้าน').click()
            expect(page.get_by_text('ตรวจสอบวันหยุด',exact=False)).to_be_visible()
            assert shop['opening_hours']=={}
            holiday.fill('2026-12-31, 2027-01-01')
            form.get_by_label('หัวข้อหน้าร้านตามเทศกาล').fill('QA ปีใหม่')
            form.get_by_label('สีหัวร้าน').fill('#690029')
            button('บันทึกการตั้งค่าร้าน').click()
            expect(page.get_by_text('บันทึกการตั้งค่าร้านแล้ว')).to_be_visible()
            expect(page.locator('header h1')).to_have_text('QA ปีใหม่')
            expect(page.locator('header nav b')).to_have_text('QA ซุปซุป หม่าล่า')
            expect(page.get_by_text('เวลาเปิดร้าน 16:00–22:00 น.')).to_be_visible()
            assert shop['opening_hours']['holidays']==['2026-12-31','2027-01-01']
            assert shop['store_theme']['color']=='#690029'
            dial=page.get_by_role('link',name='โทรหาร้าน 0000000000')
            expect(dial).to_have_attribute('href','tel:0000000000')
            phone.fill('')
            button('บันทึกการตั้งค่าร้าน').click()
            expect(dial).to_have_count(0)
            assert shop['store_theme']['color']=='#690029'
            print('PASS public contact validation, phone link and removal')
            button('หน้าร้าน').click()
            button('เพิ่มจำนวน QA Water').click()
            submit=button('ยืนยันสั่งอาหาร')
            expect(submit).to_be_enabled()
            switch('within_hours',False)
            expect(submit).to_be_disabled()
            switch('within_hours',True)
            expect(submit).to_be_enabled()
            for width in (390,768,1366):
                page.set_viewport_size(dict(width=width,height=844))
                assert page.evaluate('document.documentElement.scrollWidth<=innerWidth'),width
            print('PASS shop settings, holidays, theme, closed and reopened cart, widths')
            return
        if batch=='alerts':
            button('สต็อกเพิ่มเติม').click()
            page.get_by_label('มุมมองสต็อก').select_option('table')
            low = page.locator('.stock-low').first
            expect(low).to_be_visible()
            switch('low_stock_alert',False)
            expect(low).to_be_hidden()
            switch('low_stock_alert',True)
            expect(low).to_be_visible()
            print('PASS low stock',flush=True)
            button('การเงิน').click()
            selector=page.get_by_label('รูปแบบรายงาน')
            selector.select_option('target')
            goal=page.get_by_label('เป้าหมายยอดขายสำหรับช่วงที่เลือก (บาท)')
            expect(goal).to_be_visible()
            switch('sales_goals',False)
            expect(goal).to_be_hidden()
            switch('show_costs',False)
            expect(selector.locator('option')).to_have_count(7)
            switch('sales_goals',True)
            expect(goal).to_be_visible()
            switch('show_costs',True)
            expect(selector.locator('option')).to_have_count(10)
            print('PASS costs and goals',flush=True)
            return
        if batch and role=='owner':
            button('รีวิว').click()
            reply = button('บันทึกคำตอบ')
            for key in ('review_reply','reviews_enabled'):
                expect(reply).to_be_visible()
                switch(key,False)
                expect(reply).to_be_hidden()
                switch(key,True)
                expect(reply).to_be_visible()
                print('PASS owner',key,flush=True)
            return
        if batch and role=='pos':
            button('POS รับชำระเงิน').click()
            page.on('dialog',lambda dialog:dialog.accept())
            page.evaluate('''() => {
                const open = window.open.bind(window);
                window.printJobs = [];
                window.open = (...args) => {
                    const popup = open(...args);
                    popup.print = () => {window.printJobs.push(popup.document.body.innerText); popup.close()};
                    return popup;
                };
            }''')
            button('QA Water 15.00 บาท').click()
            page.get_by_role('spinbutton',name='เงินสดที่รับ').fill('20')
            button('บันทึกขายเงินสดจริง').click()
            page.wait_for_function('window.printJobs.length === 1')
            assert 'QA POS' in page.evaluate('window.printJobs[0]')
            # Allow the three-second duplicate receipt guard to expire before reprinting.
            page.wait_for_timeout(3100)
            for key,name in [('print_receipt','พิมพ์ใบเสร็จ'),('print_kitchen','พิมพ์ใบสั่งอาหาร')]:
                expect(button(name)).to_be_visible()
                switch(key,False)
                expect(button(name)).to_be_hidden()
                switch(key,True)
                expect(button(name)).to_be_visible()
                button(name).click()
                print('PASS POS',key,flush=True)
            page.wait_for_function('window.printJobs.length === 3')
            jobs=page.evaluate('window.printJobs')
            assert 'ใบสั่งอาหาร' in jobs[-1] and all('MT-LOCAL-RECEIPT' in job for job in jobs)
            assert len(receipts)==1
            print('PASS auto print and reprint',flush=True)
            return
        for width,height in ((390,844),(768,1024),(1366,768)):
            page.set_viewport_size({'width':width,'height':height})
            for name in OWNER_MENUS:
                assert button(name).is_visible() == (role=='owner'), (role,name)
            assert button('POS รับชำระเงิน').is_visible()==(role in ('owner','pos'))
            assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), (role,width)
            print(f'PASS navigation {role} {width}x{height}',flush=True)
        if role=='owner':
            button('การเงิน').click()
            selector=page.get_by_label('รูปแบบรายงาน')
            reports=list(selector.locator('option').evaluate_all('opts => opts.map(o => o.value)'))
            assert len(reports)==10
            for name in reports:
                selector.select_option(name)
                flags['report_'+name]=False
                page.evaluate("window.dispatchEvent(new Event('focus'))")
                option=selector.locator(f'option[value="{name}"]')
                expect(option).to_have_count(0)
                assert selector.input_value()!=name
                flags['report_'+name]=True
                page.evaluate("window.dispatchEvent(new Event('focus'))")
                expect(option).to_have_count(1)
                print(f'PASS report switch {name}',flush=True)
        if role=='pos':
            button('POS รับชำระเงิน').click()
            goods=page.get_by_role('heading',name='สินค้าทั่วไป')
            expect(goods).to_be_visible()
            for enabled in (False,True):
                flags['product_sales']=enabled
                page.evaluate("window.dispatchEvent(new Event('focus'))")
                if enabled:
                    expect(goods).to_be_visible()
                else:
                    expect(goods).to_have_count(0)
            print('PASS live piece-sale switch in POS',flush=True)
            controls = [
                ('hold_bills',button('พักบิล')),
                ('qr_enabled',button('สร้าง QR รับเงิน')),
                ('cash_enabled',button('บันทึกขายเงินสดจริง')),
                ('customer_display',button('เปิดจอแสดงผลลูกค้า')),
                ('food_notes',page.get_by_label('หมายเหตุถ้วย')),
                ('coupons_enabled',page.get_by_placeholder('กรอกรหัสคูปอง',exact=True)),
                ('choose_soup',page.locator('select').filter(has=page.get_by_role('option',name='เลือกน้ำซุป / แห้ง'))),
            ]
            for key,control in controls:
                expect(control).to_be_visible()
                flags[key]=False
                page.evaluate("window.dispatchEvent(new Event('focus'))")
                expect(control).to_be_hidden()
                flags[key]=True
                page.evaluate("window.dispatchEvent(new Event('focus'))")
                expect(control).to_be_visible()
                print(f'PASS POS input switch {key}',flush=True)
            bowl_select=page.get_by_role('combobox',name='ถ้วยที่',exact=True)
            bowl_select.select_option('2')
            flags['multiple_bowls']=False
            page.evaluate("window.dispatchEvent(new Event('focus'))")
            expect(bowl_select.locator('option')).to_have_count(1)
            expect(bowl_select).to_have_value('1')
            flags['multiple_bowls']=True
            page.evaluate("window.dispatchEvent(new Event('focus'))")
            expect(bowl_select.locator('option')).to_have_count(10)
            expect(bowl_select).to_have_value('1')
            print('PASS one bowl remains selected after toggling multiple bowls',flush=True)
            button('QA Water 15.00 บาท').click()
            pos = page.locator('section').filter(has=page.get_by_role('heading',name='POS หน้าร้าน',exact=True)).last
            customer = pos.get_by_label('ชื่อ',exact=True)
            phone = pos.get_by_label('เบอร์โทรศัพท์',exact=True)
            coupon = pos.get_by_placeholder('กรอกรหัสคูปอง',exact=True)
            customer.fill('QA held customer')
            phone.fill('0800000000')
            coupon.fill('QAHELD')
            button('พักบิล').click()
            for field in (customer,phone,coupon):
                expect(field).to_have_value('')
            button('เรียกกลับ').click()
            expect(customer).to_have_value('QA held customer')
            expect(phone).to_have_value('0800000000')
            expect(coupon).to_have_value('QAHELD')
            button('ล้างตะกร้า').click()
            for field in (customer,phone,coupon):
                expect(field).to_have_value('')
            print('PASS held bill restores customer and coupon and isolates the next checkout',flush=True)
            button('QA Water 15.00 บาท').click()
            page.get_by_role('spinbutton',name='เงินสดที่รับ').fill('20')
            page.on('dialog',lambda dialog:dialog.accept())
            button('บันทึกขายเงินสดจริง').click()
            history=page.locator('section').filter(has=page.get_by_role('heading',name='ใบเสร็จและประวัติรับเงินทุกช่องทาง')).last
            expect(history.get_by_text('MT-LOCAL-RECEIPT',exact=True)).to_be_visible()
            expect(history.get_by_text('MT-LOCAL-RECEIPT',exact=True)).to_have_count(1)
            assert len(receipts)==1
            print('PASS receipt history updates after payment',flush=True)
        staff['is_active']=False
        page.evaluate("window.dispatchEvent(new Event('focus'))")
        expect(page.get_by_label('อีเมล')).to_be_visible()
        expect(button('ออเดอร์')).to_have_count(0)
        print(f'PASS inactive {role} signed out',flush=True)
    finally:
        context.close()


if __name__=='__main__':
    with ThreadingHTTPServer(('127.0.0.1',0),partial(SimpleHTTPRequestHandler,directory=str(ROOT/'dist'))) as server:
        Thread(target=server.serve_forever,daemon=True).start()
        with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=os.getenv('CHROMIUM_PATH') or which('chromium'))
            batch = os.getenv('QA_SWITCH_BATCH')
            roles = {'signage': ('owner',), 'export': ('owner',), 'store': ('owner',), 'acceptance': ('owner',), 'catalog': ('owner',), 'alerts': ('owner',), '1': ('owner','pos')}
            roles['settings']=roles['owner-save']=roles['rates']=('owner',)
            for role in roles.get(batch,PERMISSIONS):
                check_role(browser,f'http://127.0.0.1:{server.server_port}',role,batch)
            browser.close()
        server.shutdown()
