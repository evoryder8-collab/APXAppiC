import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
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
  const addPerson = () => {
    const id = randomUUID()
    db.sql(`insert into auth.users(id, email) values ('${id}', '${id}@example.invalid')`)
    return id
  }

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

  describe('limits on edge functions', () => {
    const reserve = (person: string, feature: string, perMinute: number | null, perDay: number, everyone: number | null) =>
      `select coalesce(public.reserve_function_use('${person}', '${feature}', ${perMinute}, ${perDay}, ${everyone})::text, 'refused');`
    const asServer = (statement: string) => db.sql(`set role service_role; ${statement}`)

    test('a thousand requests at once stay inside the limit of each person and of everyone', async () => {
      // The first person sends half of the requests, so both limits are reached.
      const people = Array.from({ length: 5 }, () => addPerson())
      const answers = await Promise.all(Array.from({ length: 40 }, (_, connection) => new Promise<string>((resolve, reject) => {
        const psql = spawn('psql', [...db.connection('postgres'), '-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1'])
        let output = ''
        psql.stdout.on('data', (chunk) => { output += chunk })
        psql.on('error', reject)
        psql.on('close', (code) => code === 0 ? resolve(output) : reject(new Error(`psql ended with ${code}`)))
        psql.stdin.end('set role service_role;' + Array.from({ length: 25 }, (_, index) =>
          reserve(people[index % 2 ? 0 : 1 + (connection + index / 2) % 4], 'workout-voice', null, 100, 400)).join('\n'))
      })))
      const lines = answers.join('').trim().split('\n')
      assert.equal(lines.length, 1_000)
      assert.equal(lines.filter((line) => line !== 'refused').length, 400)
      assert.equal(db.sql('select max(uses) from (select count(*) uses from public.function_uses group by user_id) person'), '100')
    })

    test('a request waits for the one before it to be counted', async () => {
      const person = addPerson()
      const earlier = spawn('psql', [...db.connection('postgres'), '-X', '-q', '-At'])
      try {
        await new Promise((resolve, reject) => {
          earlier.stdout.once('data', resolve)
          earlier.once('error', reject)
          earlier.stdin.write(`begin; ${reserve(person, 'orbit-geo', null, 1, null)}\n`)
        })
        assert.throws(() => db.sql(`set lock_timeout = '300ms'; ${reserve(person, 'orbit-geo', null, 1, null)}`), /lock timeout/)
      } finally {
        earlier.stdin.end('commit;')
        await new Promise((resolve) => earlier.once('close', resolve))
      }
      assert.equal(asServer(reserve(person, 'orbit-geo', null, 1, null)), 'refused')
    })

    test('a use that was given back can be taken again, and old uses stop counting', () => {
      const person = addPerson()
      const ask = () => asServer(reserve(person, 'orbit-geo', 2, 3, null))
      const first = ask()
      ask()
      assert.equal(ask(), 'refused', 'two in a minute')
      asServer(`delete from public.function_uses where id = ${first}`)
      assert.notEqual(ask(), 'refused')
      db.sql(`update public.function_uses set used_at = now() - interval '2 minutes' where user_id = '${person}'`)
      assert.notEqual(ask(), 'refused')
      assert.equal(ask(), 'refused', 'three in a day')
      db.sql(`update public.function_uses set used_at = now() - interval '25 hours' where user_id = '${person}'`)
      assert.notEqual(ask(), 'refused')
      assert.notEqual(asServer(reserve(addPerson(), 'orbit-geo', 2, 3, null)), 'refused', 'another person is not affected')
    })

    test('a signed-in person can neither use up nor read or clear the limits', () => {
      const person = addPerson()
      for (const statement of [
        reserve(person, 'workout-voice', null, 100, 400),
        'select * from public.function_uses',
        'delete from public.function_uses',
      ]) assert.throws(() => db.as(person, statement), /permission denied/)
    })
  })
})
