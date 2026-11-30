CREATE OR REPLACE FUNCTION public.publish_pos_display(p_id uuid, p_payload jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not coalesce(public.has_permission('collect_pos_payments'),false) then raise exception 'Forbidden'; end if;
 if not exists(select 1 from public.sales_configuration where id=1 and pos_enabled and customer_display) then return false; end if;
 if jsonb_typeof(p_payload) <> 'object' or octet_length(p_payload::text)>200000 then raise exception 'Invalid payload'; end if;
 delete from public.pos_display_sessions where updated_at < now()-interval '1 day';
 insert into public.pos_display_sessions(id,owner_id,payload,updated_at) values(p_id,auth.uid(),p_payload,now()) on conflict(id) do update set payload=excluded.payload,updated_at=now() where pos_display_sessions.owner_id=auth.uid();
 return found;
end; $function$
