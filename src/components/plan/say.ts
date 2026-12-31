import type { IntroLanguage } from '../../lib/introLanguage.ts'
import { measure } from '../../lib/cookbook/plate.ts'
import { midSentence } from '../../lib/cookbook/reasons.ts'
import type { Serving } from '../../lib/cookbook/serving.ts'
import { simpleChoice, simpleName } from '../../lib/cookbook/simple.ts'
import type { CookbookDish, CookbookFood, CookbookStep, CookbookWords, Stop } from '../../lib/cookbook/types.ts'
import type { Eats, PlateWords } from './words.ts'

/** Turns what the engine worked out into the sentences a person reads. */

const NUMBER: Record<IntroLanguage, string> = { en: 'en-GB', ro: 'ro-RO', th: 'th-TH' }
/** Half a gram counts for salt and spices. The engine weighs a pinch below that in tenths, so nothing on a plate has 0 g. */
export const amount = (grams: number, language: IntroLanguage): string => {
  const parts = grams < 0.5 ? 10 : grams < 10 ? 2 : 1
  return new Intl.NumberFormat(NUMBER[language], { maximumFractionDigits: 1 }).format(Math.round(grams * parts) / parts)
}

const PART: Record<number, string> = { 0: '', 0.25: '¼', 0.5: '½', 0.75: '¾' }
export const pieces = (count: number): string => `${Math.floor(count) || ''}${PART[count % 1]}`

export const capital = (text: string, language: IntroLanguage): string => text.slice(0, 1).toLocaleUpperCase(language) + text.slice(1)

/** What a dish is called, wherever it stands. The name of a simple plate is put together from what is on it. */
export const dishTitle = ({ id, own }: Pick<CookbookDish, 'id' | 'own'>, names: CookbookWords): string => simpleName(id, names) ?? names.dishes[id] ?? own ?? id

/** "Rice", and "roast peppers" at the stop where they come from a jar. */
export const partName = (part: string, stop: Stop, { simple }: CookbookWords): string => simple?.parts[`${part}:${stop}`] ?? simple?.parts[part] ?? part

/** The name of a simple plate in two lines: what is on it, and how it is seasoned. The seasoning stands last in the languages of this site. */
export function simpleLines(id: string, names: CookbookWords, language: IntroLanguage): [plate: string, style: string] | null {
  const name = simpleName(id, names), style = name && names.simple!.styles[simpleChoice(id)!.kitchen]
  return style ? [name.slice(0, name.lastIndexOf(style)).replace(/[\s,]+$/, ''), capital(style, language)] : null
}

/** Breaks a line only between the facts, never inside of one. */
const listed = (parts: unknown[]): string => parts.filter((part) => typeof part === 'string' && part).map((part) => (part as string).replaceAll(' ', '\u00a0')).join(', ')

/** "2 eggs, 156 kcal": what a kitchen has instead of a scale, and how the food is weighed. */
export function describe(food: CookbookFood, grams: number, names: CookbookWords, words: PlateWords): string {
  const found = measure(food, grams), unit = found && names.units[found.unit]
  return listed([
    found && (found.unit === 'piece' || !unit ? words.about(pieces(found.count)) : `${pieces(found.count)} ${unit[found.count > 1 ? 1 : 0]}`),
    food.cooked && words.cooked(Math.round(grams * food.cooked / 5) * 5),
    food.state === 'raw' && food.kind !== 'veg' && words.raw,
    words.kcal(Math.round(food.kcal * grams / 100)),
  ])
}

/** "8 min of work, ready in 35 min, 42 g protein, 585 kcal". Without `totals` only the minutes. */
export const facts = (dish: CookbookDish, totals: { protein: number; kcal: number } | null, words: PlateWords): string => listed([
  words.work(words.time(dish.work), dish.serves), dish.wait > dish.work + 10 && words.ready(words.time(dish.wait)),
  totals && words.protein(Math.round(totals.protein)), totals && words.kcal(Math.round(totals.kcal)),
])

/** How the plate stands towards the goal. `fitted` is right after "Fit the rest". */
export function verdictLine({ goal, totals, hit, planned: { hand, way } }: Serving, eats: Eats, fitted: boolean, words: PlateWords): string {
  if (fitted) return hit ? words.closest : words.fitted
  if (hand?.length) return !hit ? words.still[eats] : totals.protein < goal.protein * 0.9 ? words.short : totals.kcal > goal.kcal ? words.tooMuch : words.tooLittle
  if (way === 'original') {
    const far = ([['protein', -1], ['fat', 1], ['carbs', 1], ['carbs', -1], ['fat', -1]] as const).find(([what, sign]) => (totals[what] - goal[what]) * sign > goal[what] * 0.1)
    return `${words.asItIs} ${!hit || !far ? words.fitsToo[eats] : words.apart(Math.round(Math.abs(totals[far[0]] - goal[far[0]])), far[0], far[1] > 0)}`
  }
  return hit === 2 ? words.far : hit ? words.close1 : words.right[eats]
}

/** What the food next to the dish is there for. */
export const bringsLine = (food: CookbookFood, words: PlateWords): string =>
  words.brings[food.protein * 4 > food.kcal * 0.25 ? 'protein' : food.fat * 9 > food.kcal * 0.6 ? 'fat' : 'carbs']

/** "Couscous, dry: cover with boiling water, lid on, 5 min". The number of `add_water` is millilitres, not minutes. */
export function stepLine([action, foods, minutes, degrees]: CookbookStep, nameOf: (key: string) => string, names: CookbookWords, words: PlateWords): string {
  const here = foods.map(nameOf), does = names.actions[action] ?? action
  return [here.length ? `${here.map((name, index) => index ? midSentence(name) : name).join(', ')}: ${midSentence(does)}` : does,
    minutes && (action === 'add_water' ? `${minutes}\u00a0ml` : words.time(minutes)), degrees && words.degrees(degrees)].filter(Boolean).join(', ')
}

export const sourceHost = (source: string | undefined): string | null => {
  try { return source ? new URL(source).host.replace(/^www\./, '') : null } catch { return null }
}
