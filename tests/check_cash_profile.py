"""Read-only review of the deliberately restricted 334 test shop."""
import json
from pathlib import Path
from live_role_batch import rpc

status,flags=rpc(None,'read_shop_features')
assert status==200 and len(flags)==70
catalog=json.loads((Path(__file__).parents[1]/'src/featureCatalog.json').read_text())
assert len(catalog)==70 and set(flags)=={i['key'] for i in catalog}
off='online_enabled delivery_enabled cod_enabled qr_enabled promotions_enabled coupons_enabled promotion_stacking_enabled auto_print print_receipt print_kitchen customer_display display_qr signage_ads chat_enabled chat_images chat_alerts reviews_enabled review_reply driver_reviews sound_enabled payment_alert status_alert'.split()
assert all(flags[k] is False for k in off)
assert flags['slip_mode']=='none'
assert flags['pos_enabled'] and flags['cash_enabled']
assert rpc(None,'read_payment_channels')==(200,dict(cash_enabled=True,qr_enabled=False,pos_qr_enabled=False))
print('PASS 70 switch keys, cash POS only,',len(off),'off, slip none')
