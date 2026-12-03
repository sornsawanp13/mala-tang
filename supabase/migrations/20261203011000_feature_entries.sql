alter table public.sales_configuration
 add column coupons_enabled boolean not null default true,
 add column promo_percent boolean not null default true,
 add column promo_fixed boolean not null default true,
 add column promo_minimum_amount boolean not null default true,
 add column promo_minimum_weight boolean not null default true,
 add column promo_buy_x_get_y boolean not null default true,
 add column promo_bundle boolean not null default true,
 add column promo_product boolean not null default true,
 add column promo_category boolean not null default true,
 add column promo_schedule boolean not null default true,
 add column promo_delivery boolean not null default true,
 add column chat_images boolean not null default true,
 add column chat_alerts boolean not null default true,
 add column review_reply boolean not null default true,
 add column driver_reviews boolean not null default true,
 add column expenses_enabled boolean not null default true,
 add column multiple_bowls boolean not null default true,
 add column hold_bills boolean not null default true,
 add column signage_ads boolean not null default true;
create or replace function public.read_shop_features() returns jsonb language sql stable security definer set search_path='' as $$
 select (select jsonb_build_object('online_enabled',online_enabled,'dine_in',dine_in,'takeaway',takeaway,'delivery_enabled',delivery_enabled,'pos_enabled',pos_enabled,'weighted_sales',weighted_sales,'product_sales',product_sales,'product_only',product_only,'mixed_sales',mixed_sales,'show_images',show_images,'cod_enabled',cod_enabled,'inventory_menu',inventory_menu,'recipes_menu',recipes_menu,'finance_menu',finance_menu,'report_summary',report_summary,'report_chart',report_chart,'report_calendar',report_calendar,'report_ledger',report_ledger,'report_product',report_product,'report_expense',report_expense,'report_target',report_target,'report_orders',report_orders,'report_loss',report_loss,'report_dashboard',report_dashboard,'customer_display',customer_display,'print_receipt',print_receipt,'print_kitchen',print_kitchen,'display_qr',display_qr,'coupons_enabled',coupons_enabled,'promo_percent',promo_percent,'promo_fixed',promo_fixed,'promo_minimum_amount',promo_minimum_amount,'promo_minimum_weight',promo_minimum_weight,'promo_buy_x_get_y',promo_buy_x_get_y,'promo_bundle',promo_bundle,'promo_product',promo_product,'promo_category',promo_category,'promo_schedule',promo_schedule,'promo_delivery',promo_delivery,'chat_images',chat_images,'chat_alerts',chat_alerts,'review_reply',review_reply,'driver_reviews',driver_reviews,'expenses_enabled',expenses_enabled,'multiple_bowls',multiple_bowls,'hold_bills',hold_bills,'signage_ads',signage_ads) from public.sales_configuration where id=1) ||
 (select jsonb_build_object('is_enabled',is_enabled) from public.sauce_settings where id=1) ||
 (select jsonb_build_object('cash_enabled',cash_enabled,'qr_enabled',qr_enabled,'slip_mode',slip_mode) from public.payment_configuration where id=1) ||
 (select jsonb_build_object('promotions_enabled',promotions_enabled,'promotion_stacking_enabled',promotion_stacking_enabled,'require_delivery_proof',require_delivery_proof,'chat_enabled',chat_enabled,'reviews_enabled',reviews_enabled,'require_order_acceptance',require_order_acceptance) from public.shop_settings where id=1);
$$;
revoke all on function public.read_shop_features() from public;
grant execute on function public.read_shop_features() to anon,authenticated;
create or replace function public.save_shop_features(p_old jsonb,p_new jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare current_values jsonb; k text;
begin
 if not public.is_admin() then raise exception using errcode='42501',message='เฉพาะเจ้าของร้าน'; end if;
 perform id from public.sales_configuration where id=1 for update;
 perform id from public.sauce_settings where id=1 for update;
 perform id from public.payment_configuration where id=1 for update;
 perform id from public.shop_settings where id=1 for update;

 current_values:=public.read_shop_features();
 if current_values is null or p_old is distinct from current_values then raise exception 'การตั้งค่าเปลี่ยนแล้ว กรุณาโหลดใหม่'; end if;
 if jsonb_typeof(p_new) is distinct from 'object' then raise exception 'ข้อมูลไม่ถูกต้อง'; end if;
 for k in select jsonb_object_keys(p_new) loop
   if not current_values ? k or (k='slip_mode' and coalesce(p_new->>k,'') not in ('required','optional','none')) or (k<>'slip_mode' and jsonb_typeof(p_new->k)<>'boolean') then raise exception 'ค่าฟีเจอร์ไม่ถูกต้อง'; end if;
 end loop;
 current_values:=current_values||p_new;
 if (current_values->>'online_enabled')::boolean or (current_values->>'pos_enabled')::boolean then
   if not ((current_values->>'cash_enabled')::boolean or (current_values->>'qr_enabled')::boolean) then raise exception 'ต้องเปิดช่องทางชำระเงินอย่างน้อยหนึ่งช่องทาง'; end if;
 end if;
 if p_new ?| array['online_enabled', 'dine_in', 'takeaway', 'delivery_enabled', 'pos_enabled', 'weighted_sales', 'product_sales', 'product_only', 'mixed_sales', 'show_images', 'cod_enabled', 'inventory_menu', 'recipes_menu', 'finance_menu', 'report_summary', 'report_chart', 'report_calendar', 'report_ledger', 'report_product', 'report_expense', 'report_target', 'report_orders', 'report_loss', 'report_dashboard', 'customer_display', 'print_receipt', 'print_kitchen', 'display_qr', 'coupons_enabled', 'promo_percent', 'promo_fixed', 'promo_minimum_amount', 'promo_minimum_weight', 'promo_buy_x_get_y', 'promo_bundle', 'promo_product', 'promo_category', 'promo_schedule', 'promo_delivery', 'chat_images', 'chat_alerts', 'review_reply', 'driver_reviews', 'expenses_enabled', 'multiple_bowls', 'hold_bills', 'signage_ads'] then
 update public.sales_configuration set
 online_enabled=(current_values->>'online_enabled')::boolean,
 dine_in=(current_values->>'dine_in')::boolean,
 takeaway=(current_values->>'takeaway')::boolean,
 delivery_enabled=(current_values->>'delivery_enabled')::boolean,
 pos_enabled=(current_values->>'pos_enabled')::boolean,
 weighted_sales=(current_values->>'weighted_sales')::boolean,
 product_sales=(current_values->>'product_sales')::boolean,
 product_only=(current_values->>'product_only')::boolean,
 mixed_sales=(current_values->>'mixed_sales')::boolean,
 show_images=(current_values->>'show_images')::boolean,
 cod_enabled=(current_values->>'cod_enabled')::boolean,
 inventory_menu=(current_values->>'inventory_menu')::boolean,
 recipes_menu=(current_values->>'recipes_menu')::boolean,
 finance_menu=(current_values->>'finance_menu')::boolean,
 report_summary=(current_values->>'report_summary')::boolean,
 report_chart=(current_values->>'report_chart')::boolean,
 report_calendar=(current_values->>'report_calendar')::boolean,
 report_ledger=(current_values->>'report_ledger')::boolean,
 report_product=(current_values->>'report_product')::boolean,
 report_expense=(current_values->>'report_expense')::boolean,
 report_target=(current_values->>'report_target')::boolean,
 report_orders=(current_values->>'report_orders')::boolean,
 report_loss=(current_values->>'report_loss')::boolean,
 report_dashboard=(current_values->>'report_dashboard')::boolean,
 customer_display=(current_values->>'customer_display')::boolean,
 print_receipt=(current_values->>'print_receipt')::boolean,
 print_kitchen=(current_values->>'print_kitchen')::boolean,
 display_qr=(current_values->>'display_qr')::boolean,
 coupons_enabled=(current_values->>'coupons_enabled')::boolean,
 promo_percent=(current_values->>'promo_percent')::boolean,
 promo_fixed=(current_values->>'promo_fixed')::boolean,
 promo_minimum_amount=(current_values->>'promo_minimum_amount')::boolean,
 promo_minimum_weight=(current_values->>'promo_minimum_weight')::boolean,
 promo_buy_x_get_y=(current_values->>'promo_buy_x_get_y')::boolean,
 promo_bundle=(current_values->>'promo_bundle')::boolean,
 promo_product=(current_values->>'promo_product')::boolean,
 promo_category=(current_values->>'promo_category')::boolean,
 promo_schedule=(current_values->>'promo_schedule')::boolean,
 promo_delivery=(current_values->>'promo_delivery')::boolean,
 chat_images=(current_values->>'chat_images')::boolean,
 chat_alerts=(current_values->>'chat_alerts')::boolean,
 review_reply=(current_values->>'review_reply')::boolean,
 driver_reviews=(current_values->>'driver_reviews')::boolean,
 expenses_enabled=(current_values->>'expenses_enabled')::boolean,
 multiple_bowls=(current_values->>'multiple_bowls')::boolean,
 hold_bills=(current_values->>'hold_bills')::boolean,
 signage_ads=(current_values->>'signage_ads')::boolean where id=1;
 end if;
 if p_new ?| array['is_enabled'] then
 update public.sauce_settings set
 is_enabled=(current_values->>'is_enabled')::boolean where id=1;
 end if;
 if p_new ?| array['cash_enabled', 'qr_enabled', 'slip_mode'] then
 update public.payment_configuration set
 cash_enabled=(current_values->>'cash_enabled')::boolean,
 qr_enabled=(current_values->>'qr_enabled')::boolean,
 slip_mode=(current_values->>'slip_mode') where id=1;
 end if;
 if p_new ?| array['promotions_enabled', 'promotion_stacking_enabled', 'require_delivery_proof', 'chat_enabled', 'reviews_enabled', 'require_order_acceptance'] then
 update public.shop_settings set
 promotions_enabled=(current_values->>'promotions_enabled')::boolean,
 promotion_stacking_enabled=(current_values->>'promotion_stacking_enabled')::boolean,
 require_delivery_proof=(current_values->>'require_delivery_proof')::boolean,
 chat_enabled=(current_values->>'chat_enabled')::boolean,
 reviews_enabled=(current_values->>'reviews_enabled')::boolean,
 require_order_acceptance=(current_values->>'require_order_acceptance')::boolean where id=1;
 end if;
 return public.read_shop_features();
end $$;
revoke all on function public.save_shop_features(jsonb,jsonb) from public,anon;
grant execute on function public.save_shop_features(jsonb,jsonb) to authenticated;

create or replace trigger log_feature_changes after update on public.sales_configuration for each row execute function public.log_shop_feature_changes('online_enabled','dine_in','takeaway','delivery_enabled','pos_enabled','weighted_sales','product_sales','product_only','mixed_sales','show_images','cod_enabled','inventory_menu','recipes_menu','finance_menu','report_summary','report_chart','report_calendar','report_ledger','report_product','report_expense','report_target','report_orders','report_loss','report_dashboard','customer_display','print_receipt','print_kitchen','display_qr','coupons_enabled','promo_percent','promo_fixed','promo_minimum_amount','promo_minimum_weight','promo_buy_x_get_y','promo_bundle','promo_product','promo_category','promo_schedule','promo_delivery','chat_images','chat_alerts','review_reply','driver_reviews','expenses_enabled','multiple_bowls','hold_bills','signage_ads');

do $migration$
declare definition text; patched text;
begin
 definition:=pg_get_functiondef('public.quote_promotion_single_329(text,text,numeric,integer,numeric,text,jsonb)'::regprocedure);
 if position('WHERE p.is_active AND p.coupon_required=false' in definition)=0 or position('WHERE upper(p.code)=upper(btrim(p_code))' in definition)=0 then raise exception 'Unexpected promotion function';end if;
 patched:=replace(definition,'WHERE p.is_active AND p.coupon_required=false','WHERE coalesce((public.read_shop_features()->>(''promo_''||p.promotion_type))::boolean,false) AND p.is_active AND p.coupon_required=false');
 patched:=replace(patched,'WHERE upper(p.code)=upper(btrim(p_code))','WHERE (public.read_shop_features()->>''coupons_enabled'')::boolean AND coalesce((public.read_shop_features()->>(''promo_''||p.promotion_type))::boolean,false) AND upper(p.code)=upper(btrim(p_code))');
 execute patched;
end $migration$;
create function public.guard_feature_entry() returns trigger language plpgsql security definer set search_path='' as $$
declare flags jsonb:=public.read_shop_features();
begin
 if tg_table_name='order_chat_messages' then
  if new.image_path is not null and not (flags->>'chat_images')::boolean then raise exception 'ร้านปิดการส่งภาพ';end if;
 elsif tg_table_name='order_reviews' then
  if tg_op='UPDATE' and new.owner_reply is distinct from old.owner_reply and not (flags->>'review_reply')::boolean then raise exception 'ร้านปิดการตอบรีวิว';end if;
  if tg_op='INSERT' and new.delivery_rating is not null and not (flags->>'driver_reviews')::boolean then raise exception 'ร้านปิดรีวิวการจัดส่ง';end if;
 elsif tg_table_name='staff_service_reviews' then
  if not (flags->>'driver_reviews')::boolean then raise exception 'ร้านปิดรีวิวพนักงาน';end if;
 elsif tg_table_name='shop_expenses' then
  if not (flags->>'expenses_enabled')::boolean then raise exception 'ร้านปิดการบันทึกรายจ่าย';end if;
 elsif tg_table_name='order_bowls' then
  if new.bowl_number>1 and not (flags->>'multiple_bowls')::boolean then raise exception 'ร้านปิดการสั่งหลายถ้วย';end if;
 end if;
 return new;
end $$;
revoke all on function public.guard_feature_entry() from public,anon,authenticated;
create trigger guard_shop_feature before insert on public.order_chat_messages for each row execute function public.guard_feature_entry();
create trigger guard_shop_feature before insert or update of owner_reply on public.order_reviews for each row execute function public.guard_feature_entry();
create trigger guard_shop_feature before insert on public.staff_service_reviews for each row execute function public.guard_feature_entry();
create trigger guard_shop_feature before insert on public.shop_expenses for each row execute function public.guard_feature_entry();
create trigger guard_shop_feature before insert on public.order_bowls for each row execute function public.guard_feature_entry();
