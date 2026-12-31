import { learnMore, type CookCall, type CookPage, type Learned } from './cook.ts'

/** What happens at the stove while someone cooks along: which clocks run, who calls and when, and what an answer does. The page
 * says what could happen (cook.ts), this holds what did. The iPhone does the same in CookRun.swift, and its lock screen, its alarms
 * and the Watch ask the same functions. Every time is a moment in milliseconds, so a closed app and an empty battery lose nothing. */

export type CookClock = {
  /** The tap "It's in the pan". */
  from: number
  /** By how much the calls that are still open come later than the page says, in milliseconds. */
  shift: number
  /** The calls that were answered, by their place in `start.calls`. */
  answered: number[]
  /** How often the answer was "Not yet". */
  again: number
}
/** By card. */
export type CookRun = Record<number, CookClock>

export type OpenCall = { card: number; call: number; at: number; what: CookCall }

const MINUTE = 60_000
/** Whoever did not answer for so long hears it once more, in words that save the food. */
export const LATE = MINUTE
/** What burns first when nobody comes. */
const PLACES = ['pan', 'grill', 'oven', 'air_fryer', 'toaster', 'pot']

/** Where that card has a clock of its own, starting it is the answer. */
const isOpen = (run: CookRun, card: number, call: number, { do: what, card: next }: CookCall): boolean =>
  !run[card].answered.includes(call) && !(what === 'next' && run[next!])

/** Every call that is still to come or waits for an answer, the soonest first. */
export function openCalls({ cards }: Pick<CookPage, 'cards'>, run: CookRun): OpenCall[] {
  return cards.flatMap(({ start }, card) => !run[card] || !start ? [] : start.calls.flatMap((what, call) =>
    isOpen(run, card, call, what) ? [{ card, call, at: run[card].from + run[card].shift + what.after * MINUTE, what }] : []))
    .sort((a, b) => a.at - b.at || a.card - b.card || a.call - b.call)
}

/** The one that needs the person now. Only one at a time: what can burn comes before what keeps warm. */
export function callNow(page: Pick<CookPage, 'cards'>, run: CookRun, now: number): OpenCall | undefined {
  const urgency = ({ what, card }: OpenCall) => {
    const place = PLACES.indexOf(page.cards[card].start!.place)
    return what.do === 'next' ? PLACES.length + 1 : place < 0 ? PLACES.length : place
  }
  return openCalls(page, run).filter(({ at }) => at <= now).sort((a, b) => urgency(a) - urgency(b) || a.at - b.at)[0]
}

/** "It's in the pan". A second tap changes nothing. */
export const startClock = (run: CookRun, card: number, now: number): CookRun =>
  run[card] ? run : { ...run, [card]: { from: now, shift: 0, answered: [], again: 0 } }

/** `isDone` is the first answer, the other one is "Not yet". Whoever sees it earlier may answer earlier. */
export function answer(page: Pick<CookPage, 'cards'>, run: CookRun, { card, call }: Pick<OpenCall, 'card' | 'call'>, isDone: boolean, now: number): CookRun {
  const open = openCalls(page, run).find((each) => each.card === card && each.call === call)
  if (!open) return run // answered on the Watch a moment ago
  const clock = run[card], start = page.cards[card].start!, late = now - open.at
  return {
    ...run, [card]: !isDone ? { ...clock, again: clock.again + 1, shift: clock.shift + Math.max(late, 0) + start.more * MINUTE }
      // The other side gets its whole time, however late it was turned.
      : { ...clock, answered: [...clock.answered, call], shift: clock.shift + (open.what.do === 'turn' ? Math.max(late, 0) : 0) },
  }
}

/** Nothing here needs the person any more. */
export const isOff = (page: Pick<CookPage, 'cards'>, run: CookRun, card: number): boolean =>
  !!run[card] && page.cards[card].start!.calls.every((what, call) => !isOpen(run, card, call, what))

/** What this stove taught, for the next time. */
export const learnedFrom = ({ cards }: Pick<CookPage, 'cards'>, run: CookRun, learned: Learned): Learned =>
  cards.reduce((all, { start }, card) => Array.from({ length: run[card]?.again ?? 0 }).reduce<Learned>((each) => learnMore(each, start!), all), learned)
