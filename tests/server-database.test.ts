import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { after, before, describe, test } from 'node:test'
import { CARDIO_MODALITIES, MOVEMENTS } from '../src/data/movements.ts'
import { postgresAvailable, startServerDatabase } from './fixtures/server-database.ts'

/* Everything in this file runs on a throwaway Postgres that is built from supabase/ and thrown away again. */
describe('server database', { skip: !postgresAvailable }, () => {
  let db: ReturnType<typeof startServerDatabase>
  const person = randomUUID()
  const coach = randomUUID()
  const mail = 'person@example.invalid'

  before(() => {
    db = startServerDatabase()
    db.sql(`insert into auth.users(id, email) values ('${person}', '${mail}'), ('${coach}', 'coach@example.invalid')`)
  })
  after(() => db?.stop())

  const catalogue = JSON.parse(readFileSync(new URL('../ios/APEXNative/APEX/Resources/exercise-catalog.json', import.meta.url), 'utf8'))
  const catalogueIds = [...new Set<string>([
    ...[...catalogue.exercises, ...catalogue.hingeOptions].map((item: { movementID: string }) => item.movementID),
    ...[...MOVEMENTS, ...CARDIO_MODALITIES].map((item) => item.id),
  ])]

  test('every catalogue movement can be saved in a workout', () => {
    assert.ok(catalogueIds.length > 500)
    const program = randomUUID()
    const day = randomUUID()
    db.as(person, `
      insert into public.programs(id, user_id, slug, name) values ('${program}', '${person}', 'catalogue', 'Catalogue');
      insert into public.program_days(id, user_id, program_id, weekday, name, day_type) values ('${day}', '${person}', '${program}', 1, 'Day', 'strength');`)
    const refused = db.as(person, `
      create function pg_temp.refused(movement text) returns boolean language plpgsql as $$ begin
        insert into public.exercises(id, user_id, program_day_id, name, movement_id)
          values (gen_random_uuid(), '${person}', '${day}', 'Exercise', movement);
        return false;
      exception when others then return true; end $$;
      select id from unnest('{${catalogueIds}}'::text[]) id where pg_temp.refused(id);`)
    assert.equal(refused, '')
  })

  test('a coach can publish every catalogue movement', () => {
    db.sql(`insert into public.coach_profiles(user_id, display_name, status) values ('${coach}', 'Coach', 'active')`)
    const invitation = JSON.parse(db.as(coach, `select public.coach_create_invitation('${mail}', array['workouts']);`))
    db.as(person, `select public.coach_accept_invitation('${invitation.token}');`, mail)
    const relationship = db.sql(`select id from public.coach_relationships where client_user_id = '${person}'`)
    const perPlan = 60
    for (let version = 0; version * perPlan < catalogueIds.length; version += 1) {
      const exercises = catalogueIds.slice(version * perPlan, (version + 1) * perPlan).map((movement_id) => ({
        id: randomUUID(), movement_id, name: 'Exercise', sets: 3, target_min: 8, target_max: 10, unit: 'reps', per_side: false,
        rest_seconds: 60, tempo_up_seconds: 1, tempo_down_seconds: 2, tempo_pause_seconds: 0, notes: '', optional: false,
      }))
      const plan = {
        title: 'Plan', objective: 'Strong', coach_note: '', review_date: '2027-01-10',
        checklist: { nutrition: true, workouts: true, supplements: true, hydration: true, schedule: true, review_date: true },
        sessions: [exercises.slice(0, 30), exercises.slice(30)].filter((day) => day.length).map((day, index) => ({
          id: randomUUID(), weekday: index + 1, name: 'Day', session_mode: 'guided', estimated_minutes: 30, warmup_note: '', exercises: day,
        })),
      }
      db.as(coach, `select public.coach_publish_plan('${relationship}', '${JSON.stringify(plan)}', ${version});`)
    }
    assert.equal(db.sql(`select count(*) from public.coach_plan_versions, jsonb_array_elements(plan -> 'sessions') day,
      jsonb_array_elements(day -> 'exercises')`), String(catalogueIds.length))
  })

  test('every lookup by owner or parent row that account deletion needs has an index', () => {
    const missing = db.sql(`
      with recursive personal(relid) as (
        select 'auth.users'::regclass::oid
        union
        select c.conrelid from pg_constraint c join personal p on p.relid = c.confrelid where c.contype = 'f' and c.confdeltype in ('c', 'r')
      )
      select distinct c.conrelid::regclass || '.' || a.attname from pg_constraint c join personal p on p.relid = c.confrelid
      join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
      where c.contype = 'f' and not exists (
        select 1 from pg_index i where i.indrelid = c.conrelid and i.indkey[0] = c.conkey[1] and (i.indpred is null or pg_get_expr(i.indpred, i.indrelid) = '(' || a.attname || ' IS NOT NULL)'))
      order by 1`)
    assert.equal(missing, '')
  })
})
