"""Build with CF_PAGES_BRANCH=test-order-system, then run with Python Playwright."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from os import environ
from shutil import which
from threading import Thread
from playwright.sync_api import sync_playwright

dist = Path(__file__).resolve().parents[1] / "dist"
assert (dist / "index.html").is_file()
with ThreadingHTTPServer(("127.0.0.1", 0), partial(SimpleHTTPRequestHandler, directory=str(dist))) as server:
    Thread(target=server.serve_forever, daemon=True).start()
    origin = f"http://127.0.0.1:{server.server_port}"
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=environ.get("CHROMIUM_PATH") or which("chromium"), args=["--no-sandbox"])
        ctx = browser.new_context()
        ctx.route("https://**/*", lambda route: route.abort())
        page = ctx.new_page()
        page.goto(origin)
        page.wait_for_function("!!navigator.serviceWorker.controller")
        ctx.set_offline(True)
        server.shutdown()
        server.server_close()
        for width, height in [(390, 844), (768, 1024), (1366, 768)]:
            page.set_viewport_size({"width": width, "height": height})
            page.reload()
            page.get_by_role("heading", name="หม่าล่าทั่ง", exact=True).wait_for()
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), width
            assert page.get_by_role("button", name="ยืนยันสั่งอาหาร").is_disabled()
            print(f"PASS offline storefront {width}x{height}")
        browser.close()
    server.shutdown()
