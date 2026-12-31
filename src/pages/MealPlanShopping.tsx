import { useState } from 'react'
import { basket, dayName, foodList, kitchenAmount, weekday } from '../components/plan/dayWords'
import { FLOW_WORDS } from '../components/plan/flowWords'
import { mealsOfDay, useReason, usualSays } from '../components/plan/Meal'
import { ReasonLine } from '../components/plan/ReasonLine'
import { PageTop, Room, RunningPlan } from '../components/plan/Room'
import type { PlanDesk } from '../components/plan/usePlan'
import { PLATE_WORDS } from '../components/plan/words'
import { crossed, daysAhead, forTheShop, isUnknown, listStart, newList, WEEK } from '../lib/cookbook/flow'
import { eatAlong } from '../lib/cookbook/guest'
import { addDays } from '../lib/cookbook/numbers'
import { withBoxes } from '../lib/cookbook/prep'
import { openPacks, shoppingList } from '../lib/cookbook/shopping'
import type { MealPlan } from '../lib/cookbook/types'

/** What to buy for the days someone chooses, in the order of a walk through the shop. A tap crosses a food off. */
export function MealPlanShopping() {
  return <RunningPlan>{(desk, plan) => <Shopping desk={desk} plan={plan} />}</RunningPlan>
}

function Shopping({ desk, plan }: { desk: PlanDesk; plan: MealPlan }) {
  const { kit, known, language } = desk, { book, names } = kit!, { today, facts } = known!, words = FLOW_WORDS[language], shop = words.shop, plate = PLATE_WORDS[language]
  const start = listStart(plan, today), shown = withBoxes(plan, today, facts, book), last = daysAhead(shown, start).at(-1) ?? start // a day with nothing but a box counts too
  const days = Array.from({ length: WEEK }, (_, index) => addDays(start, index)).filter((day) => day <= last)
  const [reach, setReach] = useState<number | null>(null), until = Math.min(reach ?? days.length, days.length)
  const basis = forTheShop(plan, facts, book, start), items = shoppingList(basis, start, until, book).filter(({ food }) => book.foods[food]), buy = items.filter((item) => item.buy > 0), home = items.filter((item) => item.buy <= 0)
  const atHome = home.filter(({ aisle }) => aisle !== 'sauces_spices'), cupboard = home.filter(({ aisle }) => aisle === 'sauces_spices')
  const inBasket = plan.bought[start] ?? [], left = buy.filter(({ food }) => !inBasket.includes(food)), open = openPacks(basis, start, book)
  const isWhole = !days.slice(0, until).some((day) => Object.values(plan.days[day] ?? {}).some((planned) => isUnknown(planned, plan, book)))
  const aisles = (Object.keys(shop.aisles) as (keyof typeof shop.aisles)[]).flatMap((aisle) => {
    const here = buy.filter((item) => item.aisle === aisle)
    return here.length ? [{ aisle, name: shop.aisles[aisle], here }] : []
  })
  const [page, onReason] = useReason(), nameOf = (food: string) => names.foods[food] ?? food
  const [copied, setCopied] = useState(false)
  const share = async () => {
    const text = aisles.flatMap(({ name, here }) => {
      const still = here.filter((item) => left.includes(item))
      return still.length ? [[name, ...still.map((item) => `- ${nameOf(item.food)}, ${basket(item, book, names, language, plate)}`)].join('\n')] : []
    }).join('\n\n')
    if (navigator.share) return navigator.share({ title: words.list, text }).catch(() => undefined) // put away again
    await navigator.clipboard.writeText(text)
    setCopied(true)
  }
  return (
    <Room desk={desk} className="shopping" footer={left.length > 0 && <button type="button" className="main-button" onClick={() => void share()}>{shop.share}</button>}>
      <PageTop title={words.list} language={language}>
        <p className="lead" role="status">{copied ? shop.copied : !buy.length ? shop.empty : left.length ? shop.left(left.length) : shop.done}</p>
      </PageTop>
      <h2 id="reach">{shop.reach}</h2>
      <div className="reach" role="group" aria-labelledby="reach">
        {days.map((day, index) => (
          <button key={day} type="button" data-in={index < until || undefined} aria-pressed={index === until - 1} aria-label={dayName(day, today, language, words)} onClick={() => setReach(index + 1)}>
            {day === today ? words.today : weekday(day, language, 'short')}
          </button>
        ))}
      </div>
      {start < today && <p className="list-from">{words.listFrom(weekday(start, language))}<button type="button" className="quiet-link" onClick={() => desk.change((now) => newList(now, today))}>{shop.fresh}</button></p>}
      <div className="notes">
        {open.map(({ food, grams }) => <ReasonLine key={food} topic="leftovers" text={words.open(`${nameOf(food)}, ${kitchenAmount(food, grams, book, names, language, plate)}`)} onOpen={onReason} />)}
        {eatAlong(plan.answers.guests).length > 0 && <ReasonLine topic="both_of_us" text={shop.both} onOpen={onReason} />}
        {!isWhole && <p className="reason">{words.newerFoods}</p>}
      </div>
      <div className="aisles">
        {aisles.map(({ aisle, name, here }) => (
          <section key={aisle}>
            <h2>{name}</h2>
            <ul className="ticks">
              {here.map((item) => (
                <li key={item.food}><label>
                  <input type="checkbox" checked={inBasket.includes(item.food)} onChange={() => { setCopied(false); desk.change((now) => crossed(now, item.food, start)) }} />
                  <span className="to-buy"><b>{nameOf(item.food)}</b><span>{basket(item, book, names, language, plate)}</span></span>
                </label></li>
              ))}
            </ul>
          </section>
        ))}
      </div>
      {atHome.length > 0 && <p className="small">{shop.home(foodList(atHome.map(({ food }) => food), names, words))}</p>}
      {cupboard.length > 0 && <p className="small">{shop.cupboard(foodList(cupboard.map(({ food }) => food), names, words))}</p>}
      {mealsOfDay(shown, start, desk).map((here) => here.kind === 'usual' && <ReasonLine key={here.meal} topic="habit" text={shop.always(usualSays(here.usual, desk).name)} onOpen={onReason} />)}
      {page}
    </Room>
  )
}
