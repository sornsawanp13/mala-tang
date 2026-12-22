export function printOptions(settings = {}, kitchen = false) {
  const print = settings?.print_settings || {};
  const width = kitchen ? print.kitchen_width : print.receipt_width;
  return {
    width: Number(width) === 58 ? '58' : '80',
    shop: settings?.shop_name?.trim() || 'MALA TANG',
    footer: typeof print.footer === 'string' ? print.footer : 'ขอบคุณที่ใช้บริการ'
  };
}

// Suppress accidental repeated clicks in this tab, never a different ticket.
// Driver pulses must be disabled separately. A browser cannot inspect them.
const recentJobs = new Map();
const repeatDelay = 3000;

export function printOrderDocument(r, kitchen, {width='80',shop='MALA TANG',footer='ขอบคุณที่ใช้บริการ',sample=false,onError}) {
 const o=r.orders;
 if(!o){onError('ไม่พบรายละเอียดออเดอร์');return;}
 const id=r.order_id || o.id;
 const key=id && (kitchen?'kitchen:':'receipt:')+id;
 const now=performance.now();
 for(const [job,until] of recentJobs) if(until<=now)recentJobs.delete(job);
 if(key && recentJobs.has(key)){
   onError('เพิ่งส่งงานพิมพ์นี้ หากต้องการพิมพ์ซ้ำกรุณารอ 3 วินาที');
   return;
 }
 const win=window.open('','_blank','width=500,height=700');
 if(!win){onError('กรุณาอนุญาตหน้าต่างพิมพ์');return;}
 const d=win.document;d.title=kitchen?'ใบสั่งอาหาร':'ใบเสร็จ';
 const style=d.createElement('style');style.textContent=`@page{size:${width}mm auto;margin:3mm}body{font:13px sans-serif;width:${Number(width)-8}mm;margin:0;white-space:pre-wrap;overflow-wrap:anywhere}h2{text-align:center;font-size:17px}p{margin:5px 0}hr{border:0;border-top:1px dashed #555}`;d.head.append(style);
 const line=(t,tag='p')=>{const el=d.createElement(tag);el.textContent=t;d.body.append(el);};
 const money=v=>Number(v||0).toFixed(2);
 if(sample)line('ทดสอบเท่านั้น · ห้ามรับเงินหรือทำอาหาร','h2');
 line(shop,'h2');line(sample?(kitchen?'ตัวอย่างใบครัว':'ตัวอย่างใบเสร็จ'):(kitchen?'ใบสั่งอาหาร':'ใบเสร็จรับเงิน'),'h2');line(o.order_number);line(new Date(r.created_at).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'}));
 if(r.cashier_name)line('ผู้คิดเงิน: '+r.cashier_name);
 const items=o.order_items||[], sauces=o.order_sauces||[], bowls=o.order_bowls||[];
 const item=x=>line(`${x.ingredient_name} ${x.weight_grams} กรัม${kitchen?'':'  '+money(x.price)}`);
 function printSauce(cup) {
   line('น้ำจิ้ม: '+cup.sauce_name+(kitchen?'':' '+money(cup.price)));
   if (kitchen && cup.sauce_type === 'custom' && Array.isArray(cup.ingredients)) {
     for (const part of cup.ingredients) {
       line((part.name || part.ingredient_name || 'ส่วนผสม')+' '+part.spoons+' ช้อน');
     }
   }
 }
 for(const b of bowls){line(`ภาชนะ ${b.bowl_number} · ${b.cooking_method==='dry'?'แห้ง':b.soup_name||''} · ${b.spice_level||''}`);items.filter(x=>x.bowl_id===b.id).forEach(item);sauces.filter(x=>x.bowl_id===b.id).forEach(printSauce);if(b.bowl_note)line('หมายเหตุ: '+b.bowl_note);}
 items.filter(x=>!bowls.some(b=>b.id===x.bowl_id)).forEach(item);
 sauces.filter(x=>!bowls.some(b=>b.id===x.bowl_id)).forEach(printSauce);
 (o.order_product_items||[]).forEach(x=>{line(`${x.product_name} × ${x.quantity}${kitchen?'':'  '+money(Number(x.quantity)*Number(x.unit_price))}`);if(x.note)line((String(x.note).startsWith('ของแถม:')?'':'หมายเหตุ: ')+x.note);});
 if(!kitchen){
  d.body.append(d.createElement('hr'));
  if(o.promotion_code||Number(o.discount_amount)>0||Number(o.delivery_fee_amount)>0){line('ยอดสินค้า '+money(o.subtotal_amount ?? (Number(o.total_amount)+Number(o.discount_amount||0)-Number(o.delivery_fee_amount||0)))+' บาท');if(Number(o.delivery_fee_amount)>0)line('ค่าจัดส่ง '+money(o.delivery_fee_amount)+' บาท');(o.promotion_applications_329||[]).forEach(p=>line('โปรโมชั่น '+p.name+' ('+p.code+') −'+money(p.discount_amount)+' บาท'));if(!(o.promotion_applications_329||[]).length&&o.promotion_code)line('โปรโมชั่น '+o.promotion_code);if(Number(o.discount_amount)>0)line('ส่วนลดรวม −'+money(o.discount_amount)+' บาท');}
  line((sample?'ยอดตัวอย่าง ':'ยอดรับชำระ ')+money(r.amount??o.total_amount)+' บาท');line(({cash:'เงินสด',promptpay:'PromptPay',cod:'เก็บเงินปลายทาง'})[r.method] || 'ไม่ระบุวิธีชำระเงิน');
  if(r.method==='cash'&&!r.online){line('รับ '+money(r.received));line('ทอน '+money(r.change_amount));}
  line(footer);
 }
 if(sample)line('เอกสารทดสอบ · ไม่มีการขาย','h2');
 if(key)recentJobs.set(key,Infinity);
 try {
   win.focus();
   win.print();
   if(key)recentJobs.set(key,performance.now()+repeatDelay);
 } catch {
   if(key)recentJobs.delete(key);
   onError('ส่งงานพิมพ์ไม่สำเร็จ กรุณาตรวจเครื่องพิมพ์ก่อนลองอีกครั้ง');
 }
}
