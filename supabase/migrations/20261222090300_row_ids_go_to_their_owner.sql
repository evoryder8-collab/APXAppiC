-- Both clients build many row ids from the account id and something like the date, so that a phone and a browser
-- that are offline make the same row. People in a shared workout know each other's account id. One of them could
-- store a row under an id that the other person's app is going to need, and that person's save was then refused
-- for good by every installed build.
--
-- Nothing is refused here. When a new row needs an id that another account holds, the server works out whether the
-- id belongs to the owner of the new row. If it does, the other row moves to a random id and the save goes through.
-- Every other insert behaves as before, and costs one lookup by primary key.

-- The id both clients make: APEXStableID on the phone, src/lib/ids.ts and src/orbit/domain/ids.ts in the browser.
create or replace function public.client_row_id(p_input text)
returns uuid
language plpgsql
immutable
strict
set search_path = ''
as $$
declare
  v_bytes constant bytea := convert_to(p_input, 'UTF8');
  v_hash bigint;
  v_hex text := '';
begin
  foreach v_hash in array array[2166136261, 2654435769, 2246822507, 3266489909] loop
    for i in 0 .. length(v_bytes) - 1 loop
      v_hash := ((v_hash # get_byte(v_bytes, i)) * 16777619) & 4294967295;
    end loop;
    v_hash := v_hash # (v_hash >> 16);
    v_hash := (v_hash * 2146121005) & 4294967295;
    v_hash := v_hash # (v_hash >> 15);
    v_hex := v_hex || lpad(to_hex(v_hash), 8, '0');
  end loop;
  v_hex := overlay(v_hex placing '4' from 13);
  return overlay(v_hex placing to_hex((get_byte(decode('0' || substr(v_hex, 17, 1), 'hex'), 0) & 3) | 8) from 17)::uuid;
end;
$$;

-- Whether the id of a row is one that the app of its owner makes. Only fixed words, dates, numbers, rooms the person
-- was in and ids that passed this same check go into the comparison. Text or ids a person can choose freely would let
-- somebody search for a "proof" that fits another person's row.
create or replace function public.row_id_is_own(p_table text, p_row jsonb)
returns boolean
language plpgsql
stable
set search_path = ''
as $$
declare
  v_user constant text := lower(p_row ->> 'user_id');
  v_owner constant uuid := v_user::uuid;
  v_rooms uuid[];
  v_inputs text[];
begin
  if p_table in ('program_days', 'exercises') then
    v_rooms := array(
      select id from public.group_workouts where host_user_id = v_owner
      union select group_workout_id from public.group_workout_members where user_id = v_owner);
  end if;
  case p_table
  when 'daily_logs' then
    v_inputs := array['daily-log:' || v_user || ':' || (p_row ->> 'date')];
  when 'health_metrics' then
    v_inputs := array['health-metric:' || v_user || ':' || (p_row ->> 'date')];
  when 'rpg_snapshots' then
    v_inputs := array['rpg-snapshot:' || v_user || ':' || (p_row ->> 'date')];
  when 'hydration_events' then
    v_inputs := array[
      'hydration-legacy:' || v_user || ':' || (p_row ->> 'local_date'),
      'hydration-food:' || v_user || ':' || (p_row ->> 'local_date')];
  when 'hydration_presets' then
    v_inputs := array(
      select 'hydration-preset:' || v_user || ':00000000-0000-4000-8000-000000000' || template
      from unnest(array['190', '251', '252', '253', '350', '500']) template);
  when 'programs' then
    v_inputs := array[
      'custom-workout-program:' || v_user || ':custom',
      'train-together-program:' || v_user || ':group',
      v_user || ':training-induction:program:transition',
      v_user || ':training-induction:program:main'];
  when 'program_days' then
    v_inputs := array['quick-log-day:' || v_user || ':' || public.client_row_id('custom-workout-program:' || v_user || ':custom')]
      || array(select 'train-together-day:' || v_user || ':' || room from unnest(v_rooms) room)
      -- A starter plan that is made again gets a new generation in its ids.
      || array(
        select v_user || ':training-induction:' || slug || ':day:' || (p_row ->> 'weekday')
          || case when generation > 0 then ':generation:' || generation else '' end
        from unnest(array['transition', 'main']) slug cross join generate_series(0, 20) generation);
  when 'exercises' then
    v_inputs := array(
        select 'train-together-exercise:' || v_user || ':' || room || ':' || (p_row ->> 'sort_order')
        from unnest(v_rooms) room)
      || array(
        select v_user || ':training-induction:' || slug || ':day:' || day.weekday
          || case when (p_row ->> 'is_lite')::boolean then ':lite:' else ':full:' end || (p_row ->> 'sort_order')
          || case when generation > 0 then ':generation:' || generation else '' end
        from public.program_days day
        cross join unnest(array['transition', 'main']) slug cross join generate_series(0, 20) generation
        where day.id = (p_row ->> 'program_day_id')::uuid and day.user_id = v_owner);
  when 'workout_sessions' then
    v_inputs := array(
      select unnest(array[
        'guided-workout-receipt:' || v_user || ':' || upper(day.id::text) || ':' || (p_row ->> 'date') || ':' || (p_row ->> 'is_lite')
          || ':' || to_char(started.at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'guided-session:' || day.id || ':' || v_user || ':' || to_char(started.at, 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')])
      from public.program_days day
      cross join lateral (select (p_row ->> 'started_at')::timestamptz at time zone 'UTC' as at) started
      where day.id = (p_row ->> 'program_day_id')::uuid and day.user_id = v_owner
        and public.row_id_is_own('program_days', to_jsonb(day)));
  when 'workout_logs' then
    v_inputs := array(
      select unnest(array_append(
        array(select 'workout-set:' || session.id || ':' || v_user || ':' || position from generate_series(0, 299) position),
        (select 'guided-workout-log:' || v_user || ':' || upper(session.id::text) || ':' || upper(exercise.id::text) || ':' || (p_row ->> 'set_no')
          from public.exercises exercise
          where exercise.id = (p_row ->> 'exercise_id')::uuid and exercise.user_id = v_owner
            and public.row_id_is_own('exercises', to_jsonb(exercise)))))
      from public.workout_sessions session
      where session.id = (p_row ->> 'session_id')::uuid and session.user_id = v_owner
        and public.row_id_is_own('workout_sessions', to_jsonb(session)));
  when 'activity_logs' then
    v_inputs := array(
      select 'activity-log:workout:' || session.id || suffix || ':' || v_user || ':' || (p_row ->> 'date')
      from public.workout_sessions session cross join unnest(array['', ':focus-t25']) suffix
      where session.user_id = v_owner and session.date = (p_row ->> 'date')::date
        and public.row_id_is_own('workout_sessions', to_jsonb(session)));
  end case;
  return exists (select 1 from unnest(v_inputs) input where public.client_row_id(input) = (p_row ->> 'id')::uuid);
end;
$$;

create or replace function public.give_row_id_to_its_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_holder uuid;
  v_free constant uuid := gen_random_uuid();
begin
  execute format('select user_id from public.%I where id = $1', tg_table_name) into v_holder using new.id;
  -- Ordinary saves end here and pay for nothing below.
  if v_holder is null or v_holder = new.user_id then
    return new;
  end if;
  begin
    if not public.row_id_is_own(tg_table_name, to_jsonb(new)) then
      return new;
    end if;
    -- The other account keeps its row and everything below it. One statement, so the foreign keys see both sides moved.
    case tg_table_name
    when 'programs' then
      with moved as (update public.programs set id = v_free where id = new.id)
      update public.program_days set program_id = v_free where program_id = new.id;
    when 'program_days' then
      with moved as (update public.program_days set id = v_free where id = new.id),
        sessions as (update public.workout_sessions set program_day_id = v_free where program_day_id = new.id)
      update public.exercises set program_day_id = v_free where program_day_id = new.id;
    when 'exercises' then
      with moved as (update public.exercises set id = v_free where id = new.id)
      update public.workout_logs set exercise_id = v_free where exercise_id = new.id;
    when 'workout_sessions' then
      with moved as (update public.workout_sessions set id = v_free where id = new.id)
      update public.workout_logs set session_id = v_free where session_id = new.id;
    else
      execute format('update public.%I set id = $1 where id = $2', tg_table_name) using v_free, new.id;
    end case;
  exception when others then
    -- Nothing has moved, and the insert meets the primary key as it did before this trigger.
    return new;
  end;
  return new;
end;
$$;

-- Only the trigger uses these, and it runs as the owner of the tables.
revoke all on function public.client_row_id(text) from public, anon, authenticated, service_role;
revoke all on function public.row_id_is_own(text, jsonb) from public, anon, authenticated, service_role;
revoke all on function public.give_row_id_to_its_owner() from public, anon, authenticated, service_role;

do $$
declare
  v_table text;
begin
  foreach v_table in array array[
    'daily_logs', 'health_metrics', 'rpg_snapshots', 'hydration_events', 'hydration_presets', 'programs',
    'program_days', 'exercises', 'workout_sessions', 'workout_logs', 'activity_logs'
  ] loop
    execute format('create or replace trigger give_row_id_to_its_owner before insert on public.%I
      for each row execute function public.give_row_id_to_its_owner()', v_table);
  end loop;
end;
$$;
