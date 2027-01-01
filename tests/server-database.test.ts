import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { after, before, describe, test } from 'node:test'
import { fileURLToPath } from 'node:url'
import dishes from '../shared/cookbook/dishes.json' with { type: 'json' }
import foods from '../shared/cookbook/foods.json' with { type: 'json' }
import { CARDIO_MODALITIES, MOVEMENTS } from '../src/data/movements.ts'
import { changePlan, endPlan, NO_PLAN, storedPlan, syncPlan, type PlanServer, type SaveReply } from '../src/lib/cookbook/planStore.ts'
import type { Cookbook, MealPlan } from '../src/lib/cookbook/types.ts'
import { scopedUuid } from '../src/lib/ids.ts'
import { generateTrainingPlan } from '../src/lib/trainingInduction.ts'
import { weighedProfile } from '../src/lib/strengthProgress.ts'
import { saveChangedColumns, type PendingSyncOperation } from '../src/lib/sync.ts'
import { guidedSessionId } from '../src/lib/workoutSession.ts'
import { rebuildOrder } from '../tools/rebuild-database.mjs'
import { postgresAvailable, startServerDatabase } from './fixtures/server-database.ts'

/* Everything in this file runs on a throwaway Postgres that is built from supabase/ and thrown away again. */
describe('server database', { skip: !postgresAvailable }, () => {
  let db: ReturnType<typeof startServerDatabase>
  const person = randomUUID()
  const coach = randomUUID()
  const mail = 'person@example.invalid'

  const snapshot = '20261222175428'
  let rebuilt: string

  before(() => {
    const files = rebuildOrder()
    const newer = files.filter((file) => (/\/(\d{14})_/.exec(file)?.[1] ?? '') > snapshot)
    db = startServerDatabase(files.filter((file) => !newer.includes(file)))
    rebuilt = db.sql(`select fingerprint || E'\\t' || kind || E'\\t' || object from (${
      readFileSync(new URL('../supabase/baseline/introspect.sql', import.meta.url), 'utf8').replace(/;\s*$/, '')}) described`)
    db.apply(newer)
    db.sql(`insert into auth.users(id, email) values ('${person}', '${mail}'), ('${coach}', 'coach@example.invalid')`)
  })
  after(() => db?.stop())
  const addPerson = () => {
    const id = randomUUID()
    db.sql(`insert into auth.users(id, email) values ('${id}', '${id}@example.invalid')`)
    return id
  }

  test('the repository builds the database that is live', () => {
    const objects = (list: string) => new Map(list.trim().split('\n').map((line) => [line.slice(33), line.slice(0, 32)]))
    const live = objects(readFileSync(new URL(`../supabase/baseline/live-${snapshot}.txt`, import.meta.url), 'utf8'))
    const here = objects(rebuilt)
    const different = [...new Set([...live.keys(), ...here.keys()])].filter((name) => live.get(name) !== here.get(name))
    const explained = [
      // Belongs to the Supabase platform, not to this project.
      'default privileges\tsupabase_admin in public on S', 'default privileges\tsupabase_admin in public on f',
      'default privileges\tsupabase_admin in public on r', 'extension\tpg_stat_statements', 'extension\tsupabase_vault',
      'table\trealtime.messages',
      // Needs a superuser here. Live also lets everybody call its function, which Postgres refuses for event triggers.
      'event trigger\tensure_rls', 'function\tpublic.rls_auto_enable()',
    ]
    // Postgres before 16 prints the same view with longer column names.
    if (Number(db.sql('show server_version_num')) < 160000) explained.push('table\tpublic.fitness_brain_shadow_review')
    assert.deepEqual(different.sort(), explained.sort())
  })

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

  test('an open app hears of a changed meal plan, and the migration can run twice', () => {
    const live = () => db.sql(`select count(*) from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'meal_plans'`)
    assert.equal(live(), '1')
    db.apply([fileURLToPath(new URL('../supabase/migrations/20261231101859_meal_plans.sql', import.meta.url))])
    assert.equal(live(), '1')
  })

  test('an open app hears of a drink, but nothing wakes the old builds, and the migration can run twice', () => {
    const live = () => db.sql(`select string_agg(tablename, ' ' order by tablename) from pg_publication_tables where pubname = 'supabase_realtime'
      and tablename in ('hydration_events', 'hydration_presets', 'hydration_preferences', 'fitness_evidence', 'orbit_shoes', 'orbit_segments', 'orbit_posters', 'orbit_inductions')`)
    assert.equal(live(), 'fitness_evidence hydration_events hydration_preferences hydration_presets')
    db.apply([fileURLToPath(new URL('../supabase/migrations/20261231235256_live_drinks_and_fitness.sql', import.meta.url))])
    assert.equal(live(), 'fitness_evidence hydration_events hydration_preferences hydration_presets')
  })

  // The other *-db-integration.sql files bring their own smaller database or need an account that exists.
  for (const script of ['coach-access-revocation', 'coach-avatar-coverage', 'meal-edit-snapshot', 'train-together', 'meal-plans']) {
    test(`tests/${script}-db-integration.sql passes`, () => {
      db.apply([fileURLToPath(new URL(`./${script}-db-integration.sql`, import.meta.url))])
    })
  }

  test('a coach reads the same current weight as the client', () => {
    const [client, trainer, relationship] = [addPerson(), addPerson(), randomUUID()]
    const [today, later] = [0, 2].map((days) => new Date(Date.now() + days * 86_400_000).toISOString().slice(0, 10))
    db.sql(`insert into public.profile(id, user_id, display_name, weight_kg) values ('${client}', '${client}', 'Client', 82)
        on conflict (user_id) do update set weight_kg = 82;
      insert into public.coach_profiles(user_id, display_name, status) values ('${trainer}', 'Coach', 'active');
      insert into public.coach_relationships(id, coach_user_id, client_user_id, offered_scopes, consented_scopes)
        values ('${relationship}', '${trainer}', '${client}', array['measurements'], array['measurements'])`)
    type Reading = [date: string, kg: number, burned?: number]
    const cases: Array<[name: string, typed: Reading[], health: Reading[], expected: number]> = [
      ['no weigh-in', [], [], 82],
      ['the newest one', [['2026-12-01', 80], ['2026-12-20', 78.5]], [], 78.5],
      ['before weigh-ins were dated', [['2026-11-02', 79]], [], 82],
      ['a typing mistake', [['2026-12-10', 79], ['2026-12-20', 785]], [], 79],
      ['an old Health reading saved again', [['2026-12-05', 78]], [['2026-12-01', 80], ['2026-12-06', 80]], 78],
      ['a newer Health reading', [['2026-12-05', 78]], [['2026-12-01', 80], ['2026-12-07', 77]], 77],
      ['typed and read on one day', [['2026-12-07', 78]], [['2026-12-07', 77]], 78],
      ['a copy of the setup weight', [['2026-12-01', 79], ['2026-12-05', 82, 2_400], ['2026-12-06', 400]], [], 79],
      ['a day that has not come', [['2026-12-01', 79], [later, 60]], [], 79],
    ]
    for (const [name, typed, health, expected] of cases) {
      const row = ([date, weight_kg, burned]: Reading) => ({ user_id: client, date, weight_kg, estimated_tdee: burned ?? null })
      const seen = weighedProfile({ profile: { user_id: client, weight_kg: 82 }, daily_logs: typed.map(row),
        health_metrics: health.map(row) } as unknown as Parameters<typeof weighedProfile>[0], today)
      assert.equal(seen?.weight_kg, expected, `${name}, client`)
      db.sql(`delete from public.daily_logs where user_id = '${client}'; delete from public.health_metrics where user_id = '${client}'`)
      for (const [date, kg, burned] of typed) db.sql(`insert into public.daily_logs(id, user_id, date, weight_kg, estimated_tdee)
        values ('${randomUUID()}', '${client}', '${date}', ${kg}, ${burned ?? 'null'})`)
      for (const [date, kg] of health) db.sql(`insert into public.health_metrics(id, user_id, date, weight_kg)
        values ('${randomUUID()}', '${client}', '${date}', ${kg})`)
      assert.equal(Number(db.sql(`select set_config('request.jwt.claims', '{"sub":"${trainer}","role":"authenticated"}', false);
        select public.coach_get_client_overview('${relationship}') -> 'measurements' ->> 'weight_kg'`).split('\n').at(-1)), expected, `${name}, coach`)
    }
  })

  test('the website keeps two devices of one person in step, and an allergy survives the old one', async () => {
    const eater = addPerson()
    const server: PlanServer = {
      read: async () => ({ allowed: true, row: JSON.parse(db.as(eater,
        `select coalesce((select to_json(p) from (select id, revision, plan from public.meal_plans where ended_at is null) p), 'null');`)) }),
      save: async (id, revision, plan) => JSON.parse(db.as(eater,
        `select public.save_meal_plan('${id}', ${revision}, '${JSON.stringify(plan)}');`)) as SaveReply,
      end: async (id) => { db.as(eater, `select public.end_meal_plan('${id}');`) },
    }
    const device = () => {
      let record = NO_PLAN
      return {
        change: (edit: (plan: MealPlan) => MealPlan) => { record = changePlan(record, (plan) => edit(plan ?? start), '2026-12-30') },
        end: () => { record = endPlan(record) },
        sync: () => syncPlan({ load: () => record, store: (next) => { record = next }, active: () => true }, server,
          async () => ({ foods, dishes }) as unknown as Cookbook),
        plan: () => storedPlan(record).plan,
      }
    }
    const dinner = (id: string) => ({ dish: id, foods: dishes.find((dish) => dish.id === id)!.foods as [string, number][], way: 'original' as const })
    const start: MealPlan = {
      v: 1, answers: { diet: 'everything', leaveOut: [], stop: 2, kitchens: ['brazilian'], way: 'original', appliances: ['hob'], guests: [] },
      madeFor: { kcal: 2000, protein: 130, carbs: 210, fat: 65 }, seed: 1, days: { '2026-12-30': { dinner: dinner('BR117') } }, swaps: [], recipes: [], bought: {},
    }
    const phone = device(), old = device()
    phone.change((plan) => plan)
    await phone.sync()
    await old.sync()
    assert.deepEqual(old.plan(), start)
    old.change((plan) => ({ ...plan, seed: 2, days: { ...plan.days, '2026-12-31': { lunch: dinner('BR101'), dinner: dinner('MA148') } } }))
    phone.change((plan) => ({ ...plan, answers: { ...plan.answers, leaveOut: ['nuts'] } }))
    await phone.sync()
    await old.sync()
    await phone.sync()
    const expected = { ...start, seed: 2, answers: { ...start.answers, leaveOut: ['nuts'] }, days: { ...start.days, '2026-12-31': { lunch: dinner('BR101') } } }
    assert.deepEqual(old.plan(), expected)
    assert.deepEqual(phone.plan(), expected)
    phone.end()
    await phone.sync()
    old.change((plan) => ({ ...plan, seed: 3 }))
    await old.sync()
    assert.equal(old.plan(), null)
    assert.equal(db.sql(`select count(*) from public.meal_plans where user_id = '${eater}' and ended_at is null`), '0')
  })

  test('a change of a shared row leaves everything else as another device set it', async () => {
    const owner = addPerson()
    const rows = (statement: string) =>
      JSON.parse(db.as(owner, `with changed as (${statement}) select coalesce(json_agg(changed), '[]') from changed;`))
    const columns = (row: object) => Object.keys(row).map((name) => `"${name}"`).join(', ')
    const values = (table: string, row: object) =>
      `(select ${columns(row)} from json_populate_record(null::public.${table}, '${JSON.stringify(row)}'))`
    // The website's requests, as the API in front of the database writes them out.
    const client = { from: (table: string) => ({
      select: () => ({ eq: () => ({ maybeSingle: async () => ({ error: null, data: rows(`select addons from public.${table}`)[0] ?? null }) }) }),
      update: (row: object) => ({ eq: () => ({ select: async () => ({ error: null,
        data: rows(`update public.${table} set (${columns(row)}) = ${values(table, row)} where user_id = '${owner}' returning user_id`) }) }) }),
      upsert: async (row: object) => ({ error: null, data: rows(`insert into public.${table} (${columns(row)}) ${values(table, row)}
        on conflict (user_id) do update set (${columns(row)}) = ${values(table, row)} returning user_id`) }),
    }) } as unknown as Parameters<typeof saveChangedColumns>[0]
    const save = (operation: Omit<PendingSyncOperation, 'type'>) =>
      saveChangedColumns(client, owner, { type: 'upsert', ...operation } as PendingSyncOperation)
    const stored = (table: string) => JSON.parse(db.as(owner, `select to_json(r) from public.${table} r;`))

    // An account without the row gets all of it.
    const settings = { user_id: owner, voice_on: false, ticks_on: true, notifications_on: false, guardian_factor: 1.5, addons: { theme: 'dark' } }
    await save({ table: 'settings', payload: settings, columns: ['ticks_on'], addon_entries: [] })
    assert.deepEqual(stored('settings').addons, { theme: 'dark' })
    db.as(owner, `update public.settings set voice_on = true, avatar_rules_from = '2026-12-20',
      addons = '{"theme": "dark", "recovery_history": {"2026-12-31": {"sleep": 8}}}';`)
    await save({ table: 'settings', columns: ['guardian_factor'], addon_entries: ['theme', 'recovery_history/2027-01-01'],
      payload: { ...settings, guardian_factor: 1.2, addons: { recovery_history: { '2027-01-01': { sleep: 6 } } } } })
    const held = stored('settings')
    assert.deepEqual([held.voice_on, held.ticks_on, held.guardian_factor, held.avatar_rules_from], [true, true, 1.2, '2026-12-20'])
    assert.deepEqual(held.addons, { recovery_history: { '2026-12-31': { sleep: 8 }, '2027-01-01': { sleep: 6 } } })

    const profile = { id: owner, user_id: owner, display_name: 'Person', goal: 'recomp', activity_level: 'moderate', weight_kg: 75,
      updated_at: '2027-01-01T08:00:00Z' }
    await save({ table: 'profile', payload: profile, columns: ['weight_kg', 'updated_at'] })
    db.as(owner, `update public.profile set goal = 'bulk', body_fat_pct = 20, body_fat_source = 'dexa';`)
    await save({ table: 'profile', payload: { ...profile, activity_level: 'very' }, columns: ['activity_level', 'updated_at'] })
    await save({ table: 'profile', columns: ['body_fat_pct', 'body_fat_source', 'body_fat_measured_at'],
      payload: { ...profile, body_fat_pct: null, body_fat_source: null, body_fat_measured_at: null } })
    const body = stored('profile')
    assert.deepEqual([body.goal, body.activity_level, body.body_fat_pct, body.body_fat_source], ['bulk', 'very', null, null])

    const water = { user_id: owner, target_ml: 2_500, display_unit: 'liters', reminders_enabled: false }
    await save({ table: 'hydration_preferences', payload: water })
    db.as(owner, 'update public.hydration_preferences set target_ml = 3100;')
    await save({ table: 'hydration_preferences', payload: { ...water, reminders_enabled: true }, columns: ['reminders_enabled'] })
    const drinks = stored('hydration_preferences')
    assert.deepEqual([drinks.target_ml, drinks.reminders_enabled], [3_100, true])

    // Another person's row stays out of reach.
    const stranger = addPerson()
    db.sql(`insert into public.settings (user_id, voice_on) values ('${stranger}', false)`)
    assert.deepEqual(rows(`update public.settings set voice_on = true where user_id = '${stranger}' returning user_id`), [])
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

  describe('row ids that both clients build from the account id', () => {
    type Row = Record<string, unknown> & { id: string; user_id: string }
    type Rows = Record<string, Row[]>
    const date = '2026-12-26'
    const starts = '2026-12-26T09:30:05'
    let owner: string
    let roommate: string
    let rows: Rows

    /** The upsert the API makes from the rows a client sends. */
    const save = (table: string, list: Row[], conflict = 'id') => list.map((row) => {
      const columns = Object.keys(row).map((name) => `"${name}"`)
      return `insert into public.${table} (${columns}) select ${columns}
        from jsonb_populate_record(null::public.${table}, $row$${JSON.stringify(row)}$row$)
        on conflict (${conflict}) do update set ${columns.map((name) => `${name} = excluded.${name}`)};`
    }).join('\n')
    const everything = (all: Rows) => Object.entries(all).map(([table, list]) =>
      save(table, list, ['daily_logs', 'rpg_snapshots'].includes(table) ? 'user_id,date' : 'id')).join('\n')
    /** For each table the number of rows of a person and a fingerprint of their ids. */
    const stored = (who: string) => db.sql(Object.keys(rows).map((table) =>
      `select '${table}', count(*), md5(string_agg(row.id::text, ',' order by row.id)) from public.${table} row where user_id = '${who}'`)
      .join(' union all ') + ' order by 1').split('\n').map((line) => line.split('|'))
    const counts = (who: string) => stored(who).map(([table, count]) => [table, count])

    before(() => {
      owner = addPerson()
      roommate = addPerson()
      const room = randomUUID()
      db.sql(`insert into public.group_workouts (id, host_user_id, kind, code, title, starts_at, plan, state, max_members)
          values ('${room}', '${roommate}', 'friends', 'ABCDEF', 'Room', now(), '{}', '{}', 9);
        insert into public.group_workout_members (group_workout_id, user_id) values ('${room}', '${owner}')`)
      // The namespaces of APEXStableID on the phone and of src/lib/ids.ts, from build 402 to today.
      const id = (namespace: string, key: string) => scopedUuid(namespace, key, owner)
      const plans = [0, 3].map((generation) => generateTrainingPlan(owner, {
        start_date: date, inactivity: 'one_to_three_months', venue: 'gym', equipment: [], pain_areas: [], recent_operation: false,
        chronic_lower_back_pain: false, sessions_per_week: 4, plan_weeks: 24, goal: 'muscle',
      }, [], `${starts}Z`, generation))
      const custom = id('custom-workout-program', 'custom')
      const group = id('train-together-program', 'group')
      const roomDay = id('train-together-day', room)
      const day = (dayId: string, program: string) => ({
        id: dayId, user_id: owner, program_id: program, weekday: 1, name: 'Day', day_type: 'custom', is_active: false,
      })
      const roomExercises = [0, 1, 2].map((index) => ({
        id: id('train-together-exercise', `${room}:${index}`), user_id: owner, program_day_id: roomDay, name: `Exercise ${index}`,
        sets: 3, rep_min: 8, rep_max: 12, sort_order: index,
      }))
      const phoneSession = id('guided-workout-receipt', `${roomDay.toUpperCase()}:${date}:false:${starts}Z`)
      const planDay = plans[0].program_days[0]
      const webSession = guidedSessionId(owner, planDay.id, `${starts}.250Z`)
      const set = { user_id: owner, reps: 8, rir: 1, weight_kg: 20 }
      rows = {
        programs: [...plans[0].programs, { id: custom, user_id: owner, slug: 'custom', name: 'Custom' },
          { id: group, user_id: owner, slug: 'group', name: 'Together' }] as unknown as Row[],
        program_days: [...plans.flatMap((plan) => plan.program_days), day(id('quick-log-day', custom), custom), day(roomDay, group)] as unknown as Row[],
        exercises: [...plans.flatMap((plan) => plan.exercises), ...roomExercises] as unknown as Row[],
        workout_sessions: [
          { id: phoneSession, user_id: owner, date, program_day_id: roomDay, is_lite: false, started_at: `${starts}Z` },
          { id: webSession, user_id: owner, date, program_day_id: planDay.id, is_lite: false, started_at: `${starts}.250Z` },
        ],
        workout_logs: [
          ...roomExercises.map((exercise) => ({
            ...set, id: id('guided-workout-log', `${phoneSession.toUpperCase()}:${exercise.id.toUpperCase()}:2`),
            session_id: phoneSession, exercise_id: exercise.id, exercise_name: exercise.name, set_no: 2,
          })),
          { ...set, id: scopedUuid(`workout-set:${webSession}`, '7', owner), session_id: webSession, exercise_name: 'Press', set_no: 1 },
        ],
        activity_logs: ['', ':focus-t25'].map((suffix) => ({
          id: id(`activity-log:workout:${phoneSession}${suffix}`, date), user_id: owner, date, type_id: 'jog-run', duration_min: 30, source: 'manual',
        })),
        daily_logs: [{ id: id('daily-log', date), user_id: owner, date, water_l: 2.1 }],
        health_metrics: [{ id: id('health-metric', date), user_id: owner, date }],
        rpg_snapshots: [{
          id: id('rpg-snapshot', date), user_id: owner, date, overall: 50, health: 50, joint: 50, flexibility: 50, endurance: 50,
          strength: 50, strength_upper: 50, strength_lower: 50,
        }],
        hydration_events: ['legacy', 'food'].map((kind) => ({
          id: id(`hydration-${kind}`, date), user_id: owner, client_idempotency_key: `${kind}:${date}`, local_date: date,
          occurred_at: `${starts}Z`, amount_ml: 250, kind, source: kind,
        })),
        hydration_presets: ['190', '251', '252', '253', '350', '500'].map((template) => ({
          id: id('hydration-preset', `00000000-0000-4000-8000-000000000${template}`), user_id: owner, name: template, amount_ml: 250, kind: 'water',
        })),
      }
    })

    test('the server makes the same id as the clients', () => {
      const inputs = Array.from({ length: 200 }, (_, index) => [`name-${index}:x`, randomUUID(), `2026-${index}`])
      assert.deepEqual(
        db.sql(`select public.client_row_id(input) from unnest(array[${inputs.map(([name, who, key]) => `'${name}:${who}:${key}'`)}]) input`).split('\n'),
        inputs.map(([name, who, key]) => scopedUuid(name, key, who)),
      )
    })

    test('a room mate who took the ids first cannot stop any save, and keeps the rows', () => {
      db.as(roommate, everything(Object.fromEntries(Object.entries(rows).map(([table, list]) =>
        [table, list.map((row) => ({ ...row, user_id: roommate }))]))))
      const taken = counts(roommate)

      db.as(owner, everything(rows))

      for (const [table, list] of Object.entries(rows)) {
        assert.equal(db.sql(`select count(*) from public.${table}
          where user_id = '${owner}' and id in (${list.map((row) => `'${row.id}'`)})`), String(list.length), table)
      }
      assert.deepEqual(counts(roommate), taken)
      assert.equal(db.sql(`select count(*) from public.workout_logs log join public.workout_sessions session on session.id = log.session_id
        join public.program_days day on day.id = session.program_day_id join public.programs program on program.id = day.program_id
        where log.user_id = '${roommate}' and session.user_id = log.user_id and day.user_id = log.user_id and program.user_id = log.user_id`),
      String(rows.workout_logs.length))
    })

    test('nobody can take an id back or move a row of another person', () => {
      const kept = stored(owner)
      for (const [table, list] of Object.entries(rows)) {
        for (const row of [list[0], list.at(-1)!]) {
          assert.throws(() => db.as(roommate, save(table, [{ ...row, user_id: roommate }])), /row-level security|duplicate key/, table)
          assert.throws(() => db.as(roommate, save(table, [row])), /row-level security/, table)
        }
      }
      assert.deepEqual(stored(owner), kept)
    })

    test('a surprise while the other row moves leaves everything as it was before', () => {
      const id = scopedUuid('custom-workout-program', 'custom', roommate)
      const program = (who: string) => ({ id, user_id: who, slug: `spare-${who}`, name: 'Spare' })
      db.sql(`delete from public.programs where user_id = '${roommate}' and slug = 'custom'`)
      db.as(owner, save('programs', [program(owner)]))
      const day = randomUUID()
      db.as(owner, save('program_days', [{ id: day, user_id: owner, program_id: id, weekday: 1, name: 'Day', day_type: 'custom' }]))
      const insert = `insert into public.programs (id, user_id, slug, name) values ('${id}', '${roommate}', 'custom', 'Custom')`
      db.sql(`alter table public.program_days add constraint test_surprise check (id <> '${day}' or program_id = '${id}')`)
      assert.throws(() => db.as(roommate, insert), /duplicate key value violates unique constraint "programs_pkey"/)
      assert.equal(db.sql(`select program.user_id from public.program_days day join public.programs program on program.id = day.program_id
        where day.id = '${day}' and program.id = '${id}'`), owner)
      db.sql('alter table public.program_days drop constraint test_surprise')
      db.as(roommate, insert)
      assert.equal(db.sql(`select user_id from public.programs where id = '${id}'`), roommate)
    })

    test('an id that proves nothing is treated as before', () => {
      const row = { id: randomUUID(), user_id: owner, date: '2026-12-27' }
      db.as(owner, save('daily_logs', [row], 'user_id,date'))
      assert.throws(() => db.as(roommate, save('daily_logs', [{ ...row, user_id: roommate }], 'user_id,date')), /duplicate key/)
      assert.equal(db.sql(`select user_id from public.daily_logs where id = '${row.id}'`), owner)
    })

    test('a session on a day with a freely chosen id proves nothing', () => {
      const chosen = randomUUID()
      const program = db.sql(`select id from public.programs where user_id = '${roommate}' and slug = 'custom'`)
      db.as(roommate, save('program_days', [{ id: chosen, user_id: roommate, program_id: program, weekday: 1, name: 'Day', day_type: 'custom' }]))
      const session = {
        id: scopedUuid('guided-workout-receipt', `${chosen.toUpperCase()}:${date}:false:${starts}Z`, roommate),
        user_id: roommate, date, program_day_id: chosen, is_lite: false, started_at: `${starts}Z`,
      }
      assert.equal(db.sql(`select public.row_id_is_own('workout_sessions', '${JSON.stringify(session)}')`), 'f')
    })
  })
})
