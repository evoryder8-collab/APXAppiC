-- How often each person used an edge function that costs money or a shared free service.
-- No policies: only the functions (service role) read or write it.
create table if not exists public.function_uses (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  feature text not null,
  used_at timestamptz not null default now()
);
alter table public.function_uses enable row level security;
revoke all on table public.function_uses from public, anon, authenticated;
revoke all on sequence public.function_uses_id_seq from public, anon, authenticated;
grant select, insert, delete on table public.function_uses to service_role;
create index if not exists function_uses_person on public.function_uses (user_id, feature, used_at);
create index if not exists function_uses_everyone on public.function_uses (feature, used_at);

-- Takes one use before the call is made, or returns null when a limit is reached. A limit of null does not apply.
-- The lock lets requests for one feature count one after another, so parallel requests cannot all pass.
-- The caller deletes the row again when the provider failed.
create or replace function public.reserve_function_use(
  p_user_id uuid, p_feature text, p_per_minute integer, p_per_day integer, p_everyone_per_day integer
)
returns bigint
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_id bigint;
begin
  perform pg_advisory_xact_lock(hashtextextended('function_uses:' || p_feature, 0));
  delete from public.function_uses
    where user_id = p_user_id and feature = p_feature and used_at < now() - interval '1 day';
  if (select count(*) from public.function_uses
      where user_id = p_user_id and feature = p_feature and used_at > now() - interval '1 minute') >= p_per_minute
    or (select count(*) from public.function_uses
      where user_id = p_user_id and feature = p_feature) >= p_per_day
    or (select count(*) from public.function_uses
      where feature = p_feature and used_at > now() - interval '1 day') >= p_everyone_per_day
  then
    return null;
  end if;
  insert into public.function_uses (user_id, feature) values (p_user_id, p_feature) returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.reserve_function_use(uuid, text, integer, integer, integer) from public, anon, authenticated;
grant execute on function public.reserve_function_use(uuid, text, integer, integer, integer) to service_role;
