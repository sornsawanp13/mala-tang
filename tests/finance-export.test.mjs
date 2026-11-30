import test from 'node:test';
import assert from 'node:assert/strict';
import {unzipSync, strFromU8} from 'fflate';
import {exportFinance} from '../src/financeExport.js';

test('CSV and Excel preserve amounts, Thai names and safe text', async t => {
  let blob, filename;
  t.mock.method(URL, 'createObjectURL', value => { blob = value; return 'blob:test'; });
  globalThis.document = { createElement: () => ({ click() { filename = this.download; } }) };
  t.after(() => { delete globalThis.document; });
  const rows = [['ชาม & ซุป', -2.5], ['=1+1', 0]];
  await exportFinance('csv', 'QA', ['ชื่อ', 'กำไร'], rows);
  assert.equal(filename, 'QA.csv');
  assert.match(await blob.text(), /"ชาม & ซุป","-2.5"/);
  assert.match(await blob.text(), /"'=1\+1","0"/);
  await exportFinance('xlsx', 'QA', ['ชื่อ', 'กำไร'], rows);
  assert.equal(filename, 'QA.xlsx');
  const files = unzipSync(new Uint8Array(await blob.arrayBuffer()));
  const sheet = strFromU8(files['xl/worksheets/sheet1.xml']);
  assert.ok(files['xl/workbook.xml']);
  assert.match(sheet, /ชาม &amp; ซุป/);
  assert.match(sheet, /<v>-2.5<\/v>/);
  assert.match(sheet, />=1\+1<\/t>/);
});
