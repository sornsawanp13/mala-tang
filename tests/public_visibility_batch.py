"""Read-only PostgREST row visibility for the isolated test storefront."""
from concurrent.futures import ThreadPoolExecutor
from live_role_batch import request

PUBLIC = set('checkout_contact_rules ingredients sales_configuration sauce_settings shop_settings soups sauce_ingredients sauce_recipes'.split())
TABLES = """
admin_users user_id
checkout_contact_rules channel
customer_signage id
delivery_proofs id
delivery_distance_rates id
delivery_service_zones id
expense_categories id
finance_other_income_327 id
finance_preferences_327 user_id
ingredients id
inventory_costs id
inventory_lot_allocations_328 movement_kind
inventory_lots_328 id
inventory_preferences_328 user_id
inventory_recipe_parts recipe_id
inventory_recipes id
inventory_resource_movements id
inventory_resources id
inventory_unit_conversions resource_id
inventory_units id
inventory_usage_rules id
order_bowls id
order_chat_messages id
order_cost_snapshots order_id
order_items id
order_product_items id
order_request_limits client_key
order_reviews id
order_sauces id
order_v5_requests request_key
orders id
payment_configuration id
pos_display_sessions id
pos_qr_sales order_id
pos_receipts order_id
pos_shifts id
product_categories id
products id
promotion_change_history id
promotion_redemptions id
promotions id
sales_configuration id
sauce_ingredients id
sauce_recipes id
sauce_settings id
shop_expenses id
shop_settings id
soups id
staff_activity_logs id
staff_login_limits login_key
staff_permission_catalog permission_key
staff_service_reviews id
staff_session_revocations id
staff_view_preferences user_id
stock_movements id
""".strip().splitlines()


def check(spec):
    table, column = spec.split()
    status, rows = request(f'/rest/v1/{table}?select={column}&limit=1')
    if table in PUBLIC:
        assert status==200 and isinstance(rows,list), (table,status)
        return 'catalog'
    if status in (401,403) and isinstance(rows,dict) and rows.get('code')=='42501':
        return 'denied'
    assert status==200 and rows==[], (table,status,'private data not filtered or unexpected response')
    return 'filtered'


if __name__=='__main__':
    with ThreadPoolExecutor(max_workers=4) as workers:
        results=list(workers.map(check,TABLES))
    print('PASS anonymous HTTP', len(results), {k:results.count(k) for k in set(results)})
