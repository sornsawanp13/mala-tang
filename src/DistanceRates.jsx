import React,{useEffect,useState} from 'react';

const blank=()=>({km:'',fee:''});
const grid={display:'grid',gap:12,minWidth:0};
const field={width:'100%',minWidth:0,boxSizing:'border-box',padding:10,border:'1px solid #dbcac3',borderRadius:8};
const coordinate=(v,max)=>v!==''&&Number.isFinite(+v)&&Math.abs(+v)<=max;

export default function DistanceRates({db,features,Picker,children}){
 const [form,set]=useState(null),[msg,say]=useState(''),[busy,lock]=useState(false);
 function show(row){
   set({...row,latitude:row.latitude??'',longitude:row.longitude??'',bands:row.bands.length?row.bands:[blank()]});
 }
 async function load(){
   say('');
   const {data,error}=await db.from('delivery_distance_rates').select('*').eq('id',1).single();
   if(error||!data){say('โหลดค่าจัดส่งไม่ได้ กรุณาตรวจสิทธิ์เจ้าของร้าน');return}
   show(data);
 }
 useEffect(()=>{load()},[db]);
 if(!form)return <>{msg?<p role="alert">{msg} <button onClick={load}>ลองใหม่</button></p>:<p>กำลังโหลดระยะทาง…</p>}{children}</>;
 const change=values=>{set(old=>({...old,...values}));say('')};
 const pin=(a,b)=>change({latitude:+a.toFixed(7),longitude:+b.toFixed(7)});
 function locate(){
   if(!navigator.geolocation)return say('อุปกรณ์ไม่รองรับ GPS กรุณาเลือกบนแผนที่');
   lock(true);
   navigator.geolocation.getCurrentPosition(p=>{pin(p.coords.latitude,p.coords.longitude);lock(false)},()=>{say('อ่าน GPS ไม่ได้ กรุณาเลือกบนแผนที่');lock(false)},{enableHighAccuracy:true,timeout:12000});
 }
 const {latitude,longitude,bands,enabled}=form;
 const validPin=coordinate(latitude,90)&&coordinate(longitude,180);
 const update=(i,v)=>change({bands:bands.map((b,k)=>i===k?{...b,...v}:b)});
 async function save(e){
   e.preventDefault();if(busy)return;
   const rows=bands.filter(b=>b.km!==''||b.fee!=='');
   if((enabled||latitude!==''||longitude!=='')&&!validPin)return say('กรุณาระบุตำแหน่งร้านให้ครบ');
   if(enabled&&!rows.length)return say('กรุณาเพิ่มช่วงระยะทาง');
   if(rows.some((b,i)=>b.km===''||b.fee===''||!(+b.km>(i?+rows[i-1].km:0))||!(+b.fee>=0)))return say('กรอกทั้งระยะและค่าส่ง เรียงระยะจากน้อยไปมากโดยไม่ซ้ำกัน');
   lock(true);
   try{
     const {data,error}=await db.from('delivery_distance_rates').update({
       enabled,latitude:validPin?+latitude:null,longitude:validPin?+longitude:null,
       bands:rows.map(b=>({km:+b.km,fee:+b.fee}))
     }).eq('id',1).eq('revision',form.revision).select('*').maybeSingle();
     if(error)throw error;
     if(!data)throw Error('ข้อมูลเปลี่ยนจากเครื่องอื่น กรุณาโหลดค่าเดิมแล้วตรวจอีกครั้ง');
     show(data);say(enabled?'บันทึกช่วงระยะทางแล้ว':'บันทึกแล้ว ปิดการคิดตามระยะทาง');
   }catch(err){say(err.message)}finally{lock(false)}
 }
 return <>
 <section className="panel"><h2>ค่าจัดส่งตามระยะทาง</h2>
 <p>วัดเส้นตรงจากหมุดร้านถึงจุดส่ง ระยะทางตามถนนอาจไกลกว่า เมื่อเปิดโหมดนี้ ระบบใช้ช่วงระยะแทนขอบเขตเดิม และไม่รับส่งเกินระยะสุดท้าย</p>
 {!features?.delivery_enabled&&<p>ขณะนี้ปิดรับจัดส่ง</p>}
 {!features?.zone_limits&&<p>เปิด “จำกัดพื้นที่จัดส่งตามเขต” ในตั้งค่าฟีเจอร์เพื่อใช้ช่วงระยะ มิฉะนั้นระบบใช้ค่าส่งพื้นฐาน</p>}
 {!features?.charge_delivery&&<p>ปิด “คิดค่าจัดส่ง” อยู่ ลูกค้าจะไม่เสียค่าส่ง</p>}
 <form onSubmit={save}><fieldset disabled={busy} style={{...grid,border:0,padding:0,margin:0}}>
 <label><input type="checkbox" checked={enabled} onChange={e=>change({enabled:e.target.checked})}/> ใช้ระยะทางจากร้าน</label>
 <strong>ตำแหน่งร้าน</strong>
 <button type="button" onClick={locate}>ใช้ตำแหน่งปัจจุบันเมื่ออยู่ที่ร้าน</button>
 <div style={{...grid,gridTemplateColumns:'1fr 1fr'}}>
 {['latitude','longitude'].map((k,i)=><label key={k} style={grid}>{i?'ลองจิจูด':'ละติจูด'}<input style={field} type="number" step="any" min={i?-180:-90} max={i?180:90} value={form[k]} onChange={e=>change({[k]:e.target.value})}/></label>)}</div>
 <Picker shop latitude={validPin?+latitude:null} longitude={validPin?+longitude:null} onChoose={pin}/>
 <strong>ช่วงระยะและค่าส่ง</strong><small>ใส่ 0 บาทเพื่อส่งฟรี ระยะที่ตรงขอบช่วงใช้ราคาของช่วงนั้น</small>
 {bands.map((b,i)=><div key={i} style={{...grid,borderTop:'1px solid #eadbd6',paddingTop:10}}>
 <div style={{display:'flex',justifyContent:'space-between',alignItems:'center'}}><strong>{i?'เกิน '+(bands[i-1].km||'…')+' กม.':'เริ่มจากร้าน'}</strong>
 <button type="button" onClick={()=>change({bands:bands.length===1?[blank()]:bands.filter((_,k)=>k!==i)})}>ลบช่วง</button></div>
 <div style={{...grid,gridTemplateColumns:'1fr 1fr'}}>
 <label style={grid}>ถึง (กม.)<input type="number" style={field} min="0.001" max="20016" step="0.001" value={b.km} onChange={e=>update(i,{km:e.target.value})}/></label>
 <label style={grid}>ค่าส่ง (บาท)<input type="number" style={field} min="0" max="100000" step="0.01" value={b.fee} onChange={e=>update(i,{fee:e.target.value})}/></label></div></div>)}
 <button type="button" onClick={()=>change({bands:[...bands,blank()]})}>+ เพิ่มช่วงระยะทาง</button>
 <button className="primary" type="submit">บันทึกระยะทางและค่าส่ง</button>
 <button type="button" onClick={load}>โหลดค่าเดิม</button>
 </fieldset><p role="status">{msg}</p></form></section>
 <details><summary>จัดการขอบเขต GPS แบบเดิม</summary>{children}</details></>;
}
