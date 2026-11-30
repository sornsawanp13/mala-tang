create or replace function public.validate_checkout_contact(channel_arg text, name_arg text, phone_arg text)
returns void language plpgsql set search_path='' as $$
declare r public.checkout_contact_rules%rowtype;
n text:=coalesce(btrim(name_arg),''); p text:=coalesce(btrim(phone_arg),'');
begin
 select * into strict r from public.checkout_contact_rules where channel=channel_arg for share;
 if r.name_mode='required' and n='' then raise exception using errcode='P0326',message='กรุณากรอกชื่อ'; end if;
 if r.phone_mode='required' and p='' then raise exception using errcode='P0326',message='กรุณากรอกเบอร์โทรศัพท์'; end if;
 if (r.name_mode='hidden' and n<>'') or (r.phone_mode='hidden' and p<>'') then raise exception using errcode='P0326',message='ตั้งค่าช่องข้อมูลเปลี่ยนแล้ว กรุณาตรวจสอบอีกครั้ง'; end if;
 if length(n)>100 then raise exception using errcode='P0326',message='ชื่อยาวเกินกำหนด'; end if;
 if p<>'' and (p !~ '^\+?[0-9 ().-]{8,30}$' or length(regexp_replace(p,'[^0-9]','','g')) not between 8 and 15) then raise exception using errcode='P0326',message='กรุณาตรวจสอบเบอร์โทรศัพท์'; end if;
end $$;
