import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { draftPlan } from '../../lib/cookbook/facts'
import { daysAhead, nextMain, placed, remembered } from '../../lib/cookbook/flow'
import { eatAlong } from '../../lib/cookbook/guest'
import { mergePlan } from '../../lib/cookbook/mergePlan'
import { lastTools } from '../../lib/cookbook/planStore'
import { ALLERGENS, type Allergen, type Diet, type Guest, type MealPlan, type PlanAnswers, type Stop } from '../../lib/cookbook/types'
import { supabase } from '../../lib/supabase'
import { ChevronLeftIcon } from '../Icons'
import { GuestForm } from './EaterSheet'
import { FLOW_WORDS, SAFETY, type FlowWords } from './flowWords'
import { Plate, SOMEONE } from './Plate'
import { Room } from './Room'
import { ToolTiles } from './Tools'
import type { PlanDesk } from './usePlan'
import { WhatToCook, type Wish } from './WhatToCook'
import { PLATE_WORDS, type PlateWords } from './words'

type Step = 'what' | 'tools' | 'eat' | 'safety' | 'who' | 'plate'
/** Who else eats is asked for dinner only, and the plate only before a whole week: one meal and one pot have their own page. */
const stepsTo = (wish: Wish | null): Step[] => [
  'what', 'tools', 'eat', 'safety', ...(!wish || wish.what === 'week' || wish.meal === 'dinner' ? ['who' as const] : []), ...(!wish || wish.what === 'week' ? ['plate' as const] : []),
]

/** What to cook, and the few questions before the first dish. Whoever eats everything and eats alone answers each with one tap.
 * Nothing is saved before the last one, and the browser's own way back works between them. A plan that runs without a week is
 * asked for the plate only. */
export function PlanSetup({ desk, running, onMake }: { desk: PlanDesk; running?: MealPlan; onMake: (plan: MealPlan, wish: Wish, stepOf: (key: string) => number) => void }) {
  const { language, kit, known } = desk, words = FLOW_WORDS[language]
  const [mine, setMine] = useState<MealPlan>(() => running ?? draftPlan(known!.facts.goal, language, Math.floor(Math.random() * 2 ** 30))), [before] = useState(mine)
  // Another device may change the plan while this page is open. What is chosen here goes on top of that, and takes nothing of it back.
  const draft = useMemo(() => running ? mergePlan(before, mine, running, kit!.book) : mine, [before, mine, running, kit])
  const [wish, setWish] = useState<Wish | null>(running ? { what: 'week' } : null), all: Step[] = running ? ['plate'] : stepsTo(wish)
  const change = (answers: Partial<PlanAnswers>) => setMine((now) => ({ ...now, answers: { ...now.answers, ...answers } }))
  const [meal] = useState(() => nextMain(known!.today, known!.facts))
  // Whoever had a plan before finds their old tools ticked, unless they were quicker.
  const [knew, setKnew] = useState(false), touched = useRef(false)
  useEffect(() => {
    let active = true
    if (supabase && !running) void lastTools(supabase).then((appliances) => { if (active && appliances && !touched.current) { change({ appliances }); setKnew(true) } }, () => {})
    return () => { active = false }
  }, []) // eslint-disable-line react-hooks/exhaustive-deps

  // Which question belongs to which entry of the browser's history. Only here, so no answer ever leaves this page.
  const { key, pathname } = useLocation(), navigate = useNavigate(), steps = useRef(new Map([[key, 0]])), wanted = useRef(0)
  if (!steps.current.has(key)) steps.current.set(key, wanted.current)
  // The browser's way forward can lead to a question that another first answer no longer asks.
  const at = Math.min(steps.current.get(key)!, all.length - 1), step = all[at]
  // The button stays where it was, so the second half of a double tap would answer a question nobody has read.
  const since = useRef(0), once = (answer: () => void) => { if (performance.now() - since.current >= 500) answer() }
  const make = (stop = draft.answers.stop, days = draft.days) => onMake({ ...draft, answers: { ...draft.answers, stop }, days }, wish!, (each) => steps.current.get(each) ?? 0)
  const isLast = at === all.length - 1, next = () => once(() => { if (isLast) return make(); wanted.current = at + 1; void navigate(pathname) })
  const page = useRef<HTMLDivElement>(null), first = useRef(true)
  useLayoutEffect(() => {
    since.current = performance.now()
    if (first.current) { first.current = false; if (!running) return }
    window.scrollTo(0, 0)
    page.current?.querySelector<HTMLElement>('h1')?.focus()
  }, [at]) // eslint-disable-line react-hooks/exhaustive-deps

  return (
    <div ref={page} data-no-translate lang={language}>
      <div className="flow-top">
        <button type="button" className="round" aria-label={words.back} onClick={() => void navigate(-1)}><ChevronLeftIcon className="sheet-arrow" /></button>
        {all.length > 1 && <div className="flow-steps" role="img" aria-label={words.step(at + 1, all.length)}>{all.map((each, index) => <i key={each} data-done={index <= at || undefined} />)}</div>}
      </div>
      {step === 'what' && (
        <Room desk={desk} kitchen={draft.answers.kitchens[0]} footer={<button type="button" className="main-button" disabled={!wish} onClick={next}>{words.next}</button>}>
          <WhatToCook desk={desk} wish={wish} onWish={setWish} heading="h1" />
        </Room>
      )}
      {step === 'tools' && (
        <Room desk={desk} kitchen={draft.answers.kitchens[0]} footer={<><button type="button" className="main-button" onClick={next}>{words.myKitchen}</button>{!knew && <p className="small">{words.askedOnce}</p>}</>}>
          <h1 tabIndex={-1}>{PLATE_WORDS[language].equipmentTitle}</h1>
          <p className="lead">{knew ? words.toolsBefore : words.usualTools}</p>
          <ToolTiles words={PLATE_WORDS[language]} has={draft.answers.appliances} onChange={(appliances) => { touched.current = true; change({ appliances }) }} />
        </Room>
      )}
      {step === 'eat' && (
        <Room desk={desk} kitchen={draft.answers.kitchens[0]} footer={<button type="button" className="main-button" onClick={next}>{draft.answers.diet === 'everything' && !draft.answers.leaveOut.length ? words.everything : words.next}</button>}>
          <h1 tabIndex={-1}>{words.eat}</h1>
          <DietQuestion words={words} answers={draft.answers} onChange={change} />
        </Room>
      )}
      {step === 'safety' && <SafetyQuestion desk={desk} kitchen={draft.answers.kitchens[0]} words={words} onNone={next} onLeave={() => void navigate('/')} />}
      {step === 'who' && (
        <Room desk={desk} kitchen={draft.answers.kitchens[0]} footer={<button type="button" className="main-button" onClick={next}>{isLast ? words.ask.show : words.next}</button>}>
          <h1 tabIndex={-1}>{words.who}</h1>
          <GuestQuestion words={words} plate={PLATE_WORDS[language]} guests={draft.answers.guests} onChange={(guests) => change({ guests })} />
        </Room>
      )}
      {step === 'plate' && (
        <Plate kit={kit!} plan={draft} facts={known!.facts} wants={known!.wants} today={known!.today} day={known!.today} meal={meal} onAnswers={change}
          onTake={(dish, spot) => setMine((now) => placed(remembered(now, spot, dish, known!.facts, kit!.book), spot, dish))}
          footer={(stop: Stop, tapped) => {
            const days = tapped ? placed(draft, tapped.spot, tapped.dish).days : draft.days
            return (
              <div className="flow-ends">
                <p className="small" role="status">{daysAhead({ ...draft, days }, known!.today).length > 0 && PLATE_WORDS[language].built}</p>
                <button type="button" className="main-button" onClick={() => once(() => make(stop, days))}>{words.make}</button>
              </div>
            )
          }} />
      )}
    </div>
  )
}

/** What the person eats, and what stays off the plate. */
export function DietQuestion({ words, answers: { diet, leaveOut }, onChange }: { words: FlowWords; answers: PlanAnswers; onChange: (change: Partial<PlanAnswers>) => void }) {
  const [choosing, setChoosing] = useState(leaveOut.length > 0)
  return (
    <>
      <div className="picks" role="group" aria-label={words.eat}>
        {(Object.entries(words.diets) as [Diet, string][]).map(([each, name]) => <button key={each} type="button" aria-pressed={each === diet} onClick={() => onChange({ diet: each })}>{name}</button>)}
      </div>
      <h2>{words.leave}</h2>
      <div className="picks" role="group" aria-label={words.leave}>
        <button type="button" aria-pressed={!choosing} onClick={() => { setChoosing(false); onChange({ leaveOut: [] }) }}>{words.nothing}</button>
        <button type="button" aria-pressed={choosing} aria-expanded={choosing} onClick={() => setChoosing(true)}>{words.choose}</button>
      </div>
      {choosing && (
        <ul className="ticks">
          {(Object.entries(words.hides) as [Allergen, [string, string]][]).map(([each, [name, where]]) => (
            <li key={each}><label><input type="checkbox" checked={leaveOut.includes(each)} onChange={({ target }) => onChange({ leaveOut: ALLERGENS.filter((one) => one === each ? target.checked : leaveOut.includes(one)) })} /><span><b>{name}</b> <span>{where}</span></span></label></li>
          ))}
        </ul>
      )}
      <p className="small">{words.label}</p>
    </>
  )
}

/** Asked once. The answer lives in this component only: it is never saved, sent or logged, and gone when the page is left. */
function SafetyQuestion({ desk, kitchen, words, onNone, onLeave }: { desk: PlanDesk; kitchen: string; words: FlowWords; onNone: () => void; onLeave: () => void }) {
  const [answer, setAnswer] = useState<typeof SAFETY[number] | null>(null), title = useRef<HTMLHeadingElement>(null), asked = useRef(false)
  useEffect(() => { if (asked.current) title.current?.focus(); asked.current = true }, [answer])
  return answer ? (
    <Room key="stop" desk={desk} kitchen={kitchen} footer={(
      <>
        <button type="button" className="main-button" onClick={onLeave}>{words.toMyDay}</button>
        <button type="button" className="quiet-link" onClick={() => setAnswer(null)}>{words.notMe}</button>
      </>
    )}>
      <h1 ref={title} tabIndex={-1}>{words.notHere}</h1>
      <p className="lead">{words.groups[answer][1]}</p>
    </Room>
  ) : (
    <Room key="ask" desk={desk} kitchen={kitchen} footer={<button type="button" className="main-button" onClick={onNone}>{words.none}</button>}>
      <h1 ref={title} tabIndex={-1}>{words.safety}</h1>
      <p className="lead">{words.notSaved}</p>
      <ul className="rows answers">{SAFETY.map((each) => <li key={each}><button type="button" onClick={() => setAnswer(each)}><b>{words.groups[each][0]}</b></button></li>)}</ul>
    </Room>
  )
}

/** Who else sits at dinner. The app asks for nothing about the person themselves. Whoever was only picked on a plate counts from here on. */
export function GuestQuestion({ words, plate, guests, onChange }: { words: FlowWords; plate: PlateWords; guests: Guest[]; onChange: (guests: Guest[]) => void }) {
  const [guest] = eatAlong(guests)
  const invite = () => onChange(guests.length ? guests.map(({ onPlate: _, ...known }) => known) : [{ id: crypto.randomUUID(), ...SOMEONE }])
  return (
    <>
      <div className="picks tall" role="group" aria-label={words.who}>
        <button type="button" aria-pressed={!guest} onClick={() => guest && onChange(guests.filter(({ onPlate }) => onPlate))}><b>{words.justMe}</b></button>
        <button type="button" aria-pressed={!!guest} onClick={() => guest || invite()}><b>{words.someone}</b><span>{words.someoneHint}</span></button>
      </div>
      {guest && (
        <>
          <GuestForm words={plate} guest={guest} onGuest={(next) => onChange(guests.map((each) => each.id === next.id ? next : each))} />
          <p className="small">{words.adults}</p>
        </>
      )}
    </>
  )
}
