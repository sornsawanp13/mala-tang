"""Browser checks for recalling online orders. No real files, payments or network."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from threading import Thread
from urllib.parse import urlsplit
from uuid import uuid4
from playwright.sync_api import expect, sync_playwright
from merchant_qr_browser import QR, ROOT, TARGET, STATIC, SNAPSHOT, button, login, decode


class Pickup(QR):
    def __init__(self):
        super().__init__()
        self.flags.update(auto_print=True, print_receipt=True, sound_enabled=False)
        self.list_calls=0
        self.tickets={}
        # Adjacent identical recipients and totals still need a fresh QR on selection.
        for case in ['none','required','optional','reviewing','cash']:
            self.tickets[case]=dict(
                id=str(uuid4()),order_number='QA-'+case,total_amount=12,subtotal_amount=15,
                discount_amount=3,order_status='pending',acceptance_required=False,
                payment_method='cash' if case=='cash' else 'promptpay',
                payment_status='reviewing' if case=='reviewing' else 'pending',
                has_slip=case=='reviewing',slip_mode_snapshot='required' if case=='reviewing' else case,
                promptpay_snapshot='0'*10 if case=='optional' else SNAPSHOT if case!='cash' else None,
                order_product_items=[dict(product_name='QA drink',quantity=1,unit_price=15)])
        self.paid=[]
        self.fail_once=True

    def route(self,r):
        u=urlsplit(r.request.url)
        name=u.path.split('/')[-1]
        if u.hostname!=TARGET:
            return super().route(r)
        if name=='pos_list_pickup_orders':
            self.list_calls+=1
            # Send stale pending data on the next poll as well.
            return r.fulfill(json=list(self.tickets.values()))
        if name=='pos_collect_order':
            a=r.request.post_data_json
            bill=next(b for b in self.tickets.values() if b['id']==a['p_order'])
            assert a['p_shift']==self.shift and a['p_order'] not in self.paid
            assert bill['slip_mode_snapshot']!='required' or bill['has_slip']
            assert a['p_received']==(20 if bill['payment_method']=='cash' else None)
            if self.fail_once:
                self.fail_once=False
                return r.fulfill(json=False)
            self.paid.append(a['p_order'])
            self.receipts.insert(0,dict(order_id=bill['id'],orders=bill,amount=12,received=a['p_received'],
                                    change_amount=8 if a['p_received'] else None,method=bill['payment_method'],
                                    cashier_name='QA counter',created_at='2026-12-14T02:00:00Z'))
            return r.fulfill(json=True)
        if name=='pos_print_receipts' and r.request.post_data:
            oid=r.request.post_data_json.get('p_order')
            return r.fulfill(json=[b for b in self.receipts if oid is None or b['order_id']==oid])
        return super().route(r)


def check(p,s):
    login(p)
    button(p,'POS รับชำระเงิน').click()
    confirm=button(p,'ยืนยันรับเงินจริง')
    p.evaluate("""() => {
      const open=window.open.bind(window)
      window.jobs=[]
      window.open=(...args)=>{
        const win=open(...args)
        if(win && !args[0]) win.print=()=>{window.jobs.push(win.document.body.innerText);win.close()}
        return win
      }
    }""")
    with p.context.expect_page() as second:
        button(p,'เปิดจอแสดงผลลูกค้า').click()
    display=second.value
    p.bring_to_front()
    select=p.get_by_label('เรียกออเดอร์ออนไลน์',exact=True)
    qr=p.get_by_alt_text('QR PromptPay')
    on_display=display.get_by_alt_text('QR PromptPay')
    choose=lambda key:select.select_option(s.tickets[key]['id'])
    choose('required')
    assert decode(qr)==decode(on_display)==STATIC
    expect(confirm).to_have_count(0)
    expect(p.get_by_text('รอลูกค้าแนบสลิปก่อนตรวจเงินเข้า')).to_be_visible()
    choose('none')
    assert decode(qr)==STATIC
    p.once('dialog',lambda d:d.dismiss())
    confirm.click()
    assert s.fail_once and not s.paid
    def accept(dialog):
        assert '12.00' in dialog.message and 'QA-' in dialog.message
        dialog.accept()
    p.on('dialog',accept)
    confirm.click()
    expect(p.get_by_text('ไม่สำเร็จ กรุณาตรวจสอบสถานะ')).to_be_visible()
    assert not s.paid and not p.evaluate('window.jobs.length')
    assert decode(qr)==STATIC
    for i,case in enumerate(['none','optional','reviewing','cash'],1):
        if i>1: choose(case)
        if case=='optional':
            assert '540512.00' in decode(qr)
            expect(display.get_by_text('กรอกยอดตามจอ',exact=False)).not_to_be_visible()
            assert '540512.00' in decode(on_display)
        if case in ['reviewing','cash']:
            expect(qr).not_to_be_visible()
            expect(on_display).not_to_be_visible()
        if case=='cash':
            p.get_by_label('เงินสดรับจริง').fill('20')
            expect(p.get_by_text('เงินทอน 8.00 บาท')).to_be_visible()
        confirm.click()
        expect(confirm).to_have_count(0)
        expect(qr).not_to_be_visible()
        expect(on_display).not_to_be_visible()
        expect(display.get_by_text('ชำระเงินสำเร็จ',exact=True)).to_be_visible()
        p.wait_for_function('n=>window.jobs.length===n',arg=i)
        job=p.evaluate('window.jobs.at(-1)')
        assert len(s.paid)==i and 'QA-'+case in job and 'ยอดรับชำระ 12.00 บาท' in job
        assert 'ส่วนลดรวม −3.00 บาท' in job and 'QA counter' in job
        assert ('ทอน 8.00' in job if case=='cash' else 'PromptPay' in job)
        if i==1:
            start=s.list_calls
            for _ in range(70):
                if s.list_calls>start: break
                p.wait_for_timeout(100)
            assert s.list_calls>start
            expect(confirm).to_have_count(0)
            expect(qr).not_to_be_visible()
            expect(on_display).not_to_be_visible()
            assert p.evaluate('window.jobs.length')==1
        print('PASS pickup',case)
    print('PASS required slip blocked, dismiss, failed collection, stale poll, 4 receipts')


if __name__=='__main__':
    assert json.loads((ROOT/'dist/preview-version.json').read_text())['branch']=='test-order-system'
    with ThreadingHTTPServer(('127.0.0.1',0),partial(SimpleHTTPRequestHandler,directory=str(ROOT/'dist'))) as server:
        Thread(target=server.serve_forever,daemon=True).start()
        with sync_playwright() as pw:
            browser=pw.chromium.launch(executable_path=os.environ['CHROMIUM_PATH'])
            s=Pickup()
            ctx=browser.new_context(viewport=dict(width=1366,height=844),service_workers='block')
            ctx.route('**/*',s.route)
            page=ctx.new_page()
            page.set_default_timeout(8000)
            page.goto(f'http://127.0.0.1:{server.server_port}')
            check(page,s)
            browser.close()
        server.shutdown()
