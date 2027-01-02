import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type CSSProperties, type ReactNode } from 'react'
import { AnimatePresence, motion } from 'framer-motion'
import { Link } from 'react-router-dom'
import { inBreak, nextTime, type Spot } from '../../lib/cookbook/flow'
import { goalOf, type PlanFacts } from '../../lib/cookbook/goal'
import { recommend, tonight } from '../../lib/cookbook/day'
import { changedDish } from '../../lib/cookbook/plate'
import { addDays } from '../../lib/cookbook/numbers'
import { midSentence } from '../../lib/cookbook/reasons'
import { displayFoodName } from '../../lib/food'
import { allFor, dishAt, forTonight, guestFacts, serve, servePlanned, type Serving, type Shown } from '../../lib/cookbook/serving'
import { setTable } from '../../lib/cookbook/table'
import type { CookbookDish, Guest, MealPlan, Mood, PlanAnswers, PlanMeal, PlannedDish, PlanReason, Stop } from '../../lib/cookbook/types'
import { ChevronRightIcon } from '../Icons'
import { useStore } from '../../store/AppStore'
import { dayName } from './dayWords'
import { EaterSheet } from './EaterSheet'
import { FLOW_WORDS } from './flowWords'
import { GuideSheet } from './GuideSheet'
import { IngredientsSheet, type OpenedServing } from './IngredientsSheet'
import { Kitchens } from './Kitchens'
import type { PlateKit } from './kit'
import { Library, type Diary } from './Library'
import { planMark, savePlanMark } from './planMarks'
import { whyOf } from './plannedMeal'
import { PlatePhoto } from './PlatePhoto'
import { PlateRow } from './PlateRow'
import { prepPage } from './prepView'
import { isPrepMeal, PREP_WORDS } from './prepWords'
import { Cautions, ReasonLine } from './ReasonLine'
import { amount, dishTitle, facts as factsLine, partName, simpleLines } from './say'
import { SimpleSheet } from './SimpleSheet'
import { Rolling, SimpleSlider } from './SimpleSlider'
import { SIMPLE_WORDS } from './simpleWords'
import { AdvantageSheet, EquipmentSheet, MoodSheet } from './SmallSheets'
import { ToolLine, toolText } from './Tools'
import { useLeaving } from './useLeaving'
import { useSimplePlate } from './useSimplePlate'
import { PLATE_WORDS, type Eats } from './words'
import './plate.css'

/** What cooking like this comes to on an ordinary day: the dinner, and the small meals of the plan. */
const MINUTES = [20, 25, 40, 60] as const
const NO_BREAK = '\u00a0'
/** Whom the app starts from when it asks about someone else for the first time. */
export const SOMEONE: Omit<Guest, 'id'> = { name: '', sex: 'female', kg: 65, goal: 'maintain', level: 'light' }

export type PlateProps = {
  kit: PlateKit
  plan: MealPlan
  facts: PlanFacts
  /** What the person's target does with energy. */
  wants: Guest['goal']
  today: string
  day: string
  meal: PlanMeal
  /** `isClosing`: the page is going away, so it is saved now or never. */
  onAnswers: (change: Partial<PlanAnswers>, isClosing?: boolean) => void
  /** Without it this is the last question before a whole week: only how simple, which kitchens, and a dish to build the week around. */
  diary?: Diary
  /** Puts a dish into one meal of the plan. `found` are the kitchens and the stop it was found with. */
  onTake?: (dish: PlannedDish, spot: Spot, found: Pick<PlanAnswers, 'kitchens' | 'stop'>) => void
  /** The whole plate is for this one meal: the dish the plan has there, and the kitchens it belongs to. */
  single?: { dish?: PlannedDish; kitchens: string[] }
  /** The way to a big pot of the dish on the plate, for days. */
  prep?: boolean
  /** The way on from here. It gets what the plan has not heard of yet: the stop until the slider has rested, and the dish somebody
   * tapped in the row. */
  footer?: (stop: Stop, tapped?: { dish: PlannedDish; spot: Spot }) => ReactNode
}

type Sheet = 'dishes' | 'simple' | 'eater' | 'moods' | 'equipment' | 'advantage' | null
/** `isOwn`: tapped by the person, and not found by "Recommend me". */
type Picked = { dish: CookbookDish; because: PlanReason[]; mood?: Mood; seen: string[]; isOwn?: boolean }

/** From here on the first day with nothing chosen for this meal, or with this dish. */
const nextFree = (plan: MealPlan, { day, meal }: Spot, dish?: string): Spot =>
  [undefined, dish].includes(plan.days[day]?.[meal]?.dish) ? { day, meal } : nextFree(plan, { day: addDays(day, 1), meal }, dish)

export function Plate({ kit, plan, facts, wants, today, day, meal, onAnswers, diary, onTake, single, prep, footer }: PlateProps) {
  const { book, names, language } = kit, words = PLATE_WORDS[language], flow = FLOW_WORDS[language], simpleWords = SIMPLE_WORDS[language], { answers } = plan
  const [stop, setStop] = useState<Stop>(answers.stop)
  const [eats, setEats] = useState<Eats>('self'), [sheet, setSheet] = useState<Sheet>(null)
  /** `at` tells one opening from the next, so a tap while the last sheet still goes away opens a new one. */
  const [open, setOpen] = useState<{ at: number; start: OpenedServing } | null>(null)
  const [topic, onReason] = useState<string | null>(null)
  const [pickedLast, setPicked] = useState<Picked | null>(null), [noneLeft, setNoneLeft] = useState(false)
  const ingredients = useRef<HTMLButtonElement>(null)
  const [tipAt, setTipAt] = useState(0), [advantageAt, setAdvantageAt] = useState(0)
  const [added, setAdded] = useState<Record<string, { id: string; eats: Eats; serving: OpenedServing }>>({})
  const inDay = (dish: string) => added[dish] && diary?.isLogged(added[dish].id) ? added[dish] : undefined

  // The slider moves at once. The plan hears of it when the hand has rested, because every change of the plan is sent to the server.
  // In the layout, because a plain effect runs after the page can be touched and would undo the first move.
  useLayoutEffect(() => { setStop(answers.stop) }, [answers.stop])
  const rest = useLeaving((isClosing) => { if (stop !== answers.stop) onAnswers({ stop }, isClosing) })
  useEffect(() => {
    const timer = window.setTimeout(() => rest.current(), 1500)
    return () => window.clearTimeout(timer)
  }, [stop, rest])

  const [someone] = useState<Guest>(() => ({ id: crypto.randomUUID(), ...SOMEONE, onPlate: true })), guest = answers.guests[0] ?? someone
  const theirs = useMemo(() => guestFacts(guest, facts), [guest, facts])
  const table = useMemo(() => setTable(plan, eats === 'guest' ? theirs : facts, book), [plan, facts, theirs, eats, book])

  // Another device may leave out something in it meanwhile.
  const picked = pickedLast && table.listed.some(({ id }) => id === pickedLast.dish.id) ? pickedLast : null

  // Opened on one dinner of the plan: that dinner first, then the nearest one at each stop.
  const planned = single?.dish, stays = !!planned && answers.kitchens.join() === single!.kitchens.join()
  const nearest = useMemo(() => new Map<Stop, Shown | null>(), [plan, facts, day, meal]) // eslint-disable-line react-hooks/exhaustive-deps
  const shownAt = useCallback((at: Stop): Shown | null => {
    if (!planned || !stays) return dishAt(table, day, meal, at)
    const now = table.dish(planned.dish)
    if (now?.stop === at) return { dish: now }
    if (!nearest.has(at)) {
      const offer = tonight(plan, day, meal, at, facts, book), dish = offer && table.dish(offer.planned.dish)
      const isOurs = dish && (dish.kitchen === 'own' || answers.kitchens.some((each) => table.isOf(dish, each)))
      nearest.set(at, isOurs ? { dish } : dishAt(table, day, meal, at)) // nothing of these kitchens the plan would choose, so what the list has first
    }
    return nearest.get(at) ?? null
  }, [planned, stays, table, day, meal, plan, facts, book, nearest, answers.kitchens])
  const planNow = useMemo(() => ({ ...plan, answers: { ...plan.answers, stop } }), [plan, stop])
  const simple = useSimplePlate({ plan: planNow, facts, book, day, meal, isSingle: !!single, planned }), isSimple = !!diary && simple.isOn
  const usual = useMemo(() => isSimple ? null : shownAt(stop), [isSimple, shownAt, stop])
  const dish = isSimple ? simple.offer ? table.dish(simple.offer.planned.dish) : undefined : picked ? table.dish(picked.dish.id) ?? picked.dish : usual?.dish
  const weighed = useCallback((each: CookbookDish, at: PlanMeal): Serving => {
    const mine = planned?.dish === each.id ? planned : undefined
    return mine && eats === 'self' ? servePlanned(table, each, mine, day, at)
      : serve(table, mine ? changedDish(each, mine, book) : each, day, at, eats === 'both' ? theirs : undefined)
  }, [table, day, eats, theirs, planned, book])
  const fresh = useMemo(() => dish && weighed(dish, meal), [weighed, dish, meal])
  // What was logged is shown as it was logged.
  const logged = (id: string) => { const now = inDay(id); return now?.eats === eats ? now.serving : undefined }
  const serving: OpenedServing | undefined = dish && (logged(dish.id) ?? fresh)
  // All dishes of these kitchens at this stop, the one the app shows by itself in front. Their order stays while somebody taps through them.
  const all = useMemo(() => isSimple ? [] : allFor(table, meal), [table, meal, isSimple]), here = all.filter((each) => each.stop === (dish?.stop ?? stop))
  const row = [...here.filter(({ id }) => id === usual?.dish.id), ...here.filter(({ id }) => id !== usual?.dish.id)]
  const near = useMemo(() => isSimple ? [] : ([stop - 1, stop + 1].filter((at) => at >= 0 && at <= 3) as Stop[]).flatMap((at) => shownAt(at)?.dish.photo ?? []), [isSimple, shownAt, stop])

  const moveTo = (to: Stop) => { setStop(to); setPicked(null); setNoneLeft(false); setTipAt((at) => at + 1) }
  const chooseKitchens = (kitchens: string[]) => { onAnswers({ kitchens, stop }); setPicked(null); setNoneLeft(false); setTipAt(0) }
  const eaterFacts = eats === 'guest' ? theirs : facts
  const pick = (mood: Mood | undefined, seen: string[]) => {
    const { pick: found } = recommend(planNow, day, meal, mood, seen, eaterFacts, book), next = found && table.dish(found.planned.dish)
    if (!found || !next) { setNoneLeft(true); return }
    setNoneLeft(false)
    setPicked({ dish: next, because: found.planned.why?.filter(({ kind }) => kind === 'leftover') ?? [], mood, seen: [...seen, next.id] })
  }
  const pickOwn = (each: CookbookDish) => { setNoneLeft(false); setPicked({ dish: each, because: [], seen: [], isOwn: true }) }
  // A question with one answer is none.
  const hasMoods = book.dishes.some((each) => each.mood)
  const askMood = () => hasMoods ? setSheet('moods') : pick(undefined, dish ? [dish.id] : [])

  const kitchen = answers.kitchens[0], [warm, deep] = book.kitchens.find((each) => each.id === (isSimple ? simple.home : dish?.kitchen ?? kitchen))?.light ?? ['#4fd0ff', '#4f7dff']
  const plain = dish && isSimple ? simpleLines(dish.id, names, language) : null, title = plain?.[0] ?? (dish ? dishTitle(dish, names) : isSimple ? simpleWords.plate : words.plate), native = plain ? undefined : dish?.latin ?? dish?.own
  const tips = names.tips[kitchen] ?? [], advantage = kit.advantage[advantageAt % Math.max(1, kit.advantage.length)]
  const lines = serving ? (serving.pot?.mine ?? serving.planned.foods).filter(([key]) => serving.book.foods[key]?.kind !== 'taste').map(([key, grams]) =>
    ({ key, name: serving.others?.[key] ? displayFoodName(serving.others[key], language) : names.foods[key] ?? key, amount: `${amount(grams, language)} ${words.gram}` })).slice(0, 7) : []
  const [before, who, after] = words.eats[eats]
  const reasons = [
    ...(picked?.because ?? []), ...(!picked && usual?.from ? [{ kind: 'second_kitchen', kitchen: usual.from } as const] : []),
    ...(planned && dish?.id === planned.dish ? whyOf(planned, plan) : serving?.planned.why?.filter(({ kind }) => kind === 'plain_chicken') ?? []),
  ].flatMap((reason) => kit.reason(reason) ?? [])
  if (dish && !isSimple && dish.stop !== stop) reasons.push({ topic: picked && !picked.isOwn ? 'recommend_me' : 'slider', text: words.otherStop(words.stops[stop], words.stops[dish.stop]) })

  // What is taken here is for this meal, or for the next dinner when the plate is about all of them. Before the week is made that is
  // the next one nothing was chosen for.
  const next = nextTime(meal, today, facts)
  const spot: Spot = single ? { day, meal } : diary ? next : nextFree(plan, next, dish?.id), isTonight = spot.day === today && spot.meal === 'dinner'
  const chosen = () => forTonight(single ? serving! : serve(table, dish!, spot.day, spot.meal), isTonight)
  const stands = plan.days[spot.day]?.[spot.meal]?.dish
  // The plan holds foods of the cookbook only, so a dish with a scanned one stays out of it.
  const isOther = !!onTake && !!dish && eats === 'self' && (single || (picked?.isOwn && spot.day === today && !inBreak(plan, today, today, facts))) && dish.id !== stands && !Object.keys(serving?.others ?? {}).length
  const isAnother = picked && !picked.isOwn && !noneLeft
  const recommendMe = (
    <button type="button" className={single || isOther ? 'quiet-link' : 'main-button quiet'} aria-haspopup={hasMoods && !isAnother ? 'dialog' : undefined}
      onClick={() => isAnother ? pick(picked.mood, picked.seen) : askMood()}>{isAnother ? words.another : words.recommend}</button>
  )
  const take = (next: PlannedDish, to: Spot, kitchens = answers.kitchens) => {
    navigator.vibrate?.([10, 40, 14])
    onTake!(next, to, { kitchens, stop })
    // Another dish for the same meal takes its place, and everything else leaves it alone.
    if (next.dish !== picked?.dish.id && to.day === spot.day && to.meal === spot.meal) setPicked(null)
    setOpen(null)
    setSheet(null)
    // The button that took it is gone.
    if (!single) requestAnimationFrame(() => { if (document.activeElement === document.body) ingredients.current?.focus({ preventScroll: true }) })
  }
  const owner = useStore().data.profile?.user_id, [knowsPhoto, setKnowsPhoto] = useState(() => !!planMark('photo', owner))
  const change = simple.parts && simpleWords.change(...(['protein', 'side', 'green'] as const).map((part) => midSentence(partName(simple.parts![part], stop, names))) as [string, string, string])
  const door = isSimple ? change && { name: change, onOpen: () => setSheet('simple') } : dish && {
    name: words.allDishes, says: knowsPhoto ? undefined : words.moreChoices,
    onOpen: () => { if (owner) savePlanMark('photo', owner, '1'); setKnowsPhoto(true); setSheet('dishes') },
  }
  const turn = (on: boolean) => { simple.turn(on); setPicked(null); setNoneLeft(false); setSheet(null) }

  return (
    <div className="plate-room" data-no-translate lang={language} style={{ '--a': warm, '--b': deep, '--warm': .42 + stop * .12 } as CSSProperties}>
      <div className="plate-night" aria-hidden>
        <AnimatePresence initial={false}>
          <motion.div key={warm + deep} className="plate-light" style={{ '--a': warm, '--b': deep } as CSSProperties} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: .8 }} />
        </AnimatePresence>
      </div>
      <section className="plate-side">
        {single && <p className="kicker plate-meal">{dayName(day, today, language, flow)}, {flow.meal[meal]}</p>}
        {diary && book.simple && (
          <div className="two-ways" role="group" aria-label={words.kitchens}>
            <button type="button" aria-pressed={!isSimple} onClick={() => turn(false)}>{simpleWords.dishes(names.kitchens[kitchen] ?? kitchen)}</button>
            <button type="button" aria-pressed={isSimple} onClick={() => turn(true)}>{simpleWords.plate}</button>
          </div>
        )}
        {(dish || !isSimple) && <PlatePhoto dish={dish?.id ?? ''} photo={dish?.photo} title={title} lacks={dish?.missing && toolText(dish, words)} small={dish && serving && { facts: factsLine(dish, serving.totals, words), back: words.toPlate }} lines={lines} near={near} stop={stop} door={door || undefined} />}
        <div className="dish" aria-live="polite">
          <AnimatePresence mode="wait" initial={false}>
            <motion.div key={dish?.id ?? 'none'} initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: 4, transition: { duration: .15 } }} transition={{ duration: .3, ease: [.2, .8, .2, 1] }}>
              <h1 data-size={title.length > 58 ? 'long' : title.length > 30 ? 'middle' : 'short'}>{title}</h1>
              {native && native.toLocaleLowerCase() !== title.toLocaleLowerCase() && <p className="native">{native}</p>}
              {plain && <p className="seasoned">{plain[1]}</p>}
              {dish && serving && <p className="dish-facts">{factsLine(dish, plain ? null : serving.totals, words)}</p>}
              {dish && <ToolLine dish={dish} words={words} sign={!dish.photo} onOpen={onReason} />}
              {serving && <Cautions keys={table.cautions(serving.planned.foods)} names={names} />}
              {reasons.map((reason) => <ReasonLine key={reason.topic} {...reason} onOpen={onReason} />)}
            </motion.div>
          </AnimatePresence>
          {noneLeft && <p className="reason">{words.noneLeft}</p>}
          {!single && diary && picked?.isOwn && stands === picked.dish.id && <p className="reason">{flow.recipe.served(dayName(spot.day, today, language, flow), flow.meal[spot.meal])}</p>}
          {isSimple && simple.offer?.without && <ReasonLine topic="simple_plate" text={simpleWords.without(simple.offer.without.map((food) => midSentence(names.foods[food] ?? food)).join(', '))} onOpen={onReason} />}
          {isSimple && !dish && <p className="reason">{simpleWords.none}</p>}
        </div>
        {plain && serving && (
          <div className="glassy two-numbers">
            <p><b>{amount(serving.totals.protein, language)}{NO_BREAK}{words.gram}</b> <span>{simpleWords.protein}</span></p>
            <p><b>{amount(serving.totals.kcal, language)}</b> <span>{simpleWords.kcal[eats](amount(serving.goal.kcal, language))}</span></p>
          </div>
        )}
        {diary && <><div className="dish-ends">
          {isSimple && !dish && <button type="button" className="main-button" onClick={() => turn(false)}>{simpleWords.dishes(names.kitchens[kitchen] ?? kitchen)}</button>}
          {isOther && <button type="button" className="main-button" onClick={() => take(chosen(), spot)}>{!isTonight ? words.takeIt : isSimple ? simpleWords.tonight : words.tonight}</button>}
          {(dish || !isSimple) && <button ref={ingredients} type="button" className={isOther ? 'main-button quiet' : 'main-button'} aria-haspopup="dialog" disabled={!dish} onClick={() => serving && setOpen({ at: Date.now(), start: serving })}>{words.ingredients}</button>}
          {!single && !isOther && !isSimple && recommendMe}
        </div>
        <div className="dish-links">
          {(single || isOther) && !isSimple && recommendMe}
          {isSimple && change && <button type="button" className="quiet-link" aria-haspopup="dialog" onClick={() => setSheet('simple')}>{change}</button>}
          {prep && isPrepMeal(meal) && <Link className="quiet-link" to={prepPage({ meal, ...(dish && { dish: dish.id }) })}>{PREP_WORDS[language].way}<ChevronRightIcon className="link-arrow" /></Link>}
        </div></>}
      </section>
      <section className="plate-side">
        <div className="glassy">
          <div className="numbers" aria-hidden>
            {(dish || !isSimple) && <div><b>{dish && <Rolling value={dish.score} />}<small>/100</small></b><span>{words.score}</span></div>}
            <div><b><Rolling value={MINUTES[stop]} unit={words.aDay} /></b><span>{words.than[stop]}</span></div>
          </div>
          <SimpleSlider stop={stop} onStop={moveTo} words={words} />
          {diary && <button type="button" className="for-whom" aria-haspopup="dialog" onClick={() => setSheet('eater')}>
            <svg viewBox="0 0 20 20" aria-hidden><circle cx="10" cy="10" r="10" fill="#38d39a" /><path d="m5.6 10.3 3 3 5.8-6.2" fill="none" stroke="#06281b" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" /></svg>
            <span>{before}<u>{who}</u>{after}, {words.ways[answers.way].toLocaleLowerCase(language)}</span>
          </button>}
        </div>
        {all.length > 0 && <PlateRow key={`${stop} ${answers.kitchens}`} kit={kit} words={words} dishes={row} onPlate={dish?.id} stop={dish?.stop ?? stop} onPick={pickOwn} onAll={() => setSheet('dishes')} />}
        <Kitchens kitchens={book.kitchens} chosen={answers.kitchens} onChoose={chooseKitchens} names={names} words={words} />
        {tips.length > 0 && <button type="button" className="tip" onClick={() => setTipAt(tipAt + 1)}>{tips[tipAt % tips.length]}<span className="sr-only">. {words.nextTip}</span></button>}
        {advantage && (
          <button type="button" className="advantage" aria-haspopup="dialog" onClick={() => setSheet('advantage')}>
            <span className="kicker">{words.advantage}</span><strong>{advantage.name}</strong><span>{advantage.hook}</span>
          </button>
        )}
        <button type="button" className="quiet-link equipment" aria-haspopup="dialog" onClick={() => setSheet('equipment')}>
          {answers.appliances.length ? words.equipment(answers.appliances.map((each) => words.appliances[each] ?? each)) : words.equipmentTitle}<ChevronRightIcon className="link-arrow" />
        </button>
      </section>

      {sheet === 'dishes' && <Library kit={kit} plan={plan} facts={facts} today={today} meal={meal} day={single && day} first={stop} diary={diary} onTake={onTake && take}
        onTools={(appliances) => onAnswers({ appliances, stop })} onReason={onReason} onClose={() => setSheet(null)} />}
      {sheet === 'simple' && simple.can && simple.parts && <SimpleSheet kit={kit} words={simpleWords} close={words.close} can={simple.can} now={simple.parts} kitchen={simple.home} stop={stop}
        onUse={(parts) => { simple.pick(parts); setSheet(null) }} onReason={onReason} onClose={() => setSheet(null)} />}
      {sheet === 'moods' && <MoodSheet words={words} plain={simpleWords.plain} onPlain={() => turn(true)} findMoods={() => recommend(planNow, day, meal, undefined, [], eaterFacts, book).moods}
        onPick={(mood) => { setSheet(null); pick(mood, dish ? [dish.id] : []) }} onClose={() => setSheet(null)} />}
      {sheet === 'equipment' && <EquipmentSheet words={words} has={answers.appliances} onChange={(has, isClosing) => onAnswers({ appliances: has, stop }, isClosing)} onClose={() => setSheet(null)} />}
      {sheet === 'advantage' && advantage && <AdvantageSheet words={words} tip={advantage} onNext={kit.advantage.length > 1 ? () => setAdvantageAt(advantageAt + 1) : undefined} onClose={() => setSheet(null)} />}
      {sheet === 'eater' && <EaterSheet words={words} eats={eats} wants={wants} guest={guest} onReason={onReason} onClose={() => setSheet(null)}
        mine={goalOf(day, meal, facts)} theirs={goalOf(day, meal, theirs)}
        onEats={(next) => { setEats(next); if (next !== 'self' && !answers.guests.length) onAnswers({ guests: [guest], stop }) }}
        onGuest={(next) => onAnswers({ guests: [next, ...answers.guests.slice(1)], stop })} />}
      {open && diary && <IngredientsSheet key={open.at} kit={kit} words={words} table={table} start={open.start} day={day} meal={meal} eats={eats} guest={theirs}
        find={diary.find} isAdded={!!inDay(open.start.dish.id)}
        onAdd={async (each, serving) => { const id = await diary.onAdd(each, serving, day); setAdded((now) => ({ ...now, [open.start.dish.id]: { id, eats, serving } })) }}
        onTakeOut={() => { const { id, serving } = added[open.start.dish.id]; return diary.onTakeOut(id, serving) }} onWay={(way) => onAnswers({ way, stop })}
        onTools={open.start.dish.id === planned?.dish ? undefined : (appliances) => onAnswers({ appliances, stop })}
        isTonight={isTonight} onTake={single && onTake && eats === 'self' ? (dish) => take(dish, spot) : undefined}
        onReason={onReason} onClose={() => setOpen((now) => now === open ? null : now)} />}
      {topic && <GuideSheet topic={topic} onClose={() => onReason(null)} />}
      {footer?.(stop, picked?.isOwn && !diary && dish?.id !== stands ? { dish: chosen(), spot } : undefined)}
    </div>
  )
}
