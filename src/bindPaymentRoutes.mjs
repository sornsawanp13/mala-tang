// Apply to the existing POS, tracking and customer display during the same
// Vite transform as the owner editor. Fail the build if an integration moves.
export function bindPaymentRoutes(source){
  const once=(from,to)=>{
    if(source.split(from).length!==2) throw Error('Missing or ambiguous payment binding: '+from.slice(0,40))
    source=source.replace(from,()=>to)
  }
  once('<PaymentConfigurationPanel/>','<PaymentRoutes db={db}/>')
  once("[qr,setQr] = useState('')","[qr,setQr] = useBillQr(payment)")
  once("[newQr,setNewQr]=useState('')","[newQr,setNewQr]=useBillQr(qrSale)")
  once("+'|'+activeOrder.total_amount:'';", "+'|'+activeOrder.total_amount+'|'+activeOrder.id:'';")
  once(",[qrImage,setQrImage]=useState('')","")
  once("useEffect(()=>{let alive=true;setQrImage('')","const [qrImage,setQrImage]=useBillQr(qrKey);useEffect(()=>{let alive=true;setQrImage('')")
  once('function promptpayPayload(phone, amount) {',`function promptpayPayload(receiver,amount) {
    return paymentPayload(receiver,amount,legacyDynamic)
  }
  function legacyDynamic(phone, amount) {`)
  once("if(qrSale?.payment_status==='pending')QRCode.toDataURL(promptpayPayload(qrSale.promptpay_id,Number(qrSale.total_amount)),{width:400,margin:4})",
    "if(qrSale?.payment_status==='pending')Promise.resolve().then(()=>QRCode.toDataURL(promptpayPayload(qrSale.promptpay_id,Number(qrSale.total_amount)),{width:400,margin:4}))")
  // The pickup RPC returns only a presence bit, never the private slip path.
  // A stale polling response must not redisplay a QR after a confirmed charge.
  once("activeOrder.payment_status==='reviewing'&&activeOrder.slip_url",
    "activeOrder.payment_status==='reviewing'&&activeOrder.has_slip===true")
  once("const selected=online.find(o=>o.id===selectedId);",
    "const verifiedPickups=useRef(new Set());const selected=online.find(o=>o.id===selectedId);")
  once("setOnline(data||[]);setOnlineError('');",
    "setOnline((data||[]).map(o=>verifiedPickups.current.has(o.id)?{...o,payment_status:'paid'}:o));setOnlineError('');")
  once("setPosMsg('บันทึกสำเร็จ');setShiftCash('');setReceived('');",`
    if(action==='pos_collect_order'){
      if(data!==true || !activeOrder || activeOrder.id!==args.p_order)throw Error('ตรวจสถานะบิลเดิมก่อนทำรายการอีกครั้ง')
      verifiedPickups.current.add(args.p_order)
      setOnline(rows=>rows.map(o=>o.id===args.p_order?{...o,payment_status:'paid'}:o))
      setSaleResult({...activeOrder,order_id:args.p_order,payment_status:'paid'})
      if(features?.sound_enabled && activeOrder.payment_method==='promptpay')playOrderTone()
    }
    setPosMsg('บันทึกสำเร็จ');setShiftCash('');setReceived('');`)
  once("<select value={selectedId} onChange={e=>{setSelectedId(e.target.value);setQrImage('');",
    "<select aria-label='เรียกออเดอร์ออนไลน์' disabled={posBusy||!!pending} value={selectedId} onChange={e=>{setSelectedId(e.target.value);setSaleResult(null);setQrSale(null);setQrImage('');")
  once("ยืนยันว่าได้รับเงินจริงสำหรับ '+activeOrder.order_number+' แล้ว?",
    "ตรวจเงินเข้าจริง '+Number(activeOrder.total_amount).toFixed(2)+' บาท สำหรับ '+activeOrder.order_number+' แล้วใช่ไหม?")
  once("PromptPay ใช้เงื่อนไขสลิปของออเดอร์ ระบบไม่ตรวจยอดธนาคารอัตโนมัติ",
    "{activeOrder?.payment_method==='promptpay'&&activeOrder.payment_status!=='paid'?(activeOrder.slip_mode_snapshot==='required'&&!activeOrder.has_slip?'รอลูกค้าแนบสลิปก่อนตรวจเงินเข้า':'ตรวจยอดเงินเข้าจริงก่อนยืนยัน ระบบไม่ตรวจธนาคารอัตโนมัติ'):''}")
  once("qr:features?.display_qr?newQr:","staticQr:qrSale.promptpay_id?.startsWith('S'),qr:features?.qr_enabled&&features?.display_qr?newQr:")
  once("qr:features?.display_qr&&qrKey?qrImage:","staticQr:qrKey.startsWith('S'),qr:features?.qr_enabled&&features?.display_qr&&qrKey?qrImage:")
  once("qrSale,newQr,saleResult,features?.display_qr,","qrSale,newQr,saleResult,features?.qr_enabled,features?.display_qr,")
  once('<p>สแกนชำระเงิน</p>',"<p>{bill.staticQr?'กรอกยอดตามจอและตรวจผู้รับก่อนโอน':'สแกนชำระเงิน'}</p>")
  once('สแกนผ่านแอปธนาคารเพื่อชำระเงิน',"{payment.promptpay_id?.startsWith('S')?'QR ร้านค้า • กรอกยอดตามบิลและตรวจชื่อผู้รับก่อนโอน':'ตรวจยอดและชื่อผู้รับในแอปธนาคารก่อนโอน'}")
  once('สร้าง QR PromptPay','สร้าง QR รับเงิน')
  once('{newQr?<img',"{qrSale.promptpay_id?.startsWith('S')&&<p>QR ร้านค้า • ให้ลูกค้ากรอกยอดตามบิล</p>}{newQr?<img")
  once('{qrKey&&(qrImage?',"{qrKey.startsWith('S')&&<p>QR ร้านค้า • กรอกยอด {activeOrder.total_amount} บาท</p>}{qrKey&&(qrImage?")
  once("setQrSale({...qrSale,payment_status:'paid'});","if(features?.sound_enabled)playOrderTone();setQrSale({...qrSale,payment_status:'paid'});")
  return "import PaymentRoutes,{useBillQr} from './PaymentRoutes.jsx';\nimport {paymentPayload} from './merchantQr.js';\n"+source
}
