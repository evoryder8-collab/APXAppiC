/** Small things the plan's screens keep for this person in this browser: the day the plan went on to by itself until they read
 * it, that the card on the Simple page was put away, the pages the guide had when they last looked, what is on their simple plate
 * and whether it is open, the pot they do not want to cook again, that they know what a tap on the photo does, and the meal they just
 * took a dish for, which then stands open in the week. */
type Mark = 'goes-on' | 'card-away' | 'guide' | 'simple' | 'simple-on' | 'not-again' | 'photo' | 'taken'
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
