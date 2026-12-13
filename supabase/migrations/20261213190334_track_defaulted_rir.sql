-- Empty RIR remains unknown unless the athlete opted in at entry time.
alter table public.workout_logs
  add column if not exists rir_defaulted boolean not null default false;

-- Older clients can change the effort or skip a set without sending the new flag.
-- Runs after apex_normalize_workout_log, which clears the facts on skipped sets.
create or replace function public.apex_reset_defaulted_rir()
returns trigger
language plpgsql security invoker set search_path = ''
as $$
begin
  new.rir_defaulted := false;
  return new;
end;
$$;
revoke all on function public.apex_reset_defaulted_rir() from public, anon, authenticated;

drop trigger if exists apex_reset_defaulted_rir on public.workout_logs;
create trigger apex_reset_defaulted_rir
  before insert or update on public.workout_logs
  for each row
  when (new.rir_defaulted and (new.rir is distinct from 0 or new.skipped or coalesce(new.reps, 0) <= 0))
  execute function public.apex_reset_defaulted_rir();
