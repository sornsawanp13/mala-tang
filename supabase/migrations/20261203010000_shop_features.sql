alter table public.sales_configuration
  add column online_enabled boolean not null default true,
  add column dine_in boolean not null default true,
  add column takeaway boolean not null default true,
  add column delivery_enabled boolean not null default true,
  add column cod_enabled boolean not null default true,
  add column inventory_menu boolean not null default true,
  add column recipes_menu boolean not null default true,
  add column finance_menu boolean not null default true,
  add column report_summary boolean not null default true,
  add column report_chart boolean not null default true,
  add column report_calendar boolean not null default true,
  add column report_ledger boolean not null default true,
  add column report_product boolean not null default true,
  add column report_expense boolean not null default true,
  add column report_target boolean not null default true,
  add column report_orders boolean not null default true,
  add column report_loss boolean not null default true,
  add column report_dashboard boolean not null default true,
  add column print_receipt boolean not null default true,
  add column print_kitchen boolean not null default true,
  add column display_qr boolean not null default true;
create function public.read_shop_features() returns jsonb language sql stable security definer set search_path='' as $$
 select (select jsonb_build_object('online_enabled',online_enabled,'dine_in',dine_in,'takeaway',takeaway,'delivery_enabled',delivery_enabled,'pos_enabled',pos_enabled,'weighted_sales',weighted_sales,'product_sales',product_sales,'product_only',product_only,'mixed_sales',mixed_sales,'show_images',show_images,'cod_enabled',cod_enabled,'inventory_menu',inventory_menu,'recipes_menu',recipes_menu,'finance_menu',finance_menu,'report_summary',report_summary,'report_chart',report_chart,'report_calendar',report_calendar,'report_ledger',report_ledger,'report_product',report_product,'report_expense',report_expense,'report_target',report_target,'report_orders',report_orders,'report_loss',report_loss,'report_dashboard',report_dashboard,'customer_display',customer_display,'print_receipt',print_receipt,'print_kitchen',print_kitchen,'display_qr',display_qr) from public.sales_configuration where id=1) ||
 (select jsonb_build_object('is_enabled',is_enabled) from public.sauce_settings where id=1) ||
 (select jsonb_build_object('cash_enabled',cash_enabled,'qr_enabled',qr_enabled,'slip_mode',slip_mode) from public.payment_configuration where id=1) ||
 (select jsonb_build_object('promotions_enabled',promotions_enabled,'promotion_stacking_enabled',promotion_stacking_enabled,'require_delivery_proof',require_delivery_proof,'chat_enabled',chat_enabled,'reviews_enabled',reviews_enabled,'require_order_acceptance',require_order_acceptance) from public.shop_settings where id=1);
$$;
revoke all on function public.read_shop_features() from public;
grant execute on function public.read_shop_features() to anon,authenticated;
create function public.save_shop_features(p_old jsonb,p_new jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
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
 if p_new ?| array['online_enabled', 'dine_in', 'takeaway', 'delivery_enabled', 'pos_enabled', 'weighted_sales', 'product_sales', 'product_only', 'mixed_sales', 'show_images', 'cod_enabled', 'inventory_menu', 'recipes_menu', 'finance_menu', 'report_summary', 'report_chart', 'report_calendar', 'report_ledger', 'report_product', 'report_expense', 'report_target', 'report_orders', 'report_loss', 'report_dashboard', 'customer_display', 'print_receipt', 'print_kitchen', 'display_qr'] then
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
 display_qr=(current_values->>'display_qr')::boolean where id=1;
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

create function public.log_shop_feature_changes() returns trigger language plpgsql security definer set search_path='' as $$
declare before_values jsonb:='{}'; after_values jsonb:='{}'; k text;
begin
 foreach k in array tg_argv loop
  if to_jsonb(old)->k is distinct from to_jsonb(new)->k then
   before_values:=before_values||jsonb_build_object(k,to_jsonb(old)->k);
   after_values:=after_values||jsonb_build_object(k,to_jsonb(new)->k);
  end if;
 end loop;
 if before_values<>'{}' then
 insert into public.staff_activity_logs(actor_user_id,actor_username,action,entity_type,old_data,new_data)
 values(auth.uid(),(select username from public.admin_users where user_id=auth.uid()),'feature_change',tg_table_name,before_values,after_values);
 end if;
 return new;
end $$;
revoke all on function public.log_shop_feature_changes() from public,anon,authenticated;
create trigger log_feature_changes after update on public.sales_configuration for each row execute function public.log_shop_feature_changes('online_enabled','dine_in','takeaway','delivery_enabled','pos_enabled','weighted_sales','product_sales','product_only','mixed_sales','show_images','cod_enabled','inventory_menu','recipes_menu','finance_menu','report_summary','report_chart','report_calendar','report_ledger','report_product','report_expense','report_target','report_orders','report_loss','report_dashboard','customer_display','print_receipt','print_kitchen','display_qr');
create trigger log_feature_changes after update on public.sauce_settings for each row execute function public.log_shop_feature_changes('is_enabled');
create trigger log_feature_changes after update on public.payment_configuration for each row execute function public.log_shop_feature_changes('cash_enabled','qr_enabled','slip_mode');
create trigger log_feature_changes after update on public.shop_settings for each row execute function public.log_shop_feature_changes('promotions_enabled','promotion_stacking_enabled','require_delivery_proof','chat_enabled','reviews_enabled','require_order_acceptance');

create function public.check_new_order_features() returns trigger language plpgsql security definer set search_path='' as $$
declare s public.sales_configuration%rowtype; o public.orders%rowtype;
begin
 select * into strict s from public.sales_configuration where id=1 for share;
 select * into strict o from public.orders where id=new.id;
 if o.order_service='pos' then
  if not s.pos_enabled then raise exception 'ร้านปิด POS'; end if;
 elsif not s.online_enabled or (o.fulfillment_type='delivery' and not s.delivery_enabled)
   or (o.fulfillment_type<>'delivery' and case when o.order_service='dine_in' then not s.dine_in else not s.takeaway end) then
  raise exception 'ร้านปิดรับออเดอร์ช่องทางนี้';
 end if;
 if o.payment_method='cod' and not s.cod_enabled then raise exception 'ร้านปิดรับเงินปลายทาง'; end if;
 return null;
end $$;
revoke all on function public.check_new_order_features() from public,anon,authenticated;
create constraint trigger check_new_order_features after insert on public.orders deferrable initially deferred for each row execute function public.check_new_order_features();

create function public.check_shop_payment_availability() returns trigger language plpgsql security definer set search_path='' as $$
declare s public.sales_configuration%rowtype; p public.payment_configuration%rowtype;
begin
 select * into strict s from public.sales_configuration where id=1 for share;
 select * into strict p from public.payment_configuration where id=1 for share;
 if (s.pos_enabled or s.online_enabled) and not(p.cash_enabled or p.qr_enabled) then raise exception 'ต้องเปิดช่องทางชำระเงินอย่างน้อยหนึ่งช่องทาง'; end if;
 return null;
end $$;
revoke all on function public.check_shop_payment_availability() from public,anon,authenticated;
create constraint trigger verify_shop_channels after update of online_enabled,pos_enabled on public.sales_configuration deferrable initially deferred for each row execute function public.check_shop_payment_availability();
create constraint trigger verify_shop_payments after update of cash_enabled,qr_enabled on public.payment_configuration deferrable initially deferred for each row execute function public.check_shop_payment_availability();
