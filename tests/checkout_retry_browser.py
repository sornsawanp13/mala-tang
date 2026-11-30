"""Live test on the isolated preview. Creates one unpaid QA pickup order."""
import asyncio
import json
import os
from shutil import which
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import Request, urlopen

from playwright.async_api import async_playwright, expect

PREVIEW = "https://test-order-system.mala-tang.pages.dev"
API = "https://wtmzmlwoislumwxrffuj.supabase.co"


def forward(url, method, headers, body):
    headers = {k: v for k, v in headers.items()
               if k not in ("accept-encoding", "host", "content-length")}
    request = Request(url, data=body, headers=headers, method=method)
    try:
        response = urlopen(request, timeout=45)
    except HTTPError as exc:
        response = exc
    with response:
        return response.status, response.headers.get_content_type(), response.read()


async def run():
    attempts = []
    async with async_playwright() as pw:
        browser = await pw.chromium.launch(executable_path=os.getenv("CHROMIUM_PATH") or which("chromium"),
                                           args=["--no-sandbox"])
        ctx = await browser.new_context(service_workers="block")

        async def bridge(route):
            req = route.request
            if not req.url.startswith((PREVIEW + "/", API + "/")):
                return await route.abort()
            status, mime, body = await asyncio.to_thread(
                forward, req.url, req.method, req.headers, req.post_data_buffer)
            if req.method == "POST" and urlsplit(req.url).path.endswith("/create-order-326"):
                result = json.loads(body)
                assert status == 200 and result.get("success"), f"QA checkout rejected ({status})"
                attempts.append((req.post_data_json, result["order_number"]))
                if len(attempts) == 1:
                    return await route.abort("connectionreset")
            await route.fulfill(status=status, headers={"content-type": mime,
                                "access-control-allow-origin": PREVIEW}, body=body)

        await ctx.route("**/*", bridge)
        page = await ctx.new_page()
        page.set_default_timeout(90000)
        await page.goto(PREVIEW, wait_until="domcontentloaded")
        card = page.locator(".unit-card").filter(has_text="QA TEST ONLY — น้ำเปล่า")
        note = card.get_by_role("textbox")
        plus = card.get_by_role("button", name="เพิ่มจำนวน", exact=False)
        await note.fill("QA retry A")
        await plus.click()
        await note.fill("QA retry B")
        await plus.click()
        lines = page.locator(".unit-cart-line")
        await expect(lines).to_have_count(2)
        await lines.nth(1).get_by_role("textbox").fill("QA retry A")
        await lines.nth(1).get_by_role("textbox").press("Tab")
        await expect(lines).to_have_count(1)
        await expect(lines.locator("output")).to_have_text("2")
        await lines.get_by_role("button", name="ลดจำนวน", exact=False).click()
        await expect(lines.locator("output")).to_have_text("1")
        await page.get_by_role("button", name="ชำระเงินสดที่ร้าน", exact=True).click()
        await page.get_by_role("button", name="ยืนยันสั่งอาหาร").click()
        retry = page.get_by_role("button", name="ส่งคำขอเดิมอีกครั้ง")
        await expect(retry).to_be_enabled(timeout=60000)
        assert len(attempts) == 1
        assert await page.evaluate("JSON.parse(localStorage.getItem('mala-tracking-v1')).length === 0")
        await page.reload(wait_until="domcontentloaded")
        await retry.click()
        await page.get_by_text(attempts[0][1], exact=False).first.wait_for()
        assert len(attempts) == 2 and attempts[0] == attempts[1]
        assert await page.evaluate("sessionStorage.getItem('mala-v5-pending') === null")
        assert await page.evaluate("JSON.parse(localStorage.getItem('mala-tracking-v1')).length === 1")
        print("PASS notes, quantity, unconfirmed response, reload, identical retry and one tracked order:", attempts[0][1])
        await browser.close()


if __name__ == "__main__":
    asyncio.run(run())
