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
  once(",[qrImage,setQrImage]=useState('')","")
  once("useEffect(()=>{let alive=true;setQrImage('')","const [qrImage,setQrImage]=useBillQr(qrKey);useEffect(()=>{let alive=true;setQrImage('')")
  once('function promptpayPayload(phone, amount) {',`function promptpayPayload(receiver,amount) {
    return paymentPayload(receiver,amount,legacyDynamic)
  }
  function legacyDynamic(phone, amount) {`)
  once("if(qrSale?.payment_status==='pending')QRCode.toDataURL(promptpayPayload(qrSale.promptpay_id,Number(qrSale.total_amount)),{width:400,margin:4})",
    "if(qrSale?.payment_status==='pending')Promise.resolve().then(()=>QRCode.toDataURL(promptpayPayload(qrSale.promptpay_id,Number(qrSale.total_amount)),{width:400,margin:4}))")
  once("qr:features?.display_qr?newQr:","staticQr:qrSale.promptpay_id?.startsWith('S'),qr:features?.display_qr?newQr:")
  once("qr:features?.display_qr&&qrKey?qrImage:","staticQr:qrKey.startsWith('S'),qr:features?.display_qr&&qrKey?qrImage:")
  once('<p>สแกนชำระเงิน</p>',"<p>{bill.staticQr?'กรอกยอดตามจอและตรวจผู้รับก่อนโอน':'สแกนชำระเงิน'}</p>")
  once('สแกนผ่านแอปธนาคารเพื่อชำระเงิน',"{payment.promptpay_id?.startsWith('S')?'QR ร้านค้า • กรอกยอดตามบิลและตรวจชื่อผู้รับก่อนโอน':'ตรวจยอดและชื่อผู้รับในแอปธนาคารก่อนโอน'}")
  once('สร้าง QR PromptPay','สร้าง QR รับเงิน')
  once('{newQr?<img',"{qrSale.promptpay_id?.startsWith('S')&&<p>QR ร้านค้า • ให้ลูกค้ากรอกยอดตามบิล</p>}{newQr?<img")
  once('{qrKey&&(qrImage?',"{qrKey.startsWith('S')&&<p>QR ร้านค้า • กรอกยอด {activeOrder.total_amount} บาท</p>}{qrKey&&(qrImage?")
  once("setQrSale({...qrSale,payment_status:'paid'});","if(features?.sound_enabled)playOrderTone();setQrSale({...qrSale,payment_status:'paid'});")
  return "import PaymentRoutes,{useBillQr} from './PaymentRoutes.jsx';\nimport {paymentPayload} from './merchantQr.js';\n"+source
}
