import type { PlanFacts } from '../../lib/cookbook/goal.ts'
import { evening } from '../../lib/cookbook/prep.ts'
import type { Cookbook, CookbookWords, MealPlan } from '../../lib/cookbook/types.ts'
import type { IntroLanguage } from '../../lib/introLanguage.ts'
import { dishName, listed, weekday } from './dayWords.ts'
import { FLOW_WORDS } from './flowWords.ts'
import { runsOut } from './prepSay.ts'
import { boxCards } from './prepView.ts'
import { PREP_WORDS } from './prepWords.ts'

/** The one message of an evening: take tomorrow's box out, freeze what nobody will eat in time, or cook again. When more than one is
 * due they stand in the same message, the box first. `skip` are the pots nobody wants again. */
export function eveningSays(plan: MealPlan, today: string, facts: PlanFacts, { book, names }: { book: Cookbook; names: CookbookWords }, language: IntroLanguage, skip: readonly string[] = []): { title: string; text: string } | null {
  const { thaw, freeze, again } = evening(plan, today, facts, book), low = again.find(({ batch }) => !skip.includes(batch.id)), words = PREP_WORDS[language], flow = FLOW_WORDS[language]
  const says: { title: string; text: string }[] = [], cards = boxCards(plan, today, facts, book), stop = language === 'th' ? '' : '.'
  if (thaw.length) {
    const dishes = [...new Set(thaw.map(({ batch }) => dishName(batch.dish, plan, names, flow)))], { until, fridge, freezer, meal } = cards.find(({ meal }) => meal === thaw[0].batch.meal)!
    says.push({ title: words.takeOut(listed(dishes, flow)), text: [words.takeOutNow, !low && until && words.still(words.meals[meal](fridge + freezer), weekday(until, language))].filter(Boolean).join(' ') })
  }
  if (freeze.length) says.push({ title: words.late(freeze.length), text: words.freezeNow(freeze.length) })
  if (low) {
    says.push({ title: words.again.tomorrow, text: runsOut(low, cards.find(({ meal }) => meal === low.meal)?.until, plan, book, language) ?? '' })
  }
  const [first, ...more] = says
  return first ? { title: first.title, text: [first.text, ...more.map(({ title, text }) => `${title}${title.endsWith('?') ? '' : stop} ${text}`)].join(' ').trim() } : null
}
