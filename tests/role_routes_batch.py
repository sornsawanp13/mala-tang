"""Read and denial checks for the isolated shop QA roles. No payment or order writes.
Use the same external QA_ACCOUNTS file and role assignments as live_role_batch.
Do not write response bodies, credentials or tokens to logs.
"""
from concurrent.futures import ThreadPoolExecutor
import sys
import secrets
import os
import httpx
from live_role_batch import login, request, accounts, API, PREVIEW, key
from public_visibility_batch import TABLES, PUBLIC

PERMISSIONS={'pos':{'collect_pos_payments'},'kitchen':{'manage_orders','view_orders'},'delivery':{'deliver_orders'}}
PRIVATE={'orders','order_items','order_bowls','order_product_items','order_sauces'}
VISIBLE={'pos':{'pos_receipts','pos_qr_sales','pos_shifts'},'kitchen':PRIVATE,'delivery':PRIVATE|{'delivery_proofs'}}
DATES={'p_start':'2026-12-01','p_end':'2026-12-05'}
STAFF_READS=['inventory_history_328','shop_finance_report_327','shop_finance_daily','shop_finance_summary',
             'shop_order_profit','shop_order_profit_326','pos_finance_reconciliation']
EDGES={'create-order-326':400,'send-chat-image':415,'upload-payment-slip':415,'get-chat-image-url':400}
HELPERS=['can_access_delivery_order','can_upload_delivery_proof','has_delivery_proof']
def run(role):
    assert role in {*accounts,'anon'}
    owner=role.startswith('owner')
    token=login(role) if role!='anon' else None
    denied=lambda s,d:s in (401,403) and isinstance(d,dict) and d.get('code')=='42501'
    guard=lambda s,d:denied(s,d) or (s==400 and isinstance(d,dict) and d.get('code')=='P0001')
    ok=lambda s,d:s==200
    rows=lambda s,d:s==200 and isinstance(d,list)
    empty=lambda s,d:denied(s,d) or (rows(s,d) and not d)
    checks=[]
    def rpc(name,args,expect):
        checks.append(('rpc',name,'/rest/v1/rpc/'+name,args,expect))
    def table(name,query,expect):
        checks.append(('table',name,'/rest/v1/'+name+'?select='+query+'&limit=1',None,expect))
    def match(value):return lambda s,d:s==200 and d is value
    for spec in TABLES:
        name,col=spec.split()
        allowed=owner or name in PUBLIC or (role!='anon' and name=='admin_users') or name in VISIBLE.get(role,set())
        if name in {'staff_login_limits','order_request_limits','staff_session_revocations','order_v5_requests',
                    'pos_qr_sales','pos_display_sessions'}:
            table(name,col,denied)
            continue
        table(name,col,(lambda s,d:rows(s,d) or denied(s,d)) if allowed and name not in PUBLIC else rows if allowed else empty)
    table('shop_settings','promptpay_id',denied)
    table('shop_settings','promptpay_qr_url',denied)
    table('inventory_resources','cost_per_base_unit',denied)
    table('shop_settings','id,shop_name,logo_url,price_per_100g,delivery_fee,require_delivery_proof,chat_after_close_hours,chat_enabled,reviews_enabled,promotions_enabled,promotion_stacking_enabled,opening_hours,store_theme,print_settings',lambda s,d:rows(s,d) and len(d)==1)
    if role=='anon':table('ingredients','stock_grams',denied)
    for name in STAFF_READS+['inventory_low_stock','list_staff_accounts','visible_inventory_328']:
        expect=ok if owner else guard
        if name=='shop_finance_report_327' and owner:
            def expect(s,d):
                if not s==200 or not isinstance(d,dict):return False
                return all('recorded_cost' in b and 'gross_profit' in b and b['gross_profit'] is None
                           for b in d['orders'] if b.get('costs_ready') is False)
        rpc(name,DATES if name in STAFF_READS else {},expect)
    rpc('pos_list_pickup_orders',{},ok if owner or role=='pos' else guard)
    rpc('pos_print_receipts',{},(rows if owner or role=='pos' else empty))
    rpc('read_shop_features',{},lambda s,d:s==200 and isinstance(d,dict) and len(d)==70)
    rpc('read_payment_channels',{},lambda s,d:s==200 and set(d)=={'cash_enabled','qr_enabled','pos_qr_enabled'})
    rpc('read_customer_catalog_326',{},lambda s,d:s==200 and 'weight_prices' in d)
    for name in ['read_customer_signage','list_public_order_reviews']:rpc(name,{},ok)
    for name in ['is_admin','can_manage_staff','is_staff_account_ready']:
        rpc(name,{},match(owner or name=='is_staff_account_ready') if token else denied)
    for name in HELPERS:
        rpc(name,{'p_order_id':None},match(False) if token else denied)
    rpc('staff_session_allowed',{'p_session_id':None,'p_user_id':None},denied)
    rpc('get_my_staff_account',{},(lambda s,d:s==200 and d['username']==accounts[role] and d['is_active']) if token else denied)
    for permission in ['collect_pos_payments','manage_orders','view_orders','deliver_orders']:
        rpc('has_permission',{'permission_name':permission},match(owner or permission in PERMISSIONS.get(role,set())) if token else denied)
    for bucket in ['payment-slips','delivery-proofs','chat-images','customer-signage','product-images']:
        checks.append(('storage',bucket,'/storage/v1/object/list/'+bucket,{'prefix':'','limit':1,'offset':0},
          (lambda s,d:rows(s,d) and bool(d)) if owner and bucket in ('payment-slips','delivery-proofs') else
          rows if bucket in ('customer-signage','product-images') else empty))
    for name,status in {**EDGES,'staff-accounts':400 if owner else 403 if token else 401}.items():
        body={'action':'create','username':'','password':secrets.token_urlsafe(18)} if name=='staff-accounts' else {}
        checks.append(('edge',name,'/functions/v1/'+name,body,lambda s,d,status=status:s==status))
    try:
        headers={'apikey':key,'origin':PREVIEW,'user-agent':'MalaTang-QA/1.0'}
        if token:headers['authorization']='Bearer '+token
        def probe(test):
            kind,name,url,body,expect=test
            for attempt in range(2):
                try:
                    response=client.get(url) if body is None else client.post(url,json=body)
                    status=response.status_code
                    data=response.json() if response.content else None
                    if status in [502,503,504] and not attempt:continue
                    return kind,name,status,bool(expect(status,data))
                except (httpx.TransportError,ValueError,TypeError,KeyError):
                    if attempt:return kind,name,0,False
        with httpx.Client(base_url=API,proxy=os.environ.get('HTTPS_PROXY'),headers=headers,timeout=25) as client:
            if token and os.environ.get('QA_BINDINGS')=='1':
                from rpc_binding_cases import extend
                extend(client,checks,role)
            with ThreadPoolExecutor(5) as pool: results=list(pool.map(probe,checks))
        failures=[(k,n,s) for k,n,s,valid in results if not valid]
        print(role,len(results)-len(failures),'of',len(results),{k:sum(i[0]==k for i in results)
             for k in ['table','rpc','edge','storage']},'failures',failures,flush=True)
        return not failures
    finally:
        if token: assert request('/auth/v1/logout?scope=local',{},token)[0]==204
if __name__=='__main__':
    assert len(sys.argv)>1
    if not all([run(role) for role in sys.argv[1:]]):sys.exit(1)
