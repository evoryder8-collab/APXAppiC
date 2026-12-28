import assert from 'node:assert/strict'
import test from 'node:test'
import { beginFoodSelection, calculatePortion, type FoodPreference } from '../src/lib/food.ts'
import {
  completeOwnFood, correctOwnFood, newOwnFood, ownFoodProblems, ownFoodRecord, ownFoodRow, questionableEnergy, scannedOwnFood,
  type OwnFoodDraft, type OwnFoodField,
} from '../src/lib/ownFood.ts'

// The labels and answers are those of the iPhone's OwnFoodTests.swift.
const OWNER = 'owner', CODE = '7610000000017', NOW = '2026-12-28T10:00:00Z'
function label(text: Partial<Record<OwnFoodField, string>> = {}, basis: OwnFoodDraft['basis'] = 'per_100g', barcode: string | null = null): OwnFoodDraft {
  const draft = newOwnFood({ name: 'Oat bar', barcode })
  return { ...draft, basis, text: { ...draft.text, kcal: '400', protein: '10', carbs: '60', fat: '13', ...text } }
}
const refused = (draft: OwnFoodDraft): string[] => Object.keys(ownFoodProblems(draft)).sort()
const saved = (draft: OwnFoodDraft) => ownFoodRecord(draft, OWNER, 'new-id', NOW)!

test('missing and unreadable numbers are named at their field', () => {
  assert.deepEqual(refused(label()), [])
  assert.deepEqual(refused(newOwnFood()), ['carbs', 'fat', 'kcal', 'name', 'protein'])
  assert.deepEqual(refused(label({ name: '  ', kcal: '', fat: '1.2.3' })), ['fat', 'kcal', 'name'])
  assert.deepEqual(refused(label({ kcal: '-5' })), ['kcal'])
  assert.deepEqual(refused(label({ kcal: '0', protein: '0', carbs: '0', fat: '0' })), [], 'water has no calories')
  assert.deepEqual(refused(label({ fibre: 'some', salt: ' ' })), ['fibre'], 'empty is fine, a word is not')
})

test('more than the food weighs is refused', () => {
  assert.deepEqual(refused(label({ kcal: '400', protein: '0', carbs: '100', fat: '0' })), [])
  assert.deepEqual(refused(label({ kcal: '523,1', protein: '33,4', carbs: '33,3', fat: '33,3' })), [])
  assert.deepEqual(refused(label({ protein: '40', carbs: '50', fat: '11' })), ['fat'])
  assert.deepEqual(refused(label({ carbs: '120' })), ['carbs'])
  assert.deepEqual(refused(label({ salt: '101' })), ['salt'])
  assert.deepEqual(refused(label({ kcal: '530', protein: '0', carbs: '133', fat: '0' }, 'per_100ml')), [], 'syrup is heavy')
  assert.deepEqual(refused(label({ serving: '30', kcal: '120', protein: '24', carbs: '5', fat: '2' }, 'per_serving')), ['fat'])
  assert.deepEqual(refused(label({}, 'per_serving')), ['serving'])
  assert.deepEqual(refused(label({ sugar: '61', saturated_fat: '14' })), ['saturated_fat', 'sugar'])
})

test('energy in kilojoules is refused and energy far from the macros is only asked', () => {
  assert.deepEqual(refused(label({ kcal: '1674' })), ['kcal'])
  assert.deepEqual(refused(label({ kcal: '900', protein: '0', carbs: '0', fat: '100' })), [])
  assert.equal(questionableEnergy(label()), null)
  assert.deepEqual(questionableEnergy(label({ kcal: '40' })), { typed: 40, fromMacros: 397 })
  assert.ok(questionableEnergy(label({ kcal: '85', protein: '0', carbs: '2,6', fat: '0' })), 'wine: asked, not refused')
  assert.equal(questionableEnergy(label({ kcal: '43', protein: '0,5', carbs: '3,6', fat: '0' })), null, 'beer is close enough')
  assert.equal(questionableEnergy(label({ kcal: '200', protein: '2', carbs: '2', fat: '1', fibre: '80' })), null)
  assert.equal(questionableEnergy(label({ kcal: '1674' })), null, 'one thing at a time')
})

test('a new food is sent with exactly the fields the iPhone sends', () => {
  const food = saved(label({ name: '  Oat \n bar ', kcal: '400,5' }, 'per_100g', CODE))
  const row = ownFoodRow(food)
  assert.deepEqual(Object.keys(row).sort(), [
    'barcode', 'brand', 'carbs_100', 'confidence', 'fat_100', 'fibre_100', 'id', 'kcal_100', 'name', 'names_i18n', 'nutrition_basis',
    'owner_user_id', 'preparation_state', 'protein_100', 'salt_100', 'saturated_fat_100', 'serving_amount', 'serving_grams_or_ml',
    'serving_unit', 'source', 'sugar_100', 'updated_at', 'water_basis', 'water_ml_100',
  ])
  assert.deepEqual({ ...row, water_ml_100: null, water_basis: null }, {
    id: 'new-id', owner_user_id: OWNER, source: 'private', name: 'Oat bar', names_i18n: { en: 'Oat bar' }, brand: null, barcode: CODE,
    nutrition_basis: 'per_100g', preparation_state: 'as_sold', kcal_100: 400.5, protein_100: 10, carbs_100: 60, fat_100: 13,
    fibre_100: null, sugar_100: null, saturated_fat_100: null, salt_100: null, water_ml_100: null, water_basis: null,
    serving_amount: null, serving_unit: null, serving_grams_or_ml: null, confidence: 'user_entered', updated_at: NOW,
  })
  assert.ok(row.water_ml_100! >= 0 && row.water_ml_100! <= 100)
  assert.equal(newOwnFood({ barcode: '12345' }).barcode, null, 'the table takes 8 to 13 digits')
})

test('a serving is kept per 100 grams and offers one serving first', () => {
  const food = saved(label({ serving: '40', kcal: '160', protein: '4', carbs: '24', fat: '5,2' }, 'per_serving'))
  assert.deepEqual([food.kcal_100, food.serving_amount, food.serving_unit, food.serving_grams_or_ml], [400, 1, 'serving', 40])
  const start = beginFoodSelection(food)
  assert.deepEqual([start.quantity, start.unit], [1, 'serving'])
  assert.equal(calculatePortion(food, 1, 'serving')?.kcal, 160)
  const again = correctOwnFood(food)
  assert.equal(again.basis, 'per_serving')
  assert.deepEqual([again.text.kcal, again.text.fat, again.text.serving], ['160', '5.2', '40'])
})

test('a correction keeps the food and sends a cleared number as empty', () => {
  const first = saved(label({ salt: '1,2' }, 'per_100g', CODE))
  const correction = correctOwnFood(first)
  assert.equal(correction.text.salt, '1.2')
  const second = saved({ ...correction, text: { ...correction.text, salt: '', name: 'Oat bar with nuts' } })
  assert.deepEqual([second.id, second.barcode, second.names_i18n.en, ownFoodRow(second).salt_100], [first.id, CODE, 'Oat bar with nuts', null])
})

test('an incomplete product is completed instead of typed again', () => {
  const draft = completeOwnFood({ ...saved(label({ name: 'Muesli' })), kcal_100: null, brand: 'Mill' }, CODE)
  assert.equal(draft.existing, null)
  assert.deepEqual([draft.text.protein, draft.brand, draft.barcode], ['10', 'Mill', CODE])
  assert.deepEqual(refused(draft), ['kcal'])
})

test('the next scan finds the person’s own food until it is deleted', () => {
  const food = saved(label({}, 'per_100g', CODE))
  assert.equal(scannedOwnFood(`0${CODE}`, OWNER, [food], [])?.id, food.id)
  assert.equal(scannedOwnFood(CODE, 'other', [food], []), undefined)
  assert.equal(scannedOwnFood(CODE, OWNER, [food], [{ food_id: food.id, hidden: true } as FoodPreference]), undefined)
})
