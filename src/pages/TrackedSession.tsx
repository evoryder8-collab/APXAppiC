import { performedWorkoutDay } from '../lib/workoutTimingMetadata'
import { useEffect, useMemo, useRef, useState } from 'react'
import { useNavigate, useParams, useSearchParams } from 'react-router-dom'
import { useReducedMotion } from 'framer-motion'
import { GlassCard, GradientButton, GhostButton, BackLink, Sheet } from '../components/ui'
import { ACCENTS } from '../lib/theme'
import { translateInterfaceText, useLanguage } from '../lib/i18n'
import { useStore } from '../store/AppStore'
import { timeZoneFromSettings, zonedClock } from '../lib/mealTiming'
import { planForDate, type PlannedDay } from '../lib/plan'
import { guidedPlayerDraftSaved, targetText, trackedSessionDraftKey, workoutDraftMatches, type WorkoutDraftIdentity } from '../lib/dailyGuidedSessions'
import { buildSessionRecords, guidedSessionId, sessionQuality, type ExerciseEntry, type SetEntry } from '../lib/workoutSession'
import { defaultsRirToZero, descriptorForExercise, factsFromLog, isValidExerciseFacts, shortFacts } from '../lib/exerciseLogging'
import { carryingWeight, finishedSets, isOpenSet, lastTimeSets, nextOpenSet, restoredSets, startingSets, type TrackedSet } from '../lib/lastTime'
import { ExerciseFactFields } from '../components/workout/ExerciseFactFields'
import { movementForExercise } from '../lib/sessionShape'
import { buildWorkSequence } from '../lib/playerTimeline'
import type { ProgramSlug, WorkoutSession } from '../lib/types'

interface TrackedEntry extends ExerciseEntry {
  sets: TrackedSet[]
}

interface TrackedDraft extends WorkoutDraftIdentity {
  entries: Record<number, TrackedEntry>
  startedAt: string
}

function readDraft(identity: WorkoutDraftIdentity, sessions: readonly WorkoutSession[]): TrackedDraft | null {
  try {
    const saved = JSON.parse(localStorage.getItem(trackedSessionDraftKey(identity)) ?? localStorage.getItem(trackedSessionDraftKey(identity, 1)) ?? 'null') as TrackedDraft | null
    return saved && workoutDraftMatches(saved, identity) && Number.isFinite(Date.parse(saved.startedAt))
      && !guidedPlayerDraftSaved(saved, sessions) ? saved : null
  } catch {
    return null
  }
}

/**
 * The tracked session: a list, not a follow-along.
 *
 * Anyone running their own progressive overload does not want to be paced.
 * They want to see what is on today, do it at their own rhythm, and write down
 * what actually happened -- weight, reps, and reps in reserve, which is the
 * number that decides whether the next session goes up. Every set starts with
 * last time's numbers, and only a set confirmed with Done counts as done.
 *
 * It writes exactly the same records as the guided player, through the same
 * function, so history does not depend on which screen was used.
 */
export function TrackedSession() {
  const { slug, date } = useParams()
  const [params] = useSearchParams()
  const lite = params.get('lite') === '1'
  const programDayId = params.get('day') ?? undefined
  const { data } = useStore()
  const ownerId = data.profile?.user_id ?? data.settings?.user_id
  const plan = useMemo(
    () => planForDate(data, slug as ProgramSlug, date ?? '', lite, programDayId),
    [data, slug, date, lite, programDayId],
  )
  const identity: WorkoutDraftIdentity = {
    ownerId: ownerId ?? '', slug: slug ?? '', date: date ?? '', lite,
    programDayId: plan.programDay?.id ?? programDayId, exerciseIds: plan.exercises.map((exercise) => exercise.id),
  }
  // Another person, day, version or list of exercises is another form.
  return <TrackedForm key={JSON.stringify(identity)} identity={identity} plan={plan} />
}

function TrackedForm({ identity, plan }: { identity: WorkoutDraftIdentity; plan: PlannedDay }) {
  const { ownerId, date, lite } = identity
  const navigate = useNavigate()
  const { language } = useLanguage()
  const t = (value: string): string => translateInterfaceText(value, language)
  const { data, upsert, bulkUpsert } = useStore()
  const [draft] = useState(() => readDraft(identity, data.workout_sessions))

  const reducedMotion = useReducedMotion()
  const descriptors = useMemo(() => plan.exercises.map(descriptorForExercise), [plan.exercises])
  const [lastTime] = useState(() => plan.exercises.map((exercise) => lastTimeSets(data, exercise, ownerId, date)))
  const [entries, setEntries] = useState<TrackedEntry[]>(() => plan.exercises.map((e, index) => {
    const start = startingSets(e, lastTime[index])
    const saved = draft?.entries?.[index]
    return {
      exerciseId: data.exercises.some((x) => x.id === e.id) ? e.id : null,
      movementId: e.movement_id ?? movementForExercise(e)?.id ?? null,
      name: e.name,
      plannedSets: start.length,
      repUnit: e.rep_unit,
      workGroupId: e.work_group_id,
      workGroupPosition: e.work_group_position,
      skipped: false,
      override: false,
      sets: saved ? restoredSets(saved, start, descriptors[index]) : start,
    }
  }))
  const [untouched] = useState(entries)
  const [startedAt] = useState(() => draft?.startedAt ?? new Date().toISOString())
  const savedRef = useRef(false)
  // Linked exercises alternate round by round, so the sets are walked in the order they are done.
  // Like the sets themselves it stays as the page opened: a plan that changes meanwhile counts from the next opening.
  const [order] = useState(() => buildWorkSequence(plan.exercises))
  const openIn = (list: TrackedEntry[]): boolean[] =>
    order.map(({ exIdx, setNo }) => isOpenSet(list[exIdx].sets[setNo - 1], descriptors[exIdx]))
  /** The set the buttons at the bottom belong to. None once every set is done or skipped. */
  const [current, setCurrent] = useState(() => nextOpenSet(-1, openIn(entries)))
  const [asking, setAsking] = useState(false)
  const lastDecision = useRef(0)
  const currentRef = useRef<HTMLDivElement>(null)
  const shown = useRef(current)

  useEffect(() => {
    if (!ownerId || savedRef.current || entries === untouched) return
    try {
      localStorage.setItem(trackedSessionDraftKey(identity), JSON.stringify({ ...identity, entries, startedAt }))
    } catch { /* full or blocked storage: the form itself still works */ }
  }, [entries, untouched, ownerId, identity, startedAt])

  useEffect(() => {
    if (shown.current === current) return
    shown.current = current
    currentRef.current?.scrollIntoView({ block: 'center', behavior: reducedMotion ? 'auto' : 'smooth' })
  }, [current, reducedMotion])

  const groupLabels = new Map(order.map((position) => [position.exIdx, position.groupLabel]))
  const setName = (exIdx: number, setNo: number): string => `${t(groupLabels.get(exIdx) ? 'Round' : 'Set')} ${setNo}`
  const isCheck = (exIdx: number): boolean => plan.exercises[exIdx].rep_unit === 'check'
  /** The numbers of a set as they stand: a suggestion while it is open, the record once it is done. */
  const numbers = (exIdx: number, set: TrackedSet): string => {
    if (set.skipped) return t('Skipped')
    const open = isOpenSet(set, descriptors[exIdx])
    if (isCheck(exIdx)) return open ? '' : t('Completed')
    // A stretch without a time is done or not done; "Completed" would be a claim.
    if (open && descriptors[exIdx].fields.includes('completion') && set.durationSeconds == null) return ''
    return t(shortFacts(set, descriptors[exIdx]))
  }

  const updateSets = (exIdx: number, change: (sets: TrackedSet[]) => TrackedSet[]): TrackedEntry[] =>
    entries.map((entry, index) => index === exIdx ? { ...entry, sets: change(entry.sets) } : entry)

  const patchSet = (exIdx: number, setNo: number, patch: Partial<SetEntry>): void => setEntries(updateSets(exIdx, (sets) => {
    // Numbers typed into a skipped set that was opened again are a set that was done after all.
    const next = sets.map((set, index): TrackedSet => index === setNo - 1 ? { ...set, ...patch, skipped: false, mark: set.mark ?? 'typed' } : set)
    return 'weight' in patch ? carryingWeight(next, setNo - 1) : next
  }))

  const decide = (index: number, skipped: boolean): void => {
    // The buttons stay where they are, so a second tap of a shaky thumb would answer for the next set.
    if (Date.now() - lastDecision.current < 400) return
    lastDecision.current = Date.now()
    const { exIdx, setNo } = order[index]
    const next = updateSets(exIdx, (sets) => sets.map((set, at): TrackedSet => at !== setNo - 1 ? set
      // Reopened later, a typed number is still a typed one.
      : skipped ? { ...set, skipped, mark: set.mark && 'typed' }
        : { ...set, ...(isCheck(exIdx) ? { reps: 1 } : {}), skipped, mark: 'done' }))
    setEntries(next)
    setCurrent(nextOpenSet(index, openIn(next)))
  }

  const openSets = openIn(entries).filter(Boolean).length

  const finish = (): void => {
    if (!plan.programDay || !ownerId || savedRef.current) return
    const exercises = entries.map((entry, index) => ({ ...entry, sets: finishedSets(entry.sets, descriptors[index]) }))
    const { session, logs } = buildSessionRecords({
      sessionId: guidedSessionId(ownerId, plan.programDay.id, startedAt),
      userId: ownerId,
      date: performedWorkoutDay(date, zonedClock(startedAt, timeZoneFromSettings(data.settings)).date),
      programDayId: plan.programDay.id,
      isLite: lite,
      isDeload: plan.isDeload,
      isEventRecovery: plan.isRecoveryMicro,
      qualityScore: sessionQuality(exercises),
      startedAt,
      completedAt: new Date().toISOString(),
      defaultRirZero: defaultsRirToZero(data.settings, ownerId),
      exercises,
    })
    savedRef.current = true
    upsert('workout_sessions', session)
    bulkUpsert('workout_logs', logs)
    localStorage.removeItem(trackedSessionDraftKey(identity))
    localStorage.removeItem(trackedSessionDraftKey(identity, 1))
    navigate('/')
  }

  if (!plan.programDay) {
    return (
      <div className="mx-auto w-full max-w-2xl px-4 py-6">
        <BackLink />
        <GlassCard className="mt-4 p-6 text-sm text-ink-soft">
          {t('Nothing is scheduled for this day.')}
        </GlassCard>
      </div>
    )
  }

  const askOrFinish = (): void => {
    if (Date.now() - lastDecision.current < 400) return
    if (openSets > 0) setAsking(true)
    else finish()
  }
  const now = current == null ? null : order[current]
  const nowSet = now && entries[now.exIdx].sets[now.setNo - 1]
  const spoken = now && `${t(plan.exercises[now.exIdx].name)}, ${setName(now.exIdx, now.setNo)}`

  return (
    <div className="mx-auto w-full max-w-2xl px-4 py-6 pb-44">
      <BackLink />
      <header className="mt-4">
        <p className="text-[10px] font-black uppercase tracking-[0.2em] text-ink-soft">
          {t('Tracked session')}
        </p>
        <h1 className="text-2xl font-black text-ink">{plan.programDay.name}</h1>
        <p className="mt-1 text-xs text-ink-soft">
          {t('Tap Done when the numbers are right.')}
        </p>
      </header>

      <div className="mt-5 space-y-3">
        {plan.exercises.map((exercise, exIdx) => {
          const groupLabel = groupLabels.get(exIdx)
          return (
            <GlassCard key={exercise.id} className="p-4">
              <div className="flex items-center gap-2">
                {groupLabel ? <span className="rounded-full bg-teal-500/10 px-2 py-1 font-mono text-[10px] font-black text-teal-800">{groupLabel}</span> : null}
                <h2 className="min-w-0 text-sm font-black text-ink">{exercise.name}</h2>
              </div>
              <p className="mt-0.5 text-[11px] text-ink-soft">
                {t(`Plan · ${targetText(exercise, t)}`)}{exercise.per_side ? ` · ${t('per side')}` : ''}
              </p>
              <div className="mt-2 space-y-1">
                {entries[exIdx].sets.map((set, setIdx) => {
                  const setNo = setIdx + 1
                  const index = order.findIndex((position) => position.exIdx === exIdx && position.setNo === setNo)
                  const last = lastTime[exIdx].get(setNo)
                  if (index !== current) {
                    const open = isOpenSet(set, descriptors[exIdx])
                    return (
                      <button
                        key={setNo}
                        type="button"
                        onClick={() => setCurrent(index)}
                        className="flex min-h-12 w-full items-center gap-2.5 rounded-xl px-2 text-left hover:bg-white/50"
                      >
                        <span aria-hidden className={`grid h-5 w-5 shrink-0 place-items-center rounded-full border-2 text-[11px] font-black ${open || set.skipped ? 'border-ink-faint text-ink-faint' : 'border-teal-600 bg-teal-600 text-white'}`}>
                          {open ? '' : set.skipped ? '−' : '✓'}
                        </span>
                        <span aria-hidden className="font-mono text-[11px] font-black text-ink-soft uppercase">{setName(exIdx, setNo)}</span>
                        <span aria-hidden className={`ml-auto text-right text-sm ${open || set.skipped ? 'font-semibold text-ink-soft' : 'font-black text-ink'}`}>{numbers(exIdx, set)}</span>
                        <span className="sr-only">
                          {[t(exercise.name), setName(exIdx, setNo), numbers(exIdx, set), !set.skipped && t(open ? 'Not completed' : 'Done')].filter(Boolean).join(', ')}
                        </span>
                      </button>
                    )
                  }
                  return (
                    <div key={setNo} ref={currentRef} className="rounded-2xl bg-teal-500/10 p-3">
                      <div className="mb-2 flex flex-wrap items-baseline justify-between gap-x-3">
                        <span className="font-mono text-xs font-black text-teal-800 uppercase">{setName(exIdx, setNo)}</span>
                        {last && <span className="text-xs font-semibold text-ink-soft">{t(`Last time ${t(shortFacts(factsFromLog(last), descriptors[exIdx]))}`)}</span>}
                      </div>
                      {!isCheck(exIdx) && (
                        <ExerciseFactFields
                          ownerID={ownerId}
                          descriptor={descriptors[exIdx]}
                          value={set}
                          weightStep={exercise.increment_kg}
                          onChange={(patch) => patchSet(exIdx, setNo, patch)}
                        />
                      )}
                    </div>
                  )
                })}
              </div>
            </GlassCard>
          )
        })}
      </div>

      {now && (
        <GhostButton className="mt-4 min-h-12 w-full" onClick={askOrFinish} disabled={openSets === order.length}>
          {t('Finish workout')}
        </GhostButton>
      )}

      <div className="fixed inset-x-0 bottom-0 z-40 border-t border-white/10 bg-surface/90 px-4 py-3 backdrop-blur">
        <div className="mx-auto w-full max-w-2xl">
          {now && nowSet ? (
            <>
              <p aria-hidden className="mb-2 truncate text-center text-xs font-bold text-ink-soft">
                {t(plan.exercises[now.exIdx].name)} · {setName(now.exIdx, now.setNo)}
              </p>
              <div className="flex gap-2">
                <GhostButton className="min-h-12" onClick={() => decide(current!, true)}>
                  <span aria-hidden>{t('Skip')}</span><span className="sr-only">{`${t('Skip')}, ${spoken}`}</span>
                </GhostButton>
                <GradientButton accent={ACCENTS.teal} className="min-h-12 flex-1" onClick={() => decide(current!, false)}
                  disabled={!isCheck(now.exIdx) && !isValidExerciseFacts(nowSet, descriptors[now.exIdx])}>
                  <span aria-hidden>✓ {t('Done')}</span>
                  <span className="sr-only">{[t('Done'), spoken, numbers(now.exIdx, { ...nowSet, skipped: false })].filter(Boolean).join(', ')}</span>
                </GradientButton>
              </div>
            </>
          ) : (
            <GradientButton accent={ACCENTS.teal} className="min-h-12 w-full" onClick={askOrFinish} disabled={order.length === 0}>
              {t('Finish workout')}
            </GradientButton>
          )}
        </div>
      </div>

      <Sheet open={asking} onClose={() => setAsking(false)}>
        <h2 className="text-lg font-black text-ink">
          {t(openSets === 1 ? '1 set is still open. Save it as skipped?' : `${openSets} sets are still open. Save them as skipped?`)}
        </h2>
        <div className="mt-4 grid gap-2">
          <GradientButton accent={ACCENTS.teal} className="min-h-12" onClick={finish}>{t('Save as skipped')}</GradientButton>
          <GhostButton className="min-h-12" onClick={() => setAsking(false)}>{t('Keep training')}</GhostButton>
        </div>
      </Sheet>
    </div>
  )
}
