"""Use approved test orders with existing tracking entries in an owner-provided QA fixture file."""
import asyncio
import json
import os
from pathlib import Path
from shutil import which
from playwright.async_api import async_playwright, expect
from checkout_retry_browser import API, PREVIEW, forward


async def run():
    fixtures = json.loads(Path(os.environ['QA_SLIP_ORDERS']).read_text())
    async with async_playwright() as pw:
        browser = await pw.chromium.launch(executable_path=os.getenv('CHROMIUM_PATH') or which('chromium'))
        for fixture in fixtures:
            ctx = await browser.new_context(service_workers='block')
            try:
                async def bridge(route):
                    req = route.request
                    if not req.url.startswith((PREVIEW+'/',API+'/')):
                        return await route.abort()
                    status,mime,body = await asyncio.to_thread(forward,req.url,req.method,req.headers,req.post_data_buffer)
                    await route.fulfill(status=status,content_type=mime,body=body)
                await ctx.route('**/*',bridge)
                # Chromium's DevTools transport omits disk-backed file bytes from intercepted
                # post data. Serialize the browser-built multipart body before it reaches it.
                await ctx.add_init_script("""{
                  const fetchOriginal = window.fetch.bind(window);
                  window.fetch = async (input, init) => {
                    if (!(init?.body instanceof FormData)) return fetchOriginal(input, init);
                    const request = new Request(input, init);
                    return fetchOriginal(request.url, {...init,headers:request.headers,body:await request.arrayBuffer()});
                  };
                }""")
                entry = {k:fixture[k] for k in ('id','number','token')}
                await ctx.add_init_script("if(location.origin==='"+PREVIEW+"')localStorage.setItem('mala-tracking-v1',"+json.dumps(json.dumps([entry]))+")")
                page = await ctx.new_page()
                page.set_default_timeout(45000)
                await page.goto(PREVIEW,wait_until='domcontentloaded')
                await page.get_by_role('button',name='ติดตามออเดอร์',exact=True).click()
                await page.get_by_role('button',name='ชำระผ่าน QR Code',exact=True).click()
                await expect(page.get_by_alt_text('PromptPay QR')).to_be_visible(timeout=45000)
                mode = fixture['mode']
                file_input = page.locator('input[type=file]')
                skip = page.get_by_role('button',name='ติดตามการตรวจสอบยอดเงิน (ไม่ส่งสลิป)')
                if mode=='required':
                    await expect(skip).to_have_count(0)
                    submit = page.get_by_role('button',name='ส่งหลักฐานการชำระเงิน')
                    await expect(submit).to_be_disabled()
                    await file_input.set_input_files(os.environ['QA_SLIP_IMAGE'])
                    async with page.expect_response(lambda r:r.url.endswith('/upload-payment-slip') and r.request.method=='POST') as ack:
                        await submit.click()
                    result = await ack.value
                    assert result.ok, result.status
                    await expect(page.get_by_text('ส่งสลิปแล้ว รอร้านตรวจสอบ',exact=False).first).to_be_visible(timeout=45000)
                else:
                    await expect(file_input).to_have_count(1 if mode=='optional' else 0)
                    await skip.click()
                    await expect(page.get_by_text(fixture['number'],exact=False).first).to_be_visible(timeout=45000)
                print('PASS online QR and slip UI',mode,fixture['number'],flush=True)
            finally:
                await ctx.close()
        await browser.close()

if __name__=='__main__':
    asyncio.run(run())
