-- Guided plans can prescribe strength sessions on specific calendar dates.
alter table public.program_days
  drop constraint program_days_recovery_metadata_check,
  add constraint program_days_recovery_metadata_check check (
    (recovery_plan_id is null and recovery_target is null and recovery_source is null
      and (scheduled_date is null or day_type = 'strength'))
    or
    (scheduled_date is not null and recovery_plan_id is not null
      and recovery_target in ('joint','flexibility')
      and recovery_source in ('guided','external') and day_type = 'mobility')
  );

comment on column public.program_days.scheduled_date is
  'Exact local date for a prescribed strength or recovery session; null means weekly recurrence.';
