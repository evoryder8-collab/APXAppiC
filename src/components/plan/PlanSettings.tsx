import { useState, type ReactNode } from 'react'
import { Link } from 'react-router-dom'
import { broughtBack } from '../../lib/cookbook/flow'
import { eatAlong } from '../../lib/cookbook/guest'
import { learnSwaps } from '../../lib/cookbook/learn'
import { answersOn, sameJSON } from '../../lib/cookbook/mergePlan'
import type { MealPlan, PlanAnswers } from '../../lib/cookbook/types'
import { useStore } from '../../store/AppStore'
import { dishName, listed } from './dayWords'
import { FLOW_WORDS } from './flowWords'
import { DietQuestion, GuestQuestion } from './PlanSetup'
import { PlanSheet } from './PlanSheet'
import { potGone } from './prepSay'
import { isWaiting } from './prepView'
import { PREP_WORDS } from './prepWords'
import { ReasonLine } from './ReasonLine'
import { useLeaving } from './useLeaving'
import type { PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'

/** Everything about the plan that can be changed, and the two ways to stop it: for a while, or for good. */
export function PlanSettings({ desk, plan, onReason, onCards, onClose }: { desk: PlanDesk; plan: MealPlan; onReason: (topic: string) => void; onCards: () => void; onClose: () => void }) {
  const { kit, language } = desk, { names } = kit!, all = FLOW_WORDS[language], words = all.settings, answers = { ...plan.answers, ...desk.answering }
  const { endMealPlan } = useStore(), [page, setPage] = useState<'eat' | 'who' | 'end' | null>(null), away = learnSwaps(plan)
  // What the last answers did to a pot nobody has cooked yet.
  const [waited] = useState(() => plan.batches?.filter(isWaiting) ?? []), gone = waited.filter(({ id }) => !plan.batches?.some((batch) => batch.id === id)).flatMap((pot) => potGone(pot, plan, kit!.book, names, language) ?? [])
  const rest = (days: number) => void desk.takeBreak(days).then(onClose)
  const eats = [all.diets[answers.diet], answers.leaveOut.length && `${words.leavesOut} ${listed(answers.leaveOut.map((each) => all.hides[each][0].toLocaleLowerCase(language)), all)}`].filter(Boolean).join(', ')
  return (
    <PlanSheet title={all.plan} close={all.close} onClose={onClose}>
      <div role="status">{gone.map((line) => <p key={line} className="pot-gone">{line}</p>)}</div>
      <ul className="rows">
        <li><Link to="/meal-plan/plate"><b>{words.cook}</b><span>{listed(answers.kitchens.map((id) => names.kitchens[id] ?? id), all)}, {PLATE_WORDS[language].stops[answers.stop].toLocaleLowerCase(language)}</span></Link></li>
        <li><button type="button" aria-haspopup="dialog" onClick={() => setPage('eat')}><b>{words.eat}</b><span>{eats}</span></button></li>
        <li><button type="button" aria-haspopup="dialog" onClick={() => setPage('who')}><b>{words.who}</b><span>{eatAlong(answers.guests).length ? words.someone : all.justMe}</span></button></li>
        <li><Link to="/meal-plan/recipes"><b>{words.recipes}</b><span>{plan.recipes.length ? listed(plan.recipes.map(({ name }) => name), all) : words.recipesHint}</span></Link></li>
        <li><Link to="/guide"><b>{words.guide}</b></Link></li>
        {desk.hasWeek && <li><button type="button" aria-haspopup="dialog" onClick={onCards}><b>{words.cards}</b></button></li>}
      </ul>
      {(away.foods.length > 0 || away.dishes.length > 0) && (
        <section className="away">
          <ReasonLine topic="swapped_away" text={words.away} onOpen={onReason} />
          <ul>
            {away.foods.map((food) => <Away key={food} name={names.foods[food] ?? food} bring={words.bring} onBring={() => desk.change((now) => broughtBack(now, { food }))} />)}
            {away.dishes.map((dish) => <Away key={dish} name={dishName(dish, plan, names, all)} bring={words.bring} onBring={() => desk.change((now) => broughtBack(now, { dish }))} />)}
          </ul>
        </section>
      )}
      {desk.hasWeek && (
        <>
          <h3>{words.pause}</h3>
          <p className="hint">{words.pauseHint}</p>
          <div className="choice">
            <button type="button" onClick={() => rest(3)}>{words.three}</button>
            <button type="button" onClick={() => rest(7)}>{words.week}</button>
          </div>
          <h3>{words.noWeek}</h3>
          <p className="hint">{words.noWeekHint}</p>
          <div className="choice"><button type="button" onClick={() => void desk.answer({ week: false }).then(onClose)}>{words.onlyMine}</button></div>
        </>
      )}
      <button type="button" className="quiet-link end-plan" aria-haspopup="dialog" onClick={() => setPage('end')}>{words.end}</button>
      {page === 'eat' && <Question title={words.eat} desk={desk} answers={answers} onClose={() => setPage(null)}>{(now, change) => <DietQuestion words={all} answers={now} onChange={change} />}</Question>}
      {page === 'who' && <Question title={words.who} desk={desk} answers={answers} onClose={() => setPage(null)}>{(now, change) => <GuestQuestion words={all} plate={PLATE_WORDS[language]} guests={now.guests} onChange={(guests) => change({ guests })} />}</Question>}
      {page === 'end' && (
        <PlanSheet title={words.endAsk} close={words.keep} onClose={() => setPage(null)} footer={(
          <>
            <button type="button" className="main-button" onClick={() => setPage(null)}>{words.keep}</button>
            <button type="button" className="main-button quiet" onClick={() => { endMealPlan(); onClose() }}>{words.end}</button>
          </>
        )}><p>{words.endText}{plan.batches?.some(({ boxes }) => boxes.some(({ gone }) => !gone)) && ` ${PREP_WORDS[language].endPlan}`}</p></PlanSheet>
      )}
    </PlanSheet>
  )
}

/** One question of the setup, asked again. What is answered here counts when it leaves the screen, whichever way: one new week is
 * enough for five taps. Only what was touched counts, so nothing another tab saved meanwhile is taken back. */
function Question({ title, desk, answers, onClose, children }: {
  title: string; desk: PlanDesk; answers: PlanAnswers; onClose: () => void; children: (now: PlanAnswers, change: (next: Partial<PlanAnswers>) => void) => ReactNode
}) {
  const words = FLOW_WORDS[desk.language], [opened] = useState(answers), [now, setNow] = useState(answers)
  useLeaving((isClosing) => {
    const next = answersOn(opened, now, answers)
    if (!sameJSON(next, answers)) void desk.answer(next, isClosing)
  })
  return <PlanSheet title={title} close={words.close} back={words.plan} onClose={onClose}>{children(now, (next) => setNow({ ...now, ...next }))}</PlanSheet>
}

const Away = ({ name, bring, onBring }: { name: string; bring: string; onBring: () => void }) =>
  <li><b>{name}</b><button type="button" className="quiet-link" aria-label={`${bring}: ${name}`} onClick={onBring}>{bring}</button></li>
