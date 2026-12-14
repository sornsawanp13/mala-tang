-- New orders only. The existing PromptPay snapshot remains the immutable
-- payment instruction. S + UTF-8 hex stores the static QR, never the photo.
alter table public.payment_configuration
  add column qr_profiles jsonb,
  add column qr_resolved text,
  add column qr_revision bigint not null default 0;

-- Internal only. The public table retains the original owner-only RLS.
create function shop_internal.qr_tlv(p text) returns jsonb
language plpgsql immutable strict set search_path='' as $$
declare i int:=1; amount int; tag text; fields jsonb:='{}';
begin
 while i<=char_length(p) loop
  if substr(p,i,4)!~'^[0-9]{4}$' then return null; end if;
  tag:=substr(p,i,2); amount:=substr(p,i+2,2)::int;
  if amount<1 or i+3+amount>char_length(p) or fields?tag then return null; end if;
  fields:=fields||jsonb_build_object(tag,substr(p,i+4,amount));
  i:=i+4+amount;
 end loop;
 return fields;
end $$;

create function shop_internal.valid_static_qr(p text) returns boolean
language plpgsql immutable strict set search_path='' as $$
declare f jsonb; a jsonb; b bytea; crc int:=65535;
begin
 if octet_length(p)>768 or p!~'^000201' or p!~'6304[0-9A-F]{4}$' or p~'[[:cntrl:]]' then return false; end if;
 f:=shop_internal.qr_tlv(p);
 if f is null or f->>'00' is distinct from '01' or coalesce(f->>'01','11')<>'11'
    or f?'54' or f->>'53' is distinct from '764' or f->>'58' is distinct from 'TH'
    or (f?'29')=(f?'30') then return false; end if;
 a:=shop_internal.qr_tlv(coalesce(f->>'29',f->>'30'));
 if a is null then return false; end if;
 if f?'29' then
   if a->>'00' is distinct from 'A000000677010111' or
      not coalesce((a->>'01'~'^0066[0-9]{9}$' or a->>'02'~'^[0-9]{13}$' or a->>'03'~'^[0-9]{15}$' or a->>'04'~'^[0-9]{1,20}$'),false)
      then return false; end if;
 else
   if a->>'00' is distinct from 'A000000677010112' or coalesce(a->>'01','')!~'^[0-9]{15}$'
      or coalesce(length(a->>'02'),0) not between 1 and 20 then return false; end if;
 end if;
 b:=convert_to(left(p,-4),'UTF8');
 for i in 0..length(b)-1 loop
  crc:=crc # (get_byte(b,i)<<8);
  for j in 1..8 loop
   crc:=((crc<<1) # case when (crc&32768)<>0 then 4129 else 0 end)&65535;
  end loop;
 end loop;
 return right(p,4)=upper(lpad(to_hex(crc),4,'0'));
end $$;

create function shop_internal.qr_route(p jsonb, legacy text) returns text
language plpgsql immutable set search_path='' as $$
declare mode text; account jsonb;
begin
 if p is null then
   return case when legacy~'^(0[0-9]{9}|[0-9]{13})$' then legacy end;
 end if;
 foreach mode in array array[p->>'primary',p->>'fallback'] loop
   if mode not in ('static','dynamic') or p->(mode||'Enabled') is distinct from 'true'::jsonb then continue; end if;
   account:=p->'accounts'->((p->>(mode||'Index'))::int);
   if mode='static' and coalesce(account->>'code','')<>'' then
     return 'S'||encode(convert_to(account->>'code','UTF8'),'hex');
   elsif mode='dynamic' and account->>'target'~'^(0[0-9]{9}|[0-9]{13})$' then
     return account->>'target';
   end if;
 end loop;
 return null;
end $$;

create function shop_internal.check_qr_profiles() returns trigger
language plpgsql security definer set search_path='' as $$
declare p jsonb:=new.qr_profiles; a jsonb; mode text; n int; receiver text;
begin
 if tg_op='UPDATE' then new.qr_revision:=old.qr_revision+1; end if;
 new.qr_resolved:=null;
 if p is null then
   if tg_op='UPDATE' and old.qr_profiles is not null then raise exception 'ล้างการตั้งค่าไม่ได้'; end if;
   return new;
 end if;
 if jsonb_typeof(p)<>'object' or octet_length(p::text)>32000
    or jsonb_typeof(p->'accounts') is distinct from 'array'
    or p->'apiEnabled' is distinct from 'false'::jsonb
    or coalesce(p->>'primary','') not in ('static','dynamic')
    or coalesce(p->>'fallback','') not in ('static','dynamic','none')
    or p->>'primary'=p->>'fallback'
    or p-array['accounts','staticEnabled','dynamicEnabled','apiEnabled','primary','fallback','staticIndex','dynamicIndex']::text[]<>'{}'::jsonb
    then raise exception 'โปรดตรวจรูปแบบ QR หลักและสำรอง ระบบ API ยังไม่เปิดใช้งาน'; end if;
 n:=jsonb_array_length(p->'accounts');
 if n not between 1 and 12 then raise exception 'ต้องมีบัญชี 1 ถึง 12 รายการ'; end if;
 foreach mode in array array['static','dynamic'] loop
   if jsonb_typeof(p->(mode||'Enabled')) is distinct from 'boolean'
      or jsonb_typeof(p->(mode||'Index')) is distinct from 'number'
      or p->>(mode||'Index')!~'^[0-9]{1,2}$' or (p->>(mode||'Index'))::int>=n then
     raise exception 'กรุณาเลือกบัญชีรับเงิน'; end if;
 end loop;
 for a in select value from jsonb_array_elements(p->'accounts') loop
   if jsonb_typeof(a)<>'object' or a-array['label','bank','code','target']::text[]<>'{}'::jsonb
      or not (a?&array['label','bank','code','target'])
      or exists(select from jsonb_each(a) e where jsonb_typeof(e.value)<>'string')
      or length(a->>'label') not between 1 and 80 or length(a->>'bank')>100
      or a->>'target'!~'^(0[0-9]{9}|[0-9]{13})?$'
      or (a->>'code'<>'' and not shop_internal.valid_static_qr(a->>'code')) then
     raise exception 'บัญชีหรือ QR ไม่ถูกต้อง ใช้ Thai QR คงที่ที่ไม่ระบุยอด'; end if;
 end loop;
 receiver:=shop_internal.qr_route(p,null);
 if new.qr_enabled and receiver is null then raise exception 'ยังไม่มี QR หลักหรือสำรองที่พร้อมใช้'; end if;
 new.qr_resolved:=receiver;
 new.bank_name:=p->'accounts'->((p->>(case when left(receiver,1)='S' then 'staticIndex' else 'dynamicIndex' end))::int)->>'bank';
 new.promptpay_target:=p->'accounts'->((p->>'dynamicIndex')::int)->>'target';
 return new;
end $$;
create trigger check_payment_qr_profiles before insert or update on public.payment_configuration
for each row execute function shop_internal.check_qr_profiles();
revoke all on function shop_internal.qr_tlv(text),shop_internal.valid_static_qr(text),
 shop_internal.qr_route(jsonb,text),shop_internal.check_qr_profiles() from public,anon,authenticated,service_role;

create or replace function shop_internal.read_payment_channels()
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object(
 'cash_enabled',c.cash_enabled,
 'qr_enabled',c.qr_enabled and shop_internal.qr_route(c.qr_profiles,coalesce(nullif(c.promptpay_target,''),s.promptpay_id)) is not null,
 'pos_qr_enabled',c.qr_enabled and shop_internal.qr_route(c.qr_profiles,c.promptpay_target) is not null)
 from public.payment_configuration c join public.shop_settings s on c.id=s.id where c.id=1
$$;

-- Patch only the existing format and receiver expressions. Keep all checks
-- on staff, tracking tokens, acceptance, slips, idempotency and net price.
do $patch$
declare f regprocedure; source text; changed text;
 old_pattern text:='^(0[0-9]{9}|[0-9]{13})$';
 pattern text:='^(0[0-9]{9}|[0-9]{13}|S[0-9a-f]+)$';
 lookup text:='coalesce(nullif(c.promptpay_target,''''),s.promptpay_id)';
begin
 foreach f in array array[
   'public.set_order_promptpay_snapshot()'::regprocedure,
   'public.set_cod_promptpay_snapshot()'::regprocedure,
   'public.create_order_v5(jsonb)'::regprocedure,
   'shop_internal.prepare_accepted_payment(uuid,text)'::regprocedure,
   'shop_internal.prepare_cod_payment(uuid,text)'::regprocedure,
   'shop_internal.driver_prepare_qr_payment(uuid)'::regprocedure,
   'shop_internal.pos_create_sale(uuid,uuid,jsonb,jsonb,numeric,numeric,text)'::regprocedure
 ] loop
  source:=pg_get_functiondef(f);
  if position(old_pattern in source)=0 then raise exception 'Unexpected QR validation in %',f; end if;
  changed:=replace(source,old_pattern,pattern);
  if f in ('public.set_order_promptpay_snapshot()'::regprocedure,'public.set_cod_promptpay_snapshot()'::regprocedure) then
    if position(lookup in changed)=0 then raise exception 'Unexpected order lookup';end if;
    changed:=replace(changed,lookup,'case when c.qr_profiles is null then '||lookup||' else c.qr_resolved end');
  elsif f='shop_internal.pos_create_sale(uuid,uuid,jsonb,jsonb,numeric,numeric,text)'::regprocedure then
    if position('promptpay_snapshot=c.promptpay_target' in changed)=0 or position('c.promptpay_target !~' in changed)=0 then raise exception 'Unexpected POS lookup';end if;
    changed:=replace(changed,'c.promptpay_target !~','coalesce(shop_internal.qr_route(c.qr_profiles,c.promptpay_target),'''') !~');
    changed:=replace(changed,'promptpay_snapshot=c.promptpay_target','promptpay_snapshot=shop_internal.qr_route(c.qr_profiles,c.promptpay_target)');
  end if;
  execute changed;
 end loop;
end $patch$;

-- Reserved exclusively for a future approved bank adapter. No client access,
-- callback endpoint or settlement function is provisioned in this migration.
create table shop_internal.bank_qr_matches (
  order_id uuid primary key references public.orders(id),
  provider text not null check (length(provider) between 1 and 60),
  transaction_ref text not null check (length(transaction_ref) between 1 and 160),
  amount_satang bigint not null check (amount_satang>0),
  currency text not null check (currency='THB'),
  verified_at timestamptz not null,
  unique (provider, transaction_ref)
);
alter table shop_internal.bank_qr_matches enable row level security;
revoke all on shop_internal.bank_qr_matches from public,anon,authenticated,service_role;
create policy no_bank_browser on shop_internal.bank_qr_matches as restrictive for all to anon,authenticated
using(false) with check(false);
