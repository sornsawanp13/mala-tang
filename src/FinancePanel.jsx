import React, {useEffect, useState} from 'react';
import {dateRange,orderColumns,orderRow,parse,reportModel,visibleFinanceTable} from './financeModel.js';
import {exportFinance} from './financeExport';

const modes = {
  summary:'สรุปรายรับรายจ่าย', chart:'กราฟกำไร–ขาดทุน', calendar:'ปฏิทินยอดขาย',
  ledger:'สมุดบัญชีรายรับรายจ่าย', product:'กำไรแยกตามสินค้าและวัตถุดิบ',
  expense:'รายจ่ายแยกตามหมวดหมู่', target:'เป้าหมายยอดขายและจุดคุ้มทุน',
  orders:'กำไรแยกตามออเดอร์', loss:'แจ้งเตือนสินค้าที่ขายขาดทุน', dashboard:'แดชบอร์ดผู้บริหาร'
};
const periods = {day:'รายวัน',week:'รายสัปดาห์',month:'รายเดือน',year:'รายปี',custom:'กำหนดเอง'};
const amount = value => value == null ? 'ยังไม่ทราบ' : Number(value).toLocaleString('th-TH',{minimumFractionDigits:2,maximumFractionDigits:2})+' บาท';
const localToday = () => new Date().toLocaleDateString('sv-SE',{timeZone:'Asia/Bangkok'});
const thaiDate = (date, options) => parse(date).toLocaleDateString('th-TH',{...options,timeZone:'UTC'});
const scopeLabel='กำไรคำนวณจากต้นทุนสินค้าต่อหน่วย วัตถุดิบต่อกรัม และต้นทุนคลังผันแปรที่ร้านผูกไว้ ณ เวลาขาย';
function Table({columns,rows}) {
  if(!rows.length)return <p>ไม่มีรายการในช่วงวันที่นี้</p>;
  return <div className="finance-table"><table>
    <thead><tr>{columns.map(c=><th scope="col" key={c.label}>{c.label}</th>)}</tr></thead>
    <tbody>{rows.map((row,i)=><tr key={i}>{row.map((value,j)=><td key={j} className={columns[j].money&&value<0?'finance-negative':''}>
      {columns[j].money?amount(value):value??'—'}
    </td>)}</tr>)}</tbody>
  </table></div>;
}
function Chart({rows}) {
  const max=Math.max(1,...rows.map(row=>Math.abs(row.net??0)));
  return <div className="finance-chart">
    {rows.map(row=><div key={row.label} className="finance-chart-row">
      <span>{row.label}</span><div className="finance-chart-track" aria-hidden="true"><span style={{
        width:Math.abs(row.net??0)/max*50+'%',
        left:row.net<0?50-Math.abs(row.net)/max*50+'%':'50%',
        background:row.net<0?'#ad2031':'#167348'
      }}/></div><b className={row.net<0?'finance-negative':''}>{amount(row.net)}</b>
    </div>)}
  </div>;
}
function Calendar({rows}) {
  const months=new Map();
  for(const row of rows){
    const month=row.date.slice(0,7);
    if(!months.has(month))months.set(month,[]);
    months.get(month).push(row);
  }
  return [...months].map(([month,days])=><section key={month}>
    <h4>{thaiDate(month+'-01',{month:'long',year:'numeric'})}</h4>
    <div className="finance-calendar">
      {['จ','อ','พ','พฤ','ศ','ส','อา'].map(label=><b key={label}>{label}</b>)}
      {days.map((day,i)=><div key={day.date} style={i===0?{gridColumnStart:(parse(day.date).getUTCDay()+6)%7+1}:undefined}>
        <time dateTime={day.date}>{Number(day.date.slice(8))}</time><span title={amount(day.sales)}>{Number(day.sales).toLocaleString('th-TH',{maximumFractionDigits:2})}</span>
      </div>)}
    </div>
  </section>);
}

function UnitCosts({db}) {
  const [items,setItems]=useState(null),[selected,setSelected]=useState(''),[cost,setCost]=useState('');
  const [notice,setNotice]=useState(''),[busy,setBusy]=useState(false);
  async function load(){
    setBusy(true);setNotice('');
    try{
      const results=await Promise.all([
        db.from('ingredients').select('id,name').order('name'),
        db.from('products').select('id,name,unit_name').order('name'),
        db.from('inventory_costs').select('ingredient_id,product_id,unit_cost')
      ]);
      const failed=results.find(result=>result.error);
      if(failed)throw failed.error;
      const costs=new Map(results[2].data.map(row=>[row.product_id?'product:'+row.product_id:'ingredient:'+row.ingredient_id,row.unit_cost]));
      setItems([...results[0].data.map(row=>({...row,kind:'ingredient',unit_name:'กรัม'})),...results[1].data.map(row=>({...row,kind:'product'}))]
        .map(row=>({...row,key:row.kind+':'+row.id,unit_cost:costs.get(row.kind+':'+row.id)})));
    }catch(error){setNotice(error.message);}
    finally{setBusy(false);}
  }
  const item=items?.find(row=>row.key===selected);
  async function save(event){
    event.preventDefault();
    if(busy||!item||cost.trim()===''||!Number.isFinite(Number(cost))||Number(cost)<0)return;
    setBusy(true);setNotice('');
    try{
      const idColumn=item.kind+'_id';
      const {error}=await db.from('inventory_costs').upsert({[idColumn]:item.id,unit_cost:Number(cost),updated_at:new Date().toISOString()},{onConflict:idColumn});
      if(error)throw error;
      setItems(rows=>rows.map(row=>row.key===selected?{...row,unit_cost:Number(cost)}:row));
      setNotice('บันทึกต้นทุนต่อหน่วยแล้ว');
    }catch(error){setNotice(error.message);}
    finally{setBusy(false);}
  }
  return <details className="finance-section" onToggle={event=>{if(event.currentTarget.open&&!items&&!busy)load();}}>
    <summary>ต้นทุนวัตถุดิบและสินค้าต่อหน่วย</summary>
    <p>ต้นทุนที่บันทึกมีผลกับออเดอร์ถัดไป วัตถุดิบให้กรอกเป็นบาทต่อกรัม</p>
    {items&&<form className="finance-controls" onSubmit={save}>
      <label>รายการ<select value={selected} required onChange={event=>{
        const key=event.target.value;setSelected(key);setCost(String(items.find(row=>row.key===key)?.unit_cost??''));
      }}>
        <option value="">เลือกรายการ</option>
        {['ingredient','product'].map(kind=><optgroup key={kind} label={kind==='ingredient'?'วัตถุดิบ':'สินค้าขายเป็นชิ้น'}>
          {items.filter(row=>row.kind===kind).map(row=><option key={row.key} value={row.key}>{row.name}{row.unit_cost==null?' · ยังไม่มีต้นทุน':''}</option>)}
        </optgroup>)}
      </select></label>
      {item&&<label>ต้นทุน (บาท / {item.unit_name||'ชิ้น'})<input type="number" min="0" step="any" required value={cost} onChange={event=>setCost(event.target.value)}/></label>}
      <button disabled={busy||!item}>บันทึกต้นทุน</button>
    </form>}
    <p role="status">{notice|| (busy?'กำลังโหลด…':'')}</p>
  </details>;
}

export default function FinancePanel({db,userId,onExpenses,features}) {
  const [preferredView,setView]=useState(()=>{
    try{const saved=localStorage.getItem('finance-view-'+userId);return Object.hasOwn(modes,saved)?saved:'dashboard';}catch{return 'dashboard';}
  });
  const available=Object.entries(modes).filter(([key])=>features?.['report_'+key]&&(features.show_costs||!['loss','chart'].includes(key))&&(key!=='target'||features.show_costs||features.sales_goals));
  const view=available.some(([key])=>key===preferredView)?preferredView:available[0]?.[0];
  const [period,setPeriod]=useState('month'),[anchor,setAnchor]=useState(localToday);
  const [custom,setCustom]=useState(()=>({start:localToday(),end:localToday()}));
  const [target,setTarget]=useState(''),[preferencesReady,setPreferencesReady]=useState(false);
  const [report,setReport]=useState(null),[reportError,setReportError]=useState(''),[loading,setLoading]=useState(false),[refresh,setRefresh]=useState(0);
  const [notice,setNotice]=useState(''),[saving,setSaving]=useState(false);
  const [audit,setAudit]=useState(null),[auditBusy,setAuditBusy]=useState(false),[auditError,setAuditError]=useState('');
  const [income,setIncome]=useState(()=>({id:crypto.randomUUID(),date:localToday(),amount:'',note:''}));
  const {start,end}=period==='custom'?custom:dateRange(period,anchor);
  const valid=Boolean(start&&end&&end>=start&&parse(end)-parse(start)<=366*86400000);
  const goal=Number(target)>0?Number(target):null;

  useEffect(()=>{
    let active=true;
    db.from('finance_preferences_327').select('report_view,report_period,sales_target').eq('user_id',userId).maybeSingle()
      .then(({data,error})=>{
        if(!active)return;
        if(error)setNotice('โหลดการตั้งค่าบัญชีไม่สำเร็จ');
        if(data){setView(data.report_view);setPeriod(data.report_period);setTarget(String(data.sales_target??''));}
        setPreferencesReady(true);
      });
    return()=>{active=false;};
  },[db,userId]);

  useEffect(()=>{
    if(!preferencesReady||!valid)return;
    let active=true;
    setLoading(true);setReportError('');setAudit(null);setAuditError('');
    db.rpc('shop_finance_report_327',{p_start:start,p_end:end}).then(({data,error})=>{
      if(!active)return;
      if(error){setReport(null);setReportError(error.message);}
      else setReport({start,end,data,showCosts:features?.show_costs});
      setLoading(false);
    });
    return()=>{active=false;};
  },[db,start,end,valid,refresh,preferencesReady,features?.show_costs]);

  async function savePreferences(){
    setSaving(true);setNotice('');
    try{
      const {error}=await db.from('finance_preferences_327').upsert({
        user_id:userId,report_view:view,report_period:period,...(features?.sales_goals?{sales_target:goal}:{})
      });
      if(error)throw error;
      setNotice('บันทึกการตั้งค่าสำหรับบัญชีนี้แล้ว');
    }catch(error){setNotice(error.message);}
    finally{setSaving(false);}
  }
  function changeView(value){
    setView(value);
    try{localStorage.setItem('finance-view-'+userId,value);}catch{}
  }
  async function saveIncome(event){
    event.preventDefault();
    if(saving||!income.note.trim()||!(Number(income.amount)>0))return;
    setSaving(true);setNotice('');
    try{
      const {error}=await db.from('finance_other_income_327').upsert({
        id:income.id,income_date:income.date,amount:Number(income.amount),note:income.note.trim()
      },{onConflict:'id',ignoreDuplicates:true});
      if(error)throw error;
      setIncome({id:crypto.randomUUID(),date:income.date,amount:'',note:''});setNotice('บันทึกรายรับอื่นแล้ว');
      setRefresh(value=>value+1);
    }catch(error){setNotice(error.message);}
    finally{setSaving(false);}
  }
  async function loadAudit(){
    setAuditBusy(true);setAudit(null);setAuditError('');
    try{
      const {data,error}=await db.rpc('pos_finance_reconciliation',{p_start:start,p_end:end});
      if(error)throw error;
      setAudit({start,end,data,showCosts:features?.show_costs});
    }catch(error){setAuditError(error.message);}
    finally{setAuditBusy(false);}
  }
  const data=valid && report?.start===start && report?.end===end && report.showCosts===features?.show_costs ?report.data:null;
  const model=data&&view?reportModel(data,period,view,goal):null;
  const table=model?visibleFinanceTable(model.table,view,features?.show_costs,features?.sales_goals):null;
  const recent=data?visibleFinanceTable([orderColumns,data.orders.slice(-10).reverse().map(orderRow)],'orders',features?.show_costs,true):null;
  const auditData=audit?.start===start&&audit?.end===end&&audit.showCosts===features?.show_costs?audit.data:null;
  async function exportReport(format){
    try{
      const [columns,rows]=table;
      await exportFinance(format,'finance-'+view+'-'+start+'_'+end,columns.map(c=>c.label),rows);
    }catch(error){setNotice('ส่งออกไม่สำเร็จ '+error.message);}
  }

  if(!view)return <p>ร้านปิดการแสดงรายงานทุกแบบ</p>;
  return <section className="finance-panel">
    <h2>รายงานการเงิน</h2>
    <div className="finance-controls">
      <label>ช่วงเวลา<select value={period} onChange={event=>setPeriod(event.target.value)}>
        {Object.entries(periods).map(([value,label])=><option key={value} value={value}>{label}</option>)}
      </select></label>
      {period==='custom'?<>
        <label>จาก<input type="date" value={custom.start} onChange={event=>setCustom(old=>({...old,start:event.target.value}))}/></label>
        <label>ถึง<input type="date" value={custom.end} onChange={event=>setCustom(old=>({...old,end:event.target.value}))}/></label>
      </>:<label>วันที่อ้างอิง<input type="date" value={anchor} onChange={event=>setAnchor(event.target.value)}/></label>}
      <label>รูปแบบรายงาน<select value={view} onChange={event=>changeView(event.target.value)}>
        {available.map(([value,label])=><option key={value} value={value}>{label}</option>)}
      </select></label>
      <button type="button" disabled={saving||!preferencesReady} onClick={savePreferences}>บันทึกเป็นค่าเริ่มต้นของบัญชี</button>
    </div>
    <div className="finance-controls">
      <button hidden={!features?.expenses_enabled} type="button" onClick={onExpenses}>บันทึกรายจ่าย / ตั้งหมวดหมู่</button>
      <button type="button" disabled={!valid||loading} onClick={()=>setRefresh(value=>value+1)}>โหลดใหม่</button>
      <button type="button" disabled={!model||loading} onClick={()=>exportReport('xlsx')}>ส่งออก Excel</button>
      <button type="button" disabled={!model||loading} onClick={()=>exportReport('csv')}>ส่งออก CSV</button>
    </div>
    <details className="finance-section">
      <summary>บันทึกรายรับอื่น</summary>
      <p>ใช้สำหรับรายรับนอกเหนือจากยอดขาย ระบบดึงยอดขายจากออเดอร์ให้โดยอัตโนมัติ</p>
      <form className="finance-controls" onSubmit={saveIncome}>
        <label>วันที่<input type="date" required value={income.date} onChange={event=>setIncome({...income,date:event.target.value})}/></label>
        <label>จำนวนเงิน<input type="number" required min="0.01" max="999999999999.99" step="0.01" value={income.amount} onChange={event=>setIncome({...income,amount:event.target.value})}/></label>
        <label>ที่มารายรับ<input required maxLength={300} value={income.note} onChange={event=>setIncome({...income,note:event.target.value})}/></label>
        <button disabled={saving}>บันทึกรายรับอื่น</button>
      </form>
    </details>
    {features?.show_costs&&<UnitCosts db={db}/>}
    <details className="finance-section">
      <summary>ตรวจสอบยอดรับเงิน POS</summary>
      <button type="button" disabled={!valid||auditBusy} onClick={loadAudit}>ตรวจสอบยอด POS</button>
      {auditError&&<p role="alert">{auditError}</p>}
      {auditData&&<>
        <p>จำนวนใบรับเงิน {auditData.receipts} · เงินสด {amount(auditData.cash)} · PromptPay {amount(auditData.promptpay)}</p>
        {features?.show_costs&&<><p>ต้นทุนที่บันทึก {amount(auditData.recorded_cost)} · ต้นทุนไม่ครบ {auditData.incomplete_cost} บิล · ขาดข้อมูลต้นทุน {auditData.missing_snapshot} บิล · ยอดหรือสถานะไม่ตรง {auditData.exceptions} บิล</p>
        <p>กำไรขั้นต้น {Number(auditData.incomplete_cost)===0&&Number(auditData.exceptions)===0?amount(Number(auditData.cash)+Number(auditData.promptpay)-Number(auditData.recorded_cost)):'ยังสรุปไม่ได้'}</p></>}
      </>}
    </details>
    {notice&&<p role="status">{notice}</p>}
    {!valid&&<p role="alert">เลือกช่วงวันที่ให้ถูกต้องและไม่เกิน 367 วัน</p>}
    {valid&&reportError&&<p role="alert">{reportError}</p>}
    {valid&&loading&&<p role="status">กำลังโหลดรายงาน…</p>}
    {model&&!loading&&<>
      <h3>{modes[view]}</h3>
      <p>{start} ถึง {end} · {model.totals.orders} ออเดอร์ที่รับเงินแล้ว · เวลาไทย</p>
      {features?.show_costs&&<p className="sub">{scopeLabel}</p>}
      {features?.show_costs&&(model.totals.incomplete>0||model.totals.incomplete_full>0)&&<p className="finance-warning" role="status">
        {model.totals.incomplete>0&&<>มี {model.totals.incomplete} ออเดอร์ที่ต้นทุนในขอบเขตรายงานไม่ครบ กำไรในช่วงที่เกี่ยวข้องจะแสดงว่ายังไม่ทราบ<br/></>}
        {model.totals.incomplete_full>0&&<>กำไรตามต้นทุนที่บันทึกอาจยังขาดค่าน้ำซุป น้ำจิ้ม หรือบรรจุภัณฑ์ที่ร้านยังไม่ได้ผูกต้นทุน</>}
      </p>}
      {data.orders.some(row=>row.legacy_date)&&<p className="sub">ออเดอร์เก่าที่ไม่มีเวลารับเงินใช้วันที่สร้างออเดอร์</p>}
      {data.orders.some(row=>row.receipt_mismatch)&&<p className="finance-warning">พบยอดใบรับเงิน POS ต่างจากยอดออเดอร์ ใช้ยอดออเดอร์ในรายงาน กรุณาตรวจสอบยอด POS</p>}
      {view==='chart'?<Chart rows={model.daily}/>:view==='calendar'?<Calendar rows={data.daily}/>:<>
        {view==='target'&&<>
          <label hidden={!features?.sales_goals}>เป้าหมายยอดขายสำหรับช่วงที่เลือก (บาท)<input type="number" min="0.01" max="999999999999.99" step="0.01" value={target} onChange={event=>setTarget(event.target.value)}/></label>
          <p hidden={!features?.show_costs}>{model.totals.unclassified>0?'ระบุรายจ่ายคงที่หรือผันแปรให้ครบทุกรายการก่อนคำนวณจุดคุ้มทุน':model.totals.incomplete>0?'ต้องมีต้นทุนขายครบก่อนคำนวณจุดคุ้มทุน':model.margin==null?'ยังไม่มีข้อมูลยอดขายสำหรับคำนวณจุดคุ้มทุน':model.margin<=0?'ส่วนเกินจากการขายไม่เป็นบวก จึงยังไม่มีจุดคุ้มทุนในอัตราปัจจุบัน':'ใช้รายจ่ายคงที่หารด้วยอัตราส่วนเกินจากยอดขายตามต้นทุนที่บันทึก'}</p>
        </>}
        {view==='loss'&&<p>แสดงรายการที่พบราคาขายต่ำกว่าต้นทุนต่อหน่วย ณ เวลาขาย รายการที่ขาดต้นทุนตรวจสอบได้ในรายงานสินค้าและวัตถุดิบ</p>}
        {view==='dashboard'?<>
          <div className="finance-kpis">{table[1].map(([label,value])=><div key={label}><span>{label}</span><b className={value<0?'finance-negative':''}>{amount(value)}</b></div>)}</div>
          {features?.show_costs&&<><h4>แนวโน้มกำไร–ขาดทุน</h4><Chart rows={model.daily}/></>}
          <h4>รายการขายล่าสุด</h4><Table columns={recent[0]} rows={recent[1]}/>
        </>:<Table columns={table[0]} rows={table[1]}/>}
      </>}
    </>}
  </section>;
}
