import React, {useEffect, useRef, useState} from 'react';

export default function DeliveryZonesPanel({db}){
 const empty={name:'',delivery_fee:'',boundary:'',is_active:false};
 const [zones,setZones]=useState([]),[form,setForm]=useState(empty),[message,setMessage]=useState(''),[busy,setBusy]=useState(false);
 const [editing,setEditing]=useState(null);
 const nameRef=useRef(null);
 function edit(zone){
   setMessage('');setEditing(zone);
   setForm(zone?{name:zone.name,delivery_fee:String(zone.delivery_fee),boundary:JSON.stringify(zone.boundary),is_active:zone.is_active}:empty);
   if(zone)nameRef.current?.focus();
 }
 async function load(){const {data,error}=await db.from('delivery_service_zones').select('*').order('created_at');if(error)throw error;setZones(data||[]);}
 useEffect(()=>{load().catch(e=>setMessage(e.message));},[]);
 async function save(event){
   event.preventDefault();if(busy)return;setBusy(true);setMessage('');
   try{
     let boundary;
     try{boundary=JSON.parse(form.boundary);}catch{throw Error('กรุณาตรวจวงเล็บและตัวเลขของพิกัดขอบเขต');}
     if(!Array.isArray(boundary)||boundary.length<3||boundary.length>500||boundary.some(p=>!Array.isArray(p)||p.length!==2||!p.every(Number.isFinite)||Math.abs(p[0])>90||Math.abs(p[1])>180))throw Error('เขตพื้นที่ต้องเป็นพิกัด [ละติจูด, ลองจิจูด] อย่างน้อย 3 จุด');
     if(!form.name.trim()||form.delivery_fee===''||Number(form.delivery_fee)<0)throw Error('กรอกชื่อพื้นที่และค่าจัดส่ง');
     const values={name:form.name.trim(),boundary,delivery_fee:Number(form.delivery_fee),is_active:form.is_active};
     if(editing)await patchZone(editing,values);
     else{
       const {error}=await db.from('delivery_service_zones').insert(values);
       if(error)throw error;
     }
     edit(null);await load();setMessage('บันทึกพื้นที่จัดส่งแล้ว');
   }catch(e){setMessage(e.message||'บันทึกไม่สำเร็จ');}finally{setBusy(false);}
 }
 async function patchZone(zone,values){
   const {data,error}=await db.from('delivery_service_zones')
     .update({...values,updated_at:new Date().toISOString()})
     .eq('id',zone.id).eq('updated_at',zone.updated_at).eq('is_active',zone.is_active)
     .select('id').maybeSingle();
   if(error)throw error;
   if(!data){
     await load();
     throw Error('พื้นที่นี้เปลี่ยนแล้ว กรุณายกเลิกการแก้ไขแล้วเลือกพื้นที่อีกครั้ง');
   }
 }
 async function toggleZone(zone){
   if(busy||editing)return;
   setBusy(true);setMessage('');
   try{await patchZone(zone,{is_active:!zone.is_active});await load();}
   catch(e){setMessage(e.message);}finally{setBusy(false);}
 }
 async function remove(id){if(!window.confirm('ลบพื้นที่จัดส่งนี้หรือไม่?'))return;const {error}=await db.from('delivery_service_zones').delete().eq('id',id);if(error)setMessage(error.message);else await load();}
 const field={display:'grid',gap:6};
 const input={width:'100%',boxSizing:'border-box',padding:10,border:'1px solid #dbcac3',borderRadius:8};
 return <section className="panel"><h2>พื้นที่และค่าจัดส่ง</h2><p>กำหนดรูปหลายเหลี่ยม GPS ด้วย JSON อาร์เรย์ของจุด [ละติจูด, ลองจิจูด] เมื่อเปิดจำกัดเขต ต้องมีพื้นที่ที่เปิดใช้งานและพิกัดอยู่ในเขตจึงรับจัดส่งได้</p>
  <form onSubmit={save} style={{display:'grid',gap:12,maxWidth:760}}>
   {editing&&<h3>แก้ไขพื้นที่ {editing.name}</h3>}
   <label style={field}>ชื่อพื้นที่<input ref={nameRef} style={input} required value={form.name} onChange={e=>setForm(f=>({...f,name:e.target.value}))}/></label>
   <label style={field}>ค่าจัดส่ง<input style={input} type="number" min="0" step="0.01" required value={form.delivery_fee} onChange={e=>setForm(f=>({...f,delivery_fee:e.target.value}))}/></label>
   <label style={field}>พิกัดขอบเขต (JSON)<textarea style={input} rows="5" required placeholder='[[13.75,100.49],[13.76,100.50],[13.74,100.52]]' value={form.boundary} onChange={e=>setForm(f=>({...f,boundary:e.target.value}))}/></label>
   <label><input type="checkbox" checked={form.is_active} onChange={e=>setForm(f=>({...f,is_active:e.target.checked}))}/> เปิดใช้งานพื้นที่นี้</label>
   <button className="primary" disabled={busy}>{busy?'กำลังบันทึก…':editing?'บันทึกการแก้ไขพื้นที่':'เพิ่มพื้นที่จัดส่ง'}</button>
   {editing&&<button type="button" disabled={busy} onClick={()=>edit(null)}>ยกเลิกการแก้ไข</button>}
  </form><p role="status">{message}</p>
  {zones.map(zone=><article key={zone.id} className="panel"><h3>{zone.name}</h3><p>{Number(zone.delivery_fee).toFixed(2)} บาท · {zone.is_active?'เปิด':'ปิด'}</p>
    <button type="button" disabled={busy||!!editing} onClick={()=>edit(zone)}>แก้ไขพื้นที่</button>
    <button type="button" disabled={busy||!!editing} onClick={()=>toggleZone(zone)}>{zone.is_active?'ปิดพื้นที่':'เปิดพื้นที่'}</button><button type="button" disabled={busy||!!editing} onClick={()=>remove(zone.id)}>ลบพื้นที่</button><details><summary>ขอบเขต GPS</summary><pre style={{whiteSpace:'pre-wrap',overflowWrap:'anywhere'}}>{JSON.stringify(zone.boundary)}</pre></details></article>)}
 </section>;
}
