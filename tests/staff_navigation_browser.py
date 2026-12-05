"""Role-specific navigation and live feature changes on the test build.
Auth and REST responses are fixtures. This suite never accesses Supabase.
"""
import base64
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


def check_role(browser, origin, role):
    actor = str(uuid4())
    email = f'{role}@example.com'
    user = {'id': actor, 'email': email, 'aud': 'authenticated', 'role': 'authenticated'}
    flags = {row['key']: True for row in json.loads((ROOT/'src/featureCatalog.json').read_text())}
    flags.update(slip_mode='none',auto_print=False)
    staff = dict(user_id=actor, is_active=True, role='owner' if role=='owner' else 'staff',
                 permissions=PERMISSIONS[role], display_name=role)
    def encode(value):
        return base64.urlsafe_b64encode(json.dumps(value).encode()).decode().rstrip('=')
    now = int(time.time())
    token = '.'.join([encode({'alg':'HS256','typ':'JWT'}),encode(dict(user, iat=now,exp=now+3600)), 'fixture'])
    receipts = []
    shift_id = str(uuid4())
    product_id = str(uuid4())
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
        elif table == 'read_customer_catalog_326':
            answer = {'products':[{'id':product_id,'name':'QA Water','unit_name':'ขวด','price':15,'sold_out':False}]}
        elif table == 'products':
            answer = [{'id':product_id,'name':'QA Water','unit_name':'ขวด','price':15,'is_available':True}]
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
            answer = [dict(channel='pos',name_mode='optional',phone_mode='optional')]
        elif table == 'quote_promotion_cart_329':
            answer = dict(valid=True,net_amount=request.post_data_json['p_subtotal'])
        elif table == 'shop_finance_report_327':
            answer = None
        elif table == 'shop_settings':
            answer = {'price_per_100g':25}
        elif 'application/vnd.pgrst.object' in request.headers.get('accept',''):
            answer = {}
        else:
            answer = []
        route.fulfill(json=answer)
    context = browser.new_context(service_workers='block')
    context.route('**/*',backend)
    try:
        page=context.new_page()
        page.goto(origin)
        button=lambda name:page.get_by_role('button',name=name,exact=True)
        button('หลังร้าน').click()
        page.get_by_label('อีเมล').fill(email)
        page.get_by_label('รหัสผ่าน').fill('local fixture')
        button('เข้าสู่ระบบ').click()
        expect(button('ออเดอร์')).to_be_visible()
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
                ('qr_enabled',button('สร้าง QR PromptPay')),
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
            for role in PERMISSIONS:
                check_role(browser,f'http://127.0.0.1:{server.server_port}',role)
            browser.close()
        server.shutdown()
