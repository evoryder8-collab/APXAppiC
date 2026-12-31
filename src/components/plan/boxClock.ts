/** The clock that runs until the boxes of a pot are in the cold. It is kept in this browser next to the stove (cookStove.ts), because
 * the kitchen where they stand open is this one. The iPhone keeps it in CookStove.swift. */
export type BoxClock = {
  /** When the boxes have to be in the cold. */
  ends: number
  /** The day the pot was planned for, for "Not cooked yet". */
  day: string
  /** Grams of the cooked food, when somebody put it on a scale. */
  weighed?: number
}
export type BoxClocks = Record<string, BoxClock>

/** The stove listens to every key that begins like this one. */
const key = (owner: string) => `fitrmax.cook-along.cooling.${owner}`
/** Nobody is called for boxes of yesterday. */
const FORGOTTEN = 12 * 60 * 60_000

export function readClocks(owner: string | undefined, now = Date.now()): BoxClocks {
  try {
    const all = JSON.parse(owner && localStorage.getItem(key(owner)) || '{}') as BoxClocks
    return Object.fromEntries(Object.entries(all).filter(([, clock]) => typeof clock?.ends === 'number' && typeof clock.day === 'string' && now - clock.ends <= FORGOTTEN))
  } catch { return {} }
}

/** Null when the boxes are away. */
export function saveClock(owner: string, batch: string, clock: BoxClock | null) {
  const { [batch]: _old, ...others } = readClocks(owner), all = clock ? { ...others, [batch]: clock } : others
  try {
    if (Object.keys(all).length) localStorage.setItem(key(owner), JSON.stringify(all))
    else localStorage.removeItem(key(owner))
  } catch { return } // Without storage nobody is called, and the page still says what goes where.
  // The browser tells only the other tabs.
  window.dispatchEvent(new StorageEvent('storage', { key: key(owner) }))
}

/** Calls `hear` when a clock of this person starts or goes, in another tab too. */
export function hearClocks(owner: string, hear: () => void): () => void {
  const listen = (event: StorageEvent) => { if (!event.key || event.key === key(owner)) hear() }
  window.addEventListener('storage', listen)
  return () => window.removeEventListener('storage', listen)
}

/** "48:12" */
export const clockFace = (left: number): string => {
  const seconds = Math.max(0, Math.ceil(left / 1000))
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`
}
