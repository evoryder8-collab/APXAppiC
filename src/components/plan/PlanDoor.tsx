import { lazy, Suspense, useState, type CSSProperties } from 'react'
import { Link } from 'react-router-dom'
import { isGrowing } from '../../lib/activity'
import { clientPolicyForAccount } from '../../lib/coachAccess'
import { useLanguage } from '../../lib/i18n'
import { useStore } from '../../store/AppStore'
import { ChevronRightIcon } from '../Icons'
import { ErrorBoundary } from '../Recovery'
import { COOK_PAGE, readStove } from './cookStove'
import { DOOR } from './doorWords'
import { planMark, savePlanMark } from './planMarks'
import './door.css'

const StoveTime = lazy(() => import('./StoveAway').then((module) => ({ default: module.StoveTime })))
const PlanNow = lazy(() => import('./PlanNow').then((module) => ({ default: module.PlanNow })))

/** The door to the meal plan on the Simple page and under Nutrition, and once a plan runs its next meal. Without a daily target,
 * or for someone under 19, there is no plan and no card. */
export function PlanDoor({ goal, place }: { goal: { kcal: number; protein_g: number } | null; place: 'simple' | 'nutrition' }) {
  const { language } = useLanguage(), { data, mealPlan, appAccess, coachContext } = useStore(), owner = data.profile?.user_id, words = DOOR[language]
  const [isAway, setIsAway] = useState(() => planMark('card-away', owner) !== null)
  if (!owner || !goal || isGrowing(data.profile!.birthdate, new Date()) || !clientPolicyForAccount(appAccess, coachContext).can_use_nutrition) return null
  const say = (value: number) => new Intl.NumberFormat(language === 'en' ? 'en-GB' : language).format(Math.round(value)), [warm, deep] = words.light
  const row = <Link to="/meal-plan" className="plan-row" data-no-translate lang={language}><b>{words.plan}</b><ChevronRightIcon className="door-more" /></Link>
  const { cooking } = readStove(owner), stove = cooking && <Link to={COOK_PAGE} className="plan-row" data-no-translate lang={language}><b>{words.onNow(cooking.name)}</b><ErrorBoundary fallback={null}><Suspense fallback={null}><StoveTime owner={owner} /></Suspense></ErrorBoundary><ChevronRightIcon className="door-more" /></Link>
  if (mealPlan.plan || mealPlan.needsNewerApp || mealPlan.isBroken) {
    return <>{stove}<ErrorBoundary fallback={row}><Suspense fallback={<div className="plan-door plan-door-waits" />}><PlanNow boxes={place === 'simple'} /></Suspense></ErrorBoundary></>
  }
  if (stove) return stove
  if (isAway || !mealPlan.isKnown) return place === 'nutrition' ? row : null
  return (
    <section className="plan-door" data-no-translate lang={language} aria-label={words.plan} style={{ '--a': warm, '--b': deep } as CSSProperties}>
      <h2>{words.day(say(goal.kcal), say(goal.protein_g))}</h2>
      <p>{words.any}</p>
      <p>{mealPlan.allowed ? words.beta : words.paid}</p>
      <Link to="/meal-plan" className="door-go">{words.go}</Link>
      <button type="button" className="door-away" aria-label={words.away} onClick={() => { savePlanMark('card-away', owner, 'yes'); setIsAway(true) }}>×</button>
      <img src={`${import.meta.env.BASE_URL}meal-photos/door-${words.kitchen}.webp`} width={360} height={360} alt="" draggable={false} />
    </section>
  )
}
