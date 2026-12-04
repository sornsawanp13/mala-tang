"""Two normal Preview checkouts compete for the last use of a QA-only coupon.
Use with an active QA-RACE test coupon worth 2 baht on the isolated test shop.
"""
import argparse
import asyncio
import json
import os
from shutil import which
from urllib.parse import urlsplit
from playwright.async_api import async_playwright, expect
from checkout_retry_browser import API, PREVIEW, forward


async def run(code):
    gate=asyncio.Event()
    ready=0
    results=[]
    async with async_playwright() as pw:
        browser=await pw.chromium.launch(executable_path=os.getenv('CHROMIUM_PATH') or which('chromium'))
        async def checkout(index):
            nonlocal ready
            ctx=await browser.new_context(service_workers='block')
            async def bridge(route):
                nonlocal ready
                req=route.request
                if not req.url.startswith((API+'/',PREVIEW+'/')):
                    return await route.abort()
                submit=req.method=='POST' and urlsplit(req.url).path.endswith('/create-order-326')
                if submit:
                    ready+=1
                    if ready==2:
                        gate.set()
                    await asyncio.wait_for(gate.wait(),30)
                status,mime,data=await asyncio.to_thread(forward,req.url,req.method,req.headers,req.post_data_buffer)
                if submit:
                    value=json.loads(data)
                    results.append((status,value.get('success',False),value.get('order_number'),value.get('message') or value.get('error')))
                await route.fulfill(status=status,headers={'content-type':mime,'access-control-allow-origin':PREVIEW},body=data)
            try:
                await ctx.route('**/*',bridge)
                page=await ctx.new_page()
                page.set_default_timeout(45000)
                await page.goto(PREVIEW,wait_until='domcontentloaded')
                goods=page.locator('.unit-card').filter(has_text='QA TEST ONLY — น้ำเปล่า')
                await goods.get_by_role('button',name='เพิ่มจำนวน').click()
                await page.get_by_label('ชื่อ',exact=True).fill(f'QA quota UI {index}')
                await page.get_by_label('เบอร์โทรศัพท์',exact=True).fill('0800000000')
                await page.get_by_role('button',name='ชำระเงินสดที่ร้าน',exact=True).click()
                await page.get_by_placeholder('กรอกรหัสคูปอง',exact=False).fill(code)
                await expect(page.locator('.promotion-checkout .line').filter(has_text='ยอดสุทธิหลังส่วนลด')).to_contain_text('13.00 บาท',timeout=45000)
                async with page.expect_response(lambda r:r.request.method=='POST' and urlsplit(r.url).path.endswith('/create-order-326')):
                    await page.get_by_role('button',name='ยืนยันสั่งอาหาร').click()
            finally:
                await ctx.close()
        await asyncio.gather(checkout(1),checkout(2))
        await browser.close()
    assert ready==2 and len(results)==2, (ready,results)
    winners=[r for r in results if r[0]==200 and r[1]]
    losers=[r for r in results if not r[1]]
    assert len(winners)==len(losers)==1, results
    print('Checkout pair',code,'accepted',winners[0][2],'other response',losers[0][0],str(losers[0][3])[:150])


if __name__=='__main__':
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('coupon',choices=['QA-RACE-1204-T','QA-RACE-1204-P'])
    asyncio.run(run(cli.parse_args().coupon))
