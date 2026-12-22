-- A workout exercise must exist in movement_library, but the 15 cardio items the pickers offer live only in
-- cardio_modalities. The server refused them: the exercise vanished on iPhone, the whole workout on the website,
-- and a coach could not publish a plan with one. The rows are never picked automatically, only by a person.
insert into public.movement_library (
  id, name, pattern, disciplines, equipment, skill, stability_demand,
  can_fail_safely, rep_unit, rep_low, rep_high, loadable, fatigue_cost,
  contraindications, notes, entity_type, impact_level, review_status,
  youth_auto_assignable, adult_auto_assignable, tempo_applies, prescription_mode
)
select id, name, 'conditioning', '{"cardio"}', equipment, skill, 1,
  true, 'minutes', 10, 60, false, 3,
  contraindications, notes, 'cardio_modality', impact_level, 'internally_reviewed',
  false, false, false, 'interval'
from public.cardio_modalities
on conflict (id) do nothing;
