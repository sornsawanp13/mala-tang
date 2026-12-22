const iso = date => date.toISOString().slice(0,10);
const parse = date => new Date(date+'T00:00:00Z');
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
const orderColumns=[column('ออเดอร์'),column('วันที่รับเงิน'),column('ช่องทาง'),column('วิธีชำระ'),column('ยอดขาย',true),column('ต้นทุนที่บันทึก',true),column('กำไรขั้นต้นตามต้นทุนที่บันทึก',true),column('สถานะต้นทุน')];
function orderRow(row) {
  const incomplete = row.costs_ready === false || row.recorded_cost == null || row.gross_profit == null;
  const method = ({cash:'เงินสด',promptpay:'PromptPay'})[row.payment_method] || 'ไม่ระบุ';
  return [
    row.number, row.date, row.channel==='pos'?'รับเงินผ่าน POS':'ออนไลน์', method, num(row.revenue),
    incomplete && Number(row.recorded_cost)===0 ? null : num(row.recorded_cost),
    incomplete ? null : num(row.gross_profit),
    incomplete ? 'ต้นทุนไม่ครบ' : 'ครบตามขอบเขตรายงาน'
  ];
}
const itemColumns=[column('รายการ'),column('ประเภท'),column('หน่วย'),column('ปริมาณขาย'),column('ยอดขาย',true),column('ต้นทุนที่บันทึก',true),column('กำไรขั้นต้น',true),column('บรรทัดที่ต้นทุนไม่ครบ'),column('บรรทัดที่ขายขาดทุน')];
const itemRow = row => [row.name,row.kind==='product'?'สินค้า':'วัตถุดิบ',row.unit,num(row.quantity),num(row.revenue),num(row.recorded_cost),num(row.gross_profit),num(row.incomplete),num(row.loss_lines)];
const metricsColumns=[column('รายการ'),column('ยอด',true)];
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

export {dateRange,orderColumns,orderRow,parse,reportModel};


export function visibleFinanceTable(table, view, costs, goals) {
  const [columns, originalRows]=table;
  const sensitive=label=>/ต้นทุน|กำไร|ขาดทุน|จุดคุ้มทุน/.test(label);
  const indices=columns.map((_,i)=>i).filter(i=>costs||!sensitive(columns[i].label));
  const metrics=['target','summary','dashboard'].includes(view);
  const rows=originalRows.filter(row=>(!metrics||costs||!sensitive(row[0]))&&(view!=='target'||goals||!row[0].includes('เป้าหมาย')));
  return [indices.map(i=>columns[i]),rows.map(row=>indices.map(i=>row[i]))];
}
