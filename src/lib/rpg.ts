/*
 * RPG stat engine + the interconnection brain. Deterministic daily replay
 * from the baseline date to today: running it twice always yields the same
 * snapshots (idempotent), and missed days catch up automatically.
 *
 * The brain: nutrition, training types and recovery talk to each other.
 *  - Protein at target on a strength day amplifies strength XP (+15%),
 *    a deep calorie deficit dampens it (-15%).
 *  - Hydration at target on a T25 day amplifies endurance XP (+10%).
 *  - Mobility within 48 h of a leg day pays a joint-health synergy bonus.
 *  - Apple Health imports feed stats at reduced credit (unverified plan),
 *    and a measured VO2max anchors the Endurance stat to reality.
 *  - Days without data never punish. Absence is only absence of gain;
 *    decay is the same physiology it always was.
 * Every rule that fires is logged as a SynergyEvent so the Avatar page can
 * show its reasoning in plain language.
 */
import { finishedWorkouts, withoutReplays } from './strengthProgress.ts'
import { differenceInCalendarDays } from 'date-fns'
import type { SupabaseClient } from '@supabase/supabase-js'
import type {
  AppData,
  DayType,
  FitnessEvidenceRecord,
  Profile,
  RecoveryDataSource,
  RpgSnapshot,
  WorkoutLog,
  WorkoutSession,
} from './types'
import { rpgSnapshotId } from './ids.ts'
import { equalStartingPoints, validStartingPoints } from './avatarStartingPoints.ts'
import { isIsoDate } from './activeDate.ts'
import { bespokePersonaFor, bespokeProtocolFor } from './profilePolicy.ts'
import { waterTargetResolver } from './dayHydration.ts'
import { resolveHydrationDay } from './hydrationLedger.ts'
import { computeTargets, earlierGoals, earlierTargets, nutritionPlanContext, scoreGoalHistory } from './nutrition.ts'
import { isConditioningFocusT25 } from './focusT25.ts'
import { normalizeMealRhythmHistory, type MealRhythmVerdict } from './mealRhythm.ts'
import { signalBearingImportedActivitiesForOwner, visibleImportedActivitiesForOwner } from './importedActivityVisibility.ts'
import { isAPEXWorkoutSourceBundle, ownTime, recordingCoverage, withWatchPairs } from './wearableWorkoutLinking.ts'
import { healthWorkoutKind } from './healthImport.ts'
import { recordingMode, workoutModes } from './trainingModes.ts'
import { orbitStandIns, withoutRecordedRuns, type ProfileRun } from './trainingProfile.ts'
import { normalizeWatchActivityHistory } from './personalProtocol.ts'
import { coreCredit, hasPerformedWorkoutFacts, performedWorkoutTypes, recordedWorkoutQuality, workoutActivityDomain, type PerformedWorkoutType } from './performedWorkoutAttribution.ts'

export interface StatBlock {
  health: number
  joint: number
  flexibility: number
  endurance: number
  strength_upper: number
  strength_lower: number
  /** From the rules day its own bar; before it, the mean of Upper and Lower. */
  strength_core: number
}

type SixBars = Omit<StatBlock, 'strength_core'>

export const BASELINE: SixBars = {
  health: 60,
  joint: 55,
  flexibility: 40,
  endurance: 45,
  strength_upper: 60, // childhood upper-only training kept the top half ahead
  strength_lower: 42, // legs neglected during growth years, still catching up
}

const JUNE_BASELINE: SixBars = {
  health: 68,
  joint: 58,
  flexibility: 65,
  endurance: 70,
  strength_upper: 70,
  strength_lower: 78,
}

const MATTHEW_BASELINE: SixBars = {
  health: 72,
  joint: 65,
  flexibility: 60,
  endurance: 82,
  strength_upper: 72,
  strength_lower: 68,
}

export function baselineForProfile(profile: Profile | null): StatBlock {
  const six: SixBars = !profile || !bespokeProtocolFor(profile)
    ? (validStartingPoints(profile?.avatar_starting_points) ? profile.avatar_starting_points : equalStartingPoints)
    : profile.persona === 'june' ? JUNE_BASELINE : profile.persona === 'matthew' ? MATTHEW_BASELINE : BASELINE
  return { ...six, strength_core: (six.strength_upper + six.strength_lower) / 2 }
}

const FLOORS: StatBlock = {
  health: 40,
  joint: 35,
  flexibility: 28,
  endurance: 30,
  strength_upper: 45,
  strength_lower: 32,
  strength_core: 38.5, // the mean of the two floors, so an unfed Core falls as the old mean did
}

/* Half-lives in days for decay toward the floor when a stat starves */
const HALF_LIFE: StatBlock = {
  health: 10,
  joint: 40,
  flexibility: 8.5,
  endurance: 12,
  strength_upper: 31,
  strength_lower: 31,
  strength_core: 31,
}

/* Weights for the Overall composite */
const WEIGHTS = { strength: 0.25, endurance: 0.2, flexibility: 0.15, joint: 0.2, health: 0.2 }

export const LEG_XP_BOOST = 1.25 // permanent until the sub-bars converge
const AGE_DRAG_PER_DAY = 0.45 / 365 // standing still slowly costs you
const CONVERGENCE_GAP = 3
const IMPORT_CREDIT = 0.6 // imported workouts: real signal, unverified plan

export type SynergyKind =
  | 'protein_strength'
  | 'deficit_strength'
  | 'hydration_endurance'
  | 'mobility_after_legs'
  | 'recovery_signal'
  | 'meal_rhythm'
  | 'skipped_session'
  | 'manual_health_calibration'
  | 'vo2_anchor'
  | 'import_feed'
  | 'deload_honored'

export interface SynergyEvent {
  date: string
  kind: SynergyKind
  label: string
}

export interface EngineResult {
  firstObserved: Partial<Record<keyof StatBlock, string>>
  hydrationDays: Record<string, boolean>
  snapshots: RpgSnapshot[]
  synergies: SynergyEvent[]
}

/** Strength is the mean of Upper, Core and Lower from the rules day, and of Upper and Lower before it. */
function strengthOf(s: SixBars & Partial<StatBlock>, threeBars: boolean): number {
  return threeBars ? (s.strength_upper + (s.strength_core ?? 0) + s.strength_lower) / 3 : (s.strength_upper + s.strength_lower) / 2
}

export function overallOf(s: SixBars & Partial<StatBlock>, threeBars = false): number {
  return (
    WEIGHTS.strength * strengthOf(s, threeBars) +
    WEIGHTS.endurance * s.endurance +
    WEIGHTS.flexibility * s.flexibility +
    WEIGHTS.joint * s.joint +
    WEIGHTS.health * s.health
  )
}

function clamp(v: number): number {
  return Math.min(100, Math.max(0, v))
}

function decay(value: number, floor: number, halfLife: number): number {
  return floor + (value - floor) * Math.pow(2, -1 / halfLife)
}

/* Diminishing returns: gains shrink as a stat approaches the ceiling */
function headroom(stat: number): number {
  return Math.max(0.1, 1 - stat / 110)
}

/** A session's minutes: its span up to six hours, else its timed sets. */
function sessionMinutes(session: WorkoutSession, logs: readonly WorkoutLog[]): number {
  const span = Date.parse(session.completed_at ?? '') - Date.parse(session.started_at ?? '')
  // A draft reopened the next day keeps its first start; that span is not training time.
  if (span > 0 && span <= 6 * 3_600_000) return Math.max(1, Math.round(span / 60_000))
  const seconds = logs.reduce((total, log) => total + Math.max(0, log.duration_seconds ?? 0), 0)
  return seconds > 0 ? Math.max(1, Math.round(seconds / 60)) : 0
}

interface HabitDay { minutes: number; active: boolean; strength: boolean; fuelled: boolean; rested: boolean | null }

/** Health's weekly habit W and how far sleep and food back the training up, R, over the last seven days. */
function weeklyHabit(days: readonly HabitDay[]): { w: number; r: number } {
  const active = days.filter(day => day.active).length
  const minutes = days.reduce((total, day) => total + Math.min(60, day.minutes), 0)
  const uncapped = days.reduce((total, day) => total + day.minutes, 0)
  const strength = days.filter(day => day.strength).length
  const w = 0.35 * Math.min(1, active / 3)
    + 0.45 * (0.85 * Math.min(1, minutes / 150) + 0.15 * Math.min(1, Math.max(0, minutes - 150) / 150))
    + 0.2 * Math.min(1, strength / 2)
  const checkins = days.filter(day => day.rested != null)
  const low = checkins.filter(day => !day.rested).length
  let r = 1
  if (active > 0 && days.filter(day => day.active && day.fuelled).length * 2 >= active) r += 0.1
  if (checkins.length >= 2 && (checkins.length - low) * 2 >= checkins.length) r += 0.1
  if (uncapped >= 300 && low >= 2) r -= 0.4
  return { w, r }
}

/* Map a measured VO2max (mL/kg/min) onto the 0-100 game scale */
export function vo2ToStat(vo2: number): number {
  return Math.min(95, Math.max(20, vo2 * 1.35))
}

type CapacityCalibrationMetric =
  | 'cardiorespiratory'
  | 'upper_strength'
  | 'lower_strength'
  | 'flexibility'

interface CapacityCalibrationAnchor {
  id: string
  metric: CapacityCalibrationMetric
  value: number
  measuredOn: string
  importedAt: string
  coverage: number
  /** The bottom of the answered band. A score already at or above it is not pulled. */
  lowerBound: number
}

/* Each list holds every answer for its day, oldest first. */
interface CapacityCalibrationTimeline {
  beforeBaseline: CapacityCalibrationAnchor[]
  byDate: Map<string, CapacityCalibrationAnchor[]>
}

const capacityCalibrationMetrics: Partial<Record<FitnessEvidenceRecord['metric'], CapacityCalibrationMetric>> = {
  cardio_capacity_score: 'cardiorespiratory',
  upper_body_strength_score: 'upper_strength',
  lower_body_strength_score: 'lower_strength',
  flexibility_score: 'flexibility',
}

const capacityCalibrationProtocols = new Set([
  'apex_onboarding_pulse_v1',
  'apex_baseline_calibration_v1',
])

function calibrationCoverage(record: FitnessEvidenceRecord): number {
  const declared = record.metadata.coverage
  const answered = record.metadata.answered_count
  const inferred = typeof answered === 'number' && Number.isFinite(answered)
    ? (answered / 3) * 0.55
    : 0.35
  const value = typeof declared === 'number' && Number.isFinite(declared) ? declared : inferred
  return Math.min(0.55, Math.max(0, value))
}

function capacityCalibrationTimeline(
  data: AppData,
  baselineDate: string,
  throughDate: string,
  ignoreOnboardingThrough?: string,
): CapacityCalibrationTimeline {
  const ownerID = data.profile?.user_id
  const owned = data.fitness_evidence.filter((record) => record.user_id === ownerID)
  const supersededIDs = new Set(owned.flatMap((record) => record.supersedes_id ? [record.supersedes_id] : []))
  const answers: CapacityCalibrationAnchor[] = []

  for (const record of owned) {
    const metric = capacityCalibrationMetrics[record.metric]
    const stamped = record.measured_at.slice(0, 10)
    // Evidence that already exists cannot be from the future: an answer stamped with
    // tomorrow's UTC date on an evening west of Greenwich counts today.
    const measuredOn = stamped > throughDate ? throughDate : stamped
    if (
      supersededIDs.has(record.id)
      || !metric
      || record.source !== 'structured_self_report'
      || record.confidence !== 'low'
      || record.unit !== 'score_0_100'
      || !capacityCalibrationProtocols.has(record.protocol ?? '')
      || (record.protocol === 'apex_onboarding_pulse_v1' && ignoreOnboardingThrough != null && stamped <= ignoreOnboardingThrough)
      || !Number.isFinite(record.value)
      || record.value < 0
      || record.value > 100
      || !/^\d{4}-\d{2}-\d{2}$/.test(stamped)
    ) continue
    const coverage = calibrationCoverage(record)
    if (coverage <= 0) continue
    answers.push({
      id: record.id,
      metric,
      value: record.value,
      measuredOn,
      importedAt: record.imported_at,
      coverage,
      lowerBound: typeof record.metadata.lower_bound === 'number' ? record.metadata.lower_bound : record.value,
    })
  }
  // Every answer counts, oldest first, so a repeat or a lower one later the same day changes nothing.
  const order = (anchor: CapacityCalibrationAnchor) => `${anchor.measuredOn}:${anchor.importedAt}:${anchor.id}`
  answers.sort((a, b) => (order(a) < order(b) ? -1 : order(a) > order(b) ? 1 : 0))
  const beforeBaseline: CapacityCalibrationAnchor[] = []
  const byDate = new Map<string, CapacityCalibrationAnchor[]>()
  for (const anchor of answers) {
    if (anchor.measuredOn <= baselineDate) beforeBaseline.push(anchor)
    else byDate.set(anchor.measuredOn, [...(byDate.get(anchor.measuredOn) ?? []), anchor])
  }
  return { beforeBaseline, byDate }
}

const calibratedStat: Record<CapacityCalibrationMetric, keyof StatBlock> = {
  cardiorespiratory: 'endurance',
  upper_strength: 'strength_upper',
  lower_strength: 'strength_lower',
  flexibility: 'flexibility',
}

/*
 * A self-check sets the first estimate of a domain that has no evidence yet. Once a domain
 * has evidence, an answer only lifts a score that sits below the answered band, and the same
 * or a lower answer given again lifts nothing. It never takes away what the log earned.
 * The first answer of a day is that evidence for the ones that follow it.
 */
function applyCapacityCalibration(
  stats: StatBlock,
  evidence: CapacityCalibrationAnchor[],
  observed: EngineResult['firstObserved'],
  credited: Map<CapacityCalibrationMetric, number>,
): Set<CapacityCalibrationMetric> {
  const applied = new Set<CapacityCalibrationMetric>()
  for (const anchor of evidence) {
    const metric = anchor.metric
    const stat = calibratedStat[metric]
    const value = clamp(anchor.value)
    const lifts = (observed[stat] == null && !credited.has(metric))
      || (stats[stat] < anchor.lowerBound && value > (credited.get(metric) ?? -Infinity))
    if (lifts) stats[stat] += (value - stats[stat]) * Math.min(0.55, Math.max(0, anchor.coverage))
    credited.set(metric, Math.max(credited.get(metric) ?? value, value))
    applied.add(metric)
  }
  return applied
}

type WorkoutActivityType = DayType | PerformedWorkoutType

interface DayActivity {
  types: Array<{ type: WorkoutActivityType; quality: number; deload: boolean; recovery: boolean }>
  overrides: number
  overloadUpper: number
  overloadLower: number
  waterL: number | null
  kcal: number | null
  protein: number | null
  importStrengthMin: number
  importEnduranceMin: number
  importMobilityMin: number
  vo2: number | null
  recoveryScore: number | null
  recoverySource: RecoveryDataSource | null
  mealRhythmScore: number | null
  mealRhythmVerdict: MealRhythmVerdict | null
  streak: number
  /** Movements that held the trunk steady without training it, by the best quality they were done at. */
  braced: Map<string, number>
}

const UPPER_TYPES: WorkoutActivityType[] = ['push', 'pull', 'upper']
const LOWER_TYPES: WorkoutActivityType[] = ['legs_a', 'legs_b']
const FLEX_TYPES: WorkoutActivityType[] = ['mobility', 'fix']
const DOMAINS: PerformedWorkoutType[] = ['upper', 'legs_a', 'mobility', 'cardio', 'core', 'balance']

function hasScorableNutritionTargets(targets: ReturnType<typeof computeTargets>): boolean {
  return targets.isPublishable
    && targets.reviewState !== 'blocked'
    && Number.isFinite(targets.kcal)
    && targets.kcal > 0
    && Number.isFinite(targets.protein_g)
    && targets.protein_g > 0
}

export function computeEngine(data: AppData, throughDate: string,
  context: { foodWaterML?: Readonly<Record<string, number>>; localHour?: number; preferCoach?: boolean; includeCustom?: boolean
    /** The account's rules day. Days before it replay unchanged; absent, every day does. */
    rulesFrom?: string | null
    /** The person's Orbit runs, so a run the Watch also recorded is one workout, as on the iPhone. */
    runs?: readonly ProfileRun[] } = {},
): EngineResult {
  const profile = data.profile
  if (!profile) return { snapshots: [], synergies: [], firstObserved: {}, hydrationDays: {} }
  const ownerID = profile.user_id
  if (data.settings && data.settings.user_id !== ownerID) data = { ...data, settings: null }
  const programDays = data.program_days.filter((row) => row.user_id === ownerID)
  const exercises = data.exercises.filter((row) => row.user_id === ownerID)
  const workoutSessions = withoutReplays(data.workout_sessions.filter((row) => row.user_id === ownerID))
  const ownedSessionIDs = new Set(workoutSessions.map((row) => row.id))
  const workoutLogs = data.workout_logs.filter(
    (row) => row.user_id === ownerID && ownedSessionIDs.has(row.session_id),
  )
  const healthMetrics = data.health_metrics.filter((row) => row.user_id === ownerID)
  // FitnessBrainService.engineInput: a run's stand-in row gives way to the Watch's recording of the run.
  const recordings = withoutRecordedRuns(withWatchPairs(visibleImportedActivitiesForOwner(data), data, ownerID),
    orbitStandIns(context.runs ?? [], ownerID))
  // A recording that gives no credit cannot consume another recording's time.
  const scorable = recordings.filter(row => row.duration_min > 0 && healthWorkoutKind(row))
  const importedActivities = scorable.filter(row => row.apex_workout_session_id == null)
  const linkedBySession = new Map<string, typeof recordings>()
  for (const row of scorable) {
    const id = row.apex_workout_session_id
    if (id && ownedSessionIDs.has(id) && !isAPEXWorkoutSourceBundle(row.source_bundle_id)) {
      linkedBySession.set(id, [...(linkedBySession.get(id) ?? []), row])
    }
  }
  const healthCalibration = data.settings?.user_id === ownerID ? data.settings.avatar_health_calibration : null
  const authored = bespokeProtocolFor(profile) != null
  const allocated = !authored && validStartingPoints(profile.avatar_starting_points)

  // A coach plan has no day category of its own; its performed movements earn the credit.
  const dayTypeById = new Map(programDays.map((d) => [d.id, d.day_type === 'coach' ? 'custom' : d.day_type]))
  const targets = computeTargets(profile, nutritionPlanContext(data.settings?.addons.training_induction ?? data.settings?.addons.training_induction_baseline))
  const canScoreNutrition = hasScorableNutritionTargets(targets)
  // FitnessBrainEngine: a day is graded against the targets in force on it, not against today's.
  const goalHistory = scoreGoalHistory(data)
  const targetsOn = (date: string) =>
    earlierGoals(goalHistory, date) ? earlierTargets(goalHistory, date) : canScoreNutrition ? targets : null

  /* Pre-index activity by date */
  const activity = new Map<string, DayActivity>()
  const getDay = (date: string): DayActivity => {
    let a = activity.get(date)
    if (!a) {
      a = {
        types: [], overrides: 0, overloadUpper: 0, overloadLower: 0,
        waterL: null, kcal: null, protein: null,
        importStrengthMin: 0, importEnduranceMin: 0, importMobilityMin: 0,
        vo2: null, recoveryScore: null, recoverySource: null, streak: 0,
        mealRhythmScore: null, mealRhythmVerdict: null, braced: new Map(),
      }
      activity.set(date, a)
    }
    return a
  }

  const rulesApply = (day: string) => context.rulesFrom != null && day >= context.rulesFrom
  const sessionById = new Map(workoutSessions.map((s) => [s.id, s]))
  const typesByLog = new Map(workoutLogs.map((log) => [log, performedWorkoutTypes(log, rulesApply(sessionById.get(log.session_id)?.date ?? ''))]))
  const typesOf = (log: WorkoutLog) => typesByLog.get(log) ?? []
  // From the rules day, performed work whose trunk only held steady moves Core in part.
  const brace = (log: WorkoutLog, date: string, quality: number) => {
    if (!rulesApply(date) || !typesOf(log).length || coreCredit(log.movement_id ?? '') !== 'indirect') return
    const braced = getDay(date).braced
    braced.set(log.movement_id!, Math.max(braced.get(log.movement_id!) ?? 0, quality))
  }
  const logsBySession = new Map<string, typeof workoutLogs>()
  for (const log of workoutLogs) {
    const logs = logsBySession.get(log.session_id) ?? []
    logs.push(log)
    logsBySession.set(log.session_id, logs)
  }
  const qualityBySession = new Map(workoutSessions.map((session) => [
    session.id, recordedWorkoutQuality(session, logsBySession.get(session.id) ?? [], rulesApply(session.date)),
  ]))
  const skippedDomains = new Map<string, Set<PerformedWorkoutType>>()
  const uncertainWorkoutDates = new Set<string>()
  for (const s of workoutSessions) {
    const quality = qualityBySession.get(s.id) ?? 0
    const type = dayTypeById.get(s.program_day_id)
    if (allocated && s.completed) {
      const logs = logsBySession.get(s.id) ?? []
      const domain = workoutActivityDomain(type ?? '')
      if (!quality && domain && !s.is_deload && !s.is_event_recovery && logs.length && logs.every(log => log.skipped)) {
        const domains = skippedDomains.get(s.date) ?? new Set<PerformedWorkoutType>()
        domains.add(domain)
        skippedDomains.set(s.date, domains)
        getDay(s.date)
      } else if (quality && (s.is_deload || s.is_event_recovery
        || (!domain && !logs.some(log => typesOf(log).length)))) {
        uncertainWorkoutDates.add(s.date)
      }
    }
    if (quality === 0) continue
    if (!type || type === 'custom') continue
    const day = getDay(s.date)
    if (s.is_event_recovery) {
      day.types.push({ type, quality, deload: s.is_deload, recovery: true })
      continue
    }
    // A planned session credits the body areas its catalogue movements trained. A strength or
    // mobility label speaks only for work the receipt cannot identify, or when it identifies
    // nothing. A cardio label always stands: conditioning is often built from strength movements.
    const logs = logsBySession.get(s.id) ?? []
    for (const log of logs) brace(log, s.date, quality)
    const proved = new Set(logs.flatMap(typesOf))
    const label = workoutActivityDomain(type)
    const labelled = label === 'cardio' || proved.size === 0
      || logs.some((log) => !log.movement_id && hasPerformedWorkoutFacts(log))
    for (const domain of DOMAINS) {
      const own = domain === label
      if (!proved.has(domain) && !(own && labelled)) continue
      day.types.push({ type: own ? type : domain, quality, deload: s.is_deload, recovery: false })
    }
  }
  for (const log of workoutLogs) {
    const session = sessionById.get(log.session_id)
    if (!session?.completed || !(qualityBySession.get(session.id) ?? 0) || !hasPerformedWorkoutFacts(log)
      || dayTypeById.get(session.program_day_id) === 'custom'
      || !isConditioningFocusT25(log.exercise_name)) continue
    const day = getDay(session.date)
    if (!day.types.some((entry) => entry.type === 't25')) {
      day.types.push({
        type: 't25',
        quality: 1,
        deload: session.is_deload,
        recovery: false,
      })
    }
  }
  // Quick Logs have no authored programme-day category. Use only performed
  // catalogue movements, at most once per domain/day, without stacking onto
  // a recognised planned session or counting each saved set as a workout.
  const customByDate = new Map<string, Map<PerformedWorkoutType, number>>()
  for (const log of workoutLogs) {
    const session = sessionById.get(log.session_id)
    if (!session?.completed || session.is_event_recovery
      || dayTypeById.get(session.program_day_id) !== 'custom') continue
    const quality = qualityBySession.get(session.id) ?? 0
    if (quality === 0) continue
    brace(log, session.date, quality)
    for (const type of typesOf(log)) {
      const domains = customByDate.get(session.date) ?? new Map<PerformedWorkoutType, number>()
      domains.set(type, Math.max(domains.get(type) ?? 0, quality))
      customByDate.set(session.date, domains)
    }
  }
  for (const [date, domains] of customByDate) {
    const activity = getDay(date)
    for (const type of DOMAINS) {
      const quality = domains.get(type)
      if (quality == null || activity.types.some((entry) => !entry.recovery
        && workoutActivityDomain(entry.type) === type)) continue
      activity.types.push({ type, quality, deload: false, recovery: false })
    }
  }
  for (const log of workoutLogs) {
    const s = sessionById.get(log.session_id)
    if (!s?.completed || !(qualityBySession.get(s.id) ?? 0) || !hasPerformedWorkoutFacts(log)) continue
    if (log.override_flag) getDay(s.date).overrides += 1
  }
  /* Progressive overload events: top weight for an exercise rises vs previous session */
  const byExercise = new Map<string, Array<{ date: string; w: number }>>()
  // Each rule set reads the domains of every load of a lift; a load step is credited by the rules of its day.
  const exerciseDomains = new Map<string, Set<PerformedWorkoutType>>()
  const currentDomains = new Map<string, Set<PerformedWorkoutType>>()
  for (const log of workoutLogs) {
    if (!log.exercise_id || !hasPerformedWorkoutFacts(log)
      || log.weight_kg == null || !Number.isFinite(log.weight_kg)) continue
    const s = sessionById.get(log.session_id)
    if (!s?.completed || !(qualityBySession.get(s.id) ?? 0)) continue
    const arr = byExercise.get(log.exercise_id) ?? []
    arr.push({ date: s.date, w: log.weight_kg })
    byExercise.set(log.exercise_id, arr)
    for (const [byRules, current] of [[exerciseDomains, false], [currentDomains, true]] as const) {
      const domains = byRules.get(log.exercise_id) ?? new Set<PerformedWorkoutType>()
      for (const domain of performedWorkoutTypes(log, current)) domains.add(domain)
      byRules.set(log.exercise_id, domains)
    }
  }
  const exerciseDayById = new Map(exercises.map((e) => [e.id, e.program_day_id]))
  for (const [exId, arr] of byExercise) {
    const byDate = new Map<string, number>()
    // Seeded with the first load, not zero: an assisted lift is logged below zero.
    for (const { date, w } of arr) byDate.set(date, Math.max(byDate.get(date) ?? w, w))
    const dates = [...byDate.keys()].sort()
    for (let i = 1; i < dates.length; i++) {
      if ((byDate.get(dates[i]) ?? 0) > (byDate.get(dates[i - 1]) ?? 0)) {
        const dayId = exerciseDayById.get(exId)
        const type = dayId ? dayTypeById.get(dayId) : undefined
        const a = getDay(dates[i])
        // The movement decides which half of the body progressed. The day's label
        // speaks only for a lift the catalogue cannot identify.
        const domains = (rulesApply(dates[i]) ? currentDomains : exerciseDomains).get(exId)
        const lower = domains?.size ? domains.has('legs_a') : !!type && LOWER_TYPES.includes(type)
        const upper = domains?.size ? domains.has('upper') : !!type && UPPER_TYPES.includes(type)
        if (lower) a.overloadLower += 1
        else if (upper) a.overloadUpper += 1
      }
    }
  }
  for (const d of data.daily_logs) {
    if (d.user_id !== profile.user_id) continue
    const a = getDay(d.date)
    a.waterL = d.water_l
    a.kcal = d.kcal
    a.protein = d.protein_g
  }
  const waterGoal = waterTargetResolver(data, context.preferCoach, context.includeCustom, goalHistory)
  const waterLedger = new Map<string, typeof data.hydration_events>()
  for (const event of data.hydration_events ?? []) {
    if (event.user_id !== ownerID || event.amount_ml <= 0) continue
    const events = waterLedger.get(event.local_date) ?? []
    events.push(event)
    waterLedger.set(event.local_date, events)
    getDay(event.local_date)
  }
  for (const date of Object.keys(context.foodWaterML ?? {})) getDay(date)
  const creditImport = (date: string, row: typeof recordings[number], share = 1) => {
    const a = getDay(date)
    const kind = healthWorkoutKind(row)
    if (kind === 'strength') a.importStrengthMin += row.duration_min * share
    else if (kind === 'endurance') a.importEnduranceMin += row.duration_min * share
    else if (kind === 'mobility') a.importMobilityMin += row.duration_min * share
  }
  for (const imp of importedActivities) creditImport(imp.date, imp)
  // Each day's longest single record, vigorous minutes doubled, so a workout the Watch also recorded counts once.
  const dayMinutes = new Map<string, number>()
  const record = (day: string, minutes: number, vigorous: boolean) => {
    if (minutes > 0) dayMinutes.set(day, Math.max(dayMinutes.get(day) ?? 0, minutes * (vigorous ? 2 : 1)))
  }
  // Apply the existing vigorous threshold to each recording before combining restarts.
  const measuredMinutes = (row: typeof recordings[number]) => row.duration_min * (row.active_energy_kcal != null
    && profile.weight_kg > 0 && row.duration_min > 0 && row.active_energy_kcal / profile.weight_kg / row.duration_min >= 0.083 ? 2 : 1)
  let modes: ReturnType<typeof workoutModes> | undefined
  for (const s of workoutSessions) {
    if (!s.completed || !(qualityBySession.get(s.id) ?? 0)) continue
    const logs = logsBySession.get(s.id) ?? []
    const vigorous = !s.is_event_recovery
      && (workoutActivityDomain(dayTypeById.get(s.program_day_id) ?? '') === 'cardio'
        || logs.some(log => performedWorkoutTypes(log, true).includes('cardio')
          || (hasPerformedWorkoutFacts(log) && isConditioningFocusT25(log.exercise_name))))
    record(s.date, sessionMinutes(s, logs), vigorous)
    const linked = linkedBySession.get(s.id)
    // Count time outside the app clock once, whether the Watch ran continuously or restarted.
    if (linked) {
      const span = ownTime(s)
      const stale = !!span && span.end - span.start > 6 * 3_600_000
      const { parts: shares, mirrors } = recordingCoverage(linked, span, !stale)
      let minutes = 0, fallback = 0
      for (const row of linked) {
        const share = shares.get(row.id)
        if (!share) continue
        // An abandoned app timer uses the Watch copy as its duration, at the app workout's intensity.
        if (stale && mirrors.has(row.id)) {
          const performed = (modes ??= workoutModes(data, ownerID)).get(s.id)
          const mode = recordingMode(row)
          if (mode && (!performed?.size || performed.has(mode))) {
            fallback += row.duration_min * share
            continue
          }
        }
        minutes += measuredMinutes(row) * share
        if (!stale && mirrors.has(row.id)) continue
        creditImport(s.date, row, share)
      }
      record(s.date, fallback, vigorous)
      record(s.date, minutes, false)
    }
  }
  for (const imp of importedActivities) record(imp.date, measuredMinutes(imp), false)
  const watchSteps = new Map<string, number>()
  if (data.settings?.user_id === ownerID) {
    for (const day of normalizeWatchActivityHistory(data.settings.addons?.watch_activity_history)) {
      watchSteps.set(day.date, Math.max(watchSteps.get(day.date) ?? 0, day.steps))
      record(day.date, day.exercise_minutes, false)
    }
  }
  for (const m of healthMetrics) {
    if (m.vo2max != null) getDay(m.date).vo2 = m.vo2max
  }
  for (const checkin of data.settings?.addons?.recovery_history ?? []) {
    const score = checkin.source === 'apple' ? checkin.sleep_score : checkin.recovery_pct
    if (score == null || !Number.isFinite(score)) continue
    const day = getDay(checkin.date)
    day.recoveryScore = Math.max(0, Math.min(100, score))
    day.recoverySource = checkin.source
  }
  for (const rhythm of Object.values(normalizeMealRhythmHistory(data.settings?.addons?.meal_rhythm_history))) {
    if (!rhythm.finalized || rhythm.date > throughDate) continue
    const day = getDay(rhythm.date)
    day.mealRhythmScore = rhythm.rhythm_score
    day.mealRhythmVerdict = rhythm.verdict
  }

  let start = profile.baseline_date
  if (allocated) {
    for (const [date, day] of activity) {
      if (date < start && date <= throughDate && day.types.length && isIsoDate(date)) start = date
    }
  }
  // A baseline the server stamped with tomorrow's UTC date still starts today.
  if (start > throughDate) start = throughDate
  const total = differenceInCalendarDays(
    new Date(throughDate + 'T12:00:00'),
    new Date(start + 'T12:00:00'),
  )
  if (total < 0) return { snapshots: [], synergies: [], firstObserved: {}, hydrationDays: {} }

  /* Streak per date (consecutive days with a completed APEX session) */
  let streak = 0
  for (let i = 0; i <= total; i++) {
    const date = addDaysIso(start, i)
    const a = activity.get(date)
    if (a && a.types.length > 0) streak += 1
    else streak = 0
    if (a) a.streak = streak
  }

  const snapshots: RpgSnapshot[] = []
  const synergies: SynergyEvent[] = []
  let s: StatBlock = baselineForProfile(profile)
  const firstObserved: EngineResult['firstObserved'] = {}
  const hydrationDays: Record<string, boolean> = {}
  function observe(key: keyof StatBlock, day: string) { firstObserved[key] ??= day }
  if (authored || allocated) for (const key of Object.keys(s) as (keyof StatBlock)[]) observe(key, start)
  let lastLegsOffset = -99 // day index of the last completed leg session
  const habitDays: HabitDay[] = []
  // Answers given while joining are already in the chosen starting points. Their UTC stamp is
  // at most one day past the baseline in every time zone, so this rule gives the same answer
  // wherever the history is replayed.
  const joinedBy = allocated
    ? new Date(Date.parse(`${profile.baseline_date}T12:00:00Z`) + 86_400_000).toISOString().slice(0, 10)
    : undefined
  const calibrationTimeline = capacityCalibrationTimeline(data, start, throughDate, joinedBy)
  const creditedSelfChecks = new Map<CapacityCalibrationMetric, number>()
  const atBaseline = applyCapacityCalibration(s, calibrationTimeline.beforeBaseline, firstObserved, creditedSelfChecks)
  for (const metric of atBaseline) observe(calibratedStat[metric], start)

  /* --- pre-baseline Apple Health history informs the starting point. The 6b
     calibration stays the anchor; measured reality corrects it, and history
     from before the app never decays anything. --- */
  const preVo2 = healthMetrics
    .filter((m) => m.vo2max != null && m.date < start)
    .sort((a, b) => a.date.localeCompare(b.date))
    .pop()
  if (!allocated && preVo2?.vo2max != null) {
    observe('endurance', start)
    const anchor = vo2ToStat(preVo2.vo2max)
    s.endurance += (anchor - s.endurance) * 0.5
    synergies.push({
      date: start,
      kind: 'vo2_anchor',
      label: `Baseline calibrated: VO2max ${preVo2.vo2max.toFixed(1)} from your watch pulled Endurance toward ${anchor.toFixed(0)}`,
    })
  }
  const preWindowStart = addDaysIso(start, -60)
  const preCounts = { strength: 0, endurance: 0, mobility: 0 }
  for (const imp of importedActivities) {
    if (!allocated && imp.date >= preWindowStart && imp.date < start && (authored || imp.kind !== 'strength')) preCounts[imp.kind] += 1
  }
  if (preCounts.strength > 0) observe('strength_upper', start)
  if (preCounts.endurance > 0) observe('endurance', start)
  if (preCounts.mobility > 0) observe('flexibility', start)
  if (preCounts.strength + preCounts.endurance + preCounts.mobility > 0) {
    s.strength_upper += Math.min(6, preCounts.strength * 0.5)
    s.endurance += Math.min(6, preCounts.endurance * 0.5)
    s.flexibility += Math.min(6, preCounts.mobility * 0.5)
    synergies.push({
      date: start,
      kind: 'import_feed',
      label: `Baseline credit: ${preCounts.strength + preCounts.endurance + preCounts.mobility} Apple Health workouts in the 60 days before APEX`,
    })
  }
  s = {
    health: clamp(s.health), joint: clamp(s.joint), flexibility: clamp(s.flexibility),
    endurance: clamp(s.endurance), strength_upper: clamp(s.strength_upper), strength_lower: clamp(s.strength_lower),
    strength_core: (clamp(s.strength_upper) + clamp(s.strength_lower)) / 2,
  }

  for (let i = 0; i <= total; i++) {
    const date = addDaysIso(start, i)
    const a = activity.get(date)
    const streakMult = 1 + Math.min(a?.streak ?? 0, 30) * 0.005
    const current = rulesApply(date)

    {
      if (authored && i > 0) {
        /* Age drag on the physical stats, every single day */
        s.endurance -= AGE_DRAG_PER_DAY
        s.flexibility -= AGE_DRAG_PER_DAY
        s.strength_upper -= AGE_DRAG_PER_DAY
        s.strength_lower -= AGE_DRAG_PER_DAY
        if (current) s.strength_core -= AGE_DRAG_PER_DAY
      }

      const fed = {
        endurance: false, flexibility: false, upper: false, lower: false,
        joint: false, health: false, core: false,
      }

      const calibrated = applyCapacityCalibration(
        s,
        calibrationTimeline.byDate.get(date) ?? [],
        firstObserved,
        creditedSelfChecks,
      )
      fed.endurance = calibrated.has('cardiorespiratory')
      fed.flexibility = calibrated.has('flexibility')
      fed.upper = calibrated.has('upper_strength')
      fed.lower = calibrated.has('lower_strength')

      let fuelled = false
      let strengthDay = false
      let coreShare = 0
      if (a) {
        const missed = skippedDomains.get(date)
        if (missed && !uncertainWorkoutDates.has(date)) {
          // Skips come from programme-day labels, which never carry core or balance.
          const stats: Record<PerformedWorkoutType, keyof StatBlock> = {
            upper: 'strength_upper', legs_a: 'strength_lower', cardio: 'endurance', mobility: 'flexibility',
            core: 'strength_core', balance: 'joint',
          }
          for (const domain of missed) {
            const covered = a.types.some(entry => workoutActivityDomain(entry.type) === domain)
              || (domain === 'cardio' ? a.importEnduranceMin > 0 : domain === 'mobility' ? a.importMobilityMin > 0 : a.importStrengthMin > 0)
            if (!covered) {
              s[stats[domain]] -= 1
              synergies.push({ date, kind: 'skipped_session', label: 'Explicitly skipped workout: −1 training point' })
            }
          }
        }
        /* --- the brain: nutrition context for this training day --- */
        const dayTargets = targetsOn(date)
        const proteinHit = dayTargets != null
          && a.protein != null
          && Number.isFinite(a.protein)
          && a.protein >= dayTargets.protein_g * 0.95
        const deepDeficit = dayTargets != null
          && date < throughDate
          && (a.mealRhythmVerdict === 'complete_on_time' || a.mealRhythmVerdict === 'complete_irregular')
          && a.kcal != null
          && Number.isFinite(a.kcal)
          && a.kcal < dayTargets.kcal * 0.85
        const ledger = resolveHydrationDay({ ownerID, date, events: waterLedger.get(date) ?? [], legacyDrinkLiters: a.waterL ?? 0 })
        const totalML = ledger.drinkML + Math.max(ledger.foodML, context.foodWaterML?.[date] ?? 0)
        const hydrated = totalML > 0 && totalML >= waterGoal(date, throughDate, context.localHour ?? 0).targetML
        if (totalML > 0) hydrationDays[date] = hydrated
        const hasStrengthSession = a.types.some(
          (t) => !t.recovery && (UPPER_TYPES.includes(t.type) || LOWER_TYPES.includes(t.type) || t.type === 'core'),
        )
        fuelled = proteinHit || hydrated
        strengthDay = hasStrengthSession
        let strengthMult = 1
        if (hasStrengthSession && proteinHit) {
          strengthMult *= 1.15
          synergies.push({ date, kind: 'protein_strength', label: 'Protein target hit on a strength day. Strength XP +15%' })
        }
        if (hasStrengthSession && deepDeficit) {
          strengthMult *= 0.85
          synergies.push({ date, kind: 'deficit_strength', label: 'Deep calorie deficit under a strength session. XP tempered -15%, recovery costs energy' })
        }

        let deloadBanked = false
        for (const t of a.types) {
          const q = Math.max(0, Math.min(1, t.quality)) * streakMult
          if (t.recovery) {
            s.joint += 1.8 * q * headroom(s.joint)
            fed.joint = true
            continue
          }
          if (t.deload && !deloadBanked) {
            deloadBanked = true
            s.joint += 2.5 * q * headroom(s.joint)
            fed.joint = true
            synergies.push({ date, kind: 'deload_honored', label: 'Deload honored. Joint Health banked the recovery' })
          }
          if (t.type === 't25' || t.type === 'cardio') {
            let m = 1
            if (hydrated && t.type === 't25') {
              m = 1.1
              synergies.push({ date, kind: 'hydration_endurance', label: 'Hydration at target fueled the T25 engine. Endurance XP +10%' })
            }
            s.endurance += 3.2 * m * q * headroom(s.endurance)
            fed.endurance = true
          } else if (FLEX_TYPES.includes(t.type)) {
            let jm = 1
            if (i - lastLegsOffset <= 2) {
              jm = 1.25
              synergies.push({ date, kind: 'mobility_after_legs', label: 'Mobility within 48 h of a leg day. Joint synergy bonus +25%' })
            }
            s.flexibility += 2.8 * q * headroom(s.flexibility)
            s.joint += 1.4 * jm * q * headroom(s.joint)
            fed.flexibility = true
            fed.joint = true
          } else if (LOWER_TYPES.includes(t.type)) {
            const boost = authored && s.strength_lower < s.strength_upper - CONVERGENCE_GAP ? LEG_XP_BOOST : 1
            s.strength_lower += 2.6 * boost * strengthMult * q * headroom(s.strength_lower)
            fed.lower = true
            lastLegsOffset = i
          } else if (UPPER_TYPES.includes(t.type)) {
            s.strength_upper += 2.0 * strengthMult * q * headroom(s.strength_upper)
            fed.upper = true
          } else if (t.type === 'core') {
            s.strength_core += 2.0 * strengthMult * q * headroom(s.strength_core)
            fed.core = true
          } else if (t.type === 'balance') {
            // The joint half of a mobility credit.
            s.joint += 1.4 * q * headroom(s.joint)
            fed.joint = true
          }
        }
        // Without a trunk movement, braced work earns a quarter of Core's gain for one movement, half for more.
        if (current && !fed.core && a.braced.size) {
          coreShare = a.braced.size > 1 ? 0.5 : 0.25
          const q = Math.max(0, Math.min(1, Math.max(...a.braced.values()))) * streakMult
          s.strength_core += 2.0 * strengthMult * coreShare * q * headroom(s.strength_core)
          observe('strength_core', date)
        }

        /* --- Apple Health imports feed stats at reduced credit --- */
        if (a.importEnduranceMin >= 8 && !fed.endurance) {
          const scale = Math.min(1.3, a.importEnduranceMin / 30)
          s.endurance += 3.2 * IMPORT_CREDIT * scale * headroom(s.endurance)
          fed.endurance = true
          synergies.push({ date, kind: 'import_feed', label: `Wearable cardio (${a.importEnduranceMin} min) fed Endurance` })
        }
        if (authored && a.importStrengthMin >= 8 && !fed.upper) {
          const scale = Math.min(1.3, a.importStrengthMin / 35)
          s.strength_upper += 2.0 * IMPORT_CREDIT * scale * headroom(s.strength_upper)
          fed.upper = true
          synergies.push({ date, kind: 'import_feed', label: `Wearable strength work (${a.importStrengthMin} min) fed Strength` })
        }
        if (a.importMobilityMin >= 8 && !fed.flexibility) {
          s.flexibility += 2.8 * IMPORT_CREDIT * headroom(s.flexibility)
          fed.flexibility = true
          synergies.push({ date, kind: 'import_feed', label: `Imported mobility session (${a.importMobilityMin} min) fed Flexibility` })
        }

        s.strength_upper += a.overloadUpper * 0.7 * headroom(s.strength_upper)
        s.strength_lower += a.overloadLower * 0.7 * (authored ? LEG_XP_BOOST : 1) * headroom(s.strength_lower)
        s.joint -= Math.min(a.overrides, 2) * 1.5

        /* Health feeds on behavior: hydration and the calorie/protein window */
        let healthFed = false
        if (hydrated) {
          s.health += 1.2 * streakMult * headroom(s.health)
          healthFed = true
        }
        if (
          dayTargets != null &&
          a.kcal != null && a.protein != null &&
          Number.isFinite(a.kcal) && Number.isFinite(a.protein) &&
          Math.abs(a.kcal - dayTargets.kcal) <= dayTargets.kcal * 0.1 &&
          a.protein >= dayTargets.protein_g * 0.95
        ) {
          s.health += 1.4 * streakMult * headroom(s.health)
          healthFed = true
        }
        /* Recovery check-ins are a source-aware positive context signal.
           Strong or normal mornings can feed a small amount of Health XP;
           low values inform guidance but never punish the Avatar. */
        if (a.recoveryScore != null && a.recoverySource != null) {
          const strongThreshold = a.recoverySource === 'apple' ? 81 : 67
          const normalThreshold = a.recoverySource === 'apple' ? 61 : 34
          if (a.recoveryScore >= strongThreshold) {
            s.health += 0.8 * headroom(s.health)
            healthFed = true
            synergies.push({
              date,
              kind: 'recovery_signal',
              label: `${a.recoverySource === 'apple' ? 'Apple Sleep Score' : 'Recovery score'} ${Math.round(a.recoveryScore)} supported the planned training day`,
            })
          } else if (a.recoveryScore >= normalThreshold) {
            s.health += 0.35 * headroom(s.health)
            healthFed = true
          }
        }
        // Only completed meal logs establish timing. Unlogged meals are unknown.
        if (a.mealRhythmScore != null && a.mealRhythmVerdict != null) {
          if (a.mealRhythmVerdict === 'complete_on_time') {
            s.health += 0.7 * headroom(s.health)
            healthFed = true
            synergies.push({
              date,
              kind: 'meal_rhythm',
              label: `Meal schedule completed with a ${a.mealRhythmScore}/100 rhythm signal. Health consistency gained context`,
            })
          } else if (a.mealRhythmVerdict === 'complete_irregular') {
            s.health -= 0.15
            healthFed = true
            synergies.push({
              date,
              kind: 'meal_rhythm',
              label: `All planned meals were logged, but their timing rhythm was ${a.mealRhythmScore}/100`,
            })
          }
        }
        fed.health = healthFed

        /* --- measured VO2max anchors Endurance to reality --- */
        if (a.vo2 != null) {
          const anchor = vo2ToStat(a.vo2)
          s.endurance += (anchor - s.endurance) * 0.5
          fed.endurance = true
          synergies.push({ date, kind: 'vo2_anchor', label: `VO2max measured at ${a.vo2.toFixed(1)}. Endurance anchored toward ${anchor.toFixed(0)}` })
        }
      }

      /* Health follows the week from the rules day: every day, rest days too, by the habit of the last seven */
      let weekShare = 0
      if (current) {
        const minutes = dayMinutes.get(date) ?? 0
        habitDays.push({
          minutes,
          active: !!a?.types.length || minutes >= 10 || (watchSteps.get(date) ?? 0) >= 7_500,
          strength: strengthDay || (a?.importStrengthMin ?? 0) >= 10,
          fuelled,
          rested: a?.recoveryScore != null && a.recoverySource != null
            ? a.recoveryScore >= (a.recoverySource === 'apple' ? 61 : 34) : null,
        })
        const { w, r } = weeklyHabit(habitDays.slice(-7))
        weekShare = w
        if (w > 0) {
          s.health += w * r * headroom(s.health)
          observe('health', date)
        }
      }
      if (fed.health) observe('health', date)
      if (fed.joint) observe('joint', date)
      if (fed.endurance) observe('endurance', date)
      if (fed.flexibility) observe('flexibility', date)
      if (fed.upper) observe('strength_upper', date)
      if (fed.lower) observe('strength_lower', date)
      if (fed.core) observe('strength_core', date)
      if (authored && i > 0) {
        if (!fed.endurance) s.endurance = decay(s.endurance, FLOORS.endurance, HALF_LIFE.endurance)
        if (!fed.flexibility) s.flexibility = decay(s.flexibility, FLOORS.flexibility, HALF_LIFE.flexibility)
        if (!fed.upper) s.strength_upper = decay(s.strength_upper, FLOORS.strength_upper, HALF_LIFE.strength_upper)
        if (!fed.lower) s.strength_lower = decay(s.strength_lower, FLOORS.strength_lower, HALF_LIFE.strength_lower)
        if (!fed.joint) s.joint = decay(s.joint, FLOORS.joint, HALF_LIFE.joint)
        if (!fed.health) {
          // The week keeps its share of what decay would take, so a full week holds Health.
          const decayed = decay(s.health, FLOORS.health, HALF_LIFE.health)
          s.health = decayed + (s.health - decayed) * Math.min(1, weekShare)
        }
        if (current && !fed.core) {
          // Braced work keeps its share of what decay would take.
          const decayed = decay(s.strength_core, FLOORS.strength_core, HALF_LIFE.strength_core)
          s.strength_core = decayed + (s.strength_core - decayed) * coreShare
        }
      }

      if (authored && healthCalibration?.source === 'manual' && healthCalibration.date === date
        && Number.isFinite(healthCalibration.score) && healthCalibration.score >= 0 && healthCalibration.score <= 100) {
        s.health = healthCalibration.score
        for (const key of ['joint', 'flexibility', 'endurance'] as const) {
          const value = healthCalibration.scores?.[key]
          if (typeof value === 'number' && Number.isFinite(value) && value >= 0 && value <= 100) s[key] = value
        }
        synergies.push({ date, kind: 'manual_health_calibration', label: healthCalibration.scores
          ? 'Avatar scores manually calibrated' : 'Health score manually calibrated' })
      }
      s = {
        health: clamp(s.health),
        joint: clamp(s.joint),
        flexibility: clamp(s.flexibility),
        endurance: clamp(s.endurance),
        strength_upper: clamp(s.strength_upper),
        strength_lower: clamp(s.strength_lower),
        strength_core: clamp(s.strength_core),
      }
      // Before the rules day Core has no state of its own.
      if (!current) s.strength_core = (s.strength_upper + s.strength_lower) / 2
    }

    snapshots.push({
      id: `snap-${date}`,
      user_id: profile.user_id,
      date,
      overall: round1(overallOf(s, current)),
      health: round1(s.health),
      joint: round1(s.joint),
      flexibility: round1(s.flexibility),
      endurance: round1(s.endurance),
      strength: round1(strengthOf(s, current)),
      strength_upper: round1(s.strength_upper),
      strength_lower: round1(s.strength_lower),
      strength_core: round1(s.strength_core),
    })
  }
  return { snapshots, synergies, firstObserved, hydrationDays }
}

/** A numeric snapshot on the wire requires evidence for each component. */
export function publishableSnapshots(result: EngineResult): RpgSnapshot[] {
  const first = Object.entries(result.firstObserved).filter(([key]) => key !== 'strength_core').map(([, day]) => day).sort()
  return first.length === 6 ? result.snapshots.filter(row => row.date >= first[5]) : []
}

/** Core reads as the mean of Upper and Lower until trunk work feeds it. */
export function observedDomainScores(result: EngineResult): Partial<StatBlock> {
  const latest = result.snapshots.at(-1)
  if (!latest) return {}
  const keys = new Set(Object.keys(result.firstObserved))
  if (keys.has('strength_upper') && keys.has('strength_lower')) keys.add('strength_core')
  return Object.fromEntries([...keys].map(key => [key, latest[key as keyof StatBlock]]))
}

/** The stored row and its verified copy keep the nine legacy values; Core stays on the device. */
export function avatarPublicationPayload(raw: RpgSnapshot, latest: RpgSnapshot | undefined) {
  const nine = ({ strength_core: _core, id: _id, ...row }: RpgSnapshot) => row
  const { user_id: _owner, ...verified } = latest ? nine(latest) : { user_id: '' }
  return { ...nine(raw), id: rpgSnapshotId(raw.date, raw.user_id), verified_avatar: latest ? verified : null }
}

/** The day the current rules shipped. No account is scored by them before it. */
const RULES_FLOOR = '2026-12-11'

/** A new account starts the current rules on its start date; an account with history starts tomorrow, so an update moves nothing. */
export function firstRulesDay(baselineDate: string, today: string): string {
  const day = baselineDate >= today ? baselineDate : addDaysIso(today, 1)
  return day < RULES_FLOOR ? RULES_FLOOR : day
}

export function earliestRulesDay(...days: Array<string | null | undefined>): string | null {
  const day = days.filter((day): day is string => day != null && isIsoDate(day)).sort()[0]
  return day == null ? null : day < RULES_FLOOR ? RULES_FLOOR : day
}

/** The day this device scores by: the earliest it kept or the server holds, else the first. Two time zones can be more
    than a day apart (an update in New Zealand, then Hawaii the same day), so a day up to two days after today stands. A
    later one came from a clock set ahead, so it is chosen again; the server's earliest day then wins as for any other. */
export function keptRulesDay(kept: Array<string | null | undefined>, baselineDate: string, today: string): string {
  const latest = addDaysIso(today, 2)
  return earliestRulesDay(...kept.filter(day => day != null && day <= latest)) ?? firstRulesDay(baselineDate, today)
}

/** The server's answer to this device's write wins, later or earlier, so every device scores the account alike. */
export function reconcileRulesDay(local: string, saved: string | null): string {
  return earliestRulesDay(saved) ?? local
}

/** Records the rules day on the account and returns the day the server keeps, or null while it cannot. Never throws. */
export async function saveRemoteRulesDay(client: SupabaseClient, owner: string, day: string): Promise<string | null> {
  try {
    const { data, error } = await client.from('settings').update({ avatar_rules_from: day })
      .eq('user_id', owner).select('avatar_rules_from')
    const saved = error ? null : (data as Array<{ avatar_rules_from?: unknown }> | null)?.[0]?.avatar_rules_from
    return typeof saved === 'string' && isIsoDate(saved) ? saved : null
  } catch {
    return null
  }
}

/* Back-compat wrapper */
export function computeSnapshots(data: AppData, throughDate: string): RpgSnapshot[] {
  return computeEngine(data, throughDate).snapshots
}

function round1(v: number): number {
  return Math.round(v * 10) / 10
}

function addDaysIso(startIso: string, days: number): string {
  const d = new Date(`${startIso}T12:00:00Z`)
  d.setUTCDate(d.getUTCDate() + days)
  return d.toISOString().slice(0, 10)
}

/* ---------------- Recommendation engine ---------------- */

export interface StatAdvice {
  stat: string
  statKey: 'endurance' | 'flexibility' | 'strength_lower' | 'strength_upper' | 'joint' | 'health' | 'recovery'
  headline: string
  detail: string
  prescription: string
  dayType: DayType | null
  severity: number
}

export function whatYourBodyNeeds(data: AppData, snapshots: RpgSnapshot[]): StatAdvice[] {
  const ownerID = data.profile?.user_id
  if (!ownerID) return []
  const ownedSnapshots = snapshots.filter((row) => row.user_id === ownerID)
  if (ownedSnapshots.length === 0) return []
  const now = ownedSnapshots[ownedSnapshots.length - 1]
  const persona = bespokePersonaFor(data.profile)
  const twoWeeksAgo = ownedSnapshots[Math.max(0, ownedSnapshots.length - 15)]
  const programDays = data.program_days.filter((row) => row.user_id === ownerID)
  const workoutSessions = withoutReplays(data.workout_sessions.filter((row) => row.user_id === ownerID))
  const healthMetrics = data.health_metrics.filter((row) => row.user_id === ownerID)

  const dayTypeById = new Map(programDays.map((d) => [d.id, d.day_type]))
  const lastFed: Record<string, string | null> = { endurance: null, flexibility: null, lower: null, upper: null }
  for (const s of workoutSessions) {
    if (!s.completed) continue
    const type = dayTypeById.get(s.program_day_id)
    if (!type) continue
    const key =
      type === 't25' ? 'endurance'
      : FLEX_TYPES.includes(type) ? 'flexibility'
      : LOWER_TYPES.includes(type) ? 'lower'
      : UPPER_TYPES.includes(type) ? 'upper'
      : null
    if (key && (!lastFed[key] || s.date > (lastFed[key] as string))) lastFed[key] = s.date
  }
  /* imported activities also count as feeding for advice purposes */
  for (const imp of signalBearingImportedActivitiesForOwner(data)) {
    const kind = healthWorkoutKind(imp)
    if (!kind) continue
    const key = kind === 'strength' ? 'upper' : kind === 'endurance' ? 'endurance' : 'flexibility'
    if (!lastFed[key] || imp.date > (lastFed[key] as string)) lastFed[key] = imp.date
  }

  const today = ownedSnapshots[ownedSnapshots.length - 1].date
  const daysSince = (d: string | null): number | null =>
    d == null ? null : differenceInCalendarDays(new Date(today + 'T12:00:00'), new Date(d + 'T12:00:00'))
  const starving = (d: number | null, limit: number): boolean => d == null || d > limit
  const starveScore = (d: number | null): number => (d ?? 20)

  const advices: StatAdvice[] = []
  const trend = (a: number, b: number): number => a - b

  /* Recovery flag from resting heart rate (Apple Health) */
  const rhr = healthMetrics
    .filter((m) => m.resting_hr != null)
    .sort((a, b) => a.date.localeCompare(b.date))
  if (rhr.length >= 10) {
    const recent = rhr.slice(-7)
    const base = rhr.slice(-37, -7)
    if (recent.length >= 3 && base.length >= 10) {
      const avg = (arr: typeof rhr): number => arr.reduce((s2, m) => s2 + (m.resting_hr ?? 0), 0) / arr.length
      const delta = avg(recent) - avg(base)
      if (delta >= 4) {
        advices.push({
          stat: 'Recovery',
          statKey: 'recovery',
          headline: `Resting heart rate up ${delta.toFixed(0)} bpm this week`,
          detail: 'An elevated resting pulse against your own baseline usually means accumulated fatigue, poor sleep or illness brewing.',
          prescription: 'Favor mobility and sleep for 2-3 days. Keep loads honest, skip PR attempts.',
          dayType: 'mobility',
          severity: delta,
        })
      }
    }
  }

  const endTrend = trend(now.endurance, twoWeeksAgo.endurance)
  const endStarve = daysSince(lastFed.endurance)
  if (endTrend < -1 || starving(endStarve, 7)) {
    advices.push({
      stat: 'Endurance & VO2max',
      statKey: 'endurance',
      headline:
        endTrend < -1
          ? `Endurance down ${Math.abs(endTrend).toFixed(1)} points in 2 weeks`
          : endStarve == null
            ? 'No cardio logged yet'
            : `No cardio in ${endStarve} days`,
      detail: 'Aerobic adaptations fade fastest, on a half-life of roughly 12 days without a stimulus.',
      prescription: persona === 'matthew'
        ? 'Use Tuesday’s controlled SkiErg intervals or Saturday’s team challenge to restore the trend.'
        : persona === 'june'
          ? 'Use a brisk recovery walk or a short, tolerable conditioning block without stealing from glute recovery.'
          : persona
            ? 'One FocusT25 session restores the trend. Saturday is the slot.'
            : 'One conditioning session this week restores the trend.',
      dayType: 't25',
      severity: Math.abs(Math.min(endTrend, 0)) + starveScore(endStarve) / 6,
    })
  }
  const flexTrend = trend(now.flexibility, twoWeeksAgo.flexibility)
  const flexStarve = daysSince(lastFed.flexibility)
  if (flexTrend < -1 || starving(flexStarve, 6)) {
    advices.push({
      stat: 'Body Flexibility',
      statKey: 'flexibility',
      headline:
        flexTrend < -1
          ? `Flexibility down ${Math.abs(flexTrend).toFixed(1)} points over 2 weeks`
          : flexStarve == null
            ? 'No mobility work logged yet'
            : `${flexStarve} days since mobility work`,
      detail: persona === 'june'
        ? 'Tissue adapts to frequency, and massage work adds repeated loading that makes Thursday’s corrective reset valuable.'
        : 'Tissue adapts to frequency. Missing the weekly mobility reset shows up within a week.',
      prescription: 'Two 10-minute sessions this week restore the trend.',
      dayType: 'mobility',
      severity: Math.abs(Math.min(flexTrend, 0)) + starveScore(flexStarve) / 5,
    })
  }
  if (now.strength_lower < now.strength_upper - CONVERGENCE_GAP) {
    advices.push({
      stat: 'Strength, lower',
      statKey: 'strength_lower',
      headline: `Strength-Lower is your lagging stat (${now.strength_lower.toFixed(0)} vs ${now.strength_upper.toFixed(0)} upper)`,
      detail: 'Leg XP is boosted 1.25x until the sub-bars converge. Keep lower-body work present without forcing fatigue.',
      prescription: persona === 'matthew'
        ? 'Protect Monday’s weighted squats and Friday’s split squats while keeping every rep clean.'
        : persona
          ? 'Protect Monday and Friday so the lower body can close the gap.'
          : 'Keep your lower-body sessions so the lower body can close the gap.',
      dayType: 'legs_a',
      severity: (now.strength_upper - now.strength_lower) / 4 + (starving(daysSince(lastFed.lower), 5) ? 2 : 0),
    })
  }
  const jointTrend = trend(now.joint, twoWeeksAgo.joint)
  if (jointTrend < -1.5) {
    advices.push({
      stat: 'Joint Health Balance',
      statKey: 'joint',
      headline: `Joint Health down ${Math.abs(jointTrend).toFixed(1)} points`,
      detail: 'Guardian overrides, skipped deloads and missed mobility all land here. Tendons remodel on a weeks-to-months timescale.',
      prescription: 'Take the next deload seriously and keep face pulls honest.',
      dayType: 'mobility',
      severity: Math.abs(jointTrend),
    })
  }
  const healthTrend = trend(now.health, twoWeeksAgo.health)
  if (healthTrend < -1.5) {
    advices.push({
      stat: 'Health',
      statKey: 'health',
      headline: `Health slipping, ${Math.abs(healthTrend).toFixed(1)} points in 2 weeks`,
      detail: 'Meeting your water goal and recording enough calories and protein feed this stat. So does your week. Aim for three active days, 150 active minutes and two strength days in the last seven days. Health grows faster when sleep and meals back up the training.',
      prescription: 'Tonight: log the day and drink up. 20 seconds.',
      dayType: null,
      severity: Math.abs(healthTrend),
    })
  }
  const upperStarve = daysSince(lastFed.upper)
  if (starving(upperStarve, 6)) {
    advices.push({
      stat: 'Strength, upper',
      statKey: 'strength_upper',
      headline:
        upperStarve == null
          ? 'No push or pull day logged yet'
          : `${upperStarve} days since a push or pull day`,
      detail: 'Strength persists longest, but it is not immortal. Half-life sits around a month.',
      prescription: 'Any push or pull session this week holds the line.',
      dayType: 'push',
      severity: starveScore(upperStarve) / 4,
    })
  }
  return advices.sort((a, b) => b.severity - a.severity).slice(0, 3)
}

/* ---------------- Written whole-body assessment ---------------- */

export interface BodyAssessment {
  title: string
  summary: string
  confidence: 'Building signal' | 'Moderate signal' | 'Strong signal'
  strengths: string[]
  priorities: string[]
}

type AssessmentStat = 'health' | 'joint' | 'flexibility' | 'endurance' | 'strength'

const ASSESSMENT_LABELS: Record<AssessmentStat, string> = {
  health: 'Health',
  joint: 'Joint health',
  flexibility: 'Flexibility',
  endurance: 'Endurance',
  strength: 'Strength',
}

const LOW_STAT_ACTION: Record<AssessmentStat, string> = {
  health: 'Make hydration, protein and a complete evening log the daily floor; those are the fastest controllable inputs to your Health score.',
  joint: 'Keep the next deload and mobility block intact, and avoid load jumps that require Guardian overrides.',
  flexibility: 'Add two short mobility exposures this week, especially after long work blocks or repetitive positions.',
  endurance: 'Restore one focused cardio session this week and arrive hydrated; endurance is the quickest quality to detrain.',
  strength: 'Protect the next two strength sessions and progress only when the logged reps and RIR support it.',
}

export function assessBodyState(data: AppData, snapshots: RpgSnapshot[], hydrationDays: Readonly<Record<string, boolean>> = {}): BodyAssessment | null {
  const profile = data.profile
  const ownedSnapshots = profile
    ? snapshots.filter((row) => row.user_id === profile.user_id)
    : []
  const now = ownedSnapshots[ownedSnapshots.length - 1]
  if (!profile || !now) return null

  const before = ownedSnapshots[Math.max(0, ownedSnapshots.length - 15)] ?? now
  const overallDelta = now.overall - before.overall
  const stats = (Object.keys(ASSESSMENT_LABELS) as AssessmentStat[])
    .map((key) => ({ key, label: ASSESSMENT_LABELS[key], value: now[key] }))
    .sort((a, b) => b.value - a.value)
  const strongest = stats[0]
  const weakest = stats[stats.length - 1]
  const spread = strongest.value - weakest.value

  const recentStart = addDaysIso(now.date, -13)
  const recentLogs = data.daily_logs.filter(
    (log) => log.user_id === profile.user_id && log.date >= recentStart && log.date <= now.date,
  )
  const recentSessions = finishedWorkouts(profile.user_id, data.workout_sessions).filter(
    (session) => session.date >= recentStart
      && session.date <= now.date,
  )
  const evidenceDays = new Set<string>()
  for (const log of recentLogs) evidenceDays.add(log.date)
  for (const session of recentSessions) evidenceDays.add(session.date)
  for (const metric of data.health_metrics) {
    if (
      metric.user_id === profile.user_id
      && metric.date >= recentStart
      && metric.date <= now.date
    ) evidenceDays.add(metric.date)
  }
  for (const activity of signalBearingImportedActivitiesForOwner(data)) {
    if (activity.date >= recentStart && activity.date <= now.date) evidenceDays.add(activity.date)
  }
  const confidence: BodyAssessment['confidence'] =
    evidenceDays.size >= 10 ? 'Strong signal' : evidenceDays.size >= 5 ? 'Moderate signal' : 'Building signal'

  const trendSentence =
    overallDelta > 0.4
      ? `Your Overall score has risen ${overallDelta.toFixed(1)} points over the comparison window, so the current direction is productive.`
      : overallDelta < -0.4
        ? `Your Overall score has fallen ${Math.abs(overallDelta).toFixed(1)} points over the comparison window, which points to an underfed training or recovery input.`
        : 'Your Overall score is broadly stable, so the next improvement will come from consistently feeding the weakest quality.'
  const balanceSentence =
    spread <= 8
      ? 'The profile is relatively balanced, with no single quality dramatically behind the rest.'
      : `${weakest.label} is the clearest limiter at ${weakest.value.toFixed(0)}, while ${strongest.label} currently leads at ${strongest.value.toFixed(0)}.`

  const title =
    now.overall >= 75
      ? 'Strong foundation. Refine the weak link'
      : now.overall >= 60
        ? 'Solid base with a clear next unlock'
        : now.overall >= 45
          ? 'Rebuilding phase. Consistency will compound quickly'
          : 'Foundation phase. Make the basics repeatable'

  const strengths: string[] = [
    `${strongest.label} is your strongest current signal at ${strongest.value.toFixed(0)}.`,
  ]
  if (overallDelta > 0.4) strengths.push(`Momentum is positive: Overall +${overallDelta.toFixed(1)}.`)
  if (recentSessions.length > 0) {
    strengths.push(`${recentSessions.length} planned session${recentSessions.length === 1 ? '' : 's'} completed in the last 14 days.`)
  }

  const targets = computeTargets(profile, nutritionPlanContext(data.settings?.addons.training_induction ?? data.settings?.addons.training_induction_baseline))
  const canScoreNutrition = hasScorableNutritionTargets(targets)
  const loggedProteinDays = recentLogs.filter((log) => log.protein_g != null)
  const proteinHitRate = !canScoreNutrition || loggedProteinDays.length === 0
    ? null
    : loggedProteinDays.filter((log) => (log.protein_g ?? 0) >= targets.protein_g * 0.95).length / loggedProteinDays.length
  const hydratedDays = Object.entries(hydrationDays).filter(([date]) => date >= recentStart && date <= now.date)
  const hydrationHitRate = hydratedDays.length
    ? hydratedDays.filter(([, reached]) => reached).length / hydratedDays.length : null
  if (proteinHitRate != null && proteinHitRate >= 0.7) strengths.push(`Protein was on target on ${Math.round(proteinHitRate * 100)}% of logged days.`)
  if (hydrationHitRate != null && hydrationHitRate >= 0.7) strengths.push(`Hydration was on target on ${Math.round(hydrationHitRate * 100)}% of logged days.`)
  if (strengths.length < 2) {
    const runnerUp = stats[1]
    strengths.push(`${runnerUp.label} is the next strongest quality at ${runnerUp.value.toFixed(0)}, giving you a useful base to build from.`)
  }
  if (strengths.length < 3) {
    strengths.push(
      now.strength_upper > now.strength_lower + CONVERGENCE_GAP
        ? `Upper-body strength has retained a solid base at ${now.strength_upper.toFixed(0)} while the lower body catches up.`
        : 'Upper- and lower-body strength are close enough to progress as one balanced system.',
    )
  }

  const priorities: string[] = [LOW_STAT_ACTION[weakest.key]]
  if (now.strength_lower < now.strength_upper - CONVERGENCE_GAP) {
    priorities.push(`Close the upper/lower strength gap (${now.strength_upper.toFixed(0)} vs ${now.strength_lower.toFixed(0)}) by protecting both weekly lower-body exposures.`)
  }
  if (recentLogs.length < 5) {
    priorities.push('Log at least five of the next seven days; more intake and hydration evidence will make this assessment materially sharper.')
  } else if (hydrationHitRate != null && hydrationHitRate < 0.6) {
    priorities.push(`Hydration reached target on only ${Math.round(hydrationHitRate * 100)}% of logged days. Check the water goal shown for each day.`)
  } else if (proteinHitRate != null && proteinHitRate < 0.6) {
    priorities.push(`Protein reached target on only ${Math.round(proteinHitRate * 100)}% of logged days. Distribute it across the target-aligned meals.`)
  }
  if (priorities.length < 2) {
    priorities.push('Keep strength, cardio and mobility exposures present every week so one stat does not improve at the expense of another.')
  }

  return {
    title,
    summary: `${balanceSentence} ${trendSentence}`,
    confidence,
    strengths: strengths.slice(0, 3),
    priorities: priorities.slice(0, 3),
  }
}
