import { useState } from 'react'
import { eatingMinutes, nextMinutes, paceOn, type EatenMeal, type EatingTimes } from '../../lib/eatingTime'
import { clockToMinute, minutesEating, minuteToClock } from '../../lib/mealTiming'

/** Beside "Meal finished at": about when the meal started. A tap corrects it, and one sentence says what that taught. */
export function MealStartLine({ meal, finished, started, saved, mealId, times, day, onChange, t }: {
  meal: EatenMeal; finished: string; started: string | null; saved: string | null; mealId: string | null; times: EatingTimes; day: string
  onChange: (started: string) => void; t: (text: string) => string
}) {
  const [open, setOpen] = useState(false)
  const guess = minuteToClock(clockToMinute(finished) - eatingMinutes(meal, paceOn(times, day)))
  const minutes = started === null ? null : minutesEating(started, finished)
  const { [mealId ?? '']: _own, ...others } = times
  return (
    <div className="mt-1 text-xs font-semibold text-ink-soft">
      {open ? (
        <label className="flex min-h-11 items-center gap-2">
          {t('You started at')}
          <input type="time" autoFocus value={started ?? guess} onChange={(event) => onChange(event.target.value)}
            className="rounded-xl border border-amber-100/90 bg-white/72 px-2 py-1 font-mono text-sm font-black text-ink outline-none" />
        </label>
      ) : (
        <button type="button" onClick={() => setOpen(true)} className="min-h-11 text-left underline decoration-dotted underline-offset-4">
          {started !== null && minutes ? t('You started at {time}').replace('{time}', started) : t('You started about {time}').replace('{time}', guess)}
        </button>
      )}
      <p role="status">
        {started !== null && (minutes
          ? started !== saved && t('Next time the app counts on about {minutes} min for a meal like this.').replace('{minutes} ', `${nextMinutes(others, meal, minutes)}\u00a0`)
          : t('This start does not fit the finish time.'))}
      </p>
    </div>
  )
}
