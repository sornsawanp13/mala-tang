alter table public.sales_configuration
 add column choose_soup boolean not null default true,
 add column choose_spice boolean not null default true,
 add column food_notes boolean not null default true,
 add column zone_limits boolean not null default true,
 add column charge_delivery boolean not null default true,
 add column assign_driver boolean not null default true,
 add column status_alert boolean not null default true,
 add column payment_alert boolean not null default true,
 add column low_stock_alert boolean not null default true,
 add column auto_print boolean not null default false;
alter table public.orders add column allow_driver_assignment boolean not null default true;
create or replace function public.read_shop_features() returns jsonb language sql stable security definer set search_path='' as $$
 select (select jsonb_build_object('choose_soup',choose_soup,'choose_spice',choose_spice,'food_notes',food_notes,'zone_limits',zone_limits,'charge_delivery',charge_delivery,'assign_driver',assign_driver,'status_alert',status_alert,'payment_alert',payment_alert,'low_stock_alert',low_stock_alert,'auto_print',auto_print,'online_enabled',online_enabled,'dine_in',dine_in,'takeaway',takeaway,'delivery_enabled',delivery_enabled,'pos_enabled',pos_enabled,'weighted_sales',weighted_sales,'product_sales',product_sales,'product_only',product_only,'mixed_sales',mixed_sales,'show_images',show_images,'cod_enabled',cod_enabled,'inventory_menu',inventory_menu,'recipes_menu',recipes_menu,'finance_menu',finance_menu,'report_summary',report_summary) || jsonb_build_object('report_chart',report_chart,'report_calendar',report_calendar,'report_ledger',report_ledger,'report_product',report_product,'report_expense',report_expense,'report_target',report_target,'report_orders',report_orders,'report_loss',report_loss,'report_dashboard',report_dashboard,'customer_display',customer_display,'print_receipt',print_receipt,'print_kitchen',print_kitchen,'display_qr',display_qr,'coupons_enabled',coupons_enabled,'promo_percent',promo_percent,'promo_fixed',promo_fixed,'promo_minimum_amount',promo_minimum_amount,'promo_minimum_weight',promo_minimum_weight,'promo_buy_x_get_y',promo_buy_x_get_y,'promo_bundle',promo_bundle,'promo_product',promo_product,'promo_category',promo_category,'promo_schedule',promo_schedule,'promo_delivery',promo_delivery,'chat_images',chat_images,'chat_alerts',chat_alerts,'review_reply',review_reply,'driver_reviews',driver_reviews,'expenses_enabled',expenses_enabled,'multiple_bowls',multiple_bowls,'hold_bills',hold_bills,'signage_ads',signage_ads) from public.sales_configuration where id=1) ||
 (select jsonb_build_object('is_enabled',is_enabled) from public.sauce_settings where id=1) ||
 (select jsonb_build_object('sound_enabled',sound_enabled,'cash_enabled',cash_enabled,'qr_enabled',qr_enabled,'slip_mode',slip_mode) from public.payment_configuration where id=1) ||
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
 if p_new ?| array['choose_soup','choose_spice','food_notes','zone_limits','charge_delivery','assign_driver','status_alert','payment_alert','low_stock_alert','auto_print','online_enabled', 'dine_in', 'takeaway', 'delivery_enabled', 'pos_enabled', 'weighted_sales', 'product_sales', 'product_only', 'mixed_sales', 'show_images', 'cod_enabled', 'inventory_menu', 'recipes_menu', 'finance_menu', 'report_summary', 'report_chart', 'report_calendar', 'report_ledger', 'report_product', 'report_expense', 'report_target', 'report_orders', 'report_loss', 'report_dashboard', 'customer_display', 'print_receipt', 'print_kitchen', 'display_qr', 'coupons_enabled', 'promo_percent', 'promo_fixed', 'promo_minimum_amount', 'promo_minimum_weight', 'promo_buy_x_get_y', 'promo_bundle', 'promo_product', 'promo_category', 'promo_schedule', 'promo_delivery', 'chat_images', 'chat_alerts', 'review_reply', 'driver_reviews', 'expenses_enabled', 'multiple_bowls', 'hold_bills', 'signage_ads'] then
 update public.sales_configuration set
 choose_soup=(current_values->>'choose_soup')::boolean,
 choose_spice=(current_values->>'choose_spice')::boolean,
 food_notes=(current_values->>'food_notes')::boolean,
 zone_limits=(current_values->>'zone_limits')::boolean,
 charge_delivery=(current_values->>'charge_delivery')::boolean,
 assign_driver=(current_values->>'assign_driver')::boolean,
 status_alert=(current_values->>'status_alert')::boolean,
 payment_alert=(current_values->>'payment_alert')::boolean,
 low_stock_alert=(current_values->>'low_stock_alert')::boolean,
 auto_print=(current_values->>'auto_print')::boolean,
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
 if p_new ?| array['sound_enabled','cash_enabled', 'qr_enabled', 'slip_mode'] then
 update public.payment_configuration set
 sound_enabled=(current_values->>'sound_enabled')::boolean,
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

create or replace trigger log_feature_changes after update on public.sales_configuration for each row execute function public.log_shop_feature_changes('choose_soup','choose_spice','food_notes','zone_limits','charge_delivery','assign_driver','status_alert','payment_alert','low_stock_alert','auto_print','online_enabled','dine_in','takeaway','delivery_enabled','pos_enabled','weighted_sales','product_sales','product_only','mixed_sales','show_images','cod_enabled','inventory_menu','recipes_menu','finance_menu','report_summary','report_chart','report_calendar','report_ledger','report_product','report_expense','report_target','report_orders','report_loss','report_dashboard','customer_display','print_receipt','print_kitchen','display_qr','coupons_enabled','promo_percent','promo_fixed','promo_minimum_amount','promo_minimum_weight','promo_buy_x_get_y','promo_bundle','promo_product','promo_category','promo_schedule','promo_delivery','chat_images','chat_alerts','review_reply','driver_reviews','expenses_enabled','multiple_bowls','hold_bills','signage_ads');

create or replace trigger log_feature_changes after update on public.payment_configuration for each row execute function public.log_shop_feature_changes('cash_enabled','qr_enabled','slip_mode','sound_enabled');

create function public.guard_order_feature_options() returns trigger language plpgsql security definer set search_path='' as $$
declare f public.sales_configuration%rowtype; default_spice text;
begin
 select * into strict f from public.sales_configuration where id=1;
 if tg_table_name='orders' then
  if tg_op='INSERT' then new.allow_driver_assignment:=f.assign_driver;
  elsif new.delivery_staff_id is distinct from old.delivery_staff_id and not f.assign_driver and not old.allow_driver_assignment then raise exception 'ร้านปิดการมอบหมายพนักงาน';end if;
 elsif tg_table_name='order_bowls' then
  if not f.choose_soup and new.cooking_method is distinct from 'dry' then raise exception 'ร้านเปิดเฉพาะแบบแห้ง';end if;
  if not f.choose_spice then
    if new.cooking_method='dry' then select case when dry_spice_enabled then coalesce(dry_spice_levels[1],'ไม่เผ็ด') end into default_spice from public.shop_settings where id=1;
    else select case when spice_enabled then coalesce(spice_levels[1],'ไม่เผ็ด') end into default_spice from public.soups where name=new.soup_name and is_available order by sort_order,id limit 1;end if;
    if new.spice_level is distinct from default_spice then raise exception 'ร้านใช้ระดับเผ็ดตามสูตร';end if;
  end if;
  if not f.food_notes and nullif(btrim(new.bowl_note),'') is not null then raise exception 'ร้านปิดหมายเหตุอาหาร';end if;
 end if;
 return new;
end $$;
revoke all on function public.guard_order_feature_options() from public,anon,authenticated;
create trigger guard_order_options before insert or update of delivery_staff_id on public.orders for each row execute function public.guard_order_feature_options();
create trigger guard_bowl_options before insert on public.order_bowls for each row execute function public.guard_order_feature_options();

create or replace function public.read_delivery_zone_quote(p_latitude double precision,p_longitude double precision) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s public.sales_configuration%rowtype; fee numeric;
begin
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'พิกัด GPS ไม่ถูกต้อง';end if;
 select * into strict s from public.sales_configuration where id=1;
 if not s.delivery_enabled then return jsonb_build_object('serviceable',false,'zone_configured',false);end if;
 if s.zone_limits then fee:=public.delivery_zone_fee(p_latitude,p_longitude);
 else select delivery_fee into fee from public.shop_settings where id=1;end if;
 return jsonb_build_object('serviceable',fee is not null,'zone_configured',s.zone_limits,'delivery_fee',case when s.charge_delivery then fee else 0 end);
end $$;
do $migration$
declare d text; a integer; b integer; marker text:='IF v_latitude NOT BETWEEN -90 AND 90';
begin
 d:=pg_get_functiondef('public.create_customer_order_326(jsonb)'::regprocedure);
 a:=strpos(d,'SELECT count(*) INTO v_active_zone_count');b:=strpos(substr(d,a),marker);
 if a=0 or b=0 or b>1200 then raise exception 'Unexpected delivery guard';end if;
 d:=overlay(d placing $new$
        declare quote jsonb;
        begin
          quote:=public.read_delivery_zone_quote(v_latitude,v_longitude);
          if not (quote->>'serviceable')::boolean then raise exception using errcode='P0326',message='ตำแหน่งนี้อยู่นอกพื้นที่จัดส่ง';end if;
          v_delivery_fee:=(quote->>'delivery_fee')::numeric;
        end;
        $new$ from a for b-1);
 a:=strpos(d,'IF coalesce(p_payload->>''order_service''');
 if a=0 then raise exception 'Unexpected checkout';end if;
 -- Validate new item notes before the existing writer adds any system-generated gift notes.
 a:=strpos(d,'IF v_fulfillment = ''delivery''');
 if a=0 then a:=strpos(d,'IF v_fulfillment=''delivery''');end if;
 if a=0 then raise exception 'Unknown fulfillment guard';end if;
 d:=overlay(d placing $new$IF not (public.read_shop_features()->>'food_notes')::boolean and exists(select 1 from jsonb_array_elements(coalesce(p_payload->'products','[]'::jsonb)) x where nullif(btrim(x->>'note'),'') is not null) then raise exception using errcode='P0326',message='ร้านปิดหมายเหตุอาหาร';end if;
        $new$ from a for 0);
 execute d;
end $migration$;
