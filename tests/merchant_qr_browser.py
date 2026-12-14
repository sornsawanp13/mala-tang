"""No real recipients, login, payment or external requests. Local Playwright only."""
from base64 import b64decode
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
import os
from pathlib import Path
import subprocess
import sys
from threading import Thread
from urllib.parse import urlsplit
from uuid import uuid4

from PIL import Image
import zxingcpp
from playwright.sync_api import expect,sync_playwright
from station_334_browser import Station, ROOT, TARGET, login, button

STATIC='00020101021130470016A0000006770101120115'+'0'*15+'0204TEST53037645802TH6304FABE'
OTHER='00020101021129370016A00000067701011101130066'+'0'*9+'53037645802TH630456EA'
SNAPSHOT='S'+STATIC.encode().hex()


def fake_image(code):
    return subprocess.check_output(['node','-e',"""require('qrcode').toBuffer(process.argv[1],{width:430}).then(b=>process.stdout.write(b))""",code],cwd=ROOT)


def decode(img):
    expect(img).to_be_visible(timeout=10000)
    image=Image.open(BytesIO(b64decode(img.get_attribute('src').split(',')[1])))
    return zxingcpp.read_barcode(image.convert('RGB')).text


class QR(Station):
    def __init__(self):
        super().__init__()
        self.flags.update(auto_print=False,slip_mode='none',sound_enabled=False)
        self.config=dict(id=1,bank_name='',promptpay_target='',cash_enabled=True,
                         slip_mode='none',sound_enabled=False,qr_enabled=False,qr_profiles=None,qr_revision=0)
        self.receiver=SNAPSHOT
        self.confirmed=0
        self.order.update(payment_method='promptpay',total_amount=12,discount_amount=3,
                          acceptance_required=False,order_status='pending',payment_status='pending')
    def route(self,r):
        u=urlsplit(r.request.url)
        if u.hostname!=TARGET:
            return super().route(r)
        name=u.path.split('/')[-1]
        if name=='payment_configuration':
            if r.request.method=='PATCH':
                assert 'qr_revision=eq.'+str(self.config['qr_revision']) in u.query
                if self.config.get('conflict'):
                    return r.fulfill(json=[])
                body=r.request.post_data_json
                assert not body['qr_profiles']['apiEnabled'] and 'data:image/' not in r.request.post_data
                self.config.update(body)
                self.config['qr_revision']+=1
                return r.fulfill(json=[self.config])
            return r.fulfill(json=self.config)
        if name in ('prepare_accepted_payment','prepare_cod_payment'):
            return r.fulfill(json=dict(self.order,success=True,promptpay_id=self.receiver,upload_token=uuid4().hex))
        if name=='pos_checkout_contact':
            assert r.request.post_data_json['p_payment_method']=='promptpay'
            return r.fulfill(json=dict(self.order,success=True,promptpay_id=self.receiver,slip_mode='none'))
        if name=='pos_confirm_qr_sale':
            assert r.request.post_data_json['p_verified'] is True
            self.confirmed+=1
            return r.fulfill(json=True)
        return super().route(r)


def owner(p,s):
    login(p)
    button(p,'ตั้งค่าการชำระเงิน').click()
    expect(p.get_by_role('checkbox',name='Payment API')).to_be_disabled()
    p.get_by_label('ธนาคาร',exact=True).fill('QA Bank')
    upload=p.locator('input[type=file]').last
    def attach(code):
        upload.set_input_files(dict(name='merchant.png',mimeType='image/png',buffer=fake_image(code)))
    attach(OTHER)
    preview=p.get_by_alt_text('ตัวอย่าง QR ร้านค้าคงที่')
    assert decode(preview)==OTHER
    attach(STATIC)
    expect(p.get_by_role('status').filter(has_text='อ่าน QR ได้แล้ว')).to_be_visible()
    assert decode(preview)==STATIC
    attach('SHOP-334-TEST')
    expect(p.get_by_text('ยังไม่เปลี่ยน QR เดิม',exact=False)).to_be_visible()
    assert decode(preview)==STATIC
    expect(button(p,'บันทึกการตั้งค่าชำระเงิน')).to_be_disabled()
    attach(STATIC)
    expect(button(p,'บันทึกการตั้งค่าชำระเงิน')).to_be_enabled()
    p.get_by_role('checkbox',name='QR ร้านค้าคงที่',exact=True).check()
    p.get_by_role('checkbox',name='รับเงินผ่าน QR',exact=True).check()
    p.get_by_role('combobox',name='รูปแบบหลัก').select_option('static')
    button(p,'เพิ่มบัญชีรับเงิน').click()
    p.get_by_label('ธนาคาร',exact=True).fill('Bank B')
    p.get_by_label('หมายเลขพร้อมเพย์',exact=True).fill('0'*10)
    p.get_by_role('combobox',name='บัญชีสำหรับQR ระบุยอดอัตโนมัติ').select_option('1')
    p.get_by_role('checkbox',name='QR ระบุยอดอัตโนมัติ',exact=True).check()
    p.get_by_role('combobox',name='การแนบสลิป').select_option('optional')
    p.get_by_role('checkbox',name='เสียงแจ้งเตือน').check()
    button(p,'บันทึกการตั้งค่าชำระเงิน').click()
    expect(p.get_by_text('บันทึกการตั้งค่าชำระเงินแล้ว',exact=False)).to_be_visible()
    assert s.config['qr_profiles']['accounts'][0]['code']==STATIC and s.config['qr_profiles']['fallback']=='dynamic'
    assert s.config['sound_enabled'] and s.config['slip_mode']=='optional'
    button(p,'โหลดค่าที่บันทึกไว้ใหม่').click()
    assert decode(preview)==STATIC
    p.get_by_role('checkbox',name='QR ร้านค้าคงที่',exact=True).uncheck()
    expect(p.get_by_text('บิลใหม่หลังบันทึก',exact=False)).to_contain_text('Bank B')
    s.config['conflict']=True
    button(p,'บันทึกการตั้งค่าชำระเงิน').click()
    expect(p.get_by_text('มีการเปลี่ยนค่าหรือสิทธิ์ไม่พอ',exact=False)).to_be_visible()
    assert s.config['qr_revision']==1


def customer(p,s,mode):
    if mode=='cod':
        s.order.update(fulfillment_type='delivery',payment_method='cod',cod_payment_type='promptpay',order_status='arrived')
    if mode=='dynamic':
        s.receiver='0'*10
    p.evaluate("x=>localStorage.setItem('mala-tracking-v1', JSON.stringify([x]))",
               dict(id=s.order['order_id'],number=s.order['order_number'],token=uuid4().hex*2))
    p.reload()
    button(p,'ติดตามออเดอร์').click()
    button(p,'ชำระผ่าน QR Code'+(' ปลายทาง' if mode=='cod' else '')).click()
    data=decode(p.get_by_alt_text('PromptPay QR'))
    if mode=='dynamic':
        assert '540512.00' in data and '010212' in data
    else:
        assert data==STATIC
        expect(p.get_by_text('QR ร้านค้า • กรอกยอดตามบิล',exact=False)).to_be_visible()
    expect(p.get_by_text('12.00 บาท',exact=True).first).to_be_visible()
    assert s.confirmed==s.uploads==0


def pos(p,s):
    login(p)
    button(p,'POS รับชำระเงิน').click()
    p.evaluate("""() => {
        window.billFrames = []
        const send = BroadcastChannel.prototype.postMessage
        BroadcastChannel.prototype.postMessage = function(frame) {
          if (frame?.status) window.billFrames.push([frame.status, Boolean(frame.qr)])
          return send.call(this, frame)
        }
    }""")
    with p.context.expect_page() as opened:
        button(p,'เปิดจอแสดงผลลูกค้า').click()
    display=opened.value
    p.bring_to_front()
    button(p,'QA Drink 15.00 บาท').click()
    button(p,'สร้าง QR รับเงิน').click()
    assert decode(p.get_by_alt_text('QR PromptPay'))==STATIC
    assert decode(display.get_by_alt_text('QR PromptPay'))==STATIC
    expect(display.get_by_text('กรอกยอดตามจอ',exact=False)).to_be_visible()
    expect(display.get_by_text('12.00 บาท',exact=True).last).to_be_visible()
    assert not s.confirmed
    button(p,'ยืนยันรับเงินเข้าจริง').click()
    expect(p.get_by_text('รับเงินแล้ว',exact=True).first).to_be_visible()
    assert s.confirmed==1
    p.wait_for_function("window.billFrames.some(([status]) => status === 'paid')")
    frames=p.evaluate("window.billFrames")
    assert ['pending',True] in frames and ['paid',True] not in frames
    expect(display.get_by_alt_text('QR PromptPay')).not_to_be_visible()


if __name__=='__main__':
    assert json.loads((ROOT/'dist/preview-version.json').read_text())['branch']=='test-order-system'
    with ThreadingHTTPServer(('127.0.0.1',0),partial(SimpleHTTPRequestHandler,directory=str(ROOT/'dist'))) as server:
        Thread(target=server.serve_forever,daemon=True).start()
        with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=os.environ['CHROMIUM_PATH'])
            for mode in sys.argv[1:] or ['owner','pos','online','cod','dynamic']:
                shop=QR()
                ctx=browser.new_context(viewport=dict(width=390 if mode in ['online','cod','dynamic'] else 1366,height=844),service_workers='block')
                ctx.route('**/*',shop.route)
                page=ctx.new_page()
                page.on('dialog',lambda d:d.accept())
                page.set_default_timeout(6000)
                page.goto(f'http://127.0.0.1:{server.server_port}')
                if mode=='owner':owner(page,shop)
                elif mode=='pos':pos(page,shop)
                else:customer(page,shop,mode)
                ctx.close()
                print('PASS',mode)
            browser.close()
        server.shutdown()
