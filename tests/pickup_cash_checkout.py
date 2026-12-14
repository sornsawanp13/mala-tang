"""Playwright regression for weighted pickup. Offline by default.
--live mobile or --live desktop creates ONE UNPAID test order on the test preview.
Use CHROMIUM_PATH to select a local Chromium executable.
"""
import argparse
import asyncio
import httpx
import json
import os
from pathlib import Path
from shutil import which
import subprocess
from urllib.parse import urlsplit

from playwright.sync_api import expect, sync_playwright
from playwright.async_api import async_playwright, expect as expect_live

from checkout_retry_browser import API, PREVIEW, forward
from device_334_browser import LocalShop, ROOT

SIZES = {'mobile':(390,844), 'desktop':(1366,768)}
SUBMIT = 'ยืนยันสั่งอาหาร'


class Checkout(LocalShop):
    def __init__(self):
        super().__init__('none')
        self.flags.update(promotions_enabled=False, coupons_enabled=False, cod_enabled=False)
        self.quotes = []
        self.hold = False
        self.delayed = []
        self.phone = 'optional'
        self.rejected = False
        self.outside = False

    def route(self, route):
        r = route.request
        name = urlsplit(r.url).path.split('/')[-1]
        if r.url.startswith(PREVIEW+'/'):
            path = ROOT/'dist'/(urlsplit(r.url).path[1:] or 'index.html')
            if path.is_file() and (ROOT/'dist') in path.resolve().parents:
                return route.fulfill(path=path)
            return route.abort()
        if not r.url.startswith(API+'/'):
            return route.abort()
        if name == 'read_payment_channels':
            return route.fulfill(json=dict(cash_enabled=self.flags['cash_enabled'],qr_enabled=False))
        if name == 'checkout_contact_rules':
            return route.fulfill(json=[dict(channel=c,name_mode='optional',phone_mode=self.phone)
                                       for c in ['takeaway','dine_in']])
        if name == 'read_customer_catalog_326':
            return route.fulfill(json=dict(self.flags, within_hours=not self.outside,
                                           weight_prices={self.ingredient['id']:25},products=[]))
        if name == 'quote_promotion_cart_329':
            self.quotes.append(r.post_data_json)
            if self.hold:
                self.delayed.append(route)
                return
            if self.quotes[-1]['p_code'] == 'BAD':
                return route.fulfill(json=dict(valid=False,message='รหัสไม่ถูกต้อง'))
        if name == 'create-order-326' and self.rejected:
            return route.fulfill(json=dict(rejected=True,message='สินค้าหมด กรุณาเลือกใหม่'))
        return super().route(route)


def pickup(page):
    button = lambda label: page.get_by_role('button',name=label,exact=True).first
    page.get_by_label('เลือกน้ำหนัก').first.select_option('100')
    button('+ เพิ่มใส่ตะกร้า').click()
    button('รับที่ร้าน').click()
    button('ชำระเงินสดที่ร้าน').click()
    expect(page.locator('.checkout-details select')).to_have_value('takeaway')
    phone = page.locator('.checkout-details input[type=tel]')
    expect(phone).to_have_value('')
    assert not phone.evaluate('x=>x.required')
    return phone


def validate(page, shop):
    button = lambda label: page.get_by_role('button',name=label,exact=True).first
    submit = button(SUBMIT)
    status = page.locator('#checkout-status')
    def blocked(reason):
        expect(submit).to_be_disabled()
        expect(status).to_be_visible()
        expect(status).to_contain_text(reason)
        assert submit.get_attribute('aria-describedby') == 'checkout-status'
    def refresh():
        page.evaluate("window.dispatchEvent(new Event('focus'))")
    page.goto(PREVIEW)
    blocked('กรุณาเพิ่ม')
    phone = pickup(page)
    expect(submit).to_be_enabled()
    refresh()
    page.wait_for_timeout(650)
    expect(submit).to_be_enabled()
    assert not shop.quotes
    phone.fill('1234')
    blocked('เบอร์โทรศัพท์')
    phone.clear()
    shop.phone='required'
    refresh()
    blocked('กรุณากรอกเบอร์โทรศัพท์')
    shop.phone='optional'
    refresh()
    expect(submit).to_be_enabled()
    button('＋ เพิ่มถ้วยน้ำจิ้ม').click()
    blocked('น้ำจิ้มถ้วยที่ 1')
    page.locator('.cart .line').filter(has_text='น้ำจิ้มถ้วยที่ 1').get_by_role('button').click()
    expect(submit).to_be_enabled()
    button('จัดส่ง').click()
    blocked('ระบุที่อยู่')
    blocked('GPS')
    button('รับที่ร้าน').click()
    expect(submit).to_be_enabled()
    shop.outside=True
    refresh()
    blocked('นอกเวลา')
    shop.outside=False
    shop.flags['cash_enabled']=False
    refresh()
    blocked('ยังไม่มีช่องทางชำระเงิน')
    shop.flags.update(cash_enabled=True,online_enabled=False)
    refresh()
    blocked('ปิดรับออเดอร์ออนไลน์')
    shop.flags.update(online_enabled=True,promotions_enabled=True,coupons_enabled=True)
    shop.hold=True
    refresh()
    blocked('ยอดส่วนลด')
    page.wait_for_timeout(450)
    assert shop.delayed
    shop.flags.update(promotions_enabled=False,coupons_enabled=False)
    refresh()
    expect(submit).to_be_enabled()
    for slow in shop.delayed:
        slow.fulfill(json={'valid':True,'net_amount':1})
    shop.hold=False
    expect(page.locator('section.cart')).to_contain_text('25.00 บาท')
    shop.flags.update(promotions_enabled=True,coupons_enabled=True)
    refresh()
    field=page.get_by_placeholder('กรอกรหัสคูปอง',exact=False)
    field.fill('BAD')
    blocked('ใช้คูปองไม่ได้')
    field.fill('GOOD')
    expect(submit).to_be_enabled()
    assert shop.quotes[-1]['p_code']=='GOOD'
    field.clear()
    expect(submit).to_be_enabled()
    shop.rejected=True
    submit.click()
    expect(status).to_contain_text('สินค้าหมด')
    shop.rejected=False
    submit.click()
    blocked('คำขอเดิม')
    assert len(shop.tries)==1
    button('ส่งคำขอเดิมอีกครั้ง').click()
    expect(page.get_by_text('MT-DEVICE',exact=True)).to_be_visible()
    assert len(shop.tries)==2 and shop.tries[0]==shop.tries[1]


async def live(page, device, out):
    # Forward actual requests to the two test hosts only. No fixture responses.
    assert API=='https://wtmzmlwoislumwxrffuj.supabase.co'
    assert PREVIEW=='https://test-order-system.mala-tang.pages.dev'
    assert subprocess.check_output(['git','branch','--show-current'],cwd=ROOT,text=True).strip()=='test-order-system'
    head=subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip()
    with httpx.Client(timeout=30) as client:
        result=client.get(PREVIEW+'/preview-version.json',params={'check':head[:10]+'0'},headers={'cache-control':'no-cache'})
        result.raise_for_status()
        version=result.json()
    assert version==dict(branch='test-order-system',commit=head)
    sent=[]
    created=[]
    quotes=[]
    async def bridge(route):
        r=route.request
        if not r.url.startswith((PREVIEW+'/',API+'/')):
            return await route.abort()
        path=urlsplit(r.url).path
        create=path=='/functions/v1/create-order-326' and r.method=='POST'
        if '/functions/' in path and not create:
            return await route.abort()
        if path.endswith('/quote_promotion_cart_329'):
            quotes.append(1)
        if create:
            data=r.post_data_json
            assert not sent and not data.get('customer_phone') and not data.get('customer_name')
            assert data['payment_method']=='cash' and data['fulfillment_type']=='pickup'
            assert data['order_service']=='takeaway' and not data.get('promotion_code')
            assert len(data['bowls'])==1 and data['bowls'][0]['items'][0]['weight_grams']==100
            sent.append(True)
        code,mime,body=await asyncio.to_thread(forward,r.url,r.method,r.headers,r.post_data_buffer)
        if path.startswith('/assets/'):
            assert body==(ROOT/'dist'/path[1:]).read_bytes()
        if path.endswith('/read_shop_features'):
            flags=json.loads(body)
            assert flags['online_enabled'] and not flags['promotions_enabled']
        if create:
            response=json.loads(body)
            if code!=200 or not response.get('success'):
                raise AssertionError(('test order rejected',code,response.get('message',''),response.get('error','')))
            created.append(response['order_number'])
            print('Created',device,code,created[0],response['total_amount'],flush=True)
        return await route.fulfill(status=code,headers={'content-type':mime,'access-control-allow-origin':PREVIEW},body=body)
    await page.route('**/*',bridge)
    await page.goto(PREVIEW,wait_until='domcontentloaded')
    button=lambda name: page.get_by_role('button',name=name,exact=True).first
    await page.get_by_label('เลือกน้ำหนัก').first.select_option('100')
    await button('+ เพิ่มใส่ตะกร้า').click()
    await button('รับที่ร้าน').click()
    await button('ชำระเงินสดที่ร้าน').click()
    field=page.locator('.checkout-details input[type=tel]')
    await expect_live(field).to_be_visible(timeout=30000)
    assert not await field.evaluate('x=>x.required||x.value.length>0')
    await expect_live(page.locator('.checkout-details select')).to_have_value('takeaway')
    submit=button(SUBMIT)
    await expect_live(submit).to_be_enabled(timeout=45000)
    await submit.scroll_into_view_if_needed()
    await page.wait_for_timeout(2100)
    assert not quotes and await submit.is_enabled()
    assert await page.evaluate('document.documentElement.scrollWidth<=innerWidth')
    if out:
        await page.screenshot(path=out/(device+'-ready.png'))
    await submit.click()
    await page.wait_for_function("localStorage.getItem('mala-tracking-v1') && JSON.parse(localStorage.getItem('mala-tracking-v1')).length===1")
    assert len(sent)==len(created)==1
    ticket=page.get_by_role('heading',name=created[0],exact=True)
    await expect_live(ticket).to_be_visible(timeout=90000)
    assert await page.evaluate("sessionStorage.getItem('mala-v5-pending')===null")
    if out:
        await ticket.scroll_into_view_if_needed()
        await page.screenshot(path=out/(device+'-tracked.png'))
    print('PASS',device,head,'tracked',created[0],'zero quote requests, blank phone, no payment')


def options(device):
    width,height=SIZES[device]
    return dict(viewport=dict(width=width,height=height),is_mobile=device=='mobile',
                has_touch=device=='mobile',service_workers='block')


async def run_live(device, out, executable):
    async with async_playwright() as pw:
        browser=await pw.chromium.launch(executable_path=executable)
        page=await browser.new_page(**options(device))
        page.set_default_timeout(90000)
        errors=[]
        page.on('pageerror',lambda e:errors.append(e))
        await live(page,device,out)
        assert not errors, [type(e).__name__ for e in errors]
        await browser.close()


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--live',choices=SIZES)
    parser.add_argument('--screenshots',type=Path)
    args=parser.parse_args()
    if args.screenshots:
        args.screenshots.mkdir(exist_ok=True,parents=True)
    executable=os.getenv('CHROMIUM_PATH') or which('chromium')
    if args.live:
        if not __debug__:
            raise RuntimeError('Live mode requires assertions')
        asyncio.run(run_live(args.live,args.screenshots,executable))
    else:
        with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=executable)
            for device in SIZES:
                ctx=browser.new_context(**options(device))
                page=ctx.new_page()
                errors=[]
                page.on('pageerror',lambda e:errors.append(e))
                page.set_default_timeout(6000)
                shop=Checkout()
                page.route('**/*',shop.route)
                validate(page,shop)
                assert not errors, [type(e).__name__ for e in errors]
                print('PASS',device,'pickup, blockers, quote lifecycle, server refusal and identical retry')
                ctx.close()
            browser.close()
