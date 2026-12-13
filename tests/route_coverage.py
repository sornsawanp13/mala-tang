"""Offline coverage of names and argument counts only. Never calls the network."""
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch
import io
import re
from contextlib import redirect_stdout
import customer_rpc_batch as customer
import role_routes_batch as roles
import private_rpc_batch as private

root=Path(__file__).resolve().parents[1]
spec=(root/'supabase/test-bootstrap/qa-api-grants.sql').read_text()
expected={(name,int(count)):audience for name,count,audience in
          re.findall(r"\('([a-z0-9_]+)',(\d+),'(customer|internal|authenticated)'\)",spec)}
cases=set()
class Offline:
    def __init__(self,**kwargs):pass
    def __enter__(self):return self
    def __exit__(self,*exc):pass
    def get(self,*args,**kwargs):
        return SimpleNamespace(raise_for_status=lambda:None,json=lambda:[{'id':'qa','weight_options':[100],'price_per_100g':25}],status_code=200,content=b'')
    def post(self,url,json):
        if url.startswith('/rest/v1/rpc/'):
            cases.add((url.split('/')[-1],len(json)))
        return SimpleNamespace(raise_for_status=lambda:None,json=lambda:{'promotions_enabled':False},status_code=200,content=b'')
with patch.object(roles.httpx,'Client',Offline),redirect_stdout(io.StringIO()):
    roles.run('anon')
for name,args,check in customer.build(Offline()):
    cases.add((name,len(args)))
for line in private.ROUTES:
    name,*args=line.split()
    cases.add((name,len(args)))
edge=(root/'tests/edge_access_batch.py').read_text()
for name in ('insert_customer_order_326','complete_paid_order','send_customer_chat_image'):
    assert "('"+name+"'," in edge
    signatures=[pair for pair in expected if pair[0]==name]
    assert len(signatures)==1
    cases.update(signatures)
# A smaller payload can omit defaults, e.g. date-only inventory history.
missing=[]
for name,count in expected:
    matching=[n for fn,n in cases if fn==name]
    if not matching or (sum(k[0]==name for k in expected)>1 and count not in matching):
        missing.append((name,count))
assert not missing, missing
assert not {fn for fn,n in cases} - {fn for fn,n in expected}
print('Declared RPC coverage',len(expected),'signatures across',len({name for name,count in expected}),'names')
print('This measures case coverage, not execution or role-by-role success.')
