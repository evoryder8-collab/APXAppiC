import { useEffect, useRef, useState } from 'react'
import { FLOW_WORDS } from './flowWords'
import type { PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'

/** Logs something and takes it back, and says so. `back` is what else goes back with it. */
export function useLogged({ language, food }: PlanDesk) {
  const words = FLOW_WORDS[language], [mine, setMine] = useState<{ id: string; back?: () => void } | null>(null), [busy, setBusy] = useState(false), [failed, setFailed] = useState(false)
  const isLogged = !!mine && food.meals.some(({ id }) => id === mine.id), button = useRef<HTMLButtonElement>(null), undo = useRef<HTMLButtonElement>(null), isMoving = useRef(false)
  // The button that was pressed makes room for the other one, which takes over the focus. Or the keyboard would start at the top.
  useEffect(() => {
    const next = isLogged ? undo.current : button.current
    if (!isMoving.current || busy || !next) return
    isMoving.current = false
    if (document.activeElement === document.body) next.focus()
  })
  const save = async (action: () => Promise<typeof mine>) => {
    setBusy(true)
    setFailed(false)
    try { setMine(await action()) } catch { setFailed(true) }
    isMoving.current = true // not before: the effect of a drawing from before the press may still be to come
    setBusy(false)
  }
  return {
    isLogged, busy, button, log: (action: () => Promise<string>, back?: () => void) => void save(async () => ({ id: await action(), back })),
    line: (
      <>
        <p className="logged" role="status">{isLogged && <><Tick label="" />{words.saved}<button ref={undo} type="button" className="quiet-link" disabled={busy} onClick={() => void save(async () => { await food.deleteMeal(mine!.id, undefined, mine!.back); return null })}>{words.undo}</button></>}</p>
        {failed && <p className="failed" role="alert">{PLATE_WORDS[language].notSaved}</p>}
      </>
    ),
  }
}

export const Tick = ({ label }: { label: string }) => (
  <svg className="tick" viewBox="0 0 20 20" role="img" aria-label={label || undefined} aria-hidden={!label || undefined}><circle cx="10" cy="10" r="10" fill="#38d39a" /><path d="m5.6 10.3 3 3 5.8-6.2" fill="none" stroke="#06281b" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" /></svg>
)
