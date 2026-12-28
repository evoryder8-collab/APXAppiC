import { isOwnFood, parseDecimalInput, type FoodPreference, type FoodRecord } from './food.ts'
import { estimateWaterContent } from './hydration.ts'

// A food as a person types it in from its label, with the checks and the stored row of the iPhone's OwnFood.swift.
// The numbers stay text until the food is saved, so what was typed is what stays on screen.

export type OwnFoodBasis = 'per_100g' | 'per_100ml' | 'per_serving'
export const OPTIONAL_FIELDS = ['fibre', 'sugar', 'saturated_fat', 'salt'] as const
const MACROS = ['protein', 'carbs', 'fat'] as const
/** In the order of the page, so the first problem is the topmost one. */
export const OWN_FOOD_FIELDS = ['name', 'serving', 'kcal', ...MACROS, ...OPTIONAL_FIELDS] as const
export type OwnFoodField = (typeof OWN_FOOD_FIELDS)[number]

export interface OwnFoodDraft {
  basis: OwnFoodBasis
  text: Record<OwnFoodField, string>
  barcode: string | null
  brand: string | null
  /** The food being corrected. What the page does not ask for stays as it was. */
  existing: FoodRecord | null
}

const LARGEST = 2 ** 31 - 1

function amount(draft: OwnFoodDraft, field: OwnFoodField): number | null {
  const value = parseDecimalInput(draft.text[field])
  return value != null && value >= 0 && value <= LARGEST ? value : null
}
const typed = (draft: OwnFoodDraft, field: OwnFoodField): number => amount(draft, field) ?? 0
const cleanName = (draft: OwnFoodDraft): string => draft.text.name.trim().replace(/\s+/g, ' ')
const per100 = (draft: OwnFoodDraft): number => draft.basis === 'per_serving' ? 100 / Math.max(typed(draft, 'serving'), 0.001) : 1

export function newOwnFood({ name = '', barcode = null }: { name?: string; barcode?: string | null } = {}): OwnFoodDraft {
  const text = Object.fromEntries(OWN_FOOD_FIELDS.map((field) => [field, ''])) as Record<OwnFoodField, string>
  // The food table takes 8 to 13 digits.
  return { basis: 'per_100g', text: { ...text, name: name.trim() }, barcode: /^[0-9]{8,13}$/.test(barcode ?? '') ? barcode : null, brand: null, existing: null }
}

function filled(draft: OwnFoodDraft, food: FoodRecord, basis: OwnFoodBasis): OwnFoodDraft {
  const scale = basis === 'per_serving' ? (food.serving_grams_or_ml ?? 100) / 100 : 1
  const text = { ...draft.text }
  const show = (field: OwnFoodField, value: number | null): void => { if (value != null) text[field] = String(Math.round(value * 100) / 100) }
  if (food.nutrition_basis !== 'per_100ml') show('serving', food.serving_grams_or_ml)
  for (const field of ['kcal', ...MACROS, ...OPTIONAL_FIELDS] as const) {
    const value = food[`${field}_100`]
    show(field, value == null ? null : value * scale)
  }
  return { ...draft, basis, text, brand: food.brand }
}

/** Starts from a product whose label is only partly known, so nobody types what the lookup already read. */
export const completeOwnFood = (food: FoodRecord, barcode: string | null): OwnFoodDraft =>
  filled(newOwnFood({ name: food.name, barcode }), food, food.nutrition_basis)

export const correctOwnFood = (food: FoodRecord): OwnFoodDraft => ({
  ...filled(newOwnFood({ name: food.name }), food, food.nutrition_basis === 'per_100ml'
    ? 'per_100ml' : food.serving_grams_or_ml != null ? 'per_serving' : 'per_100g'),
  barcode: food.barcode, existing: food,
})

/** The words under each field that keeps the food from being saved. */
export function ownFoodProblems(draft: OwnFoodDraft): Partial<Record<OwnFoodField, string>> {
  const found: Partial<Record<OwnFoodField, string>> = {}
  if (!cleanName(draft)) found.name = 'Give the food a name.'
  if (draft.basis === 'per_serving' && !typed(draft, 'serving')) found.serving = 'Enter the weight of one serving in grams.'
  for (const field of ['kcal', ...MACROS] as const) {
    if (amount(draft, field) == null) found[field] = 'Enter a number, or 0 if there is none.'
  }
  for (const field of OPTIONAL_FIELDS) {
    if (draft.text[field].trim() && amount(draft, field) == null) found[field] = 'Enter a number, or leave this empty.'
  }
  // What the amount on the label can weigh at most. 100 ml of syrup weigh up to 140 g.
  const mass = draft.basis === 'per_100g' ? 100 : draft.basis === 'per_100ml' ? 150 : typed(draft, 'serving')
  if (!mass) return found
  for (const field of [...MACROS, ...OPTIONAL_FIELDS]) {
    if (typed(draft, field) > mass) found[field] = 'That is more than the food itself weighs.'
  }
  // 33.4 + 33.3 + 33.3 is not exactly 100.
  if (!MACROS.some((field) => found[field]) && MACROS.reduce((sum, field) => sum + typed(draft, field), 0) > mass + 0.05) {
    found.fat = 'Protein, carbs and fat together weigh more than the food itself.'
  }
  // Pure fat holds 9 kcal per gram and nothing holds more. A label rounds a small serving up by a few.
  if (!found.kcal && typed(draft, 'kcal') > 9 * mass + (draft.basis === 'per_serving' ? 5 : 0)) {
    found.kcal = 'No food has that much energy. Did you enter kJ?'
  }
  if (!found.sugar && !found.carbs && typed(draft, 'sugar') > typed(draft, 'carbs')) found.sugar = 'Sugar is part of the carbs and cannot be more.'
  if (!found.saturated_fat && !found.fat && typed(draft, 'saturated_fat') > typed(draft, 'fat')) {
    found.saturated_fat = 'Saturated fat is part of the fat and cannot be more.'
  }
  return found
}

/** The energy the macros give when it is far from the energy that was typed. Alcohol and sweeteners explain
 * some of these, so it is a question and never a refusal. */
export function questionableEnergy(draft: OwnFoodDraft): { typed: number; fromMacros: number } | null {
  if (Object.keys(ownFoodProblems(draft)).length) return null
  const expected = 4 * typed(draft, 'protein') + 4 * typed(draft, 'carbs') + 9 * typed(draft, 'fat')
  const energy = typed(draft, 'kcal')
  // Some labels count fibre in the carbs and some beside them.
  const least = Math.max(0, expected - 4 * typed(draft, 'fibre')), most = expected + 2 * typed(draft, 'fibre')
  const gap = Math.max(least - energy, energy - most, 0) * per100(draft)
  return gap > Math.max(40, 0.3 * Math.max(energy, expected) * per100(draft))
    ? { typed: Math.round(energy), fromMacros: Math.round(expected) } : null
}

/** The food as both apps store it, per 100 g or per 100 ml. Null while something is missing. */
export function ownFoodRecord(draft: OwnFoodDraft, ownerId: string, id: string, now: string): FoodRecord | null {
  if (Object.keys(ownFoodProblems(draft)).length) return null
  const { existing } = draft
  const stored = (field: OwnFoodField): number | null => {
    const value = amount(draft, field)
    return value == null ? null : value * per100(draft)
  }
  const liquid = draft.basis === 'per_100ml'
  // A saved preset or meal can count in servings, so a serving that is known stays known.
  const serving = liquid ? (existing?.nutrition_basis === 'per_100ml' ? existing.serving_grams_or_ml : null) : amount(draft, 'serving') || null
  const name = cleanName(draft)
  const nutrition = {
    name, nutrition_basis: liquid ? 'per_100ml' as const : 'per_100g' as const,
    kcal_100: stored('kcal'), protein_100: stored('protein'), carbs_100: stored('carbs'), fat_100: stored('fat'),
    fibre_100: stored('fibre'), sugar_100: stored('sugar'), saturated_fat_100: stored('saturated_fat'), salt_100: stored('salt'),
  }
  const water = estimateWaterContent(nutrition)
  return {
    provider_product_id: null, external_image_url: null, package_quantity: null, piece_grams_or_ml: null, provider_updated_at: null,
    preparation_state: 'as_sold', created_at: now,
    ...existing, ...nutrition,
    id: existing?.id ?? id, owner_user_id: ownerId, source: 'private', names_i18n: { en: name }, brand: draft.brand, barcode: draft.barcode,
    water_ml_100: water?.water_ml_100 ?? null, water_basis: water?.basis ?? 'unknown', water_source_id: null,
    serving_amount: serving == null ? null : 1, serving_unit: serving == null ? null : 'serving', serving_grams_or_ml: serving,
    // The numbers are the person's own now, not those of the product the food may have come from.
    nutrient_evidence: [], confidence: 'user_entered', updated_at: now,
  }
}

const SENT = ['id', 'owner_user_id', 'source', 'name', 'names_i18n', 'brand', 'barcode', 'nutrition_basis', 'preparation_state',
  'kcal_100', 'protein_100', 'carbs_100', 'fat_100', 'fibre_100', 'sugar_100', 'saturated_fat_100', 'salt_100', 'water_ml_100', 'water_basis',
  'serving_amount', 'serving_unit', 'serving_grams_or_ml', 'confidence', 'updated_at'] as const

/** One of the person's own foods as it is sent: exactly the fields of the iPhone's OwnFoodRow. A cleared number is sent
 * as null, because a column that is left out keeps its old value on the server. */
export const ownFoodRow = (food: FoodRecord): Pick<FoodRecord, (typeof SENT)[number]> =>
  Object.fromEntries(SENT.map((field) => [field, food[field] ?? null])) as never

/** The person's own food for a barcode, so a label that was typed in once is found by the next scan. */
export function scannedOwnFood(barcode: string, owner: string | null, foods: FoodRecord[], preferences: FoodPreference[]): FoodRecord | undefined {
  // The same product can be read with or without the leading zeros of the longer code.
  const digits = (code: string): string => code.replace(/^0+/, '')
  return foods.find((food) => isOwnFood(food, owner) && food.barcode != null && digits(food.barcode) === digits(barcode)
    && !preferences.some((value) => value.food_id === food.id && value.hidden))
}
