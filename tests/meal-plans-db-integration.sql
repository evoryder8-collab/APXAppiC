-- Meal plans: whose they are, how two phones share one, the gate, and what a deleted account leaves. Everything rolls back.
begin;

create temporary table tt_users(label text primary key, id uuid not null) on commit drop;
insert into tt_users values
  ('ann', 'a1111111-1111-4111-8111-1111111111a1'),
  ('bob', 'b2222222-2222-4222-8222-2222222222b2'),
  ('locked', 'c3333333-3333-4333-8333-3333333333c3'),
  ('coach', 'd4444444-4444-4444-8444-4444444444d4'),
  ('client', 'e5555555-5555-4555-8555-5555555555e5'),
  ('founder', 'f6666666-6666-4666-8666-6666666666f6'),
  ('payer', 'a7777777-7777-4777-8777-7777777777a7');
grant select on tt_users to authenticated;

insert into auth.users(id, email) select id, label || '@meal-plans.invalid' from tt_users;
insert into public.profile(id, user_id, display_name)
select gen_random_uuid(), id, initcap(label) || ' Example' from tt_users;
update public.account_entitlements set state = 'locked' where user_id in (select id from tt_users where label in ('locked', 'client'));
update public.account_entitlements set source = 'founding', expires_at = null where user_id = (select id from tt_users where label = 'founder');
update public.account_entitlements set source = 'app_store' where user_id = (select id from tt_users where label = 'payer');
insert into public.coach_profiles(user_id, display_name, status)
select id, 'Coach Example', 'active' from tt_users where label = 'coach';
insert into public.coach_relationships(coach_user_id, client_user_id, offered_scopes, consented_scopes)
select (select id from tt_users where label = 'coach'), (select id from tt_users where label = 'client'), array['workouts'], array['workouts'];

create or replace function pg_temp.act_as(p_label text) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', (select id from tt_users where label = p_label), 'role', 'authenticated')::text, true),
    set_config('request.jwt.claim.sub', (select id::text from tt_users where label = p_label), true);
$$;
create or replace function pg_temp.fails(p_sql text, p_message text) returns boolean language plpgsql as $$
begin
  execute p_sql;
  return false;
exception when others then
  if sqlerrm <> p_message then raise exception 'expected "%" from %, got "%"', p_message, left(p_sql, 200), sqlerrm; end if;
  return true;
end;
$$;

-- An app calls everything below as a signed-in person, never as the owner of the database.
set local role authenticated;

do $$
declare
  phone constant uuid := '10000000-0000-4000-8000-000000000001';
  laptop constant uuid := '10000000-0000-4000-8000-000000000002';
  later constant uuid := '10000000-0000-4000-8000-000000000003';
  plan jsonb := '{"v":1,"answers":{"diet":"everything","leaveOut":[]},"days":{},"fromANewerApp":{"kept":true}}';
  reply jsonb;
begin
  -- The first save stores the whole plan, fields this server has never heard of included.
  perform pg_temp.act_as('ann');
  reply := public.save_meal_plan(phone, 0, plan);
  if not (reply ->> 'accepted')::boolean or (reply -> 'row' ->> 'revision')::int <> 1 or reply -> 'row' -> 'plan' <> plan
     or (reply -> 'row' ->> 'user_id')::uuid <> auth.uid() then raise exception 'the first save %', reply; end if;

  -- Two phones: the second never starts another plan beside the running one, it gets that one to merge with.
  reply := public.save_meal_plan(laptop, 0, plan || '{"seed":2}');
  if (reply ->> 'accepted')::boolean or (reply -> 'row' ->> 'id')::uuid <> phone then raise exception 'a second running plan %', reply; end if;
  if (select count(*) from public.meal_plans) <> 1 then raise exception 'two plans were stored'; end if;

  -- Old revision: refused with the newest row, and nothing is overwritten.
  reply := public.save_meal_plan(phone, 1, plan || '{"seed":3}');
  if not (reply ->> 'accepted')::boolean or (reply -> 'row' ->> 'revision')::int <> 2 then raise exception 'the second save %', reply; end if;
  reply := public.save_meal_plan(phone, 1, plan || '{"seed":4}');
  if (reply ->> 'accepted')::boolean or (reply -> 'row' ->> 'revision')::int <> 2 or (reply -> 'row' -> 'plan' ->> 'seed')::int <> 3 then
    raise exception 'an old revision %', reply;
  end if;
  reply := public.save_meal_plan(phone, 2, reply -> 'row' -> 'plan' || '{"seed":4}');
  if not (reply ->> 'accepted')::boolean or (reply -> 'row' ->> 'revision')::int <> 3 then raise exception 'the merged save %', reply; end if;

  -- An app that only writes version 1 never overwrites a newer plan, not even with the right revision.
  reply := public.save_meal_plan(phone, 3, plan || '{"v":2}');
  if not (reply ->> 'accepted')::boolean then raise exception 'a newer version %', reply; end if;
  reply := public.save_meal_plan(phone, 4, plan);
  if (reply ->> 'accepted')::boolean or (reply -> 'row' -> 'plan' ->> 'v')::int <> 2 then raise exception 'an older version overwrote %', reply; end if;

  -- What is not a plan is not stored.
  for reply in select * from unnest(array['[]', '"x"', 'null', '{}', '{"v":"1"}', '{"v":0}', '{"v":-1}', '{"v":1.5}', '{"v":null}']::jsonb[]) loop
    if not pg_temp.fails(format('select public.save_meal_plan(%L, 4, %L)', phone, reply), 'invalid_plan') then raise exception 'stored %', reply; end if;
  end loop;
  if not pg_temp.fails(format('select public.save_meal_plan(%L, 4, null)', phone), 'invalid_plan')
     or not pg_temp.fails(format('select public.save_meal_plan(null, 4, %L)', plan), 'invalid_plan')
     or not pg_temp.fails(format('select public.save_meal_plan(%L, null, %L)', phone, plan), 'invalid_plan') then raise exception 'a missing argument was stored'; end if;

  -- Too large: 256 KB is the limit, and just below it still fits.
  if not pg_temp.fails(format('select public.save_meal_plan(%L, 4, %L)', phone, jsonb_build_object('v', 2, 'x', repeat('a', 262144))), 'plan_too_large') then
    raise exception 'a plan above the limit was stored';
  end if;
  reply := public.save_meal_plan(phone, 4, jsonb_build_object('v', 2, 'x', repeat('a', 262144 - 17)));
  if not (reply ->> 'accepted')::boolean then raise exception 'a plan at the limit was refused'; end if;

  -- Wrong owner: another account can neither read, change nor end it, and its own plan is untouched by the attempt.
  perform pg_temp.act_as('bob');
  if exists (select 1 from public.meal_plans) then raise exception 'another account reads the plan'; end if;
  if not pg_temp.fails(format('select public.save_meal_plan(%L, 5, %L)', phone, plan || '{"v":2}'), 'not_allowed') then
    raise exception 'another account wrote the plan';
  end if;
  perform public.end_meal_plan(phone);
  perform pg_temp.act_as('ann');
  if not exists (select 1 from public.meal_plans where id = phone and ended_at is null and revision = 5) then raise exception 'another account changed the plan'; end if;

  -- Ended: a late save from the other phone does not bring it back, ending again is quiet, and a new plan can start.
  perform public.end_meal_plan(phone);
  perform public.end_meal_plan(phone);
  reply := public.save_meal_plan(phone, 5, plan || '{"v":2}');
  if (reply ->> 'accepted')::boolean or reply -> 'row' <> 'null'::jsonb then raise exception 'an ended plan came back %', reply; end if;
  reply := public.save_meal_plan(later, 0, plan);
  if not (reply ->> 'accepted')::boolean then raise exception 'no new plan after ending %', reply; end if;
  reply := public.save_meal_plan(phone, 5, plan || '{"v":2}');
  if (reply ->> 'accepted')::boolean or (reply -> 'row' ->> 'id')::uuid <> later then raise exception 'the ended plan met the new one %', reply; end if;

  -- No way around the functions.
  if not pg_temp.fails('update public.meal_plans set revision = 9', 'permission denied for table meal_plans')
     or not pg_temp.fails('delete from public.meal_plans', 'permission denied for table meal_plans')
     or not pg_temp.fails(format('insert into public.meal_plans (id, user_id, plan) values (gen_random_uuid(), %L, %L)', auth.uid(), plan), 'permission denied for table meal_plans')
     or not pg_temp.fails('select public.meal_plan_allowed(auth.uid())', 'permission denied for function meal_plan_allowed') then
    raise exception 'a direct way in';
  end if;

  -- The gate with paid_only off: granted accounts and coached clients, not a locked account.
  if public.meal_plan_my_access() <> '{"allowed":true,"paid_only":false}' then raise exception 'access of a granted account'; end if;
  perform pg_temp.act_as('client');
  if not (public.save_meal_plan(gen_random_uuid(), 0, plan) ->> 'accepted')::boolean then raise exception 'a coached client was refused'; end if;
  perform pg_temp.act_as('locked');
  if (public.meal_plan_my_access() ->> 'allowed')::boolean then raise exception 'a locked account has access'; end if;
  if not pg_temp.fails(format('select public.save_meal_plan(gen_random_uuid(), 0, %L)', plan), 'premium_required') then
    raise exception 'a locked account saved a plan';
  end if;

  -- Nobody.
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  if exists (select 1 from public.meal_plans)
     or not pg_temp.fails(format('select public.save_meal_plan(gen_random_uuid(), 0, %L)', plan), 'authentication required')
     or not pg_temp.fails(format('select public.end_meal_plan(%L)', later), 'authentication required')
     or not pg_temp.fails('select public.meal_plan_my_access()', 'authentication required') then raise exception 'someone signed out got in'; end if;
end$$;

reset role;
do $$
begin
  if has_table_privilege('anon', 'public.meal_plans', 'select') or has_function_privilege('anon', 'public.save_meal_plan(uuid,integer,jsonb)', 'execute')
     or has_function_privilege('anon', 'public.end_meal_plan(uuid)', 'execute') or has_function_privilege('anon', 'public.meal_plan_my_access()', 'execute') then
    raise exception 'anon can reach meal plans';
  end if;
  if exists (select 1 from tt_users u where public.meal_plan_allowed(u.id) is distinct from public.train_together_allowed(u.id)) then
    raise exception 'the open gate differs from the one of train together';
  end if;
end$$;

-- The gate closed later, from the server alone. Who had a plan can still read and end it.
update public.feature_access_policy set paid_only = true where feature = 'meal_plan';
set local role authenticated;
do $$
declare
  plan constant jsonb := '{"v":1}';
  who text;
begin
  perform pg_temp.act_as('ann');
  if public.meal_plan_my_access() <> '{"allowed":false,"paid_only":true}' then raise exception 'the closed gate still lets a free account in'; end if;
  if not pg_temp.fails(format('select public.save_meal_plan(%L, 1, %L)', '10000000-0000-4000-8000-000000000003', plan), 'premium_required') then
    raise exception 'a free account saved behind the closed gate';
  end if;
  if (select count(*) from public.meal_plans where ended_at is null) <> 1 then raise exception 'the plan can no longer be read'; end if;
  perform public.end_meal_plan('10000000-0000-4000-8000-000000000003');
  if exists (select 1 from public.meal_plans where ended_at is null) then raise exception 'the plan could not be ended'; end if;
  foreach who in array array['founder', 'payer'] loop
    perform pg_temp.act_as(who);
    if not (public.save_meal_plan(gen_random_uuid(), 0, plan) ->> 'accepted')::boolean then raise exception '% was refused', who; end if;
  end loop;
  perform pg_temp.act_as('client');
  if not (public.meal_plan_my_access() ->> 'allowed')::boolean then raise exception 'the client of an active coach was refused'; end if;
end$$;
reset role;

-- A deleted account leaves no plan, running or ended.
do $$
begin
  if (select count(*) from public.meal_plans where user_id = (select id from tt_users where label = 'ann')) <> 2 then raise exception 'ann should have two ended plans'; end if;
  perform pg_temp.act_as('ann');
  perform public.delete_my_account(auth.uid());
  if exists (select 1 from public.meal_plans where user_id = (select id from tt_users where label = 'ann')) then raise exception 'a plan outlived its account'; end if;
  if not exists (select 1 from public.meal_plans where user_id = (select id from tt_users where label = 'payer')) then raise exception 'someone else lost a plan'; end if;
end$$;

select 'meal plans checks passed' as result;
rollback;
