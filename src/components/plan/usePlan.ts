import { useCallback, useEffect, useMemo, useState } from 'react'
import { accountAccessHasSponsoredAccess, clientPolicyForAccount } from '../../lib/coachAccess'
import { planFacts, type KnownFacts } from '../../lib/cookbook/facts'
import { knowing } from '../../lib/cookbook/flow'
import type { GaveWay } from '../../lib/cookbook/limits'
import { sameJSON } from '../../lib/cookbook/mergePlan'
import { totals } from '../../lib/cookbook/plate'
import { reasonLine } from '../../lib/cookbook/reasons'
import { foodRow, mealItems } from '../../lib/cookbook/serving'
import type { MealPlan, PlanMeal } from '../../lib/cookbook/types'
import { displayFoodName, foodNeedsPrivateMaterialization, isPlannedPrescriptionFood, rankFoods, type FoodRecord } from '../../lib/food'
import { useLanguage } from '../../lib/i18n'
import { mealBlockIdempotencyKey, mealSlotForBlock } from '../../lib/mealBlocks'
import { useStore } from '../../store/AppStore'
import { useFoodStore } from '../../store/FoodStore'
import type { LoggedDish } from './IngredientsSheet'
import { loadKit, type PlateKit } from './kit'
import type { Finder } from './MissingFood'
import { think } from './think'

/** What every place shares that shows the plan: the cookbook in this language, what the app knows about the person, and the plan
 * itself, which this keeps up to today. */
export function usePlan() {
  const { language } = useLanguage()
  const { data, appAccess, coachContext, mealPlan, changeMealPlan } = useStore(), food = useFoodStore(), running = mealPlan.plan
  const [read, setRead] = useState<PlateKit | null>(null), [failed, setFailed] = useState(false), [tries, setTries] = useState(0)
  useEffect(() => {
    let active = true
    setFailed(false)
    loadKit(language).then((next) => { if (active) setRead(next) }, () => { if (active) setFailed(true) })
    return () => { active = false }
  }, [language, tries])
  const kit = useMemo((): PlateKit | null => {
    const next = read && knowing(read, running, food.foods)
    return next && next !== read ? { ...next, reason: (reason) => reasonLine(reason, next.guide, next.names, next.language) } : next
  }, [read, running, food.foods])

  // A page left open over night wakes up on the next day.
  const [now, setNow] = useState(() => new Date())
  useEffect(() => {
    const look = () => { if (!document.hidden) setNow(new Date()) }
    document.addEventListener('visibilitychange', look)
    return () => document.removeEventListener('visibilitychange', look)
  }, [])
  const policy = clientPolicyForAccount(appAccess, coachContext)
  const sponsored = accountAccessHasSponsoredAccess(appAccess) && !policy.can_create_custom_workouts, foods = kit?.book.foods
  const known = useMemo((): KnownFacts | null => foods && food.ready
    ? planFacts({ data, meals: food.meals, entries: food.entries, preferences: food.preferences, foods, policy, sponsored, now }) : null,
  [foods, food.ready, data, food.meals, food.entries, food.preferences, policy.can_follow_coach_plan, policy.can_create_custom_workouts, sponsored, now]) // eslint-disable-line react-hooks/exhaustive-deps

  const [gaveWay, setGaveWay] = useState<GaveWay[]>([]), book = kit?.book
  useEffect(() => {
    if (!running || !known || !book) return
    let active = true
    void think(book, 'tended', running, known.today, known.facts).then((news) => {
      if (!active) return
      setGaveWay(news.gaveWay)
      // Changed or ended meanwhile: then this runs again, or there is nothing to keep up.
      if (!sameJSON(news.plan, running)) changeMealPlan((plan) => plan && sameJSON(plan, running) ? news.plan : plan)
    })
    return () => { active = false }
  }, [running, known, book, changeMealPlan])
  /** Changes the plan that runs. Without one nothing happens. */
  const change = useCallback((edit: (plan: MealPlan) => MealPlan) => changeMealPlan((plan) => plan && edit(plan)), [changeMealPlan])

  const { widerSearch, lookupBarcode } = food
  const search = useCallback(async (query: string) => {
    const own = rankFoods(query, food.foods, food.preferences, 'dinner').filter((each) => !isPlannedPrescriptionFood(each)).slice(0, 6)
    const wider = await widerSearch(query, language).then(({ results }) => results, () => [])
    return [...own, ...wider.filter((each) => !own.some(({ id }) => id === each.id))]
  }, [food.foods, food.preferences, widerSearch, language])
  const find: Finder = {
    search, scan: async (code) => (await lookupBarcode(code)).food ?? null, frontCamera: data.settings?.addons.food_scanner_front_camera ?? false,
  }

  /** A search result may have no row on the server that a logged meal could point at (the same as in MealComposer.tsx). */
  const rowOf = async (row: FoodRecord): Promise<FoodRecord> => {
    if (!foodNeedsPrivateMaterialization(row)) return row
    const existing = food.foods.find((each) => each.owner_user_id && row.provider_product_id && each.provider_product_id === row.provider_product_id)
    if (existing) return existing
    const { id: _id, owner_user_id: _owner, source: _source, created_at: _created, updated_at: _updated, search_aliases: _aliases, reference_note: _note, water_basis, water_source_id, ...label } = row
    return food.savePrivateFood({ ...label, water_basis: water_basis ?? 'unknown', water_source_id: water_source_id ?? null })
  }
  /** Logs a dish food by food and returns the id of the meal. */
  const log = async (dish: LoggedDish, day: string): Promise<string> => {
    const rows = new Map<string, FoodRecord>()
    for (const { row } of dish.foods) rows.set(row.id, await rowOf(row))
    const items = mealItems(dish.foods.map(({ row, grams }) => [row.id, grams]), (id) => rows.get(id)!)
      .map((item) => ({ ...item, food: { ...item.food, name: displayFoodName(item.food, language) } }))
    const { id } = await food.logMeal({ date: day, slot: mealSlotForBlock(dish.meal), name: dish.name, items, loggedAs: 'custom', idempotencyKey: mealBlockIdempotencyKey(crypto.randomUUID(), dish.meal) })
    return id
  }
  return { language, kit, known, failed, again: () => setTries(tries + 1), stored: mealPlan, running, gaveWay, change, find, rowOf, log, food }
}
export type PlanDesk = ReturnType<typeof usePlan>

/** A meal of the plan as something to show and to log. Undefined when nothing is planned there. */
export function plannedMeal(kit: PlateKit, plan: MealPlan, day: string, meal: PlanMeal, rows: readonly FoodRecord[] = []) {
  const planned = plan.days[day]?.[meal]
  if (!planned) return undefined
  const { book, names } = kit, dish = book.dishes.find(({ id }) => id === planned.dish)
  const name = names.dishes[planned.dish] ?? plan.recipes.find(({ id }) => `own:${id}` === planned.dish)?.name ?? planned.dish
  const foods = planned.foods.filter(([key]) => book.foods[key])
  return {
    day, meal, planned, dish, name, totals: totals(foods, book),
    logged: { name, meal, foods: foods.map(([key, grams]) => ({ row: rows.find(({ id }) => id.toLowerCase() === key) ?? foodRow(key, book.foods[key], names.foods[key] ?? key), grams })) } satisfies LoggedDish,
  }
}
export type ShownMeal = NonNullable<ReturnType<typeof plannedMeal>>
