import { performedWorkoutDay } from '../lib/workoutTimingMetadata'
/*
 * Guided Workout Player, the friction killer. Runs the whole session as a
 * timeline: warmup, set, rest, log, done. Rep cadence with voice + ticks,
 * breathing rest ring, checkpoint scrubber, fused 2-tap logging, guardian.
 */
import { useCallback, useEffect, useMemo, useReducer, useRef, useState, type ReactNode } from 'react'
import { useNavigate, useParams, useSearchParams } from 'react-router-dom'
import { AnimatePresence, motion } from 'framer-motion'
import { ACCENTS, type Accent } from '../lib/theme'
import type { ImportedActivity, ProgramSlug, WorkoutLog } from '../lib/types'
import { useStore } from '../store/AppStore'
import { planForDate, type PlannedExercise } from '../lib/plan'
import {
  buildTimeline,
  canAdvanceRest,
  canJumpToCheckpoint,
  alternatingLeg,
  canAlternateSides,
  countedRep,
  countedRepsForSet,
  countedSetSeconds,
  isPassiveTimerBlock,
  plannedWorkoutDurationBreakdown,
  plannedSetCount,
  prefillSetReps,
  prefillSetWeight,
  reconcilePlayerElapsed,
  speechAnnouncementFallbackMs,
  timedSeconds,
  translatedNextLabel,
  usesAutomaticCadence,
  type Block,
} from '../lib/playerTimeline'
import { buildSessionRecords, guidedSessionId, restoredPlayerCompletedAt, serializeExerciseSets, type SetEntry } from '../lib/workoutSession'
import { defaultsRirToZero, descriptorForExercise, factsFromLog, isValidExerciseFacts, normalizeExerciseFacts, shortFacts } from '../lib/exerciseLogging'
import { lastTimeSets, steppedWeight, weightOfSet, type LastSets } from '../lib/lastTime'
import { guardianCheck, recommendLoad, type Recommendation } from '../lib/progression'
import { createSetAnnouncementGate, speak, stopSpeech, tick } from '../lib/audio'
import { currentStreak } from '../lib/streak'
import { AccentChip, GradientButton, GhostButton, Sheet, EASE } from '../components/ui'
import { activityCatalogMap, activityLogFromBlock, emptyActivityBlock } from '../lib/activity'
import { activityLogId } from '../lib/ids'
import { translateInterfaceText, useLanguage } from '../lib/i18n'
import { WorkoutStatsSheet } from '../components/workout/WorkoutStatsSheet'
import { ChevronLeftIcon } from '../components/Icons'
import { GuidedMotion } from '../components/workout/GuidedMotion'
import { isPostureCircuit, postureCircuit } from '../lib/guidedPreviewPhoto'
import { externalWorkoutReceiptPresentation } from '../lib/completedWorkoutHistory'
import { ExerciseFactFields, GuidedRirInput, useLoadTip } from '../components/workout/ExerciseFactFields'
import { shownExerciseName } from '../data/exerciseCatalog'
import { isConditioningFocusT25, isFocusT25Name } from '../lib/focusT25'
import { exerciseExecutionCue } from '../lib/exerciseGuidance'
import { timeZoneFromSettings, zonedClock } from '../lib/mealTiming'
import { weighedProfile } from '../lib/strengthProgress'
import { useFoodStore } from '../store/FoodStore'
import {
  ATHLETE_SUPPORT_PROTOCOLS,
  postWorkoutMealTargetFor,
  powderGramsForProtein,
} from '../lib/personalProtocol'
import { bespokePersonaFor } from '../lib/profilePolicy'
import {
  automaticWearableLinks,
  explicitWearableLink,
  wearableCandidatesForDay,
} from '../lib/wearableWorkoutLinking'

import { clockText } from '../lib/effortTime'
import { guidedPlayerDraftKey, guidedPlayerDraftMatches, guidedPlayerDraftSaved, targetText } from '../lib/dailyGuidedSessions'

interface SetResult extends SetEntry {
  skipped: boolean
}

interface ExerciseResult {
  weight: number | null
  override: boolean
  sets: SetResult[]
  skippedAll: boolean
  finalized?: boolean
}

interface PlayerState {
  idx: number
  paused: boolean
  elapsed: number // seconds inside the current block
  results: Record<number, ExerciseResult>
  countedReps: Record<string, number> // `${exIdx}-${setNo}` -> reps counted by cadence
  startedAt: string
  completedAt?: string | null
  completionTimeUnknown?: boolean
  warmupSeconds?: number
  circuitStep?: number // the movement of a circuit round the athlete is on
}

type ExternalCompletionRequest =
  | { kind: 'none' }
  | { kind: 'activity'; activityId: string }

type Action =
  | { type: 'tick'; dt: number }
  | { type: 'jump'; idx: number; warmupSeconds?: number }
  | { type: 'circuitStep'; step: number }
  | { type: 'pause'; paused: boolean }
  | { type: 'extend'; seconds: number }
  | { type: 'endSet'; key: string; reps: number }
  | { type: 'saveLog'; exIdx: number; result: ExerciseResult }
  | { type: 'recordReps'; exIdx: number; setNo: number; totalSets: number; reps: number }
  | { type: 'recordRir'; exIdx: number; setNo: number; totalSets: number; rir: number | null }
  | { type: 'recordWeight'; exIdx: number; setNo: number; totalSets: number; weight: number | null }
  | { type: 'restore'; state: PlayerState }
  | { type: 'recordCompletion'; completedAt: string }

function reducer(state: PlayerState, action: Action): PlayerState {
  switch (action.type) {
    case 'tick':
      return state.paused ? state : { ...state, elapsed: state.elapsed + action.dt }
    case 'jump':
      return {
        ...state, idx: action.idx, elapsed: 0, paused: false, completedAt: null, completionTimeUnknown: false,
        warmupSeconds: action.warmupSeconds ?? state.warmupSeconds, circuitStep: undefined,
      }
    case 'circuitStep':
      return { ...state, circuitStep: action.step, elapsed: 0, paused: false }
    case 'recordCompletion':
      return { ...state, completedAt: action.completedAt, completionTimeUnknown: false }
    case 'pause':
      return { ...state, paused: action.paused }
    case 'extend':
      /* pushing elapsed back extends the remaining countdown */
      return { ...state, elapsed: state.elapsed - action.seconds }
    case 'endSet':
      return { ...state, countedReps: { ...state.countedReps, [action.key]: action.reps } }
    case 'saveLog':
      return { ...state, results: { ...state.results, [action.exIdx]: action.result } }
    case 'recordReps':
    case 'recordRir': {
      const existing = state.results[action.exIdx]
      const sets = [...Array(action.totalSets)].map((_, index) => {
        const current = existing?.sets[index]
        return current
          ? { ...current }
          : { reps: null, rir: null, skipped: false, weight: null }
      })
      const patch = action.type === 'recordReps' ? { reps: action.reps } : { rir: action.rir }
      sets[action.setNo - 1] = { ...sets[action.setNo - 1], ...patch }
      return {
        ...state,
        results: {
          ...state.results,
          [action.exIdx]: {
            weight: existing?.weight ?? null,
            override: existing?.override ?? false,
            sets,
            skippedAll: existing?.skippedAll ?? false,
            finalized: existing?.finalized ?? false,
          },
        },
      }
    }
    case 'recordWeight': {
      const existing = state.results[action.exIdx]
      const sets = [...Array(action.totalSets)].map((_, index) => {
        const current = existing?.sets[index]
        return current
          ? { ...current, weight: current.weight ?? null }
          : { reps: null, rir: null, skipped: false, weight: null }
      })
      sets[action.setNo - 1] = { ...sets[action.setNo - 1], weight: action.weight }
      const weights = sets.map((set) => set.weight).filter((value): value is number => value != null)
      return {
        ...state,
        results: {
          ...state.results,
          [action.exIdx]: {
            weight: weights.length > 0 ? Math.max(...weights) : null,
            override: existing?.override ?? false,
            sets,
            skippedAll: existing?.skippedAll ?? false,
            finalized: existing?.finalized ?? false,
          },
        },
      }
    }
    case 'restore':
      return action.state
    default:
      return state
  }
}

export function Player() {
  const { slug = 'transition', date: prescriptionDate = '' } = useParams<{ slug: ProgramSlug; date: string }>()
  const [params] = useSearchParams()
  const lite = params.get('lite') === '1'
  const programDayId = params.get('day') ?? undefined
  const navigate = useNavigate()
  const { data, upsert, toast } = useStore()
  const ownerId = data.profile?.user_id ?? data.settings?.user_id
  const playerTimeZone = timeZoneFromSettings(data.settings)
  const { language } = useLanguage()
  const voiceText = useCallback((value: string) =>
    shownExerciseName(value, language) ?? translateInterfaceText(value, language), [language])

  const accent: Accent = slug === 'main' || slug === 'custom' ? ACCENTS.violet : ACCENTS.teal
  const plan = useMemo(() => planForDate(data, slug as ProgramSlug, prescriptionDate, lite, programDayId), [data, slug, prescriptionDate, lite, programDayId])
  const draftIdentity = useMemo(() => ({
    ownerId: ownerId ?? '', slug, date: prescriptionDate, lite, programDayId: plan.programDay?.id ?? programDayId,
    exerciseIds: plan.exercises.map((exercise) => exercise.id),
  }), [ownerId, slug, prescriptionDate, lite, programDayId, plan])
  const persistKey = guidedPlayerDraftKey(draftIdentity)
  // Lunges swap legs every rep unless the person turned it off on this device (iPhone "guided-alternate-lunges").
  // A workout in progress keeps the order its saved position was counted in; one saved before this switch ran one leg at a time.
  const [alternateLunges, setAlternateLunges] = useState(() => {
    try {
      const saved = JSON.parse(localStorage.getItem(persistKey) ?? 'null')
      if (saved && guidedPlayerDraftMatches(saved, draftIdentity) && !guidedPlayerDraftSaved(saved, data.workout_sessions)) {
        return saved.alternateLunges === true
      }
      return localStorage.getItem('guided-alternate-lunges') !== 'false'
    } catch { return true }
  })
  const blocks = useMemo(() => buildTimeline(plan, { alternateLunges }), [plan, alternateLunges])

  const [state, dispatch] = useReducer(reducer, null, (): PlayerState => {
    try {
      const saved = JSON.parse(localStorage.getItem(persistKey) ?? 'null') as
        | (PlayerState & { ownerId: string; slug: string; date: string; lite: boolean; programDayId?: string; persistedAt?: string })
        | null
      if (ownerId && saved && guidedPlayerDraftMatches(saved, draftIdentity) && !guidedPlayerDraftSaved(saved, data.workout_sessions)) {
        const restoredResults = Object.fromEntries(Object.entries(saved.results ?? {}).map(([key, result]) => [key, {
          ...result,
          sets: (result.sets ?? []).map((set) => ({ ...set, weight: set.weight ?? result.weight ?? null })),
        }]))
        const reconciled = reconcilePlayerElapsed({
          block: blocks[saved.idx],
          elapsed: saved.elapsed,
          paused: saved.paused,
          persistedAt: saved.persistedAt,
        })
        const restoredFinished = blocks[saved.idx]?.kind === 'done'
        const completedAt = restoredPlayerCompletedAt(restoredFinished, saved.completedAt)
        return {
          idx: Math.max(0, Math.min(saved.idx, blocks.length - 1)),
          paused: reconciled.paused,
          elapsed: reconciled.elapsed,
          results: restoredResults,
          warmupSeconds: Number.isSafeInteger(saved.warmupSeconds) && (saved.warmupSeconds ?? 0) > 0 ? saved.warmupSeconds : undefined,
          countedReps: saved.countedReps ?? {},
          circuitStep: Number.isInteger(saved.circuitStep) && postureCircuit.steps[saved.circuitStep!] ? saved.circuitStep : undefined,
          startedAt: saved.startedAt ?? new Date().toISOString(),
          completedAt,
          completionTimeUnknown: restoredFinished && completedAt == null,
        }
      }
    } catch {
      /* fresh start */
    }
    return { idx: 0, paused: false, elapsed: 0, results: {}, countedReps: {}, startedAt: new Date().toISOString() }
  })

  const date = performedWorkoutDay(prescriptionDate, zonedClock(state.startedAt, playerTimeZone).date)
  // Set once the finished workout is saved: its draft is gone and must not be written back.
  const savedRef = useRef(false)
  const movementShownAt = useRef(-Infinity) // when the circuit last changed its movement
  const cardShownAt = useRef(-Infinity) // when one card last made way for the next

  /* persist on change so backgrounding mid-session loses nothing */
  useEffect(() => {
    if (!ownerId || savedRef.current) return
    localStorage.setItem(
      persistKey,
      JSON.stringify({ ...state, ...draftIdentity, alternateLunges, persistedAt: new Date().toISOString() }),
    )
  }, [state, ownerId, persistKey, draftIdentity, alternateLunges])

  const block: Block | undefined = blocks[state.idx]
  const voiceOn = data.settings?.voice_on ?? true
  const ticksOn = data.settings?.ticks_on ?? true
  const [voice, setVoice] = useState(voiceOn)
  const [ticks, setTicks] = useState(ticksOn)
  const [setAnnouncementReady, setSetAnnouncementReady] = useState(true)
  const [showExerciseList, setShowExerciseList] = useState(false)
  const [selectedExerciseInfo, setSelectedExerciseInfo] = useState<number | null>(null)
  const [showAlreadyFinished, setShowAlreadyFinished] = useState(false)
  const [choosingWearableActivity, setChoosingWearableActivity] = useState(false)
  const [selectedWearableActivityId, setSelectedWearableActivityId] = useState<string | null>(null)
  const [externalCompletionRequest, setExternalCompletionRequest] = useState<ExternalCompletionRequest | null>(null)
  const pausedBeforeAlreadyFinished = useRef(false)
  const wearableActivityCandidates = useMemo(
    () => ownerId ? wearableCandidatesForDay(data.imported_activities, ownerId, date) : [],
    [data.imported_activities, date, ownerId],
  )

  /* announced rep tracker to fire voice/tick exactly once per rep */
  const lastRep = useRef(0)
  const announcedBlock = useRef(-1)
  const announcedRestThirty = useRef(-1)
  const stateIdxRef = useRef(state.idx)
  stateIdxRef.current = state.idx
  const awaitingSetAnnouncement = block?.kind === 'set' && voice && !state.paused
    && (announcedBlock.current !== state.idx || !setAnnouncementReady)
  const runtimeRef = useRef({ state, block, setAnnouncementReady: !awaitingSetAnnouncement })
  runtimeRef.current = { state, block, setAnnouncementReady: !awaitingSetAnnouncement }

  const advance = useCallback(() => {
    lastRep.current = 0
    cardShownAt.current = performance.now()
    const { block: current, state: active } = runtimeRef.current
    const warmupSeconds = current?.kind === 'warmup' ? Math.max(0, Math.floor(Math.min(current.duration, active.elapsed))) : undefined
    dispatch({ type: 'jump', idx: Math.min(state.idx + 1, blocks.length - 1), warmupSeconds })
  }, [state.idx, blocks.length])

  /*
   * Wall-clock engine: browsers throttle intervals while backgrounded, so a
   * fixed 100 ms increment freezes rests. Passive countdowns reconcile real
   * elapsed time; active sets cap foreground drift and pause when hidden.
   */
  useEffect(() => {
    let lastWallClock = Date.now()
    const applyWallClock = () => {
      const now = Date.now()
      const rawDelta = Math.max(0, (now - lastWallClock) / 1000)
      lastWallClock = now
      const current = runtimeRef.current
      if (current.state.paused || !current.block) return
      if (isPassiveTimerBlock(current.block)) {
        dispatch({ type: 'tick', dt: rawDelta })
      } else if (current.block.kind === 'set' && current.setAnnouncementReady && !document.hidden) {
        dispatch({ type: 'tick', dt: Math.min(rawDelta, 0.25) })
      }
    }
    const visibility = () => {
      const current = runtimeRef.current
      if (document.hidden) {
        if (current.block?.kind === 'set' && !current.state.paused) {
          stopSpeech()
          dispatch({ type: 'pause', paused: true })
        }
        if (ownerId && !savedRef.current) localStorage.setItem(
          persistKey,
          JSON.stringify({
            ...current.state,
            paused: current.block?.kind === 'set' ? true : current.state.paused,
            ...draftIdentity,
            persistedAt: new Date().toISOString(),
          }),
        )
        lastWallClock = Date.now()
        return
      }
      applyWallClock()
    }
    const id = window.setInterval(applyWallClock, 100)
    document.addEventListener('visibilitychange', visibility)
    return () => {
      window.clearInterval(id)
      document.removeEventListener('visibilitychange', visibility)
    }
  }, [ownerId, persistKey, draftIdentity])

  const [announcementGate] = useState(createSetAnnouncementGate)

  useEffect(() => () => {
    announcementGate.cancel()
    // A replayed mount effect must re-arm the intro it just cancelled.
    announcedBlock.current = -1
    stopSpeech()
  }, [announcementGate])

  /* block entry announcements */
  useEffect(() => {
    if (!block || announcedBlock.current === state.idx) return
    announcedBlock.current = state.idx
    lastRep.current = 0
    if (block.kind === 'set' && voice && !runtimeRef.current.state.paused) {
      setSetAnnouncementReady(false)
      const entryIndex = state.idx
      const side = block.side ? ` ${voiceText(block.side === 'left' ? 'Left side' : 'Right side')}.` : ''
      const work = block.groupLabel
        ? `${block.groupLabel}. ${voiceText('Round')} ${block.setNo} ${voiceText('of')} ${block.totalSets}.`
        : `${voiceText('Set')} ${block.setNo} ${voiceText('of')} ${block.totalSets}.`
      const movement = isPostureCircuit(block.exercise) ? ` ${voiceText(postureCircuit.steps[0].name)}.` : ''
      const announcement = `${voiceText(block.exercise.name)}.${side} ${work}${movement}`
      announcementGate.begin(announcement, language, speechAnnouncementFallbackMs(announcement), () => {
        if (stateIdxRef.current !== entryIndex) return
        if (!runtimeRef.current.state.paused) dispatch({ type: 'jump', idx: entryIndex })
        setSetAnnouncementReady(true)
      })
    } else {
      announcementGate.cancel()
      setSetAnnouncementReady(true)
      if (block.kind === 'warmup' && voice) {
        speak(voiceText('Warm up. Get ready for the first exercise.'), language)
      } else if (block.kind === 'side_switch' && voice) {
        speak(`${voiceText('Change legs')}. ${voiceText('Right side')}.`, language)
      } else if (block.kind === 'rest' && voice) {
        if (block.duration <= 30.5) {
          announcedRestThirty.current = state.idx
          speak(`${voiceText('Set finished. Now rest.')} ${block.captureLoad ? `${voiceText('Log the weight used for this set.')} ` : ''}${voiceText('30 seconds left. Prepare for the next set.')}`, language)
        } else {
          speak(`${voiceText('Set finished. Now rest.')} ${block.captureLoad ? voiceText('Log the weight used for this set.') : ''}`.trim(), language)
        }
      } else if (block.kind === 'done') {
        stopSpeech()
      }
    }
  }, [state.idx, block, voice, voiceText, language, announcementGate])

  useEffect(() => {
    if (voice) return
    announcementGate.cancel()
    stopSpeech()
    setSetAnnouncementReady(true)
  }, [voice, announcementGate])

  /* cadence + auto-advance */
  useEffect(() => {
    if (!block || state.paused) return
    if (block.kind === 'warmup') {
      if (state.elapsed >= block.duration) advance()
      return
    }
    if (block.kind === 'side_switch') {
      const remaining = block.duration - state.elapsed
      if (ticks && remaining <= 3.05 && remaining > 0 && Math.abs(remaining % 1) < 0.11) tick('accent')
      if (remaining <= 0) advance()
      return
    }
    if (block.kind === 'rest') {
      const remaining = block.duration - state.elapsed
      if (remaining <= 30.05 && remaining > 29.75 && announcedRestThirty.current !== state.idx) {
        announcedRestThirty.current = state.idx
        if (voice) speak(voiceText('30 seconds left. Prepare for the next set.'), language)
      }
      if (ticks && remaining <= 3.05 && remaining > 0 && Math.abs(remaining % 1) < 0.11) tick('accent')
      if (remaining <= 0) {
        if (!canAdvanceRest(block, state.results[block.exIdx]?.finalized)) return
        if (voice) speak(`${voiceText('Rest over.')} ${translatedNextLabel(block.nextLabel, voiceText)}.`, language)
        advance()
      }
      return
    }
    if (block.kind === 'set') {
      if (!setAnnouncementReady) return
      if (block.timed != null) {
        if (state.elapsed >= block.timed) {
          dispatch({ type: 'endSet', key: block.resultKey, reps: block.timed })
          advance()
        }
        return
      }
      if (!usesAutomaticCadence(block.exercise)) return
      if (block.alternating) {
        const stride = countedRep(state.elapsed, block.exercise, true)
        if (stride != null && stride !== lastRep.current) {
          lastRep.current = stride
          if (ticks) tick('accent')
          // The number is called once for the pair, as the left leg starts it.
          const leg = alternatingLeg(stride)
          if (voice && leg.side === 'left') speak(String(leg.rep), language)
        }
        const seconds = countedSetSeconds(block.exercise, true)
        if (seconds != null && state.elapsed >= seconds) {
          dispatch({ type: 'endSet', key: block.resultKey, reps: alternatingLeg(countedRep(state.elapsed, block.exercise, true) ?? 0).done })
          advance()
        }
        return
      }
      const rep = Math.floor(state.elapsed / block.repDuration) + 1
      const target = block.targetReps
      if (rep !== lastRep.current && state.elapsed > 0.1) {
        lastRep.current = rep
        if (target == null || rep <= target) {
          if (ticks) tick('accent')
          if (voice) speak(String(rep), language)
        }
      }
      if (target != null && state.elapsed >= target * block.repDuration + 0.3) {
        dispatch({ type: 'endSet', key: block.resultKey, reps: target })
        advance()
      }
    }
  }, [state.elapsed, state.paused, state.idx, state.results, block, advance, voice, ticks, voiceText, language, setAnnouncementReady])

  /* -------- logging -------- */
  const [guardian, setGuardian] = useState<{ entered: number; safe: number; exIdx: number } | null>(null)

  const recFor = useCallback(
    (exIdx: number): Recommendation | null => {
      const e = plan.exercises[exIdx]
      if (!e || e.increment_kg === 0 || e.swapped || e.id.startsWith('addon')) return null
      const real = data.exercises.find((x) => x.id === e.id)
      return real ? recommendLoad(data, real) : null
    },
    [plan.exercises, data],
  )

  const lastTime = useMemo(() => plan.exercises.map((exercise) => lastTimeSets(data, exercise, ownerId, prescriptionDate)),
    [plan.exercises, data, ownerId, prescriptionDate])

  const saveExerciseLog = (exIdx: number, entries: SetEntry[], skippedAll: boolean, override: boolean, advanceAfter = true): void => {
    const e = plan.exercises[exIdx]
    const descriptor = descriptorForExercise(e)
    if (!skippedAll && (
      entries.length !== e.planned_sets
      || entries.some((entry) => !isValidExerciseFacts(entry, descriptor))
    )) return
    const normalizedEntries = entries.map((entry) => normalizeExerciseFacts(entry, descriptor, skippedAll))
    const usableWeights = normalizedEntries.map((entry) => entry.weight).filter((value): value is number => value != null)
    const reportedSets = serializeExerciseSets(
      normalizedEntries.map((entry) => entry.weight),
      normalizedEntries.map((entry) => entry.rir),
      normalizedEntries.map((entry) => entry.reps),
      skippedAll,
    )
    dispatch({
      type: 'saveLog',
      exIdx,
      result: {
        weight: usableWeights.length > 0 ? Math.max(...usableWeights) : null,
        override,
        skippedAll,
        finalized: true,
        sets: normalizedEntries.map((entry, index) => ({
          ...entry,
          ...reportedSets[index],
          durationSeconds: skippedAll ? null : entry.durationSeconds,
          distanceMeters: skippedAll ? null : entry.distanceMeters,
          contacts: skippedAll ? null : entry.contacts,
          rounds: skippedAll ? null : entry.rounds,
          workSeconds: skippedAll ? null : entry.workSeconds,
          recoverySeconds: skippedAll ? null : entry.recoverySeconds,
          skipped: skippedAll,
        })),
      },
    })
    if (voice && !skippedAll) speak(`${voiceText(e.name)}. ${voiceText('Exercise logged.')}`, language)
    if (advanceAfter || (block?.kind === 'rest' && state.elapsed >= block.duration)) advance()
  }

  /* -------- finish -------- */
  const walkOnly = !plan.exercises.length && plan.warmupDuration > 0 && /\bwalk(?:ing)?\b/i.test(plan.warmup)
  const [confirmWalk, setConfirmWalk] = useState(false)
  const finished = block?.kind === 'done'
  useEffect(() => {
    if (finished && !state.completedAt && !state.completionTimeUnknown) dispatch({ type: 'recordCompletion', completedAt: new Date().toISOString() })
  }, [finished, state.completedAt, state.completionTimeUnknown])
  const [summary, setSummary] = useState<{ quality: number; streak: number; deltas: string[]; sessionId: string; completedAt: string | null } | null>(null)
  const [showStats, setShowStats] = useState(false)

  useEffect(() => {
    if (!finished || (!state.completedAt && !state.completionTimeUnknown) || savedRef.current || !plan.programDay || !ownerId) return
    if (!plan.exercises.length && !(walkOnly && confirmWalk && (state.warmupSeconds ?? 0) > 0)) return
    savedRef.current = true

    const planned = plannedSetCount(plan)
    let completed = 0
    for (let i = 0; i < plan.exercises.length; i++) {
      const r = state.results[i]
      if (!r || r.skippedAll) continue
      completed += r.sets.filter((s) => !s.skipped).length
    }
    const quality = planned > 0 ? Math.min(1, completed / planned) : 1

    const sessionId = guidedSessionId(ownerId, plan.programDay.id, state.startedAt)
    const completedAt = state.completedAt ?? null
    const externallyCompleted = externalCompletionRequest != null
    const exercisesToPersist = plan.exercises
      .map((exercise, exIdx) => ({ exercise, exIdx, result: state.results[exIdx] }))
      .filter(({ result }) => !externallyCompleted || result?.finalized === true)
    // Built by the same function the tracked list view uses, so a set logged
    // here and a set typed in there are stored identically.
    const { session, logs } = buildSessionRecords({
      sessionId,
      userId: ownerId,
      date,
      programDayId: plan.programDay.id,
      isLite: lite,
      isDeload: plan.isDeload,
      isEventRecovery: plan.isRecoveryMicro || walkOnly,
      qualityScore: quality,
      startedAt: state.startedAt,
      completedAt,
      defaultRirZero: defaultsRirToZero(data.settings, ownerId),
      notes: walkOnly ? `FITR_WARMUP_V1|walk|${state.warmupSeconds}` : externallyCompleted
        ? 'Completed externally from the FITR MAX guided player'
        : 'Completed in FITR MAX web',
      exercises: exercisesToPersist.map(({ exercise: e, exIdx, result: r }) => {
        const isRealExercise = data.exercises.some((x) => x.id === e.id)
        const persistedSetCount = externallyCompleted ? (r?.sets.length ?? 0) : e.planned_sets
        return {
          exerciseId: isRealExercise ? e.id : null,
          movementId: e.movement_id,
          name: e.name,
          plannedSets: persistedSetCount,
          repUnit: e.rep_unit,
          workGroupId: e.work_group_id,
          workGroupPosition: e.work_group_position,
          skipped: r?.skippedAll ?? !r,
          override: r?.override ?? false,
          sets: Array.from({ length: persistedSetCount }, (_unused, index) => {
            const sr = r?.sets[index]
            return {
              ...sr,
              weight: sr?.weight ?? r?.weight ?? null,
              reps: sr?.reps
                ?? (timedSeconds(e) == null ? countedRepsForSet(state.countedReps, exIdx, index + 1, e.per_side) : null)
                ?? null,
              rir: sr?.rir ?? null,
            }
          }),
        }
      }),
    })

    let linkedWearables: ImportedActivity[] = []
    if (externalCompletionRequest?.kind === 'activity') {
      const selected = data.imported_activities.find((activity) => (
        activity.id === externalCompletionRequest.activityId
      ))
      const linkedWearable = selected ? explicitWearableLink(selected, session) : null
      if (!linkedWearable) {
        savedRef.current = false
        toast('That wearable activity is no longer available. Choose it again.', 'error')
        setExternalCompletionRequest(null)
        setChoosingWearableActivity(true)
        setShowAlreadyFinished(true)
        dispatch({ type: 'jump', idx: Math.max(0, blocks.length - 2) })
        return
      }
      linkedWearables.push(linkedWearable)
    } else if (externalCompletionRequest == null) {
      linkedWearables = automaticWearableLinks({
        ...data,
        workout_sessions: [...data.workout_sessions.filter((saved) => saved.id !== session.id), session],
        workout_logs: [...data.workout_logs.filter((saved) => saved.session_id !== session.id), ...logs],
      }, ownerId).filter((activity) => activity.apex_workout_session_id === session.id)
    }
    upsert('workout_sessions', session)
    logs.forEach((log) => upsert('workout_logs', log))
    linkedWearables.forEach((activity) => upsert('imported_activities', activity))

    const completedFocusT25 = plan.exercises.some((exercise, index) =>
      isConditioningFocusT25(exercise.name) && state.results[index] && !state.results[index].skippedAll,
    )
    const dayType = plan.programDay.day_type
    const activityTypeId = dayType === 't25'
      ? 'focus-hiit'
      : dayType === 'mobility' || dayType === 'fix'
        ? 'mobility'
        : 'apex-strength'
    const activityCatalog = activityCatalogMap(data.activity_types)
    const activityType = walkOnly ? undefined : activityCatalog.get(activityTypeId)
    if (!externallyCompleted && completedAt && activityType && data.profile) {
      const durations = plannedWorkoutDurationBreakdown(plan, plan.programDay.est_minutes, lite)
      const activityBlock = {
        ...emptyActivityBlock(
          activityType,
          activityLogId(date, data.profile.user_id, `workout:${sessionId}`),
        ),
        durationMin: durations.primary,
        source: 'workout_module' as const,
        reconciled: true,
      }
      upsert(
        'activity_logs',
        activityLogFromBlock(activityBlock, weighedProfile(data, date) ?? data.profile, date, activityCatalog),
      )
    }
    if (!externallyCompleted && completedAt && completedFocusT25 && dayType !== 't25' && data.profile) {
      const focusType = activityCatalog.get('focus-hiit')
      if (focusType) {
        const focusBlock = {
          ...emptyActivityBlock(
            focusType,
            activityLogId(date, data.profile.user_id, `workout:${sessionId}:focus-t25`),
          ),
          durationMin: 25,
          source: 'workout_module' as const,
          reconciled: true,
        }
        upsert('activity_logs', activityLogFromBlock(focusBlock, weighedProfile(data, date) ?? data.profile, date, activityCatalog))
      }
    }
    localStorage.removeItem(persistKey)

    const t = plan.programDay.day_type
    const deltas =
      plan.isRecoveryMicro
        ? ['+Joint Health', '+Consistency']
        : t === 't25'
          ? ['+Endurance & VO2max', '+Consistency']
          : t === 'mobility' || t === 'fix'
            ? ['+Flexibility', '+Joint Health', '+Consistency']
            : t === 'legs_a' || t === 'legs_b'
              ? ['+Strength (legs, 1.25x boost)', '+Consistency']
              : ['+Strength (upper)', '+Consistency']
    if (plan.isDeload) deltas.unshift('+Joint Health (deload honored)')
    if (completedFocusT25 && dayType !== 't25') deltas.push('+Endurance & HIIT')

    setSummary({ quality, streak: currentStreak({ ...data }, date) + 1, deltas, sessionId, completedAt })
    toast('Session saved', 'ok')
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [finished, state.completedAt, state.completionTimeUnknown, confirmWalk])

  const openAlreadyFinished = (): void => {
    pausedBeforeAlreadyFinished.current = state.paused
    dispatch({ type: 'pause', paused: true })
    setChoosingWearableActivity(false)
    setSelectedWearableActivityId(null)
    setShowAlreadyFinished(true)
  }

  const closeAlreadyFinished = (): void => {
    setShowAlreadyFinished(false)
    dispatch({ type: 'pause', paused: pausedBeforeAlreadyFinished.current })
  }

  const finishAlreadyCompleted = (request: ExternalCompletionRequest): void => {
    setExternalCompletionRequest(request)
    setShowAlreadyFinished(false)
    dispatch({ type: 'pause', paused: true })
    dispatch({ type: 'jump', idx: Math.max(0, blocks.length - 1) })
  }

  if (plan.programDay && walkOnly) {
    const seconds = finished ? state.warmupSeconds ?? 0 : Math.min(plan.warmupDuration, Math.max(0, Math.floor(state.elapsed)))
    return <div className="mx-auto max-w-md p-6 text-center">
      <p className="text-sm text-ink-soft">{voiceText(plan.programDay.name)}</p>
      <h1 className="mt-2 font-display text-2xl font-bold">{voiceText('Walking')}</h1>
      <p className="my-6 font-mono text-4xl">{clockText(seconds)}</p>
      {finished ? <GradientButton accent={accent} onClick={() => {
        if (summary || !seconds) { localStorage.removeItem(persistKey); navigate(-1) }
        else setConfirmWalk(true)
      }}>{voiceText(summary || !seconds ? 'Done' : 'Save workout')}</GradientButton> : <div className="flex justify-center gap-2">
        <GhostButton onClick={() => dispatch({ type: 'pause', paused: !state.paused })}>{voiceText(state.paused ? 'Resume' : 'Pause')}</GhostButton>
        <GradientButton accent={accent} onClick={advance}>{voiceText('Finish')}</GradientButton>
      </div>}
    </div>
  }
  if (!plan.programDay || blocks.length <= 2) {
    return (
      <div className="mx-auto w-full max-w-md pt-10 text-center">
        <p className="font-display text-lg font-bold text-ink">Nothing to play today</p>
        <GhostButton className="mt-4" onClick={() => navigate(-1)}>
          Back
        </GhostButton>
      </div>
    )
  }

  const progress = Math.min(1, state.idx / (blocks.length - 1))

  return (
    <div className="relative mx-auto flex w-full max-w-xl flex-col" style={{ minHeight: 'calc(100dvh - 7rem - env(safe-area-inset-bottom))' }}>
      {/* header: progress + controls */}
      <div className="mb-2">
        <div className="flex items-center justify-between gap-3">
          <button type="button" onClick={() => navigate(-1)} className="text-sm font-bold text-ink-soft">
            ← Exit
          </button>
          <p className="min-w-0 flex-1 text-center font-display text-xs leading-tight font-bold text-ink sm:text-sm">
            {plan.programDay.name}
            {lite ? ' · Lite' : ''}
          </p>
          <div className="flex gap-1.5">
            <button
              type="button"
              onClick={() => {
                setSelectedExerciseInfo(null)
                setShowExerciseList(true)
              }}
              aria-label={voiceText('Exercise list')}
              className="glass grid h-7 w-7 place-items-center rounded-full font-serif text-sm font-black text-ink"
            >
              i
            </button>
            <button
              type="button"
              onClick={() => setVoice((v) => !v)}
              className="glass rounded-full px-2.5 py-1 text-[11px] font-bold"
              style={{ color: voice ? accent.deep : '#9a9aa4' }}
            >
              VOICE
            </button>
            <button
              type="button"
              onClick={() => setTicks((v) => !v)}
              className="glass rounded-full px-2.5 py-1 text-[11px] font-bold"
              style={{ color: ticks ? accent.deep : '#9a9aa4' }}
            >
              TICKS
            </button>
          </div>
        </div>
        <div className="mt-2 h-1.5 overflow-hidden rounded-full bg-ink/8">
          <motion.div
            className="h-full rounded-full"
            style={{ background: accent.gradient }}
            animate={{ width: `${progress * 100}%` }}
            transition={{ duration: 0.4, ease: EASE }}
          />
        </div>
      </div>

      {/* current block */}
      <div className="flex items-start justify-center">
        <AnimatePresence mode="wait">
          <motion.div
            key={state.idx}
            initial={{ opacity: 0, y: 18, scale: 0.98 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            exit={{ opacity: 0, y: -12, scale: 0.98 }}
            transition={{ duration: 0.25, ease: EASE }}
            className="w-full"
            onClickCapture={(event) => {
              // Pause or Done of a set lies where Skip of the rest was: a double tap must press only the first.
              if (performance.now() - cardShownAt.current < 600) {
                event.stopPropagation()
                event.preventDefault() // a checkbox would change without the player hearing of it
              }
            }}
          >
            {block && (
              <BlockView
                block={block}
                accent={accent}
                elapsed={state.elapsed}
                paused={state.paused}
                motionPaused={state.paused || awaitingSetAnnouncement}
                counted={state.countedReps}
                onPause={(p) => dispatch({ type: 'pause', paused: p })}
                onSkipRest={advance}
                onExtendRest={() => dispatch({ type: 'extend', seconds: 30 })}
                onEndSet={(reps) => {
                  // Done takes the place of Next: a double tap on Next must not end the round.
                  if (performance.now() - movementShownAt.current < 600) return
                  dispatch({ type: 'endSet', key: block.kind === 'set' ? block.resultKey : '', reps })
                  advance()
                }}
                circuitStep={state.circuitStep ?? 0}
                onCircuitStep={(step) => {
                  announcementGate.cancel()
                  setSetAnnouncementReady(true)
                  movementShownAt.current = performance.now()
                  dispatch({ type: 'circuitStep', step })
                  if (voice) speak(voiceText(postureCircuit.steps[step].name), language)
                }}
                alternateLunges={alternateLunges}
                onAlternateLunges={(value) => {
                  if (block.kind !== 'set') return
                  try { localStorage.setItem('guided-alternate-lunges', String(value)) } catch { /* private mode keeps it for this workout */ }
                  setAlternateLunges(value)
                  // The set starts again in the new order, as on the iPhone.
                  const idx = buildTimeline(plan, { alternateLunges: value })
                    .findIndex((candidate) => candidate.kind === 'set' && candidate.exIdx === block.exIdx && candidate.setNo === block.setNo)
                  if (idx >= 0) dispatch({ type: 'jump', idx })
                }}
                onConfirmCheck={(exIdx, completed, usedModifier) => saveExerciseLog(exIdx, [{ weight: null, reps: completed ? 1 : null, rir: null }], !completed, usedModifier)}
                recFor={recFor}
                lastTime={lastTime}
                onSaveLog={saveExerciseLog}
                results={state.results}
                onSetWeight={(exIdx, setNo, totalSets, weight) => dispatch({ type: 'recordWeight', exIdx, setNo, totalSets, weight })}
                onSetReps={(exIdx, setNo, totalSets, reps) => dispatch({ type: 'recordReps', exIdx, setNo, totalSets, reps })}
                onSetRir={(exIdx, setNo, totalSets, rir) => dispatch({ type: 'recordRir', exIdx, setNo, totalSets, rir })}
                guardian={guardian}
                setGuardian={setGuardian}
                guardianFactor={data.settings?.guardian_factor ?? 1.5}
                summary={summary}
                sessionDate={date}
                onShowStats={() => setShowStats(true)}
                onFinishExit={() => navigate(-1)}
                alreadyFinished={
                  !finished ? (
                    <button
                      type="button"
                      onClick={openAlreadyFinished}
                      className="rounded-full px-3.5 py-2.5 text-[11px] font-black text-white shadow-md"
                      style={{ background: accent.gradient }}
                      aria-label={voiceText('Already finished?')}
                      data-already-finished
                    >
                      ✓ {voiceText('Already finished?')}
                    </button>
                  ) : null
                }
              />
            )}
          </motion.div>
        </AnimatePresence>
      </div>

      {/* checkpoint scrubber */}
      <div className="mt-2 overflow-x-auto pb-1" role="navigation" aria-label="Session checkpoints">
        <div className="flex min-w-max items-center gap-1.5 px-1">
          {blocks.map((b, i) => {
            const active = i === state.idx
            const past = i < state.idx
            const checkpointEnabled = !block || canJumpToCheckpoint(
              block,
              state.idx,
              i,
              block.kind === 'rest' ? state.results[block.exIdx]?.finalized : undefined,
            )
            let label = ''
            if (b.kind === 'warmup') label = voiceText('Warm-up')[0]
            else if (b.kind === 'set') label = `${b.groupLabel ? `${b.groupLabel}·` : ''}${b.setNo}${b.side ? (b.side === 'left' ? 'L' : 'R') : ''}`
            else if (b.kind === 'side_switch') label = '↔'
            else if (b.kind === 'check') label = '✓'
            else if (b.kind === 'log') label = '✓'
            else if (b.kind === 'done') label = '🏁'
            if (b.kind === 'rest' || b.kind === 'side_switch') {
              return <span key={i} className="h-1 w-3 shrink-0 rounded-full" style={{ background: past ? accent.bright : 'rgba(26,26,34,0.12)' }} />
            }
            return (
              <button
                key={i}
                type="button"
                disabled={!checkpointEnabled}
                onClick={() => {
                  if (checkpointEnabled) dispatch({ type: 'jump', idx: i })
                }}
                aria-label={`Checkpoint ${i + 1}`}
                className={`flex h-8 w-8 shrink-0 items-center justify-center rounded-full font-mono text-[11px] font-bold transition-all active:scale-90 disabled:cursor-not-allowed disabled:opacity-40 ${active ? 'breathe' : ''}`}
                style={
                  active
                    ? ({ background: accent.gradient, color: '#fff', '--glow-soft': accent.glowSoft, '--glow-strong': accent.glowStrong } as React.CSSProperties)
                    : past
                      ? { background: accent.wash, color: accent.deep, border: `1px solid ${accent.glowSoft}` }
                      : { background: 'rgba(255,255,255,0.6)', color: '#9a9aa4', border: '1px solid rgba(26,26,34,0.08)' }
                }
              >
                {label}
              </button>
            )
          })}
        </div>
      </div>
      <AnimatePresence>
        {showAlreadyFinished && (
          <motion.div
            className="fixed inset-0 z-[90] grid place-items-end bg-slate-950/38 px-3 pb-[max(1rem,env(safe-area-inset-bottom))] backdrop-blur-sm sm:place-items-center"
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            onPointerDown={(event) => {
              if (event.target === event.currentTarget) closeAlreadyFinished()
            }}
          >
            <motion.div
              role="dialog"
              aria-modal="true"
              aria-labelledby="already-finished-title"
              initial={{ opacity: 0, y: 24, scale: 0.98 }}
              animate={{ opacity: 1, y: 0, scale: 1 }}
              exit={{ opacity: 0, y: 18, scale: 0.98 }}
              className="glass max-h-[82dvh] w-full max-w-md overflow-y-auto rounded-[2rem] border border-white/90 p-5 shadow-2xl"
            >
              <div className="flex items-start justify-between gap-3">
                <div>
                  <p className="font-mono text-[9px] font-black tracking-[.15em] uppercase" style={{ color: accent.deep }}>{voiceText('Session recovery')}</p>
                  <h2 id="already-finished-title" className="mt-1 font-display text-2xl font-black text-ink">{voiceText('Did you finish this planned workout on your own?')}</h2>
                </div>
                <button type="button" onClick={closeAlreadyFinished} className="grid h-9 w-9 shrink-0 place-items-center rounded-full bg-ink/6 text-lg font-black text-ink" aria-label={voiceText('Close')}>×</button>
              </div>
              <p className="mt-3 text-sm leading-relaxed font-semibold text-ink-soft">{voiceText('FITR MAX has paused the follow-along. Keep only the facts you already recorded here, then optionally attach the wearable effort that belongs to this session.')}</p>

              {choosingWearableActivity ? (
                <div className="mt-4">
                  <p className="font-display text-sm font-black text-ink">{voiceText('Choose the wearable activity that matches this workout')}</p>
                  <div className="mt-3 max-h-[42dvh] space-y-2 overflow-y-auto pr-1">
                    {wearableActivityCandidates.length === 0 ? (
                      <p className="rounded-2xl border border-sky-100 bg-sky-50/80 p-4 text-xs leading-relaxed font-semibold text-sky-950/75">{voiceText('No wearable workouts were found for this day. They appear here after the activity reaches Apple Health and syncs to FITR MAX.')}</p>
                    ) : wearableActivityCandidates.map((activity) => {
                      const receipt = externalWorkoutReceiptPresentation(
                        activity,
                        language,
                        playerTimeZone,
                        voiceText,
                      )
                      const selected = selectedWearableActivityId === activity.id
                      return (
                        <button
                          type="button"
                          key={activity.id}
                          onClick={() => setSelectedWearableActivityId(activity.id)}
                          className="flex w-full items-start gap-3 rounded-2xl border p-3 text-left transition active:scale-[.985]"
                          style={{
                            borderColor: selected ? accent.glowStrong : 'rgba(26,26,34,.08)',
                            background: selected ? accent.wash : 'rgba(255,255,255,.68)',
                          }}
                          aria-pressed={selected}
                        >
                          <span className="mt-0.5 text-lg font-black" style={{ color: selected ? accent.deep : '#9a9aa4' }}>{selected ? '●' : '○'}</span>
                          <span className="min-w-0 flex-1">
                            <span className="block break-words font-display text-sm font-black text-ink">{receipt.title}</span>
                            <span className="mt-1 block break-words font-mono text-[9px] font-bold leading-relaxed text-ink-faint">{[receipt.moment, receipt.duration, activity.source].join(' · ')}</span>
                            {(receipt.energy || receipt.distance) && <span className="mt-1 block font-mono text-[9px] font-black" style={{ color: accent.deep }}>{[receipt.energy, receipt.distance].filter(Boolean).join(' · ')}</span>}
                          </span>
                        </button>
                      )
                    })}
                  </div>
                  <button
                    type="button"
                    disabled={!selectedWearableActivityId}
                    onClick={() => {
                      if (selectedWearableActivityId) finishAlreadyCompleted({ kind: 'activity', activityId: selectedWearableActivityId })
                    }}
                    className="mt-4 w-full rounded-2xl px-4 py-3 text-xs font-black text-white disabled:opacity-40"
                    style={{ background: accent.gradient }}
                  >{voiceText('Use this activity and finish')}</button>
                  <button type="button" onClick={() => finishAlreadyCompleted({ kind: 'none' })} className="mt-2 w-full rounded-2xl border border-slate-200 bg-white px-4 py-3 text-xs font-black text-ink">{voiceText('Finish without a wearable')}</button>
                </div>
              ) : (
                <div className="mt-5 grid gap-2">
                  <button type="button" onClick={() => setChoosingWearableActivity(true)} className="rounded-2xl px-4 py-3 text-xs font-black text-white" style={{ background: accent.gradient }}>⌚ {voiceText('Yes, choose wearable activity')}</button>
                  <button type="button" onClick={() => finishAlreadyCompleted({ kind: 'none' })} className="rounded-2xl border border-slate-200 bg-white px-4 py-3 text-xs font-black text-ink">{voiceText('Finished without a wearable')}</button>
                  <button type="button" onClick={closeAlreadyFinished} className="rounded-2xl px-4 py-3 text-xs font-black text-ink-soft">{voiceText('No, keep training')}</button>
                </div>
              )}
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
      <WorkoutStatsSheet open={showStats} onClose={() => setShowStats(false)} sessionId={summary?.sessionId ?? null} accent={accent} justFinished />
      <AnimatePresence>
        {showExerciseList && (
          <motion.div
            className="fixed inset-0 z-[80] grid place-items-center bg-ink/28 px-5 backdrop-blur-sm"
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            onPointerDown={(event) => {
              if (event.target === event.currentTarget) {
                setSelectedExerciseInfo(null)
                setShowExerciseList(false)
              }
            }}
          >
            <motion.div
              role="dialog"
              aria-modal="true"
              aria-label={voiceText('Exercise list')}
              initial={{ opacity: 0, y: 12, scale: 0.97 }}
              animate={{ opacity: 1, y: 0, scale: 1 }}
              exit={{ opacity: 0, y: 8, scale: 0.98 }}
              className="glass w-full max-w-sm rounded-[1.8rem] border border-white/85 p-4 shadow-2xl"
            >
              <div className="flex items-center justify-between gap-3">
                <div>
                  <p className="font-mono text-[9px] font-black tracking-[.16em] text-ink-faint uppercase">{voiceText(selectedExerciseInfo == null ? 'Full session' : 'Exercise instructions')}</p>
                  <h2 className="font-display text-lg font-black text-ink">{selectedExerciseInfo == null ? plan.programDay.name : voiceText(plan.exercises[selectedExerciseInfo]?.name ?? '')}</h2>
                </div>
                <button type="button" onClick={() => {
                  setSelectedExerciseInfo(null)
                  setShowExerciseList(false)
                }} className="grid h-9 w-9 place-items-center rounded-full bg-ink/6 text-lg font-black text-ink">×</button>
              </div>
              {selectedExerciseInfo == null ? (
                <div className="mt-3 max-h-[52dvh] space-y-2 overflow-y-auto pr-1">
                  {plan.exercises.map((exercise, index) => {
                    const activeExercise = block && 'exIdx' in block ? block.exIdx === index : false
                    return (
                      <button
                        type="button"
                        key={`${exercise.id}:${index}`}
                        onClick={() => setSelectedExerciseInfo(index)}
                        className="flex w-full items-start gap-3 rounded-2xl border p-3 text-left transition active:scale-[.985]"
                        style={{
                          borderColor: activeExercise ? accent.glowStrong : 'rgba(26,26,34,.07)',
                          background: activeExercise ? accent.wash : 'rgba(255,255,255,.58)',
                        }}
                      >
                        <span className="grid h-7 w-7 shrink-0 place-items-center rounded-full font-mono text-[10px] font-black" style={{ background: activeExercise ? accent.gradient : 'rgba(26,26,34,.06)', color: activeExercise ? '#fff' : '#6b6b75' }}>{index + 1}</span>
                        <span className="min-w-0 flex-1">
                          <span className="block font-display text-sm leading-snug font-black text-ink">{voiceText(exercise.name)}</span>
                          <span className="mt-0.5 block font-mono text-[9px] font-bold text-ink-faint">
                            {voiceText(`${exercise.planned_sets} ${exercise.planned_sets === 1 ? 'set' : 'sets'}`)} · {targetText(exercise, voiceText)}
                          </span>
                        </span>
                        <span className="mt-1 text-sm font-black text-ink-faint">›</span>
                      </button>
                    )
                  })}
                </div>
              ) : (
                <div className="mt-3 max-h-[52dvh] overflow-y-auto rounded-2xl border border-white/80 bg-white/65 p-4">
                  <p className="text-sm leading-relaxed font-semibold text-ink">{exerciseExecutionCue(plan.exercises[selectedExerciseInfo]?.name ?? '', language)}</p>
                  {plan.exercises[selectedExerciseInfo]?.notes && (
                    <p className="mt-3 rounded-xl bg-ink/[.035] px-3 py-2 text-[11px] leading-relaxed font-semibold text-ink-soft">{voiceText(plan.exercises[selectedExerciseInfo].notes)}</p>
                  )}
                  {plan.exercises[selectedExerciseInfo]?.tempo_note && (
                    <p className="mt-2 font-mono text-[10px] font-bold text-ink-faint">{voiceText(plan.exercises[selectedExerciseInfo].tempo_note)}</p>
                  )}
                  <button type="button" onClick={() => setSelectedExerciseInfo(null)} className="mt-4 w-full rounded-xl bg-ink/6 px-4 py-2.5 text-xs font-black text-ink">
                    ← {voiceText('Back to exercise list')}
                  </button>
                </div>
              )}
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  )
}

/* ================= block views ================= */

function BlockView(props: {
  block: Block
  accent: Accent
  elapsed: number
  paused: boolean
  motionPaused: boolean
  counted: Record<string, number>
  onPause: (p: boolean) => void
  onSkipRest: () => void
  onExtendRest: () => void
  onEndSet: (amount: number) => void
  circuitStep: number
  onCircuitStep: (step: number) => void
  alternateLunges: boolean
  onAlternateLunges: (value: boolean) => void
  onConfirmCheck: (exIdx: number, completed: boolean, usedModifier: boolean) => void
  recFor: (exIdx: number) => Recommendation | null
  lastTime: LastSets[]
  onSaveLog: (exIdx: number, entries: SetEntry[], skippedAll: boolean, override: boolean, advanceAfter?: boolean) => void
  results: Record<number, ExerciseResult>
  onSetWeight: (exIdx: number, setNo: number, totalSets: number, weight: number | null) => void
  onSetReps: (exIdx: number, setNo: number, totalSets: number, reps: number) => void
  onSetRir: (exIdx: number, setNo: number, totalSets: number, rir: number | null) => void
  guardian: { entered: number; safe: number; exIdx: number } | null
  setGuardian: (g: { entered: number; safe: number; exIdx: number } | null) => void
  guardianFactor: number
  summary: { quality: number; streak: number; deltas: string[]; sessionId: string; completedAt: string | null } | null
  sessionDate: string
  onShowStats: () => void
  onFinishExit: () => void
  alreadyFinished?: ReactNode
}) {
  const { block, accent } = props
  const { language } = useLanguage()
  const t = (value: string): string => shownExerciseName(value, language) ?? translateInterfaceText(value, language)

  if (block.kind === 'warmup') {
    const remaining = Math.max(0, block.duration - props.elapsed)
    return (
      <CenterCard accent={accent}>
        <p className="font-mono text-[11px] font-bold tracking-widest text-ink-faint uppercase">{t('Warm-up')}</p>
        <p className="mt-2 text-[15px] leading-relaxed font-semibold text-ink">{t(block.text)}</p>
        <p className="mt-4 font-mono text-5xl font-bold" style={{ color: accent.deep }}>
          {Math.ceil(remaining)}s
        </p>
        <div className="mt-5 flex flex-wrap items-center justify-center gap-2">
          <PauseButton paused={props.paused} onPause={props.onPause} accent={accent} />
          <GhostButton onClick={props.onSkipRest}>{t('Skip')}</GhostButton>
          {props.alreadyFinished}
        </div>
      </CenterCard>
    )
  }

  if (block.kind === 'check') {
    const parts = block.exercise.notes.split('|').map((part) => part.trim()).filter(Boolean)
    const focusT25 = isFocusT25Name(block.exercise.name)
    return (
      <CenterCard accent={accent}>
        <p className="font-mono text-[11px] font-bold tracking-widest text-ink-faint uppercase">{t('Secondary session')}</p>
        <div className="mx-auto mt-4 grid h-20 w-20 place-items-center rounded-full text-4xl text-white shadow-[0_20px_45px_-20px_rgba(13,148,136,.9)]" style={{ background: accent.gradient }}>✓</div>
        <h2 className="mt-4 font-display text-2xl font-bold text-ink">{t(block.exercise.name)}</h2>
        {parts.slice(1).map((part) => <p key={part} className="mt-2 text-sm font-semibold leading-relaxed text-ink-soft">{t(part)}</p>)}
        {focusT25 ? (
          <div className="mt-6 grid gap-2">
            <GradientButton accent={accent} onClick={() => props.onConfirmCheck(block.exIdx, true, false)}>
              {t('Completed full version')}
            </GradientButton>
            <GhostButton onClick={() => props.onConfirmCheck(block.exIdx, true, true)}>
              {t('Completed with modifier')}
            </GhostButton>
            <button type="button" onClick={() => props.onConfirmCheck(block.exIdx, false, false)} className="px-4 py-2 text-xs font-black text-ink-faint">
              {t('Not completed')}
            </button>
          </div>
        ) : (
          <div className="mt-6 grid gap-2 sm:grid-cols-2">
            <GradientButton accent={accent} onClick={() => props.onConfirmCheck(block.exIdx, true, false)}>
              {t('Mark complete')}
            </GradientButton>
            <GhostButton onClick={() => props.onConfirmCheck(block.exIdx, false, false)}>
              {t('Skip today')}
            </GhostButton>
          </div>
        )}
        {props.alreadyFinished && <div className="mt-3 flex justify-center">{props.alreadyFinished}</div>}
      </CenterCard>
    )
  }

  if (block.kind === 'set') {
    const e = block.exercise
    if (!usesAutomaticCadence(e)) {
      const timed = block.timed
      const amount = timed != null ? Math.min(timed, Math.max(0, Math.floor(props.elapsed))) : block.targetReps ?? 0
      const step = props.circuitStep
      const movement = timed == null && isPostureCircuit(e) ? postureCircuit.steps[step] : null
      return (
        <CenterCard accent={accent}>
          <p className="font-mono text-[11px] font-bold tracking-widest text-ink-faint uppercase">
            {block.groupLabel ? `${block.groupLabel} · ` : ''}{t(e.name)} · {block.groupLabel ? `${t('Round')} ` : ''}{block.setNo}/{block.totalSets}
            {block.side ? ` · ${t(block.side === 'left' ? 'Left side' : 'Right side')}` : ''}
          </p>
          <GuidedMotion block={block} elapsed={props.elapsed} paused={props.motionPaused} circuitStep={step} />
          {timed != null ? (
            <RestRing accent={accent} remaining={Math.max(0, timed - props.elapsed)} total={timed} label={t('Remaining')} />
          ) : movement ? (
            <p aria-live="polite" className="mt-2 font-mono text-2xl font-bold" style={{ color: accent.deep }}>
              {t(`${movement.amount} ${movement.unit}`)}
              <span className={`block text-sm font-semibold text-ink-faint ${movement.perSide ? '' : 'invisible'}`}>{t('per side')}</span>
            </p>
          ) : (
            <p className="mt-4 font-mono text-2xl font-bold" style={{ color: accent.deep }}>
              {t('Target')} · {amount} {e.rep_unit === 'metres' ? 'm' : t(e.rep_unit === 'steps' ? 'Steps' : 'Rounds')}
            </p>
          )}
          <div className="mt-3 flex flex-wrap items-center justify-center gap-2 max-[360px]:gap-1 max-[360px]:*:px-2">
            <PauseButton paused={props.paused} onPause={props.onPause} accent={accent} />
            {movement && (
              <GhostButton className="min-h-11 min-w-11" ariaDisabled={step === 0} onClick={() => props.onCircuitStep(step - 1)}>
                <ChevronLeftIcon className="h-5 w-4" /><span className="sr-only">{t('Previous')}</span>
              </GhostButton>
            )}
            {movement && step + 1 < postureCircuit.steps.length
              ? <GhostButton onClick={() => props.onCircuitStep(step + 1)}>{t('Next')}</GhostButton>
              : <GhostButton onClick={() => props.onEndSet(amount)}>{t('Done')}</GhostButton>}
            {props.alreadyFinished}
          </div>
        </CenterCard>
      )
    }
    // Alternating, the big number is the working leg's rep and the set records what both legs have done.
    const leg = block.alternating ? alternatingLeg(countedRep(props.elapsed, e, true) ?? 0) : null
    const rep = leg ? leg.rep : Math.min(
      block.targetReps ?? 999,
      Math.floor(props.elapsed / block.repDuration) + 1,
    )
    const endAt = leg ? leg.done : rep
    const side = block.side ?? (leg && props.elapsed > 0.1 ? leg.side : null)
    return (
      <CenterCard accent={accent}>
        <p className="font-mono text-[11px] font-bold tracking-widest text-ink-faint uppercase">
          {block.groupLabel ? `${block.groupLabel} · ${t('Round')}` : t('Set')} {block.setNo} {t('of')} {block.totalSets}
          {side ? ` · ${t(side === 'left' ? 'Left side' : 'Right side')}` : ''}
        </p>
        {block.side !== 'right' && canAlternateSides(e) && (
          <label className="mx-auto mt-2 flex w-fit items-center gap-2 rounded-full border border-white/80 bg-white/60 px-3 py-1.5 text-xs font-bold text-ink-soft">
            <input type="checkbox" checked={props.alternateLunges} onChange={(event) => props.onAlternateLunges(event.target.checked)} className="h-4 w-4" style={{ accentColor: accent.deep }} />
            {t('Alternate legs')}
          </label>
        )}
        <h2 className="mt-1 font-display text-2xl leading-tight font-bold text-ink">{t(e.name)}</h2>
        {e.tempo_note && <p className="mt-1 text-xs font-semibold text-ink-soft">{e.tempo_note}</p>}
        <GuidedMotion block={block} elapsed={props.elapsed} paused={props.motionPaused} />
        <div className="my-2 sm:my-4">
          <motion.p
            key={rep}
            initial={{ scale: 0.8, opacity: 0.6 }}
            animate={{ scale: 1, opacity: 1 }}
            className="font-mono text-6xl font-bold sm:text-7xl"
            style={{ color: accent.deep }}
          >
            {rep}
          </motion.p>
          <p className="font-mono text-sm font-semibold text-ink-faint">
            {block.targetReps != null ? `${t('of')} ${block.targetReps}` : t('to failure, tap done')}
          </p>
        </div>
        <div className="flex flex-wrap items-center justify-center gap-2">
          <PauseButton paused={props.paused} onPause={props.onPause} accent={accent} />
          {block.targetReps == null && (
            <GradientButton accent={accent} onClick={() => props.onEndSet(endAt)}>
              {t('Done at')} {endAt}
            </GradientButton>
          )}
          {block.targetReps != null && (
            <GhostButton onClick={() => props.onEndSet(endAt)}>
              {t('End set at')} {endAt}
            </GhostButton>
          )}
          {props.alreadyFinished}
        </div>
      </CenterCard>
    )
  }

  if (block.kind === 'side_switch') {
    const remaining = Math.max(0, block.duration - props.elapsed)
    return (
      <CenterCard accent={accent}>
        <p className="font-mono text-[11px] font-bold tracking-widest text-ink-faint uppercase">{t('Change legs')}</p>
        <h2 className="mt-2 font-display text-2xl font-black text-ink">{t(block.exercise.name)}</h2>
        <RestRing accent={accent} remaining={remaining} total={block.duration} label={t('Right side')} />
        {props.alreadyFinished && <div className="mt-4 flex justify-center">{props.alreadyFinished}</div>}
      </CenterCard>
    )
  }

  if (block.kind === 'rest') {
    const remaining = Math.max(0, block.duration - props.elapsed)
    const existing = props.results[block.exIdx]
    const recommendation = props.recFor(block.exIdx)
    const captured = prefillSetWeight(
      existing?.sets.map((set) => set.weight) ?? [],
      block.afterSet,
      existing?.weight,
      weightOfSet(block.afterSet, props.lastTime[block.exIdx]) ?? recommendation?.weight,
    )
    const targetReps = Math.round((block.exercise.rep_min + block.exercise.rep_max) / 2)
    const countedReps = prefillSetReps(
      existing?.sets.map((set) => set.reps) ?? [],
      block.afterSet,
      countedRepsForSet(props.counted, block.exIdx, block.afterSet, block.exercise.per_side),
      targetReps,
    )
    const captureReps = block.exercise.rep_unit === 'reps'
    const descriptor = descriptorForExercise(block.exercise)
    const captureRir = (captureReps || block.exercise.rep_unit === 'max') && descriptor.fields.includes('rir')
    return (
      <CenterCard accent={accent}>
        <p className="font-mono text-[11px] font-bold tracking-widest text-ink-faint uppercase">
          {t(block.workGroupTransition ? 'Next in group' : block.groupLabel ? 'Rest after round' : 'Rest')}
        </p>
        <RestRing accent={accent} remaining={remaining} total={block.duration} label={`${t('next')}: ${translatedNextLabel(block.nextLabel, t)}`} />
        {!block.reviewExercise && (block.captureLoad || captureReps || captureRir) && (
          <RestSetCapture
            key={`${block.exIdx}:${block.afterSet}`}
            accent={accent}
            exerciseName={t(block.exercise.name)}
            descriptor={descriptor}
            setNo={block.afterSet}
            weight={captured}
            recommended={recommendation?.weight ?? null}
            last={props.lastTime[block.exIdx].get(block.afterSet)}
            weightStep={block.exercise.increment_kg}
            captureWeight={block.captureLoad}
            reps={countedReps}
            targetReps={targetReps}
            captureReps={captureReps}
            captureRir={captureRir}
            rir={existing?.sets[block.afterSet - 1]?.rir ?? null}
            onWeightChange={(weight) => props.onSetWeight(block.exIdx, block.afterSet, block.exercise.planned_sets, weight)}
            onRepsChange={(reps) => props.onSetReps(block.exIdx, block.afterSet, block.exercise.planned_sets, reps)}
            onRirChange={(rir) => props.onSetRir(block.exIdx, block.afterSet, block.exercise.planned_sets, rir)}
          />
        )}
        {block.reviewExercise && !existing?.finalized && (
          <LogCard
            {...props}
            exIdx={block.exIdx}
            exercise={block.exercise}
            embedded
          />
        )}
        {block.reviewExercise && existing?.finalized && (
          <p className="mx-auto mt-4 max-w-sm rounded-2xl bg-emerald-500/10 px-4 py-3 text-sm font-black text-emerald-800">
            ✓ {t('Exercise saved. Rest continues.')}
          </p>
        )}
        <div className="mt-4 flex flex-wrap items-center justify-center gap-2">
          <GhostButton onClick={props.onExtendRest}>+30s</GhostButton>
          {canAdvanceRest(block, existing?.finalized) && (
            <GradientButton accent={accent} onClick={props.onSkipRest}>
              {t(block.reviewExercise ? 'Continue' : 'Skip')}
            </GradientButton>
          )}
          {props.alreadyFinished}
        </div>
      </CenterCard>
    )
  }

  if (block.kind === 'log') {
    return <LogCard {...props} exIdx={block.exIdx} exercise={block.exercise} />
  }

  /* done */
  return (
    <CenterCard accent={accent}>
      <p className="font-mono text-[11px] font-bold tracking-widest text-ink-faint uppercase">{t('Session complete')}</p>
      {props.summary && (
        <>
          <p className="mt-3 font-mono text-6xl font-bold" style={{ color: accent.deep }}>
            {(props.summary.quality * 100).toFixed(0)}%
          </p>
          <p className="mt-1 text-sm font-semibold text-ink-soft">{t('plan quality')}</p>
          <div className="mt-4 flex flex-wrap justify-center gap-1.5">
            <AccentChip accent={accent} solid>
              🔥 {props.summary.streak} {t('day streak').toUpperCase()}
            </AccentChip>
            {props.summary.deltas.map((d) => (
              <AccentChip key={d} accent={ACCENTS.emerald}>
                {d.toUpperCase()}
              </AccentChip>
            ))}
          </div>
          {props.summary.completedAt && <PostWorkoutRecoveryPrompt completedAt={props.summary.completedAt} date={props.sessionDate} />}
        </>
      )}
      <div className="mt-6">
        {props.summary && <GhostButton onClick={props.onShowStats} className="mb-2 w-full">{t('Workout stats at a glance')}</GhostButton>}
        <GradientButton accent={accent} onClick={props.onFinishExit} className="w-full">
          {t('Back to calendar')}
        </GradientButton>
      </div>
    </CenterCard>
  )
}

function PostWorkoutRecoveryPrompt({ completedAt, date }: { completedAt: string; date: string }) {
  const { language } = useLanguage()
  const { data } = useStore()
  const foodStore = useFoodStore()
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), 30_000)
    return () => window.clearInterval(timer)
  }, [])
  const persona = bespokePersonaFor(data.profile)
  const day = new Date(`${date}T12:00:00`)
  const weekday = day.getDay() === 0 ? 7 : day.getDay()
  const mealTarget = persona ? postWorkoutMealTargetFor(persona, weekday) : null
  const protocol = persona ? ATHLETE_SUPPORT_PROTOCOLS[persona] : null
  const whey = [...foodStore.foods]
    .filter((food) => food.protein_100 != null && food.protein_100 > 0 && /whey|zer|เวย์/i.test(`${food.name} ${food.brand ?? ''} ${Object.values(food.names_i18n).join(' ')}`))
    .sort((left, right) => Number(/leesport/i.test(`${right.name} ${right.brand ?? ''}`)) - Number(/leesport/i.test(`${left.name} ${left.brand ?? ''}`)))[0]
  const quickProteinTarget = protocol
    ? Math.round((protocol.clusterDextrin.proteinAndCarbProteinG[0] + protocol.clusterDextrin.proteinAndCarbProteinG[1]) / 2)
    : null
  const wheyPowderG = whey?.protein_100 != null && quickProteinTarget != null
    ? powderGramsForProtein(whey.protein_100, quickProteinTarget)
    : null
  const hasSpecificMealTarget = Boolean(!mealTarget?.normalBalancedMeal && mealTarget?.proteinG && mealTarget.carbsG)
  const hasProductLabelCorrection = Boolean(wheyPowderG && whey && quickProteinTarget)
  const text = language === 'ro'
    ? {
        eyebrow: 'RECUPERAREA A ÎNCEPUT',
        title: 'Reîncarcă fără grabă',
        body: mealTarget?.normalBalancedMeal
          ? 'Sesiunea de azi cere o masă normală și echilibrată. Urmează masa planificată.'
          : hasSpecificMealTarget && mealTarget?.proteinG && mealTarget.carbsG
            ? `Ținta mesei după sesiunea de azi: ${mealTarget.proteinG[0]}–${mealTarget.proteinG[1]} g proteine · ${mealTarget.carbsG[0]}–${mealTarget.carbsG[1]} g carbohidrați.`
            : 'Țintește proteine de calitate și carbohidrați potriviți volumului antrenamentului în următoarele două ore.',
        fast: hasProductLabelCorrection && wheyPowderG && whey && quickProteinTarget
          ? `Corecție rapidă după eticheta produsului salvat: ${wheyPowderG} g ${whey.brand || whey.name} oferă aproximativ ${quickProteinTarget} g proteine. Adaugă cluster dextrin doar după deficitul rămas.`
          : 'Rapid: whey isolate cu cluster dextrin când masa planificată este la peste două ore. Altfel, urmează masa planificată.',
        context: 'Dacă urmează alt antrenament greu în mai puțin de patru ore, prioritizează carbohidrații și hidratarea.',
        remaining: 'minute rămase în fereastra principală',
        passed: 'Fereastra de două ore a trecut. Totalul zilei rămâne cel mai important.',
        note: 'Nu este un prag anabolic de la minut la minut.',
      }
    : language === 'th'
      ? {
          eyebrow: 'เริ่มการฟื้นตัวแล้ว',
          title: 'เติมพลังโดยไม่ต้องรีบ',
          body: mealTarget?.normalBalancedMeal
            ? 'วันนี้ให้รับประทานมื้อสมดุลตามแผนตามปกติ'
            : hasSpecificMealTarget && mealTarget?.proteinG && mealTarget.carbsG
              ? `เป้าหมายมื้อหลังการฝึกวันนี้: โปรตีน ${mealTarget.proteinG[0]}–${mealTarget.proteinG[1]} กรัม · คาร์โบไฮเดรต ${mealTarget.carbsG[0]}–${mealTarget.carbsG[1]} กรัม`
              : 'รับโปรตีนคุณภาพและคาร์โบไฮเดรตตามปริมาณการฝึกภายในสองชั่วโมง',
          fast: hasProductLabelCorrection && wheyPowderG && whey && quickProteinTarget
            ? `ตัวเลือกเร็วจากฉลากอาหารที่บันทึกไว้: ${wheyPowderG} กรัม ${whey.brand || whey.name} ให้โปรตีนประมาณ ${quickProteinTarget} กรัม เติมคลัสเตอร์เดกซ์ทรินตามส่วนที่ยังขาดเท่านั้น`
            : 'ถ้ามื้อที่วางแผนไว้อีกเกินสองชั่วโมง ใช้เวย์ไอโซเลตกับคลัสเตอร์เดกซ์ทริน มิฉะนั้นให้กินมื้อที่วางแผนไว้',
          context: 'หากมีการฝึกหนักอีกครั้งภายในสี่ชั่วโมง ให้เน้นคาร์โบไฮเดรตและน้ำ',
          remaining: 'นาทีที่เหลือในช่วงสำคัญ',
          passed: 'ช่วงสองชั่วโมงผ่านไปแล้ว ปริมาณอาหารตลอดวันยังสำคัญที่สุด',
          note: 'นี่ไม่ใช่เส้นตายรายนาที',
        }
      : {
          eyebrow: 'RECOVERY STARTED',
          title: 'Refuel without rushing',
          body: mealTarget?.normalBalancedMeal
            ? 'Today calls for a normal balanced meal. Follow the planned meal.'
            : hasSpecificMealTarget && mealTarget?.proteinG && mealTarget.carbsG
              ? `Today’s post-session meal target: ${mealTarget.proteinG[0]}–${mealTarget.proteinG[1]} g protein · ${mealTarget.carbsG[0]}–${mealTarget.carbsG[1]} g carbohydrate.`
              : 'Aim for quality protein and carbohydrate matched to the session within two hours.',
          fast: hasProductLabelCorrection && wheyPowderG && whey && quickProteinTarget
            ? `Fast correction from the saved product label: ${wheyPowderG} g ${whey.brand || whey.name} provides about ${quickProteinTarget} g protein. Add cluster dextrin only for the remaining gap.`
            : 'If the planned meal is more than two hours away, use whey isolate with cluster dextrin. Otherwise eat the planned meal.',
          context: 'If another hard session starts within four hours, prioritize carbohydrate and hydration.',
          remaining: 'minutes left in the high-value window',
          passed: 'The two-hour window has passed. The full day still matters most.',
          note: 'This is not a minute-by-minute anabolic cliff.',
        }
  const remaining = Math.max(0, Math.ceil((Date.parse(completedAt) + 120 * 60_000 - now) / 60_000))
  return (
    <div className="mt-5 rounded-2xl border border-emerald-200/70 bg-gradient-to-br from-emerald-50/95 to-cyan-50/90 p-4 text-left shadow-[0_18px_42px_-30px_rgba(16,185,129,.75)]">
      <div className="flex items-start justify-between gap-3">
        <div>
          <p className="font-mono text-[8px] font-black tracking-[.16em] text-emerald-700">{text.eyebrow}</p>
          <h3 className="mt-1 font-display text-lg font-black text-ink">{text.title}</h3>
        </div>
        <div className="shrink-0 rounded-xl bg-white/75 px-2.5 py-2 text-center shadow-sm">
          <p className="font-mono text-xl font-black text-emerald-700">{remaining || '✓'}</p>
          <p className="max-w-16 text-[6px] leading-tight font-black text-ink-faint uppercase">{remaining ? text.remaining : text.passed}</p>
        </div>
      </div>
      <p className="mt-2 text-[11px] leading-relaxed font-bold text-ink">{text.body}</p>
      <p className="mt-2 text-[10px] leading-relaxed font-semibold text-ink-soft">{text.fast}</p>
      <p className="mt-2 text-[9px] leading-relaxed font-semibold text-cyan-800">{text.context}</p>
      <p className="mt-2 text-[8px] font-semibold text-ink-faint">{text.note}</p>
    </div>
  )
}

function CenterCard({ accent, children }: { accent: Accent; children: React.ReactNode }) {
  return (
    <div
      className="glass breathe rounded-3xl p-4 text-center sm:p-8"
      style={{ '--glow-soft': accent.glowSoft, '--glow-strong': accent.glowStrong } as React.CSSProperties}
    >
      {children}
    </div>
  )
}

function PauseButton({ paused, onPause, accent }: { paused: boolean; onPause: (p: boolean) => void; accent: Accent }) {
  return paused ? (
    <GradientButton accent={accent} onClick={() => onPause(false)}>
      Resume
    </GradientButton>
  ) : (
    <GhostButton onClick={() => onPause(true)}>Pause</GhostButton>
  )
}

function RestRing({ accent, remaining, total, label }: { accent: Accent; remaining: number; total: number; label: string }) {
  const frac = total > 0 ? remaining / total : 0
  const R = 64
  const C = 2 * Math.PI * R
  return (
    <div className="relative mx-auto mt-3 h-36 w-36 sm:mt-4 sm:h-40 sm:w-40">
      <svg viewBox="0 0 160 160" className="h-full w-full -rotate-90">
        <circle cx="80" cy="80" r={R} fill="none" stroke="rgba(26,26,34,0.08)" strokeWidth="10" />
        <circle
          cx="80"
          cy="80"
          r={R}
          fill="none"
          stroke={accent.bright}
          strokeWidth="10"
          strokeLinecap="round"
          strokeDasharray={C}
          strokeDashoffset={C * (1 - frac)}
          style={{ filter: `drop-shadow(0 0 10px ${accent.glowStrong})`, transition: 'stroke-dashoffset 0.15s linear' }}
        />
      </svg>
      <div className="absolute inset-0 flex flex-col items-center justify-center">
        <p className="font-mono text-4xl font-bold" style={{ color: accent.deep }}>
          {clockText(remaining)}
        </p>
        <p className="max-w-[8.5rem] px-1 text-center text-[9px] leading-tight font-semibold text-ink-faint">{label}</p>
      </div>
    </div>
  )
}

function RestSetCapture({
  accent,
  descriptor,
  exerciseName,
  setNo,
  weight,
  recommended,
  last,
  weightStep,
  captureWeight,
  reps,
  targetReps,
  captureReps,
  captureRir,
  rir,
  onWeightChange,
  onRepsChange,
  onRirChange,
}: {
  accent: Accent
  descriptor: ReturnType<typeof descriptorForExercise>
  exerciseName: string
  setNo: number
  weight: number | null
  recommended: number | null
  last: WorkoutLog | undefined
  weightStep: number
  captureWeight: boolean
  reps: number
  targetReps: number
  captureReps: boolean
  captureRir: boolean
  rir: number | null
  onWeightChange: (weight: number | null) => void
  onRepsChange: (reps: number) => void
  onRirChange: (rir: number | null) => void
}) {
  const { language } = useLanguage()
  const t = (text: string): string => translateInterfaceText(text, language)
  const { data } = useStore()
  const loadTip = useLoadTip(data.profile?.user_id ?? data.settings?.user_id, descriptor.loadTip)
  const [draft, setDraft] = useState(weight == null ? '' : String(weight))
  const [repDraft, setRepDraft] = useState(String(reps))
  const updateWeight = (next: number | null) => {
    const safe = next == null || !Number.isFinite(next) ? null : Math.max(0, Math.round(next * 100) / 100)
    setDraft(safe == null ? '' : String(safe))
    onWeightChange(safe)
  }
  const stepWeight = (up: boolean) => updateWeight(steppedWeight(Number(draft.replace(',', '.')) || 0, up, weightStep, descriptor))
  const updateReps = (next: number) => {
    const safe = Math.max(0, Math.min(999, Math.round(Number.isFinite(next) ? next : 0)))
    setRepDraft(String(safe))
    onRepsChange(safe)
  }

  return (
    <div className="mx-auto mt-4 max-w-sm rounded-[1.4rem] border border-white/85 bg-white/68 p-3 text-left shadow-[0_14px_32px_-24px_rgba(76,29,149,.75)]">
      <div className="flex items-start justify-between gap-2"><div><p className="font-mono text-[8px] font-black tracking-[0.15em] text-violet-700 uppercase">{t('Log this set during the break')}</p><p className="mt-0.5 truncate text-xs font-black text-ink">{exerciseName} · {t('Set')} {setNo}</p></div>{recommended != null && <span className="shrink-0 rounded-full px-2 py-1 font-mono text-[8px] font-black" style={{ background: accent.wash, color: accent.deep }}>{t('Suggested')} {recommended}</span>}</div>
      <LastTimeLine log={last} descriptor={descriptor} />
      <div className="mt-2 grid gap-2">
        {captureReps && <div><div className="mb-1 flex items-center justify-between"><span className="font-mono text-[8px] font-black tracking-wide text-ink-faint uppercase">{t('Actual reps')}</span><span className="font-mono text-[8px] font-bold text-ink-faint">{t('Target')} {targetReps}</span></div><div className="grid grid-cols-[2.25rem_minmax(0,1fr)_2.25rem] items-center gap-1.5"><button type="button" onClick={() => updateReps((Number(repDraft) || 0) - 1)} className="grid h-10 place-items-center rounded-xl bg-ink/6 font-mono text-lg font-black text-ink">−</button><input aria-label={t('Actual reps')} inputMode="numeric" type="number" min="0" placeholder="0" value={repDraft} onFocus={() => { if (reps === 0) setRepDraft('') }} onChange={(event) => { setRepDraft(event.target.value); const parsed = Number(event.target.value); if (Number.isFinite(parsed)) onRepsChange(Math.max(0, Math.round(parsed))) }} onBlur={() => updateReps(Number(repDraft))} className="w-full rounded-xl border border-cyan-200/70 bg-white/90 px-2 py-2 text-center font-mono text-xl font-black text-ink outline-none focus:ring-2 focus:ring-cyan-300" /><button type="button" onClick={() => updateReps((Number(repDraft) || 0) + 1)} className="grid h-10 place-items-center rounded-xl font-mono text-lg font-black text-white" style={{ background: accent.gradient }}>+</button></div></div>}
        {(captureWeight || captureRir) && <div className={`relative grid items-end gap-2 ${captureWeight && captureRir ? 'grid-cols-[minmax(0,1fr)_4rem]' : ''}`}>
          {loadTip.popup}
          {captureWeight && <div><span className="mb-1 block font-mono text-[8px] font-black tracking-wide text-ink-faint uppercase">{t(descriptor.loadIsPerDumbbell ? 'Kg / dumbbell' : 'Weight used')}</span><div className="grid grid-cols-[2rem_minmax(0,1fr)_2rem] items-center gap-1.5"><button type="button" onClick={() => stepWeight(false)} className="grid h-10 place-items-center rounded-xl bg-ink/6 font-mono text-lg font-black text-ink">−</button><label className="relative min-w-0"><span className="sr-only">{t('Weight used in kilograms')}</span><input inputMode="decimal" type="text" value={draft} onFocus={() => { loadTip.onFocus(); if (weight === 0) setDraft('') }} onChange={(event) => { const next = event.target.value.replace(/[^\d.,]/g, ''); setDraft(next); const parsed = Number(next.replace(',', '.')); onWeightChange(next === '' || !Number.isFinite(parsed) ? null : parsed) }} onBlur={() => { loadTip.onBlur(); updateWeight(draft === '' && weight !== 0 ? null : Number(draft.replace(',', '.'))) }} placeholder="0" className="w-full min-w-0 rounded-xl border border-violet-200/70 bg-white/90 py-2 pr-7 pl-2 text-center font-mono text-xl font-black text-ink outline-none focus:ring-2 focus:ring-violet-300" /><span className="pointer-events-none absolute inset-y-0 right-1.5 flex items-center font-mono text-[8px] font-black text-ink-faint">KG</span></label><button type="button" onClick={() => stepWeight(true)} className="grid h-10 place-items-center rounded-xl font-mono text-lg font-black text-white" style={{ background: accent.gradient }}>+</button></div></div>}
          {captureRir && <GuidedRirInput value={rir} onChange={onRirChange} />}
        </div>}
      </div>
    </div>
  )
}

function LastTimeLine({ log, descriptor }: { log: WorkoutLog | undefined; descriptor: ReturnType<typeof descriptorForExercise> }) {
  const { language } = useLanguage()
  const t = (value: string): string => translateInterfaceText(value, language)
  return log && <p className="my-1 text-xs font-semibold text-ink-soft">{t(`Last time ${t(shortFacts(factsFromLog(log), descriptor))}`)}</p>
}

/* ---------------- 2-tap log ---------------- */

function LogCard(props: {
  exIdx: number
  exercise: PlannedExercise
  accent: Accent
  counted: Record<string, number>
  recFor: (exIdx: number) => Recommendation | null
  lastTime: LastSets[]
  onSaveLog: (exIdx: number, entries: SetEntry[], skippedAll: boolean, override: boolean, advanceAfter?: boolean) => void
  results: Record<number, ExerciseResult>
  guardian: { entered: number; safe: number; exIdx: number } | null
  setGuardian: (g: { entered: number; safe: number; exIdx: number } | null) => void
  guardianFactor: number
  embedded?: boolean
  alreadyFinished?: ReactNode
}) {
  const { exIdx, exercise: e, accent } = props
  const { data } = useStore()
  const { language } = useLanguage()
  const t = (value: string): string => translateInterfaceText(value, language)
  const rec = props.recFor(exIdx)
  const last = props.lastTime[exIdx]
  const existing = props.results[exIdx]
  const descriptor = descriptorForExercise(e)
  const timed = timedSeconds(e) != null
  const [sets, setSets] = useState<SetEntry[]>(() => [...Array(e.planned_sets)].map((_, index) => {
    const counted = countedRepsForSet(props.counted, exIdx, index + 1, e.per_side)
    return {
      weight: descriptor.fields.includes('signedLoad')
        ? prefillSetWeight(
            existing?.sets.map((set) => set.weight) ?? [],
            index + 1,
            existing?.weight,
            weightOfSet(index + 1, last) ?? rec?.weight ?? (descriptor.kind === 'bodyweight' ? 0 : null),
          )
        : null,
      reps: timed ? existing?.sets[index]?.reps ?? null : descriptor.fields.includes('reps')
        ? prefillSetReps(existing?.sets.map((set) => set.reps) ?? [], index + 1, counted, Math.round((e.rep_min + e.rep_max) / 2))
        : null,
      rir: existing?.sets[index]?.rir ?? null,
      durationSeconds: existing?.sets[index]?.durationSeconds
        ?? (descriptor.fields.includes('duration') && timed ? counted : null),
      distanceMeters: existing?.sets[index]?.distanceMeters
        ?? (descriptor.fields.includes('distance') && e.rep_unit === 'metres' ? counted : null),
      contacts: existing?.sets[index]?.contacts
        ?? (descriptor.fields.includes('contacts') && !timed ? counted : null),
      rounds: existing?.sets[index]?.rounds
        ?? (descriptor.fields.includes('rounds') && e.rep_unit === 'rounds' ? counted : null),
      workSeconds: existing?.sets[index]?.workSeconds ?? (descriptor.fields.includes('work') && timed ? counted : null),
      recoverySeconds: existing?.sets[index]?.recoverySeconds ?? null,
    }
  }))
  const [overridden, setOverridden] = useState(false)
  const canSave = descriptor.supported
    && sets.length === e.planned_sets
    && sets.every((set) => isValidExerciseFacts(set, descriptor))

  const trySave = (): void => {
    if (!canSave) return
    const entered = Math.max(0, ...sets.map((set) => set.weight).filter((value): value is number => value != null))
    if (entered > 0 && rec) {
      const verdict = guardianCheck(entered, rec, props.guardianFactor)
      if (verdict.triggered && !overridden) {
        props.setGuardian({ entered, safe: verdict.safeLoad, exIdx })
        return
      }
    }
    props.onSaveLog(exIdx, sets, false, overridden, !props.embedded)
  }

  const content = (
    <>
      <p className="font-mono text-[11px] font-bold tracking-widest text-ink-faint uppercase">Log it</p>
      <h2 className="mt-1 font-display text-xl font-bold text-ink">{e.name}</h2>
      {rec?.weight != null && (
        <p className="mt-1 text-xs font-semibold" style={{ color: accent.deep }}>
          {rec.reason}
        </p>
      )}

      {descriptor.fields.includes('signedLoad') && e.increment_kg > 0 && <p className="mt-3 rounded-xl bg-violet-500/8 px-3 py-2 text-[10px] font-semibold text-violet-800">{t('Loads were captured during each rest. Correct any set below before saving.')}</p>}

      <div className="mt-4 space-y-2">
        {sets.map((set, i) => (
          <div key={i} className="rounded-2xl bg-white/55 p-2 text-left">
            <span className="mb-2 block font-mono text-[10px] font-black text-ink-soft">{t('Set')} {i + 1}</span>
            <LastTimeLine log={last.get(i + 1)} descriptor={descriptor} />
            <ExerciseFactFields
              ownerID={data.profile?.user_id ?? data.settings?.user_id}
              guided
              descriptor={descriptor}
              value={set}
              weightStep={e.increment_kg}
              onChange={(patch) => setSets((current) => current.map(
                (value, index) => index === i ? { ...value, ...patch } : value,
              ))}
            />
          </div>
        ))}
      </div>

      <div className="mt-5 flex gap-2">
        <GhostButton className="flex-1" onClick={() => props.onSaveLog(exIdx, sets, true, false, !props.embedded)}>
          Skipped
        </GhostButton>
        <GradientButton accent={accent} className="flex-[2]" onClick={trySave} disabled={!canSave}>
          Save & continue
        </GradientButton>
      </div>
      {!props.embedded && props.alreadyFinished && <div className="mt-3 flex justify-center">{props.alreadyFinished}</div>}

      {/* Overload Guardian */}
      <Sheet open={props.guardian?.exIdx === exIdx && !!props.guardian} onClose={() => props.setGuardian(null)}>
        {props.guardian && (
          <div>
            <AccentChip accent={ACCENTS.amber} solid>
              OVERLOAD GUARDIAN
            </AccentChip>
            <h3 className="mt-3 font-display text-xl font-bold text-ink">
              {`${props.guardian.entered} kg is a big jump`}
            </h3>
            <p className="mt-2 text-sm leading-relaxed font-medium text-ink-soft">
              Muscle strength adapts faster than tendons and connective tissue, whose collagen
              remodels on a weeks-to-months timescale. Sudden load spikes raise tendinopathy and
              strain risk while adding little extra hypertrophy stimulus.
            </p>
            <div className="mt-4 flex gap-2">
              <GradientButton
                accent={ACCENTS.amber}
                className="flex-1"
                onClick={() => {
                  setSets((current) => current.map((set) => ({
                    ...set,
                    weight: set.weight != null && set.weight > (props.guardian?.safe ?? set.weight)
                      ? (props.guardian?.safe ?? set.weight)
                      : set.weight,
                  })))
                  props.setGuardian(null)
                }}
              >
                Use {props.guardian.safe} kg
              </GradientButton>
              <GhostButton
                className="flex-1"
                onClick={() => {
                  setOverridden(true)
                  props.setGuardian(null)
                }}
              >
                Override anyway
              </GhostButton>
            </div>
            <p className="mt-2 text-center text-[11px] font-medium text-ink-faint">
              Overrides are logged and ding Joint Health slightly.
            </p>
          </div>
        )}
      </Sheet>
    </>
  )
  return props.embedded
    ? <div className="mx-auto mt-4 max-h-[45dvh] max-w-sm overflow-y-auto rounded-[1.5rem] border border-white/85 bg-white/72 p-4 text-center shadow-[0_16px_34px_-26px_rgba(76,29,149,.9)]">{content}</div>
    : <CenterCard accent={accent}>{content}</CenterCard>
}
