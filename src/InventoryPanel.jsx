import React, {useEffect, useState} from 'react';
import {costWarnings} from './costReadiness';
import {exportFinance} from './financeExport';

const views={table:'ตารางรายการ',cards:'การ์ดสินค้า',category:'แยกตามหมวดหมู่',dashboard:'แดชบอร์ดภาพรวม',compact:'รายการแบบกระชับ',gallery:'แกลเลอรีรูปภาพ',warehouse:'ตารางคลังสินค้า',quick:'ตารางแก้ไขข้อมูลรวดเร็ว',board:'กระดานสถานะสต็อก',split:'หน้าจอแบ่งสองส่วน'};
const types={ingredient:'วัตถุดิบหม่าล่า',product:'สินค้าขายเป็นชิ้น',soup:'น้ำซุป',sauce:'น้ำจิ้ม',seasoning:'เครื่องปรุง',packaging:'บรรจุภัณฑ์',other:'วัตถุดิบอื่น'};
const statuses={expired:'มีล็อตหมดอายุ',empty:'หมดสต็อก',low:'สต็อกต่ำ',unknown:'ยังไม่กำหนด',normal:'ปกติ',archived:'เก็บเข้าคลังประวัติ'};
const movements={stock_in:'เติมสต็อก',stock_out:'เบิกสต็อก',waste:'ของเสีย',adjustment:'ปรับเพิ่ม/ลด',sale:'ตัดจากยอดขาย',cancel_return:'คืนเมื่อยกเลิก',production_in:'ผลิตเข้าคลัง',production_out:'ใช้ผลิต'};
const usages={order:'ต่อออเดอร์',dry_bowl:'ต่อถ้วยแห้ง',soup_bowl:'ต่อถ้วยน้ำซุปที่เลือก',sauce_cup:'ต่อถ้วยน้ำจิ้มสูตรร้าน',sauce_spoon:'ต่อช้อนน้ำจิ้มผสมเอง',product:'ต่อสินค้าที่เลือก'};
const ruleSelectors={soup_bowl:['soups','soup_id'],sauce_cup:['sauce_recipes','sauce_recipe_id'],sauce_spoon:['sauce_ingredients','sauce_ingredient_id'],product:['products','product_id']};
const tables='ingredients products product_categories inventory_resources inventory_units inventory_unit_conversions inventory_costs inventory_lots_328 inventory_usage_rules soups sauce_recipes sauce_ingredients'.split(' ');
const thaiToday=()=>new Date().toLocaleDateString('sv-SE',{timeZone:'Asia/Bangkok'});
const quantity=value=>value==null?'ยังไม่กำหนด':Number(value).toLocaleString('th-TH',{maximumFractionDigits:8});
const timestamp=value=>new Date(value).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'});
const numberOrNull=value=>value==null?null:Number(value);
const standard={'กรัม':['mass',1],'ขีด':['mass',100],'กิโลกรัม':['mass',1000],'มิลลิลิตร':['volume',1],'ซีซี':['volume',1],'ลิตร':['volume',1000]};
const emptyStock={movement:'stock_in',unit:'',quantity:'',cost:'',note:'',code:'',expiry:'',lot:''};

async function check(promise) {
  const {data,error}=await promise;
  if(error)throw error;
  return data;
}
async function loadTable(db,table) {
  const rows=[];
  const size=500;
  const fields=table==='inventory_unit_conversions'?['resource_id','unit_id']:['id'];
  for(let offset=0;;offset+=size){
    let request=table==='inventory_resources'?db.rpc('visible_inventory_328'):db.from(table).select('*');
    for(const field of fields)request=request.order(field);
    const page=await check(request.range(offset,offset+size-1));
    rows.push(...page);
    if(page.length<size)return rows;
  }
}
function stockRows(data,today,alerts) {
  const unitMap=new Map(data.inventory_units.map(u=>[u.id,u.name]));
  const categories=new Map(data.product_categories.map(c=>[c.id,c.name]));
  const costs=new Map(data.inventory_costs.map(r=>[r.ingredient_id?'ingredient:'+r.ingredient_id:'product:'+r.product_id,r.unit_cost]));
  const ingLinks=new Map(data.inventory_resources.filter(r=>r.ingredient_id).map(r=>[r.ingredient_id,r]));
  const prodLinks=new Map(data.inventory_resources.filter(r=>r.product_id).map(r=>[r.product_id,r]));
  const lotsByItem=new Map();
  for(const lot of data.inventory_lots_328){
    const key=lot.item_kind+':'+lot.item_id;
    if(!lotsByItem.has(key))lotsByItem.set(key,[]);
    lotsByItem.get(key).push(lot);
  }
  const rows=[
    ...data.ingredients.map(r=>({...r,kind:'ingredient',type:'ingredient',active:r.is_available,stock:r.stock_grams,threshold:r.low_stock_grams,unit:'กรัม',link:ingLinks.get(r.id),categoryName:categories.get(r.category_id)||r.category})),
    ...data.products.map(r=>({...r,kind:'product',type:'product',active:r.is_available,stock:r.stock_quantity,threshold:r.low_stock_quantity,unit:r.unit_name||'ชิ้น',link:prodLinks.get(r.id),categoryName:categories.get(r.category_id)})),
    ...data.inventory_resources.filter(r=>!r.ingredient_id&&!r.product_id).map(r=>({...r,kind:'resource',type:r.resource_type,stock:r.stock_quantity,threshold:r.low_stock_quantity,unit:unitMap.get(r.base_unit_id),link:r,image_url:r.image_url_328,categoryName:categories.get(r.category_id_328)}))
  ];
  return rows.map(r=>{
    const key=r.kind+':'+r.id,lots=lotsByItem.get(key)||[];
    const expired=lots.filter(lot=>lot.expires_on&&lot.expires_on<today).reduce((n,lot)=>n+Number(lot.remaining),0);
    const available=r.stock==null?null:Math.max(0,Number(r.stock)-expired);
    const expiring=lots.filter(lot=>lot.expires_on&&Number(lot.remaining)>0).map(lot=>lot.expires_on).sort()[0]||null;
    const status=!r.active?'archived':expired>0?'expired':available==null?'unknown':available===0?'empty':alerts&&r.threshold!=null&&r.alert_enabled!==false&&available<=Number(r.threshold)?'low':'normal';
    const displayFactor=data.inventory_unit_conversions.find(c=>c.resource_id===r.id&&c.unit_id===r.display_unit_id)?.base_quantity;
    const display=r.kind==='resource'&&r.stock!=null&&r.display_unit_id!==r.base_unit_id&&displayFactor>0
      ? {value:Number(r.stock)/Number(displayFactor),unit:unitMap.get(r.display_unit_id)} : null;
    return {...r,key,lots,expired,available,expiring,status,display,categoryName:r.categoryName||types[r.type],cost:r.kind==='resource'?r.cost_per_base_unit:costs.get(key)};
  }).sort((a,b)=>a.name.localeCompare(b.name,'th'));
}
function Status({row}) {
  return <span className={'stock-status stock-'+row.status}>{statuses[row.status]}</span>;
}
function Photo({row}) {
  return <div className="stock-photo">{row.image_url?<img src={row.image_url} alt="" loading="lazy" onError={event=>{event.currentTarget.hidden=true;}}/>:<span>{types[row.type]}</span>}</div>;
}
function StockTable({rows,view,onSelect,quick}) {
  const warehouse=view==='warehouse',edit=view==='quick';
  return <div className="finance-table"><table><thead><tr><th>รายการ</th><th>คงเหลือ</th><th>สถานะ</th>{warehouse&&<><th>ใช้ได้</th><th>ต้นทุน/หน่วยหลัก</th><th>หมดอายุเร็วสุด</th></>}{edit&&<th>แจ้งเตือนเมื่อเหลือ</th>}<th>จัดการ</th></tr></thead>
    <tbody>{rows.map(row=><tr key={row.key}><td>{row.name}<small>{row.categoryName}</small></td><td>{quantity(row.stock)} {row.unit}</td><td><Status row={row}/></td>{warehouse&&<><td>{quantity(row.available)} {row.unit}</td><td>{row.cost==null?'ยังไม่ทราบ':quantity(row.cost)+' บาท'}</td><td>{row.expiring||'—'}</td></>}{edit&&<td><form onSubmit={event=>{event.preventDefault();quick(row,new FormData(event.currentTarget).get('threshold'));}}><input key={row.threshold} aria-label={'แจ้งเตือนเมื่อเหลือ '+row.name} name="threshold" type="number" min="0" step={row.kind==='resource'?'any':'1'} required defaultValue={row.threshold??''}/><button>บันทึก</button></form></td>}<td><button type="button" onClick={()=>onSelect(row.key)}>จัดการ</button></td></tr>)}</tbody></table></div>;
}
function StockViews({rows,view,onSelect,quick,children}) {
  const groups=Object.fromEntries(Object.keys(statuses).map(status=>[status,rows.filter(r=>r.status===status)]));
  const dashboard=view==='dashboard';
  const basic=row=><li key={row.key}><button type="button" onClick={()=>onSelect(row.key)}>{row.name}</button> <span>{quantity(row.stock)} {row.unit}</span></li>;
  if(['table','warehouse','quick'].includes(view))return <StockTable rows={rows} view={view} onSelect={onSelect} quick={quick}/>;
  if(view==='split')return <div className="stock-split"><ul>{rows.map(basic)}</ul>{children}</div>;
  if(view==='compact')return <ul className="stock-compact">{rows.map(basic)}</ul>;
  if(view==='cards'||view==='gallery')return <div className="stock-cards">{rows.map(row=><article key={row.key}>{view==='gallery'&&<Photo row={row}/>}<h4>{row.name}</h4><p>{quantity(row.stock)} {row.unit}</p><Status row={row}/><button type="button" onClick={()=>onSelect(row.key)}>จัดการ</button></article>)}</div>;
  if(view==='board'||dashboard)return <>
    {dashboard&&<div className="finance-kpis">{Object.entries(groups).map(([status,list])=><div key={status}><span>{statuses[status]}</span><b>{list.length}</b></div>)}</div>}
    <div className="stock-board">{Object.entries(groups).filter(([status])=>!dashboard||['expired','empty','low','unknown'].includes(status)).map(([status,list])=><section key={status}><h4>{statuses[status]} ({list.length})</h4><ul>{list.map(basic)}</ul></section>)}</div>
  </>;
  const categories=new Map();
  for(const row of rows){
    if(!categories.has(row.categoryName))categories.set(row.categoryName,[]);
    categories.get(row.categoryName).push(row);
  }
  return [...categories].map(([name,list])=><section className="stock-category" key={name}><h4>{name}</h4><ul>{list.map(basic)}</ul></section>);
}
function StockOperations({row,data,run,db}) {
  const [form,setForm]=useState(emptyStock),[unitName,setUnitName]=useState(''),[factor,setFactor]=useState('');
  const [lotEdit,setLotEdit]=useState(null);
  const patch=(name,value)=>setForm(old=>({...old,[name]:value}));
  const units=new Map(data.inventory_units.filter(u=>u.active).map(u=>[u.id,u.name]));
  const conversions=data.inventory_unit_conversions.filter(c=>c.resource_id===row.link?.id&&units.has(c.unit_id));
  const base=row.link?.base_unit_id;
  const options=[{id:'',name:row.unit,factor:1},...conversions.filter(c=>c.unit_id!==base).map(c=>({id:c.unit_id,name:units.get(c.unit_id),factor:Number(c.base_quantity)}))];
  const selectedUnit=options.find(u=>u.id===form.unit)||options[0];
  const inbound=form.movement==='stock_in';
  const outbound=['stock_out','waste'].includes(form.movement)||(form.movement==='adjustment'&&Number(form.quantity)<0);
  function submit(event){
    event.preventDefault();
    run(async()=>{
      await check(db.rpc('change_stock_328',{
        p_kind:row.kind,p_item:row.id,p_quantity:Number(form.quantity),p_movement:form.movement,
        p_unit:selectedUnit.id||(row.kind==='resource'?base:null),p_total_cost:inbound?Number(form.cost):null,p_note:form.note||null,
        p_lot_code:inbound?form.code||null:null,p_expires:inbound?form.expiry||null:null,p_lot_id:outbound?form.lot||null:null
      }));
      setForm(old=>({...emptyStock,movement:old.movement,unit:old.unit}));
    });
  }
  function saveConversion(name,ratio) {
    run(async()=>{await check(db.rpc('save_inventory_conversion_328',{p_kind:row.kind,p_item:row.id,p_name:name,p_factor:Number(ratio)}));setUnitName('');setFactor('');});
  }
  return <>
    <form className="stock-form" onSubmit={submit}>
      <h4>บันทึกการเคลื่อนไหว</h4>
      <label>ประเภท<select value={form.movement} onChange={e=>patch('movement',e.target.value)}>{Object.entries(movements).slice(0,4).map(([key,label])=><option key={key} value={key}>{label}</option>)}</select></label>
      <label>หน่วย<select value={selectedUnit.id} onChange={e=>patch('unit',e.target.value)}>{options.map(u=><option key={u.id} value={u.id}>{u.name}</option>)}</select></label>
      <label>ปริมาณ<input required type="number" step="any" min={form.movement==='adjustment'?undefined:0.00000001} value={form.quantity} onChange={e=>patch('quantity',e.target.value)}/></label>
      {form.quantity&&<small>เท่ากับ {quantity(Number(form.quantity)*selectedUnit.factor)} {row.unit}</small>}
      {inbound&&<>
        <label>ต้นทุนซื้อรวม (บาท)<input required type="number" min="0" step="any" value={form.cost} onChange={e=>patch('cost',e.target.value)}/></label>
        <label>เลขล็อต<input maxLength={100} required={Boolean(form.expiry)} value={form.code} onChange={e=>patch('code',e.target.value)}/></label>
        <label>วันหมดอายุ<input type="date" value={form.expiry} onChange={e=>patch('expiry',e.target.value)}/></label>
      </>}
      {outbound&&row.lots.some(lot=>Number(lot.remaining)>0)&&<label>เลือกล็อตที่จะตัด<select value={form.lot} onChange={e=>patch('lot',e.target.value)}><option value="">จัดสรรตามวันหมดอายุ</option>{row.lots.filter(lot=>Number(lot.remaining)>0).map(lot=><option key={lot.id} value={lot.id}>{lot.lot_code} · {quantity(lot.remaining)} {row.unit} · {lot.expires_on||'ไม่ระบุวัน'}</option>)}</select></label>}
      <label>หมายเหตุ<input required={!inbound} maxLength={500} value={form.note} onChange={e=>patch('note',e.target.value)}/></label>
      <button>บันทึกสต็อก</button>
    </form>
    <details className="finance-section"><summary>หน่วยและอัตราแปลง</summary>
      <p>หน่วยหลัก {row.unit}</p>
      {options.slice(1).map(u=><p key={u.id}>1 {u.name} = {quantity(u.factor)} {row.unit} <button type="button" onClick={()=>{setUnitName(u.name);setFactor(String(u.factor));}}>แก้ไข</button></p>)}
      {standard[row.unit]&&Object.entries(standard).filter(([name,[dimension]])=>dimension===standard[row.unit][0]&&!options.some(u=>u.name===name)).map(([name,[,ratio]])=><button type="button" key={name} onClick={()=>saveConversion(name,ratio/standard[row.unit][1])}>+ {name}</button>)}
      <form className="stock-form" onSubmit={e=>{e.preventDefault();saveConversion(unitName,factor);}}>
        <label>ชื่อหน่วย<input required maxLength={80} value={unitName} onChange={e=>setUnitName(e.target.value)} placeholder="เช่น แพ็ก ลัง ช้อนตวง"/></label>
        <label>1 หน่วยเท่ากับกี่{row.unit}<input required type="number" min="0.00000001" step="any" value={factor} onChange={e=>setFactor(e.target.value)}/></label>
        <button>บันทึกอัตราแปลง</button>
      </form>
    </details>
    <details className="finance-section"><summary>ล็อตและวันหมดอายุ ({row.lots.length})</summary>
      <p>ยอดที่มีวันหมดอายุจะถูกตัดจากล็อตที่หมดอายุเร็วสุดก่อน ล็อตที่หมดอายุแล้วเบิกขายไม่ได้</p>
      {row.lots.map(lot=><p key={lot.id}><b>{lot.lot_code}</b> · {quantity(lot.remaining)} {row.unit} · {lot.expires_on||'ไม่ระบุวันหมดอายุ'} <button type="button" onClick={()=>setLotEdit(lot)}>แก้ไขล็อต</button></p>)}
      {lotEdit&&<form className="stock-form" onSubmit={e=>{e.preventDefault();run(async()=>{
        await check(db.rpc('update_inventory_lot_328',{p_id:lotEdit.id,p_code:lotEdit.lot_code,p_expires:lotEdit.expires_on||null}));setLotEdit(null);
      });}}>
        <label>เลขล็อต<input required maxLength={100} value={lotEdit.lot_code} onChange={e=>setLotEdit({...lotEdit,lot_code:e.target.value})}/></label>
        <label>วันหมดอายุ<input type="date" value={lotEdit.expires_on||''} onChange={e=>setLotEdit({...lotEdit,expires_on:e.target.value})}/></label>
        <button>บันทึกล็อต</button>
      </form>}
    </details>
  </>;
}

function UsageRules({row,data,db,run}) {
  const [rule,setRule]=useState({type:'order',target:'',amount:'',active:false});
  const selector=ruleSelectors[rule.type];
  const current=data.inventory_usage_rules.filter(r=>r.resource_id===row.id);
  function edit(record){
    const key=ruleSelectors[record.usage_type]?.[1];
    setRule({id:record.id,type:record.usage_type,target:key?String(record[key]):'',amount:String(record.base_quantity),active:record.active});
  }
  function save(event){
    event.preventDefault();
    run(async()=>{
      const selectorValue=selector?.[1].startsWith('sauce_')?Number(rule.target):rule.target;
      await check(db.rpc('save_inventory_usage_rule',{
        p_resource_id:row.id,p_rule_id:rule.id||null,p_usage_type:rule.type,p_base_quantity:Number(rule.amount),
        p_active:rule.active,...(selector?{['p_'+selector[1]]:selectorValue}:{})
      }));
      setRule({type:'order',target:'',amount:'',active:false});
    });
  }
  return <details className="finance-section"><summary>กฎตัดสต็อกเมื่อขาย</summary>
    <p>ผูกผลผลิตจากสูตร เช่น น้ำซุป น้ำจิ้ม หรืออาหารที่เตรียมไว้ ระบบจะหักตามจำนวนที่ขายจริงทั้งออนไลน์และ POS</p>
    {current.map(r=>{
      const fields=ruleSelectors[r.usage_type];
      const name=fields&&data[fields[0]].find(item=>String(item.id)===String(r[fields[1]]))?.name;
      return <p key={r.id}>{usages[r.usage_type]} {name} · {quantity(r.base_quantity)} {row.unit} · {r.active?'เปิดใช้งาน':'ปิดอยู่'} <button type="button" onClick={()=>edit(r)}>แก้ไข</button></p>;
    })}
    <form className="stock-form" onSubmit={save}>
      <label>ตัดสต็อกตาม<select value={rule.type} onChange={e=>setRule({...rule,type:e.target.value,target:''})}>{Object.entries(usages).map(([key,label])=><option key={key} value={key}>{label}</option>)}</select></label>
      {selector&&<label>เมนู<select required value={rule.target} onChange={e=>setRule({...rule,target:e.target.value})}><option value="">เลือกเมนู</option>{data[selector[0]].map(item=><option key={item.id} value={item.id}>{item.name}</option>)}</select></label>}
      <label>ปริมาณตัด ({row.unit})<input type="number" min="0.00000001" step="any" required value={rule.amount} onChange={e=>setRule({...rule,amount:e.target.value})}/></label>
      <label><input type="checkbox" checked={rule.active} onChange={e=>setRule({...rule,active:e.target.checked})}/> เปิดใช้กฎนี้</label>
      <button>บันทึกกฎตัดสต็อก</button>
      {rule.id&&<button type="button" onClick={()=>setRule({type:'order',target:'',amount:'',active:false})}>ล้างฟอร์ม</button>}
    </form>
  </details>;
}
function CatalogForm({kind,row,data,db,run,close}) {
  const [name,setName]=useState(row?.name||''),[type,setType]=useState(row?.type||'other'),[baseUnit,setBaseUnit]=useState(''),[customUnit,setCustomUnit]=useState('');
  const [category,setCategory]=useState(row?.category_id??row?.category_id_328??'');
  const [price,setPrice]=useState(String(row?.price_per_100g??row?.price??'')),[weights,setWeights]=useState(row?.weight_options?.join(', ')||'');
  const [unit,setUnit]=useState(row?.unit_name||''),[image,setImage]=useState(row?.image_url||'');
  const [alert,setAlert]=useState(row?.alert_enabled!==false),[threshold,setThreshold]=useState(String(row?.threshold??''));
  const [displayUnit,setDisplayUnit]=useState(row?.display_unit_id||row?.base_unit_id||'');
  async function save(event){
    event.preventDefault();
    run(async()=>{
      const group=data.product_categories.find(c=>c.id===category);
      const limit=threshold===''?undefined:Number(threshold);
      let patch={name:name.trim(),image_url:image.trim()||null,category_id:category||null};
      if(!patch.name)throw Error('กรอกชื่อรายการ');
      if(kind==='ingredient'){
        const sizes=[...new Set(weights.split(',').map(value=>Number(value.trim())))];
        if(sizes.some(size=>!Number.isInteger(size)||size<=0))throw Error('กรอกน้ำหนักที่ขายเป็นจำนวนกรัมคั่นด้วยจุลภาค');
        patch={...patch,category:group?.name||row?.category||types.ingredient,price_per_100g:Number(price),weight_options:sizes,low_stock_grams:limit};
      }else if(kind==='product'){
        if(!unit.trim())throw Error('กรอกหน่วยขาย');
        patch={...patch,unit_name:unit.trim(),price:Number(price),low_stock_quantity:limit};
      }else{
        patch={name:name.trim(),image_url_328:image.trim()||null,category_id_328:category||null,resource_type:type,low_stock_quantity:limit,alert_enabled:alert};
        if(row){
          await check(db.from('inventory_resources').update({...patch,display_unit_id:displayUnit}).eq('id',row.id).select('id').single());
        }else{
          if(!baseUnit&&!customUnit.trim())throw Error('กำหนดหน่วยหลัก');
          let id=baseUnit||data.inventory_units.find(u=>u.name===customUnit.trim()&&u.active)?.id;
          if(!id)id=(await check(db.from('inventory_units').insert({name:customUnit.trim(),dimension:standard[customUnit.trim()]?.[0]||'custom'}).select('id').single())).id;
          const resourceId=await check(db.rpc('create_inventory_resource',{p_name:name.trim(),p_type:type,p_base_unit_id:id}));
          await check(db.from('inventory_resources').update(patch).eq('id',resourceId).select('id').single());
        }
        close();return;
      }
      const table=kind==='ingredient'?'ingredients':'products';
      if(row)await check(db.from(table).update(patch).eq('id',row.id).select('id').single());
      else await check(db.from(table).insert({...patch,is_available:false}));
      close();
    });
  }
  const displayOptions=row?.kind==='resource'?data.inventory_unit_conversions.filter(c=>c.resource_id===row.id):[];
  return <form className="stock-form finance-section" onSubmit={save}>
    <h4>{row?'แก้ไข '+row.name:'เพิ่ม '+(types[kind]||'รายการในคลัง')}</h4>
    <label>ชื่อ<input required maxLength={200} value={name} onChange={e=>setName(e.target.value)}/></label>
    <label>หมวดหมู่<select value={category} onChange={e=>setCategory(e.target.value)}><option value="">ไม่ระบุ</option>{data.product_categories.filter(c=>c.is_active||c.id===category).map(c=><option key={c.id} value={c.id}>{c.name}</option>)}</select></label>
    {kind==='ingredient'&&<><label>ราคาขาย (บาท / 100 กรัม)<input required type="number" min="0" step=".01" value={price} onChange={e=>setPrice(e.target.value)}/></label><label>น้ำหนักขาย (กรัม คั่นด้วยจุลภาค)<input required value={weights} onChange={e=>setWeights(e.target.value)}/></label></>}
    {kind==='product'&&<><label>ราคาขายต่อหน่วย<input required type="number" min="0" step=".01" value={price} onChange={e=>setPrice(e.target.value)}/></label><label>หน่วยขาย<input required maxLength={80} value={unit} onChange={e=>setUnit(e.target.value)}/></label></>}
    {kind==='resource'&&<>
      <label>ประเภท<select value={type} onChange={e=>setType(e.target.value)}>{Object.entries(types).filter(([key])=>!['ingredient','product'].includes(key)).map(([key,label])=><option value={key} key={key}>{label}</option>)}</select></label>
      {!row&&<><label>หน่วยหลัก<select value={baseUnit} onChange={e=>setBaseUnit(e.target.value)}><option value="">ระบุหน่วยใหม่</option>{data.inventory_units.filter(u=>u.active).map(u=><option key={u.id} value={u.id}>{u.name}</option>)}</select></label>
      {!baseUnit&&<label>ชื่อหน่วยหลัก<input required maxLength={80} value={customUnit} onChange={e=>setCustomUnit(e.target.value)}/></label>}</>}
      {displayOptions.length>0&&<label>หน่วยแสดงสต็อก<select value={displayUnit} onChange={e=>setDisplayUnit(e.target.value)}>{displayOptions.map(c=><option key={c.unit_id} value={c.unit_id}>{data.inventory_units.find(u=>u.id===c.unit_id)?.name||'หน่วยหลัก'}</option>)}</select></label>}
      <label><input type="checkbox" checked={alert} onChange={e=>setAlert(e.target.checked)}/> เปิดแจ้งเตือนสต็อกต่ำ</label>
    </>}
    <label>แจ้งเตือนเมื่อเหลือ (หน่วยหลัก)<input type="number" min="0" step={kind==='resource'?'any':'1'} value={threshold} onChange={e=>setThreshold(e.target.value)}/></label>
    <label>ลิงก์รูปสินค้า<input type="url" value={image} onChange={e=>setImage(e.target.value)}/></label>
    {!row&&kind!=='resource'&&<small>รายการใหม่จะอยู่ในสถานะปิดขายจนกว่าจะเปิดขาย</small>}
    <button>บันทึกรายการ</button><button type="button" onClick={close}>ปิด</button>
  </form>;
}
export function Categories({data,db,run}) {
  const [record,setRecord]=useState({name:''});
  const ordered=[...data.product_categories].sort((a,b)=>Number(a.sort_order||0)-Number(b.sort_order||0)||a.name.localeCompare(b.name,'th'));
  const save=(event)=>{
    event.preventDefault();
    const name=record.name.trim();
    if(!name)return;
    run(async()=>{
      await check(record.id?db.from('product_categories').update({name}).eq('id',record.id):db.from('product_categories').insert({name}));
      setRecord({name:''});
    });
  };
  const reorder=(index,step)=>run(async()=>{
    const next=index+step;
    if(next<0||next>=ordered.length)return;
    const rows=[...ordered];[rows[index],rows[next]]=[rows[next],rows[index]];
    await check(db.rpc('reorder_catalog_categories', {
      p_rows:rows.map(row=>({id:row.id,previous:row.sort_order}))
    }));
  });
  const removeUnused=(category)=>run(async()=>{
    const [products,ingredients,resources]=await Promise.all([
      db.from('products').select('id',{count:'exact',head:true}).eq('category_id',category.id),
      db.from('ingredients').select('id',{count:'exact',head:true}).eq('category_id',category.id),
      db.from('inventory_resources').select('id',{count:'exact',head:true}).eq('category_id_328',category.id)
    ]);
    if(products.error)throw products.error;if(ingredients.error)throw ingredients.error;if(resources.error)throw resources.error;
    if((products.count||0)+(ingredients.count||0)+(resources.count||0)>0)throw Error('หมวดหมู่นี้ยังมีสินค้า/วัตถุดิบใช้อยู่ ให้ซ่อนหมวดหมู่แทนการลบ');
    if(!window.confirm(`ลบหมวดหมู่ “${category.name}” ที่ไม่ได้ใช้งานหรือไม่?`))return;
    await check(db.from('product_categories').delete().eq('id',category.id));
  });
  return <details className="finance-section"><summary>จัดการหมวดหมู่</summary>
    <p>หมวดหมู่สินค้าและวัตถุดิบเรียงตามลำดับร้านกำหนด หมวดที่ใช้อยู่จะซ่อนได้โดยไม่กระทบประวัติ</p>
    <form className="stock-form" onSubmit={save}><label>ชื่อหมวดหมู่<input required maxLength={200} value={record.name} onChange={e=>setRecord({...record,name:e.target.value})}/></label><button>{record.id?'บันทึกชื่อหมวดหมู่':'เพิ่มหมวดหมู่'}</button>{record.id&&<button type="button" onClick={()=>setRecord({name:''})}>ยกเลิกแก้ไข</button>}</form>
    {ordered.map((c,index)=><p key={c.id}>{c.name} {!c.is_active&&'· ซ่อนอยู่'} <button type="button" onClick={()=>setRecord(c)}>แก้ไขชื่อ</button> <button type="button" disabled={index===0} onClick={()=>reorder(index,-1)}>ขึ้น</button> <button type="button" disabled={index===ordered.length-1} onClick={()=>reorder(index,1)}>ลง</button> <button type="button" onClick={()=>run(()=>check(db.from('product_categories').update({is_active:!c.is_active}).eq('id',c.id)))}>{c.is_active?'ซ่อนหมวดหมู่':'เปิดแสดง'}</button> <button type="button" onClick={()=>removeUnused(c)}>ลบ (เฉพาะที่ไม่ใช้)</button></p>)}
  </details>;
}
const historyColumns=['วันเวลา (ไทย)','รายการ','ประเภท','จำนวนเปลี่ยนแปลง','ก่อน','หลัง','ต้นทุนต่อหน่วยหลัก','ล็อต','ออเดอร์','ผู้ดำเนินการ','หมายเหตุ'];
function StockHistory({db,row,revision,showCosts}) {
  const [start,setStart]=useState(thaiToday),[end,setEnd]=useState(thaiToday),[history,setHistory]=useState(null),[error,setError]=useState('');
  const [filtered,setFiltered]=useState(false),[busy,setBusy]=useState(false);
  const key=[start,end,filtered?row?.key:'',revision].join('|');
  const keep=(value,index)=>showCosts||index!==6;
  const columns=historyColumns.filter(keep);
  const rows=history?.key===key?history.rows.map(row=>row.filter(keep)):null;
  async function load(event){
    event.preventDefault();setBusy(true);setError('');
    try{
      const results=await check(db.rpc('inventory_history_328',{p_start:start,p_end:end,p_kind:filtered?row?.kind:null,p_item:filtered?row?.id:null}));
      setHistory({key,rows:results.map(r=>[timestamp(r.created_at),r.name,movements[r.movement_type]||r.movement_type,Number(r.quantity_change),Number(r.stock_before),Number(r.stock_after),numberOrNull(r.unit_cost),r.lots,r.order_number,r.actor,r.note])});
    }catch(e){setError(e.message);}
    finally{setBusy(false);}
  }
  return <details className="finance-section"><summary>ประวัติการเคลื่อนไหวสต็อก</summary>
    <form className="finance-controls" onSubmit={load}>
      <label>จาก<input type="date" required value={start} onChange={e=>setStart(e.target.value)}/></label>
      <label>ถึง<input type="date" required value={end} onChange={e=>setEnd(e.target.value)}/></label>
      {row&&<label><input type="checkbox" checked={filtered} onChange={e=>setFiltered(e.target.checked)}/> เฉพาะ {row.name}</label>}
      <button disabled={busy}>โหลดประวัติ</button>
    </form>
    {error&&<p role="alert">{error}</p>}
    {rows&&<><div className="finance-controls">{['xlsx','csv'].map(format=><button key={format} type="button" onClick={()=>exportFinance(format,'stock-history-'+start+'_'+end,columns,rows).catch(e=>setError(e.message))}>ส่งออก {format==='xlsx'?'Excel':'CSV'}</button>)}</div>
      {rows.length?<div className="finance-table"><table><thead><tr>{columns.map(label=><th key={label}>{label}</th>)}</tr></thead><tbody>{rows.map((record,i)=><tr key={i}>{record.map((cell,j)=><td key={j}>{cell??'—'}</td>)}</tr>)}</tbody></table></div>:<p>ไม่มีการเคลื่อนไหวในช่วงนี้</p>}</>}
  </details>;
}

function OpeningStock({rows,db,run}) {
  const [draft,setDraft]=useState({});
  const pending=rows.filter(r=>r.kind==='ingredient'&&r.active&&r.stock==null);
  if(!pending.length)return null;
  const patch=(r,key,value)=>setDraft(old=>({...old,[r.id]:{grams:'',cost:'',...old[r.id],name:r.name,[key]:value}}));
  const lines=pending.map(r=>{
    const d=draft[r.id]?.name===r.name?draft[r.id]:{grams:'',cost:''};
    const grams=Number(d.grams),cost=Number(d.cost);
    const valid=Number.isInteger(grams)&&grams>0&&grams<=1e9&&/^\d+(\.\d{1,2})?$/.test(d.cost)&&cost<=1e9;
    return {r,d,grams,cost,valid};
  });
  const entered=lines.filter(({d})=>d.grams!==''||d.cost!=='');
  const total=entered.reduce((n,x)=>n+Math.round(x.cost*100),0)/100;
  const ready=entered.length>0&&entered.length<=100&&entered.every(x=>x.valid);
  function submit(e){
    e.preventDefault();
    if(!ready)return;
    const payload=entered.map(({r,grams,cost})=>({id:r.id,name:r.name,grams,cost}));
    if(!window.confirm('บันทึกยอดตั้งต้น '+payload.length+' รายการ รวม '+total.toFixed(2)+' บาท?\n'+payload.map(x=>x.name+' · '+x.grams+' กรัม · '+x.cost.toFixed(2)+' บาท').join('\n')))return;
    run(async()=>{
      await check(db.rpc('opening_ingredient_stock_334',{p_lines:payload}));
      setDraft({});
    });
  }
  return <details className="panel">
    <summary style={{cursor:'pointer',fontWeight:700}}>ตั้งสต็อกเริ่มต้นและต้นทุน ({pending.length} รายการ)</summary>
    <p>กรอกน้ำหนักคงเหลือและต้นทุนรวมของน้ำหนักนั้น เว้นว่างทั้งสองช่องเพื่อข้ามรายการ หากต้องการระบุล็อตหรือวันหมดอายุ ให้ใช้ “เติมสต็อก” ทีละรายการ</p>
    <form onSubmit={submit}>
      {lines.map(({r,d,valid,grams,cost})=><fieldset key={r.id} style={{minWidth:0,margin:'12px 0',border:'1px solid #dbcac5',borderRadius:12}}>
        <legend>{r.name}</legend>
        <div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(min(100%,145px),1fr))',gap:10}}>
          <label>น้ำหนัก (กรัม)<input type="number" min="1" max="1000000000" step="1" inputMode="numeric" value={d.grams} onChange={e=>patch(r,'grams',e.target.value)}/></label>
          <label>ต้นทุนรวม (บาท)<input type="number" min="0" max="1000000000" step="0.01" inputMode="decimal" value={d.cost} onChange={e=>patch(r,'cost',e.target.value)}/></label>
        </div>
        <small>{valid?'ต้นทุน '+quantity(cost/grams)+' บาท/กรัม · '+(cost*100/grams).toFixed(2)+' บาท/ขีด':d.grams||d.cost?'กรอกกรัมจำนวนเต็มบวกและต้นทุน 0 บาทขึ้นไป (ทศนิยมไม่เกิน 2 ตำแหน่ง)':'เว้นว่างเพื่อข้าม'}</small>
      </fieldset>)}
      <p role="status">{entered.length>100?'บันทึกได้ครั้งละไม่เกิน 100 รายการ':ready?'รวม '+entered.length+' รายการ · '+total.toFixed(2)+' บาท':entered.length?'กรอกข้อมูลให้ครบในรายการที่เลือก':'ยังไม่ได้เลือกรายการ'}</p>
      <button type="submit" className="primary" disabled={!ready}>บันทึกยอดตั้งต้น</button>
    </form>
  </details>;
}

export default function InventoryPanel({db,features,userId,onRecipes,onFinance}) {
  const [data,setData]=useState(null),[view,setView]=useState('dashboard'),[activeKey,setActiveKey]=useState('');
  const [search,setSearch]=useState(''),[type,setType]=useState(''),[editor,setEditor]=useState(null);
  const [status,setStatus]=useState(''),[busy,setBusy]=useState(false),[revision,setRevision]=useState(0);
  const loadSequence=React.useRef(0);
  async function load(){
    const request=++loadSequence.current;
    const results=await Promise.all(tables.map(table=>loadTable(db,table)));
    if(request!==loadSequence.current)return;
    setData(Object.fromEntries(tables.map((table,index)=>[table,results[index]||[]])));
    setRevision(n=>n+1);
  }
  useEffect(()=>{
    let active=true;
    load().catch(e=>{if(active)setStatus(e.message);});
    return ()=>{active=false;loadSequence.current++;};
  },[db,features?.show_costs]);
  useEffect(()=>{
    let active=true;
    check(db.from('inventory_preferences_328').select('stock_view').eq('user_id',userId).maybeSingle()).then(row=>{
      if(active&&row&&Object.hasOwn(views,row.stock_view))setView(row.stock_view);
    }).catch(e=>{if(active)setStatus(e.message);});
    return()=>{active=false;};
  },[db,userId]);
  async function run(fn,refresh=true){
    if(busy)return;
    setBusy(true);setStatus('');
    try{await fn();if(refresh)await load();setStatus('บันทึกสำเร็จ');}
    catch(e){setStatus(e.message);}
    finally{setBusy(false);}
  }
  const today=thaiToday();
  const rows=data?stockRows(data,today,features?.low_stock_alert).map(row=>features?.show_costs?row:{...row,cost:null}):[];
  const missingCosts=data?costWarnings(rows,data,features):[];
  const visible=rows.filter(row=>(!type||row.type===type)&&[row.name,row.categoryName].some(value=>value.toLowerCase().includes(search.trim().toLowerCase())));
  const selected=rows.find(row=>row.key===activeKey);
  const coming=rows.filter(r=>r.active&&r.expiring&&r.expiring>=today&&Date.parse(r.expiring)-Date.parse(today)<=7*86400000);
  function select(key){setActiveKey(key);setEditor(null);}
  function saveThreshold(row,threshold){
    const [table,key]=row.kind==='ingredient'?['ingredients','low_stock_grams']:row.kind==='product'?['products','low_stock_quantity']:['inventory_resources','low_stock_quantity'];
    run(()=>check(db.from(table).update({[key]:Number(threshold)}).eq('id',row.id)));
  }
  function archive(row){
    if(row.active&&!window.confirm('เก็บ '+row.name+' เข้าคลังประวัติ ใช่หรือไม่?'))return;
    const table={ingredient:'ingredients',product:'products',resource:'inventory_resources'}[row.kind];
    run(()=>check(db.from(table).update({[row.kind==='resource'?'active':'is_available']:!row.active}).eq('id',row.id)));
  }
  function exportStock(format){
    const columns=['รายการ','หมวดหมู่','ประเภท','หน่วยหลัก','คงเหลือ','ใช้ได้','แจ้งเตือนเมื่อเหลือ','ต้นทุนต่อหน่วย','ล็อตหมดอายุเร็วสุด','สถานะ'];
    const keep=(_,index)=>features?.show_costs||index!==7;
    exportFinance(format,'stock-'+today,columns.filter(keep),visible.map(r=>[
      r.name,r.categoryName,types[r.type],r.unit,numberOrNull(r.stock),r.available,numberOrNull(r.threshold),numberOrNull(r.cost),r.expiring,statuses[r.status]
    ].filter(keep))).catch(e=>setStatus(e.message));
  }

  const itemDetail=selected?<div className="stock-item-detail">
    <h3>{selected.name}</h3>
    <p>คงเหลือ {quantity(selected.stock)} {selected.unit} · ใช้ได้ {quantity(selected.available)} {selected.unit}</p>
    <p hidden={!features?.show_costs}>ต้นทุนเฉลี่ยต่อ{selected.unit} {selected.cost==null?'ยังไม่ทราบ':quantity(selected.cost)+' บาท'}</p>
    {selected.display&&<p>แสดงในหน่วยที่เลือก {quantity(selected.display.value)} {selected.display.unit}</p>}
    <Status row={selected}/>
    <div className="finance-controls"><button type="button" onClick={()=>setEditor({kind:selected.kind,row:selected})}>แก้ไขข้อมูล</button><button type="button" onClick={()=>archive(selected)}>{selected.active?'เก็บเข้าประวัติ':selected.kind==='resource'?'เปิดใช้งาน':'เปิดขาย'}</button></div>
    {selected.kind==='resource'&&!selected.active?<p>เปิดใช้งานรายการก่อนบันทึกสต็อก</p>:<StockOperations key={selected.key} row={selected} data={data} db={db} run={run}/>}
    {selected.kind==='resource'&&selected.active&&<UsageRules key={'rule:'+selected.id} row={selected} data={data} db={db} run={run}/>}
  </div>:<p>เลือกรายการเพื่อจัดการสต็อกและล็อต</p>;
  return <section className="stock-panel">
    <h2>สต็อกและวัตถุดิบ</h2>
    <p role="status">{status||(!data?'กำลังโหลดรายการ…':'')}</p>
    <div className="finance-controls">
      <button hidden={!features?.recipes_menu} type="button" onClick={onRecipes}>จัดการสูตรผลิต</button>
      <button hidden={!features?.finance_menu} type="button" onClick={onFinance}>ต้นทุนและรายงานการเงิน</button>
      <button type="button" disabled={busy} onClick={()=>run(async()=>{})}>รีเฟรช</button>
    </div>
    {data&&<fieldset disabled={busy} className="stock-fieldset">
      {features?.show_costs&&<OpeningStock rows={rows} db={db} run={run}/>}
      <div className="finance-controls">
        <label>มุมมองสต็อก<select value={view} onChange={e=>setView(e.target.value)}>{Object.entries(views).map(([key,label])=><option key={key} value={key}>{label}</option>)}</select></label>
        <button type="button" onClick={()=>run(()=>check(db.from('inventory_preferences_328').upsert({user_id:userId,stock_view:view})),false)}>บันทึกมุมมองของบัญชี</button>
        <label>ค้นหารายการ<input value={search} onChange={e=>setSearch(e.target.value)}/></label>
        <label>ประเภท<select value={type} onChange={e=>setType(e.target.value)}><option value="">ทั้งหมด</option>{Object.entries(types).map(([key,label])=><option value={key} key={key}>{label}</option>)}</select></label>
        <button type="button" onClick={()=>exportStock('xlsx')}>ส่งออก Excel</button>
        <button type="button" onClick={()=>exportStock('csv')}>ส่งออก CSV</button>
      </div>
      {missingCosts.length>0&&<details className="finance-warning">
        <summary>ต้นทุนไม่ครบสำหรับบิลใหม่ · ตรวจสอบ {missingCosts.length} รายการ</summary>
        <p>หากขายรายการเหล่านี้ ระบบจะเก็บยอดขายและเว้นกำไรของบิลที่ต้นทุนไม่ครบไว้ การแก้ต้นทุนมีผลเฉพาะบิลถัดไป</p>
        <ul>{missingCosts.map((label,index)=><li key={index}>{label}</li>)}</ul>
      </details>}
      {coming.length>0&&<p className="finance-warning">ล็อตหมดอายุภายใน 7 วัน {coming.map(r=>r.name+' ('+r.expiring+')').join(', ')}</p>}
      <div className="finance-controls">
        {['ingredient','product','resource'].map((kind,i)=><button key={kind} type="button" onClick={()=>setEditor({kind})}>+ เพิ่ม{['วัตถุดิบหม่าล่า','สินค้าขายเป็นชิ้น','รายการในคลัง'][i]}</button>)}
      </div>
      <Categories data={data} db={db} run={run}/>
      {editor&&<CatalogForm key={editor.row?.key||editor.kind} kind={editor.kind} row={editor.row} data={data} db={db} run={run} close={()=>setEditor(null)}/>}
      <label className="stock-picker">เลือกรายการเพื่อจัดการ<select value={activeKey} onChange={e=>select(e.target.value)}><option value="">เลือกรายการ</option>{rows.map(row=><option key={row.key} value={row.key}>{row.name} · {types[row.type]}</option>)}</select></label>
      {!visible.length&&<p>ไม่พบรายการตามตัวกรอง</p>}
      <StockViews rows={visible} view={view} onSelect={select} quick={saveThreshold}>{itemDetail}</StockViews>
      {view!=='split'&&selected&&itemDetail}
    </fieldset>}
    <StockHistory showCosts={features?.show_costs} db={db} row={selected} revision={revision}/>
  </section>;
}
