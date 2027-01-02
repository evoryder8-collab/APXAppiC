import { useEffect, useRef, type CSSProperties, type ReactNode } from 'react'
import { Link, Navigate, useNavigate } from 'react-router-dom'
import { isGrowing } from '../../lib/activity'
import type { MealPlan } from '../../lib/cookbook/types'
import { useStore } from '../../store/AppStore'
import { ChevronLeftIcon } from '../Icons'
import { FLOW_WORDS } from './flowWords'
import { usePlan, type PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'
import './plate.css'
import './flow.css'

/** One screen of the plan in the light of the person's first kitchen: its content, and what to press at the bottom, always in reach. */
export function Room({ desk: { kit, running, language }, kitchen = running?.answers.kitchens[0], children, footer, className = '' }: {
  desk: PlanDesk; kitchen?: string; children: ReactNode; footer?: ReactNode; className?: string
}) {
  const [warm, deep] = kit?.book.kitchens.find(({ id }) => id === kitchen)?.light ?? ['#4fd0ff', '#4f7dff']
  return (
    <div className={`plate-room flow-room ${className}`} data-no-translate lang={language} style={{ '--a': warm, '--b': deep } as CSSProperties}>
      <div className="plate-night" aria-hidden><div className="plate-light" /></div>
      {children}
      {footer && <div className="flow-ends">{footer}</div>}
    </div>
  )
}

/** Until the cookbook and the person's numbers are here, and when one of them cannot be had. */
export function Waiting({ desk: { language, kit, known, failed, again, food, birthdate }, text }: { desk: PlanDesk; text?: string }) {
  const words = PLATE_WORDS[language]
  if (failed) return <PlanStop title={words.failed}><button type="button" className="main-button" onClick={again}>{words.again}</button></PlanStop>
  if (birthdate && isGrowing(birthdate, new Date())) return <PlanStop title={FLOW_WORDS[language].notHere} text={FLOW_WORDS[language].young}><Link to="/" className="main-button">{FLOW_WORDS[language].toMyDay}</Link></PlanStop>
  if (kit && food.ready && !known) return <PlanStop title={words.noGoal} text={words.noGoalText}><Link to="/settings" className="main-button">{words.openSettings}</Link></PlanStop>
  return <PlanStop title={text ?? words.setting} />
}

export function PlanStop({ title, text, children }: { title: string; text?: string; children?: ReactNode }) {
  return (
    <div className="plate-room plate-waiting" data-no-translate role="status">
      <div className="plate-night" aria-hidden><div className="plate-light" /></div>
      <h1>{title}</h1>
      {text && <p>{text}</p>}
      {children}
    </div>
  )
}

/** A plan this version cannot show: a newer app wrote it, or a part of it was lost. */
export function Unreadable({ desk: { stored, language } }: { desk: PlanDesk }) {
  const words = FLOW_WORDS[language], { endMealPlan } = useStore()
  if (stored.needsNewerApp) return <PlanStop title={words.newerApp} text={words.newerAppText} />
  return <PlanStop title={words.broken} text={words.brokenText}><button type="button" className="main-button" onClick={endMealPlan}>{words.settings.end}</button></PlanStop>
}

/** A page of the plan that runs. Without a plan it leads to the questions. */
export function RunningPlan({ children }: { children: (desk: PlanDesk, plan: MealPlan) => ReactNode }) {
  const desk = usePlan(), { running, kit, known, stored } = desk
  if (stored.needsNewerApp || stored.isBroken) return <Unreadable desk={desk} />
  if (!kit || !known) return <Waiting desk={desk} />
  return running ? children(desk, running) : <Navigate to="/meal-plan" replace />
}

/** Back to where the page was opened from, and to the plan for whoever came by its address. */
export function useWayBack() {
  const navigate = useNavigate()
  return () => void (window.history.state?.idx > 0 ? navigate(-1) : navigate('/meal-plan', { replace: true }))
}

export const BackToWeek = ({ language }: { language: PlanDesk['language'] }) => (
  <Link to="/meal-plan" className="round" aria-label={FLOW_WORDS[language].plan}><ChevronLeftIcon className="round-icon" /></Link>
)

/** The way back to the week, and what this page is. */
export function PageTop({ title, language, children }: { title: string; language: PlanDesk['language']; children?: ReactNode }) {
  const heading = useRef<HTMLHeadingElement>(null)
  useEffect(() => heading.current?.focus({ preventScroll: true }), [])
  return (
    <header className="page-top">
      <BackToWeek language={language} />
      <h1 ref={heading} tabIndex={-1}>{title}</h1>
      {children}
    </header>
  )
}
