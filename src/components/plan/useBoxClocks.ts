import { useEffect, useState } from 'react'
import { hearClocks, readClocks } from './boxClock'

/** The clocks of the boxes, looked at every second while one runs. */
export function useBoxClocks(owner: string | undefined) {
  const [clocks, setClocks] = useState(() => readClocks(owner)), [now, setNow] = useState(() => Date.now())
  useEffect(() => {
    const look = () => { setClocks(readClocks(owner)); setNow(Date.now()) }
    look()
    return owner ? hearClocks(owner, look) : undefined
  }, [owner])
  const ends = Object.values(clocks).map((clock) => clock.ends), isOn = ends.length > 0, next = Math.min(...ends.filter((at) => at > now))
  useEffect(() => {
    if (!isOn) return
    const look = () => setNow(Date.now()), every = window.setInterval(look, 1000)
    // A tab behind another one looks at the time once a minute at most. A timer for one moment still comes in time.
    const once = Number.isFinite(next) ? window.setTimeout(look, next - Date.now()) : 0
    document.addEventListener('visibilitychange', look)
    return () => { window.clearInterval(every); window.clearTimeout(once); document.removeEventListener('visibilitychange', look) }
  }, [isOn, next])
  return { clocks, now }
}
