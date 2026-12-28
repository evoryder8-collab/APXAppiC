/** Time as a person says it: "45 s", "30 min", "1:30 min". Every stored value stays in seconds.
 *  The rules of EffortTime.swift, so a set reads the same on the phone and here. */

const pad = (seconds: number): string => String(seconds).padStart(2, '0')

export function effortTime(seconds: number): string {
  const total = Math.max(0, Math.round(seconds))
  if (total < 60) return `${total} s`
  return total % 60 === 0 ? `${total / 60} min` : `${Math.floor(total / 60)}:${pad(total % 60)} min`
}

/** A running clock: "1:30", "0:45". */
export function clockText(seconds: number): string {
  const total = Math.max(0, Math.ceil(seconds))
  return `${Math.floor(total / 60)}:${pad(total % 60)}`
}

/** A target planned in seconds that nobody would say in seconds: 180 is "3 min". A range such as 60 to 90 seconds,
 *  and anything under a minute, already reads right. */
export function plannedTime(exercise: { rep_min: number; rep_max: number; rep_unit: string }): string | null {
  const low = Math.min(exercise.rep_min, exercise.rep_max)
  const high = Math.max(exercise.rep_min, exercise.rep_max)
  if (exercise.rep_unit !== 'seconds' || low < 60) return null
  if (low === high) return effortTime(low)
  return low % 60 === 0 && high % 60 === 0 ? `${low / 60}-${high / 60} min` : null
}

/** The two boxes of the time field as one time. "30" and nothing is half an hour, nothing and "90" is 1:30 min. */
export function typedTime(minutes: string, seconds: string): number | null {
  return minutes === '' && seconds === '' ? null : Number(minutes) * 60 + Number(seconds)
}

/** One press of plus or minus: a hold moves by 5 seconds, a few minutes by half a minute, a walk by 5 minutes. */
export function steppedTime(seconds: number | null | undefined, up: boolean, long = false): number {
  if (!seconds || seconds < 0) return long ? 600 : 30
  const near = up ? seconds : seconds - 1
  const step = near < 120 ? 5 : near < 600 ? 30 : 300
  return up ? (Math.floor(near / step) + 1) * step : Math.max(5, Math.floor(near / step) * step)
}
