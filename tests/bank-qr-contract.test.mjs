import assert from 'node:assert/strict'
import test from 'node:test'
import {bankQrEnabled,processBankPayment,verifyBankPayment,matchSettlement} from '../supabase/functions/_shared/bankQr.mjs'

const order={id:'fixture-order',mode:'api',merchantId:'fixture-merchant',provider:'fixture-bank',netSatang:7550,status:'pending',cancelled:false}
const payment={orderRef:order.id,merchantId:order.merchantId,provider:order.provider,amountSatang:7550,currency:'THB',status:'settled',reference:'fixture-reference'}
function fixture({notice={verified:true,reference:payment.reference},transaction=payment,snapshot=order}={}) {
  const calls=[]
  return {calls,adapter:{provider:order.provider,
    async verifySignedNotification(raw){calls.push(['verify',raw]);return notice},
    async lookupSettlement(ref){calls.push(['lookup',ref]);return transaction}},
    async read(ref){calls.push(['read',ref]);return snapshot}}
}
const raw={fixture:true,amountSatang:1,paid:true}
const verify=f=>verifyBankPayment(raw,f.adapter,f.read)

test('live entry remains disabled without accessing adapter or repository',async()=>{
  assert.equal(bankQrEnabled,false)
  const trap=new Proxy({},{get(){assert.fail('disabled route accessed dependency')}})
  assert.deepEqual(await processBankPayment(raw,trap,trap),{status:'disabled'})
})
test('verified notification triggers independent lookup and exact snapshot match',async()=>{
  const f=fixture()
  assert.deepEqual(await verify(f),{status:'verified',settlement:{orderId:order.id,provider:order.provider,merchantId:order.merchantId,transactionRef:payment.reference,amountSatang:7550,currency:'THB'}})
  assert.deepEqual(f.calls,[['verify',raw],['lookup',payment.reference],['read',order.id]])
})
test('missing or malformed signed reference never triggers lookup',async()=>{
  for(const notice of [null,{}, {reference:1},{reference:' '},{reference:'x\n'},{reference:'x'.repeat(161)}]){
    const f=fixture({notice:notice && {verified:true,...notice}});assert.deepEqual(await verify(f),{status:'unverified'});assert.equal(f.calls.length,1)
  }
})
test('bank lookup with wrong reference or provider never reads order',async()=>{
  for(const transaction of [null,{...payment,reference:'other'},{...payment,provider:'other'},{...payment,orderRef:' '}]){
    const f=fixture({transaction});assert.deepEqual(await verify(f),{status:'unverified'});assert.equal(f.calls.length,2)
  }
})
test('unsettled, wrong amount, currency, merchant and order never verify',async()=>{
  for(const change of [{status:'pending'},{amountSatang:7551},{amountSatang:'7550'},{currency:'USD'},{merchantId:'other'},{orderRef:'other'}]){
    assert.deepEqual(await verify(fixture({transaction:{...payment,...change}})),{status:'mismatch'})
  }
})
test('cancelled, already paid, missing or non-API order never verifies',async()=>{
  for(const snapshot of [null,{...order,cancelled:true},{...order,cancelled:undefined},{...order,status:'paid'},{...order,mode:'static'},{...order,mode:'dynamic'}]){
    assert.deepEqual(await verify(fixture({snapshot})),{status:'mismatch'})
  }
})
test('reject noncanonical identifiers and unsafe satang',()=>{
  for(const change of [{reference:' fixture-reference'},{reference:'fixture-reference\u0000'},{reference:12}])assert.equal(matchSettlement(order,{...payment,...change}),null)
  for(const n of [0,-1,1.5,Number.MAX_SAFE_INTEGER+1])assert.equal(matchSettlement({...order,netSatang:n},{...payment,amountSatang:n}),null)
})
test('transport failure propagates and no order is read',async()=>{
  const f=fixture();f.adapter.lookupSettlement=async()=>{throw new Error('fixture timeout')}
  await assert.rejects(verify(f),/fixture timeout/);assert.equal(f.calls.length,1)
})
test('read-only seam does not settle even on repeated valid notifications',async()=>{
  const f=fixture();let writes=0;f.adapter.settleOnce=()=>{writes++}
  for(let i=0;i<3;i++)assert.equal((await verify(f)).status,'verified')
  assert.equal(writes,0)
})

test('reject negative or ambiguous signature verification without any bank lookup',async()=>{
  for(const flag of [false,undefined,'true',1,null]){
    const f=fixture({notice:{verified:flag,reference:payment.reference}})
    assert.deepEqual(await verify(f),{status:'unverified'})
    assert.deepEqual(f.calls,[['verify',raw]])
  }
})
test('direct matcher and adapter both fail closed on missing cancellation or invalid provider',async()=>{
  for(const cancelled of [undefined,null,0,'false']) assert.equal(matchSettlement({...order,cancelled},payment),null)
  const provider='x'.repeat(61)
  assert.equal(matchSettlement({...order,provider},{...payment,provider}),null)
  const f=fixture()
  f.adapter.provider=provider
  assert.deepEqual(await verify(f),{status:'unverified'})
  assert.equal(f.calls.length,0)
})
