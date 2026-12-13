"""Anonymous rejection tests for the remaining private RPC signatures in qa-api-grants.sql.
Run only on the isolated test shop after verifying the SQL deny list.
No token, customer input, account identifier, payment data or order ID is supplied.
"""
import os
from concurrent.futures import ThreadPoolExecutor
import httpx
from live_role_batch import API, PREVIEW, key

ROUTES = """
accept_customer_order p_order_id
assign_delivery_staff p_order_id p_staff_id
change_inventory_stock p_resource_id p_unit_id p_quantity p_kind p_total_cost p_note
change_stock_328 p_kind p_item p_quantity p_movement p_unit p_total_cost p_note p_lot_code p_expires p_lot_id
check_order_rate_limit p_client_key
check_staff_login_limit p_key
complete_driver_order p_order_id
confirm_cash_payment p_order_id
confirm_cod_payment p_order_id
create_customer_order_326 p_payload
create_inventory_resource p_name p_type p_base_unit_id
create_multi_bowl_order p_payload
create_multi_bowl_order_with_upload_token p_payload
create_order_v5 p_payload
create_order_with_sauces p_payload
create_order_with_upload_token p_payload
delivery_zone_fee p_latitude p_longitude
driver_confirm_cash_payment p_order_id
driver_prepare_qr_payment p_order_id
finalize_payment_slip p_order_id p_token p_slip_path
finish_staff_password_change p_user_id
generate_multi_bowl_order_number
issue_order_upload_token p_order_id
link_recipe_catalog_328 p_kind p_item
list_staff_chat_messages p_order_id
manage_order_review p_review_id p_reply p_hidden
mark_cod_order_ready p_order_id
mark_order_arrived p_order_id
mark_order_ready p_order_id
order_cost_mappings_complete_327 p_order_id
pos_attach_slip p_order p_shift
pos_attach_slip p_order p_shift p_path
pos_can_upload_slip p_path
pos_cancel_qr_sale p_order p_shift p_reason p_verified_unpaid
pos_checkout_contact p_shift p_key p_bowls p_products p_received p_expected_total p_payment_method p_promotion_code p_name p_phone
pos_close_shift p_shift p_cash
pos_collect_order p_order p_shift p_received
pos_confirm_qr_sale p_order p_shift p_verified
pos_create_sale p_shift p_key p_bowls p_products p_received p_expected_total
pos_create_sale p_shift p_key p_bowls p_products p_received p_expected_total p_payment_method
pos_create_sale_329 p_shift p_key p_bowls p_products p_received p_expected_total p_payment_method p_promotion_code
pos_open_shift p_cash
pos_pending_qr_sales p_shift
produce_inventory_lot_328 p_recipe p_batches p_lot_code p_expires
produce_inventory_recipe p_recipe_id p_batches
publish_pos_display p_id p_payload
quote_promotion_single_329 p_code p_channel p_subtotal p_weight_grams p_delivery_fee p_customer_phone p_products
receive_inventory_stock p_resource_id p_unit_id p_quantity p_total_cost p_note
record_staff_login p_user_id
register_delivery_proof p_order_id p_storage_path p_note p_latitude p_longitude
register_staff_account p_user_id p_username p_display_name p_permissions p_created_by
reject_customer_order p_order_id p_reason
remove_staff_account p_user_id p_reason
reorder_catalog_categories p_rows
require_staff_password_change p_user_id p_owner_id
resolve_staff_login p_username
review_order_payment p_order_id p_approve
save_inventory_conversion_328 p_kind p_item p_name p_factor
save_inventory_recipe_302 p_recipe_id p_recipe
save_inventory_usage_rule p_resource_id p_usage_type p_base_quantity p_soup_id p_sauce_recipe_id p_sauce_ingredient_id p_product_id p_rule_id p_active
save_shop_features p_old p_new
send_staff_chat_image p_order_id p_message p_image_path
send_staff_chat_message p_order_id p_message
set_delivery_proof_required p_required
set_inventory_rule_active p_rule_id p_active
shop_hours_allow_checkout hours instant
staff_username_available p_username
start_order_delivery p_order_id
start_paid_order p_order_id
update_bowl_note p_bowl_id p_bowl_note
update_driver_status p_order_id p_status
update_inventory_lot_328 p_id p_code p_expires
update_order_notes p_order_id p_order_note p_delivery_note
update_staff_account p_user_id p_username p_display_name p_permissions p_is_active
validate_checkout_contact channel_arg name_arg phone_arg
verify_order_upload_token p_order_id p_token
""".strip().splitlines()

def check(spec):
    name,*args=spec.split()
    response=client.post('/rest/v1/rpc/'+name,json=dict.fromkeys(args))
    code=response.json().get('code') if response.status_code>=400 else None
    return name, len(args), response.status_code, code

if __name__=='__main__':
    assert API=='https://wtmzmlwoislumwxrffuj.supabase.co'
    headers={'apikey':key,'origin':PREVIEW,'user-agent':'MalaTang-QA/1.0'}
    with httpx.Client(base_url=API,headers=headers,proxy=os.environ.get('HTTPS_PROXY'),timeout=30) as client:
        with ThreadPoolExecutor(4) as pool:
            results=list(pool.map(check,ROUTES))
    errors=[x for x in results if x[2:]!=(401,'42501')]
    print('Anonymous RPC denials',len(results)-len(errors),'of',len(results),'other results',errors)
    assert not errors
