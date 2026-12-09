import assert from 'node:assert/strict'
import test from 'node:test'
import { MOVEMENTS } from '../src/data/movements.ts'
import { guidedFrame } from '../src/lib/guidedMotion.ts'
import { tempoFieldsFor, tempoFor } from '../src/lib/liftingTempo.ts'
import { repDuration } from '../src/lib/playerTimeline.ts'
import cadence from '../ios/APEXNative/APEX/Resources/GuidedArtwork/cadence.json' with { type: 'json' }
import orientations from '../tools/exercise-pose-orientation.json' with { type: 'json' }

test('each coached pause agrees with its source, position, and held illustration', () => {
  const byID = new Map(Object.entries(cadence))
  const originals = new Map(Object.entries(orientations))
  for (const move of MOVEMENTS) {
    const art = byID.get(move.id)
    const prescription = tempoFor(move, 'hypertrophy')
    if (!art || !prescription?.pauseSeconds) continue
    const original = originals.get(move.id)!
    assert.equal(art.pause, original.pause, move.id)
    const fields = tempoFieldsFor(move, 'hypertrophy')
    if ('pauseCue' in art) {
      assert.equal(prescription.pausePosition, 'landmark', move.id)
      assert.ok('pauseCue' in original && original.pauseCue === art.pauseCue, move.id)
      assert.ok(fields.tempo_note.includes(art.pauseCue), move.id)
      assert.ok(prescription.cue.includes(art.pauseCue), move.id)
    } else {
      const expected = { lengthened: 'eccentric', shortened: 'concentric', mid: 'mid' } as const
      assert.equal(expected[prescription.pausePosition as keyof typeof expected], art.pause, move.id)
    }
    const exercise = { ...fields, rep_unit: 'reps' }
    const block = { exercise, repDuration: repDuration(exercise as Parameters<typeof repDuration>[0]), targetReps: 1
    } as Parameters<typeof guidedFrame>[1]
    const outgoing = art.first === 'eccentric' ? fields.tempo_down_s : fields.tempo_up_s
    const end = 'cycle' in art && art.cycle ? ('turn' in art ? art.turn : 4) : 'firstSide' in art ? 3 : 7
    const pauseAt = art.pause === 'mid' ? outgoing / 2
      : art.pause === art.first ? outgoing : fields.tempo_down_s + fields.tempo_up_s
    const tile = art.pause === 'mid' ? Math.round(end / 2) : art.pause === art.first ? end : 0
    for (const t of [.01, .50, .99]) {
      assert.equal(guidedFrame(move.id, block, pauseAt + fields.tempo_pause_s * t), tile, move.id)
    }
  }
})
