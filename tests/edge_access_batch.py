"""Read-only boundary tests for mala-tang-test. No file or order is submitted."""
from concurrent.futures import ThreadPoolExecutor
from live_role_batch import request, rpc

def check_edge(case):
    name, expected = case
    code,_ = request('/functions/v1/'+name,{})
    assert code==expected,(name,code)
    return (name,code)

def check_rpc(case):
    name, args = case
    code,value=rpc(None,name,args)
    assert code==401 and value.get('code')=='42501',(name,code)
    return (name,code)

if __name__=='__main__':
    edges=[('upload-payment-slip',415), ('send-chat-image',415), ('get-chat-image-url',400),
           ('staff-accounts',401), ('create-order-326',400)]
    calls=[('get_my_staff_account',{}), ('insert_customer_order_326',{'p_payload':{}}),
           ('complete_paid_order',{'p_order_id':None}),
           ('send_customer_chat_image',dict(p_order_id=None,p_tracking_token=None,p_message=None,p_image_path=None))]
    with ThreadPoolExecutor(3) as workers:
        for name,code in workers.map(check_edge,edges):
            print(name,code,flush=True)
        for name,code in workers.map(check_rpc,calls):
            print(name,code,flush=True)

