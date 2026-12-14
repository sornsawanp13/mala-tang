-- Read-only. Emits migration identifiers and checksums, never SQL bodies.
select version, name,
  case when cardinality(statements)=1 then
    encode(sha256(convert_to(btrim(replace(statements[1],chr(13),''),E' \t\n'),'UTF8')),'hex')
  else 'REVIEW' end as sha256
from supabase_migrations.schema_migrations
order by version;
