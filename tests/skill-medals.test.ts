import assert from 'node:assert/strict'
import { existsSync, readFileSync, statSync } from 'node:fs'
import test from 'node:test'
import { MOVEMENTS } from '../src/data/movements.ts'
import { guidedFrame } from '../src/lib/guidedMotion.ts'
import { countedRepsForSet } from '../src/lib/playerTimeline.ts'
import {
  CHAPTER_TWO,
  MEDAL_DRILLS,
  MEDAL_LEVEL_NAMES,
  MEDAL_NAMES,
  MEDAL_TOTAL,
  medalStandings,
  medalsEarned,
  medalsRaisedBy,
  nextMedal,
  nextMedalStep,
  type MedalDrill,
} from '../src/lib/skillMedals.ts'
import { UI_TRANSLATIONS } from '../src/lib/translations.ts'
import type { Exercise, WorkoutLog, WorkoutSession } from '../src/lib/types.ts'

/* The cases of the iPhone's SkillMedalTests (build 448), with the same inputs and expected values. */
const owner = '00000000-0000-0000-0000-00000000a11e'
const planDay = 'plan-day'
let ids = 0

function workout(date: string, startedAt?: string): WorkoutSession {
  return {
    id: `session-${++ids}`, user_id: owner, date, program_day_id: planDay, is_lite: false, is_deload: false,
    is_event_recovery: false, completed: true, quality_score: 1, started_at: startedAt ?? `${date}T09:00:00Z`,
    completed_at: `${date}T09:40:00Z`, notes: '',
  }
}

function drill(movementId: string, session: WorkoutSession,
  { seconds = null, skipped = false, exerciseId = null, reps = null }:
  { seconds?: number | null; skipped?: boolean; exerciseId?: string | null; reps?: number | null } = {}): WorkoutLog {
  return {
    id: `log-${++ids}`, user_id: owner, session_id: session.id, exercise_id: exerciseId,
    exercise_name: MEDAL_DRILLS.find((row) => row.movementId === movementId)?.name ?? movementId,
    set_no: 1, weight_kg: null, reps, rir: null, movement_id: movementId, duration_seconds: seconds,
    skipped, override_flag: false, created_at: `${session.date}T09:30:00Z`,
  }
}

function table(movementId: string): MedalDrill {
  const row = MEDAL_DRILLS.find((candidate) => candidate.movementId === movementId)
  assert.ok(row, movementId)
  return row
}

function standings(sessions: WorkoutSession[], logs: WorkoutLog[], exercises: Exercise[] = []) {
  return medalStandings(owner, { workout_sessions: sessions, workout_logs: logs, exercises })
}

function level(movementId: string, sessions: WorkoutSession[], logs: WorkoutLog[], exercises: Exercise[] = []) {
  const found = standings(sessions, logs, exercises).find((standing) => standing.drill.movementId === movementId)?.level
  return found == null ? null : MEDAL_LEVEL_NAMES[found]
}

function plannedHold(name: string, seconds: number, extra: Partial<Exercise> = {}): Exercise {
  return {
    id: `exercise-${++ids}`, user_id: owner, program_day_id: planDay, name, sets: 3, rep_min: seconds, rep_max: seconds,
    rep_unit: 'seconds', per_side: false, rest_sec: 60, tempo_up_s: 0, tempo_down_s: 0, tempo_pause_s: 0,
    tempo_note: '', notes: '', increment_kg: 0, is_lite: false, optional: false, sort_order: 1, ...extra,
  } as Exercise
}

const english = (text: string) => text
const romanian = (text: string) => UI_TRANSLATIONS[text]?.ro ?? text
const thai = (text: string) => UI_TRANSLATIONS[text]?.th ?? text

test('every one of the 29 skill and balance drills has a row in the threshold table', () => {
  const catalogue = new Set(MOVEMENTS.filter((movement) => ['skill_drill', 'balance_drill'].includes(movement.entityType)).map((movement) => movement.id))
  assert.equal(catalogue.size, 29)
  assert.deepEqual(new Set(MEDAL_DRILLS.map((row) => row.movementId)), catalogue)
  assert.equal(MEDAL_DRILLS.length, 29, 'One row per drill')
  assert.equal(MEDAL_TOTAL, 87)
  for (const row of MEDAL_DRILLS) assert.ok(row.silver > 0 && row.silver < row.gold, row.movementId)
})

test('a first done tick without a time earns Bronze', () => {
  const first = workout('2026-03-02')
  const logs = [drill('l_sit', first), drill('heel_toe_walk', first)]

  assert.equal(level('l_sit', [first], logs), 'Bronze')
  assert.equal(level('heel_toe_walk', [first], logs), 'Bronze')
  assert.equal(level('crow_pose', [first], logs), null, 'A drill never done has no medal')
  assert.equal(medalsEarned(standings([first], logs)), 2)
})

test('a hold that reaches the Silver time earns Silver, and the same hold skipped earns nothing', () => {
  const { silver } = table('l_sit')
  const session = workout('2026-03-02')

  assert.equal(level('l_sit', [session], [drill('l_sit', session, { seconds: silver - 1 })]), 'Bronze')
  assert.equal(level('l_sit', [session], [drill('l_sit', session, { seconds: silver })]), 'Silver')
  assert.equal(level('l_sit', [session], [drill('l_sit', session, { seconds: silver, skipped: true })]), null,
    'A skipped set counts nowhere')
})

test("an early player's hold saved as reps of a plan in seconds counts as that hold", () => {
  const { silver } = table('l_sit')
  const session = workout('2025-01-10')
  const planned = plannedHold('L-Sit', silver)
  const early = drill('l_sit', session, { exerciseId: planned.id, reps: silver })

  assert.equal(level('l_sit', [session], [early], [planned]), 'Silver')
  // Reps of a plan counted in reps are not seconds.
  assert.equal(level('l_sit', [session], [early], [{ ...planned, rep_unit: 'reps' }]), 'Bronze')
})

test('a replayed workout does not count twice', () => {
  const { silver } = table('turkish_get_up')
  const sessions = Array.from({ length: silver - 1 }, (_, index) => workout(`2026-04-${String(index + 1).padStart(2, '0')}`))
  const logs = sessions.map((session) => drill('turkish_get_up', session))
  // The last workout replayed by a client after midnight: same plan day and start, filed a day later.
  const last = sessions.at(-1)!
  const replay = workout(`2026-04-${String(silver).padStart(2, '0')}`, last.started_at!)
  logs.push(drill('turkish_get_up', replay))

  const standing = standings([...sessions, replay], logs).find((row) => row.drill.movementId === 'turkish_get_up')!
  assert.equal(standing.practiceDays, silver - 1)
  assert.equal(standing.level == null ? null : MEDAL_LEVEL_NAMES[standing.level], 'Bronze')
})

test('a one-sided hold is decided by the weaker side', () => {
  const stand = table('single_leg_stand')
  // The website player times each side of a per-side hold and saves the set's seconds from both.
  const seconds = countedRepsForSet({ '0-1-left': stand.silver + 10, '0-1-right': stand.silver - 5 }, 0, 1, true)
  const session = workout('2026-05-01')
  const log = drill('single_leg_stand', session, { seconds })

  const standing = standings([session], [log]).find((row) => row.drill.movementId === 'single_leg_stand')!
  assert.equal(standing.bestHoldSeconds, stand.silver - 5)
  assert.equal(standing.level == null ? null : MEDAL_LEVEL_NAMES[standing.level], 'Bronze', 'The right side held short of Silver')
  assert.equal(nextMedal([standing])?.missing, 5)
})

test('the next 87 unlock only after all 87, with a new baseline and no double credit for the final workout', () => {
  const days = Array.from({ length: 30 }, (_, n) => workout('2026-11-' + String(n + 1).padStart(2, '0')))
  const last = days.at(-1)!
  const logs = MEDAL_DRILLS.flatMap(row => row.measure === 'holdSeconds'
    ? [drill(row.movementId, last, { seconds: 100 })]
    : days.slice(0, row.gold).map(day => drill(row.movementId, day)))
  logs.push(drill('plank', last, { seconds: 130 }))
  assert.equal(standings(days.slice(0, -1), logs).length, 29)
  const unlocked = standings(days, logs)
  assert.equal(unlocked.length, 58)
  assert.equal(medalsEarned(unlocked), 87)
  const again = workout(last.date, last.date + 'T15:00:00Z')
  again.completed_at = last.date + 'T16:00:00Z'
  const gold = workout('2026-12-05')
  const sessions = [...days, again, gold]
  logs.push(drill('l_sit', again, { seconds: 34 }), drill('dead_hang', again, { seconds: 10 }),
    drill('plank', again, { seconds: 30 }), drill('bird_dog', again, { reps: 6 }),
    drill('bird_dog', again, { reps: 8 }), drill('l_sit', gold, { seconds: 60 }))
  const latest = standings(sessions.slice(0, -1), logs).slice(29)
  assert.equal(latest.find(item => item.drill.movementId === 'l_sit')!.level, null)
  assert.equal(latest.find(item => item.drill.movementId === 'bird_dog')!.practiceDays, 1)
  assert.equal(latest.find(item => item.drill.movementId === 'plank')!.level, 1)
  assert.equal(nextMedal(latest)?.missing, 1)
  const raised = medalsRaisedBy(gold.id, owner, { workout_sessions: sessions, workout_logs: logs, exercises: [] })
  assert.deepEqual(raised.map(item => item.gained), [[1, 2, 3]])
  const extra = Array.from({ length: 20 }, (_, n) => workout('2026-12-' + String(n + 6).padStart(2, '0')))
  const earned = CHAPTER_TWO.flatMap(row => row.measure === 'holdSeconds'
    ? [drill(row.movementId, extra[0], { seconds: row.gold })]
    : extra.slice(0, row.gold).map(day => drill(row.movementId, day, { reps: 5 })))
  const receipts = sessions.concat(extra)
  const all = logs.concat(earned, [drill('bird_dog', extra[5], { reps: 5 })])
  const complete = standings(receipts, all)
  assert.equal(medalsEarned(complete), 174)
  assert.equal(nextMedal(complete), null)
  assert.deepEqual(standings(receipts.reverse(), all.reverse()), complete)
  assert.deepEqual(complete.slice(29).find(row => row.drill.movementId === 'bird_dog')?.earnedOn,
    [extra[1].date, extra[8].date, extra[18].date])
  const withoutLastGold = logs.filter(log => log.movement_id !== 'german_hang')
  assert.equal(standings(sessions, withoutLastGold).length, 29)
})

test('each medal keeps the first qualifying date, including jumps and deduplicated practice days', () => {
  const days = Array.from({ length: 8 }, (_, index) => workout(`2026-11-0${index + 1}`))
  const logs = [drill('l_sit', days[0]), drill('l_sit', days[1], { seconds: 10 }),
    drill('l_sit', days[2], { seconds: 20 }), drill('l_sit', days[3], { seconds: 30 }),
    drill('l_sit', days[4], { seconds: 41 }), drill('crow_pose', days[5], { seconds: 45 }),
    ...days.flatMap(day => [drill('turkish_get_up', day), drill('turkish_get_up', day)])]
  const rows = standings([...days].reverse(), [...logs].reverse())
  assert.deepEqual(rows.find(s => s.drill.movementId === 'l_sit')?.earnedOn, days.slice(0, 2).map(d => d.date).concat(days[3].date))
  assert.deepEqual(rows.find(s => s.drill.movementId === 'crow_pose')?.earnedOn, Array(3).fill(days[5].date))
  assert.deepEqual(rows.find(s => s.drill.movementId === 'turkish_get_up')?.earnedOn, [days[0].date, days[7].date])
  assert.equal(rows.flatMap(s => s.earnedOn).length, medalsEarned(rows))
})

test('the closest next medal is the nearest one and names what is missing in its own unit', () => {
  const lSit = table('l_sit'), getUp = table('turkish_get_up'), stand = table('single_leg_stand')
  const sessions = Array.from({ length: getUp.silver }, (_, index) => workout(`2026-06-${String(index + 1).padStart(2, '0')}`))
  const logs = [drill('l_sit', sessions[0], { seconds: lSit.gold - 8 })]
  logs.push(...sessions.slice(0, getUp.silver - 3).map((session) => drill('turkish_get_up', session)))
  logs.push(drill('single_leg_stand', sessions[0], { seconds: Math.floor(stand.silver / 3) }))

  const next = nextMedal(standings(sessions, logs))
  assert.deepEqual(next, { drill: lSit, level: 3, missing: 8 })
  assert.equal(nextMedalStep(next!, english), '8\u00A0more\u00A0seconds on your L-Sit for Gold')

  const days = nextMedal(standings(sessions, logs.filter((log) => log.movement_id !== 'l_sit')))
  assert.deepEqual(days, { drill: getUp, level: 2, missing: 3 })
  assert.equal(nextMedalStep(days!, english), '3\u00A0more\u00A0days of Turkish Get-Up for Silver')
  assert.equal(nextMedalStep({ drill: lSit, level: 2, missing: 1 }, english), '1\u00A0more\u00A0second on your L-Sit for Silver')
  assert.equal(nextMedalStep({ drill: getUp, level: 2, missing: 1 }, english), '1\u00A0more\u00A0day of Turkish Get-Up for Silver')
})

test('a person with only done ticks on a hold is told to time it', () => {
  const lSit = table('l_sit')
  const sessions = ['2026-07-01', '2026-07-03'].map((date) => workout(date))
  const logs = sessions.map((session) => drill('l_sit', session))

  const next = nextMedal(standings(sessions, logs))
  assert.deepEqual(next, { drill: lSit, level: 2, missing: null })
  assert.equal(nextMedalStep(next!, english), `Time your next L-Sit. Silver starts at ${lSit.silver}\u00A0seconds.`)
})

test('a workout that crosses a level reports it as new and the next workout does not', () => {
  const { silver } = table('l_sit')
  const first = workout('2026-08-01'), second = workout('2026-08-03'), third = workout('2026-08-05')
  const logs = [
    drill('l_sit', first, { seconds: silver - 4 }),
    drill('l_sit', second, { seconds: silver + 2 }),
    drill('l_sit', third, { seconds: silver + 2 }),
    drill('crow_pose', third),
  ]
  const raised = (session: WorkoutSession, among: WorkoutSession[]) =>
    medalsRaisedBy(session.id, owner, { workout_sessions: among, workout_logs: logs, exercises: [] })
      .map((standing) => `${standing.drill.movementId} ${standing.level == null ? 'none' : MEDAL_LEVEL_NAMES[standing.level]}`)

  assert.deepEqual(raised(first, [first]), ['l_sit Bronze'])
  assert.deepEqual(raised(second, [first, second]), ['l_sit Silver'])
  assert.deepEqual(raised(third, [first, second, third]), ['crow_pose Bronze'], 'Silver is not new a second time')
  const replay = { ...second, id: 'replay', completed_at: '2026-08-03T23:00:00Z' }
  assert.deepEqual(raised(replay, [first, second, third, replay]), [], 'A replayed receipt announces nothing')
})

test('a jump to Gold celebrates exactly the levels crossed, including two on the same date', () => {
  const earlier = workout('2026-12-06', '2026-12-06T08:00:00Z')
  const now = workout('2026-12-06', '2026-12-06T17:00:00Z')
  const logs = [drill('l_sit', earlier, { seconds: 4 }), drill('l_sit', now, { seconds: 32 })]
  const gained = (sessions: WorkoutSession[]) => medalsRaisedBy(now.id, owner, {
    workout_sessions: sessions, workout_logs: logs, exercises: [],
  })[0].gained
  assert.deepEqual(gained([now]), [1, 2, 3])
  assert.deepEqual(gained([earlier, now]), [2, 3])
})

test("another account's workouts earn this account nothing", () => {
  const session = { ...workout('2026-09-01'), user_id: 'someone-else' }
  const log = { ...drill('l_sit', session, { seconds: 40 }), user_id: 'someone-else' }
  assert.equal(medalsEarned(standings([session], [log])), 0)
})

test('the next step reads in Romanian and Thai with the words in their own order', () => {
  const lSit = table('l_sit'), getUp = table('turkish_get_up')
  assert.equal(nextMedalStep({ drill: lSit, level: 3, missing: 8 }, romanian), 'Încă\u00A08\u00A0secunde la L-Sit pentru Aur')
  assert.equal(nextMedalStep({ drill: getUp, level: 2, missing: 3 }, romanian), 'Încă\u00A03\u00A0zile de Turkish Get-Up pentru Argint')
  assert.equal(nextMedalStep({ drill: lSit, level: 2, missing: null }, romanian),
    'Cronometrează următorul L-Sit. Pentru Argint ai nevoie de 10\u00A0secunde.')
  assert.equal(nextMedalStep({ drill: lSit, level: 3, missing: 8 }, thai), 'ค้าง L-Sit อีก\u00A08\u00A0วินาที เพื่อรับเหรียญทอง')
  assert.equal(nextMedalStep({ drill: getUp, level: 2, missing: 1 }, thai), 'ฝึก Turkish Get-Up อีก\u00A01\u00A0วัน เพื่อรับเหรียญเงิน')
  assert.equal(nextMedalStep({ drill: lSit, level: 2, missing: null }, thai), 'จับเวลา L-Sit ครั้งถัดไป เหรียญเงินเริ่มที่ 10\u00A0วินาที')
})

test('every medal has matching thresholds and guided artwork on both platforms', () => {
  const swift = readFileSync(new URL('../ios/APEXNative/APEX/Core/Engine/ExerciseLogging.swift', import.meta.url), 'utf8')
  const native = Array.from(swift.matchAll(/Drill\(movementID: "([^"]+)", measure: \.(\w+), silver: (\d+), gold: (\d+)\)/g),
    ([, id, measure, silver, gold]) => [id, measure, Number(silver), Number(gold)])
  assert.deepEqual(native, MEDAL_DRILLS.map(row => [row.movementId, row.measure, row.silver, row.gold]))
  assert.equal(CHAPTER_TWO.length, 29)
  assert.equal(new Set(CHAPTER_TWO.map(row => row.movementId)).size, 29)
  for (const row of CHAPTER_TWO) {
    assert.ok(row.bronze && row.bronze < row.silver && row.silver < row.gold)
    const prior = MEDAL_DRILLS.find(first => first.movementId === row.movementId)
    if (prior) assert.ok(row.bronze > prior.gold, row.movementId)
  }
  for (const { movementId, measure, name } of [...MEDAL_DRILLS, ...CHAPTER_TWO]) {
    const assets = new URL('../ios/APEXNative/APEX/Resources/GuidedArtwork/', import.meta.url)
    assert.equal(name, MOVEMENTS.find(move => move.id === movementId)?.name)
    assert.ok(statSync(new URL(`../public/exercise-assets/${movementId}.png`, import.meta.url)).size > 0)
    assert.ok(existsSync(new URL(movementId + '.webp', assets)) || existsSync(new URL(movementId + '-1.webp', assets)), movementId)
    if (measure === 'practiceDays') {
      assert.ok(statSync(new URL(movementId + '-motion.webp', assets)).size > 0, movementId)
      const frames = Array.from({ length: 300 }, (_, n) => guidedFrame(movementId, null, n / 15))
      assert.ok(frames.every(n => n != null && n >= 0 && n < 8), movementId)
      assert.equal(new Set(frames).size, 8, movementId)
    }
  }
})

test('the Avatar shows the Medals card under the body index, with or without a body index yet', () => {
  const page = readFileSync(new URL('../src/pages/AvatarPage.tsx', import.meta.url), 'utf8')
  const card = readFileSync(new URL('../src/components/avatar/SkillMedals.tsx', import.meta.url), 'utf8')

  // Body index, then medals, then the radar; on a wide screen the medals take the row under both.
  assert.match(page, /FITR MAX Body Index[\s\S]*?<SkillMedalsCard standings=\{medals\} key=\{owner\} week=\{week\} saveQuest=\{saveQuest\} \/>[\s\S]*?<Radar snapshot=\{now\} \/>/)
  assert.match(page, /Private Visual Progress[\s\S]*?<SkillMedalsCard standings=\{medals\} key=\{owner\} week=\{week\} saveQuest=\{saveQuest\} \/>[\s\S]*?Building your baseline/)
  assert.match(page, /medalStandings\(data\.profile\.user_id, data\)/)
  // The page's own access check is the only one: no gate added for the medals.
  assert.doesNotMatch(page, /can_use_avatar/)
  assert.match(readFileSync(new URL('../src/App.tsx', import.meta.url), 'utf8'), /<AccountFeature capability="can_use_avatar">/)

  // Lifetime total across unlocked chapters, the closest next medal in plain words, and all unlocked levels including earlier tiers.
  assert.match(card, /const earned = medalsEarned\(standings\)[\s\S]*formatCopy\(t\('%d of %d'\), medalsEarned\(history\), history\.length \* tiers\.length\)\.replaceAll\(' ', '\\u00A0'\)/)
  assert.match(card, /nextMedalStep\(next, t\)/)
  for (const line of ['Quest board', 'Every medal earned.', 'Next quest', 'Start quest', 'Swap', 'View quest']) {
    assert.ok(card.includes(`'${line}'`), line)
  }
  assert.match(card, /standings\.filter\(row => row\.earnedOn\[tier - 1\]\)\.length/)
  assert.match(card, /<MedalDetail /)
  assert.match(card, /<MedalCollection /)
  // Dark frosted glass lit by the metal, never a drawn outline.
  assert.match(card, /backdrop-blur/)
  assert.doesNotMatch(card, /\bborder\b|\bring-/)
})

test('the receipt names a medal only right after the workout that earned it, to someone who may open the Avatar', () => {
  const sheet = readFileSync(new URL('../src/components/workout/WorkoutStatsSheet.tsx', import.meta.url), 'utf8')
  const card = readFileSync(new URL('../src/components/avatar/SkillMedals.tsx', import.meta.url), 'utf8')
  const presenters = {
    'src/pages/Player.tsx': true,
    'src/components/DaySheet.tsx': false,
    'src/components/workout/CompletedWorkoutHistoryCards.tsx': false,
    'src/pages/SimpleHome.tsx': false,
  }

  assert.match(sheet, /justFinished = false/)
  // The same check the Avatar route makes, and the medals this one workout raised.
  assert.match(sheet, /justFinished && receipt && clientPolicyForAccount\(appAccess, coachContext\)\.can_use_avatar\s*\? medalsRaisedBy\(receipt\.id, receipt\.user_id, data\) : \[\]/)
  assert.match(sheet, /\{copy\.close\}>×<\/button><\/div>\s*\{newMedals\.length > 0 && <NewMedalsCard medals=\{newMedals\} \/>\}/)
  // Only the fresh finish says so; a reopened receipt never does.
  for (const [file, fresh] of Object.entries(presenters)) {
    const source = readFileSync(new URL(`../${file}`, import.meta.url), 'utf8')
    const sheets = source.match(/<WorkoutStatsSheet\b[\s\S]*?\/>/g) ?? []
    assert.ok(sheets.length > 0, file)
    for (const element of sheets) assert.equal(/\bjustFinished\b/.test(element), fresh, `${file}: ${element}`)
  }
  // The medal lands once with a gleam; Reduce Motion shows it still.
  assert.match(card, /export function NewMedalsCard/)
  assert.match(card, /useReducedMotion\(\)/)
  assert.match(card, /reduceMotion \? false : \{ scale: 0\.5, opacity: 0 \}/)
})

test('the Simple page names the closest medal on its body index card, only to someone who may open the Avatar', () => {
  const simple = readFileSync(new URL('../src/pages/SimpleHome.tsx', import.meta.url), 'utf8')

  // Nothing to say before any drill, or once every medal is earned: nextMedal is null then.
  assert.equal(nextMedal(standings([], [])), null)
  const days = Array.from({ length: 30 }, (_, day) => workout(`2027-01-${String(day + 1).padStart(2, '0')}`))
  const logs = MEDAL_DRILLS.flatMap((row) => row.measure === 'holdSeconds'
    ? [drill(row.movementId, days[0], { seconds: row.gold })]
    : days.slice(0, row.gold).map((session) => drill(row.movementId, session)))
  const every = standings(days, logs)
  assert.equal(medalsEarned(every), MEDAL_TOTAL)
  assert.equal(nextMedal(every), null, 'Every medal earned leaves nothing to say')

  assert.match(simple, /const closestMedal = useMemo\(\(\) => coachPolicy\.can_use_avatar && profile\s*\? nextMedal\(medalStandings\(profile\.user_id, data\)\) : null/)
  assert.match(simple, /Your body index[\s\S]*?\{closestMedal && <div [^>]*><MedalDisc level=\{closestMedal\.level\} size=\{18\} \/><p className="[^"]*">\{nextMedalStep\(closestMedal, t\)\}<\/p><\/div>\}/)
})

test('every medal word reads in English, Romanian and Thai; drill names stay as the catalogue has them', () => {
  const sources = ['../src/lib/skillMedals.ts', '../src/components/avatar/SkillMedals.tsx']
    .map((file) => readFileSync(new URL(file, import.meta.url), 'utf8')).join('\n')
  const words = new Set([
    ...[...sources.matchAll(/\b(?:t|translate)\('([^']+)'\)/g)].map((match) => match[1]),
    ...[...sources.matchAll(/'((?:Your first|Every medal|Any new)[^']+)'/g)].map((match) => match[1]),
    ...Object.values(MEDAL_LEVEL_NAMES), ...Object.values(MEDAL_NAMES),
  ])
  assert.ok(words.size >= 19, [...words].join(' | '))
  for (const word of words) {
    const row = UI_TRANSLATIONS[word]
    assert.ok(row?.ro && row.ro !== word && row?.th && row.th !== word, `${word} needs Romanian and Thai`)
  }
  for (const row of MEDAL_DRILLS) assert.equal(row.name, MOVEMENTS.find((movement) => movement.id === row.movementId)?.name)
})
