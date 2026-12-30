import type { IntroLanguage } from '../introLanguage.ts'
import type { GuideWords } from './load.ts'
import type { CookbookWords, PlanReason } from './types.ts'

/** "½ tin of chickpeas is still open." The sentence of the guide for something the plan did by itself, and the page behind it.
 * `amount` is what a kitchen says in place of the grams. */
export function reasonLine(reason: PlanReason, { topics }: GuideWords, words: CookbookWords, language: IntroLanguage, amount?: string): { topic: string; text: string } | null {
  const name = reason.kind === 'training_day' ? `${reason.kind}.${reason.part}` : reason.kind
  const [topic, page] = Object.entries(topics).find(([, { moments }]) => moments?.[name]) ?? []
  if (!topic || !page) return null // a reason from a newer app
  const values: Record<string, string> = {
    ...('food' in reason && { food: midSentence(words.foods[reason.food] ?? reason.food) }),
    ...('grams' in reason && { amount: amount ?? `${new Intl.NumberFormat(language).format(reason.grams)} ${language === 'th' ? 'ก.' : 'g'}` }),
    ...('kitchen' in reason && { kitchen: words.kitchens[reason.kitchen] ?? reason.kitchen }),
    ...('day' in reason && { day: weekday(reason.day, language) }),
    ...('minutes' in reason && { hours: new Intl.NumberFormat(language, { maximumFractionDigits: 1 }).format(reason.minutes / 60) }),
  }
  const text = page.moments![name].replace(/\{(\w+)\}/g, (_, key) => values[key] ?? '')
  return { topic, text: text[0].toLocaleUpperCase(language) + text.slice(1) }
}

const weekday = (day: string, language: IntroLanguage): string =>
  new Intl.DateTimeFormat(language === 'th' ? 'th-TH' : language === 'ro' ? 'ro-RO' : 'en-GB', { weekday: 'long', timeZone: 'UTC' }).format(new Date(`${day}T00:00:00Z`))

/** Names of foods start with a capital. Inside a sentence only those of a place keep it. */
const OF_A_PLACE = /^(Greek|Swiss|Swedish|Thai|Japanese|Korean|Turkish|Persian|Cheddar|Gouda|Emmental|Gruyère|Parmesan|Manchego)\b/
export const midSentence = (name: string): string => OF_A_PLACE.test(name) ? name : name.slice(0, 1).toLocaleLowerCase() + name.slice(1)
