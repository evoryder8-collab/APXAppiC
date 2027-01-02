import { useRef, useState, type CSSProperties } from 'react'
import { Link } from 'react-router-dom'
import { displayFoodName, type FoodRecord } from '../../lib/food'
import { potOf } from '../../lib/cookbook/flow'
import type { PlanFacts } from '../../lib/cookbook/goal'
import { isOvernight, stepsFor } from '../../lib/cookbook/tools'
import { APPLIANCES, type Appliance, type PlanMeal, type PlannedDish, type Way } from '../../lib/cookbook/types'
import { fitAgain, foodRow, forTonight, leaveOut, leftRaw, mayHold, otherFood, serve, setByHand, standIns, takeInstead, type Serving } from '../../lib/cookbook/serving'
import type { Table } from '../../lib/cookbook/table'
import { ChevronRightIcon } from '../Icons'
import { useStore } from '../../store/AppStore'
import { COOK_PAGE, type CookAsked } from './cookStove'
import type { PlateKit } from './kit'
import { MissingFood, type Finder } from './MissingFood'
import { PlanSheet } from './PlanSheet'
import { PREP_WORDS } from './prepWords'
import { Caution, Cautions, ReasonLine } from './ReasonLine'
import { amount, bringsLine, describe, dishTitle, sourceHost, stepLine, verdictLine } from './say'
import { NoTool, ToolLine } from './Tools'
import type { Eats, PlateWords } from './words'

const GOALS = ['protein', 'carbs', 'fat', 'kcal'] as const
export type LoggedDish = { name: string; meal: PlanMeal; foods: { row: FoodRecord; grams: number }[] }
/** A serving with the foods a search or a scan put into it. */
export type OpenedServing = Serving & { others?: Record<string, FoodRecord> }

/** One dish, gram by gram. Everything in it can be changed, and "Fit the rest" moves what the person did not touch. */
export function IngredientsSheet({ kit, words, table, start, day, meal, eats, guest, back, find, isAdded = false, onAdd, onTakeOut, isTonight, onTake, onTools, onWay, onReason, onClose }: {
  kit: PlateKit; words: PlateWords; table: Table; start: OpenedServing; day: string; meal: PlanMeal; eats: Eats; guest: PlanFacts; back?: string
  /** The way into the day, and the search for other foods. Before the first plan there is neither: a dish can only be taken. */
  find?: Finder; isAdded?: boolean; onAdd?: (dish: LoggedDish, serving: OpenedServing) => Promise<void>; onTakeOut?: () => Promise<void>
  isTonight?: boolean; onTake?: (dish: PlannedDish) => void
  /** More tools at home than the person said. Only for a dish that is not in the plan yet. */
  onTools?: (has: Appliance[]) => void
  /** The way the plan goes on with. Not asked for a meal that is planned already. */
  onWay?: (way: Way) => void; onReason?: (topic: string) => void; onClose: () => void
}) {
  const { names, language } = kit, { dish } = start, owner = useStore().data.profile?.user_id
  // With "I have one now" the same dish is cooked another way.
  const cooked = table.dish(dish.id) ?? dish, { appliances } = table.plan.answers
  const [now, setNow] = useState<Serving>(start), [isFine, setFine] = useState(false), adds = useRef<HTMLButtonElement>(null)
  const [fitted, setFitted] = useState(false), [moved, setMoved] = useState<string[]>([]), [missing, setMissing] = useState<string | null>(null)
  const [others, setOthers] = useState(start.others ?? {})
  const [busy, setBusy] = useState(false), [failed, setFailed] = useState(false)
  /** The plan keeps to the foods of the cookbook, so another device can read it. */
  const { foods: all, sides = [], way: chosen, hand = [], instead = {}, why: reasons = [] } = now.planned
  const isNew = [...all.map(([key]) => key), ...hand, ...Object.values(instead)].some((key) => others[key])
  const { box } = start.planned, isFixed = isAdded || !!now.pot || !!box // what is in the day already shows the grams it has there, and a box is cooked
  const nameOf = (key: string) => others[key] ? displayFoodName(others[key], language) : names.foods[key] ?? key
  const title = dishTitle(dish, names)

  const change = (next: Serving, isFitted = false) => {
    const before = new Map(all)
    setMoved(next.planned.foods.filter(([key, grams]) => before.get(key) !== grams).map(([key]) => key))
    setNow(next)
    setFitted(isFitted)
  }
  const step = (key: string, by: 1 | -1) => {
    const next = setByHand(now, key, by)
    if (!next) return
    navigator.vibrate?.(6)
    change(next)
  }
  const pickWay = (way: Way) => {
    if (way === chosen) return
    onWay?.(way)
    if (now.pot) return change(serve({ ...table, plan: { ...table.plan, answers: { ...table.plan.answers, way } } }, dish, day, meal, guest))
    change(fitAgain(now, table, way))
  }
  const replace = (key: string, other: string | FoodRecord) => {
    const found = typeof other === 'string' ? other : otherFood(other)
    if (!found) return
    if (typeof found !== 'string') setOthers({ ...others, [found.key]: other as FoodRecord })
    change(takeInstead(now, key, found, table), true)
    setMissing(null)
  }
  const save = async (action: () => Promise<void>) => {
    setBusy(true)
    setFailed(false)
    try { await action() } catch { setFailed(true) }
    setBusy(false)
  }
  const share: LoggedDish = { name: title, meal, foods: (now.pot?.mine ?? all).map(([key, grams]) => ({ row: others[key] ?? foodRow(key, now.book.foods[key], nameOf(key)), grams })) }
  const whole = eats === 'self' ? potOf(table.plan, { day, meal }, forTonight(now), table.facts, now.book) : { pot: forTonight(now), plates: eats === 'both' ? 2 : 1 }
  const add = () => save(async () => {
    await onAdd!(share, { ...now, others })
    navigator.vibrate?.([10, 40, 14])
  })

  // Another dish than the plan has for this meal is here to be chosen, so that comes first.
  const canTake = onTake && !isAdded && !isNew, isChoice = canTake && table.plan.days[day]?.[meal]?.dish !== dish.id
  const take = canTake && <button type="button" className={isChoice ? 'main-button' : 'main-button quiet'} onClick={() => onTake(forTonight(now, isTonight))}>{isTonight ? words.tonight : words.takeIt}</button>
  const row = ([key, grams]: [string, number]) => {
    const food = now.book.foods[key], name = nameOf(key), why = reasons.find((each) => each.kind === 'your_hand' && each.food === key), learned = why && kit.reason(why)
    return (
      <li key={key} className="food">
        {isFixed ? <b>{name}</b> : <button type="button" className="food-name" aria-label={`${name}. ${words.missing}`} onClick={() => setMissing(key)}>{name}</button>}
        <span>{describe(food, grams, names, words)}</span>
        {isFixed ? <output>{amount(grams, language)} {words.gram}</output> : (
          <div className="stepper" data-set={hand.includes(key) || undefined}>
            <button type="button" aria-label={words.less(name)} onClick={() => step(key, -1)}>−</button>
            <output key={moved.includes(key) ? `${key}${grams}` : key} data-moved={moved.includes(key) || undefined}>{amount(grams, language)} {words.gram}</output>
            <button type="button" aria-label={words.plus(name)} onClick={() => step(key, 1)}>+</button>
          </div>
        )}
        {learned && <ReasonLine {...learned} onOpen={onReason} />}
      </li>
    )
  }
  const beside = all.filter(([key]) => sides.includes(key)), own = all.filter(([key]) => !sides.includes(key))
  const plain = own.filter(([key]) => now.book.foods[key]?.kind === 'taste'), foods = own.filter(([key]) => now.book.foods[key] && now.book.foods[key].kind !== 'taste')
  const steps = box ? [] : stepsFor(cooked, now.planned, table.book), cooking = steps.map((each) => stepLine(each, nameOf, names, words))
  const raw = box ? [] : leftRaw({ ...now, dish: cooked }, table) // of the steps shown here, also after "I have one now"
  const host = sourceHost(dish.source), how = box ? PREP_WORDS[language].heat : names.how[dish.id]
  // A note may speak of the bought chicken that this person does not get.
  const isPlain = start.planned.why?.some(({ kind }) => kind === 'plain_chicken')
  // Or of the oven that another tool stands in for.
  const isElsewhere = Object.keys(cooked.madeWith ?? {}).some((tool) => dish.note?.toLowerCase().includes(tool))

  return (
    <PlanSheet title={title} close={words.close} back={back} onClose={onClose}
      kicker={eats === 'guest' ? words.guests[meal] : eats === 'both' ? words.ours[meal] : isAdded ? words.inYours[meal] : words.yours[meal]}
      footer={(
        <>
          {failed && <p className="failed" role="alert">{words.notSaved}</p>}
          {isChoice && take}
          {onAdd && eats !== 'guest' && (
            <button ref={adds} type="button" className={isAdded || isChoice ? 'main-button quiet' : 'main-button'} disabled={busy} onClick={() => isAdded ? void save(onTakeOut!) : void add()}>
              {isAdded ? words.takeOut[meal] : now.pot ? words.addShare(meal) : words.add(all.length, meal)}
            </button>
          )}
          {!isChoice && take}
          {onTake && !isAdded && isNew && <p className="hint" role="status">{words.onlyDay}</p>}
        </>
      )}>
      {cooked.missing && onTools && !isFine && !isAdded ? (
        <NoTool missing={cooked.missing} words={words} onHave={() => onTools(APPLIANCES.filter((each) => appliances.includes(each) || cooked.missing!.includes(each)))}
          onAnyway={() => onTake && !isNew ? onTake(forTonight(now, isTonight)) : (setFine(true), adds.current?.focus())} />
      ) : !box && <ToolLine dish={cooked} words={words} sign onOpen={onReason} />}
      {!box && (
        <div className="choice" role="group" aria-label={words.waysLabel}>
          {(['original', 'tailored'] as const).map((way) => <button key={way} type="button" aria-pressed={chosen === way} disabled={isAdded} onClick={() => pickWay(way)}>{words.ways[way]}</button>)}
        </div>
      )}
      <dl className="goals">
        {GOALS.map((each) => (
          <div key={each}>
            <dt>{words.goals[each]}</dt>
            <dd><b>{Math.round(now.totals[each])}{each !== 'kcal' && ` ${words.gram}`}</b><i style={{ '--share': now.totals[each] / Math.max(1, now.goal[each]) } as CSSProperties} />
              <span>{words.goalIs(`${Math.round(now.goal[each])}${each === 'kcal' ? '' : ` ${words.gram}`}`)}</span></dd>
          </div>
        ))}
      </dl>
      <div className="verdict" role="status">
        <p>{verdictLine(now, eats, fitted, words)}</p>
        {hand.length > 0 && now.hit > 0 && !fitted && !isAdded && <button type="button" onClick={() => change(fitAgain(now, table), true)}>{words.fit}</button>}
      </div>
      {now.pot && <ReasonLine topic="both_of_us" onOpen={onReason} text={words.shares(...parts(now))} />}
      {now.pot && <h3>{words.pot}</h3>}
      <ul className="foods">{foods.map(row)}</ul>
      {!isFixed && <p className="hint">{words.missingHint}</p>}
      {beside.length > 0 && (
        <>
          <h3>{words.beside}</h3>
          <ReasonLine topic="next_to_it" text={bringsLine(now.book.foods[beside[0][0]], words)} onOpen={onReason} />
          <ul className="foods">{beside.map(row)}</ul>
        </>
      )}
      {plain.length > 0 && (
        <>
          <h3>{words.taste}</h3>
          <p className="tastes">{plain.map(([key, grams]) => `${nameOf(key)} ${amount(grams, language)}\u00a0${words.gram}`).join(', ')}</p>
        </>
      )}
      <div role="status"><Cautions keys={table.cautions(all)} names={names} /></div>
      {(cooking.length > 0 || how) && !box && <h3>{words.cooking}</h3>}
      <div role="status">{raw.length > 0 && <Caution text={words.leftRaw(raw.map(nameOf))} />}</div>
      {cooking.length > 0 && onAdd && owner && !now.planned.from && <Link to={COOK_PAGE} className="main-button quiet cook-now" state={{ owner, meal: {
        day, meal, name: title, ...whole, appliances, logged: eats === 'guest' ? null : share,
        others: Object.fromEntries(all.filter(([key]) => others[key]).map(([key]) => [key, { food: now.book.foods[key], name: nameOf(key) }])),
      } } satisfies CookAsked}>{names.cook.now}<ChevronRightIcon className="link-arrow" /></Link>}
      {cooking.length > 0 ? <ol className="steps">{cooking.map((line) => <li key={line}>{line}</li>)}</ol> : how && <p className="how-text">{how}</p>}
      {isOvernight(steps) && <p className="note">{words.ahead}</p>}
      {dish.raw && <p className="note">{words.eatenRaw}</p>}
      {language === 'en' && dish.note && !isPlain && !isElsewhere && <p className="note">{dish.note}</p>}
      {host && <a className="source" href={dish.source} target="_blank" rel="noopener noreferrer">{words.source(host)}</a>}
      {missing && (
        <MissingFood name={nameOf(missing)} words={words} kit={kit} find={find} close={words.ingredients}
          suggested={standIns(now, missing, table)} fits={(key) => mayHold(key, table)} onTake={(other) => replace(missing, other)}
          onLeaveOut={() => { change(leaveOut(now, missing, table), true); setMissing(null) }} onClose={() => setMissing(null)} />
      )}
    </PlanSheet>
  )
}

/** Shares of a pot in percent that add up to 100. */
const parts = ({ pot, planned: { foods } }: Serving): [mine: number, theirs: number] => {
  const [key, all] = foods[0] ?? ['', 1], mine = Math.round(100 * (pot!.mine.find(([each]) => each === key)?.[1] ?? 0) / all)
  return [mine, 100 - mine]
}
