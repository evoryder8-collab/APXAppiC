import type { Block } from './playerTimeline'
import cadence from '../../ios/APEXNative/APEX/Resources/GuidedArtwork/cadence.json' with { type: 'json' }
import loopSeconds from '../../ios/APEXNative/APEX/Resources/GuidedArtwork/loop-seconds.json' with { type: 'json' }
import demoSeconds from '../../ios/APEXNative/APEX/Resources/GuidedArtwork/demo-seconds.json' with { type: 'json' }

type SetBlock = Extract<Block, { kind: 'set' }>

export function shouldSeekGuidedVideo(state: {
  currentTime: number
  targetSeconds: number
  playing: boolean
  readyState: number
  seeking: boolean
  buffered: ReadonlyArray<readonly [number, number]>
}): boolean {
  // Never seek before a frame is decoded or while a seek is already in flight:
  // repeated seeks on a slow connection abort HTTP range requests and starve playback.
  if (state.seeking || state.readyState < 2) return false
  const drift = Math.abs(state.currentTime - state.targetSeconds)
  if (!state.playing) return drift > 0.04
  if (state.readyState >= 3) return drift > 0.13
  const targetBuffered = state.buffered.some(([start, end]) => state.targetSeconds >= start && state.targetSeconds <= end)
  return targetBuffered && drift > 0.5
}

export function isGuidedVideoSynchronized(state: {
  currentTime: number
  targetSeconds: number | undefined
  readyState: number
  seeking: boolean
  loopSeconds?: number
}): boolean {
  // While the browser is seeking or lacks playable frames, keep the still poster visible
  // and suppress step captions so a stalled frame can never sit under the wrong exercise label.
  if (state.seeking || state.readyState < 3) return false
  if (state.targetSeconds == null) return true
  let drift = Math.abs(state.currentTime - state.targetSeconds)
  if (state.loopSeconds && state.loopSeconds > 0) {
    drift = Math.min(drift, Math.abs(state.loopSeconds - drift))
  }
  return drift <= 1.25
}

// The bundled film travels down for 2 seconds, rises for 1 and settles for 0.4.
export function flyingLungePlayback(block: SetBlock, elapsed: number) {
  const { tempo_down_s: down, tempo_up_s: up, tempo_pause_s: hold } = block.exercise
  if (!Number.isFinite(elapsed) || !Number.isFinite(block.repDuration) || block.repDuration <= 0 ||
      !(down > 0 && up > 0 && hold >= 0) ||
      (block.targetReps != null && elapsed >= block.targetReps * block.repDuration)) {
    return { seconds: 0, rate: 0 }
  }
  const t = Math.max(0, elapsed) % block.repDuration
  if (t < down) return { seconds: 2 * t / down, rate: 2 / down }
  if (t < down + hold) return { seconds: 2, rate: 0 }
  if (t < down + hold + up) return { seconds: 2 + (t - down - hold) / up, rate: 1 / up }
  return { seconds: Math.min(3.39, 3 + t - down - hold - up), rate: 1 }
}

const movements = new Map(Object.entries(cadence))
const loops = new Map<string, number>(Object.entries(loopSeconds))
const repDemos = new Map<string, number>(Object.entries(demoSeconds))

export function illustrativeRepSeconds(id: string): number {
  return repDemos.get(id) ?? 4
}

export function showsExamplePace(id: string, block: SetBlock): boolean {
  const e = block.exercise
  return loops.has(id) || movements.has(id) && ((e.rep_unit !== 'reps' && e.rep_unit !== 'max')
    || !(e.tempo_down_s > 0 && e.tempo_up_s > 0))
}

// Sheets start in the exercise's starting position. The player owns the clock,
// including the reset after the return phase and the final set transition.
export function guidedFrame(id: string, block: SetBlock | null, elapsed: number): number | null {
  // A challenge preview has no prescribed set, so it plays the full demonstration at example pace.
  if (!Number.isFinite(elapsed)) return null
  // Full-cycle illustrations repeat on the active clock independently of the workout target.
  const seconds = loops.get(id)
  if (seconds != null && Number.isFinite(seconds) && seconds > 0) {
    return Math.min(7, Math.floor((Math.max(0, elapsed) % seconds) / seconds * 8))
  }
  const timing = movements.get(id)
  if (!timing) return null
  const example = !block || showsExamplePace(id, block)
  const duration = example ? illustrativeRepSeconds(id) : block.repDuration
  const firstSide = 'firstSide' in timing ? timing.firstSide : null
  const last = firstSide ? 3 : 7
  const repIndex = Math.floor(Math.max(0, elapsed) / duration)
  const visibleRep = !example && block.targetReps != null ? Math.min(repIndex, Math.max(0, block.targetReps - 1)) : repIndex
  const otherSide = block?.side ? block.side !== firstSide : visibleRep % 2 === 1
  const row = firstSide && otherSide ? 4 : 0
  if (example) {
    const phase = (Math.max(0, elapsed) % duration) / duration
    return 'cycle' in timing && timing.cycle
      ? Math.min(7, Math.floor(8 * phase))
      : row + Math.round(last * (1 - Math.abs(1 - 2 * phase)))
  }
  const { tempo_down_s: down, tempo_up_s: up, tempo_pause_s: pause } = block.exercise
  if (!(pause >= 0) || !Number.isFinite(block.repDuration) || block.repDuration <= 0) return null
  if (block.targetReps != null && elapsed >= block.targetReps * block.repDuration) return row
  let time = Math.max(0, elapsed) % block.repDuration
  const [out, back] = timing.first === 'eccentric' ? [down, up] : [up, down]
  const stop = timing.pause === 'mid' ? out / 2 : timing.pause === timing.first ? out : out + back
  if (time >= stop) time = Math.max(stop, time - pause)
  if ('cycle' in timing && timing.cycle) {
    if (time >= out + back) return 0
    const turn = 'turn' in timing ? timing.turn : 4
    return Math.min(7, Math.floor(time < out ? turn * time / out : turn + (8 - turn) * (time - out) / back))
  }
  const position = time < out ? time / out : Math.max(0, 1 - (time - out) / back)
  return row + Math.round(last * position)
}
