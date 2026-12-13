"""Additional negative device cases. Only local build assets can reach the network."""
import json
import sys
import os
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from shutil import which
from threading import Thread
from uuid import uuid4
from playwright.sync_api import expect, sync_playwright
from device_334_browser import LocalShop, ROOT


def no_gps(page,shop,button):
    page.evaluate("Object.defineProperty(navigator,'geolocation',{value:undefined})")
    button('เพิ่มจำนวน QA Drink').click()
    button('จัดส่ง').click()
    button('ระบุตำแหน่ง GPS').click()
    expect(page.get_by_text('อุปกรณ์นี้ไม่รองรับการระบุตำแหน่ง GPS')).to_be_visible()
    assert not shop.coords and not shop.tries


def weight(page,shop,button):
    button('แบบน้ำ').click()
    button('QA Soup').click()
    select=page.get_by_label('เลือกน้ำหนัก').first
    expect(select).to_be_visible()
    values=select.locator('option').evaluate_all('opts=>opts.map(o=>o.value)')
    assert '0' not in values and '-10' not in values and '155' not in values
    # Correct a gross reading before adding the item, then rotate the tablet.
    select.select_option('200')
    select.select_option(str(200-100))
    page.set_viewport_size(dict(width=1024,height=768))
    expect(select).to_have_value('100')
    button('+ เพิ่มใส่ตะกร้า').first.click()
    expect(page.locator('.line').filter(has_text='ยอดชำระทั้งหมด').get_by_text('25.00 บาท',exact=True)).to_be_visible()
    assert not shop.tries


def camera_cancel(page,shop,button):
    shop.order.update(payment_method='promptpay',order_status='pending',acceptance_required=False)
    entry=dict(id=shop.order['order_id'],number=shop.order['order_number'],token=uuid4().hex*2)
    page.evaluate("x=>localStorage.setItem('mala-tracking-v1',JSON.stringify([x]))",entry)
    page.reload()
    button('ติดตามออเดอร์').click()
    button('ชำระผ่าน QR Code').click()
    expect(page.get_by_alt_text('PromptPay QR')).to_be_visible()
    field=page.locator('input[type=file]')
    send=button('ส่งหลักฐานการชำระเงิน')
    good=page.get_by_alt_text('PromptPay QR').screenshot()
    field.set_input_files(dict(name='sample.png',mimeType='image/png',buffer=good))
    expect(send).to_be_enabled()
    with page.expect_file_chooser():
        page.get_by_role('button',name='แนบสลิปการโอนเงิน').click()
    expect(send).to_be_disabled()
    for data in (b'',bytes(5242881)):
        field.set_input_files(dict(name='qa.png',mimeType='image/png',buffer=data))
        expect(send).to_be_disabled()
        expect(page.get_by_text('กรุณาเลือกรูป JPG PNG หรือ WEBP ไม่เกิน 5 MB')).to_be_visible()
        field.set_input_files([])
        expect(send).to_be_disabled()
    field.set_input_files(dict(name='invalid.txt',mimeType='text/plain',buffer=b'QA'))
    expect(send).to_be_disabled()
    assert shop.uploads==0


if __name__=='__main__':
    assert json.loads((ROOT/'dist/preview-version.json').read_text())['branch']=='test-order-system'
    with ThreadingHTTPServer(('127.0.0.1',0),partial(SimpleHTTPRequestHandler,directory=str(ROOT/'dist'))) as server:
        Thread(target=server.serve_forever,daemon=True).start()
        with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=os.getenv('CHROMIUM_PATH') or which('chromium'))
            for test in [no_gps,weight,camera_cancel]:
                if sys.argv[1:] and test.__name__ not in sys.argv[1:]:
                    continue
                shop=LocalShop('required')
                ctx=browser.new_context(service_workers='block',viewport=dict(width=768,height=1024),has_touch=True)
                ctx.route('**/*',shop.route)
                page=ctx.new_page()
                page.set_default_timeout(7000)
                page.goto(f'http://127.0.0.1:{server.server_port}')
                test(page,shop,lambda name:page.get_by_role('button',name=name,exact=True))
                print('PASS',test.__name__)
                ctx.close()
            browser.close()
        server.shutdown()
