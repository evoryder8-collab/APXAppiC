import { cookSteps, isRaw, type Cooking, type CookingAction, type CookStep, type Place } from './cookSteps.ts'
import { inOrder } from './numbers.ts'
import { stepsOf } from './tools.ts'
import type { Cookbook, CookbookDish } from './types'

/** Cook along: one page of cards for someone who has never cooked. Everything is cut before anything can burn, what cooks by itself
 * runs alongside, and all hot parts end close together. cookSteps.ts says what may be moved at all. No clock is read here: a time
 * counts from the tap "It's in the pan". The iPhone does the same in CookPage.swift. */

export type CookPart = {
  action: string
  /** The grams stand where a food comes up first, because that is where it is weighed. */
  foods: [food: string, grams?: number][]
  water?: number; minutes?: number; degrees?: number
}
export type CookCall = {
  /** Minutes after the tap that started it. */
  after: number
  do: 'turn' | 'next' | 'check' | 'off' | 'out'
  /** The card it opens. Where that one has a clock of its own, starting it answers this call. */
  card?: number
}
export type CookStart = {
  place: Place; minutes: number
  /** From 1 to 9. */
  heat?: number
  /** What it looks like when it is done. */
  look?: string
  /** Someone stands by it until then. */
  stay?: true
  /** The clock starts when it bubbles. */
  bubbles?: true
  /** The water is poured away in the end. */
  drains?: true
  /** Nothing goes on in there afterwards, so it comes off the heat or out of the oven. */
  over?: true
  /** What "Not yet" adds, and under which name this stove remembers it. */
  more: number; key: string
  /** With none of them nobody has to tap: it ends by itself, or the eye decides. */
  calls: CookCall[]
}
export type CookCard = {
  parts: CookPart[]
  start?: CookStart
  /** The card whose call opens this one. */
  waits?: number
  /** Belongs to the day before. */
  ahead?: true
  /** Raw meat or fish was in the hands: wash them, the board and the knife. */
  wash?: true
}
export type CookPage = {
  cards: CookCard[]
  /** From the first card to the plate, without the day before. */
  minutes: number
  /** Raw meat, fish or egg that no step cooks, after a swap for example. */
  uncooked: string[]
  /** Somewhere the recipe's own order stands, because nothing proves that two steps are free of each other. */
  unsure: boolean
}
/** Minutes more at this stove, by action and by how it should look. */
export type Learned = Record<string, number>

/** "Still pale": the next time the clock is longer from the start. */
export const learnMore = (learned: Learned, { key, more }: Pick<CookStart, 'key' | 'more'>): Learned => ({ ...learned, [key]: (learned[key] ?? 0) + more })

/** The taps of a page: what goes on, what comes off, what is turned or checked. */
export const tapsOf = ({ cards }: Pick<CookPage, 'cards'>): number => cards.reduce((all, { start }) => !start?.calls.length ? all
  : all + 1 + start.calls.filter((call) => call.do !== 'next' || !cards[call.card!].start?.calls.length).length, 0)

// Every time in here is a whole number of tenths of a minute, so that Swift counts the same.
/** Two calls never come closer than this. */
const APART = 20
/** Whoever is free this much too early gets a call instead. */
const EARLY = 40
/** So long nothing else is on that can burn, and there is time to cut something. */
const GAP = 200
const NIGHT = 300
const SMALL = ['cut', 'slice', 'chop', 'shred', 'grate', 'mash']
const COLD = ['board', 'bowl', 'stand', 'plate']
/** Everything else switches itself off. */
const BY_HAND = ['pan', 'pot', 'grill', 'oven']

type Step = CookStep & {
  how: CookingAction; about: string[]; hands: number; alone: number; key: string; more: number
  end?: 'check' | 'off' | 'out'; look?: string; turn?: number; clocked?: boolean; stays?: boolean
}

/** What each step looks like when it is done, how long it holds the hands, and when it calls. */
function timed(plain: CookStep[], dish: CookbookDish, grams: ReadonlyMap<string, number>, book: Cookbook, cooking: Cooking, learned: Learned): Step[] {
  const { foods } = book, howOf = (step: CookStep) => cooking.actions[step.action]
  const goesTo = (at: number) => plain.findIndex((step) => step.goesOn === at)
  const mass = (food: string) => (grams.get(food) ?? 0) * (foods[food]?.state === 'dry' ? 2.5 : 1)
  const isEgg = (food: string) => foods[food]?.state === 'raw' && /egg(_white)?$/.test(food)
  /** A cake or a tart, not a pie brushed with egg: a tenth of it is egg. */
  const isEggy = ({ holds }: CookStep) => {
    const weigh = (each: string[]) => each.reduce((all, food) => all + (grams.get(food) ?? 0), 0)
    return holds.some(isEgg) && weigh(holds.filter(isEgg)) * 10 >= weigh(holds)
  }
  /** The foods it is about, the largest amount first. */
  const largest = (step: CookStep) => {
    const named = step.foods.length ? step.foods : step.holds, heavy = named.filter((food) => !['taste', 'fat'].includes(foods[food]?.kind))
    return [...heavy.length ? heavy : named].sort((a, b) => mass(b) - mass(a) || inOrder(a, b))
  }
  // Poultry, minced meat and pork are looked at inside when the last step that surely cooks them is over.
  const checked = new Set<number>()
  for (const food of dish.raw ? [] : grams.keys()) {
    const tags = foods[food]?.tags ?? []
    const isPink = !tags.includes('red') || /mince|sausage|chorizo|merguez/.test(food) || (tags.includes('pork') && !tags.includes('processed'))
    if (!isRaw(food, book) || !tags.includes('meat') || !isPink) continue
    const last = (fits: (step: CookStep) => boolean) => plain.reduce((found, step, at) => book.actions[step.action]?.cooks && step.minutes && fits(step) ? at : found, -1)
    let at = last((step) => step.foods.includes(food) || (!step.foods.length && step.holds.includes(food)))
    if (at < 0) at = last((step) => step.holds.includes(food))
    if (at < 0) continue
    // Whoever pulls the chicken into strips must know that it is done, so it is looked at before.
    const whole = plain.findIndex((step, each) => each < at && book.actions[step.action]?.cooks && (step.minutes ?? 0) >= 12 && step.holds.includes(food)
      && plain.some((knife) => howOf(knife).kind === 'board' && knife.after.includes(each) && knife.foods.includes(food)))
    if (whole >= 0) { checked.add(whole); continue }
    for (let next = goesTo(at); next >= 0 && !plain[next].unsure; next = goesTo(next)) if (book.actions[plain[next].action]?.cooks && plain[next].minutes) at = next
    checked.add(at)
  }
  const form = new Map<string, string>()
  const steps = plain.map((step, at): Step => {
    const how = howOf(step), { kind, turns, form: into } = how, about = largest(step), [food = ''] = about, { state, tags = [], kind: sort } = foods[food] ?? {}, isHot = !COLD.includes(kind)
    const raw = step.foods.filter((each) => isRaw(each, book)), has = (tag: string) => raw.some((each) => foods[each].tags.includes(tag))
    const look = !isHot || !step.minutes ? undefined : checked.has(at) ? 'no_pink'
      : raw.some((each) => cooking.shells.includes(each)) ? 'open' : has('fish') ? 'flakes' : has('crustacean') || has('mollusc') ? 'firm'
      : step.action === 'bake' && isEggy(step) ? 'clean' : how.look
      ?? (isEgg(food) ? (step.action === 'boil' ? 'peel' : 'set') : cooking.noodles.includes(food) ? 'bite' : tags.includes('red') && state === 'raw' && step.minutes >= 40 ? 'tender'
      : (state === 'raw' || state === 'dry') && sort !== 'other' ? 'soft' : 'hot')
    const key = `${step.action} ${look ?? kind}`, longer = isHot && step.minutes ? Math.min(learned[key] ?? 0, Math.ceil(step.minutes / 2)) : 0
    const minutes = step.minutes && step.minutes + Math.max(0, longer), time = (minutes ?? (isHot ? 2 : 0)) * 10
    const isWhole = !SMALL.includes(form.get(food) ?? '') && (form.get(food) === 'shape' || (sort === 'protein' && !food.includes('mince')))
    if (into) for (const each of step.foods.length ? step.foods : step.holds) form.set(each, into)
    const turn = turns && isWhole && minutes && minutes >= 8 && (look === 'no_pink' || goesTo(at) < 0) ? Math.floor(minutes / 2) : undefined
    // What is over in a moment, or needs someone at the pan anyway, has no clock: the card says how it should look.
    const clocked = !!minutes && (look === 'no_pink' || !!turn || (kind === 'pan' ? minutes > 10 : kind === 'pot' ? minutes > 5 || look === 'peel' : kind === 'stand' ? minutes >= 15 && minutes < NIGHT : kind === 'oven'))
    // Someone stands at a pan the whole time, as long as that is short. What is turned once is left alone in between.
    const stays = kind === 'pan' ? time <= 100 && !turn : kind === 'pot' && time < 30
    return {
      ...step, about, how, ...(minutes && { minutes }), key, look, clocked, stays, hands: stays ? time : how.hands, alone: stays ? 0 : time, more: time >= 400 ? 10 : 2,
      ...(clocked && isHot && (look === 'no_pink' || goesTo(at) < 0) && { end: look === 'no_pink' ? 'check' as const : kind === 'oven' ? 'out' as const : 'off' as const }),
      ...(turn && { turn }),
    }
  })
  // The minutes of the dish say how long its cutting and mixing really take.
  const isPrep = ({ how: { kind } }: Step) => kind === 'board' || kind === 'bowl', sum = (of: Step[]) => of.reduce((all, { hands }) => all + hands, 0)
  const prep = sum(steps.filter(isPrep)), left = dish.work * 10 - sum(steps.filter((step) => !isPrep(step)))
  const takes = Math.min(prep * 3, Math.max(left, Math.floor(prep / 2)))
  for (const step of steps) if (isPrep(step)) step.hands = Math.max(2, Math.floor(step.hands * takes / prep))
  return steps
}

/** The oven, the pot of water and the kettle want to be hot first. Each is a step of its own, at the end of the list, and what it is
 * for goes on from there. */
function warmUps(steps: Step[], cooking: Cooking, isOver: (step: number, before: number) => boolean): Step[] {
  const all = [...steps]
  steps.forEach((step, at) => {
    const { kind, place, boils } = step.how, isOven = kind === 'oven', hasLiquid = step.water || step.goesOn !== undefined || step.foods.some((food) => cooking.liquid.includes(food))
    const action = isOven ? 'oven_on' : place === 'kettle' ? 'kettle_on' : boils && !hasLiquid ? 'water_on' : undefined
    if (!action) return
    const before = isOven ? steps.filter((each, other) => each.how.kind === 'oven' && isOver(at, other)) : []
    if (before.some(({ degrees }) => degrees === step.degrees)) return
    const how = cooking.actions[action], minutes = before.length ? 0 : how.minutes!
    // What is in the oven already only needs it hotter, nobody waits for that.
    all.push({
      action, foods: isOven ? [] : step.foods, holds: [], about: [], after: before.length ? step.after : [], cold: step.cold, how, hands: how.hands, alone: minutes * 10, key: action, more: 2,
      ...(minutes && { minutes }), ...(step.degrees && { degrees: step.degrees }),
    })
    all[at] = { ...step, goesOn: all.length - 1 }
  })
  return all
}

type Use = { place: Place; from: number; to: number; degrees?: number; covered: boolean; counts: boolean }

/** When each step starts, counted back from the plate. Every row of steps is put as late as it can be: what does not keep warm first,
 * then what does, then the cutting before all of it. */
function plan(steps: Step[], mine: readonly number[], cooking: Cooking, isOver: (step: number, before: number) => boolean): Map<number, number> {
  const start = new Map<number, number>(), group = new Set(mine), users = new Map(mine.map((at) => [at, [] as number[]])), goesTo = new Map<number, number>()
  const isHot = (at: number) => !COLD.includes(steps[at].how.kind), staysCold = (at: number) => steps[at].cold && !mine.some((each) => isHot(each) && isOver(each, at))
  for (const at of mine) {
    for (const before of steps[at].after) users.get(before)?.push(at)
    const { goesOn } = steps[at]
    if (goesOn !== undefined && group.has(goesOn)) goesTo.set(goesOn, at)
  }
  // What is eaten as it is comes onto the board before raw meat and fish do.
  for (const raw of mine) if (steps[raw].raw) for (const at of mine) if (steps[at].how.kind === 'board' && !steps[at].raw && staysCold(at) && !isOver(at, raw)) users.get(at)!.push(raw)

  const isLate = new Set<number>(), isLast = new Set<number>()
  for (const at of mine) {
    const { action, foods, cold, after, how } = steps[at], wilts = action === 'dress' && (after.length > 1 || foods.some((food) => cooking.wilts.includes(food)))
    if (!cold || how.kind === 'plate' || after.some((each) => isLate.has(each)) || (staysCold(at) && (how.empties || wilts))) isLate.add(at)
  }
  for (const at of [...mine].reverse()) if (steps[at].how.kind === 'plate' && users.get(at)!.every((each) => isLast.has(each))) isLast.add(at)

  const busy: [from: number, to: number][] = [], used: Use[] = []
  /** What a row holds when it is over at `end`: the hands, and places. */
  const laid = (row: number[], end: number) => {
    const holds: [number, number][] = [], uses: Use[] = []
    let back = end
    for (const each of [...row].reverse()) {
      const { how: { place, kind, covered }, end: last, turn, alone, hands, degrees, action } = steps[each], over = back
      if (last) { holds.push([back, back + APART]); back += APART }
      if (turn) holds.push([back + alone + hands - turn * 10 - APART / 2, back + alone + hands - turn * 10 + APART / 2])
      back += alone + hands
      holds.push([back - hands, back])
      if (place && kind !== 'stand') uses.push({
        place: place === 'pan' || place === 'grill' ? 'pot' : place, from: over, to: back, degrees, covered: !!covered || action === 'water_on', counts: action !== 'oven_on',
      })
      start.set(each, back)
    }
    return { holds, uses }
  }
  const isFull = (use: Use, beside: Use[]) => use.place === 'pot' ? beside.length >= 3 || (!use.covered && beside.filter(({ covered }) => !covered).length >= 2)
    : use.place === 'oven' ? beside.some(({ degrees }) => degrees !== use.degrees) || (use.counts && beside.filter(({ counts }) => counts).length >= 2) : beside.length > 0
  const put = (row: number[], floor: number, closed: readonly [number, number][]) => {
    // Every step in a row is over before the first one starts that needs it.
    laid(row, 0)
    let end = row.reduce((most, each, at) => Math.max(most, ...users.get(each)!.filter((user) => !row.includes(user))
      .map((user) => start.get(user)! - (at + 1 < row.length ? start.get(row[at + 1])! : 0))), floor)
    for (;;) {
      const { holds, uses } = laid(row, end)
      let move = 0
      for (const [from, to] of holds) for (const [a, b] of [...busy, ...closed]) if (from < b && a < to) move = Math.max(move, b - from)
      for (const use of move ? [] : uses) {
        const near = used.filter((each) => each.place === use.place && use.from < each.to && each.from < use.to)
        for (const at of [use.from, ...near.map(({ from }) => from).filter((from) => from > use.from)]) {
          const beside = near.filter(({ from, to }) => from <= at && at < to)
          if (isFull(use, beside)) move = Math.max(move, Math.min(...beside.map(({ to }) => to)) - use.from)
        }
      }
      if (!move) { busy.push(...holds); used.push(...uses); return }
      end += move
    }
  }
  const place = (rows: number[][], rank: (row: number[]) => number, floor: number, closed: readonly [number, number][] = []) => {
    const left = new Set(rows)
    while (left.size) {
      const ready = [...left].filter((row) => row.every((each) => users.get(each)!.every((user) => row.includes(user) || start.has(user))))
      const next = ready.reduce((best, row) => rank(row) < rank(best) || (rank(row) === rank(best) && row[0] > best[0]) ? row : best)
      left.delete(next)
      put(next, floor, closed)
    }
  }

  const rows = mine.filter((at) => ![...goesTo.values()].includes(at)).map((at) => {
    const row = [at]
    for (let next = goesTo.get(at); next !== undefined; next = goesTo.get(next)) row.push(next)
    return row
  })
  const isQuick = (at: number) => steps[at].how.kind === 'pan' || (steps[at].how.kind === 'pot' && !steps[at].how.covered && steps[at].alone < 120)
  const coolsFast = (at: number) => steps[at].how.kind === 'pan' || ['flakes', 'firm', 'open', 'bite'].includes(steps[at].look ?? '')
  const isUrgent = (row: number[]) => coolsFast(row.at(-1)!) || (!isHot(row[0]) && steps[row[0]].after.some((each) => group.has(each) && coolsFast(each)))
  place(rows.filter(([at]) => isLast.has(at)), () => 0, 0)
  const served = Math.max(0, ...start.values())
  place(rows.filter((row) => row.some((at) => isLate.has(at)) && !isLast.has(row[0])), (row) => isUrgent(row) ? 0 : isQuick(row.at(-1)!) ? 1 : 2, served)
  // Nothing is cut while something can burn, nor in a short break between two such things.
  const burning = mine.filter((at) => start.has(at) && isQuick(at) && steps[at].action !== 'water_on')
    .map((at): [number, number] => [start.get(at)! - steps[at].hands - steps[at].alone, start.get(at)!]).sort(([a], [b]) => a - b)
  const closed: [number, number][] = [[0, served]]
  for (const [from, to] of burning) {
    const last = closed.at(-1)!
    if (from - last[1] < GAP) last[1] = Math.max(last[1], to)
    else closed.push([from, to])
  }
  place(rows.filter((row) => !row.some((at) => isLate.has(at) || isLast.has(at))), ([at]) => steps[at].raw ? 0 : 1, served, closed)
  return start
}

/** `portions` holds what goes into the pot, one list for each plate and each box. */
export function cookPage(dish: CookbookDish, portions: readonly (readonly [food: string, grams: number][])[], book: Cookbook, cooking: Cooking, learned: Learned = {}): CookPage {
  const { foods } = book, grams = new Map<string, number>()
  for (const [food, each] of portions.flat()) grams.set(food, (grams.get(food) ?? 0) + each)
  // The steps name the new food in the place of the old one, but whoever took beans from a tin soaks none. A food that was taken off
  // leaves its steps, and a step that has none left goes.
  const recipe = stepsOf(dish, book).flatMap(([action, named, number, degrees]): typeof book.steps[string] => {
    const isSoaked = action === 'soak_overnight' || action === 'soak'
    const here = [...new Set(named.map((food) => isSoaked ? food : dish.instead?.[food] ?? food))].filter((food) => grams.has(food))
    const water = action === 'add_water' && number ? number * portions.length : number
    return named.length && !here.length ? [] : [[action, here, water, degrees]]
  })
  // What lies next to the dish has no step, and what a recipe only cuts has no place: both go onto the plate.
  const used = new Set(cookSteps(recipe, book, cooking).flatMap(({ action, holds }) => cooking.actions[action].kind === 'board' ? [] : holds))
  const beside = [...grams.keys()].filter((food) => !used.has(food)), last = recipe.at(-1)
  if (beside.length && last?.[0] === 'side') recipe[recipe.length - 1] = ['side', [...last[1], ...beside]]
  else if (beside.length) recipe.push(['side', beside])

  const plain = cookSteps(recipe, book, cooking)
  const isOver = (step: number, before: number): boolean => steps[step].after.some((each) => each === before || isOver(each, before))
  let steps: Step[] = timed(plain, dish, grams, book, cooking, learned)
  steps = warmUps(steps, cooking, isOver)
  const isNight = (step: Step) => /_overnight$/.test(step.action) || (step.how.kind === 'stand' && (step.minutes ?? 0) >= NIGHT)
  const isAhead = steps.map((step, at) => isNight(step) || steps.some((each, other) => isNight(each) && isOver(other, at)))
  steps.forEach(({ goesOn }, at) => { if (goesOn !== undefined && isAhead[at]) isAhead[goesOn] = true })

  const cards: CookCard[] = [], weighed = new Set<string>()
  let minutes = 0
  for (const ahead of [true, false]) {
    const mine = steps.flatMap((_, at) => isAhead[at] === ahead ? [at] : [])
    if (!mine.length) continue
    const start = plan(steps, mine, cooking, isOver)
    const lasts = follow(cards, steps, mine.sort((a, b) => start.get(b)! - start.get(a)! || a - b), start, ahead, (food) => {
      if (weighed.has(food)) return [food]
      weighed.add(food)
      return [food, grams.get(food)!]
    })
    if (!ahead) minutes = lasts
  }
  const isCooked = new Set(steps.flatMap(({ how, holds }) => COLD.includes(how.kind) ? [] : holds))
  return {
    cards, minutes, unsure: steps.some(({ unsure }) => unsure),
    uncooked: dish.raw ? [] : [...grams.keys()].filter((food) => (isRaw(food, book) || (foods[food]?.state === 'raw' && foods[food].tags.includes('egg'))) && !isCooked.has(food)),
  }
}

/** Goes through the steps in their order and makes the cards. Whoever cooks this way never waits without knowing what for: a clock
 * that is running calls when the next thing is due. Returns the minutes it takes. */
function follow(cards: CookCard[], steps: Step[], order: number[], back: ReadonlyMap<number, number>, ahead: boolean, weigh: (food: string) => [string, number?]): number {
  const total = back.get(order[0]) ?? 0, cardOf = new Map<number, number>(), over = new Map<number, number>()
  const clocks: { card: number; from: number; to: number; ends: boolean }[] = [], goesTo = (at: number) => steps.findIndex((step) => step.goesOn === at)
  let now = 0, saved = 0, degrees: number | undefined, was: Step | undefined
  for (const at of order) {
    const step = steps[at], { action, how, goesOn } = step, isHot = !COLD.includes(how.kind), isWarmUp = action.endsWith('_on')
    if (action === 'oven_on') {
      if (step.degrees === degrees) { over.set(at, now); continue }
      degrees = step.degrees
    }
    const needs = [...step.after, ...(goesOn === undefined ? [] : [goesOn])].filter((each) => over.has(each))
    const ready = Math.max(now, ...needs.map((each) => over.get(each)!)), planned = total - back.get(at)! - saved
    const running = clocks.filter(({ to }) => to > now)
    const isTooEarly = planned - ready >= (isWarmUp ? GAP : EARLY)
    let from = isHot && running.length && isTooEarly ? planned : ready
    // Two calls within three minutes are one: what is due a little earlier waits for the pot that is.
    const near = from > ready ? running.find(({ to }) => to >= from && to - from <= 30) : undefined
    if (near) from = near.to + (near.ends ? APART : 0)
    // With nothing on, the clock of the plan starts anew here.
    if ((isHot || step.clocked) && !isWarmUp && !running.length) saved += planned - from

    const part: CookPart = {
      action, foods: step.foods.length && !isWarmUp ? step.foods.map(weigh) : (step.foods.length ? step.foods : step.about).map((food): [string] => [food]),
      ...(step.water && { water: step.water }), ...(step.minutes && { minutes: step.minutes }), ...(step.degrees && { degrees: step.degrees }),
    }
    // One card may hold several foods for the knife, two pots of water, or what goes onto the plate at the end.
    const last = was && cards.at(-1)!, isSame = last && !step.raw && !last.wash && (action === 'water_on' ? was!.action === action : !last.start && (
      how.kind === 'board' ? was!.how.kind === 'board' && !how.form === !was!.how.form && last.parts.reduce((all, each) => all + each.foods.length, step.foods.length) <= 4
      : how.kind === 'plate' ? was!.how.kind === 'plate' || was!.action === 'season' : action === 'season' && was!.how.kind === 'bowl'))
    if (isSame) last.parts.push(part)
    else cards.push({ parts: [part], ...(ahead && { ahead: true as const }), ...(step.raw && { wash: true as const }) })
    const card = cards.length - 1
    cardOf.set(at, card)
    was = step
    if (how.place) {
      const next = goesTo(at) < 0 ? undefined : steps[goesTo(at)]
      const calls: CookCall[] = step.turn ? [{ after: step.turn, do: 'turn' }] : []
      if (step.end) calls.push({ after: step.minutes!, do: step.end })
      cards[card].start = {
        place: how.place, minutes: step.minutes ?? 2, ...(how.heat && { heat: how.heat }), ...(step.look && { look: step.look }), ...(step.stays && { stay: true as const }),
        ...(step.water && how.kind === 'pot' && goesOn === undefined && { bubbles: true as const }),
        ...(step.drains && !next?.drains && { drains: true as const }),
        ...(BY_HAND.includes(how.place) && (!next || COLD.includes(next.how.kind)) && { over: true as const }), more: step.more, key: step.key, calls,
      }
    }

    // Who opens this card: the pot it goes on in, something it needs that is just over, or else any clock that is still running.
    const own = near ?? clocks.find(({ card: each }) => goesOn !== undefined && each === cardOf.get(goesOn)) ?? clocks.find(({ card: each, to }) => to === from && needs.some((need) => cardOf.get(need) === each))
    const caller = own ?? (from - now >= EARLY ? running.filter(({ to }) => to >= from).at(-1) : undefined)
    if (caller) {
      cards[card].waits = caller.card
      const { calls } = cards[caller.card].start!, after = Math.floor((Math.min(from, caller.to) - caller.from) / 10)
      if (!calls.some((call) => call.after === after && call.do !== 'turn')) calls.push({ after, do: 'next', card })
    }
    const starts = from + step.hands, ends = starts + step.alone
    now = Math.max(now, starts)
    over.set(at, ends)
    if (step.clocked) clocks.push({ card, from: step.stays ? from : starts, to: ends, ends: !!step.end })
  }
  for (const [at, card] of cards.entries()) {
    card.start?.calls.sort((a, b) => a.after - b.after)
    // The hands stay in the meat, so they are washed once.
    if (card.wash && cards[at + 1]?.wash) delete card.wash
  }
  return Math.ceil(Math.max(now, ...over.values()) / 10)
}
