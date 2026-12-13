-- Register the rack-supported lunge with optional single-dumbbell loading.
insert into public.movement_library (
  id, name, pattern, disciplines, primary_muscles, secondary_muscles, equipment,
  skill, stability_demand, can_fail_safely, needs_spotter, needs_safeties,
  unilateral, setup_seconds, rep_unit, rep_low, rep_high, loadable,
  min_increment_kg, fatigue_cost, contraindications, substitutions,
  youth_safe, glute_emphasis, notes,
  entity_type, prescription_schema, secondary_patterns, stabilizer_muscles,
  equipment_any_of, fail_safe_conditions, technical_complexity, is_ballistic,
  impact_level, is_overhead, is_axial_load, requires_bail_skill, prerequisites,
  family, variant, review_status, youth_auto_assignable, adult_auto_assignable,
  coached_only, youth_rep_floor, implementations, sequence_steps,
  space_requirement, role, peak_tension, tempo_applies, tempo_class,
  prescription_mode
) values (
  'flying_lunge', 'Flying Lunge', 'lunge', '{"strength","calisthenics"}', '{"quadriceps","glutes"}', '{"hamstrings","glute_medius"}', '{"rack"}',
  2, 2, true, false, false,
  true, 10, 'reps', 8, 12, false,
  null, 3, '{"knee_deep_flexion"}', '{}',
  false, true, 'Hold the rack on the side of your planted leg. Let one optional dumbbell hang from the opposite hand. Bend your standing knee and fold your chest toward your thigh as your free leg reaches back. Keep your shin upright or slightly forward. Rise on the same leg, then switch after the set.',
  'resistance_dynamic', 'sets_reps_load', '{}', '{"core"}',
  '[]'::jsonb, '{}', 2, false,
  'none', false, false, false, '{}',
  'flying_lunge', null, 'internally_reviewed', false, false,
  false, null, '[]'::jsonb, '{}',
  'minimal', 'primary', 'lengthened', true, 'standard_compound',
  'tempo_reps'
) on conflict (id) do nothing;

insert into public.movement_aliases (alias, movement_id) values
  ('Dumbbell Flying Lunge', 'flying_lunge'),
  ('Flying Lunges', 'flying_lunge'),
  ('Single-Dumbbell Flying Lunge', 'flying_lunge'),
  ('Supported Floating Lunge', 'flying_lunge'),
  ('Supported Flying Lunge', 'flying_lunge')
on conflict (alias) do nothing;
