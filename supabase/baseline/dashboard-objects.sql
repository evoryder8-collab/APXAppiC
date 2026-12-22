-- What the live project has and no migration creates, because it was made in the Supabase dashboard or by a
-- migration that never reached this repository. Taken from introspect.sql on 22 December 2026.
-- tools/rebuild-database.mjs runs it once, between 019 and the seed 015. Never run it on the live project.

alter table public.movement_library
  add column prescription_mode text not null default 'tempo_reps'
    constraint movement_library_prescription_mode_check check (prescription_mode in (
      'tempo_reps', 'quality_reps', 'hold', 'carry', 'contacts', 'breath', 'quality', 'distance', 'interval')),
  drop constraint movement_library_tempo_class_check,
  add constraint movement_library_tempo_class_check check (tempo_class in (
    'standard_compound', 'calf_soleus', 'calf_gastroc', 'hamstring_eccentric', 'glute_lockout', 'spinal_erector',
    'single_joint', 'lateral_delt', 'rotator_cuff', 'grip_and_small', 'adductor', 'core_braced', 'loaded_carry'));

alter table public.supplements add column archived boolean not null default false;
create index supplements_active_idx on public.supplements (user_id) where not archived;

-- A person can write these on the own profile, so nothing may ever read access or payment from them.
-- Access is decided by account_entitlements alone.
alter table public.profile
  add column avatar_path text,
  add column founding_member boolean not null default false,
  add column trial_started_at timestamptz,
  add column subscription_tier text,
  add column subscription_expires_at timestamptz;

create table public.beta_codes (
  code_hash text primary key,
  label text,
  claimed_by uuid references auth.users (id) on delete set null,
  claimed_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index beta_codes_one_per_account on public.beta_codes (claimed_by) where claimed_by is not null;
alter table public.beta_codes enable row level security;
revoke all on table public.beta_codes from public, anon, authenticated;

create function public.redeem_beta_code(p_code_hash text)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_claimed integer;
begin
  if v_user is null then
    return 'not_signed_in';
  end if;

  if exists (select 1 from public.beta_codes where claimed_by = v_user) then
    return 'already_redeemed';
  end if;

  update public.beta_codes
     set claimed_by = v_user,
         claimed_at = now()
   where code_hash = p_code_hash
     and claimed_by is null;

  get diagnostics v_claimed = row_count;

  if v_claimed = 0 then
    -- Unknown and already-taken are one answer on purpose: telling them apart
    -- lets someone test hashes to discover which codes exist.
    return 'invalid_or_used';
  end if;

  update public.profile
     set beta_code_redeemed = true,
         updated_at = now()
   where user_id = v_user;

  return 'ok';
end;
$$;
revoke all on function public.redeem_beta_code(text) from public, anon;

-- The dashboard switch "enable row level security on new tables", with the text Supabase publishes for it.
create function public.rls_auto_enable()
returns event_trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
DECLARE
  cmd record;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        EXECUTE format('alter table if exists %s enable row level security', cmd.object_identity);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$$;
do $$
begin
  create event trigger ensure_rls on ddl_command_end
    when tag in ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
    execute function public.rls_auto_enable();
exception when insufficient_privilege then
  -- A plain Postgres allows this only to a superuser. Every table here switches row security on by itself.
  raise notice 'ensure_rls was not created';
end;
$$;
