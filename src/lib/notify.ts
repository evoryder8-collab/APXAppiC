/*
 * Meal and supplement reminders via the Notification API. A static SPA has no
 * push server, so reminders fire while FITR MAX is open in a tab (foreground or
 * background). Checked every 30 seconds, deduped per day in localStorage.
 */
import type { IntroLanguage } from './introLanguage.ts'
import { openReminders, type ReminderFoods } from './mealReminders.ts'
import { timeZoneFromSettings, zonedClock } from './mealTiming.ts'
import type { AppData } from './types'

const FIRED_KEY = 'apex.notified'

// Browsers on Android have the API, but a page cannot show a notification without a service worker, which this site lacks.
const canNotify = (): boolean => 'Notification' in window && !/Android/.test(navigator.userAgent)

/** What the switch can honestly say in this browser. The wish itself belongs to the account and also counts on the iPhone. */
export type ReminderDelivery = 'on' | 'off' | 'askHere' | 'refused' | 'unsupported'
export function reminderDelivery(wanted: boolean): ReminderDelivery {
  if (!canNotify()) return 'unsupported'
  if (!wanted) return 'off'
  return Notification.permission === 'granted' ? 'on' : Notification.permission === 'denied' ? 'refused' : 'askHere'
}

export async function ensurePermission(): Promise<boolean> {
  if (!canNotify()) return false
  if (Notification.permission === 'granted') return true
  if (Notification.permission === 'denied') return false
  return (await Notification.requestPermission()) === 'granted'
}

function firedOn(date: string, id: string): boolean {
  try {
    const map = JSON.parse(localStorage.getItem(FIRED_KEY) ?? '{}') as Record<string, string>
    return map[id] === date
  } catch {
    return false
  }
}

function markFired(date: string, id: string): void {
  try {
    const map = JSON.parse(localStorage.getItem(FIRED_KEY) ?? '{}') as Record<string, string>
    /* keep the map small: only today's entries survive */
    const next: Record<string, string> = {}
    for (const [k, v] of Object.entries(map)) if (v === date) next[k] = v
    next[id] = date
    localStorage.setItem(FIRED_KEY, JSON.stringify(next))
  } catch {
    /* noop */
  }
}

export function startReminderLoop(
  getState: () => { data: AppData; food: ReminderFoods & { ready: boolean }; language: IntroLanguage; t: (text: string) => string },
): () => void {
  const check = (): void => {
    const { data, food, language, t } = getState()
    // Until the meals are loaded, nobody knows what is already logged.
    if (!food.ready || reminderDelivery(data.settings?.notifications_on ?? false) !== 'on') return
    const { date, minute: now } = zonedClock(new Date(), timeZoneFromSettings(data.settings))
    for (const { key, minute, title, body } of openReminders(data, food, date, language, t)) {
      if (now < minute || now >= minute + 2 || firedOn(date, key)) continue
      markFired(date, key)
      const ring = (says: string | { title: string; text: string } | null) => {
        if (says) new Notification(typeof says === 'string' ? title : says.title, { body: typeof says === 'string' ? says : says.text, tag: key })
      }, says = body()
      // Only a dish of the plan has to be read first.
      if (typeof says === 'string') ring(says)
      else void Promise.resolve(says).then(ring, () => undefined)
    }
  }
  const id = window.setInterval(check, 30_000)
  check()
  return () => window.clearInterval(id)
}
