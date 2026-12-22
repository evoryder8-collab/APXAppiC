-- Reads the shape of the database and nothing else: no row of any table, no function text.
-- One line per object. Function bodies come back as a checksum. "check_for_personal_data" is true when a
-- definition holds something that looks like an account id or an email address, so a person can look first.
-- Sorted by name everywhere, so a database that got its columns in another order still compares equal.
with own_schema as (
  select oid, nspname from pg_namespace where nspname in ('public', 'extensions')
), own_table as (
  -- In the schemas of the platform only what the app added is of interest: policies and triggers.
  select c.oid, n.nspname || '.' || c.relname as name, c.relkind, c.relrowsecurity, c.relforcerowsecurity,
    c.reloptions, c.relacl, c.relowner, n.nspname = 'public' as ours
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where c.relkind in ('r', 'p', 'v', 'm', 'f')
    and (n.nspname = 'public' or n.nspname || '.' || c.relname in ('auth.users', 'storage.objects', 'storage.buckets', 'realtime.messages'))
), from_extension as (
  select classid, objid from pg_depend where deptype = 'e'
), granted as (
  select t.oid, coalesce(r.rolname, 'public') as grantee, string_agg(a.privilege_type, ',' order by a.privilege_type) as privileges
  from own_table t
  cross join lateral aclexplode(coalesce(t.relacl, acldefault('r', t.relowner))) a
  left join pg_roles r on r.oid = a.grantee
  where t.ours and a.privilege_type <> 'MAINTAIN' -- new in Postgres 17
  group by 1, 2
), part as (
  select t.name as object, 1 as part, 'kind ' || t.relkind::text || ', row security ' || t.relrowsecurity || ', forced ' || t.relforcerowsecurity
      || coalesce(', options ' || t.reloptions::text, '') as line
    from own_table t
  union all
  select t.name, 2, 'column ' || a.attname || ' ' || format_type(a.atttypid, a.atttypmod)
      || case when a.attnotnull then ' not null' else '' end
      || case a.attidentity when 'a' then ' identity always' when 'd' then ' identity default' else '' end
      || case when a.attgenerated = 's' then ' generated ' else ' default ' end || coalesce(pg_get_expr(d.adbin, d.adrelid), 'none')
    from own_table t join pg_attribute a on a.attrelid = t.oid and a.attnum > 0 and not a.attisdropped
    left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
    where t.ours
  union all
  select t.name, 3, 'constraint ' || c.conname || ' ' || pg_get_constraintdef(c.oid)
    from own_table t join pg_constraint c on c.conrelid = t.oid where t.ours and c.contype not in ('n', 't')
  union all
  select t.name, 4, pg_get_indexdef(i.indexrelid)
    from own_table t join pg_index i on i.indrelid = t.oid
    where t.ours and not exists (select 1 from pg_constraint c where c.conindid = i.indexrelid and c.contype in ('p', 'u', 'x'))
  union all
  select t.name, 5, 'policy ' || p.polname || ' ' || case when p.polpermissive then 'permissive' else 'restrictive' end
      || ' for ' || case p.polcmd when 'r' then 'select' when 'a' then 'insert' when 'w' then 'update' when 'd' then 'delete' else 'all' end
      || ' to ' || (select string_agg(coalesce(r.rolname, 'public'), ',' order by r.rolname) from unnest(p.polroles) role_id left join pg_roles r on r.oid = role_id)
      || coalesce(' using (' || pg_get_expr(p.polqual, p.polrelid) || ')', '')
      || coalesce(' check (' || pg_get_expr(p.polwithcheck, p.polrelid) || ')', '')
    from own_table t join pg_policy p on p.polrelid = t.oid
  union all
  select t.name, 6, pg_get_triggerdef(g.oid) || case g.tgenabled when 'O' then '' else ' state ' || g.tgenabled::text end
    from own_table t join pg_trigger g on g.tgrelid = t.oid and not g.tgisinternal
    join pg_proc p on p.oid = g.tgfoid
    where t.ours or p.pronamespace = 'public'::regnamespace
  union all
  select t.name, 7, 'grant ' || g.privileges || ' to ' || g.grantee from own_table t join granted g on g.oid = t.oid
  union all
  select t.name, 8, 'grant ' || a.privilege_type || ' (' || c.attname || ') to ' || coalesce(r.rolname, 'public')
    from own_table t join pg_attribute c on c.attrelid = t.oid and c.attacl is not null and not c.attisdropped
    cross join lateral aclexplode(c.attacl) a left join pg_roles r on r.oid = a.grantee
    where t.ours
  union all
  select t.name, 9, 'in publication ' || p.pubname
    from own_table t join pg_publication_rel l on l.prrelid = t.oid join pg_publication p on p.oid = l.prpubid
  union all
  select t.name, 10, pg_get_viewdef(t.oid) from own_table t where t.ours and t.relkind in ('v', 'm')
), described as (
  select 'table' as kind, object, string_agg(line, E'\n' order by part, line) as definition from part group by object
  union all
  select 'function', p.pronamespace::regnamespace || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')',
    concat_ws(E'\n',
      'returns ' || coalesce(pg_get_function_result(p.oid), p.prokind::text) || ', arguments ' || pg_get_function_arguments(p.oid),
      (select lanname from pg_language where oid = p.prolang) || ', ' || p.provolatile::text || ', strict ' || p.proisstrict
        || ', security definer ' || p.prosecdef || ', parallel ' || p.proparallel::text || ', settings ' || coalesce(p.proconfig::text, 'none'),
      'body ' || md5(regexp_replace(coalesce(p.prosrc, ''), '\s+', ' ', 'g')),
      'execute ' || (select string_agg(coalesce(r.rolname, 'public'), ',' order by coalesce(r.rolname, 'public'))
        from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a left join pg_roles r on r.oid = a.grantee))
    from pg_proc p join own_schema s on s.oid = p.pronamespace
    where not exists (select 1 from from_extension e where e.classid = 'pg_proc'::regclass and e.objid = p.oid)
      and s.nspname = 'public'
  union all
  select 'type', t.typnamespace::regnamespace || '.' || t.typname, case t.typtype
      when 'e' then 'enum ' || (select string_agg(e.enumlabel, ',' order by e.enumsortorder) from pg_enum e where e.enumtypid = t.oid)
      else 'domain ' || format_type(t.typbasetype, t.typtypmod) end
    from pg_type t where t.typnamespace = 'public'::regnamespace and t.typtype in ('e', 'd')
      and not exists (select 1 from from_extension e where e.classid = 'pg_type'::regclass and e.objid = t.oid)
  union all
  select 'sequence', c.oid::regclass::text, coalesce((select string_agg(coalesce(r.rolname, 'public') || '=' || a.privilege_type, ',' order by r.rolname, a.privilege_type)
      from aclexplode(c.relacl) a left join pg_roles r on r.oid = a.grantee), 'default')
    from pg_class c where c.relkind = 'S' and c.relnamespace = 'public'::regnamespace
  union all
  select 'extension', e.extname, 'in schema ' || e.extnamespace::regnamespace from pg_extension e
  union all
  select 'event trigger', e.evtname, e.evtevent || ' ' || coalesce(e.evttags::text, '') || ' runs ' || e.evtfoid::regproc || ' state ' || e.evtenabled::text
    from pg_event_trigger e join pg_proc p on p.oid = e.evtfoid where p.pronamespace = 'public'::regnamespace
  union all
  select 'default privileges', d.defaclrole::regrole || ' in ' || coalesce(d.defaclnamespace::regnamespace::text, 'all') || ' on ' || d.defaclobjtype::text,
    (select string_agg(coalesce(r.rolname, 'public') || '=' || a.privilege_type, ',' order by r.rolname, a.privilege_type)
      from aclexplode(d.defaclacl) a left join pg_roles r on r.oid = a.grantee where a.privilege_type <> 'MAINTAIN')
    from pg_default_acl d where d.defaclnamespace = 'public'::regnamespace
  union all
  select 'bucket', b.id, 'public ' || coalesce(b.public, false) || ', limit ' || coalesce(b.file_size_limit::text, 'none') || ', types ' || coalesce(b.allowed_mime_types::text, 'any')
    from storage.buckets b
)
select d.kind, d.object, md5(d.definition) as fingerprint, d.definition,
  case d.kind
    when 'function' then exists (
      select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
        and d.object = 'public.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'
        and p.prosrc ~* '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|[a-z0-9._%+-]+@[a-z0-9-]+\.[a-z]{2,}')
    else d.definition ~* '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|[a-z0-9._%+-]+@[a-z0-9-]+\.[a-z]{2,}'
  end as check_for_personal_data
from described d
order by d.kind, d.object;
