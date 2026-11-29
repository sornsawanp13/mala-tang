-- Run only against the isolated mala-tang-test project.
-- QA fixtures use clearly marked names and deliberately omit inventory costs
-- and stock quantities so they cannot be mistaken for real shop records.
BEGIN;

INSERT INTO public.shop_settings (id, shop_name, price_per_100g, delivery_fee)
VALUES (1, 'QA TEST ONLY — ร้านทดสอบ', 25, 0)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.sales_configuration
  (id, weighted_sales, product_sales, product_only, mixed_sales, show_images, pos_enabled, customer_display)
VALUES (1, true, true, true, true, true, true, false)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.payment_configuration
  (id, bank_name, promptpay_target, slip_mode, cash_enabled, qr_enabled, sound_enabled)
VALUES (1, '', '', 'none', true, false, false)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.sauce_settings (id)
VALUES (1)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.product_categories (name, sort_order, is_active)
SELECT 'QA TEST ONLY — เครื่องดื่ม', 0, true
WHERE NOT EXISTS (SELECT 1 FROM public.product_categories WHERE name='QA TEST ONLY — เครื่องดื่ม');

INSERT INTO public.products (category_id, name, unit_name, price, stock_quantity, is_available)
SELECT c.id, 'QA TEST ONLY — น้ำเปล่า', 'ขวด', 15, NULL, true
FROM public.product_categories c
WHERE c.name='QA TEST ONLY — เครื่องดื่ม'
  AND NOT EXISTS (SELECT 1 FROM public.products WHERE name='QA TEST ONLY — น้ำเปล่า');

INSERT INTO public.ingredients (name, category, price_per_100g, stock_grams, is_available)
SELECT 'QA TEST ONLY — ผักทดสอบ', 'QA TEST ONLY', 25, NULL, true
WHERE NOT EXISTS (SELECT 1 FROM public.ingredients WHERE name='QA TEST ONLY — ผักทดสอบ');

INSERT INTO public.soups (name, description, is_available, spice_enabled, sort_order)
SELECT 'QA TEST ONLY — ซุปทดสอบ', 'ข้อมูลทดสอบแยกจากร้านจริง', true, true, 0
WHERE NOT EXISTS (SELECT 1 FROM public.soups WHERE name='QA TEST ONLY — ซุปทดสอบ');

COMMIT;
