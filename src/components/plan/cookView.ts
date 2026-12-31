import { cookPage, type CookPage, type CookStart } from '../../lib/cookbook/cook.ts'
import { cookPhotos, type CardPhotos, type CookPhotos } from '../../lib/cookbook/cookPhotos.ts'
import { openCalls, type CookRun } from '../../lib/cookbook/cookRun.ts'
import { bookOf, type Cooking } from '../../lib/cookbook/cookSteps.ts'
import { findDish } from '../../lib/cookbook/dish.ts'
import { potMinutes } from '../../lib/cookbook/prep.ts'
import { inKitchen } from '../../lib/cookbook/tools.ts'
import type { Cookbook, CookbookDish, CookbookWords } from '../../lib/cookbook/types.ts'
import type { CookingMeal } from './cookStove.ts'
import type { PlateWords } from './words.ts'

export type CookTables = { cooking: Cooking; photos: CookPhotos }
/** Everything the page shows of one dish, worked out again from what was stored. */
export type CookView = { dish: CookbookDish; book: Cookbook; names: CookbookWords; page: CookPage; photos: CardPhotos[] }

/** Null for a dish this cookbook does not have, or no longer has steps for. */
export function cookView({ pot, appliances, others, learned, batch }: Pick<CookingMeal, 'pot' | 'appliances' | 'others' | 'learned' | 'batch'>, kit: { book: Cookbook; names: CookbookWords }, { cooking, photos }: CookTables): CookView | null {
  const added = Object.entries(others ?? {}), found = findDish(pot.dish, [], kit.book)
  if (!found) return null
  const book = added.length ? bookOf(pot, { ...kit.book, foods: { ...kit.book.foods, ...Object.fromEntries(added.map(([key, { food }]) => [key, food])) } }) : kit.book
  const names = added.length ? { ...kit.names, foods: { ...kit.names.foods, ...Object.fromEntries(added.map(([key, { name }]) => [key, name])) } } : kit.names
  const plain = inKitchen(found, { appliances }, book), dish = batch ? { ...plain, ...potMinutes(plain, pot.foods, book, cooking) } : plain, page = cookPage(dish, pot, book, cooking, learned)
  return page.cards.length ? { dish, book, names, page, photos: cookPhotos(page, dish, book, photos) } : null
}

// Where the page stands and goes on by itself. CookPlace.swift does the same on the iPhone.

/** The call that opens this card: the one that names it, or else the end of what it waits for. */
function opening({ cards }: CookPage, card: number): number {
  const { waits } = cards[card], calls = waits === undefined ? [] : cards[waits].start?.calls ?? [], named = calls.findIndex((each) => each.card === card)
  if (named >= 0) return named
  const ends = calls.map((each) => each.do !== 'turn' && each.do !== 'next').lastIndexOf(true)
  return ends >= 0 ? ends : calls.map((each) => each.do).lastIndexOf('next')
}

/** Whether the call that opens this card is still to come. */
export function isWaiting(page: CookPage, run: CookRun, card: number): boolean {
  const { waits } = page.cards[card], call = opening(page, card)
  return waits !== undefined && call >= 0 && !run[card] && !run[waits]?.answered.includes(call)
}

/** The next card, unless it waits for a call: then only the stove works, and the page stays. After the last one comes the plate. */
function nextAfter(page: CookPage, run: CookRun, after: number): number | null {
  const next = page.cards.findIndex((_, card) => card > after && !run[card])
  if (next < 0) return openCalls(page, run).length ? null : page.cards.length
  return isWaiting(page, run, next) ? null : next
}

/** The card for whoever opens the page again. */
export function placeOf(page: CookPage, run: CookRun): number {
  const last = Math.max(-1, ...Object.keys(run).map(Number))
  return last < 0 ? 0 : nextAfter(page, run, last) ?? last
}

/** Where the page goes after a tap, from the card in front of the eyes. Null leaves it where it is. */
export function goesOn(page: CookPage, old: CookRun, run: CookRun, here: number): number | null {
  const started = Object.keys(run).map(Number).filter((card) => !old[card])
  if (started.length) return nextAfter(page, run, Math.max(...started))
  const still = openCalls(page, run), closed = openCalls(page, old).find((was) => !still.some(({ card, call }) => card === was.card && call === was.call))
  if (!closed || closed.what.do === 'turn') return null
  const opened = page.cards.findIndex(({ waits }, card) => waits === closed.card && !run[card] && opening(page, card) === closed.call)
  return opened >= 0 ? opened : here === closed.card ? nextAfter(page, run, here) : null
}

/** The word on the button that starts this clock. */
export const tapWord = ({ bubbles, place }: CookStart): string => bubbles ? 'tap_bubbles' : `tap_${place}`

/** "12 min", and the seconds of the last minute. */
export const timeLeft = (left: number, plate: Pick<PlateWords, 'time'>): string =>
  left > 59_000 ? plate.time(Math.ceil(left / 60_000)) : `0:${String(Math.max(0, Math.ceil(left / 1000))).padStart(2, '0')}`

/** What was tapped between two runs: at which card, and the word on that button. */
export function lastTap(page: CookPage, old: CookRun, run: CookRun): { card: number; word: string } | null {
  for (const card of Object.keys(run).map(Number)) {
    const { start } = page.cards[card] ?? {}, was = old[card], now = run[card]
    if (!start) continue
    if (!was) return { card, word: tapWord(start) }
    const done = now.answered.find((call) => !was.answered.includes(call))
    if (done !== undefined) return { card, word: `yes_${start.calls[done].do}` }
    if (now.shift !== was.shift) return { card, word: `no_${openCalls(page, old).find((each) => each.card === card)!.what.do}` }
  }
  return null
}
