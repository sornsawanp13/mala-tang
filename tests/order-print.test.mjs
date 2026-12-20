import assert from 'node:assert/strict';
import test from 'node:test';
import {printOrderDocument} from '../src/orderPrint.js';

function render(order, kitchen = false, receipt = {}, options = {}) {
  const nodes = [];
  let prints = 0;
  const previous = globalThis.window;
  globalThis.window = {open:()=>({
    document:{createElement:()=>({}),head:{append(){}},body:{append(el){nodes.push(el.textContent);}}},
    focus(){},print(){prints++;}
  })};
  try {
    printOrderDocument({orders:order,created_at:'2026-12-01T00:00:00Z', ...receipt}, kitchen, {onError:assert.fail,...options});
    assert.equal(prints,1);
    return nodes.filter(Boolean);
  } finally {
    if(previous === undefined) delete globalThis.window;
    else globalThis.window = previous;
  }
}

test('delivery without coupon prints fee, merchandise and total on both reprints',()=>{
  const order={order_number:'QA',total_amount:35,delivery_fee_amount:20};
  const receipt={method:'cash',online:true};
  const lines=render(order,false,receipt);
  assert.deepEqual(lines,render(order,false,receipt));
  for(const line of ['ยอดสินค้า 15.00 บาท','ค่าจัดส่ง 20.00 บาท','ยอดรับชำระ 35.00 บาท','เงินสด']) assert.ok(lines.includes(line));
});
test('cash POS receipt reconciles gift, coupon, cashier and cash change',()=>{
  const order={order_number:'QA',total_amount:45,subtotal_amount:60,discount_amount:15,promotion_code:'GIFT',
    order_product_items:[{product_name:'น้ำ',quantity:3,unit_price:15},{product_name:'น้ำ',quantity:1,unit_price:0,note:'ของแถม: GIFT'}]};
  const lines=render(order,false,{cashier_name:'QA POS',method:'cash',amount:45,received:50,change_amount:5});
  for(const line of ['ผู้คิดเงิน: QA POS','น้ำ × 1  0.00','ของแถม: GIFT','ส่วนลดรวม −15.00 บาท','ยอดรับชำระ 45.00 บาท','รับ 50.00','ทอน 5.00']) assert.ok(lines.includes(line));
});
test('weighted-only kitchen ticket preserves bowl note and ingredient weight',()=>{
  const order={order_bowls:[{id:'b',bowl_number:1,cooking_method:'dry',bowl_note:'ไม่ใส่ซอส'}],
    order_items:[{bowl_id:'b',ingredient_name:'เห็ด',weight_grams:200,price:50}]};
  const lines=render(order,true);
  assert.ok(lines.includes('เห็ด 200 กรัม'));
  assert.ok(lines.includes('หมายเหตุ: ไม่ใส่ซอส'));
  assert.ok(!lines.some(line=>line.includes('ยอดรับชำระ')));
});
test('shop settings apply independent widths and preserve an intentionally blank receipt footer',async()=>{
  const {printOptions}=await import('../src/orderPrint.js');
  const settings={shop_name:' ร้านทดสอบ ',print_settings:{receipt_width:58,kitchen_width:80,footer:''}};
  assert.deepEqual(printOptions(settings),{width:'58',shop:'ร้านทดสอบ',footer:''});
  assert.equal(printOptions(settings,true).width,'80');
  assert.equal(printOptions({print_settings:{receipt_width:-20}}).width,'80');
});

test('kitchen reprint keeps custom sauce quantities with their bowl and legacy cups',()=>{
  const order={order_bowls:[{id:'b',bowl_number:1,cooking_method:'dry'}], order_sauces:[
    {bowl_id:'b',sauce_type:'custom',sauce_name:'ผสมเอง',ingredients:[{ingredient_name:'งา',spoons:1}]},
    {bowl_id:null,sauce_type:'custom',sauce_name:'ถ้วยแยก',ingredients:[{name:'กระเทียม',spoons:2}]}]};
  const ticket=render(order,true);
  for(const [name,part] of [['ผสมเอง','งา 1 ช้อน'],['ถ้วยแยก','กระเทียม 2 ช้อน']]){
    const index=ticket.indexOf('น้ำจิ้ม: '+name);
    assert.ok(index>=0);
    assert.equal(ticket[index+1],part);
  }
});

test('guard repeated jobs by order and document, release on errors and allow later copies',()=>{
  const original=globalThis.window;
  const clock=globalThis.performance;
  let now=0, jobs=0, blocked=true, broken=false;
  const errors=[];
  globalThis.performance={now:()=>now};
  globalThis.window={open:()=>blocked?null:{
    document:{createElement:()=>({}),head:{append(){}},body:{append(){}}},
    focus(){},print(){if(broken)throw Error('driver');jobs++;}
  }};
  function send(id,kitchen=false,viaOrder=false){
    const receipt=viaOrder?{orders:{id}}:{orders:{},order_id:id};
    printOrderDocument(receipt,kitchen,{onError:msg=>errors.push(msg)});
  }
  try {
    send('A');
    blocked=false;
    broken=true;
    send('A');
    broken=false;
    send('A');
    send('A',false,true);
    send('A',true,true);
    send('A',true);
    send('B');
    now=2999;
    send('A');
    assert.equal(jobs,3);
    assert.equal(errors.length,5);
    assert.equal(errors.filter(e=>e.includes('3 วินาที')).length,3);
    now=3000;
    send('A');
    assert.equal(jobs,4);
  } finally {
    globalThis.performance=clock;
    if(original===undefined)delete globalThis.window;
    else globalThis.window=original;
  }
});


test('equipment sample marks both ends, with no prices for kitchen staff',()=>{
  for(const kitchen of [true,false]){
    const lines=render({order_number:'TEST',total_amount:75},kitchen,{method:'cash',received:100,change_amount:25},{sample:true});
    assert.match(lines[0],/ทดสอบเท่านั้น/);
    assert.match(lines.at(-1),/ไม่มีการขาย/);
    assert.ok(lines.includes(kitchen?'ตัวอย่างใบครัว':'ตัวอย่างใบเสร็จ'));
    assert.equal(lines.some(x=>x.includes('75.00')), !kitchen);
    assert.equal(lines.some(x=>x.includes('ทอน 25.00')), !kitchen);
  }
});
