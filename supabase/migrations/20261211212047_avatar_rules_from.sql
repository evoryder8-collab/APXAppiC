-- The first day an account is scored by the current Avatar rules: Core Strength, and drills and
-- trunk work feeding bars. Every client replays the days before it by the old rules, so no stored
-- score moves. The first new client writes it in a write of this column alone; older apps never
-- name it, and their settings writes leave it intact.
alter table public.settings add column avatar_rules_from date;
comment on column public.settings.avatar_rules_from is
  'First day scored by the current Avatar rules. Earlier days replay unchanged. The earliest day written wins.';

-- A later day, or a whole-row settings upsert carrying null or a stale day, never moves it later.
-- No day is before 2026-12-11, the day these rules shipped, so no client can rescore older days.
create function public.keep_earliest_avatar_rules_from() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    new.avatar_rules_from := least(old.avatar_rules_from, new.avatar_rules_from);
  end if;
  if new.avatar_rules_from < date '2026-12-11' then
    new.avatar_rules_from := date '2026-12-11';
  end if;
  return new;
end;
$$;
revoke all on function public.keep_earliest_avatar_rules_from() from public, anon, authenticated;
create trigger keep_earliest_avatar_rules_from before insert or update of avatar_rules_from on public.settings
  for each row execute function public.keep_earliest_avatar_rules_from();
