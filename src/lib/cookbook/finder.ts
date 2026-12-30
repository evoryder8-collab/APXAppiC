import type { IntroLanguage } from '../introLanguage.ts'
import type { Cookbook, CookbookFood, CookbookWords } from './types.ts'

/** Finds a food of the cookbook by the words a person types, and reads the foods out of a recipe someone pasted. Which words count
 * how in a language stands under `recipe` in names/<lang>.json, see "Read a recipe" in docs/MEAL-PLAN.md. */

type Entry = {
  key: string
  /** What the food is called: "tinned tuna" of "Tinned tuna in water, only salt added". */
  core: string[]
  /** What it lies in or comes with, "water", and what stands behind a comma or in a bracket. */
  link: string[]
  rest: string[]
  /** The "10" of "Greek yoghurt 10 %". */
  percent?: string
  state: CookbookFood['state']
  /** As the cookbook calls it, or what else people call it. */
  isName: boolean
  /** Dishes of the cookbook that use it. */
  uses: number
  /** What one person usually eats of it. */
  usual: number
}
export type RecipeLine = {
  text: string
  /** Missing when nothing in the cookbook goes by these words. */
  food?: string
  /** The line says more than the name of the food, or less, so a person has to look. */
  isUnsure: boolean
  grams: number
  /** The line gave no amount this can weigh, so it is what people usually take. */
  isGuess: boolean
}
type Amount = { count?: number; unit?: string }
type Found = { key: string; isUnsure: boolean }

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
const BRACKETS = /[(（[]([^)）\]]*)[)）\]]?/g
const SPOONS = ['tablespoon', 'teaspoon', 'pinch']
/** "2 eggs": the unit is the food itself. */
const isFood = (unit: string | undefined) => unit === 'egg' || unit === 'tortilla'

const fold = (text: string) => text.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
const percentIn = (text: string) => /(\d+(?:[.,]\d+)?)\s*%/.exec(text)?.[1].replace(',', '.')
/** The first difference decides, the greater one comes first. */
const compare = (a: number[], b: number[]) => { const at = a.findIndex((value, i) => value !== b[i]); return at < 0 ? 0 : b[at] - a[at] }

export function foodFinder({ foods, dishes }: Pick<Cookbook, 'foods' | 'dishes'>, names: Pick<CookbookWords, 'foods' | 'units' | 'recipe'>, language: IntroLanguage) {
  const { recipe } = names
  // Thai writes no spaces between its words.
  const cut = new Intl.Segmenter(language, { granularity: 'word' })
  const spelled = new Map(recipe.same.split(', ').map((pair) => fold(pair).split(' ') as [string, string]))
  /** Words with a letter in them. "450g" is an amount. */
  const wordsOf = (text: string) => [...cut.segment(text.replace(/['’]/g, ' '))].map(({ segment }) => fold(segment)).filter((word) => /^\D*\p{L}/u.test(word)).map((word) => spelled.get(word) ?? word)
  const listOf = (words: string) => new Set(wordsOf(words))
  const unitOf = new Map([...Object.entries(names.units), ...Object.entries(SHORT)].flatMap(([unit, said]) => said.map((word) => [fold(word), unit] as const)))
  const unitWords = listOf([...unitOf].filter(([, unit]) => !isFood(unit)).map(([word]) => word).join(' ')), tin = wordsOf(names.units.tin[0])
  const small = listOf(recipe.small), plain = listOf(`${recipe.small} ${recipe.plain}`), fresh = listOf(recipe.fresh), water = listOf(recipe.water), withs = listOf(recipe.with)
  const ends = listOf(`${recipe.ends} ${recipe.heads}`), heads = listOf(recipe.heads), ands = listOf(recipe.and), stops = listOf(recipe.stops)
  const saysNothing = (word: string) => plain.has(word) || ands.has(word) || unitWords.has(word)

  const endings = recipe.endings.split(', ').map((group) => group.split(' ').map((end) => (end === '-' ? '' : end)))
  const kept = new Map<string, Set<string>>()
  /** The same word in one and many: tomato and tomatoes, ceapă and cepe. Never by how alike two words look: paste is no pasta. */
  function forms(word: string): Set<string> {
    const before = kept.get(word)
    if (before) return before
    const all = new Set([word])
    for (const group of endings) for (const end of group) if (word.endsWith(end) && [...word].length - end.length >= 3) for (const other of group) all.add(word.slice(0, word.length - end.length) + other)
    kept.set(word, all)
    return all
  }
  const isSame = (a: string, b: string) => forms(a).has(b)

  const portions = new Map<string, number[]>()
  for (const dish of dishes) for (const [key, grams] of dish.foods) portions.set(key, [...portions.get(key) ?? [], grams])
  const entries = Object.entries(foods).flatMap(([key, food]): Entry[] => {
    const name = names.foods[key] ?? key, end = name.search(/[,(（]/), behind = end < 0 ? [] : wordsOf(name.slice(end)), had = (portions.get(key) ?? []).sort((a, b) => a - b)
    return [...recipe.also[key]?.split(', ') ?? [], end < 0 ? name : name.slice(0, end)].map((called, index, all) => {
      const words = wordsOf(called), at = words.findIndex((word, i) => i > 0 && withs.has(word)), core = at < 0 ? words : words.slice(0, at), after = words.slice(core.length)
      return {
        key, core, link: after.filter((word) => !withs.has(word) && !saysNothing(word)), rest: [...after, ...behind], percent: percentIn(called) ?? percentIn(name), state: food.state, isName: index === all.length - 1,
        uses: had.length, usual: had[had.length >> 1] ?? food.unitGrams ?? 50,
      }
    })
  })
  /** What a name needs a line to say: "coriander" is "Fresh coriander", and "lamb leg" is "Leg of lamb". Only cheese is called queso fresco. */
  const needs = new Map(entries.map((entry) => { const real = entry.core.filter((word) => !(entry.state === 'raw' && fresh.has(word)) && !small.has(word)); return [entry, real.length ? real : entry.core] }))
  const singles = new Set([...needs.values()].flatMap((words) => (words.length === 1 ? words : [])))
  const isIn = (word: string, list: Set<string>) => [...forms(word)].some((form) => list.has(form))
  /** What one person usually eats of it. */
  const usual = (key: string): number => entries.find((each) => each.key === key)?.usual ?? 100

  function search(query: string, limit = 6): string[] {
    const typed = wordsOf(query).filter((word) => word.length > 1 || /[^\p{ASCII}]/u.test(word)), starts = (word: string, start: string) => word.startsWith(start)
      // Thai has one form of a word, and อกไก่, the breast of a chicken, is one word there. ขนม, bread and cakes, only looks like milk.
      || (language === 'th' ? word.endsWith(start) && word !== 'ขนม' : isSame(word, start))
    if (!typed.length) return []
    const found = entries.filter(({ core, rest }) => typed.every((start) => [...core, ...rest].some((word) => starts(word, start))))
      .map(({ key, core, uses }) => ({ key, uses, place: core.length === typed.length && core.every((word, index) => isSame(word, typed[index])) ? 0 : core.some((word) => starts(word, typed[0])) ? 1 : 2 }))
      .sort((a, b) => a.place - b.place || b.uses - a.uses)
    return [...new Set(found.map(({ key }) => key))].slice(0, limit)
  }

  /** "1 ½", "1/2", "2-3" and "1,5" as numbers, the unit behind them, and the line without both. */
  function amountIn(line: string): Amount & { rest: string } {
    const text = line.replace(/(\d*)\s*([½¼¾⅓⅔])/g, (_, whole, part) => String(Number(whole) + PARTS[part]))
      .replace(/(\d+)\s+(\d+)\s*\/\s*(\d+)/, (_, whole, above, below) => String(Number(whole) + above / below))
    const found = /(\d+(?:[.,]\d+)?)(?:\s*\/\s*(\d+))?(?:\s*(?:[-–]|(?:to|or|bis|oder|sau|a|o|ou|ถึง|หรือ)(?=[\s\d]))\s*(\d+(?:[.,]\d+)?))?\s*(\p{L}[\p{L}\p{M}]*)?\.?/u.exec(text)
    if (!found) return { rest: text }
    const number = (part: string | undefined) => Number(part?.replace(',', '.') ?? 0), [all, first, below, most, word = ''] = found
    let count = number(first) / (number(below) || 1)
    if (number(most) > count) count = (count + number(most)) / 2
    const unit = unitOf.get(fold(word))
    return { ...(count > 0 && { count }), unit, rest: text.replace(all, unit ? ' ' : ` ${word} `) }
  }

  function gramsOf(key: string, { count, unit }: Amount): number | undefined {
    const { unitGrams, unit: own, pack }: Partial<Cookbook['foods'][string]> = foods[key] ?? {}
    if (count === undefined || unit === 'cup') return undefined
    if (unit && WEIGHTS[unit]) return count * WEIGHTS[unit]
    if (unit === 'pinch') return count * 0.4
    if (unit === 'tablespoon' || unit === 'teaspoon') {
      const spoon = own === 'tablespoon' ? unitGrams ?? 13 : own === 'teaspoon' ? (unitGrams ?? 4) * 3 : 13
      return count * (unit === 'tablespoon' ? spoon : spoon / 3)
    }
    if (unit === 'tin' && own !== 'tin') return pack && count * pack.grams
    // "½ lemon" is not half a spoon of juice.
    if (!unit && own && SPOONS.includes(own)) return undefined
    return unitGrams && count * unitGrams
  }

  /** What a line says of a food, or what people usually take. A food from outside the cookbook is known by its weight only. */
  function weigh(key: string, amount: Amount, serves: number, among = 1): Pick<RecipeLine, 'grams' | 'isGuess'> {
    const grams = gramsOf(key, amount)
    return { grams: Math.max(1, Math.round(grams === undefined ? usual(key) * Math.max(1, serves) : grams / among)), isGuess: grams === undefined || among > 1 }
  }

  /** "Smântână pentru gătit" is cream for cooking, so there "for" belongs to the name. */
  const phrases = entries.map(({ core, link }) => [...core, ...link]).filter((words) => words.some((word) => ends.has(word)))

  /** The words that name the food, and those that only say more about it: behind a comma, in a bracket, after "with". What follows
   * "or", "for" or "to taste" says nothing about the food. */
  function partsOf(line: string): { said: string[]; more: string[] } {
    const inside: string[] = [], outside = line.replace(BRACKETS, (_, words) => { inside.push(words); return ' ' })
    const pieces = [...outside.split(/[,;:&+，、]/), ...inside].map((piece) => {
      const words = wordsOf(piece), phrase = phrases.find((called) => called.every((word) => words.some((each) => isSame(each, word))))
      const isEnd = (word: string) => ends.has(word) && !phrase?.includes(word), start = words.findIndex((word) => !isEnd(word) && !saysNothing(word))
      const end = words.findIndex((word, i) => i > start && start >= 0 && isEnd(word))
      return words.slice(0, end < 0 ? undefined : end).filter((word) => !isEnd(word))
    })
    const first = pieces.findIndex((words) => words.some((word) => !saysNothing(word)))
    if (first < 0) return { said: pieces.flat(), more: [] }
    const said = pieces[first], link = said.findIndex((word, i) => i > 0 && withs.has(word))
    return { said: link < 0 ? said : said.slice(0, link), more: [...link < 0 ? [] : said.slice(link), ...pieces.slice(first + 1).flat()] }
  }

  /** The food a line names. A whole name wins, and the longest one: "chopped spring onion" is spring onion. When the line says more
   * than the name, someone has to look, and when that is a food too, it is something else: cashew butter is no butter. */
  function foodIn(line: string, amount: Amount): Found | undefined {
    const { said, more } = partsOf(line), percent = percentIn(line), { count, unit } = amount
    if (unit === 'tin') said.push(...tin)
    const all = [...said, ...more]
    const real = said.filter((word) => !saysNothing(word) && !tin.includes(word))
    if (real.every((word) => water.has(word)) && real.length) return undefined
    const weight = WEIGHTS[unit ?? ''] && (count ?? 0) * WEIGHTS[unit!], isPinch = count === undefined || (weight === undefined ? SPOONS.includes(unit ?? '') : weight < 30)
    // Neighbours of the line as one word too, for whoever writes corn flour or cornflour.
    const runs = said.flatMap((_, from) => said.slice(from).map((_, length) => ({ word: said.slice(from, from + length + 1).join(''), from, to: from + length })))
    const whole = entries.flatMap((entry) => {
      const name = needs.get(entry)!, places = name.map((word) => said.findIndex((each) => isSame(each, word)))
      const run = places.includes(-1) ? runs.find(({ word }) => isSame(word, name.join(''))) : undefined
      if (!run && places.includes(-1)) return []
      const isNamed = (at: number) => (run ? at >= run.from && at <= run.to : places.includes(at))
      const { core, rest, state, uses, key } = entry, own = foods[key].unit, isMore = (word: string) => [...core, ...rest].some((each) => isSame(word, each))
      const left = said.filter((word, i) => !isNamed(i) && !isMore(word) && (tin.includes(word) ? own !== 'tin' && unit !== 'tin' : !saysNothing(word))
        && !(fresh.has(word) && ['raw', 'ready'].includes(state)))
      const isLinked = entry.link.every((word) => all.some((each) => isSame(each, word)))
      const told = rest.filter((word) => all.some((each) => isSame(each, word))).length
      const covered = said.filter((word, i) => isNamed(i) || core.some((each) => isSame(word, each))).join('').length
      // The first difference decides: the letters of the line it covers, what the food lies in, what stands behind its comma, 
      // the words of the name that miss, whether it comes in spoons ("2 peppers", "1 tsp pepper"), raw before cooked, what the cookbook uses most.
      const fit = [covered, Number(isLinked), told, told - rest.length, Number(percent === entry.percent),
        core.filter((word) => said.includes(word)).length - core.length, Number(isPinch === SPOONS.includes(own ?? '')), -STATES.indexOf(state), uses]
      const isMoreFood = more.some((word) => !saysNothing(word) && !fresh.has(word) && !water.has(word) && !withs.has(word) && !isMore(word))
      // "500 g chicken" is not "Chicken, marinated and grilled".
      const isCooked = entry.isName && rest.length > 0 && !told && !['raw', 'dry'].includes(state)
      return [{ entry, left, fit, isWhole: !left.length && isLinked, isUnsure: isMoreFood || isCooked || percent !== undefined && percent !== entry.percent }]
    }).sort((a, b) => compare(a.fit, b.fit) || (a.entry.key < b.entry.key ? -1 : 1))
    const best = whole[0]
    if (best?.isWhole) return { key: best.entry.key, isUnsure: best.isUnsure }
    // "Flour" is part of "Rye flour", and "Mehl" of "Weizenmehl". 200 g of olives are no olive oil.
    const isTooMuch = ({ key }: Entry) => Number(weight !== undefined && !isPinch && SPOONS.includes(foods[key].unit ?? ''))
    const part = entries.filter(({ core, isName }) => isName && real.length > 0
      && real.every((word) => core.some((each) => isSame(word, each) || recipe.compounds && [...word].length >= 4 && each.endsWith(word))))
      .sort((a, b) => isTooMuch(a) - isTooMuch(b) || b.uses - a.uses || (a.key < b.key ? -1 : 1))[0]
    if (part) return { key: part.key, isUnsure: true }
    return best && !best.left.some((word) => isIn(word, singles)) ? { key: best.entry.key, isUnsure: true } : undefined
  }

  // Thai writes no spaces between its words: a space there parts two foods, and a line has more words.
  const [gap, most] = recipe.endings === '-' ? [/[,;&+，、\s]/, 18] : [/[,;&+]/, 9]

  /** "Salt, pepper and paprika" are three foods, when each of them is one for sure. */
  function foodsIn(line: string, amount: Amount): Found[] {
    const one = foodIn(line, amount)
    if (one && !one.isUnsure) return [one]
    const parts = line.replace(BRACKETS, ' ').split(gap).flatMap((piece) => {
      const lists: string[][] = [[]]
      for (const word of partsOf(piece).said) if (ands.has(word)) lists.push([]); else lists.at(-1)!.push(word)
      return lists.filter((words) => words.some((word) => !saysNothing(word)))
    })
    const each = parts.length > 1 ? parts.map((words) => foodIn(words.join(' '), {})) : []
    return each.length && each.every((found) => found && !found.isUnsure) ? each as Found[] : one ? [one] : []
  }

  function read(text: string, serves: number): { title?: string; lines: RecipeLine[] } {
    let title: string | undefined
    const hasAmounts = /\d|[½¼¾⅓⅔]/.test(text), all = text.split(/\r?\n/).map((raw) => raw.replace(/^[\s\-•*·–▢□]+/, '').replace(/^\d+[.)]\s+/, '').trim())
    // Under "Method" stand no foods.
    const method = all.findIndex((line) => { const words = wordsOf(line); return words.length > 0 && words.every((word) => stops.has(word)) })
    const lines = (method < 0 ? all : all.slice(0, method)).flatMap((line, index): RecipeLine[] => {
      if (!line || line.endsWith(':')) return []
      const amount = amountIn(line), { count, unit, rest } = amount, words = wordsOf(line.replace(BRACKETS, ' '))
      // "2 cloves" are the spice, and "2 cloves of garlic" are garlic.
      const named = unit && (isFood(unit) || wordsOf(rest).every(saysNothing)) ? line : rest, found = foodsIn(named, amount)
      // "For the sauce", or a step of the method.
      const isStep = words.length > most || words.length > 2 && !unit && line.endsWith('.') && !(found.length && found.every(({ isUnsure }) => !isUnsure))
      if (isStep && !/^[~\d½¼¾⅓⅔]/.test(line) || count === undefined && heads.has(words[0])) return []
      if (!index && count === undefined && hasAmounts) { title = line; return [] }
      if (!found.length) {
        // Water, or "Serves 4". What nobody knows is shown.
        const { said, more } = partsOf(named), told = [...said, ...more].filter((each) => !unitWords.has(each)), isWater = told.some((each) => water.has(each))
        const isNothing = told.every((each) => saysNothing(each) || water.has(each) || fresh.has(each)) && (!unit || !told.length || isWater)
        return isNothing ? [] : [{ text: line, isUnsure: false, grams: 0, isGuess: true }]
      }
      return found.map(({ key, isUnsure }) => ({ text: line, food: key, isUnsure, ...weigh(key, amount, serves, found.length) }))
    })
    return { title, lines }
  }
  return { search, usual, read, amountIn, weigh }
}
