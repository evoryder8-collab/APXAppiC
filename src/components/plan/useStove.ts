import { useCallback, useEffect, useState } from 'react'
import { learnMore } from '../../lib/cookbook/cook'
import { answer, callNow, LATE, openCalls, startClock, type CookRun, type OpenCall } from '../../lib/cookbook/cookRun'
import { openBell } from './cookBell'
import { isForgotten, readStove, saveStove, takeBack, type CookingMeal, type Stove } from './cookStove'
import type { CookView } from './cookView'

const KEYS = 'fitrmax.cook-along.'

/** What is on at this person's stove, looked at every second. Every place that shows it hears of every tap, in another tab too. */
export function useStove(owner: string) {
  const [stove, setStove] = useState(() => readStove(owner)), [now, setNow] = useState(() => Date.now()), [isKept, setIsKept] = useState(true)
  const { learned } = stove, cooking = stove.cooking && !isForgotten(stove.cooking, now) ? stove.cooking : null, isOn = !!cooking
  const look = useCallback(() => setNow(Date.now()), [])
  useEffect(() => {
    const hear = ({ key }: StorageEvent) => { if (!key || key.startsWith(KEYS)) setStove(readStove(owner)) }
    window.addEventListener('storage', hear)
    return () => window.removeEventListener('storage', hear)
  }, [owner])
  useEffect(() => {
    if (!isOn) return
    const timer = window.setInterval(look, 1000)
    look()
    document.addEventListener('visibilitychange', look)
    return () => { window.clearInterval(timer); document.removeEventListener('visibilitychange', look) }
  }, [isOn, look])
  const keep = (next: Stove) => {
    const isSaved = saveStove(owner, next)
    setStove(next)
    setIsKept(isSaved)
    // The browser tells only the other tabs.
    if (isSaved) window.dispatchEvent(new StorageEvent('storage', { key: KEYS }))
  }
  return {
    cooking, learned, look,
    /** The tap may be newer than the last look at the clock. */
    now: Math.max(now, cooking?.touched ?? 0),
    /** False when this browser could not save the last tap. */
    isKept,
    /** "It's in the pan". The first tap of a dish takes the stove. */
    start(meal: CookingMeal, card: number): CookRun {
      const now = Date.now(), run = startClock(meal.run, card, now)
      if (run !== meal.run) keep({ learned, cooking: { ...meal, run, touched: now, before: { run: meal.run, learned } } })
      return run
    },
    answer(page: CookView['page'], { card, call }: OpenCall, isDone: boolean): CookRun {
      const now = Date.now(), run = answer(page, cooking!.run, { card, call }, isDone, now)
      if (run !== cooking!.run) keep({ cooking: { ...cooking!, run, touched: now, before: { run: cooking!.run, learned } }, learned: isDone ? learned : learnMore(learned, page.cards[card].start!) })
      return run
    },
    undo: () => keep(takeBack({ cooking, learned }, Date.now())),
    finish: () => keep({ learned, cooking: null }),
  }
}

/** The clocks that run and the call that needs somebody now. As long as one is there the screen stays on. */
export function useCalls({ cooking, now, look }: ReturnType<typeof useStove>, view: CookView | null): { calls: OpenCall[]; call?: OpenCall } {
  const calls = cooking && view ? openCalls(view.page, cooking.run) : [], call = cooking && view ? callNow(view.page, cooking.run, now) : undefined
  // A tab behind another one looks at the time once a minute at most. A timer for one moment still comes in time.
  const next = call ? call.at + (Math.floor((now - call.at) / LATE) + 1) * LATE : calls[0]?.at
  useEffect(() => {
    if (next === undefined) return
    const timer = window.setTimeout(look, next - Date.now())
    return () => window.clearTimeout(timer)
  }, [next, look])
  useAwake(calls.length > 0)
  return { calls, call }
}

/** Every tap may be the one that allows this browser a sound. True once it is clear that it makes none. */
export function useBell(): boolean {
  const [isSilent, setIsSilent] = useState(false)
  useEffect(() => {
    const open = () => { void openBell().then((isOpen) => setIsSilent(!isOpen)) }
    document.addEventListener('click', open, true)
    return () => document.removeEventListener('click', open, true)
  }, [])
  return isSilent
}

/** The browser lets go of the screen whenever the tab goes away. */
function useAwake(isOn: boolean) {
  useEffect(() => {
    if (!isOn) return
    let lock: WakeLockSentinel | undefined, active = true
    const hold = async () => {
      if (document.hidden) return
      try {
        const next = await navigator.wakeLock?.request('screen')
        if (active) lock = next
        else await next?.release()
      } catch { /* An older browser, or a phone that saves its battery. The page still calls while its screen is on. */ }
    }
    void hold()
    document.addEventListener('visibilitychange', hold)
    return () => { active = false; document.removeEventListener('visibilitychange', hold); void lock?.release().catch(() => {}) }
  }, [isOn])
}
