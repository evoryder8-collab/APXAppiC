/** Small things the plan's screens keep for this person in this browser: the day the plan went on to by itself until they read
 * it, and that the card on the Simple page was put away. */
type Mark = 'goes-on' | 'card-away'
const key = (mark: Mark, owner: string) => `fitrmax.meal-plan.${mark}.${owner}`

export function planMark(mark: Mark, owner: string | undefined): string | null {
  try { return owner ? localStorage.getItem(key(mark, owner)) : null } catch { return null }
}

export function savePlanMark(mark: Mark, owner: string, value: string | null) {
  try {
    if (value === null) localStorage.removeItem(key(mark, owner))
    else localStorage.setItem(key(mark, owner), value)
  } catch { /* Without storage the line or the card is only there once more. */ }
}
