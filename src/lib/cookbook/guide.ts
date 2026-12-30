import topics from '../../../shared/guide/topics.json' with { type: 'json' }
import type { IntroLanguage } from '../introLanguage.ts'
import { dayGoal, goalOf } from './goal.ts'
import type { AdvantageTip, GuideWords } from './load.ts'
import type { KnownFacts } from './facts.ts'

/** What the app does by itself and why, one page for each thing. */

export type GuideTopic = { id: string; chapter: string; title: string; text: string; example: string }
/** The page that opens the fifteen tips. */
export const ADVANTAGE = 'unfair_advantage'

/** Pages about something only the iPhone has stay out. */
export const guideTopics = (guide: GuideWords): GuideTopic[] =>
  topics.filter((each) => !('only' in each) && guide.topics[each.id]).map(({ id, chapter }) => ({ id, chapter, ...guide.topics[id] }))

/** The person's own day and dinner, for the examples. */
export function ownNumbers(known: KnownFacts | null, language: IntroLanguage): Record<string, string> {
  if (!known) return {}
  const say = (value: number) => new Intl.NumberFormat(language === 'en' ? 'en-GB' : language).format(Math.round(value))
  const { today, facts } = known, day = dayGoal(today, facts), dinner = facts.meals.some(({ meal }) => meal === 'dinner') && goalOf(today, 'dinner', facts)
  return { kcal: say(day.kcal), protein: say(day.protein), ...(dinner && { mealKcal: say(dinner.kcal), mealProtein: say(dinner.protein) }) }
}

/** Null when a number is not known, so nobody ever reads a brace. */
export function filled(text: string, values: Record<string, string>): string | null {
  const full = text.replace(/\{(\w+)\}/g, (brace, key) => values[key] ?? brace)
  return full.includes('{') ? null : full
}

/** Upper and lower case, and the accents a person leaves out while typing, do not matter. */
const plain = (text: string) => text.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()

/** Every word stands in the title or the text. What has it in the title comes first. */
export function searchGuide(query: string, pages: readonly GuideTopic[], tips: readonly AdvantageTip[]): { topics: GuideTopic[]; tips: AdvantageTip[] } {
  const words = plain(query).split(/\s+/).filter(Boolean), has = (text: string) => words.length > 0 && words.every((word) => plain(text).includes(word))
  const found = pages.filter(({ title, text }) => has(`${title} ${text}`))
  return { topics: [...found.filter(({ title }) => has(title)), ...found.filter(({ title }) => !has(title))], tips: tips.filter((tip) => has(`${tip.name} ${tip.hook} ${tip.text} ${tip.do}`)) }
}

/** Pages that came with an update since the person last opened the guide. Before the first visit nothing is new. */
export const newTopics = (saved: string | null, pages: readonly GuideTopic[]): Set<string> => {
  const known = saved?.split(' ')
  return new Set(known ? pages.map(({ id }) => id).filter((id) => !known.includes(id)) : [])
}
