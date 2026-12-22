import React,{useState,useRef,useEffect} from 'react';

const defaults={headline:'หม่าล่าทั่ง',caption:'เลือกวัตถุดิบ ชั่งน้ำหนัก อร่อยตามใจ',badge:'เลือกกรัมแล้วเพิ่มใส่ตะกร้า',banner:'',full:false,spices:false,autoPrice:false,ink:'#ffffff',accent:'#f9d584',font:'Kanit',size:90,logoSize:36,logoSide:'left',align:'left',buttons:'spread',shade:45,x:50,y:50,height:0};
const fonts={Kanit:'Kanit,sans-serif',system:'system-ui,sans-serif',serif:'Georgia,"Th Sarabun New",serif'};
const color=(v,d)=>/^#[0-9a-f]{6}$/i.test(v)?v:d;
const asset=(url,preview)=>typeof url==='string'&&(/^https:\/\//i.test(url)||(preview&&url.startsWith('blob:')))?url:'';
function clean(theme={}){
 const h=theme?.hero||{}, result={...defaults};
 result.full=h.full===true;result.spices=h.spices===true;result.autoPrice=h.autoPrice===true;
 for(const k of ['caption','badge','banner'])if(typeof h[k]==='string')result[k]=h[k];
 for(const [k,min,max] of [['size',32,120],['logoSize',28,160],['shade',0,90],['x',0,100],['y',0,100],['height',0,600]]){
   if(Number.isFinite(h[k]))result[k]=Math.min(max,Math.max(min,h[k]));
 }
 for(const k of ['ink','accent'])result[k]=color(h[k],defaults[k]);
 for(const k of ['align','logoSide','buttons'])if(['left','center','right'].includes(h[k]))result[k]=h[k];
 if(Object.hasOwn(fonts,h.font))result.font=h.font;
 result.headline=typeof theme?.title==='string'&&theme.title.trim()?theme.title:defaults.headline;
 return {...result,base:color(theme?.color,'#87111a')};
}
const css=`
.shop-hero{position:relative;isolation:isolate;container-type:inline-size;overflow-wrap:anywhere;max-width:100%}
.shop-hero .hero-bg{position:absolute;inset:0;width:100%;height:100%;object-fit:cover;z-index:-2;pointer-events:none}
.shop-hero .hero-shade{position:absolute;inset:0;z-index:-1;background:#000;pointer-events:none}
.shop-hero nav{gap:12px;flex-wrap:wrap;color:inherit}
.shop-hero nav b{display:flex;gap:10px;align-items:center;min-width:0;max-width:100%}
.shop-hero nav button{color:inherit;background:#0002;border:1px solid currentColor;min-height:42px}
.shop-hero nav button:hover{background:#8885}
.shop-hero .hero-nav{display:flex;flex-wrap:wrap;gap:9px;flex:1 1 320px;align-items:center}
.shop-hero .brand-row{display:flex;align-items:center;justify-content:space-between;gap:3%;margin-top:clamp(24px,5cqw,48px)}
.shop-hero .brand-copy{min-width:0}
.shop-hero .brand-row .brand-copy h1{margin-top:0;font-size:min(var(--hero-size),13cqw)}
.shop-hero .brand-mark{width:clamp(82px,31%,220px);height:auto;flex:none;object-fit:contain}
@container(max-width:320px){.shop-hero .brand-row .brand-copy p,.shop-hero .brand-row .price{font-size:14px}.shop-hero .brand-row .price{padding:7px 10px}}
.shop-hero .hero-copy{max-width:1080px;margin:auto}
.shop-hero .hero-copy h1{color:inherit;font-size:clamp(28px,calc(var(--hero-size) * .38 + 4.5cqw),var(--hero-size));line-height:1.24;margin:48px 0 8px;white-space:pre-line}
.shop-hero .hero-copy p{color:inherit;margin:8px 0 16px;white-space:pre-line}
.shop-hero .hero-copy .price{display:inline-block;margin:0;max-width:100%;white-space:pre-line}
@container(max-width:560px){.shop-hero .hero-nav{flex-basis:100%;gap:6px}.shop-hero nav button{padding:7px 9px;font-size:14px}.shop-hero .hero-copy h1{margin-top:28px}.shop-hero nav b{letter-spacing:1px}}
.shop-hero .environment-banner{margin-bottom:16px}
.shop-hero .spice-art{pointer-events:none;position:absolute;right:max(3%,calc((100% - 1090px)/2));bottom:10px;width:42%;height:69%;z-index:-1;color:var(--spice-color)}
.shop-hero[data-art=right] .spice-art{right:auto;left:max(3%,calc((100% - 1090px)/2))}
.shop-hero[data-art=center] .spice-art{opacity:.12}
.shop-hero[data-art] .price{font-size:18px;font-weight:600;padding:8px 22px}
.shop-hero[data-art] .hero-copy p{font-size:clamp(16px,2cqw,21px);line-height:1.55;max-width:none}
@container(min-width:611px){
 .shop-hero[data-art=left] .hero-copy{padding-right:min(38%,440px)}
 .shop-hero[data-art=right] .hero-copy{padding-left:min(38%,440px)}
}
@container(max-width:610px){
 .shop-hero .spice-art{opacity:.14;width:66%;height:57%;bottom:0}
 .shop-hero[data-art] .hero-copy h1{font-size:clamp(29px,10.8cqw,var(--hero-size))}
 .shop-hero[data-art=left] .spice-art{width:43%;height:114px;bottom:3px;right:4%;opacity:.88}
 .shop-hero[data-art=left] .hero-copy .price{max-width:50%}
 .shop-hero[data-art=left]:not(:has(.hero-copy .price)) .spice-art{opacity:.12}
}
.hero-edit{min-width:0;overflow-wrap:anywhere}
.hero-edit .design-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,235px),1fr));gap:14px}
.hero-edit label{display:grid;gap:6px;min-width:0;font-weight:500}
.hero-edit :is(input,select,textarea){width:100%;min-width:0;max-width:100%;border:1px solid #d9c8c0;border-radius:10px;padding:10px;background:#fff;color:#251818;font:inherit;accent-color:#a80e1b}
.hero-edit input[type=color]{height:46px;padding:4px}
.hero-edit input[type=range]{padding:0}
.hero-edit fieldset{border:0;padding:0;margin:0;min-width:0}
.hero-edit .design-bar{display:flex;gap:9px;align-items:center;flex-wrap:wrap;margin:14px 0}
.hero-edit .design-bar button[aria-pressed=true]{background:#351b1b;color:white}
.hero-edit .design-art{padding:14px;border:1px solid #eadbd3;background:#fffaf6;border-radius:14px;min-width:0}
.hero-edit .design-art img{display:block;width:100%;height:96px;object-fit:contain;margin:10px auto;border-radius:8px;background:#eee5dc}
.hero-edit .design-preview{background:#f6ede6;border-radius:14px;overflow:hidden;margin:auto;max-width:100%}
.hero-edit .design-preview header{margin:0;pointer-events:none}
.hero-edit .design-preview header .hero-copy,.hero-edit .design-preview header nav{width:100%}

@media(max-width:560px){.panel.hero-edit{padding:14px}.hero-edit .design-footer button{padding:8px 10px;font-size:14px}}
.hero-edit .design-preview nav button{opacity:1}
.hero-edit h3{margin:24px 0 12px}
.hero-edit .design-footer{position:sticky;bottom:0;background:white;padding:10px 0;z-index:2;border-top:1px solid #ecd6ce}
`;

function SpiceArt(){
 return <svg aria-hidden="true" className="spice-art" viewBox="0 0 480 340" fill="none" stroke="currentColor" strokeWidth="1.65" strokeLinecap="round" strokeLinejoin="round">
   <circle cx="251" cy="171" r="143" opacity=".38"/><circle cx="251" cy="171" r="134" opacity=".55" strokeDasharray="1 7" strokeWidth="3"/>
   <circle cx="251" cy="171" r="119" fill="currentColor" fillOpacity=".045" strokeOpacity=".2"/>
   <g transform="rotate(-9 256 170)">
     <path d="M285 92C310 72 349 95 338 136C323 202 230 258 111 242Q99 238 111 235C193 221 227 167 257 118Q268 99 285 92Z" fill="#ac101c" strokeWidth="2.4"/>
     <path d="M278 102Q295 112 295 125L311 117L326 138Q328 116 340 115Q337 88 310 86L306 72Q313 49 347 49Q354 39 342 38Q287 43 298 88Z" fill="#431113"/>
     <path d="M267 120C242 177 200 210 164 222M264 145Q248 177 217 194M320 155Q282 222 168 237"/>
     <path d="M130 160C182 158 201 126 213 99C226 65 204 52 183 60C166 64 158 93 153 112Q149 137 125 155Q119 161 130 160Z" fill="#bb1822"/>
     <path d="M170 76L186 72L192 86L202 73L215 83Q220 63 200 57Q206 38 185 29Q181 28 179 34Q199 46 192 57Q173 60 170 76Z" fill="#431113"/>
     <path d="M176 86Q167 128 146 146M196 95Q187 128 159 145"/>
   </g>
   <g transform="translate(344 244) rotate(14)">{Array.from({length:8},(_,i)=><g key={i} transform={'rotate('+i*45+')'}><path d="M0 0Q-15 -21 0 -40Q14 -22 0 0Z" fill="#5b1315"/><ellipse cy="-17" rx="3.3" ry="8" fill="currentColor" fillOpacity=".65"/></g>)}</g>
   {[[119,95],[102,115],[131,115],[363,163],[377,151],[402,201],[237,281],[209,286],[104,204],[83,185],[249,49]].map(([x,y],i)=><g key={i}><circle cx={x} cy={y} r={i%2?4:6}/><path d={'M'+(x-2)+' '+y+'q1 -3 3 -2'}/></g>)}
   <path d="M23 173H67M405 173H457M70 185H47M402 185H429M51 162H87M396 162H438" opacity=".6"/>
 </svg>;
}

function menuBadge(prices){
 const amounts=Object.values(prices||{}).map(Number).filter(n=>Number.isFinite(n)&&n>0);
 if(!amounts.length)return '';
 const first=Math.min(...amounts);
 return (amounts.some(n=>n!==first)?'เริ่มต้น ':'')+first.toLocaleString('th-TH',{maximumFractionDigits:2})+' บาท / ขีด';
}

export function ShopHeader({prices,theme,logo,name,open,close,phone,actions,warning,children,preview=0}){
 const v=clean(theme), bg=asset(v.banner,preview), icon=asset(logo,preview);
 const badge=v.autoPrice?menuBadge(prices):v.badge;
 const decorated=v.spices&&!bg;
 const showMark=!icon&&!bg&&!decorated&&v.align==='left';
 const l=v.logoSide, justify={left:'flex-start',center:'center',right:'flex-end',spread:'space-evenly'};
 const rgb=[1,3,5].map(i=>parseInt(v.accent.slice(i,i+2),16));
 const dark=rgb[0]*.299+rgb[1]*.587+rgb[2]*.114>145;
 return <header className="shop-hero" data-art={decorated?v.align:undefined} style={{'--spice-color':v.accent,color:v.ink,fontFamily:fonts[v.font],minHeight:v.height,paddingInline:preview?Math.max(20,preview*.05):undefined,'--hero-size':v.size+'px',
   ...(theme?.color?{background:'linear-gradient(120deg,#24070b,'+v.base+',#24070b)'}:{})}}>
   <style>{css}</style>
   {decorated&&<SpiceArt/>}
   {bg&&!v.full&&<><img className="hero-bg" src={bg} alt="" style={{objectPosition:v.x+'% '+v.y+'%'}}/><div className="hero-shade" style={{opacity:v.shade/100}}/></>}
   {warning}
   <nav style={{flexDirection:l==='right'?'row-reverse':l==='center'?'column':'row'}}>
     <b style={{justifyContent:justify[l],width:l==='center'?'100%':undefined}}>{icon&&<img src={icon} width={v.logoSize} height={v.logoSize} alt="" style={{objectFit:'contain',maxWidth:'45%'}}/>}<span>{name||'MALA TANG'}</span></b>
     <div className="hero-nav" style={{justifyContent:justify[v.buttons],...(l==='center'?{width:'100%',flex:'none'}:{})}}>{actions}</div>
   </nav>
   {children}
   {bg&&v.full&&<img src={bg} alt={v.headline} style={{display:'block',width:'100%',height:'auto',margin:'22px auto 0',borderRadius:12}}/>}
   <div className={'hero-copy'+(decorated?' spice-copy':'')} style={{textAlign:v.align}}>
     <div className={showMark?'brand-row':undefined}>
     <div className={showMark?'brand-copy':undefined}>
     {!(bg&&v.full)&&<h1>{v.headline}</h1>}
     {open&&close&&<p>เวลาเปิดร้าน {open}–{close} น.</p>}
     {phone&&<p><a href={preview?undefined:'tel:'+phone} style={{color:'inherit'}}>โทรหาร้าน {phone}</a></p>}
     {!(bg&&v.full)&&v.caption&&<p>{v.caption}</p>}
     {!(bg&&v.full)&&badge&&<span className="price" style={{background:v.accent,color:dark?'#321617':'white'}}>{badge}</span>}
     </div>
     {showMark&&<img className="brand-mark" src="/soupsoup-white.webp" alt="ซุปซุป หม่าล่า" width="420" height="420"/>}
     </div>
   </div>
 </header>;
}

function Preview({width,...props}){
 const outer=useRef(null),inner=useRef(null);
 const [dims,setDims]=useState({scale:1,h:350});
 useEffect(()=>{
   const resize=()=>{const scale=Math.min(1,outer.current.clientWidth/width);setDims({scale,h:Math.ceil(inner.current.offsetHeight*scale)})};
   const observer=new ResizeObserver(resize);observer.observe(outer.current);observer.observe(inner.current);resize();
   return ()=>observer.disconnect();
 },[width]);
 return <div className="design-preview" ref={outer} style={{width,height:dims.h}}>
   <div ref={inner} style={{width,transform:'scale('+dims.scale+')',transformOrigin:'top left'}}>
     <ShopHeader {...props} preview={width} actions={['ติดตั้งแอป','ติดตามออเดอร์','หลังร้าน'].map(t=><button type="button" key={t} disabled>{t}</button>)}/>
   </div>
 </div>;
}

async function imageBlob(file,logo){
 if(!['image/jpeg','image/png','image/webp'].includes(file.type)||file.size>15*1024*1024)throw Error('ใช้รูป JPG, PNG หรือ WebP ไม่เกิน 15 MB');
 const url=URL.createObjectURL(file);
 try{
   const image=new Image();image.src=url;await image.decode();
   const max=logo?640:2200,ratio=Math.min(1,max/Math.max(image.naturalWidth,image.naturalHeight));
   const canvas=document.createElement('canvas');
   canvas.width=Math.max(1,Math.round(image.naturalWidth*ratio));canvas.height=Math.max(1,Math.round(image.naturalHeight*ratio));
   canvas.getContext('2d').drawImage(image,0,0,canvas.width,canvas.height);
   const blob=await new Promise(done=>canvas.toBlob(done,logo?'image/png':'image/webp',.9));
   if(!blob||blob.size>5000000)throw Error('รูปใหญ่เกินไป กรุณาลดขนาดแล้วลองใหม่');
   return blob;
 }finally{URL.revokeObjectURL(url)}
}

const positions={left:'ซ้าย',center:'กลาง',right:'ขวา'};
const initial=row=>({...clean(row.store_theme),logo:row.logo_url||''});
function settings(row,draft){
 const {headline,base,logo,...hero}=draft;
 return {...(row.store_theme||{}),title:headline.trim(),color:base,hero};
}
export function StoreDesigner({prices,db,saveSettings,phone,open,close}){
 const [row,setRow]=useState(null),[v,set]=useState(null),[width,show]=useState(390);
 const [busy,work]=useState(false),[msg,tell]=useState(''),[problem,warn]=useState('');
 const files=useRef({}),previewBar=useRef(null),mounted=useRef(false);
 const clear=key=>{if(files.current[key])URL.revokeObjectURL(files.current[key].url);delete files.current[key]};
 function release(){clear('banner');clear('logo')}
 useEffect(()=>{
   let live=true;mounted.current=true;
   db.from('shop_settings').select('id,shop_name,store_theme,logo_url').eq('id',1).single().then(({data,error})=>{
     if(!live)return;
     if(error||!data){warn('โหลดหน้าร้านไม่ได้ กรุณาตรวจสอบสิทธิ์เจ้าของร้านแล้วลองใหม่');return}
     setRow(data);set(initial(data));
   });
   return ()=>{live=false;mounted.current=false;release()};
 },[db]);
 const dirty=!!row&&JSON.stringify(initial(row))!==JSON.stringify(v);
 useEffect(()=>{
   if(!dirty)return;
   const check=e=>{e.preventDefault();e.returnValue=''};
   window.addEventListener('beforeunload',check);return ()=>window.removeEventListener('beforeunload',check);
 },[dirty]);
 const patch=(k,value)=>{set(old=>({...old,[k]:value}));tell('');warn('')};
 async function choose(k,file){
   if(!file||busy)return;
   work(true);warn('');tell('กำลังเตรียมรูป…');
   try{
     const blob=await imageBlob(file,k==='logo');if(!mounted.current)return;clear(k);
     files.current[k]={blob,url:URL.createObjectURL(blob)};
     patch(k,files.current[k].url);
   }catch(e){tell('');warn(e.message||'อ่านรูปไม่ได้')}finally{work(false)}
 }
 async function save(){
   if(!dirty||busy)return;
   work(true);warn('');tell('กำลังบันทึก…');
   try{
     const final={...v};
     for(const k of ['banner','logo']){
       const file=files.current[k];if(!file)continue;
       if(!file.publicUrl){
         const bucket=db.storage.from('product-images');
         const path=crypto.randomUUID()+(file.blob.type==='image/png'?'.png':'.webp');
         const {error}=await bucket.upload(path,file.blob,{contentType:file.blob.type,upsert:false});if(error)throw error;
         file.publicUrl=bucket.getPublicUrl(path).data.publicUrl;
       }
       if(!asset(file.publicUrl,false))throw Error('ไม่พบลิงก์รูปที่อัปโหลด');
       final[k]=file.publicUrl;
     }
     const saved=await saveSettings('shop_settings',row,{store_theme:settings(row,final),logo_url:final.logo||null});
     release();setRow(saved);set(initial(saved));tell('บันทึกแล้ว เปิดหน้าร้านเพื่อดูผลได้เลย');
     window.dispatchEvent(new Event('shop-settings-saved'));
   }catch(e){tell('');warn('บันทึกไม่สำเร็จ '+e.message)}finally{work(false)}
 }
 if(!v)return <p role="status">{problem||'กำลังโหลดรูปแบบหน้าร้าน…'}</p>;
 function art(k,label){
   return <div className="design-art">
     <label>{label}<input type="file" accept="image/png,image/jpeg,image/webp" onChange={e=>{choose(k,e.target.files?.[0]);e.target.value=''}}/></label>
     {asset(v[k],true)&&<><img src={v[k]} alt={'ตัวอย่าง'+label}/><button type="button" onClick={()=>{clear(k);patch(k,'')}}>เอา{label}ออก</button></>}
   </div>;
 }
 function options(k,label,values){
   return <label>{label}<select value={v[k]} onChange={e=>patch(k,e.target.value)}>{Object.entries(values).map(([id,name])=><option key={id} value={id}>{name}</option>)}</select></label>
 }
 function range(k,label,min,max,unit='%'){
   return <label>{label} · {v[k]}{unit}<input type="range" min={min} max={max} value={v[k]} onChange={e=>patch(k,Number(e.target.value))}/></label>
 }
 return <section className="panel hero-edit">
   <style>{css}</style>
   <h2>ออกแบบหน้าร้าน</h2>
   <p>ปรับส่วนหัวของหน้าสั่งอาหาร ข้อความโปรโมชันเป็นป้ายประชาสัมพันธ์ ราคาขายและส่วนลดยังใช้ค่าที่ตั้งไว้ในระบบ</p>
   <div className="design-bar" ref={previewBar}>{[[390,'มือถือ'],[1280,'คอมพิวเตอร์']].map(([size,label])=><button type="button" key={size} aria-pressed={width===size} onClick={()=>show(size)}>{label}</button>)}<span>ตัวอย่างย่อ · {width} px</span></div>
   <Preview prices={prices} width={width} theme={settings(row,v)} logo={v.logo} name={row.shop_name} open={open} close={close} phone={phone}/>
   <fieldset disabled={busy}>
     <h3>ภาพพื้นหลังและโลโก้</h3>
     <p>ใช้ภาพ JPG, PNG หรือ WebP ไม่เกิน 15 MB แนะนำแบนเนอร์แนวนอนและโลโก้ PNG พื้นใส รูปที่บันทึกจะเปิดให้บุคคลทั่วไปดูได้</p>
     <div className="design-grid">{art('banner','ภาพพื้นหลัง')}{art('logo','โลโก้')}</div>
     <div className="design-grid" style={{marginTop:16}}>
       {v.banner&&<label>รูปแบบแบนเนอร์<select value={v.full?'full':'cover'} onChange={e=>patch('full',e.target.value==='full')}><option value="cover">พื้นหลังพร้อมข้อความ</option><option value="full">ภาพเต็ม ไม่ตัดขอบและซ่อนข้อความซ้อน</option></select></label>}
       {v.banner&&!v.full&&<>{range('x','จุดเน้นแนวนอน',0,100)}{range('y','จุดเน้นแนวตั้ง',0,100)}{range('shade','ความเข้มเงาทับภาพ',0,90)}</>}
       {!v.banner&&<label>ลายตกแต่ง<select value={v.spices?'spices':'none'} onChange={e=>patch('spices',e.target.value==='spices')}><option value="none">พื้นเรียบ</option><option value="spices">พริกและเครื่องเทศ</option></select></label>}
       {range('height','ความสูงขั้นต่ำ',0,600,' px')}
       {options('logoSide','ตำแหน่งชื่อร้านและโลโก้',positions)}
       {v.logo&&range('logoSize','ขนาดโลโก้',28,160,' px')}
       {options('buttons','ตำแหน่งกลุ่มปุ่ม',{spread:'กระจายเต็มแถว',...positions})}
     </div>
     <h3>ข้อความและสี</h3>
     <div className="design-grid">
       <label>หัวเรื่อง<input maxLength={80} placeholder={defaults.headline} value={v.headline} onChange={e=>patch('headline',e.target.value)}/></label>
       <label>คำอธิบาย<textarea rows={2} maxLength={220} value={v.caption} onChange={e=>patch('caption',e.target.value)}/></label>
       <label>รูปแบบป้าย<select value={v.autoPrice?'price':'custom'} onChange={e=>patch('autoPrice',e.target.value==='price')}><option value="custom">เขียนเอง</option><option value="price">ราคาต่อขีดจากเมนู</option></select></label>
       {v.autoPrice?<p>ใช้ราคาก่อนหักส่วนลด ถ้ามีหลายราคา ระบบจะแสดงราคาเริ่มต้น และซ่อนป้ายเมื่อไม่มีวัตถุดิบให้เลือก</p>:<label>ป้ายโปรโมชัน<input maxLength={120} value={v.badge} onChange={e=>patch('badge',e.target.value)}/></label>}
       {options('align','จัดแนวข้อความ',positions)}
       {options('font','แบบอักษร',{Kanit:'Kanit',system:'ตัวอักษรของเครื่อง',serif:'แบบมีเชิง'})}
       {range('size','ขนาดหัวเรื่องสูงสุด',32,120,' px')}
       {[['base','สีพื้นหลัง'],['ink','สีข้อความ'],['accent','สีป้ายโปรโมชัน']].map(([key,label])=><label key={key}>{label}<input type="color" value={v[key]} onChange={e=>patch(key,e.target.value)}/></label>)}
     </div>
     <p>เว้นคำอธิบายหรือป้ายแบบเขียนเองว่างไว้เพื่อซ่อน สลับเมนูหลังร้านก่อนบันทึกจะยกเลิกการแก้ไข</p>
     <div className="design-footer">
       <div className="design-bar">
         <button type="button" onClick={()=>previewBar.current?.scrollIntoView({block:'start'})}>ดูตัวอย่าง</button>
         <button type="button" className="primary" disabled={!dirty} onClick={save}>บันทึกหน้าร้าน</button>
         <button type="button" disabled={!dirty} onClick={()=>{release();set(initial(row));tell('กลับไปใช้ค่าที่บันทึกไว้');warn('')}}>ยกเลิกการแก้ไข</button>
         <button type="button" onClick={()=>{if(window.confirm('คืนรูปแบบเริ่มต้นและเอารูปออกจากตัวอย่าง? กดบันทึกเพื่อใช้จริง')){release();set(initial({}));tell('คืนค่าในตัวอย่างแล้ว');warn('')}}}>คืนค่าเริ่มต้น</button>
       </div>
       {problem?<p role="alert">{problem}</p>:<small role="status">{msg||(dirty?'ยังไม่ได้บันทึก':'ใช้รูปแบบที่บันทึกไว้')}</small>}
     </div>
   </fieldset>
 </section>;
}
