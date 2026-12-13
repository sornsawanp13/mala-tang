"""Run once after staging the test store with online sales switched off."""
import asyncio
import os
from playwright.async_api import async_playwright, expect
from checkout_retry_browser import API, PREVIEW, forward


async def run():
    async with async_playwright() as pw:
        browser = await pw.chromium.launch(executable_path=os.environ['CHROMIUM_PATH'])
        ctx = await browser.new_context(service_workers='block', viewport={'width':390,'height':844})

        async def bridge(route):
            req = route.request
            if not req.url.startswith((PREVIEW+'/',API+'/rest/v1/')):
                return await route.abort()
            if req.method != 'GET' and not (
                    req.method == 'POST' and req.url.startswith(API+'/rest/v1/rpc/read_')):
                return await route.abort()
            status, mime, body = await asyncio.to_thread(
                forward,req.url,req.method,req.headers,req.post_data_buffer)
            await route.fulfill(status=status,content_type=mime,body=body)

        await ctx.route('**/*',bridge)
        page = await ctx.new_page()
        await page.goto(PREVIEW,wait_until='domcontentloaded',timeout=60000)
        await expect(page.get_by_text('ร้านปิดรับออเดอร์ออนไลน์ชั่วคราว',exact=True)).to_be_visible(timeout=55000)
        await expect(page.locator('fieldset[disabled]').first).to_be_attached()
        await page.get_by_role('button',name='หลังร้าน',exact=True).click()
        await expect(page.get_by_role('button',name='เข้าสู่ระบบ',exact=True)).to_be_visible()
        print('PASS Preview online off, disabled controls and back office sign-in visible')
        await browser.close()


if __name__=='__main__':
    asyncio.run(run())
