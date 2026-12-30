import { useCallback, useEffect, useMemo, useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { loadKit, type PlateKit } from '../components/plan/kit'
import type { LoggedDish } from '../components/plan/IngredientsSheet'
import type { Finder } from '../components/plan/MissingFood'
import { Plate } from '../components/plan/Plate'
import { PLATE_WORDS } from '../components/plan/words'
import { accountAccessHasSponsoredAccess, clientPolicyForAccount } from '../lib/coachAccess'
import { draftPlan, planFacts } from '../lib/cookbook/facts'
import { inTime, stillToCome, type PlanFacts } from '../lib/cookbook/goal'
import { isMain } from '../lib/cookbook/limits'
import { mealItems } from '../lib/cookbook/serving'
import type { MealPlan, PlanAnswers, PlanMeal } from '../lib/cookbook/types'
import { displayFoodName, foodNeedsPrivateMaterialization, isPlannedPrescriptionFood, rankFoods, type FoodRecord } from '../lib/food'
import { useLanguage } from '../lib/i18n'
import { mealBlockIdempotencyKey, mealSlotForBlock } from '../lib/mealBlocks'
import { useStore } from '../store/AppStore'
import { useFoodStore } from '../store/FoodStore'

/** The next lunch or dinner of today, or the last one when both are over. */
function nextMain(today: string, facts: PlanFacts): PlanMeal {
  const on = facts.meals.map((each) => each.meal), mains = inTime(facts).map((each) => each.meal).filter((meal) => isMain(meal, on))
  return mains.find((meal) => stillToCome(today, meal, facts)) ?? mains.at(-1) ?? 'dinner'
}

/** The plate with this person's own target. `?day=2026-12-30&meal=dinner` opens it on one meal of the running plan, for that meal only. */
export function MealPlanPlate() {
  const { language } = useLanguage(), words = PLATE_WORDS[language]
  const { data, appAccess, coachContext, mealPlan, changeMealPlan } = useStore(), food = useFoodStore()
  const [params] = useSearchParams()
  const [kit, setKit] = useState<PlateKit | null>(null), [failed, setFailed] = useState(false), [tries, setTries] = useState(0)
  useEffect(() => {
    let active = true
    setFailed(false)
    loadKit(language).then((next) => { if (active) setKit(next) }, () => { if (active) setFailed(true) })
    return () => { active = false }
  }, [language, tries])

  const policy = clientPolicyForAccount(appAccess, coachContext)
  const sponsored = accountAccessHasSponsoredAccess(appAccess) && !policy.can_create_custom_workouts
  const known = useMemo(() => kit && planFacts({ data, meals: food.meals, entries: food.entries, preferences: food.preferences, foods: kit.book.foods, policy, sponsored, now: new Date() }),
    [kit, data, food.meals, food.entries, food.preferences, policy.can_follow_coach_plan, policy.can_create_custom_workouts, sponsored]) // eslint-disable-line react-hooks/exhaustive-deps

  // Nobody has a plan before the setup. Until then the answers stay on this page and nothing is sent.
  const [draft, setDraft] = useState<MealPlan | null>(null)
  useEffect(() => { if (known && !draft) setDraft(draftPlan(known.facts.goal, language, Math.floor(Math.random() * 2 ** 30))) }, [known, draft, language])
  const running = mealPlan.plan, day = params.get('day') ?? known?.today ?? '', asked = params.get('meal') as PlanMeal | null
  const planned = asked && running?.days[day]?.[asked]
  // Only for this meal, so what is chosen here must not change the plan's own answers.
  const [tonight, setTonight] = useState<PlanAnswers | null>(null)
  const plan = useMemo(() => planned ? { ...running!, answers: tonight ?? { ...running!.answers, stop: kit?.book.dishes.find(({ id }) => id === planned.dish)?.stop ?? running!.answers.stop } }
    : running ?? draft, [planned, running, tonight, draft, kit])
  const onAnswers = (change: Partial<PlanAnswers>) => {
    if (planned) setTonight((now) => ({ ...(now ?? plan!.answers), ...change }))
    else if (running) changeMealPlan((now) => now ? { ...now, answers: { ...now.answers, ...change } } : { ...running, answers: { ...running.answers, ...change } })
    else setDraft((now) => now && { ...now, answers: { ...now.answers, ...change } })
  }

  // The meal stays the same while the page is open, also once it was logged.
  const [next, setNext] = useState<PlanMeal | null>(null), isReady = known && food.ready
  useEffect(() => { if (isReady && !next) setNext(nextMain(known.today, known.facts)) }, [isReady, known, next])
  const meal = planned ? asked : next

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
  const add = async (dish: LoggedDish): Promise<string> => {
    const rows = new Map<string, FoodRecord>()
    for (const { row } of dish.foods) rows.set(row.id, await rowOf(row))
    const items = mealItems(dish.foods.map(({ row, grams }) => [row.id, grams]), (id) => rows.get(id)!)
      .map((item) => ({ ...item, food: { ...item.food, name: displayFoodName(item.food, language) } }))
    const { id } = await food.logMeal({ date: day, slot: mealSlotForBlock(dish.meal), name: dish.name, items, loggedAs: 'custom', idempotencyKey: mealBlockIdempotencyKey(crypto.randomUUID(), dish.meal) })
    return id
  }

  if (failed) return <Waiting title={words.failed}><button type="button" className="main-button" onClick={() => setTries(tries + 1)}>{words.again}</button></Waiting>
  if (kit && !known) return <Waiting title={words.noGoal} text={words.noGoalText}><Link to="/settings" className="main-button">{words.openSettings}</Link></Waiting>
  if (!kit || !known || !plan || !meal) return <Waiting title={words.setting} />
  return (
    <Plate key={`${day} ${meal} ${language}`} kit={kit} plan={plan} facts={known.facts} wants={known.wants} day={day} meal={meal} find={find} onAnswers={onAnswers}
      onAdd={add} onTakeOut={(id) => food.deleteMeal(id)} isLogged={(id) => food.meals.some((each) => each.id === id)}
      planned={planned ? { dish: planned, onChange: (dish) => {
        setTonight(null)
        changeMealPlan((now) => ({ ...(now ?? running!), days: { ...(now ?? running!).days, [day]: { ...(now ?? running!).days[day], [meal]: dish } } }))
      } } : undefined} />
  )
}

function Waiting({ title, text, children }: { title: string; text?: string; children?: React.ReactNode }) {
  return (
    <div className="plate-room plate-waiting" data-no-translate role="status">
      <div className="plate-night" aria-hidden><div className="plate-light" /></div>
      <h1>{title}</h1>
      {text && <p>{text}</p>}
      {children}
    </div>
  )
}
