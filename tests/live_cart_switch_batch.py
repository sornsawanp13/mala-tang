"""One real TEST cash checkout. Run only on the isolated preview with the temporary QA owner."""
import asyncio
import os
from playwright.async_api import async_playwright, expect
from live_role_batch import API, PREVIEW, login, request, rpc
from checkout_retry_browser import forward


async def run():
    token = await asyncio.to_thread(login, 'ownerA')
    baseline = {}
    touched = set()
    created = []
    async def flags():
        status, settings = await asyncio.to_thread(rpc, token, 'read_shop_features')
        assert status==200 and len(settings)==70
        return settings

    async def patch(**changes):
        current = await flags()
        touched.update(changes)
        status,_ = await asyncio.to_thread(rpc,token,'save_shop_features',dict(p_old=current,p_new=changes))
        assert status==200, ('save',status)

    async def bridge(route):
        req=route.request
        if not req.url.startswith((PREVIEW+'/',API+'/')):
            return await route.abort()
        status,mime,body=await asyncio.to_thread(forward,req.url,req.method,req.headers,req.post_data_buffer)
        if req.url.endswith('/functions/v1/create-order-326') and req.method=='POST':
            import json
            result=json.loads(body)
            if status==200 and result.get('success'):
                created.append(result)
                print('Edge checkout',result['order_number'],result['total_amount'],result['waiting_for_acceptance'],flush=True)
            else:
                print('Edge rejected',status,result.get('message'),flush=True)
        await route.fulfill(status=status,content_type=mime,body=body)

    try:
        baseline=await flags()
        assert all(baseline[k] for k in ('product_sales','cash_enabled','delivery_enabled','require_order_acceptance'))
        assert not baseline['promotions_enabled']
        async with async_playwright() as pw:
            browser=await pw.chromium.launch(executable_path=os.environ['CHROMIUM_PATH'])
            ctx=await browser.new_context(service_workers='block')
            await ctx.route('**/*',bridge)
            page=await ctx.new_page()
            page.set_default_timeout(60000)
            await page.goto(PREVIEW, wait_until='domcontentloaded')
            card=page.locator('.unit-card').filter(has_text='QA TEST ONLY — น้ำเปล่า')
            await card.get_by_role('textbox').fill('QA acceptance 1212')
            await card.get_by_role('button',name='เพิ่มจำนวน').click()
            qty=page.locator('.unit-cart-line output')
            await expect(qty).to_have_text('1')
            submit=page.get_by_role('button',name='ยืนยันสั่งอาหาร')
            await expect(submit).to_be_enabled(timeout=30000)
            await patch(product_sales=False,delivery_enabled=False)
            await page.evaluate("window.dispatchEvent(new Event('focus'))")
            await expect(card).to_have_count(0,timeout=35000)
            await expect(page.get_by_role('button',name='จัดส่ง',exact=True)).to_be_hidden(timeout=35000)
            await expect(submit).to_be_disabled()
            print('PASS disabled live cart and delivery',flush=True)
            await patch(product_sales=True,delivery_enabled=True,require_order_acceptance=False)
            await page.evaluate("window.dispatchEvent(new Event('focus'))")
            await expect(card).to_be_visible(timeout=35000)
            await expect(page.get_by_role('button',name='จัดส่ง',exact=True)).to_be_visible(timeout=35000)
            await expect(qty).to_have_text('1',timeout=20000)
            await expect(page.locator('.unit-cart-line').get_by_role('textbox')).to_have_value('QA acceptance 1212')
            await page.get_by_role('button',name='ชำระเงินสดที่ร้าน',exact=True).click()
            await expect(submit).to_be_enabled(timeout=30000)
            print('PASS reopened with same cart and note',flush=True)
            async with page.expect_response('**/functions/v1/create-order-326'):
                await submit.click()
            assert len(created)==1
            bill=created[0]
            assert not bill['waiting_for_acceptance'] and float(bill['total_amount'])==15
            await page.get_by_text(bill['order_number'],exact=False).first.wait_for()
            await patch(require_order_acceptance=True)
            for action in ['confirm_cash_payment','start_paid_order','mark_order_ready','complete_paid_order']:
                status,result=await asyncio.to_thread(rpc,token,action,dict(p_order_id=bill['order_id']))
                print(action,status,result is True,flush=True)
                assert status==200 and result is True,action
            await browser.close()
    finally:
        try:
            if touched:
                current=await flags()
                restore={k:baseline[k] for k in touched if current[k]!=baseline[k]}
                if restore:
                    await patch(**restore)
                assert await flags()==baseline
                print('PASS all 70 settings restored',flush=True)
        finally:
            await asyncio.to_thread(request,'/auth/v1/logout?scope=local',{},token)


if __name__=='__main__':
    asyncio.run(run())

