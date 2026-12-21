"""Run against the test preview with POS, details and display QR enabled."""
import os
from playwright.sync_api import sync_playwright

with sync_playwright() as pw:
    browser = pw.chromium.launch(executable_path=os.getenv("CHROMIUM_PATH"))
    page = browser.new_page()
    page.goto("https://test-order-system.mala-tang.pages.dev/check-334")
    with page.expect_popup() as popup:
        page.locator("#display").click()
    screen = popup.value
    screen.get_by_text("ภาชนะที่ 1").wait_for()
    for width in (390, 768, 1366):
        screen.set_viewport_size({"width": width, "height": 800})
        for scene, expected in [
            ("รายการ", "เผ็ดกลาง"), ("QR ทดสอบ", "ใช้ชำระเงินไม่ได้"),
            ("เงินสด", "ทอน 25.00"), ("ต้อนรับ", "ยินดีต้อนรับ")
        ]:
            screen.get_by_role("button", name=scene, exact=True).click()
            screen.get_by_text(expected).first.wait_for()
            assert screen.evaluate("document.documentElement.scrollWidth <= innerWidth")
            assert screen.locator('img[alt="QR ทดสอบ"]').count() == int(scene == "QR ทดสอบ")
    page.evaluate("window.print = () => {}")
    page.check("#safe")
    page.click("#print")
    page.emulate_media(media="print")
    assert "75 บาท" in page.inner_text("body")
    browser.close()
