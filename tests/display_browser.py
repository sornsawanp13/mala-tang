"""Test the built customer display with a second browser tab as a simulated register."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from os import environ
from pathlib import Path
from shutil import which
from threading import Thread
from uuid import uuid4

from playwright.sync_api import expect, sync_playwright

dist = Path(__file__).resolve().parents[1] / 'dist'
with ThreadingHTTPServer(('127.0.0.1', 0), partial(SimpleHTTPRequestHandler, directory=str(dist))) as server:
    Thread(target=server.serve_forever, daemon=True).start()
    base = f'http://127.0.0.1:{server.server_port}'
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=environ.get('CHROMIUM_PATH') or which('chromium'))
        ctx = browser.new_context(service_workers='block')
        flags = dict(pos_enabled=True, customer_display=True, qr_enabled=True, display_qr=True)
        def backend(route):
            url = route.request.url
            if '/rpc/read_shop_features' in url:
                route.fulfill(json=flags)
            elif '/customer_signage?' in url:
                route.fulfill(json={'settings': {'auto':True,'seconds':1}})
            else:
                route.fulfill(json=None, body='null',content_type='application/json')
        ctx.route('https://wtmzmlwoislumwxrffuj.supabase.co/**', backend)
        display = ctx.new_page()
        register = ctx.new_page()
        session = str(uuid4())
        register.goto(base+'/mala-icon.svg')
        register.evaluate("id => {window.channel=new BroadcastChannel('mala-pos-'+id)}",session)
        display.goto(base+'/?pos-display='+session)
        expect(display.get_by_text('ยินดีต้อนรับ',exact=True)).to_be_visible()
        bill = dict(items=[dict(name='QA',qty=1,amount=1500)], total=1250, discount=250, orderNumber='QA-DISPLAY', online=True)
        def publish(**extra):
            register.evaluate('value => window.channel.postMessage(value)', dict(bill,**extra))
        publish(status='pending',qr='data:image/svg+xml,<svg xmlns="http://www.w3.org/2000/svg"/>')
        expect(display.get_by_alt_text('QR PromptPay')).to_be_visible()
        expect(display.get_by_text('12.50 บาท',exact=True)).to_be_visible()
        expect(display.get_by_text('ยอดก่อนส่วนลด 15.00 บาท')).to_be_visible()
        expect(display.get_by_text('ส่วนลด −2.50 บาท')).to_be_visible()
        flags['pos_enabled']=False
        display.evaluate("window.dispatchEvent(new Event('focus'))")
        expect(display.get_by_text('จอแสดงผลลูกค้าปิดอยู่')).to_be_visible()
        flags.update(pos_enabled=True, qr_enabled=False)
        display.evaluate("window.dispatchEvent(new Event('focus'))")
        expect(display.get_by_text('จอแสดงผลลูกค้าปิดอยู่')).to_have_count(0)
        expect(display.get_by_alt_text('QR PromptPay')).to_have_count(0)
        flags['qr_enabled']=True
        display.evaluate("window.dispatchEvent(new Event('focus'))")
        publish(status='pending',qr='data:image/svg+xml,<svg xmlns="http://www.w3.org/2000/svg"/>')
        expect(display.get_by_alt_text('QR PromptPay')).to_be_visible()
        flags['display_qr']=False
        display.evaluate("window.dispatchEvent(new Event('focus'))")
        expect(display.get_by_alt_text('QR PromptPay')).to_have_count(0)
        publish(status='paid',paid=2000)
        expect(display.get_by_text('ชำระเงินสำเร็จ',exact=True)).to_be_visible()
        expect(display.get_by_text('รับ 20.00 บาท · ทอน 7.50 บาท')).to_be_visible()
        expect(display.get_by_text('ยินดีต้อนรับ',exact=True)).to_be_visible(timeout=4000)
        print('PASS simulated register -> display: pending QR, net total, disabled QR, paid, change, welcome')
        browser.close()
    server.shutdown()
