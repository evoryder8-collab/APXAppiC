import type { Allergen, Cookbook, CookbookDish, CookbookFood, PlanAnswers } from './types'

/** What a person may be offered. An unknown food counts as "contains it" and is never offered. */

type Eats = Pick<PlanAnswers, 'diet' | 'leaveOut'>
type Foods = Pick<Cookbook, 'foods'>

const BOUGHT_CHICKEN = ['rot_breast', 'rot_thigh', 'rotisserie_all', 'chicken_shop']
const IN_THE_MARINADE: readonly Allergen[] = ['gluten', 'milk', 'soy', 'mustard', 'celery']
/** Cooked breast without a marinade, the first one the cookbook has. */
const PLAIN_BREAST = ['chicken_breast_cooked', 'turkey_roast']
/** Here the usual recipe holds these itself, so they stay when the bought chicken goes. */
const STAYS: Record<string, readonly string[]> = {
  'peruvian-0': ['gluten', 'soy', 'celery', 'mustard'],
  WA132: ['celery'],
}
/** On a Pure plate olive oil takes the place of the refined seed oils. */
const REFINED_OILS = ['oil', 'sunflower_oil']

export const isPure = (dish: CookbookDish, book: Foods): boolean =>
  !dish.raw && dish.foods.every(([key]) => book.foods[key]?.pure)

function withFoods(dish: CookbookDish, change: (key: string) => string): CookbookDish {
  const foods: CookbookDish['foods'] = []
  for (const [key, grams] of dish.foods) {
    const now = change(key), same = foods.find(([each]) => each === now)
    if (same) same[1] += grams
    else foods.push([now, grams])
  }
  return { ...dish, foods }
}

/** The dish as this person gets it: without the marinade of bought chicken, and with olive oil when Pure is one of the kitchens. */
export function dishFor(dish: CookbookDish, answers: Eats & Pick<PlanAnswers, 'kitchens'>, book: Foods): CookbookDish {
  let mine = dish
  const breast = PLAIN_BREAST.find((key) => book.foods[key])
  if (breast && answers.leaveOut.some((each) => IN_THE_MARINADE.includes(each)) && dish.foods.some(([key]) => BOUGHT_CHICKEN.includes(key))) {
    mine = withFoods(dish, (key) => BOUGHT_CHICKEN.includes(key) ? breast : key)
    const still = new Set([...mine.foods.flatMap(([key]) => book.foods[key]?.tags ?? []), ...STAYS[dish.id] ?? []])
    mine.contains = dish.contains.filter((each) => still.has(each) || !IN_THE_MARINADE.includes(each as Allergen))
  }
  if (answers.kitchens.includes('pure')) {
    const pure = withFoods(mine, (key) => REFINED_OILS.includes(key) ? 'olive_oil' : key)
    if (isPure(pure, book)) mine = pure
  }
  return mine
}

function eats(food: CookbookFood, { diet, leaveOut }: Eats): boolean {
  const has = (...tags: string[]) => tags.some((tag) => food.tags.includes(tag))
  if (leaveOut.some((each) => has(each))) return false
  if (diet === 'no_pork') return !has('pork')
  if (diet === 'everything') return true
  if (has('meat', 'beef', 'pork')) return false
  if (diet === 'pescatarian') return true
  if (has('fish', 'crustacean', 'mollusc')) return false
  return diet === 'vegetarian' || !(food.animal || has('milk', 'egg', 'honey'))
}

const isHidden = (key: string, hidden: ReadonlySet<string>, book: Foods): boolean =>
  hidden.has(key) || hidden.has(book.foods[key]?.id)

/** Diet, allergens and the foods the person hid, for a dish that went through `dishFor`. */
export function mayEat(dish: CookbookDish, answers: Eats, hidden: ReadonlySet<string>, book: Foods): boolean {
  if (answers.leaveOut.some((each) => dish.contains.includes(each))) return false
  // The label also covers what the usual recipe or the shop version holds. A person's own recipe has none.
  const own = dish.id.startsWith('own:')
  if (!own && answers.diet === 'vegan' && dish.diet !== 'vegan') return false
  if (!own && answers.diet === 'vegetarian' && !dish.diet) return false
  return dish.foods.every(([key]) => {
    const food = book.foods[key]
    return food && eats(food, answers) && !isHidden(key, hidden, book)
  })
}

export const canCook = (dish: CookbookDish, answers: Pick<PlanAnswers, 'kitchen'>): boolean =>
  (dish.needs ?? []).every((each) => answers.kitchen.includes(each))

/** What may lie next to a dish of this kitchen. Next to a Pure dish everything is pure. */
export function sidesFor(kitchen: string, answers: Eats & Pick<PlanAnswers, 'kitchens'>, hidden: ReadonlySet<string>, book: Cookbook): string[] {
  const pure = kitchen === 'pure' || answers.kitchens[0] === 'pure'
  return (book.kitchens.find((each) => each.id === kitchen)?.sides ?? []).filter((key) => {
    const food = book.foods[key]
    return food && eats(food, answers) && !isHidden(key, hidden, book) && (!pure || food.pure)
  })
}
