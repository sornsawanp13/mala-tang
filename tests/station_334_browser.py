"""Simulated QA station for the existing test build. No outbound requests.
Run individual cases by passing switches, costs, terminal, phone, tablet.
"""
import base64
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import sys
import time
from shutil import which
from threading import Thread
from urllib.parse import urlsplit
from uuid import uuid4
from playwright.sync_api import expect, sync_playwright

from device_334_browser import LocalShop, TARGET, ROOT


class Station(LocalShop):
    def __init__(self):
        super().__init__('required')
        self.flags.update(auto_print=True, signage_ads=False)
        self.staff = dict(user_id=str(uuid4()), is_active=True, role='owner', display_name='QA', permissions={})
        self.shift = str(uuid4())
        self.receipts = []
        self.patches = []
        self.costs = {}
        self.input_id = str(uuid4())
        self.output_id = str(uuid4())
        self.recipe_id = str(uuid4())
        self.recipe = dict(name='QA Soup', output_resource_id=self.output_id, output_quantity=1,
                           parts=[dict(resource_id=self.input_id,base_quantity=2)])
        self.recipes_saved = 0
        self.remote = {}
        self.user = dict(id=self.staff['user_id'],aud='authenticated',role='authenticated')

    def route(self,route):
        req=route.request
        url=urlsplit(req.url)
        if url.hostname!=TARGET:
            return super().route(route)
        name=url.path.split('/')[-1]
        if url.path=='/auth/v1/token':
            def encode(row):
                return base64.urlsafe_b64encode(json.dumps(row).encode()).decode().rstrip('=')
            clock=int(time.time())
            fixture='.'.join([encode(dict(alg='HS256',typ='JWT')),encode(dict(self.user,iat=clock,exp=clock+3600)),'fixture'])
            result=dict(access_token=fixture,refresh_token='fixture',token_type='bearer',expires_in=3600,user=self.user)
        elif url.path=='/auth/v1/user':
            result=self.user
        elif name=='admin_users':
            result=[self.staff]
        elif name=='checkout_contact_rules':
            result=[dict(channel=c,name_mode='optional',phone_mode='optional') for c in ('pos','takeaway','dine_in')]
        elif name=='read_payment_channels':
            result=dict(cash_enabled=self.flags['cash_enabled'],qr_enabled=self.flags['qr_enabled'],
                        pos_qr_enabled=self.flags['qr_enabled'])
        elif name=='save_shop_features':
            args=req.post_data_json
            assert args['p_old']==self.flags
            self.patches.append(args['p_new'])
            self.flags.update(args['p_new'])
            result=self.flags
        elif name=='shop_finance_report_327':
            result=dict(daily=[],orders=[],items=[],expenses=[],income=[])
        elif name=='inventory_costs':
            if req.method=='POST':
                entry=req.post_data_json
                key='product_id' if 'product_id' in entry else 'ingredient_id'
                assert 'on_conflict='+key in url.query
                self.costs[entry[key]]=entry
                result=None
            else:
                result=list(self.costs.values())
        elif name=='inventory_recipes':
            result=[dict(self.recipe,id=self.recipe_id,active=True)]
        elif name=='inventory_recipe_parts':
            result=[dict(part,recipe_id=self.recipe_id) for part in self.recipe['parts']]
        elif name=='inventory_resources':
            result=[dict(id=self.input_id,name='QA input',active=True),dict(id=self.output_id,name='QA output',active=True)]
        elif name=='save_inventory_recipe_302':
            args=req.post_data_json
            assert args['p_recipe_id']==self.recipe_id
            self.recipe=args['p_recipe']
            self.recipes_saved+=1
            result=self.recipe_id
        elif name=='products':
            result=[dict(self.product,is_available=True,stock_quantity=12)]
        elif name=='pos_shifts':
            result=[dict(id=self.shift,opened_at='2026-12-13T09:00:00Z',opening_cash=100)]
        elif name in ('pos_receipts','pos_print_receipts'):
            result=self.receipts.copy()
        elif name=='publish_pos_display':
            self.remote=req.post_data_json['p_payload']
            result=True
        elif name=='read_pos_display':
            result=self.remote
        elif name=='pos_checkout_contact':
            args=req.post_data_json
            assert args['p_products']==[dict(product_id=self.product['id'],quantity=1)]
            assert args['p_payment_method']=='cash' and args['p_received']==20 and not self.receipts
            order=dict(order_number='QA-CASH',total_amount=15,order_items=[],order_bowls=[],order_product_items=[])
            self.receipts.append(dict(order_id=str(uuid4()),orders=order,amount=15,received=20,change_amount=5,
                                      cashier_name='QA POS',method='cash',created_at='2026-12-13T09:00:00Z'))
            result=dict(order,order_id=self.receipts[0]['order_id'],success=True,payment_status='paid')
        else:
            return super().route(route)
        if result is None:
            return route.fulfill(body='null',content_type='application/json')
        route.fulfill(json=result)


def button(page,label):
    return page.get_by_role('button',name=label,exact=True)


def login(page):
    button(page,'หลังร้าน').click()
    page.get_by_label('อีเมล').fill(str(uuid4())+'@example.invalid')
    page.get_by_label('รหัสผ่าน').fill(str(uuid4()))
    button(page,'เข้าสู่ระบบ').click()
    expect(button(page,'ออเดอร์')).to_be_visible()


def switches(page,shop):
    login(page)
    button(page,'เปิด–ปิดระบบและฟีเจอร์').click()
    catalog=json.loads((ROOT/'src/featureCatalog.json').read_text())
    assert len(catalog)==len(shop.flags)==70
    base=shop.flags.copy()
    for entry in catalog:
        key=entry['key']
        mode=key=='slip_mode'
        control=page.get_by_role('combobox' if mode else 'switch',name=entry['label'],exact=not mode)
        for value in (['optional','none','required'] if mode else [not base[key],base[key]]):
            if mode:
                control.select_option(value)
            else:
                control.set_checked(value)
            button(page,'ตรวจสอบผลกระทบ').click()
            with page.expect_response('**/rpc/save_shop_features'):
                button(page,'ยืนยันบันทึก').click()
            expect(button(page,'ตรวจสอบผลกระทบ')).to_be_disabled()
            expect(page.get_by_text('บันทึกแล้ว',exact=True)).to_be_visible()
            assert shop.patches[-1]=={key:value} and shop.flags==dict(base,**{key:value}),key
            if mode:
                expect(control).to_have_value(value)
            else:
                expect(control).to_be_checked(checked=value)
    assert shop.flags==base and len(shop.patches)==141
    print('PASS independent UI switches 69 x 2 and 3 slip modes, 141 single-field writes and readbacks')


def costs(page,shop):
    login(page)
    button(page,'การเงิน').click()
    editor=page.locator('details').filter(has_text='ต้นทุนวัตถุดิบและสินค้าต่อหน่วย').last
    editor.locator('summary').click()
    picker=editor.locator('select')
    for category,item,first,second in [('ingredient',shop.ingredient,'0.05','0.06'),('product',shop.product,'3','4')]:
        picker.select_option(category+':'+item['id'])
        editor.locator('input').fill(first)
        with page.expect_response('**/inventory_costs?*'):
            button(editor,'บันทึกต้นทุน').click()
        expect(editor.get_by_text('บันทึกต้นทุนต่อหน่วยแล้ว')).to_be_visible()
        assert shop.costs[item['id']]['unit_cost']==float(first)
        editor.locator('input').fill(second)
        with page.expect_response('**/inventory_costs?*'):
            button(editor,'บันทึกต้นทุน').click()
        assert shop.costs[item['id']]['unit_cost']==float(second)
    button(page,'สูตรผลิต').click()
    button(page,'แก้ไข').first.click()
    expect(page.get_by_label('ชื่อสูตร')).to_have_value('QA Soup')
    page.get_by_label('ชื่อสูตร').fill('QA revised')
    page.get_by_label('ปริมาณผลผลิต').fill('2')
    page.get_by_placeholder('ปริมาณหน่วยหลัก').fill('5')
    button(page,'บันทึกสูตร').click()
    expect(page.get_by_text('บันทึกสำเร็จ',exact=True)).to_be_visible()
    assert shop.recipe==dict(name='QA revised',output_quantity=2,output_resource_id=shop.output_id,
                              parts=[dict(resource_id=shop.input_id,base_quantity=5)]) and shop.recipes_saved==1
    button(page,'แก้ไข').first.click()
    expect(page.get_by_label('ชื่อสูตร')).to_have_value('QA revised')
    expect(page.get_by_placeholder('ปริมาณหน่วยหลัก')).to_have_value('5')
    button(page,'การเงิน').click()
    editor.locator('summary').click()
    for category,item,value in [('ingredient',shop.ingredient,'0.06'),('product',shop.product,'4')]:
        picker.select_option(category+':'+item['id'])
        expect(editor.locator('input')).to_have_value(value)
    print('PASS UI edit and reload cost per gram, per unit, recipe quantity and output')


def terminal(page,shop):
    login(page)
    button(page,'POS รับชำระเงิน').click()
    page.on('dialog',lambda d:d.accept())
    page.evaluate("""() => {
        const open = window.open.bind(window);
        window.jobs = [];
        window.open = (...args) => {
            const popup = open(...args);
            if (args[0] || !popup) return popup;
            popup.print = () => {window.jobs.push(popup.document.body.innerText);popup.close()};
            return popup;
        };
    }""")
    with page.context.expect_page() as opened:
        button(page,'เปิดจอแสดงผลลูกค้า').click()
    display=opened.value
    display.set_viewport_size(dict(width=1366,height=768))
    page.bring_to_front()
    button(page,'QA Drink 15.00 บาท').click()
    expect(display.get_by_text('15.00 บาท',exact=True).last).to_be_visible()
    page.get_by_role('spinbutton',name='เงินสดที่รับ').fill('20')
    button(page,'บันทึกขายเงินสดจริง').click()
    page.wait_for_function('window.jobs.length===1')
    expect(display.get_by_text('รับ 20.00 บาท · ทอน 5.00 บาท')).to_be_visible()
    button(page,'พิมพ์ใบเสร็จ').click()
    button(page,'พิมพ์ใบสั่งอาหาร').click()
    button(page,'พิมพ์ใบสั่งอาหาร').click()
    assert page.evaluate('window.jobs.length')==2
    # A deliberate later reprint must still be available.
    page.wait_for_timeout(3100)
    button(page,'พิมพ์ใบเสร็จ').click()
    page.wait_for_function('window.jobs.length===3')
    jobs=page.evaluate('window.jobs')
    assert len(shop.receipts)==1 and all('QA-CASH' in t for t in jobs)
    # Simulate both common driver behaviours. The app itself cannot
    # select when a printer-controlled drawer opens.
    every_job=[i for i,_ in enumerate(jobs)]
    first_receipt=set()
    for doc in jobs:
        if 'ใบเสร็จรับเงิน' in doc and 'เงินสด' in doc:
            first_receipt.add(doc.split('ใบเสร็จรับเงิน')[1].strip().splitlines()[0])
    assert first_receipt=={'QA-CASH'} and len(every_job)==3 and 'ใบสั่งอาหาร' in jobs[1] and jobs[0]==jobs[2]
    print('PASS register, second screen, one cash bill, two repeats blocked, three intended jobs. Drawer model per-job=3 deduplicated=1')


def phone(page,shop,case):
    # The Chromium fake camera is the only allowed media source.
    shop.order.update(payment_method='promptpay',order_status='pending',acceptance_required=False)
    entry=dict(id=shop.order['order_id'],number=shop.order['order_number'],token=uuid4().hex*2)
    page.evaluate("x=>localStorage.setItem('mala-tracking-v1', JSON.stringify([x]))",entry)
    page.reload()
    button(page,'ติดตามออเดอร์').click()
    button(page,'ชำระผ่าน QR Code').click()
    expect(page.get_by_alt_text('PromptPay QR')).to_be_visible()
    data=page.evaluate("""async()=>{
      const stream=await navigator.mediaDevices.getUserMedia({video:true,audio:false});
      try {
        const video=document.createElement('video');video.muted=true;
        video.srcObject=stream;await video.play();
        const canvas=document.createElement('canvas');
        canvas.width=video.videoWidth;canvas.height=video.videoHeight;
        const ctx=canvas.getContext('2d');ctx.drawImage(video,0,0);
        ctx.fillStyle='white';ctx.font='22px sans-serif';ctx.fillText('QA TEST',20,38);
        return [canvas.width,canvas.height,canvas.toDataURL('image/png').split(',')[1]];
      } finally {stream.getTracks().forEach(t=>t.stop())}
    }""")
    width,height,encoded=data
    image=base64.b64decode(encoded)
    assert width>0 and height>0 and image.startswith(b'\x89PNG')
    field=page.locator('input[type=file]')
    send=button(page,'ส่งหลักฐานการชำระเงิน')
    expect(send).to_be_disabled()
    field.set_input_files(dict(name='qa-camera.png',mimeType='image/png',buffer=image))
    expect(send).to_be_enabled()
    page.evaluate("""() => {
        const original=window.fetch.bind(window);
        window.fetch=async (input,init)=>{
            if (init?.body instanceof FormData) {
                const file=init.body.get('file');
                window.uploadBytes=file.size;
                const request=new Request(input,init);
                return original(request.url,{...init,headers:request.headers,body:await request.arrayBuffer()});
            }
            return original(input,init);
        };
    }""")
    with page.expect_request('**/functions/v1/upload-payment-slip') as request:
        send.click()
    expect(page.get_by_text('ส่งสลิปแล้ว รอร้านตรวจสอบ',exact=False).first).to_be_visible()
    assert shop.uploads==1 and page.evaluate('window.uploadBytes')==len(image)
    assert image in request.value.post_data_buffer
    assert page.evaluate('document.documentElement.scrollWidth<=innerWidth')
    print('PASS',case,'fake camera',width,height,'multipart bytes match, pending review')


def run(browser,origin,case):
    shop=Station()
    mobile=case in ('phone','tablet')
    w,h={'phone':(390,844),'tablet':(1024,768)}.get(case,(1440,900))
    ctx=browser.new_context(viewport=dict(width=w,height=h),has_touch=mobile,is_mobile=mobile,
                            permissions=['camera'] if mobile else [],service_workers='block')
    ctx.route('**/*',shop.route)
    try:
        page=ctx.new_page()
        page.set_default_timeout(6500)
        page.goto(origin)
        if mobile:
            phone(page,shop,case)
        else:
            {'costs':costs,'switches':switches,'terminal':terminal}[case](page,shop)
    finally:
        ctx.close()


if __name__=='__main__':
    assert json.loads((ROOT/'dist/preview-version.json').read_text())['branch']=='test-order-system'
    with ThreadingHTTPServer(('127.0.0.1',0),partial(SimpleHTTPRequestHandler,directory=str(ROOT/'dist'))) as server:
        Thread(target=server.serve_forever,daemon=True).start()
        with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=os.getenv('CHROMIUM_PATH') or which('chromium'),
                args=['--use-fake-device-for-media-stream','--use-fake-ui-for-media-stream'])
            for case in sys.argv[1:] or ['switches','terminal','phone','tablet','costs']:
                run(browser,f'http://127.0.0.1:{server.server_port}',case)
            browser.close()
        server.shutdown()
