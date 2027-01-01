/* localStorage persistence: full data cache + pending op queue for offline writes. */
import { NO_PLAN, type PlanRecord } from './cookbook/planStore.ts'
import type { AppData } from './types.ts'
import { EMPTY_DATA } from './types.ts'

const LEGACY_CACHE_KEY = 'apex.cache.v1'
const LEGACY_QUEUE_KEY = 'apex.queue.v1'
const CACHE_KEY = 'apex.cache.v2'
const QUEUE_KEY = 'apex.queue.v2'
const MEAL_PLAN_KEY = 'apex.meal-plan.v1'
const ATOMIC_MUTATION_KEY = 'apex.atomic-mutation.v1'

/* localStorage can be unavailable even while the page is usable (private
   browsing, a full quota, or an embedded browser policy). Keep the latest
   queue in memory in that case so the current session can still flush it
   instead of throwing from an interaction and silently abandoning the
   server write. A reload may still require storage to be available. */
const volatileQueues = new Map<string, SyncOp[]>()
const volatilePlans = new Map<string, PlanRecord>()

function scopedKey(base: string, scope: string): string {
  return `${base}.${scope}`
}

export interface LocalPersistenceStorage {
  getItem(key: string): string | null
  setItem(key: string, value: string): void
  removeItem(key: string): void
}

interface InterruptedAtomicMutation {
  version: 1
  scope: string
  previousCache: string | null
  previousQueue: string | null
}

function restoreRawValue(storage: LocalPersistenceStorage, key: string, value: string | null): void {
  if (value === null) storage.removeItem(key)
  else storage.setItem(key, value)
}

/**
 * A transaction journal represents an operation that never reached its commit
 * point. Restore both old keys before either cache or queue is observed.
 */
function recoverInterruptedAtomicMutation(
  scope: string,
  storage: LocalPersistenceStorage = localStorage,
): InterruptedAtomicMutation | null {
  const journalKey = scopedKey(ATOMIC_MUTATION_KEY, scope)
  let raw: string | null
  try {
    raw = storage.getItem(journalKey)
  } catch {
    return null
  }
  if (!raw) return null
  let interrupted: InterruptedAtomicMutation | null = null
  try {
    const journal = JSON.parse(raw) as Partial<InterruptedAtomicMutation>
    if (
      journal.version !== 1
      || journal.scope !== scope
      || (journal.previousCache !== null && typeof journal.previousCache !== 'string')
      || (journal.previousQueue !== null && typeof journal.previousQueue !== 'string')
    ) {
      storage.removeItem(journalKey)
      return null
    }
    interrupted = journal as InterruptedAtomicMutation
    restoreRawValue(storage, scopedKey(CACHE_KEY, scope), journal.previousCache ?? null)
    restoreRawValue(storage, scopedKey(QUEUE_KEY, scope), journal.previousQueue ?? null)
    storage.removeItem(journalKey)
    return null
  } catch {
    /* Keep the journal so the next read can finish the rollback. */
    return interrupted
  }
}

export interface SyncOp {
  id: string
  table: string
  type: 'upsert' | 'delete' | 'rpc'
  rpc_function?: string
  /* single row, or a batch of rows for bulk imports */
  payload: Record<string, unknown> | Array<Record<string, unknown>>
  ts: number
  sync_group?: string
  dedupe_key?: string
  /* settings: the add-on keys this save changed; absent on a whole-row write */
  addon_keys?: string[]
  /* rows all devices share: the columns this save changed; absent on a whole-row write */
  columns?: string[]
  /* the same add-ons with the changed entry of a list, and the time of the save both lists belong to */
  addon_entries?: string[]
  listed_at?: number
}

export function loadCache(scope = 'local'): AppData | null {
  const interrupted = recoverInterruptedAtomicMutation(scope)
  try {
    const raw = interrupted ? interrupted.previousCache : (
      localStorage.getItem(scopedKey(CACHE_KEY, scope)) ??
      (scope === 'local' ? localStorage.getItem(LEGACY_CACHE_KEY) : null))
    if (!raw) return null
    return { ...EMPTY_DATA, ...(JSON.parse(raw) as Partial<AppData>) }
  } catch {
    return null
  }
}

export function saveCache(data: AppData, scope = 'local'): boolean {
  if (recoverInterruptedAtomicMutation(scope)) return false
  try {
    localStorage.setItem(scopedKey(CACHE_KEY, scope), JSON.stringify(data))
    return true
  } catch {
    /* Let the caller with user-visible success semantics report the failure. */
    return false
  }
}

// Build 464 used the same full-day template for automatic estimates and water taps.
// Zero in this legacy shape is ambiguous. Preserve server water unless the intent is clear.
function migrateLegacyDay(op: SyncOp): SyncOp {
  const row = op?.payload
  if (op?.table !== 'daily_logs' || op.type !== 'upsert' || !row || Array.isArray(row)
    || Object.keys(row).length !== 12 || !row.id || !row.user_id || !row.date
    || typeof row.estimated_tdee !== 'number' || typeof row.computed_pal !== 'number'
    || typeof row.activity_mode !== 'string' || typeof row.water_l !== 'number' || row.water_l < 0 || row.weight_kg !== null
    || row.kcal !== null || row.protein_g !== null || row.fat_g !== null || row.carbs_g !== null) return op
  const { id, user_id, date, estimated_tdee, computed_pal, activity_mode } = row
  return { ...op, payload: { id, user_id, date, estimated_tdee, computed_pal, activity_mode,
    ...(row.water_l > 0 ? { water_l: row.water_l } : {}) } }
}

export function loadQueue(scope = 'local'): SyncOp[] {
  const interrupted = recoverInterruptedAtomicMutation(scope)
  const volatile = volatileQueues.get(scope)
  if (volatile) return [...volatile]
  try {
    const raw = interrupted ? interrupted.previousQueue : (
      localStorage.getItem(scopedKey(QUEUE_KEY, scope)) ??
      (scope === 'local' ? localStorage.getItem(LEGACY_QUEUE_KEY) : null))
    return (JSON.parse(raw ?? '[]') as SyncOp[]).map(migrateLegacyDay)
  } catch {
    return []
  }
}

export function saveQueue(queue: SyncOp[], scope = 'local'): boolean {
  if (recoverInterruptedAtomicMutation(scope)) {
    volatileQueues.set(scope, [...queue])
    return false
  }
  const saved = storeOverCache(scopedKey(QUEUE_KEY, scope), JSON.stringify(queue), scope)
  if (saved) volatileQueues.delete(scope)
  else volatileQueues.set(scope, [...queue])
  return saved
}

/** The meal plan with what the server does not have yet. It is not part of the cache, which can be fetched again. */
export function loadPlanRecord(scope = 'local'): PlanRecord {
  const volatile = volatilePlans.get(scope)
  if (volatile) return volatile
  try {
    return { ...NO_PLAN, ...JSON.parse(localStorage.getItem(scopedKey(MEAL_PLAN_KEY, scope)) ?? '{}') as Partial<PlanRecord> }
  } catch {
    return NO_PLAN
  }
}

export function savePlanRecord(record: PlanRecord, scope = 'local'): boolean {
  const serialized = JSON.stringify(record)
  const saved = storeOverCache(scopedKey(MEAL_PLAN_KEY, scope), serialized, scope)
  if (saved) volatilePlans.delete(scope)
  else volatilePlans.set(scope, JSON.parse(serialized) as PlanRecord)
  return saved
}

/** Tells when another tab of this browser wrote the plan. */
export function watchPlanRecord(scope: () => string, wrote: () => void): () => void {
  const hear = ({ key }: StorageEvent) => { if (key === scopedKey(MEAL_PLAN_KEY, scope())) wrote() }
  window.addEventListener('storage', hear)
  return () => window.removeEventListener('storage', hear)
}

function storeOverCache(key: string, serialized: string, scope: string): boolean {
  try {
    localStorage.setItem(key, serialized)
    return true
  } catch {
    /* This is the only copy that can reconstruct an offline edit after
       reload. If the full cache consumed the localStorage quota, sacrifice
       that reproducible cache and retry the much smaller write-intent. */
    try {
      localStorage.removeItem(scopedKey(CACHE_KEY, scope))
      localStorage.setItem(key, serialized)
      return true
    } catch {
      return false
    }
  }
}

/**
 * Commit the complete owner cache and ordered outbox as one crash-consistent
 * unit. The journal contains the previous pair: until it is removed, startup
 * rolls both keys back. Publication therefore happens only after the commit
 * point, and a failed cache or queue write cannot leave half a mutation.
 */
export function saveCacheAndQueueAtomically(
  data: AppData,
  queue: SyncOp[],
  scope = 'local',
  storage: LocalPersistenceStorage = localStorage,
): boolean {
  if (recoverInterruptedAtomicMutation(scope, storage)) return false
  const cacheKey = scopedKey(CACHE_KEY, scope)
  const queueKey = scopedKey(QUEUE_KEY, scope)
  const journalKey = scopedKey(ATOMIC_MUTATION_KEY, scope)
  const previousVolatileQueue = volatileQueues.get(scope)
  let journalWritten = false
  try {
    const journal: InterruptedAtomicMutation = {
      version: 1,
      scope,
      previousCache: storage.getItem(cacheKey),
      previousQueue: storage.getItem(queueKey),
    }
    const serializedCache = JSON.stringify(data)
    const serializedQueue = JSON.stringify(queue)
    storage.setItem(journalKey, JSON.stringify(journal))
    journalWritten = true
    storage.setItem(queueKey, serializedQueue)
    storage.setItem(cacheKey, serializedCache)
    storage.removeItem(journalKey)
    volatileQueues.delete(scope)
    return true
  } catch {
    if (journalWritten) recoverInterruptedAtomicMutation(scope, storage)
    if (previousVolatileQueue) volatileQueues.set(scope, [...previousVolatileQueue])
    else volatileQueues.delete(scope)
    return false
  }
}

export function clearAllLocal(scope = 'local'): void {
  recoverInterruptedAtomicMutation(scope)
  volatileQueues.delete(scope)
  volatilePlans.delete(scope)
  try {
    localStorage.removeItem(scopedKey(CACHE_KEY, scope))
    localStorage.removeItem(scopedKey(QUEUE_KEY, scope))
    localStorage.removeItem(scopedKey(MEAL_PLAN_KEY, scope))
    localStorage.removeItem(scopedKey(ATOMIC_MUTATION_KEY, scope))
    if (scope === 'local') {
      localStorage.removeItem(LEGACY_CACHE_KEY)
      localStorage.removeItem(LEGACY_QUEUE_KEY)
    }
  } catch {
    /* The volatile account scope was still cleared above. */
  }
}
