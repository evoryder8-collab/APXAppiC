import { estimateWaterContent, portionWater } from '../lib/hydration.ts'
import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from 'react'
import type { SupabaseClient } from '@supabase/supabase-js'
import { COMMON_FOODS } from '../data/foodSeeds'
import {
  addLoggedMealToHistory,
  aggregateLoggedMeals,
  expandFoodSearchQueries,
  foodPreferenceUsageUpdates,
  isOwnFood,
  mealTotals,
  mergeExtendedFoodResults,
  savedFoodIds,
  snapshotEntry,
  type ComposerFoodItem,
  type FoodPreference,
  type FoodRecord,
  type LoggedFoodEntry,
  type LoggedMeal,
  type MealPreset,
  type MealPresetItem,
  type MealSlot,
} from '../lib/food'
import { ownFoodRow, scannedOwnFood } from '../lib/ownFood'
import { keepTypedNames } from '../lib/i18n'
import type { IntroLanguage } from '../lib/introLanguage'
import {
  canonicalMealPresetRPCPayload,
  canonicalStructuredMealRPCPayload,
  detachedLoggedMealPayload,
  foodSyncFailureCanYield,
  foodMutationBelongsToActiveUser,
  foodOperationBelongsToUser,
  isMealReferenceError,
  isStaleFoodPreferenceReferenceError,
  replayFoodOutbox,
  foodSessionBelongsToExpectedUser,
  type LoggedMealSyncPayload,
  type MealPresetRPCPayload,
} from '../lib/foodSync'
import { mergePendingSyncOperations } from '../lib/sync'
import {
  cacheVisibleFoods,
  deleteMealLocally,
  deletePresetLocally,
  loadVisibleFoods,
  privateDeleteForUser,
  privateGet,
  privateGetAllForUser,
  privatePut,
  replaceFoodUserCacheAtomically,
  saveMealAtomically,
  savePresetAtomically,
  type PrivateOutboxOp,
} from '../lib/privateDb'
import { createSessionBoundSupabase, isLocalMode, supabase } from '../lib/supabase'
import { dailyLogId } from '../lib/ids'
import { foodsIn } from '../lib/cookbook/planStore'
import { mealBlockIdempotencyKey, mealMomentIdFromIdempotencyKey } from '../lib/mealBlocks'
import { buildMealRhythmDay, mealRhythmRefreshDates, normalizeMealRhythmHistory } from '../lib/mealRhythm'
import { timeZoneFromSettings, zonedClock } from '../lib/mealTiming'
import { readEatingTimes, savingEatingTime } from '../lib/eatingTime'
import { useStore } from './AppStore'
import {
  searchOpenFoodFacts,
} from '../../shared/openFoodFacts'

interface LogMealInput {
  date: string
  slot: MealSlot
  name: string
  items: ComposerFoodItem[]
  finishedAt?: string | null
  sourcePresetId?: string | null
  sourcePlannedMealId?: string | null
  replaceMealId?: string | null
  editSnapshot?: { version: string, entryIds: string[] }
  loggedAs?: LoggedMeal['logged_as']
  idempotencyKey?: string
  /** How long the meal took, when the person typed its start. Null: the start no longer fits. Left out: as it was. */
  eatenMinutes?: number | null
}

interface SavePresetInput {
  id?: string
  name: string
  slot: MealSlot
  items: ComposerFoodItem[]
  sourcePlannedMealId?: string | null
  expectedVersion?: number
}

interface FoodLookupResult {
  state: 'found' | 'not_found' | 'incomplete' | 'invalid' | 'provider_error'
  food?: FoodRecord
  message?: string
}

interface FoodSearchResult {
  state: 'results' | 'provider_error' | 'invalid'
  results: FoodRecord[]
  message?: string
}

interface FoodStoreValue {
  ready: boolean
  syncing: boolean
  queued: boolean
  foods: FoodRecord[]
  preferences: FoodPreference[]
  presets: MealPreset[]
  presetItems: MealPresetItem[]
  meals: LoggedMeal[]
  entries: LoggedFoodEntry[]
  lookupBarcode: (barcode: string) => Promise<FoodLookupResult>
  widerSearch: (query: string, language?: IntroLanguage) => Promise<FoodSearchResult>
  /** A found food that something on this device names from now on. */
  keepFood: (food: FoodRecord) => Promise<void>
  savePrivateFood: (food: Omit<FoodRecord, 'id' | 'owner_user_id' | 'source' | 'created_at' | 'updated_at'>) => Promise<FoodRecord>
  /** A food the person typed in or corrected. Meals that were logged before keep their numbers. */
  saveOwnFood: (food: FoodRecord) => Promise<void>
  setPreference: (foodId: string, patch: Partial<FoodPreference>) => Promise<void>
  logMeal: (input: LogMealInput) => Promise<LoggedMeal>
  setMealFinishedAt: (mealId: string, finishedAt: string) => Promise<LoggedMeal>
  /** With it goes back the box it came from. Who knows which one it was says so with `back`. */
  deleteMeal: (mealId: string, expectedVersion?: string, back?: () => void) => Promise<void>
  savePreset: (input: SavePresetInput) => Promise<MealPreset>
  deletePreset: (presetId: string) => Promise<void>
  mealsForDate: (date: string) => LoggedMeal[]
  itemsForPreset: (presetId: string) => ComposerFoodItem[]
}

const Ctx = createContext<FoodStoreValue | null>(null)
let lastFoodOutboxMs = 0
type FoodOutboxSendResult = 'sent' | 'stale_preference'

function outbox(userId: string, operation: string, entityId: string, payload: unknown): PrivateOutboxOp {
  lastFoodOutboxMs = Math.max(Date.now(), lastFoodOutboxMs + 1)
  return {
    id: crypto.randomUUID(),
    user_id: userId,
    domain: 'food',
    operation,
    entity_id: entityId,
    payload,
    created_at: new Date(lastFoodOutboxMs).toISOString(),
    attempts: 0,
  }
}

function resolveCatalogFoodWater(food: FoodRecord): FoodRecord {
  if (food.water_ml_100 != null && Number.isFinite(food.water_ml_100)) return food
  if (food.brand === 'APEX plan' || food.provider_product_id?.startsWith('apex-plan:')) return food
  const resolved = estimateWaterContent(food)
  if (!resolved) return food
  return {
    ...food,
    water_ml_100: resolved.water_ml_100,
    water_basis: resolved.basis,
    water_source_id: null,
  }
}

function normalizeRemoteFood(row: Record<string, unknown>): FoodRecord {
  return resolveCatalogFoodWater({
    ...(row as unknown as FoodRecord),
    names_i18n: (row.names_i18n ?? {}) as FoodRecord['names_i18n'],
  })
}

async function searchPublicFoodCatalog(query: string): Promise<FoodRecord[]> {
  const controller = new AbortController()
  const timeout = window.setTimeout(() => controller.abort(), 8_000)
  try {
    const found = await searchOpenFoodFacts(query, { headers: { Accept: 'application/json' }, signal: controller.signal })
    const now = new Date().toISOString()
    return found.map((normalized) => {
      /* Open Food Facts almost never publishes water, so a barcode food would
         otherwise contribute nothing to hydration. Estimate from what it does
         publish, and keep a provider figure whenever one exists. */
      const water = estimateWaterContent(normalized, normalized.water_ml_100)
      return {
        id: `off:${normalized.barcode}`,
        owner_user_id: null,
        ...normalized,
        water_ml_100: water?.water_ml_100 ?? null,
        water_basis: normalized.water_ml_100 != null ? 'provider_reported' : water?.basis ?? 'unknown',
        water_source_id: normalized.water_ml_100 != null ? `open-food-facts:${normalized.barcode}` : null,
        piece_grams_or_ml: null,
        created_at: now,
        updated_at: now,
      }
    })
  } catch {
    return []
  } finally {
    window.clearTimeout(timeout)
  }
}

function mergeFoodCatalog(incoming: FoodRecord[]): FoodRecord[] {
  const merged = new Map(COMMON_FOODS.map((food) => [food.id, food]))
  for (const food of incoming) {
    const fallback = merged.get(food.id)
    merged.set(food.id, resolveCatalogFoodWater({
      ...fallback,
      ...food,
      names_i18n: { ...(fallback?.names_i18n ?? {}), ...(food.names_i18n ?? {}) },
      water_ml_100: food.water_ml_100 ?? fallback?.water_ml_100 ?? null,
      water_basis: food.water_ml_100 != null
        ? food.water_basis
        : fallback?.water_basis ?? food.water_basis ?? 'unknown',
      water_source_id: food.water_ml_100 != null
        ? food.water_source_id
        : fallback?.water_source_id ?? food.water_source_id ?? null,
    }))
  }
  return [...merged.values()].map(resolveCatalogFoodWater)
}

async function fetchAllOwnedFoodRows(
  client: SupabaseClient,
  table: string,
  userId: string,
  ownerColumn = 'user_id',
): Promise<Record<string, unknown>[]> {
  const pageSize = 500
  const rows: Record<string, unknown>[] = []
  for (let offset = 0; ; offset += pageSize) {
    const { data: page, error } = await client
      .from(table)
      .select('*')
      .eq(ownerColumn, userId)
      .order('id', { ascending: true })
      .range(offset, offset + pageSize - 1)
    if (error) throw error
    const owned = (page ?? []).filter((row) => row[ownerColumn] === userId) as Record<string, unknown>[]
    rows.push(...owned)
    if ((page?.length ?? 0) < pageSize) return rows
  }
}

/** One answer of the server holds 1,000 rows, fewer than there are shared foods. Foods that saved rows point to are read by id. */
async function fetchFoods(client: SupabaseClient, userId: string, referencedIds: string[]): Promise<FoodRecord[]> {
  const [shared, own] = await Promise.all([
    client.from('foods').select('*').is('owner_user_id', null).order('updated_at', { ascending: false }).order('id'),
    fetchAllOwnedFoodRows(client, 'foods', userId, 'owner_user_id'),
  ])
  if (shared.error) throw shared.error
  const rows: Record<string, unknown>[] = [...shared.data, ...own]
  const known = new Set(rows.map((row) => row.id))
  const missing = referencedIds.filter((id) => !known.has(id))
  for (let offset = 0; offset < missing.length; offset += 50) {
    const { data, error } = await client.from('foods').select('*')
      .in('id', missing.slice(offset, offset + 50))
      .or(`owner_user_id.is.null,owner_user_id.eq.${userId}`)
    if (error) throw error
    rows.push(...data)
  }
  return rows.map(normalizeRemoteFood).filter((food) => food.owner_user_id == null || food.owner_user_id === userId)
}

export function FoodStoreProvider({ children }: { children: ReactNode }) {
  const { data, dailyLogsReady, mealPlan, changeMealPlan, upsert, setSettings, setScoringFoodWater, toast } = useStore()
  const userId = data.profile?.user_id ?? null
  const planFoods = useMemo(() => mealPlan.plan ? savedFoodIds(foodsIn(mealPlan.plan).map((food_id) => ({ food_id }))) : [], [mealPlan.plan])
  const planFoodsRef = useRef(planFoods)
  planFoodsRef.current = planFoods
  const planRef = useRef(mealPlan.plan)
  planRef.current = mealPlan.plan
  const userIdRef = useRef(userId)
  userIdRef.current = userId
  const settingsRef = useRef(data.settings)
  settingsRef.current = data.settings
  const keepEatingTime = useCallback((meal: LoggedMeal, saved: LoggedFoodEntry[], previousId?: string | null, minutes?: number | null) => {
    const settings = settingsRef.current
    if (settings?.user_id !== meal.user_id) return
    const now = new Date(), clock = zonedClock(now, timeZoneFromSettings(settings))
    const times = readEatingTimes(settings.addons.eating_times)
    const next = savingEatingTime(times, meal, saved, { previousId, minutes, at: now.toISOString(), since: `${clock.date}T${clock.time}` })
    if (next === times) return
    // The next meal of a cleared day may be deleted before this page draws again.
    settingsRef.current = { ...settings, addons: { ...settings.addons, eating_times: next } }
    setSettings({ addons: settingsRef.current.addons })
  }, [setSettings])
  const [ready, setReady] = useState(false)
  const [hydrationRetry, setHydrationRetry] = useState(0)
  const [syncing, setSyncing] = useState(false)
  const [queued, setQueued] = useState(false)
  const [foods, setFoods] = useState<FoodRecord[]>(COMMON_FOODS)
  const [preferences, setPreferences] = useState<FoodPreference[]>([])
  const preferencesRef = useRef<FoodPreference[]>([])
  const [presets, setPresets] = useState<MealPreset[]>([])
  const [presetItems, setPresetItems] = useState<MealPresetItem[]>([])
  const [meals, setMeals] = useState<LoggedMeal[]>([])
  const mealsRef = useRef<LoggedMeal[]>([])
  const [entries, setEntries] = useState<LoggedFoodEntry[]>([])
  // Before the page is translated, which happens as soon as it has changed.
  useLayoutEffect(() => {
    keepTypedNames([...foods.filter((food) => food.owner_user_id != null), ...presets].map((value) => value.name))
  }, [foods, presets])
  const scoringOwner = data.profile?.user_id
  useEffect(() => {
    if (!scoringOwner) return
    const dates = new Map(meals.filter(m => m.user_id === scoringOwner).map(m => [m.id, m.local_date]))
    const byDay: Record<string, number> = {}
    for (const entry of entries) {
      const day = dates.get(entry.meal_id)
      if (!day || entry.user_id !== scoringOwner) continue
      const ml = entry.water_ml ?? portionWater(entry.snapshot_water_ml_100, entry.equivalent_amount)
      if (ml != null && ml > 0) byDay[day] = (byDay[day] ?? 0) + ml
    }
    setScoringFoodWater({ ownerID: scoringOwner, byDay })
  }, [scoringOwner, meals, entries, setScoringFoodWater])
  const flushingUsers = useRef(new Set<string>())
  const requestedFlushUsers = useRef(new Set<string>())
  const hydrationGeneration = useRef(0)
  const mutationRevision = useRef(0)

  useEffect(() => {
    /*
     * React development mode intentionally remounts effects without rendering
     * the provider again. Restore the active owner during effect setup so that
     * the remount cannot leave otherwise valid meal mutations permanently
     * blocked by the cleanup guard below.
     */
    userIdRef.current = userId
    return () => {
      /* Async IndexedDB/Supabase work may outlive this owner-scoped provider.
         Invalidate its guard before the next account mounts so no completion
         callback can enqueue the previous owner's plan check in the new scope. */
      userIdRef.current = null
      hydrationGeneration.current += 1
    }
  }, [userId])

  const hydrate = useCallback(async () => {
    const expectedUserId = userId
    const generation = ++hydrationGeneration.current
    const revision = mutationRevision.current
    const current = (): boolean =>
      hydrationGeneration.current === generation && userIdRef.current === expectedUserId
    if (!expectedUserId) {
      setFoods(COMMON_FOODS)
      preferencesRef.current = []
      setPreferences([])
      setPresets([])
      setPresetItems([])
      mealsRef.current = []
      setMeals([])
      setEntries([])
      setQueued(false)
      setSyncing(false)
      setReady(true)
      return
    }
    setReady(false)
    try {
      const [localFoods, localPreferences, localPresets, localPresetItems, localMeals, localEntries] = await Promise.all([
        loadVisibleFoods(expectedUserId),
        privateGetAllForUser<FoodPreference>('food_preferences', expectedUserId),
        privateGetAllForUser<MealPreset>('meal_presets', expectedUserId),
        privateGetAllForUser<MealPresetItem>('meal_preset_items', expectedUserId),
        privateGetAllForUser<LoggedMeal>('logged_meals', expectedUserId),
        privateGetAllForUser<LoggedFoodEntry>('logged_food_entries', expectedUserId),
      ])
      if (!current()) return
      if (mutationRevision.current !== revision) {
        setHydrationRetry((value) => value + 1)
        return
      }
      setFoods(mergeFoodCatalog(localFoods))
      preferencesRef.current = localPreferences
      setPreferences(localPreferences)
      setPresets(localPresets)
      setPresetItems(localPresetItems)
      mealsRef.current = localMeals
      setMeals(localMeals)
      setEntries(localEntries)
      const pending = await privateGetAllForUser<PrivateOutboxOp>('private_outbox', expectedUserId)
      if (!current()) return
      setQueued(pending.some((operation) => operation.domain === 'food' && operation.operation !== 'meal_conflict'))

      if (supabase) {
        const { data: { session: hydrationSession }, error: sessionError } = await supabase.auth.getSession()
        if (!current()) return
        if (sessionError) throw sessionError
        if (
          !hydrationSession ||
          !foodSessionBelongsToExpectedUser(hydrationSession.user.id, expectedUserId)
        ) return
        const hydrationClient = createSessionBoundSupabase(hydrationSession.access_token)
        if (!hydrationClient || !current()) return
        setSyncing(true)
        const [remotePreferences, remotePresets, remotePresetItems, remoteMeals, remoteEntries] = await Promise.all([
          fetchAllOwnedFoodRows(hydrationClient, 'food_preferences', expectedUserId),
          fetchAllOwnedFoodRows(hydrationClient, 'meal_presets', expectedUserId),
          fetchAllOwnedFoodRows(hydrationClient, 'meal_preset_items', expectedUserId),
          fetchAllOwnedFoodRows(hydrationClient, 'logged_meals', expectedUserId),
          fetchAllOwnedFoodRows(hydrationClient, 'logged_food_entries', expectedUserId),
        ])
        if (!current()) return
        const remoteFoods = await fetchFoods(hydrationClient, expectedUserId, savedFoodIds([
          ...remotePreferences, ...remotePresetItems, ...remoteEntries, ...localPreferences, ...localPresetItems, ...localEntries,
          ...planFoodsRef.current.map((food_id) => ({ food_id })),
        ]))
        if (!current()) return
        const latestPending = (await privateGetAllForUser<PrivateOutboxOp>('private_outbox', expectedUserId))
          .filter((operation) => operation.domain === 'food')
        if (!current()) return
        if (mutationRevision.current !== revision) {
          setHydrationRetry((value) => value + 1)
          return
        }
        const pendingDuringRead = mergePendingSyncOperations(
          pending.filter((operation) => operation.domain === 'food'),
          latestPending,
        )
        const replayed = replayFoodOutbox({
          foods: remoteFoods,
          preferences: remotePreferences as unknown as FoodPreference[],
          presets: remotePresets as unknown as MealPreset[],
          presetItems: remotePresetItems as unknown as MealPresetItem[],
          meals: remoteMeals as unknown as LoggedMeal[],
          entries: remoteEntries as unknown as LoggedFoodEntry[],
        }, pendingDuringRead)
        setFoods(mergeFoodCatalog(replayed.foods))
        preferencesRef.current = replayed.preferences
        setPreferences(replayed.preferences)
        setPresets(replayed.presets)
        setPresetItems(replayed.presetItems)
        mealsRef.current = replayed.meals
        setMeals(replayed.meals)
        setEntries(replayed.entries)
        await Promise.all([
          cacheVisibleFoods(expectedUserId, replayed.foods),
          replaceFoodUserCacheAtomically(expectedUserId, replayed),
        ])
        if (!current()) return
        if (mutationRevision.current !== revision) setHydrationRetry((value) => value + 1)
      }
    } catch (error) {
      if (current()) console.warn('Food history refresh failed; using private offline cache', error)
    } finally {
      if (current()) {
        setSyncing(false)
        setReady(true)
      }
    }
  }, [hydrationRetry, userId])

  useEffect(() => { void hydrate() }, [hydrate])

  // A plan from another device may name a food this one never read. A row that is gone is asked for once.
  const askedFor = useRef('')
  useEffect(() => {
    const missing = planFoods.filter((id) => !foods.some((food) => food.id.toLowerCase() === id)).join()
    if (!ready || !missing || missing === askedFor.current) return
    askedFor.current = missing
    setHydrationRetry((value) => value + 1)
  }, [planFoods, foods, ready])

  /*
   * The meal ledger is the source of truth for each closed-day verdict.
   * Rebuilding these compact summaries is deterministic: a correction made
   * tomorrow to yesterday's meal immediately replaces yesterday's signal and
   * causes the Avatar engine to replay from that date. The minute heartbeat is
   * what turns the open day into a final verdict when local midnight passes.
   */
  useEffect(() => {
    // Deriving settings from a stale cache invalidates the still-running initial read.
    if (!dailyLogsReady || !ready || !userId || !data.settings) return
    const settings = data.settings
    const refreshRhythm = (): void => {
      if (!foodMutationBelongsToActiveUser(userId, userIdRef.current)) return
      const timeZone = timeZoneFromSettings(settings)
      const today = zonedClock(new Date(), timeZone).date
      const current = normalizeMealRhythmHistory(settings.addons.meal_rhythm_history)
      const dates = mealRhythmRefreshDates({
        today,
        baselineDate: data.profile?.baseline_date,
        knownDates: [
          ...Object.keys(current),
          ...mealsRef.current.map((meal) => meal.local_date),
        ],
      })
      const earliest = new Date(`${today}T12:00:00Z`)
      earliest.setUTCDate(earliest.getUTCDate() - 729)
      const cutoff = earliest.toISOString().slice(0, 10)
      const next = { ...current }
      let changed = false
      for (const date of dates) {
        if (date < cutoff || date > today) continue
        const record = buildMealRhythmDay({
          date,
          meals: mealsRef.current,
          settings,
          today,
          existing: current[date],
        })
        if (record !== current[date]) {
          next[date] = record
          changed = true
        }
      }
      for (const date of Object.keys(next)) {
        if (date < cutoff) {
          delete next[date]
          changed = true
        }
      }
      if (!changed) return
      setSettings({
        addons: {
          ...settings.addons,
          meal_rhythm_history: Object.fromEntries(
            Object.entries(next).sort(([left], [right]) => right.localeCompare(left)).slice(0, 730),
          ),
        },
      })
    }
    refreshRhythm()
    const timer = window.setInterval(refreshRhythm, 60_000)
    return () => window.clearInterval(timer)
  }, [
    dailyLogsReady,
    data.profile?.baseline_date,
    data.settings,
    meals,
    ready,
    setSettings,
    userId,
  ])

  /* Food history lives in its own transactional store. Re-hydrate it when a
     second device changes a meal or preset, and whenever iOS foregrounds the
     app after potentially suspending its realtime socket. A short debounce
     collapses the meal + entry + total events emitted by one RPC. */
  useEffect(() => {
    if (!supabase || !userId) return
    const sb = supabase
    let timer: number | null = null
    const refresh = (): void => {
      if (timer !== null) window.clearTimeout(timer)
      timer = window.setTimeout(() => setHydrationRetry((value) => value + 1), 240)
    }
    const channel = sb.channel(`apex-food-sync-${userId}`)
    for (const table of ['logged_meals', 'logged_food_entries', 'meal_presets', 'meal_preset_items', 'food_preferences']) {
      channel.on('postgres_changes', { event: '*', schema: 'public', table }, refresh)
    }
    channel.subscribe()
    const onVisibility = (): void => {
      if (document.visibilityState === 'visible') refresh()
    }
    document.addEventListener('visibilitychange', onVisibility)
    return () => {
      if (timer !== null) window.clearTimeout(timer)
      document.removeEventListener('visibilitychange', onVisibility)
      void sb.removeChannel(channel)
    }
  }, [userId])

  const applyDayAggregate = useCallback((date: string, nextMeals: LoggedMeal[]) => {
    if (!userId || !foodMutationBelongsToActiveUser(userId, userIdRef.current)) return
    const totals = aggregateLoggedMeals(nextMeals.filter((meal) => meal.local_date === date))
    const existing = data.daily_logs.find((log) => log.date === date)
    const hasStructured = nextMeals.some((meal) => meal.local_date === date)
    const wasManual = existing?.nutrition_source !== 'structured'
    upsert('daily_logs', {
      id: existing?.id ?? dailyLogId(date, userId),
      user_id: userId,
      date,
      manual_kcal: wasManual ? existing?.kcal ?? existing?.manual_kcal ?? null : existing?.manual_kcal ?? null,
      manual_protein_g: wasManual ? existing?.protein_g ?? existing?.manual_protein_g ?? null : existing?.manual_protein_g ?? null,
      manual_carbs_g: wasManual ? existing?.carbs_g ?? existing?.manual_carbs_g ?? null : existing?.manual_carbs_g ?? null,
      manual_fat_g: wasManual ? existing?.fat_g ?? existing?.manual_fat_g ?? null : existing?.manual_fat_g ?? null,
      kcal: hasStructured ? totals.kcal : existing?.manual_kcal ?? null,
      protein_g: hasStructured ? totals.protein_g : existing?.manual_protein_g ?? null,
      carbs_g: hasStructured ? totals.carbs_g : existing?.manual_carbs_g ?? null,
      fat_g: hasStructured ? totals.fat_g : existing?.manual_fat_g ?? null,
      nutrition_source: hasStructured ? 'structured' : 'manual',
    })
  }, [data.daily_logs, upsert, userId])

  const sendOutbox = useCallback(async (client: SupabaseClient, op: PrivateOutboxOp): Promise<FoodOutboxSendResult> => {
    if (op.operation === 'log_meal') {
      const payload = canonicalStructuredMealRPCPayload(op.payload as LoggedMealSyncPayload)
      let sent = payload
      let result = await client.rpc('log_structured_meal', sent)
      if (result.error && isMealReferenceError(result.error)) {
        sent = detachedLoggedMealPayload(payload)
        result = await client.rpc('log_structured_meal', sent)
      }
      if (result.error) throw result.error

      /* Do not acknowledge a meal merely because the RPC returned. Confirm
         the immutable header and every snapshot reached the server first. */
      const [mealCheck, entryCheck] = await Promise.all([
        client.from('logged_meals').select('id').eq('id', payload.p_meal.id).maybeSingle(),
        client.from('logged_food_entries').select('id', { count: 'exact', head: true }).eq('meal_id', payload.p_meal.id),
      ])
      if (mealCheck.error) throw mealCheck.error
      if (entryCheck.error) throw entryCheck.error
      if (!mealCheck.data || entryCheck.count !== payload.p_entries.length) {
        throw new Error('Meal sync verification failed; the complete snapshot remains queued.')
      }
      return 'sent'
    }
    if (op.operation === 'save_food') {
      const { error } = await client.from('foods').upsert(op.payload as FoodRecord, { onConflict: 'id' })
      if (error) throw error
      return 'sent'
    }
    if (op.operation === 'save_preference' || op.operation === 'save_usage_preference') {
      const preference = op.payload as FoodPreference
      const { error } = await client.from('food_preferences').upsert(preference, { onConflict: 'user_id,food_id' })
      if (error && isStaleFoodPreferenceReferenceError(error, preference.food_id)) return 'stale_preference'
      if (error) throw error
      return 'sent'
    }
    if (op.operation === 'delete_meal') {
      const version = (op.payload as { expected_meal_version?: string } | null)?.expected_meal_version
      const { error } = version
        ? await client.rpc('delete_structured_meal_checked', { p_meal_id: op.entity_id, p_expected_meal_version: version })
        : await client.rpc('delete_structured_meal', { p_meal_id: op.entity_id })
      if (error) throw error
      return 'sent'
    }
    if (op.operation === 'save_preset') {
      const payload = canonicalMealPresetRPCPayload(op.payload as MealPresetRPCPayload)
      const { error } = await client.rpc('save_meal_preset', payload)
      if (error) throw error
      return 'sent'
    }
    if (op.operation === 'delete_preset') {
      const { error } = await client.rpc('delete_meal_preset', { p_preset_id: op.entity_id })
      if (error) throw error
      return 'sent'
    }
    // Queued by a newer page in another tab: it stays there until that page sends it.
    throw new Error(`This page cannot send "${op.operation}".`)
  }, [])

  const flush = useCallback(async () => {
    if (!userId || !supabase || !navigator.onLine) return
    const syncUserId = userId
    if (flushingUsers.current.has(syncUserId)) {
      requestedFlushUsers.current.add(syncUserId)
      return
    }
    flushingUsers.current.add(syncUserId)
    try {
      const { data: { session: syncSession }, error: sessionError } = await supabase.auth.getSession()
      if (sessionError) throw sessionError
      if (!syncSession || syncSession.user.id !== syncUserId) return
      const syncClient = createSessionBoundSupabase(syncSession.access_token)
      if (!syncClient) return
      const operations = (await privateGetAllForUser<PrivateOutboxOp>('private_outbox', syncUserId))
        .filter((operation) => operation.domain === 'food' && operation.operation !== 'meal_conflict')
        .sort((a, b) => {
          const byTime = a.created_at.localeCompare(b.created_at)
          if (byTime) return byTime
          const priority: Record<string, number> = { save_food: 0, save_preference: 1, save_usage_preference: 1, save_preset: 2, log_meal: 3, delete_meal: 4, delete_preset: 4 }
          return (priority[a.operation] ?? 9) - (priority[b.operation] ?? 9)
        })
      for (const operation of operations) {
        if (userIdRef.current !== syncUserId || !foodOperationBelongsToUser(operation, syncUserId)) break
        try {
          const result = await sendOutbox(syncClient, operation)
          if (!foodOperationBelongsToUser(operation, syncUserId)) break
          if (result === 'stale_preference') {
            const stalePreference = operation.payload as FoodPreference
            await privateDeleteForUser('food_preferences', stalePreference.id, syncUserId)
            if (foodMutationBelongsToActiveUser(syncUserId, userIdRef.current)) {
              const nextPreferences = preferencesRef.current.filter((preference) => (
                preference.id !== stalePreference.id && preference.food_id !== stalePreference.food_id
              ))
              preferencesRef.current = nextPreferences
              setPreferences(nextPreferences)
            }
          }
          await privateDeleteForUser('private_outbox', operation.id, syncUserId)
        } catch (error) {
          if ((operation.operation === 'log_meal' || operation.operation === 'delete_meal') && error && typeof error === 'object' && 'code' in error && error.code === 'PT409') {
            await privatePut('private_outbox', { ...operation, operation: 'meal_conflict', last_error: 'The saved meal changed. Reopen it to make this edit.' })
            if (foodMutationBelongsToActiveUser(syncUserId, userIdRef.current)) {
              toast('This meal changed on another device. Your saved ingredients were kept. Reopen the meal to apply your edit.', 'error')
              setHydrationRetry(revision => revision + 1)
            }
            continue
          }
          await privatePut('private_outbox', {
            ...operation,
            attempts: operation.attempts + 1,
            last_attempt_at: new Date().toISOString(),
            last_error: error instanceof Error ? error.message : 'Food sync request failed',
          })
          console.warn('Food sync remains queued', error)
          if (!foodSyncFailureCanYield(operation.operation)) break
        }
      }
      const remaining = await privateGetAllForUser<PrivateOutboxOp>('private_outbox', syncUserId)
      if (userIdRef.current === syncUserId) setQueued(remaining.some((operation) => operation.domain === 'food' && operation.operation !== 'meal_conflict'))
    } catch (error) {
      console.warn('Food sync will retry from its private queue', error)
    } finally {
      flushingUsers.current.delete(syncUserId)
      if (requestedFlushUsers.current.delete(syncUserId) && navigator.onLine) void flush()
    }
  }, [sendOutbox, toast, userId])

  /* A save is on the device before it is sent. On a weak line the server can take minutes, so the page
     waits three seconds at most and the sending goes on. Only a changed meal waits for a refusal. */
  const flushAfterSave = useCallback(
    () => Promise.race([flush(), new Promise<void>((resolve) => { setTimeout(resolve, 3_000) })]),
    [flush],
  )

  useEffect(() => {
    const onOnline = () => void flush()
    window.addEventListener('online', onOnline)
    void flush()
    return () => window.removeEventListener('online', onOnline)
  }, [flush])

  const keepFood = useCallback(async (food: FoodRecord): Promise<void> => {
    setFoods((current) => current.some((item) => item.id === food.id) ? current : [food, ...current])
    await privatePut('foods', food)
  }, [])

  const lookupBarcode = useCallback(async (barcode: string): Promise<FoodLookupResult> => {
    // The server only knows shared products, so the person's own label is looked up here, also without a connection.
    const cached = scannedOwnFood(barcode, userId, foods, preferencesRef.current)
      ?? foods.find((food) => food.barcode === barcode && !isOwnFood(food, userId))
    if (cached) return { state: 'found', food: cached }
    if (!supabase) return { state: 'provider_error', message: 'Barcode lookup needs an internet connection.' }
    try {
      const { data: result, error } = await supabase.functions.invoke('food-lookup', { body: { barcode } })
      if (error || !result) return { state: 'provider_error', message: 'The barcode provider is temporarily unavailable. Search by name or add your own food.' }
      const value = result as FoodLookupResult
      if (value.food) {
        const food = normalizeRemoteFood(value.food as unknown as Record<string, unknown>)
        await keepFood(food)
        return { ...value, food }
      }
      return value
    } catch {
      return { state: 'provider_error', message: 'The barcode provider is temporarily unavailable. Search by name or add your own food.' }
    }
  }, [foods, keepFood, userId])

  const widerSearch = useCallback(async (query: string, language: IntroLanguage = 'en'): Promise<FoodSearchResult> => {
    const queries = expandFoodSearchQueries(query, language).slice(0, 3)
    const responses = await Promise.allSettled(queries.map(async (candidate) => {
      if (supabase) {
        try {
          const { data: result, error } = await supabase.functions.invoke('food-lookup', { body: { query: candidate } })
          const value = result as FoodSearchResult | null
          if (!error && value?.results?.length) return value.results.map((row) => normalizeRemoteFood(row as unknown as Record<string, unknown>))
        } catch {
          // The public fallback below keeps search useful when the edge function is unavailable.
        }
      }
      return searchPublicFoodCatalog(candidate)
    }))
    const merged = new Map<string, FoodRecord>()
    for (const response of responses) {
      if (response.status !== 'fulfilled') continue
      for (const food of response.value) merged.set(food.provider_product_id ?? food.id, food)
    }
    const relevant = mergeExtendedFoodResults(query, [], [...merged.values()], queries)
    return {
      state: 'results',
      results: relevant,
      message: relevant.length ? undefined : 'No matching products found yet. You can still add your own food from its label.',
    }
  }, [])

  const savePrivateFood = useCallback(async (
    input: Omit<FoodRecord, 'id' | 'owner_user_id' | 'source' | 'created_at' | 'updated_at'>,
  ): Promise<FoodRecord> => {
    if (!userId || !foodMutationBelongsToActiveUser(userId, userIdRef.current)) {
      throw new Error('The active account changed. Please retry creating this food.')
    }
    mutationRevision.current += 1
    const now = new Date().toISOString()
    const food: FoodRecord = { ...input, id: crypto.randomUUID(), owner_user_id: userId, source: 'private', created_at: now, updated_at: now }
    setFoods((current) => [food, ...current])
    await privatePut('foods', food)
    if (!isLocalMode) await privatePut('private_outbox', outbox(userId, 'save_food', food.id, food))
    if (!foodMutationBelongsToActiveUser(userId, userIdRef.current)) return food
    if (!isLocalMode) setQueued(true)
    if (!isLocalMode && navigator.onLine) await flushAfterSave()
    return food
  }, [flushAfterSave, userId])

  const saveOwnFood = useCallback(async (food: FoodRecord): Promise<void> => {
    if (!userId || !isOwnFood(food, userId) || !foodMutationBelongsToActiveUser(userId, userIdRef.current)) {
      throw new Error('The active account changed. Please retry creating this food.')
    }
    mutationRevision.current += 1
    await privatePut('foods', food)
    if (!isLocalMode) await privatePut('private_outbox', outbox(userId, 'save_food', food.id, ownFoodRow(food)))
    if (!foodMutationBelongsToActiveUser(userId, userIdRef.current)) return
    setFoods((current) => [food, ...current.filter((value) => value.id !== food.id)])
    if (!isLocalMode) setQueued(true)
    if (!isLocalMode && navigator.onLine) await flushAfterSave()
  }, [flushAfterSave, userId])

  const setPreference = useCallback(async (foodId: string, patch: Partial<FoodPreference>) => {
    if (!userId || !foodMutationBelongsToActiveUser(userId, userIdRef.current)) return
    mutationRevision.current += 1
    const current = preferencesRef.current.find((preference) => preference.food_id === foodId)
    const next: FoodPreference = {
      id: current?.id ?? crypto.randomUUID(),
      user_id: userId,
      food_id: foodId,
      personal_name: null,
      aliases: [],
      favourite: false,
      usual_amount: null,
      usual_unit: null,
      usage_count: 0,
      last_used_at: null,
      hidden: false,
      slot_usage: {},
      version: 1,
      updated_at: new Date().toISOString(),
      ...current,
      ...patch,
    }
    const nextPreferences = [...preferencesRef.current.filter((value) => value.food_id !== foodId), next]
    preferencesRef.current = nextPreferences
    setPreferences(nextPreferences)
    await privatePut('food_preferences', next)
    if (!isLocalMode) await privatePut('private_outbox', outbox(userId, 'save_preference', next.id, next))
    if (!foodMutationBelongsToActiveUser(userId, userIdRef.current)) return
    if (!isLocalMode) setQueued(true)
    if (!isLocalMode && navigator.onLine) await flushAfterSave()
  }, [flushAfterSave, userId])

  const logMeal = useCallback(async (input: LogMealInput): Promise<LoggedMeal> => {
    if (!userId || !foodMutationBelongsToActiveUser(userId, userIdRef.current)) {
      throw new Error('The active account changed. Please retry logging this meal.')
    }
    if (input.idempotencyKey) {
      const existing = mealsRef.current.find((meal) => (
        meal.user_id === userId && meal.client_idempotency_key === input.idempotencyKey
      ))
      if (existing) return existing
    }
    mutationRevision.current += 1
    const now = new Date().toISOString()
    const parsedFinishedAt = input.finishedAt ? new Date(input.finishedAt) : null
    if (parsedFinishedAt && !Number.isFinite(parsedFinishedAt.getTime())) {
      throw new Error('Choose a valid meal finish time.')
    }
    const finishedAt = parsedFinishedAt?.toISOString() ?? now
    const id = crypto.randomUUID()
    const totals = mealTotals(input.items)
    const meal: LoggedMeal = {
      id,
      user_id: userId,
      local_date: input.date,
      meal_slot: input.slot,
      display_name: input.name,
      source_preset_id: input.sourcePresetId ?? null,
      source_planned_meal_id: input.sourcePlannedMealId ?? null,
      logged_at: finishedAt,
      client_idempotency_key: input.idempotencyKey ?? crypto.randomUUID(),
      logged_as: input.loggedAs ?? 'custom',
      total_kcal: totals.kcal,
      total_protein_g: totals.protein_g,
      total_carbs_g: totals.carbs_g,
      total_fat_g: totals.fat_g,
      created_at: now,
      updated_at: now,
    }
    const snapshots = input.items.flatMap((item) => snapshotEntry(item, userId, id, now) ?? [])
    if (snapshots.length !== input.items.length) throw new Error('Every item needs complete nutrition and a reliable portion unit')
    const preferenceUpdates = foodPreferenceUsageUpdates(preferencesRef.current, input.items, userId, input.slot, now)
    const previous = input.replaceMealId ? mealsRef.current.find(row => row.id === input.replaceMealId && row.user_id === userId) : undefined
    const base = input.editSnapshot ?? (previous && {
      version: previous.client_idempotency_key,
      entryIds: entries.filter(entry => entry.meal_id === previous.id && entry.user_id === userId).map(entry => entry.id),
    })
    if (input.replaceMealId && (!previous || !base || !base.entryIds.length || base.version !== previous.client_idempotency_key)) {
      throw new Error('This meal changed. Refresh and reopen it before saving.')
    }
    const payloadMeal = { ...meal, replace_meal_id: input.replaceMealId ?? null,
      ...(base && { expected_meal_version: base.version, expected_entry_ids: base.entryIds }),
    }
    const preferenceOperations = isLocalMode
      ? []
      : preferenceUpdates.map((preference) => outbox(userId, 'save_usage_preference', preference.id, preference))
    const operation = outbox(
      userId,
      'log_meal',
      id,
      canonicalStructuredMealRPCPayload({ meal: payloadMeal, entries: snapshots }),
    )
    await saveMealAtomically(
      meal,
      snapshots,
      preferenceUpdates,
      isLocalMode ? null : [...preferenceOperations, operation],
      input.replaceMealId ?? null,
    )
    /* The account may have changed while IndexedDB was committing. The A
       intent remains durable, but it must never be merged into B's refs or
       forwarded into B's AppStore daily-log queue. */
    if (!foodMutationBelongsToActiveUser(userId, userIdRef.current)) {
      throw new Error('The active account changed. The meal was kept for its original account.')
    }
    if (!isLocalMode) setQueued(true)
    const nextMeals = addLoggedMealToHistory(mealsRef.current, meal, input.replaceMealId ?? null)
    mealsRef.current = nextMeals
    setMeals(nextMeals)
    applyDayAggregate(input.date, nextMeals)
    keepEatingTime(meal, snapshots, input.replaceMealId, input.eatenMinutes)
    setEntries((current) => [...snapshots, ...current.filter((value) => value.meal_id !== input.replaceMealId)])
    const updatedFoodIds = new Set(preferenceUpdates.map((preference) => preference.food_id))
    const nextPreferences = [...preferencesRef.current.filter((value) => !updatedFoodIds.has(value.food_id)), ...preferenceUpdates]
    preferencesRef.current = nextPreferences
    setPreferences(nextPreferences)
    if (!isLocalMode && navigator.onLine) {
      await (input.replaceMealId ? flush() : flushAfterSave())
      const retained = operation && await privateGet<PrivateOutboxOp>('private_outbox', operation.id)
      if (retained?.user_id === userId && retained.operation === 'meal_conflict') {
        throw new Error('This meal changed on another device. Reopen it to apply your edit.')
      }
    }
    return meal
  }, [applyDayAggregate, entries, flush, flushAfterSave, keepEatingTime, userId])

  /**
   * Logged meals are immutable server snapshots, so editing the finish time
   * uses the same atomic replacement path as editing meal contents. This
   * preserves offline durability, idempotency and cross-device history while
   * keeping `logged_at` as the recorded end of the meal.
   */
  const setMealFinishedAt = useCallback(async (mealId: string, finishedAt: string): Promise<LoggedMeal> => {
    if (!userId || !foodMutationBelongsToActiveUser(userId, userIdRef.current)) {
      throw new Error('The active account changed. Please retry saving the meal time.')
    }
    const previous = mealsRef.current.find((meal) => meal.id === mealId)
    if (!previous) throw new Error('This meal is no longer available.')
    const parsedFinishedAt = new Date(finishedAt)
    if (!Number.isFinite(parsedFinishedAt.getTime())) throw new Error('Choose a valid meal finish time.')

    mutationRevision.current += 1
    const now = new Date().toISOString()
    const id = crypto.randomUUID()
    const mealMomentId = mealMomentIdFromIdempotencyKey(previous.client_idempotency_key)
    const meal: LoggedMeal = {
      ...previous,
      id,
      logged_at: parsedFinishedAt.toISOString(),
      client_idempotency_key: mealBlockIdempotencyKey(crypto.randomUUID(), mealMomentId),
      updated_at: now,
    }
    const snapshots = entries
      .filter((entry) => entry.meal_id === previous.id)
      .map((entry) => ({
        ...entry,
        id: crypto.randomUUID(),
        meal_id: id,
        created_at: now,
      }))
    if (snapshots.length === 0) throw new Error('The meal snapshot is incomplete. Open the meal and save it again.')
    const payloadMeal = { ...meal, replace_meal_id: previous.id,
      expected_meal_version: previous.client_idempotency_key,
      expected_entry_ids: entries.filter(entry => entry.meal_id === previous.id && entry.user_id === userId).map(entry => entry.id),
    }
    const operation = outbox(userId, 'log_meal', id, { meal: payloadMeal, entries: snapshots })
    await saveMealAtomically(meal, snapshots, [], isLocalMode ? null : operation, previous.id)

    if (!foodMutationBelongsToActiveUser(userId, userIdRef.current)) {
      throw new Error('The active account changed. The time was kept for its original account.')
    }
    if (!isLocalMode) setQueued(true)
    const nextMeals = addLoggedMealToHistory(mealsRef.current, meal, previous.id)
    mealsRef.current = nextMeals
    setMeals(nextMeals)
    setEntries((current) => [
      ...snapshots,
      ...current.filter((entry) => entry.meal_id !== previous.id),
    ])
    applyDayAggregate(previous.local_date, nextMeals)
    keepEatingTime(meal, snapshots, previous.id)
    if (!isLocalMode && navigator.onLine) {
      await flush()
      const retained = operation && await privateGet<PrivateOutboxOp>('private_outbox', operation.id)
      if (retained?.user_id === userId && retained.operation === 'meal_conflict') {
        throw new Error('This meal changed on another device. Reopen it to apply your edit.')
      }
    }
    return meal
  }, [applyDayAggregate, entries, flush, keepEatingTime, userId])

  const deleteMeal = useCallback(async (mealId: string, expectedVersion?: string, back?: () => void) => {
    if (!userId || !foodMutationBelongsToActiveUser(userId, userIdRef.current)) return
    const removed = mealsRef.current.find((meal) => meal.id === mealId)
    if (!removed) return
    mutationRevision.current += 1
    if (expectedVersion && expectedVersion !== removed.client_idempotency_key) throw new Error('This meal changed. Reopen it before removing it.')
    const operation = outbox(userId, 'delete_meal', mealId, { expected_meal_version: removed.client_idempotency_key })
    await deleteMealLocally(mealId, isLocalMode ? null : operation)
    if (!foodMutationBelongsToActiveUser(userId, userIdRef.current)) return
    if (!isLocalMode) setQueued(true)
    const nextMeals = mealsRef.current.filter((meal) => meal.id !== mealId)
    mealsRef.current = nextMeals
    setMeals(nextMeals)
    applyDayAggregate(removed.local_date, nextMeals)
    keepEatingTime(removed, [], mealId, null)
    setEntries((current) => current.filter((entry) => entry.meal_id !== mealId))
    if (back) back()
    else if (planRef.current?.batches?.some(({ boxes }) => boxes.some(({ gone }) => gone?.day === removed.local_date))) {
      // The meal is deleted either way. A tap on the mark of the box can still put it back.
      void Promise.all([import('../components/plan/takeBox'), import('../lib/cookbook/load').then(({ loadCookbook }) => loadCookbook())]).then(([{ boxBack }, book]) => {
        if (foodMutationBelongsToActiveUser(userId, userIdRef.current)) changeMealPlan((plan) => plan && boxBack(plan, removed, nextMeals, book))
      }, () => undefined)
    }
    if (!isLocalMode && navigator.onLine) await flushAfterSave()
  }, [applyDayAggregate, changeMealPlan, flushAfterSave, keepEatingTime, userId])

  const savePreset = useCallback(async (input: SavePresetInput): Promise<MealPreset> => {
    if (!userId || !foodMutationBelongsToActiveUser(userId, userIdRef.current)) {
      throw new Error('The active account changed. Please retry saving this preset.')
    }
    mutationRevision.current += 1
    const existing = input.id ? presets.find((preset) => preset.id === input.id) : undefined
    const now = new Date().toISOString()
    const preset: MealPreset = {
      id: input.id ?? crypto.randomUUID(), user_id: userId, name: input.name, meal_slot: input.slot,
      source_planned_meal_id: input.sourcePlannedMealId ?? null, archived: false,
      version: (existing?.version ?? 0) + 1, created_at: existing?.created_at ?? now, updated_at: now,
    }
    const items: MealPresetItem[] = input.items.map((item, index) => ({
      id: item.id && item.id.length === 36 ? item.id : crypto.randomUUID(), preset_id: preset.id, user_id: userId,
      food_id: item.food.id, sort_order: index, quantity: item.quantity, unit: item.unit,
      optional: item.optional, locked: item.locked, adjustable: item.adjustable,
      minimum_amount: item.minimum_amount, maximum_amount: item.maximum_amount,
      step_amount: item.step_amount, adjustment_role: item.adjustment_role,
    }))
    const operation = outbox(
      userId,
      'save_preset',
      preset.id,
      canonicalMealPresetRPCPayload({
        preset,
        items,
        expectedVersion: input.expectedVersion ?? existing?.version ?? 0,
      }),
    )
    await savePresetAtomically(preset, items, isLocalMode ? null : operation)
    if (!foodMutationBelongsToActiveUser(userId, userIdRef.current)) return preset
    if (!isLocalMode) setQueued(true)
    setPresets((current) => [preset, ...current.filter((value) => value.id !== preset.id)])
    setPresetItems((current) => [...items, ...current.filter((value) => value.preset_id !== preset.id)])
    if (!isLocalMode && navigator.onLine) await flushAfterSave()
    return preset
  }, [flushAfterSave, presets, userId])

  const deletePreset = useCallback(async (presetId: string) => {
    if (!userId || !foodMutationBelongsToActiveUser(userId, userIdRef.current)) return
    mutationRevision.current += 1
    const operation = outbox(userId, 'delete_preset', presetId, null)
    await deletePresetLocally(presetId, isLocalMode ? null : operation)
    if (!foodMutationBelongsToActiveUser(userId, userIdRef.current)) return
    if (!isLocalMode) setQueued(true)
    setPresets((current) => current.filter((preset) => preset.id !== presetId))
    setPresetItems((current) => current.filter((item) => item.preset_id !== presetId))
    if (!isLocalMode && navigator.onLine) await flushAfterSave()
  }, [flushAfterSave, userId])

  const mealsForDate = useCallback((date: string) => meals.filter((meal) => meal.local_date === date), [meals])
  const itemsForPreset = useCallback((presetId: string): ComposerFoodItem[] => presetItems
    .filter((item) => item.preset_id === presetId)
    .sort((a, b) => a.sort_order - b.sort_order)
    .flatMap((item) => {
      const food = foods.find((value) => value.id === item.food_id)
      return food ? [{ ...item, food }] : []
    }), [foods, presetItems])

  const value = useMemo<FoodStoreValue>(() => ({
    ready, syncing, queued, foods, preferences, presets, presetItems, meals, entries,
    lookupBarcode, widerSearch, keepFood, savePrivateFood, saveOwnFood, setPreference, logMeal, setMealFinishedAt, deleteMeal,
    savePreset, deletePreset, mealsForDate, itemsForPreset,
  }), [saveOwnFood, deleteMeal, deletePreset, entries, foods, itemsForPreset, keepFood, logMeal, lookupBarcode, meals, mealsForDate, preferences, presetItems, presets, queued, ready, savePreset, savePrivateFood, setMealFinishedAt, setPreference, syncing, widerSearch])

  return <Ctx.Provider value={value}>{children}</Ctx.Provider>
}

export function useFoodStore(): FoodStoreValue {
  const value = useContext(Ctx)
  if (!value) throw new Error('useFoodStore outside FoodStoreProvider')
  return value
}
