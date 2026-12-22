import { prescriptionDays } from '../lib/manualWorkout.ts'
import { lazy, Suspense, useMemo, useRef, useState } from 'react'
import { addMonths, format, subDays } from 'date-fns'
import { motion } from 'framer-motion'
import { useNavigate } from 'react-router-dom'
import type { Accent } from '../lib/theme'
import { ACCENTS } from '../lib/theme'
import type { EventType, ProgramSlug } from '../lib/types'
import { useStore } from '../store/AppStore'
import { guidedProgramForDate, planForDate, programDaysForDate, simpleWorkoutPlans } from '../lib/plan'
import { currentStreak } from '../lib/streak'
import { buildReport, copyReport, downloadReport } from '../lib/exportReport'
import {
  AccentChip,
  EASE,
  GhostButton,
  GlassCard,
  GradientButton,
  SectionHeader,
  Sheet,
} from '../components/ui'
import { Calendar } from '../components/Calendar'
import { DaySheet } from '../components/DaySheet'
import { ChevronLeftIcon, ChevronRightIcon } from '../components/Icons'
import { useOrbitStore } from '../orbit/store/OrbitStore'
import { missionLabel } from '../orbit/domain/analysis'
import { useOrbitText } from '../orbit/ui/i18n'
import { hasTrainingPhaseDays, isTrainingInductionEligible } from '../lib/trainingInduction'
import { TrainingInductionPanel } from '../components/workout/TrainingInductionPanel'
import { dayLabel } from '../lib/dayLabel'
import { useLanguage } from '../lib/i18n'
import { UI_TRANSLATIONS } from '../lib/translations'
import { ManualWorkoutLogger, TodayManualWorkoutCard } from '../components/workout/ManualWorkoutLogger'
import { useFoodStore } from '../store/FoodStore'
import { accountDay, timeZoneFromSettings } from '../lib/mealTiming'
import { CompletedWorkoutHistoryCards } from '../components/workout/CompletedWorkoutHistoryCards'
import { WorkoutInsightsCard } from '../components/workout/WorkoutInsightsCard'
import { accountAccessHasSponsoredAccess, clientPolicyForAccount } from '../lib/coachAccess'
import { activeCustomWorkoutDays, stageCustomWorkoutArchive } from '../lib/customWorkout'
import { loadActiveDate, rememberActiveDate } from '../lib/activeDate'

const CustomWorkoutBuilder = lazy(() =>
  import('../components/CustomWorkoutBuilder').then((module) => ({ default: module.CustomWorkoutBuilder })),
)

const HologramStage = lazy(() =>
  import('../components/hologram/HologramStage').then((module) => ({ default: module.HologramStage })),
)

const EVENT_TYPES: Array<{ value: EventType; label: string }> = [
  { value: 'filming_championship', label: 'Filming Championship' },
  { value: 'travel', label: 'Travel' },
  { value: 'other', label: 'Other' },
]

export function WorkoutSection({ slug, accent, title }: { slug: ProgramSlug; accent: Accent; title: string }) {
  const { appAccess, coachContext, commitOwnerBoundMutation, data, upsert, remove, toast } = useStore()
  const coachPolicy = clientPolicyForAccount(appAccess, coachContext)
  const canCreateCustomWorkouts = coachPolicy.can_create_custom_workouts
  const ownerId = data.profile?.user_id ?? data.settings?.user_id
  const foodStore = useFoodStore()
  const orbit = useOrbitStore()
  const navigate = useNavigate()
  const t = useOrbitText()
  const { language } = useLanguage()
  const today = accountDay(data)
  const [month, setMonth] = useState(() => new Date(today + 'T12:00:00'))
  const [selectedDay, setSelectedDay] = useState<string | null>(null)
  const [selectedProgramDayId, setSelectedProgramDayId] = useState<string | null>(null)
  const [showEventForm, setShowEventForm] = useState(false)
  const [showExport, setShowExport] = useState(false)
  const [showWorkoutBuilder, setShowWorkoutBuilder] = useState(false)
  const [editingCustomDayId, setEditingCustomDayId] = useState<string | null>(null)
  const [deletingCustomDayId, setDeletingCustomDayId] = useState<string | null>(null)
  const [customMutationBusy, setCustomMutationBusy] = useState(false)
  const customMutationInFlight = useRef(false)
  const activeOwner = useRef(ownerId)
  activeOwner.current = ownerId
  const [showManualWorkout, setShowManualWorkout] = useState(false)
  const [editingManualSessionId, setEditingManualSessionId] = useState<string | null>(null)
  const [editingManualExerciseId, setEditingManualExerciseId] = useState<string | null>(null)
  const [lite, setLite] = useState(false)
  const detailedInterface = (data.settings?.addons.interface_mode ?? 'clean') === 'detailed'

  const receiptDate = loadActiveDate(ownerId, today, selectedDay)
  const program = data.programs.find((candidate) => candidate.slug === slug && candidate.user_id === ownerId)
  const customProgram = useMemo(
    () => data.programs.find((candidate) => candidate.slug === 'custom' && candidate.user_id === ownerId) ?? null,
    [data.programs, ownerId],
  )
  const customDays = useMemo(
    () => customProgram && ownerId
      ? activeCustomWorkoutDays(prescriptionDays(data), ownerId, customProgram.id)
          .sort((left, right) => left.weekday - right.weekday || left.sort_order - right.sort_order)
      : [],
    [customProgram, data, ownerId],
  )
  const isIulianPhase = data.profile?.persona === 'iulian' && (slug === 'transition' || slug === 'main')
  const sectionTitle = isIulianPhase
    ? slug === 'transition' ? 'Transitional Training' : 'Main Training'
    : program?.name ?? title
  const sectionSubtitle = isIulianPhase
    ? slug === 'transition' ? 'For beginners' : 'Bodybuilding'
    : program?.description ?? (slug === 'transition' ? 'Current program, home only' : 'Full training programme')
  const streak = useMemo(() => currentStreak(data, today), [data, today])
  const activeSlug = useMemo(() => guidedProgramForDate(data, receiptDate, coachPolicy.can_follow_coach_plan,
    accountAccessHasSponsoredAccess(appAccess) && !canCreateCustomWorkouts), [data, receiptDate, coachPolicy.can_follow_coach_plan, appAccess, canCreateCustomWorkouts])
  const preview = (slug === 'transition' || slug === 'main' || slug === 'coach') && slug !== activeSlug
  const activePlans = useMemo(() => preview ? simpleWorkoutPlans(data, activeSlug, receiptDate, false, canCreateCustomWorkouts) : [],
    [data, activeSlug, receiptDate, canCreateCustomWorkouts, preview])
  const fullPlans = useMemo(() => programDaysForDate(data, slug, receiptDate), [data, slug, receiptDate])
  const selectedPlans = useMemo(() => lite ? programDaysForDate(data, slug, receiptDate, true) : fullPlans, [data, lite, slug, receiptDate, fullPlans])
  const selectedPlan = selectedPlans[0] ?? planForDate(data, slug, receiptDate, lite)
  const hasInstalledPlan = Boolean(data.settings?.addons.training_induction)
  const visibleOrbitSessions = useMemo(() => orbit.state.sessions.filter((session) => session.date.startsWith(format(month, 'yyyy-MM'))), [month, orbit.state.sessions])
  const showTrainingInduction = Boolean(
    data.settings &&
    (!data.profile || isTrainingInductionEligible(data.profile.persona)) &&
    (!data.profile || data.settings.addons.newbie_mode || data.settings.addons.training_induction_skipped ||
      (coachPolicy.can_rebuild_fitness_plan && (hasInstalledPlan || !hasTrainingPhaseDays(data)))) &&
    (slug === 'transition' || slug === 'main'),
  )
  const planText = (value: string): string => {
    if (language === 'en') return value
    const exact = UI_TRANSLATIONS[value]?.[language]
    if (exact) return exact
    const foundation = value.match(/^Foundation week (\d+) of 12: (restore movement quality|build repeatable volume|progress controlled load)$/i)
    if (foundation) {
      const phase = foundation[2].toLocaleLowerCase('en')
      if (language === 'ro') {
        const detail = phase === 'restore movement quality'
          ? 'refacerea calității mișcării'
          : phase === 'build repeatable volume'
            ? 'construirea unui volum repetabil'
            : 'progresie controlată a greutății'
        return `Săptămâna ${foundation[1]} din 12: ${detail}`
      }
      const detail = phase === 'restore movement quality'
        ? 'ฟื้นคุณภาพการเคลื่อนไหว'
        : phase === 'build repeatable volume'
          ? 'สร้างปริมาณที่ทำซ้ำได้'
          : 'เพิ่มน้ำหนักอย่างควบคุม'
      return `สัปดาห์ ${foundation[1]} จาก 12: ${detail}`
    }
    return t(value)
  }

  /* Deload marking via long-press */
  const toggleDeload = (dateIso: string): void => {
    if (!ownerId) return
    const mark = data.deload_marks.find((m) => m.date === dateIso)
    if (mark) remove('deload_marks', mark.id)
    else upsert('deload_marks', { id: crypto.randomUUID(), user_id: ownerId, date: dateIso })
    toast(mark ? 'Deload removed' : 'Deload marked', 'ok')
  }

  /* Event form state */
  const [evName, setEvName] = useState('')
  const [evType, setEvType] = useState<EventType>('filming_championship')
  const [evStart, setEvStart] = useState(today)
  const [evEnd, setEvEnd] = useState(today)

  const saveEvent = (): void => {
    if (!ownerId) return
    if (!evName.trim() || evEnd < evStart) {
      toast('Give the event a name and a valid range')
      return
    }
    upsert('events', {
      id: crypto.randomUUID(),
      user_id: ownerId,
      name: evName.trim(),
      type: evType,
      start_date: evStart,
      end_date: evEnd,
      notes: '',
    })
    setShowEventForm(false)
    setEvName('')
    toast('Event added. Taper engages 5 days out', 'ok')
  }

  /* Export state */
  const [exFrom, setExFrom] = useState(format(subDays(new Date(today + 'T12:00:00'), 30), 'yyyy-MM-dd'))
  const [exTo, setExTo] = useState(today)

  const input =
    'glass w-full rounded-xl px-3 py-2.5 text-sm font-semibold text-ink outline-none placeholder:text-ink-faint'

  const deleteCustomWorkout = async (): Promise<void> => {
    if (customMutationInFlight.current) return
    if (!ownerId || !customProgram || !deletingCustomDayId || !canCreateCustomWorkouts) return
    const deletingDay = customDays.find((day) => day.id === deletingCustomDayId && day.user_id === ownerId)
    if (!deletingDay) {
      setDeletingCustomDayId(null)
      toast(planText('This workout is no longer available.'))
      return
    }
    customMutationInFlight.current = true
    setCustomMutationBusy(true)
    try {
      await commitOwnerBoundMutation(ownerId, (current) => stageCustomWorkoutArchive(current, {
        ownerID: ownerId,
        programID: customProgram.id,
        dayID: deletingDay.id,
      }))
      if (activeOwner.current !== ownerId) return
      toast(planText('Custom workout deleted'), 'ok')
      setDeletingCustomDayId(null)
    } catch {
      if (activeOwner.current === ownerId) toast(planText('Custom workout could not be deleted.'))
    } finally {
      customMutationInFlight.current = false
      setCustomMutationBusy(false)
    }
  }

  return (
    <div className="mx-auto w-full max-w-3xl">
      <SectionHeader
        accent={accent}
        title={planText(sectionTitle)}
        subtitle={detailedInterface ? planText(
          slug === 'main'
            ? "It's time to transform, no excuses"
            : slug === 'transition'
              ? 'Fitness initiation'
              : sectionSubtitle,
        ) : undefined}
        right={
          <div className="flex items-center gap-2">
            <div className="relative overflow-hidden rounded-2xl border border-white/85 bg-white/72 px-3 py-2 text-right shadow-[0_12px_30px_-20px_rgba(109,40,217,.8)] backdrop-blur-xl">
              <div className="pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-violet-400/70 to-transparent" />
              <p className="font-mono text-[7px] font-black tracking-[0.18em] text-violet-700 uppercase">{t('Streak')}</p>
              <p className="mt-0.5 whitespace-nowrap font-mono text-[11px] font-black text-ink">🔥 {t(`${streak} ${streak === 1 ? 'day' : 'days'}`)}</p>
            </div>
          </div>
        }
      />

      <div className="flex flex-col gap-5">
        {showTrainingInduction && (
          <div data-training-section="rebuild" className={hasInstalledPlan ? 'order-[99]' : 'order-first'}>
            <TrainingInductionPanel slug={slug} />
          </div>
        )}

        {slug !== 'custom' && hasInstalledPlan && (
          <div data-training-section="signal">
            <Suspense fallback={<div className="glass h-[300px] rounded-3xl" aria-hidden />}>
              <HologramStage
                dayType={selectedPlan.programDay?.day_type ?? null}
                exerciseNames={selectedPlan.exercises.map((exercise) => exercise.name)}
                accent={accent}
                height={300}
              />
            </Suspense>
          </div>
        )}

        {/* Today hero */}
        <div data-training-section="today" className="space-y-3">
          {preview && <p className="rounded-xl bg-white/70 px-4 py-3 text-sm font-semibold text-ink-soft">
            {t('Active plan')} · {activePlans.filter(p => p.exercises.length).map(p => planText(p.programDay?.name ?? '')).join(' · ') || t('Rest day')}
          </p>}
          {(selectedPlans.length > 0 ? selectedPlans : [selectedPlan]).map((dailyPlan, index) => (
            <motion.div key={dailyPlan.programDay?.id ?? `rest-${index}`} initial={{ opacity: 0, y: 16 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.45, delay: index * 0.04, ease: EASE }}>
              <GlassCard accent={accent} breathe className="p-5">
                <div className="flex items-center justify-between gap-3">
                  <div className="min-w-0">
                    <p className="font-mono text-[11px] font-bold tracking-widest text-ink-faint uppercase">{preview ? t('Plan preview') + ' · ' + dayLabel(receiptDate, language) : receiptDate === today ? t(index === 0 ? 'Today' : 'Later today') : dayLabel(receiptDate, language)}</p>
                    <h2 data-plan-day-id={dailyPlan.programDay?.id ?? ''} className="break-words font-display text-xl font-bold text-ink">
                      {planText(dailyPlan.isRecoveryMicro ? 'Recovery micro-session' : (dailyPlan.programDay?.name ?? 'Rest day'))}
                    </h2>
                    {dailyPlan.programDay && (
                      <p className="text-xs font-semibold text-ink-soft">
                        {t(`~${dailyPlan.programDay.est_minutes} min · ${dailyPlan.exercises.length} exercises`)}
                      </p>
                    )}
                  </div>
                  {dailyPlan.exercises.length > 0 && (
                    <GradientButton accent={accent} onClick={() => { setSelectedProgramDayId(dailyPlan.programDay?.id ?? null); setSelectedDay(receiptDate) }} className="shrink-0">
                      Open
                    </GradientButton>
                  )}
                </div>
                {dailyPlan.badges.length > 0 && (
                  <div className="mt-2.5 flex flex-wrap gap-1.5">
                    {dailyPlan.badges.slice(0, 3).map((b) => (
                      <AccentChip key={b} accent={ACCENTS.amber}>
                        {planText(b).toUpperCase()}
                      </AccentChip>
                    ))}
                  </div>
                )}
              </GlassCard>
            </motion.div>
          ))}
        </div>

        {slug !== 'custom' && hasInstalledPlan && fullPlans.some(plan => plan.exercises.length > 0) && (
          <div data-training-section="mode" className="grid grid-cols-2 rounded-2xl bg-ink/5 p-1" role="group" aria-label={t('Session mode')}>
            {[
              { label: t('Full session'), value: false },
              { label: t('Minimum effective'), value: true },
            ].map((option) => (
              <button
                key={option.label}
                type="button"
                aria-pressed={lite === option.value}
                onClick={() => setLite(option.value)}
                className={`min-h-11 rounded-xl px-3 text-xs font-black transition ${lite === option.value ? 'bg-white text-ink shadow-sm' : 'text-ink-soft'}`}
              >
                {option.label}
              </button>
            ))}
          </div>
        )}

        {/* Calendar */}
        <div data-training-section="calendar">
        <GlassCard accent={accent} className="p-4 sm:p-5">
          <div className="mb-4 flex items-center justify-between">
            <button
              type="button"
              onClick={() => setMonth((m) => addMonths(m, -1))}
              className="glass flex h-9 w-9 items-center justify-center rounded-full text-ink-soft active:scale-95"
              aria-label="Previous month"
            >
              <ChevronLeftIcon className="h-4 w-4" />
            </button>
            <h2 className="font-display text-lg font-bold text-ink">{format(month, 'MMMM yyyy')}</h2>
            <button
              type="button"
              onClick={() => setMonth((m) => addMonths(m, 1))}
              className="glass flex h-9 w-9 items-center justify-center rounded-full text-ink-soft active:scale-95"
              aria-label="Next month"
            >
              <ChevronRightIcon className="h-4 w-4" />
            </button>
          </div>
          <Calendar
            month={month}
            data={data}
            slug={slug}
            accent={accent}
            orbitSessions={visibleOrbitSessions}
            onSelectDay={(date) => { rememberActiveDate(ownerId, date); setSelectedProgramDayId(null); setSelectedDay(date) }}
            onLongPressDay={toggleDeload}
          />
          {detailedInterface && <p className="mt-3 text-center text-[11px] font-medium text-ink-faint">
            Tap a day to plan it. Hold to mark deload.
          </p>}
          {visibleOrbitSessions.length > 0 && <div className="mt-4 space-y-2 border-t border-white/70 pt-4"><p className="font-mono text-[10px] font-bold tracking-widest text-sky-800">{t('FITR MAX ORBIT · PRESCRIBED / COMPLETED')}</p>{visibleOrbitSessions.slice(0, 8).map((session) => <div key={session.id} className="flex items-center justify-between gap-3 rounded-2xl bg-sky-50/65 px-3 py-2.5"><div className="min-w-0"><p className="truncate text-xs font-bold text-ink">{dayLabel(session.date, language)} · {t(session.adapted.title)}</p><p className="text-[10px] text-ink-soft">{t(missionLabel(session.adapted.mission))} · {session.adapted.duration_min} min · {t(session.status)}</p></div><button type="button" onClick={() => session.completion_run_id ? navigate(`/orbit/debrief/${session.completion_run_id}`) : navigate('/orbit/run', { state: { mission: session.adapted.mission, campaignSessionId: session.id } })} className="shrink-0 rounded-xl bg-sky-900 px-3 py-2 text-[10px] font-bold text-white">{t(session.completion_run_id ? 'Debrief' : 'Start run')}</button></div>)}</div>}
        </GlassCard>
        </div>


        {canCreateCustomWorkouts && (
          <TodayManualWorkoutCard
            detailed={detailedInterface}
            date={receiptDate}
            onAdd={() => {
              setEditingManualSessionId(null)
              setEditingManualExerciseId(null)
              setShowManualWorkout(true)
            }}
            onEdit={(sessionId, exerciseId) => {
              setEditingManualSessionId(sessionId)
              setEditingManualExerciseId(exerciseId)
              setShowManualWorkout(true)
            }}
            accent={accent}
          />
        )}

        <CompletedWorkoutHistoryCards date={receiptDate} accent={accent} includeQuickLogs={false} />
        <WorkoutInsightsCard anchorDate={receiptDate} accent={accent} />

        {/* Custom workout studio */}
        {canCreateCustomWorkouts && (
          <div className="relative overflow-hidden rounded-[30px] border border-violet-200/35 bg-[#07111f] p-5 text-white shadow-[0_28px_70px_-38px_rgba(109,40,217,.95)] sm:p-6">
            <div className="orbit-stars pointer-events-none absolute inset-0 opacity-55" aria-hidden />
            <div className="pointer-events-none absolute -top-24 right-[-3rem] h-64 w-64 rounded-full bg-violet-500/25 blur-3xl" aria-hidden />
            <div className="pointer-events-none absolute -bottom-28 left-[-4rem] h-56 w-56 rounded-full bg-cyan-400/15 blur-3xl" aria-hidden />
            <div className="relative grid items-center gap-5 sm:grid-cols-[minmax(0,1fr)_auto]">
              <div>
                <p className="font-mono text-[9px] font-black tracking-[.2em] text-cyan-200 uppercase">{t('FITR MAX WORKOUT STUDIO')}</p>
                <h2 className="mt-2 font-display text-2xl font-bold">{t('Create your own workout')}</h2>
                {detailedInterface && <p className="mt-2 max-w-lg text-sm leading-relaxed text-slate-300">{t('Search machines, free weights, calisthenics, street training, HIIT and mobility. Your muscle map updates as you build.')}</p>}
              </div>
              <button type="button" onClick={() => { setEditingCustomDayId(null); setShowWorkoutBuilder(true) }} className="min-h-14 rounded-2xl bg-gradient-to-r from-violet-600 via-fuchsia-500 to-cyan-400 px-6 text-sm font-black text-white shadow-[0_18px_42px_-18px_rgba(168,85,247,.9)] transition active:scale-[.98]">
                {t('Build a workout')} →
              </button>
            </div>
          </div>
        )}

        {slug === 'custom' && canCreateCustomWorkouts && customDays.length > 0 && (
          <GlassCard accent={ACCENTS.violet} className="p-5">
            <h2 className="font-display text-lg font-bold text-ink">{planText('Saved custom workouts')}</h2>
            <p className="mt-1 text-xs font-semibold text-ink-soft">{planText('Open a saved workout to adjust its name, day, style or movements.')}</p>
            <div className="mt-4 space-y-2">
              {customDays.map((day) => {
                const exerciseCount = data.exercises.filter((exercise) =>
                  exercise.user_id === ownerId && exercise.program_day_id === day.id,
                ).length
                return (
                  <div key={day.id} data-custom-workout-id={day.id} className="rounded-2xl border border-violet-100 bg-white/70 p-3">
                    <div className="flex items-start justify-between gap-3">
                      <div className="min-w-0">
                        <p className="break-words text-sm font-black text-ink">{day.name}</p>
                        <p className="mt-0.5 text-[10px] font-semibold text-ink-soft">
                          {new Intl.DateTimeFormat(language === 'ro' ? 'ro-RO' : language === 'th' ? 'th-TH' : 'en-GB', { weekday: 'long' }).format(new Date(2026, 0, 4 + day.weekday))}
                          {' · '}{exerciseCount} {planText(exerciseCount === 1 ? 'exercise' : 'exercises')}
                          {' · '}{planText(day.session_mode === 'tracked' ? 'Tracked' : 'Guided')}
                        </p>
                      </div>
                      <div className="flex shrink-0 gap-2">
                        <button type="button" onClick={() => { setEditingCustomDayId(day.id); setShowWorkoutBuilder(true) }} className="min-h-11 rounded-xl bg-violet-50 px-3 text-xs font-black text-violet-800">{planText('Edit workout')}</button>
                        <button type="button" onClick={() => setDeletingCustomDayId(day.id)} className="min-h-11 rounded-xl bg-rose-50 px-3 text-xs font-black text-rose-700">{planText('Delete workout')}</button>
                      </div>
                    </div>
                  </div>
                )
              })}
            </div>
          </GlassCard>
        )}

        {/* Events */}
        <GlassCard accent={ACCENTS.amber} className="p-5">
          <div className="flex items-center justify-between">
            <h2 className="font-display text-lg font-bold text-ink">Events & travel</h2>
            <GhostButton onClick={() => setShowEventForm(true)}>+ Add</GhostButton>
          </div>
          {data.events.length === 0 ? (
            <p className="mt-2 text-sm font-medium text-ink-soft">
              Important events and travel go here. The five days before an event ramp amber to
              crimson so FITR MAX can protect your taper and recovery.
            </p>
          ) : (
            <div className="mt-3 space-y-2">
              {[...data.events]
                .sort((a, b) => a.start_date.localeCompare(b.start_date))
                .map((ev) => (
                  <div key={ev.id} className="flex items-center justify-between gap-2 rounded-2xl px-3.5 py-2.5" style={{ background: 'rgba(255,255,255,0.55)' }}>
                    <div className="min-w-0">
                      <p className="truncate text-sm font-bold text-ink">{ev.name}</p>
                      <p className="font-mono text-[11px] font-semibold text-ink-soft">
                        {dayLabel(ev.start_date, language)} → {dayLabel(ev.end_date, language)} · {EVENT_TYPES.find((t) => t.value === ev.type)?.label}
                      </p>
                    </div>
                    <button
                      type="button"
                      onClick={() => remove('events', ev.id)}
                      className="shrink-0 rounded-full px-2.5 py-1 text-xs font-bold text-crimson/80 hover:bg-crimson/10"
                    >
                      Remove
                    </button>
                  </div>
                ))}
            </div>
          )}
        </GlassCard>

        {/* Export */}
        <div className="flex justify-end">
          <GhostButton onClick={() => setShowExport(true)}>Export for AI assessment</GhostButton>
        </div>

      </div>

      {/* Day sheet */}
      {selectedDay && (
        <DaySheet
          open={!!selectedDay}
          onClose={() => setSelectedDay(null)}
          dateIso={selectedDay}
          slug={slug}
          accent={accent}
          initialLite={lite}
          initialProgramDayId={selectedProgramDayId ?? undefined}
        />
      )}

      {canCreateCustomWorkouts && (
        <Suspense fallback={null}>
          <CustomWorkoutBuilder
            open={showWorkoutBuilder}
            editingDayId={editingCustomDayId}
            onClose={() => { setShowWorkoutBuilder(false); setEditingCustomDayId(null) }}
            onSaved={() => {
              if (slug !== 'custom') navigate('/custom-workouts')
            }}
            accent={ACCENTS.violet}
          />
        </Suspense>
      )}

      <Sheet open={Boolean(deletingCustomDayId)} onClose={() => { if (!customMutationBusy) setDeletingCustomDayId(null) }}>
        <div role="alertdialog" aria-labelledby="delete-custom-workout-title">
          <h2 id="delete-custom-workout-title" className="font-display text-xl font-bold text-ink">{planText('Delete this workout?')}</h2>
          <p className="mt-2 text-sm font-semibold leading-relaxed text-ink-soft">{planText('This removes the saved custom workout from your active plan. Completed workout history and its prescription stay intact.')}</p>
          <div className="mt-5 flex gap-2">
            <button type="button" disabled={customMutationBusy} onClick={() => setDeletingCustomDayId(null)} className="min-h-12 flex-1 rounded-2xl bg-ink/5 px-4 text-sm font-black text-ink-soft disabled:opacity-45">{planText('Keep workout')}</button>
            <button type="button" disabled={customMutationBusy} onClick={() => void deleteCustomWorkout()} className="min-h-12 flex-1 rounded-2xl bg-rose-600 px-4 text-sm font-black text-white disabled:opacity-45">{planText(customMutationBusy ? 'Deleting…' : 'Delete workout')}</button>
          </div>
        </div>
      </Sheet>

      {canCreateCustomWorkouts && (
        <ManualWorkoutLogger
          open={showManualWorkout}
          onClose={() => {
            setShowManualWorkout(false)
            setEditingManualSessionId(null)
            setEditingManualExerciseId(null)
          }}
          date={data.workout_sessions.find((session) => session.id === editingManualSessionId && session.user_id === ownerId)?.date ?? loadActiveDate(ownerId, today, selectedDay)}
          editSessionId={editingManualSessionId}
          focusExerciseId={editingManualExerciseId}
          accent={accent}
        />
      )}

      {/* Event form */}
      <Sheet open={showEventForm} onClose={() => setShowEventForm(false)}>
        <h2 className="font-display text-xl font-bold text-ink">New event</h2>
        <div className="mt-4 space-y-3">
          <input className={input} placeholder="CISMM Monterrey" value={evName} onChange={(e) => setEvName(e.target.value)} />
          <div className="flex flex-wrap gap-2">
            {EVENT_TYPES.map((t) => (
              <button
                key={t.value}
                type="button"
                onClick={() => setEvType(t.value)}
                className="rounded-full px-3 py-1.5 text-xs font-bold transition-all"
                style={
                  evType === t.value
                    ? { background: ACCENTS.amber.gradient, color: '#fff' }
                    : { background: 'rgba(255,255,255,0.6)', color: '#55555f', border: '1px solid rgba(26,26,34,0.08)' }
                }
              >
                {t.label}
              </button>
            ))}
          </div>
          <div className="flex gap-3">
            <label className="flex-1 text-xs font-bold text-ink-soft">
              From
              <input type="date" className={`${input} mt-1`} value={evStart} onChange={(e) => setEvStart(e.target.value)} />
            </label>
            <label className="flex-1 text-xs font-bold text-ink-soft">
              To
              <input type="date" className={`${input} mt-1`} value={evEnd} onChange={(e) => setEvEnd(e.target.value)} />
            </label>
          </div>
          <GradientButton accent={ACCENTS.amber} className="w-full" onClick={saveEvent}>
            Save event
          </GradientButton>
        </div>
      </Sheet>

      {/* Export sheet */}
      <Sheet open={showExport} onClose={() => setShowExport(false)}>
        <h2 className="font-display text-xl font-bold text-ink">Export for AI assessment</h2>
        <p className="mt-1 text-sm font-medium text-ink-soft">
          Clean Markdown: calendar, sessions, daily logs and your current stats. Paste it straight
          into an AI.
        </p>
        <div className="mt-4 flex gap-3">
          <label className="flex-1 text-xs font-bold text-ink-soft">
            From
            <input type="date" className={`${input} mt-1`} value={exFrom} onChange={(e) => setExFrom(e.target.value)} />
          </label>
          <label className="flex-1 text-xs font-bold text-ink-soft">
            To
            <input type="date" className={`${input} mt-1`} value={exTo} onChange={(e) => setExTo(e.target.value)} />
          </label>
        </div>
        <div className="mt-4 flex gap-2">
          <GradientButton
            accent={accent}
            className="flex-1"
            onClick={() => {
              downloadReport(buildReport(data, slug, exFrom, exTo, {
                meals: foodStore.meals,
                entries: foodStore.entries,
                timeZone: timeZoneFromSettings(data.settings),
              }), `apex-${slug}-${exFrom}-${exTo}.md`)
              toast('Report downloaded', 'ok')
            }}
          >
            Download .md
          </GradientButton>
          <GhostButton
            className="flex-1"
            onClick={() => {
              void copyReport(buildReport(data, slug, exFrom, exTo, {
                meals: foodStore.meals,
                entries: foodStore.entries,
                timeZone: timeZoneFromSettings(data.settings),
              })).then((ok) =>
                toast(ok ? 'Copied to clipboard' : 'Clipboard blocked', ok ? 'ok' : 'error'),
              )
            }}
          >
            Copy
          </GhostButton>
        </div>
      </Sheet>
    </div>
  )
}
