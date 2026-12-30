import { useState } from 'react'
import { Link } from 'react-router-dom'
import { answered, broughtBack } from '../../lib/cookbook/flow'
import { learnSwaps } from '../../lib/cookbook/learn'
import type { MealPlan, PlanAnswers } from '../../lib/cookbook/types'
import { useStore } from '../../store/AppStore'
import { dishName, listed } from './dayWords'
import { FLOW_WORDS } from './flowWords'
import { DietQuestion, GuestQuestion } from './PlanSetup'
import { PlanSheet } from './PlanSheet'
import { ReasonLine } from './ReasonLine'
import type { PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'

/** Everything about the plan that can be changed, and the two ways to stop it: for a while, or for good. */
export function PlanSettings({ desk, plan, onReason, onCards, onClose }: { desk: PlanDesk; plan: MealPlan; onReason: (topic: string) => void; onCards: () => void; onClose: () => void }) {
  const { kit, known, language } = desk, { book, names } = kit!, { today, facts } = known!, all = FLOW_WORDS[language], words = all.settings, { answers } = plan
  const { endMealPlan } = useStore(), [page, setPage] = useState<'eat' | 'who' | 'end' | null>(null), away = learnSwaps(plan)
  // Answers stay here until their page closes. One new week is enough for five taps.
  const [changed, setChanged] = useState<PlanAnswers>(answers)
  const open = (next: 'eat' | 'who') => { setChanged(answers); setPage(next) }
  const apply = () => {
    setPage(null)
    if (JSON.stringify(changed) !== JSON.stringify(answers)) desk.change((now) => answered(now, { diet: changed.diet, leaveOut: changed.leaveOut, guests: changed.guests }, today, facts, book))
  }
  const change = (next: Partial<PlanAnswers>) => setChanged({ ...changed, ...next })
  const rest = (days: number) => void desk.takeBreak(days).then(onClose)
  const eats = [all.diets[answers.diet], answers.leaveOut.length && `${words.leavesOut} ${listed(answers.leaveOut.map((each) => all.hides[each][0].toLocaleLowerCase(language)), all)}`].filter(Boolean).join(', ')
  return (
    <PlanSheet title={all.plan} close={all.close} onClose={onClose}>
      <ul className="rows">
        <li><Link to="/meal-plan/plate"><b>{words.cook}</b><span>{listed(answers.kitchens.map((id) => names.kitchens[id] ?? id), all)}, {PLATE_WORDS[language].stops[answers.stop].toLocaleLowerCase(language)}</span></Link></li>
        <li><button type="button" aria-haspopup="dialog" onClick={() => open('eat')}><b>{words.eat}</b><span>{eats}</span></button></li>
        <li><button type="button" aria-haspopup="dialog" onClick={() => open('who')}><b>{words.who}</b><span>{answers.guests.length ? words.someone : all.justMe}</span></button></li>
        <li><Link to="/meal-plan/recipes"><b>{words.recipes}</b><span>{plan.recipes.length ? listed(plan.recipes.map(({ name }) => name), all) : words.recipesHint}</span></Link></li>
        <li><Link to="/guide"><b>{words.guide}</b></Link></li>
        <li><button type="button" aria-haspopup="dialog" onClick={onCards}><b>{words.cards}</b></button></li>
      </ul>
      {(away.foods.length > 0 || away.dishes.length > 0) && (
        <section className="away">
          <ReasonLine topic="swapped_away" text={words.away} onOpen={onReason} />
          <ul>
            {away.foods.map((food) => <Away key={food} name={names.foods[food] ?? food} bring={words.bring} onBring={() => desk.change((now) => broughtBack(now, { food }))} />)}
            {away.dishes.map((dish) => <Away key={dish} name={dishName(dish, plan, names)} bring={words.bring} onBring={() => desk.change((now) => broughtBack(now, { dish }))} />)}
          </ul>
        </section>
      )}
      <h3>{words.pause}</h3>
      <p className="hint">{words.pauseHint}</p>
      <div className="choice">
        <button type="button" onClick={() => rest(3)}>{words.three}</button>
        <button type="button" onClick={() => rest(7)}>{words.week}</button>
      </div>
      <button type="button" className="quiet-link end-plan" aria-haspopup="dialog" onClick={() => setPage('end')}>{words.end}</button>
      {page === 'eat' && <PlanSheet title={words.eat} close={all.close} back={all.plan} onClose={apply}><DietQuestion words={all} answers={changed} onChange={change} /></PlanSheet>}
      {page === 'who' && <PlanSheet title={words.who} close={all.close} back={all.plan} onClose={apply}><GuestQuestion words={all} plate={PLATE_WORDS[language]} guests={changed.guests} onChange={(guests) => change({ guests })} /></PlanSheet>}
      {page === 'end' && (
        <PlanSheet title={words.endAsk} close={words.keep} onClose={() => setPage(null)} footer={(
          <>
            <button type="button" className="main-button" onClick={() => setPage(null)}>{words.keep}</button>
            <button type="button" className="main-button quiet" onClick={() => { endMealPlan(); onClose() }}>{words.end}</button>
          </>
        )}><p>{words.endText}</p></PlanSheet>
      )}
    </PlanSheet>
  )
}

const Away = ({ name, bring, onBring }: { name: string; bring: string; onBring: () => void }) =>
  <li><b>{name}</b><button type="button" className="quiet-link" aria-label={`${bring}: ${name}`} onClick={onBring}>{bring}</button></li>
