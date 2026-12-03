"""Exercise the online test shop on three viewports without placing an order."""
import asyncio
import os
from shutil import which

from playwright.async_api import async_playwright, expect
from checkout_retry_browser import API, PREVIEW, forward


async def run():
    async with async_playwright() as pw:
        browser = await pw.chromium.launch(executable_path=os.getenv('CHROMIUM_PATH') or which('chromium'))
        ctx = await browser.new_context(service_workers='block')
        async def bridge(route):
            req = route.request
            if not req.url.startswith((PREVIEW+'/',API+'/')):
                return await route.abort()
            status,mime,body = await asyncio.to_thread(forward,req.url,req.method,req.headers,req.post_data_buffer)
            await route.fulfill(status=status,content_type=mime,body=body)
        await ctx.route('**/*',bridge)
        for width,height in [(390,844),(768,1024),(1366,768)]:
            page = await ctx.new_page()
            await page.set_viewport_size(dict(width=width,height=height))
            await page.goto(PREVIEW,wait_until='domcontentloaded')
            card = page.locator('.unit-card').filter(has_text='QA TEST ONLY — น้ำเปล่า')
            await card.get_by_role('button',name='เพิ่มจำนวน').click(timeout=45000)
            await expect(page.locator('.unit-cart-line output')).to_have_text('1')
            assert await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), width
            await card.get_by_role('button',name='ลดจำนวน').click()
            await expect(page.locator('.unit-cart-line')).to_have_count(0)
            print(f'PASS online Preview cart {width}x{height}',flush=True)
            await page.close()
        await browser.close()


if __name__=='__main__':
    asyncio.run(run())
