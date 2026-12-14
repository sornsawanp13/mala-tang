// The same list drives the disabled control, its description, and new submissions.
// An existing idempotent request is retried separately with its original payload.
export function channelProblems({features, salesConfig, catalogError, fulfillment, pickupService,
  paymentMethod, codType, paymentChannels}) {
  if (!features) return ['กำลังโหลดช่องทางสั่งอาหาร หากรอนานให้ตรวจอินเทอร์เน็ตแล้วโหลดหน้าใหม่'];
  if (!features.online_enabled) return ['ร้านปิดรับออเดอร์ออนไลน์ชั่วคราว'];
  if (!salesConfig) return [catalogError ? 'โหลดเมนูไม่สำเร็จ กำลังลองใหม่' : 'กำลังโหลดเมนูและเวลาเปิดร้าน'];
  const problems = [];
  if (salesConfig.within_hours === false) problems.push('อยู่นอกเวลารับออเดอร์ออนไลน์');
  if (fulfillment === 'delivery') {
    if (!features.delivery_enabled) problems.push('ร้านปิดบริการจัดส่ง กรุณาเลือกรับที่ร้าน');
    if (paymentMethod === 'cash') problems.push('การจัดส่งใช้เงินสดที่ร้านไม่ได้ กรุณาเปลี่ยนวิธีชำระเงิน');
  } else if (!features[pickupService]) {
    problems.push('ร้านไม่เปิดรับอาหารรูปแบบนี้ กรุณาเปลี่ยนวิธีรับอาหาร');
  }
  if (paymentMethod === 'cod' && !features.cod_enabled) problems.push('ร้านปิดรับชำระเงินปลายทาง');
  if (!paymentChannels) problems.push('กำลังโหลดวิธีชำระเงิน หากรอนานให้ตรวจอินเทอร์เน็ตแล้วโหลดหน้าใหม่');
  else if (!paymentChannels.cash_enabled && !paymentChannels.qr_enabled) problems.push('ยังไม่มีช่องทางชำระเงินที่เปิดใช้งาน');
  else if (paymentMethod === 'cash' || (paymentMethod === 'cod' && codType === 'cash')) {
    if (!paymentChannels.cash_enabled) problems.push('ร้านปิดรับเงินสด กรุณาเลือกวิธีชำระเงินอื่น');
  } else if (!paymentChannels.qr_enabled) problems.push('ร้านยังไม่เปิดรับ QR กรุณาเลือกวิธีชำระเงินอื่น');
  return problems;
}

export function cartProblems({unavailableLine, hasBowls, hasProducts, formatAllowed, menuReady,
  invalidSpice, invalidSauces, missingSoup, lineCount, sauceCount, maxCups, badCup}) {
  const problems = [];
  if (!hasBowls && !hasProducts) problems.push('กรุณาเพิ่มวัตถุดิบหรือสินค้าลงตะกร้า');
  if (unavailableLine) problems.push('มีรายการที่หยุดขาย กรุณานำออกจากตะกร้าหรือเลือกถ้วยใหม่');
  if (!formatAllowed) problems.push(hasBowls && hasProducts
    ? 'ร้านยังไม่เปิดให้สั่งวัตถุดิบและสินค้าชิ้นในบิลเดียวกัน กรุณาแยกสั่ง'
    : 'ร้านยังไม่เปิดขายในรูปแบบที่เลือก กรุณาปรับรายการในตะกร้า');
  if (lineCount > 40) problems.push('วัตถุดิบเกิน 40 รายการในถ้วยนี้ กรุณาลบบางรายการ');
  if (!lineCount && sauceCount) problems.push('กรุณาเพิ่มวัตถุดิบในถ้วยนี้หรือลบน้ำจิ้มที่เลือกไว้');
  if (hasBowls && !menuReady) problems.push('กำลังโหลดน้ำซุปและระดับความเผ็ด หากรอนานให้โหลดหน้าใหม่');
  else if (missingSoup) problems.push('กรุณาเลือกน้ำซุปหรือเปลี่ยนเป็นแบบแห้ง');
  else if (hasBowls && invalidSpice) problems.push('กรุณาตรวจน้ำซุปและความเผ็ดทุกถ้วย ถ้าเมนูเปลี่ยนให้ลบถ้วยเดิมแล้วเลือกใหม่');
  if (hasBowls && invalidSauces) {
    problems.push(badCup >= 0 ? 'เลือกน้ำจิ้มถ้วยที่ ' + (badCup + 1) + ' ให้ครบตามเงื่อนไข หรือลบถ้วยนี้'
      : 'น้ำจิ้มเกินจำนวนที่ร้านกำหนด กรุณาลดให้เหลือไม่เกิน ' + maxCups + ' ถ้วย');
  }
  return problems;
}

export function deliveryProblems(details, gpsBusy, serviceable) {
  const problems = [];
  const name = details.name.trim();
  if (name && name.length < 2) problems.push('กรุณากรอกชื่อผู้สั่งอย่างน้อย 2 ตัวอักษร');
  if (!details.address.trim()) problems.push('กรุณาระบุที่อยู่จัดส่ง');
  if (gpsBusy) problems.push('กำลังตรวจตำแหน่งและพื้นที่จัดส่ง');
  else if (details.latitude == null || details.longitude == null) problems.push('กรุณาระบุตำแหน่ง GPS และตรวจสอบพื้นที่จัดส่ง');
  else if (!serviceable) problems.push('ยังยืนยันพื้นที่จัดส่งไม่ได้ กรุณาตรวจพิกัดอีกครั้งหรือเลือกรับที่ร้าน');
  return problems;
}
