import { useEffect, useId, useLayoutEffect, useRef } from 'react'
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
  useEffect(() => {
    const from = shown.current
    return glide(420, (part) => {
      shown.current = from + (value - from) * part
      place.current!.textContent = Math.round(shown.current) + unit
    })
  }, [value, unit])
  return <span ref={place} />
}

/** "How simple should cooking be?" The knob follows the finger, and the dinner changes at each of the four stops. */
export function SimpleSlider({ stop, onStop, words }: { stop: Stop; onStop: (stop: Stop) => void; words: PlateWords }) {
  const id = useId(), rail = useRef<HTMLDivElement>(null), input = useRef<HTMLInputElement>(null), stopGlide = useRef(() => {})
  const place = (value: number) => rail.current!.style.setProperty('--at', String(value / 3))
  const settle = (to: Stop) => {
    stopGlide.current()
    const from = Number(input.current!.value)
    stopGlide.current = glide(240, (part) => {
      const value = from + (to - from) * part
      input.current!.value = String(value)
      place(value)
    })
  }
  useLayoutEffect(() => { input.current!.value = String(stop); place(stop); return () => stopGlide.current() }, []) // eslint-disable-line react-hooks/exhaustive-deps
  const held = useRef(false)
  useEffect(() => { if (!held.current) settle(stop) }, [stop]) // eslint-disable-line react-hooks/exhaustive-deps
  const go = (to: number) => {
    const next = Math.max(0, Math.min(3, Math.round(to))) as Stop
    if (next !== stop) { navigator.vibrate?.(8); onStop(next) }
    return next
  }
  return (
    <>
      <label htmlFor={id} className="ask">{words.simple}</label>
      <div ref={rail} className="rail">
        <input ref={input} id={id} type="range" min={0} max={3} step={0.01} aria-valuetext={`${words.stops[stop]}, ${words.than[stop]}`}
          onPointerDown={() => { held.current = true }}
          onInput={(event) => {
            const at = Number(event.currentTarget.value)
            // Without a finger it was a screen reader, whose small steps would need many swipes from one stop to the next.
            if (!held.current) { settle(go(at > stop ? stop + 1 : stop - 1)); return }
            stopGlide.current()
            place(at)
            go(at)
          }}
          onPointerUp={() => { held.current = false; settle(go(Number(input.current!.value))) }}
          onPointerCancel={() => { held.current = false; settle(stop) }}
          onKeyDown={(event) => {
            const by = { ArrowRight: 1, ArrowUp: 1, PageUp: 1, ArrowLeft: -1, ArrowDown: -1, PageDown: -1, Home: -3, End: 3 }[event.key]
            if (by) { event.preventDefault(); go(stop + by) }
          }} />
        <div className="rail-fill" />
        <div className="rail-dots" aria-hidden><i /><i /><i /><i /></div>
        <div className="rail-knob" />
      </div>
      <div className="stops">
        {words.stops.map((name, index) => <button key={name} type="button" aria-pressed={index === stop} onClick={() => go(index)}>{name}</button>)}
      </div>
    </>
  )
}
