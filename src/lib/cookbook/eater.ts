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
const SAVOURY_SIDES = ['edamame', 'tofu_smoked']

export const isPure = (dish: CookbookDish, book: Foods): boolean =>
  !dish.raw && dish.foods.every(([key]) => book.foods[key]?.pure)

/** `other` stands wherever one of these foods stood, with the same grams, and the dish remembers it for its steps. */
function withFood(dish: CookbookDish, gone: readonly string[], other: string): CookbookDish {
  const foods: CookbookDish['foods'] = [], instead = { ...dish.instead }
  for (const [key, grams] of dish.foods) {
    const now = gone.includes(key) ? other : key, same = foods.find(([each]) => each === now)
    if (now !== key) instead[key] = now
    if (same) same[1] += grams
    else foods.push([now, grams])
  }
  return { ...dish, foods, ...(Object.keys(instead).length && { instead }) }
}

/** The dish as this person gets it: without the marinade of bought chicken, and with olive oil when Pure is one of the kitchens. */
export function dishFor(dish: CookbookDish, answers: Eats & Pick<PlanAnswers, 'kitchens'>, book: Foods): CookbookDish {
  let mine = dish
  const breast = PLAIN_BREAST.find((key) => book.foods[key])
  if (breast && answers.leaveOut.some((each) => IN_THE_MARINADE.includes(each)) && dish.foods.some(([key]) => BOUGHT_CHICKEN.includes(key))) {
    mine = withFood(dish, BOUGHT_CHICKEN, breast)
    const still = new Set([...mine.foods.flatMap(([key]) => book.foods[key]?.tags ?? []), ...STAYS[dish.id] ?? []])
    mine.contains = dish.contains.filter((each) => still.has(each) || !IN_THE_MARINADE.includes(each as Allergen))
  }
  if (answers.kitchens.includes('pure')) {
    const pure = withFood(mine, REFINED_OILS, 'olive_oil')
    if (isPure(pure, book)) mine = pure
  }
  return mine
}

/** The plain food `dishFor` put in the place of bought chicken. */
export const plainChicken = (dish: CookbookDish | undefined): string | undefined =>
  BOUGHT_CHICKEN.map((key) => dish?.instead?.[key]).find((food) => food)

/** Whether something with these allergens is left out. Many people who react to peanut react to lupin too. */
export const isLeftOut = (leaveOut: readonly Allergen[], holds: readonly string[]): boolean =>
  leaveOut.some((each) => holds.includes(each)) || (leaveOut.includes('peanut') && holds.includes('lupin'))

function eats(food: CookbookFood, { diet, leaveOut }: Eats): boolean {
  const has = (...tags: string[]) => tags.some((tag) => food.tags.includes(tag))
  if (isLeftOut(leaveOut, food.tags)) return false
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
  if (isLeftOut(answers.leaveOut, dish.contains)) return false
  // The label also covers what the usual recipe or the shop version holds. A person's own recipe has none.
  const own = dish.id.startsWith('own:')
  if (!own && answers.diet === 'vegan' && dish.diet !== 'vegan') return false
  if (!own && answers.diet === 'vegetarian' && !dish.diet) return false
  return dish.foods.every(([key]) => {
    const food = book.foods[key]
    return food && eats(food, answers) && !isHidden(key, hidden, book)
  })
}

/** A hot pan or the oven does what a grill does. */
export const canCook = (dish: CookbookDish, { appliances }: Pick<PlanAnswers, 'appliances'>): boolean =>
  (dish.needs ?? []).every((each) => appliances.includes(each) || (each === 'grill' && (appliances.includes('hob') || appliances.includes('oven'))))

/** What may lie next to a dish: things of its kitchen that need no cooking, only pure ones next to a Pure dish, no rice next to
 * a breakfast or a snack, and only fruit, nuts and yoghurt next to a sweet one. */
export function sidesFor(dish: CookbookDish, answers: Eats & Pick<PlanAnswers, 'kitchens'>, hidden: ReadonlySet<string>, book: Cookbook): string[] {
  const pure = answers.kitchens.includes('pure') && isPure(dish, book), light = dish.meal === 'breakfast' || dish.meal === 'snack'
  // A person's own recipe has no kitchen: it takes what the first one they chose puts next to a dish.
  const kitchen = pure ? 'pure' : dish.kitchen === 'own' ? answers.kitchens[0] : dish.kitchen
  return (book.kitchens.find((each) => each.id === kitchen)?.sides ?? []).filter((key) => {
    const food = book.foods[key]
    if (!food || !eats(food, answers) || isHidden(key, hidden, book) || (pure && !food.pure) || dish.instead?.[key] || dish.off?.includes(key)) return false
    if (light && food.family === 'rice') return false
    return dish.mood !== 'sweet' || (food.kind !== 'starch' && !SAVOURY_SIDES.includes(key))
  })
}

/** A dish keeps two days, one with rice, and nothing that is eaten raw keeps at all. */
export function keeps(dish: CookbookDish, book: Foods): number {
  if (dish.raw || dish.serves < 2 || dish.stop === 0) return 0
  return dish.foods.some(([key]) => book.foods[key]?.family === 'rice') ? 1 : 2
}
