"""Run only with the shop's temporary test users. No orders or users are created."""
import json
import os
import re
import secrets
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from checkout_retry_browser import API, PREVIEW, forward

assert API == 'https://wtmzmlwoislumwxrffuj.supabase.co'
assert PREVIEW == 'https://test-order-system.mala-tang.pages.dev'
source = (Path(__file__).parents[1] / 'src/testBackend.js').read_text()
key = re.search(r"PUBLISHABLE_KEY = '([^']+)'", source)[1]
accounts = {'ownerA':'qa-owner-1211-0', 'ownerB':'qa-owner-1211-1',
            'pos':'qa329-mxhk5szq','kitchen':'qa329-mxhk5szq','delivery':'qa329-mxhk5szq'}


def request(path, payload=None, token=None):
    headers = {'apikey':key, 'origin':PREVIEW, 'content-type':'application/json',
               'user-agent':'MalaTang-QA/1.0'}
    if token:
        headers['authorization'] = 'Bearer ' + token
    body = json.dumps(payload).encode() if payload is not None else None
    status, mime, data = forward(API + path, 'POST' if body else 'GET', headers, body)
    return status, json.loads(data) if data and mime=='application/json' else None


def login(role):
    username = accounts[role]
    password = json.loads(Path(os.environ['QA_ACCOUNTS']).read_text())[username]
    status, result = request('/auth/v1/token?grant_type=password',
                             dict(email=username+'@staff.invalid', password=password))
    if status != 200:
        raise RuntimeError((role, 'auth', status, (result or {}).get('error_code')))
    return result['access_token']


def rpc(token, name, args=None):
    return request('/rest/v1/rpc/'+name, args or {}, token)


def check_role(role):
    owner = role.startswith('owner')
    token = login(role)
    try:
        status, me = rpc(token, 'get_my_staff_account')
        assert status==200 and me['username']==accounts[role] and me['is_active']
        assert me['role']==('owner' if owner else 'staff')
        period = dict(p_start='2026-12-11',p_end='2026-12-11')
        tests = [
            ('shop_finance_report_327',period,owner),
            ('inventory_history_328',period,owner),
            ('list_staff_accounts',{},owner),
            ('pos_list_pickup_orders',{},owner or role=='pos'),
        ]
        checks = {}
        def probe(test):
            name, args, allowed = test
            code, value = rpc(token,name,args)
            if allowed:
                ok = code==200 and isinstance(value,(list,dict))
            else:
                ok = code in (400,403) and (value or {}).get('code') in ('42501','P0001')
            return name,code,ok
        def permission(name):
            code,value = rpc(token,'has_permission',dict(permission_name=name))
            expected = owner or name in {'pos':['collect_pos_payments'],'kitchen':['view_orders','manage_orders'],
                                        'delivery':['deliver_orders']}.get(role,[])
            return name,code,code==200 and value is expected
        def private_table(name):
            code,rows = request('/rest/v1/'+name+'?select=*&limit=1',token=token)
            ok = code==200 and isinstance(rows,list) and len(rows)==1 if owner else (
                (code==200 and rows==[]) or code==403)
            return name,code,ok
        def bucket(pair):
            name, number = pair
            code,rows = request('/storage/v1/object/list/'+name,
                                dict(prefix=number+'/',limit=1,offset=0),token)
            ok = code==200 and isinstance(rows,list) and bool(rows)==owner
            return name,code,ok
        with ThreadPoolExecutor(4) as pool:
            jobs = [pool.submit(probe,t) for t in tests]
            jobs += [pool.submit(permission,p) for p in ('collect_pos_payments','manage_orders','deliver_orders','view_orders')]
            jobs += [pool.submit(private_table,t) for t in ('order_cost_snapshots','inventory_costs')]
            jobs += [pool.submit(bucket,t) for t in [('payment-slips','575d5ef8-1fc9-4946-8c8d-617927ea095c'),
                                                    ('delivery-proofs','8e3a617a-8d8e-4d2c-8898-e9b1484db5cd')]]
            for job in jobs:
                name,code,ok=job.result()
                checks[name]=(code,ok)
        # Invalid empty username must not create a user, even for an owner.
        code,body=request('/functions/v1/staff-accounts',
                          dict(action='create',username='',password=secrets.token_urlsafe(18)),token)
        checks['staff-accounts']=(code,code==(400 if owner else 403) and (body or {}).get('success') is False)
        print(role, 'passed',sum(ok for code,ok in checks.values()),'of',len(checks),
              'failures',{k:v[0] for k,v in checks.items() if not v[1]},flush=True)
        assert all(ok for code,ok in checks.values())
    finally:
        code,_=request('/auth/v1/logout?scope=local',{},token)
        assert code==204, ('logout',code)


if __name__=='__main__':
    with ThreadPoolExecutor(2) as pool:
        list(pool.map(check_role,sys.argv[1:]))

