import React,{useEffect,useState} from 'react';
import {featureImpact,paymentReadiness} from './featureImpact.mjs';
import catalog from './featureCatalog.json';

const groups=[...new Set(catalog.map(item=>item.group))];
const labels=Object.fromEntries(catalog.map(item=>[item.key,item.label]));
const bulkSafe=new Set(['show_images','inventory_menu','finance_menu','recipes_menu','print_receipt','print_kitchen',...catalog.filter(x=>x.key.startsWith('report_')).map(x=>x.key)]);
const valueLabel=value=>typeof value==='boolean'?(value?'เปิด':'ปิด'):({none:'ไม่ใช้สลิป',optional:'ไม่บังคับ',required:'บังคับ'}[value]??String(value));

export function useShopFeatures(db){
  const [features,setFeatures]=useState(null);
  useEffect(()=>{
    if(!db)return;
    let active=true,sequence=0;
    async function load(){
      const request=++sequence;
      const {data,error}=await db.rpc('read_shop_features');
      if(active&&request===sequence&&!error&&data)setFeatures(data);
    }
    load();
    const timer=setInterval(load,10000);
    window.addEventListener('focus',load);
    window.addEventListener('shop-features-saved',load);
    return ()=>{active=false;clearInterval(timer);window.removeEventListener('focus',load);window.removeEventListener('shop-features-saved',load);};
  },[db]);
  return features;
}

export default function ShopFeatures({db,openPromotions}){
  const [original,setOriginal]=useState(null),[draft,setDraft]=useState(null),[review,setReview]=useState(false);
  const [busy,setBusy]=useState(false),[notice,setNotice]=useState(''),[history,setHistory]=useState([]);
  const [channels,setChannels]=useState(null);
  const payment=paymentReadiness(original,draft,channels);
  async function load(){
    setBusy(true);setNotice('');
    try{
      const [flags,effective,logs]=await Promise.all([db.rpc('read_shop_features'),db.rpc('read_payment_channels'),db.from('staff_activity_logs').select('id,actor_username,actor_user_id,old_data,new_data,created_at').eq('action','feature_change').order('created_at',{ascending:false}).limit(50)]);
      if(flags.error||logs.error)throw flags.error||logs.error;
      setChannels(effective.error?null:effective.data);
      setOriginal(flags.data);setDraft(flags.data);setHistory(logs.data||[]);setReview(false);
    }catch(e){setNotice(e.message);}finally{setBusy(false);}
  }
  useEffect(()=>{load();},[db]);
  const changed=catalog.filter(x=>original&&draft[x.key]!==original[x.key]);
  function change(key,value){setDraft(previous=>({...previous,[key]:value}));setReview(false);setNotice('');}
  async function save(){
    if(!review||busy)return;
    setBusy(true);
    try{
      const patch=Object.fromEntries(changed.map(({key})=>[key,draft[key]]));
      const {error}=await db.rpc('save_shop_features',{p_old:original,p_new:patch});
      if(error)throw error;
      window.dispatchEvent(new Event('shop-features-saved'));await load();setNotice('บันทึกแล้ว');
    }catch(e){setNotice(e.message);setReview(false);}finally{setBusy(false);}
  }
  return <section className="panel"><h2>เปิด–ปิดระบบและฟีเจอร์</h2><p role="status">{notice}</p>
    <button type="button" disabled={busy} onClick={load}>โหลดค่าจากร้าน</button>
    {payment.message&&<p role="alert">{payment.message}</p>}
    {draft&&<><button type="button" disabled={busy} onClick={()=>{setDraft({...draft,...Object.fromEntries([...bulkSafe].map(k=>[k,true]))});setReview(false);}}>เปิดทั้งหมดที่ปลอดภัย</button>
    <fieldset disabled={busy||review} style={{border:0,padding:0}}>{groups.map(group=><section key={group}><h3>{group}</h3>
      {catalog.filter(item=>item.group===group).map(({key,label})=><label key={key} style={{display:'flex',gap:12,alignItems:'center',minHeight:44}}>
        {key==='slip_mode'?<>{label}<select value={draft[key]} onChange={e=>change(key,e.target.value)}>{['required','optional','none'].map(v=><option value={v} key={v}>{valueLabel(v)}</option>)}</select></>:<><input type="checkbox" role="switch" checked={draft[key]===true} onChange={e=>change(key,e.target.checked)}/>{label}</>}
      </label>)}</section>)}</fieldset>
    {!review?<button disabled={!changed.length||busy} onClick={()=>setReview(true)}>ตรวจสอบผลกระทบ</button>:<section><h3>ตรวจสอบก่อนบันทึก</h3><ul>{changed.map(({key,label})=><li key={key}>{label} · {valueLabel(original[key])} → {valueLabel(draft[key])}</li>)}</ul>
      {featureImpact(original,draft,labels).map(message=><p key={message}>{message}</p>)}
      {!draft.finance_menu&&<p>เมนูรายงานจะถูกซ่อน ระบบยังบันทึกยอดขายและต้นทุนตามปกติ</p>}
      {payment.blocked&&<p>{payment.message}</p>}}
      <button disabled={busy} onClick={()=>setReview(false)}>กลับไปแก้ไข</button><button disabled={busy||payment.blocked} onClick={save}>ยืนยันบันทึก</button></section>}
    <p><button onClick={openPromotions}>จัดการโปรโมชั่นแต่ละรายการ</button></p></>}
    <details><summary>ประวัติการเปลี่ยนแปลงล่าสุด</summary>{history.map(entry=><article key={entry.id}><b>{entry.actor_username||entry.actor_user_id||'ระบบ'}</b> · {new Date(entry.created_at).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'})}<ul>{Object.entries(entry.new_data).map(([key,v])=><li key={key}>{labels[key]||key} · {valueLabel(entry.old_data[key])} → {valueLabel(v)}</li>)}</ul></article>)}</details>
  </section>;
}
