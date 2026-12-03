"""Submit isolated QA pickup orders on Preview. Supply only outstanding QAUI01 cases."""
import argparse
import asyncio
import os
from shutil import which
from urllib.parse import urlsplit
from playwright.async_api import async_playwright, expect
from checkout_retry_browser import API, PREVIEW, forward

EXPECTED = dict(PERCENT=40.5, FIXED=40, MINIMUM_AMOUNT=40, PRODUCT=40.5, CATEGORY=40.5,
                BUNDLE=40, BUY_X_GET_Y=45, SCHEDULE=40, MINIMUM_WEIGHT=45, DELIVERY=60)

async def checkout(browser, case):
    ctx = await browser.new_context(service_workers="block")
    try:
        async def bridge(route):
            request = route.request
            if not request.url.startswith((PREVIEW + "/", API + "/")):
                return await route.abort()
            status, mime, body = await asyncio.to_thread(forward, request.url, request.method,
                                                         request.headers, request.post_data_buffer)
            await route.fulfill(status=status, headers={"content-type": mime,
                                "access-control-allow-origin": PREVIEW}, body=body)
        await ctx.route("**/*", bridge)
        page = await ctx.new_page()
        page.set_default_timeout(45000)
        await page.goto(PREVIEW, wait_until="domcontentloaded")
        if case == "MINIMUM_WEIGHT":
            await page.get_by_label("เลือกน้ำหนัก").select_option("200")
            await page.get_by_role("button", name="+ เพิ่มใส่ตะกร้า", exact=True).click()
        else:
            card = page.locator(".unit-card").filter(has_text="QA TEST ONLY — น้ำเปล่า")
            await card.get_by_role("textbox").fill("QA UI settlement " + case)
            for _ in range(3):
                await card.get_by_role("button", name="เพิ่มจำนวน", exact=False).click()
        if case == "DELIVERY":
            await page.get_by_role("button", name="จัดส่ง", exact=True).click()
            await page.get_by_label("ชื่อ (จำเป็น)", exact=True).fill("QA delivery coupon UI")
            await page.get_by_label("เบอร์โทรศัพท์ (จำเป็น)", exact=True).fill("0800000000")
            await page.get_by_label("ที่อยู่ / ชื่อสถานที่ / จุดสังเกต").fill("QA จุดนัดรับจำลอง")
            await page.get_by_label("ละติจูด", exact=True).fill("13.75")
            await page.get_by_label("ลองจิจูด", exact=True).fill("100.5")
            await page.get_by_role("button", name="ตรวจสอบพิกัดและพื้นที่จัดส่ง").click()
            await expect(page.get_by_text("ค่าจัดส่ง 20.00 บาท", exact=True)).to_be_visible(timeout=45000)
            await page.get_by_role("button", name="ชำระเงินปลายทาง", exact=True).click()
            await page.get_by_role("button", name="ชำระเงินสดปลายทาง", exact=True).click()
        else:
            await page.get_by_role("button", name="ชำระเงินสดที่ร้าน", exact=True).click()
        await page.get_by_placeholder("กรอกรหัสคูปอง", exact=False).fill("QAUI01-" + case)
        quote = page.locator(".promotion-checkout .line").filter(has_text="ยอดสุทธิหลังส่วนลด")
        await expect(quote).to_contain_text(f"{EXPECTED[case]:.2f} บาท",timeout=40000)
        async with page.expect_response(lambda r: urlsplit(r.url).path.endswith("/create-order-326")
                                         and r.request.method == "POST") as confirmation:
            await page.get_by_role("button", name="ยืนยันสั่งอาหาร").click()
        response = await confirmation.value
        result = await response.json()
        if not response.ok or not result.get("success"):
            raise AssertionError(f"Checkout rejected ({response.status})")
        print(case, result["order_number"], EXPECTED[case], flush=True)
    finally:
        await ctx.close()

async def run(cases):
    async with async_playwright() as pw:
        browser = await pw.chromium.launch(executable_path=os.getenv("CHROMIUM_PATH") or which("chromium"),
                                           args=["--no-sandbox"])
        for case in cases:
            await checkout(browser, case)
        await browser.close()

if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("cases", choices=list(EXPECTED), nargs="+")
    asyncio.run(run(cli.parse_args().cases))
