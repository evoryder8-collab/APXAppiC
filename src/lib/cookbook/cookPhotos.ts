import type { CookCard, CookPage, CookPart } from './cook.ts'
import { inOrder } from './numbers.ts'
import type { Cookbook, CookbookDish } from './types.ts'

/** shared/cookbook/cook-photos.json: which photo shows which food in which state. */
export type CookPhotos = {
  /** Actions with one photo for every food, and those with one for the largest. */
  each: Record<string, string>; main: Record<string, string>
  dust: string[]; dough: string[]; aside: string[]
  photos: Record<string, string[]>
  tools: Record<string, string>
  checks: Record<string, Record<string, string>>
}
/** Files without their ending, below public: up to three for the card, and how the food looks when the clock calls. */
export type CardPhotos = { card: string[]; done?: string }

const FORMS: Record<string, string> = { cut: 'cut', slice: 'slice', chop: 'chop', shred: 'shred', grate: 'grate', shape: 'shape', mash: 'mash', hollow: 'hollow', halve: 'halve', crush: 'chop', knead: 'shape', roll_out: 'shape', fill: 'fill' }
const PLATE = ['side', 'top', 'dress', 'layer']
const ANIMALS = ['meat', 'fish', 'crustacean', 'mollusc']

/** The photos of every card. A wrong food is worse than none: whoever is not sure shows the tool. */
export function cookPhotos(page: CookPage, dish: CookbookDish, book: Cookbook, table: CookPhotos): CardPhotos[] {
  const { foods } = book, at = new Map(Object.entries(table.photos).flatMap(([photo, keys]) => keys.map((key): [string, string] => [key, photo])))
  const grams = new Map<string, number>(), form = new Map<string, string>(), isHeated = new Set<string>()
  for (const { parts } of page.cards) for (const part of parts) for (const [food, weight] of part.foods) if (weight !== undefined) grams.set(food, weight)
  const mass = (food: string) => (grams.get(food) ?? 0) * (foods[food]?.state === 'dry' ? 2.5 : 1)
  const largest = (of: string[]) => [...of].sort((a, b) => mass(b) - mass(a) || inOrder(a, b))
  const isPantry = (food: string) => table.aside.includes(food) || (food !== 'garlic' && ['taste', 'fat'].includes(foods[food]?.kind))
  const isFlesh = (food: string) => foods[food]?.state === 'raw' && ANIMALS.some((tag) => foods[food].tags.includes(tag))
  const inFolder = (photo: string) => `${photo.startsWith('tool-') ? 'meal' : 'cook'}-photos/${photo}`

  /** The food a photo of the whole pan is about. */
  const mainOf = (action: string, named: string[]) => ['fry_egg', 'scramble'].includes(action) && named.includes('egg') ? 'egg'
    : largest(named.some((each) => !isPantry(each)) ? named.filter((each) => !isPantry(each)) : named)[0]
  const shown = (action: string, named: string[]): string[] => {
    const alone = table.each[action]
    if (alone) return largest(named).flatMap((food) => at.get(`${alone}/${food}${isHeated.has(food) ? ':done' : ''}`) ?? [])
    const group = table.main[action], food = mainOf(action, named)
    if (!group || !food) return []
    // Meat in the pot is never left out of the picture, and a pie does not look like what is in it.
    if (!isFlesh(food) && named.some(isFlesh)) return []
    if (group === 'oven' && (named.some((each) => table.dough.includes(each))
      || (form.get(food) !== 'fill' && mass(food) < 0.7 * named.filter((each) => !isPantry(each)).reduce((all, each) => all + mass(each), 0)))) return []
    // Turned in flour, or on the heat before: such a food looks different, so nothing else will do.
    const must = ['whisk', 'coat'].includes(group) && named.some((each) => table.dust.includes(each)) ? 'flour' : ['mash', 'coat', 'whisk'].includes(group) && isHeated.has(food) ? 'done' : undefined
    return [must ? at.get(`${group}/${food}:${must}`) : at.get(`${group}/${food}:${form.get(food)}`) ?? at.get(`${group}/${food}`)].flatMap((photo) => photo ?? [])
  }
  /** How it looks when the clock calls. */
  const doneAs = (look: string, { action, foods: own }: CookPart): string | undefined => {
    const named = own.map(([food]) => food), checks = table.checks[look] ?? {}
    // Chicken that only simmers on in the pot is not named, and still it is the one to look at.
    for (const food of [...largest(named), ...look === 'no_pink' ? largest([...grams.keys()]) : []]) {
      const photo = checks[`${food}:${form.get(food)}`] ?? checks[food]
      if (photo) return photo
    }
    return shown(action, named)[0]
  }
  const isOwn = dish.photo && !dish.instead && !dish.off?.length && dish.foods.every(([food]) => grams.has(food))
  return page.cards.map(({ parts, start }: CookCard, card): CardPhotos => {
    const all = parts.flatMap(({ action, foods: named }) => shown(action, named.map(([food]) => food)))
    const { action } = parts.at(-1)!, isLast = isOwn && card === page.cards.length - 1 && PLATE.includes(action)
    const isBaked = page.cards.slice(card).some((each) => each.start?.place === 'oven')
    const tool = ['fill', 'layer'].includes(action) && !isBaked ? table.tools.top : table.tools[action]
    const photos = [...new Set(all)].slice(0, 3), done = start?.calls.length && start.look ? doneAs(start.look, parts.at(-1)!) ?? '' : ''
    for (const { action, foods: named } of parts) for (const [food] of named) {
      if (FORMS[action]) form.set(food, FORMS[action])
      if (start && !action.endsWith('_on') && (start.place !== 'stand' || action.startsWith('pour_over'))) isHeated.add(food)
    }
    return { card: isLast ? [`meal-photos/${dish.photo}`] : photos.length ? photos.map(inFolder) : [inFolder(tool)], ...(done && { done: inFolder(done) }) }
  })
}
