-- DRAFT until compared with the live project. Objects that exist live but in no migration.
alter table public.movement_library
  add column if not exists prescription_mode text,
  drop constraint if exists movement_library_tempo_class_check;

create or replace function public.rls_auto_enable() returns event_trigger
language plpgsql security definer set search_path = 'pg_catalog' as $$ begin end $$;
