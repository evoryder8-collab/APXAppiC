import { EXERCISE_CATALOG } from '../src/data/exerciseCatalog.ts'
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import test from 'node:test'
import { exerciseRanks, ranksRaisedBy, rankNames, trainingMix } from '../src/lib/exerciseRanks.ts'
import { medalStandings, medalsEarned } from '../src/lib/skillMedals.ts'
import type { WorkoutLog, WorkoutSession } from '../src/lib/types.ts'

const user = 'owner'
function session(id: string, date = '2026-12-01', extra: Partial<WorkoutSession> = {}): WorkoutSession {
  return { id, user_id: user, date, program_day_id: 'plan', started_at: null, completed_at: null,
    completed: true, ...extra } as WorkoutSession
}

function set(id: string, move: string, reps: number, extra: Partial<WorkoutLog> = {}): WorkoutLog {
  return { session_id: id, user_id: user, movement_id: move, exercise_name: move, weight_kg: null,
    reps, skipped: false, ...extra } as WorkoutLog
}

function history(workout_logs: WorkoutLog[], workout_sessions = [session('a')]) {
  return { workout_logs, workout_sessions, exercises: [] }
}

test('three independent exercise ranks start empty and match every threshold in the shared ladder', () => {
  const empty = exerciseRanks(null, history([set('a', 'push_up', 50)]))
  assert.equal(empty.length, 3)
  assert.equal(rankNames.length, 7)
  assert.deepEqual(empty.map(row => row.tier), [0, 0, 0])
  for (const { track } of empty) {
    assert.equal(track.goals.length, rankNames.length)
    assert.equal(track.goals[0], 1)
    const file = new URL('../ios/APEXNative/APEX/Resources/GuidedArtwork/' + track.id + '-motion.webp', import.meta.url)
    assert.equal(readFileSync(file).toString('ascii', 8, 12), 'WEBP')
    for (const [index, goal] of track.goals.entries()) {
      for (const value of [goal - 1, goal, goal + 1]) {
        const days = Array.from({length: track.days ? value : 1}, (_, n) =>
          session('s' + n, new Date(Date.UTC(2025, 0, 1 + n)).toISOString().slice(0, 10)))
        const data = history(days.map(s => set(s.id, track.id, value)), days)
        const row = exerciseRanks(user, data).find(x => x.track.id === track.id)!
        assert.equal(row.tier, value < goal ? index : index + 1)
        assert.equal(row.value, value)
        assert.equal(row.earnedOn.length, row.tier)
      }
    }
  }
})

test('unassisted ranks use one set, include zero kg backpacks, and keep assisted and unrelated work out', () => {
  const data = history([set('a', 'push_up', 10), set('a', 'push_up', 10), set('a', 'weighted_push_up', 12, { weight_kg: 0 }),
    set('a', 'knee_push_up', 60), set('a', 'incline_push_up', 50), set('a', 'push_up', 20, { skipped:true }),
    set('a', 'pull_up', 3), set('a', 'band_assisted_pull_up', 20), set('a', 'pull_up', 15, { weight_kg:-10 }),
    set('a', 'scapular_pull_up', 30), set('a', 'band_face_pull', 30), set('a','band_pull_apart',0),
    set('a', '', 60, { exercise_name: 'Pull-Ups (assisted)' }), set('a', 'pull_up', 30, {user_id:'other'}),
    set('b', 'push_up', 50), set('c', 'pull_up', 20), set('a', 'bench_press', 99, {exercise_name:'Push-Ups'})],
    [session('a'),session('b',undefined,{completed:false}),session('c',undefined,{user_id:'other'})])
  assert.deepEqual(exerciseRanks(user, data).map(row => row.value), [12,3,0])
  assert.equal(medalsEarned(medalStandings(user, data)), 0)
})

test('legacy names, practice days, replay, rank ups and backdated corrections agree', () => {
  const first = session('a', '2026-12-01', {started_at:'2026-12-01T08:00:00Z',completed_at:'2026-12-01T08:30:00Z'})
  const replay = {...first, id:'replay', completed_at:'2026-12-01T08:31:00Z'}
  const sessions = [session('c','2026-12-03'),session('b','2026-12-02'),replay,first,session('d')]
  const logs = [set('a','',10,{exercise_name:'Backpack Push-Ups'}),set('a','',7,{exercise_name:'Pull-Ups (different grip than Wed)'}),
    set('a','',20,{exercise_name:'Band Pull-Aparts (posture closer)'}),set('d','band_pull_apart',18),
    set('b','band_pull_apart',20),set('b','diamond_push_up',19),set('c','feet_elevated_push_up',20),
    set('c','band_pull_apart',5),set('replay','pull_up',100)]
  const data = history(logs, sessions)
  const rows = exerciseRanks(user,data)
  assert.deepEqual(rows.map(x => x.value),[20,7,3])
  assert.deepEqual(rows[0].earnedOn,['2026-12-01','2026-12-01','2026-12-01','2026-12-03'])
  assert.deepEqual(rows[2].earnedOn,['2026-12-01','2026-12-03'])
  assert.deepEqual(ranksRaisedBy('c',user,data).map(row => row.track.id),['push_up','band_pull_apart'])
  assert.deepEqual(ranksRaisedBy('replay',user,data),[])
  assert.deepEqual(ranksRaisedBy('d',user,data),[])
  assert.deepEqual(exerciseRanks(user,history([...logs].reverse(), [...sessions].reverse())),rows)
  logs.find(row => row.movement_id === 'feet_elevated_push_up')!.reps = 19
  assert.deepEqual(ranksRaisedBy('c',user,data).map(row => row.track.id),['band_pull_apart'])
})


test('practice suggestions use 28 calendar days, count each area once a day and avoid treating missing data as weakness', () => {
  const days = [session('now','2026-12-12'),session('first','2026-11-15'),session('old','2026-11-14'),
    session('future','2026-12-13'),session('open','2026-12-05',{completed:false})]
  const data = history([set('now','push_up',10),set('now','pull_up',9),set('first','push_up',5),
    set('old','single_leg_stand',1),set('now','single_leg_stand',0),set('now','wall_slide',10,{skipped:true}),
    set('open','lateral_bound',10),set('future','dead_bug',2),set('now','cat_cow',10,{user_id:'other'}),
    set('now','run_outdoor',0,{distance_meters:1000}),set('first','plank',0,{duration_seconds:25})], days)
  const mix = trainingMix(user,data,'2026-12-12')
  assert.equal(mix.length,10)
  assert.equal(mix[0].id,'cat_cow')
  const runner = history([set('now','run_outdoor',0,{duration_seconds:1200})],days)
  assert.equal(trainingMix(user,runner,'2026-12-12')[0].id, 'bodyweight_squat')
  data.workout_logs.push(set('now','cat_cow',5))
  assert.equal(trainingMix(user,data,'2026-12-12')[0].id, 'single_leg_stand')
  assert.equal(mix.find(x=>x.name==='Strength')?.days,2)
  assert.equal(mix.find(x=>x.name==='Cardio')?.days,1)
  assert.equal(mix.find(x=>x.name==='Core stability')?.days,1)
  assert.equal(mix.reduce((sum,x)=>sum+x.days,0),4)
  assert.deepEqual(trainingMix(null,data,'2026-12-12').map(x=>x.days),Array(10).fill(0))
  for (const row of mix) {
    assert.ok(EXERCISE_CATALOG.some(x=>x.movementID===row.id))
    assert.ok(['','-1'].some(suffix => existsSync(new URL(
      '../ios/APEXNative/APEX/Resources/GuidedArtwork/' + row.id + suffix + '.webp', import.meta.url))))
  }
})

test('the owner’s profile selects every cutoff for both the rank ladder and promotions', () => {
  const men = [[10, 20, 30, 40, 50, 70, 90], [3, 6, 10, 15, 20, 25, 30]]
  const women = [[1, 5, 10, 20, 30, 40, 50], [1, 3, 5, 8, 12, 16, 20]]
  for (const sex of ['male', 'female'] as const) {
    const targets = sex === 'male' ? men : women
    for (const [index, id] of ['push_up', 'pull_up'].entries()) {
      for (const [i, goal] of targets[index].entries()) {
        const logs = [set('a', id, goal - 1), set('b', id, goal)]
        const data = { ...history(logs, [session('a'), session('b','2026-12-02')]), profile: { user_id:user, sex } }
        const row = exerciseRanks(user, data)[index]
        assert.deepEqual(row.track.goals, targets[index])
        assert.equal(row.tier, i + 1)
        assert.equal(row.earnedOn[i], '2026-12-02')
        assert.deepEqual(ranksRaisedBy('b', user, data), [{...row, previousTier:i}])
        logs[1].reps = goal - 1
        assert.equal(exerciseRanks(user, data)[index].tier, i)
        assert.deepEqual(ranksRaisedBy('b', user, data), [])
      }
    }
    const profile = { user_id:user, sex }
    const band = exerciseRanks(user, {...history([set('a','band_pull_apart',50)]), profile})[2]
    assert.deepEqual(band.track.goals,[1,3,7,14,30,60,100])
    assert.equal(band.value,1)
  }
  const mismatch = { ...history([set('a','push_up',50)]), profile: {user_id:'other', sex:'male' as const} }
  assert.deepEqual(exerciseRanks(user,mismatch)[0].track.goals, women[0])
})

import { EMPTY_DATA, type AppData } from '../src/lib/types.ts'
import { stageRankTest, testReps } from '../src/lib/rankTest.ts'

test('unscheduled tests save just the chosen movement, preserve plans and celebrate each new rank once', () => {
  const base = {...EMPTY_DATA, profile:{user_id:user,sex:'female'}} as AppData
  const run = (data: AppData, sessionID:string, id:string, reps:number, day = '01') =>
    stageRankTest(data, {ownerID:user, sessionID, id, reps, title:'Test', now:new Date('2026-12-'+day+'T12:00:00Z')})
  const first = run(base,'1','feet_elevated_push_up',12)
  assert.deepEqual(first.result.promotions,[1,2,3])
  assert.equal(first.result.record,true)
  assert.equal(first.data.program_days.some(d=>d.is_active),false)
  assert.equal(first.data.workout_logs.length,1)
  assert.equal(first.data.workout_logs[0].movement_id,'feet_elevated_push_up')
  assert.equal(first.data.workout_logs[0].weight_kg,0)
  const retry = run(first.data,'1','feet_elevated_push_up',12)
  assert.equal(retry.data.workout_logs.length,1)
  assert.equal(retry.data.workout_sessions.length,1)
  const equal = run(retry.data,'2','push_up',12)
  assert.deepEqual(equal.result.promotions,[])
  assert.equal(equal.result.record,false)
  const higher = run(equal.data,'3','diamond_push_up',18)
  assert.equal(higher.result.record,true)
  assert.deepEqual(higher.result.promotions,[])
  const low = run(higher.data,'4','push_up',9)
  assert.equal(low.result.row.value,18)
  assert.equal(low.result.record,false)
  const pull = run(low.data,'5','pull_up',5)
  assert.deepEqual(pull.result.promotions,[1,2,3])
  const band = run(pull.data,'6','band_pull_apart',18)
  assert.deepEqual(band.result.promotions,[1])
  const again = run(band.data,'7','band_pull_apart',20)
  assert.equal(again.result.row.value,1)
  assert.deepEqual(again.result.promotions,[])
  assert.equal(run(again.data,'8','band_pull_apart',10,'02').result.row.value,2)
  for (const text of ['','0','-1','2.5','1e3','4000000000','2 1']) assert.equal(testReps(text),null)
  assert.equal(testReps('90'),90)
  assert.throws(()=>run(base,'9','assisted_pull_up',10))
  assert.throws(()=>run(base,'9','push_up',0))
  assert.throws(()=>run({...base,profile:null},'9','push_up',10))
})
