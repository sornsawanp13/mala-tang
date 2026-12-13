"""Render the shop's receipt and kitchen ticket to memory. Requires PyMuPDF.
The observable boundary is window.print. No driver or drawer is installed.
"""
import os
from pathlib import Path
from shutil import which

import fitz
from playwright.sync_api import sync_playwright

source = (Path(__file__).resolve().parents[1]/'src/orderPrint.js').read_text()
with sync_playwright() as pw:
    browser = pw.chromium.launch(executable_path=os.getenv('CHROMIUM_PATH') or which('chromium'))
    ctx = browser.new_context()
    ctx.route('**/*',lambda route: route.abort())
    page = ctx.new_page()
    page.add_script_tag(type='module',content=source+'\nwindow.renderTestTicket = printOrderDocument;')
    page.wait_for_function("typeof window.renderTestTicket === 'function'")
    page.evaluate("""() => {
      const open = window.open.bind(window);
      window.open = (...args) => {
        const popup = open(...args);
        popup.jobCount = 0;
        popup.print = () => popup.jobCount++;
        return popup;
      };
    }""")
    for width in [58,80]:
        for kitchen in [False,True]:
            with page.expect_popup() as opened:
                page.evaluate("""([width,kitchen]) => {
                  const receipt = {method:'cash', amount:75, received:100, change_amount:25, cashier_name:'QA-TILL',
                    created_at:'2026-12-13T09:00:00Z',
                    orders:{order_number:'QA-334',subtotal_amount:87,discount_amount:12,total_amount:75,
                      order_bowls:[{id:'A',bowl_number:1,bowl_note:'QA-NOTE-A',soup_name:'หม่าล่า'},
                                   {id:'B',bowl_number:2,bowl_note:'QA-NOTE-B',soup_name:'น้ำดำ'}],
                      order_items:[{ingredient_name:'ผัก',bowl_id:'A',weight_grams:200,price:58},
                                   {ingredient_name:'เห็ด',bowl_id:'B',weight_grams:100,price:29}]}};
                  window.renderTestTicket(receipt,kitchen,{width:String(width),shop:'ซุปซุป หม่าล่า',onError:msg=>{throw Error(msg)}});
                }""",[width,kitchen])
            popup=opened.value
            assert popup.evaluate('window.jobCount') == 1
            dom=popup.locator('body').inner_text()
            assert ('ยอดรับชำระ' in dom) != kitchen
            assert all(s in dom for s in ('200 กรัม','100 กรัม','QA-NOTE-A','QA-NOTE-B'))
            if not kitchen:
                assert all(s in dom for s in ('ส่วนลดรวม −12.00','ยอดรับชำระ 75.00','ทอน 25.00'))
            paper=popup.pdf(width=f'{width}mm',height='250mm',print_background=True)
            with fitz.open(stream=paper,filetype='pdf') as doc:
                assert len(doc)==1
                sheet=doc[0]
                assert abs(sheet.rect.width*25.4/72-width)<0.6
                assert all(tag in sheet.get_text() for tag in ('QA-334','QA-TILL','QA-NOTE-A','QA-NOTE-B'))
                assert all(0<=x0<x1<=sheet.rect.width+0.2 for x0,_,x1,*_ in sheet.get_text('words'))
                print('PASS browser print job',width,'mm','kitchen' if kitchen else 'receipt')
            popup.close()
    browser.close()
