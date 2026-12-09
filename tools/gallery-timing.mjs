import { readFileSync } from 'node:fs'
import { EXERCISE_CATALOG } from '../src/data/exerciseCatalog.ts'
import { MOVEMENTS } from '../src/data/movements.ts'
import { tempoFieldsFor } from '../src/lib/liftingTempo.ts'
import { guidedFrame, illustrativeRepSeconds } from '../src/lib/guidedMotion.ts'
import { repDuration } from '../src/lib/playerTimeline.ts'
import cadence from '../ios/APEXNative/APEX/Resources/GuidedArtwork/cadence.json' with { type: 'json' }
import loops from '../ios/APEXNative/APEX/Resources/GuidedArtwork/loop-seconds.json' with { type: 'json' }

const movements = new Map(MOVEMENTS.map(m => [m.id, m]))
const overrides = process.argv[2] ? JSON.parse(readFileSync(process.argv[2], 'utf8')) : {}
const repIds = new Set(EXERCISE_CATALOG.filter(e => e.unit === 'reps').map(e => e.movementID))
for (const [id, value] of Object.entries(overrides)) {
  if (!repIds.has(id) || !Array.isArray(value) || value.length !== 3 ||
      value.some((v, i) => !Number.isFinite(v) || (i === 1 ? v < 0 : v <= 0))) {
    throw Error(`Invalid tempo for ${id}. Supply [lowering, pause, lifting] in seconds.`)
  }
}

function example(item) {
  const id = item.movementID
  const entry = { id, name: item.name, equipment: item.equipment }
  if (item.unit !== 'reps' && !(id in loops)) return { ...entry, kind: 'hold' }

  let kind = 'interval'
  let tempo = null
  let duration = loops[id]
  const exercise = { rep_unit: item.unit, tempo_down_s: 0, tempo_pause_s: 0, tempo_up_s: 0 }
  if (item.unit === 'reps') {
    if (!cadence[id]) throw Error(`No rep cadence for ${id}`)
    Object.assign(exercise, tempoFieldsFor(movements.get(id), 'hypertrophy'))
    kind = 'rep'
    if (overrides[id]) {
      const [down, pause, up] = overrides[id]
      Object.assign(exercise, { tempo_down_s: down, tempo_pause_s: pause, tempo_up_s: up })
      kind = 'authored'
    } else if (exercise.tempo_down_s === 0 && exercise.tempo_up_s === 0) {
      kind = 'demo'
    }
    const { tempo_down_s: down, tempo_pause_s: pause, tempo_up_s: up } = exercise
    tempo = { down, pause, up, first: cadence[id].first, holdAt: cadence[id].pause, cue: cadence[id].pauseCue }
    duration = kind === 'demo' ? illustrativeRepSeconds(id) : repDuration(exercise)
  }
  if (!Number.isFinite(duration) || duration <= 0) throw Error(`No cycle duration for ${id}`)
  const repsInLoop = cadence[id]?.firstSide ? 2 : 1
  const loopSeconds = duration * repsInLoop
  const ticks = Math.round(loopSeconds * 100)
  const block = { exercise, repDuration: duration, targetReps: null }
  // Sampling centisecond centers rounds each transition to GIF precision
  // without accumulating per-frame rounding errors.
  const spans = []
  for (let tick = 0; tick < ticks; tick++) {
    const frame = guidedFrame(id, block, (tick + 0.5) / 100)
    if (!Number.isInteger(frame) || frame < 0 || frame > 7) throw Error(`No frame for ${id} at tick ${tick}`)
    if (spans.at(-1)?.[0] === frame) spans.at(-1)[1] += 1
    else spans.push([frame, 1])
  }
  if (spans[0][0] !== 0 || guidedFrame(id, block, loopSeconds) !== 0 || new Set(spans.map(s => s[0])).size !== 8) {
    throw Error(`Incomplete loop or invalid restart for ${id}`)
  }
  return { ...entry, kind, ticks, repsInLoop, tempo, spans }
}
console.log(JSON.stringify(EXERCISE_CATALOG.map(example)))
