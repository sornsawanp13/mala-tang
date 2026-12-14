import {test} from 'node:test';
import assert from 'node:assert/strict';
import {cartProblems,channelProblems,deliveryProblems} from '../src/checkoutValidation.mjs';

const weighted = {hasBowls:true,hasProducts:false,formatAllowed:true,menuReady:true,lineCount:1,
  sauceCount:0,maxCups:3,badCup:-1};
test('checkout only allows available lines and complete bowls',()=>{
  assert.deepEqual(cartProblems(weighted),[]);
  assert.deepEqual(cartProblems({...weighted,hasBowls:false,hasProducts:true,invalidSpice:true,lineCount:0}),[]);
  const cases=[
    [{hasBowls:false,lineCount:0},'เพิ่มวัตถุดิบ'],
    [{unavailableLine:true},'หยุดขาย'],
    [{formatAllowed:false},'รูปแบบ'],
    [{hasProducts:true,formatAllowed:false},'แยกสั่ง'],
    [{menuReady:false},'กำลังโหลดน้ำซุป'],
    [{invalidSpice:true},'ความเผ็ด'],
    [{invalidSpice:true,missingSoup:true},'เลือกน้ำซุป'],
    [{invalidSauces:true,badCup:1},'น้ำจิ้มถ้วยที่ 2'],
    [{invalidSauces:true,sauceCount:4},'ไม่เกิน 3'],
    [{lineCount:0,sauceCount:1},'ลบน้ำจิ้ม'],
    [{lineCount:41},'40 รายการ']
  ];
  for (const [delta,label] of cases) assert.ok(cartProblems({...weighted,...delta}).join().includes(label),label);
});
test('checkout explains channel, opening hours and payment gates',()=>{
  const features={online_enabled:true,takeaway:true,delivery_enabled:true,cod_enabled:true};
  const cash={features,salesConfig:{within_hours:true},fulfillment:'pickup',pickupService:'takeaway',
    paymentMethod:'cash',paymentChannels:{cash_enabled:true,qr_enabled:false}};
  const cod={...cash,fulfillment:'delivery',paymentMethod:'cod',codType:'cash'};
  assert.deepEqual(channelProblems(cash),[]);
  assert.deepEqual(channelProblems(cod),[]);
  const cases=[
    [{features:null},'กำลังโหลดช่องทาง'],
    [{features:{}},'ปิดรับออเดอร์'],
    [{salesConfig:null},'กำลังโหลดเมนู'],
    [{salesConfig:null,catalogError:true},'ไม่สำเร็จ'],
    [{salesConfig:{within_hours:false}},'นอกเวลา'],
    [{pickupService:'dine_in'},'วิธีรับอาหาร'],
    [{fulfillment:'delivery'},'เงินสดที่ร้าน'],
    [{...cod,features:{...features,delivery_enabled:false}},'ปิดบริการจัดส่ง'],
    [{...cod,features:{...features,cod_enabled:false}},'ปลายทาง'],
    [{paymentChannels:null},'กำลังโหลดวิธีชำระเงิน'],
    [{paymentChannels:{}},'ยังไม่มีช่องทาง'],
    [{paymentChannels:{qr_enabled:true}},'ปิดรับเงินสด'],
    [{paymentMethod:'promptpay'},'QR'],
    [{...cod,codType:'promptpay'},'QR']
  ];
  for (const [delta,label] of cases) assert.ok(channelProblems({...cash,...delta}).join().includes(label),label);
});
test('delivery requires verified coordinates as well as channel contact rules',()=>{
  const address={name:'QA',address:'QA',latitude:14,longitude:100};
  assert.deepEqual(deliveryProblems(address,false,true),[]);
  for (const invalid of [{name:'Q'},{address:' '},{latitude:null},{longitude:null}])
    assert.ok(deliveryProblems({...address,...invalid},false,true).length);
  assert.match(deliveryProblems(address,true,true)[0],/กำลังตรวจ/);
  assert.match(deliveryProblems(address,false,false)[0],/พื้นที่จัดส่ง/);
});
