import { useCallback, useEffect, useLayoutEffect, useMemo, useState, type CSSProperties, type ReactNode } from 'react'
import { AnimatePresence, motion } from 'framer-motion'
import { Link } from 'react-router-dom'
import { goalOf, type PlanFacts } from '../../lib/cookbook/goal'
import { recommend, tonight } from '../../lib/cookbook/day'
import { changedDish } from '../../lib/cookbook/plate'
import { midSentence } from '../../lib/cookbook/reasons'
import { displayFoodName } from '../../lib/food'
import { dishAt, forTonight, guestFacts, moreAt, serve, servePlanned, type Serving, type Shown } from '../../lib/cookbook/serving'
import { setTable } from '../../lib/cookbook/table'
import type { CookbookDish, Goal, Guest, MealPlan, Mood, PlanAnswers, PlanMeal, PlannedDish, PlanReason, Stop } from '../../lib/cookbook/types'
import { ChevronRightIcon } from '../Icons'
import { DishesSheet, type ListedDish } from './DishesSheet'
import { EaterSheet } from './EaterSheet'
import { GuideSheet } from './GuideSheet'
import { IngredientsSheet, type LoggedDish, type OpenedServing } from './IngredientsSheet'
import { Kitchens } from './Kitchens'
import type { PlateKit } from './kit'
import type { Finder } from './MissingFood'
import { PlatePhoto } from './PlatePhoto'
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
  day: string
  meal: PlanMeal
  /** `isClosing`: the page is going away, so it is saved now or never. */
  onAnswers: (change: Partial<PlanAnswers>, isClosing?: boolean) => void
  /** The way into the day. Without it this is the last question before the first plan: only how simple, and which kitchens. */
  diary?: { find: Finder; onAdd: (dish: LoggedDish, serving: OpenedServing) => Promise<string>; onTakeOut: (id: string) => Promise<void>; isLogged: (id: string) => boolean }
  /** The dish of the plan this plate was opened on, and the way to put another one there for this one meal. */
  planned?: { dish: PlannedDish; isTonight: boolean; onChange: (dish: PlannedDish) => void }
  /** The way to a big pot of the dish on the plate, for days. */
  prep?: boolean
  /** The way on from here. It gets the stop, which the plan only hears of once the slider has rested. */
  footer?: (stop: Stop) => ReactNode
}

type Sheet = 'dishes' | 'simple' | 'eater' | 'moods' | 'equipment' | 'advantage' | null
type Picked = { dish: CookbookDish; because: PlanReason[]; mood?: Mood; seen: string[] }

export function Plate({ kit, plan, facts, wants, day, meal, onAnswers, diary, planned, prep, footer }: PlateProps) {
  const { book, names, language } = kit, words = PLATE_WORDS[language], simpleWords = SIMPLE_WORDS[language], { answers } = plan
  const [stop, setStop] = useState<Stop>(answers.stop)
  const [eats, setEats] = useState<Eats>('self'), [sheet, setSheet] = useState<Sheet>(null)
  /** `at` tells one opening from the next, so a tap while the last sheet still goes away opens a new one. */
  const [open, setOpen] = useState<{ at: number; start: OpenedServing; meal: PlanMeal; back?: string } | null>(null)
  const [topic, onReason] = useState<string | null>(null)
  const [picked, setPicked] = useState<Picked | null>(null), [noneLeft, setNoneLeft] = useState(false)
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

  // Opened on one dinner of the plan: that dinner first, then the nearest one at each stop.
  const [plannedKitchens] = useState(answers.kitchens), stays = planned && answers.kitchens.join() === plannedKitchens.join()
  const nearest = useMemo(() => new Map<Stop, Shown | null>(), [plan, facts, day, meal]) // eslint-disable-line react-hooks/exhaustive-deps
  const shownAt = useCallback((at: Stop): Shown | null => {
    if (!planned || !stays) return dishAt(table, day, meal, at)
    const now = table.dish(planned.dish.dish)
    if (now?.stop === at) return { dish: now }
    if (!nearest.has(at)) {
      const offer = tonight(plan, day, meal, at, facts, book), dish = offer && table.dish(offer.planned.dish)
      nearest.set(at, dish ? { dish } : dishAt(table, day, meal, at)) // nothing the plan would choose, so what the list has first
    }
    return nearest.get(at) ?? null
  }, [planned, stays, table, day, meal, plan, facts, book, nearest])
  const planNow = useMemo(() => ({ ...plan, answers: { ...plan.answers, stop } }), [plan, stop])
  const simple = useSimplePlate({ plan: planNow, facts, book, day, meal, planned: planned?.dish, stays }), isSimple = !!diary && simple.isOn
  const usual = useMemo(() => isSimple ? null : shownAt(stop), [isSimple, shownAt, stop])
  const dish = isSimple ? simple.offer ? table.dish(simple.offer.planned.dish) : undefined : picked ? table.dish(picked.dish.id) ?? picked.dish : usual?.dish
  const weighed = useCallback((each: CookbookDish, at: PlanMeal): Serving => {
    const mine = planned?.dish.dish === each.id ? planned.dish : undefined
    return mine && eats === 'self' ? servePlanned(table, each, mine, day, at)
      : serve(table, mine ? changedDish(each, mine, book) : each, day, at, eats === 'both' ? theirs : undefined)
  }, [table, day, eats, theirs, planned?.dish]) // eslint-disable-line react-hooks/exhaustive-deps
  const fresh = useMemo(() => dish && weighed(dish, meal), [weighed, dish, meal])
  // What was logged is shown as it was logged.
  const logged = (id: string) => { const now = inDay(id); return now?.eats === eats ? now.serving : undefined }
  const serving: OpenedServing | undefined = dish && (logged(dish.id) ?? fresh)
  const more = useMemo(() => dish && !isSimple ? moreAt(table, stop, dish.id) : [], [table, stop, dish, isSimple])
  const near = useMemo(() => isSimple ? [] : ([stop - 1, stop + 1].filter((at) => at >= 0 && at <= 3) as Stop[]).flatMap((at) => shownAt(at)?.dish.photo ?? []), [isSimple, shownAt, stop])

  const mealOf = (each: ListedDish): PlanMeal => each.meal === 'main' ? meal : each.meal
  const weigh = useCallback((each: ListedDish): Goal =>
    (logged(each.dish.id) ?? weighed(each.dish, each.meal === 'main' ? meal : each.meal)).totals, [weighed, meal, added, diary]) // eslint-disable-line react-hooks/exhaustive-deps

  const moveTo = (to: Stop) => { setStop(to); setPicked(null); setNoneLeft(false); setTipAt((at) => at + 1) }
  const chooseKitchens = (kitchens: string[]) => { onAnswers({ kitchens, stop }); setPicked(null); setNoneLeft(false); setTipAt(0) }
  const eaterFacts = eats === 'guest' ? theirs : facts
  const pick = (mood: Mood | undefined, seen: string[]) => {
    const { pick: found } = recommend(planNow, day, meal, mood, seen, eaterFacts, book), next = found && table.dish(found.planned.dish)
    if (!found || !next) { setNoneLeft(true); return }
    setNoneLeft(false)
    setPicked({ dish: next, because: found.planned.why?.filter(({ kind }) => kind === 'leftover') ?? [], mood, seen: [...seen, next.id] })
  }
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
    ...(planned && dish?.id === planned.dish.dish ? planned.dish.why ?? [] : serving?.planned.why?.filter(({ kind }) => kind === 'plain_chicken') ?? []),
  ].flatMap((reason) => kit.reason(reason) ?? [])
  if (picked && picked.dish.stop !== stop) reasons.push({ topic: 'recommend_me', text: words.otherStop(words.stops[stop], words.stops[picked.dish.stop]) })

  // The plan holds foods of the cookbook only, so a dish with a scanned one stays out of it.
  const isOther = planned && eats === 'self' && dish?.id !== planned.dish.dish && !Object.keys(serving?.others ?? {}).length
  const recommendMe = (
    <button type="button" className={planned ? 'quiet-link' : 'main-button quiet'} aria-haspopup={hasMoods && !picked ? 'dialog' : undefined}
      onClick={() => picked && !noneLeft ? pick(picked.mood, picked.seen) : askMood()}>{picked && !noneLeft ? words.another : words.recommend}</button>
  )
  const takeTonight = (next: PlannedDish) => {
    navigator.vibrate?.([10, 40, 14])
    planned?.onChange(next)
    setPicked(null)
    setOpen(null)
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
        {diary && book.simple && (
          <div className="two-ways" role="group" aria-label={words.kitchens}>
            <button type="button" aria-pressed={!isSimple} onClick={() => turn(false)}>{simpleWords.dishes(names.kitchens[kitchen] ?? kitchen)}</button>
            <button type="button" aria-pressed={isSimple} onClick={() => turn(true)}>{simpleWords.plate}</button>
          </div>
        )}
        {(dish || !isSimple) && <PlatePhoto dish={dish?.id ?? ''} photo={dish?.photo} title={title} lacks={dish?.missing && toolText(dish, words)} small={dish && serving && { facts: factsLine(dish, serving.totals, words), back: words.toPlate }} lines={lines} near={near} stop={stop} />}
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
          {isOther && serving && <button type="button" className="main-button" onClick={() => takeTonight(forTonight(serving, planned.isTonight))}>{!planned.isTonight ? words.takeIt : isSimple ? simpleWords.tonight : words.tonight}</button>}
          {(dish || !isSimple) && <button type="button" className={isOther ? 'main-button quiet' : 'main-button'} aria-haspopup="dialog" disabled={!dish} onClick={() => serving && setOpen({ at: Date.now(), start: serving, meal })}>{words.ingredients}</button>}
          {!planned && !isSimple && recommendMe}
        </div>
        <div className="dish-links">
          {planned && !isSimple && recommendMe}
          {isSimple && simple.parts && <button type="button" className="quiet-link" aria-haspopup="dialog" onClick={() => setSheet('simple')}>
            {simpleWords.change(...(['protein', 'side', 'green'] as const).map((part) => midSentence(partName(simple.parts![part], stop, names))) as [string, string, string])}
          </button>}
          {more.length > 0 && <button type="button" className="quiet-link" aria-haspopup="dialog" onClick={() => setSheet('dishes')}>{words.more(more.length, stop)}<ChevronRightIcon className="link-arrow" /></button>}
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

      {sheet === 'dishes' && <DishesSheet kit={kit} words={words} dishes={more} title={answers.kitchens.map((id) => names.kitchens[id] ?? id).join(', ')} kicker={words.stops[stop]}
        weigh={weigh} onOpen={(each) => setOpen({ at: Date.now(), start: logged(each.dish.id) ?? weighed(each.dish, mealOf(each)), meal: mealOf(each), back: words.allDishes })} onClose={() => setSheet(null)} />}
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
      {open && diary && <IngredientsSheet key={open.at} kit={kit} words={words} table={table} start={open.start} day={day} meal={open.meal} eats={eats} guest={theirs}
        back={open.back} find={diary.find} isAdded={!!inDay(open.start.dish.id)}
        onAdd={async (each, serving) => { const id = await diary.onAdd(each, serving); setAdded((now) => ({ ...now, [open.start.dish.id]: { id, eats, serving } })) }}
        onTakeOut={() => diary.onTakeOut(added[open.start.dish.id].id)} onWay={(way) => onAnswers({ way, stop })}
        onTools={open.start.dish.id === planned?.dish.dish ? undefined : (appliances) => onAnswers({ appliances, stop })}
        isTonight={planned?.isTonight} onTake={planned && open.meal === meal && eats === 'self' ? takeTonight : undefined}
        onReason={onReason} onClose={() => setOpen((now) => now === open ? null : now)} />}
      {topic && <GuideSheet topic={topic} onClose={() => onReason(null)} />}
      {footer?.(stop)}
    </div>
  )
}
