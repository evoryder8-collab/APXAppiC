/* Markdown export for AI program assessment: Blob download + clipboard. */
import { format } from 'date-fns'
import type { AppData, ProgramSlug } from './types'
import { approachRamp } from './plan.ts'
import type { LoggedFoodEntry, LoggedMeal } from './food'
import { analyzeMealTiming, fallbackMealTime, timedMeal, zonedClock } from './mealTiming.ts'
import { normalizeMealRhythmHistory } from './mealRhythm.ts'
import { workoutLogsInPerformedOrder } from './workoutLogOrder.ts'
import { withoutWorkoutTimingMetadata } from './workoutTimingMetadata.ts'
import { withoutReplays } from './strengthProgress.ts'
import { effortTime } from './effortTime.ts'
import { descriptorForExercise } from './exerciseLogging.ts'

export interface MealTimingReportContext {
  meals: LoggedMeal[]
  entries: LoggedFoodEntry[]
  timeZone: string
  fallbackTimes?: Record<string, string>
}

export function buildReport(
  data: AppData,
  slug: ProgramSlug,
  fromIso: string,
  toIso: string,
  mealTiming?: MealTimingReportContext,
): string {
  const program = data.programs.find((p) => p.slug === slug)
  const dayById = new Map(data.program_days.map((d) => [d.id, d]))
  const exById = new Map(data.exercises.map((e) => [e.id, e]))
  const lines: string[] = []

  lines.push(`# FITR MAX training report: ${program?.name ?? slug}`)
  lines.push(`Range: ${fromIso} to ${toIso}. Generated ${format(new Date(), 'yyyy-MM-dd HH:mm')}.`)
  lines.push('')

  /* Calendar overview */
  lines.push('## Calendar overview')
  const owner = data.profile?.user_id ?? data.settings?.user_id
  // A replayed receipt is the same workout saved twice; it is listed once, as every count reads it.
  const sessions = withoutReplays(data.workout_sessions.filter((s) => s.user_id === owner))
    .filter((s) => s.date >= fromIso && s.date <= toIso)
    .sort((a, b) => a.date.localeCompare(b.date))
  const deloads = new Set(data.deload_marks.map((m) => m.date))
  for (const s of sessions) {
    const day = dayById.get(s.program_day_id)
    const flags = [
      s.is_lite ? 'Lite' : 'Full',
      s.is_deload || deloads.has(s.date) ? 'DELOAD' : null,
      s.is_event_recovery ? 'EVENT RECOVERY' : null,
      approachRamp(s.date, data.events) != null ? 'event window' : null,
      s.completed ? `completed, quality ${(s.quality_score * 100).toFixed(0)}%` : 'planned only',
    ].filter(Boolean)
    lines.push(`- ${s.date}: ${day?.name ?? '?'} (${flags.join(', ')})`)
  }
  if (data.events.length) {
    lines.push('')
    lines.push('### Events')
    for (const ev of data.events) {
      lines.push(`- ${ev.name} (${ev.type}), ${ev.start_date} to ${ev.end_date}`)
    }
  }
  lines.push('')

  /* Sessions with logs */
  lines.push('## Logged sessions')
  for (const s of sessions) {
    if (!s.completed) continue
    const day = dayById.get(s.program_day_id)
    lines.push(`### ${s.date}: ${day?.name ?? '?'}${s.is_lite ? ' (Lite)' : ''}`)
    const notes = withoutWorkoutTimingMetadata(s.notes)
    if (notes) lines.push(`Notes: ${notes}`)
    const logs = workoutLogsInPerformedOrder(data, s.id)
    let currentName = ''
    for (const l of logs) {
      const name = l.exercise_name || exById.get(l.exercise_id ?? '')?.name || 'Exercise'
      if (name !== currentName) {
        lines.push(`- **${name}**`)
        currentName = name
      }
      if (l.skipped) {
        lines.push(`  - Set ${l.set_no}: skipped`)
      } else {
        // A blank load is bodyweight only on a bodyweight movement; elsewhere it is unknown and stays unsaid.
        const bodyweight = descriptorForExercise({ name, movement_id: l.movement_id }).kind === 'bodyweight'
          && !`${name} ${l.movement_id ?? ''}`.toLowerCase().includes('weighted')
        const bits = [
          l.weight_kg != null ? `${l.weight_kg} kg` : bodyweight ? 'bodyweight' : null,
          l.duration_seconds != null ? effortTime(l.duration_seconds) : null,
          l.reps != null ? `${l.reps} reps` : null,
          l.rir === 0 && l.rir_defaulted ? 'RIR 0 (assumed)' : l.rir != null ? `RIR ${l.rir}` : null,
          l.override_flag ? 'guardian override' : null,
        ].filter(Boolean)
        lines.push(`  - Set ${l.set_no}: ${bits.length > 0 ? bits.join(', ') : '\u2014'}`)
      }
    }
    lines.push('')
  }

  /* Daily logs */
  lines.push('## Daily logs')
  const dailies = data.daily_logs
    .filter((d) => d.date >= fromIso && d.date <= toIso)
    .sort((a, b) => a.date.localeCompare(b.date))
  for (const d of dailies) {
    lines.push(
      `- ${d.date}: ${d.kcal ?? '?'} kcal, P ${d.protein_g ?? '?'} g, F ${d.fat_g ?? '?'} g, C ${d.carbs_g ?? '?'} g, water ${d.water_l} L`,
    )
  }
  lines.push('')

  const rhythmDays = Object.values(normalizeMealRhythmHistory(data.settings?.addons.meal_rhythm_history))
    .filter((day) => day.date >= fromIso && day.date <= toIso)
    .sort((left, right) => left.date.localeCompare(right.date))
  lines.push('## Closed-day meal consistency')
  for (const day of rhythmDays) {
    lines.push(
      `- ${day.date}: ${day.logged_meals}/${day.expected_meals} configured meals, completion ${day.completion_score}/100, timing ${day.timing_score ?? '?'} / 100, combined rhythm ${day.rhythm_score}/100, verdict ${day.verdict.replaceAll('_', ' ')}, first meal ${day.first_meal_at ?? 'not recorded'}, last meal ${day.last_meal_at ?? 'not recorded'}, timezone ${day.time_zone}.`,
    )
  }
  if (rhythmDays.length === 0) lines.push('- No closed-day meal verdicts were available in this range.')
  lines.push('')

  if (mealTiming) {
    const meals = mealTiming.meals
      .filter((meal) => meal.local_date >= fromIso && meal.local_date <= toIso)
      .sort((left, right) => left.local_date.localeCompare(right.local_date) || left.logged_at.localeCompare(right.logged_at))
    const mealIds = new Set(meals.map((meal) => meal.id))
    const entries = mealTiming.entries.filter((entry) => mealIds.has(entry.meal_id))
    const timed = meals.map((meal) => timedMeal(
      meal,
      entries,
      mealTiming.timeZone,
      mealTiming.fallbackTimes?.[meal.id] ?? fallbackMealTime(meal),
    ))
    const analysis = analyzeMealTiming({
      meals,
      entries,
      sessions: data.workout_sessions.filter((session) => session.date >= fromIso && session.date <= toIso),
      timeZone: mealTiming.timeZone,
      fallbackTimes: mealTiming.fallbackTimes,
      eatingTimes: data.settings?.addons.eating_times,
    })

    lines.push('## Meal timing and pre-workout context')
    lines.push(`Timezone: ${mealTiming.timeZone}.`)
    lines.push(`Meal finishes recorded: ${analysis.recordedMeals}. Scheduled times without a recorded finish: ${analysis.estimatedMeals}.`)
    if (analysis.typicalVariationMinutes != null) {
      lines.push(`Typical within-slot timing variation: ${analysis.typicalVariationMinutes} minutes. Rhythm score: ${analysis.rhythmScore ?? '?'} / 100.`)
    }
    if (analysis.workoutsWithContext > 0) {
      lines.push(`Workout starts with meal context: ${analysis.workoutsWithContext}. Comfort window ${analysis.readyStarts}, tradeoff window ${analysis.transitionStarts}, settling window ${analysis.settlingStarts}.`)
      lines.push(`Average interval from the latest completed meal to training: ${analysis.averageWaitMinutes ?? '?'} minutes.`)
    }
    lines.push('')
    lines.push('### Meals')
    for (const item of timed) {
      lines.push(
        `- ${item.meal.local_date} ${item.time}: ${item.meal.display_name}, ${Math.round(item.meal.total_kcal)} kcal, P ${Math.round(item.meal.total_protein_g)} g, C ${Math.round(item.meal.total_carbs_g)} g, F ${Math.round(item.meal.total_fat_g)} g. Timing source ${item.timingSource.replaceAll('_', ' ')}. Finished ${item.finishedAt ? zonedClock(item.finishedAt, mealTiming.timeZone).time : 'not recorded'}. Comfort estimate ${item.window.transitionAfterMinutes} to ${item.window.readyAfterMinutes} minutes.`,
      )
    }
    if (timed.length === 0) lines.push('- No structured meal timing was recorded in this range.')
    lines.push('')
    lines.push('### Workout timing relative to meals')
    for (const relation of analysis.workoutRelations) {
      const start = zonedClock(relation.startedAt, mealTiming.timeZone).time
      lines.push(relation.mealId
        ? `- ${relation.date} ${start}: started ${relation.waitedMinutes} minutes after ${relation.mealName}. Zone: ${relation.zone}.`
        : `- ${relation.date} ${start}: no reliably recorded earlier meal on this day.`)
    }
    if (analysis.workoutRelations.length === 0) lines.push('- No workout start timestamps were available in this range.')
    lines.push('')
    lines.push('### Post-workout nutrition timing')
    lines.push(`Completed workouts with timestamps: ${analysis.completedWorkouts}. Post-workout meal finishes recorded: ${analysis.recoveryMealsRecorded}.`)
    if (analysis.recoveryTimingScore != null) {
      lines.push(`Average post-workout timing context: ${analysis.recoveryTimingScore} / 100. Average gap from the workout to about when the meal started: ${analysis.averageRecoveryGapMinutes ?? '?'} minutes.`)
    }
    for (const relation of analysis.postWorkoutRelations) {
      const completed = zonedClock(relation.completedAt, mealTiming.timeZone).time
      if (relation.source === 'recorded_finish' && relation.mealFinishedAt) {
        const finished = zonedClock(relation.mealFinishedAt, mealTiming.timeZone).time
        lines.push(`- ${relation.date}: workout ended ${completed}; ${relation.mealName ?? 'next meal'} finished ${finished}, started about ${relation.gapMinutes} minutes after the workout; timing context ${relation.timingScore} / 100.`)
      } else {
        lines.push(`- ${relation.date}: workout ended ${completed}; no post-workout meal finish was recorded.`)
      }
    }
    if (analysis.postWorkoutRelations.length === 0) lines.push('- No completed workout timestamps were available in this range.')
    lines.push('')
  }

  /* RPG snapshot */
  const snap = data.rpg_snapshots[data.rpg_snapshots.length - 1]
  if (snap) {
    lines.push('## Current RPG stats')
    lines.push(`- Overall: ${snap.overall}`)
    lines.push(`- Health: ${snap.health}`)
    lines.push(`- Joint Health Balance: ${snap.joint}`)
    lines.push(`- Flexibility: ${snap.flexibility}`)
    lines.push(`- Endurance & VO2max: ${snap.endurance}`)
    lines.push(
      `- Strength: ${snap.strength} (upper ${snap.strength_upper} / core ${snap.strength_core ?? Math.round((snap.strength_upper + snap.strength_lower) * 5) / 10} / lower ${snap.strength_lower})`,
    )
  }
  return lines.join('\n')
}

export function downloadReport(markdown: string, filename: string): void {
  const blob = new Blob([markdown], { type: 'text/markdown;charset=utf-8' })
  const url = URL.createObjectURL(blob)
  const a = document.createElement('a')
  a.href = url
  a.download = filename
  document.body.appendChild(a)
  a.click()
  a.remove()
  URL.revokeObjectURL(url)
}

export async function copyReport(markdown: string): Promise<boolean> {
  try {
    await navigator.clipboard.writeText(markdown)
    return true
  } catch {
    return false
  }
}
