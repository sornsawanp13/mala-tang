"""Live mixed-cart Preview check. Stops before checkout."""
import asyncio
import os
from playwright.async_api import async_playwright, expect
from checkout_retry_browser import API, PREVIEW, forward


async def run():
    async with async_playwright() as pw:
        browser = await pw.chromium.launch(executable_path=os.environ['CHROMIUM_PATH'])
        ctx = await browser.new_context(service_workers='block')

        async def bridge(route):
            req=route.request
            if not req.url.startswith((PREVIEW+'/',API+'/')) or '/functions/' in req.url:
                return await route.abort()
            status,mime,body=await asyncio.to_thread(forward,req.url,req.method,req.headers,req.post_data_buffer)
            await route.fulfill(status=status,content_type=mime,body=body)

        await ctx.route('**/*',bridge)
        page=await ctx.new_page()
        page.set_default_timeout(50000)
        await page.goto(PREVIEW,wait_until='domcontentloaded')
        button=lambda name:page.get_by_role('button',name=name,exact=True)
        await expect(page.locator('header nav b')).to_contain_text('QA TEST ONLY',timeout=45000)
        await button('แบบน้ำ').click()
        await button('QA TEST ONLY — ซุปทดสอบ').click()
        await button('+ เพิ่มใส่ตะกร้า').click()
        await button('+ เพิ่มถ้วยถัดไป').click()
        await expect(page.get_by_text('ถ้วยที่ 2 · เลือกวัตถุดิบ')).to_be_visible()
        await button('แบบแห้ง').click()
        await button('+ เพิ่มใส่ตะกร้า').click()
        card=page.locator('.unit-card').filter(has_text='QA TEST ONLY — น้ำเปล่า')
        await card.get_by_role('textbox').fill('QA mixed')
        await card.get_by_role('button',name='เพิ่มจำนวน').click()
        await expect(page.locator('.unit-cart-line output')).to_have_text('1')
        await expect(button('ยืนยันสั่งอาหาร')).to_be_enabled(timeout=30000)
        for width in (390,768,1366):
            await page.set_viewport_size(dict(width=width,height=844))
            grid=page.locator('.unit-menu-grid').first
            assert await grid.evaluate("e=>getComputedStyle(e).gridTemplateColumns.split(' ').length===2"),width
            assert await page.evaluate("document.documentElement.scrollWidth<=innerWidth"),width
            print('PASS Preview store name, mixed soup/dry cart, piece item, two columns',width,flush=True)
        await browser.close()


if __name__=='__main__':
    asyncio.run(run())
