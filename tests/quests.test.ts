import assert from 'node:assert/strict'
import test from 'node:test'
import { EMPTY_DATA, type AppData } from '../src/lib/types.ts'
import { medalStandings, MEDAL_DRILLS, CHAPTER_TWO } from '../src/lib/skillMedals.ts'
import { exerciseRanks } from '../src/lib/exerciseRanks.ts'
import { stageRankTest } from '../src/lib/rankTest.ts'
import { accountDay } from '../src/lib/mealTiming.ts'
import { stageQuest, weeklyQuest, questChoices, questInput } from '../src/lib/quests.ts'

const ownerID = 'owner'
const base = {...EMPTY_DATA, profile:{user_id: ownerID, sex:'female'}, settings:{user_id: ownerID, addons:{time_zone:'UTC'}}} as AppData
const input = {ownerID, sessionID:'try', title:'Quest', now:new Date('2026-12-12T12:00Z')}
const hold = { ...input, id:'single_leg_stand', chapter:1, value:32 }
function week(data: AppData, today='2026-12-12', owner=ownerID) {
  return weeklyQuest(medalStandings(owner, data), exerciseRanks(owner, data), today)
}

test('quest and rank receipts change weeks at account midnight while keeping the real save instant', () => {
  const data = { ...base, settings: { user_id: ownerID, addons: { time_zone: 'America/Los_Angeles' } } } as AppData
  const before = new Date('2026-12-14T07:59:00Z'), after = new Date('2026-12-14T08:00:00Z')
  const sunday = stageQuest(data, { ...hold, now: before })
  assert.equal(accountDay(data, before), '2026-12-13')
  assert.equal(sunday.data.workout_sessions[0].date, '2026-12-13')
  assert.equal(sunday.data.workout_sessions[0].completed_at, before.toISOString())
  const monday = stageRankTest(sunday.data, { ...input, sessionID: 'rank', now: after, id: 'push_up', reps: 5 })
  assert.equal(accountDay(data, after), '2026-12-14')
  assert.deepEqual([...week(monday.data, accountDay(data, after)).current], ['push_up'])
  assert.deepEqual([...week(monday.data, accountDay(data, before)).current], ['single_leg_stand'])
  const east = { ...data, settings: { ...data.settings!, addons: { time_zone: 'Pacific/Kiritimati' } } } as AppData
  assert.equal(accountDay(east, before), '2026-12-14')
  const foreign = { ...east, settings: { ...east.settings!, user_id: 'other' } }
  assert.equal(accountDay(foreign, before), accountDay({ ...base, settings: null }, before))
})

test('quest attempts earn every crossed medal, advance records, stay editable and respect chapter and account', () => {
  const first = stageQuest(base,hold)
  assert.deepEqual(first.result.gained,[1,2])
  assert.equal(first.result.row.bestHoldSeconds,32)
  assert.equal(first.data.workout_logs[0].duration_seconds,32)
  assert.equal(first.data.program_days.some(d=>d.is_active),false)
  const retry = stageQuest(first.data,hold)
  assert.equal(retry.data.workout_sessions.length,1)
  assert.deepEqual(retry.result.gained,[])
  const best = stageQuest(first.data,{...hold,sessionID:'new',value:45})
  assert.equal(best.result.record,true)
  assert.deepEqual(best.result.gained,[])
  assert.throws(()=>stageQuest(base,{...hold,id:'plank',chapter:2}))
  assert.throws(()=>stageQuest(base,{...hold,ownerID:'other'}))
  for (const value of [0,-3,null,1.5,10000]) assert.throws(()=>stageQuest(base,{...hold,value}))
  for (const drill of [...MEDAL_DRILLS,...CHAPTER_TWO]) assert.ok(questInput(drill),drill.movementId)
})

test('weekly path counts distinct tracks, owner only, includes Monday, resets next Monday and follows receipt edits', () => {
  const first = stageQuest(base,hold)
  const monday = stageQuest(first.data,{...input,sessionID:'walk',now:new Date('2026-12-07T12:00Z'),id:'heel_toe_walk',chapter:1,value:null})
  assert.ok(!monday.data.workout_logs.find(log=>log.movement_id==='heel_toe_walk')?.reps)
  const rank = stageRankTest(monday.data,{...input,sessionID:'rank',id:'push_up',reps:5})
  const more = stageRankTest(rank.data,{...input,sessionID:'rank2',id:'diamond_push_up',reps:8})
  assert.equal(week(more.data).current.size,3)
  assert.deepEqual(week(more.data).currentNames, week(more.data).trophies[0].names)
  assert.deepEqual(week(more.data,'2026-12-14').currentNames, [])
  assert.equal(week(more.data,'2026-12-11').current.size,1)
  assert.equal(week(more.data,'2026-12-13').current.size,3)
  assert.equal(week(more.data,'2026-12-14').current.size,0)
  assert.equal(week(more.data,'2026-12-13','another').current.size,0)
  assert.equal(week(more.data,'2026-12-14').trophies.length,1)
  assert.equal(week(more.data,'2026-12-14').trophies[0].date,'2026-12-12')
  assert.equal(week(more.data,'2026-12-14').trophies[0].names.length,3)
  assert.equal(week(more.data,'2026-12-11').trophies.length,0)
  const edited = {...more.data,workout_logs:more.data.workout_logs.filter(log=>log.movement_id!=='single_leg_stand')}
  assert.equal(week(edited).current.size,2)
  assert.equal(week(edited).currentNames.length,2)
  assert.equal(week(edited).trophies.length,0)
  const rows = medalStandings(ownerID,base)
  assert.equal(questChoices(rows, new Set())[0].drill.movementId,'single_leg_stand')
  assert.equal(questChoices(rows, week(monday.data).current)[0].drill.movementId,'tandem_stance')
})

test('every drill in both chapters can be played directly, including the final unlock and rep-based practices', () => {
  let data = base
  let seq = 0
  function play(id: string, chapter: number, value: number | null, day: number) {
    const now = new Date(Date.UTC(2026, 0, day, 12, seq++ % 60))
    const plan = stageQuest(data,{...input, now, sessionID:'quest-'+seq, id, chapter, value})
    data = plan.data
    return plan.result
  }
  let unlocks = 0
  for (const drill of MEDAL_DRILLS) {
    const days = drill.measure === 'holdSeconds' ? 1 : drill.gold
    for (let day = 1; day <= days; day++) {
      const value = drill.measure === 'holdSeconds' ? drill.gold : null
      const result = play(drill.movementId,1,value,day)
      if (result.unlocked) unlocks++
      if (day === days) assert.equal(result.row.level,3,drill.movementId)
    }
  }
  assert.equal(unlocks,1)
  for (const drill of CHAPTER_TWO) {
    const kind = questInput(drill)
    const id = drill.movementId
    const value = kind === 'practice' ? null : kind === 'reps' ? 8 : drill.gold
    const score = play(id,2,value,40)
    assert.equal(score.row.practiceDays,1,id)
    if (kind === 'reps') assert.equal(data.workout_logs.find(log => log.session_id === 'quest-'+seq)?.reps,8)
    if (kind === 'seconds') assert.deepEqual(score.gained,[1,2,3])
    else {
      const again = play(id,2,value,40)
      assert.equal(again.repeatedDay,true)
      assert.equal(again.row.practiceDays,1)
    }
  }
})
