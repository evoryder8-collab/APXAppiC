import assert from 'node:assert/strict'
import test from 'node:test'
import { book, keeps } from '../tools/cookbook/keeping.mjs'

const { foods, dishes, steps, actions, keeping } = book
const byId = new Map(dishes.map((dish) => [dish.id, dish]))
const listed = dishes.filter((dish) => keeping.dishes[dish.id])
const kept = (dish: (typeof dishes)[number]) => keeps(dish)!
const heats = (action: string) => actions[action].cooks || ['soften', 'fry_golden', 'toast_pan', 'sear', 'stir_in', 'reduce', 'warm', 'melt', 'microwave', 'pour_over'].includes(action)

/** The foods that one of these actions works on. No foods means everything so far. */
function touched(id: string, fits: (action: string) => boolean) {
  const soFar = new Set<string>(), hit = new Set<string>()
  for (const [action, list] of steps[id]) {
    for (const food of list) soFar.add(food)
    if (fits(action)) for (const food of list.length ? list : soFar) hit.add(food)
  }
  return hit
}
const wrong = (fits: (dish: (typeof dishes)[number]) => unknown) => listed.filter(fits).map((dish) => dish.id)

test('every food and dish of the keeping list is known, and every limit has its source', () => {
  assert.deepEqual(Object.keys(keeping.foods).filter((food) => !foods[food]), [])
  assert.deepEqual(Object.keys(keeping.dishes).filter((id) => !byId.has(id)), [])
  for (const [food, { days, freezes, fresh, why }] of Object.entries(keeping.foods)) {
    assert.ok(keeping.sources[why], `${food}: ${why}`)
    assert.ok([0, 1, 2].includes(days) && typeof freezes === 'boolean', food)
    assert.equal(fresh === true, days === 0, `${food}: what keeps no day is added on the day`)
    assert.ok(!fresh || !freezes, food)
  }
  for (const [id, own] of Object.entries(keeping.dishes)) {
    assert.deepEqual(Object.keys(own).filter((key) => !['fresh', 'days', 'freezes', 'why'].includes(key)), [], id)
    assert.equal(!!own.why, own.days !== undefined || own.freezes !== undefined, `${id}: a limit of its own has a reason`)
    assert.ok(!own.why || keeping.sources[own.why], `${id}: ${own.why}`)
    assert.ok(own.freezes !== true, `${id}: a dish never keeps longer than its foods`)
    const has = byId.get(id)!.foods.map(([food]) => food)
    assert.deepEqual((own.fresh ?? []).filter((food) => !has.includes(food) || keeping.foods[food]?.fresh), [], id)
  }
  assert.deepEqual(Object.values(keeping.sources).filter((url) => !url.startsWith('https://')), [])
})

test('the strictest food decides, and what is fresh does not count', () => {
  const dish = { id: 'x', foods: [['chicken_breast_raw', 1], ['rice_dry', 1], ['sourcream', 1], ['lettuce', 1]] as [string, number][] }
  const table = (own: object) => ({ foods: keeping.foods, dishes: { x: own } })
  assert.deepEqual(keeps(dish, table({})), { fresh: ['lettuce'], days: 1, freezes: false, why: ['bacillus', 'splits'] })
  assert.deepEqual(keeps(dish, table({ fresh: ['sourcream'] })), { fresh: ['sourcream', 'lettuce'], days: 1, freezes: true, why: ['bacillus'] })
  assert.deepEqual(keeps(dish, table({ fresh: ['sourcream', 'rice_dry'] })), { fresh: ['rice_dry', 'sourcream', 'lettuce'], days: 2, freezes: true, why: [] })
  assert.deepEqual(keeps(dish, table({ fresh: ['sourcream', 'rice_dry'], freezes: false, why: 'mushy' })), { fresh: ['rice_dry', 'sourcream', 'lettuce'], days: 2, freezes: false, why: ['mushy'] })
  assert.equal(keeps({ id: 'nobody read it', foods: [] }), undefined)
})

test('a listed dish is worth a big pot: it freezes, or it keeps two days', () => {
  assert.deepEqual(wrong((dish) => !kept(dish).freezes && kept(dish).days < 2), [])
  assert.deepEqual(wrong((dish) => dish.raw || steps[dish.id].some(([action]) => action === 'deep_fry')), [], 'nothing raw and nothing fried crisp')
})

test('nothing cold goes into a box: raw vegetables, pickles and tinned fish are added when eating', () => {
  assert.deepEqual(listed.flatMap((dish) => {
    const { fresh } = kept(dish)
    const last = steps[dish.id].findLastIndex(([action]) => heats(action))
    const hot = touched(dish.id, heats)
    const before = new Set(steps[dish.id].slice(0, last).filter(([action]) => !['top', 'side', 'dress'].includes(action)).flatMap(([, list]) => list))
    return dish.foods.map(([food]) => food).filter((food) => ['veg', 'protein'].includes(foods[food].kind) && !fresh.includes(food) && !hot.has(food) && !before.has(food))
      .map((food) => `${dish.id} ${food}`)
  }), [])
})

test('what was cooked before is not boxed to be heated a third time', () => {
  // Weighed cooked, but the pot of this dish is what cooks it. Tripe is sold blanched, dumplings and spätzli as a dough.
  const may = ['tripe_cooked', 'klosse', 'semmelknoedel', 'spaetzli', 'egg_boiled', 'chestnut_roasted']
  assert.deepEqual(listed.flatMap((dish) => dish.foods.map(([food]) => food).filter((food) => foods[food].state === 'cooked'
    && ['protein', 'starch'].includes(foods[food].kind) && !kept(dish).fresh.includes(food) && !may.includes(food)).map((food) => `${dish.id} ${food}`)), [])
})

test('boiled potatoes, boiled pasta and boiled eggs are not frozen', () => {
  const soft = ['mash', 'blend', 'crush', 'grate']
  const left = (dish: (typeof dishes)[number], names: string[]) => kept(dish).freezes
    ? dish.foods.map(([food]) => food).filter((food) => names.includes(food) && !kept(dish).fresh.includes(food)) : []
  assert.deepEqual(wrong((dish) => left(dish, ['potato_raw', 'potato_skin', 'potato', 'yam_raw']).some((food) => !touched(dish.id, (action) => soft.includes(action)).has(food))), [])
  assert.deepEqual(wrong((dish) => left(dish, ['pasta_dry', 'egg_noodles_dry']).some((food) => !touched(dish.id, (action) => action === 'bake').has(food))), [])
  // An egg that binds meatballs or a dough may boil: it is not one of its own.
  assert.deepEqual(wrong((dish) => left(dish, ['egg']).length && steps[dish.id].some(([action, list]) =>
    list.includes('egg') && (['poach', 'fry_egg'].includes(action) || action === 'boil' && list.length === 1))), [])
})

test('every kitchen has at least eight dinners and two breakfasts for the big pot', () => {
  const few = [...new Set(dishes.map((dish) => dish.kitchen))].flatMap((kitchen) => {
    const own = listed.filter((dish) => dish.kitchen === kitchen), breakfasts = own.filter((dish) => dish.meal === 'breakfast').length
    return own.length - breakfasts < 8 || breakfasts < 2 ? [`${kitchen} ${own.length - breakfasts} ${breakfasts}`] : []
  })
  assert.deepEqual(few, [])
})
