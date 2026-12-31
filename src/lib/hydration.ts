/*
 * Water content of foods, and the share of it that counts as hydration.
 *
 * Every logged food may carry grams of water per 100 g. Only a value with
 * measured provenance is presented as exact; provider, reference and derived
 * values remain visibly approximate.
 *
 * Reference values: Swiss Food Composition Database V7.1 (FSVO/BLV,
 * naehrwertdaten.ch) and USDA FoodData Central. Estimation by difference -
 * water = 100 - protein - fat - carbohydrate - ash - alcohol - is the standard
 * composition-table method, used here only when nothing measured matches.
 */

export interface WaterEstimateInput {
  name?: string | null
  nutrition_basis?: string | null
  kcal_100?: number | null
  protein_100?: number | null
  carbs_100?: number | null
  fat_100?: number | null
  fibre_100?: number | null
  salt_100?: number | null
}

export interface WaterEstimate {
  /** Grams of water per 100 g of food. */
  water_ml_100: number
  /** How the number was reached, so the UI can hedge an estimate honestly. */
  basis: WaterBasis
}

export type WaterBasis =
  | 'measured'
  | 'provider_reported'
  | 'reference'
  | 'name'
  | 'difference'
  | 'legacy'
  | 'user_entered'
  | 'unknown'

export interface WaterDisclosure {
  isEstimated: boolean
  prefix: '' | '≈'
  label: 'Measured water' | 'Estimated water'
}

export function waterDisclosure(basis?: string | null): WaterDisclosure {
  const measured = basis === 'measured'
  return measured
    ? { isEstimated: false, prefix: '', label: 'Measured water' }
    : { isEstimated: true, prefix: '≈', label: 'Estimated water' }
}

/** Yoghurt in a food's name, as part of a longer word too. */
export const YOGHURT = 'yoghurt|yogurt|joghurt|iaurt|โยเกิร์ต'

/* Whole foods whose water content is stable enough to key off the name, in
   every language the app ships. Values are Swiss FSVO V7.1 unless noted. */
const NAMED_WATER: Array<{ water: number; pattern: RegExp }> = [
  { water: 99.5, pattern: /(^|[^a-z])(water|wasser|eau|acqua|apă|apa|น้ำเปล่า)([^a-z]|$)/i },
  { water: 96.0, pattern: /(^|[^a-z])(cucumber|gurke|concombre|cetriolo|castravete|แตงกวา)([^a-z]|$)/i },
  { water: 95.3, pattern: /(^|[^a-z])(celery|sellerie|céleri|sedano|țelină|telina|คื่นช่าย)([^a-z]|$)/i },
  { water: 94.0, pattern: /(^|[^a-z])(tomato|tomatoes|tomate|tomaten|pomodoro|roșie|rosie|มะเขือเทศ)([^a-z]|$)/i },
  { water: 92.0, pattern: /(^|[^a-z])(courgette|zucchini|zucchine|dovlecel|บวบ)([^a-z]|$)/i },
  { water: 91.5, pattern: /(^|[^a-z])(watermelon|wassermelone|pastèque|anguria|pepene verde|แตงโม)([^a-z]|$)/i },
  { water: 90.9, pattern: /(^|[^a-z])(lettuce|salat|kopfsalat|laitue|lattuga|salată verde|ผักกาดหอม)([^a-z]|$)/i },
  { water: 90.4, pattern: /(^|[^a-z])(broccoli|brokkoli|brocoli|broccolo|บรอกโคลี)([^a-z]|$)/i },
  { water: 89.1, pattern: /(^|[^a-z])(strawberry|strawberries|erdbeere|fraise|fragola|căpșun|capsun|สตรอว์เบอร์รี)([^a-z]|$)/i },
  { water: 88.1, pattern: /(^|[^a-z])(orange|orangen|arancia|portocal|ส้ม)([^a-z]|$)/i },
  { water: 87.9, pattern: /(^|[^a-z])(papaya|papaye|มะละกอ)([^a-z]|$)/i },
  { water: 87.4, pattern: /(^|[^a-z])(milk|milch|lait|latte|lapte|นม)([^a-z]|$)/i },
  { water: 85.6, pattern: /(^|[^a-z])(apple|apfel|äpfel|pomme|mela|măr|mar|แอปเปิล)([^a-z]|$)/i },
  { water: 85.5, pattern: new RegExp(`(^|[^a-z])(${YOGHURT})([^a-z]|$)`, 'i') },
  { water: 84.2, pattern: /(^|[^a-z])(carrot|karotte|möhre|carotte|carota|morcov|แครอท)([^a-z]|$)/i },
  { water: 75.0, pattern: /(^|[^a-z])(banana|banane|banana|banană|กล้วย)([^a-z]|$)/i },
]

/* Products whose name is a poor guide: powders, oils and dried goods can carry
   a water-dense word without being water-dense themselves. */
const DRY_PRODUCT = /(powder|pulver|poudre|polvere|pudră|dried|getrocknet|séché|essiccato|uscat|concentrate|konzentrat|oil|öl|huile|olio|ulei|freeze[- ]dried|instant|isolate|isolat)/i

/* Ash - the mineral residue - is not stored on a food row, so it is taken from
   a small table by macro shape. These are conventional composition-table
   values; the error they carry is under a gram per 100 g. */
function estimateAsh(input: WaterEstimateInput): number {
  const salt = input.salt_100 ?? null
  if (salt != null && salt > 0) {
    /* Salt is mostly what ash measures in a seasoned or cured product. */
    return Math.min(20, Math.max(0.5, salt * 1.1))
  }
  const protein = input.protein_100 ?? 0
  const fat = input.fat_100 ?? 0
  if (protein >= 60) return 3.5 // isolated protein powders
  if (protein >= 15 && fat <= 12) return 1.2 // lean meat, fish, pulses
  if (fat >= 50) return 1.8 // nuts, seeds
  return 0.9
}

/** How much of 100 g is not already accounted for by macros and minerals.
 * Nothing measured or guessed may exceed it. */
function headroom(input: WaterEstimateInput): number {
  const protein = input.protein_100
  const carbs = input.carbs_100
  const fat = input.fat_100
  if (protein == null || carbs == null || fat == null) return 100
  return Math.max(0, 100 - (protein + carbs + fat + estimateAsh(input)))
}

/** Water by difference. Fibre is added only when the stored carbohydrate
 * figure clearly excludes it, which the sum-to-100 test decides. */
export function waterByDifference(input: WaterEstimateInput): number | null {
  const protein = input.protein_100
  const carbs = input.carbs_100
  const fat = input.fat_100
  if (protein == null || carbs == null || fat == null) return null
  /* A pressed or refined oil is fat all the way down; residual water sits
     below 0.1 g and is reported as none rather than left unknown. */
  const perMl = input.nutrition_basis === 'per_100ml'
  if (fat >= (perMl ? 80 : 90) && protein + carbs <= 2) return 0
  /* Difference arithmetic assumes 100 g of food. A per-100 ml row only obeys it
     when the liquid is about as dense as water; a fatty liquid's missing grams
     are density, not water, and calling that hydration would be wrong. */
  if (perMl && fat >= 20) return null
  const ash = estimateAsh(input)
  const fibre = input.fibre_100 ?? 0
  /* Europe reports available carbohydrate with fibre listed separately; the
     USDA reports carbohydrate by difference, fibre included. Both conventions
     appear in one catalogue, so the row's own energy decides which it uses:
     score it against Atwater under each and keep the closer reading. Without
     an energy figure, assume fibre is separate, which is both the commoner
     case here and the reading that never overstates hydration. */
  const carbsExcludeFibre = fibre > 0 && (() => {
    const kcal = input.kcal_100
    if (kcal == null || !(kcal > 0)) return true
    const asExcluded = 4 * protein + 4 * carbs + 9 * fat + 2 * fibre
    const asIncluded = 4 * protein + 4 * (carbs - fibre) + 9 * fat + 2 * fibre
    return Math.abs(asExcluded - kcal) <= Math.abs(asIncluded - kcal)
  })()
  const solids = protein + carbs + fat + ash + (carbsExcludeFibre ? fibre : 0)
  const candidate = 100 - solids
  if (!Number.isFinite(candidate)) return null
  return Math.min(100, Math.max(0, Math.round(candidate * 10) / 10))
}

/** Best available water content for a food, with the basis it rests on. */
export function estimateWaterContent(
  input: WaterEstimateInput,
  measured?: number | null,
): WaterEstimate | null {
  if (measured != null && Number.isFinite(measured) && measured >= 0) {
    return { water_ml_100: Math.min(100, measured), basis: 'measured' }
  }
  const name = (input.name ?? '').trim()
  if (name && !DRY_PRODUCT.test(name)) {
    const match = NAMED_WATER.find((entry) => entry.pattern.test(name))
    /* A name is only a hint. "Tuna in water" and "milk chocolate" both carry a
       water-dense word while being mostly something else, so the guess is kept
       only when the food's own macros leave room for that much water. */
    if (match && match.water <= headroom(input)) {
      return { water_ml_100: match.water, basis: 'name' }
    }
  }
  const derived = waterByDifference(input)
  if (derived == null) return null
  return { water_ml_100: derived, basis: 'difference' }
}

/** Millilitres of water in a portion of a food. */
export function portionWater(waterPer100: number | null | undefined, equivalentAmount: number): number | null {
  if (waterPer100 == null || !Number.isFinite(waterPer100)) return null
  if (!Number.isFinite(equivalentAmount) || equivalentAmount <= 0) return 0
  return Math.round(waterPer100 * equivalentAmount) / 100
}

/*
 * Food water is real intake - EFSA puts it at roughly a fifth to a third of
 * total water - but it is not interchangeable with drinking. Keep it visibly
 * separate from drinks while allowing their sum to answer a total-water goal.
 */
export interface HydrationBreakdown {
  /** Litres from drinks and Apple Health dietary-water samples. */
  drinkL: number
  /** Litres from the water naturally present in logged food. */
  foodL: number
  /** Litres from every source. */
  totalL: number
}

export function hydrationBreakdown(drinkL: number, foodMl: number): HydrationBreakdown {
  const drink = Number.isFinite(drinkL) && drinkL > 0 ? drinkL : 0
  const food = Number.isFinite(foodMl) && foodMl > 0 ? foodMl / 1000 : 0
  return {
    drinkL: Math.round(drink * 100) / 100,
    foodL: Math.round(food * 100) / 100,
    totalL: Math.round((drink + food) * 100) / 100,
  }
}

export type HydrationTargetMode = 'automatic' | 'custom'
export type HydrationTargetDateRelation = 'past' | 'today' | 'future'

export interface HydrationTargetInput {
  sex: 'male' | 'female'
  weightKg: number
  mode?: HydrationTargetMode | null
  customTargetML?: number | null
  plannedExerciseMinutes?: number | null
  recordedExerciseMinutes?: number | null
  activeCalories?: number | null
  steps?: number | null
  dateRelation?: HydrationTargetDateRelation
  localHour?: number
}

export interface HydrationTargetResolution {
  mode: HydrationTargetMode
  targetML: number
  baselineML: number
  exerciseAdjustmentML: number
  wearableAdjustmentML: number
}

const LEGACY_HYDRATION_TARGET_ML = 2_750

function clamp(value: number, lower: number, upper: number): number {
  return Math.min(upper, Math.max(lower, value))
}

function roundedTo50ML(value: number): number {
  return Math.round(value / 50) * 50
}

/**
 * Migration rule for the original one-number preference. The old 2.75 L
 * value was the application default, while any other stored value required a
 * deliberate edit and is therefore preserved as custom.
 */
export function inferredHydrationTargetMode(
  stored: HydrationTargetMode | null | undefined,
  targetML: number | null | undefined,
): HydrationTargetMode {
  if (stored === 'automatic' || stored === 'custom') return stored
  return targetML != null && Math.round(targetML) !== LEGACY_HYDRATION_TARGET_ML
    ? 'custom'
    : 'automatic'
}

/**
 * A conservative total-water estimate, not a diagnosis or a claim to know
 * sweat loss. Body size is anchored to the observed 35.5 mL/kg adult median
 * and bounded by EFSA/National Academies sex-specific adequate-intake values.
 * Exercise uses a low 0.42 L/hour allowance; late-day calories or steps only
 * select a small capped buffer and are never converted into presumed sweat.
 */
export function resolveHydrationTarget(input: HydrationTargetInput): HydrationTargetResolution {
  const mode = inferredHydrationTargetMode(input.mode, input.customTargetML)
  if (mode === 'custom') {
    const exact = clamp(
      Number.isFinite(input.customTargetML) ? Math.round(input.customTargetML!) : LEGACY_HYDRATION_TARGET_ML,
      1_000,
      6_000,
    )
    return {
      mode,
      targetML: exact,
      baselineML: exact,
      exerciseAdjustmentML: 0,
      wearableAdjustmentML: 0,
    }
  }

  const isFemale = input.sex === 'female'
  const populationLowerML = isFemale ? 2_000 : 2_500
  const populationUpperML = isFemale ? 2_700 : 3_700
  const fallbackWeightKG = isFemale ? 66 : 87
  const weightKG = Number.isFinite(input.weightKg) && input.weightKg > 0
    ? input.weightKg
    : fallbackWeightKG
  const baselineML = roundedTo50ML(clamp(weightKG * 35.5, populationLowerML, populationUpperML))

  const plannedMinutes = Number.isFinite(input.plannedExerciseMinutes)
    ? Math.max(0, input.plannedExerciseMinutes!)
    : 0
  const recordedMinutes = Number.isFinite(input.recordedExerciseMinutes)
    ? Math.max(0, input.recordedExerciseMinutes!)
    : 0
  const exerciseMinutes = Math.min(120, Math.max(plannedMinutes, recordedMinutes))
  const exerciseAdjustmentML = Math.min(750, roundedTo50ML(exerciseMinutes * 7))

  const relation = input.dateRelation ?? 'today'
  const hour = Number.isFinite(input.localHour) ? clamp(Math.floor(input.localHour!), 0, 23) : 0
  const lateEnough = relation === 'past' || (relation === 'today' && hour >= 15)
  const activeCalories = Number.isFinite(input.activeCalories) ? Math.max(0, input.activeCalories!) : 0
  const caloriesPerKG = activeCalories / Math.max(1, weightKG)
  const steps = Number.isFinite(input.steps) ? Math.max(0, input.steps!) : 0
  const calorieAdjustment = caloriesPerKG >= 10 ? 200 : caloriesPerKG >= 6 ? 100 : 0
  const stepAdjustment = steps >= 15_000 ? 200 : steps >= 10_000 ? 100 : 0
  const requestedWearableAdjustment = lateEnough ? Math.max(calorieAdjustment, stepAdjustment) : 0
  const wearableAdjustmentML = Math.min(requestedWearableAdjustment, Math.max(0, 750 - exerciseAdjustmentML))

  return {
    mode,
    targetML: baselineML + exerciseAdjustmentML + wearableAdjustmentML,
    baselineML,
    exerciseAdjustmentML,
    wearableAdjustmentML,
  }
}
