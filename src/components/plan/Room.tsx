import type { CSSProperties, ReactNode } from 'react'
import { Link } from 'react-router-dom'
import type { PlanDesk } from './usePlan'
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
export function Waiting({ desk: { language, kit, known, failed, again, food }, text }: { desk: PlanDesk; text?: string }) {
  const words = PLATE_WORDS[language]
  if (failed) return <PlanStop title={words.failed}><button type="button" className="main-button" onClick={again}>{words.again}</button></PlanStop>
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
