import assert from 'node:assert/strict'
import test from 'node:test'
import {crc16,validateStatic,paymentPayload,route} from '../src/merchantQr.js'
import {bankQrEnabled,matchSettlement,processBankPayment} from '../supabase/functions/_shared/bankQr.mjs'

const merchant='00020101021130470016A0000006770101120115'+'0'.repeat(15)+'0204TEST53037645802TH6304'
const finish=s=>s+crc16(s)
const encoded=s=>'S'+Buffer.from(s).toString('hex')
test('fixed image is independent of amount and falls back only before order creation',()=>{
  const code=finish(merchant)
  const p={accounts:[{code},{target:'0'.repeat(10)}],primary:'static',fallback:'dynamic',staticEnabled:true,dynamicEnabled:true,staticIndex:0,dynamicIndex:1}
  assert.equal(route(p).mode,'static')
  const snapshot=encoded(route(p).account.code)
  p.staticEnabled=false
  assert.equal(route(p).mode,'dynamic')
  p.dynamicEnabled=false
  assert.equal(route(p),null)
  for(const amount of [12,75.50])assert.equal(paymentPayload(snapshot,amount,assert.fail),code)
  assert.throws(()=>paymentPayload(snapshot,0,assert.fail))
})
test('refuse damaged code, unknown format, bank QR with embedded amount, dynamic reuse, duplicate fields and wrong currency',()=>{
  for(const code of [merchant+'FFFF','https://example.invalid/',finish(merchant.replace('5802TH','540512.005802TH')),
    finish(merchant.replace('010211','010212')),finish(merchant.replace('5802TH','5802TH5802TH')),
    finish(merchant.replace('5303764','5303840')),finish(merchant.replace('A000000677010112','A000000677010113'))])
    assert.throws(()=>validateStatic(code))
})
test('API stays closed before official connection, including forged or replayed notifications',async()=>{
  assert.equal(bankQrEnabled,false)
  const unexpected=new Proxy({},{get:()=>assert.fail('No verifier or repository should be called')})
  for(let i=0;i<2;i++)assert.deepEqual(await processBankPayment({paid:true},unexpected,unexpected),{status:'disabled'})
})
test('proposed bank contract requires exact credited order, recipient, provider, reference and net satang',()=>{
  const order={id:'fixture',mode:'api',merchantId:'test',provider:'test',netSatang:1250,status:'pending',cancelled:false}
  const event={status:'settled',reference:'example',currency:'THB',provider:'test',orderRef:'fixture',merchantId:'test',amountSatang:1250}
  assert.equal(matchSettlement(order,event).amountSatang,1250)
  for(const change of [{orderRef:'other'},{status:'pending'},{merchantId:'other'},{amountSatang:1251},{amountSatang:'1250'},{currency:'USD'},{provider:'other'},{reference:''}]){
    assert.equal(matchSettlement(order,{...event,...change}),null)
  }
  for(const change of [{status:'paid'},{cancelled:true},{mode:'static'},{mode:'dynamic'}])
    assert.equal(matchSettlement({...order,...change},event),null)
})
