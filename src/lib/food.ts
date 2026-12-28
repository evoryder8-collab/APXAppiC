import { portionWater } from './hydration.ts'
import type { WaterBasis } from './hydration.ts'
import type { IntroLanguage } from './introLanguage'
import type { SUPABASE_ENUMS } from './supabaseEnums'
import {
  foodSearchTokenMatch,
  normalizeFoodSearchText,
  plainSteakScore,
} from '../../shared/foodSearchRanking.ts'
import {
  foodNutrientEvidence,
  type NutrientEvidenceObservation,
} from './nutrientEvidence.ts'
import { overlayNaturalFoodEvidence } from './naturalFoodEvidence.ts'

export type MealSlot = (typeof SUPABASE_ENUMS.meal_slot)[number]
export type FoodUnit = (typeof SUPABASE_ENUMS.food_unit)[number]
export type NutritionBasis = (typeof SUPABASE_ENUMS.nutrition_basis)[number]
export type PreparationState = (typeof SUPABASE_ENUMS.preparation_state)[number]
export type FoodSource = (typeof SUPABASE_ENUMS.food_source)[number]
export type LoggedMealKind = (typeof SUPABASE_ENUMS.logged_as)[number]
export type MealPresetAdjustmentRole = (typeof SUPABASE_ENUMS.adjustment_role)[number]
export type NutritionConfidence = 'complete' | 'partial' | 'user_entered' | 'provider_verified'
export type FoodLanguage = 'en' | 'de' | 'de-CH' | 'fr' | 'it' | 'es' | 'pt' | 'ro' | 'th' | 'ja'

export interface FoodRecord {
  id: string
  owner_user_id: string | null
  name: string
  names_i18n: Partial<Record<FoodLanguage, string>>
  brand: string | null
  barcode: string | null
  source: FoodSource
  provider_product_id: string | null
  external_image_url: string | null
  package_quantity: string | null
  nutrition_basis: NutritionBasis
  preparation_state: PreparationState
  kcal_100: number | null
  protein_100: number | null
  carbs_100: number | null
  fat_100: number | null
  fibre_100: number | null
  sugar_100: number | null
  saturated_fat_100: number | null
  salt_100: number | null
  water_ml_100: number | null
  water_basis?: WaterBasis | null
  water_source_id?: string | null
  serving_amount: number | null
  serving_unit: FoodUnit | null
  serving_grams_or_ml: number | null
  piece_grams_or_ml: number | null
  provider_updated_at: string | null
  confidence: NutritionConfidence
  search_aliases?: string[] | null
  reference_note?: string | null
  nutrient_evidence?: NutrientEvidenceObservation[]
  created_at: string
  updated_at: string
}

export interface FoodPreference {
  id: string
  user_id: string
  food_id: string
  personal_name: string | null
  aliases: string[]
  favourite: boolean
  usual_amount: number | null
  usual_unit: FoodUnit | null
  usage_count: number
  last_used_at: string | null
  hidden: boolean
  slot_usage: Partial<Record<MealSlot, number>>
  version: number
  updated_at: string
}

export interface PortionNutrition {
  equivalent_amount: number
  kcal: number
  protein_g: number
  carbs_g: number
  fat_g: number
  fibre_g: number | null
  sugar_g: number | null
  saturated_fat_g: number | null
  salt_g: number | null
  water_ml: number | null
}

export interface ComposerFoodItem {
  id: string
  food: FoodRecord
  quantity: number
  unit: FoodUnit
  sort_order: number
  optional: boolean
  locked: boolean
  adjustable: boolean
  minimum_amount: number | null
  maximum_amount: number | null
  step_amount: number | null
  adjustment_role: MealPresetAdjustmentRole
}

export function foodPreferenceUsageUpdates(
  current: FoodPreference[],
  items: ComposerFoodItem[],
  userId: string,
  slot: MealSlot,
  now: string,
  createId: () => string = () => crypto.randomUUID(),
): FoodPreference[] {
  const working = new Map(current.map((preference) => [preference.food_id, preference]))
  const touched = new Set<string>()
  for (const item of items) {
    const previous = working.get(item.food.id)
    working.set(item.food.id, {
      id: previous?.id ?? createId(),
      user_id: userId,
      food_id: item.food.id,
      personal_name: previous?.personal_name ?? null,
      aliases: previous?.aliases ?? [],
      favourite: previous?.favourite ?? false,
      /* "Usual" is the most recently confirmed amount, not the first amount
         ever logged. MealComposer exposes this value beside recent/frequent
         foods and its quick-add action must reproduce the amount the user
         actually saw. */
      usual_amount: item.quantity,
      usual_unit: item.unit,
      usage_count: (previous?.usage_count ?? 0) + 1,
      last_used_at: now,
      hidden: previous?.hidden ?? false,
      slot_usage: { ...(previous?.slot_usage ?? {}), [slot]: (previous?.slot_usage?.[slot] ?? 0) + 1 },
      version: (previous?.version ?? 0) + 1,
      updated_at: now,
    })
    touched.add(item.food.id)
  }
  return [...touched].map((foodId) => working.get(foodId)!)
}

/**
 * A search result is intentionally kept separate from the meal until the user
 * confirms its amount. This prevents a tap on a result from silently logging a
 * 100 g portion and gives the composer one canonical quantity calculation path.
 */
export interface FoodSelectionDraft {
  food: FoodRecord
  quantity: number
  unit: FoodUnit
}

export function availableFoodUnits(food: FoodRecord): FoodUnit[] {
  const basisUnit: FoodUnit = food.nutrition_basis === 'per_100ml' ? 'ml' : 'g'
  return [
    basisUnit,
    ...(food.serving_grams_or_ml != null && food.serving_grams_or_ml > 0 ? ['serving' as const] : []),
    ...(food.piece_grams_or_ml != null && food.piece_grams_or_ml > 0 ? ['piece' as const] : []),
  ]
}

export function beginFoodSelection(
  food: FoodRecord,
  preference?: FoodPreference,
  remembered?: Pick<FoodSelectionDraft, 'quantity' | 'unit'>,
): FoodSelectionDraft {
  const units = availableFoodUnits(food)
  if (
    remembered?.quantity != null
    && remembered.quantity > 0
    && units.includes(remembered.unit)
  ) {
    return { food, quantity: remembered.quantity, unit: remembered.unit }
  }
  if (
    preference?.usual_amount != null
    && preference.usual_amount > 0
    && preference.usual_unit != null
    && units.includes(preference.usual_unit)
  ) {
    return { food, quantity: preference.usual_amount, unit: preference.usual_unit }
  }
  /* Whole-item restaurant products are intentionally authored with a serving
     basis because one complete burger or sandwich is the expected entry. The
     exact equivalent mass remains available for gram-level adjustments. */
  const wholeItemRestaurantReference = /^(?:fsvo-v5\.3:10675|mcdonalds-ch:|burger-king-ch:|kfc-ch:|popeyes-ch:)/i
    .test(food.provider_product_id ?? '')
  // A label that was typed in per serving is eaten in servings.
  if ((wholeItemRestaurantReference || food.owner_user_id != null) && food.serving_unit === 'serving' && units.includes('serving')) {
    return { food, quantity: food.serving_amount ?? 1, unit: 'serving' }
  }
  /* Other new foods start on their measured nutrition-basis unit. A serving
     or piece remains selectable when its equivalent mass is known, while an
     amount the user actually confirmed still wins above. */
  return { food, quantity: 100, unit: units[0] }
}

export function composerItemFromSelection(
  selection: FoodSelectionDraft,
  index: number,
  id: string = crypto.randomUUID(),
): ComposerFoodItem {
  const { food, quantity, unit } = selection
  return {
    id,
    food,
    quantity,
    unit,
    sort_order: index,
    optional: false,
    locked: true,
    adjustable: false,
    minimum_amount: null,
    maximum_amount: null,
    step_amount: unit === 'piece' || unit === 'serving' ? 1 : 5,
    adjustment_role: food.carbs_100 != null && food.protein_100 != null && food.carbs_100 > food.protein_100
      ? 'carb'
      : 'protein',
  }
}

/** A food only this person can see and correct. */
export const isOwnFood = (food: FoodRecord, owner: string | null | undefined): boolean =>
  food.source === 'private' && owner != null && food.owner_user_id === owner

/** The same portion with the numbers of a corrected label. */
export function relabelledItem<Item extends Pick<ComposerFoodItem, 'food' | 'quantity' | 'unit'>>(item: Item, food: FoodRecord): Item {
  const kept = food.nutrition_basis === item.food.nutrition_basis && equivalentAmount(food, item.quantity, item.unit) != null
  // The new label no longer has this unit, so the weight counts.
  return kept ? { ...item, food } : {
    ...item, food, unit: food.nutrition_basis === 'per_100ml' ? 'ml' : 'g',
    quantity: equivalentAmount(item.food, item.quantity, item.unit) ?? item.quantity,
  }
}

export function commitFoodSelection(
  items: ComposerFoodItem[],
  selection: FoodSelectionDraft,
  id?: string,
): ComposerFoodItem[] {
  return [...items, composerItemFromSelection(selection, items.length, id)]
}

export interface LoggedMeal {
  id: string
  user_id: string
  local_date: string
  meal_slot: MealSlot
  display_name: string
  source_preset_id: string | null
  source_planned_meal_id: string | null
  logged_at: string
  client_idempotency_key: string
  logged_as: LoggedMealKind
  total_kcal: number
  total_protein_g: number
  total_carbs_g: number
  total_fat_g: number
  created_at: string
  updated_at: string
}

/* Every nutrition field below is a snapshot. It intentionally duplicates the
   food record so provider refreshes and preset edits cannot rewrite history. */
export interface LoggedFoodEntry {
  id: string
  meal_id: string
  user_id: string
  food_id: string | null
  sort_order: number
  snapshot_name: string
  snapshot_brand: string | null
  snapshot_preparation_state: PreparationState
  snapshot_nutrition_basis: NutritionBasis
  snapshot_kcal_100: number
  snapshot_protein_100: number
  snapshot_carbs_100: number
  snapshot_fat_100: number
  snapshot_fibre_100: number | null
  snapshot_sugar_100: number | null
  snapshot_saturated_fat_100: number | null
  snapshot_salt_100: number | null
  snapshot_water_ml_100: number | null
  snapshot_water_basis?: WaterBasis | null
  snapshot_water_source_id?: string | null
  snapshot_nutrient_evidence?: NutrientEvidenceObservation[]
  quantity: number
  unit: FoodUnit
  equivalent_amount: number
  kcal: number
  protein_g: number
  carbs_g: number
  fat_g: number
  fibre_g: number | null
  sugar_g: number | null
  saturated_fat_g: number | null
  salt_g: number | null
  water_ml: number | null
  created_at: string
}

function loggedFoodSignature(entry: LoggedFoodEntry): string {
  return [
    entry.snapshot_name,
    entry.snapshot_brand ?? '',
    entry.snapshot_preparation_state,
    entry.snapshot_nutrition_basis,
    entry.snapshot_kcal_100,
    entry.snapshot_protein_100,
    entry.snapshot_carbs_100,
    entry.snapshot_fat_100,
  ]
    .join('|')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLocaleLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-|-$/g, '')
    .slice(0, 150)
}

/** Rebuild a repeatable catalogue item from the immutable meal snapshot when
 * its optional food row is absent. This is intentionally a local protocol
 * record so selecting it will materialize a real owner row before the next
 * meal is sent to the server. */
export function foodFromLoggedEntry(entry: LoggedFoodEntry): FoodRecord {
  const signature = loggedFoodSignature(entry) || entry.id
  const massPerUnit = entry.equivalent_amount / (entry.quantity > 0 ? entry.quantity : 1)
  return {
    id: entry.food_id ?? `history:${signature}`,
    owner_user_id: null,
    name: entry.snapshot_name,
    names_i18n: {},
    brand: entry.snapshot_brand,
    barcode: null,
    source: 'apex_cache',
    provider_product_id: `apex-protocol:history:${signature}`,
    external_image_url: null,
    package_quantity: null,
    nutrition_basis: entry.snapshot_nutrition_basis,
    preparation_state: entry.snapshot_preparation_state,
    kcal_100: entry.snapshot_kcal_100,
    protein_100: entry.snapshot_protein_100,
    carbs_100: entry.snapshot_carbs_100,
    fat_100: entry.snapshot_fat_100,
    fibre_100: entry.snapshot_fibre_100,
    sugar_100: entry.snapshot_sugar_100,
    saturated_fat_100: entry.snapshot_saturated_fat_100,
    salt_100: entry.snapshot_salt_100,
    water_ml_100: entry.snapshot_water_ml_100,
    water_basis: entry.snapshot_water_basis ?? 'legacy',
    water_source_id: entry.snapshot_water_source_id ?? null,
    serving_amount: entry.unit === 'serving' ? 1 : null,
    serving_unit: entry.unit === 'serving' ? 'serving' : null,
    serving_grams_or_ml: entry.unit === 'serving' ? massPerUnit : null,
    piece_grams_or_ml: entry.unit === 'piece' ? massPerUnit : null,
    provider_updated_at: entry.created_at,
    confidence: 'complete',
    created_at: entry.created_at,
    updated_at: entry.created_at,
  }
}

/* Always derive the next history from the latest committed collection. This is
   intentionally tiny, but centralising the rule prevents rapid multi-meal
   operations from replacing one another with a stale render snapshot. */
export function addLoggedMealToHistory(
  current: LoggedMeal[],
  meal: LoggedMeal,
  replaceMealId: string | null = null,
): LoggedMeal[] {
  return [meal, ...current.filter((value) => value.id !== replaceMealId && value.id !== meal.id)]
}

export interface MealPreset {
  id: string
  user_id: string
  name: string
  meal_slot: MealSlot
  source_planned_meal_id: string | null
  archived: boolean
  version: number
  created_at: string
  updated_at: string
}

export interface MealPresetItem {
  id: string
  preset_id: string
  user_id: string
  food_id: string
  sort_order: number
  quantity: number
  unit: FoodUnit
  optional: boolean
  locked: boolean
  adjustable: boolean
  minimum_amount: number | null
  maximum_amount: number | null
  step_amount: number | null
  adjustment_role: MealPresetAdjustmentRole
}

export interface MealTotals {
  kcal: number
  protein_g: number
  carbs_g: number
  fat_g: number
}

export interface PlannedNutritionMeal extends MealTotals {
  id: string
  name: string
}

export interface ConsumedMeal extends MealTotals {
  id: string
  name: string
  planned_meal_id: string | null
  source: 'logged' | 'checked_plan'
  logged_meal: LoggedMeal | null
}

export interface AdaptiveContext {
  target: MealTotals
  consumed: MealTotals
  activityLabel: string
  trainingToday: boolean
}

export interface AdaptiveSuggestion {
  item_id: string
  food_name: string
  original_quantity: number
  proposed_quantity: number
  unit: FoodUnit
  delta: MealTotals
  explanation: string
}

export function normalizeFoodSearch(value: string): string {
  return normalizeFoodSearchText(value)
}

const FOOD_SEARCH_PHRASES: Record<'ro' | 'th', Record<string, string>> = {
  ro: {
    'piept de pui': 'chicken breast',
    'piept de pui crud': 'chicken breast raw',
    'piept de pui fiert': 'chicken breast boiled',
    'piept de pui gatit': 'chicken breast cooked',
    'piept de pui la air fryer': 'chicken breast air fryer',
    'cartof': 'potato',
    'cartofi': 'potato',
    'cartof dulce la microunde': 'sweet potato microwaved',
    'cartof dulce copt': 'sweet potato baked',
    'proteina din zer': 'whey protein',
    'izolat proteic din zer': 'whey protein isolate',
    'izolat proteic din cazeina': 'casein protein isolate',
    'orez alb fiert': 'white rice cooked',
    'orez jasmine': 'jasmine rice',
    'orez iasomie': 'jasmine rice',
    'orez jasmine fiert': 'jasmine rice cooked',
    'orez iasomie fiert': 'jasmine rice cooked',
    'orez jasmine uscat': 'jasmine rice dry',
    'orez lipicios': 'thai sticky rice',
    'taitei de orez': 'rice noodles',
    'fidea de orez': 'rice vermicelli',
    'burta de porc prajita': 'crispy fried pork belly',
    'porc prajit crocant': 'crispy fried pork belly',
    'phad kaprao moo sab': 'phad kaprao moo sab',
    'phad kaprao neua sab': 'phad kaprao neua sab',
    'pad kra pao moo sab': 'phad kaprao moo sab',
    'pad kra pao neua sab': 'phad kaprao neua sab',
    'pad thai': 'pad thai',
    'nam tok neua': 'nam tok neua',
    'salata thai cu vita': 'nam tok neua',
    'ou intreg': 'whole egg',
    'ovaz': 'oats',
    'ovaz integral': 'whole grain oats',
    'ovaz integral organic': 'organic whole grain oats',
    'som tam': 'som tam thai green papaya salad',
    'salata de papaya verde': 'green papaya salad',
    'sos de peste': 'fish sauce',
    'avocado crud': 'avocado raw',
    'ou crud': 'egg raw',
    'oua crude': 'eggs raw',
    'ou fiert': 'egg boiled',
    'oua fierte': 'eggs boiled',
    'afine': 'blueberries',
    'afine proaspete': 'fresh blueberries',
    'afine congelate': 'frozen blueberries',
    'capsuna': 'strawberry',
    'capsuni': 'strawberries',
    'capsuni proaspete': 'fresh strawberries',
    'capsuni congelate': 'frozen strawberries',
    'mure': 'blackberries',
    'mure proaspete': 'fresh blackberries',
    'zmeura': 'raspberries',
    'zmeura proaspata': 'fresh raspberries',
    'zmeura congelata': 'frozen raspberries',
    'fructe de padure': 'mixed berries',
    'fructe de padure congelate': 'frozen mixed berries',
    'spanac proaspat': 'fresh spinach',
    'spanac congelat': 'frozen spinach',
    'mazare congelata': 'frozen green peas',
    'seminte de canepa': 'hemp seeds',
    'seminte de canepa decorticate': 'hulled hemp seeds',
    'seminte de in': 'flaxseed',
    'seminte de susan negru': 'black sesame seeds',
    'seminte de dovleac': 'pumpkin seeds',
    'seminte de chia': 'chia seeds',
    'bucati de cacao': 'cacao nibs',
    'fulgi de cocos': 'coconut flakes',
    'somon afumat la cald': 'hot smoked salmon',
    'somon crud': 'raw salmon',
    'file de somon crud': 'raw salmon fillet',
    'inimi de pui': 'chicken hearts',
    'lapte proteic': 'high protein milk',
    'lapte bogat in proteine': 'high protein milk',
    'ayran': 'ayran yogurt drink',
    'bautura de iaurt ayran': 'ayran yogurt drink',
    'bautura cu iaurt ayran': 'ayran yogurt drink',
    'iaurt de baut ayran': 'ayran yogurt drink',
    'cluster dextrin': 'cluster dextrin',
    'ton in suc propriu': 'tuna in own juice',
    'ulei': 'oil',
    'ulei de masline': 'olive oil',
    'ulei masline': 'olive oil',
    'ulei de maslina': 'olive oil',
    'ulei virgin': 'virgin olive oil',
    'ulei extra virgin': 'extra virgin olive oil',
    'ulei extravirgin': 'extra virgin olive oil',
    'ulei de masline extra virgin': 'extra virgin olive oil',
    'ulei de masline extravirgin': 'extra virgin olive oil',
    'ulei de rapita': 'canola oil',
    'ulei de rapita presat la rece': 'cold pressed rapeseed oil',
    'ulei de floarea soarelui': 'sunflower oil',
    'ulei de nuca': 'walnut oil',
    'ulei de seminte de in': 'flaxseed oil',
    'ulei de susan': 'sesame oil',
    'ulei de cocos': 'coconut oil',
    'ulei de avocado': 'avocado oil',
    'ulei din samburi de struguri': 'grapeseed oil',
    'seu de vita': 'beef tallow',
    'untura de porc': 'pork lard',
    'unt clarificat': 'ghee clarified butter',
    'ravioli cu branza': 'cheese ravioli',
    'ravioli cu carne': 'meat ravioli',
    'ravioli cu sos': 'ravioli sauce',
    'omleta': 'omelette',
    'omleta cu branza': 'cheese omelette',
    'oua jumari': 'scrambled eggs',
    'crenvurst in aluat': 'wienerli im teig',
    'carnat in foietaj': 'wienerli im teig',
    'catina': 'sea buckthorn',
    'gem de catina': 'sea buckthorn fruit spread',
    'cafea decofeinizata': 'decaffeinated coffee capsule',
    'capsule cafea decofeinizata': 'decaffeinated coffee capsule',
  },
  th: {
    'อกไก่': 'chicken breast',
    'อกไก่ดิบ': 'chicken breast raw',
    'อกไก่สุก': 'chicken breast cooked',
    'อกไก่ต้ม': 'chicken breast boiled',
    'มันฝรั่ง': 'potato',
    'มันหวานไมโครเวฟ': 'sweet potato microwaved',
    'มันหวานอบ': 'sweet potato baked',
    'เวย์โปรตีน': 'whey protein',
    'เวย์โปรตีนไอโซเลต': 'whey protein isolate',
    'เคซีนโปรตีนไอโซเลต': 'casein protein isolate',
    'ข้าวขาวสุก': 'white rice cooked',
    'ข้าวหอมมะลิ': 'jasmine rice',
    'ข้าวหอมมะลิขาว': 'white jasmine rice',
    'ข้าวหอมมะลิหุงสุก': 'jasmine rice cooked',
    'ข้าวหอมมะลิพร้อมรับประทาน': 'ready to eat jasmine rice',
    'ข้าวกล้องหอมมะลิ': 'brown jasmine rice',
    'ข้าวเหนียว': 'thai sticky rice',
    'ข้าวเหนียวนึ่ง': 'steamed thai sticky rice',
    'เส้นก๋วยเตี๋ยว': 'rice noodles',
    'เส้นก๋วยเตี๋ยวต้ม': 'rice noodles boiled',
    'เส้นหมี่': 'rice vermicelli',
    'เส้นหมี่ข้าว': 'rice vermicelli',
    'หมูกรอบ': 'crispy fried pork belly',
    'แคปหมู': 'kap moo pork cracklings',
    'ไข่ดาว': 'khai dao fried egg',
    'ผัดกะเพราหมูสับ': 'phad kaprao moo sab',
    'ผัดกระเพราหมูสับ': 'phad kaprao moo sab',
    'ผัดกะเพราเนื้อสับ': 'phad kaprao neua sab',
    'ผัดกระเพราเนื้อสับ': 'phad kaprao neua sab',
    'ผัดไทย': 'pad thai',
    'ผัดไทยกุ้ง': 'pad thai shrimp',
    'น้ำตกเนื้อ': 'nam tok neua',
    'ลาบหมู': 'larb moo',
    'ต้มยำกุ้ง': 'tom yum goong',
    'ต้มข่าไก่': 'tom kha gai',
    'ไข่ทั้งฟอง': 'whole egg',
    'ข้าวโอ๊ตออร์แกนิก': 'organic oats',
    'ข้าวโอ๊ตโฮลเกรนออร์แกนิก': 'organic whole grain oats',
    'ส้มตำ': 'som tam thai green papaya salad',
    'ส้มตำไทย': 'som tam thai green papaya salad',
    'น้ำปลา': 'fish sauce',
    'อะโวคาโด': 'avocado',
    'ไข่ดิบ': 'egg raw',
    'ไข่ต้ม': 'egg boiled',
    'บลูเบอร์รี': 'blueberries',
    'บลูเบอร์รี่': 'blueberries',
    'บลูเบอร์รีสด': 'fresh blueberries',
    'บลูเบอร์รี่สด': 'fresh blueberries',
    'บลูเบอร์รีแช่แข็ง': 'frozen blueberries',
    'บลูเบอร์รี่แช่แข็ง': 'frozen blueberries',
    'สตรอว์เบอร์รี': 'strawberries',
    'สตรอว์เบอร์รี่': 'strawberries',
    'สตรอเบอร์รี': 'strawberries',
    'สตรอเบอร์รี่': 'strawberries',
    'สตรอว์เบอร์รีสด': 'fresh strawberries',
    'สตรอว์เบอร์รีแช่แข็ง': 'frozen strawberries',
    'แบล็กเบอร์รี': 'blackberries',
    'แบล็กเบอร์รี่': 'blackberries',
    'ราสป์เบอร์รี': 'raspberries',
    'ราสเบอร์รี': 'raspberries',
    'เบอร์รีรวมแช่แข็ง': 'frozen mixed berries',
    'ผักโขมสด': 'fresh spinach',
    'ผักโขมแช่แข็ง': 'frozen spinach',
    'ถั่วลันเตาแช่แข็ง': 'frozen green peas',
    'เมล็ดกัญชง': 'hemp seeds',
    'เมล็ดแฟลกซ์': 'flaxseed',
    'เมล็ดลินิน': 'flaxseed',
    'งาดำ': 'black sesame seeds',
    'เมล็ดฟักทอง': 'pumpkin seeds',
    'เมล็ดเจีย': 'chia seeds',
    'คาเคานิบส์': 'cacao nibs',
    'เกล็ดมะพร้าว': 'coconut flakes',
    'แซลมอนรมควันร้อน': 'hot smoked salmon',
    'ปลาแซลมอนดิบ': 'raw salmon',
    'แซลมอนดิบ': 'raw salmon',
    'หัวใจไก่': 'chicken hearts',
    'นมโปรตีนสูง': 'high protein milk',
    'ไอรัน': 'ayran yogurt drink',
    'อัยรัน': 'ayran yogurt drink',
    'อายรัน': 'ayran yogurt drink',
    'เครื่องดื่มโยเกิร์ตไอรัน': 'ayran yogurt drink',
    'คลัสเตอร์เดกซ์ทริน': 'cluster dextrin',
    'ทูน่าในน้ำแร่': 'tuna in own juice',
    'น้ำมัน': 'oil',
    'น้ำมันมะกอก': 'olive oil',
    'น้ำมันมะกอกบริสุทธิ์พิเศษ': 'extra virgin olive oil',
    'น้ำมันมะกอกเอ็กซ์ตร้าเวอร์จิ้น': 'extra virgin olive oil',
    'อีวีโอโอ': 'evoo',
    'น้ำมันคาโนลา': 'canola oil',
    'น้ำมันดอกทานตะวัน': 'sunflower oil',
    'น้ำมันวอลนัต': 'walnut oil',
    'น้ำมันเมล็ดแฟลกซ์': 'flaxseed oil',
    'น้ำมันงา': 'sesame oil',
    'น้ำมันมะพร้าว': 'coconut oil',
    'น้ำมันอะโวคาโด': 'avocado oil',
    'น้ำมันเมล็ดองุ่น': 'grapeseed oil',
    'ไขมันวัวเจียว': 'beef tallow',
    'มันหมู': 'pork lard',
    'กี': 'ghee clarified butter',
  },
}

const FOOD_SEARCH_TOKENS: Record<'ro' | 'th', Record<string, string>> = {
  ro: {
    piept: 'breast', pui: 'chicken', curcan: 'turkey', vita: 'beef', porc: 'pork', peste: 'fish',
    somon: 'salmon', ton: 'tuna', ou: 'egg', oua: 'eggs', cartof: 'potato', dulce: 'sweet',
    orez: 'rice', jasmine: 'jasmine', iasomie: 'jasmine', taitei: 'noodles', fidea: 'vermicelli',
    lipicios: 'sticky', burta: 'belly', crocant: 'crispy',
    ovaz: 'oats', iaurt: 'yogurt', ayran: 'ayran', bautura: 'drink', branza: 'cheese', lapte: 'milk', mar: 'apple',
    banana: 'banana', broccoli: 'broccoli', crud: 'raw', cruda: 'raw', crude: 'raw', gatit: 'cooked',
    gatita: 'cooked', fiert: 'boiled', fiarta: 'boiled', copt: 'baked', coapta: 'baked',
    microunde: 'microwaved', gratar: 'grilled', prajit: 'fried', prajita: 'fried', abur: 'steamed',
    proteina: 'protein', proteic: 'protein', zer: 'whey', cazeina: 'casein', izolat: 'isolate',
    integral: 'whole grain', organic: 'organic', sos: 'sauce', avocado: 'avocado',
    afine: 'blueberries', capsuna: 'strawberry', capsuni: 'strawberries', mure: 'blackberries',
    zmeura: 'raspberries', fructe: 'fruit', padure: 'berries', kiwi: 'kiwi',
    portocala: 'orange', mango: 'mango', ananas: 'pineapple', papaya: 'papaya',
    struguri: 'grapes', pepene: 'watermelon', para: 'pear',
    spanac: 'spinach', mazare: 'peas', proaspat: 'fresh', proaspata: 'fresh', proaspete: 'fresh',
    congelat: 'frozen', congelata: 'frozen', congelate: 'frozen', suc: 'juice', propriu: 'own',
    seminte: 'seeds', canepa: 'hemp', susan: 'sesame', negru: 'black', dovleac: 'pumpkin',
    chia: 'chia', cacao: 'cacao', cocos: 'coconut', rosii: 'tomatoes', rosie: 'tomato', ceapa: 'onion',
    afumat: 'smoked', pangasius: 'pangasius', inimi: 'hearts',
    castravete: 'cucumber', morcov: 'carrot', ardei: 'pepper', dovlecel: 'zucchini',
    conopida: 'cauliflower', fasole: 'beans', migdale: 'almonds',
    cluster: 'cluster', dextrin: 'dextrin',
    ulei: 'oil', masline: 'olive', virgin: 'virgin', extravirgin: 'extra virgin',
    rapita: 'canola', floarea: 'sunflower', soarelui: 'sunflower', nuca: 'walnut',
    samburi: 'seeds', seu: 'tallow', untura: 'lard', clarificat: 'clarified',
    de: '', din: '', la: '',
  },
  th: {
    อกไก่: 'chicken breast', ไก่: 'chicken', ไก่งวง: 'turkey', เนื้อวัว: 'beef', หมู: 'pork', ปลา: 'fish',
    แซลมอน: 'salmon', ทูน่า: 'tuna', ไข่: 'egg', มันหวาน: 'sweet potato', มันฝรั่ง: 'potato',
    ข้าว: 'rice', ข้าวหอมมะลิ: 'jasmine rice', ข้าวกล้องหอมมะลิ: 'brown jasmine rice',
    ข้าวเหนียว: 'sticky rice', เส้นก๋วยเตี๋ยว: 'rice noodles', เส้นหมี่: 'rice vermicelli',
    หมูกรอบ: 'crispy fried pork belly', แคปหมู: 'kap moo pork cracklings',
    ผัดกะเพรา: 'phad kaprao', ผัดกระเพรา: 'phad kaprao', ไข่ดาว: 'khai dao fried egg',
    ข้าวโอ๊ต: 'oats', โยเกิร์ต: 'yogurt', ไอรัน: 'ayran', อัยรัน: 'ayran', อายรัน: 'ayran', ชีส: 'cheese', นม: 'milk',
    ดิบ: 'raw', สุก: 'cooked', ต้ม: 'boiled', อบ: 'baked', ไมโครเวฟ: 'microwaved',
    ย่าง: 'grilled', ทอด: 'fried', นึ่ง: 'steamed',
    เวย์: 'whey', โปรตีน: 'protein', เคซีน: 'casein', ไอโซเลต: 'isolate',
    ส้มตำ: 'som tam', น้ำปลา: 'fish sauce', อะโวคาโด: 'avocado', ไข่ดิบ: 'egg raw', ไข่ต้ม: 'egg boiled',
    บลูเบอร์รี: 'blueberries', บลูเบอร์รี่: 'blueberries', สตรอว์เบอร์รี: 'strawberries',
    สตรอว์เบอร์รี่: 'strawberries', สตรอเบอร์รี: 'strawberries', สตรอเบอร์รี่: 'strawberries',
    แบล็กเบอร์รี: 'blackberries', แบล็กเบอร์รี่: 'blackberries', ราสป์เบอร์รี: 'raspberries', ราสเบอร์รี: 'raspberries',
    เบอร์รี: 'berries', ผักโขม: 'spinach', ถั่วลันเตา: 'green peas', สด: 'fresh', แช่แข็ง: 'frozen',
    กีวี: 'kiwi', กล้วย: 'banana', แอปเปิล: 'apple', ส้ม: 'orange', มะม่วง: 'mango', สับปะรด: 'pineapple',
    มะละกอ: 'papaya', องุ่น: 'grapes', แตงโม: 'watermelon', ลูกแพร์: 'pear', เมล็ด: 'seeds',
    เมล็ดกัญชง: 'hemp seeds', เมล็ดแฟลกซ์: 'flaxseed', เมล็ดลินิน: 'flaxseed', งาดำ: 'black sesame',
    เมล็ดฟักทอง: 'pumpkin seeds', เมล็ดเจีย: 'chia seeds', คาเคานิบส์: 'cacao nibs',
    มะพร้าว: 'coconut', มะเขือเทศ: 'tomato', ต้นหอม: 'green onion', หัวใจไก่: 'chicken hearts',
    แตงกวา: 'cucumber', แครอท: 'carrot', พริกหวาน: 'bell pepper', ซูกินี: 'zucchini',
    ดอกกะหล่ำ: 'cauliflower', ถั่วแขก: 'green beans', อัลมอนด์: 'almonds',
    คลัสเตอร์เดกซ์ทริน: 'cluster dextrin',
    น้ำมัน: 'oil', น้ำมันมะกอก: 'olive oil', อีวีโอโอ: 'evoo',
    น้ำมันคาโนลา: 'canola oil', น้ำมันดอกทานตะวัน: 'sunflower oil', น้ำมันวอลนัต: 'walnut oil',
    น้ำมันเมล็ดแฟลกซ์: 'flaxseed oil', น้ำมันงา: 'sesame oil', น้ำมันมะพร้าว: 'coconut oil',
    น้ำมันอะโวคาโด: 'avocado oil', น้ำมันเมล็ดองุ่น: 'grapeseed oil',
    ไขมันวัวเจียว: 'beef tallow', มันหมู: 'pork lard', กี: 'ghee',
  },
}

export function expandFoodSearchQueries(query: string, language: IntroLanguage): string[] {
  const original = query.trim()
  if (!original) return []
  const normalized = normalizeFoodSearch(original)
  const languageOrder: Array<'ro' | 'th'> = language === 'th' ? ['th', 'ro'] : ['ro', 'th']
  const expansions = languageOrder.flatMap((candidateLanguage) => {
    const phrase = FOOD_SEARCH_PHRASES[candidateLanguage][normalized]
    const tokenMap = FOOD_SEARCH_TOKENS[candidateLanguage]
    const tokenTranslation = normalized
      .split(' ')
      .map((token) => tokenMap[token] ?? token)
      .filter(Boolean)
      .join(' ')
      .trim()
    return [phrase, tokenTranslation]
  })
  return [...new Set([original, ...expansions].filter((value): value is string => Boolean(value)))]
}

const CANONICAL_PROVIDER_NAMES: Record<string, Partial<Record<'en' | 'de' | 'fr' | 'it' | 'ro' | 'th', string>>> = {
  'apex-protocol:generic:pad-kra-pao-moo-sab-no-rice-egg': {
    en: 'Pad Kaprao Moo Sab, minced pork, no rice or egg, recipe reference',
    de: 'Pad Kaprao Moo Sab mit Schweinehack, ohne Reis oder Ei, Rezeptreferenz',
    fr: 'Pad Kaprao Moo Sab au porc haché, sans riz ni œuf, référence',
    it: 'Pad Kaprao Moo Sab con maiale macinato, senza riso o uovo, riferimento',
    ro: 'Pad Kaprao Moo Sab cu porc tocat, fără orez sau ou, reper de rețetă',
    th: 'ผัดกะเพราหมูสับ ไม่รวมข้าวหรือไข่ สูตรอ้างอิง',
  },
  'apex-protocol:generic:pad-kra-pao-neua-sab-no-rice-egg': {
    en: 'Pad Kaprao Neua Sab, minced beef, no rice or egg, recipe reference',
    de: 'Pad Kaprao Neua Sab mit Rinderhack, ohne Reis oder Ei, Rezeptreferenz',
    fr: 'Pad Kaprao Neua Sab au bœuf haché, sans riz ni œuf, référence',
    it: 'Pad Kaprao Neua Sab con manzo macinato, senza riso o uovo, riferimento',
    ro: 'Pad Kaprao Neua Sab cu vită tocată, fără orez sau ou, reper de rețetă',
    th: 'ผัดกะเพราเนื้อสับ ไม่รวมข้าวหรือไข่ สูตรอ้างอิง',
  },
}

/** Provider identity wins over a stale materialized display label. This lets
 * existing private rows adopt corrected canonical names immediately without
 * deleting history or breaking their foreign-key identity. */
export function displayFoodName(food: FoodRecord, language: IntroLanguage): string {
  const canonical = food.provider_product_id ? CANONICAL_PROVIDER_NAMES[food.provider_product_id] : undefined
  return canonical?.[language] || canonical?.en || food.names_i18n[language] || food.name
}

export function isPlannedPrescriptionFood(food: FoodRecord): boolean {
  return food.provider_product_id?.startsWith('apex-plan:') === true
    || food.brand === 'APEX plan'
    || food.name.toLocaleLowerCase().includes('planned prescription')
}

/**
 * Provider and bundled-catalog results cannot assume that a matching shared
 * row exists in every deployed database. Copy them into the signed-in
 * owner's table before a logged entry points at them, preserving the server
 * foreign-key contract across new and older deployments.
 */
export function foodNeedsPrivateMaterialization(food: FoodRecord): boolean {
  return !food.owner_user_id && (
    food.id.startsWith('off:')
    || food.provider_product_id?.startsWith('apex-curated:') === true
    || food.provider_product_id?.startsWith('apex-protocol:') === true
  )
}

/** The ids that rows of the food table can have. A browser may still hold rows of a search result (`off:...`),
    and one such id would make the server refuse the whole request. */
export function savedFoodIds(rows: { food_id?: unknown }[]): string[] {
  return [...new Set(rows.map((row) => row.food_id).filter((id): id is string => (
    typeof id === 'string' && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(id)
  )))]
}

export function parseDecimalInput(value: string | number): number | null {
  if (typeof value === 'number') return Number.isFinite(value) ? value : null
  let normalized = value.trim().replace(/[\s']/g, '')
  if (!normalized) return null
  if (normalized.includes(',') && normalized.includes('.')) {
    normalized = normalized.lastIndexOf(',') > normalized.lastIndexOf('.')
      ? normalized.replace(/\./g, '').replace(',', '.')
      : normalized.replace(/,/g, '')
  } else {
    normalized = normalized.replace(',', '.')
  }
  const parsed = Number(normalized)
  return Number.isFinite(parsed) ? parsed : null
}

export function isFoodNutritionComplete(food: FoodRecord): boolean {
  return [food.kcal_100, food.protein_100, food.carbs_100, food.fat_100]
    .every((value) => value != null && Number.isFinite(value) && value >= 0)
}

export function equivalentAmount(food: FoodRecord, quantity: number, unit: FoodUnit): number | null {
  if (!Number.isFinite(quantity) || quantity <= 0) return null
  if (unit === 'g') return food.nutrition_basis === 'per_100g' ? quantity : null
  if (unit === 'ml') return food.nutrition_basis === 'per_100ml' ? quantity : null
  if (unit === 'serving') {
    return food.serving_grams_or_ml == null ? null : quantity * food.serving_grams_or_ml
  }
  return food.piece_grams_or_ml == null ? null : quantity * food.piece_grams_or_ml
}

function scaled(value: number | null, factor: number): number | null {
  return value == null ? null : Math.round(value * factor * 100) / 100
}

export function calculatePortion(food: FoodRecord, quantity: number, unit: FoodUnit): PortionNutrition | null {
  if (!isFoodNutritionComplete(food)) return null
  const equivalent = equivalentAmount(food, quantity, unit)
  if (equivalent == null) return null
  const factor = equivalent / 100
  return {
    equivalent_amount: Math.round(equivalent * 100) / 100,
    kcal: Math.round((food.kcal_100 ?? 0) * factor),
    protein_g: Math.round((food.protein_100 ?? 0) * factor * 10) / 10,
    carbs_g: Math.round((food.carbs_100 ?? 0) * factor * 10) / 10,
    fat_g: Math.round((food.fat_100 ?? 0) * factor * 10) / 10,
    fibre_g: scaled(food.fibre_100, factor),
    sugar_g: scaled(food.sugar_100, factor),
    saturated_fat_g: scaled(food.saturated_fat_100, factor),
    salt_g: scaled(food.salt_100, factor),
    water_ml: portionWater(food.water_ml_100, equivalent),
  }
}

export function mealTotals(items: ComposerFoodItem[]): MealTotals {
  return items.reduce<MealTotals>((total, item) => {
    const portion = calculatePortion(item.food, item.quantity, item.unit)
    if (!portion) return total
    return {
      kcal: total.kcal + portion.kcal,
      protein_g: Math.round((total.protein_g + portion.protein_g) * 10) / 10,
      carbs_g: Math.round((total.carbs_g + portion.carbs_g) * 10) / 10,
      fat_g: Math.round((total.fat_g + portion.fat_g) * 10) / 10,
    }
  }, { kcal: 0, protein_g: 0, carbs_g: 0, fat_g: 0 })
}

export function snapshotEntry(
  item: ComposerFoodItem,
  userId: string,
  mealId: string,
  now = new Date().toISOString(),
): LoggedFoodEntry | null {
  const portion = calculatePortion(item.food, item.quantity, item.unit)
  if (!portion || !isFoodNutritionComplete(item.food)) return null
  return {
    id: crypto.randomUUID(),
    meal_id: mealId,
    user_id: userId,
    food_id: item.food.id,
    sort_order: item.sort_order,
    snapshot_name: item.food.name,
    snapshot_brand: item.food.brand,
    snapshot_preparation_state: item.food.preparation_state,
    snapshot_nutrition_basis: item.food.nutrition_basis,
    snapshot_kcal_100: item.food.kcal_100 ?? 0,
    snapshot_protein_100: item.food.protein_100 ?? 0,
    snapshot_carbs_100: item.food.carbs_100 ?? 0,
    snapshot_fat_100: item.food.fat_100 ?? 0,
    snapshot_fibre_100: item.food.fibre_100,
    snapshot_sugar_100: item.food.sugar_100,
    snapshot_saturated_fat_100: item.food.saturated_fat_100,
    snapshot_salt_100: item.food.salt_100,
    snapshot_water_ml_100: item.food.water_ml_100,
    snapshot_water_basis: item.food.water_basis ?? 'unknown',
    snapshot_water_source_id: item.food.water_source_id ?? null,
    snapshot_nutrient_evidence: foodNutrientEvidenceSnapshot(item.food),
    quantity: item.quantity,
    unit: item.unit,
    ...portion,
    created_at: now,
  }
}

function foodNutrientEvidenceSnapshot(food: FoodRecord): NutrientEvidenceObservation[] {
  return foodNutrientEvidence(food).map((row) => ({ ...row }))
}

function preferenceFor(foodId: string, preferences: FoodPreference[]): FoodPreference | undefined {
  return preferences.find((preference) => preference.food_id === foodId)
}

const FOOD_CATALOG_ALIASES: Record<string, string[]> = {
  'apex-curated:sportyfeel-clear-whey-peach-iced-tea-label': [
    'sportyfeel clear whey', 'sporty feel clear whey', 'lidl clear whey',
    'eistee pfirsich', 'eistee pfirsich geschmack', 'clear whey pfirsich',
    'peach iced tea whey', 'peach tea clear whey',
  ],
  'apex-curated:swiss-fsvo-v7.1:1572': [
    'kebab', 'kebap', 'kebal', 'kebah', 'doner', 'döner', 'doner kebab', 'döner kebab',
    'shawarma', 'shaorma', 'shoarma', 'dürüm', 'durum', 'kebab im fladenbrot',
    'kebab in flatbread', 'kebab pita', 'เคบับ',
  ],
  'apex-protocol:generic:jasmine-rice-white-dry': [
    'jasmine rice', 'jasmine rice dry', 'uncooked jasmine rice', 'thai fragrant rice',
    'jasmin rice', 'jasminreis', 'orez jasmine', 'orez iasomie', 'orez jasmine uscat',
    'ข้าวหอมมะลิ', 'ข้าวหอมมะลิขาว', 'ข้าวสารหอมมะลิ',
  ],
  'apex-protocol:generic:jasmine-rice-brown-dry': [
    'brown jasmine rice', 'whole grain jasmine rice', 'orez jasmine integral',
    'orez iasomie integral', 'ข้าวกล้องหอมมะลิ',
  ],
  'apex-protocol:generic:jasmine-rice-cooked-ratio-1-1-5': [
    'jasmine rice cooked', 'boiled jasmine rice', 'cooked jasmin rice', 'orez jasmine fiert',
    'orez iasomie fiert', 'ข้าวหอมมะลิหุงสุก', 'ข้าวสวยหอมมะลิ',
  ],
  'apex-protocol:generic:jasmine-rice-cooked-ratio-1-2': [
    'jasmine rice cooked', 'boiled jasmine rice', 'cooked jasmin rice', 'orez jasmine fiert',
    'orez iasomie fiert', 'ข้าวหอมมะลิหุงสุก', 'ข้าวสวยหอมมะลิ',
  ],
  'apex-protocol:generic:jasmine-rice-cooked-ratio-1-2-5': [
    'jasmine rice cooked', 'boiled jasmine rice', 'cooked jasmin rice', 'orez jasmine fiert',
    'orez iasomie fiert', 'ข้าวหอมมะลิหุงสุก', 'ข้าวสวยหอมมะลิ',
  ],
  'apex-protocol:generic:jasmine-rice-ready-to-eat': [
    'ready to eat jasmine rice', 'instant jasmine rice', 'microwave jasmine rice',
    '7 eleven jasmine rice', '7-eleven jasmine rice', 'orez jasmine gata de consum',
    'ข้าวหอมมะลิพร้อมรับประทาน', 'ข้าวหอมมะลิไมโครเวฟ', 'ข้าวเซเว่น',
  ],
  'apex-protocol:generic:sticky-rice-white-dry': [
    'thai sticky rice', 'glutinous rice dry', 'orez lipicios', 'ข้าวเหนียว', 'ข้าวเหนียวขาว',
  ],
  'apex-protocol:generic:sticky-rice-white-steamed': [
    'thai sticky rice cooked', 'steamed sticky rice', 'orez lipicios gatit', 'ข้าวเหนียวนึ่ง',
  ],
  'apex-protocol:generic:rice-noodles-dry': [
    'rice noodles', 'rice noodle dry', 'thai rice noodles', 'taitei de orez', 'tăiței de orez',
    'เส้นก๋วยเตี๋ยว', 'ก๋วยเตี๋ยวเส้นแห้ง',
  ],
  'apex-protocol:generic:rice-noodles-boiled': [
    'rice noodles cooked', 'rice noodles boiled', 'taitei de orez fierti', 'tăiței de orez fierți',
    'เส้นก๋วยเตี๋ยวต้ม', 'เส้นก๋วยเตี๋ยวลวก',
  ],
  'apex-protocol:generic:rice-vermicelli-dry': [
    'rice vermicelli', 'rice vermicelli dry', 'fidea de orez', 'เส้นหมี่', 'เส้นหมี่ข้าว',
  ],
  'apex-protocol:generic:rice-vermicelli-cooked': [
    'rice vermicelli cooked', 'fidea de orez fiarta', 'fidea de orez fiartă', 'เส้นหมี่ลวก',
  ],
  'apex-protocol:generic:crispy-fried-pork-belly-recipe': [
    'fried pork belly', 'crispy pork belly', 'thai crispy pork', 'moo krob',
    'burta de porc prajita', 'burtă de porc prăjită', 'porc prajit crocant', 'หมูกรอบ',
  ],
  'apex-protocol:generic:pad-kra-pao-moo-sab-no-rice-egg': [
    'pad kaprao moo sab', 'phad kaprao moo sab', 'phad kaphrao moo sab',
    'pad kra pao moo sab', 'pad krapow moo sab', 'phad kra pao moo sab',
    'thai basil minced pork', 'ผัดกะเพราหมูสับ', 'ผัดกระเพราหมูสับ', 'กะเพราหมูสับ',
  ],
  'apex-protocol:generic:pad-kra-pao-neua-sab-no-rice-egg': [
    'pad kaprao neua sab', 'phad kaprao neua sab', 'phad kaphrao neua sab',
    'pad kra pao neua sab', 'pad krapow nua sab', 'phad kra pao neua sab',
    'thai basil minced beef', 'ผัดกะเพราเนื้อสับ', 'ผัดกระเพราเนื้อสับ', 'กะเพราเนื้อสับ',
  ],
  'apex-protocol:generic:pad-thai-shrimp-recipe': [
    'pad thai', 'phad thai', 'pad thai shrimp', 'ผัดไทย', 'ผัดไทยกุ้ง',
  ],
  'apex-protocol:generic:nam-tok-neua-recipe': [
    'nam tok neua', 'nam tok nua', 'thai beef salad', 'salata thai cu vita', 'น้ำตกเนื้อ',
  ],
  'apex-protocol:generic:larb-moo-recipe': ['larb moo', 'laap moo', 'thai minced pork salad', 'ลาบหมู'],
  'apex-protocol:generic:tom-yum-goong-recipe': ['tom yum goong', 'tom yam kung', 'thai shrimp soup', 'ต้มยำกุ้ง'],
  'apex-protocol:generic:tom-kha-gai-recipe': ['tom kha gai', 'thai coconut chicken soup', 'ต้มข่าไก่'],
  'apex-protocol:generic:massaman-curry-beef-no-rice': [
    'massaman curry beef', 'masaman curry beef', 'thai massaman beef', 'แกงมัสมั่นเนื้อ',
  ],
  'apex-protocol:generic:massaman-curry-chicken-no-rice': [
    'massaman curry chicken', 'masaman curry chicken', 'thai massaman chicken', 'แกงมัสมั่นไก่',
  ],
  'apex-protocol:generic:koh-moo-yang-grilled-pork-neck': [
    'koh moo yang', 'kor moo yang', 'kho moo yang', 'kaw moo yang',
    'thai grilled pork neck', 'grilled pork neck', 'ceafa de porc la gratar',
    'ceafă de porc la grătar', 'คอหมูย่าง',
  ],
  'apex-protocol:generic:kap-moo-thai-pork-cracklings': [
    'kap moo', 'khaep mu', 'kaep moo', 'thai pork cracklings', 'thai pork rinds',
    'pork cracklings', 'pork rinds', 'แคปหมู',
  ],
  'apex-protocol:generic:khai-dao-thai-fried-egg': [
    'khai dao', 'kai dao', 'thai fried egg', 'fried egg thai style', 'fried egg', 'ไข่ดาว',
  ],
  'apex-protocol:generic:ravioli-cheese-cooked': ['ravioli', 'cheese ravioli', 'ravioli cu branza', 'ravioli cu brânză', 'käse ravioli', 'ราวิโอลีชีส'],
  'apex-protocol:generic:ravioli-meat-cooked': ['ravioli', 'meat ravioli', 'ravioli cu carne', 'fleisch ravioli', 'ราวิโอลีเนื้อ'],
  'apex-protocol:generic:ravioli-tomato-sauce': ['ravioli with sauce', 'ravioli tomato sauce', 'ravioli cu sos', 'ravioli cu sos de rosii', 'ravioli mit tomatensauce'],
  'apex-protocol:generic:ravioli-cream-sauce': ['ravioli with sauce', 'ravioli cream sauce', 'ravioli cu sos de smantana', 'ravioli mit rahmsauce'],
  'apex-protocol:generic:omelette-plain': ['omelette', 'omelet', 'omleta', 'omletă', 'omelett', 'ไข่เจียว'],
  'apex-protocol:generic:omelette-cheese': ['cheese omelette', 'omleta cu branza', 'omletă cu brânză', 'käseomelett', 'ไข่เจียวชีส'],
  'apex-protocol:generic:scrambled-eggs-plain': ['scrambled egg', 'scrambled eggs', 'oua jumari', 'ouă jumări', 'ruhrei', 'rührei', 'ไข่คน'],
  'apex-protocol:generic:scrambled-eggs-butter': ['scrambled eggs butter', 'oua jumari cu unt', 'ouă jumări cu unt', 'rührei mit butter'],
  'apex-protocol:generic:wienerli-im-teig': ['wienerli im teig', 'weinerli am teig', 'weinerli im teig', 'sausage roll', 'crenvurst in aluat', 'cârnat în foietaj', 'würstchen im teig'],
  'apex-protocol:generic:sea-buckthorn-fruit-spread': ['sanddornzubereitung', 'sanddorn', 'sea buckthorn jam', 'sea buckthorn spread', 'catina', 'cătină', 'gem de catina', 'migros sanddorn'],
  'apex-protocol:generic:espresso-decaffeinato-capsule-brewed': ['migros decaf coffee capsule', 'cafe royal espresso decaffeinato', 'espresso decaf capsule', 'capsula cafea decofeinizata'],
  'apex-protocol:generic:lungo-decaffeinato-capsule-brewed': ['migros decaf coffee capsule', 'cafe royal lungo decaffeinato', 'lungo decaf capsule', 'capsula cafea decofeinizata'],
  'apex-curated:ayran-yogurt-drink-reference': [
    'ayran', 'ayran yoghurt drink', 'ayran yogurt drink', 'turkish yoghurt drink', 'turkish yogurt drink',
    'bautura de iaurt ayran', 'băutură de iaurt ayran', 'iaurt de baut ayran', 'iaurt de băut ayran',
    'ไอรัน', 'อัยรัน', 'อายรัน', 'เครื่องดื่มโยเกิร์ตไอรัน',
  ],
  'apex-curated:lidl-milbona-ayran-cup-reference': [
    'milbona ayran', 'milbona ayran cup', 'lidl ayran', 'lidl milbona ayran', 'ayran lidl',
    'ayran milbona pahar', 'ayran milbona', 'ไอรัน milbona', 'ไอรัน lidl',
  ],
  'apex-curated:aldi-milsani-ayran-cup-reference': [
    'milsani ayran', 'milsani ayran cup', 'aldi ayran', 'aldi milsani ayran', 'ayran aldi',
    'ayran milsani pahar', 'ayran milsani', 'ไอรัน milsani', 'ไอรัน aldi',
  ],
  'apex-curated:rewe-bio-ayran-cup-label': [
    'rewe bio ayran', 'rewe ayran', 'rewe ayran cup', 'ayran rewe', 'bio ayran',
    'ayran bio rewe pahar', 'ไอรัน rewe', 'ไอรันออร์แกนิก',
  ],
  'apex-curated:lee-sport-cfm-whey-neutral': [
    'lee sport cfm whey', 'leesport cfm whey', 'lee-sport cfm whey', 'unflavoured cfm whey',
    'proteina lee sport', 'โปรตีน lee sport',
  ],
  'apex-curated:lee-sport-whey-isolate-neutral': [
    'lee sport whey isolate', 'leesport whey isolate', 'lee-sport whey isolate',
    'lee sport unflavoured whey isolate', 'whey isolate neutral', 'whey isolate unflavored',
    'izolat proteic lee sport fara aroma', 'izolat proteic lee sport fără aromă',
    'เวย์ไอโซเลต lee sport รสธรรมชาติ',
  ],
  'apex-curated:lee-sport-casein-isolate-neutral': [
    'lee sport casein isolate', 'leesport casein isolate', 'lee-sport casein isolate',
    'casein isolate neutral', 'casein isolate unflavoured', 'cazeina izolata lee sport',
    'เคซีนไอโซเลต lee sport รสธรรมชาติ',
  ],
  'apex-curated:usda-fdc-173904': [
    'oats', 'organic oats', 'whole grain oats', 'organic whole grain oats',
    'ovaz', 'ovăz', 'ovaz integral', 'ovăz integral', 'ovaz integral organic', 'ovăz integral organic',
    'ข้าวโอ๊ต', 'ข้าวโอ๊ตออร์แกนิก', 'ข้าวโอ๊ตโฮลเกรนออร์แกนิก',
  ],
  'apex-curated:som-tam-thai-reference': [
    'som tam', 'som tam thai', 'green papaya salad', 'salata de papaya verde', 'salată de papaya verde', 'ส้มตำ', 'ส้มตำไทย',
  ],
  'apex-curated:usda-fdc-2706457': ['fish sauce', 'sos de peste', 'sos de pește', 'น้ำปลา'],
  'apex-curated:usda-fdc-171705': ['avocado', 'avocado raw', 'avocado crud', 'อะโวคาโด', 'อะโวคาโดดิบ'],
  'apex-curated:usda-fdc-171287': ['raw egg', 'whole egg raw', 'egg raw', 'ou crud', 'oua crude', 'ouă crude', 'ไข่ดิบ', 'ไข่ไก่ดิบ'],
  'apex-curated:usda-fdc-173424': ['boiled egg', 'hard boiled egg', 'whole egg boiled', 'ou fiert', 'oua fierte', 'ouă fierte', 'ไข่ต้ม', 'ไข่ต้มสุก'],
  'apex-curated:lidl-nixe-tuna-own-juice-label': [
    'nixe tuna', 'nixe thunfischfilets', 'tuna in own juice', 'ton in suc propriu', 'ton nixe',
    'ทูน่าในน้ำแร่', 'ทูน่า nixe', 'lidl tuna', 'lidl ton',
  ],
  'apex-curated:swiss-retail-blueberries-fresh-reference': [
    'blueberries', 'fresh blueberries', 'afine', 'afine proaspete', 'afine proaspătă',
    'บลูเบอร์รี', 'บลูเบอร์รี่', 'บลูเบอร์รีสด', 'aldi blueberries', 'lidl blueberries',
  ],
  'apex-curated:swiss-retail-blueberries-frozen-reference': [
    'blueberries', 'frozen blueberries', 'afine', 'afine congelate',
    'บลูเบอร์รีแช่แข็ง', 'บลูเบอร์รี่แช่แข็ง', 'aldi frozen fruit', 'lidl frozen fruit',
  ],
  'apex-curated:swiss-retail-raspberries-fresh-reference': [
    'raspberries', 'fresh raspberries', 'zmeura', 'zmeură', 'zmeura proaspata',
    'ราสป์เบอร์รี', 'ราสเบอร์รี', 'aldi raspberries', 'lidl raspberries',
  ],
  'apex-curated:swiss-retail-raspberries-frozen-reference': [
    'raspberries', 'frozen raspberries', 'zmeura congelata', 'zmeură congelată',
    'ราสป์เบอร์รีแช่แข็ง', 'ราสเบอร์รีแช่แข็ง', 'aldi frozen fruit', 'lidl frozen fruit',
  ],
  'apex-curated:swiss-retail-mixed-berries-frozen-reference': [
    'mixed berries', 'frozen mixed berries', 'fructe de padure', 'fructe de pădure congelate',
    'เบอร์รีรวมแช่แข็ง', 'aldi frozen berries', 'lidl frozen berries',
  ],
  'apex-curated:swiss-retail-strawberries-fresh-reference': [
    'strawberry', 'strawberries', 'fresh strawberry', 'fresh strawberries',
    'capsuna', 'căpșună', 'capsuni', 'căpșuni', 'capsuni proaspete', 'căpșuni proaspete',
    'erdbeere', 'erdbeeren', 'fraise', 'fraises', 'fragola', 'fragole',
    'สตรอว์เบอร์รี', 'สตรอว์เบอร์รี่', 'สตรอเบอร์รี', 'สตรอเบอร์รี่', 'สตรอว์เบอร์รีสด',
  ],
  'apex-curated:swiss-retail-strawberries-frozen-reference': [
    'frozen strawberry', 'frozen strawberries', 'capsuni congelate', 'căpșuni congelate',
    'tiefgekühlte erdbeeren', 'fraises surgelees', 'fragole surgelate',
    'สตรอว์เบอร์รีแช่แข็ง', 'สตรอว์เบอร์รี่แช่แข็ง', 'สตรอเบอร์รี่แช่แข็ง',
  ],
  'apex-curated:swiss-retail-blackberries-fresh-reference': [
    'blackberry', 'blackberries', 'fresh blackberries', 'mure', 'mure proaspete',
    'brombeeren', 'mures', 'more', 'แบล็กเบอร์รี', 'แบล็กเบอร์รี่',
  ],
  'apex-curated:swiss-retail-hemp-seeds-reference': [
    'hemp seed', 'hemp seeds', 'hulled hemp seeds', 'seminte de canepa', 'semințe de cânepă',
    'hanfsamen', 'graines de chanvre', 'semi di canapa', 'เมล็ดกัญชง',
  ],
  'apex-curated:swiss-retail-flaxseed-reference': [
    'flax', 'flaxseed', 'flax seeds', 'linseed', 'seminte de in', 'semințe de in',
    'leinsamen', 'graines de lin', 'semi di lino', 'เมล็ดแฟลกซ์', 'เมล็ดลินิน',
  ],
  'apex-curated:swiss-retail-black-sesame-reference': [
    'black sesame', 'black sesame seeds', 'seminte de susan negru', 'semințe de susan negru',
    'schwarzer sesam', 'sesame noir', 'sesamo nero', 'งาดำ',
  ],
  'apex-curated:swiss-retail-pumpkin-seeds-reference': [
    'pumpkin seed', 'pumpkin seeds', 'pepitas', 'seminte de dovleac', 'semințe de dovleac',
    'kurbiskerne', 'kürbiskerne', 'graines de courge', 'semi di zucca', 'เมล็ดฟักทอง',
  ],
  'apex-curated:swiss-retail-chia-seeds-reference': [
    'chia', 'chia seed', 'chia seeds', 'seminte de chia', 'semințe de chia', 'chiasamen', 'เมล็ดเจีย',
  ],
  'apex-curated:bodylab-cluster-dextrin-label': [
    'bodylab cluster dextrin', 'cluster dextrin', 'highly branched cyclic dextrin', 'hbcd',
    'dextrina ciclica', 'dextrină ciclică', 'คลัสเตอร์เดกซ์ทริน', 'ไซคลิกเดกซ์ทริน',
  ],
  'apex-curated:migros-oh-high-protein-milk-label': [
    'oh high protein milk', 'oh! high protein milk', 'migros protein milk', 'migros high protein milk',
    'lapte proteic migros', 'lapte bogat in proteine', 'lapte bogat în proteine',
    'นมโปรตีนสูง', 'นมโปรตีน migros',
  ],
  'apex-curated:swiss-retail-spinach-fresh-reference': [
    'spinach', 'fresh spinach', 'spanac', 'spanac proaspat', 'spanac proaspăt', 'ผักโขมสด',
    'aldi spinach', 'lidl spinach',
  ],
  'apex-curated:swiss-retail-spinach-frozen-reference': [
    'spinach', 'frozen spinach', 'spanac congelat', 'ผักโขมแช่แข็ง', 'aldi frozen spinach', 'lidl frozen spinach',
  ],
  'apex-curated:swiss-retail-green-peas-frozen-reference': [
    'green peas', 'frozen peas', 'mazare congelata', 'mazăre congelată', 'ถั่วลันเตาแช่แข็ง',
    'aldi frozen peas', 'lidl frozen peas',
  ],
  'apex-curated:extra-virgin-olive-oil-reference': [
    'oil', 'olive oil', 'extra virgin olive oil', 'extra-virgin olive oil', 'evoo',
    'ulei', 'ulei de masline', 'ulei de măsline', 'ulei masline', 'ulei măsline',
    'ulei de maslina', 'ulei de măslină', 'ulei virgin', 'ulei extra virgin',
    'ulei extravirgin', 'ulei de masline extravirgin', 'ulei de măsline extravirgin',
    'น้ำมัน', 'น้ำมันมะกอก', 'น้ำมันมะกอกบริสุทธิ์พิเศษ', 'น้ำมันมะกอกเอ็กซ์ตร้าเวอร์จิ้น', 'อีวีโอโอ',
  ],
  'apex-curated:aldi-suisse-bellasan-extra-virgin-olive-oil-reference': [
    'aldi olive oil', 'aldi suisse olive oil', 'aldi evoo', 'bellasan olive oil',
    'aldi ulei', 'ulei aldi', 'ulei de masline aldi', 'ulei de măsline aldi', 'น้ำมันมะกอก aldi',
  ],
  'apex-curated:migros-m-classic-cold-pressed-extra-virgin-olive-oil-label': [
    'm classic olive oil', 'm-classic olive oil', 'migros m classic evoo', 'migros m-classic evoo',
    'migros olive oil', 'migros evoo', 'migros ulei', 'ulei migros',
    'ulei m classic', 'ulei m-classic', 'ulei de masline m-classic', 'ulei de măsline m-classic',
    'น้ำมันมะกอก m-classic',
  ],
  'apex-curated:aldi-suisse-lyttos-greek-extra-virgin-olive-oil-reference': [
    'lyttos olive oil', 'lyttos greek olive oil', 'aldi lyttos', 'aldi olive oil', 'aldi evoo',
    'ulei lyttos', 'ulei de masline lyttos', 'ulei de măsline lyttos', 'น้ำมันมะกอก lyttos',
  ],
  'apex-curated:swiss-retail-sabo-extra-virgin-olive-oil-reference': [
    'sabo olive oil', 'sabo evoo', 'aldi sabo', 'lidl sabo', 'aldi olive oil', 'lidl olive oil',
    'aldi ulei', 'lidl ulei', 'ulei aldi', 'ulei lidl', 'ulei sabo',
    'ulei de masline sabo', 'ulei de măsline sabo', 'น้ำมันมะกอก sabo',
  ],
}

const REFERENCE_RETAILERS = ['aldi', 'aldi suisse', 'lidl', 'migros', 'rewe'] as const

function retailerReferenceAliases(food: FoodRecord): string[] {
  const providerId = food.provider_product_id ?? ''
  if (
    !providerId.startsWith('apex-curated:swiss-retail-')
    && !providerId.startsWith('apex-protocol:generic:')
  ) return []
  const names = [food.name, ...Object.values(food.names_i18n)].filter(Boolean)
  return REFERENCE_RETAILERS.flatMap((retailer) => names.map((name) => `${retailer} ${name}`))
}

function simplifiedCatalogAliases(food: FoodRecord): string[] {
  const simplified = Object.values(food.names_i18n).map((name) => name
    .replace(/\b(?:skinless|lean|no added oil|generic reference)\b/gi, '')
    .replace(/\b(?:ohne Haut|mager|ohne Ölzugabe|allgemeiner Referenzwert)\b/gi, '')
    .replace(/\b(?:sans peau|maigre|sans huile ajoutée|valeur de référence générique)\b/gi, '')
    .replace(/\b(?:senza pelle|magro|magra|senza olio aggiunto|valore di riferimento generico)\b/gi, '')
    .replace(/\b(?:fără piele|slab|slabă|fără ulei adăugat|profil generic de referință)\b/gi, '')
    .replace(/(?:ลอกหนัง|ไม่ติดมัน|ไม่เติมน้ำมัน|ข้อมูลอ้างอิงทั่วไป)/g, '')
    .replace(/\bîn stare crudă\b/gi, 'crud')
    .replace(/\bpreparare prin fierbere\b/gi, 'fiert')
    .replace(/\bpreparare prin poșare\b/gi, 'poșat')
    .replace(/\bpreparare la abur\b/gi, 'la abur')
    .replace(/\bpreparare la grătar\b/gi, 'la grătar')
    .replace(/\bpreparare la cuptor\b/gi, 'la cuptor')
    .replace(/\bpreparare prin rumenire la cuptor\b/gi, 'rumenit la cuptor')
    .replace(/\bpreparare la air fryer\b/gi, 'la air fryer')
    .replace(/\bpreparare în tigaie\b/gi, 'la tigaie')
    .replace(/\bpreparare prin prăjire\b/gi, 'prăjit')
    .replace(/\b5 g ulei absorbit la 100 g\b/gi, '')
    .replace(/\b5 g absorbed oil per 100 g\b/gi, '')
    .replace(/\b5 g aufgenommenes Öl pro 100 g\b/gi, '')
    .replace(/\b5 g d’huile absorbée pour 100 g\b/gi, '')
    .replace(/\b5 g di olio assorbito per 100 g\b/gi, '')
    .replace(/ดูดซึมน้ำมัน 5 กรัมต่อ 100 กรัม/g, '')
    .replace(/\s*,\s*,+/g, ', ')
    .replace(/\s{2,}/g, ' ')
    .replace(/^[,\s]+|[,\s]+$/g, ''))
  return simplified.flatMap((name) => {
    const branded = food.brand ? `${food.brand} ${name}` : ''
    const compact = name.replace(/\s+/g, '')
    return [name, branded, compact]
  }).filter(Boolean)
}

const catalogAliasCache = new WeakMap<FoodRecord, string[]>()
const foodSearchTextCache = new WeakMap<FoodRecord, string>()

function catalogAliases(food: FoodRecord): string[] {
  const cached = catalogAliasCache.get(food)
  if (cached) return cached
  const aliases = food.provider_product_id ? FOOD_CATALOG_ALIASES[food.provider_product_id] ?? [] : []
  // Lookup responses carry corpus synonyms outside the persisted foods schema.
  // Keep those matches when the web client ranks the server results again.
  const providerAliases = food.search_aliases
  // Sirloin is a beef-steak cut. Keep the precise cut/preparation on the card;
  // these common search names do not substitute its nutrition for other cuts.
  const steakAliases = /^apex-protocol:[^:]+:beef-sirloin-/.test(food.provider_product_id ?? '')
    ? ['steak', 'beef steak', 'sirloin steak', 'Rindersteak', 'Rindsteak', 'steak de bœuf', 'bistecca di manzo', 'friptură de vită', 'สเต๊กเนื้อ', 'สเต็กเนื้อ']
    : []
  const compactThai = food.names_i18n.th?.replace(/\s+/g, '')
  const result = [...new Set([
    ...aliases,
    ...(Array.isArray(providerAliases) ? providerAliases.filter((alias): alias is string => typeof alias === 'string') : []),
    ...steakAliases,
    ...retailerReferenceAliases(food),
    ...simplifiedCatalogAliases(food),
    ...(compactThai ? [compactThai] : []),
  ])]
  catalogAliasCache.set(food, result)
  return result
}

function foodSearchText(food: FoodRecord): string {
  const cached = foodSearchTextCache.get(food)
  if (cached) return cached
  const result = [food.name, food.brand ?? '', ...Object.values(food.names_i18n), ...catalogAliases(food)]
    .map(normalizeFoodSearch)
    .join(' ')
  foodSearchTextCache.set(food, result)
  return result
}

function includesAny(value: string, terms: string[]): boolean {
  return terms.some((term) => value.includes(term))
}

function hasSearchWord(value: string, word: string): boolean {
  return value.split(' ').includes(word)
}

function fuzzyFoodSearchMatch(query: string, candidate: string): boolean {
  return foodSearchTokenMatch(query, candidate)
}

const foodSearchValuesCache = new WeakMap<FoodRecord, {
  names: string[]
  brandedNames: string[]
  curatedAliases: string[]
}>()

function foodSearchValues(food: FoodRecord, preference?: FoodPreference) {
  let base = foodSearchValuesCache.get(food)
  if (!base) {
    const names = [food.name, ...Object.values(food.names_i18n)].map(normalizeFoodSearch).filter(Boolean)
    base = {
      names,
      brandedNames: food.brand
        ? names.map((name) => normalizeFoodSearch(`${food.brand} ${name}`))
        : [],
      curatedAliases: catalogAliases(food).map(normalizeFoodSearch).filter(Boolean),
    }
    foodSearchValuesCache.set(food, base)
  }
  const personal = normalizeFoodSearch(preference?.personal_name ?? '')
  const preferenceAliases = (preference?.aliases ?? []).map(normalizeFoodSearch).filter(Boolean)
  return {
    names: base.names,
    brandedNames: base.brandedNames,
    personal,
    preferenceAliases,
    curatedAliases: base.curatedAliases,
    searchable: [...base.names, ...base.brandedNames, personal, ...preferenceAliases, ...base.curatedAliases].filter(Boolean),
  }
}

/**
 * Textual relevance owns the large score bands; personal history only orders
 * foods inside the same relevance band. This prevents a frequently used but
 * unrelated food from leaking into a precise query such as "banana".
 */
export function foodSearchRelevanceScore(
  query: string,
  food: FoodRecord,
  preference?: FoodPreference,
  allowFuzzy = true,
): number {
  const needle = normalizeFoodSearch(query)
  if (!needle) return 0
  const { names, brandedNames, personal, preferenceAliases, curatedAliases, searchable } = foodSearchValues(food, preference)
  if (personal === needle) return 12_000
  if (preferenceAliases.includes(needle)) return 11_800
  if (brandedNames.includes(needle)) return 11_700
  if (curatedAliases.includes(needle)) return 11_600
  if (names[0] === needle) return 11_400
  if (names.slice(1).includes(needle)) return 11_200
  if (searchable.some((value) => value.startsWith(needle))) return 8_500
  if (searchable.some((value) => value.includes(needle))) return 6_800
  if (allowFuzzy && searchable.some((value) => fuzzyFoodSearchMatch(needle, value))) return 4_200
  return -Infinity
}

function categorySearchBoost(query: string, food: FoodRecord): number {
  if (query === 'steak') return plainSteakScore(food)
  const text = foodSearchText(food)
  const curated = food.provider_product_id?.startsWith('apex-curated:') ? 220 : 0
  const queryWithoutRetailer = query
    .split(' ')
    .filter((token) => !['aldi', 'suisse', 'lidl', 'migros', 'rewe'].includes(token))
    .join(' ')
  const oliveOilQuery = ['oil', 'ulei', 'น้ำมัน'].includes(queryWithoutRetailer)
    || query.includes('olive oil')
    || query.includes('ulei de masline')
    || query.includes('evoo')
    || query.includes('น้ำมันมะกอก')
  if (oliveOilQuery) {
    const pureCookingOil = (food.fat_100 ?? 0) >= 90
      && (food.protein_100 ?? 0) <= 1
      && (food.carbs_100 ?? 0) <= 1
      && includesAny(text, ['oil', 'ulei', 'öl', 'huile', 'olio', 'aceite', 'น้ำมัน'])
    const margarine = includesAny(text, ['margarine', 'margarin', 'margarina'])
    if (margarine) return -1600
    const extraVirginOliveOil = pureCookingOil && includesAny(text, ['extra virgin olive', 'olive extra virgin', 'evoo'])
    const familiarOliveOrVegetableOil = pureCookingOil && includesAny(text, ['olive oil', 'oil olive', 'vegetable oil', 'oil vegetable'])
    if (extraVirginOliveOil) return curated + 5000
    if (familiarOliveOrVegetableOil) return curated + 4200
    const oliveOilFood = (food.fat_100 ?? 0) >= 80 && includesAny(text, [
      'olive oil', 'oil olive', 'olivenol', 'huile d olive', 'olio extravergine', 'olio d oliva',
      'ulei de masline', 'น้ำมันมะกอก',
    ])
    /* A broad query such as `oil`/`ulei` should rank olive-oil staples first,
       but it must not hide sunflower, rapeseed or another legitimate oil that
       may arrive from the provider catalog. Non-olive records simply receive
       no category bonus. */
    if (!oliveOilFood) return pureCookingOil ? curated + 3000 : 0
    if (food.provider_product_id === 'apex-curated:extra-virgin-olive-oil-reference') return curated + 980
    if (food.confidence === 'provider_verified') return curated + 680
    return curated + 560
  }
  const chickenQuery = includesAny(query, ['chicken breast', 'piept de pui', 'อกไก่'])
  if (chickenQuery) {
    if (includesAny(text, [' raw', ' crud', ' ดิบ'])) return curated + 840
    if (includesAny(text, ['boiled', 'fiert', 'bouilli', 'bollito', ' ต้ม'])) return curated + 760
    if (includesAny(text, ['air fryer', 'heissluftfritteuse', 'heißluftfritteuse', 'หม้อทอดไร้น้ำมัน'])) return curated + 680
    if (includesAny(text, ['cooked', 'gatit', 'gegart', 'cuit', 'cotto', ' สุก'])) return curated + 520
  }

  const salmonQuery = includesAny(query, ['salmon', 'somon', 'lachs', 'saumon', 'salmone', 'แซลมอน'])
  if (salmonQuery) {
    if (includesAny(text, [' raw', ' crud', ' roh', ' etat cru', ' stato crudo', ' ดิบ'])) return curated + 900
    if (includesAny(text, ['grilled', 'gratar', 'gegrillt', 'grille', 'griglia', ' ย่าง'])) return curated + 760
    if (includesAny(text, ['baked', 'cuptor', 'gebacken', 'four', 'forno', ' อบ'])) return curated + 700
    if (includesAny(text, ['air fryer', 'heissluftfritteuse', 'heißluftfritteuse', 'หม้อทอดไร้น้ำมัน'])) return curated + 680
    if (includesAny(text, ['cooked', 'gatit', 'gegart', 'cuit', 'cotto', ' สุก'])) return curated + 520
  }

  const plainPotatoQuery = (
    includesAny(query, ['potato', 'cartof', 'มันฝรั่ง'])
    || fuzzyFoodSearchMatch(query, 'potato potatoes')
  )
    && !includesAny(query, ['sweet potato', 'cartof dulce', 'มันหวาน'])
  if (plainPotatoQuery) {
    if (includesAny(text, ['pringles', 'lays', 'chips', 'crisps', 'potato snack', 'cartofi chips'])) return -1200
    if (includesAny(text, ['sweet potato', 'cartof dulce', 'มันหวาน'])) return -500
    if (includesAny(text, [' raw', ' crud', ' crue', ' cruda', ' ดิบ'])) return curated + 840
    if (includesAny(text, ['french fries', 'cartofi prajiti', 'pommes frites', 'frites', 'เฟรนช์ฟรายส์'])) return curated + 520
    if (includesAny(text, ['baked', 'copt', 'gebacken', 'cuite au four', 'al forno', ' อบ'])) return curated + 760
    if (includesAny(text, ['air fryer', 'heissluftfritteuse', 'heißluftfritteuse', 'หม้อทอดไร้น้ำมัน'])) return curated + 680
  }

  const proteinPowderQuery = includesAny(query, ['whey', 'protein', 'proteina', 'zer', 'casein', 'cazeina', 'เวย์', 'โปรตีน', 'เคซีน'])
  if (proteinPowderQuery && includesAny(text, ['whey', 'protein', 'proteina', 'zer', 'casein', 'cazeina', 'เวย์', 'โปรตีน', 'เคซีน'])) {
    return curated + (food.confidence === 'provider_verified' ? 180 : 80)
  }
  return curated
}

function foodIdentity(food: FoodRecord): string {
  if (food.provider_product_id) return `provider:${food.provider_product_id}`
  if (food.barcode) return `barcode:${food.barcode}`
  return `name:${normalizeFoodSearch(`${food.brand ?? ''} ${food.name}`)}`
}

export function rankFoods(
  query: string,
  foods: FoodRecord[],
  preferences: FoodPreference[],
  slot: MealSlot,
  now = Date.now(),
): FoodRecord[] {
  const needle = normalizeFoodSearch(query)
  const exactScores = new Map<FoodRecord, number>()
  let hasExactMatch = false
  if (needle) {
    for (const food of foods) {
      const preference = preferenceFor(food.id, preferences)
      if (preference?.hidden) continue
      const score = foodSearchRelevanceScore(needle, food, preference, false)
      exactScores.set(food, score)
      if (Number.isFinite(score)) hasExactMatch = true
    }
  }
  return foods
    .map((food) => {
      const preference = preferenceFor(food.id, preferences)
      if (preference?.hidden) return { food, score: -Infinity }
      let score = needle
        ? exactScores.get(food) ?? -Infinity
        : 0
      if (needle && !hasExactMatch && !Number.isFinite(score)) {
        score = foodSearchRelevanceScore(needle, food, preference)
      }
      if (!Number.isFinite(score)) return { food, score }
      if (preference?.favourite) score += 360
      score += Math.min(240, (preference?.usage_count ?? 0) * 12)
      score += Math.min(180, (preference?.slot_usage[slot] ?? 0) * 18)
      if (preference?.last_used_at) {
        const ageDays = Math.max(0, (now - new Date(preference.last_used_at).getTime()) / 86_400_000)
        score += Math.max(0, 160 - ageDays * 4)
      }
      if (food.brand) {
        const brandTokens = normalizeFoodSearch(food.brand).split(' ').filter((token) => token.length >= 4)
        if (brandTokens.some((token) => hasSearchWord(needle, token))) score += 280
      }
      score += categorySearchBoost(needle, food)
      if (food.owner_user_id) score += 70
      if (food.source === 'apex_cache') score += 30
      return { food, score }
    })
    .filter((candidate) => Number.isFinite(candidate.score))
    .sort((a, b) => b.score - a.score || a.food.name.localeCompare(b.food.name))
    .reduce<FoodRecord[]>((results, candidate) => {
      const identity = foodIdentity(candidate.food)
      if (!results.some((food) => foodIdentity(food) === identity)) results.push(candidate.food)
      return results
    }, [])
}

export function mergeExtendedFoodResults(
  query: string,
  localResults: FoodRecord[],
  providerResults: FoodRecord[],
  alternateQueries: string[] = [],
): FoodRecord[] {
  const serverEnrichedLocalResults = enrichLocalFoodsWithNutrientEvidence(localResults, providerResults)
  const bundledLocalResults = overlayNaturalFoodEvidence(serverEnrichedLocalResults)
  const bundledProviderResults = overlayNaturalFoodEvidence(providerResults)
  const seen = new Set(bundledLocalResults.map(foodIdentity))
  const queries = [...new Set([query, ...alternateQueries].map(normalizeFoodSearch).filter(Boolean))]
  if (!queries.length) return bundledLocalResults
  const candidates = bundledProviderResults
    .filter((food) => {
      const identity = foodIdentity(food)
      if (seen.has(identity)) return false
      seen.add(identity)
      return true
    })
  const exactScores = candidates.map((food) =>
    Math.max(...queries.map((candidate) => foodSearchRelevanceScore(candidate, food, undefined, false))),
  )
  const hasExactMatch = exactScores.some(Number.isFinite)
  const provider = candidates
    .map((food, index) => ({
      food,
      index,
      score: (hasExactMatch
        ? exactScores[index]
        : Math.max(...queries.map((candidate) => foodSearchRelevanceScore(candidate, food))))
        + Math.max(...queries.map((candidate) => categorySearchBoost(candidate, food))),
    }))
    .filter(({ score }) => Number.isFinite(score))
    .sort((a, b) => b.score - a.score || a.index - b.index)
    .map(({ food }) => food)
  return [...bundledLocalResults, ...provider]
}

const nutrientEvidenceFingerprint = [
  ['kcal_100', 1],
  ['protein_100', 0.05],
  ['carbs_100', 0.05],
  ['fat_100', 0.05],
] as const satisfies ReadonlyArray<readonly [keyof FoodRecord, number]>

function hasExactCompatibleNutrientEvidenceIdentity(
  localFood: FoodRecord,
  serverFood: FoodRecord,
): boolean {
  const providerID = localFood.provider_product_id
  if (
    localFood.id.trim().length === 0
    || providerID == null
    || providerID.trim().length === 0
    || localFood.id !== serverFood.id
    || providerID !== serverFood.provider_product_id
  ) return false
  if (
    localFood.owner_user_id != null
    || localFood.brand != null
    || localFood.barcode != null
    || localFood.source !== 'apex_cache'
    || serverFood.owner_user_id != null
    || serverFood.brand != null
    || serverFood.barcode != null
    || serverFood.source !== 'apex_cache'
    || localFood.nutrition_basis !== serverFood.nutrition_basis
    || localFood.preparation_state !== serverFood.preparation_state
  ) return false
  return nutrientEvidenceFingerprint.every(([field, absoluteTolerance]) => {
    const localValue = localFood[field]
    const serverValue = serverFood[field]
    if (typeof localValue !== 'number' || typeof serverValue !== 'number') return false
    if (!Number.isFinite(localValue) || !Number.isFinite(serverValue)) return false
    return Math.abs(localValue - serverValue) <= Math.max(absoluteTolerance, Math.abs(localValue) * 0.02)
  })
}

/**
 * Coalesces a complete approved server evidence record into its exact local
 * curated counterpart. It deliberately fails closed: a whole evidence array
 * transfers only when one compatible, evidence-bearing server row has the
 * same public and provider identities. Names never participate in approval.
 */
export function enrichLocalFoodsWithNutrientEvidence(
  localResults: FoodRecord[],
  serverResults: FoodRecord[],
): FoodRecord[] {
  return localResults.map((localFood) => {
    if ((localFood.nutrient_evidence?.length ?? 0) > 0) return localFood
    const compatibleDonors = serverResults.filter((serverFood) =>
      (serverFood.nutrient_evidence?.length ?? 0) > 0
      && hasExactCompatibleNutrientEvidenceIdentity(localFood, serverFood))
    if (compatibleDonors.length !== 1) return localFood
    return {
      ...localFood,
      nutrient_evidence: compatibleDonors[0].nutrient_evidence!.map((observation) => ({ ...observation })),
    }
  })
}

function clampStepped(value: number, min: number, max: number, step: number): number {
  const stepped = Math.round(value / step) * step
  return Math.max(min, Math.min(max, Math.round(stepped * 100) / 100))
}

export function suggestPresetAdaptation(
  items: ComposerFoodItem[],
  context: AdaptiveContext,
): AdaptiveSuggestion[] {
  const current = mealTotals(items)
  const remaining = {
    kcal: Math.max(0, context.target.kcal - context.consumed.kcal),
    protein_g: Math.max(0, context.target.protein_g - context.consumed.protein_g),
    carbs_g: Math.max(0, context.target.carbs_g - context.consumed.carbs_g),
    fat_g: Math.max(0, context.target.fat_g - context.consumed.fat_g),
  }
  const proteinGap = remaining.protein_g - current.protein_g
  const calorieGap = remaining.kcal - current.kcal
  const preferredRole = proteinGap >= 15 ? 'protein' : 'carb'
  const candidate = items
    .filter((item) => item.adjustable && !item.locked && item.adjustment_role !== 'none')
    .sort((a, b) => {
      const ap = a.adjustment_role === preferredRole ? 2 : a.adjustment_role === 'energy' ? 1 : 0
      const bp = b.adjustment_role === preferredRole ? 2 : b.adjustment_role === 'energy' ? 1 : 0
      return bp - ap || a.sort_order - b.sort_order
    })[0]
  if (!candidate || Math.abs(calorieGap) < 40) return []
  const currentPortion = calculatePortion(candidate.food, candidate.quantity, candidate.unit)
  if (!currentPortion || currentPortion.kcal <= 0) return []
  const kcalPerUnit = currentPortion.kcal / candidate.quantity
  const min = candidate.minimum_amount ?? Math.max(0, candidate.quantity * 0.5)
  const max = candidate.maximum_amount ?? candidate.quantity * 1.75
  const step = candidate.step_amount ?? (candidate.unit === 'piece' ? 1 : 5)
  const proposed = clampStepped(candidate.quantity + calorieGap / kcalPerUnit, min, max, step)
  if (proposed === candidate.quantity) return []
  const proposedPortion = calculatePortion(candidate.food, proposed, candidate.unit)
  if (!proposedPortion) return []
  const delta = {
    kcal: proposedPortion.kcal - currentPortion.kcal,
    protein_g: Math.round((proposedPortion.protein_g - currentPortion.protein_g) * 10) / 10,
    carbs_g: Math.round((proposedPortion.carbs_g - currentPortion.carbs_g) * 10) / 10,
    fat_g: Math.round((proposedPortion.fat_g - currentPortion.fat_g) * 10) / 10,
  }
  const direction = proposed > candidate.quantity ? 'increase' : 'reduce'
  const rationale = preferredRole === 'protein'
    ? 'Protein is meaningfully below today’s protected target.'
    : `${context.activityLabel}${context.trainingToday ? ' training' : ''} leaves ${calorieGap > 0 ? 'more' : 'less'} flexible energy for this meal.`
  return [{
    item_id: candidate.id,
    food_name: candidate.food.name,
    original_quantity: candidate.quantity,
    proposed_quantity: proposed,
    unit: candidate.unit,
    delta,
    explanation: `APEX suggests you ${direction} this adjustable item. ${rationale}`,
  }]
}

export function aggregateLoggedMeals(meals: LoggedMeal[]): MealTotals {
  return meals.reduce<MealTotals>((sum, meal) => ({
    kcal: sum.kcal + meal.total_kcal,
    protein_g: Math.round((sum.protein_g + meal.total_protein_g) * 10) / 10,
    carbs_g: Math.round((sum.carbs_g + meal.total_carbs_g) * 10) / 10,
    fat_g: Math.round((sum.fat_g + meal.total_fat_g) * 10) / 10,
  }), { kcal: 0, protein_g: 0, carbs_g: 0, fat_g: 0 })
}

/* Planned check-offs predate structured food logs. Reconcile both sources into
   one ledger so a checked plan contributes nutrition, while an edited actual
   meal linked to that plan replaces it exactly once. If an old client created
   duplicate linked logs, only the most recently updated snapshot is current. */
export function reconcileConsumedMeals(
  loggedMeals: LoggedMeal[],
  plannedMeals: PlannedNutritionMeal[],
  checkedPlannedMealIds: Iterable<string>,
): ConsumedMeal[] {
  const latestLinked = new Map<string, LoggedMeal>()
  const custom: LoggedMeal[] = []
  for (const meal of loggedMeals) {
    if (!meal.source_planned_meal_id) {
      custom.push(meal)
      continue
    }
    const previous = latestLinked.get(meal.source_planned_meal_id)
    if (!previous || previous.updated_at.localeCompare(meal.updated_at) < 0) {
      latestLinked.set(meal.source_planned_meal_id, meal)
    }
  }

  const fromLogged = [...custom, ...latestLinked.values()].map<ConsumedMeal>((meal) => ({
    id: meal.id,
    name: meal.display_name,
    planned_meal_id: meal.source_planned_meal_id,
    source: 'logged',
    logged_meal: meal,
    kcal: meal.total_kcal,
    protein_g: meal.total_protein_g,
    carbs_g: meal.total_carbs_g,
    fat_g: meal.total_fat_g,
  }))

  const planById = new Map(plannedMeals.map((meal) => [meal.id, meal]))
  const fallback: ConsumedMeal[] = []
  for (const mealId of checkedPlannedMealIds) {
    if (latestLinked.has(mealId)) continue
    const planned = planById.get(mealId)
    if (!planned) continue
    fallback.push({
      id: `checked-plan:${planned.id}`,
      name: planned.name,
      planned_meal_id: planned.id,
      source: 'checked_plan',
      logged_meal: null,
      kcal: planned.kcal,
      protein_g: planned.protein_g,
      carbs_g: planned.carbs_g,
      fat_g: planned.fat_g,
    })
  }
  return [...fromLogged, ...fallback]
}

export function aggregateConsumedMeals(meals: ConsumedMeal[]): MealTotals {
  return meals.reduce<MealTotals>((sum, meal) => ({
    kcal: sum.kcal + meal.kcal,
    protein_g: Math.round((sum.protein_g + meal.protein_g) * 10) / 10,
    carbs_g: Math.round((sum.carbs_g + meal.carbs_g) * 10) / 10,
    fat_g: Math.round((sum.fat_g + meal.fat_g) * 10) / 10,
  }), { kcal: 0, protein_g: 0, carbs_g: 0, fat_g: 0 })
}

export function mergeMealsIdempotently(current: LoggedMeal[], incoming: LoggedMeal[]): LoggedMeal[] {
  const byKey = new Map(current.map((meal) => [`${meal.user_id}:${meal.client_idempotency_key}`, meal]))
  for (const meal of incoming) byKey.set(`${meal.user_id}:${meal.client_idempotency_key}`, meal)
  return [...byKey.values()]
}
