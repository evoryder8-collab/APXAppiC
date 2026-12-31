import { eatingMinutes, nextMinutes, paceOn, type EatenMeal, type EatingTimes } from '../../lib/eatingTime'
import { clockToMinute, minutesEating, minuteToClock } from '../../lib/mealTiming'

/** Beside "Meal finished at": about when the meal started. A tap corrects it, and one sentence says what that taught. */
export function MealStartLine({ meal, finished, started, saved, mealId, times, day, onChange, t }: {
  meal: EatenMeal; finished: string; started: string | null; saved: string | null; mealId: string | null; times: EatingTimes; day: string
  onChange: (started: string | null) => void; t: (text: string) => string
}) {
  const minutes = started === null ? null : minutesEating(started, finished)
  const label = t(minutes ? 'You started at' : 'You started about')
  const { [mealId ?? '']: _own, ...others } = times
  return (
    <div className="mt-2 text-xs font-semibold text-ink-soft">
      <label className="flex min-h-11 flex-wrap items-center gap-x-2">
        {label}
        <input
          type="time"
          value={started ?? minuteToClock(clockToMinute(finished) - eatingMinutes(meal, paceOn(times, day)))}
          onChange={(event) => onChange(event.target.value)}
          onBlur={() => { if (!started) onChange(saved) }}
          aria-label={label}
          className="min-h-11 bg-transparent font-mono text-sm font-black text-ink outline-none"
        />
      </label>
      <p role="status">
        {started && (minutes
          ? started !== saved && t('Next time the app counts on about {minutes} min for a meal like this.').replace('{minutes} ', `${nextMinutes(others, meal, minutes)}\u00a0`)
          : t('This start does not fit the finish time.'))}
      </p>
    </div>
  )
}
