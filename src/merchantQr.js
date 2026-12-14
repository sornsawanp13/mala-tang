// Work with the bank's original QR content, not the containing screenshot.
// No photo, filename or metadata leaves the browser.
const invalid = () => { throw new Error('ใช้ Thai QR ร้านค้าคงที่ที่ไม่ระบุยอด และเห็นโค้ดครบทั้งสี่มุม') }

export function crc16(text) {
  let crc=0xffff
  for(const byte of new TextEncoder().encode(text)){
    crc ^= byte<<8
    for(let i=0;i<8;i++) crc=((crc<<1)^((crc&0x8000)?0x1021:0))&0xffff
  }
  return crc.toString(16).toUpperCase().padStart(4,'0')
}

function fields(text){
  const values={}
  for(let i=0;i<text.length;){
    if(!/^\d{4}$/.test(text.slice(i,i+4))) invalid()
    const tag=text.slice(i,i+2),size=Number(text.slice(i+2,i+4))
    if(!size || i+4+size>text.length || Object.hasOwn(values,tag)) invalid()
    values[tag]=text.slice(i+4,i+4+size)
    i+=4+size
  }
  return values
}

export function validateStatic(text){
  if(typeof text!=='string'||new TextEncoder().encode(text).length>768||!text.startsWith('000201')||
     /[\x00-\x1F\x7F]/.test(text)||!text.endsWith('6304'+crc16(text.slice(0,-4)))) invalid()
  const f=fields(text)
  if((f['01']??'11')!=='11'||f['54']||f['53']!=='764'||f['58']!=='TH'||!!f['29']===!!f['30']) invalid()
  const a=fields(f['29']||f['30'])
  if(f['29']){
    if(a['00']!=='A000000677010111'||!(/^0066\d{9}$/.test(a['01'])||/^\d{13}$/.test(a['02'])||
       /^\d{15}$/.test(a['03'])||/^\d{1,20}$/.test(a['04']))) invalid()
  }else if(a['00']!=='A000000677010112'||!/^\d{15}$/.test(a['01'])||!a['02']||a['02'].length>20) invalid()
  return text
}

export function paymentPayload(receiver,amount,makeDynamic){
  if(!Number.isFinite(Number(amount))||Number(amount)<=0) invalid()
  if(!receiver?.startsWith('S')) return makeDynamic(receiver,amount)
  if(!/^S(?:[0-9a-f]{2}){1,768}$/.test(receiver)) invalid()
  const bytes=Uint8Array.from(receiver.slice(1).match(/../g),n=>parseInt(n,16))
  return validateStatic(new TextDecoder('utf8',{fatal:true}).decode(bytes))
}

export async function decodeUpload(file){
  if(!['image/png','image/jpeg','image/webp'].includes(file.type)||!file.size||file.size>5242880)
    throw Error('เลือกรูป PNG, JPG หรือ WebP ไม่เกิน 5 MB')
  const {default:decode}=await import('jsqr')
  const img=new Image()
  const url=URL.createObjectURL(file)
  try{
    img.src=url
    await img.decode()
    if(img.naturalWidth*img.naturalHeight>25000000) throw Error('รูปใหญ่เกินไป กรุณาครอบเฉพาะ QR')
    const canvas=document.createElement('canvas')
    const scale=Math.min(1,1800/Math.max(img.naturalWidth,img.naturalHeight))
    const w=canvas.width=Math.max(1,Math.round(img.naturalWidth*scale))
    const h=canvas.height=Math.max(1,Math.round(img.naturalHeight*scale))
    const ctx=canvas.getContext('2d')
    ctx.fillStyle='#fff';ctx.fillRect(0,0,w,h)
    ctx.drawImage(img,0,0,w,h)
    const code=decode(ctx.getImageData(0,0,w,h).data,w,h)
    if(!code) invalid()
    return validateStatic(code.data)
  }finally{URL.revokeObjectURL(url)}
}

export function route(p){
  for(const mode of [p.primary,p.fallback]){
    if(!['dynamic','static'].includes(mode)||!p[mode+'Enabled'])continue
    const a=p.accounts[p[mode+'Index']]
    if(mode==='dynamic' ? /^(0\d{9}|\d{13})$/.test(a.target) : Boolean(a.code)) return {mode,account:a}
  }
  return null
}
