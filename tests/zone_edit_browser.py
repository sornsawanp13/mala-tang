"""Standalone editor regression. No login, network, store records or secrets."""
import os
from pathlib import Path
import subprocess
from playwright.sync_api import sync_playwright, expect

ROOT = Path(__file__).resolve().parents[1]
ENTRY = """
import React from 'react';
import {createRoot} from 'react-dom/client';
import Editor from './src/DeliveryZonesPanel.jsx';

const zone = {id:'zone', name:'QA area', delivery_fee:15, is_active:false,
              boundary:[[1,1],[1,2],[2,1]], updated_at:'start'};
window.externalEdit = () => Object.assign(zone,{updated_at:'changed',delivery_fee:25});
const db = {from(name) {
  if (name!=='delivery_service_zones') throw Error('Unexpected table');
  const filter={};
  let delta;
  return {
    select(){return this},
    order(){return {data:[structuredClone(zone)]}},
    update(fields){delta=fields;return this},
    eq(key,value){filter[key]=value;return this},
    maybeSingle(){
      if(filter.id!==zone.id || filter.updated_at!==zone.updated_at || filter.is_active!==zone.is_active)
        return {data:null};
      Object.assign(zone,delta);
      return {data:{id:zone.id}};
    }
  }
}};
createRoot(document.getElementById('app')).render(<Editor db={db}/>);
"""


def run():
    bundle = subprocess.run([ROOT/'node_modules/.bin/esbuild','--bundle','--loader=jsx'],
                            cwd=ROOT,input=ENTRY,text=True,capture_output=True,check=True).stdout
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.environ['CHROMIUM_PATH'])
        page = browser.new_page(offline=True, viewport={'width':390, 'height':844})
        page.set_content('<main id="app"></main>')
        page.add_script_tag(content=bundle)
        button = lambda label: page.get_by_role('button',name=label,exact=True)
        fee = page.get_by_label('ค่าจัดส่ง',exact=True)
        name = page.get_by_label('ชื่อพื้นที่',exact=True)
        bounds = page.get_by_role('textbox',name='พิกัดขอบเขต (JSON)')
        button('แก้ไขพื้นที่').click()
        name.fill('Updated QA')
        fee.fill('20')
        bounds.fill('[[1,1]]')
        button('บันทึกการแก้ไขพื้นที่').click()
        expect(page.get_by_text('เขตพื้นที่ต้องเป็นพิกัด',exact=False)).to_be_visible()
        bounds.fill('[[1,1],[1,3],[3,1]]')
        button('บันทึกการแก้ไขพื้นที่').click()
        expect(page.get_by_text('Updated QA',exact=True)).to_be_visible()
        button('เปิดพื้นที่').click()
        expect(button('ปิดพื้นที่')).to_be_visible()
        button('แก้ไขพื้นที่').click()
        expect(fee).to_have_value('20')
        expect(bounds).to_have_value('[[1,1],[1,3],[3,1]]')
        fee.fill('30')
        page.evaluate('window.externalEdit()')
        button('บันทึกการแก้ไขพื้นที่').click()
        expect(page.get_by_text('พื้นที่นี้เปลี่ยนแล้ว',exact=False)).to_be_visible()
        button('ยกเลิกการแก้ไข').click()
        button('แก้ไขพื้นที่').click()
        expect(fee).to_have_value('25')
        expect(page.locator('article')).to_have_count(1)
        print('PASS isolated mobile zone editor and stale write protection')
        browser.close()


if __name__=='__main__':
    run()
