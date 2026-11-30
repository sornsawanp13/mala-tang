import React,{useState,useEffect} from 'react';

const labels={dine_in:'รับประทานที่ร้าน',takeaway:'สั่งกลับบ้าน',pos:'POS หน้าร้าน'};
const fields={name:'ชื่อ',phone:'เบอร์โทรศัพท์'};
const choices={hidden:'ไม่แสดง',optional:'แสดงแต่ไม่บังคับ',required:'แสดงและบังคับกรอก'};
const delivery={name_mode:'required',phone_mode:'required'};

export function useContactRules(db,channel){
  const [rows,setRows]=useState([]);
  useEffect(()=>{
    if(!db)return;
    let alive=true,seq=0;
    async function refresh(){
      const id=++seq;
      const {data,error}=await db.from('checkout_contact_rules').select('channel,name_mode,phone_mode');
      if(alive && id===seq && !error)setRows(data);
    }
    refresh();
    const timer=setInterval(refresh,10000);
    window.addEventListener('focus',refresh);
    window.addEventListener('contact-settings-saved',refresh);
    return ()=>{alive=false;clearInterval(timer);window.removeEventListener('focus',refresh);window.removeEventListener('contact-settings-saved',refresh);};
  },[db]);
  return channel==='delivery'?delivery:rows.find(row=>row.channel===channel);
}
export function contactValue(rule,details,key){
  return rule && rule[key+'_mode']!=='hidden'?details[key].trim():'';
}
export function contactError(rule,details){
  if(!rule)return 'กำลังโหลดการตั้งค่าข้อมูลผู้สั่ง';
  for(const key of Object.keys(fields)){
    if(rule[key+'_mode']==='required' && !contactValue(rule,details,key))return 'กรุณากรอก'+fields[key];
  }
  const phone=contactValue(rule,details,'phone');
  if(phone && (!/^\+?[0-9 ().-]{8,30}$/.test(phone)||!/^\d{8,15}$/.test(phone.replace(/\D/g,''))))return 'กรุณาตรวจสอบเบอร์โทรศัพท์';
  return '';
}
export function ContactFields({rule,details,setDetails}){
  if(!rule)return <p role="status">กำลังโหลดการตั้งค่าข้อมูลผู้สั่ง</p>;
  return Object.entries(fields).map(([key,label])=>{
    const mode=rule[key+'_mode'];
    if(mode==='hidden')return null;
    return <label key={key}>{label}{mode==='required'?' (จำเป็น)':''}<input required={mode==='required'} type={key==='phone'?'tel':'text'} maxLength={key==='phone'?30:100} value={details[key]} onChange={e=>setDetails(old=>({...old,[key]:e.target.value}))}/></label>;
  });
}
export function ContactSettings({db}){
  const [rows,setRows]=useState([]),[message,setMessage]=useState(''),[saving,setSaving]=useState(false);
  useEffect(()=>{db.from('checkout_contact_rules').select('*').order('channel').then(({data,error})=>error?setMessage(error.message):setRows(data));},[db]);
  async function save(row){
    setSaving(true);
    try{
      const {error}=await db.from('checkout_contact_rules').update({name_mode:row.name_mode,phone_mode:row.phone_mode}).eq('channel',row.channel).select('channel').single();
      if(error)throw error;
      window.dispatchEvent(new Event('contact-settings-saved'));setMessage('บันทึกแล้ว · '+labels[row.channel]);
    }catch(e){setMessage(e.message);}finally{setSaving(false);}
  }
  return <section className="panel"><h2>ข้อมูลลูกค้า</h2>{rows.map(row=><fieldset key={row.channel}><legend>{labels[row.channel]}</legend>{Object.entries(fields).map(([key,label])=><label key={key}>{label}<select disabled={saving} value={row[key+'_mode']} onChange={e=>setRows(old=>old.map(r=>r.channel===row.channel?{...r,[key+'_mode']:e.target.value}:r))}>{Object.entries(choices).map(([v,l])=><option key={v} value={v}>{l}</option>)}</select></label>)}<button disabled={saving} onClick={()=>save(row)}>บันทึก {labels[row.channel]}</button></fieldset>)}<p>จัดส่งต้องมีชื่อ เบอร์โทรศัพท์ ที่อยู่หรือชื่อสถานที่ และพิกัด GPS</p><p role="status">{message}</p></section>;
}
