/** Arithmetic that gives the same answer in Swift: a half rounds up, days are plain dates, chance comes from the seed. */

export const round = (value: number): number => Math.floor(value + 0.5)
export const clamp = (value: number, low: number, high: number): number => Math.min(high, Math.max(low, value))
/** Text in the order of its characters, the same on every device and in every language. */
export const inOrder = (a: string, b: string): number => (a < b ? -1 : a > b ? 1 : 0)

export const addDays = (day: string, count: number): string =>
  new Date(Date.parse(day) + count * 86_400_000).toISOString().slice(0, 10)
export const daysBetween = (from: string, to: string): number => (Date.parse(to) - Date.parse(from)) / 86_400_000

export const minuteOfDay = (clock: string): number => Number(clock.slice(0, 2)) * 60 + Number(clock.slice(3, 5))

/** Park and Miller's generator: whole numbers only, so every machine draws the same row. */
export function dice(seed: number): (sides: number) => number {
  let state = Math.floor(Math.abs(seed)) % 2147483646 + 1
  return (sides) => {
    state = state * 16807 % 2147483647
    return state % sides
  }
}
