"""Preview-only diagnostics with synthetic inputs. No external traffic."""
import json
import os
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
from urllib.parse import urlsplit
from playwright.sync_api import expect, sync_playwright
import zxingcpp
from PIL import Image
from io import BytesIO
from station_334_browser import ROOT, Station, login, button


def console_check(browser,origin):
    shop=Station()
    ctx=browser.new_context(service_workers='block')
    ctx.route('**/*',shop.route)
    page=ctx.new_page()
    page.set_default_timeout(5000)
    page.goto(origin)
    login(page)
    button(page,'เปิด–ปิดระบบและฟีเจอร์').click()
    expect(page.get_by_role('switch')).to_have_count(69)
    page.get_by_role('switch').first.click()
    button(page,'ตรวจสอบผลกระทบ').click()
    expect(page.get_by_text('ตรวจสอบก่อนบันทึก',exact=True)).to_be_visible()
    assert '}' not in page.locator('body').inner_text()
    button(page,'กลับไปแก้ไข').click()
    assert not shop.patches
    ctx.close()
    print('PASS feature review and cancel without writing')


def device_check(browser,origin):
    ctx=browser.new_context(permissions=['camera','geolocation'],geolocation={'latitude':1,'longitude':1})
    outbound=[]
    def restrict(route):
        u=urlsplit(route.request.url)
        if u.hostname=='127.0.0.1' and route.request.method=='GET' and u.path in ['/check-334.html','/preview-version.json','/favicon.ico'] and not u.query:
            return route.continue_()
        outbound.append(u.path)
        route.abort()
    ctx.route('**/*',restrict)
    p=ctx.new_page()
    p.set_default_timeout(6000)
    p.goto(origin+'/check-334.html')
    expect(p.locator('#network')).to_contain_text('เชื่อมต่อ Preview ได้')
    for width in [320,390,768,1366]:
        p.set_viewport_size(dict(width=width,height=820))
        assert p.evaluate('document.documentElement.scrollWidth')==width
    with p.expect_popup() as opened:
        p.locator('#display').click()
    expect(opened.value.locator('body')).to_contain_text('75 บาท')
    opened.value.close()
    p.locator('#tare').fill('60')
    p.locator('#gross').fill('50')
    expect(p.locator('#weight')).to_contain_text('มากกว่า 0')
    p.locator('#gross').fill('260')
    expect(p.locator('#weight')).to_have_text('สุทธิ 200 กรัม')
    p.evaluate('() => {window.jobs=0;window.print=()=>window.jobs++}')
    expect(p.locator('#print')).to_be_disabled()
    p.locator('#safe').check()
    p.locator('#width').select_option('58')
    p.locator('#print').click()
    p.evaluate("document.querySelector('#print').click()")
    assert p.evaluate('window.jobs')==1, p.evaluate('window.jobs')
    p.emulate_media(media='print')
    expect(p.locator('main')).to_be_hidden()
    expect(p.locator('#ticket')).to_contain_text('75 บาท')
    p.emulate_media(media='screen')
    code=zxingcpp.read_barcode(Image.open(BytesIO(p.locator('img').screenshot())).convert('RGB'))
    assert code and code.text=='SHOP-334-TEST'
    p.locator('#gps').click()
    expect(p.locator('#g')).to_have_text('รับตำแหน่งได้')
    p.evaluate("""() => {
      const get=navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices)
      navigator.mediaDevices.getUserMedia=async opts=>{try{return window.testStream=await get(opts)}catch(e){window.cause=e.name;throw e}}
    }""")
    p.locator('#camera').click()
    expect(p.locator('#c')).not_to_be_empty(); assert 'ปิดกล้องแล้ว' in p.locator('#c').inner_text(),p.evaluate('window.cause')
    assert p.evaluate("window.testStream.getTracks().every(t=>t.readyState==='ended')")
    ctx.set_offline(True)
    expect(p.locator('#network')).to_contain_text('ยังยืนยัน')
    ctx.set_offline(False)
    expect(p.locator('#network')).to_contain_text('เชื่อมต่อ Preview ได้')
    assert not outbound
    ctx.close()
    print('PASS H1-H7 browser boundaries, 4 widths, non-payment QR, no unexpected requests')


if __name__=='__main__':
    assert json.loads((ROOT/'dist/preview-version.json').read_text())['branch']=='test-order-system'
    with ThreadingHTTPServer(('127.0.0.1',0),partial(SimpleHTTPRequestHandler,directory=str(ROOT/'dist'))) as server:
        Thread(target=server.serve_forever,daemon=True).start()
        with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=os.environ['CHROMIUM_PATH'],args=['--use-fake-device-for-media-stream','--use-fake-ui-for-media-stream'])
            origin=f'http://127.0.0.1:{server.server_port}'
            device_check(browser,origin)
            console_check(browser,origin)
            browser.close()
        server.shutdown()
