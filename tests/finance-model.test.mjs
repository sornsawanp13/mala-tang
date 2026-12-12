import test from 'node:test';
import assert from 'node:assert/strict';
import {dateRange,reportModel,orderRow,orderColumns,visibleFinanceTable} from '../src/financeModel.js';

const data={
  daily:[{date:'2026-11-30',sales:15,recorded_cost:3,orders:1,pos_sales:15},
    {date:'2026-12-01',sales:110,recorded_cost:17,orders:1,online_sales:110,
      other_income:5,expenses:12,fixed:10,variable:2}],
  orders:[{number:'QA-1',date:'2026-11-30',channel:'pos',revenue:15,recorded_cost:3,gross_profit:12},
    {number:'QA-2',date:'2026-12-01',channel:'online',revenue:110,recorded_cost:17,gross_profit:93}],
  items:[{name:'QA',kind:'product',unit:'ชิ้น',quantity:1,revenue:1,recorded_cost:3,gross_profit:-2,incomplete:0,loss_lines:1}],
  expenses:[{date:'2026-12-01',category:'QA',amount:10},{date:'2026-12-01',category:'QA',amount:2}],
  income:[{date:'2026-12-01',amount:5}]
};
const periods={day:['2026-12-01','2026-12-01'],week:['2026-11-30','2026-12-06'],
  month:['2026-12-01','2026-12-31'],year:['2026-01-01','2026-12-31'],custom:['2026-11-30','2026-12-01']};
for(const [period,[start,end]] of Object.entries(periods)){
  test('Finance views for '+period,()=>{
    if(period!=='custom')assert.deepEqual(dateRange(period,'2026-12-01'),{start,end});
    const rows={...data};
    for(const key of ['daily','orders','income','expenses'])rows[key]=data[key].filter(x=>x.date>=start && x.date<=end);
    const both=rows.orders.length===2;
    const sales=both?125:110,cost=both?20:17,net=sales-cost+5-12;
    const view=name=>reportModel(rows,period,name,150).table[1];
    assert.equal(view('summary').at(-1)[1],net);
    for(const name of ['chart','calendar'])assert.equal(view(name).reduce((a,x)=>a+x[5],0),net);
    assert.equal(view('ledger').reduce((a,x)=>a+x[4]-x[5],0),sales+5-12);
    assert.deepEqual(view('product')[0].slice(3),[1,1,3,-2,0,1]);
    assert.deepEqual(view('expense'),[['QA',12]]);
    assert.equal(view('target').at(-1)[1],Math.ceil(10/( (sales-cost-2)/sales)*100)/100);
    assert.equal(view('orders').reduce((a,x)=>a+x[6],0),sales-cost);
    assert.equal(view('loss')[0][6],-2);
    assert.deepEqual(view('dashboard').slice(-3).map(x=>x[1]),[both?15:0,110,sales/rows.orders.length]);
  });
}
test('Incomplete costs suppress profit and break-even',()=>{
  const unknown={...data,daily:[{...data.daily[1],incomplete:1}]};
  assert.equal(reportModel(unknown,'day','summary',null).totals.net,null);
  assert.equal(reportModel(unknown,'day','target',null).table[1].at(-1)[1],null);
});

test('Incomplete historical orders retain sales, mask zero placeholders and protect cost status',()=>{
  const legacy={...data.orders[0], costs_ready:false, recorded_cost:0, gross_profit:null};
  const row=orderRow(legacy);
  assert.deepEqual(row.slice(4),[15,null,null,'ต้นทุนไม่ครบ']);
  assert.deepEqual(orderRow({...legacy,recorded_cost:3}).slice(5),[3,null,'ต้นทุนไม่ครบ']);
  assert.deepEqual(orderRow({...legacy,costs_ready:true,gross_profit:15}).slice(5),[0,15,'ครบตามขอบเขตรายงาน']);
  assert.deepEqual(visibleFinanceTable([orderColumns,[row]],'orders',false,true)[1],[row.slice(0,5)]);
});

test('hidden costs and sales goals are omitted from the report and export table', async()=>{
  const {visibleFinanceTable}=await import('../src/financeModel.js');
  const metrics=[[{label:'รายการ'},{label:'ยอด'}],[['ยอดขาย',50],['ต้นทุนขายที่บันทึก',10],['กำไรขั้นต้น',40],['เป้าหมายยอดขาย',100]]];
  assert.deepEqual(visibleFinanceTable(metrics,'target',false,false)[1],[['ยอดขาย',50]]);
  const orders=[[{label:'ออเดอร์'},{label:'กำไรขั้นต้น'},{label:'ยอดขาย'}],[['MT-QA',40,50]]];
  assert.deepEqual(visibleFinanceTable(orders,'orders',false,true)[1],[['MT-QA',50]]);
});
