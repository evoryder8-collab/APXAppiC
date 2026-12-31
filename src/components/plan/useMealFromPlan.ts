import { useEffect, useState } from 'react'
import type { PlanMeal } from '../../lib/cookbook/types'
import { useLanguage } from '../../lib/i18n'
import { useStore } from '../../store/AppStore'
import { useFoodStore } from '../../store/FoodStore'
import type { MealToLog } from './plannedMeal'

/** What the plan has for a meal, ready to log. The cookbook is only read when something is planned there. */
export function useMealFromPlan(day: string, meal: PlanMeal): MealToLog | null {
  const { language } = useLanguage(), { data, mealPlan: { plan } } = useStore(), { foods, meals } = useFoodStore(), planned = plan?.days[day]?.[meal], batches = plan?.batches
  const [read, setRead] = useState<MealToLog | null>(null)
  useEffect(() => {
    setRead(null)
    if (!plan || !(planned || batches?.length)) return
    let active = true
    void import('./plannedMeal').then(({ mealFromPlan }) => mealFromPlan(plan, { day, meal }, language, { data, meals, foods })).then((found) => { if (active) setRead(found) }, () => undefined)
    return () => { active = false }
  }, [planned, batches, day, meal, language]) // eslint-disable-line react-hooks/exhaustive-deps
  return read
}
