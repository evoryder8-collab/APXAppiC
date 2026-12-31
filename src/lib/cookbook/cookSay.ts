import type { CookPage } from './cook.ts'
import type { CardPhotos } from './cookPhotos.ts'
import type { OpenCall } from './cookRun.ts'
import type { Cookbook, CookbookWords, PlannedDish } from './types.ts'

/** A call in words: what it is about, what to do, how it should look, and the answers. */
export type SaidCall = {
  food: string; title: string; look: string
  /** Instead of `look` once nobody came for a minute: what saves the food. */
  late: string
  yes: string; no?: string; photo?: string
}

/** "Rice, dry" is no longer dry in the pot. */
export const shortName = (name: string): string => name.split(/[,(（、]/)[0].trim()

/** The page, the lock screen and the Watch say the same. So does the iPhone in CookSay.swift. */
export function sayCall({ card, what }: OpenCall, page: CookPage, photos: readonly CardPhotos[], pot: Pick<PlannedDish, 'foods'>, book: Pick<Cookbook, 'foods'>, words: CookbookWords): SaidCall {
  const { cook, actions } = words, grams = new Map(pot.foods), isNext = what.do === 'next', about = isNext ? what.card! : card
  const heaviest = (all: readonly string[]) => all.reduce<string | undefined>((top, food) => top === undefined || (grams.get(food) ?? 0) > (grams.get(top) ?? 0) ? food : top, undefined)
  const { parts } = page.cards[about], here = parts.flatMap(({ foods }) => foods.map(([food]) => food)), start = page.cards[card].start!
  // Chicken that only simmers on is not named on the card, and still it is the one to cut open. And the fish flakes, not the potato below it.
  const asked = what.do === 'check' ? 'meat' : (what.do === 'off' || what.do === 'out') && start.look === 'flakes' ? 'fish' : undefined
  const named = asked ? [...grams.keys()].filter((food) => book.foods[food]?.state === 'raw' && book.foods[food].tags.includes(asked)) : []
  const food = heaviest(named) ?? heaviest(here), photo = (what.do === 'turn' || isNext ? undefined : photos[card]?.done) ?? photos[about]?.card[0]
  return {
    food: food ? shortName(words.foods[food] ?? food) : '', title: cook[`call_${what.do}`],
    look: isNext ? actions[parts[0].action] : what.do === 'turn' ? cook.turn_look : cook[`look_${start.look}`] ?? '',
    late: cook[`late_${what.do}`], yes: cook[`yes_${what.do}`], ...(!isNext && { no: cook[`no_${what.do}`] }), ...(photo && { photo }),
  }
}
