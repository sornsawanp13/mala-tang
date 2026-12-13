"""Read-only quotes and missing-order denials for the remaining customer RPCs.
Run against the isolated QA catalog. No real order ID or tracking token is used.
"""
from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4
import os
import sys
import httpx
from live_role_batch import API, PREVIEW, key

def build(client):
    res=client.get('/rest/v1/ingredients',params={'select':'id,price_per_100g,weight_options','is_available':'eq.true','limit':1})
    res.raise_for_status()
    veg=res.json()[0]
    weight=veg['weight_options'][0]
    raw=round(weight*float(veg['price_per_100g'])/100,2)
    items=[dict(ingredient_id=veg['id'],weight_grams=weight)]
    payload={'bowls':[dict(cooking_method='dry',items=items,sauces=[])]}
    order=dict(p_order_id=None,p_tracking_token=None)
    quote=dict(p_code=None,p_channel='online',p_subtotal=raw,p_weight_grams=weight,p_delivery_fee=0,p_customer_phone=None)
    cases=[]
    def add(name,args,check):cases.append((name,args,check))
    def denied(status,data):
        return (status in (400,403,404) and isinstance(data,dict) and data.get('code') in ('P0001','42501','P0326')) or (
            status in (200,204) and (data is None or data is False or data==[] or isinstance(data,dict) and data.get('success') is False))
    def nothing(status,data):return status in (200,204) and data is None
    def value(expected):return lambda status,data:status==200 and data==expected
    def field(k,v):return lambda status,data:status==200 and isinstance(data,dict) and data.get(k)==v
    add('read_pos_display',dict(p_id=None),nothing)
    add('read_order_slip_mode',order,nothing)
    add('read_active_promotions',dict(p_channel='online'),lambda s,d:s==200 and isinstance(d,list))
    add('read_delivery_zone_quote',dict(p_latitude=13.75,p_longitude=100.5),lambda s,d:s==200 and isinstance(d.get('serviceable'),bool))
    for name in ['track_order','track_customer_order_326','prepare_accepted_payment','prepare_cod_payment','retry_cod_payment','list_customer_chat_messages']:
        add(name,order,denied)
    add('send_customer_chat_message',dict(order,p_message='QA'),denied)
    add('cancel_customer_order',dict(order,p_reason='QA'),denied)
    for name in ['submit_order_review','submit_delivery_review','submit_verified_order_review']:
        args=dict(order,p_rating=5,p_comment='QA')
        if name=='submit_verified_order_review':args['p_delivery_rating']=None
        add(name,args,denied)
    add('calculate_bowl_food_total',dict(p_items=items),field('total_amount',raw))
    add('calculate_bowl_sauce_total',dict(p_sauces=[]),field('sauce_amount',0))
    add('calculate_multi_bowl_food_total',dict(p_payload=payload),field('food_amount',raw))
    add('calculate_multi_bowl_total',dict(p_payload=payload),field('total_amount',raw))
    add('calculate_custom_sauce_total',dict(p_ingredients=[]),denied)
    add('calculate_recipe_sauce_total',dict(p_recipe_id=None),denied)
    add('get_sauce_cup_price',dict(p_cup_number=1,p_old_price=0),lambda s,d:s==200 and isinstance(d,(int,float)) and d>=0)
    # Legacy lookup needs a code. The cart RPC rejects a disabled master.
    flags=client.post('/rest/v1/rpc/read_shop_features',json={})
    flags.raise_for_status()
    enabled=flags.json()['promotions_enabled']
    add('quote_promotion',quote,field('valid',False))
    add('quote_promotion_cart_329',dict(quote,p_products=[]),field('net_amount',raw) if enabled else field('valid',False))
    add('valid_sauce_cup_prices',dict(p_prices=[1],p_max_cups=1),value(True))
    # An anonymous caller cannot read the staff catalog used by this invoker.
    add('valid_staff_permissions',dict(p_permissions={'view_orders':True}),value(False))
    add('valid_staff_username',dict(p_username='QA'),value(False))
    add('validate_bowl_soup',dict(p_cooking_method='soup',p_soup_name=None),denied)
    add('validate_bowl_spice',dict(p_method=None,p_soup=None,p_spice=None),denied)
    add('validate_customer_details',dict(p_payload={'customer_name':'QA','customer_phone':'0000000000','fulfillment_type':'pickup'}),nothing)
    add('validate_multi_bowl_payload',dict(p_payload=payload),value(True))
    ref=str(uuid4())
    add('validate_order_request_key',dict(p_request_key=ref),value(ref))
    return cases

def run(case):
    name,body,check=case
    res=client.post('/rest/v1/rpc/'+name,json=body)
    data=res.json() if res.content else None
    return name,res.status_code,check(res.status_code,data),data.get('code') if isinstance(data,dict) and res.status_code>=400 else type(data).__name__

if __name__=='__main__':
    assert API=='https://wtmzmlwoislumwxrffuj.supabase.co'
    headers={'apikey':key,'origin':PREVIEW,'user-agent':'MalaTang-QA/1.0'}
    with httpx.Client(base_url=API,headers=headers,proxy=os.environ.get('HTTPS_PROXY'),timeout=30) as client:
        cases=build(client)
        if len(sys.argv)>1:cases=[case for case in cases if case[0] in sys.argv[1:]]
        assert cases
        with ThreadPoolExecutor(4) as pool:results=list(pool.map(run,cases))
    errors=[r for r in results if not r[2]]
    print('Customer RPC',len(results)-len(errors),'of',len(results),'other results',errors)
    assert not errors
