import { useState } from 'react'
import { ensurePermission, reminderDelivery, type ReminderDelivery } from '../lib/notify'
import type { Accent } from '../lib/theme'
import { useStore } from '../store/AppStore'
import { Toggle } from './ui'

const EXPLANATIONS: Record<Exclude<ReminderDelivery, 'unsupported'>, string> = {
  on: 'One quiet reminder at your own meal and supplement times, while FITR MAX is open in a tab. Nothing comes for what you already logged.',
  off: 'One quiet reminder at your own meal and supplement times, while FITR MAX is open in a tab. Nothing comes for what you already logged.',
  askHere: 'Switched on for your account, but not in this browser yet. Switch it on here to get the reminders.',
  refused: 'This browser does not allow notifications from FITR MAX. Allow them in the browser settings and the reminders start.',
}

export function useReminderSwitch() {
  const { data, setSettings, toast } = useStore()
  // The browser's answer is no React state, so the page is drawn again after it.
  const [, setAnswers] = useState(0)
  const turn = async (on: boolean): Promise<void> => {
    const allowed = !on || await ensurePermission()
    if (allowed) setSettings({ notifications_on: on })
    else toast('Notifications blocked by the browser')
    setAnswers((count) => count + 1)
  }
  return { delivery: reminderDelivery(data.settings?.notifications_on ?? false), turn }
}

/** The switch and what it can honestly say in this browser. A browser without notifications shows none. */
export function ReminderSwitch({ accent, className = '' }: { accent: Accent; className?: string }) {
  const { delivery, turn } = useReminderSwitch()
  if (delivery === 'unsupported') return null
  return (
    <div className={`flex items-center justify-between gap-3 ${className}`}>
      <div>
        <p className="text-sm font-bold text-ink">Meal and supplement reminders</p>
        <p className="text-xs font-medium text-ink-soft">{EXPLANATIONS[delivery]}</p>
      </div>
      <Toggle accent={accent} label="Meal and supplement reminders" on={delivery === 'on'} onChange={(on) => void turn(on)} />
    </div>
  )
}
