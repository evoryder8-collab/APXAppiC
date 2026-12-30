import type { IntroLanguage } from '../introLanguage.ts'
import type { Cookbook, CookbookFood, CookbookWords } from './types.ts'

/** Finds a food of the cookbook by the words a person types, and reads the foods out of a recipe someone pasted. */

type Entry = {
  key: string
  /** The words before a comma or a bracket: "rice" of "Rice, dry". */
  core: string[]
  rest: string[]
  /** The "10" of "Greek yoghurt 10 %". */
  percent?: string
  state: CookbookFood['state']
  /** Dishes of the cookbook that use it. */
  uses: number
  /** What one person usually eats of it. */
  usual: number
}
export type RecipeLine = {
  text: string
  /** Missing when nothing in the cookbook goes by these words. */
  food?: string
  grams: number
  /** The line gave no amount this can weigh, so it is what people usually take. */
  isGuess: boolean
}

/** A recipe gives raw and dry weights unless it says otherwise. */
const STATES: CookbookFood['state'][] = ['raw', 'dry', 'ready', 'drained', 'cooked']
const WEIGHTS: Record<string, number> = { g: 1, kg: 1000, ml: 1, cl: 10, dl: 100, l: 1000, oz: 28.35, lb: 453.6 }
/** What a recipe writes besides the units of the cookbook. */
const SHORT: Record<string, string[]> = {
  g: ['g', 'gr', 'gram', 'grams', 'grame', 'กรัม'], kg: ['kg', 'kilo', 'kilogram', 'kilograme', 'กก', 'กิโลกรัม', 'กิโล'], ml: ['ml', 'มล', 'มิลลิลิตร'], cl: ['cl'], dl: ['dl'],
  l: ['l', 'liter', 'litre', 'litres', 'litru', 'litri', 'ลิตร'], oz: ['oz', 'ounce', 'ounces'], lb: ['lb', 'lbs', 'pound', 'pounds'],
  tablespoon: ['tbsp', 'tbs'], teaspoon: ['tsp'], tin: ['can', 'cans', 'cutie', 'cutii'], cup: ['cup', 'cups', 'cana', 'cani', 'ถ้วย'],
}
const PARTS: Record<string, number> = { '½': 0.5, '¼': 0.25, '¾': 0.75, '⅓': 0.33, '⅔': 0.67 }

const WATER = ['water', 'apa', 'น้ำ']

const fold = (text: string) => {
  const word = text.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
  return word === 'cepe' ? 'ceapa' : word // the one everyday plural that no rule finds
}
const percentIn = (text: string) => /(\d+(?:[.,]\d+)?)\s*%/.exec(text)?.[1].replace(',', '.')

/** The same word in one and many: tomato and tomatoes, ceapă and cepe. */
function isSame(a: string, b: string): boolean {
  if (a === b) return true
  const short = Math.min(a.length, b.length)
  let shared = 0
  while (shared < short && a[shared] === b[shared]) shared++
  // In a short word every letter counts: milk is not millet.
  return short >= 2 && Math.abs(a.length - b.length) <= 2 && shared >= (short < 5 ? short : short - 1)
}

export function foodFinder({ foods, dishes }: Pick<Cookbook, 'foods' | 'dishes'>, names: Pick<CookbookWords, 'foods' | 'units'>, language: IntroLanguage) {
  // Thai writes no spaces between its words.
  const cut = new Intl.Segmenter(language, { granularity: 'word' })
  const wordsOf = (text: string) => [...cut.segment(text)].map(({ segment }) => fold(segment)).filter((word) => /\p{L}/u.test(word) && (word.length > 1 || /[^\p{ASCII}]/u.test(word)))
  const unitOf = new Map([...Object.entries(names.units), ...Object.entries(SHORT)].flatMap(([unit, said]) => said.map((word) => [fold(word), unit] as const)))

  const tin = (names.units.tin ?? []).map(fold)

  const portions = new Map<string, number[]>()
  for (const dish of dishes) for (const [key, grams] of dish.foods) portions.set(key, [...portions.get(key) ?? [], grams])
  const entries = Object.entries(foods).map(([key, food]): Entry => {
    const name = names.foods[key] ?? key, end = name.search(/[,(]/), had = (portions.get(key) ?? []).sort((a, b) => a - b)
    return {
      key, core: wordsOf(end < 0 ? name : name.slice(0, end)), rest: end < 0 ? [] : wordsOf(name.slice(end)), percent: percentIn(name), state: food.state,
      uses: had.length, usual: had[had.length >> 1] ?? food.unitGrams ?? 50,
    }
  })
  /** What one person usually eats of it. */
  const usual = (key: string): number => entries.find((each) => each.key === key)?.usual ?? 100

  function search(query: string, limit = 6): string[] {
    const typed = wordsOf(query), starts = (word: string, start: string) => word.startsWith(start)
      // Thai has one form of a word, and อกไก่, the breast of a chicken, is one word there. ขนม, bread and cakes, only looks like milk.
      || (language === 'th' ? word.endsWith(start) && word !== 'ขนม' : isSame(word, start))
    if (!typed.length) return []
    return entries.filter(({ core, rest }) => typed.every((start) => [...core, ...rest].some((word) => starts(word, start))))
      .map(({ key, core, uses }) => ({ key, uses, place: core.length === typed.length && core.every((word, index) => isSame(word, typed[index])) ? 0 : core.some((word) => starts(word, typed[0])) ? 1 : 2 }))
      .sort((a, b) => a.place - b.place || b.uses - a.uses).slice(0, limit).map(({ key }) => key)
  }

  /** "1 ½", "1/2", "2-3" and "1,5" as numbers, the unit behind them, and the line without both. */
  function amountIn(line: string): { count?: number; unit?: string; word?: string; rest: string } {
    const text = line.replace(/(\d*)\s*([½¼¾⅓⅔])/g, (_, whole, part) => String(Number(whole) + PARTS[part]))
      .replace(/(\d+)\s+(\d+)\s*\/\s*(\d+)/, (_, whole, above, below) => String(Number(whole) + above / below))
    const found = /(\d+(?:[.,]\d+)?)(?:\s*\/\s*(\d+))?(?:\s*[-–]\s*(\d+(?:[.,]\d+)?))?\s*(\p{L}[\p{L}\p{M}]*)?\.?/u.exec(text)
    if (!found) return { rest: text }
    const number = (part: string | undefined) => Number(part?.replace(',', '.') ?? 0), [all, first, below, most, word = ''] = found
    let count = number(first) / (number(below) || 1)
    if (number(most) > count) count = (count + number(most)) / 2
    const unit = unitOf.get(fold(word))
    return { ...(count > 0 && { count }), unit, word, rest: text.replace(all, unit ? ' ' : ` ${word} `) }
  }

  function gramsOf(key: string, count: number, unit: string | undefined): number | undefined {
    const { unitGrams, unit: own, pack } = foods[key]
    if (unit && WEIGHTS[unit]) return count * WEIGHTS[unit]
    if (unit === 'cup') return undefined
    if (unit === 'pinch') return count * 0.4
    if (unit === 'tablespoon' || unit === 'teaspoon') {
      const spoon = own === 'tablespoon' ? unitGrams ?? 13 : own === 'teaspoon' ? (unitGrams ?? 4) * 3 : 13
      return count * (unit === 'tablespoon' ? spoon : spoon / 3)
    }
    if (unit === 'tin' && own !== 'tin') return pack && count * pack.grams
    // "½ lemon" is not half a spoon of juice.
    if (!unit && (own === 'tablespoon' || own === 'teaspoon' || own === 'pinch')) return undefined
    return unitGrams && count * unitGrams
  }

  /** The food whose whole name stands in the line, the longest first: "chopped spring onion" is spring onion. Without one, a food
   * that has every word of the line: "flour" is wheat flour. */
  function foodIn(line: string, unit: string | undefined): string | undefined {
    // "Onion, chopped as fine as the celery" is an onion.
    return foodNamed(line.split(/[,(]/)[0], line, unit) ?? foodNamed(line, line, unit)
  }

  function foodNamed(part: string, line: string, unit: string | undefined): string | undefined {
    const said = wordsOf(part), all = wordsOf(line), percent = percentIn(line), isSaid = (word: string) => said.some((each) => isSame(each, word))
    // Water is no tuna in water.
    if (!said.length || said.every((word) => WATER.includes(word))) return undefined
    const tinned = unit === 'tin' ? entries.filter(({ key, core }) => foods[key].unit === 'tin' && core.some(isSaid)
      && core.every((word) => word.length < 3 || isSaid(word) || tin.some((each) => word.startsWith(each)))) : []
    const whole = tinned.length ? tinned : entries.filter(({ core }) => core.length && core.every(isSaid)), exact = (words: string[]) => words.filter((word) => said.includes(word)).length
    if (!whole.length) {
      return entries.filter(({ core }) => said.every((word) => core.some((each) => isSame(each, word))))
        .sort((a, b) => exact(b.core) - exact(a.core) || b.uses - a.uses)[0]?.key
    }
    // How well a name fits, the first difference decides: the letters of the line it covers, what stands behind its comma, the words
    // to the letter ("salt" is no salami), and raw before cooked.
    const fit = ({ core, rest, percent: has, state, uses }: Entry) => {
      const more = rest.filter((word) => all.some((each) => isSame(each, word))).length
      return [said.filter((word) => core.some((each) => isSame(each, word))).join('').length, more, more - rest.length, Number(has === percent), exact(core), -STATES.indexOf(state), uses]
    }
    const best = whole.map((each) => ({ key: each.key, fit: fit(each) })).sort((a, b) => {
      const at = a.fit.findIndex((value, i) => value !== b.fit[i])
      return at < 0 ? 0 : b.fit[at] - a.fit[at]
    })
    return best[0].key
  }

  function read(text: string, serves: number): { title?: string; lines: RecipeLine[] } {
    let title: string | undefined
    const hasAmounts = /\d|[½¼¾⅓⅔]/.test(text)
    const lines = text.split(/\r?\n/).flatMap((raw, index): RecipeLine[] => {
      const line = raw.replace(/^[\s\-•*·–▢□]+/, '').replace(/^\d+[.)]\s+/, '').trim()
      // A heading, or a step of the method.
      if (!line || line.endsWith(':') || wordsOf(line).length > 9) return []
      const { count, unit, word, rest } = amountIn(line)
      if (!index && count === undefined && hasAmounts) { title = line; return [] }
      // "2 eggs": the unit is the food itself.
      const food = (unit === 'egg' || unit === 'tortilla') && foodIn(`${word} ${rest}`, unit) || foodIn(rest, unit)
      if (!food && (count === undefined || wordsOf(rest).every((each) => WATER.includes(each)))) return []
      const grams = food && count !== undefined ? gramsOf(food, count, unit) : undefined
      return [{ text: line, food, grams: Math.round(grams ?? (food ? usual(food) * Math.max(1, serves) : 0)), isGuess: grams === undefined }]
    })
    return { title, lines }
  }
  return { search, usual, read, amountIn }
}
export type FoodFinder = ReturnType<typeof foodFinder>
