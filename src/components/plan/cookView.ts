import { cookPage, type CookPage } from '../../lib/cookbook/cook.ts'
import { cookPhotos, type CardPhotos, type CookPhotos } from '../../lib/cookbook/cookPhotos.ts'
import { isOff, openCalls, type CookRun } from '../../lib/cookbook/cookRun.ts'
import type { Cooking } from '../../lib/cookbook/cookSteps.ts'
import { againOn } from '../../lib/cookbook/flow.ts'
import { inKitchen } from '../../lib/cookbook/tools.ts'
import type { Cookbook, CookbookDish, CookbookWords, MealPlan } from '../../lib/cookbook/types.ts'
import type { CookingMeal, CookMeal } from './cookStove.ts'

/** Everything the page shows of one dish, worked out again from what was stored. */
export type CookView = { dish: CookbookDish; book: Cookbook; names: CookbookWords; page: CookPage; photos: CardPhotos[] }

/** Null for a dish this cookbook does not have, or no longer has steps for. */
export function cookView({ pot, appliances, others, learned }: Pick<CookingMeal, 'pot' | 'appliances' | 'others' | 'learned'>, kit: { book: Cookbook; names: CookbookWords }, { cooking, photos }: { cooking: Cooking; photos: CookPhotos }): CookView | null {
  const added = Object.entries(others ?? {}), found = kit.book.dishes.find(({ id }) => id === pot.dish)
  if (!found) return null
  const book = added.length ? { ...kit.book, foods: { ...kit.book.foods, ...Object.fromEntries(added.map(([key, { food }]) => [key, food])) } } : kit.book
  const names = added.length ? { ...kit.names, foods: { ...kit.names.foods, ...Object.fromEntries(added.map(([key, { name }]) => [key, name])) } } : kit.names
  const dish = inKitchen(found, { appliances }, book), page = cookPage(dish, pot, book, cooking, learned)
  return page.cards.length ? { dish, book, names, page, photos: cookPhotos(page, dish, book, photos) } : null
}

/** What the plan warms up again a day or two later goes into the pot today. */
export function wholePot(meal: CookMeal, plan: MealPlan | null): CookMeal {
  const again = plan?.days[meal.day]?.[meal.meal]?.dish === meal.pot.dish && againOn(plan, meal)
  if (!again) return meal
  const { foods, sides = [] } = plan.days[again.day][again.meal]!, all = new Map(meal.pot.foods)
  for (const [food, grams] of foods) all.set(food, (all.get(food) ?? 0) + grams)
  return { ...meal, again: { ...again, today: meal.pot }, pot: { ...meal.pot, foods: [...all], sides: [...new Set([...meal.pot.sides ?? [], ...sides])] } }
}

/** Whether a card still waits for the call that opens it. */
export function isWaiting(page: CookPage, run: CookRun, card: number): boolean {
  const { waits } = page.cards[card]
  if (waits === undefined || run[card]) return false
  if (!run[waits]) return true
  const opens = page.cards[waits].start!.calls.findIndex((each) => each.card === card)
  return opens < 0 ? !isOff(page, run, waits) : openCalls(page, run).some((each) => each.card === waits && each.call === opens)
}

/** Where the hands go on, from this card downwards. After the last card comes the plate. Null while only the stove works. */
export function goesOnAt(page: CookPage, run: CookRun, from: number): number | null {
  const next = page.cards.findIndex((_, card) => card >= from && !run[card] && !isWaiting(page, run, card))
  if (next >= 0) return next
  return openCalls(page, run).length || page.cards.some((_, card) => isWaiting(page, run, card)) ? null : page.cards.length
}
