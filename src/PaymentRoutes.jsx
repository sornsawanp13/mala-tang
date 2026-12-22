import React,{useEffect,useState} from 'react'
import QRCode from 'qrcode'
import {decodeUpload,route} from './merchantQr.js'

// During a bill change React renders before the image effect runs.
// Never publish the previous QR together with a new bill or a paid status.
export function useBillQr(key) {
  const [frame, setFrame] = useState(null)
  const image = key && frame?.key === key ? frame.url : ''
  return [image, url => setFrame(url ? {key, url} : null)]
}

const modeName={static:'QR ร้านค้าคงที่',dynamic:'QR ระบุยอดอัตโนมัติ',none:'ไม่ใช้รูปแบบสำรอง'}
const blank=i=>({label:'บัญชี '+(i+1),bank:'',target:'',code:''})
const fromRow=row=>row.qr_profiles??{
  primary:'dynamic',fallback:'static',staticEnabled:false,dynamicEnabled:!!row.promptpay_target,
  apiEnabled:false,staticIndex:0,dynamicIndex:0,
  accounts:[{...blank(0),bank:row.bank_name||'',target:row.promptpay_target||''}]
}
function Preview({code}){
  const [image,setImage]=useState('')
  useEffect(()=>{
    let live=true
    setImage('')
    if(code)QRCode.toDataURL(code,{width:520,margin:4,errorCorrectionLevel:'M'})
      .then(image=>{if(live)setImage(image)}).catch(()=>{if(live)setImage('error')})
    return ()=>{live=false}
  },[code])
  return image==='error'?<p>อ่านรหัสไม่ได้ กรุณาเลือกรูปใหม่</p>:image?
    <img width="220" style={{maxWidth:'100%'}} src={image} alt="ตัวอย่าง QR ร้านค้าคงที่"/>:null
}

export default function PaymentRoutes({db}){
  const [row,setRow]=useState(null),[profiles,setProfiles]=useState(null)
  const [index,select]=useState(0),[busy,setBusy]=useState(false),[message,say]=useState('')
  const [uploadError,setUploadError]=useState('')
  function loaded(data){
    setUploadError('')
    setRow(data);setProfiles(fromRow(data))
  }
  async function load(){
    setBusy(true)
    try{
      const {data,error}=await db.from('payment_configuration').select('*').eq('id',1).single()
      if(error||!data||data.qr_revision==null)throw Error('โหลดค่ารับเงินไม่ได้ กรุณาตรวจสิทธิ์และรุ่นฐานข้อมูล')
      loaded(data);select(0);say('')
    }catch(e){say(e.message)}finally{setBusy(false)}
  }
  useEffect(()=>{load()},[])
  if(!profiles)return <section className="panel"><p role="status">{message||'กำลังโหลดการรับเงิน'}</p><button disabled={busy} onClick={load}>โหลดใหม่</button></section>
  const a=profiles.accounts[index], selected=route(profiles)
  function update(patch){say('');setProfiles(p=>({...p,...patch}))}
  function change(patch){update({accounts:profiles.accounts.map((x,i)=>i===index?{...x,...patch}:x)})}
  function toggle(key,value){say('');setRow(r=>({...r,[key]:value}))}
  async function upload(e){
    const file=e.target.files?.[0]
    e.target.value=''
    if(!file)return
    say('กำลังอ่านรูป QR…')
    setBusy(true)
    try{
      const code=await decodeUpload(file)
      setUploadError('')
      change({code})
      say('อ่าน QR ได้แล้ว ตรวจชื่อผู้รับในแอปธนาคารโดยไม่โอน ก่อนบันทึก')
    }catch(err){
      setUploadError('ยังไม่เปลี่ยน QR เดิม • '+err.message)
      say('')
    }
    finally{setBusy(false)}
  }
  async function save(e){
    e.preventDefault()
    if(busy||uploadError)return
    if(row.qr_enabled&&!selected){say('กรุณาเปิดรูปแบบและตั้งบัญชีที่พร้อมรับเงิน หรือปิดรับ QR ก่อน');return}
    if(profiles.accounts.some(x=>!x.label.trim()||(x.target&&!/^(0\d{9}|\d{13})$/.test(x.target)))){
      say('กรุณาตรวจชื่อบัญชีและหมายเลขพร้อมเพย์ทุกบัญชี');return
    }
    const {slip_mode,qr_enabled,cash_enabled,sound_enabled,qr_revision}=row
    if(qr_enabled){
      const recipients=[profiles.primary,profiles.fallback].map(mode=>{
        const r=route({...profiles,primary:mode,fallback:'none'})
        if(!r)return null
        const label=[modeName[mode],r.account.label,r.account.bank]
        if(mode==='dynamic')label.push('ลงท้าย '+r.account.target.slice(-4))
        return label.filter(Boolean).join(' · ')
      }).filter(Boolean)
      if(!window.confirm(['ตรวจชื่อผู้รับในแอปธนาคารครบแล้วใช่ไหม?',...recipients,'ใช้กับบิลใหม่เท่านั้น'].join('\n')))return
    }
    setBusy(true)
    try{
      const patch={qr_profiles:profiles,slip_mode,qr_enabled,cash_enabled,sound_enabled}
      const {data,error}=await db.from('payment_configuration').update(patch).eq('id',1)
        .eq('qr_revision',qr_revision).select('*').maybeSingle()
      if(error)throw Error('บันทึกไม่ได้ กรุณาตรวจบัญชี QR และช่องทางรับเงินที่เหลือ')
      if(!data)throw Error('มีการเปลี่ยนค่าหรือสิทธิ์ไม่พอ โปรดโหลดใหม่ก่อนบันทึก')
      loaded(data);say('บันทึกการตั้งค่าชำระเงินแล้ว บิลเดิมยังใช้ผู้รับเดิม')
      window.dispatchEvent(new Event('shop-features-saved'))
    }catch(e){say(e.message)}finally{setBusy(false)}
  }
  const options=profiles.accounts.map((x,i)=><option key={i} value={i}>{i+1} · {x.label} {x.bank}</option>)
  return <section className="panel"><h2>ตั้งค่าการชำระเงิน</h2>
    <form className="payment-settings" onSubmit={save}>
    <fieldset disabled={busy} style={{border:0,padding:0,minWidth:0,display:'grid',gap:12}}>
      <h3>บัญชีรับเงิน</h3>
      <label>แก้ไขบัญชี<select disabled={!!uploadError} value={index} onChange={e=>{say('');select(Number(e.target.value))}}>{options}</select></label>
      <button type="button" disabled={!!uploadError||profiles.accounts.length>=12} onClick={()=>{
        const i=profiles.accounts.length;update({accounts:[...profiles.accounts,blank(i)]});select(i)
      }}>เพิ่มบัญชีรับเงิน</button>
      <label>ชื่อเรียกบัญชี<input required maxLength={80} value={a.label} onChange={e=>change({label:e.target.value})}/></label>
      <label>ธนาคาร<input maxLength={100} value={a.bank} onChange={e=>change({bank:e.target.value})}/></label>
      <label>หมายเลขพร้อมเพย์<input inputMode="numeric" autoComplete="off" maxLength={13} pattern="0[0-9]{9}|[0-9]{13}" value={a.target} onChange={e=>change({target:e.target.value})}/></label>
      <small>QR ร้านค้าคงที่จากกรุงศรีมั่งมีหรือธนาคารอื่นเว้นหมายเลขพร้อมเพย์ได้ กรอกหมายเลขเฉพาะเมื่อใช้ QR ระบุยอดอัตโนมัติ</small>
      <label>อัปโหลดหรือเปลี่ยนรูป QR ร้านค้า<input type="file" accept="image/png,image/jpeg,image/webp" onChange={upload}/></label>
      <small>ครอบรูปให้มี Thai QR เดียว ไม่ระบุยอด อ่านรหัสบนเครื่องแล้วสร้างภาพใหม่โดยไม่เก็บรูปต้นฉบับ</small>
      {uploadError&&<div role="alert">
        <p>{uploadError}</p>
        <p>เลือกรูปใหม่หรือกลับไปใช้ค่าที่บันทึกไว้ก่อนบันทึกการเปลี่ยนแปลง</p>
        <button type="button" onClick={()=>{
          change({code:fromRow(row).accounts[index]?.code||''})
          setUploadError('')
        }}>ยกเลิกการเปลี่ยนรูป QR</button>
      </div>}
      {!busy&&<Preview key={a.code} code={a.code}/>}
      <h3>ช่องทางที่เปิดรับ</h3>
      {Object.entries({cash_enabled:'รับเงินสด',qr_enabled:'รับเงินผ่าน QR',sound_enabled:'เสียงแจ้งเตือน'}).map(([key,label])=>
        <label key={key}><input type="checkbox" checked={row[key]} onChange={e=>toggle(key,e.target.checked)}/>{label}</label>)}
      {['static','dynamic'].map(mode=><div key={mode}>
        <label><input type="checkbox" checked={profiles[mode+'Enabled']} onChange={e=>update({[mode+'Enabled']:e.target.checked})}/>{modeName[mode]}</label>
        <label>บัญชีสำหรับ{modeName[mode]}<select value={profiles[mode+'Index']} onChange={e=>update({[mode+'Index']:Number(e.target.value)})}>{options}</select></label>
        {profiles[mode+'Enabled']&&!route({...profiles,primary:mode,fallback:'none'})&&<p>ยังไม่มีข้อมูลสำหรับรูปแบบนี้</p>}
      </div>)}
      <label><input type="checkbox" checked={false} disabled readOnly/>Payment API · ยังไม่มีการอนุมัติเชื่อมธนาคาร</label>
      <label>รูปแบบหลัก<select value={profiles.primary} onChange={e=>{
        const primary=e.target.value
        update({primary,fallback:profiles.fallback===primary?profiles.primary:profiles.fallback})
      }}>{['static','dynamic'].map(m=><option key={m} value={m}>{modeName[m]}</option>)}</select></label>
      <label>รูปแบบสำรอง<select value={profiles.fallback} onChange={e=>update({fallback:e.target.value})}>
        {Object.keys(modeName).filter(m=>m!==profiles.primary).map(m=><option key={m} value={m}>{modeName[m]}</option>)}
      </select></label>
      <p>บิลใหม่หลังบันทึก • {!row.qr_enabled?'ปิดรับ QR':selected?(selected.mode===profiles.primary?'':'ใช้รูปแบบสำรอง • ')+modeName[selected.mode]+' · '+selected.account.label+' '+selected.account.bank:'ยังไม่พร้อม'}</p>
      <small>ใช้รูปแบบสำรองเมื่อรูปแบบหลักปิดหรือขาดข้อมูล เลือกครั้งเดียวตอนสร้างบิล ตรวจเงินเข้าจริงก่อนกดยืนยันทุกครั้ง</small>
      <label>การแนบสลิป<select value={row.slip_mode} onChange={e=>toggle('slip_mode',e.target.value)}>
        <option value="required">บังคับแนบสลิป</option><option value="optional">แนบหรือไม่ก็ได้</option><option value="none">ไม่ต้องแนบ</option>
      </select></label>
      <button className="primary" type="submit" disabled={!!uploadError}>
        {busy?'กำลังดำเนินการ…':'บันทึกการตั้งค่าชำระเงิน'}
      </button>
      <button type="button" onClick={load}>โหลดค่าที่บันทึกไว้ใหม่</button>
    </fieldset></form>
    <p role="status">{message}</p>
  </section>
}
