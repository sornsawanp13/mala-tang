"""Shop owner imports synthetic QR images. All HTTP is local or mocked."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
import os
from threading import Thread
from PIL import Image,ImageDraw
from playwright.sync_api import expect,sync_playwright
from merchant_qr_browser import QR, ROOT, STATIC, OTHER, button, login, fake_image, decode


def poster(qr,fmt,extra=None,rotate=False):
    img=Image.new('RGB',(910,880) if extra else (600,880),'white')
    draw=ImageDraw.Draw(img)
    draw.rectangle((0,0,img.width-1,90),fill='#ffd321')
    draw.text((45,45),'QA ONLY - MERCHANT QR / NO PAYMENT',fill='black')
    img.paste(Image.open(BytesIO(fake_image(qr))),(15 if extra else 85,200))
    if extra:
        img.paste(Image.open(BytesIO(fake_image(extra))),(460,200))
    if rotate:
        img=img.transpose(Image.Transpose.ROTATE_90)
    out=BytesIO()
    img.save(out,format=fmt,quality=82)
    return dict(name='qa.'+fmt.lower(),mimeType='image/'+fmt.lower(),buffer=out.getvalue())


def check(page,s):
    login(page)
    button(page,'ตั้งค่าการชำระเงิน').click()
    pic=page.locator('input[type=file]').last
    preview=page.get_by_alt_text('ตัวอย่าง QR ร้านค้าคงที่')
    for fmt,code in [('JPEG',STATIC),('WEBP',OTHER),('PNG',STATIC)]:
        pic.set_input_files(poster(code,fmt))
        expect(page.get_by_text('อ่าน QR ได้แล้ว',exact=False)).to_be_visible()
        assert decode(preview)==code
        print('PASS',fmt)
    save=button(page,'บันทึกการตั้งค่าชำระเงิน')
    page.get_by_role('checkbox',name='QR ร้านค้าคงที่',exact=True).check()
    page.get_by_role('combobox',name='รูปแบบหลัก').select_option('static')
    page.get_by_role('checkbox',name='รับเงินผ่าน QR',exact=True).check()
    page.once('dialog',lambda d:d.accept())
    save.click()
    expect(page.get_by_text('บันทึกการตั้งค่าชำระเงินแล้ว',exact=False)).to_be_visible()
    assert s.config['qr_revision']==1
    # Try different destinations, the same one twice and a non-payment QR.
    for label,photo in [
        ('two recipients',poster(OTHER,'PNG',STATIC)),
        ('vertical',poster(STATIC,'JPEG',OTHER,True)),
        ('repeated',poster(OTHER,'WEBP',OTHER)),
        ('shop and link',poster(OTHER,'PNG','https://example.invalid/'))
    ]:
        pic.set_input_files(photo)
        expect(page.get_by_text('ยังไม่เปลี่ยน QR เดิม',exact=False)).to_be_visible()
        expect(save).to_be_disabled()
        expect(page.get_by_role('combobox',name='แก้ไขบัญชี',exact=True)).to_be_disabled()
        assert decode(preview)==STATIC
        page.locator('form').filter(has=save).evaluate('(form)=>form.requestSubmit()')
        assert s.config['qr_revision']==1 and s.confirmed==0
        button(page,'ยกเลิกการเปลี่ยนรูป QR').click()
        expect(save).to_be_enabled()
        assert decode(preview)==STATIC
        print('PASS blocked',label)
    for fmt in ['PNG','WEBP']:
        out=BytesIO()
        frames=[Image.open(BytesIO(fake_image(x))).convert('RGB') for x in [OTHER,STATIC]]
        frames[0].save(out,format=fmt,save_all=True,append_images=frames[1:],duration=250,loop=0)
        pic.set_input_files(dict(name='two.'+fmt.lower(),mimeType='image/'+fmt.lower(),buffer=out.getvalue()))
        expect(page.get_by_text('ใช้ภาพนิ่ง',exact=False)).to_be_visible()
        expect(save).to_be_disabled()
        button(page,'ยกเลิกการเปลี่ยนรูป QR').click()
        assert decode(preview)==STATIC
        print('PASS blocked animated',fmt)
    # A valid unsaved draft followed by a bad image must not replace the saved recipient.
    pic.set_input_files(poster(OTHER,'PNG'))
    expect(page.get_by_text('อ่าน QR ได้แล้ว',exact=False)).to_be_visible()
    assert decode(preview)==OTHER
    pic.set_input_files(poster(OTHER,'PNG',STATIC))
    expect(page.get_by_text('พบหลาย QR ในภาพ',exact=False)).to_be_visible()
    expect(save).to_be_disabled()
    button(page,'ยกเลิกการเปลี่ยนรูป QR').click()
    assert decode(preview)==STATIC
    assert s.config['qr_revision']==1 and s.config['qr_profiles']['accounts'][0]['code']==STATIC
    print('PASS restored saved recipient after discarded draft')


if __name__=='__main__':
    assert json.loads((ROOT/'dist/preview-version.json').read_text())['branch']=='test-order-system'
    with ThreadingHTTPServer(('127.0.0.1',0),partial(SimpleHTTPRequestHandler,directory=str(ROOT/'dist'))) as server:
        Thread(target=server.serve_forever,daemon=True).start()
        with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=os.environ['CHROMIUM_PATH'])
            s=QR()
            ctx=browser.new_context(viewport=dict(width=1024,height=768),service_workers='block')
            ctx.route('**/*',s.route)
            page=ctx.new_page()
            page.set_default_timeout(7000)
            page.goto(f'http://127.0.0.1:{server.server_port}')
            check(page,s)
            browser.close()
        server.shutdown()
