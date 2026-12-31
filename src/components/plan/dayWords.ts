import type { Cookbook, CookbookWords, MealPlan } from '../../lib/cookbook/types.ts'
import type { IntroLanguage } from '../../lib/introLanguage.ts'
import { addDays } from '../../lib/cookbook/numbers.ts'
import { measure } from '../../lib/cookbook/plate.ts'
import { midSentence } from '../../lib/cookbook/reasons.ts'
import type { ShoppingItem } from '../../lib/cookbook/shopping.ts'
import { simpleName } from '../../lib/cookbook/simple.ts'
import type { FlowWords } from './flowWords.ts'
import { amount, pieces } from './say.ts'
import type { PlateWords } from './words.ts'

/** Days, numbers and amounts as the person's language writes them. */

const LOCALE: Record<IntroLanguage, string> = { en: 'en-GB', ro: 'ro-RO', th: 'th-TH-u-ca-gregory' }
const NO_BREAK = '\u00a0'

export const weekday = (day: string, language: IntroLanguage, style: 'long' | 'short' = 'long'): string =>
  new Intl.DateTimeFormat(LOCALE[language], { weekday: style, timeZone: 'UTC' }).format(new Date(`${day}T00:00:00Z`))

/** "Today", "Tomorrow", or the weekday as it stands at the start of a line. */
export function dayName(day: string, today: string, language: IntroLanguage, words: FlowWords): string {
  if (day === today) return words.today
  if (day === addDays(today, 1)) return words.tomorrow
  const name = weekday(day, language)
  return name[0].toLocaleUpperCase(language) + name.slice(1)
}

/** "5 April" */
export const dayOfMonth = (day: string, language: IntroLanguage): string =>
  new Intl.DateTimeFormat(LOCALE[language], { day: 'numeric', month: 'long', timeZone: 'UTC' }).format(new Date(`${day}T00:00:00Z`))

/** "2,150" */
export const count = (value: number, language: IntroLanguage): string => new Intl.NumberFormat(LOCALE[language]).format(Math.round(value))

export const listed = (names: readonly string[], words: FlowWords): string =>
  names.length < 2 ? names.join('') : `${names.slice(0, -1).join(words.join)}${words.and}${names.at(-1)}`

export const dishName = (id: string, plan: MealPlan, names: CookbookWords, words: FlowWords): string =>
  simpleName(id, names) ?? names.dishes[id] ?? plan.recipes.find((each) => `own:${each.id}` === id)?.name ?? (id.startsWith('own:') ? words.recipe.one : words.newerDish)

/** Names as they stand inside a sentence: "chickpeas and tofu". */
export const foodList = (keys: readonly string[], names: CookbookWords, words: FlowWords): string =>
  listed(keys.map((key) => midSentence(names.foods[key] ?? key)), words)

/** "½ tin" or "2 eggs", and grams where a kitchen has to weigh. */
export function kitchenAmount(key: string, grams: number, book: Cookbook, names: CookbookWords, language: IntroLanguage, words: PlateWords): string {
  const food = book.foods[key], found = food && measure(food, grams), unit = found && names.units[found.unit]
  if (!found) return `${amount(grams, language)}${NO_BREAK}${words.gram}`
  return found.unit === 'piece' || !unit ? words.about(pieces(found.count)) : `${pieces(found.count)}${NO_BREAK}${unit[found.count > 1 ? 1 : 0]}`
}

/** What goes into the basket: "2 tins", "2 × 450 g", "600 g". */
export function basket({ food: key, buy, packs }: ShoppingItem, book: Cookbook, names: CookbookWords, language: IntroLanguage, words: PlateWords): string {
  const food = book.foods[key]
  if (!packs || !food?.pack || food.unitGrams === food.pack.grams) {
    // The kitchen uses three quarters of a pepper, the shop sells a whole one.
    const piece = food?.unit === 'piece' || food?.unit === 'clove' ? food.unitGrams : undefined
    return kitchenAmount(key, piece ? Math.ceil(buy / piece - 1e-9) * piece : buy, book, names, language, words)
  }
  const one = `${amount(food.pack.grams, language)}${NO_BREAK}${words.gram}`
  return packs > 1 ? `${packs}${NO_BREAK}×${NO_BREAK}${one}` : one
}

/** "8 min, 585 kcal, 42 g protein". It breaks between the numbers, never inside of one. */
export const figures = (minutes: number | undefined, { kcal, protein }: { kcal: number; protein: number }, words: PlateWords): string =>
  [minutes !== undefined && words.time(minutes), words.kcal(Math.round(kcal)), words.protein(Math.round(protein))]
    .filter((each) => each !== false).map((each) => each.replaceAll(' ', NO_BREAK)).join(', ')
