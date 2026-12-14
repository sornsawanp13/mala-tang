// Server-only contract. Deliberately not a deployed Edge entry point.
// No bank adapter or enabled route exists until the provider approves access.
// Never use payment UI, screenshots, client flags or callback amounts as evidence.
export const bankQrEnabled = false

const validId = value => typeof value==='string' && value.length>0 &&
  value.length<=160 && value.trim()===value && !/[\u0000-\u001f\u007f]/u.test(value)

// Match the database uniqueness key and provider length. A missing or
// indeterminate verification flag must never allow a lookup or settlement.
const validProvider = value => validId(value) && value.length<=60

export function matchSettlement(order, transaction) {
  if(!order || !transaction || order.mode!=='api' || order.cancelled!==false ||
     !['pending','reviewing'].includes(order.status) || transaction.status!=='settled' ||
     !Number.isSafeInteger(order.netSatang) || order.netSatang<=0 ||
     transaction.amountSatang!==order.netSatang || transaction.currency!=='THB' ||
     !validId(order.id) || !validId(order.merchantId) || !validProvider(order.provider) ||
     transaction.merchantId!==order.merchantId || transaction.provider!==order.provider ||
     transaction.orderRef!==order.id || !validId(transaction.reference)) return null
  return {orderId:order.id, provider:order.provider, merchantId:order.merchantId,
    transactionRef:transaction.reference, amountSatang:order.netSatang, currency:'THB'}
}

// Read-only verification seam for contract tests. This does not mark a bill
// paid, expose an HTTP endpoint, or authorize any caller to settle a payment.
// The adapter must verify the raw notification and independently query the bank.
// Transport failures propagate: the future endpoint must handle safe retries.
export async function verifyBankPayment(rawNotification, adapter, readPaymentSnapshot) {
  if(!validProvider(adapter?.provider) || typeof adapter.verifySignedNotification!=='function' ||
     typeof adapter.lookupSettlement!=='function' || typeof readPaymentSnapshot!=='function')
    return {status:'unverified'}
  const notice=await adapter.verifySignedNotification(rawNotification)
  if(notice?.verified!==true || !validId(notice.reference)) return {status:'unverified'}
  const payment=await adapter.lookupSettlement(notice.reference)
  if(!validId(payment?.orderRef) || payment.reference!==notice.reference ||
      payment.provider!==adapter.provider) return {status:'unverified'}
  const order=await readPaymentSnapshot(payment.orderRef)
  const verified=matchSettlement(order,payment)
  return verified ? {status:'verified', settlement:verified} : {status:'mismatch'}
}

// The repository must lock and recheck the order and recipient, claim both
// unique keys, mark paid, create exactly one receipt and enqueue one notification
// in one transaction. Never retry printing directly from a webhook.
export async function processBankPayment(rawNotification, adapter, repository) {
  if(!bankQrEnabled || !adapter || !repository) return {status:'disabled'}
  const result=await verifyBankPayment(rawNotification,adapter,
    orderRef=>repository.readPaymentSnapshot(orderRef))
  if(result.status!=='verified') return result
  return repository.settleOnce(result.settlement)
}
