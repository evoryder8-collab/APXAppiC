import type { Block } from './playerTimeline'
import cadence from '../../ios/APEXNative/APEX/Resources/GuidedArtwork/cadence.json' with { type: 'json' }

type SetBlock = Extract<Block, { kind: 'set' }>
const movements = new Map(Object.entries(cadence))

// Sheets start in the exercise's starting position. The player owns the clock,
// including the reset after the return phase and the final set transition.
export function guidedFrame(id: string, block: SetBlock, elapsed: number): number | null {
  const timing = movements.get(id)
  const { tempo_down_s: down, tempo_up_s: up, tempo_pause_s: pause, rep_unit: unit } = block.exercise
  if (!timing || (unit !== 'reps' && unit !== 'max') || !(down > 0 && up > 0 && pause >= 0)
    || !Number.isFinite(elapsed) || !Number.isFinite(block.repDuration) || block.repDuration <= 0) return null
  if (block.targetReps != null && elapsed >= block.targetReps * block.repDuration) return 0
  let time = Math.max(0, elapsed) % block.repDuration
  const [out, back] = timing.first === 'eccentric' ? [down, up] : [up, down]
  const stop = timing.pause === 'mid' ? out / 2 : timing.pause === timing.first ? out : out + back
  if (time >= stop) time = Math.max(stop, time - pause)
  if ('cycle' in timing && timing.cycle) {
    if (time >= out + back) return 0
    return Math.min(7, Math.floor(time < out ? 4 * time / out : 4 + 4 * (time - out) / back))
  }
  const position = time < out ? time / out : Math.max(0, 1 - (time - out) / back)
  return Math.round(7 * position)
}
