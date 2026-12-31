import { useEffect, useMemo, useState, type CSSProperties } from 'react'
import { useNavigate } from 'react-router-dom'
import { sayCall } from '../../lib/cookbook/cookSay'
import { loadCooking } from '../../lib/cookbook/load'
import { useLanguage } from '../../lib/i18n'
import { CookBar, land } from './CookBar'
import { COOK_PAGE } from './cookStove'
import { cookView, timeLeft } from './cookView'
import { COOK_WORDS } from './cookWords'
import { loadKit, type PlateKit } from './kit'
import { useBell, useCalls, useStove } from './useStove'
import { PLATE_WORDS } from './words'
import './plate.css'
import './cook.css'

type Tables = [PlateKit, Awaited<ReturnType<typeof loadCooking>>]

/** The stove as every other page sees it. */
function useAway(owner: string) {
  const { language } = useLanguage(), stove = useStove(owner), { cooking } = stove, [tables, setTables] = useState<Tables | null>(null)
  useEffect(() => {
    let active = true, timer = 0
    // A kitchen can be far from the router, and the pan does not wait.
    const load = () => { Promise.all([loadKit(language), loadCooking()]).then((read) => { if (active) setTables(read) }, () => { if (active) timer = window.setTimeout(load, 5000) }) }
    load()
    return () => { active = false; window.clearTimeout(timer) }
  }, [language])
  const { pot, appliances, others, learned } = cooking ?? {}
  const view = useMemo(() => pot && tables ? cookView({ pot, appliances: appliances!, others: others!, learned: learned! }, ...tables) : null, [pot, appliances, others, learned, tables])
  return { language, stove, view, ...useCalls(stove, view) }
}

/** The call with its two answers, over whatever page is open. */
export function StoveAway({ owner }: { owner: string }) {
  const { language, stove: { cooking, now, answer }, view, call } = useAway(owner), navigate = useNavigate()
  useBell()
  if (!cooking || !view || !call) return null
  const [warm, deep] = view.book.kitchens.find(({ id }) => id === view.dish.kitchen)!.light
  return (
    <aside className="stove-away" data-no-translate lang={language} style={{ '--a': warm, '--b': deep } as CSSProperties}>
      <CookBar screen={{ ...view, run: cooking.run, pot: cooking.pot, now, language, words: COOK_WORDS[language], plate: PLATE_WORDS[language] }}
        calls={[call]} call={call} dish={cooking.name} onDish={() => navigate(COOK_PAGE)} onAnswer={(due, isDone) => { answer(view.page, due, isDone); land() }} />
    </aside>
  )
}

/** On the way back to the stove: how long until it calls, or what it calls for. */
export function StoveTime({ owner }: { owner: string }) {
  const { language, stove: { cooking, now }, view, calls, call } = useAway(owner)
  if (!cooking || !view || !calls.length) return null
  return <span className="plan-row-time">{call ? sayCall(call, view.page, view.photos, cooking.pot, view.book, view.names).title : timeLeft(calls[0].at - now, PLATE_WORDS[language])}</span>
}
