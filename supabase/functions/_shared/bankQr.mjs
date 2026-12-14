// Server-only contract. Deliberately not a deployed Edge entry point.
// No bank adapter or enabled route exists until the provider approves access.
// Never use payment UI, screenshots, client flags or callback amounts as evidence.
export const bankQrEnabled = false

export function matchSettlement(order, transaction) {
  if(!order || !transaction || order.mode!=='api' || order.cancelled ||
     !['pending','reviewing'].includes(order.status) || transaction.status!=='settled' ||
     !Number.isSafeInteger(order.netSatang) || order.netSatang<=0 ||
     transaction.amountSatang!==order.netSatang || transaction.currency!=='THB' ||
     !order.id || !order.merchantId || !order.provider ||
     transaction.merchantId!==order.merchantId || transaction.provider!==order.provider ||
     transaction.orderRef!==order.id || typeof transaction.reference!=='string' ||
     !transaction.reference.trim() || transaction.reference.length>160) return null
  return {orderId:order.id, provider:order.provider, merchantId:order.merchantId,
    transactionRef:transaction.reference, amountSatang:order.netSatang, currency:'THB'}
}

// The provider adapter must verify the raw notification, then independently
// look up settlement using its authenticated server API. The repository must
// lock and recheck the order and recipient, claim both unique keys, mark paid,
// create exactly one receipt and enqueue one notification in one transaction.
// Never retry printing directly from a webhook. Duplicates have no effects.
export async function processBankPayment(rawNotification, adapter, repository) {
  if(!bankQrEnabled || !adapter || !repository) return {status:'disabled'}
  const notice=await adapter.verifySignedNotification(rawNotification)
  if(!notice?.reference) return {status:'unverified'}
  const payment=await adapter.lookupSettlement(notice.reference)
  if(!payment?.orderRef || payment.reference!==notice.reference ||
      payment.provider!==adapter.provider) return {status:'unverified'}
  const order=await repository.readPaymentSnapshot(payment.orderRef)
  const verified=matchSettlement(order,payment)
  if(!verified) return {status:'mismatch'}
  return repository.settleOnce(verified)
}
