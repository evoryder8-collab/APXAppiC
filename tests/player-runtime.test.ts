import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test, { type TestContext } from 'node:test'
import { createSetAnnouncementGate } from '../src/lib/audio.ts'
import { exerciseExecutionCue } from '../src/lib/exerciseGuidance.ts'
import {
  canJumpToCheckpoint,
  prefillSetReps,
  prefillSetWeight,
  reconcilePlayerElapsed,
  speechAnnouncementFallbackMs,
  type Block,
} from '../src/lib/playerTimeline.ts'

const passiveRest = { kind: 'rest' } as Block
const activeSet = { kind: 'set' } as Block

test('backgrounded passive timers reconcile from wall-clock time', () => {
  const result = reconcilePlayerElapsed({
    block: passiveRest,
    elapsed: 24,
    paused: false,
    persistedAt: '2026-07-28T10:00:00.000Z',
    now: Date.parse('2026-07-28T10:02:00.000Z'),
  })
  assert.deepEqual(result, { elapsed: 144, paused: false })
})

test('backgrounded active sets never manufacture repetitions', () => {
  assert.deepEqual(reconcilePlayerElapsed({
    block: activeSet,
    elapsed: 7.5,
    paused: false,
    persistedAt: '2026-07-28T10:00:00.000Z',
    now: Date.parse('2026-07-28T10:02:00.000Z'),
  }), { elapsed: 7.5, paused: true })
})

test('the next set defaults to the most recently entered real load', () => {
  assert.equal(prefillSetWeight([17], 2, null, 2.5), 17)
  assert.equal(prefillSetWeight([17, 20], 3, null, 2.5), 20)
  assert.equal(prefillSetWeight([], 1, 12.5, 2.5), 12.5)
  assert.equal(prefillSetWeight([null, 45], 1, 45, 40), 40, 'a weight changed in set 2 leaves set 1 as it was done')
})

test('the next set remembers corrected reps before falling back to its plan', () => {
  assert.equal(prefillSetReps([6], 2, 8, 8), 6)
  assert.equal(prefillSetReps([6, 7], 3, 8, 8), 7)
  assert.equal(prefillSetReps([], 1, 8, 10), 8)
  assert.equal(prefillSetReps([], 1, null, 10), 10)
})

test('speech announcements always have a bounded Safari fail-safe', () => {
  assert.equal(speechAnnouncementFallbackMs('Push-up. Set 1 of 3.'), 2_700)
  assert.equal(speechAnnouncementFallbackMs('x'), 2_500)
  assert.equal(speechAnnouncementFallbackMs('x'.repeat(200)), 9_000)
})

function announcementFixture(t: TestContext) {
  t.mock.timers.enable({ apis: ['setTimeout'] })
  class Utterance {
    onend!: () => void
    onerror!: () => void
  }
  const spoken: Utterance[] = []
  const speechSynthesis = {
    getVoices: () => [],
    cancel() {}, // Deliberately let tests deliver cancelled events out of order.
    speak(u: Utterance) { spoken.push(u) },
  }
  const globals = { window: { speechSynthesis, setTimeout, clearTimeout }, SpeechSynthesisUtterance: Utterance }
  for (const [key, value] of Object.entries(globals)) {
    const original = Object.getOwnPropertyDescriptor(globalThis, key)
    t.after(() => {
      if (original) Object.defineProperty(globalThis, key, original)
      else Reflect.deleteProperty(globalThis, key)
    })
    Object.defineProperty(globalThis, key, { configurable: true, value })
  }
  const gate = createSetAnnouncementGate()
  const releases: number[] = []
  const enter = (index: 0 | 2) => {
    const text = index === 0 ? 'Push-up. Set 1 of 3.' : 'Push-up. Set 2 of 3.'
    gate.begin(text, 'en', speechAnnouncementFallbackMs(text), () => releases.push(index))
  }
  return { enter, cancel: gate.cancel, spoken, speechSynthesis, releases }
}

test('a cancelled intro cannot remove the fallback for a silent next set', (t) => {
  const { enter, spoken, releases } = announcementFixture(t)
  enter(0)
  t.mock.timers.tick(100)
  assert.equal(canJumpToCheckpoint(activeSet, 0, 2, false), true)
  enter(2)
  t.mock.timers.tick(50)
  spoken[0].onerror()
  t.mock.timers.tick(2_649)
  assert.deepEqual(releases, [])
  t.mock.timers.tick(1)
  assert.deepEqual(releases, [2])
  spoken[1].onend()
  spoken[1].onerror()
  assert.deepEqual(releases, [2])
})

test('jumping A to B to A holds for the new A even if the first A finishes', (t) => {
  const { enter, spoken, releases } = announcementFixture(t)
  enter(0)
  enter(2)
  assert.equal(canJumpToCheckpoint(activeSet, 2, 0, false), true)
  enter(0)
  spoken[0].onend()
  spoken[1].onerror()
  t.mock.timers.tick(2_699)
  assert.deepEqual(releases, [])
  spoken[2].onend()
  assert.deepEqual(releases, [0])
  t.mock.timers.tick(10_000)
  assert.deepEqual(releases, [0])
})

test('cancellation invalidates callbacks and current errors release exactly once', (t) => {
  const { enter, cancel, spoken, releases } = announcementFixture(t)
  enter(0)
  cancel()
  spoken[0].onerror()
  t.mock.timers.tick(10_000)
  assert.deepEqual(releases, [])
  enter(2)
  spoken[1].onerror()
  spoken[1].onend()
  assert.deepEqual(releases, [2])
  t.mock.timers.tick(10_000)
  assert.deepEqual(releases, [2])
})

test('synchronous completion and failed speech startup never leave a hold', (t) => {
  const { enter, speechSynthesis, releases } = announcementFixture(t)
  speechSynthesis.speak = u => u.onend()
  enter(0)
  speechSynthesis.speak = () => { throw new Error('speech unavailable') }
  enter(2)
  assert.deepEqual(releases, [0, 2])
  t.mock.timers.tick(10_000)
  assert.deepEqual(releases, [0, 2])
})

test('guided logging keeps RIR unreported per set until it is selected and can clear it again', () => {
  const player = readFileSync(new URL('../src/pages/Player.tsx', import.meta.url), 'utf8')
  const facts = readFileSync(new URL('../src/components/workout/ExerciseFactFields.tsx', import.meta.url), 'utf8')
  assert.match(player, /rir: existing\?\.sets\[index\]\?\.rir \?\? null/)
  assert.match(player, /<ExerciseFactFields/)
  assert.match(player, /serializeExerciseSets\(/)
  assert.match(facts, /rir: \{ label: 'RIR', key: 'rir'/)
  assert.match(facts, /onChange\(null\)/)
})

test('exercise instructions are localized and available from the player list', () => {
  assert.match(exerciseExecutionCue('Bulgarian Split Squat', 'ro'), /talpa|picior/i)
  assert.match(exerciseExecutionCue('Focus T25 · Lower Focus', 'th'), /หน้าจอ|ท่าปรับง่าย/)
  const player = readFileSync(new URL('../src/pages/Player.tsx', import.meta.url), 'utf8')
  assert.match(player, /selectedExerciseInfo/)
  assert.match(player, /exerciseExecutionCue/)
  assert.match(player, /Completed with modifier/)
})

test('Focus T25 review uses completion-specific controls instead of strength fields', () => {
  const receipt = readFileSync(new URL('../src/components/workout/WorkoutStatsSheet.tsx', import.meta.url), 'utf8')
  assert.match(receipt, /isFocusT25Name/)
  assert.match(receipt, /copy\.modifier/)
  assert.match(receipt, /weight_kg: null/)
  assert.match(receipt, /rir: null/)
})
