import type { SimpleParts } from '../../lib/cookbook/day.ts'
import type { SimpleChoice } from '../../lib/cookbook/simple.ts'

export type Parts = Pick<SimpleChoice, 'protein' | 'side' | 'green'> & { /** Salt, pepper and lemon in every kitchen. */ isPlain: boolean }
/** Nothing there is processed, and its own seasoning is rosemary and lemon already. */
export const PURE = 'pure'
export const PLAIN = 'plain'

/** Reads what `keep` wrote, or the parts of a plate in the plan. */
export const partsFrom = (kept: string | null): Partial<Parts> => {
  const [protein, side, green, style] = kept?.split(':') ?? []
  return { protein, side, green, isPlain: style === PLAIN }
}
export const keep = ({ protein, side, green, kitchen }: Pick<SimpleChoice, 'protein' | 'side' | 'green' | 'kitchen'>): string => [protein, side, green, kitchen].join(':')

/** The seasoning: that of the kitchen, or none. */
export const seasoning = ({ isPlain }: Partial<Parts>, kitchen: string): string => isPlain && kitchen !== PURE ? PLAIN : kitchen

/** What the person picked, as long as they can have it here, else what they eat most. Null when one of the three has nothing for them. */
export function partsOf(picked: Partial<Parts>, { proteins, sides, greens }: SimpleParts): Parts | null {
  const of = (part: string | undefined, all: readonly string[]) => part && all.includes(part) ? part : all[0]
  const protein = of(picked.protein, proteins), side = of(picked.side, sides), green = of(picked.green, greens)
  return protein && side && green ? { protein, side, green, isPlain: !!picked.isPlain } : null
}
