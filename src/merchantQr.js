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

// Animated pictures can show a different recipient in the next frame.
// Inspect container chunks rather than searching compressed pixel bytes.
function singleFrame(bytes,type){
  const view=new DataView(bytes)
  const png=type==='image/png', webp=type==='image/webp'
  if(type==='image/jpeg')return view.getUint16(0)===0xffd8
  if(png && (view.getUint32(0)!==0x89504e47||view.getUint32(4)!==0x0d0a1a0a))return false
  if(webp && (view.getUint32(0)!==0x52494646||view.getUint32(8)!==0x57454250))return false
  for(let i=png?8:12;i+8<=view.byteLength;){
    const length=view.getUint32(png?i:i+4,webp)
    const tag=view.getUint32(png?i+4:i)
    if(png && tag===0x6163544c) return false // acTL
    if(webp && (tag===0x414e494d||tag===0x414e4d46))return false // ANIM, ANMF
    i+=length+(png?12:8+length%2)
  }
  return true
}

export async function decodeUpload(file){
  if(!['image/png','image/jpeg','image/webp'].includes(file.type)||!file.size||file.size>5242880)
    throw Error('เลือกรูป PNG, JPG หรือ WebP ไม่เกิน 5 MB')
  if(file.size<12||!singleFrame(await file.arrayBuffer(),file.type))
    throw Error('ใช้ภาพนิ่ง PNG, JPG หรือ WebP ที่มี QR เดียว')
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
    const scan=()=>decode(ctx.getImageData(0,0,w,h).data,w,h)
    const code=scan()
    if(!code) invalid()
    // jsQR returns only one result. Hide that symbol locally and look for
    // another one before letting the owner save a new payment destination.
    const {topLeftCorner:tl,topRightCorner:tr,bottomRightCorner:br,bottomLeftCorner:bl}=code.location
    ctx.beginPath()
    ctx.moveTo(tl.x,tl.y)
    for(const corner of [tr,br,bl])ctx.lineTo(corner.x,corner.y)
    ctx.closePath()
    ctx.fillStyle=ctx.strokeStyle='#fff'
    ctx.lineWidth=5
    ctx.fill()
    ctx.stroke()
    if(scan()) throw Error('พบหลาย QR ในภาพ กรุณาครอบเฉพาะ QR รับเงินที่ต้องการ')
    const payload=validateStatic(code.data)
    const tags=fields(payload)
    if(tags['29']){
      const receiver=fields(tags['29'])
      if(['01','02','03','04'].filter(id=>Object.hasOwn(receiver,id)).length!==1)invalid()
    }
    return payload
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
