-- The meal plan of a person: one running plan, stored whole, written only through save_meal_plan.
-- Additive only. Apps that do not know meal plans never read or write any of this.

create table if not exists public.meal_plans (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  revision integer not null default 1,
  plan jsonb not null check (jsonb_typeof(plan) = 'object' and octet_length(plan::text) <= 262144),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  ended_at timestamptz
);
create index if not exists meal_plans_user_id_idx on public.meal_plans (user_id, created_at desc);
create unique index if not exists meal_plans_one_running_idx on public.meal_plans (user_id) where ended_at is null;

alter table public.meal_plans enable row level security;
revoke all on public.meal_plans from public, anon, authenticated;
grant select on public.meal_plans to authenticated;
drop policy if exists "own meal plans" on public.meal_plans;
create policy "own meal plans" on public.meal_plans for select to authenticated
  using (user_id = (select auth.uid()));

insert into public.feature_access_policy (feature, paid_only) values ('meal_plan', false)
  on conflict (feature) do nothing;

create or replace function public.meal_plan_paid_only()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce((select paid_only from public.feature_access_policy where feature = 'meal_plan'), false)
$$;

-- The same rule as train_together_allowed: a granted account or an active coaching seat,
-- and once paid_only is on, only a paid one.
create or replace function public.meal_plan_allowed(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.account_entitlements e
    where e.user_id = p_user and e.state = 'granted'
      and (e.expires_at is null or e.expires_at > statement_timestamp())
      and (not public.meal_plan_paid_only() or e.source in ('founding', 'app_store'))
  ) or exists (
    select 1 from public.coach_relationships r
    where r.client_user_id = p_user and r.status = 'active' and r.seat_state = 'active'
      and (not public.meal_plan_paid_only() or exists (
        select 1 from public.coach_profiles c where c.user_id = r.coach_user_id and c.status = 'active'))
  )
$$;

-- What an app asks before it offers the meal plan, so the gate can close without a new build.
create or replace function public.meal_plan_my_access()
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null then raise exception 'authentication required' using errcode = '42501'; end if;
  return jsonb_build_object('allowed', public.meal_plan_allowed(auth.uid()), 'paid_only', public.meal_plan_paid_only());
end
$$;

-- Stores the plan if the caller saw the newest one. If not, nothing is stored and the running plan
-- comes back to merge with; no row means the caller's plan has ended.
create or replace function public.save_meal_plan(p_id uuid, p_revision integer, p_plan jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_row public.meal_plans;
begin
  if v_user is null then raise exception 'authentication required' using errcode = '42501'; end if;
  if not public.meal_plan_allowed(v_user) then raise exception 'premium_required' using errcode = 'P0001'; end if;
  if exists (select 1 from public.meal_plans where id = p_id and user_id <> v_user) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if p_id is null or p_revision is null or jsonb_typeof(p_plan) is distinct from 'object'
     or p_plan ->> 'v' !~ '^[1-9][0-9]{0,3}$' or jsonb_typeof(p_plan -> 'v') is distinct from 'number' then
    raise exception 'invalid_plan' using errcode = '22023';
  end if;
  if octet_length(p_plan::text) > 262144 then raise exception 'plan_too_large' using errcode = '22023'; end if;

  -- An app that only knows an older version never writes over a newer plan.
  update public.meal_plans
     set plan = p_plan, revision = revision + 1, updated_at = now()
   where id = p_id and user_id = v_user and ended_at is null and revision = p_revision
     and (plan ->> 'v')::integer <= (p_plan ->> 'v')::integer
  returning * into v_row;
  if not found then
    -- Refused by either index if this plan was stored before or another one is running.
    insert into public.meal_plans (id, user_id, plan) values (p_id, v_user, p_plan)
      on conflict do nothing returning * into v_row;
  end if;
  if found then return jsonb_build_object('accepted', true, 'row', to_jsonb(v_row)); end if;

  select * into v_row from public.meal_plans where user_id = v_user and ended_at is null;
  return jsonb_build_object('accepted', false, 'row', case when found then to_jsonb(v_row) end);
end
$$;

-- Ending twice changes nothing. It works with the gate closed too: a person can always stop.
create or replace function public.end_meal_plan(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null then raise exception 'authentication required' using errcode = '42501'; end if;
  update public.meal_plans set ended_at = now(), updated_at = now()
   where id = p_id and user_id = auth.uid() and ended_at is null;
end
$$;

revoke all on function public.meal_plan_paid_only() from public, anon, authenticated;
revoke all on function public.meal_plan_allowed(uuid) from public, anon, authenticated;
revoke all on function public.meal_plan_my_access() from public, anon;
revoke all on function public.save_meal_plan(uuid, integer, jsonb) from public, anon;
revoke all on function public.end_meal_plan(uuid) from public, anon;
grant execute on function public.meal_plan_my_access() to authenticated;
grant execute on function public.save_meal_plan(uuid, integer, jsonb) to authenticated;
grant execute on function public.end_meal_plan(uuid) to authenticated;

-- An open app hears that the plan changed elsewhere.
do $$ begin alter publication supabase_realtime add table public.meal_plans; exception when duplicate_object then null; end $$;

notify pgrst, 'reload schema';
