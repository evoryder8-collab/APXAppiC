import type { SupabaseClient } from '@supabase/supabase-js'
import type { DailyLog } from './types.ts'
import { sameJSON } from './cookbook/mergePlan.ts'
import { EATING_TIMES, joinEatingTimes } from './eatingTime.ts'
import { dailyLogId, importedActivityId } from './ids.ts'
import { SEPARATED_WATCH_RECORDINGS } from './wearableWorkoutLinking.ts'

const UPSERT_CONFLICT_TARGETS: Readonly<Record<string, string>> = {
  /* One row per day, and the server creates it under its own id when a meal
     is logged; the iPhone app writes with the same key. */
  daily_logs: 'user_id,date',
  hydration_events: 'user_id,client_idempotency_key',
  hydration_preferences: 'user_id',
  rpg_snapshots: 'user_id,date',
  supplement_logs: 'user_id,date,supplement_id',
}

const DAILY_LOG_INTEGER_FIELDS = [
  'kcal',
  'protein_g',
  'fat_g',
  'carbs_g',
  'estimated_tdee',
  'manual_kcal',
  'manual_protein_g',
  'manual_fat_g',
  'manual_carbs_g',
] as const

export interface PendingSyncOperation {
  table: string
  type: 'upsert' | 'delete' | 'rpc'
  rpc_function?: string
  payload: Record<string, unknown> | Array<Record<string, unknown>>
  /** Local-only transaction identity. It is never sent as a database field. */
  sync_group?: string
  /** Local-only last-write-wins identity for idempotent observational RPCs. */
  dedupe_key?: string
  /** Local-only: the settings add-on keys this website changed. The rest are read from the server just before the
      write, so a tab opened earlier cannot write old add-ons back over keys the iPhone saved since. Absent: whole row. */
  addon_keys?: string[]
  /** Local-only: the columns this website changed in a row all devices of a person share (`RowChanges` on the iPhone).
      Only they are sent, so a copy from before the iPhone's change never undoes it. Absent: whole row. */
  columns?: string[]
  /** Local-only: the same add-ons with the changed entry of a list: `recovery_history/2027-01-01`. */
  addon_entries?: string[]
  /** Local-only: the time of the save these lists belong to. */
  listed_at?: number
}

/** A value and where it comes from say something only together, and the server refuses a body fat without its source. */
const SAVED_TOGETHER = [['custom_bmr', 'custom_bmr_source'], ['body_fat_pct', 'body_fat_source', 'body_fat_measured_at'],
  ['target_ml', 'target_mode']]

/** Add-ons that hold an entry per day, meal or list, and how deep the entries lie. Two devices can each change one of
    their own, so a change names the entry: `recovery_history/2027-01-01`. (`RowChanges.entryDepth` on the iPhone.) */
const ENTRY_DEPTH: Readonly<Record<string, number>> = {
  watch_activity_history: 1, recovery_history: 1, joint_checkins: 1, meal_rhythm_history: 1,
  meal_protocol_overrides: 1, meal_preset_subtitles: 1, meal_blocks: 2,
}

/** The entries of a value by name: an object's members, or a list's rows by their day or id. Null: it is one thing. */
function entriesOf(value: unknown): Map<string, unknown> | null {
  if (value === undefined) return new Map()
  if (isObject(value)) return new Map(Object.entries(value))
  if (!Array.isArray(value)) return null
  const rows = new Map(value.map((row) => [String(row?.date ?? row?.id ?? ''), row]))
  return rows.size === value.length && !rows.has('') ? rows : null
}

function changedEntries(before: unknown, after: unknown, depth: number): string[] {
  if (sameJSON(before, after)) return []
  const old = entriesOf(before), now = entriesOf(after)
  if (depth === 0 || after === undefined || !old || !now) return ['']
  return [...new Set([...old.keys(), ...now.keys()])].flatMap((name) =>
    changedEntries(old.get(name), now.get(name), depth - 1).map((rest) => rest ? `${name}/${rest}` : name))
}

/** The stored value with one changed entry of the local one laid over it. Where nothing is stored the local one goes whole. */
function layEntry(stored: unknown, local: unknown, name: string, depth: number): unknown {
  const entries = entriesOf(stored), mine = entriesOf(local)
  if (!name || stored === undefined || !entries || !mine) return local
  const end = depth > 1 ? name.indexOf('/') : -1
  const [entry, rest] = end < 0 ? [name, ''] : [name.slice(0, end), name.slice(end + 1)]
  if (mine.has(entry)) entries.set(entry, layEntry(entries.get(entry), mine.get(entry), rest, depth - 1))
  else entries.delete(entry)
  if (!Array.isArray(local)) return Object.fromEntries(entries)
  const rows = [...entries.values()] as Array<{ date?: string }>
  return rows.every((row) => row.date) ? rows.sort((a, b) => a.date!.localeCompare(b.date!)) : rows
}

/** The keys whose value differs between two copies, a removed key included, and of a list the entries. */
export function settingsAddonChanges(before: object, after: object): string[] {
  const [old, now] = [before, after] as Record<string, unknown>[]
  const changed = [...new Set([...Object.keys(old), ...Object.keys(now)])].flatMap((key) =>
    changedEntries(old[key], now[key], ENTRY_DEPTH[key] ?? 0).map((entry) => entry ? `${key}/${entry}` : key))
  const partners = SAVED_TOGETHER.filter((group) => group.some((key) => changed.includes(key))).flat()
  return [...new Set([...changed, ...partners.filter((key) => key in old || key in now)])]
}

/** What a save changed in a row all devices share: its columns, and of the settings the add-ons. */
export function rowChanges(before: object | null, after: object) {
  const addons = (row: object | null) => (row as { addons?: object } | null)?.addons ?? {}
  const entries = settingsAddonChanges(addons(before), addons(after))
  return {
    columns: settingsAddonChanges(before ?? {}, after).filter((column) => column !== 'addons'),
    addon_keys: addonKeys(entries),
    addon_entries: entries,
  }
}

const addonKeys = (entries: string[]) => [...new Set(entries.map((entry) => entry.split('/')[0]))]

/** What a waiting save changed. A tab still open on build 485 shares the queue and knows only the add-on keys. Once it
    joined a save of its own into this one, the time differs and the newer lists no longer name everything. */
function changesOf({ columns, addon_keys, addon_entries, listed_at, ...operation }: PendingSyncOperation & { ts?: number }) {
  return listed_at === operation.ts ? { columns, addons: addon_entries ?? addon_keys } : { columns: undefined, addons: addon_keys }
}

const isObject = (value: unknown): value is Record<string, unknown> =>
  value != null && typeof value === 'object' && !Array.isArray(value)

/** Each recording kept apart from the workouts either copy names. No client ever takes a separation back, so a tab
    that missed one saved elsewhere only adds its own. */
function unionSeparations(server: unknown, local: unknown): unknown {
  if (!isObject(server) || !isObject(local)) return local
  const merged = { ...server }
  for (const [recording, sessions] of Object.entries(local)) {
    const kept = merged[recording]
    merged[recording] = Array.isArray(kept) && Array.isArray(sessions) ? [...new Set([...kept, ...sessions])].sort() : sessions
  }
  return merged
}

/** The server's add-ons with this website's changes laid over them: a changed key or entry takes the website's value, or
    is removed when the website removed it; everything else keeps the server's value. The separated Watch recordings
    are merged per recording, and the typed meal starts per meal. */
export function mergeSettingsAddons(
  server: Record<string, unknown>,
  local: Record<string, unknown>,
  changed: readonly string[],
): Record<string, unknown> {
  const merged = { ...server }
  for (const name of changed) {
    const [key, ...entry] = name.split('/')
    if (entry.length) merged[key] = layEntry(merged[key], local[key], entry.join('/'), ENTRY_DEPTH[key] ?? 0)
    else if (!Object.prototype.hasOwnProperty.call(local, key)) delete merged[key]
    else merged[key] = key === SEPARATED_WATCH_RECORDINGS ? unionSeparations(server[key], local[key])
      : key === EATING_TIMES ? joinEatingTimes(server[key], local[key]) : local[key]
  }
  return merged
}

export interface DurableSyncOperation extends PendingSyncOperation {
  id: string
  ts: number
}

function databaseInteger(value: unknown): unknown {
  if (value == null) return value
  const numeric = typeof value === 'number'
    ? value
    : typeof value === 'string' && value.trim() !== ''
      ? Number(value)
      : Number.NaN
  return Number.isFinite(numeric) ? Math.round(numeric) : value
}

/** Only the three estimates belong to an activity update, even on a cold start. */
export function dailyActivityUpdate(
  owner: string, date: string, existing: DailyLog | undefined,
  { estimated_tdee, computed_pal, activity_mode }: Pick<DailyLog, 'estimated_tdee' | 'computed_pal' | 'activity_mode'>,
) {
  const id = existing?.user_id === owner && existing.date === date ? existing.id : dailyLogId(date, owner)
  return { id, user_id: owner, date, estimated_tdee, computed_pal, activity_mode }
}

/**
 * Meal snapshots retain decimal macro precision, while daily_logs is the
 * compact integer summary consumed by reports and Avatar. Keep that database
 * contract at the shared write boundary so online writes and offline replay
 * cannot send values such as 195.6 to an integer column.
 */
export function normalizeDailyLogIntegers<T extends object>(row: T): T {
  const next = { ...row } as Record<string, unknown>
  for (const field of DAILY_LOG_INTEGER_FIELDS) {
    if (field in next) next[field] = databaseInteger(next[field])
  }
  return next as T
}

export function normalizeSyncRecord<T extends object>(table: string, row: T): T {
  if (table === 'daily_logs') return normalizeDailyLogIntegers(row)
  if (table === 'imported_activities') {
    const next = { ...row } as Record<string, unknown>
    const id = typeof next.id === 'string' ? next.id : ''
    const userId = typeof next.user_id === 'string' ? next.user_id : ''
    const date = typeof next.date === 'string' ? next.date : ''
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(id)
      && userId && date) {
      const activity = typeof next.activity === 'string' ? next.activity : 'unknown'
      const source = typeof next.source === 'string' ? next.source : 'unknown'
      next.id = importedActivityId(date, userId, `${source}:${activity}:${id}`)
    }
    return next as T
  }
  if (table === 'profile') {
    /* Resting-energy evidence is persisted in settings.addons, an existing
       JSONB field. Keep both derived runtime properties off profile writes so
       this remains compatible with databases without profile columns. */
    const {
      custom_bmr: _customBmr,
      custom_bmr_source: _customBmrSource,
      ...databaseRow
    } = row as Record<string, unknown>
    return databaseRow as T
  }
  return row
}

export function normalizeSyncPayload(
  table: string,
  payload: Record<string, unknown> | Array<Record<string, unknown>>,
): Record<string, unknown> | Array<Record<string, unknown>> {
  return Array.isArray(payload)
    ? payload.map((row) => normalizeSyncRecord(table, row))
    : normalizeSyncRecord(table, payload)
}

// The only batched daily writer is Apple Health. Recheck persisted values at send
// time, including on offline replay, and guard updates against a concurrent edit.
export function healthDayPatch(existing: Record<string, unknown>, incoming: Record<string, unknown>) {
  const patch: Record<string, number> = {}
  if (typeof incoming.water_l === 'number' && incoming.water_l > Number(existing.water_l ?? 0)) {
    patch.water_l = incoming.water_l
  }
  if (existing.kcal == null && typeof incoming.kcal === 'number' && incoming.kcal > 0) {
    for (const key of ['kcal', 'protein_g', 'fat_g', 'carbs_g']) {
      if (existing[key] == null && typeof incoming[key] === 'number') patch[key] = incoming[key]
    }
  }
  return patch
}

// An edit that overtakes a parked import must stay newer on reconnect or reload.
// Retire only the fields it replaces, keeping food and unrelated dates retryable.
export function remainingHealthDays(days: Record<string, unknown>[], later: readonly PendingSyncOperation[]) {
  const edits = later.filter(op => op.table === 'daily_logs' && op.type !== 'rpc')
  if (!edits.length) return days
  const remaining = days.flatMap(day => {
    let kept = day
    for (const op of edits) {
      for (const row of operationRows(op)) {
        if (row.user_id != null && row.user_id !== day.user_id) continue
        const sameID = typeof row.id === 'string' && row.id === day.id
        const sameDate = typeof row.date === 'string' && row.date === day.date
        if (!sameID && !sameDate) continue
        if (op.type === 'delete') return []
        const fields = Array.isArray(op.payload) ? healthDayPatch({}, row) : row
        for (const key of Object.keys(healthDayPatch({}, kept))) {
          if (!(key in fields)) continue
          if (kept === day) kept = { ...day }
          delete kept[key]
        }
      }
    }
    return kept === day || Object.keys(healthDayPatch({}, kept)).length ? [kept] : []
  })
  return remaining.length === days.length && remaining.every((day, i) => day === days[i]) ? days : remaining
}

export async function syncHealthDays(
  client: SupabaseClient, owner: string, incoming: Record<string, unknown>[], stillActive = () => true,
) {
  if (incoming.some(day => day.user_id !== owner || typeof day.date !== 'string')) {
    return { error: { message: 'Invalid account or date in the queued Health import' } }
  }
  const dates = incoming.map(day => String(day.date))
  const { data, error } = await client.from('daily_logs').select('date,water_l,kcal,protein_g,fat_g,carbs_g')
    .eq('user_id', owner).in('date', dates)
  if (error) return { error }
  const stored = new Map((data ?? []).map(day => [day.date, day]))
  const inserts: Record<string, unknown>[] = []
  const updates = new Map<string, { patch: Record<string, number>; dates: string[] }>()
  function group(patch: Record<string, number>, date: string) {
    const key = JSON.stringify(patch)
    const existing = updates.get(key)
    if (existing) existing.dates.push(date)
    else updates.set(key, { patch, dates: [date] })
  }
  for (const row of incoming) {
    const date = String(row.date)
    const current = stored.get(date)
    const { water_l, ...food } = healthDayPatch(current ?? {}, row)
    if (!current) {
      if (water_l != null || food.kcal != null) {
        inserts.push({ id: row.id, user_id: owner, date, ...food, water_l: water_l ?? 0 })
      }
      continue
    }
    if (water_l != null) group({ water_l }, date)
    if (food.kcal != null) group(food, date)
  }
  // Identical patches share a date filter. Limit concurrency even when every day differs.
  const batches = [...updates.values()]
  for (let i = 0; i < batches.length; i += 4) {
    if (!stillActive()) return { error: { message: 'Health import paused' } }
    const results = await Promise.all(batches.slice(i, i + 4).map(({ patch, dates }) => {
      let query = client.from('daily_logs').update(patch).eq('user_id', owner).in('date', dates)
      if (patch.water_l != null) return query.lt('water_l', patch.water_l)
      for (const key of Object.keys(patch)) query = query.is(key, null)
      return query
    }))
    const failure = results.find(result => result.error)
    if (failure) return failure
  }
  if (!inserts.length) return { error: null }
  if (!stillActive()) return { error: { message: 'Health import paused' } }
  // If another device inserts first, keep the batch queued for a fresh comparison.
  return client.from('daily_logs').insert(inserts)
}

export function upsertConflictTarget(table: string): string | undefined {
  return UPSERT_CONFLICT_TARGETS[table]
}

/** What a save writes into the row the server holds: its changed columns, and the add-ons with only its changed keys
    laid over the stored ones. Without a list everything counts as changed. */
function changedValues(operation: PendingSyncOperation, stored: object | null): Record<string, unknown> {
  const { addons, ...row } = (operationRows(operation).at(-1) ?? {}) as Record<string, unknown>
  const { columns, addons: changed } = changesOf(operation)
  const values = columns ? Object.fromEntries(Object.entries(row).filter(([column]) => columns.includes(column))) : row
  if (addons === undefined || changed?.length === 0) return values
  const held = stored && ((stored as { addons?: unknown }).addons ?? {}) as Record<string, unknown>
  return { ...values, addons: changed && held
    ? mergeSettingsAddons(held, addons as Record<string, unknown>, changed) : addons }
}

/** Sends a save of a row all devices of a person share.
    shortcut: the add-ons are read and written in two requests, so two devices that change different add-ons within the
    same moment can still lose one; a server function that lays the keys over the row is the next step. */
export async function saveChangedColumns(client: SupabaseClient, owner: string, operation: PendingSyncOperation) {
  const stored = changesOf(operation).addons?.length
    ? await client.from('settings').select('addons').eq('user_id', owner).maybeSingle() : null
  if (stored?.error) return { error: stored.error }
  const values = changedValues(operation, stored?.data ?? null)
  if (Object.keys(values).length === 0) return { error: null }
  const saved = await client.from(operation.table).update(values).eq('user_id', owner).select('user_id')
  if (saved.error || saved.data.length > 0) return { error: saved.error }
  // The account has no such row yet.
  return client.from(operation.table).upsert(operation.payload, { onConflict: upsertConflictTarget(operation.table) })
}

/** Supabase rejects a batch that contains a duplicate conflict key. Retain
 * the final local intent for each key before optimistic and network writes. */
export function dedupeUpsertRows<T extends Record<string, unknown>>(table: string, rows: readonly T[]): T[] {
  const conflictFields = upsertConflictTarget(table)?.split(',').map((field) => field.trim()) ?? []
  const seen = new Set<string>()
  const result: T[] = []
  for (let index = rows.length - 1; index >= 0; index -= 1) {
    const row = rows[index]
    const hasConflictKey = conflictFields.length > 0
      && conflictFields.every((field) => row[field] !== null && row[field] !== undefined)
    const key = hasConflictKey
      ? `conflict:${conflictFields.map((field) => String(row[field])).join('|')}`
      : typeof row.id === 'string' ? `id:${row.id}` : `index:${index}`
    if (seen.has(key)) continue
    seen.add(key)
    result.push(row)
  }
  return result.reverse()
}

/** A batch that names one row twice is refused whole by Postgres on every
 * attempt. No current writer produces one, so it is a stale batch from an
 * older build; sending a de-duplicated copy would put its old rows over
 * the present ones. */
export function isUnsendableUpsertBatch(operation: PendingSyncOperation): boolean {
  return operation.type === 'upsert'
    && Array.isArray(operation.payload)
    && dedupeUpsertRows(operation.table, operation.payload).length < operation.payload.length
}

function operationRows(operation: PendingSyncOperation): Record<string, unknown>[] {
  return Array.isArray(operation.payload) ? operation.payload : [operation.payload]
}

function singleRowKey(operation: PendingSyncOperation): string | null {
  if (Array.isArray(operation.payload)) return null
  const row = operation.payload
  if (typeof row.id === 'string') return `${operation.table}:id:${row.id}`
  if (typeof row.user_id === 'string') return `${operation.table}:user:${row.user_id}`
  return null
}

/**
 * Adds a durable write without ever mutating the operation currently being
 * sent to Supabase. Updating an in-flight operation in place and then deleting
 * its id after the older request succeeds loses the newer edit. Only the most
 * recent, not-in-flight upsert for the same row is safe to coalesce only when
 * it is the queue tail. Writes to other tables between two versions are an
 * ordering barrier (for example pending settings, generated rows, then the
 * final settings marker) and must remain between them during offline replay.
 */
export function enqueuePendingSyncOperation(
  queue: readonly DurableSyncOperation[],
  operation: PendingSyncOperation,
  options: { id: string; ts: number; inFlightId?: string | null },
): DurableSyncOperation[] {
  const next = [...queue]
  if (operation.dedupe_key) {
    const retained = next.filter((candidate) =>
      candidate.dedupe_key !== operation.dedupe_key || candidate.id === options.inFlightId)
    retained.push({ ...operation, id: options.id, ts: options.ts })
    return retained
  }
  const key = operation.type === 'upsert' ? singleRowKey(operation) : null
  if (key) {
    let latestMatchingIndex = -1
    for (let index = next.length - 1; index >= 0; index -= 1) {
      if (singleRowKey(next[index]) === key) {
        latestMatchingIndex = index
        break
      }
    }
    const latest = latestMatchingIndex >= 0 ? next[latestMatchingIndex] : null
    if (
      latestMatchingIndex === next.length - 1 &&
      latest?.type === 'upsert' &&
      latest.id !== options.inFlightId &&
      !latest.sync_group &&
      !operation.sync_group
    ) {
      // What either save changed stays changed; a whole-row save keeps the coalesced save whole.
      const join = (one?: string[], other?: string[]) => one && other ? [...new Set([...one, ...other])] : undefined
      const earlier = changesOf(latest), later = changesOf(operation)
      const columns = join(earlier.columns, later.columns)
      const entries = join(earlier.addons, later.addons)
      const { addon_keys: _keys, addon_entries: _entries, columns: _columns, listed_at: _listed, ...joined } = { ...latest, ...operation }
      next[latestMatchingIndex] = {
        ...joined,
        // Another tab may have made the earlier save, which this copy of the row does not hold.
        payload: later.columns ? { ...latest.payload, ...changedValues(operation, latest.payload) }
          : operation.table === 'daily_logs' ? { ...latest.payload, ...operation.payload }
          : operation.payload,
        sync_group: operation.sync_group,
        ...(entries && { addon_keys: addonKeys(entries), addon_entries: entries }),
        ...(columns && { columns }),
        ...((columns || entries) && { listed_at: options.ts }),
        ts: options.ts,
      }
      return next
    }
  }
  next.push({ ...operation, id: options.id, ts: options.ts, ...(operation.columns && { listed_at: options.ts }) })
  return next
}

/** The queue after a save went out. One that another tab joined a change into meanwhile has a later time and stays. */
export function queueAfterSending<T extends { id: string; ts: number }>(queue: readonly T[], sent: T): T[] {
  return queue.filter((waiting) => waiting.id !== sent.id || waiting.ts !== sent.ts)
}

/** Preserve queue order while joining snapshots taken on either side of an
 * async server read. This closes the acknowledgement race where a write was
 * pending when SELECT began but had left the queue before SELECT returned. */
export function mergePendingSyncOperations<T extends { id: string }>(
  ...groups: readonly (readonly T[])[]
): T[] {
  const merged = new Map<string, T>()
  for (const group of groups) for (const operation of group) merged.set(operation.id, operation)
  return [...merged.values()]
}

export function syncOperationKeys(operation: PendingSyncOperation): string[] {
  const keys = operationRows(operation).flatMap((row) => {
    const out: string[] = []
    if (typeof row.id === 'string') out.push(`${operation.table}:id:${row.id}`)
    if (operation.table === 'daily_logs' && typeof row.date === 'string') out.push(`daily_logs:date:${row.date}`)
    if (out.length === 0 && typeof row.user_id === 'string') out.push(`${operation.table}:user:${row.user_id}`)
    return out
  })
  return keys.length > 0 ? [...new Set(keys)] : [`${operation.table}:*`]
}

export function syncBackoffDelayMs(attempt: number): number {
  return attempt <= 1 ? 5_000 : attempt === 2 ? 15_000 : 30_000
}

export function isSchemaCacheError(error: { code?: string; message?: string }): boolean {
  return (
    error.code === 'PGRST205' ||
    (error.message ?? '').includes('schema cache') ||
    (error.message ?? '').includes('Could not find the table')
  )
}

export function isRetryableSyncError(
  error: { code?: string; status?: number; message?: string } | null | undefined,
): boolean {
  return !error || isSchemaCacheError(error) || !/^(22|23|42)/.test(error.code ?? '')
}

/** A failed batch is an ordered transaction boundary. Later deletes from the
 * same table must wait, even when their ids were not present in the batch. */
export function syncFailureBlockKeys(operation: PendingSyncOperation): string[] {
  return Array.isArray(operation.payload) ? [`${operation.table}:*`] : syncOperationKeys(operation)
}

/** A grouped plan install is committed by a settings marker. If any earlier
 * grouped write fails, ordinary optimistic settings writes must not leak that
 * marker past the transaction boundary. Keep the barrier account-scoped when
 * the failed rows identify their owner; fall back to the current scope. */
export function syncGroupFailureBlockKeys(operation: PendingSyncOperation): string[] {
  if (!operation.sync_group) return []
  const userIDs = operationRows(operation)
    .map((row) => row.user_id)
    .filter((userID): userID is string => typeof userID === 'string')
  return userIDs.length > 0
    ? [...new Set(userIDs)].map((userID) => `settings:user:${userID}`)
    : ['settings:*']
}

export function syncOperationConflicts(
  operation: PendingSyncOperation,
  blockedKeys: ReadonlySet<string>,
  blockedGroups?: ReadonlySet<string>,
): boolean {
  if (operation.sync_group && blockedGroups?.has(operation.sync_group)) return true
  const wildcard = `${operation.table}:*`
  return blockedKeys.has(wildcard) || syncOperationKeys(operation).some((key) => blockedKeys.has(key))
}

function syncOperationsShareLogicalRecord(
  left: PendingSyncOperation,
  right: PendingSyncOperation,
): boolean {
  const leftKeys = syncOperationKeys(left)
  const rightKeys = syncOperationKeys(right)
  return leftKeys.some((leftKey) => rightKeys.some((rightKey) => {
    const leftTable = leftKey.slice(0, leftKey.indexOf(':'))
    const rightTable = rightKey.slice(0, rightKey.indexOf(':'))
    if (leftTable !== rightTable) return false
    return leftKey === rightKey || leftKey === `${leftTable}:*` || rightKey === `${rightTable}:*`
  }))
}

export function nextPendingSyncOperation<T extends DurableSyncOperation>(
  queue: readonly T[],
  attemptedIds: ReadonlySet<string>,
  blockedKeys: ReadonlySet<string>,
  blockedGroups: ReadonlySet<string>,
): T | undefined {
  return queue.find((candidate, index) => {
    if (attemptedIds.has(candidate.id) || syncOperationConflicts(candidate, blockedKeys, blockedGroups)) {
      return false
    }
    /* A blocked transaction may have a later settings snapshot already in the
     * optimistic queue. Never let that snapshot overtake an earlier write to
     * the same account record, because it can expose the final plan marker
     * before the plan rows exist remotely. Unrelated records can still flush. */
    if (queue.slice(0, index).some((earlier) =>
      !attemptedIds.has(earlier.id) && syncOperationsShareLogicalRecord(earlier, candidate))) {
      return false
    }
    /* A group is an ordered transaction, not just a shared failure label. If
     * its pending marker is blocked behind an older plan, its rows must wait
     * too instead of appearing remotely as unmarked authored work. */
    if (candidate.sync_group && queue.slice(0, index).some((earlier) =>
      earlier.sync_group === candidate.sync_group && !attemptedIds.has(earlier.id))) {
      return false
    }
    return true
  })
}

/**
 * Replays the durable offline queue over a fresh server response. Fetching
 * and flushing are intentionally independent, so a reconnecting fetch must
 * not make an optimistic edit disappear while its queued write is still in
 * flight. Operations are applied in queue order, making the latest local
 * intent authoritative until Supabase acknowledges it.
 */
export function replayPendingList<T extends { id: string }>(
  table: string,
  serverRows: T[],
  operations: readonly PendingSyncOperation[],
): T[] {
  const rows = new Map(serverRows.map((row) => [row.id, row]))
  for (const operation of operations) {
    if (operation.table !== table) continue
    for (const raw of operationRows(operation)) {
      const id = typeof raw.id === 'string' ? raw.id : null
      if (!id) continue
      if (operation.type === 'delete') rows.delete(id)
      else if (table === 'daily_logs') {
        const existing = rows.get(id) ?? [...rows.values()].find((row) =>
          'date' in row && 'user_id' in row && row.date === raw.date && row.user_id === raw.user_id)
        if (Array.isArray(operation.payload)) {
          const patch = healthDayPatch(existing ?? {}, raw)
          if (Object.keys(patch).length) {
            rows.set(existing?.id ?? id, { id, user_id: raw.user_id, date: raw.date, ...existing, ...patch } as unknown as T)
          }
          continue
        }
        // Match the server's user_id,date conflict target even for older IDs.
        if (existing && existing.id !== id) rows.delete(existing.id)
        rows.set(id, { ...existing, ...normalizeSyncRecord(table, raw) } as T)
      } else rows.set(id, normalizeSyncRecord(table, raw) as T)
    }
  }
  return [...rows.values()]
}

export function replayPendingSingleton<T extends object>(
  table: string,
  serverRow: T | null,
  operations: readonly PendingSyncOperation[],
): T | null {
  let row = serverRow
  for (const operation of operations) {
    if (operation.table !== table) continue
    const latest = operationRows(operation).at(-1)
    if (!latest) continue
    const replayed = { ...operation, payload: normalizeSyncRecord(table, latest) }
    // Only what the save changed is laid over the row the server holds, as its write will.
    row = operation.type === 'delete' ? null
      : (row ? { ...row, ...changedValues(replayed, row) } : replayed.payload) as unknown as T
  }
  return row
}

/** Prevent a delayed realtime echo from replacing a newer local intent. */
export function hasPendingSyncForRecord(
  operations: readonly PendingSyncOperation[],
  table: string,
  id: string,
): boolean {
  return operations.some((operation) =>
    operation.table === table && operationRows(operation).some((row) => row.id === id || row.user_id === id),
  )
}
