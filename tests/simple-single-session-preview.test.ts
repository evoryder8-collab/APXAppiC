import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { dailyGuidedSessions } from '../src/lib/dailyGuidedSessions.ts'
import { programDaysForDate } from '../src/lib/plan.ts'
import { EMPTY_DATA, type AppData, type WorkoutSession } from '../src/lib/types.ts'

const source = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8')

test('web Simple shows the preview of any session still to do, and keeps finished ones behind the Training tile', () => {
  const simple = source('../src/pages/SimpleHome.tsx')
  assert.match(simple, /unfinishedTraining = dailyTrainingSessions\.filter\(\(item\) => item\.completedSessionID == null\)/)
  assert.match(simple, /\{unfinishedTraining\.length > 0 && dailyTrainingList\(unfinishedTraining\)\}/, 'the list renders for a day with a session to do, one or many')
  assert.match(simple, /\{dailyTrainingList\(dailyTrainingSessions\)\}/, 'the Training tile opens every session of the day')
})

test('iOS Simple shows the preview of any session still to do, and keeps finished ones behind the Training tile', () => {
  const simple = source('../ios/APEXNative/APEX/Features/Portal/SimpleHomeView.swift')
  assert.match(
    simple,
    /let unfinishedTraining = dailyTrainingSessions\.filter \{ \$0\.completedSessionID == nil \}\s*if !unfinishedTraining\.isEmpty \{\s*dailyTrainingList\(unfinishedTraining\)/,
    'the list renders for a day with a session to do, one or many',
  )
  assert.match(simple, /dailyTrainingList\(dailyTrainingSessions\)/, 'the Training tile opens every session of the day')
})

const owner = '5b1d7a52-6c0e-4d0a-9f0e-3a1c2b4d5e6f'
const date = '2026-12-04'
const dayID = 'd3000000-0000-4000-8000-000000000003'
const data: AppData = {
  ...EMPTY_DATA,
  settings: { user_id: owner, voice_on: true, ticks_on: true, notifications_on: false, guardian_factor: 1.5,
    addons: { endurance1: false, endurance2: false, endurance3: false, training_induction_skipped: true } },
  programs: [{ id: 'a1000000-0000-4000-8000-000000000001', user_id: owner, slug: 'main', name: 'Morning plan', description: '' }],
  program_days: [{ id: dayID, user_id: owner, program_id: 'a1000000-0000-4000-8000-000000000001', weekday: 5,
    name: 'AM · Day 3 · Push-Ups, Squats & Curls', day_type: 'strength', est_minutes: 20, warmup_note: '',
    sort_order: 0, session_mode: 'guided', is_active: true, scheduled_date: date }],
  exercises: [{ id: 'e1000000-0000-4000-8000-000000000001', user_id: owner, program_day_id: dayID, name: 'Push-Up',
    movement_id: 'push_up', sets: 4, rep_min: 12, rep_max: 12, rep_unit: 'reps', per_side: false, rest_sec: 60,
    tempo_up_s: 1, tempo_down_s: 2, tempo_pause_s: 0, tempo_note: '', notes: '', increment_kg: 0, is_lite: false,
    optional: false, sort_order: 0 }],
}

test('one guided session a day is one preview row that starts, then completes', () => {
  const plans = programDaysForDate(data, 'main', date)
  assert.equal(plans.length, 1)

  const open = dailyGuidedSessions(plans, [], owner, date)
  assert.deepEqual(open.map((row) => [row.plan.programDay?.id, row.status, row.completedSessionID]), [[dayID, 'Start', undefined]])
  assert.equal(open.every((row) => row.completedSessionID != null), false)

  const receipt: WorkoutSession = { id: 'c1000000-0000-4000-8000-000000000001', user_id: owner, date, program_day_id: dayID,
    is_lite: false, is_deload: false, is_event_recovery: false, completed: true, quality_score: 1,
    started_at: `${date}T06:00:00Z`, completed_at: `${date}T06:20:00Z`, notes: '' }
  const done = dailyGuidedSessions(plans, [receipt], owner, date)
  assert.deepEqual(done.map((row) => [row.plan.programDay?.id, row.status, row.completedSessionID]), [[dayID, 'Completed', receipt.id]])
  assert.equal(done.every((row) => row.completedSessionID != null), true)
})
