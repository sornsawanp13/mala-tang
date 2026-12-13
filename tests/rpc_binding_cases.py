"""Extend the role suite to every re-bound RPC. Never submit a valid sale,
file, account or payment. Success paths for mutations run in SQL rollback.
"""
from pathlib import Path
import re
from customer_rpc_batch import build
from private_rpc_batch import ROUTES

EMPTY_OWNER = {
    'confirm_cash_payment', 'confirm_cod_payment', 'manage_order_review', 'mark_order_arrived',
    'review_order_payment', 'staff_username_available', 'start_order_delivery',
    'update_bowl_note', 'update_order_notes',
}
EMPTY_KITCHEN = {'complete_paid_order', 'mark_cod_order_ready', 'mark_order_ready', 'start_paid_order'}
PRIVILEGED = {'change_stock_328', 'link_recipe_catalog_328', 'produce_inventory_lot_328',
              'save_inventory_conversion_328', 'save_shop_features', 'update_inventory_lot_328'}


def extend(client, checks, role):
    migration = next((Path(__file__).resolve().parents[1]/'supabase/migrations').glob('*_isolate_guarded_shop_rpcs.sql'))
    expected = {(fn, 0 if not inputs else len(inputs.split(','))) for fn,inputs in
                re.findall(r"\('public\.([a-z0-9_]+)\(([^)]*)\)', (?:true|false)\)", migration.read_text())}
    assert len(expected) == 96
    seen = {(name,len(args)) for kind,name,_,args,_ in checks if kind == 'rpc'}
    # Both reads use the declared defaults for trailing arguments.
    for sig, full in [(('pos_print_receipts',0),1), (('inventory_history_328',2),4)]:
        if sig in seen:
            seen.add((sig[0],full))
    def add(fn, args, verify):
        sig = fn, len(args)
        if sig in expected - seen:
            checks.append(('rpc',fn,'/rest/v1/rpc/'+fn,args,verify))
            seen.add(sig)

    for name, args, expect in build(client):
        add(name, args, expect)
    owner = role.startswith('owner')
    for spec in [*ROUTES, 'complete_paid_order p_order_id']:
        name,*keys=spec.split()
        args = dict.fromkeys(keys)
        if name=='publish_pos_display':
            args['p_payload']=[]  # Never publish a screen.
        def rejected(status, result, fn=name):
            if (fn=='pos_can_upload_slip' or (fn in EMPTY_OWNER and owner)
                    or (fn in EMPTY_KITCHEN and (owner or role=='kitchen'))
                    or (fn=='publish_pos_display' and (owner or role=='pos'))):
                return status in (200,204) and (result is False or result is None or result==[])
            if not isinstance(result,dict):
                return False
            if fn in PRIVILEGED and not owner:
                return status==403 and result.get('code')=='42501'
            return status==400 and result.get('code')=='P0001'
        add(name,args,rejected)
    assert not expected-seen, sorted(expected-seen)
