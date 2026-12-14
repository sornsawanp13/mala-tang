with signature as (
 select n.nspname||'.'||p.proname||'('||oidvectortypes(p.proargtypes)||')' as id,
 md5(replace(p.prosrc,chr(13),'')) as body,
 concat_ws('|',p.prosecdef,p.provolatile,p.prorettype::regtype::text,has_function_privilege('anon',p.oid,'execute'),has_function_privilege('authenticated',p.oid,'execute'),has_function_privilege('service_role',p.oid,'execute')) as acl
 from pg_proc p join pg_namespace n on p.pronamespace=n.oid where n.nspname in ('public','shop_internal','private') and p.prokind='f'
), lines as (
 select 'functions' as kind,id||'='||body as val from signature
 union all select 'execute',id||'='||acl from signature
 union all select 'columns',concat_ws('|',table_name,column_name,udt_name,is_nullable) from information_schema.columns where table_schema='public'
 union all select 'policies',concat_ws('|',schemaname,tablename,policyname,cmd,permissive,roles::text) from pg_policies where schemaname='public' or (schemaname='storage' and tablename='objects')
 union all select 'triggers',concat_ws('|',c.relname,t.tgname,t.tgenabled) from pg_trigger t join pg_class c on c.oid=t.tgrelid where not t.tgisinternal and c.relnamespace='public'::regnamespace
)
select kind,count(*) as n,md5(string_agg(val,chr(10) order by val collate "C")) as fingerprint from lines group by kind order by kind;
