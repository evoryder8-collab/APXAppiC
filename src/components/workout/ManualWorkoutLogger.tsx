import { useEffect, useMemo, useRef, useState } from 'react'
import type { PointerEvent as ReactPointerEvent } from 'react'
import { format, parseISO } from 'date-fns'
import { Reorder, motion, useDragControls } from 'framer-motion'
import {
  displayExerciseName,
  searchExerciseCatalog,
  shownExerciseName,
  type ExerciseCatalogItem,
} from '../../data/exerciseCatalog'
import { descriptorForExercise, descriptorForWorkoutLog, factsFromLog, shortFacts } from '../../lib/exerciseLogging'
import { lastTimeSets, type LastSets } from '../../lib/lastTime'
import { dayLabel } from '../../lib/dayLabel'
import { readableError, translateInterfaceText, useLanguage } from '../../lib/i18n'
import {
  manualExerciseTimelineForDate,
  manualFirstSetNumbers,
  manualSessionsForDate,
  manualWorkoutDeletionPlan,
  manualWorkoutEditorDraft,
  manualWorkoutHasAutomaticTitle,
  manualWorkoutTitle,
  rankManualWorkoutPresets,
  rankQuickLogExercises,
  rememberQuickLogExercise,
  loadQuickLogRecents,
  saveQuickLogRecents,
  resequenceManualWorkoutLogs,
  setsOfLastTime,
  type ManualExerciseDraft,
  type ManualExerciseTimelineEntry,
  type ManualSetDraft,
} from '../../lib/manualWorkout'
import { ACCENTS, type Accent } from '../../lib/theme'
import { stageManualWorkoutSave } from '../../lib/manualWorkoutSave'
import { externalWorkoutReceiptPresentation } from '../../lib/completedWorkoutHistory'
import { keptWatchRecording, separateWatchRecordings, wearableSuggestions } from '../../lib/wearableWorkoutLinking'
import type { Settings, WorkoutLog, WorkoutSession } from '../../lib/types'
import { timeZoneFromSettings, zonedClock } from '../../lib/mealTiming'
import { performedWorkoutDay } from '../../lib/workoutTimingMetadata'
import { useStore } from '../../store/AppStore'
import { GhostButton, GradientButton, Sheet } from '../ui'
import { ExerciseFactFields } from './ExerciseFactFields'
import { ChallengeDemo } from './GuidedMotion'
import { guidedFrame } from '../../lib/guidedMotion'

function uid(prefix: string): string {
  return `${prefix}-${crypto.randomUUID()}`
}

function starterSets(item: ExerciseCatalogItem): ManualSetDraft[] {
  const descriptor = descriptorForExercise({ name: item.name, movement_id: item.movementID })
  return [{
    id: uid('set-0'),
    reps: descriptor.fields.includes('reps') ? item.reps : 0,
    weightKg: descriptor.kind === 'bodyweight' ? 0 : null,
    rir: null,
    durationSeconds: descriptor.fields.includes('duration')
      ? item.unit === 'minutes' ? item.reps * 60 : item.unit === 'seconds' ? item.reps : null
      : null,
    distanceMeters: null,
    contacts: descriptor.fields.includes('contacts') ? item.reps : null,
    rounds: descriptor.fields.includes('rounds') ? item.sets : null,
    workSeconds: descriptor.fields.includes('work') && item.unit === 'seconds' ? item.reps : null,
    recoverySeconds: null,
  }]
}

function draftFromCatalog(item: ExerciseCatalogItem, last: LastSets): ManualExerciseDraft {
  const descriptor = descriptorForExercise({ name: item.name, movement_id: item.movementID })
  return {
    id: uid('exercise'),
    catalogId: item.id,
    canonicalName: item.name,
    movementId: descriptor.movementId,
    sets: last.size > 0 ? setsOfLastTime(last.values(), () => uid('set')) : starterSets(item),
    treadmill: null,
  }
}

function clonePreset(exercises: ManualExerciseDraft[], preserveIds = false): ManualExerciseDraft[] {
  return exercises.map((exercise) => ({
    ...exercise,
    id: preserveIds ? exercise.id : uid('exercise'),
    sets: exercise.sets.map((set) => preserveIds ? { ...set } : { ...set, id: uid('set'), rir: null, rirDefaulted: false }),
    treadmill: exercise.treadmill ? { ...exercise.treadmill } : null,
  }))
}

function localizedDraftName({ canonicalName }: ManualExerciseDraft, language: 'en' | 'ro' | 'th'): string {
  return shownExerciseName(canonicalName, language) ?? translateInterfaceText(canonicalName, language)
}

function automaticWorkoutTitle(exercises: ManualExerciseDraft[], language: 'en' | 'ro' | 'th'): string {
  return exercises.slice(0, 2).map((exercise) => localizedDraftName(exercise, language)).join(' + ')
}

export function ManualWorkoutLogger({
  open,
  onClose,
  onSaved,
  date,
  editSessionId = null,
  focusExerciseId = null,
  initialPresetSignature = null,
  accent = ACCENTS.teal,
}: {
  open: boolean
  onClose: () => void
  onSaved?: () => void
  date: string
  editSessionId?: string | null
  focusExerciseId?: string | null
  initialPresetSignature?: string | null
  accent?: Accent
}) {
  const { data, commitOwnerBoundMutation, setSettings, toast } = useStore()
  const { language } = useLanguage()
  const t = (value: string): string => translateInterfaceText(value, language)
  const searchRef = useRef<HTMLInputElement>(null)
  const exerciseEditorRefs = useRef(new Map<string, HTMLDivElement>())
  const [title, setTitle] = useState('')
  const [query, setQuery] = useState('')
  const [exercises, setExercises] = useState<ManualExerciseDraft[]>([])
  const ownerId = data.profile?.user_id
  const today = zonedClock(new Date(), timeZoneFromSettings(data.settings)).date
  const draftReceiptID = useRef<string | null>(null)
  const savingRef = useRef(false)
  const activeOwner = useRef(ownerId)
  activeOwner.current = ownerId
  const [isSaving, setIsSaving] = useState(false)
  const [performedDate, setPerformedDate] = useState(date)
  // The Watch recording kept with this quick log: undefined keeps the latest offer, null keeps none.
  const [watchChoice, setWatchChoice] = useState<string | null | undefined>(undefined)
  const [recentChoices, setRecentChoices] = useState<string[]>([])
  /** What a picked movement was filled in from, by the id of its draft. */
  const [lastTime, setLastTime] = useState<Record<string, LastSets>>({})
  useEffect(() => { setRecentChoices(loadQuickLogRecents(ownerId)) }, [ownerId, open])
  const [focusedExercise, setFocusedExercise] = useState<string | null>(null)
  const loadedEditorRef = useRef<string | undefined>(undefined)
  const presets = useMemo(() => performedDate ? rankManualWorkoutPresets(data, performedDate) : [], [data, performedDate])
  const editorDraft = useMemo(() => editSessionId ? manualWorkoutEditorDraft(data, editSessionId) : null, [data, editSessionId])
  const initialPreset = useMemo(
    () => initialPresetSignature ? presets.find((preset) => preset.signature === initialPresetSignature) ?? null : null,
    [initialPresetSignature, presets],
  )
  const results = useMemo(() => {
    const matches = searchExerciseCatalog(query, 'all', language)
    const predicted = new Map<string, number>()
    for (const preset of presets) {
      for (const exercise of preset.exercises) {
        if (exercise.catalogId && !predicted.has(exercise.catalogId)) predicted.set(exercise.catalogId, predicted.size)
      }
    }
    const suggestions = matches
      .map((item, searchIndex) => ({ item, searchIndex, predictedIndex: predicted.get(item.id) }))
      .sort((left, right) => {
        const leftPrediction = left.predictedIndex == null ? Number.MAX_SAFE_INTEGER : left.predictedIndex
        const rightPrediction = right.predictedIndex == null ? Number.MAX_SAFE_INTEGER : right.predictedIndex
        return leftPrediction - rightPrediction || left.searchIndex - right.searchIndex
      })
      .map(({ item }) => item)
    return rankQuickLogExercises(suggestions, recentChoices).slice(0, query.trim() ? 10 : 8)
  }, [language, presets, query, recentChoices])
  const lastOf = useMemo(() => new Map(open ? results.map((item) => [
    item.id, lastTimeSets(data, { name: item.name, movement_id: item.movementID }, ownerId, performedDate),
  ]) : []), [data, open, ownerId, performedDate, results])
  // "Last time 18 kg × 12, 18 kg × 11"
  const lastTimeLine = (last: LastSets | undefined): string | null => last && last.size > 0
    ? t(`Last time ${[...last.values()].sort((a, b) => a.set_no - b.set_no)
      .map((log) => t(shortFacts(factsFromLog(log), descriptorForWorkoutLog(log)))).join(', ')}`)
    : null
  const preview = results.length === 1 && guidedFrame(results[0].movementID, null, 0) != null ? results[0] : null

  useEffect(() => {
    if (!open) {
      loadedEditorRef.current = undefined
      return
    }
    const loadKey = [ownerId, date, editSessionId, initialPresetSignature].join('|')
    if (loadedEditorRef.current === loadKey) return
    loadedEditorRef.current = loadKey
    draftReceiptID.current = editSessionId ?? crypto.randomUUID()
    setWatchChoice(undefined)
    savingRef.current = false
    setIsSaving(false)
    setPerformedDate(editorDraft?.session.date ?? performedWorkoutDay(date, today))
    setQuery('')
    setTitle(editorDraft?.title ?? (initialPreset && !initialPreset.automaticTitle ? initialPreset.title : ''))
    setExercises(editorDraft
      ? clonePreset(editorDraft.exercises, true)
      : initialPreset
        ? clonePreset(initialPreset.exercises)
        : [])
  }, [date, editSessionId, editorDraft, initialPreset, initialPresetSignature, open, ownerId, today])

  useEffect(() => {
    if (!open || !editSessionId || !focusExerciseId) {
      setFocusedExercise(null)
      return
    }
    setFocusedExercise(focusExerciseId)
    const scrollTimer = window.setTimeout(() => {
      exerciseEditorRefs.current.get(focusExerciseId)?.scrollIntoView({ behavior: 'smooth', block: 'center' })
    }, 220)
    const clearTimer = window.setTimeout(() => setFocusedExercise(null), 1_800)
    return () => {
      window.clearTimeout(scrollTimer)
      window.clearTimeout(clearTimer)
    }
  }, [editSessionId, focusExerciseId, open])

  const addExercise = (item: ExerciseCatalogItem): void => {
    const last: LastSets = lastOf.get(item.id) ?? new Map()
    const draft = draftFromCatalog(item, last)
    setExercises((current) => [draft, ...current])
    setLastTime((current) => ({ ...current, [draft.id]: last }))
    const recent = rememberQuickLogExercise(item.id, loadQuickLogRecents(ownerId))
    saveQuickLogRecents(ownerId, recent)
    setRecentChoices(recent)
    setQuery('')
    window.setTimeout(() => searchRef.current?.focus(), 50)
  }

  const updateExercise = (id: string, patch: Partial<ManualExerciseDraft>): void => {
    setExercises((current) => current.map((exercise) => exercise.id === id ? { ...exercise, ...patch } : exercise))
  }

  const updateSet = (exerciseId: string, setId: string, patch: Partial<ManualSetDraft>): void => {
    setExercises((current) => current.map((exercise) => exercise.id === exerciseId
      ? { ...exercise, sets: exercise.sets.map((set) => set.id === setId ? { ...set, ...patch } : set) }
      : exercise))
  }

  const firstSets = useMemo(() => manualFirstSetNumbers(exercises), [exercises])
  const watchOffers = useMemo(() => {
    const sessionID = draftReceiptID.current
    if (!open || !ownerId || !sessionID || editSessionId) return { fitting: [], others: [] }
    const draft: WorkoutSession = { id: sessionID, user_id: ownerId, date: performedDate, program_day_id: 'quick-log', is_lite: false,
      is_deload: false, is_event_recovery: false, completed: true, quality_score: 1, started_at: null, completed_at: null, notes: '' }
    const logs: WorkoutLog[] = exercises.flatMap((exercise, exerciseIndex) => exercise.sets.map((set, index) => ({
      id: `${exercise.id}:${set.id}`, user_id: ownerId, session_id: sessionID, exercise_id: null, exercise_name: exercise.canonicalName,
      movement_id: exercise.movementId ?? null, set_no: firstSets[exerciseIndex] + index, weight_kg: set.weightKg, reps: set.reps, rir: null,
      duration_seconds: set.durationSeconds ?? null, distance_meters: set.distanceMeters ?? null,
      skipped: false, override_flag: false, created_at: '',
    })))
    return wearableSuggestions(data, { session: draft, logs }, ownerId)
  }, [data, editSessionId, exercises, firstSets, open, ownerId, performedDate])
  const watchKept = keptWatchRecording(watchOffers, watchChoice)
  const watchTimeZone = timeZoneFromSettings(data.settings)
  const removeWatch = (recordingId: string): void => {
    setWatchChoice(null)
    const sessionID = draftReceiptID.current
    const separated = ownerId && sessionID ? separateWatchRecordings(data, [recordingId], sessionID, ownerId) : null
    if (separated) setSettings({ addons: separated.addons as Settings['addons'] })
  }

  const reset = (): void => {
    setWatchChoice(undefined)
    setTitle('')
    setQuery('')
    setExercises([])
  }

  const save = async (): Promise<void> => {
    const sessionID = draftReceiptID.current
    if (!ownerId || !sessionID || savingRef.current) return
    savingRef.current = true
    setIsSaving(true)
    const input = { ownerID: ownerId, sessionID, editing: Boolean(editSessionId), date: performedDate, title, exercises, now: new Date(),
      recordingID: watchKept?.id ?? null }
    try {
      await commitOwnerBoundMutation(ownerId, (current) => stageManualWorkoutSave(current, input))
      if (activeOwner.current !== ownerId || draftReceiptID.current !== sessionID) return
      toast(t(editSessionId ? 'Workout updated' : 'Workout saved for reuse'), 'ok')
      reset()
      onClose()
      onSaved?.()
    } catch (error) {
      if (activeOwner.current === ownerId && draftReceiptID.current === sessionID) toast(t(readableError(error, 'Could not save workout.')), 'error')
    } finally {
      if (draftReceiptID.current === sessionID) { savingRef.current = false; setIsSaving(false) }
    }
  }

  const inputClass = 'w-full rounded-2xl border border-white/90 bg-white/80 px-4 py-3 text-sm font-bold text-ink outline-none placeholder:text-ink-faint focus:border-cyan-300 focus:ring-4 focus:ring-cyan-200/25'

  return (
    <Sheet open={open} onClose={onClose} wide>
      <div className="relative overflow-hidden rounded-[28px] bg-[#071624] p-5 text-white">
        <div className="orbit-stars pointer-events-none absolute inset-0 opacity-45" aria-hidden />
        <div className="pointer-events-none absolute -top-20 right-0 h-48 w-48 rounded-full bg-cyan-400/25 blur-3xl" aria-hidden />
        <div className="relative flex items-start justify-between gap-3">
          <div><p className="font-mono text-[9px] font-black tracking-[.2em] text-cyan-200 uppercase">{t('QUICK LOG')}</p><h2 className="mt-1 font-display text-2xl font-bold">{t(editSessionId ? 'Edit Workout' : 'Add Workout')}</h2><p className="mt-1 text-xs leading-relaxed text-slate-300">{t('Log what you actually did. Every saved workout becomes a reusable smart preset.')}</p></div>
          <button type="button" onClick={onClose} aria-label={t('Close')} className="grid h-10 w-10 shrink-0 place-items-center rounded-full border border-white/10 bg-white/8 text-xl font-bold">×</button>
        </div>
      </div>

      <label className="mt-4 flex items-center justify-between gap-3 text-sm font-bold">
        {t('Workout date')}
        <input type="date" value={performedDate} max={today} disabled={isSaving || !!editSessionId}
          onChange={(event) => setPerformedDate(event.target.value)} className="rounded-xl bg-white/80 px-3 py-2" />
      </label>
      {watchKept && (() => {
        const kept = externalWorkoutReceiptPresentation(watchKept, language, watchTimeZone, t)
        return (
          <div className="mt-3 flex items-start justify-between gap-3 rounded-2xl border border-sky-200/80 bg-gradient-to-br from-sky-50 to-cyan-50 p-3" data-quick-log-watch>
            <div className="min-w-0">
              <p className="font-mono text-[8px] font-black tracking-[.14em] text-sky-800 uppercase">{t('FROM YOUR WATCH')}</p>
              <p className="mt-1 break-words font-display text-sm font-black text-ink">{kept.title}</p>
              <p className="mt-1 break-words font-mono text-[9px] font-bold text-ink-faint">{[kept.moment, kept.duration].filter(Boolean).join(' · ')}</p>
            </div>
            <button type="button" onClick={() => removeWatch(watchKept.id)} aria-label={t('Not this workout')} className="grid h-9 w-9 shrink-0 place-items-center rounded-full bg-white/80 font-black text-sky-900">×</button>
          </div>
        )
      })()}
      {[...watchOffers.fitting, ...watchOffers.others].some((offer) => offer.id !== watchKept?.id) && (
        <div className="mt-2 flex flex-wrap gap-2">
          {[...watchOffers.fitting, ...watchOffers.others].filter((offer) => offer.id !== watchKept?.id).map((offer) => {
            const shown = externalWorkoutReceiptPresentation(offer, language, watchTimeZone, t)
            return <button key={offer.id} type="button" onClick={() => setWatchChoice(offer.id)} className="min-h-9 rounded-xl bg-sky-50 px-3 py-2 text-left text-[10px] font-black text-sky-900">{shown.title} · {shown.moment}</button>
          })}
        </div>
      )}
      {exercises.length === 0 && presets.length > 0 && (
        <div className="mt-4">
          <div className="flex items-end justify-between gap-2"><div><p className="font-display text-base font-bold text-ink">{t('Ready when you are')}</p><p className="text-[10px] font-semibold text-ink-faint">{t('Ranked from your weekday rhythm and previous workout')}</p></div><span className="font-mono text-[9px] font-black text-cyan-700">{t('SMART PRESETS')}</span></div>
          <div className="mt-2 flex gap-2 overflow-x-auto pb-2">
            {presets.map((preset, index) => (
              <button key={preset.signature} type="button" onClick={() => { setTitle(preset.automaticTitle ? '' : preset.title); setExercises(clonePreset(preset.exercises)) }} className="min-w-[190px] rounded-2xl border border-cyan-100 bg-white/72 p-3 text-left shadow-[0_12px_34px_-28px_rgba(14,116,144,.8)] active:scale-[.985]">
                <span className="font-mono text-[8px] font-black tracking-wide text-cyan-700 uppercase">{index === 0 ? t('Best match today') : preset.reason === 'sequence' ? t('Follows your last workout') : t('Recently used')}</span>
                <span className="mt-1 block truncate text-sm font-black text-ink">{preset.automaticTitle ? automaticWorkoutTitle(preset.exercises, language) : preset.title}</span>
                <span className="mt-1 block text-[10px] font-semibold text-ink-soft">{t(`${preset.exercises.length} ${preset.exercises.length === 1 ? 'exercise' : 'exercises'}`)} · {t('last')} {dayLabel(preset.lastUsedDate, language)}</span>
              </button>
            ))}
          </div>
        </div>
      )}

      <div className="mt-4 space-y-3">
        <input value={title} onChange={(event) => setTitle(event.target.value)} className={inputClass} placeholder={t('Workout name (optional)')} maxLength={64} />
        <label className="relative block">
          <span className="pointer-events-none absolute top-1/2 left-4 -translate-y-1/2 text-ink-faint">⌕</span>
          <input autoCorrect="off" ref={searchRef} value={query} onChange={(event) => setQuery(event.target.value)} className={`${inputClass} pl-10`} placeholder={t('Type an exercise, e.g. row, pull-up or treadmill')} autoComplete="off" />
        </label>
        {(query.trim() || exercises.length === 0) && (
          <div className="grid max-h-52 gap-2 overflow-y-auto sm:grid-cols-2">
            {results.map((item) => (
              <button key={item.id} type="button" onClick={() => addExercise(item)} className="flex min-h-14 items-center justify-between rounded-2xl border border-white bg-white/66 px-3 py-2 text-left active:scale-[.985]">
                <span className="min-w-0"><span className="block truncate text-sm font-bold text-ink">{displayExerciseName(item, language)}</span><span className="block truncate text-[9px] font-semibold text-ink-faint">{lastTimeLine(lastOf.get(item.id)) ?? `${t(item.category)} · ${t(item.equipment)}`}</span></span><span className="ml-2 grid h-8 w-8 shrink-0 place-items-center rounded-full bg-cyan-50 text-lg font-black text-cyan-700">+</span>
              </button>
            ))}
          </div>
        )}
        {preview && (
          <div className="mx-auto max-w-sm text-white">
            <ChallengeDemo key={preview.id} id={preview.movementID} name={displayExerciseName(preview, language)} />
          </div>
        )}
      </div>

      {exercises.length > 0 && (
        <div className="mt-5 space-y-3">
          {exercises.map((exercise, exerciseIndex) => {
            const descriptor = descriptorForExercise({ name: exercise.canonicalName, movement_id: exercise.movementId })
            return (
            <div
              key={exercise.id}
              ref={(node) => {
                if (node) exerciseEditorRefs.current.set(exercise.id, node)
                else exerciseEditorRefs.current.delete(exercise.id)
              }}
              className={`rounded-[24px] border bg-white/72 p-3 shadow-[0_18px_40px_-34px_rgba(15,23,42,.7)] transition-[border-color,box-shadow] duration-500 ${focusedExercise === exercise.id ? 'border-cyan-300 ring-4 ring-cyan-200/35 shadow-[0_20px_54px_-28px_rgba(6,182,212,.9)]' : 'border-white'}`}
            >
              <div className="flex items-center justify-between gap-3"><p className="min-w-0 truncate text-sm font-black text-ink"><span className="mr-2 font-mono text-[9px] text-cyan-700">{String(exerciseIndex + 1).padStart(2, '0')}</span>{localizedDraftName(exercise, language)}</p><button type="button" onClick={() => setExercises((current) => current.filter((item) => item.id !== exercise.id))} className="grid h-8 w-8 shrink-0 place-items-center rounded-full bg-rose-50 font-black text-rose-600" aria-label={t('Remove exercise')}>×</button></div>
              {lastTime[exercise.id]?.size > 0 && <p className="mt-1 text-xs font-semibold text-ink-soft">{lastTimeLine(lastTime[exercise.id])}</p>}
              <div className="mt-2 space-y-1.5">
                  {exercise.sets.map((set, setIndex) => (
                    <div key={set.id} className="grid grid-cols-[1.5rem_minmax(0,1fr)_2rem] items-start gap-2 rounded-xl bg-white/40 p-1">
                      <span className="pt-6 text-center font-mono text-[10px] font-black text-cyan-700">{firstSets[exerciseIndex] + setIndex}</span>
                      <ExerciseFactFields
                        ownerID={ownerId}
                        descriptor={descriptor}
                        value={{ ...set, weight: set.weightKg, rir: set.rir ?? null }}
                        rirDefaulted={set.rirDefaulted}
                        onChange={({ weight, rir, ...facts }) => updateSet(exercise.id, set.id, {
                          ...facts,
                          ...(weight !== undefined && { weightKg: weight }),
                          ...(rir !== undefined && { rir, rirDefaulted: false }),
                        })}
                      />
                      <button type="button" onClick={() => updateExercise(exercise.id, { sets: exercise.sets.filter((item) => item.id !== set.id) })} className="mt-4 grid h-8 w-8 place-items-center rounded-full text-ink-faint" aria-label={t('Remove set')}>×</button>
                    </div>
                  ))}
                  <button type="button" onClick={() => {
                    const last = exercise.sets.at(-1)
                    updateExercise(exercise.id, { sets: [...exercise.sets, {
                      ...last, id: uid('set'), reps: last?.reps ?? 10,
                      weightKg: last?.weightKg ?? (descriptor.kind === 'bodyweight' ? 0 : null),
                      rir: null, rirDefaulted: false,
                    }] })
                  }} className="mt-1 w-full rounded-xl border border-dashed border-cyan-200 py-2 text-[10px] font-black text-cyan-800">+ {t('Add set')}</button>
                </div>
            </div>
            )
          })}
          <button type="button" onClick={() => { setQuery(''); searchRef.current?.focus(); searchRef.current?.scrollIntoView({ behavior: 'smooth', block: 'center' }) }} className="w-full rounded-2xl border border-dashed border-cyan-300 bg-cyan-50/55 py-3 text-sm font-black text-cyan-900">+ {t('Add exercise')}</button>
        </div>
      )}

      <div className="mt-5 grid grid-cols-[auto_minmax(0,1fr)] gap-2">
        <GhostButton onClick={reset}>{t('Clear')}</GhostButton>
        <GradientButton accent={accent} className="py-4" onClick={() => void save()} disabled={isSaving}>{t(editSessionId ? 'Update workout' : 'Save workout')}</GradientButton>
      </div>
    </Sheet>
  )
}

function ManualWorkoutTimelineItem({
  item,
  position,
  language,
  onEdit,
  onRequestDelete,
  onReorderCommit,
}: {
  item: ManualExerciseTimelineEntry
  position: number
  language: 'en' | 'ro' | 'th'
  onEdit: () => void
  onRequestDelete: () => void
  onReorderCommit: () => void
}) {
  const t = (value: string): string => translateInterfaceText(value, language)
  const reorderControls = useDragControls()
  const holdTimer = useRef<number | null>(null)
  const pointerStart = useRef<{ x: number; y: number } | null>(null)
  const longPressed = useRef(false)
  const swipeStarted = useRef(false)
  const [dragging, setDragging] = useState(false)
  const [revealed, setRevealed] = useState(false)
  const name = localizedDraftName(item.exercise, language)
  const descriptor = descriptorForExercise({ name: item.exercise.canonicalName, movement_id: item.exercise.movementId })

  const clearHold = (): void => {
    if (holdTimer.current != null) window.clearTimeout(holdTimer.current)
    holdTimer.current = null
  }

  useEffect(() => () => clearHold(), [])

  const beginHold = (event: ReactPointerEvent<HTMLElement>): void => {
    if (event.pointerType === 'mouse' && event.button !== 0) return
    clearHold()
    pointerStart.current = { x: event.clientX, y: event.clientY }
    longPressed.current = false
    swipeStarted.current = false
    const startEvent = event.nativeEvent
    holdTimer.current = window.setTimeout(() => {
      longPressed.current = true
      setDragging(true)
      setRevealed(false)
      reorderControls.start(startEvent)
    }, 1_000)
  }

  const trackPointer = (event: ReactPointerEvent<HTMLElement>): void => {
    if (!pointerStart.current || longPressed.current) return
    const dx = event.clientX - pointerStart.current.x
    const dy = event.clientY - pointerStart.current.y
    if (Math.hypot(dx, dy) > 10) clearHold()
  }

  const finishPointer = (): void => {
    clearHold()
    pointerStart.current = null
    if (longPressed.current) window.setTimeout(() => { longPressed.current = false }, 0)
  }

  return (
    <Reorder.Item
      as="div"
      value={item.key}
      dragListener={false}
      dragControls={reorderControls}
      layout
      onDragStart={() => {
        setDragging(true)
        setRevealed(false)
      }}
      onDragEnd={() => {
        setDragging(false)
        onReorderCommit()
      }}
      className="relative overflow-hidden rounded-2xl"
      style={{ zIndex: dragging ? 20 : 0 }}
    >
      <button
        type="button"
        onClick={onRequestDelete}
        tabIndex={revealed ? 0 : -1}
        aria-hidden={!revealed}
        aria-label={`${t('Delete exercise')}: ${name}`}
        className="absolute inset-y-0 right-0 flex w-[82px] flex-col items-center justify-center bg-rose-600 text-white"
      >
        <span className="grid h-7 w-7 place-items-center rounded-full bg-white/18 text-lg font-black">×</span>
        <span className="mt-1 text-[9px] font-black uppercase">{t('Delete')}</span>
      </button>
      <motion.div
        drag={dragging ? false : 'x'}
        dragConstraints={{ left: -82, right: 0 }}
        dragElastic={0.04}
        dragMomentum={false}
        animate={{ x: revealed ? -82 : 0, scale: dragging ? 1.015 : 1 }}
        transition={{ type: 'spring', stiffness: 520, damping: 40 }}
        role="button"
        tabIndex={0}
        aria-label={`${name}. ${t('Tap to edit')}`}
        onContextMenu={(event) => event.preventDefault()}
        onDragStart={() => {
          swipeStarted.current = true
        }}
        onDragEnd={(_event, info) => {
          const shouldReveal = info.offset.x < -42 || info.velocity.x < -350
          setRevealed(shouldReveal)
          window.setTimeout(() => { swipeStarted.current = false }, 0)
        }}
        onClick={() => {
          if (longPressed.current || swipeStarted.current) return
          if (revealed) {
            setRevealed(false)
            return
          }
          onEdit()
        }}
        onKeyDown={(event) => {
          if (event.key !== 'Enter' && event.key !== ' ') return
          event.preventDefault()
          onEdit()
        }}
        className={`relative min-h-[94px] cursor-pointer select-none border bg-white px-3 py-3 transition-[border-color,box-shadow] ${dragging ? 'border-cyan-300 shadow-[0_24px_54px_-24px_rgba(6,182,212,.75)]' : 'border-white/95 shadow-[0_12px_30px_-28px_rgba(15,23,42,.65)]'}`}
        style={{ touchAction: 'pan-y pinch-zoom' }}
      >
        <div className="flex items-start gap-3">
          <span className="mt-0.5 grid h-7 w-7 shrink-0 place-items-center rounded-full bg-cyan-50 font-mono text-[9px] font-black text-cyan-800">{String(position).padStart(2, '0')}</span>
          <div className="min-w-0 flex-1">
            <p className="truncate text-sm font-black text-ink">{name}</p>
            {item.exercise.treadmill ? (
              <p className="mt-1 font-mono text-[11px] font-semibold text-ink-soft">{item.exercise.treadmill.distanceKm} km · {item.exercise.treadmill.inclineDeg}° · {item.exercise.treadmill.durationMin} {t('min')}</p>
            ) : (
              <div className="mt-1 space-y-0.5">
                {item.exercise.sets.map((set, index) => (
                  <p key={set.id} className="font-mono text-[11px] font-semibold text-ink-soft">{index + 1}. {t(shortFacts({ ...set, weight: set.weightKg, rir: null }, descriptor))}</p>
                ))}
              </div>
            )}
          </div>
          <button
            type="button"
            aria-label={t('Hold for 1 second to reorder')}
            onPointerDown={(event) => { event.stopPropagation(); beginHold(event) }}
            onPointerMove={(event) => { event.stopPropagation(); trackPointer(event) }}
            onPointerUp={(event) => { event.stopPropagation(); finishPointer() }}
            onPointerCancel={(event) => { event.stopPropagation(); finishPointer() }}
            onClick={(event) => event.stopPropagation()}
            onContextMenu={(event) => event.preventDefault()}
            className="-mt-1 grid h-10 w-10 shrink-0 touch-none place-items-center rounded-xl font-mono text-base tracking-[-.25em] text-ink-faint active:bg-cyan-50 active:text-cyan-800"
            style={{ touchAction: 'none' }}
          >⠿</button>
        </div>
      </motion.div>
    </Reorder.Item>
  )
}

export function TodayManualWorkoutCard({
  date,
  onAdd,
  onEdit,
  accent = ACCENTS.teal,
  compact = false,
  detailed = false,
}: {
  date: string
  onAdd: () => void
  onEdit?: (sessionId: string, exerciseId: string) => void
  accent?: Accent
  compact?: boolean
  detailed?: boolean
}) {
  const { data, bulkUpsert, remove, toast } = useStore()
  const { language } = useLanguage()
  const t = (value: string): string => translateInterfaceText(value, language)
  const timeline = useMemo(() => manualExerciseTimelineForDate(data, date), [data, date])
  const sessions = useMemo(() => manualSessionsForDate(data, date), [data, date])
  const [orderKeys, setOrderKeys] = useState<string[]>([])
  const orderRef = useRef<string[]>([])
  const [confirmDelete, setConfirmDelete] = useState<ManualExerciseTimelineEntry | null>(null)
  const [confirmDeleteWorkout, setConfirmDeleteWorkout] = useState(false)

  useEffect(() => {
    const available = timeline.map((item) => item.key)
    const availableSet = new Set(available)
    setOrderKeys((current) => {
      const merged = [...current.filter((key) => availableSet.has(key)), ...available.filter((key) => !current.includes(key))]
      orderRef.current = merged
      return merged
    })
  }, [timeline])

  const timelineByKey = new Map(timeline.map((item) => [item.key, item]))
  const activeOrder = orderKeys.length > 0 ? orderKeys : timeline.map((item) => item.key)
  const orderedTimeline = activeOrder.map((key) => timelineByKey.get(key)).filter((item): item is ManualExerciseTimelineEntry => Boolean(item))
  const primarySession = sessions[0] ?? null
  const primaryExercises = primarySession
    ? timeline.filter((item) => item.sessionId === primarySession.id).map((item) => item.exercise)
    : []
  const workoutTitle = primarySession
    ? manualWorkoutHasAutomaticTitle(primarySession.notes)
      ? automaticWorkoutTitle(primaryExercises, language) || t('Workout')
      : manualWorkoutTitle(primarySession.notes) ?? t('Workout')
    : t('Workout')

  const commitOrder = (): void => {
    const ordered = orderRef.current.map((key) => timelineByKey.get(key)).filter((item): item is ManualExerciseTimelineEntry => Boolean(item))
    if (ordered.length !== timeline.length) return
    const sessionIds = new Set(timeline.map((item) => item.sessionId))
    const relevantLogs = data.workout_logs.filter((log) => sessionIds.has(log.session_id))
    const resequenced = resequenceManualWorkoutLogs(relevantLogs, ordered)
    bulkUpsert('workout_logs', resequenced)
  }

  const deleteExercise = (): void => {
    if (!confirmDelete) return
    const sessionLogs = data.workout_logs.filter((log) => log.session_id === confirmDelete.sessionId)
    const selectedLogIds = new Set(confirmDelete.logIds)
    const exerciseLogs = sessionLogs.filter((log) => selectedLogIds.has(log.id))
    for (const log of exerciseLogs) remove('workout_logs', log.id)
    if (exerciseLogs.length === sessionLogs.length) remove('workout_sessions', confirmDelete.sessionId)
    setConfirmDelete(null)
    toast(t('Exercise removed'), 'ok')
  }

  const deleteWholeWorkout = (): void => {
    const plan = manualWorkoutDeletionPlan(data, date)
    for (const logId of plan.logIds) remove('workout_logs', logId)
    for (const sessionId of plan.sessionIds) remove('workout_sessions', sessionId)
    setConfirmDeleteWorkout(false)
    toast(t('Workout removed'), 'ok')
  }

  if (timeline.length === 0) {
    if (compact) {
      return (
        <button type="button" onClick={onAdd} className="flex w-full items-center justify-between gap-3 rounded-2xl border border-cyan-100/90 bg-white/68 px-4 py-3 text-left shadow-[0_16px_38px_-34px_rgba(8,145,178,.8)] active:scale-[.99]">
          <span className="min-w-0"><span className="block font-mono text-[8px] font-black tracking-[.16em] text-cyan-700 uppercase">{t('WORKOUT')}</span><span className="mt-0.5 block truncate text-sm font-black text-ink">{t('Add Workout')}</span></span>
          <span className="grid h-9 w-9 shrink-0 place-items-center rounded-xl bg-cyan-50 text-xl font-black text-cyan-800">+</span>
        </button>
      )
    }
    return (
      <button type="button" onClick={onAdd} className="group relative w-full overflow-hidden rounded-[26px] bg-[#071624] p-5 text-left text-white active:scale-[.99]" style={{ boxShadow: `0 24px 55px -34px ${accent.glowStrong}` }}>
        <div className="orbit-stars pointer-events-none absolute inset-0 opacity-40" aria-hidden /><div className="pointer-events-none absolute -right-16 -bottom-24 h-52 w-52 rounded-full bg-cyan-400/25 blur-3xl" aria-hidden />
        <div className="relative flex items-center justify-between gap-4"><div><p className="font-mono text-[9px] font-black tracking-[.18em] text-cyan-200 uppercase">{t('TRAIN YOUR WAY')}</p><h2 className="mt-1 font-display text-xl font-bold">{t('Add Workout')}</h2>{detailed && <p className="mt-1 text-xs text-slate-300">{t('Log exercises, sets, reps and weight after training.')}</p>}</div><span className="grid h-12 w-12 shrink-0 place-items-center rounded-2xl bg-cyan-400 text-2xl font-black text-slate-950 transition group-active:scale-90">+</span></div>
      </button>
    )
  }

  return (
    <div className="rounded-[26px] border border-cyan-100 bg-white/68 p-4" style={{ boxShadow: `0 20px 48px -36px ${accent.glowStrong}` }}>
      <div className="flex items-start justify-between gap-3">
        <button
          type="button"
          disabled={!onEdit || !primarySession}
          onClick={() => primarySession && onEdit?.(primarySession.id, timeline.find((item) => item.sessionId === primarySession.id)?.exercise.id ?? '')}
          className="min-w-0 text-left disabled:cursor-default"
          aria-label={`${t('Edit Workout')}: ${workoutTitle}`}
        >
          <span className="block font-mono text-[9px] font-black tracking-[.16em] text-cyan-700 uppercase">{t('WORKOUT LOGGED')}</span>
          <span className="mt-1 block truncate text-sm font-black text-ink">{workoutTitle}{sessions.length > 1 ? ` +${sessions.length - 1}` : ''}</span>
        </button>
        <button type="button" onClick={onAdd} className="shrink-0 rounded-xl bg-cyan-50 px-3 py-2 text-[10px] font-black text-cyan-800">+ {t('Add another')}</button>
      </div>
      <Reorder.Group
        as="div"
        axis="y"
        data-simple-local-gesture
        values={activeOrder}
        onReorder={(next) => {
          orderRef.current = next
          setOrderKeys(next)
        }}
        className="mt-3 space-y-2"
      >
        {orderedTimeline.map((item, index) => (
          <ManualWorkoutTimelineItem
            key={item.key}
            item={item}
            position={index + 1}
            language={language}
            onEdit={() => onEdit?.(item.sessionId, item.exercise.id)}
            onRequestDelete={() => setConfirmDelete(item)}
            onReorderCommit={commitOrder}
          />
        ))}
      </Reorder.Group>
      <p className="mt-3 text-center text-[9px] font-semibold text-ink-faint">{t('Tap to edit · Hold the handle to reorder · Swipe left to remove')}</p>
      <div className="mt-2 flex items-center justify-between gap-3">
        <p className="font-mono text-[8px] font-black tracking-wide text-ink-faint uppercase">{t('Saved as a smart preset')} · {format(parseISO(date), 'dd MMM')}</p>
        <button
          type="button"
          onClick={() => setConfirmDeleteWorkout(true)}
          aria-label={t('Delete whole workout')}
          className="grid h-8 w-8 shrink-0 place-items-center rounded-full border border-rose-100 bg-rose-50/70 text-sm font-black text-rose-500 transition active:scale-90"
        >×</button>
      </div>

      <Sheet open={Boolean(confirmDelete)} onClose={() => setConfirmDelete(null)}>
        <div role="alertdialog" aria-modal="true" aria-labelledby="delete-workout-exercise-title">
          <div className="mx-auto grid h-12 w-12 place-items-center rounded-full bg-rose-100 text-2xl font-black text-rose-600">×</div>
          <h2 id="delete-workout-exercise-title" className="mt-3 text-center font-display text-xl font-bold text-ink">{t('Delete exercise?')}</h2>
          <p className="mt-2 text-center text-sm font-medium leading-relaxed text-ink-soft">{confirmDelete ? localizedDraftName(confirmDelete.exercise, language) : ''}</p>
          <p className="mt-1 text-center text-xs leading-relaxed text-ink-faint">{t('Remove this exercise and all of its sets from this workout?')}</p>
          <div className="mt-5 grid grid-cols-2 gap-2">
            <button type="button" onClick={() => setConfirmDelete(null)} className="rounded-2xl bg-slate-100 px-4 py-3 text-sm font-black text-ink">{t('Keep exercise')}</button>
            <button type="button" onClick={deleteExercise} className="rounded-2xl bg-rose-600 px-4 py-3 text-sm font-black text-white shadow-lg shadow-rose-600/20">{t('Delete')}</button>
          </div>
        </div>
      </Sheet>

      <Sheet open={confirmDeleteWorkout} onClose={() => setConfirmDeleteWorkout(false)}>
        <div role="alertdialog" aria-modal="true" aria-labelledby="delete-whole-workout-title">
          <div className="mx-auto grid h-12 w-12 place-items-center rounded-full bg-rose-100 text-2xl font-black text-rose-600">×</div>
          <h2 id="delete-whole-workout-title" className="mt-3 text-center font-display text-xl font-bold text-ink">{t('Delete whole workout?')}</h2>
          <p className="mt-2 text-center text-xs leading-relaxed text-ink-faint">{t('This removes every exercise and set logged for this workout day.')}</p>
          <div className="mt-5 grid grid-cols-2 gap-2">
            <button type="button" onClick={() => setConfirmDeleteWorkout(false)} className="rounded-2xl bg-slate-100 px-4 py-3 text-sm font-black text-ink">{t('Cancel')}</button>
            <button type="button" onClick={deleteWholeWorkout} className="rounded-2xl bg-rose-600 px-4 py-3 text-sm font-black text-white shadow-lg shadow-rose-600/20">{t('Yes')}</button>
          </div>
        </div>
      </Sheet>
    </div>
  )
}
