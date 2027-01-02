import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { flushSync } from 'react-dom'
import { accountAccessHasSponsoredAccess, clientPolicyForAccount } from '../../lib/coachAccess'
import { planFacts, type KnownFacts } from '../../lib/cookbook/facts'
import { answered, daysAhead, knowing, leavesAlone, placed, remembered, wentOn, type Spot, type Tending } from '../../lib/cookbook/flow'
import { habit } from '../../lib/cookbook/learn'
import type { GaveWay } from '../../lib/cookbook/limits'
import { answersOn, sameJSON } from '../../lib/cookbook/mergePlan'
import { loadCooking } from '../../lib/cookbook/load'
import { besideBoxes, putBack, withBoxes } from '../../lib/cookbook/prep'
import { forTonight, mealItems } from '../../lib/cookbook/serving'
import type { Batch, Cookbook, MealPlan, PlanAnswers, PlanMeal, PlannedDish } from '../../lib/cookbook/types'
import { displayFoodName, foodNeedsPrivateMaterialization, isPlannedPrescriptionFood, rankFoods, type ComposerFoodItem, type FoodRecord } from '../../lib/food'
import { useLanguage } from '../../lib/i18n'
import { loggedKind, mealBlockIdempotencyKey, mealSlotForBlock } from '../../lib/mealBlocks'
import { usualMeals, type UsualMeal } from '../../lib/usualMeal'
import { useStore } from '../../store/AppStore'
import { useFoodStore } from '../../store/FoodStore'
import type { LoggedDish } from './IngredientsSheet'
import type { Diary } from './Library'
import { loadKit, withReasons, type PlateKit } from './kit'
import type { Finder } from './MissingFood'
import { savePlanMark } from './planMarks'
import { isWaiting } from './prepView'
import { takeBox } from './takeBox'
import { think } from './think'
import { untouched } from './untouched'

/** What the app knows about the person, in the form the plan needs. Null until it is read, and without a daily target. */
export function useFacts(foods: Cookbook['foods'] | undefined): KnownFacts | null {
  const { data, appAccess, coachContext } = useStore(), food = useFoodStore(), owner = data.profile?.user_id
  // A page that stays open sees lunch pass and the next day begin.
  const [now, setNow] = useState(() => new Date())
  useEffect(() => {
    const look = () => { if (!document.hidden) setNow(new Date()) }, timer = window.setInterval(look, 60_000)
    document.addEventListener('visibilitychange', look)
    return () => { window.clearInterval(timer); document.removeEventListener('visibilitychange', look) }
  }, [])
  const policy = clientPolicyForAccount(appAccess, coachContext)
  const sponsored = accountAccessHasSponsoredAccess(appAccess) && !policy.can_create_custom_workouts
  const facts = useMemo(() => foods && food.ready
    ? planFacts({ data, meals: food.meals, entries: food.entries, preferences: food.preferences, foods, policy, sponsored, now }) : null,
  [foods, food.ready, data, food.meals, food.entries, food.preferences, policy.can_follow_coach_plan, policy.can_create_custom_workouts, sponsored, now]) // eslint-disable-line react-hooks/exhaustive-deps
  // The food store reads everything again after each return and each logged meal. Until then the page stands on what it knew, or
  // everything open or typed on it would be gone.
  const had = useRef({ owner, facts })
  if (food.ready || had.current.owner !== owner) had.current = { owner, facts }
  return had.current.facts
}

/** The meal of this day that is this dish, logged on any page or in another language. Null when it is not in the day. */
export const inTheDay = ({ meals, entries }: Pick<ReturnType<typeof useFoodStore>, 'meals' | 'entries'>, day: string, { name, meal, foods }: LoggedDish): string | null =>
  meals.find((each) => each.local_date === day && loggedKind(each) === meal && (each.display_name === name
    || foods.length > 0 && foods.every(({ row }) => entries.some((entry) => entry.meal_id === each.id && entry.food_id === row.id))))?.id ?? null

/** Without a week the plan keeps the kitchens and the stop somebody last found a dish with. */
const found = (plan: MealPlan, answers: Partial<PlanAnswers>): MealPlan => plan.answers.week === false ? { ...plan, answers: { ...plan.answers, ...answers } } : plan

/** Of the page that is open. Going to another one is no reason to look at the plan again. */
let tending: Tending & { owner: string | undefined } | null = null

/** What every place shares that shows the plan: the cookbook in this language, what the app knows about the person, and the plan
 * itself, which this keeps up to today. */
export function usePlan() {
  const { language } = useLanguage()
  const { data, mealPlan, changeMealPlan } = useStore(), food = useFoodStore(), running = mealPlan.plan, owner = data.profile?.user_id
  const [read, setRead] = useState<PlateKit | null>(null), [failed, setFailed] = useState(false), [tries, setTries] = useState(0)
  useEffect(() => {
    let active = true
    setFailed(false)
    loadKit(language).then((next) => { if (active) setRead(next) }, () => { if (active) setFailed(true) })
    return () => { active = false }
  }, [language, tries])
  const [cooking, setCooking] = useState<PlateKit['cooking']>(), waits = running?.batches?.some(isWaiting)
  useEffect(() => { if (waits) loadCooking().then((read) => setCooking(read.cooking), () => undefined) }, [waits]) // without it the minutes of the recipe stand
  const kit = useMemo((): PlateKit | null => {
    const next = read && knowing(read, running, food.foods), all = next && next !== read ? withReasons(next) : next
    return all && cooking ? { ...all, cooking } : all
  }, [read, running, food.foods, cooking])

  const known = useFacts(kit?.book.foods)

  /** Whether the app fills the days. Without it the plan holds only what the person chose. */
  const hasWeek = running?.answers.week !== false
  /** What the person always has in a meal, which a week of boxes is not. The plan leaves that meal empty on purpose. */
  const usual = useMemo(() => new Map((running && hasWeek && known?.facts.meals || []).filter(({ meal }) => habit(besideBoxes(running!, known!.facts.eaten ?? []), meal)).flatMap(({ meal }) =>
    usualMeals({ kind: meal, date: known!.today, owner: owner ?? null, meals: food.meals, entries: food.entries, foods: new Map(food.foods.map((row) => [row.id, row])), preferences: food.preferences, limit: 1 })
      .map((found): [PlanMeal, UsualMeal] => [meal, found]))), [running, hasWeek, known, owner, food.meals, food.entries, food.foods, food.preferences])

  /** The plan with the boxes of a big pot in their meals. Whoever shows or logs a planned meal looks here, and nobody saves it. */
  const shown = useMemo(() => running && known && kit ? withBoxes(running, known.today, known.facts, kit.book) : running, [running, known, kit])

  const [gaveWay, setGaveWay] = useState<GaveWay[]>([]), book = kit?.book
  useEffect(() => {
    if (!running || !known || !book) return
    let active = true
    void think(book, 'tended', running, known.today, known.facts).then(async (news) => {
      // What it says stands above the days and moves them down. Drawn later than now, it could still come under a finger.
      await untouched()
      if (!active) return
      const isSame = sameJSON(news.plan, running)
      if (mealPlan.isHeard && tending && tending.owner === owner && leavesAlone(tending, known, Date.now())) {
        // What made room in a plan nobody sees must not be told.
        if (isSame) flushSync(() => setGaveWay(news.gaveWay))
        return
      }
      tending = { owner, at: Date.now(), known }
      if (owner && wentOn(running, news.plan, known.today)) savePlanMark('goes-on', owner, daysAhead(news.plan, known.today).at(-1)!)
      flushSync(() => {
        setGaveWay(news.gaveWay)
        // Changed or ended meanwhile: then this runs again, or there is nothing to keep up.
        if (!isSame) changeMealPlan((plan) => plan && sameJSON(plan, running) ? news.plan : plan)
      })
    })
    return () => { active = false }
  }, [running, known, book, changeMealPlan, owner, mealPlan.isHeard])
  /** Changes the plan that runs. Without one nothing happens. */
  const change = useCallback((edit: (plan: MealPlan) => MealPlan) => changeMealPlan((plan) => plan && edit(plan)), [changeMealPlan])
  /** Saves what `make` works out of the plan. When the plan moved on meanwhile, it is worked out again. */
  const rework = async (make: (plan: MealPlan) => Promise<MealPlan>, isWanted = () => true) => {
    for (let before = running; before && isWanted();) {
      const old = before, next = await make(old)
      before = null
      if (isWanted()) change((now) => { if (sameJSON(now, old)) return next; before = now; return now })
    }
  }
  /** No meals for this many days, or the end of a break with 0. */
  const takeBreak = (days: number) => rework((plan) => days ? think(book!, 'paused', plan, known!.today, days, known!.facts) : think(book!, 'resumed', plan, known!.today, known!.facts))
  /** A big pot joins the plan, and with it the shopping list. Whoever plans no week is never asked for their kitchens, so the plan
   * remembers where this pot came from. */
  const addPot = (batch: Batch, answers: Partial<PlanAnswers> = {}) => rework((plan) => think(book!, 'withPot', found(plan, answers), batch, known!.today, known!.facts))
  /** A dish somebody chose stands in this meal, in place of what was there. */
  const take = (dish: PlannedDish, spot: Spot, answers: Partial<PlanAnswers> = {}) => change((plan) => found(placed(remembered(plan, spot, dish, known!.facts, book!), spot, dish), answers))

  // The answers and the week they make are saved together. Until then `answering` holds them, and the old dishes are not shown.
  // Another tab may save its own answers meanwhile, so what is saved in the end is what was changed since `seen`.
  const [answering, setAnswering] = useState<PlanAnswers | null>(null), asked = useRef<{ seen: PlanAnswers; now: PlanAnswers } | null>(null)
  const answer = async (wanted: Partial<PlanAnswers>, isClosing = false) => {
    if (!running) return
    const { seen, now } = asked.current ?? { seen: running.answers, now: running.answers }
    const mine = asked.current = { seen, now: { ...now, ...wanted } }, isLatest = () => asked.current === mine
    const all = (plan: MealPlan) => answersOn(seen, mine.now, plan.answers)
    const done = () => { asked.current = null; setAnswering(null) }
    // A page that goes away waits for no worker.
    const close = () => { if (isLatest()) { done(); change((plan) => answered(plan, all(plan), known!.today, known!.facts, book!)) } }
    if (isClosing) return close()
    setAnswering(mine.now)
    window.addEventListener('pagehide', close)
    try { await rework((plan) => think(book!, 'answered', plan, all(plan), known!.today, known!.facts), isLatest) } finally {
      window.removeEventListener('pagehide', close)
      if (isLatest()) done()
    }
  }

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
    return logItems(dish.meal, dish.name, items, day)
  }
  /** What a hand changed on a dish the plan has for this meal is remembered when it is logged. A meal of a later day that is eaten now
   * counts for today, and one out of a box takes its box along. */
  const diary: Diary = {
    find, onTakeOut: (id, { planned: { box } }) => food.deleteMeal(id, undefined, box && (() => change((plan) => putBack(plan, box)))), isLogged: (id) => food.meals.some((each) => each.id === id),
    onAdd: async (dish, serving, day) => {
      const spot = { day, meal: dish.meal }, eaten = { ...spot, day: day < known!.today ? day : known!.today }, { box } = serving.planned
      if (running?.days[day]?.[dish.meal]?.dish === serving.dish.id) change((plan) => remembered(plan, spot, forTonight(serving), known!.facts, book!))
      const take = box && takeBox(running!, box, eaten, owner, known!, book!), id = await log(dish, eaten.day)
      take?.(change)
      return id
    },
  }
  const logItems = async (meal: PlanMeal, name: string, items: ComposerFoodItem[], day: string): Promise<string> =>
    (await food.logMeal({ date: day, slot: mealSlotForBlock(meal), name, items, loggedAs: 'custom', idempotencyKey: mealBlockIdempotencyKey(crypto.randomUUID(), meal) })).id
  return { owner, birthdate: data.profile?.birthdate, language, kit, known, failed, again: () => setTries(tries + 1), stored: mealPlan, running, shown, hasWeek, usual, gaveWay, begin: changeMealPlan, change, takeBreak, addPot, take, answer, answering, find, rowOf, log, logItems, diary, food }
}
export type PlanDesk = ReturnType<typeof usePlan>
