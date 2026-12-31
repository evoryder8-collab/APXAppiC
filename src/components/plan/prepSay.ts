import { shortName } from '../../lib/cookbook/cookSay.ts'
import { mayEat } from '../../lib/cookbook/eater.ts'
import { along, goodUntil, keeps, notFor, state, type RunsLow } from '../../lib/cookbook/prep.ts'
import { midSentence } from '../../lib/cookbook/reasons.ts'
import type { Allergen, Batch, Cookbook, CookbookDish, CookbookWords, MealPlan } from '../../lib/cookbook/types.ts'
import type { IntroLanguage } from '../../lib/introLanguage.ts'
import { dishName, listed, weekday } from './dayWords.ts'
import { FLOW_WORDS } from './flowWords.ts'
import { ME, mineOf } from './prepView.ts'
import { PREP_WORDS } from './prepWords.ts'

/** Sentences about the boxes that depend on what is in them. The same as in PrepSay.swift. */

/** When the last box is eaten. Nothing for a pot with something the person leaves out by now, because nobody eats its boxes up. */
export function runsOut({ batch, left }: Pick<RunsLow, 'batch' | 'left'>, until: string | undefined, plan: MealPlan, book: Cookbook, language: IntroLanguage): string | undefined {
  const words = PREP_WORDS[language]
  if (notFor(batch, plan, book).length) return undefined
  return until ? words.out(weekday(until, language)) : left ? undefined : words.outNow
}

/** Boxes no meal is left for, of a dish that cannot wait in the freezer. `days` says which box is for which day. */
export function leftOver(batch: Batch, days: ReadonlyMap<string, string>, today: string, plan: MealPlan, book: Cookbook, language: IntroLanguage): string | undefined {
  if (keeps({ id: batch.dish, foods: batch.portions[ME] ?? [] }, book).freezes || notFor(batch, plan, book).length) return undefined
  const boxes = mineOf(batch).filter((box) => !box.gone && !days.has(box.id) && state(box, batch, today, book) !== 'old')
  const [until] = boxes.map((box) => goodUntil(box, batch, book)).sort()
  return until && PREP_WORDS[language].leftOver(boxes.flatMap((box) => along({ batch, box })).filter(({ box }) => !box.gone).length, weekday(until, language))
}

/** Where a pot went that nobody has cooked yet, when it holds what the person leaves out by now. */
export function potGone(pot: Batch, plan: MealPlan, book: Cookbook, names: CookbookWords, language: IntroLanguage): string | undefined {
  const left = notFor(pot, plan, book), flow = FLOW_WORDS[language], { diet } = plan.answers
  if (!left.length) return undefined
  const isAllergen = (key: string): key is Allergen => key in flow.hides, holds = left.filter(isAllergen).map((key) => flow.hides[key][0].toLocaleLowerCase(language))
  // A diet is no food. Then it is what they do not eat of it.
  const other = holds.length ? [] : (pot.portions[ME] ?? []).filter((food) => !mayEat({ id: 'own:', foods: [food], contains: [] as string[] } as CookbookDish, { diet, leaveOut: [] }, new Set(), book))
    .map(([key]) => shortName(midSentence(names.foods[key] ?? key)))
  return PREP_WORDS[language].potGone(weekday(pot.day, language), listed(holds.length ? holds : other.length ? [...new Set(other)] : [dishName(pot.dish, plan, names, flow)], flow))
}
