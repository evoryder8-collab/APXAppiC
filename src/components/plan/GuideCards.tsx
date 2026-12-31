import { useMemo, useRef, useState } from 'react'
import { filled, guideTopics, ownNumbers } from '../../lib/cookbook/guide'
import { nextMeal } from '../../lib/cookbook/flow'
import type { MealPlan } from '../../lib/cookbook/types'
import { dayName, dishName } from './dayWords'
import { FLOW_WORDS } from './flowWords'
import { GUIDE_FRAME } from './guideWords'
import { mealsOfDay, shownMeal, timeOf, useReason, usualSays } from './Meal'
import { PlanSheet } from './PlanSheet'
import type { PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'

const PAGES = ['predefined_list', 'whole_week', 'swap']
const CLEVER = ['leftovers', 'cook_twice', 'bigger_meal', 'your_hand', 'training_day']

/** Five cards to swipe once a plan is ready: what there is to eat and what each meal brings, how to get to the rest, and what
 * the plan does by itself. */
export function GuideCards({ desk, plan, onClose, onOpen }: { desk: PlanDesk; plan: MealPlan; onClose: () => void; onOpen: () => void }) {
  const { kit, known, language } = desk, words = FLOW_WORDS[language], plate = PLATE_WORDS[language], { today, facts } = known!
  const pages = useMemo(() => guideTopics(kit!.guide), [kit]), numbers = useMemo(() => ownNumbers(known, language), [known, language])
  const [at, setAt] = useState(0), track = useRef<HTMLDivElement>(null), all = PAGES.length + 2, [guide, onReason] = useReason()
  const day = nextMeal(plan, today, facts)?.day ?? today
  const go = (to: number) => {
    const card = track.current!.children[to] as HTMLElement
    track.current!.scrollTo({ left: card.offsetLeft - track.current!.offsetLeft, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' })
    card.focus({ preventScroll: true })
  }
  return (
    <PlanSheet title={words.essentials} close={words.close} onClose={onClose} footer={(
      <>
        <div className="card-dots" role="img" aria-label={words.slide(at + 1, all)}>{Array.from({ length: all }, (_, index) => <i key={index} data-now={index === at || undefined} />)}</div>
        <button type="button" className="main-button" onClick={() => at === all - 1 ? onOpen() : go(at + 1)}>{at === all - 1 ? words.openPlan : words.nextTip}</button>
      </>
    )}>
      <p className="hint">{words.five}</p>
      <div ref={track} className="cards" onScroll={({ currentTarget: box }) => setAt(Math.round(box.scrollLeft / box.clientWidth))}>
        <section tabIndex={-1}>
          <h3>{day === today ? words.todaysMeals : words.mealsOf(dayName(day, today, language, words).toLocaleLowerCase(language))}</h3>
          <ul className="card-meals">
            {mealsOfDay(plan, day, desk).map((each) => {
              const planned = plan.days[day]?.[each], meal = planned ? shownMeal(desk, plan, { day, meal: each }) : usualSays(desk.usual.get(each)!, desk), [kcal, ...macros] = meal ? plate.numbers(round(meal.totals)) : []
              return <li key={each}><span className="kicker">{timeOf({ meal: each }, desk)}</span><b>{meal?.name ?? dishName(planned!.dish, plan, kit!.names, words)}</b>{meal && <span><strong>{kcal}</strong> {macros.join(' ')}</span>}</li>
            })}
          </ul>
        </section>
        {PAGES.map((id) => {
          const page = pages.find((each) => each.id === id)!, example = filled(page.example, numbers)
          return (
            <section key={id} tabIndex={-1}>
              <h3>{page.title}</h3>
              <p className="guide-text">{page.text}</p>
              {example && <div className="guide-example"><h4>{GUIDE_FRAME[language].example}</h4><p>{example}</p></div>}
            </section>
          )
        })}
        <section tabIndex={-1}>
          <h3>{kit!.guide.chapters.clever}</h3>
          <ul className="rows">{CLEVER.map((id) => pages.find((each) => each.id === id)!).map(({ id, title }) => <li key={id}><button type="button" aria-haspopup="dialog" onClick={() => onReason(id)}><b>{title}</b></button></li>)}</ul>
          <p className="hint">{words.more}</p>
        </section>
      </div>
      {guide}
    </PlanSheet>
  )
}

const round = ({ kcal, protein, carbs, fat }: { kcal: number; protein: number; carbs: number; fat: number }) => ({ kcal: Math.round(kcal), protein: Math.round(protein), carbs: Math.round(carbs), fat: Math.round(fat) })
