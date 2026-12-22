import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { buildTimeline, canAdvanceRest, canJumpToCheckpoint, estimatedTimelineMinutes, translatedNextLabel } from '../src/lib/playerTimeline.ts'
import { estimateSessionSeconds } from '../src/lib/sessionShape.ts'
import type { PlannedDay, PlannedExercise } from '../src/lib/plan.ts'

function exercise(patch: Partial<PlannedExercise> = {}): PlannedExercise {
  return {
    id: 'bench', user_id: 'u', program_day_id: 'd', name: 'Bench Press', sets: 3, planned_sets: 3,
    rep_min: 8, rep_max: 10, rep_unit: 'reps', per_side: false, rest_sec: 90,
    tempo_up_s: 1, tempo_down_s: 2, tempo_pause_s: 0, tempo_note: '', notes: '', increment_kg: 2.5,
    is_lite: false, optional: false, sort_order: 0, swapped: false, ...patch,
  }
}

test('a different strength exercise gets three minutes total and can start early after review', () => {
  const press = exercise({ name: 'Strict Bodyweight Push-Up', sets: 2, planned_sets: 2, rest_sec: 75 })
  const diamond = exercise({ id: 'diamond', name: 'Diamond Push-Up', sets: 1, planned_sets: 1 })
  const plan: PlannedDay = {
    programDay: null, exercises: [press, diamond],
    warmup: '', warmupDuration: 0, badges: [], isDeload: false, isEventDay: false, isRecoveryMicro: false,
    taperFactor: 1, legsBlocked: false, layoffDeload: false,
  }
  const rests = buildTimeline(plan).filter((block) => block.kind === 'rest')
  assert.deepEqual(rests.map((block) => block.duration), [75, 180])
  assert.equal(canAdvanceRest(rests[1], false), false)
  assert.equal(canAdvanceRest(rests[1], true), true)
  assert.equal(estimatedTimelineMinutes(plan), Math.round(estimateSessionSeconds(plan.exercises) / 60))

  const transition = (last: PlannedExercise, next: PlannedExercise) => buildTimeline({
    ...plan,
    exercises: [{ ...last, sets: 1, planned_sets: 1 }, next],
  }).find((block) => block.kind === 'rest')?.duration
  const pressWithID = { ...press, name: 'Custom label', movement_id: 'push_up' }
  for (const [start, end] of [
    ['Weighted or Feet-Elevated Push-Up', 'Dumbbell Overhead Press'],
    ['Band-Assisted Chin-Up', 'One-Arm Supported Dumbbell Row'],
    ['Weighted backpack push-up', 'Bodyweight Squat'],
    ['Reverse Lunge', 'B-Stance or Single-Leg Hip Thrust'],
  ]) {
    assert.equal(transition({ ...press, name: start }, { ...diamond, name: end }), 180, start)
  }
  assert.equal(transition(pressWithID, { ...diamond, name: 'Diamond Pushups', movement_id: 'stale-id' }), 180)
  assert.equal(transition({ ...pressWithID, rest_sec: 230 }, diamond), 230)
  assert.equal(transition(pressWithID, { ...diamond, movement_id: 'push_up' }), 75)
  assert.equal(transition(pressWithID, { ...diamond, name: 'Uncatalogued next move' }), 75)
  assert.equal(transition(pressWithID, { ...diamond, name: 'Low Lunge', rep_unit: 'seconds' }), 75)
  assert.equal(transition(pressWithID, { ...diamond, rep_unit: 'check' }), 75)
})

test('weighted sets request per-set load during rests but not between exercises', () => {
  const plan: PlannedDay = {
    programDay: null,
    exercises: [exercise(), exercise({ id: 'row', name: 'Row' })],
    warmup: 'Warm up', warmupDuration: 180, badges: [], isDeload: false, isEventDay: false, isRecoveryMicro: false, taperFactor: 1, legsBlocked: false, layoffDeload: false,
  }
  const rests = buildTimeline(plan).filter((block) => block.kind === 'rest')
  assert.deepEqual(rests.filter((block) => block.captureLoad).map((block) => [block.exIdx, block.afterSet]), [[0, 1], [0, 2], [1, 1], [1, 2]])
  assert.equal(rests.find((block) => block.exIdx === 0 && block.afterSet === 3)?.captureLoad, false)
  assert.equal(rests.find((block) => block.exIdx === 0 && block.afterSet === 3)?.reviewExercise, true)
  const transitionRestIndex = buildTimeline(plan).findIndex((block) => block.kind === 'rest' && block.exIdx === 0 && block.afterSet === 3)
  assert.ok(transitionRestIndex >= 0)
  assert.notEqual(buildTimeline(plan)[transitionRestIndex - 1]?.kind, 'log')
})

test('zero recovery retains only the next movements real setup time', () => {
  const plan: PlannedDay = {
    programDay: null,
    exercises: [
      exercise({ id: 'prep', name: 'Barbell Back Squat', sets: 1, planned_sets: 1, rest_sec: 0 }),
      exercise({ id: 'bridge', name: 'Glute Bridge', sets: 1, planned_sets: 1 }),
    ],
    warmup: '', warmupDuration: 0, badges: [], isDeload: false, isEventDay: false,
    isRecoveryMicro: false, taperFactor: 1, legsBlocked: false, layoffDeload: false,
  }

  const transition = buildTimeline(plan).find((block) => (
    block.kind === 'rest' && block.exIdx === 0 && block.afterSet === 1
  ))
  assert.ok(transition?.kind === 'rest')
  assert.equal(transition.duration, 15,
    'zero recovery must not be promoted to the old 60-second default')

  const custom = buildTimeline({
    ...plan,
    exercises: plan.exercises.map((row, index) => index === 0
      ? { ...row, name: 'Uncatalogued prep', rest_sec: 37 }
      : row),
  }).find((block) => block.kind === 'rest' && block.exIdx === 0 && block.afterSet === 1)
  assert.ok(custom?.kind === 'rest')
  assert.equal(custom.duration, 37,
    'an ordinary custom rest remains exact when it covers setup')
})

test('a final-set review rest cannot be skipped before its facts are resolved', () => {
  const plan: PlannedDay = {
    programDay: null,
    exercises: [exercise(), exercise({ id: 'row', name: 'Row' })],
    warmup: '', warmupDuration: 0, badges: [], isDeload: false, isEventDay: false,
    isRecoveryMicro: false, taperFactor: 1, legsBlocked: false, layoffDeload: false,
  }
  const review = buildTimeline(plan).find((block) => (
    block.kind === 'rest' && block.exIdx === 0 && block.reviewExercise
  ))
  assert.ok(review?.kind === 'rest')
  assert.equal(canAdvanceRest(review, false), false)
  assert.equal(canAdvanceRest(review, undefined), false)
  assert.equal(canAdvanceRest(review, true), true)

  const ordinary = buildTimeline(plan).find((block) => block.kind === 'rest' && !block.reviewExercise)
  assert.ok(ordinary?.kind === 'rest')
  assert.equal(canAdvanceRest(ordinary, false), true)
})

test('an unresolved review rest blocks forward checkpoint jumps but not going back', () => {
  const plan: PlannedDay = {
    programDay: null,
    exercises: [exercise(), exercise({ id: 'row', name: 'Row' })],
    warmup: '', warmupDuration: 0, badges: [], isDeload: false, isEventDay: false,
    isRecoveryMicro: false, taperFactor: 1, legsBlocked: false, layoffDeload: false,
  }
  const blocks = buildTimeline(plan)
  const reviewIndex = blocks.findIndex((block) => block.kind === 'rest' && block.reviewExercise)
  assert.ok(reviewIndex > 0)
  const review = blocks[reviewIndex]
  assert.ok(review.kind === 'rest')

  assert.equal(canJumpToCheckpoint(review, reviewIndex, reviewIndex + 1, false), false)
  assert.equal(canJumpToCheckpoint(review, reviewIndex, blocks.length - 1, undefined), false)
  assert.equal(canJumpToCheckpoint(review, reviewIndex, reviewIndex - 1, false), true)
  assert.equal(canJumpToCheckpoint(review, reviewIndex, reviewIndex + 1, true), true)
})

test('bodyweight exercises do not ask for a meaningless kilogram entry', () => {
  const plan: PlannedDay = {
    programDay: null,
    exercises: [exercise({ increment_kg: 0, name: 'Push-ups' })],
    warmup: 'Warm up', warmupDuration: 180, badges: [], isDeload: false, isEventDay: false, isRecoveryMicro: false, taperFactor: 1, legsBlocked: false, layoffDeload: false,
  }
  const rests = buildTimeline(plan).filter((block) => block.kind === 'rest')
  assert.ok(rests.every((block) => !block.captureLoad))
})

test('every single-sided exercise gets a leg-change block sized to the movement', () => {
  const plan: PlannedDay = {
    programDay: null,
    exercises: [exercise({ name: 'Bulgarian Split Squat', planned_sets: 1, sets: 1, per_side: true })],
    warmup: '', warmupDuration: 0, badges: [], isDeload: false, isEventDay: false, isRecoveryMicro: false, taperFactor: 1, legsBlocked: false, layoffDeload: false,
  }
  const timeline = buildTimeline(plan)
  const left = timeline.findIndex((block) => block.kind === 'set' && block.side === 'left')
  assert.equal(timeline[left + 1]?.kind, 'side_switch')
  const duration = timeline[left + 1]?.kind === 'side_switch' ? timeline[left + 1].duration : 0
  // Three seconds was the old fixed guess for every switch. Resetting a rear
  // foot on a bench takes longer than that on its own, and a split squat also
  // leaves most people needing a breath before the second leg is worth
  // training at all.
  assert.ok(duration >= 20, `a split squat leg change was given ${duration}s`)
  assert.equal(timeline[left + 2]?.kind === 'set' ? timeline[left + 2].side : null, 'right')

  // The block used to fire only for exercises whose name matched a regex for
  // split squats, so every other single-sided movement had no switch at all.
  const rowPlan: PlannedDay = {
    ...plan,
    exercises: [exercise({ name: 'One-Arm Dumbbell Row', planned_sets: 1, sets: 1, per_side: true })],
  }
  const rowTimeline = buildTimeline(rowPlan)
  const rowLeft = rowTimeline.findIndex((block) => block.kind === 'set' && block.side === 'left')
  assert.equal(rowTimeline[rowLeft + 1]?.kind, 'side_switch',
    'a single-arm row sent the follower straight from one side to the other')
})

test('linked exercises run as labelled rounds with recovery after the pair', () => {
  const group = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'
  const grouped = (patch: Partial<PlannedExercise>, position: number): PlannedExercise => exercise({
    ...patch,
    ...({ work_group_id: group, work_group_position: position } as unknown as Partial<PlannedExercise>),
    planned_sets: 2,
    sets: 2,
  })
  const plan: PlannedDay = {
    programDay: null,
    exercises: [
      grouped({ id: 'press', name: 'Machine Chest Press', rest_sec: 90 }, 1),
      grouped({ id: 'row', name: 'Seated Cable Row', rest_sec: 75 }, 2),
    ],
    warmup: '', warmupDuration: 0, badges: [], isDeload: false, isEventDay: false,
    isRecoveryMicro: false, taperFactor: 1, legsBlocked: false, layoffDeload: false,
  }

  const timeline = buildTimeline(plan)
  const sets = timeline.filter((block) => block.kind === 'set')
  assert.deepEqual(
    sets.map((block) => [block.exIdx, block.setNo]),
    [[0, 1], [1, 1], [0, 2], [1, 2]],
    'exercise-major order silently flattens the linked work',
  )
  assert.deepEqual(
    sets.map((block) => (block as typeof block & { groupLabel?: string }).groupLabel),
    ['A1', 'A2', 'A1', 'A2'],
  )

  const firstPress = timeline.findIndex((block) => block.kind === 'set' && block.exIdx === 0 && block.setNo === 1)
  const firstRow = timeline.findIndex((block) => block.kind === 'set' && block.exIdx === 1 && block.setNo === 1)
  const transition = timeline[firstPress + 1]
  const recovery = timeline[firstRow + 1]
  assert.ok(transition?.kind === 'rest')
  assert.equal(transition.duration, 15)
  assert.equal((transition as typeof transition & { workGroupTransition?: boolean }).workGroupTransition, true)
  assert.match(transition.nextLabel, /^A2 · Seated Cable Row, round 1$/)
  assert.ok(recovery?.kind === 'rest')
  assert.equal((recovery as typeof recovery & { workGroupTransition?: boolean }).workGroupTransition, false)
  assert.equal(recovery.duration, 90, 'the long recovery belongs after the complete pair')
  assert.match(recovery.nextLabel, /^A1 · Machine Chest Press, round 2$/)
  // The rest screen shows it and the voice says it.
  const words: Record<string, string> = { 'Seated Cable Row': 'Ramat la cablu din șezut', Round: 'Runda', Set: 'Setul' }
  const translate = (value: string) => words[value] ?? value
  assert.equal(translatedNextLabel(transition.nextLabel, translate), 'A2 · Ramat la cablu din șezut, Runda 1')
  assert.equal(translatedNextLabel('Seated Cable Row, set 2', translate), 'Ramat la cablu din șezut, Setul 2')
})

test('an orphaned group id remains an ordinary sequential exercise', () => {
  const groupedPatch = {
    work_group_id: 'bbbbbbbb-cccc-4ddd-8eee-ffffffffffff',
    work_group_position: 1,
  } as unknown as Partial<PlannedExercise>
  const plan: PlannedDay = {
    programDay: null,
    exercises: [
      exercise({ id: 'press', name: 'Machine Chest Press', planned_sets: 2, sets: 2, ...groupedPatch }),
      exercise({ id: 'row', name: 'Seated Cable Row', planned_sets: 2, sets: 2 }),
    ],
    warmup: '', warmupDuration: 0, badges: [], isDeload: false, isEventDay: false,
    isRecoveryMicro: false, taperFactor: 1, legsBlocked: false, layoffDeload: false,
  }

  const order = buildTimeline(plan)
    .filter((block) => block.kind === 'set')
    .map((block) => [block.exIdx, block.setNo])
  assert.deepEqual(order, [[0, 1], [0, 2], [1, 1], [1, 2]])
})

test('a decision checkpoint remains one checkpoint when legacy data carries multiple sets', () => {
  const plan: PlannedDay = {
    programDay: null,
    exercises: [exercise({ rep_unit: 'check', sets: 3, planned_sets: 3 })],
    warmup: '', warmupDuration: 0, badges: [], isDeload: false, isEventDay: false,
    isRecoveryMicro: false, taperFactor: 1, legsBlocked: false, layoffDeload: false,
  }

  assert.equal(buildTimeline(plan).filter((block) => block.kind === 'check').length, 1)
})

test('lunges swap legs every rep while split squats keep one leg at a time', async () => {
  // iPhone testLungesSwapLegsEveryRepWhileSplitSquatsKeepOneLegAtATime (f636d289)
  const { canAlternateSides, countedRep, countedSetSeconds, alternatingLeg, estimatedTimelineMinutes } = await import('../src/lib/playerTimeline.ts')
  const { MOVEMENTS } = await import('../src/data/movements.ts')
  const lungeNamed = (name: string, patch: Partial<PlannedExercise> = {}) => exercise({ id: name, name, per_side: true, ...patch })
  for (const name of ['Reverse Lunge', 'Forward Lunge', 'Walking Lunge', 'Reverse Lunge (backpack)', 'Supported Reverse Lunge', 'Front Rack Lunge']) {
    assert.equal(canAlternateSides(lungeNamed(name)), true, name)
  }
  for (const name of ['Bulgarian Split Squat', 'Split Squat', 'Step-Up', 'Landmine Reverse Lunge', 'Landmine Lateral Lunge',
    'Kettlebell Reverse Lunge to Press', 'Flying Lunge', 'Single-Arm Dumbbell Row']) {
    assert.equal(canAlternateSides(lungeNamed(name)), false, name)
  }
  assert.equal(canAlternateSides(lungeNamed('Low Lunge', { rep_min: 30, rep_max: 30, rep_unit: 'seconds' })), false, 'a held lunge has no reps to swap on')
  assert.equal(canAlternateSides(exercise({ name: 'Kettlebell Lunge with Rotation' })), false, 'a lunge the plan does not count per side stays one plain set')
  // Every catalogue lunge that can step back to centre swaps legs; a fixed stance, a landmine or one racked kettlebell does not.
  const byId = (id: string) => {
    const movement = MOVEMENTS.find((candidate) => candidate.id === id)!
    return lungeNamed(movement.name, { movement_id: id, rep_unit: movement.repUnit === 'seconds' ? 'seconds' : 'reps' })
  }
  for (const id of ['reverse_lunge', 'walking_lunge', 'forward_lunge', 'sandbag_lunge', 'front_rack_lunge', 'lateral_lunge',
    'kettlebell_curtsy_lunge', 'curtsy_lunge_bodyweight', 'dumbbell_curtsy_lunge', 'steel_mace_rotational_lunge']) {
    assert.equal(canAlternateSides(byId(id)), true, id)
  }
  for (const id of ['bulgarian_split_squat', 'split_squat', 'smith_split_squat', 'split_squat_jump', 'step_up', 'chair_step_up',
    'kettlebell_step_up', 'box_step_up_bodyweight', 'lateral_step_up', 'barbell_step_up', 'dumbbell_step_up_with_knee_drive',
    'landmine_reverse_lunge', 'landmine_lateral_lunge', 'kettlebell_reverse_lunge_to_press', 'flying_lunge', 'low_lunge', 'reverse_lunge_to_knee_drive']) {
    assert.equal(canAlternateSides(byId(id)), false, id)
  }

  // 12 a side at 3.9 s a rep: one leg at a time is 12 reps, alternating is all 24 lunges in one run.
  const lunge = lungeNamed('Reverse Lunge', { rep_min: 12, rep_max: 12, tempo_up_s: 1.5, tempo_down_s: 2, tempo_pause_s: 0 })
  assert.equal(countedRep(1_000, lunge), 12)
  assert.equal(countedRep(1_000, lunge, true), 24)
  assert.equal(countedRep(3.9 * 12 + 0.2, lunge, true), 13)
  assert.equal(countedRep(0.05, lunge), null)
  assert.ok(Math.abs(countedSetSeconds(lunge)! - (12 * 3.9 + 0.3)) < 0.001)
  assert.ok(Math.abs(countedSetSeconds(lunge, true)! - (24 * 3.9 + 0.3)) < 0.001)

  // Left 1, right 1, left 2 ... and the set records what both legs have done.
  const legs = [0, 1, 2, 3, 4].map(alternatingLeg)
  assert.deepEqual(legs.map((leg) => leg.side), ['left', 'left', 'right', 'left', 'right'])
  assert.deepEqual(legs.map((leg) => leg.rep), [0, 1, 1, 2, 2])
  assert.deepEqual(legs.map((leg) => leg.done), [0, 0, 1, 1, 2])
  assert.deepEqual(alternatingLeg(24), { side: 'right', rep: 12, done: 12 })

  // The player's timeline: an alternating lunge is one run per set with no switch pause; a split squat keeps both sides.
  const plan: PlannedDay = {
    programDay: null, exercises: [lunge, lungeNamed('Bulgarian Split Squat', { sets: 1, planned_sets: 1 })],
    warmup: '', warmupDuration: 0, badges: [], isDeload: false, isEventDay: false,
    isRecoveryMicro: false, taperFactor: 1, legsBlocked: false, layoffDeload: false,
  }
  const sides = (alternateLunges: boolean, exIdx: number) => buildTimeline(plan, { alternateLunges })
    .filter((block) => (block.kind === 'set' || block.kind === 'side_switch') && block.exIdx === exIdx)
    .map((block) => block.kind === 'set' ? `${block.setNo}:${block.side ?? (block.alternating ? 'both' : 'none')}` : 'switch')
  assert.deepEqual(sides(true, 0), ['1:both', '2:both', '3:both'])
  assert.deepEqual(sides(false, 0), ['1:left', 'switch', '1:right', '2:left', 'switch', '2:right', '3:left', 'switch', '3:right'])
  assert.deepEqual(sides(true, 1), ['1:left', 'switch', '1:right'])
  assert.equal(buildTimeline(plan, { alternateLunges: true }).find((block) => block.kind === 'set')?.resultKey, '0-1')
  // The same 24 lunges a set take the same time, less the switch pause.
  assert.ok(estimatedTimelineMinutes(plan, { alternateLunges: true }) <= estimatedTimelineMinutes(plan, { alternateLunges: false }))

  // The player offers the switch, keeps it on the device and counts every lunge of an alternating set.
  const player = readFileSync(new URL('../src/pages/Player.tsx', import.meta.url), 'utf8')
  assert.match(player, /'guided-alternate-lunges'/)
  assert.match(player, /t\('Alternate legs'\)/)
  assert.match(player, /countedRep\([^)]*true\)/)
  assert.match(player, /alternatingLeg\(/)
  // A workout in progress is restored in the leg order its saved position was counted in.
  assert.match(player, /return saved\.alternateLunges === true/)
  assert.match(player, /\.\.\.draftIdentity, alternateLunges, persistedAt/)
})
