const dependencies = [
  ['online_enabled', ['dine_in', 'takeaway', 'delivery_enabled']],
  ['pos_enabled', ['customer_display', 'hold_bills']],
  ['customer_display', ['display_qr', 'signage_ads']],
  ['qr_enabled', ['display_qr']],
  ['delivery_enabled', ['zone_limits', 'charge_delivery', 'assign_driver', 'cod_enabled', 'require_delivery_proof', 'driver_reviews']],
  ['weighted_sales', ['mixed_sales', 'multiple_bowls', 'choose_soup', 'choose_spice', 'is_enabled']],
  ['product_sales', ['mixed_sales', 'product_only']],
  ['chat_enabled', ['chat_images', 'chat_alerts']],
  ['reviews_enabled', ['review_reply', 'driver_reviews']],
  ['promotions_enabled', ['coupons_enabled', 'promotion_stacking_enabled']],
  ['finance_menu', ['report_summary', 'report_chart', 'report_calendar', 'report_ledger', 'report_product', 'report_expense', 'report_target', 'report_orders', 'report_loss', 'report_dashboard']]
];

export function featureImpact(original, draft, labels) {
  const messages = [];
  for (const [parent, children] of dependencies) {
    if (draft[parent] !== false) continue;
    const pending = children.filter(key => draft[key] && (original[parent] !== draft[parent] || original[key] !== draft[key]));
    if (pending.length) messages.push('เมื่อปิด ' + labels[parent] + ' ตัวเลือกที่ขึ้นกับระบบนี้จะมีผลอีกครั้งเมื่อเปิดกลับ ได้แก่ ' + pending.map(key => labels[key]).join(' · '));
  }
  if (original.zone_limits && !draft.zone_limits && draft.delivery_enabled) messages.push('ออเดอร์จัดส่งใหม่จะไม่ถูกจำกัดด้วยพื้นที่บริการที่ร้านตั้งไว้ ลูกค้ายังต้องระบุพิกัด');
  if (original.charge_delivery && !draft.charge_delivery && draft.delivery_enabled) messages.push('ออเดอร์จัดส่งใหม่จะไม่คิดค่าจัดส่ง');
  if (original.qr_enabled && !draft.qr_enabled && draft.slip_mode !== 'none') messages.push('ร้านจะเก็บค่าการแนบสลิปไว้สำหรับเมื่อเปิด PromptPay อีกครั้ง');
  return messages;
}
