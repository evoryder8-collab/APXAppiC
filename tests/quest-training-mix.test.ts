import assert from 'node:assert/strict'
import test from 'node:test'
import { EMPTY_DATA, type AppData } from '../src/lib/types.ts'
import { medalStandings } from '../src/lib/skillMedals.ts'
import { exerciseRanks, trainingMix } from '../src/lib/exerciseRanks.ts'
import { stageQuest, weeklyQuest } from '../src/lib/quests.ts'

const ownerID = 'owner'
const base = {...EMPTY_DATA, profile:{user_id: ownerID, sex:'female'}, settings:{user_id: ownerID, addons:{time_zone:'UTC'}}} as AppData
for (const [id, areaID] of [['step_down_control', 'step_down_control'], ['heel_toe_walk', 'single_leg_stand']]) {
  test(`a practice quest on the Training mix's own suggestion ${id} counts as a practice day there`, () => {
    const plan = stageQuest(base, {ownerID, sessionID:'q-' + id, title:'Quest', now:new Date('2026-12-16T12:00Z'), id, chapter:1, value:null})
    const medal = medalStandings(ownerID, plan.data).find(s => s.drill.movementId === id)
    const week = weeklyQuest(medalStandings(ownerID, plan.data), exerciseRanks(ownerID, plan.data), '2026-12-16')
    const area = trainingMix(ownerID, plan.data, '2026-12-16').find(a => a.id === areaID)!
    assert.equal(medal?.practiceDays, 1)
    assert.ok(week.current.has(id))
    assert.equal(area.days, 1, `${area.name} shows ${area.days} practice days after the ${id} quest the Medal screen and weekly trophy count`)
  })
}
