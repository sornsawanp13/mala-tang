import React, {useEffect, useState} from 'react';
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
const iso = date => date.toISOString().slice(0,10);
const parse = date => new Date(date+'T00:00:00Z');
const thaiDate = (date, options) => parse(date).toLocaleDateString('th-TH',{...options,timeZone:'UTC'});
const toCents = value => Math.round(Number(value || 0)*100);
const num = value => value == null ? null : Number(value);
const totalsFields = ['sales','expenses','other_income','recorded_cost','orders','incomplete','incomplete_full','online_sales','pos_sales','fixed','variable','unclassified'];

function dateRange(period, anchor) {
  if (!anchor) return {start:'',end:''};
  const date = parse(anchor), y=date.getUTCFullYear(), m=date.getUTCMonth();
  if (period==='week') {
    const offset=(date.getUTCDay()+6)%7;
    date.setUTCDate(date.getUTCDate()-offset);
    const start=iso(date);
    date.setUTCDate(date.getUTCDate()+6);
    return {start,end:iso(date)};
  }
  if (period==='month') return {start:iso(new Date(Date.UTC(y,m,1))),end:iso(new Date(Date.UTC(y,m+1,0)))};
  if (period==='year') return {start:y+'-01-01',end:y+'-12-31'};
  return {start:anchor,end:anchor};
}

function summarize(rows) {
  const values=Object.fromEntries(totalsFields.map(field=>[field,rows.reduce((sum,row)=>sum+toCents(row[field]),0)/100]));
  const gross=toCents(values.sales)-toCents(values.recorded_cost);
  return {...values, income:(toCents(values.sales)+toCents(values.other_income))/100,
    gross:values.incomplete===0 ? gross/100 : null,
    net:values.incomplete===0 ? (gross+toCents(values.other_income)-toCents(values.expenses))/100 : null};
}

const column = (label,money=false) => ({label,money});
const dailyColumns=[column('วันที่ / เดือน'),column('ยอดขาย',true),column('รายรับอื่น',true),column('ต้นทุนที่บันทึก',true),column('รายจ่าย',true),column('กำไร–ขาดทุน',true)];
const dailyRow = (label,row) => [label,row.sales,row.other_income,row.recorded_cost,row.expenses,row.net];
const orderColumns=[column('ออเดอร์'),column('วันที่รับเงิน'),column('ช่องทาง'),column('วิธีชำระ'),column('ยอดขาย',true),column('ต้นทุนที่บันทึก',true),column('กำไรขั้นต้นตามต้นทุนที่บันทึก',true)];
const orderRow = row => [row.number,row.date,row.channel==='pos'?'รับเงินผ่าน POS':'ออนไลน์',({cash:'เงินสด',promptpay:'PromptPay'})[row.payment_method]||'ไม่ระบุ',num(row.revenue),num(row.recorded_cost),num(row.gross_profit)];
const itemColumns=[column('รายการ'),column('ประเภท'),column('หน่วย'),column('ปริมาณขาย'),column('ยอดขาย',true),column('ต้นทุนที่บันทึก',true),column('กำไรขั้นต้น',true),column('บรรทัดที่ต้นทุนไม่ครบ'),column('บรรทัดที่ขายขาดทุน')];
const itemRow = row => [row.name,row.kind==='product'?'สินค้า':'วัตถุดิบ',row.unit,num(row.quantity),num(row.revenue),num(row.recorded_cost),num(row.gross_profit),num(row.incomplete),num(row.loss_lines)];
const metricsColumns=[column('รายการ'),column('ยอด',true)];
const scopeLabel='กำไรคำนวณจากต้นทุนสินค้าต่อหน่วย วัตถุดิบต่อกรัม และต้นทุนคลังผันแปรที่ร้านผูกไว้ ณ เวลาขาย';
const summaryRows=s=>[['ยอดขาย',s.sales],['รายรับอื่น',s.other_income],['รายรับรวม',s.income],['ต้นทุนขายที่บันทึก',s.recorded_cost],['รายจ่าย',s.expenses],['กำไรขั้นต้นตามต้นทุนที่บันทึก',s.gross],['กำไร–ขาดทุนตามต้นทุนที่บันทึก',s.net]];
const periodKey=(row,period)=>period==='year'?row.date.slice(0,7):row.date;
function groupDaily(rows,period){
  const groups=new Map();
  for(const row of rows){
    const key=periodKey(row,period);
    if(!groups.has(key))groups.set(key,[]);
    groups.get(key).push(row);
  }
  return [...groups].map(([key,value])=>({label:key,...summarize(value)}));
}
function reportModel(data,period,view,target) {
  const totals=summarize(data.daily);
  const daily=groupDaily(data.daily,period);
  const expenseTotals=new Map();
  for(const row of data.expenses)expenseTotals.set(row.category,(expenseTotals.get(row.category)||0)+toCents(row.amount));
  const ledger=[
    ...data.orders.map(row=>[row.date,'รายรับจากการขาย',row.channel==='pos'?'POS':'ออนไลน์',row.number,num(row.revenue),null]),
    ...data.income.map(row=>[row.date,'รายรับอื่น','อื่น ๆ',row.note,num(row.amount),null]),
    ...data.expenses.map(row=>[row.date,'รายจ่าย',row.category,row.note,null,num(row.amount)])
  ].sort((a,b)=>b[0].localeCompare(a[0]));
  const contribution=totals.sales-totals.recorded_cost-totals.variable;
  const margin=totals.sales>0&&!totals.incomplete&&!totals.unclassified ? contribution/totals.sales : null;
  const breakeven=margin>0 ? Math.ceil((totals.fixed/margin)*100)/100 : null;
  const targetRows=[['เป้าหมายยอดขาย',target],['ยอดขายจริง',totals.sales],['ยอดขายที่ยังขาดจากเป้าหมาย',target==null?null:Math.max(0,Math.round((target-totals.sales)*100)/100)],['รายจ่ายคงที่',totals.fixed],['รายจ่ายผันแปรนอกต้นทุนขาย',totals.variable],['จุดคุ้มทุนยอดขายตามต้นทุนที่บันทึก',breakeven]];
  const tables={
    summary:[metricsColumns,summaryRows(totals)],
    chart:[dailyColumns,daily.map(row=>dailyRow(row.label,row))],
    calendar:[dailyColumns,data.daily.map(row=>dailyRow(row.date,summarize([row])))],
    ledger:[[column('วันที่'),column('รายการ'),column('หมวด / ช่องทาง'),column('รายละเอียด'),column('รายรับ',true),column('รายจ่าย',true)],ledger],
    product:[itemColumns,data.items.map(itemRow)],
    expense:[[column('หมวดรายจ่าย'),column('ยอดรวม',true)],[...expenseTotals].sort((a,b)=>b[1]-a[1]).map(([name,cents])=>[name,cents/100])],
    target:[metricsColumns,targetRows],
    orders:[orderColumns,data.orders.slice().reverse().map(orderRow)],
    loss:[itemColumns,data.items.filter(row=>Number(row.loss_lines)>0).map(itemRow)],
    dashboard:[metricsColumns,[...summaryRows(totals),['ยอดรับเงินผ่าน POS',totals.pos_sales],['ยอดรับเงินออนไลน์',totals.online_sales],['ยอดขายเฉลี่ยต่อออเดอร์',totals.orders?Math.round(totals.sales/totals.orders*100)/100:null]]]
  };
  return {totals,daily,margin,table:tables[view]};
}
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

export default function FinancePanel({db,userId,onExpenses}) {
  const [view,setView]=useState(()=>{
    try{const saved=localStorage.getItem('finance-view-'+userId);return Object.hasOwn(modes,saved)?saved:'dashboard';}catch{return 'dashboard';}
  });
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
      else setReport({start,end,data});
      setLoading(false);
    });
    return()=>{active=false;};
  },[db,start,end,valid,refresh,preferencesReady]);

  async function savePreferences(){
    setSaving(true);setNotice('');
    try{
      const {error}=await db.from('finance_preferences_327').upsert({
        user_id:userId,report_view:view,report_period:period,sales_target:goal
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
      setAudit({start,end,data});
    }catch(error){setAuditError(error.message);}
    finally{setAuditBusy(false);}
  }
  const data=valid && report?.start===start && report?.end===end ?report.data:null;
  const model=data?reportModel(data,period,view,goal):null;
  const auditData=audit?.start===start&&audit?.end===end?audit.data:null;
  async function exportReport(format){
    try{
      const [columns,rows]=model.table;
      await exportFinance(format,'finance-'+view+'-'+start+'_'+end,columns.map(c=>c.label),rows);
    }catch(error){setNotice('ส่งออกไม่สำเร็จ '+error.message);}
  }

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
        {Object.entries(modes).map(([value,label])=><option key={value} value={value}>{label}</option>)}
      </select></label>
      <button type="button" disabled={saving||!preferencesReady} onClick={savePreferences}>บันทึกเป็นค่าเริ่มต้นของบัญชี</button>
    </div>
    <div className="finance-controls">
      <button type="button" onClick={onExpenses}>บันทึกรายจ่าย / ตั้งหมวดหมู่</button>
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
    <UnitCosts db={db}/>
    <details className="finance-section">
      <summary>ตรวจสอบยอดรับเงิน POS</summary>
      <button type="button" disabled={!valid||auditBusy} onClick={loadAudit}>ตรวจสอบยอด POS</button>
      {auditError&&<p role="alert">{auditError}</p>}
      {auditData&&<>
        <p>จำนวนใบรับเงิน {auditData.receipts} · เงินสด {amount(auditData.cash)} · PromptPay {amount(auditData.promptpay)}</p>
        <p>ต้นทุนที่บันทึก {amount(auditData.recorded_cost)} · ต้นทุนไม่ครบ {auditData.incomplete_cost} บิล · ขาดข้อมูลต้นทุน {auditData.missing_snapshot} บิล · ยอดหรือสถานะไม่ตรง {auditData.exceptions} บิล</p>
        <p>กำไรขั้นต้น {Number(auditData.incomplete_cost)===0&&Number(auditData.exceptions)===0?amount(Number(auditData.cash)+Number(auditData.promptpay)-Number(auditData.recorded_cost)):'ยังสรุปไม่ได้'}</p>
      </>}
    </details>
    {notice&&<p role="status">{notice}</p>}
    {!valid&&<p role="alert">เลือกช่วงวันที่ให้ถูกต้องและไม่เกิน 367 วัน</p>}
    {valid&&reportError&&<p role="alert">{reportError}</p>}
    {valid&&loading&&<p role="status">กำลังโหลดรายงาน…</p>}
    {model&&!loading&&<>
      <h3>{modes[view]}</h3>
      <p>{start} ถึง {end} · {model.totals.orders} ออเดอร์ที่รับเงินแล้ว · เวลาไทย</p>
      <p className="sub">{scopeLabel}</p>
      {(model.totals.incomplete>0||model.totals.incomplete_full>0)&&<p className="finance-warning" role="status">
        {model.totals.incomplete>0&&<>มี {model.totals.incomplete} ออเดอร์ที่ต้นทุนในขอบเขตรายงานไม่ครบ กำไรในช่วงที่เกี่ยวข้องจะแสดงว่ายังไม่ทราบ<br/></>}
        {model.totals.incomplete_full>0&&<>กำไรตามต้นทุนที่บันทึกอาจยังขาดค่าน้ำซุป น้ำจิ้ม หรือบรรจุภัณฑ์ที่ร้านยังไม่ได้ผูกต้นทุน</>}
      </p>}
      {data.orders.some(row=>row.legacy_date)&&<p className="sub">ออเดอร์เก่าที่ไม่มีเวลารับเงินใช้วันที่สร้างออเดอร์</p>}
      {data.orders.some(row=>row.receipt_mismatch)&&<p className="finance-warning">พบยอดใบรับเงิน POS ต่างจากยอดออเดอร์ ใช้ยอดออเดอร์ในรายงาน กรุณาตรวจสอบยอด POS</p>}
      {view==='chart'?<Chart rows={model.daily}/>:view==='calendar'?<Calendar rows={data.daily}/>:<>
        {view==='target'&&<>
          <label>เป้าหมายยอดขายสำหรับช่วงที่เลือก (บาท)<input type="number" min="0.01" max="999999999999.99" step="0.01" value={target} onChange={event=>setTarget(event.target.value)}/></label>
          <p>{model.totals.unclassified>0?'ระบุรายจ่ายคงที่หรือผันแปรให้ครบทุกรายการก่อนคำนวณจุดคุ้มทุน':model.totals.incomplete>0?'ต้องมีต้นทุนขายครบก่อนคำนวณจุดคุ้มทุน':model.margin==null?'ยังไม่มีข้อมูลยอดขายสำหรับคำนวณจุดคุ้มทุน':model.margin<=0?'ส่วนเกินจากการขายไม่เป็นบวก จึงยังไม่มีจุดคุ้มทุนในอัตราปัจจุบัน':'ใช้รายจ่ายคงที่หารด้วยอัตราส่วนเกินจากยอดขายตามต้นทุนที่บันทึก'}</p>
        </>}
        {view==='loss'&&<p>แสดงรายการที่พบราคาขายต่ำกว่าต้นทุนต่อหน่วย ณ เวลาขาย รายการที่ขาดต้นทุนตรวจสอบได้ในรายงานสินค้าและวัตถุดิบ</p>}
        {view==='dashboard'?<>
          <div className="finance-kpis">{model.table[1].map(([label,value])=><div key={label}><span>{label}</span><b className={value<0?'finance-negative':''}>{amount(value)}</b></div>)}</div>
          <h4>แนวโน้มกำไร–ขาดทุน</h4><Chart rows={model.daily}/>
          <h4>รายการขายล่าสุด</h4><Table columns={orderColumns} rows={data.orders.slice(-10).reverse().map(orderRow)}/>
        </>:<Table columns={model.table[0]} rows={model.table[1]}/>}
      </>}
    </>}
  </section>;
}
