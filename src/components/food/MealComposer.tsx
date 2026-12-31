import { yesterdayMealItems } from '../../lib/mealYesterday.ts'
import { aroundThePlan, sameFoods, usualReason, type UsualMeal } from '../../lib/usualMeal.ts'
import { lazy, Suspense, useEffect, useMemo, useRef, useState } from 'react'
import { AnimatePresence, motion, useReducedMotion } from 'framer-motion'
import { ACCENTS } from '../../lib/theme'
import {
  availableFoodUnits,
  beginFoodSelection,
  calculatePortion,
  commitFoodSelection,
  composerItemFromSelection,
  displayFoodName,
  expandFoodSearchQueries,
  foodFromLoggedEntry,
  foodNeedsPrivateMaterialization,
  isFoodNutritionComplete,
  isOwnFood,
  isPlannedPrescriptionFood,
  mealTotals,
  mergeExtendedFoodResults,
  normalizeFoodSearch,
  rankFoods,
  relabelledItem,
  type ComposerFoodItem,
  type FoodRecord,
  type FoodSelectionDraft,
  type FoodUnit,
  type MealSlot,
} from '../../lib/food'
import { completeOwnFood, correctOwnFood, newOwnFood, type OwnFoodDraft } from '../../lib/ownFood'
import { useFoodStore } from '../../store/FoodStore'
import { mealOnPlate } from './mealOnPlate'
import { MealStartLine } from './MealStartLine'
import { OwnFoodSheet } from './OwnFoodSheet'
import { DecimalInput } from '../DecimalInput'
import { useMealFromPlan } from '../plan/useMealFromPlan'
import { ErrorBoundary } from '../Recovery'
import { DialogPanel, GlassCard } from '../ui'
import { BarcodeIcon } from '../Icons'
import { readableError, translateInterfaceText, useLanguage } from '../../lib/i18n'
import { macroGuide, mealBlockIdempotencyKey, mealBlockLabel, normalizeMealBlockSettings, type MealBlockIdentity, type MealBlockKind } from '../../lib/mealBlocks'
import { useStore } from '../../store/AppStore'
import { rankMealHistoryRecommendations } from '../../lib/mealExperience'
import { clockToMinute, mealFinishTime, minutesEating, minuteToClock, pickedFinishTime, timeZoneFromSettings, zonedClock } from '../../lib/mealTiming'
import { isDrink, readEatingTimes, type EatenMeal } from '../../lib/eatingTime'
import { scoreGoalHistory, targetsOnDay } from '../../lib/nutrition'
import { todaysNutrition } from '../../lib/todaysNutrition'
import { ATHLETE_SUPPORT_PROTOCOLS } from '../../lib/personalProtocol'
import { bespokePersonaFor } from '../../lib/profilePolicy'
import type { IntroLanguage } from '../../lib/introLanguage'
import { mealMacroStatus, type MealMacroKind } from '../../lib/mealMacroGuidance'
import { defaultMealGuideSections } from '../../lib/mealGuide'
import {
  mealUndoSecondsRemaining,
  removeMealItemWithUndo,
  restoreMealItemFromUndo,
  type MealUndoState,
} from '../../lib/mealUndo'
import {
  foodNutrientEvidence,
  nutritionFactSections,
  type NutrientEvidenceObservation,
} from '../../lib/nutrientEvidence'

const BarcodeScanner = lazy(() => import('./BarcodeScanner').then((module) => ({ default: module.BarcodeScanner })))
const amber = ACCENTS.amber

interface MealComposerProps {
  slot: MealSlot
  date?: string
  planning?: boolean
  title?: string
  initialItems?: ComposerFoodItem[]
  plannedMealId?: string | null
  mealBlockId?: MealBlockKind | null
  mealIdentity?: MealBlockIdentity | null
  targetTime?: string | null
  replaceMealId?: string | null
  onClose: () => void
  onLogged?: () => void
}

function foodProvenanceLabel(food: FoodRecord): string {
  if (food.reference_note) return food.reference_note
  if (food.source === 'private') return 'Your own food'
  if (food.source === 'open_food_facts') return 'Check the package label.'
  if (food.confidence === 'provider_verified') return 'Verified label or nutrition-provider reference'
  return 'Curated reference profile. Product labels can vary.'
}

function NutrientDetailDialog({
  food,
  language,
  onClose,
}: {
  food: FoodRecord
  language: IntroLanguage
  onClose: () => void
}) {
  const t = (value: string): string => translateInterfaceText(value, language)
  const reduceMotion = useReducedMotion() ?? false
  const dialogRef = useRef<HTMLDivElement>(null)
  const closeRef = useRef<HTMLButtonElement>(null)
  const onCloseRef = useRef(onClose)
  const rows = foodNutrientEvidence(food)
  const sections = nutritionFactSections(rows)
  const presentation = {
    facts: { title: 'Nutrition facts', icon: '▦', tint: 'text-amber-800 bg-amber-500/10' },
    vitamins: { title: 'Vitamins', icon: '✦', tint: 'text-violet-700 bg-violet-500/10' },
    minerals: { title: 'Minerals', icon: '◆', tint: 'text-cyan-700 bg-cyan-500/10' },
  } as const
  const statusLabel = (status: NutrientEvidenceObservation['observation_status']): string => ({
    measured: 'Measured',
    calculated: 'Calculated by source',
    estimated: 'Estimated',
    reported: 'Reported on source label',
    trace: 'Trace',
    below_detection: 'Below detection',
    not_measured: 'Not measured',
    missing: 'Not available',
  })[status]
  const valueLabel = (row: NutrientEvidenceObservation): string => {
    if (row.value_per_100 == null) return t(statusLabel(row.observation_status))
    const value = Number.isInteger(row.value_per_100) || row.value_per_100 >= 100
      ? row.value_per_100.toFixed(0)
      : row.value_per_100 >= 10
        ? row.value_per_100.toFixed(1)
        : row.value_per_100.toFixed(2).replace(/0+$/, '').replace(/\.$/, '')
    return `${value} ${row.unit}`
  }

  useEffect(() => { onCloseRef.current = onClose }, [onClose])

  useEffect(() => {
    const previousFocus = document.activeElement instanceof HTMLElement ? document.activeElement : null
    const amountDialog = document.querySelector<HTMLElement>('[data-food-amount-dialog="true"]')
    const previousAriaHidden = amountDialog?.getAttribute('aria-hidden')
    amountDialog?.setAttribute('inert', '')
    amountDialog?.setAttribute('aria-hidden', 'true')
    closeRef.current?.focus()

    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        event.preventDefault()
        onCloseRef.current()
        return
      }
      if (event.key === 'Tab') {
        const dialog = dialogRef.current
        if (!dialog) return
        const focusable = [...dialog.querySelectorAll<HTMLElement>(
          'button:not([disabled]), [href], input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])',
        )].filter((element) => !element.hasAttribute('hidden'))
        if (!focusable.length) {
          event.preventDefault()
          dialog.focus()
          return
        }
        const first = focusable[0]
        const last = focusable[focusable.length - 1]
        const active = document.activeElement
        if (event.shiftKey && (active === first || !dialog.contains(active))) {
          event.preventDefault()
          last.focus()
        } else if (!event.shiftKey && active === last) {
          event.preventDefault()
          first.focus()
        }
      }
    }
    window.addEventListener('keydown', onKeyDown)
    return () => {
      window.removeEventListener('keydown', onKeyDown)
      amountDialog?.removeAttribute('inert')
      if (previousAriaHidden == null) amountDialog?.removeAttribute('aria-hidden')
      else amountDialog?.setAttribute('aria-hidden', previousAriaHidden)
      previousFocus?.focus()
    }
  }, [])

  return (
    <motion.div
      initial={reduceMotion ? false : { opacity: 0 }}
      animate={{ opacity: 1 }}
      exit={{ opacity: 0 }}
      className="fixed inset-0 z-[120] overflow-y-auto bg-slate-950/55 px-4 py-[calc(1rem+env(safe-area-inset-top))] backdrop-blur-md"
      onPointerDown={(event) => { if (event.target === event.currentTarget) onCloseRef.current() }}
    >
      <motion.div
        ref={dialogRef}
        initial={reduceMotion ? false : { y: 22, opacity: 0, scale: 0.98 }}
        animate={{ y: 0, opacity: 1, scale: 1 }}
        exit={{ y: 12, opacity: 0, scale: 0.98 }}
        role="dialog"
        aria-modal="true"
        aria-labelledby="food-nutrient-detail-title"
        tabIndex={-1}
        className="mx-auto w-full max-w-xl rounded-[2rem] border border-white/90 bg-canvas/98 p-5 shadow-[0_34px_100px_-28px_rgba(15,23,42,.72)]"
        onPointerDown={(event) => event.stopPropagation()}
      >
        <div className="flex items-start justify-between gap-4">
          <div className="min-w-0">
            <p className="font-mono text-[10px] font-black tracking-[.17em] text-cyan-700 uppercase">{t('Detailed nutrition')}</p>
            <h3 id="food-nutrient-detail-title" className="mt-1 break-words font-display text-2xl leading-tight font-black text-ink">{displayFoodName(food, language)}</h3>
            <p className="mt-1 break-words text-xs leading-relaxed font-semibold text-ink-soft">
              {t('Per 100')} {food.nutrition_basis === 'per_100ml' ? 'ml' : 'g'}
              {!['', 'unknown', 'unspecified', 'not_specified'].includes(food.preparation_state)
                ? ` · ${t(food.preparation_state.replace('_', ' '))}`
                : ''}
            </p>
          </div>
          <button ref={closeRef} type="button" onClick={() => onCloseRef.current()} className="grid h-11 w-11 shrink-0 place-items-center rounded-full bg-white/80 text-xl font-black text-ink-soft" aria-label={t('Close')}>×</button>
        </div>

        <div className="mt-5 space-y-4">
          {sections.map((section) => {
            const style = presentation[section.kind]
            return (
              <section key={section.kind}>
                <div className={`inline-flex items-center gap-2 rounded-full px-3 py-1.5 ${style.tint}`}>
                  <span aria-hidden="true" className="font-mono text-xs font-black">{style.icon}</span>
                  <h4 className="text-xs font-black">{t(style.title)}</h4>
                </div>
                <div className="mt-2 divide-y divide-ink/7 overflow-hidden rounded-2xl border border-white/90 bg-white/72 px-4">
                  {section.rows.map((row) => (
                    <div key={`${row.observation.nutrient_code}:${row.observation.unit}`} className="flex items-start justify-between gap-4 py-3">
                      <p className={`${row.depth ? 'pl-5 font-bold text-ink-soft' : 'font-black text-ink'} min-w-0 flex-1 break-words text-sm leading-snug`}>
                        {t(row.label)}
                      </p>
                      <p className="shrink-0 text-right font-mono text-xs leading-snug font-black text-ink">{valueLabel(row.observation)}</p>
                    </div>
                  ))}
                </div>
              </section>
            )
          })}
          {!rows.length && (
            <div className="rounded-2xl bg-white/72 p-4">
              <p className="font-display text-base font-black text-ink">{t('No detailed nutrient evidence')}</p>
              <p className="mt-1 text-xs leading-relaxed font-semibold text-ink-soft">{t('The available label does not report vitamins, minerals or additional nutrient values.')}</p>
            </div>
          )}
        </div>

      </motion.div>
    </motion.div>
  )
}

function UsualMealRow({ items, reason, dish, onPick }: { items: ComposerFoodItem[]; reason: string; dish?: string; onPick: () => void }) {
  const { language } = useLanguage()
  const kcal = translateInterfaceText('kcal', language)
  return (
    <button type="button" onClick={onPick} className="flex w-full items-center gap-3 rounded-2xl border border-white/90 bg-white/76 p-3.5 text-left shadow-sm active:scale-[.99]">
      <span className="min-w-0 flex-1">
        <span className="block break-words text-[15px] leading-snug font-bold text-ink">{dish ?? items.map((item) => displayFoodName(item.food, language)).join(', ')}</span>
        <span className="mt-1 block text-xs font-medium text-ink-soft">{reason} · {mealTotals(items).kcal}{'\u00a0'}{kcal}</span>
      </span>
      <span aria-hidden="true" className="grid h-12 w-12 shrink-0 place-items-center rounded-full bg-amber-500/10 text-2xl font-bold text-amber-700">+</span>
    </button>
  )
}

const MEAL_PROTOCOL_INDEX: Record<MealSlot, number> = {
  breakfast: 0,
  lunch: 1,
  snack: 2,
  dinner: 3,
}

function goalAdjustedProtocolLine(line: string, persona: string, goal: string): string {
  const scale = persona === 'june'
    ? goal === 'recomp' ? 0.85 : goal === 'maintain' ? 0.93 : 1
    : goal === 'bulk' ? 1.1 : goal === 'maintain' ? 1.04 : 1
  if (scale === 1 || !/(?:oats?|bulgur|sweet potato|rice|evoo|walnuts?|seeds?|protein|whey)/i.test(line)) return line
  return line.replace(/^(\d+)(?:-(\d+))?\s*(g|ml)\b/i, (_match, lowText: string, highText: string | undefined, unit: string) => {
    const low = Math.max(1, Math.round((Number(lowText) * scale) / 5) * 5)
    const high = highText ? Math.max(low, Math.round((Number(highText) * scale) / 5) * 5) : null
    return `${low}${high && high !== low ? `-${high}` : ''} ${unit}`
  })
}

function protocolFoodQuery(line: string): { query: string; quantity: number; unit: FoodUnit } {
  const ranged = line.match(/^(\d+)(?:-(\d+))?\s*(g|ml)\s+(.+)$/i)
  if (ranged) {
    const low = Number(ranged[1])
    const high = ranged[2] ? Number(ranged[2]) : low
    return { query: ranged[4].replace(/\s+(?:when|or|according|providing|with)\b.*$/i, '').trim(), quantity: Math.round((low + high) / 2), unit: ranged[3].toLowerCase() as FoodUnit }
  }
  const piece = line.match(/^1\s+(.+)$/i)
  if (piece) return { query: piece[1].replace(/\s+or\b.*$/i, '').trim(), quantity: 1, unit: 'piece' }
  return {
    query: line.replace(/^Optional\s+/i, '').replace(/\s+or\b.*$/i, '').trim(),
    quantity: 100,
    unit: 'g',
  }
}

function translateProtocolLine(line: string, language: IntroLanguage): string {
  const portion = line.match(/^(\d+(?:-\d+)?\s*(?:g|ml))\s+(.+)$/i)
  if (!portion) return translateInterfaceText(line, language)
  return `${portion[1]} ${translateInterfaceText(portion[2], language)}`
}

export function MealComposer({
  slot,
  date,
  planning = false,
  title,
  initialItems = [],
  plannedMealId = null,
  mealBlockId = null,
  mealIdentity = null,
  targetTime = null,
  replaceMealId = null,
  onClose,
  onLogged,
}: MealComposerProps) {
  const store = useFoodStore()
  const { data, setSettings, mealPlan: { plan }, changeMealPlan } = useStore()
  const { language } = useLanguage()
  const t = (value: string): string => translateInterfaceText(value, language)
  const slotLabel = translateInterfaceText(`${slot[0].toUpperCase()}${slot.slice(1)}`, language)
  const timeZone = timeZoneFromSettings(data.settings)
  const currentClock = zonedClock(new Date(), timeZone)
  const mealDate = date ?? currentClock.date
  const activeOwnerId = data.profile?.user_id ?? data.settings?.user_id ?? null
  const replacedMeal = replaceMealId ? store.meals.find((meal) => meal.id === replaceMealId) : null
  const mealBlockSettings = useMemo(() => normalizeMealBlockSettings(data.settings?.addons.meal_blocks), [data.settings?.addons.meal_blocks])
  const mealKind: MealBlockKind = mealBlockId ?? slot
  const tappedTime = !mealIdentity && !mealBlockId && !plannedMealId ? targetTime : null
  const usualTime = (tappedTime ? null : targetTime) ?? mealBlockSettings.blocks.find((block) => block.id === mealKind)!.time
  const [openedFinish] = useState(() => replacedMeal?.logged_at ?? (tappedTime
    ? pickedFinishTime(mealDate, tappedTime, usualTime, new Date(), timeZone)
    : mealFinishTime(mealDate, usualTime, new Date(), timeZone)))
  const openedTime = zonedClock(openedFinish, timeZone).time
  const [items, setItems] = useState<ComposerFoodItem[]>(initialItems)
  const [editSnapshot] = useState(() => replacedMeal ? {
    version: replacedMeal.client_idempotency_key,
    entryIds: initialItems.map(item => item.id),
  } : undefined)
  const fromPlan = useMealFromPlan(mealDate, mealKind)
  /** The meal of the plan that was put on the plate with one tap. */
  const [opened, setOpened] = useState<typeof fromPlan>(null)
  const usualChoices = useMemo(() => {
    const foods = new Map(store.foods.map((food) => [food.id, food]))
    const { before, after } = aroundThePlan(Object.keys(plan?.days ?? {}).sort()[0] ?? '9999', {
      kind: mealKind, date: mealDate, owner: activeOwnerId, meals: store.meals, entries: store.entries, foods,
      preferences: store.preferences, weekly: data.settings?.addons.meal_memory_mode === 'weekly',
    })
    const yesterday = yesterdayMealItems(mealDate, mealKind, activeOwnerId, store.meals, store.entries, foods)
    return { before, after, yesterday: [...before, ...after].some((meal) => sameFoods(meal.items, yesterday)) ? [] : yesterday }
  }, [plan, mealDate, mealKind, activeOwnerId, store.meals, store.entries, store.foods, store.preferences, data.settings?.addons.meal_memory_mode])
  const [name, setName] = useState(title ?? slotLabel)
  const [finishedTime, setFinishedTime] = useState(openedTime)
  const eatingTimes = useMemo(() => readEatingTimes(data.settings?.addons.eating_times), [data.settings?.addons.eating_times])
  const [savedStart] = useState(() => {
    const minutes = replaceMealId ? eatingTimes[replaceMealId]?.minutes : 0
    return minutes ? minuteToClock(clockToMinute(openedTime) - minutes) : null
  })
  const [startedTime, setStartedTime] = useState(savedStart)
  const [query, setQuery] = useState('')
  const [remoteResults, setRemoteResults] = useState<FoodRecord[]>([])
  const [searching, setSearching] = useState(false)
  const [scanner, setScanner] = useState(false)
  const [message, setMessage] = useState<string | null>(null)
  const [ownFood, setOwnFood] = useState<OwnFoodDraft | null>(null)
  /** A scanned barcode no search knows, until something else is typed. */
  const [unknownScan, setUnknownScan] = useState<{ code: string; message: string } | null>(null)
  const [presetName, setPresetName] = useState('')
  const [presetSubtitle, setPresetSubtitle] = useState('')
  const [appliedPresetIds, setAppliedPresetIds] = useState<string[]>([])
  const [presetReview, setPresetReview] = useState<{ id: string; name: string; subtitle: string; items: ComposerFoodItem[] } | null>(null)
  const [itemLayout, setItemLayout] = useState<'compact' | 'expanded'>('compact')
  const [foodFinderExpanded, setFoodFinderExpanded] = useState(false)
  const [itemSelectionMode, setItemSelectionMode] = useState(false)
  const [selectedItemIds, setSelectedItemIds] = useState<string[]>([])
  const [selectedPresetDraft, setSelectedPresetDraft] = useState<{ title: string; subtitle: string } | null>(null)
  const [savingPreset, setSavingPreset] = useState(false)
  const [saving, setSaving] = useState(false)
  const [confirmEmptyMealDeletion, setConfirmEmptyMealDeletion] = useState(false)
  const [selection, setSelection] = useState<FoodSelectionDraft | null>(null)
  const [nutrientDetailFood, setNutrientDetailFood] = useState<FoodRecord | null>(null)
  const [addingSelection, setAddingSelection] = useState(false)
  const [quickAddingFoodId, setQuickAddingFoodId] = useState<string | null>(null)
  const [quickAddedFoodId, setQuickAddedFoodId] = useState<string | null>(null)
  const [quickAddedLabel, setQuickAddedLabel] = useState('')
  const [completedSearchKey, setCompletedSearchKey] = useState('')
  const remoteSearchCache = useRef(new Map<string, FoodRecord[]>())
  const quickAddedTimer = useRef<number | null>(null)
  const [controlHelp, setControlHelp] = useState<{ itemId: string; kind: 'adaptive' | 'lock' | 'role' } | null>(null)
  const [protocolOpen, setProtocolOpen] = useState(false)
  const [protocolEditing, setProtocolEditing] = useState(false)
  const [undoRemoval, setUndoRemoval] = useState<MealUndoState<ComposerFoodItem> | null>(null)
  const [undoClock, setUndoClock] = useState(() => Date.now())

  const effectiveTargetTime = targetTime
    ?? (mealBlockId ? mealBlockSettings.blocks.find((block) => block.id === mealBlockId)?.time ?? null : null)
  const sequenceIndex = mealBlockId
    ? mealBlockSettings.blocks.filter((block) => block.enabled).slice().sort((left, right) => left.time.localeCompare(right.time)).findIndex((block) => block.id === mealBlockId)
    : null
  const historyStarts = useMemo(() => rankMealHistoryRecommendations({
    context: {
      date: mealDate,
      slot,
      memoryMode: data.settings?.addons.meal_memory_mode ?? 'daily',
      blockId: mealIdentity ?? mealBlockId,
      targetTime: effectiveTargetTime,
      sequenceIndex: sequenceIndex != null && sequenceIndex >= 0 ? sequenceIndex : null,
      excludeMealId: replaceMealId,
    },
    meals: store.meals,
    entries: store.entries,
    foods: store.foods,
    presets: store.presets,
  }), [data.settings?.addons.meal_memory_mode, mealDate, effectiveTargetTime, mealBlockId, mealIdentity, replaceMealId, sequenceIndex, slot, store.entries, store.foods, store.meals, store.presets])
  const rememberedSelectionByFoodId = useMemo(
    () => new Map(historyStarts.selections.map((selection) => [selection.foodId, selection])),
    [historyStarts.selections],
  )
  const ranked = useMemo(() => {
    if (query.trim()) return rankFoods(query, store.foods, store.preferences, slot).filter((food) => !isPlannedPrescriptionFood(food)).slice(0, 12)
    const usedFoodIds = new Set(store.preferences.filter((preference) => preference.favourite || preference.usage_count > 0).map((preference) => preference.food_id))
    const preferenceBackfill = (data.settings?.addons.meal_memory_mode ?? 'daily') === 'weekly' && historyStarts.foods.length > 0
      ? []
      : rankFoods('', store.foods, store.preferences, slot).filter((food) => usedFoodIds.has(food.id))
    const seen = new Set<string>()
    return [...historyStarts.foods, ...preferenceBackfill].filter((food) => {
      if (isPlannedPrescriptionFood(food)) return false
      if (seen.has(food.id)) return false
      seen.add(food.id)
      return true
    }).slice(0, 12)
  }, [data.settings?.addons.meal_memory_mode, historyStarts.foods, query, slot, store.foods, store.preferences])
  const alternateQueries = useMemo(() => expandFoodSearchQueries(query, language), [language, query])
  const displayedFoods = useMemo(
    () => mergeExtendedFoodResults(query, ranked, remoteResults, alternateQueries).slice(0, 30),
    [alternateQueries, query, ranked, remoteResults],
  )
  const typedName = query.trim()
  const visibleDisplayedFoods = useMemo(
    () => query.trim() || foodFinderExpanded ? displayedFoods : displayedFoods.slice(0, 2),
    [displayedFoods, foodFinderExpanded, query],
  )
  const totals = useMemo(() => mealTotals(items), [items])
  const eaten: EatenMeal = { kind: mealKind, kcal: totals.kcal,
    drink: isDrink(items.map(({ food }) => ({ name: food.name, basis: food.nutrition_basis, protein: food.protein_100,
      carbs: food.carbs_100, sugar: food.sugar_100, salt: food.salt_100 }))) }
  const undoSecondsRemaining = mealUndoSecondsRemaining(undoRemoval, undoClock)
  const selectedPresetItems = useMemo(
    () => items.filter((item) => selectedItemIds.includes(item.id)),
    [items, selectedItemIds],
  )
  const nutrition = useMemo(() => todaysNutrition(data, currentClock.date), [currentClock.date, data])
  const dailyTargets = useMemo(
    () => nutrition ? targetsOnDay(nutrition.targets, scoreGoalHistory(data), mealDate, currentClock.date) : null,
    [currentClock.date, data, mealDate, nutrition],
  )
  const postWorkoutDinnerActive = mealBlockId === 'post_workout'
    && (data.settings?.addons.adaptive_post_workout_dinner ?? true)
    && finishedTime >= '19:00'
  const guideSlot: MealSlot = postWorkoutDinnerActive ? 'dinner' : slot
  const mealMacroTargets = dailyTargets ? macroGuide(mealKind, mealBlockSettings.blocks, dailyTargets) : null
  const protocolKey = data.profile
    ? `${data.profile.persona}:${guideSlot}:${data.profile.goal}:${language}${postWorkoutDinnerActive ? ':post-workout-dinner' : ''}`
    : ''
  const founder = bespokePersonaFor(data.profile)
  const founderMeal = founder ? ATHLETE_SUPPORT_PROTOCOLS[founder]?.meals[MEAL_PROTOCOL_INDEX[guideSlot]] : undefined
  const defaultProtocolLines = useMemo(() => {
    if (!data.profile) return []
    if (founderMeal) {
      return founderMeal.foods.map((line) => goalAdjustedProtocolLine(line, data.profile!.persona, data.profile!.goal))
    }
    return defaultMealGuideSections(guideSlot).flatMap((section) => section.items)
  }, [data.profile, founderMeal, guideSlot])
  const genericGuideSections = data.profile && !founderMeal ? defaultMealGuideSections(guideSlot) : []
  const savedProtocolLines = protocolKey ? data.settings?.addons.meal_protocol_overrides?.[protocolKey] : undefined
  const protocolLines = savedProtocolLines ?? defaultProtocolLines.map((line) => translateProtocolLine(line, language))
  const [protocolDraft, setProtocolDraft] = useState<string[]>(protocolLines)
  useEffect(() => {
    if (!protocolEditing) setProtocolDraft(protocolLines)
  }, [protocolEditing, protocolKey, protocolLines.join('\u0000')])
  const selectionPortion = useMemo(
    () => selection ? calculatePortion(selection.food, selection.quantity, selection.unit) : null,
    [selection],
  )
  const selectionReady = Boolean(selection && selection.quantity > 0 && selectionPortion)
  const describeSelectionAmount = (draft: FoodSelectionDraft): string => {
    const number = new Intl.NumberFormat(language === 'ro' ? 'ro-RO' : language === 'th' ? 'th-TH' : 'en', {
      maximumFractionDigits: 2,
    }).format(draft.quantity)
    const translatedUnit = t(draft.unit)
    if (draft.unit === 'g' || draft.unit === 'ml') return `${number} ${translatedUnit}`
    const portion = calculatePortion(draft.food, draft.quantity, draft.unit)
    const basisUnit = draft.food.nutrition_basis === 'per_100ml' ? 'ml' : 'g'
    if (!portion) return `${number} ${translatedUnit}`
    const equivalent = new Intl.NumberFormat(language === 'ro' ? 'ro-RO' : language === 'th' ? 'th-TH' : 'en', {
      maximumFractionDigits: 1,
    }).format(portion.equivalent_amount)
    return `${number} ${translatedUnit} (${equivalent} ${t(basisUnit)})`
  }
  const slotPresets = useMemo(() => {
    const historicalOrder = new Map(historyStarts.presets.map((preset, index) => [preset.id, index]))
    return store.presets.filter((preset) => {
    if (preset.archived || preset.meal_slot !== slot) return false
    if (!mealBlockId) return true
    const assigned = mealBlockSettings.preset_assignments[preset.id]
    return assigned == null || assigned === mealBlockId
    }).sort((left, right) => (historicalOrder.get(left.id) ?? 999) - (historicalOrder.get(right.id) ?? 999) || right.updated_at.localeCompare(left.updated_at)).slice(0, 6)
  }, [historyStarts.presets, mealBlockId, mealBlockSettings.preset_assignments, slot, store.presets])
  const recentMeals = historyStarts.meals

  useEffect(() => () => {
    if (quickAddedTimer.current != null) window.clearTimeout(quickAddedTimer.current)
  }, [])

  useEffect(() => {
    if (!undoRemoval) return
    setUndoClock(Date.now())
    const interval = window.setInterval(() => setUndoClock(Date.now()), 250)
    const timeout = window.setTimeout(() => {
      setUndoRemoval((current) => current === undoRemoval ? null : current)
    }, Math.max(0, undoRemoval.expiresAt - Date.now()))
    return () => {
      window.clearInterval(interval)
      window.clearTimeout(timeout)
    }
  }, [undoRemoval])

  useEffect(() => {
    const trimmed = query.trim()
    if (trimmed.length < 2) {
      setRemoteResults([])
      setSearching(false)
      setCompletedSearchKey('')
      return
    }
    const key = `${language}:${normalizeFoodSearch(trimmed)}`
    const cached = remoteSearchCache.current.get(key)
    if (cached) {
      setRemoteResults(cached)
      setSearching(false)
      setCompletedSearchKey(key)
      return
    }

    let active = true
    setSearching(true)
    setCompletedSearchKey('')
    const timer = window.setTimeout(() => {
      void store.widerSearch(trimmed, language)
        .then((result) => {
          if (!active) return
          remoteSearchCache.current.set(key, result.results)
          setRemoteResults(result.results)
          setCompletedSearchKey(key)
        })
        .catch(() => {
          if (!active) return
          /* Provider failures never replace the useful offline catalog or
             surface infrastructure errors to the person logging a meal. */
          setRemoteResults([])
          setCompletedSearchKey(key)
        })
        .finally(() => {
          if (active) setSearching(false)
        })
    }, 420)
    return () => {
      active = false
      window.clearTimeout(timer)
    }
  }, [language, query, store.widerSearch])

  // A deleted food, or a label the person typed for the same barcode, has other numbers than the product that was tapped.
  const privateFoodFor = (food: FoodRecord): FoodRecord | undefined => store.foods.find((candidate) => candidate.owner_user_id && (
    Boolean(food.provider_product_id && candidate.provider_product_id === food.provider_product_id)
    || Boolean(food.barcode && candidate.barcode === food.barcode && candidate.confidence !== 'user_entered')
  ) && !store.preferences.some((value) => value.food_id === candidate.id && value.hidden))

  const preferenceForFood = (food: FoodRecord) => {
    const storedFood = foodNeedsPrivateMaterialization(food) ? privateFoodFor(food) ?? food : food
    return store.preferences.find((value) => value.food_id === storedFood.id)
  }

  const materializeFood = async (food: FoodRecord): Promise<FoodRecord> => {
    /*
     * Offline protocol references are intentionally shipped in the client so
     * search works before the network does. Materialize both curated and
     * protocol records into the owner's food table before an entry references
     * them; otherwise Supabase's logged_food_entries.food_id FK can reject an
     * otherwise valid meal on first use.
     */
    if (!foodNeedsPrivateMaterialization(food)) return food
    const existing = privateFoodFor(food)
    if (existing) return existing
    return store.savePrivateFood({
      name: food.name,
      names_i18n: food.names_i18n,
      brand: food.brand,
      barcode: food.barcode,
      provider_product_id: food.provider_product_id,
      water_ml_100: food.water_ml_100,
      water_basis: food.water_basis ?? 'unknown',
      water_source_id: food.water_source_id ?? null,
      external_image_url: food.external_image_url,
      package_quantity: food.package_quantity,
      nutrition_basis: food.nutrition_basis,
      preparation_state: food.preparation_state,
      kcal_100: food.kcal_100,
      protein_100: food.protein_100,
      carbs_100: food.carbs_100,
      fat_100: food.fat_100,
      fibre_100: food.fibre_100,
      sugar_100: food.sugar_100,
      saturated_fat_100: food.saturated_fat_100,
      salt_100: food.salt_100,
      serving_amount: food.serving_amount,
      serving_unit: food.serving_unit,
      serving_grams_or_ml: food.serving_grams_or_ml,
      piece_grams_or_ml: food.piece_grams_or_ml,
      provider_updated_at: food.provider_updated_at,
      confidence: food.confidence,
      nutrient_evidence: food.nutrient_evidence,
    })
  }

  const toggleFoodFavourite = async (food: FoodRecord) => {
    const favourite = preferenceForFood(food)?.favourite === true
    try {
      const trackableFood = await materializeFood(food)
      await store.setPreference(trackableFood.id, { favourite: !favourite })
    } catch (error) {
      setMessage(readableError(error, 'This food could not be added. Please try again.'))
    }
  }

  const selectionDraftForFood = (food: FoodRecord): FoodSelectionDraft => {
    const preference = store.preferences.find((value) => value.food_id === food.id)
    return beginFoodSelection(food, preference, rememberedSelectionByFoodId.get(food.id))
  }

  const openFoodSelection = (food: FoodRecord) => {
    setSelection(selectionDraftForFood(food))
    setMessage(null)
    setUnknownScan(null)
  }

  const confirmFoodSelection = async () => {
    if (!selection || selection.quantity <= 0 || !calculatePortion(selection.food, selection.quantity, selection.unit)) return
    setAddingSelection(true)
    try {
      const trackableFood = await materializeFood(selection.food)
      setItems((current) => commitFoodSelection(current, { ...selection, food: trackableFood }))
      setQuery('')
      setRemoteResults([])
      setSelection(null)
    } catch (error) {
      setMessage(readableError(error, 'This food could not be added. Please try again.'))
    } finally {
      setAddingSelection(false)
    }
  }

  const patchItem = (id: string, patch: Partial<ComposerFoodItem>) => {
    setItems((current) => current.map((item) => item.id === id ? { ...item, ...patch } : item))
  }

  const removeItem = (id: string) => {
    const removed = removeMealItemWithUndo(items, id)
    if (!removed.undo) return
    setItems(removed.items.map((item, sort_order) => ({ ...item, sort_order })))
    setUndoClock(Date.now())
    setUndoRemoval(removed.undo)
    setSelectedItemIds((current) => current.filter((itemId) => itemId !== id))
  }

  const undoItemRemoval = () => {
    const restored = restoreMealItemFromUndo(items, undoRemoval)
    if (restored.restored) {
      setItems(restored.items.map((item, sort_order) => ({ ...item, sort_order })))
    }
    setUndoRemoval(null)
  }

  const toggleItemSelection = (id: string) => {
    setSelectedItemIds((current) => current.includes(id)
      ? current.filter((itemId) => itemId !== id)
      : [...current, id])
  }

  const cancelItemSelection = () => {
    setItemSelectionMode(false)
    setSelectedItemIds([])
    setSelectedPresetDraft(null)
  }

  const moveItem = (index: number, direction: -1 | 1) => {
    const target = index + direction
    if (target < 0 || target >= items.length) return
    setItems((current) => {
      const next = [...current]
      ;[next[index], next[target]] = [next[target], next[index]]
      return next.map((item, sort_order) => ({ ...item, sort_order }))
    })
  }

  const lookupCode = async (barcode: string) => {
    setScanner(false)
    setSearching(true)
    setUnknownScan(null)
    try {
      const result = await store.lookupBarcode(barcode)
      if (result.food && isFoodNutritionComplete(result.food)) openFoodSelection(result.food)
      else if (result.food) setOwnFood(completeOwnFood(result.food, barcode))
      else setUnknownScan({ code: barcode, message: readableError(result, 'This product is not in the nutrition database yet.') })
    } catch {
      setUnknownScan({ code: barcode, message: 'Barcode lookup is temporarily unavailable. Search by name or add your own food.' })
    } finally {
      setSearching(false)
    }
  }

  const selectFood = async (food: FoodRecord) => {
    if (isFoodNutritionComplete(food)) {
      openFoodSelection(food)
      return
    }
    if (food.barcode) {
      await lookupCode(food.barcode)
      return
    }
    setOwnFood(completeOwnFood(food, null))
  }

  const quickAddFood = async (food: FoodRecord) => {
    if (!isFoodNutritionComplete(food)) {
      await selectFood(food)
      return
    }
    const draft = selectionDraftForFood(food)
    if (!calculatePortion(food, draft.quantity, draft.unit)) {
      openFoodSelection(food)
      return
    }
    await addAtOnce(draft)
  }

  const addAtOnce = async (draft: Pick<FoodSelectionDraft, 'food' | 'quantity' | 'unit'>, id?: string) => {
    const { food } = draft
    if (quickAddingFoodId === food.id || quickAddedFoodId === food.id) return
    setQuickAddingFoodId(food.id)
    setMessage(null)
    try {
      const trackableFood = await materializeFood(food)
      setItems((current) => commitFoodSelection(current, { ...draft, food: trackableFood }, current.some((item) => item.id === id) ? undefined : id))
      if (quickAddedTimer.current != null) window.clearTimeout(quickAddedTimer.current)
      setQuickAddedFoodId(food.id)
      setQuickAddedLabel(`${t('Added')} · ${displayFoodName(food, language)} · ${describeSelectionAmount(draft)}`)
      quickAddedTimer.current = window.setTimeout(() => {
        setQuickAddedFoodId((current) => current === food.id ? null : current)
        setQuickAddedLabel('')
      }, 1_300)
    } catch (error) {
      setMessage(readableError(error, 'This food could not be added. Please try again.'))
    } finally {
      setQuickAddingFoodId((current) => current === food.id ? null : current)
    }
  }

  const addProtocolFood = async (line: string) => {
    const parsed = protocolFoodQuery(line)
    const match = rankFoods(parsed.query, store.foods, store.preferences, slot)[0]
    if (!match) {
      setQuery(parsed.query)
      setMessage(t('No exact saved food matched this guide item. Search results are ready for you to choose the correct label.'))
      return
    }
    if (!isFoodNutritionComplete(match)) {
      await selectFood(match)
      return
    }
    const supportedUnits = availableFoodUnits(match)
    const unit = supportedUnits.includes(parsed.unit) ? parsed.unit : match.nutrition_basis === 'per_100ml' ? 'ml' : 'g'
    await addAtOnce({ food: match, quantity: parsed.quantity, unit })
  }

  const saveProtocolGuide = () => {
    if (!data.settings || !protocolKey) return
    const cleaned = protocolDraft.map((line) => line.trim()).filter(Boolean)
    const nextOverrides = {
      ...(data.settings.addons.meal_protocol_overrides ?? {}),
    }
    if (cleaned.length > 0) nextOverrides[protocolKey] = cleaned
    else delete nextOverrides[protocolKey]
    setSettings({
      addons: {
        ...data.settings.addons,
        meal_protocol_overrides: nextOverrides,
      },
    })
    setProtocolEditing(false)
    setMessage(t('Predefined list saved for this goal.'))
  }

  const saveOwnFood = async (food: FoodRecord) => {
    await store.saveOwnFood(food)
    setOwnFood(null)
    if (!ownFood?.existing) {
      openFoodSelection(food)
      return
    }
    // What is already saved keeps the numbers it was logged with.
    setItems((current) => current.map((item) => item.food.id === food.id && !editSnapshot?.entryIds.includes(item.id) ? relabelledItem(item, food) : item))
    setSelection((current) => current?.food.id === food.id ? relabelledItem(current, food) : current)
  }

  const deleteOwnFood = async (food: FoodRecord) => {
    await store.setPreference(food.id, { hidden: true, favourite: false })
    setOwnFood(null)
    setSelection(null)
  }

  const loadPreset = (id: string) => {
    const preset = store.presets.find((value) => value.id === id)
    if (!preset) return
    const items = store.itemsForPreset(id)
    if (items.length < store.presetItems.filter((item) => item.preset_id === id).length) {
      setMessage(t('A food in this preset did not load. Reload the page and try again.'))
      return
    }
    setPresetReview({
      id,
      name: preset.name,
      subtitle: data.settings?.addons.meal_preset_subtitles?.[id] ?? '',
      items: items.map((item, index) => ({ ...item, id: crypto.randomUUID(), sort_order: index })),
    })
  }

  const confirmPresetReview = () => {
    if (!presetReview || presetReview.items.length === 0) return
    setItems((current) => [
      ...current,
      ...presetReview.items.map((item, index) => ({
        ...item,
        id: crypto.randomUUID(),
        sort_order: current.length + index,
      })),
    ])
    setAppliedPresetIds((current) => current.includes(presetReview.id) ? current : [...current, presetReview.id])
    setPresetReview(null)
    setMessage(t('Preset items added to this meal.'))
  }

  /** One tap fills the page, and only Save logs it. A name the person gave this meal before comes with it. */
  const startWith = (next: ComposerFoodItem[], mealName?: string) => {
    setItems((current) => current.length ? current : next)
    nameAfter(mealName)
  }
  const nameAfter = (mealName?: string) => {
    const isBlockName = (value: string) => [...mealBlockSettings.blocks.map((block) => mealBlockLabel(block.kind)), 'Evening recovery']
      .some((label) => label === value || t(label) === value)
    if (mealName && name === (title ?? slotLabel) && !isBlockName(mealName)) setName(mealName)
  }

  const loadRecent = (mealId: string) => {
    const meal = store.meals.find((value) => value.id === mealId)
    if (!meal) return
    const next = store.entries.filter((entry) => entry.meal_id === mealId).map((entry, index) => {
      const food = store.foods.find((value) => value.id === entry.food_id) ?? foodFromLoggedEntry(entry)
      return composerItemFromSelection({ food, quantity: entry.quantity, unit: entry.unit }, index)
    }).filter((item): item is ComposerFoodItem => item != null)
    setItems(next)
    setName(meal.display_name)
    setAppliedPresetIds([])
  }

  const persistPreset = async (
    presetItems: ComposerFoodItem[],
    title: string,
    subtitle: string,
    markApplied = true,
  ) => {
    if (!presetItems.length || savingPreset) return null
    setSavingPreset(true)
    try {
      const saved = await store.savePreset({
        name: title.trim() || name,
        slot,
        items: presetItems,
        sourcePlannedMealId: plannedMealId,
      })
      if (data.settings) {
        const nextSubtitles = { ...(data.settings.addons.meal_preset_subtitles ?? {}) }
        const cleanSubtitle = subtitle.trim()
        if (cleanSubtitle) nextSubtitles[saved.id] = cleanSubtitle
        else delete nextSubtitles[saved.id]
        setSettings({
          addons: {
            ...data.settings.addons,
            meal_preset_subtitles: nextSubtitles,
            ...(mealBlockId ? {
              meal_blocks: {
                ...mealBlockSettings,
                preset_assignments: { ...mealBlockSettings.preset_assignments, [saved.id]: mealBlockId },
              },
            } : {}),
          },
        })
      }
      if (markApplied) {
        setAppliedPresetIds((current) => current.includes(saved.id) ? current : [...current, saved.id])
      }
      return saved
    } catch (error) {
      setMessage(readableError(error, 'Preset could not be saved.'))
      return null
    } finally {
      setSavingPreset(false)
    }
  }

  const savePreset = async () => {
    const saved = await persistPreset(items, presetName, presetSubtitle)
    if (!saved) return
    setPresetName('')
    setPresetSubtitle('')
    setMessage('Reusable preset saved. Adjustable amounts can adapt without rewriting your template.')
  }

  const saveSelectedPreset = async () => {
    if (!selectedPresetDraft || selectedPresetItems.length === 0) {
      setMessage(t('Choose at least one food'))
      return
    }
    const saved = await persistPreset(
      selectedPresetItems,
      selectedPresetDraft.title,
      selectedPresetDraft.subtitle,
      false,
    )
    if (!saved) return
    cancelItemSelection()
    setMessage(t('Selected-food preset saved.'))
  }

  const log = async () => {
    if (replaceMealId && (!replacedMeal || !activeOwnerId || replacedMeal.user_id !== activeOwnerId || replacedMeal.local_date !== mealDate)) {
      setMessage(t('This saved meal no longer belongs to this account and day.'))
      setConfirmEmptyMealDeletion(false)
      return
    }
    if (replaceMealId && (!editSnapshot || !editSnapshot.entryIds.length || editSnapshot.version !== replacedMeal?.client_idempotency_key)) {
      setMessage(t('This meal changed. Refresh and reopen it before saving.'))
      return
    }
    if (replaceMealId && items.length === 0) {
      if (!confirmEmptyMealDeletion) {
        setConfirmEmptyMealDeletion(true)
        return
      }
      setSaving(true)
      try {
        await store.deleteMeal(replaceMealId, editSnapshot?.version)
        setConfirmEmptyMealDeletion(false)
        onLogged?.()
        onClose()
      } catch {
        setMessage(t('Meal could not be deleted.'))
      } finally {
        setSaving(false)
      }
      return
    }
    if (!items.length || totals.kcal <= 0) {
      setMessage('Add at least one complete food before logging.')
      return
    }
    setSaving(true)
    const takeBox = replaceMealId || planning ? undefined : mealOnPlate(items, opened, fromPlan)?.takeBox?.()
    try {
      const sourcePresetId = appliedPresetIds.length === 1 ? appliedPresetIds[0] : null
      const assignedBlock = mealIdentity ?? mealBlockId ?? (sourcePresetId ? mealBlockSettings.preset_assignments[sourcePresetId] : null)
      await store.logMeal({
        date: mealDate,
        slot,
        name: name.trim() || 'Meal',
        items,
        finishedAt: finishedTime === openedTime
          ? openedFinish : pickedFinishTime(mealDate, finishedTime, usualTime, new Date(), timeZone),
        sourcePresetId,
        sourcePlannedMealId: plannedMealId,
        replaceMealId, editSnapshot, loggedAs: planning ? 'planned' : plannedMealId ? (initialItems.length ? 'changed' : 'planned') : 'custom',
        idempotencyKey: mealBlockIdempotencyKey(crypto.randomUUID(), assignedBlock),
        eatenMinutes: startedTime === null ? undefined : minutesEating(startedTime, finishedTime),
      })
      takeBox?.((edit) => changeMealPlan((now) => now && edit(now)))
      onLogged?.()
      onClose()
    } catch (error) {
      setMessage(readableError(error, 'Meal could not be logged.'))
    } finally {
      setSaving(false)
    }
  }

  const usualRow = (meal: UsualMeal) => (
    <UsualMealRow key={meal.mealId} items={meal.items} reason={usualReason(meal, mealDate, language, t)} onPick={() => startWith(meal.items, meal.name)} />
  )
  /** The plan's foods in the Predefined List. A programme written for this person comes first. */
  const planSection = fromPlan && (
    <section className={`space-y-2 ${founderMeal ? 'mt-4' : 'mb-4'}`} data-plan-list>
      <div className="flex items-center justify-between gap-3">
        <div className="min-w-0">
          <p className="text-xs font-bold text-amber-800">{fromPlan.from ?? t('From your plan')}</p>
          <p className="mt-0.5 text-[15px] leading-snug font-bold text-ink">{fromPlan.name}</p>
        </div>
        <button type="button" onClick={() => { for (const item of fromPlan.items) void addAtOnce(item, item.id); setOpened(fromPlan); nameAfter(fromPlan.name) }} disabled={fromPlan.items.every(({ food }) => items.some((item) => item.food.id === food.id))} className="min-h-11 shrink-0 rounded-full border border-amber-400/45 bg-white px-4 text-sm font-bold text-amber-800 disabled:opacity-50">{t('Add all')}</button>
      </div>
      {fromPlan.items.map((item) => {
        const line = `${item.quantity} g ${displayFoodName(item.food, language)}`
        return (
          <div key={item.food.id} className="flex items-center gap-2 rounded-2xl border border-white/90 bg-white/66 py-1 pr-1 pl-3.5">
            <p className="min-w-0 flex-1 text-sm leading-snug font-bold text-ink">{line}</p>
            <button type="button" onClick={() => void addAtOnce(item)} className="grid h-11 w-11 shrink-0 place-items-center rounded-full border border-amber-400/45 bg-white text-xl font-black text-amber-700 active:scale-90" aria-label={`${t('Add')} ${line}`}>+</button>
          </div>
        )
      })}
    </section>
  )

  return (
    <div className="fixed inset-0 z-[80] overflow-y-auto bg-canvas/92 backdrop-blur-xl" role="dialog" aria-modal="true" aria-label="Meal composer">
      <div className="mx-auto min-h-dvh w-full max-w-3xl px-4 pt-[calc(1rem+env(safe-area-inset-top))] pb-[calc(2rem+env(safe-area-inset-bottom))]">
        <div className="sticky top-0 z-20 -mx-2 flex items-center justify-between rounded-2xl bg-canvas/85 px-2 py-2 backdrop-blur-xl">
          <div>
            <p className="font-mono text-[10px] tracking-[0.18em] text-ink-faint uppercase">{t(planning ? 'Future meal plan' : 'Actual intake')} · {slotLabel}</p>
            <h2 className="font-display text-xl font-bold text-ink">{t(planning ? 'Plan this meal' : 'Build this meal')}</h2>
          </div>
          <button type="button" onClick={onClose} className="glass rounded-full px-4 py-2 text-sm font-bold text-ink">{t('Close')}</button>
        </div>

        <div className="mt-4 space-y-4">
          {!replaceMealId && items.length === 0 && (
            <>
              {usualChoices.before.map(usualRow)}
              {fromPlan && <UsualMealRow items={fromPlan.items} dish={fromPlan.name} reason={fromPlan.from ?? t('From your plan')} onPick={() => { startWith(fromPlan.items, fromPlan.name); setOpened(fromPlan) }} />}
              {usualChoices.after.map(usualRow)}
              {usualChoices.yesterday.length > 0 && (
                <UsualMealRow items={usualChoices.yesterday} reason={t('Same as yesterday')} onPick={() => startWith(usualChoices.yesterday)} />
              )}
            </>
          )}
          <GlassCard accent={amber} className="p-4">
            <div className="flex items-start gap-3">
              <label className="min-w-0 flex-1">
                <span className="text-xs font-bold text-ink-soft">{t('Meal name')}</span>
                <input aria-label={t('Meal name')} value={name} onChange={(event) => setName(event.target.value)} className="mt-1 w-full bg-transparent font-display text-lg font-bold text-ink outline-none" />
              </label>
              <label className="shrink-0 rounded-2xl border border-amber-100/90 bg-white/72 px-3 py-2 shadow-sm">
                <span className="block text-[8px] font-black tracking-wide text-amber-800 uppercase">{t('Meal finished at')}</span>
                <input
                  type="time"
                  value={finishedTime}
                  onChange={(event) => setFinishedTime(event.target.value)}
                  onBlur={() => setFinishedTime((current) => current || openedTime)}
                  aria-label={t('Meal finished at')}
                  className="mt-0.5 block w-[5.6rem] bg-transparent font-mono text-sm font-black text-ink outline-none"
                />
              </label>
            </div>
            {!planning && mealKind !== 'snack' && totals.kcal > 0 && !eaten.drink && finishedTime && (
              <MealStartLine meal={eaten} finished={finishedTime} started={startedTime} saved={savedStart} mealId={replaceMealId}
                times={eatingTimes} day={mealDate} onChange={setStartedTime} t={t} />
            )}
            <p className="mt-2 text-[9px] font-semibold text-ink-faint">{t('This time places the meal on your Dayline and updates timing trends.')}</p>
            <div className="mt-3 flex items-center justify-between gap-3 border-t border-ink/8 pt-3">
              <div>
                <p className="font-mono text-xl font-black text-ink">{totals.kcal} <span className="text-[10px] text-ink-faint">kcal</span></p>
                <p className="text-[9px] font-bold text-ink-faint uppercase">{t('This meal')}</p>
              </div>
              {(protocolLines.length > 0 || fromPlan) && (
                <button
                  type="button"
                  onClick={() => setProtocolOpen((value) => !value)}
                  className="rounded-xl border border-amber-300/35 bg-amber-50/75 px-3 py-2 text-xs font-black text-amber-800 shadow-sm"
                >
                  {t('Predefined list')} {protocolOpen ? '−' : '+'}
                </button>
              )}
            </div>
            {postWorkoutDinnerActive && (
              <p className="mt-2 rounded-xl bg-emerald-50/80 px-3 py-2 text-[9px] font-black text-emerald-800">
                {t('Dinner guide active for this post-workout meal')}
              </p>
            )}
            {mealMacroTargets && (
              <div className="mt-3 grid grid-cols-3 gap-2" aria-label={t('Meal macro completion')}>
                {([
                  ['Protein', totals.protein_g, mealMacroTargets.protein, '#ec4899'],
                  ['Carbs', totals.carbs_g, mealMacroTargets.carbs, '#22b8e6'],
                  ['Fat', totals.fat_g, mealMacroTargets.fat, '#9b7be8'],
                ] as const).map(([label, value, target, color]) => {
                  const macro = label.toLowerCase() as MealMacroKind
                  const status = mealMacroStatus(
                    value,
                    target,
                    macro,
                    founder,
                    nutrition?.energyGoal ?? 'maintain',
                  )
                  const warning = status.state === 'high'
                  const above = status.state === 'above'
                  return (
                    <div key={label} className={`min-w-0 rounded-2xl border px-2.5 py-2.5 ${warning ? 'border-rose-200 bg-rose-50/72' : above ? 'border-amber-200 bg-amber-50/55' : 'border-white/85 bg-white/62'}`}>
                      <div className="min-w-0">
                        <p className="truncate text-[10px] font-black text-ink">{t(label)}</p>
                        <span className={`mt-0.5 block truncate font-mono text-[9px] font-black ${warning ? 'text-rose-700' : above ? 'text-amber-700' : status.state === 'reached' ? 'text-emerald-700' : 'text-ink-faint'}`}>{value}/{target}g</span>
                      </div>
                      <div className="mt-2 h-1.5 overflow-hidden rounded-full bg-ink/7">
                        <motion.div
                          className="h-full rounded-full"
                          animate={{ width: `${Math.min(100, status.completion * 100)}%` }}
                          style={{ background: warning ? '#e11d48' : color, boxShadow: `0 0 10px ${warning ? '#e11d4866' : `${color}66`}` }}
                        />
                      </div>
                      <p className={`mt-1 min-h-[1.25rem] text-[8px] leading-tight font-bold ${warning ? 'text-rose-700' : above ? 'text-amber-700' : 'text-ink-faint'}`}>
                        {warning
                          ? `+${status.overBy}g ${t('over meal range')}`
                          : above
                            ? `+${status.overBy}g ${t('above guide')}`
                            : status.state === 'reached'
                              ? t('minimum reached')
                              : t('toward meal guide')}
                      </p>
                    </div>
                  )
                })}
              </div>
            )}
          </GlassCard>

          <AnimatePresence initial={false}>
            {protocolOpen && (protocolLines.length > 0 || fromPlan) && (
              <motion.div initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: 'auto' }} exit={{ opacity: 0, height: 0 }} className="overflow-hidden">
                <GlassCard accent={amber} className="p-4">
                  {!founderMeal && planSection}
                  <div className="flex items-center justify-between gap-3">
                    <div>
                      <p className="font-mono text-[9px] font-black tracking-[.15em] text-amber-700 uppercase">{t('Your meal guide')}</p>
                      <p className="mt-0.5 text-[11px] font-semibold text-ink-soft">{t('Adjusted for the current goal. Package labels remain the nutrition source.')}</p>
                    </div>
                    <button type="button" onClick={() => setProtocolEditing((value) => !value)} className="rounded-full bg-white/75 px-3 py-1.5 text-[10px] font-black text-ink">{t(protocolEditing ? 'Done editing' : 'Configure')}</button>
                  </div>
                  {!protocolEditing && !savedProtocolLines && genericGuideSections.length > 0 ? (
                    <div className="mt-3 space-y-4">
                      {genericGuideSections.map((section) => (
                        <section key={section.title} className="space-y-2">
                          <div className="flex items-center gap-2">
                            <p className="font-mono text-[9px] font-black tracking-[.14em] text-amber-800">{t(section.title)}</p>
                            <span className="h-px flex-1 bg-amber-500/15" />
                          </div>
                          {section.items.map((line, index) => {
                            const translated = translateProtocolLine(line, language)
                            return (
                              <div key={`${section.title}:${line}`} className="flex items-center gap-2 rounded-2xl border border-white/90 bg-white/66 px-3 py-2.5">
                                <span className="grid h-6 w-6 shrink-0 place-items-center rounded-full bg-amber-500/10 font-mono text-[9px] font-black text-amber-800">{index + 1}</span>
                                <p className="min-w-0 flex-1 text-sm leading-snug font-bold text-ink">{translated}</p>
                                <button type="button" onClick={() => void addProtocolFood(line)} className="grid h-9 w-9 shrink-0 place-items-center rounded-full border border-amber-400/45 bg-white text-xl font-black text-amber-700 active:scale-90" aria-label={`${t('Add')} ${translated}`}>+</button>
                              </div>
                            )
                          })}
                        </section>
                      ))}
                    </div>
                  ) : (
                    <div className="mt-3 space-y-2">
                      {(protocolEditing ? protocolDraft : protocolLines).map((line, index) => (
                        <div key={`${index}:${line}`} className="flex items-center gap-2 rounded-2xl border border-white/90 bg-white/66 px-3 py-2.5">
                          <span className="grid h-6 w-6 shrink-0 place-items-center rounded-full bg-amber-500/10 font-mono text-[9px] font-black text-amber-800">{index + 1}</span>
                          {protocolEditing ? (
                            <>
                              <input value={line} onChange={(event) => setProtocolDraft((current) => current.map((value, itemIndex) => itemIndex === index ? event.target.value : value))} className="min-w-0 flex-1 bg-transparent text-sm font-bold text-ink outline-none" />
                              <button type="button" onClick={() => setProtocolDraft((current) => current.filter((_, itemIndex) => itemIndex !== index))} className="grid h-7 w-7 place-items-center rounded-full bg-red-500/8 font-black text-red-600">×</button>
                            </>
                          ) : (
                            <>
                              <p className="min-w-0 flex-1 text-sm leading-snug font-bold text-ink">{line}</p>
                              <button type="button" onClick={() => void addProtocolFood(savedProtocolLines ? line : defaultProtocolLines[index] ?? line)} className="grid h-9 w-9 shrink-0 place-items-center rounded-full border border-amber-400/45 bg-white text-xl font-black text-amber-700 active:scale-90" aria-label={`${t('Add')} ${line}`}>+</button>
                            </>
                          )}
                        </div>
                      ))}
                    </div>
                  )}
                  {protocolEditing && (
                    <div className="mt-3 flex gap-2">
                      <button type="button" onClick={() => setProtocolDraft((current) => [...current, ''])} className="rounded-xl bg-white/75 px-3 py-2 text-xs font-black text-ink">+ {t('Item')}</button>
                      <button type="button" onClick={saveProtocolGuide} className="flex-1 rounded-xl px-3 py-2 text-xs font-black text-white" style={{ background: amber.gradient }}>{t('Save configuration')}</button>
                    </div>
                  )}
                  {founderMeal && planSection}
                </GlassCard>
              </motion.div>
            )}
          </AnimatePresence>

          <GlassCard className="overflow-visible p-3">
            <div className="flex gap-2">
              <input
                value={query}
                onFocus={() => setFoodFinderExpanded(true)}
                onChange={(event) => {
                  setQuery(event.target.value)
                  setRemoteResults([])
                  setCompletedSearchKey('')
                  setUnknownScan(null)
                }}
                autoCorrect="off"
                placeholder={t('Search foods, aliases or brands')}
                aria-label={t('Search foods, aliases or brands')}
                className="min-w-0 flex-1 rounded-2xl border border-white/90 bg-white/78 px-4 py-3 text-base font-semibold text-ink shadow-[0_10px_28px_-24px_rgba(15,23,42,.55)] outline-none ring-amber-400/35 placeholder:font-medium placeholder:text-ink-faint focus:ring-2"
              />
              <button
                type="button"
                onClick={() => setScanner(true)}
                className="flex h-[3.25rem] w-[4.25rem] shrink-0 flex-col items-center justify-center rounded-2xl text-white shadow-lg transition active:scale-95"
                style={{ background: amber.gradient, boxShadow: `0 10px 24px -10px ${amber.glowStrong}` }}
                aria-label={t('Scan a food barcode')}
              >
                <BarcodeIcon className="h-[18px] w-8" />
                <span className="mt-1 font-mono text-[7px] font-bold tracking-[0.16em] uppercase">{t('Scan')}</span>
              </button>
            </div>
            <div className="mt-2 flex gap-2 overflow-x-auto pb-1">
              {store.preferences.filter((value) => value.favourite).slice(0, 6).map((preference) => {
                const food = store.foods.find((value) => value.id === preference.food_id)
                return food ? <button key={food.id} type="button" onClick={() => void selectFood(food)} className="shrink-0 rounded-full bg-amber-500/10 px-3 py-1.5 text-xs font-bold text-amber-700">★ {preference.personal_name || food.name}</button> : null
              })}
              {!typedName && !unknownScan && <button type="button" onClick={() => setOwnFood(newOwnFood())} className="shrink-0 rounded-full bg-white/70 px-3 py-1.5 text-xs font-bold text-ink-soft">+ {t('Add your own food')}</button>}
            </div>
            <p className="sr-only" aria-live="polite">{quickAddedLabel}</p>
            {(displayedFoods.length > 0 || query.trim().length >= 2) && (
              <div className={`mt-4 space-y-2 pr-1 ${query.trim() || foodFinderExpanded ? 'max-h-[min(32rem,52dvh)] overflow-y-auto' : 'overflow-hidden'}`}>
                <div className="flex items-center justify-between gap-3 px-1 pb-1">
                  <div className="min-w-0">
                    <p className="text-[10px] font-black tracking-[0.14em] text-ink-faint uppercase">
                      {t(query.trim() ? 'Food results' : 'Recent & frequent')}
                    </p>
                    {!query.trim() && !foodFinderExpanded && displayedFoods.length > 2 && (
                      <p className="mt-0.5 text-[9px] font-semibold text-ink-faint">{t('Tap search to see all suggestions')}</p>
                    )}
                  </div>
                  <p className="text-right text-[10px] font-semibold text-ink-faint">
                    {searching ? t('Searching the full food catalog…') : t('Tap a food to change its amount')}
                  </p>
                </div>
                {visibleDisplayedFoods.map((food) => {
                  const preference = preferenceForFood(food)
                  const rememberedSelection = rememberedSelectionByFoodId.get(food.id)
                  const quickSelection = beginFoodSelection(food, preference, rememberedSelection)
                  const quickPortion = calculatePortion(food, quickSelection.quantity, quickSelection.unit)
                  const hasSavedAmount = Boolean(
                    rememberedSelection
                    || (preference?.usage_count
                      && preference.usual_amount != null
                      && preference.usual_unit != null),
                  )
                  const quickAdding = quickAddingFoodId === food.id
                  const quickAdded = quickAddedFoodId === food.id
                  return (
                    <motion.div
                      key={food.id}
                      animate={quickAdded ? { scale: [1, 0.985, 1.01, 1] } : { scale: 1 }}
                      className={`group flex min-h-[5.5rem] items-stretch overflow-hidden rounded-2xl border bg-white/76 shadow-[0_12px_30px_-25px_rgba(15,23,42,.65)] transition hover:bg-white/90 ${quickAdded ? 'border-emerald-400/70 ring-2 ring-emerald-300/20' : 'border-white/90 hover:border-amber-300/45'}`}
                    >
                      <button
                        type="button"
                        onClick={() => void selectFood(food)}
                        className="min-w-0 flex-1 px-4 py-3 text-left outline-none ring-inset ring-amber-400/30 focus-visible:ring-2"
                        aria-label={`${t('Configure amount')} · ${displayFoodName(food, language)}`}
                      >
                        <span className="flex min-w-0 items-center gap-2">
                          <span className="block min-w-0 break-words font-display text-[1.05rem] leading-tight font-bold text-ink">
                            {displayFoodName(food, language)}
                          </span>
                          <AnimatePresence initial={false}>
                            {quickAdded && (
                              <motion.span
                                initial={{ opacity: 0, scale: 0.7, x: -5 }}
                                animate={{ opacity: 1, scale: 1, x: 0 }}
                                exit={{ opacity: 0, scale: 0.8 }}
                                className="shrink-0 rounded-full bg-emerald-500/12 px-2 py-0.5 text-[10px] font-black text-emerald-700"
                              >
                                ✓ {t('Added')}
                              </motion.span>
                            )}
                          </AnimatePresence>
                        </span>
                        <span className="mt-1 block text-[13px] leading-snug font-bold text-ink-soft">
                          {t(hasSavedAmount ? 'Last used' : 'Suggested portion')} · {describeSelectionAmount(quickSelection)}
                          {quickPortion ? ` · ${quickPortion.kcal} ${t('kcal')}` : ''}
                        </span>
                        <span className="mt-1 block truncate text-[11px] leading-snug font-medium text-ink-faint">
                          {food.brand || t(food.preparation_state.replace('_', ' '))}
                        </span>
                      </button>
                      <button
                        type="button"
                        aria-label={`${t('Toggle favourite')} · ${displayFoodName(food, language)}`}
                        aria-pressed={preference?.favourite === true}
                        onClick={() => void toggleFoodFavourite(food)}
                        className={`my-auto grid h-11 w-11 shrink-0 place-items-center rounded-xl text-xl outline-none focus-visible:ring-2 focus-visible:ring-amber-400 ${preference?.favourite ? 'text-amber-600' : 'text-ink-faint'}`}
                      >
                        <span aria-hidden="true">{preference?.favourite ? '★' : '☆'}</span>
                      </button>
                      <div className="grid w-[4.75rem] shrink-0 place-items-center border-l border-ink/6 bg-amber-500/[0.035] px-2">
                        <motion.button
                          type="button"
                          disabled={quickAdding || quickAdded}
                          onClick={() => void quickAddFood(food)}
                          animate={quickAdded ? { rotate: [0, -9, 8, 0], scale: [1, 1.14, 1] } : { rotate: 0, scale: 1 }}
                          className={`grid h-12 w-12 place-items-center rounded-full border-2 bg-white font-display text-2xl leading-none font-bold shadow-[0_8px_18px_-12px_rgba(217,119,6,.8)] transition active:scale-90 ${quickAdded ? 'border-emerald-500 bg-emerald-50 text-emerald-700' : 'border-amber-500/45 text-amber-700 hover:border-amber-500 hover:bg-amber-50'} disabled:opacity-70`}
                          aria-label={`${t('Quick add')} · ${displayFoodName(food, language)} · ${describeSelectionAmount(quickSelection)}`}
                        >
                          {quickAdding ? <span className="font-mono text-xs">•••</span> : quickAdded ? '✓' : '+'}
                        </motion.button>
                      </div>
                    </motion.div>
                  )
                })}
                {query.trim().length >= 2
                  && completedSearchKey === `${language}:${normalizeFoodSearch(query)}`
                  && !searching
                  && displayedFoods.length === 0 && (
                  <div className="rounded-2xl border border-amber-500/15 bg-amber-50/40 px-4 py-4 text-center">
                    <p className="text-sm font-bold text-ink">{t('No matching foods found')}</p>
                    <p className="mt-1 text-xs font-medium text-ink-soft">{t('Try a brand or another spelling, or add your own food from the label.')}</p>
                  </div>
                )}
              </div>
            )}
            {unknownScan && <p role="status" className="mt-3 text-sm font-semibold text-ink">{t(unknownScan.message)}</p>}
            {(typedName || unknownScan) && (
              <button type="button" onClick={() => setOwnFood(newOwnFood({ name: typedName, barcode: unknownScan?.code }))} className="mt-3 block min-h-12 w-full rounded-2xl bg-amber-500/10 px-4 py-3 text-left">
                <span className="block text-sm font-bold text-amber-800">{t('Add your own food')}</span>
                <span data-no-translate className="mt-0.5 block text-xs font-medium break-words text-ink-soft">{typedName || unknownScan?.code}</span>
              </button>
            )}
          </GlassCard>

          {(slotPresets.length > 0 || recentMeals.length > 0) && (
            <GlassCard className="p-4">
              <p className="text-[10px] font-bold tracking-wide text-ink-faint uppercase">{t('Fast starts')}</p>
              <div className="mt-2 flex gap-2 overflow-x-auto pb-1">
                {slotPresets.map((preset) => {
                  const subtitle = data.settings?.addons.meal_preset_subtitles?.[preset.id]
                  return (
                    <button key={preset.id} type="button" onClick={() => loadPreset(preset.id)} className="shrink-0 rounded-2xl bg-white/75 px-3 py-2 text-left text-xs font-bold text-ink">
                      <span className="block">{t('Preset')} · {preset.name}</span>
                      {subtitle && <span className="mt-0.5 block max-w-44 truncate text-[9px] font-semibold text-ink-faint">{subtitle}</span>}
                    </button>
                  )
                })}
                {recentMeals.map((meal) => <button key={meal.id} type="button" onClick={() => loadRecent(meal.id)} className="shrink-0 rounded-full bg-white/75 px-3 py-2 text-xs font-bold text-ink">{t('Repeat')} · {meal.display_name}</button>)}
              </div>
            </GlassCard>
          )}

          <div className={itemLayout === 'compact' ? 'space-y-1.5' : 'space-y-3'}>
            {items.length > 0 && (
              <div className="flex flex-wrap items-end justify-between gap-2 px-1">
                <div className="flex min-w-0 flex-wrap items-center gap-2">
                  <div>
                    <p className="font-mono text-[10px] font-black tracking-[0.14em] text-amber-700 uppercase">{t('In this meal')}</p>
                    <p className="mt-0.5 text-sm font-semibold text-ink-soft">{items.length} {t(items.length === 1 ? 'food' : 'foods')}</p>
                  </div>
                  {!itemSelectionMode ? (
                    <button
                      type="button"
                      onClick={() => {
                        setItemSelectionMode(true)
                        setSelectedItemIds([])
                      }}
                      className="rounded-full border border-amber-300/35 bg-white/82 px-3 py-1.5 text-[10px] font-black text-amber-800 shadow-sm"
                    >
                      {t('Select')}
                    </button>
                  ) : (
                    <div className="flex flex-wrap items-center gap-1.5">
                      <span className="rounded-full bg-amber-500/10 px-2.5 py-1.5 text-[9px] font-black text-amber-800">
                        {selectedPresetItems.length} {t('selected')}
                      </span>
                      <button
                        type="button"
                        disabled={selectedPresetItems.length === 0}
                        onClick={() => setSelectedPresetDraft({ title: '', subtitle: '' })}
                        className="rounded-full bg-amber-500 px-3 py-1.5 text-[9px] font-black text-white shadow-sm disabled:opacity-35"
                      >
                        {t('Create preset')}
                      </button>
                      <button type="button" onClick={cancelItemSelection} className="rounded-full bg-white/75 px-2.5 py-1.5 text-[9px] font-black text-ink-soft">
                        {t('Cancel')}
                      </button>
                    </div>
                  )}
                </div>
                <div className="flex items-center gap-2">
                  <div className="flex rounded-xl bg-ink/5 p-0.5" role="group" aria-label={t('Food item layout')}>
                    {(['compact', 'expanded'] as const).map((layout) => (
                      <button
                        key={layout}
                        type="button"
                        aria-pressed={itemLayout === layout}
                        onClick={() => setItemLayout(layout)}
                        className={`rounded-[9px] px-2 py-1 text-[8px] font-black uppercase ${itemLayout === layout ? 'bg-white text-amber-800 shadow-sm' : 'text-ink-faint'}`}
                      >
                        {t(layout === 'compact' ? 'Compact' : 'Expanded')}
                      </button>
                    ))}
                  </div>
                  <p className="font-mono text-xs font-bold text-ink-faint">{totals.kcal} {t('kcal')}</p>
                </div>
              </div>
            )}
            {items.map((item, index) => {
              const portion = calculatePortion(item.food, item.quantity, item.unit)
              const units = availableFoodUnits(item.food)
              const itemSelected = selectedItemIds.includes(item.id)
              const favourite = preferenceForFood(item.food)?.favourite === true
              const favouriteButton = (
                <button
                  type="button"
                  onClick={() => void toggleFoodFavourite(item.food)}
                  aria-label={`${t('Toggle favourite')} · ${displayFoodName(item.food, language)}`}
                  aria-pressed={favourite}
                  className={`ml-auto grid h-11 w-11 shrink-0 place-items-center rounded-xl text-xl outline-none focus-visible:ring-2 focus-visible:ring-amber-400 ${favourite ? 'text-amber-600' : 'text-ink-faint'}`}
                >
                  <span aria-hidden="true">{favourite ? '★' : '☆'}</span>
                </button>
              )
              if (itemLayout === 'compact') {
                return (
                  <GlassCard key={item.id} accent={amber} className={`px-2.5 py-2 ${itemSelected ? 'ring-2 ring-amber-400/55' : ''}`}>
                    <div className="flex min-w-0 items-center gap-1.5">
                      {itemSelectionMode && (
                        <button
                          type="button"
                          aria-pressed={itemSelected}
                          aria-label={`${t(itemSelected ? 'Deselect' : 'Select')} · ${displayFoodName(item.food, language)}`}
                          onClick={() => toggleItemSelection(item.id)}
                          className={`grid h-7 w-7 shrink-0 place-items-center rounded-full border-2 text-[11px] font-black transition ${itemSelected ? 'border-amber-500 bg-amber-500 text-white' : 'border-ink/15 bg-white/78 text-transparent'}`}
                        >
                          ✓
                        </button>
                      )}
                      <div className="min-w-0 flex-1">
                        <h3 className="break-words font-display text-[13px] leading-tight font-black text-ink">{displayFoodName(item.food, language)}</h3>
                        <p className="mt-0.5 truncate font-mono text-[8px] font-bold text-ink-faint">
                          {portion?.kcal ?? '?'} kcal · P {portion?.protein_g ?? '?'} · C {portion?.carbs_g ?? '?'} · F {portion?.fat_g ?? '?'}
                        </p>
                      </div>
                      {!itemSelectionMode && favouriteButton}
                      <DecimalInput
                        aria-label={`Amount for ${item.food.name}`}
                        value={item.quantity}
                        onValue={(quantity) => patchItem(item.id, { quantity })}
                        className="h-8 w-[3.65rem] rounded-lg border border-white/90 bg-white/82 px-1.5 text-right font-mono text-[12px] font-black text-ink outline-none"
                      />
                      <select
                        aria-label={`${t('Unit')} · ${displayFoodName(item.food, language)}`}
                        value={item.unit}
                        onChange={(event) => patchItem(item.id, { unit: event.target.value as FoodUnit })}
                        className="h-8 w-[3.45rem] rounded-lg border border-white/90 bg-white/82 px-1 text-[10px] font-black text-ink"
                      >
                        {units.map((unit) => <option key={unit} value={unit}>{t(unit)}</option>)}
                      </select>
                      <div className="grid grid-cols-2 gap-0.5">
                        <button type="button" onClick={() => moveItem(index, -1)} disabled={index === 0} className="grid h-4 w-4 place-items-center rounded bg-white/65 text-[8px] disabled:opacity-20">↑</button>
                        <button type="button" onClick={() => removeItem(item.id)} className="row-span-2 grid h-[2.05rem] w-5 place-items-center rounded-md bg-red-500/8 text-[10px] font-black text-red-600">×</button>
                        <button type="button" onClick={() => moveItem(index, 1)} disabled={index === items.length - 1} className="grid h-4 w-4 place-items-center rounded bg-white/65 text-[8px] disabled:opacity-20">↓</button>
                      </div>
                    </div>
                  </GlassCard>
                )
              }
              return (
                <GlassCard key={item.id} accent={amber} className={`p-4 ${itemSelected ? 'ring-2 ring-amber-400/55' : ''}`}>
                  <div className="flex items-start justify-between gap-2">
                    {itemSelectionMode && (
                      <button
                        type="button"
                        aria-pressed={itemSelected}
                        aria-label={`${t(itemSelected ? 'Deselect' : 'Select')} · ${displayFoodName(item.food, language)}`}
                        onClick={() => toggleItemSelection(item.id)}
                        className={`mt-0.5 grid h-8 w-8 shrink-0 place-items-center rounded-full border-2 text-xs font-black transition ${itemSelected ? 'border-amber-500 bg-amber-500 text-white' : 'border-ink/15 bg-white/78 text-transparent'}`}
                      >
                        ✓
                      </button>
                    )}
                    <div className="min-w-0">
                      <h3 className="truncate font-display text-lg leading-tight font-bold text-ink">{displayFoodName(item.food, language)}</h3>
                      <p className="mt-1 truncate text-xs font-medium text-ink-faint">{item.food.brand || translateInterfaceText(item.food.preparation_state.replace('_', ' '), language)}</p>
                    </div>
                    <div className="flex gap-1">
                      <button type="button" onClick={() => moveItem(index, -1)} disabled={index === 0} className="rounded-lg bg-white/65 px-2 py-1 text-xs disabled:opacity-25">↑</button>
                      <button type="button" onClick={() => moveItem(index, 1)} disabled={index === items.length - 1} className="rounded-lg bg-white/65 px-2 py-1 text-xs disabled:opacity-25">↓</button>
                      <button type="button" onClick={() => removeItem(item.id)} className="rounded-lg bg-red-500/8 px-2 py-1 text-xs font-bold text-red-600">×</button>
                    </div>
                  </div>
                  <div className="mt-3 flex items-center gap-2">
                    <DecimalInput aria-label={`Amount for ${item.food.name}`} value={item.quantity} onValue={(quantity) => patchItem(item.id, { quantity })} className="w-28 rounded-xl border border-white/90 bg-white/80 px-3 py-2.5 font-mono text-base font-bold outline-none" />
                    <select value={item.unit} onChange={(event) => patchItem(item.id, { unit: event.target.value as FoodUnit })} className="rounded-xl border border-white/90 bg-white/80 px-3 py-2.5 text-base font-bold">
                      {units.map((unit) => <option key={unit} value={unit}>{unit}</option>)}
                    </select>
                    {favouriteButton}
                  </div>
                  <div className="mt-3 flex flex-wrap gap-x-4 gap-y-1 rounded-xl bg-white/45 px-3 py-2 font-mono text-[11px] font-bold text-ink-soft">
                    <span>{portion?.kcal ?? '?'} kcal</span><span>P {portion?.protein_g ?? '?'}</span><span>C {portion?.carbs_g ?? '?'}</span><span>F {portion?.fat_g ?? '?'}</span>
                  </div>
                  <div className="mt-3 flex flex-wrap items-center gap-2 text-[10px] font-semibold text-ink-soft">
                    <span className="inline-flex items-center gap-1 rounded-full border border-white/90 bg-white/65 py-1 pr-1.5 pl-2.5">
                      <label className="inline-flex cursor-pointer items-center gap-1.5"><input type="checkbox" checked={item.adjustable} onChange={(event) => patchItem(item.id, { adjustable: event.target.checked, locked: !event.target.checked })} className="accent-amber-500" /> {t('adaptive')}</label>
                      <button type="button" onClick={() => setControlHelp((current) => current?.itemId === item.id && current.kind === 'adaptive' ? null : { itemId: item.id, kind: 'adaptive' })} className="grid h-4 w-4 place-items-center rounded-full bg-amber-500/15 font-mono text-[8px] font-black text-amber-800" aria-label="Adaptive amount information">i</button>
                    </span>
                    <span className="inline-flex items-center gap-1 rounded-full border border-white/90 bg-white/65 py-1 pr-1.5 pl-2.5">
                      <label className="inline-flex cursor-pointer items-center gap-1.5"><input type="checkbox" checked={item.locked} onChange={(event) => patchItem(item.id, { locked: event.target.checked, adjustable: !event.target.checked })} className="accent-amber-500" /> {t('lock')}</label>
                      <button type="button" onClick={() => setControlHelp((current) => current?.itemId === item.id && current.kind === 'lock' ? null : { itemId: item.id, kind: 'lock' })} className="grid h-4 w-4 place-items-center rounded-full bg-amber-500/15 font-mono text-[8px] font-black text-amber-800" aria-label="Locked amount information">i</button>
                    </span>
                    <span className="inline-flex items-center gap-1 rounded-full border border-white/90 bg-white/65 py-1 pr-1.5 pl-1">
                      <select value={item.adjustment_role} onChange={(event) => patchItem(item.id, { adjustment_role: event.target.value as ComposerFoodItem['adjustment_role'] })} className="rounded-full bg-transparent px-1.5 outline-none">
                        <option value="carb">carb flex</option><option value="protein">protein flex</option><option value="energy">energy flex</option><option value="none">fixed</option>
                      </select>
                      <button type="button" onClick={() => setControlHelp((current) => current?.itemId === item.id && current.kind === 'role' ? null : { itemId: item.id, kind: 'role' })} className="grid h-4 w-4 place-items-center rounded-full bg-amber-500/15 font-mono text-[8px] font-black text-amber-800" aria-label="Adjustment role information">i</button>
                    </span>
                  </div>
                  <AnimatePresence initial={false}>
                    {controlHelp?.itemId === item.id && (
                      <motion.div initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: 'auto' }} exit={{ opacity: 0, height: 0 }} className="overflow-hidden">
                        <div className="mt-2 rounded-xl border border-amber-400/15 bg-amber-50/70 px-3 py-2">
                          <p className="text-[10px] font-bold text-amber-900">
                            {controlHelp.kind === 'adaptive' ? 'Adaptive amount' : controlHelp.kind === 'lock' ? 'Locked amount' : 'Adjustment role'}
                          </p>
                          <p className="mt-0.5 text-[10px] leading-relaxed font-medium text-amber-950/70">
                            {controlHelp.kind === 'adaptive'
                              ? 'FITR MAX may suggest a portion change when your activity or remaining macros change.'
                              : controlHelp.kind === 'lock'
                                ? 'Keep this exact amount today. Lock overrides adaptation, so Adaptive can stay on for later meals or future use.'
                                : 'Choose which macro this food is allowed to balance. Fixed means FITR MAX never changes its amount.'}
                          </p>
                        </div>
                      </motion.div>
                    )}
                  </AnimatePresence>
                  <div className="mt-2">
                    <input
                      defaultValue={store.preferences.find((value) => value.food_id === item.food.id)?.personal_name ?? ''}
                      onBlur={(event) => void store.setPreference(item.food.id, { personal_name: event.target.value.trim() || null })}
                      placeholder={t('Personal label')}
                      className="w-full rounded-lg bg-white/65 px-2 py-1.5 text-[10px] outline-none"
                    />
                  </div>
                </GlassCard>
              )
            })}
          </div>

          <AnimatePresence initial={false}>
            {undoRemoval && undoSecondsRemaining > 0 && (
              <motion.div
                initial={{ opacity: 0, y: 12 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: 10 }}
                className="flex items-center gap-3 rounded-2xl border border-red-400/20 bg-white/82 px-4 py-2.5 shadow-[0_12px_30px_-24px_rgba(127,29,29,.65)]"
                role="status"
              >
                <span className="min-w-0 flex-1 truncate text-xs font-bold text-ink-soft">
                  {displayFoodName(undoRemoval.item.food, language)} {t('removed')}
                </span>
                <button
                  type="button"
                  onClick={undoItemRemoval}
                  aria-label="Undo removed meal item"
                  className="shrink-0 rounded-full bg-amber-500/15 px-4 py-2 text-xs font-black text-amber-800"
                >
                  {t('Undo')} · {undoSecondsRemaining}s
                </button>
              </motion.div>
            )}
          </AnimatePresence>

          {(items.length > 0 || Boolean(replaceMealId)) && (
            <motion.button
              type="button"
              disabled={saving || (items.length > 0 && totals.kcal <= 0)}
              onClick={() => void log()}
              whileTap={{ scale: 0.985 }}
              className="sticky bottom-[calc(.75rem+env(safe-area-inset-bottom))] z-20 w-full rounded-[1.35rem] px-5 py-4 text-base font-black text-white shadow-[0_20px_42px_-18px_rgba(245,158,11,.95)] ring-1 ring-white/55 disabled:opacity-50"
              style={{ background: items.length === 0 ? 'linear-gradient(135deg, #e11d48, #f97316)' : amber.gradient }}
            >
              {saving
                ? t('Saving meal…')
                : items.length === 0
                  ? t('Delete meal')
                  : `${t(replaceMealId ? 'Save changes & close' : planning ? 'Save to day & close' : 'Save meal & close')} · ${totals.kcal} ${t('kcal')}`}
            </motion.button>
          )}

          {message && <p className="rounded-2xl bg-amber-500/10 px-4 py-3 text-xs font-semibold text-amber-800">{translateInterfaceText(message, language)}</p>}

          {items.length > 0 && (
            <GlassCard className="p-4">
              <p className="text-xs font-bold text-ink">{t('Keep this combination')}</p>
              <div className="mt-2 grid gap-2 sm:grid-cols-2">
                <input value={presetName} onChange={(event) => setPresetName(event.target.value)} placeholder={t('Preset title')} className="min-w-0 rounded-xl bg-white/75 px-3 py-2 text-sm font-bold outline-none" />
                <input value={presetSubtitle} onChange={(event) => setPresetSubtitle(event.target.value)} placeholder={t('Subtitle (optional)')} className="min-w-0 rounded-xl bg-white/75 px-3 py-2 text-sm outline-none" />
              </div>
              <button type="button" disabled={savingPreset} onClick={() => void savePreset()} className="mt-2 w-full rounded-xl bg-white/85 px-3 py-2.5 text-xs font-black text-ink shadow-sm disabled:opacity-45">{t(savingPreset ? 'Saving…' : 'Save preset')}</button>
              <p className="mt-2 text-[10px] font-medium text-ink-faint">{t('Presets are reusable food groups. Add several presets to one meal without renaming the meal itself.')}</p>
            </GlassCard>
          )}
          <p className="text-center text-[10px] font-medium text-ink-faint">Logged entries are immutable snapshots. Editing a food later will never rewrite your history.</p>
        </div>
      </div>
      <AnimatePresence>
        {confirmEmptyMealDeletion && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            className="fixed inset-0 z-[106] grid place-items-center bg-slate-950/48 px-4 backdrop-blur-md"
            onPointerDown={(event) => { if (event.target === event.currentTarget && !saving) setConfirmEmptyMealDeletion(false) }}
          >
            <motion.div
              initial={{ opacity: 0, y: 14, scale: 0.98 }}
              animate={{ opacity: 1, y: 0, scale: 1 }}
              exit={{ opacity: 0, y: 8, scale: 0.98 }}
              role="alertdialog"
              aria-modal="true"
              aria-labelledby="empty-meal-delete-title"
              className="w-full max-w-sm rounded-[1.75rem] border border-white/90 bg-canvas/98 p-5 shadow-[0_32px_90px_-32px_rgba(15,23,42,.78)]"
              onPointerDown={(event) => event.stopPropagation()}
            >
              <p className="font-mono text-[9px] font-black tracking-[.16em] text-rose-700 uppercase">{t('Meal edit')}</p>
              <h2 id="empty-meal-delete-title" className="mt-1 font-display text-xl font-black text-ink">{t('Delete saved meal?')}</h2>
              <p className="mt-2 text-sm font-semibold leading-relaxed text-ink-soft">{t('Removing every food will delete this meal from this day.')}</p>
              <div className="mt-5 flex gap-2">
                <button type="button" disabled={saving} onClick={() => setConfirmEmptyMealDeletion(false)} className="min-h-12 flex-1 rounded-2xl bg-white/80 px-4 text-sm font-black text-ink-soft disabled:opacity-45">{t('Keep editing')}</button>
                <button type="button" disabled={saving} onClick={() => void log()} className="min-h-12 flex-1 rounded-2xl bg-gradient-to-r from-rose-600 to-orange-500 px-4 text-sm font-black text-white disabled:opacity-45">{t(saving ? 'Deleting…' : 'Delete meal')}</button>
              </div>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
      <AnimatePresence>
        {presetReview && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            className="fixed inset-0 z-[102] grid place-items-center bg-slate-950/42 px-4 py-[calc(1rem+env(safe-area-inset-top))] backdrop-blur-md"
            onPointerDown={(event) => { if (event.target === event.currentTarget) setPresetReview(null) }}
          >
            <DialogPanel
              initial={{ opacity: 0, y: 16, scale: 0.97 }}
              animate={{ opacity: 1, y: 0, scale: 1 }}
              exit={{ opacity: 0, y: 10, scale: 0.98 }}
              role="dialog"
              aria-modal="true"
              aria-label={t('Review preset items')}
              className="flex max-h-[78dvh] w-full max-w-md flex-col overflow-hidden rounded-[1.75rem] border border-white/90 bg-canvas/98 p-4 shadow-[0_32px_90px_-32px_rgba(15,23,42,.75)]"
              onPointerDown={(event) => event.stopPropagation()}
            >
              <div className="flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <p className="font-mono text-[9px] font-black tracking-[.16em] text-amber-700 uppercase">{t('Preset preview')}</p>
                  <h3 className="mt-1 truncate font-display text-xl font-black text-ink">{presetReview.name}</h3>
                  {presetReview.subtitle && <p className="mt-0.5 truncate text-xs font-semibold text-ink-soft">{presetReview.subtitle}</p>}
                </div>
                <button type="button" onClick={() => setPresetReview(null)} aria-label={t('Close')} className="grid h-9 w-9 shrink-0 place-items-center rounded-full bg-white/75 text-lg font-black text-ink-soft">×</button>
              </div>
              <p className="mt-2 text-[10px] font-semibold leading-relaxed text-ink-faint">{t('Check the saved amounts, adjust anything for today, then add this group to the current meal.')}</p>
              <div className="mt-3 min-h-0 flex-1 space-y-1.5 overflow-y-auto pr-0.5">
                {presetReview.items.map((item) => {
                  const portion = calculatePortion(item.food, item.quantity, item.unit)
                  return (
                    <div key={item.id} className="rounded-2xl border border-white/90 bg-white/76 px-3 py-2">
                      <div className="flex min-w-0 items-center gap-2">
                        <div className="min-w-0 flex-1">
                          <p className="truncate text-[12px] font-black text-ink">{displayFoodName(item.food, language)}</p>
                          <p className="mt-0.5 truncate font-mono text-[8px] font-bold text-ink-faint">{portion?.kcal ?? 0} kcal · P {portion?.protein_g ?? 0} · C {portion?.carbs_g ?? 0} · F {portion?.fat_g ?? 0}</p>
                        </div>
                        <DecimalInput
                          value={item.quantity}
                          aria-label={`${t('Quantity')} · ${displayFoodName(item.food, language)}`}
                          onValue={(quantity) => setPresetReview((current) => current ? {
                            ...current,
                            items: current.items.map((candidate) => candidate.id === item.id ? { ...candidate, quantity } : candidate),
                          } : current)}
                          className="h-9 w-[4.25rem] rounded-xl bg-amber-50/75 px-2 text-right font-mono text-sm font-black text-ink outline-none"
                        />
                        <select
                          value={item.unit}
                          onChange={(event) => setPresetReview((current) => current ? {
                            ...current,
                            items: current.items.map((candidate) => candidate.id === item.id ? { ...candidate, unit: event.target.value as FoodUnit } : candidate),
                          } : current)}
                          className="h-9 w-[4rem] rounded-xl bg-amber-50/75 px-1 text-[10px] font-black text-ink"
                        >
                          {availableFoodUnits(item.food).map((unit) => <option key={unit} value={unit}>{t(unit)}</option>)}
                        </select>
                      </div>
                    </div>
                  )
                })}
              </div>
              <button
                type="button"
                disabled={presetReview.items.length === 0 || mealTotals(presetReview.items).kcal <= 0}
                onClick={confirmPresetReview}
                className="mt-3 w-full rounded-2xl px-4 py-3.5 text-sm font-black text-white shadow-lg disabled:opacity-40"
                style={{ background: amber.gradient }}
              >
                {t('Add preset items')} · {mealTotals(presetReview.items).kcal} {t('kcal')}
              </button>
            </DialogPanel>
          </motion.div>
        )}
      </AnimatePresence>
      <AnimatePresence>
        {selectedPresetDraft && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            className="fixed inset-0 z-[103] grid place-items-center bg-slate-950/45 px-4 py-[calc(1rem+env(safe-area-inset-top))] backdrop-blur-md"
            onPointerDown={(event) => {
              if (event.target === event.currentTarget && !savingPreset) setSelectedPresetDraft(null)
            }}
          >
            <motion.div
              initial={{ opacity: 0, y: 14, scale: 0.98 }}
              animate={{ opacity: 1, y: 0, scale: 1 }}
              exit={{ opacity: 0, y: 8, scale: 0.98 }}
              role="dialog"
              aria-modal="true"
              aria-label={t('Create preset from selected foods')}
              className="w-full max-w-md rounded-[1.75rem] border border-white/90 bg-canvas/98 p-4 shadow-[0_32px_90px_-32px_rgba(15,23,42,.75)]"
              onPointerDown={(event) => event.stopPropagation()}
            >
              <div className="flex items-start justify-between gap-3">
                <div>
                  <p className="font-mono text-[9px] font-black tracking-[.16em] text-amber-700 uppercase">{t('Selected foods')}</p>
                  <h3 className="mt-1 font-display text-xl font-black text-ink">{t('Create preset')}</h3>
                </div>
                <button
                  type="button"
                  disabled={savingPreset}
                  onClick={() => setSelectedPresetDraft(null)}
                  aria-label={t('Close')}
                  className="grid h-9 w-9 place-items-center rounded-full bg-white/78 text-lg font-black text-ink-soft disabled:opacity-40"
                >
                  ×
                </button>
              </div>
              <div className="mt-3 flex max-h-32 flex-wrap gap-1.5 overflow-y-auto rounded-2xl border border-white/90 bg-white/62 p-2.5">
                {selectedPresetItems.map((item) => (
                  <span key={item.id} className="max-w-full truncate rounded-full bg-amber-500/10 px-2.5 py-1 text-[10px] font-black text-amber-900">
                    {displayFoodName(item.food, language)}
                  </span>
                ))}
              </div>
              <div className="mt-3 grid gap-2">
                <input
                  autoFocus
                  value={selectedPresetDraft.title}
                  onChange={(event) => setSelectedPresetDraft((current) => current ? { ...current, title: event.target.value } : current)}
                  placeholder={t('Preset title')}
                  aria-label={t('Preset title')}
                  className="rounded-xl border border-white/90 bg-white/82 px-3 py-3 text-sm font-black text-ink outline-none ring-amber-400/35 focus:ring-2"
                />
                <input
                  value={selectedPresetDraft.subtitle}
                  onChange={(event) => setSelectedPresetDraft((current) => current ? { ...current, subtitle: event.target.value } : current)}
                  placeholder={t('Subtitle (optional)')}
                  aria-label={t('Subtitle (optional)')}
                  className="rounded-xl border border-white/90 bg-white/82 px-3 py-3 text-sm text-ink outline-none ring-amber-400/35 focus:ring-2"
                />
              </div>
              <div className="mt-4 grid grid-cols-[auto_minmax(0,1fr)] gap-2">
                <button
                  type="button"
                  disabled={savingPreset}
                  onClick={() => setSelectedPresetDraft(null)}
                  className="rounded-xl bg-white/80 px-4 py-3 text-sm font-black text-ink-soft disabled:opacity-40"
                >
                  {t('Cancel')}
                </button>
                <button
                  type="button"
                  disabled={savingPreset || selectedPresetItems.length === 0 || !selectedPresetDraft.title.trim()}
                  onClick={() => void saveSelectedPreset()}
                  className="rounded-xl px-4 py-3 text-sm font-black text-white shadow-lg disabled:opacity-40"
                  style={{ background: amber.gradient }}
                >
                  {t(savingPreset ? 'Saving…' : 'Save selected preset')} · {selectedPresetItems.length}
                </button>
              </div>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
      <AnimatePresence>
        {selection && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            className="fixed inset-0 z-[100] grid place-items-center overflow-y-auto bg-slate-950/48 px-4 py-[calc(1rem+env(safe-area-inset-top))] backdrop-blur-md"
            onPointerDown={(event) => { if (event.target === event.currentTarget && !addingSelection) setSelection(null) }}
          >
            <motion.div
              initial={{ opacity: 0, y: 18, scale: 0.98 }}
              animate={{ opacity: 1, y: 0, scale: 1 }}
              exit={{ opacity: 0, y: 12, scale: 0.98 }}
              role="dialog"
              aria-modal="true"
              aria-label={t('Configure food amount')}
              data-food-amount-dialog="true"
              className="w-full max-w-lg rounded-[1.9rem] border border-white/90 bg-canvas/98 p-5 shadow-[0_32px_90px_-32px_rgba(15,23,42,.65)] backdrop-blur-2xl"
              onPointerDown={(event) => event.stopPropagation()}
            >
              <div className="flex items-start justify-between gap-4">
                <div className="min-w-0">
                  <p className="font-mono text-[10px] font-bold tracking-[0.18em] text-amber-700 uppercase">{t('Configure amount')}</p>
                  <h3 className="mt-1 font-display text-2xl leading-tight font-bold text-ink">{displayFoodName(selection.food, language)}</h3>
                  {selection.food.brand && <p className="mt-1 text-sm font-semibold text-ink-soft">{selection.food.brand}</p>}
                </div>
                <div className="flex shrink-0 items-center gap-2">
                  {isOwnFood(selection.food, activeOwnerId) && (
                    <button type="button" disabled={addingSelection} onClick={() => setOwnFood(correctOwnFood(selection.food))} className="h-11 rounded-full bg-white/75 px-4 text-sm font-bold text-ink-soft disabled:opacity-40">{t('Edit')}</button>
                  )}
                  <button
                    type="button"
                    onClick={() => setNutrientDetailFood(selection.food)}
                    data-testid="food-nutrient-info"
                    className="grid h-11 w-11 place-items-center rounded-full border border-cyan-300/30 bg-cyan-500/10 font-serif text-lg font-black text-cyan-700"
                    aria-label={t('Detailed nutrition')}
                    title={t('Shows reported vitamins, minerals and nutrient details')}
                  >i</button>
                  <button type="button" disabled={addingSelection} onClick={() => setSelection(null)} className="grid h-11 w-11 place-items-center rounded-full bg-white/75 text-lg font-bold text-ink-soft disabled:opacity-40" aria-label={t('Close')}>×</button>
                </div>
              </div>

              <div className="mt-5 rounded-2xl border border-white/90 bg-white/72 p-3.5 shadow-[0_14px_36px_-30px_rgba(15,23,42,.7)]">
                <div className="flex items-center justify-between gap-2">
                  <p className="text-[10px] font-black tracking-wide text-ink-faint uppercase">
                    {t('Nutrition per')} 100 {selection.food.nutrition_basis === 'per_100ml' ? 'ml' : 'g'}
                  </p>
                  <span className="rounded-full bg-amber-500/10 px-2 py-1 text-[8px] font-bold text-amber-800">{t(selection.food.preparation_state.replace('_', ' '))}</span>
                </div>
                <div className="mt-3 grid grid-cols-4 gap-2 text-center">
                  {([
                    [t('kcal'), selection.food.kcal_100 ?? t('N/A')],
                    [t('Protein'), selection.food.protein_100 == null ? t('N/A') : `${selection.food.protein_100}g`],
                    [t('Carbs'), selection.food.carbs_100 == null ? t('N/A') : `${selection.food.carbs_100}g`],
                    [t('Fat'), selection.food.fat_100 == null ? t('N/A') : `${selection.food.fat_100}g`],
                  ] as const).map(([label, value]) => (
                    <div key={label} className="min-w-0 rounded-xl bg-canvas/72 px-1.5 py-2">
                      <p className="truncate font-mono text-base font-black text-ink">{value}</p>
                      <p className="mt-0.5 truncate text-[9px] font-bold text-ink-faint uppercase">{label}</p>
                    </div>
                  ))}
                </div>
                {selection.food.salt_100 != null && <p className="mt-2 text-right text-[9px] font-semibold text-ink-faint">{t('Salt')} {selection.food.salt_100}g</p>}
              </div>

              <div className="mt-5 grid grid-cols-[minmax(0,1fr)_minmax(0,1.2fr)] gap-3">
                <label className="min-w-0">
                  <span className="mb-1.5 block text-[10px] font-bold tracking-wide text-ink-faint uppercase">{t('Quantity')}</span>
                  <DecimalInput
                    autoFocus
                    value={selection.quantity}
                    onValue={(quantity) => setSelection((current) => current ? { ...current, quantity } : current)}
                    className="w-full rounded-xl border border-white/90 bg-white/85 px-3 py-3 font-mono text-lg font-black text-ink outline-none ring-amber-400/40 focus:ring-2"
                    aria-label={t('Food quantity')}
                  />
                </label>
                <label className="min-w-0">
                  <span className="mb-1.5 block text-[10px] font-bold tracking-wide text-ink-faint uppercase">{t('Serving type')}</span>
                  <select
                    value={selection.unit}
                    onChange={(event) => {
                      const unit = event.target.value as FoodUnit
                      setSelection((current) => current ? { ...current, unit, quantity: unit === 'g' || unit === 'ml' ? 100 : 1 } : current)
                    }}
                    className="w-full rounded-xl border border-white/90 bg-white/85 px-3 py-3 text-base font-bold text-ink outline-none ring-amber-400/40 focus:ring-2"
                  >
                    {availableFoodUnits(selection.food).map((unit) => {
                      const equivalent = unit === 'serving' ? selection.food.serving_grams_or_ml : unit === 'piece' ? selection.food.piece_grams_or_ml : null
                      return <option key={unit} value={unit}>{t(unit)}{equivalent ? ` (${equivalent} ${selection.food.nutrition_basis === 'per_100ml' ? 'ml' : 'g'})` : ''}</option>
                    })}
                  </select>
                </label>
              </div>

              <div className="mt-4 rounded-2xl border border-amber-400/10 bg-amber-500/8 px-4 py-3">
                <div className="flex flex-wrap items-center gap-x-4 gap-y-1 font-mono text-xs font-bold text-ink-soft">
                  <span>{selectionPortion?.kcal ?? t('N/A')} kcal</span>
                  <span>P {selectionPortion?.protein_g ?? t('N/A')}g</span>
                  <span>C {selectionPortion?.carbs_g ?? t('N/A')}g</span>
                  <span>F {selectionPortion?.fat_g ?? t('N/A')}g</span>
                </div>
                <p className="mt-1.5 text-[10px] leading-relaxed font-medium text-ink-faint">{t(foodProvenanceLabel(selection.food))}</p>
              </div>

              <div className="mt-5 grid grid-cols-[auto_minmax(0,1fr)] gap-2">
                <button type="button" disabled={addingSelection} onClick={() => setSelection(null)} className="rounded-xl bg-white/80 px-4 py-3.5 text-sm font-bold text-ink-soft disabled:opacity-40">{t('Cancel')}</button>
                <button
                  type="button"
                  disabled={addingSelection || !selectionReady}
                  onClick={() => void confirmFoodSelection()}
                  className="rounded-xl px-4 py-3.5 text-base font-black text-white shadow-[0_12px_28px_-14px_rgba(245,158,11,.95)] disabled:opacity-45"
                  style={{ background: amber.gradient }}
                >
                  {t(addingSelection ? 'Adding…' : 'Add food')} · {selectionPortion?.kcal ?? 0} kcal
                </button>
              </div>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
      <AnimatePresence>
        {nutrientDetailFood && (
          <NutrientDetailDialog
            food={nutrientDetailFood}
            language={language}
            onClose={() => setNutrientDetailFood(null)}
          />
        )}
      </AnimatePresence>
      {ownFood && activeOwnerId && <OwnFoodSheet start={ownFood} ownerId={activeOwnerId} onSave={saveOwnFood} onDelete={deleteOwnFood} onClose={() => setOwnFood(null)} />}
      {scanner && (
        <ErrorBoundary fallback={null} onError={() => { setScanner(false); setMessage(t('The barcode scanner could not open. Search for the food by name.')) }}>
          <Suspense fallback={null}><BarcodeScanner allowFrontCamera={data.settings?.addons.food_scanner_front_camera ?? false} onDetected={(code) => void lookupCode(code)} onClose={() => setScanner(false)} /></Suspense>
        </ErrorBoundary>
      )}
    </div>
  )
}
