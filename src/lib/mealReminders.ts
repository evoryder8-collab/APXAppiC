import { addDays, format, parseISO } from 'date-fns'
import { displayFoodName, type FoodPreference, type FoodRecord, type LoggedFoodEntry, type LoggedMeal } from './food.ts'
import type { IntroLanguage } from './introLanguage.ts'
import { loggedKind, mealBlockLabel, normalizeMealBlockSettings, plannedKind, type MealBlockKind } from './mealBlocks.ts'
import type { AppData, Supplement } from './types.ts'
import { LAST_MEAL_DAYS, usualMeals } from './usualMeal.ts'

export interface ReminderFoods {
  meals: LoggedMeal[]
  entries: LoggedFoodEntry[]
  foods: FoodRecord[]
  preferences: FoodPreference[]
  /** The dish the meal plan has for this meal. The cookbook is only read when a reminder needs its name. */
  fromPlan?: (day: string, meal: MealBlockKind) => Promise<{ name: string; kcal: number; /** "From the freezer" */ from?: string } | null> | null
  /** The boxes of a big pot, in one message. Missing without a pot. */
  evening?: () => Promise<{ title: string; text: string } | null>
}

export interface Reminder {
  key: string
  /** Minutes after midnight in the account's time zone. */
  minute: number
  title: string
  /** Null when there is nothing to say after all. */
  body: () => string | Promise<string | { title: string; text: string } | null>
}

/** When nobody is reminded after five, half past seven, as on the iPhone. */
const FIVE = 17 * 60, EVENING = 19.5 * 60
const minutes = (clock: string): number => Number(clock.slice(0, 2)) * 60 + Number(clock.slice(3, 5))
const list = (names: string[]): string => names.slice(0, 3).join(', ') + (names.length > 3 ? ` +${names.length - 3}` : '')

/** The iPhone's times for supplements: their clock, their distance to training, or the part of the day they are named after. */
function supplementTimes(data: AppData): Map<number, Supplement[]> {
  const training = minutes(data.profile?.training_time ?? '19:00')
  const wake = data.hydration_preferences?.quiet_hours_end_minutes ?? 8 * 60
  const sleep = data.hydration_preferences?.quiet_hours_start_minutes ?? 21 * 60 + 30
  const time = (supplement: Supplement): number => {
    if (supplement.clock_time) return minutes(supplement.clock_time)
    if (supplement.offset_min) return training + supplement.offset_min
    if (['Morning', 'Any time', 'With food'].includes(supplement.group_label)) return wake
    if (['Evening', 'Before bed'].includes(supplement.group_label)) return Math.min(sleep > wake ? sleep : sleep + 1_440, 1_440) - 60
    return training
  }
  const times = new Map<number, Supplement[]>()
  const parts = new Map<string, number>()
  for (const supplement of data.supplements.filter((value) => !value.archived).sort((left, right) => time(left) - time(right))) {
    // One label can hold a morning and an evening dose: more than an hour later is a time of its own.
    const first = parts.get(supplement.group_label), own = time(supplement)
    const start = first != null && own - first <= 60 ? first : own
    parts.set(supplement.group_label, start)
    const minute = Math.min(1_439, Math.max(0, start))
    times.set(minute, [...times.get(minute) ?? [], supplement])
  }
  return times
}

/** The meals and supplement times of `day` that still wait for an answer, by the rule of the iPhone's MealReminders. */
export function openReminders(data: AppData, food: ReminderFoods, day: string, language: IntroLanguage, t: (text: string) => string): Reminder[] {
  const since = format(addDays(parseISO(day), -LAST_MEAL_DAYS), 'yyyy-MM-dd')
  const lately = food.meals.filter((meal) => meal.local_date >= since && meal.local_date <= day)
  const ticked = new Set(data.meal_logs.filter((log) => log.date === day).map((log) => log.meal_id))
  const answered = new Set([
    ...lately.filter((meal) => meal.local_date === day).map(loggedKind),
    ...data.meals.filter((meal) => ticked.has(meal.id)).map(plannedKind),
  ])
  const planned = (kind: string) => data.meals.filter((meal) => plannedKind(meal) === kind).sort((left, right) => left.time.localeCompare(right.time))[0]

  const theirs = normalizeMealBlockSettings(data.settings?.addons.meal_blocks).blocks
    // Not everyone has a snack or an evening meal: those count only for a person who plans them or ate one lately.
    .filter(({ kind, enabled }) => enabled
      && (!['snack', 'post_workout'].includes(kind) || planned(kind) != null || lately.some((meal) => loggedKind(meal) === kind)))
  const meals = theirs.filter(({ kind }) => !answered.has(kind))
    .map(({ kind, time }): Reminder => ({
      key: `meal-${kind}`, minute: minutes(time), title: t(mealBlockLabel(kind)),
      body: () => {
        const plan = planned(kind)
        if (plan) return `${t('Planned meal')} · ${t(plan.foods || plan.name)}`
        const withoutPlan = () => {
          const usual = usualMeals({
            kind, date: day, owner: data.profile?.user_id ?? null, meals: food.meals, entries: food.entries,
            foods: new Map(food.foods.map((value) => [value.id, value])), preferences: food.preferences,
            weekly: data.settings?.addons.meal_memory_mode === 'weekly',
          }).find((meal) => meal.days > 1)
          return usual
            ? t('Your usual: {foods}, {kcal} kcal').replace('{kcal}', String(usual.kcal))
              .replace('{foods}', () => list(usual.items.map((item) => displayFoodName(item.food, language))))
            : t('What are you having?')
        }
        const dish = food.fromPlan?.(day, kind)
        return dish ? dish.catch(() => null).then((found) => found ? (found.from ? `${found.from}: {dish}, {kcal} kcal` : t('From your plan: {dish}, {kcal} kcal')).replace('{kcal}', String(found.kcal)).replace('{dish}', () => found.name) : withoutPlan()) : withoutPlan()
      },
    }))

  const taken = new Set(data.supplement_logs.filter((log) => log.date === day).map((log) => log.supplement_id))
  const supplements = [...supplementTimes(data)].flatMap(([minute, items]): Reminder[] => {
    const open = items.filter((item) => !taken.has(item.id)).sort((left, right) => left.sort_order - right.sort_order)
    return open.length ? [{ key: `supplements-${minute}`, minute, title: t('Supplements'), body: () => list(open.map((item) => t(item.name))) }] : []
  })
  // Once an evening, at the time of the last reminder this person has, answered or not.
  const last = Math.max(...theirs.map(({ time }) => minutes(time)), ...supplementTimes(data).keys())
  return [...meals, ...supplements, ...(food.evening ? [{ key: 'boxes', minute: last >= FIVE ? last : EVENING, title: '', body: food.evening }] : [])]
}
