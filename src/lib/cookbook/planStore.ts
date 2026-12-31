import type { SupabaseClient } from '@supabase/supabase-js'
import type { DishBook } from './dish.ts'
import { mergePlan, sameJSON } from './mergePlan.ts'
import { addDays } from './numbers.ts'
import { APPLIANCES, type Appliance, type MealPlan } from './types.ts'

/** Keeps a person's meal plan on this device and in step with the server. The iPhone does the same in PlanRecord.swift. */

/** A plan written by a newer app is kept, but not read, changed or overwritten. */
const VERSION = 1
const DAYS_KEPT = 56
/** How long a batch stays after the person's last box is gone. One of a guest may be left over. */
const EMPTY_KEPT = 30
const TRIES = 8

export type PlanRow = { id: string; revision: number; plan: MealPlan }

export type PlanRecord = {
  /** The newest plan the server told us. What waits below was made from it, so it is the base of a merge. */
  row: PlanRow | null
  /** A change the server does not have yet. */
  unsent: { id: string; plan: MealPlan } | null
  /** Ended here, and the server does not know yet. */
  ending: string[]
  /** A plan from a newer app that `unsent` cannot be merged with. */
  ahead: PlanRow | null
  allowed: boolean
  /** The server has answered once on this device. */
  isKnown: boolean
}

export const NO_PLAN: PlanRecord = { row: null, unsent: null, ending: [], ahead: null, allowed: true, isKnown: false }

/** The foods the recipes, the days and the boxes of a plan name. One of the shared catalogue may be on no other list of this device. */
export const foodsIn = ({ recipes, days, batches = [] }: MealPlan): string[] =>
  [...new Set([...[...recipes, ...Object.values(days).flatMap((meals) => Object.values(meals))].map(({ foods }) => foods), ...batches.flatMap(({ portions }) => Object.values(portions))].flatMap((foods) => foods.map(([food]) => food)))]

/** What a screen sees. Until `isKnown`, no plan here does not mean that there is none. */
export type StoredPlan = { plan: MealPlan | null; needsNewerApp: boolean; isBroken: boolean; waiting: boolean; allowed: boolean; isKnown: boolean }

/** Everything a page reads without asking. The server takes any plan, so a damaged one must not lock the page that ends it. */
const isWhole = ({ answers, days, swaps, recipes, bought }: Partial<MealPlan>): boolean =>
  !!days && !!bought && [swaps, recipes, answers?.kitchens, answers?.appliances, answers?.leaveOut, answers?.guests].every(Array.isArray)

export function storedPlan({ row, unsent, ending, ahead, allowed, isKnown }: PlanRecord): StoredPlan {
  const now = unsent ?? (row && !ending.includes(row.id) ? row : null)
  const needsNewerApp = [now, ahead].some((each) => each && each.plan.v > VERSION)
  const isBroken = !needsNewerApp && !!now && !isWhole(now.plan)
  return { plan: needsNewerApp || isBroken ? null : now?.plan ?? null, needsNewerApp, isBroken, waiting: !!unsent || ending.length > 0, allowed, isKnown }
}

/** `edit` gets the plan as it stands now, or null when none is running, and answers null when nothing should change. `today` is a day key. */
export function changePlan(record: PlanRecord, edit: (plan: MealPlan | null) => MealPlan | null, today: string): PlanRecord {
  const { plan, needsNewerApp, isBroken } = storedPlan(record)
  if (needsNewerApp || isBroken) return record
  const id = record.unsent?.id ?? (plan && record.row ? record.row.id : crypto.randomUUID())
  const next = edit(plan)
  if (!next || next === plan) return record
  // The server takes 256 KB. Without this a daily user would reach that after about half a year and nothing would be saved again.
  const first = addDays(today, -DAYS_KEPT), empty = addDays(today, -EMPTY_KEPT)
  const recent = <T>(byDay: Record<string, T>) => Object.fromEntries(Object.entries(byDay).filter(([day]) => day >= first))
  const batches = next.batches?.filter(({ day, boxes }) => day >= empty || boxes.some(({ of, gone }) => gone ? gone.day >= empty : of === 'me'))
  return { ...record, unsent: { id, plan: { ...next, days: recent(next.days), bought: recent(next.bought), ...(batches && { batches }) } } }
}

export function endPlan(record: PlanRecord): PlanRecord {
  const id = (record.unsent ?? record.row)?.id, { plan, isBroken } = storedPlan(record)
  return id && (plan || isBroken) ? { ...record, unsent: null, ending: [...record.ending, id] } : record
}

/** Takes over what a read found, unless this device moved on since the read began (`before`). */
export function adoptRow(record: PlanRecord, before: PlanRow | null, found: PlanRow | null): PlanRecord {
  const isAt = (row: PlanRow | null) => record.row?.id === row?.id && record.row?.revision === row?.revision
  if (!isAt(before) || isAt(found) || record.unsent || found && record.ending.includes(found.id)) return record
  return { ...record, row: found }
}

export type SaveReply = { accepted: boolean; row: PlanRow | null } | 'closed'
export type PlanServer = {
  read(): Promise<{ row: PlanRow | null; allowed: boolean }>
  save(id: string, revision: number, plan: MealPlan): Promise<SaveReply>
  end(id: string): Promise<void>
}

/** Another plan is running now. Of a change to the old one only what was left out since, the diet, the recipes and the boxes go over. */
function carryOver(base: MealPlan | null, mine: MealPlan, theirs: MealPlan, book: DishBook): MealPlan {
  const leftOut = mine.answers.leaveOut.filter((each) => !base?.answers.leaveOut.includes(each))
  const answers = { ...theirs.answers, leaveOut: [...theirs.answers.leaveOut, ...leftOut],
    diet: mine.answers.diet === base?.answers.diet ? theirs.answers.diet : mine.answers.diet }
  const added = <T>(now: T[] = [], old: T[] = []) => now.filter((each) => !old.some((other) => sameJSON(other, each)))
  const recipes = added(mine.recipes, base?.recipes), batches = added(mine.batches, base?.batches)
  return mergePlan(null, { ...theirs, answers, recipes, ...(batches.length && { batches }) }, theirs, book)
}

/** `now` may hold a change made while `sent` was on its way. */
function answered(now: PlanRecord, sent: NonNullable<PlanRecord['unsent']>, reply: SaveReply, book: DishBook | null): PlanRecord {
  if (reply === 'closed') return { ...now, allowed: false }
  const { accepted, row } = reply
  const mine = now.unsent?.id === sent.id ? now.unsent : null
  // Another tab was faster, and what waits was made from its newer row.
  if (row && now.row?.id === row.id && now.row.revision > row.revision) return now
  if (accepted) return { ...now, row, ahead: null, allowed: true, unsent: mine && sameJSON(mine.plan, sent.plan) ? null : now.unsent }
  // Ended on another device, so there is nothing left to change.
  if (!row) return { ...now, row: now.row?.id === sent.id ? null : now.row, ahead: null, unsent: mine ? null : now.unsent }
  if (row.plan.v > VERSION) return { ...now, ahead: row }
  if (!mine || !book) return { ...now, row, ahead: null }
  const base = now.row?.id === mine.id ? now.row.plan : null
  const plan = (row.id === mine.id ? mergePlan : carryOver)(base, mine.plan, row.plan, book)
  return { ...now, row, ahead: null, unsent: sameJSON(plan, row.plan) ? null : { id: row.id, plan } }
}

export type PlanPlace = { load(): PlanRecord; store(record: PlanRecord): void; active(): boolean }

/** Sends what waits, or asks for the newest plan when nothing does. An error leaves everything waiting for the next time. */
export async function syncPlan(here: PlanPlace, server: PlanServer, cookbook: () => Promise<DishBook>): Promise<void> {
  let sentSomething = false
  for (let tries = 0; tries < TRIES && here.active(); tries += 1) {
    const { row, unsent, ending } = here.load()
    if (ending.length) {
      const [id] = ending
      await server.end(id)
      const now = here.load()
      here.store({ ...now, row: now.row?.id === id ? null : now.row, ending: now.ending.filter((each) => each !== id) })
    } else if (unsent && row?.id === unsent.id && sameJSON(unsent.plan, row.plan)) {
      here.store({ ...here.load(), unsent: null })
    } else if (unsent) {
      const reply = await server.save(unsent.id, row?.id === unsent.id ? row.revision : 0, unsent.plan)
      sentSomething = true
      const book = reply !== 'closed' && !reply.accepted && reply.row ? await cookbook() : null
      const next = answered(here.load(), unsent, reply, book)
      here.store(next)
      if (!next.allowed || next.ahead) return
    } else break
  }
  if (sentSomething || !here.active()) return
  const before = here.load().row
  const found = await server.read()
  const now = here.load(), next = adoptRow(now, before, found.row)
  if (next !== now || now.allowed !== found.allowed || !now.isKnown) here.store({ ...next, allowed: found.allowed, isKnown: true })
}

/** The tools of the plan before this one, so whoever comes back finds their answer. Null for the first plan. */
export async function lastTools(client: SupabaseClient): Promise<Appliance[] | null> {
  const { data } = await client.from('meal_plans').select('plan').order('created_at', { ascending: false }).limit(1).maybeSingle()
  const had = (data?.plan as MealPlan | undefined)?.answers?.appliances
  return had ? APPLIANCES.filter((tool) => had.includes(tool)) : null
}

export function planServer(client: SupabaseClient): PlanServer {
  return {
    async read() {
      const [plan, access] = await Promise.all([
        client.from('meal_plans').select('id, revision, plan').is('ended_at', null).maybeSingle(),
        client.rpc('meal_plan_my_access'),
      ])
      if (plan.error) throw plan.error
      return { row: plan.data as PlanRow | null, allowed: (access.data as { allowed?: boolean } | null)?.allowed !== false }
    },
    async save(id, revision, plan) {
      const { data, error } = await client.rpc('save_meal_plan', { p_id: id, p_revision: revision, p_plan: plan })
      if (error?.message === 'premium_required') return 'closed'
      if (error) throw error
      return data as SaveReply
    },
    async end(id) {
      const { error } = await client.rpc('end_meal_plan', { p_id: id })
      if (error) throw error
    },
  }
}
