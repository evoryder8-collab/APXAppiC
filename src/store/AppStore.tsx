/*
 * Offline-first data store. All reads come from memory (hydrated from
 * localStorage instantly, then refreshed from Supabase). All writes apply
 * optimistically to memory + cache, then queue for Supabase; the queue
 * flushes when connectivity returns. Realtime changes from other devices
 * merge straight into memory.
 */
import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from 'react'
import type { Session, SupabaseClient } from '@supabase/supabase-js'
import { avatarStatKeys, saveRemoteStartingPoints, validStartingPoints, type AvatarStartingPoints } from '../lib/avatarStartingPoints.ts'
import { createSessionBoundSupabase, isLocalMode, supabase } from '../lib/supabase'
import {
  clearAllLocal,
  loadCache,
  loadPlanRecord,
  watchPlanRecord,
  loadQueue,
  saveCache,
  saveCacheAndQueueAtomically,
  savePlanRecord,
  saveQueue,
  type SyncOp,
} from '../lib/local'
import { sameJSON } from '../lib/cookbook/mergePlan'
import { changePlan, endPlan, NO_PLAN, planServer, storedPlan, syncPlan, type PlanRecord, type StoredPlan } from '../lib/cookbook/planStore'
import type { MealPlan } from '../lib/cookbook/types'
import type {
  AccountAccessResolution,
  AppData,
  CustomBmrSource,
  DailyLog,
  FitnessEvidenceRecord,
  RpgSnapshot,
  Settings,
} from '../lib/types'
import type { NormalizedFitnessEvidence } from '../lib/fitnessEvidence'
import type { HydrationPreferences } from '../lib/hydrationLedger'
import { inferredHydrationTargetMode } from '../lib/hydration'
import { EMPTY_DATA } from '../lib/types'
import {
  avatarPublicationPayload, computeEngine, earliestRulesDay, keptRulesDay, publishableSnapshots, observedDomainScores,
  reconcileRulesDay, saveRemoteRulesDay, type StatBlock, type SynergyEvent,
} from '../lib/rpg'
import { eventContextFor } from '../lib/plan'
import { weighedProfile } from '../lib/strengthProgress'
import { scoringRunsForAvatar, type ScoringRunHistory } from '../lib/trainingProfile'
import { activityLogId } from '../lib/ids'
import {
  getSelectedPersona,
  isPersonaSlug,
  personaFromUserMetadata,
  setSelectedPersona,
  type PersonaSlug,
} from '../lib/persona'
import {
  ACTIVITY_CATALOG,
  activityCatalogMap,
  activityLogFromBlock,
  blockFromActivityLog,
  championshipPrefill,
  estimateActivityDay,
  normalizeActivityType,
} from '../lib/activity'
import { keepingEatingTimes } from '../lib/eatingTime'
import { recommendedGoalForTrainingGoal } from '../lib/nutrition'
import { todaysNutrition } from '../lib/todaysNutrition'
import { missingProfileTrainingGoal, repairProtectedOriginalTrainingProgrammeAddons } from '../lib/trainingInduction'
import {
  dailyActivityUpdate,
  dedupeUpsertRows,
  isRetryableSyncError,
  isSchemaCacheError,
  isUnsendableUpsertBatch,
  enqueuePendingSyncOperation,
  hasPendingSyncForRecord,
  mergePendingSyncOperations,
  mergeSettingsAddons,
  settingsAddonChanges,
  nextPendingSyncOperation,
  normalizeDailyLogIntegers,
  normalizeSyncPayload,
  normalizeSyncRecord,
  remainingHealthDays,
  replayPendingList,
  replayPendingSingleton,
  syncBackoffDelayMs,
  syncGroupFailureBlockKeys,
  syncHealthDays,
  syncFailureBlockKeys,
  syncOperationKeys,
  upsertConflictTarget,
} from '../lib/sync'
import {
  CURRENT_SEED_VERSION,
  repairSeedDefinitions,
  shouldRepairSeedDefinitions,
  type SeedDefinitionTable,
} from '../lib/seedRepair'
import { normalizeMealBlockSettings } from '../lib/mealBlocks'
import {
  normalizeMealDaylineDensity,
  normalizeMealStartTimes,
  normalizeMealTimelineSnap,
  normalizeRecoveryNutrition,
  timeZoneFromSettings,
  zonedClock,
} from '../lib/mealTiming'
import { normalizeMealRhythmHistory } from '../lib/mealRhythm'
import { normalizeRecoveryHistory, normalizeRecoverySource, normalizeWatchActivityHistory, personalTargetFor } from '../lib/personalProtocol'
import { normalizeBodyFatSource, resolveProfilePolicy } from '../lib/profilePolicy.ts'
import {
  buildFitnessBrainShadowRuntimeObservation,
  fitnessBrainShadowOutboxKey,
  fitnessBrainShadowRPCPayload,
} from '../lib/fitnessBrainShadowValidation.ts'
import { fetchCoachAccountContext } from '../lib/coachApi.ts'
import {
  EMPTY_COACH_ACCOUNT_CONTEXT,
  type CoachAccountContext,
} from '../lib/coachPlatform.ts'
import {
  AccountAccessProtocolError,
  accountAccessAfterFailure,
  accountAccessAfterRelationshipMutation,
  accountAccessHasAppAccess,
  accountAccessNextChangeAt,
  clearCachedAccountAccess,
  failedAccountAccess,
  fetchMyAppAccess,
  loadCachedAccountAccess,
  clientPolicyForAccount,
  localAccountAccess,
  pendingAccountAccess,
  saveCachedAccountAccess,
  validatedAccountAccessProgression,
} from '../lib/coachAccess.ts'
import {
  OwnerBoundMutationAccountError,
  OwnerBoundMutationCoordinator,
  commitOwnerBoundMutationAtomically,
  orderedOwnerMutationQueue,
  validateOwnerBoundMutationWrites,
  type OwnerBoundMutationWrite,
} from '../lib/ownerBoundMutation.ts'

const MAX_BROWSER_TIMEOUT_MS = 2_147_483_647

export type SyncStatus = 'synced' | 'queued' | 'local'
type RefreshAppAccessOptions = { failClosed?: boolean }
export type ListTable =
  | 'meals'
  | 'meal_logs'
  | 'supplements'
  | 'supplement_logs'
  | 'programs'
  | 'program_days'
  | 'exercises'
  | 'workout_sessions'
  | 'workout_logs'
  | 'activity_logs'
  | 'daily_logs'
  | 'hydration_events'
  | 'hydration_presets'
  | 'events'
  | 'rpg_snapshots'
  | 'deload_marks'
  | 'health_metrics'
  | 'imported_activities'

const LIST_TABLES: readonly ListTable[] = [
  'meals', 'meal_logs', 'supplements', 'supplement_logs', 'programs', 'program_days',
  'exercises', 'workout_sessions', 'workout_logs', 'activity_logs', 'daily_logs',
  'hydration_events', 'hydration_presets', 'events',
  'deload_marks', 'health_metrics', 'imported_activities',
]
const LIST_TABLE_SET = new Set<string>(LIST_TABLES)
const OPTIONAL_HYDRATION_TABLES = new Set<ListTable>(['hydration_events', 'hydration_presets'])

function isListTable(value: string): value is ListTable {
  return LIST_TABLE_SET.has(value)
}

interface StoreValue {
  data: AppData
  coachContext: CoachAccountContext
  appAccess: AccountAccessResolution
  ready: boolean
  /** The signed-in account was read from the server, so a missing profile really is missing. */
  accountLoaded: boolean
  dailyLogsReady: boolean
  authed: boolean
  accountCreatedAt?: string
  syncStatus: SyncStatus
  snapshots: RpgSnapshot[]
  avatarDomainScores: Partial<StatBlock>
  avatarHydrationDays: Record<string, boolean>
  setScoringFoodWater: (water: { ownerID: string; byDay: Record<string, number> }) => void
  avatarRunsPending: boolean
  setScoringRuns: (history: ScoringRunHistory | null) => void
  synergies: SynergyEvent[]
  /** `neutral` marks an account without a persona of its own: it is greeted without a founder's name or picture. */
  signIn: (email: string, password: string) => Promise<{ error: string | null; persona: PersonaSlug | null; neutral?: boolean }>
  signOut: () => Promise<void>
  upsert: <T extends { id: string }>(table: ListTable, row: T) => void
  currentImportData: (owner: string | undefined) => AppData | null
  bulkUpsert: <T extends { id: string }>(table: ListTable, rows: T[], options?: SyncWriteOptions) => void
  remove: (table: ListTable, id: string) => void
  saveAvatarStartingPoints: (owner: string, points: AvatarStartingPoints) => Promise<'saved' | 'already_saved'>
  setProfile: (patch: Partial<AppData['profile']> & object) => void
  setSettings: (patch: Partial<Settings>, options?: SyncWriteOptions) => void
  setHydrationPreferences: (patch: Partial<HydrationPreferences>) => void
  recordFitnessEvidence: (evidence: NormalizedFitnessEvidence) => void
  /** `isHeard`: another tab or another device wrote the plan last. */
  mealPlan: StoredPlan & { isHeard: boolean }
  /** `edit` gets the plan as it stands now, or null when none is running. */
  changeMealPlan: (edit: (plan: MealPlan | null) => MealPlan | null) => void
  endMealPlan: () => void
  refresh: () => Promise<void>
  refreshAppAccess: (options?: RefreshAppAccessOptions) => Promise<void>
  refreshCoachContext: () => Promise<void>
  commitOwnerBoundMutation: <TResult>(
    expectedOwnerID: string,
    stage: (current: AppData) => OwnerBoundStoreMutationPlan<TResult>,
  ) => Promise<TResult>
  toast: (message: string, kind?: 'error' | 'ok') => void
  toasts: Array<{ id: number; message: string; kind: 'error' | 'ok' }>
}

export interface OwnerBoundStoreMutationPlan<TResult> {
  data: AppData
  writes: OwnerBoundMutationWrite[]
  result: TResult
}

interface SyncWriteOptions {
  syncGroup?: string
}

const Ctx = createContext<StoreValue | null>(null)

const LOCAL_USER = '00000000-0000-4000-8000-000000000001'

function normalizeCustomBmrSource(value: unknown): CustomBmrSource | null {
  return value === 'indirect_calorimetry'
    || value === 'dexa_report_estimate'
    || value === 'legacy_user_entered'
    ? value
    : null
}

function normalizeDailyLog(log: DailyLog): DailyLog {
  return normalizeDailyLogIntegers({
    ...log,
    kcal: log.kcal ?? null,
    protein_g: log.protein_g ?? null,
    fat_g: log.fat_g ?? null,
    carbs_g: log.carbs_g ?? null,
    water_l: log.water_l ?? 0,
    estimated_tdee: log.estimated_tdee ?? null,
    computed_pal: log.computed_pal ?? null,
    activity_mode: log.activity_mode ?? 'quick',
    weight_kg: log.weight_kg ?? null,
    nutrition_source: log.nutrition_source ?? 'manual',
    manual_kcal: log.manual_kcal ?? null,
    manual_protein_g: log.manual_protein_g ?? null,
    manual_fat_g: log.manual_fat_g ?? null,
    manual_carbs_g: log.manual_carbs_g ?? null,
  })
}

function normalizeAppData(value: AppData): AppData {
  const settings: Settings | null = value.settings
    ? {
        ...value.settings,
        addons: {
          ...value.settings.addons,
          endurance1: value.settings.addons?.endurance1 ?? false,
          endurance2: value.settings.addons?.endurance2 ?? false,
          endurance3: value.settings.addons?.endurance3 ?? false,
          newbie_mode: value.settings.addons?.newbie_mode ?? false,
          training_induction: value.settings.addons?.training_induction ?? null,
          comparison_export_mode: value.settings.addons?.comparison_export_mode === 'minimal' ? 'minimal' : 'detailed',
          weight_unit: value.settings.addons?.weight_unit === 'lb' ? 'lb' : 'kg',
          simple_show_orbit: value.settings.addons?.simple_show_orbit ?? true,
          simple_show_body_index: value.settings.addons?.simple_show_body_index ?? true,
          simple_show_guided_plan: value.settings.addons?.simple_show_guided_plan ?? true,
          simple_show_hydration_reminder: value.settings.addons?.simple_show_hydration_reminder ?? false,
          simple_show_manual_workout: value.settings.addons?.simple_show_manual_workout ?? false,
          simple_show_next_action: value.settings.addons?.simple_show_next_action ?? false,
          adhd_mode: value.settings.addons?.adhd_mode ?? false,
          time_zone: value.settings.addons?.time_zone,
          meal_blocks: normalizeMealBlockSettings(value.settings.addons?.meal_blocks),
          recovery_nutrition: normalizeRecoveryNutrition(value.settings.addons?.recovery_nutrition),
          meal_start_times: normalizeMealStartTimes(value.settings.addons?.meal_start_times),
          meal_timeline_snap_minutes: normalizeMealTimelineSnap(value.settings.addons?.meal_timeline_snap_minutes),
          meal_dayline_density: normalizeMealDaylineDensity(value.settings.addons?.meal_dayline_density),
          adaptive_post_workout_dinner: value.settings.addons?.adaptive_post_workout_dinner ?? true,
          meal_rhythm_history: normalizeMealRhythmHistory(value.settings.addons?.meal_rhythm_history),
          recovery_data_source: normalizeRecoverySource(value.settings.addons?.recovery_data_source),
          recovery_history: normalizeRecoveryHistory(value.settings.addons?.recovery_history),
          watch_activity_history: normalizeWatchActivityHistory(value.settings.addons?.watch_activity_history),
          meal_protocol_overrides: value.settings.addons?.meal_protocol_overrides ?? {},
          food_scanner_front_camera: value.settings.addons?.food_scanner_front_camera ?? false,
          interface_mode: value.settings.addons?.interface_mode === 'detailed' ? 'detailed' : 'clean',
          simple_block_order: Array.isArray(value.settings.addons?.simple_block_order)
            ? value.settings.addons.simple_block_order.filter((item): item is string => typeof item === 'string')
            : [],
        },
      }
    : null
  const settingsHasCustomBmr = Boolean(settings?.addons && Object.prototype.hasOwnProperty.call(settings.addons, 'custom_bmr'))
  const storedCustomBmr = settingsHasCustomBmr ? settings!.addons.custom_bmr : value.profile?.custom_bmr
  const settingsHasCustomBmrSource = Boolean(
    settings?.addons && Object.prototype.hasOwnProperty.call(settings.addons, 'custom_bmr_source'),
  )
  const storedCustomBmrSource = settingsHasCustomBmrSource
    ? settings!.addons.custom_bmr_source
    : value.profile?.custom_bmr_source
  const policy = value.profile ? resolveProfilePolicy(value.profile) : null
  const storedBodyFat = value.profile?.body_fat_pct == null
    ? null
    : Number(value.profile.body_fat_pct)
  const bodyFat = storedBodyFat != null && Number.isFinite(storedBodyFat) ? storedBodyFat : null
  const storedBodyFatSource = normalizeBodyFatSource(value.profile?.body_fat_source)
    ?? (bodyFat == null ? null : 'legacy_unverified')
  const profile = value.profile
    ? {
        ...value.profile,
        profile_kind: policy?.kind ?? 'standard',
        bespoke_protocol_id: policy?.bespokeProtocolID ?? null,
        body_fat_pct: bodyFat,
        body_fat_source: storedBodyFatSource,
        body_fat_measured_at: value.profile.body_fat_measured_at ?? null,
        custom_bmr: storedCustomBmr == null ? null : Number(storedCustomBmr),
        custom_bmr_source: storedCustomBmr == null ? null : normalizeCustomBmrSource(storedCustomBmrSource),
        calibration_k: Number(value.profile.calibration_k ?? 1),
        seed_version: Number(value.profile.seed_version ?? 0),
        calibration_history: Array.isArray(value.profile.calibration_history)
          ? value.profile.calibration_history
          : [],
      }
    : null
  return {
    ...EMPTY_DATA,
    ...value,
    profile,
    settings,
    activity_types: value.activity_types?.length ? value.activity_types : ACTIVITY_CATALOG,
    activity_logs: value.activity_logs ?? [],
    daily_logs: (value.daily_logs ?? []).map(normalizeDailyLog),
    hydration_events: value.hydration_events ?? [],
    hydration_presets: value.hydration_presets ?? [],
    hydration_preferences: value.hydration_preferences ?? null,
    fitness_evidence: value.fitness_evidence ?? [],
  }
}

function loadScopedPrivateState(activeSession: Session): { data: AppData; queueLength: number } {
  const scope = activeSession.user.id
  let cached = loadCache(scope)
  let queue = loadQueue(scope)
  /* One-time migration from the original single-account cache. Only the
     legacy Constantine account may inherit it; friend accounts always
     start with isolated storage. */
  if (!cached && activeSession.user.user_metadata?.persona === 'constantine') {
    const legacyCache = loadCache('local')
    const legacyQueue = loadQueue('local')
    if (legacyCache) {
      cached = legacyCache
      saveCache(legacyCache, scope)
    }
    if (legacyQueue.length > 0) {
      queue = legacyQueue
      saveQueue(legacyQueue, scope)
    }
    if (legacyCache || legacyQueue.length > 0) clearAllLocal('local')
  }
  if (cached?.profile) {
    const cachedProfile = cached.profile
    cached = {
      ...cached,
      profile: {
        ...cachedProfile,
        persona: cachedProfile.persona ?? 'constantine',
        display_name: cachedProfile.display_name ?? 'Constantine',
        target_kcal: cachedProfile.target_kcal ?? null,
        target_protein_g: cachedProfile.target_protein_g ?? null,
        target_fat_g: cachedProfile.target_fat_g ?? null,
        target_carbs_g: cachedProfile.target_carbs_g ?? null,
        custom_bmr: cachedProfile.custom_bmr == null ? null : Number(cachedProfile.custom_bmr),
        custom_bmr_source: cachedProfile.custom_bmr == null
          ? null
          : normalizeCustomBmrSource(cachedProfile.custom_bmr_source),
        profile_note: cachedProfile.profile_note ?? '',
        seed_version: Number(cachedProfile.seed_version ?? 0),
        calibration_k: Number(cachedProfile.calibration_k ?? 1),
        calibration_history: Array.isArray(cachedProfile.calibration_history)
          ? cachedProfile.calibration_history
          : [],
      },
    }
  }
  return {
    data: cached ? normalizeAppData(cached) : EMPTY_DATA,
    queueLength: queue.length,
  }
}

function recordsEqual(a: object, b: object): boolean {
  const left = a as Record<string, unknown>
  const right = b as Record<string, unknown>
  const keys = Object.keys(left)
  if (keys.length !== Object.keys(right).length) return false
  return keys.every((key) => {
    const l = left[key]
    const r = right[key]
    if (l === r) return true
    if (l && r && typeof l === 'object' && typeof r === 'object') {
      return JSON.stringify(l) === JSON.stringify(r)
    }
    return false
  })
}

async function fetchAllOwnedRows(
  client: SupabaseClient,
  table: ListTable,
  userId: string,
): Promise<Array<{ id: string; user_id: string }>> {
  const pageSize = 500
  const rows: Array<{ id: string; user_id: string }> = []
  for (let offset = 0; ; offset += pageSize) {
    const { data: page, error } = await client
      .from(table)
      .select('*')
      .eq('user_id', userId)
      .order('id', { ascending: true })
      .range(offset, offset + pageSize - 1)
    if (error) {
      if (OPTIONAL_HYDRATION_TABLES.has(table) && isSchemaCacheError(error)) return rows
      throw error
    }
    rows.push(...((page ?? []).filter((row) => row.user_id === userId) as Array<{ id: string; user_id: string }>))
    if ((page?.length ?? 0) < pageSize) return rows
  }
}

async function fetchAllFitnessEvidence(
  client: SupabaseClient,
  sessionUserId: string,
): Promise<FitnessEvidenceRecord[]> {
  const pageSize = 500
  const rows: FitnessEvidenceRecord[] = []
  for (let offset = 0; ; offset += pageSize) {
    const { data: page, error } = await client
      .from('fitness_evidence')
      .select('*')
      .eq('user_id', sessionUserId)
      .order('measured_at', { ascending: false })
      .order('id', { ascending: true })
      .range(offset, offset + pageSize - 1)
    if (error) {
      if (isSchemaCacheError(error)) return rows
      throw error
    }
    rows.push(...((page ?? []).filter((row) => row.user_id === sessionUserId) as FitnessEvidenceRecord[]))
    if ((page?.length ?? 0) < pageSize) return rows
  }
}

export function AppStoreProvider({ children }: { children: ReactNode }) {
  const scopeRef = useRef(isLocalMode ? LOCAL_USER : 'pending')
  const [data, setData] = useState<AppData>(() =>
    isLocalMode ? normalizeAppData(loadCache(LOCAL_USER) ?? EMPTY_DATA) : EMPTY_DATA,
  )
  const [scoringFoodWater, setScoringFoodWater] = useState<{ ownerID: string; byDay: Record<string, number> } | null>(null)
  const [runHistory, setScoringRuns] = useState<ScoringRunHistory | null>(null)
  const [ready, setReady] = useState(isLocalMode)
  const [session, setSession] = useState<Session | null>(null)
  const [serverOwner, setServerOwner] = useState<string | null>(null)
  const serverOwnerRef = useRef<string | null>(null)
  serverOwnerRef.current = serverOwner
  const accountLoaded = isLocalMode || (!!session && serverOwner === session.user.id)
  const dailyLogsReady = isLocalMode || (accountLoaded && serverOwner === data.profile?.user_id)
  const [appAccess, setAppAccess] = useState<AccountAccessResolution>(() =>
    isLocalMode ? localAccountAccess(LOCAL_USER) : pendingAccountAccess(null),
  )
  const appAccessRef = useRef(appAccess)
  appAccessRef.current = appAccess
  const [coachContext, setCoachContext] = useState<CoachAccountContext>(EMPTY_COACH_ACCOUNT_CONTEXT)
  const coachContextRef = useRef(coachContext)
  coachContextRef.current = coachContext
  const sessionRef = useRef(session)
  sessionRef.current = session
  const [queueLen, setQueueLen] = useState(() =>
    isLocalMode ? loadQueue(LOCAL_USER).length : 0,
  )
  const [planRecord, setPlanRecord] = useState(() => isLocalMode ? loadPlanRecord(LOCAL_USER) : NO_PLAN)
  const [isPlanHeard, setIsPlanHeard] = useState(false)
  const planSync = useRef({ running: false, again: false })
  const planRetry = useRef({ timer: 0, tries: 0 })
  const [online, setOnline] = useState(navigator.onLine)
  const [hydrationRetry, setHydrationRetry] = useState(0)
  const [toasts, setToasts] = useState<Array<{ id: number; message: string; kind: 'error' | 'ok' }>>([])
  const dataRef = useRef(data)
  dataRef.current = data
  const flushing = useRef(false)
  // Keep date locks across token refreshes until the owning request settles.
  const importingDayKeys = useRef(new Map<string, Set<string>>())
  const importRetryTimer = useRef<number | null>(null)
  const importRetryAfter = useRef(new Map<string, number>())
  const importFailureCount = useRef(new Map<string, number>())
  const importErrorToasted = useRef(new Set<string>())
  const fetchRetryTimer = useRef<number | null>(null)
  const fetchFailureCount = useRef(0)
  const fetchErrorToasted = useRef(false)
  const flushRequested = useRef(false)
  const inFlightOperationId = useRef<string | null>(null)
  const mutationRevision = useRef(0)
  const fetchGeneration = useRef(0)
  const activeRead = useRef<number | null>(null)
  const accessFetchGeneration = useRef(0)
  const coachContextFetchGeneration = useRef(0)
  const hydratedPrivateOwnerRef = useRef<string | null>(isLocalMode ? LOCAL_USER : null)
  const lastSchemaToastAt = useRef(0)
  const lastSyncErrorToastAt = useRef(0)
  const pendingCache = useRef<{ data: AppData; scope: string } | null>(null)
  const cacheSaveTimer = useRef<number | null>(null)
  const queuePersistenceDurable = useRef(true)
  const ownerBoundMutationCoordinator = useRef(new OwnerBoundMutationCoordinator())
  const shadowObservationSignatureRef = useRef<string | null>(null)

  const flushPendingCache = useCallback((): boolean => {
    if (cacheSaveTimer.current !== null) {
      window.clearTimeout(cacheSaveTimer.current)
      cacheSaveTimer.current = null
    }
    const pending = pendingCache.current
    pendingCache.current = null
    return pending ? saveCache(pending.data, pending.scope) : true
  }, [])

  const scheduleCacheSave = useCallback((next: AppData) => {
    pendingCache.current = { data: next, scope: scopeRef.current }
    if (cacheSaveTimer.current !== null) return
    /* JSON serialisation and localStorage are synchronous. Coalesce rapid
       steppers/check-offs so a tap never serialises the complete app dataset
       several times in the same interaction. */
    cacheSaveTimer.current = window.setTimeout(flushPendingCache, 180)
  }, [flushPendingCache])

  const clearPrivateState = useCallback((): void => {
    ownerBoundMutationCoordinator.current.reset()
    flushPendingCache()
    fetchGeneration.current += 1
    hydratedPrivateOwnerRef.current = null
    setServerOwner(null)
    setScoringRuns(null)
    dataRef.current = EMPTY_DATA
    setData(EMPTY_DATA)
    setPlanRecord(NO_PLAN)
    setQueueLen(0)
  }, [flushPendingCache])

  const hydratePrivateState = useCallback((activeSession: Session): void => {
    if (scopeRef.current !== activeSession.user.id) return
    const privateState = loadScopedPrivateState(activeSession)
    hydratedPrivateOwnerRef.current = activeSession.user.id
    dataRef.current = privateState.data
    setData(privateState.data)
    setPlanRecord(loadPlanRecord(activeSession.user.id))
    setQueueLen(privateState.queueLength)
  }, [])

  const toast = useCallback((message: string, kind: 'error' | 'ok' = 'error') => {
    const id = Date.now() + Math.random()
    setToasts((t) => [...t, { id, message, kind }])
    window.setTimeout(() => setToasts((t) => t.filter((x) => x.id !== id)), 4200)
  }, [])

  const persist = useCallback((next: AppData) => {
    /* update the ref synchronously so several writes in one tick compose */
    dataRef.current = next
    setData(next)
    scheduleCacheSave(next)
  }, [scheduleCacheSave])

  const checkpointAccountAccess = useCallback((): void => {
    const current = appAccessRef.current
    if (current.status !== 'resolved' || current.source === 'local') return
    if (accountAccessHasAppAccess(current)) {
      saveCachedAccountAccess(current, current.owner_user_id)
    } else {
      clearCachedAccountAccess(current.owner_user_id)
    }
  }, [])

  useEffect(() => {
    const flushOnPageHide = (): void => {
      flushPendingCache()
      checkpointAccountAccess()
    }
    const flushWhenHidden = (): void => {
      if (document.visibilityState === 'hidden') flushOnPageHide()
    }
    window.addEventListener('pagehide', flushOnPageHide)
    document.addEventListener('visibilitychange', flushWhenHidden)
    return () => {
      window.removeEventListener('pagehide', flushOnPageHide)
      document.removeEventListener('visibilitychange', flushWhenHidden)
      flushPendingCache()
      checkpointAccountAccess()
      if (importRetryTimer.current !== null) {
        window.clearTimeout(importRetryTimer.current)
        importRetryTimer.current = null
      }
      if (fetchRetryTimer.current !== null) {
        window.clearTimeout(fetchRetryTimer.current)
        fetchRetryTimer.current = null
      }
      window.clearTimeout(planRetry.current.timer)
    }
  }, [checkpointAccountAccess, flushPendingCache])

  /* ---------- queue flush ---------- */
  const flush = useCallback(async () => {
    if (!supabase || !navigator.onLine || !accountAccessHasAppAccess(appAccessRef.current)) return
    if (flushing.current) {
      flushRequested.current = true
      return
    }
    flushing.current = true
    const scope = scopeRef.current
    let importedDays = false
    try {
      const syncSession = sessionRef.current
      const syncClient = syncSession?.user.id === scope
        ? createSessionBoundSupabase(syncSession.access_token)
        : null
      if (!syncClient) return
      let queue = loadQueue(scope)
      const attemptedIds = new Set<string>()
      const blockedKeys = new Set<string>()
      const blockedGroups = new Set<string>()
      for (const key of importingDayKeys.current.get(scope) ?? []) blockedKeys.add(key)
      const active = () => scopeRef.current === scope && accountAccessHasAppAccess(appAccessRef.current)
      const acknowledge = (id: string) => {
        const remaining = loadQueue(scope).filter(queued => queued.id !== id)
        queuePersistenceDurable.current = saveQueue(remaining, scope)
        return remaining
      }
      // The import owns only the dates in its batch until its conditional writes finish.
      // Unrelated daily_logs writes (such as today's water) and other tables drain immediately.
      const importDays = async (id: string, days: Record<string, unknown>[], ownedKeys: string[]) => {
        const scopeKeys = importingDayKeys.current.get(scope) ?? new Set<string>()
        for (const key of ownedKeys) scopeKeys.add(key)
        importingDayKeys.current.set(scope, scopeKeys)
        try {
          const send = () => syncHealthDays(syncClient, scope, days, active)
          let result = await send()
          if (active() && result.error && 'code' in result.error && result.error.code === '23505') {
            result = await send() // Another device created a day during this import.
          }
          if (!active()) return
          if (result.error) throw result.error
          importRetryAfter.current.delete(id)
          importFailureCount.current.delete(id)
          const remaining = acknowledge(id)
          setQueueLen(remaining.length)
          if (!remaining.some(op => op.table === 'daily_logs' && Array.isArray(op.payload))) {
            importErrorToasted.current.delete(scope)
            setHydrationRetry(value => value + 1)
          }
        } catch (error) {
          if (active()) {
            const errObj = error && typeof error === 'object' ? (error as { code?: string; status?: number; message?: string }) : null
            const message = errObj?.message ?? (error instanceof Error ? error.message : 'Network error')
            if (!importErrorToasted.current.has(scope)) {
              importErrorToasted.current.add(scope)
              toast('The Health import is saved on this device and will be sent later.')
            }
            if (isRetryableSyncError(errObj ?? { message })) {
              const attempts = (importFailureCount.current.get(id) ?? 0) + 1
              importFailureCount.current.set(id, attempts)
              const delayMs = syncBackoffDelayMs(attempts)
              importRetryAfter.current.set(id, Date.now() + delayMs)
              if (importRetryTimer.current !== null) window.clearTimeout(importRetryTimer.current)
              importRetryTimer.current = window.setTimeout(() => {
                importRetryTimer.current = null
                importRetryAfter.current.delete(id)
                if (scopeRef.current === scope && accountAccessHasAppAccess(appAccessRef.current) && navigator.onLine) {
                  void flush()
                }
              }, delayMs)
              return
            }
            // Park the batch, then release any edits already waiting on these dates.
            importRetryAfter.current.set(id, Number.POSITIVE_INFINITY)
          }
        } finally {
          const activeKeys = importingDayKeys.current.get(scope)
          if (activeKeys) {
            for (const key of ownedKeys) activeKeys.delete(key)
            if (activeKeys.size === 0) importingDayKeys.current.delete(scope)
          }
        }
        if (active() && queuePersistenceDurable.current) void flush()
      }
      while (queue.length > 0) {
        if (!active()) break
        const op = nextPendingSyncOperation(queue, attemptedIds, blockedKeys, blockedGroups)
        if (!op) break
        attemptedIds.add(op.id)
        if (isUnsendableUpsertBatch(op)) {
          queue = acknowledge(op.id)
          continue
        }
        const conflictTarget = upsertConflictTarget(op.table)
        const syncPayload = op.type === 'upsert'
          ? normalizeSyncPayload(op.table, op.payload)
          : op.payload
        if (op.table === 'daily_logs' && op.type === 'upsert' && Array.isArray(syncPayload)
          && !op.sync_group && !op.dedupe_key) {
          const retryAt = importRetryAfter.current.get(op.id) ?? 0
          if (retryAt === Number.POSITIVE_INFINITY) {
            // Other writes can finish while this flush awaits a response.
            queue = loadQueue(scope)
            const index = queue.findIndex(item => item.id === op.id)
            const parked = queue[index]
            if (!parked || !Array.isArray(parked.payload)) continue
            const remaining = remainingHealthDays(parked.payload, queue.slice(index + 1))
            if (remaining !== parked.payload) {
              if (remaining.length) parked.payload = remaining
              else {
                queue.splice(index, 1)
                importRetryAfter.current.delete(op.id)
              }
              queuePersistenceDurable.current = saveQueue(queue, scope)
              if (!queuePersistenceDurable.current) break
            }
            continue
          }
          const ownedKeys = syncOperationKeys(op)
          for (const key of ownedKeys) blockedKeys.add(key)
          if (Date.now() >= retryAt) {
            void importDays(op.id, syncPayload, ownedKeys)
          }
          continue
        }
        let error: { code?: string; message: string } | null = null
        let requestThrew = false
        inFlightOperationId.current = op.id
        try {
          /* A settings save carries only the add-on keys this website changed. The rest come from the row as it
             stands now, so a tab opened earlier cannot write old add-ons back over keys the iPhone saved since. */
          const stored = op.addon_keys && op.table === 'settings' && op.type === 'upsert' && !Array.isArray(syncPayload)
            ? await syncClient.from('settings').select('addons').eq('user_id', scope).maybeSingle()
            : null
          const sendPayload = stored?.data && !Array.isArray(syncPayload)
            ? { ...syncPayload, addons: mergeSettingsAddons(
                (stored.data.addons ?? {}) as Record<string, unknown>,
                (syncPayload.addons ?? {}) as Record<string, unknown>,
                op.addon_keys ?? []) }
            : syncPayload
          const result = op.table === 'daily_logs' && op.type === 'upsert' && Array.isArray(sendPayload)
            ? await syncHealthDays(syncClient, scope, sendPayload)
            : stored?.error ? { error: stored.error } : op.type === 'rpc'
            ? op.rpc_function
              ? await syncClient.rpc(op.rpc_function, op.payload as Record<string, unknown>)
              : { error: { message: 'Queued RPC is missing its function name' } }
            : op.type === 'upsert'
              ? conflictTarget
                ? await syncClient.from(op.table).upsert(sendPayload, { onConflict: conflictTarget })
                : await syncClient.from(op.table).upsert(sendPayload)
              : await syncClient
                  .from(op.table)
                  .delete()
                  .eq('id', (op.payload as Record<string, unknown>).id as string)
                  .eq('user_id', scope)
          error = result.error
        } catch (requestError) {
          requestThrew = true
          error = {
            message: requestError instanceof Error ? requestError.message : 'The network request failed',
          }
        } finally {
          if (inFlightOperationId.current === op.id) inFlightOperationId.current = null
        }
        if (scopeRef.current !== scope) break
        if (error) {
          queue = loadQueue(scope)
          if (op.sync_group) {
            blockedGroups.add(op.sync_group)
            syncGroupFailureBlockKeys(op).forEach((key) => blockedKeys.add(key))
          }
          /* A PostgREST schema refresh can lag just after a migration. Keep the
             write queued instead of dropping user data as a validation error. */
          if (isSchemaCacheError(error)) {
            if (Date.now() - lastSchemaToastAt.current > 15_000) {
              lastSchemaToastAt.current = Date.now()
              toast('Sync is reconnecting. Your changes are queued safely.')
            }
            blockedKeys.add(`${op.table}:*`)
            continue
          }
          /* Never discard the only durable copy of a user's server-write
             intent. Validation and policy failures can be repaired by an app
             or schema update, so retain the operation for a later replay. */
          if (Date.now() - lastSyncErrorToastAt.current > 15_000) {
            lastSyncErrorToastAt.current = Date.now()
            toast('Sync is paused. Your changes are saved on this device and will be sent later.')
          }
          if (requestThrew || error.message.toLowerCase().includes('fetch')) break
          for (const key of syncFailureBlockKeys(op)) blockedKeys.add(key)
          continue
        }
        if (op.table === 'daily_logs' && Array.isArray(syncPayload)) importedDays = true
        queue = acknowledge(op.id)
      }
      if (scopeRef.current === scope) {
        setQueueLen(loadQueue(scope).length)
        if (importedDays) setHydrationRetry(value => value + 1)
      }
    } finally {
      flushing.current = false
      inFlightOperationId.current = null
      if (flushRequested.current) {
        flushRequested.current = false
        /* The request may have belonged to an account that just signed out.
           Resume against whichever scoped account is active now. */
        if (navigator.onLine) window.setTimeout(() => void flush(), 0)
      }
    }
  }, [toast])

  const enqueue = useCallback(
    (op: {
      table: string
      type: 'upsert' | 'delete' | 'rpc'
      payload: object
      rpc_function?: string
      sync_group?: string
      dedupe_key?: string
      addon_keys?: string[]
    }) => {
      if (!supabase) return
      const queue = loadQueue(scopeRef.current)
      const rawPayload = op.payload as Record<string, unknown> | Array<Record<string, unknown>>
      const payload = op.type === 'upsert'
        ? normalizeSyncPayload(op.table, rawPayload)
        : rawPayload
      const nextQueue = enqueuePendingSyncOperation(queue, { ...op, payload }, {
        id: crypto.randomUUID(),
        ts: Date.now(),
        inFlightId: inFlightOperationId.current,
      }) as SyncOp[]
      queuePersistenceDurable.current = saveQueue(nextQueue, scopeRef.current)
      setQueueLen(nextQueue.length)
      void flush()
    },
    [flush],
  )

  const commitOwnerBoundMutation = useCallback(async <TResult,>(
    expectedOwnerID: string,
    stage: (current: AppData) => OwnerBoundStoreMutationPlan<TResult>,
  ): Promise<TResult> => {
    let committedQueue: SyncOp[] | null = null
    const result = await commitOwnerBoundMutationAtomically({
      coordinator: ownerBoundMutationCoordinator.current,
      expectedOwnerID,
      currentOwnerID: () => {
        const dataOwnerID = dataRef.current.profile?.user_id ?? dataRef.current.settings?.user_id ?? null
        return scopeRef.current === expectedOwnerID && dataOwnerID === expectedOwnerID
          ? expectedOwnerID
          : null
      },
      stage: () => {
        const plan = stage(dataRef.current)
        const normalized = normalizeAppData(plan.data)
        const resultOwnerID = normalized.profile?.user_id ?? normalized.settings?.user_id ?? null
        if (resultOwnerID !== expectedOwnerID) throw new OwnerBoundMutationAccountError()
        return { state: { ...plan, data: normalized }, result: plan.result }
      },
      persist: (staged) => {
        validateOwnerBoundMutationWrites(expectedOwnerID, staged.state.writes)
        const writes = (supabase ? staged.state.writes : []).map((write) => ({
          ...write,
          payload: write.type === 'upsert'
            ? normalizeSyncPayload(write.table, write.payload)
            : write.payload,
        }))
        const nextQueue = orderedOwnerMutationQueue(
          loadQueue(expectedOwnerID),
          writes,
          `owner-mutation:${crypto.randomUUID()}`,
          () => crypto.randomUUID(),
          () => Date.now(),
          inFlightOperationId.current,
        )
        const persisted = saveCacheAndQueueAtomically(staged.state.data, nextQueue, expectedOwnerID)
        if (persisted) committedQueue = nextQueue
        return persisted
      },
      publish: (plan) => {
        if (!committedQueue) return
        if (cacheSaveTimer.current !== null) {
          window.clearTimeout(cacheSaveTimer.current)
          cacheSaveTimer.current = null
        }
        pendingCache.current = null
        mutationRevision.current += 1
        dataRef.current = plan.data
        setData(plan.data)
        queuePersistenceDurable.current = true
        setQueueLen(committedQueue.length)
      },
    })
    void flush()
    return result
  }, [flush])

  /* ---------- writes ---------- */
  const upsert = useCallback(
    <T extends { id: string }>(table: ListTable, row: T) => {
      const normalizedRow = normalizeSyncRecord(table, row)
      mutationRevision.current += 1
      const cur = dataRef.current
      const list = cur[table] as unknown as T[]
      const i = list.findIndex((r) => r.id === normalizedRow.id)
      // A day has several independent writers. Fill defaults for display only.
      const localRow = table === 'daily_logs'
        ? normalizeDailyLog({ ...cur.daily_logs[i], ...normalizedRow })
        : normalizedRow
      const nextList = i >= 0
        ? list.map((r, index) => index === i ? localRow : r)
        : [...list, localRow]
      persist({ ...cur, [table]: nextList })
      enqueue({ table, type: 'upsert', payload: normalizedRow as unknown as Record<string, unknown> })
    },
    [persist, enqueue],
  )

  /* bulk merge for imports: one state update, chunked sync ops */
  const bulkUpsert = useCallback(
    <T extends { id: string }>(table: ListTable, rows: T[], options?: SyncWriteOptions) => {
      if (rows.length === 0) return
      if (rows.some(row => 'user_id' in row && row.user_id !== scopeRef.current)) {
        throw new Error('Account changed while preparing the import')
      }
      const normalizedRows = dedupeUpsertRows(
        table,
        rows.map((row) => normalizeSyncRecord(table, row) as T & Record<string, unknown>),
      ) as T[]
      mutationRevision.current += 1
      const cur = dataRef.current
      const list = cur[table] as unknown as T[]
      const payload = normalizedRows as Array<T & Record<string, unknown>>
      const nextList = table === 'daily_logs'
        ? replayPendingList(table, cur.daily_logs, [{ table, type: 'upsert', payload }]).map(normalizeDailyLog)
        : dedupeUpsertRows(table, [...list, ...normalizedRows] as Array<T & Record<string, unknown>>)
      persist({ ...cur, [table]: nextList })
      // PostgREST batches use one column list. Mixing food-only and water-only
      // patches would fill absent columns with nulls on the other days.
      const groups = new Map<string, typeof payload>()
      for (const row of payload) {
        const key = table === 'daily_logs' ? Object.keys(row).sort().join(',') : ''
        if (!groups.has(key)) groups.set(key, [])
        groups.get(key)!.push(row)
      }
      for (const group of groups.values()) {
        for (let i = 0; i < group.length; i += 400) {
          if (table === 'daily_logs') {
            importErrorToasted.current.delete(scopeRef.current)
            importRetryAfter.current.clear()
          }
          enqueue({ table, type: 'upsert', payload: group.slice(i, i + 400), sync_group: options?.syncGroup })
        }
      }
    },
    [persist, enqueue],
  )

  const remove = useCallback(
    (table: ListTable, id: string) => {
      mutationRevision.current += 1
      const cur = dataRef.current
      const list = cur[table] as Array<{ id: string }>
      persist({ ...cur, [table]: list.filter((r) => r.id !== id) })
      enqueue({ table, type: 'delete', payload: { id } })
    },
    [persist, enqueue],
  )

  const setProfile = useCallback(
    (patch: object) => {
      const cur = dataRef.current
      if (!cur.profile) return
      mutationRevision.current += 1
      const profile = { ...cur.profile, ...patch, updated_at: new Date().toISOString() }
      persist({ ...cur, profile })
      enqueue({ table: 'profile', type: 'upsert', payload: profile })
    },
    [persist, enqueue],
  )

  const saveAvatarStartingPoints = useCallback(async (owner: string, points: AvatarStartingPoints) => {
    const profile = dataRef.current.profile
    if (!profile || scopeRef.current !== owner || profile.user_id !== owner
      || resolveProfilePolicy(profile).kind !== 'standard' || !validStartingPoints(points)) {
      throw new Error('Invalid starting points or account')
    }
    let saved = profile.avatar_starting_points
    if (!validStartingPoints(saved)) {
      if (isLocalMode) {
        saved = points
      } else {
        const active = sessionRef.current
        const client = active?.user.id === owner ? createSessionBoundSupabase(active.access_token) : null
        if (!client) throw new Error('Account changed')
        saved = await saveRemoteStartingPoints(client, owner, points)
      }
      const latest = dataRef.current
      if (scopeRef.current !== owner || latest.profile?.user_id !== owner) throw new Error('Account changed')
      mutationRevision.current += 1
      persist({ ...latest, profile: { ...latest.profile, avatar_starting_points: saved } })
    }
    const confirmed = saved
    return avatarStatKeys.every(key => confirmed[key] === points[key]) ? 'saved' as const : 'already_saved' as const
  }, [persist])

  const setSettings = useCallback(
    (patch: Partial<Settings>, options?: SyncWriteOptions) => {
      const cur = dataRef.current
      if (!cur.settings) return
      mutationRevision.current += 1
      const settings = { ...cur.settings, ...patch }
      const hasCustomBmr = Boolean(patch.addons && Object.prototype.hasOwnProperty.call(patch.addons, 'custom_bmr'))
      const hasCustomBmrSource = Boolean(
        patch.addons && Object.prototype.hasOwnProperty.call(patch.addons, 'custom_bmr_source'),
      )
      const profile = (hasCustomBmr || hasCustomBmrSource) && cur.profile
        ? {
            ...cur.profile,
            custom_bmr: hasCustomBmr ? patch.addons?.custom_bmr ?? null : cur.profile.custom_bmr,
            custom_bmr_source: hasCustomBmrSource
              ? normalizeCustomBmrSource(patch.addons?.custom_bmr_source)
              : cur.profile.custom_bmr_source,
            updated_at: new Date().toISOString(),
          }
        : cur.profile
      persist({ ...cur, settings, profile })
      enqueue({ table: 'settings', type: 'upsert', payload: settings, sync_group: options?.syncGroup,
        addon_keys: settingsAddonChanges(cur.settings.addons, settings.addons) })
    },
    [persist, enqueue],
  )

  const setHydrationPreferences = useCallback((patch: Partial<HydrationPreferences>) => {
    const cur = dataRef.current
    const now = new Date().toISOString()
    const existing = cur.hydration_preferences
    const userId = existing?.user_id ?? cur.profile?.user_id ?? cur.settings?.user_id
    if (!userId) return
    mutationRevision.current += 1
    const row: HydrationPreferences = {
      target_ml: 2_750,
      target_mode: inferredHydrationTargetMode(existing?.target_mode, existing?.target_ml),
      display_unit: 'liters',
      reminders_enabled: false,
      reminder_interval_minutes: 90,
      quiet_hours_start_minutes: 1_290,
      quiet_hours_end_minutes: 480,
      shows_preset_names: true,
      confirmation_haptics: true,
      motion_intensity: 'subtle',
      created_at: existing?.created_at ?? now,
      ...existing,
      ...patch,
      user_id: userId,
      updated_at: now,
    }
    persist({ ...cur, hydration_preferences: row })
    enqueue({ table: 'hydration_preferences', type: 'upsert', payload: row })
  }, [enqueue, persist])

  const recordFitnessEvidence = useCallback((evidence: NormalizedFitnessEvidence) => {
    const scope = scopeRef.current
    if (evidence.user_id !== scope) throw new Error('fitness_evidence_account_mismatch')
    if (
      evidence.confidence !== 'low'
      || !['structured_self_report', 'user_entered_external_result'].includes(evidence.source)
    ) {
      throw new Error('fitness_evidence_trusted_source_required')
    }

    if (!supabase) {
      const localRecord: FitnessEvidenceRecord = {
        id: crypto.randomUUID(),
        user_id: evidence.user_id,
        metric: evidence.metric,
        value: evidence.value,
        unit: evidence.unit,
        source: evidence.source,
        protocol: evidence.protocol,
        device: evidence.device,
        measured_at: evidence.measured_at,
        imported_at: evidence.imported_at,
        confidence: evidence.confidence,
        metadata: evidence.metadata,
        supersedes_id: evidence.supersedes_id,
        client_idempotency_key: evidence.client_idempotency_key,
      }
      const current = dataRef.current
      const retained = current.fitness_evidence.filter((row) =>
        row.client_idempotency_key !== localRecord.client_idempotency_key)
      persist({ ...current, fitness_evidence: [localRecord, ...retained] })
      return
    }

    enqueue({
      table: 'fitness_evidence',
      type: 'rpc',
      rpc_function: 'record_user_fitness_evidence',
      payload: {
        p_metric: evidence.metric,
        p_value: evidence.value,
        p_unit: evidence.unit,
        p_measured_at: evidence.measured_at,
        p_client_idempotency_key: evidence.client_idempotency_key,
        p_source: evidence.source,
        p_protocol: evidence.protocol,
        p_device: evidence.device,
        p_metadata: evidence.metadata,
        p_supersedes_id: evidence.supersedes_id,
      },
    })
  }, [enqueue, persist])

  /* ---------- meal plan ---------- */
  const storePlanRecord = useCallback((record: PlanRecord, scope: string, isHeard = false) => {
    savePlanRecord(record, scope)
    if (scopeRef.current !== scope) return
    setPlanRecord(record)
    setIsPlanHeard(isHeard)
  }, [])

  useEffect(() => watchPlanRecord(() => scopeRef.current, () => {
    setPlanRecord(loadPlanRecord(scopeRef.current))
    setIsPlanHeard(true)
  }), [])

  const syncMealPlan = useCallback(async (): Promise<void> => {
    const scope = scopeRef.current
    const active = () => scopeRef.current === scope && accountAccessHasAppAccess(appAccessRef.current)
    const client = sessionRef.current?.user.id === scope ? createSessionBoundSupabase(sessionRef.current.access_token) : null
    if (!client || !navigator.onLine || !active()) return
    if (planSync.current.running) {
      planSync.current.again = true
      return
    }
    planSync.current = { running: true, again: false }
    try {
      const store = (record: PlanRecord) => {
        const held = loadPlanRecord(scope)
        // Another device saved this plan, and brought it up to today there.
        storePlanRecord(record, scope, !held.unsent && !sameJSON(record.row, held.row))
      }
      await syncPlan({ load: () => loadPlanRecord(scope), store, active },
        // Only a merge needs the cookbook, so not even its loader is part of the first download.
        planServer(client), async () => (await import('../lib/cookbook/load')).loadCookbook())
    } catch {
      /* What waits stays on this device and goes out with the next sync. Whoever has not seen their plan yet looks at an empty
         page, and one lost answer must not leave it empty. */
      if (scopeRef.current === scope && !loadPlanRecord(scope).isKnown) {
        window.clearTimeout(planRetry.current.timer)
        const tries = planRetry.current.tries + 1
        planRetry.current = { tries, timer: window.setTimeout(() => void syncMealPlan(), syncBackoffDelayMs(tries)) }
      }
    } finally {
      const { again } = planSync.current
      planSync.current = { running: false, again: false }
      if (again) void syncMealPlan()
    }
  }, [storePlanRecord])

  const changeMealPlan = useCallback<StoreValue['changeMealPlan']>((edit) => {
    const scope = scopeRef.current
    storePlanRecord(changePlan(loadPlanRecord(scope), edit, new Date().toISOString().slice(0, 10)), scope)
    void syncMealPlan()
  }, [storePlanRecord, syncMealPlan])

  const endMealPlan = useCallback(() => {
    const scope = scopeRef.current
    storePlanRecord(endPlan(loadPlanRecord(scope)), scope)
    void syncMealPlan()
  }, [storePlanRecord, syncMealPlan])

  /* ---------- auth + initial fetch ---------- */
  const adoptSession = useCallback((nextSession: Session | null) => {
    /* Finish the previous account's cache write before changing the scope. */
    ownerBoundMutationCoordinator.current.reset()
    flushPendingCache()
    checkpointAccountAccess()
    fetchGeneration.current += 1
    accessFetchGeneration.current += 1
    coachContextFetchGeneration.current += 1
    if (importRetryTimer.current !== null) {
      window.clearTimeout(importRetryTimer.current)
      importRetryTimer.current = null
    }
    importRetryAfter.current.clear()
    importFailureCount.current.clear()
    importErrorToasted.current.clear()
    if (fetchRetryTimer.current !== null) {
      window.clearTimeout(fetchRetryTimer.current)
      fetchRetryTimer.current = null
    }
    fetchFailureCount.current = 0
    fetchErrorToasted.current = false
    coachContextRef.current = EMPTY_COACH_ACCOUNT_CONTEXT
    setCoachContext(EMPTY_COACH_ACCOUNT_CONTEXT)
    queuePersistenceDurable.current = true
    if (nextSession) {
      const scope = nextSession.user.id
      const currentAccess = appAccessRef.current
      const sameAccessOwner = scopeRef.current === scope && currentAccess.owner_user_id === scope
      const cachedAccess = sameAccessOwner ? null : loadCachedAccountAccess(scope)
      const nextAccess = sameAccessOwner ? currentAccess : cachedAccess ?? pendingAccountAccess(scope)
      appAccessRef.current = nextAccess
      setAppAccess(nextAccess)
      scopeRef.current = scope
      if (accountAccessHasAppAccess(nextAccess)) {
        hydratePrivateState(nextSession)
      } else {
        clearPrivateState()
      }
    } else {
      scopeRef.current = 'pending'
      const nextAccess = pendingAccountAccess(null)
      appAccessRef.current = nextAccess
      setAppAccess(nextAccess)
      clearPrivateState()
    }
    setSession(nextSession)
    setReady(true)
  }, [checkpointAccountAccess, clearPrivateState, flushPendingCache, hydratePrivateState])

  useEffect(() => {
    if (!supabase) {
      /* Local mode: seed on first ever run */
      if (!dataRef.current.profile) {
        const persona = getSelectedPersona() ?? 'constantine'
        void import('../data/seed').then(({ buildSeedData }) => {
          if (!dataRef.current.profile) persist(buildSeedData(LOCAL_USER, persona))
        })
      } else if (Number(dataRef.current.profile.seed_version ?? 0) < CURRENT_SEED_VERSION) {
        const persona = dataRef.current.profile.persona
        void import('../data/seed').then(({ buildSeedData }) => {
          const current = dataRef.current
          if (!current.profile || Number(current.profile.seed_version ?? 0) >= CURRENT_SEED_VERSION) return
          persist(normalizeAppData(repairSeedDefinitions(current, buildSeedData(LOCAL_USER, persona)).data))
        })
      }
      return
    }
    void supabase.auth.getSession().then(({ data: { session: s } }) => {
      adoptSession(s)
    })
    const { data: sub } = supabase.auth.onAuthStateChange((_evt, s) => adoptSession(s))
    return () => sub.subscription.unsubscribe()
  }, [adoptSession, persist])

  const refreshAppAccess = useCallback(async (options?: RefreshAppAccessOptions): Promise<void> => {
    const accessSession = sessionRef.current
    if (!accessSession) return
    const expectedUserID = accessSession.user.id
    if (scopeRef.current !== expectedUserID) return
    const generation = ++accessFetchGeneration.current
    const previousAccess = appAccessRef.current

    if (options?.failClosed) {
      const checking = accountAccessAfterRelationshipMutation(
        previousAccess,
        expectedUserID,
        'Access is being rechecked',
      )
      clearCachedAccountAccess(expectedUserID)
      if (accountAccessHasAppAccess(checking)) {
        saveCachedAccountAccess(checking, expectedUserID)
      } else {
        clearPrivateState()
      }
      appAccessRef.current = checking
      setAppAccess(checking)
    }

    const client = createSessionBoundSupabase(accessSession.access_token)
    if (!navigator.onLine || !client) {
      const message = navigator.onLine
        ? 'Access service is unavailable'
        : 'Access check is waiting for a connection'
      const failed = accountAccessAfterFailure(appAccessRef.current, expectedUserID, message)
      if (!accountAccessHasAppAccess(failed)) clearCachedAccountAccess(expectedUserID)
      appAccessRef.current = failed
      setAppAccess(failed)
      return
    }

    try {
      const next = await fetchMyAppAccess(async (name, args) => {
        const result = await client.rpc(name, args)
        return {
          data: result.data,
          error: result.error ? { message: result.error.message } : null,
        }
      }, expectedUserID)
      if (
        scopeRef.current !== expectedUserID
        || sessionRef.current?.user.id !== expectedUserID
        || generation !== accessFetchGeneration.current
      ) return

      const accepted = validatedAccountAccessProgression(previousAccess, next)
      appAccessRef.current = accepted
      setAppAccess(accepted)
      if (accountAccessHasAppAccess(accepted)) {
        saveCachedAccountAccess(accepted, expectedUserID)
      } else {
        clearCachedAccountAccess(expectedUserID)
      }
    } catch (error) {
      if (
        scopeRef.current !== expectedUserID
        || sessionRef.current?.user.id !== expectedUserID
        || generation !== accessFetchGeneration.current
      ) return
      const message = error instanceof Error ? error.message : 'Access service is unavailable'
      const failed = error instanceof AccountAccessProtocolError
        ? failedAccountAccess(expectedUserID, message)
        : accountAccessAfterFailure(appAccessRef.current, expectedUserID, message)
      if (error instanceof AccountAccessProtocolError || !accountAccessHasAppAccess(failed)) {
        clearCachedAccountAccess(expectedUserID)
      }
      appAccessRef.current = failed
      setAppAccess(failed)
    }
  }, [clearPrivateState])

  const fetchAll = useCallback(async () => {
    if (!session || !accountAccessHasAppAccess(appAccessRef.current)) return
    const sessionUserId = session.user.id
    const sb = createSessionBoundSupabase(session.access_token)
    if (!sb || scopeRef.current !== sessionUserId) return
    void syncMealPlan()
    const accountPersona = personaFromUserMetadata(session.user.user_metadata)
    const generation = ++fetchGeneration.current
    activeRead.current = generation
    const coachGeneration = ++coachContextFetchGeneration.current
    const revision = mutationRevision.current
    const pendingBefore = loadQueue(sessionUserId)
    try {
      const [profileRes, settingsRes, hydrationPreferencesRes, catalogRes, evidenceRows, listRows, coachRes] = await Promise.all([
        sb.from('profile').select('*').eq('user_id', sessionUserId).maybeSingle(),
        sb.from('settings').select('*').eq('user_id', sessionUserId).maybeSingle(),
        sb.from('hydration_preferences').select('*').eq('user_id', sessionUserId).maybeSingle(),
        sb.from('activity_types').select('*'),
        fetchAllFitnessEvidence(sb, sessionUserId),
        Promise.all(LIST_TABLES.map((table) => fetchAllOwnedRows(sb, table, sessionUserId))),
        fetchCoachAccountContext(sb),
      ])
      if (
        scopeRef.current !== sessionUserId
        || fetchGeneration.current !== generation
        || !accountAccessHasAppAccess(appAccessRef.current)
      ) return
      const failed = [profileRes, settingsRes, hydrationPreferencesRes, catalogRes]
        .find((result) => result.error && !isSchemaCacheError(result.error))?.error
      if (failed) throw failed
      if (!coachRes.error && coachGeneration === coachContextFetchGeneration.current) {
        coachContextRef.current = coachRes.context
        setCoachContext(coachRes.context)
      }
      const pending = mergePendingSyncOperations(pendingBefore, loadQueue(sessionUserId))
      /* Never let a SELECT that began before a local edit replace that edit.
         Retry from the durable cache/outbox once this render settles. */
      if (mutationRevision.current !== revision) {
        setHydrationRetry((value) => value + 1)
        return
      }
      const next: AppData = {
        ...EMPTY_DATA,
        profile: replayPendingSingleton(
          'profile',
          (profileRes.data?.user_id === sessionUserId ? profileRes.data : null) as NonNullable<AppData['profile']> | null,
          pending,
        ) as AppData['profile'],
        settings: replayPendingSingleton(
          'settings',
          (settingsRes.data?.user_id === sessionUserId ? settingsRes.data : null) as Settings | null,
          pending,
        ),
        hydration_preferences: replayPendingSingleton(
          'hydration_preferences',
          (hydrationPreferencesRes.data?.user_id === sessionUserId
            ? hydrationPreferencesRes.data : null) as HydrationPreferences | null,
          pending,
        ),
        activity_types: catalogRes.data?.length
          ? catalogRes.data.map((row) => normalizeActivityType(row as Parameters<typeof normalizeActivityType>[0]))
          : ACTIVITY_CATALOG,
        rpg_snapshots: dataRef.current.rpg_snapshots,
        fitness_evidence: evidenceRows.filter((row) => row.user_id === sessionUserId),
      }
      LIST_TABLES.forEach((table, index) => {
        const remoteRows = (listRows[index] ?? [])
          .filter((row) => row.user_id === sessionUserId) as Array<{ id: string }>
        ;(next as unknown as Record<string, unknown>)[table] = replayPendingList(table, remoteRows, pending)
      })
      next.daily_logs = next.daily_logs.map(normalizeDailyLog)

      const missingProfileGoal = missingProfileTrainingGoal(next, sessionUserId)
      if (missingProfileGoal) {
        const recovered = await sb.from('profile').upsert({
          id: sessionUserId,
          user_id: sessionUserId,
          display_name: 'APEX Athlete',
          goal: recommendedGoalForTrainingGoal(missingProfileGoal),
          profile_kind: 'standard',
          bespoke_protocol_id: null,
          body_fat_pct: null,
          body_fat_source: null,
          seed_version: CURRENT_SEED_VERSION,
        }, { onConflict: 'user_id' }).select('*').abortSignal(AbortSignal.timeout(20000)).single()
        if (recovered.error) throw recovered.error
        if (
          scopeRef.current !== sessionUserId ||
          fetchGeneration.current !== generation ||
          mutationRevision.current !== revision
        ) {
          setHydrationRetry((value) => value + 1)
          return
        }
        next.profile = recovered.data as AppData['profile']
      }

      // A repair writes only the add-on keys it changed, so it never sends this copy's other keys over newer ones.
      const fetchedAddons = next.settings?.addons ?? {}
      const held = dataRef.current.settings
      if (next.settings && held?.user_id === sessionUserId) {
        next.settings = { ...next.settings, addons: keepingEatingTimes(next.settings.addons ?? {}, held.addons) }
      }
      const protectedProgrammeRepair = repairProtectedOriginalTrainingProgrammeAddons(next)
      if (protectedProgrammeRepair && next.settings) {
        next.settings = { ...next.settings, addons: protectedProgrammeRepair }
      }
      const needsSeedRepair = shouldRepairSeedDefinitions(next)
      if (needsSeedRepair) {
        const { buildSeedData } = await import('../data/seed')
        if (
          scopeRef.current !== sessionUserId ||
          fetchGeneration.current !== generation ||
          mutationRevision.current !== revision
        ) {
          setHydrationRetry((value) => value + 1)
          return
        }
        const seeded = buildSeedData(sessionUserId, accountPersona)
        const repair = repairSeedDefinitions(next, seeded)
        persist(normalizeAppData(repair.data))

        if (repair.needsRepair) {
          /* Definition rows go first and the profile version marker goes last.
             A second device can therefore resume an interrupted repair safely. */
          if ((repair.settingsChanged || settingsAddonChanges(fetchedAddons, next.settings?.addons ?? {}).length) && repair.data.settings) {
            enqueue({ table: 'settings', type: 'upsert', payload: repair.data.settings,
              addon_keys: settingsAddonChanges(fetchedAddons, repair.data.settings.addons) })
          }
          for (const id of repair.removed.meals) {
            enqueue({ table: 'meals', type: 'delete', payload: { id } })
          }
          for (const id of repair.removed.supplements) {
            enqueue({ table: 'supplements', type: 'delete', payload: { id } })
          }
          for (const id of repair.removed.exercises) {
            enqueue({ table: 'exercises', type: 'delete', payload: { id } })
          }
          const seedTables: SeedDefinitionTable[] = ['meals', 'supplements', 'programs', 'program_days', 'exercises']
          for (const table of seedTables) {
            if (repair.missing[table].length > 0) {
              enqueue({ table, type: 'upsert', payload: dedupeUpsertRows(table, repair.missing[table] as unknown as Array<Record<string, unknown>>) })
            }
          }
          if (repair.profileChanged && repair.data.profile) {
            enqueue({ table: 'profile', type: 'upsert', payload: repair.data.profile })
          }
        }
      } else {
        persist(normalizeAppData(next))
        if (next.settings && settingsAddonChanges(fetchedAddons, next.settings.addons).length) {
          enqueue({ table: 'settings', type: 'upsert', payload: next.settings,
            addon_keys: settingsAddonChanges(fetchedAddons, next.settings.addons) })
        }
      }
      if (fetchRetryTimer.current !== null) {
        window.clearTimeout(fetchRetryTimer.current)
        fetchRetryTimer.current = null
      }
      fetchFailureCount.current = 0
      fetchErrorToasted.current = false
      setServerOwner(sessionUserId)
    } catch {
      if (scopeRef.current !== sessionUserId || fetchGeneration.current !== generation) return
      if (!fetchErrorToasted.current) {
        fetchErrorToasted.current = true
        toast('Could not reach FITR MAX. Showing what is saved on this device.')
      }
      if (navigator.onLine) {
        fetchFailureCount.current += 1
        const delayMs = syncBackoffDelayMs(fetchFailureCount.current)
        if (fetchRetryTimer.current !== null) window.clearTimeout(fetchRetryTimer.current)
        fetchRetryTimer.current = window.setTimeout(() => {
          fetchRetryTimer.current = null
          if (
            scopeRef.current === sessionUserId
            && fetchGeneration.current === generation
            && accountAccessHasAppAccess(appAccessRef.current)
            && navigator.onLine
          ) {
            setHydrationRetry((value) => value + 1)
          }
        }, delayMs)
      }
    } finally {
      if (activeRead.current === generation) activeRead.current = null
    }
  }, [session, persist, enqueue, syncMealPlan, toast])

  /* Throws, so that whoever pressed a button learns about it. In the background what is known stays until the next look. */
  const refreshCoachContext = useCallback(async () => {
    if (!session || scopeRef.current !== session.user.id) return
    const sb = createSessionBoundSupabase(session.access_token)
    if (!sb) return
    const expectedUserID = session.user.id
    const generation = ++coachContextFetchGeneration.current
    const result = await fetchCoachAccountContext(sb)
    if (result.error) throw result.error
    if (
      scopeRef.current !== expectedUserID
      || generation !== coachContextFetchGeneration.current
    ) return
    coachContextRef.current = result.context
    setCoachContext(result.context)
  }, [session])

  useEffect(() => {
    if (!session || isLocalMode) return
    if (accountAccessHasAppAccess(appAccess)) {
      if (hydratedPrivateOwnerRef.current !== session.user.id) hydratePrivateState(session)
    } else {
      clearPrivateState()
    }
  }, [appAccess, clearPrivateState, hydratePrivateState, session])

  useEffect(() => {
    // Revalidating cached access can finish while the initial download is still in flight.
    // Reuse that read. Sign-in changes and revocations invalidate its generation.
    if (session && accountAccessHasAppAccess(appAccess) && activeRead.current !== fetchGeneration.current) void fetchAll()
  }, [appAccess, session, fetchAll, hydrationRetry])

  useEffect(() => {
    if (session) {
      void refreshAppAccess()
      void refreshCoachContext().catch(() => {})
    }
  }, [session, refreshAppAccess, refreshCoachContext])

  useEffect(() => {
    const deadline = accountAccessNextChangeAt(appAccess, Date.now(), coachContext)
    if (deadline === null) return
    const remaining = Math.max(0, deadline - Date.now())
    const reachesDeadline = remaining <= MAX_BROWSER_TIMEOUT_MS
    const timer = window.setTimeout(() => {
      const current = appAccessRef.current
      if (current !== appAccess || current.status !== 'resolved') return

      /* Re-render against the elapsed-time clock before any network response,
         so a continuously open or offline tab closes access at the deadline. */
      const reevaluated: AccountAccessResolution = { ...current }
      appAccessRef.current = reevaluated
      setAppAccess(reevaluated)
      if (reachesDeadline) {
        if (!accountAccessHasAppAccess(reevaluated)) {
          clearCachedAccountAccess(reevaluated.owner_user_id)
        }
        void Promise.allSettled([
          refreshAppAccess(),
          refreshCoachContext(),
        ])
      }
    }, Math.min(remaining, MAX_BROWSER_TIMEOUT_MS))
    return () => window.clearTimeout(timer)
  }, [appAccess, coachContext, refreshAppAccess, refreshCoachContext])

  /* A profile switch can interrupt an in-flight write after Supabase has
     received it but before the local queue is acknowledged. Resume every
     scoped queue as soon as that account is active again, even if the user
     has not made another edit yet. */
  useEffect(() => {
    if (session && online && queueLen > 0 && accountAccessHasAppAccess(appAccess)) void flush()
  }, [appAccess, session, online, queueLen, flush])

  /* ---------- activity automation shared by every route ---------- */
  useEffect(() => {
    const profile = data.profile
    if (!profile || !dailyLogsReady) return
    const date = zonedClock(new Date(), timeZoneFromSettings(data.settings)).date
    const context = eventContextFor(
      date,
      data.events.filter((event) => event.user_id === profile.user_id),
    )
    if (!context?.isDuring || context.event.type !== 'filming_championship') return
    const catalog = activityCatalogMap(data.activity_types)
    let index = 0
    const blocks = championshipPrefill(() =>
      activityLogId(date, profile.user_id, `event:${context.event.id}:${index++}`),
    )
    for (const block of blocks) {
      if (!data.activity_logs.some(
        (log) => log.user_id === profile.user_id && log.id === block.id,
      )) {
        upsert('activity_logs', activityLogFromBlock(block, weighedProfile(data, date) ?? profile, date, catalog))
      }
    }
  }, [dailyLogsReady, data, upsert])

  // The last energy result this page saved. A page of another version may count the day differently, and the two
  // would otherwise correct each other without end.
  const savedEnergy = useRef('')
  useEffect(() => {
    const profile = data.profile
    if (!profile || !dailyLogsReady || profile.user_id !== scopeRef.current) return
    const date = zonedClock(new Date(), timeZoneFromSettings(data.settings)).date
    const catalog = activityCatalogMap(data.activity_types)
    const activityLogs = data.activity_logs.filter(
      (log) => log.user_id === profile.user_id && log.date === date,
    )
    const blocks = activityLogs.map((log) => blockFromActivityLog(log, catalog))
    const wearableActiveCalories = (data.settings?.addons.watch_activity_history ?? [])
      .filter((record) => record.date === date)
      .at(-1)?.active_calories
    // The same weighed profile and targets as the Nutrition page, or the two would save different numbers for one day.
    const nutrition = todaysNutrition(data, date)
    if (!nutrition) return
    const estimate = estimateActivityDay(nutrition.profile, blocks, catalog, undefined, wearableActiveCalories)
    const usesWholeDayProtocol = Boolean(personalTargetFor(profile))
    const mode = estimate.hasMeaningfulActivity && !usesWholeDayProtocol ? 'precise' : 'quick'
    const estimatedTdee = mode === 'precise' ? estimate.tdee : nutrition.targets.tdee
    const computedPal = estimate.bmr > 0
      ? Math.round((estimatedTdee / estimate.bmr) * 100) / 100
      : null
    const existing = data.daily_logs.find(
      (log) => log.user_id === profile.user_id && log.date === date,
    )
    if (
      existing?.activity_mode === mode &&
      existing.estimated_tdee === estimatedTdee &&
      (existing.computed_pal ?? null) === computedPal
    ) return
    const result = [profile.user_id, date, mode, estimatedTdee, computedPal].join()
    if (savedEnergy.current === result) return
    savedEnergy.current = result
    upsert('daily_logs', dailyActivityUpdate(profile.user_id, date, existing, {
      estimated_tdee: estimatedTdee,
      computed_pal: computedPal,
      activity_mode: mode,
    }))
  }, [dailyLogsReady, data, upsert])

  /* ---------- realtime merge from other devices ---------- */
  useEffect(() => {
    const sb = supabase
    if (!sb || !session || !accountAccessHasAppAccess(appAccess)) return
    const channel = sb
      .channel(`apex-sync-${session.user.id}`)
      .on('postgres_changes', { event: '*', schema: 'public' }, (payload) => {
        if (
          scopeRef.current !== session.user.id
          || !accountAccessHasAppAccess(appAccessRef.current)
        ) return
        const table = payload.table
        // Only the signal to read again, what waits here is merged in one place. This page's own save is no news.
        if (table === 'meal_plans') {
          const { row } = loadPlanRecord(session.user.id), now = payload.new as { id?: string; revision?: number; ended_at?: string | null }
          return row && row.id === now.id && row.revision === now.revision && !now.ended_at ? undefined : void syncMealPlan()
        }
        if (table !== 'profile' && table !== 'settings' && table !== 'fitness_evidence' && !isListTable(table)) return
        const cur = dataRef.current
        if (table === 'profile') {
          if (payload.new) {
            const incoming = payload.new as NonNullable<AppData['profile']>
            if (incoming.user_id !== session.user.id) return
            if (hasPendingSyncForRecord(loadQueue(session.user.id), table, incoming.id)) return
            const profile = {
              ...incoming,
              custom_bmr: cur.settings?.addons.custom_bmr ?? cur.profile?.custom_bmr ?? null,
              custom_bmr_source: normalizeCustomBmrSource(
                cur.settings?.addons.custom_bmr_source ?? cur.profile?.custom_bmr_source,
              ),
            }
            if (cur.profile && recordsEqual(cur.profile, profile)) return
            persistSilent({ ...cur, profile })
          }
          return
        }
        if (table === 'settings') {
          if (payload.new) {
            const incoming = payload.new as Settings
            if (incoming.user_id !== session.user.id) return
            const settings = { ...incoming, addons: keepingEatingTimes(incoming.addons ?? {}, cur.settings?.addons) }
            if (hasPendingSyncForRecord(loadQueue(session.user.id), table, settings.user_id)) return
            if (cur.settings && recordsEqual(cur.settings, settings)) return
            const hasCustomBmr = Object.prototype.hasOwnProperty.call(settings.addons ?? {}, 'custom_bmr')
            const hasCustomBmrSource = Object.prototype.hasOwnProperty.call(settings.addons ?? {}, 'custom_bmr_source')
            const profile = (hasCustomBmr || hasCustomBmrSource) && cur.profile
              ? {
                  ...cur.profile,
                  custom_bmr: hasCustomBmr ? settings.addons.custom_bmr ?? null : cur.profile.custom_bmr,
                  custom_bmr_source: hasCustomBmrSource
                    ? normalizeCustomBmrSource(settings.addons.custom_bmr_source)
                    : cur.profile.custom_bmr_source,
                }
              : cur.profile
            persistSilent({ ...cur, settings, profile })
          }
          return
        }
        if (table === 'fitness_evidence') {
          const list = cur.fitness_evidence
          if (payload.eventType === 'DELETE') {
            const old = payload.old as { id?: string; user_id?: string }
            if (old.user_id && old.user_id !== session.user.id) return
            if (!old.id || !list.some((row) => row.id === old.id)) return
            persistSilent({ ...cur, fitness_evidence: list.filter((row) => row.id !== old.id) })
          } else {
            const incoming = payload.new as FitnessEvidenceRecord
            if (incoming.user_id !== session.user.id) return
            const index = list.findIndex((row) => row.id === incoming.id)
            if (index >= 0 && recordsEqual(list[index], incoming)) return
            const fitnessEvidence = index >= 0
              ? list.map((row) => row.id === incoming.id ? incoming : row)
              : [incoming, ...list]
            persistSilent({ ...cur, fitness_evidence: fitnessEvidence })
          }
          return
        }
        const list = cur[table] as Array<{ id: string }>
        if (payload.eventType === 'DELETE') {
          const old = payload.old as { id?: string; user_id?: string }
          if (old.user_id && old.user_id !== session.user.id) return
          const oldId = old.id
          if (!oldId || hasPendingSyncForRecord(loadQueue(session.user.id), table, oldId)) return
          /* With the default replica identity a delete may contain only the
             primary key. Only remove ids already present in this account. */
          if (list.some((row) => row.id === oldId)) {
            persistSilent({ ...cur, [table]: list.filter((row) => row.id !== oldId) })
          }
        } else {
          const incoming = payload.new as { id: string; user_id?: string }
          if (incoming.user_id !== session.user.id) return
          if (hasPendingSyncForRecord(loadQueue(session.user.id), table, incoming.id)) return
          const row = normalizeSyncRecord(table, incoming)
          const i = list.findIndex((r) => r.id === row.id)
          if (i >= 0 && recordsEqual(list[i], row)) return
          // As after a fetch: a day under another id is the same day, and what still waits here stays on top.
          const heard = { table, type: 'upsert' as const, payload: { ...row } }
          persistSilent({ ...cur, [table]: replayPendingList(table, list, [heard, ...loadQueue(session.user.id)]) })
        }
      })
      .subscribe()
    const persistSilent = (next: AppData): void => {
      mutationRevision.current += 1
      dataRef.current = next
      setData(next)
      scheduleCacheSave(next)
    }
    return () => {
      void sb.removeChannel(channel)
    }
  }, [appAccess, session, scheduleCacheSave, syncMealPlan])

  /* ---------- connectivity ---------- */
  useEffect(() => {
    const on = (): void => {
      setOnline(true)
      importRetryAfter.current.clear()
      if (fetchRetryTimer.current !== null) {
        window.clearTimeout(fetchRetryTimer.current)
        fetchRetryTimer.current = null
      }
      fetchFailureCount.current = 0
      if (scopeRef.current && serverOwnerRef.current !== scopeRef.current) {
        setHydrationRetry((value) => value + 1)
      }
      void flush()
      void syncMealPlan()
      void refreshAppAccess()
      void refreshCoachContext().catch(() => {})
    }
    const off = (): void => setOnline(false)
    window.addEventListener('online', on)
    window.addEventListener('offline', off)
    const vis = (): void => {
      if (document.visibilityState === 'visible') {
        void flush()
        void syncMealPlan()
        void refreshAppAccess()
        void refreshCoachContext().catch(() => {})
      }
    }
    document.addEventListener('visibilitychange', vis)
    return () => {
      window.removeEventListener('online', on)
      window.removeEventListener('offline', off)
      document.removeEventListener('visibilitychange', vis)
    }
  }, [flush, refreshAppAccess, refreshCoachContext, syncMealPlan])

  /* ---------- RPG engine: recompute on load + when history changes ---------- */
  const scoreClock = zonedClock(new Date(), timeZoneFromSettings(data.settings))
  const scoreHour = Number(scoreClock.time.slice(0, 2))
  const scorePolicy = clientPolicyForAccount(appAccess, coachContext)
  const preferCoach = scorePolicy.can_follow_coach_plan
  const includeCustom = scorePolicy.can_create_custom_workouts
  // The day this account's current Avatar rules start. The device keeps it until the server column
  // accepts it; the column keeps the earliest day any client wrote.
  const [adoptedRulesDay, setAdoptedRulesDay] = useState<{ owner: string; day: string } | null>(null)
  const rulesOwner = data.profile?.user_id
  const rulesBaseline = data.profile?.baseline_date
  const serverRulesDay = data.settings?.user_id === rulesOwner ? data.settings?.avatar_rules_from : null
  const rulesFrom = useMemo(() => {
    if (!rulesOwner || !rulesBaseline) return null
    const key = `apex.avatar-rules-from.v1.${rulesOwner}`
    let stored: string | null = null
    try { stored = localStorage.getItem(key) } catch { /* storage unavailable: the server copy still holds it */ }
    const day = earliestRulesDay(adoptedRulesDay?.owner === rulesOwner ? adoptedRulesDay.day : null)
      ?? keptRulesDay([stored, serverRulesDay], rulesBaseline, scoreClock.date)
    try { if (stored !== day) localStorage.setItem(key, day) } catch { /* kept for this session only */ }
    return day
  }, [rulesOwner, rulesBaseline, serverRulesDay, adoptedRulesDay, scoreClock.date])
  const recordedRulesDay = useRef('')
  useEffect(() => {
    const owner = session?.user.id
    if (!supabase || !session || !owner || !rulesFrom || rulesOwner !== owner || serverRulesDay === rulesFrom) return
    const attempt = `${owner}:${rulesFrom}`
    const client = createSessionBoundSupabase(session.access_token)
    if (!client || recordedRulesDay.current === attempt) return
    recordedRulesDay.current = attempt
    // One direct write per launch, never through the queue: a server without the column refuses only this.
    void saveRemoteRulesDay(client, owner, rulesFrom).then((saved) => {
      const day = reconcileRulesDay(rulesFrom, saved)
      if (day !== rulesFrom && scopeRef.current === owner) setAdoptedRulesDay({ owner, day })
    })
  }, [rulesFrom, rulesOwner, serverRulesDay, session])
  const scoringRuns = useMemo(() => scoringRunsForAvatar(rulesOwner, data.imported_activities, runHistory),
    [rulesOwner, data.imported_activities, runHistory])
  const engine = useMemo(
    () => scoringRuns === null ? null : computeEngine({ ...data, profile: weighedProfile(data, scoreClock.date) }, scoreClock.date, {
      localHour: scoreHour, preferCoach, includeCustom, rulesFrom, runs: scoringRuns,
      foodWaterML: scoringFoodWater?.ownerID === data.profile?.user_id ? scoringFoodWater?.byDay : undefined,
    }),
    // Snapshot persistence below must not feed the score calculation back into itself.
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [data.profile, data.workout_sessions, data.workout_logs, data.daily_logs, data.programs, data.program_days, data.exercises, data.health_metrics, data.fitness_evidence, data.imported_activities, data.settings, data.activity_logs, data.hydration_events, data.hydration_preferences, scoringFoodWater, scoringRuns, scoreClock.date, scoreHour, preferCoach, includeCustom, rulesFrom],
  )
  // Keep the last published history visible while a run match is unresolved. Never re-publish it as today's result.
  const snapshots = useMemo(() => engine ? publishableSnapshots(engine) : data.rpg_snapshots.filter(row => row.user_id === rulesOwner),
    [engine, data.rpg_snapshots, rulesOwner])
  const avatarDomainScores = useMemo(() => engine ? observedDomainScores(engine) : {}, [engine])
  const lastAvatarPublication = useRef('')
  useEffect(() => {
    if (!engine) return
    const cur = dataRef.current
    const latest = snapshots.at(-1)
    const previous = cur.rpg_snapshots.at(-1)
    if ((latest == null) !== (previous == null) || latest && previous
      && (cur.rpg_snapshots.length !== snapshots.length || (['date', 'user_id', 'overall', 'health', 'joint',
        'flexibility', 'endurance', 'strength', 'strength_upper', 'strength_lower', 'strength_core'] as const).some(key => previous[key] !== latest[key]))) {
      persist({ ...cur, rpg_snapshots: snapshots })
    }
    const raw = engine.snapshots.at(-1)
    if (!supabase || !session || !raw || raw.user_id !== session.user.id) {
      lastAvatarPublication.current = ''
      return
    }
    const payload = avatarPublicationPayload(raw, latest)
    const signature = JSON.stringify(payload)
    if (lastAvatarPublication.current === signature) return
    enqueue({ table: 'rpg_snapshots', type: 'upsert', payload })
    lastAvatarPublication.current = signature
  }, [snapshots, engine, persist, enqueue, session])

  useEffect(() => {
    const profile = data.profile
    if (!engine || !supabase || !session || !profile || profile.user_id !== session.user.id) return
    const observedOn = zonedClock(new Date(), timeZoneFromSettings(data.settings)).date
    const observation = buildFitnessBrainShadowRuntimeObservation({
      owner_id: profile.user_id,
      observed_on: observedOn,
      platform: 'web',
      profile_kind: resolveProfilePolicy(profile).kind,
      birthdate: profile.birthdate,
      sex: profile.sex,
      legacy_snapshots: snapshots,
      fitness_evidence: data.fitness_evidence,
    })
    const payload = fitnessBrainShadowRPCPayload(observation)
    const signature = `${profile.user_id}:${JSON.stringify(payload)}`
    if (shadowObservationSignatureRef.current === signature) return
    shadowObservationSignatureRef.current = signature
    enqueue({
      table: 'fitness_brain_shadow_observations',
      type: 'rpc',
      rpc_function: 'record_fitness_brain_shadow_observation',
      dedupe_key: fitnessBrainShadowOutboxKey(observation),
      payload,
    })
  }, [data.fitness_evidence, data.profile, data.settings, engine, enqueue, session, snapshots])

  const signIn = useCallback<StoreValue['signIn']>(async (email, password) => {
    const cachedPersona = isPersonaSlug(dataRef.current.profile?.persona) ? dataRef.current.profile.persona : null
    const selectedPersona = getSelectedPersona() ?? cachedPersona ?? 'constantine'
    if (!supabase) {
      scopeRef.current = LOCAL_USER
      const localAccess = localAccountAccess(LOCAL_USER)
      appAccessRef.current = localAccess
      setAppAccess(localAccess)
      const { buildSeedData } = await import('../data/seed')
      const seeded = buildSeedData(LOCAL_USER, selectedPersona)
      const current = dataRef.current.profile ? normalizeAppData(dataRef.current) : seeded
      /* Local/demo mode is still a durable account. Repair definitions around
         its existing history instead of reseeding the whole cache on login. */
      persist(normalizeAppData(repairSeedDefinitions(current, seeded).data))
      setSelectedPersona(selectedPersona)
      return { error: null, persona: selectedPersona }
    }
    const { data: authData, error } = await supabase.auth.signInWithPassword({ email, password })
    if (error) return { error: error.message, persona: null }

    const accountPersona = personaFromUserMetadata(authData.user?.user_metadata)
    setSelectedPersona(accountPersona)
    return { error: null, persona: accountPersona, neutral: !isPersonaSlug(authData.user?.user_metadata?.persona) }
  }, [persist])

  const signOut = useCallback(async () => {
    let remoteSignOut: Promise<unknown> | undefined
    try {
      if (supabase) remoteSignOut = supabase.auth.signOut({ scope: 'local' })
    } finally {
      /* Start revocation, but clear the local account before waiting on the
         network. An offline request must never hold the person inside a locked
         account or leave its private stores visible. */
      adoptSession(null)
    }
    try {
      await remoteSignOut
    } catch {
      // Local sign-out is already complete; remote revocation can retry later.
    }
  }, [adoptSession])

  // Without a server there is nobody to ask.
  const mealPlan = useMemo(() => ({ ...storedPlan({ ...planRecord, isKnown: planRecord.isKnown || isLocalMode }), isHeard: isPlanHeard }), [planRecord, isPlanHeard])
  const syncStatus: SyncStatus = isLocalMode ? 'local'
    : queueLen > 0 || mealPlan.waiting && mealPlan.allowed || !online ? 'queued' : 'synced'

  const value = useMemo<StoreValue>(() => ({
    data,
    coachContext,
    appAccess,
    ready,
    accountLoaded,
    dailyLogsReady,
    authed: isLocalMode || !!session,
    accountCreatedAt: session && session.user.id === data.profile?.user_id ? session.user.created_at : undefined,
    syncStatus,
    snapshots,
    avatarDomainScores,
    setScoringFoodWater,
    setScoringRuns,
    avatarRunsPending: engine === null,
    avatarHydrationDays: engine?.hydrationDays ?? {},
    synergies: engine?.synergies ?? [],
    signIn,
    signOut,
    upsert,
    currentImportData: owner => owner && owner === scopeRef.current && dataRef.current.profile?.user_id === owner
      ? dataRef.current : null,
    bulkUpsert,
    remove,
    setProfile,
    saveAvatarStartingPoints,
    setSettings,
    setHydrationPreferences,
    recordFitnessEvidence,
    mealPlan,
    changeMealPlan,
    endMealPlan,
    refresh: fetchAll,
    refreshAppAccess,
    refreshCoachContext,
    commitOwnerBoundMutation,
    toast,
    toasts,
  }), [
    bulkUpsert,
    coachContext,
    commitOwnerBoundMutation,
    appAccess,
    data,
    engine,
    avatarDomainScores,
    ready,
    accountLoaded,
    dailyLogsReady,
    remove,
    recordFitnessEvidence,
    mealPlan,
    changeMealPlan,
    endMealPlan,
    fetchAll,
    refreshAppAccess,
    refreshCoachContext,
    session,
    setProfile,
    saveAvatarStartingPoints,
    setSettings,
    setHydrationPreferences,
    signIn,
    signOut,
    snapshots,
    syncStatus,
    toast,
    toasts,
    upsert,
  ])
  return <Ctx.Provider value={value}>{children}</Ctx.Provider>
}

export function useStore(): StoreValue {
  const v = useContext(Ctx)
  if (!v) throw new Error('useStore outside provider')
  return v
}
