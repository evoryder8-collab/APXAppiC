import { useEffect, useId, useLayoutEffect, useRef, type ReactNode } from 'react'
import type { Stop } from '../../lib/cookbook/types'
import type { PlateWords } from './words'

const isCalm = () => matchMedia('(prefers-reduced-motion: reduce)').matches
const ease = (part: number) => 1 - (1 - part) ** 3

/** Runs `step` from 0 to 1 and gives back the way to stop it. */
function glide(milliseconds: number, step: (part: number) => void): () => void {
  const start = performance.now()
  let frame = 0
  const next = (now: number) => {
    const part = isCalm() ? 1 : Math.min(1, Math.max(0, now - start) / milliseconds)
    step(ease(part))
    if (part < 1) frame = requestAnimationFrame(next)
  }
  next(start)
  return () => cancelAnimationFrame(frame)
}

/** A number that rolls like a counter. A screen reader hears the slider instead. */
export function Rolling({ value, unit = '' }: { value: number; unit?: string }) {
  const place = useRef<HTMLSpanElement>(null), shown = useRef(value)
  // A layout effect ends with the page itself. Any other one ends a frame later, when the number has no place left.
  useLayoutEffect(() => {
    const from = shown.current
    return glide(420, (part) => {
      shown.current = from + (value - from) * part
      place.current!.textContent = Math.round(shown.current) + unit
    })
  }, [value, unit])
  return <span ref={place} />
}

/** A rail whose knob follows the finger and rests on whole numbers. It goes no further than `most`. */
export function Rail({ id, min, max, most = max, value, says, knob, onValue }: {
  id: string; min: number; max: number; most?: number; value: number; says: string; knob?: ReactNode; onValue: (value: number) => void
}) {
  const rail = useRef<HTMLDivElement>(null), input = useRef<HTMLInputElement>(null), stopGlide = useRef(() => {}), held = useRef(false)
  const place = (at: number) => rail.current!.style.setProperty('--at', String((at - min) / (max - min)))
  const settle = (to: number) => {
    stopGlide.current()
    const from = Number(input.current!.value)
    stopGlide.current = glide(240, (part) => {
      const at = from + (to - from) * part
      input.current!.value = String(at)
      place(at)
    })
  }
  useLayoutEffect(() => { input.current!.value = String(value); place(value); return () => stopGlide.current() }, []) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { if (!held.current) settle(value) }, [value]) // eslint-disable-line react-hooks/exhaustive-deps
  const go = (to: number) => {
    const next = Math.max(min, Math.min(most, Math.round(to)))
    if (next !== value) { navigator.vibrate?.(8); onValue(next) }
    return next
  }
  return (
    <div ref={rail} className="rail">
      <input ref={input} id={id} type="range" min={min} max={max} step={0.01} aria-valuetext={says}
        onPointerDown={() => { held.current = true }}
        onInput={(event) => {
          const at = Number(event.currentTarget.value)
          // Without a finger it was a screen reader, whose small steps would need many swipes from one stop to the next.
          if (!held.current) { settle(go(at > value ? value + 1 : value - 1)); return }
          stopGlide.current()
          place(Math.min(at, most))
          go(at)
        }}
        onPointerUp={() => { held.current = false; settle(go(Number(input.current!.value))) }}
        onPointerCancel={() => { held.current = false; settle(value) }}
        onKeyDown={(event) => {
          const by = { ArrowRight: 1, ArrowUp: 1, PageUp: 1, ArrowLeft: -1, ArrowDown: -1, PageDown: -1, Home: -max, End: max }[event.key]
          if (by) { event.preventDefault(); go(value + by) }
        }} />
      <div className="rail-fill" />
      <div className="rail-dots" aria-hidden>{Array.from({ length: max - min + 1 }, (_, at) => <i key={at} />)}</div>
      <div className="rail-knob" aria-hidden>{knob}</div>
    </div>
  )
}

/** "How simple should cooking be?" The dinner changes at each of the four stops. */
export function SimpleSlider({ stop, onStop, words }: { stop: Stop; onStop: (stop: Stop) => void; words: PlateWords }) {
  const id = useId()
  return (
    <>
      <label htmlFor={id} className="ask">{words.simple}</label>
      <Rail id={id} min={0} max={3} value={stop} says={`${words.stops[stop]}, ${words.than[stop]}`} onValue={(next) => onStop(next as Stop)} />
      <div className="stops">
        {words.stops.map((name, index) => <button key={name} type="button" aria-pressed={index === stop} onClick={() => { if (index !== stop) { navigator.vibrate?.(8); onStop(index as Stop) } }}>{name}</button>)}
      </div>
    </>
  )
}
