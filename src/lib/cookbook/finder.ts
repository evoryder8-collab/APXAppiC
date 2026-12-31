import type { IntroLanguage } from '../introLanguage.ts'
import { ANYTHING, type Cookbook, type CookbookFood, type CookbookWords, type OwnRecipe } from './types.ts'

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
type Amount = { count?: number; unit?: string; /** "2 200 g fillets" may be two, or 2200 g. */ isRough?: boolean }
type Found = { key: string; isUnsure: boolean }
/** A word of a line, where it stands, and whether a comma, a bracket or a full stop parts it from the word before it. */
type Token = { word: string; from: number; to: number; isNew: boolean }
/** A food some text names: every food called so. Of "cheese" or "nuts" the cookbook only knows what they hold. */
type Named = { text: string; /** The name itself, as it stands there. */ name: string; words: string[]; keys: string[]; holds?: string }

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
const HANDFUL = 30
const AMOUNT = /[\d½¼¾⅓⅔]/, STARTS_WITH_AMOUNT = /^[~\d½¼¾⅓⅔]/
/** Every method salts, and nobody leaves these out. */
const QUIET = ['salt', 'pepper_black']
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
  const unitOf = new Map([...Object.entries(names.units), ...Object.entries(SHORT), ...Object.entries({ pack: recipe.pack.split(' '), handful: recipe.handful.split(' '), cup: recipe.cup.split(' ') })].flatMap(([unit, said]) => said.map((word) => [fold(word), unit] as const)))
  const unitWords = listOf([...unitOf].filter(([, unit]) => !isFood(unit)).map(([word]) => word).join(' ')), tin = wordsOf(names.units.tin[0])
  const small = listOf(recipe.small), plain = listOf(`${recipe.small} ${recipe.plain} ${recipe.drained}`), fresh = listOf(recipe.fresh), water = listOf(recipe.water), withs = listOf(recipe.with)
  const ends = listOf(`${recipe.or} ${recipe.ends} ${recipe.heads}`), heads = listOf(recipe.heads), ands = listOf(recipe.and), stops = listOf(recipe.stops)
  const ors = listOf(recipe.or), drained = listOf(recipe.drained), tiny = new Set(recipe.tiny.split(' ').map(fold)), isSpaced = recipe.endings !== '-'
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
  const oneWord = new Map(entries.map((entry) => [entry, needs.get(entry)!.join('')]))
  const formsOf = (words: Iterable<string>) => new Set([...words].flatMap((word) => [...forms(word)]))
  const own = new Map<string, Entry[]>()
  for (const entry of entries) own.set(entry.key, [...own.get(entry.key) ?? [], entry])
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
    const isGrams = (word: string) => ['g', 'ml'].includes(unitOf.get(fold(word)) ?? ''), isTin = wordsOf(line).some((word) => tin.includes(word) || unitOf.get(word) === 'tin')
    let isRough = false
    const text = line.replace(/(\d*)\s*([½¼¾⅓⅔])/g, (_, whole, part) => String(Number(whole) + PARTS[part]))
      .replace(/(\d+)\s+(\d+)\s*\/\s*(\d+)/, (_, whole, above, below) => String(Number(whole) + above / below))
      // "1,000 g" and "1 000 g" are a thousand, "1,5 kg" is not. With a space it may also be "2 200 g fillets", or "2 400 g tins".
      .replace(/(?<![\d.,])([1-9]\d{0,2})([.,'’\s])(\d{3})(?=\s*([\p{L}\p{M}]+))/gu, (all, thousands, between, last, word) => {
        if (!isGrams(word) || between === ' ' && last !== '000' && isTin) return all
        if (between !== ' ' || last === '000') return thousands + last
        isRough = true
        return String(thousands * last)
      })
      .replace(/(\d+)\s*[x×]\s*(\d+(?:[.,]\d+)?)(?=\s*([\p{L}\p{M}]+))/u, (all, count, each, word) => (isGrams(word) && !isTin ? String(count * Number(each.replace(',', '.'))) : all))
    const found = /(\d+(?:[.,]\d+)?)(?:\s*\/\s*(\d+))?(?:\s*(?:[-–]|(?:to|or|bis|oder|sau|a|o|ou|ถึง|หรือ)(?=[\s\d]))\s*(\d+(?:[.,]\d+)?))?\s*(\p{L}[\p{L}\p{M}]*)?\.?/u.exec(text)
    const number = (part: string | undefined) => Number(part?.replace(',', '.') ?? 0), [all = '', first, below, most, word = ''] = found ?? []
    let count: number | undefined = number(first) / (number(below) || 1) || undefined, unit = unitOf.get(fold(word))
    if (count && number(most) > count) count = (count + number(most)) / 2
    const rest = found ? text.replace(all, unit ? ' ' : ` ${word} `) : text
    if (!unit) {
      // "Handful of peanuts", "1 large bag of carrots": the unit stands before the food, not right behind the number.
      const words = wordsOf(found ? text.slice(found.index) : text), end = words.findIndex((each) => !saysNothing(each)), before = words.slice(0, Math.max(0, end))
      unit = before.map((each) => unitOf.get(each)).find((each) => each && ['pack', 'handful', 'cup'].includes(each))
      if (unit) count ??= 1
    }
    const inside = unit === 'pack' && /[(（]\D*(\d+(?:[.,]\d+)?)\s*([\p{L}\p{M}]+)/u.exec(line)
    if (inside && count && isGrams(inside[2])) [count, unit, isRough] = [count * number(inside[1]), 'g', true]
    // Ten cherry tomatoes are no ten tomatoes. Nobody knows what they weigh.
    if ((!unit || unit === 'piece' || unit === 'ball') && wordsOf(line).some((each) => tiny.has(each))) unit = 'cup'
    return { ...(count && { count }), unit, ...(isRough && { isRough }), rest }
  }

  function gramsOf(key: string, { count, unit }: Amount): number | undefined {
    const { unitGrams, unit: own, pack }: Partial<Cookbook['foods'][string]> = foods[key] ?? {}
    if (count === undefined || unit === 'cup') return undefined
    if (unit && WEIGHTS[unit]) return count * WEIGHTS[unit]
    if (unit === 'pinch') return count * 0.4
    if (unit === 'handful') return count * HANDFUL
    if (unit === 'tablespoon' || unit === 'teaspoon') {
      const spoon = own === 'tablespoon' ? unitGrams ?? 13 : own === 'teaspoon' ? (unitGrams ?? 4) * 3 : 13
      return count * (unit === 'tablespoon' ? spoon : spoon / 3)
    }
    if (unit === 'pack' || (unit === 'tin' || unit === 'pouch') && own !== unit) return pack && count * pack.grams
    // "½ lemon" is not half a spoon of juice.
    if (!unit && own && SPOONS.includes(own)) return undefined
    return unitGrams && count * unitGrams
  }

  /** What a line says of a food, or what people usually take. A food from outside the cookbook is known by its weight only. */
  function weigh(key: string, amount: Amount, serves: number, among = 1): Pick<RecipeLine, 'grams' | 'isGuess'> {
    const grams = gramsOf(key, amount)
    return { grams: Math.max(1, Math.round(grams === undefined ? usual(key) * Math.max(1, serves) : grams / among)), isGuess: grams === undefined || among > 1 || !!amount.isRough || ['pack', 'handful'].includes(amount.unit ?? '') }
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
    // Beans that were drained come from a tin.
    const isDrained = [...said, ...more].some((word) => drained.has(word))
    if (unit === 'tin' || isDrained) said.push(...tin)
    const all = [...said, ...more]
    const real = said.filter((word) => !saysNothing(word) && !tin.includes(word))
    if (real.every((word) => water.has(word)) && real.length) return undefined
    const weight = WEIGHTS[unit ?? ''] && (count ?? 0) * WEIGHTS[unit!], isPinch = count === undefined || (weight === undefined ? SPOONS.includes(unit ?? '') : weight < 30)
    // Neighbours of the line as one word too, for whoever writes corn flour or cornflour.
    const runs = said.flatMap((_, from) => said.slice(from).map((_, length) => ({ word: said.slice(from, from + length + 1).join(''), from, to: from + length })))
    const has = formsOf(said), hasRun = formsOf(runs.map(({ word }) => word))
    const whole = entries.flatMap((entry) => {
      const name = needs.get(entry)!
      if (!name.every((word) => has.has(word)) && !hasRun.has(oneWord.get(entry)!)) return []
      const places = name.map((word) => said.findIndex((each) => isSame(each, word)))
      const run = places.includes(-1) ? runs.find(({ word }) => isSame(word, name.join(''))) : undefined
      if (!run && places.includes(-1)) return []
      const isNamed = (at: number) => (run ? at >= run.from && at <= run.to : places.includes(at))
      const { core, rest, state, uses, key } = entry, own = foods[key].unit, isMore = (word: string) => [...core, ...rest].some((each) => isSame(word, each))
      const left = said.filter((word, i) => !isNamed(i) && !isMore(word) && (tin.includes(word) ? own !== 'tin' && unit !== 'tin' && !isDrained : !saysNothing(word))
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

  /** Every name under each word of it, and under all of it as one word: corn flour, cornflour. */
  const parts = new Map<string, { name: string[]; key: string }[]>(), wholes = new Map<string, Set<string>>()
  // Japanese cuts さば into two letters that alone say nothing. Together they are mackerel.
  for (const [{ key }, name] of needs) if (name.length > 1 || !name.every((word) => saysNothing(word) || fresh.has(word) || water.has(word))) {
    if (name.length > 1) for (const form of formsOf(name)) parts.set(form, [...parts.get(form) ?? [], { name, key }])
    for (const form of forms(name.join(''))) wholes.set(form, (wholes.get(form) ?? new Set()).add(key))
  }
  const kinds = new Map(recipe.kinds.split(', ').flatMap((pair) => { const [word, holds] = pair.split(' '); return [...forms(fold(word))].map((form) => [form, holds] as const) }))
  const fakes = recipe.fakes && new RegExp(isSpaced ? `(?<!\\p{L})(?:${recipe.fakes.split(', ').join('|')})(?!\\p{L})` : recipe.fakes.split(', ').join('|'), 'giu')
  const isLink = (word: string) => ands.has(word) || ends.has(word) || withs.has(word)

  function tokensOf(line: string): Token[] {
    const text = line.replace(/['’]/g, ' '), found = [...cut.segment(text)].filter(({ segment }) => /[\p{L}\p{N}]/u.test(segment))
    return found.map(({ segment, index }, i) => {
      const word = fold(segment), gap = i ? text.slice(found[i - 1].index + found[i - 1].segment.length, index) : ''
      return { word: spelled.get(word) ?? word, from: index, to: index + segment.length, isNew: isSpaced ? /[^\s-]|\s-\s/.test(gap) : gap !== '' }
    })
  }

  /** The foods a text names, each with the words before it. The longest name wins: "peanut butter" is no butter. */
  function namesIn(text: string): Named[] {
    const tokens = tokensOf(fakes ? text.replace(fakes, (fake) => ' '.repeat(fake.length)) : text), named: Named[] = []
    let start = 0
    for (let at = 0; at < tokens.length; at++) {
      const { word, from, to, isNew } = tokens[at], before = named.length
      if (isNew) start = from
      let keys: string[] = [], last = at, words: string[] = []
      const take = (said: string[], end: number, called: Iterable<string> | undefined) => {
        const more = said.join('').length - words.join('').length
        if (called && more > 0) [keys, last, words] = [[...called], end, said]
        else if (called && !more) keys.push(...called)
      }
      for (const { name, key } of parts.get(word) ?? []) {
        const missing = [...name], said: string[] = []
        let end = at
        for (let i = at; missing.length && i < tokens.length && (i === at || !tokens[i].isNew); i++) {
          const here = missing.findIndex((each) => isSame(each, tokens[i].word))
          if (here >= 0) { missing.splice(here, 1); said.push(tokens[i].word); end = i } else if (!plain.has(tokens[i].word) && !fresh.has(tokens[i].word)) break
        }
        if (!missing.length) take(said, end, [key])
      }
      take([word], at, wholes.get(word))
      const next = tokens[at + 1]
      if (next && !next.isNew) take([word, next.word], at + 1, wholes.get(word + next.word))
      const add = (said: string[], called: string[], holds?: string) => named.push({ text: text.slice(start, tokens[last].to).trim(), name: text.slice(from, tokens[last].to), words: said, keys: [...new Set(called)], holds })
      if (keys.length) add(words, keys, last === at ? kinds.get(word) : undefined)
      else if (kinds.has(word)) add([word], [], kinds.get(word))
      else if (recipe.compounds && isSpaced) {
        // "Butterflocken" hold butter, and "Bergkäse" is a cheese.
        for (const part of [(length: number) => word.slice(0, length), (length: number) => word.slice(-length)]) {
          for (let length = word.length - 1; length >= 4; length--) {
            const called = wholes.get(part(length)), holds = kinds.get(part(length))
            if (called || holds) { add([part(length)], [...called ?? []], holds); break }
          }
        }
      }
      if (named.length > before) [at, start] = [last, tokens[last].to]
      else if (isLink(word)) start = to
    }
    return named
  }

  const known = new Map<string, Found | undefined>()
  /** What a line of only these words is read as: "chicken" is a breast, not the marinated one from the shop. */
  function alone({ words }: Named): Found | undefined {
    const name = words.join(' ')
    if (!known.has(name)) known.set(name, foodIn(name, {}))
    return known.get(name)
  }
  const foodOf = (named: Named) => alone(named)?.key ?? [...named.keys].sort()[0]
  /** "Käse" is a part of Hüttenkäse where words are written together. */
  const isPart = (word: string, each: string) => isSame(word, each) || (recipe.compounds || !isSpaced) && [...forms(word)].some((form) => each.endsWith(form) || each.startsWith(form))

  /** Peanut butter is made of peanuts, and peanuts on top are another food. The name of a food ends with what it is, or begins with it. */
  const isMadeOf = (named: Named, key: string) => !alone(named)?.isUnsure && foods[foodOf(named) ?? '']?.tags.some((tag) => ANYTHING.includes(tag))
    && !own.get(key)?.some(({ core }) => named.words.some((word) => isPart(word, (recipe.headLast ? core.at(-1) : core[0]) ?? '')))

  /** Whether a food of the list is this one, or goes by the same words and holds as much: "the chicken" is the chicken breast, and
   * the fried onion is the onion. */
  function isTold(named: Named, list: string[]): boolean {
    const { words, keys, holds } = named, tagsOf = (key = '') => foods[key]?.tags ?? [], isCooked = () => foods[foodOf(named) ?? '']?.state === 'cooked'
    return keys.some((key) => QUIET.includes(key) || list.includes(key)) || list.some((key) => (holds
      // "Noodles" are the rice noodles of the list.
      ? tagsOf(key).includes(holds) || own.get(key)?.some(({ core }) => words.every((word) => core.some((each) => isSame(word, each))))
      : own.get(key)?.some((entry) => words.every((word) => [...entry.core, ...entry.rest].some((each) => isPart(word, each)))
        || needs.get(entry)!.every((word) => words.some((each) => isSame(word, each))) && isCooked())
        && tagsOf(foodOf(named)).every((tag) => !ANYTHING.includes(tag) || tagsOf(key).includes(tag))))
  }

  /** "Miso paste without dashi" is called so. In "almond milk or milk" the second one is more than the name says. */
  const isItsName = (named: Named[], key: string) => !!own.get(key)?.some(({ core, rest }) => {
    const left = [...core, ...rest]
    return named.flatMap(({ words }) => words).every((word) => { const at = left.findIndex((each) => isPart(word, each)); return at >= 0 && left.splice(at, 1) })
  })

  const orNames = entries.map(({ core, rest }) => [...core, ...rest]).filter((name) => name.some((word) => ors.has(word)))
  /** "Corn or flour tortillas" are corn tortillas, or something else. Nothing when no other food stands behind the "or". */
  function choiceIn(line: string, amount: Amount): { key?: string; isSame?: boolean } | undefined {
    const tokens = tokensOf(line), at = tokens.findIndex(({ word }) => ors.has(word))
    // "Basil or holy basil" may be what the cookbook calls it.
    if (at < 0 || orNames.some((name) => name.every((word) => tokens.some((each) => isSame(word, each.word))))) return undefined
    if (!at) return {}
    const before = tokens.slice(0, at)
    const stop = tokens.findIndex(({ word, isNew }, i) => i > at && (isNew || isLink(word) || heads.has(word))), behind = tokens.slice(at + 1, stop < 0 ? undefined : stop)
      .filter(({ word }) => /^\D*\p{L}/u.test(word) && !saysNothing(word) && !fresh.has(word) && !water.has(word))
    if (behind.every(({ word }) => before.some((each) => isSame(word, each.word)))) return undefined
    const first = line.slice(0, tokens[at].from).trim(), end = behind.at(-1)!, last = line.slice(end.from, end.to).toLowerCase()
    // "Oliven- oder Rapsöl": the end of the last word belongs to both.
    const names = first.endsWith('-') ? [...last].map((_, i) => first.slice(0, -1) + last.slice(i)).slice(1, -1) : [`${first} ${last}`]
    const key = names.map((name) => foodIn(name, amount)).find((found) => found && !found.isUnsure)?.key, other = foodIn(line.slice(behind[0].from, end.to), amount)
    return { key, isSame: !!key && !other?.isUnsure && other?.key === key }
  }

  // Thai writes no spaces between its words: a space there parts two foods, and a line has more words.
  const [gap, most] = isSpaced ? [/[,;&+]/, 9] : [/[,;&+，、・\s]/, 18]

  /** "Salt, pepper and paprika" are three foods, when each of them is one for sure. */
  function foodsIn(line: string, amount: Amount): Found[] {
    const one = foodIn(line, amount), choice = choiceIn(line, amount)
    if (choice?.isSame) return [{ key: choice.key!, isUnsure: false }]
    let found = one ? [one] : []
    if (!one || one.isUnsure) {
      const listed = (words: string[], isNext: (word: string) => boolean) => {
        const lists: string[][] = [[]]
        for (const word of words) if (isNext(word)) lists.push([]); else lists.at(-1)!.push(word)
        return lists.filter((each) => each.some((word) => !saysNothing(word) && !fresh.has(word) && !water.has(word)))
      }
      const lists = line.replace(BRACKETS, ' ').split(gap).flatMap((piece) => { const { said, more } = partsOf(piece); return listed([...said, ...more], (word) => ands.has(word)) })
      const each = lists.length < 2 ? [] : lists.flatMap((words) => {
        const whole = foodIn(words.join(' '), {})
        // "Oats with milk, banana and honey" are four foods. Herring in tomato sauce is one, and "rice with peas" may be a dish of its own.
        return whole && !whole.isUnsure ? [whole] : listed(words, (word) => withs.has(word)).map((part) => foodIn(part.join(' '), {}))
      })
      if (each.length && each.every((food) => food && !food.isUnsure)) found = each as Found[]
    }
    // What the line names besides, behind "or", "for" or "plus", would be lost without a sign.
    const named = namesIn(line), isAll = !choice && (found.length === 1 && isItsName(named, found[0].key) || named.every((name) => isTold(name, found.map(({ key }) => key))))
    if (isAll || found.some(({ isUnsure }) => isUnsure) && !choice?.key) return found
    const key = choice?.key ?? (one ?? found[0])?.key
    return key ? [{ key, isUnsure: true }] : []
  }

  /** "For the sauce: 2 tbsp honey" is a heading with a food behind it. "Rice: 200 g" is a food. */
  function headOf(line: string): { head?: string; body: string } {
    const isHeading = heads.has(wordsOf(line)[0]), [, head, body] = (isHeading ? /^([^:：,\d½¼¾⅓⅔]*?)(?:[:：,]|\s[-–\u2014]\s)(.*)$/ : /^([^:：\d½¼¾⅓⅔]*?)(?:[:：]|\s[-–\u2014]\s(?=\d))(.*)$/).exec(line) ?? []
    const isBody = head && body && (isHeading ? wordsOf(body).some((word) => !saysNothing(word)) : namesIn(body).length > 0)
    return isBody ? { head, body: body.trim() } : { body: line }
  }

  /** "2 eggs, 100 g flour" are two lines, and so are "200 g rice plus 50 g peanuts". A piece without a food, or without an amount
   * where others have one, says more about the piece before it. */
  function piecesOf(line: string): string[] {
    const text = line.replace(BRACKETS, (inside) => ' '.repeat(inside.length)), tokens = tokensOf(text), hasAmounts = AMOUNT.test(text)
    const starts = tokens.flatMap(({ word, from }, i) => {
      const isJoin = ands.has(word) || ends.has(word) && !ors.has(word) && !heads.has(word), next = tokens[i + 1]
      if (isJoin && next) return [{ end: from, from: next.from }]
      const gap = i ? text.slice(tokens[i - 1].to, from) : '', sign = gap.search(/[;|•&+，、・]|,(?!\d)/)
      // Thai parts two foods by a space: "peanuts 2 spoons fish sauce 1 spoon".
      const at = sign < 0 && !isSpaced && hasAmounts && gap && /^\D*\p{L}/u.test(word) && !saysNothing(word) ? 0 : sign
      return at < 0 ? [] : [{ end: tokens[i - 1].to + at, from }]
    })
    const pieces: string[] = [], hasFood = (piece: string) => namesIn(piece).some(({ keys }) => keys.length)
    let begin = 0
    starts.forEach(({ end, from }, i) => {
      const next = line.slice(from, starts[i + 1]?.end), [first] = wordsOf(next)
      if (hasAmounts && !AMOUNT.test(text.slice(from, starts[i + 1]?.end)) || ors.has(first) || withs.has(first) || !hasFood(next) || !hasFood(line.slice(begin, end))) return
      pieces.push(line.slice(begin, end).trim())
      begin = from
    })
    return [...pieces, line.slice(begin).trim()]
  }

  function rowsOf(line: string, serves: number): RecipeLine[] {
    const amount = amountIn(line), { unit, rest } = amount
    // "2 cloves" are the spice, and "2 cloves of garlic" are garlic.
    const named = unit && (isFood(unit) || wordsOf(rest).every(saysNothing)) ? line : rest, found = foodsIn(named, amount)
    if (found.length) return found.map(({ key, isUnsure }) => ({ text: line, food: key, isUnsure, ...weigh(key, amount, serves, found.length) }))
    // Water, or "Serves 4". What nobody knows is shown.
    const { said, more } = partsOf(named), told = [...said, ...more].filter((each) => !unitWords.has(each)), isWater = told.some((each) => water.has(each))
    const isNothing = told.every((each) => saysNothing(each) || water.has(each) || fresh.has(each)) && (!unit || !told.length || isWater)
    return isNothing ? [] : [{ text: line, isUnsure: false, grams: 0, isGuess: true }]
  }

  function read(text: string, serves: number): { title?: string; lines: RecipeLine[] } {
    let title: string | undefined, isMethod = false
    const lines: RecipeLine[] = [], names: string[] = [], steps: string[] = []
    const all = text.split(/\r?\n/).map((raw) => raw.replace(/^[\s\-•*·–▢□]+/, '').replace(/^\d+[.)]\s+/, '').trim())
    all.forEach((line, index) => {
      const [heading, behind] = line.split(/[:：]/), said = wordsOf(heading).filter((word) => !small.has(word)), isMethodHead = said.length > 0 && said.every((word) => stops.has(word))
      // Under "Method" stand no foods. Over the first food it heads nothing yet.
      if (isMethodHead && lines.length) isMethod = true
      // "Lemon chicken (serves 4)" is a name, "Butter (200 g)" is not.
      if (!index && line && !AMOUNT.test(line.replace(BRACKETS, ' ')) && !amountIn(line).unit && AMOUNT.test(text)) title = line
      const { head, body } = headOf(line), hasAmount = AMOUNT.test(body)
      if (!line || line.endsWith(':') || title === line || isMethodHead && !behind || isMethod && !STARTS_WITH_AMOUNT.test(body) || !head && !hasAmount && heads.has(wordsOf(line)[0])) return (title === line || line.endsWith(':') ? names : steps).push(line)
      const isRead = (found: RecipeLine[]) => found.length > 0 && found.every(({ food, isUnsure }) => food && !isUnsure), whole = hasAmount ? [] : rowsOf(body, serves)
      const rows = isRead(whole) ? whole : piecesOf(body).flatMap((piece) => rowsOf(piece, serves))
      if (!isRead(rows)) {
        const { length } = wordsOf(body.replace(BRACKETS, ' ')), { unit } = amountIn(body), isSentence = line.endsWith('.')
        const isStep = (length > most || length > 2 && !unit && isSentence) && !STARTS_WITH_AMOUNT.test(body)
        if (isStep || isMethod && (!unit || isSentence)) return steps.push(line)
      }
      lines.push(...rows)
      names.push(rows.length ? head ?? '' : line)
    })
    // A food that only a heading, a step or the name of the dish tells of stands in no line. Somebody has to look.
    const list = lines.flatMap(({ food }) => food ?? []), asked = lines.flatMap(({ food, isUnsure, text }) => (food && !isUnsure ? [] : [wordsOf(text)]))
    const foodsOfSteps = steps.flatMap(namesIn), foodsOfNames = names.flatMap(namesIn)
    for (const named of [...foodsOfSteps, ...foodsOfNames]) {
      // A peanut sauce is made of the peanut butter in the list. The peanuts of a step are not.
      if (isTold(named, foodsOfSteps.includes(named) ? list.filter((key) => !isMadeOf(named, key)) : list) || asked.some((words) => named.words.every((word) => words.some((each) => isSame(word, each))))) continue
      const food = named.keys.length ? foodOf(named) : undefined
      if (food) list.push(food)
      asked.push(named.words)
      lines.push({ text: named.text, ...(food ? { food, isUnsure: true, ...weigh(food, {}, serves) } : { isUnsure: false, grams: 0, isGuess: true }) })
    }
    return { title, lines }
  }

  /** What to search for when a line is not that food: "rice", or all of a line that names nothing. */
  const wordOf = (line: string) => namesIn(line)[0]?.name ?? amountIn(line).rest.trim()

  /** A saved recipe as it was before it was saved: a line nobody was sure of stands at the food it was read as, with its amount. */
  function reopen({ foods: list, unknown = [], serves }: Pick<OwnRecipe, 'foods' | 'unknown' | 'serves'>): { rows: { food: string; grams: number; unsure?: string }[]; unknown: string[] } {
    const rows: { food: string; grams: number; unsure?: string }[] = list.map(([food, grams]) => ({ food, grams }))
    return { rows, unknown: unknown.filter((line) => {
      const named = namesIn(line).flatMap((each) => foodOf(each) ?? []).map((food) => ({ food, ...weigh(food, amountIn(line), serves) }))
      for (const { food, grams, isGuess } of [...rowsOf(line, serves), ...named]) {
        const at = rows.findIndex((row) => row.food === food && !row.unsure), more = isGuess ? 0 : rows[at]?.grams - grams
        if (at < 0) continue
        // Two lines of one food were saved as one amount.
        rows.splice(at, 1, { food: food!, grams: more > 0 ? grams : rows[at].grams, unsure: line }, ...(more > 0 ? [{ food: food!, grams: more }] : []))
        return false
      }
      return true
    }) }
  }
  return { search, usual, read, amountIn, weigh, wordOf, reopen }
}
