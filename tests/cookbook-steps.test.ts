import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import type { CookbookDish, CookbookFood, CookbookStep } from '../src/lib/cookbook/types.ts'
// @ts-expect-error A plain script without types.
import { joinSteps, readSteps } from '../tools/cookbook/join-steps.mjs'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const foods = read('foods') as Record<string, CookbookFood>
const actions = read('actions') as Record<string, { needs?: string; cooks?: boolean }>
const dishes = read('dishes') as CookbookDish[]
const { kitchens, raw } = readSteps() as { kitchens: Record<string, Record<string, CookbookStep[]>>; raw: string[] }
const cooked = dishes.flatMap((dish) => {
  const steps = kitchens[dish.kitchen]?.[dish.id]
  return steps ? [{ dish, steps }] : []
})
/** Weighed cooked and heated once more, with the reason. Every other food that a step cooks is weighed dry or raw. */
const cookedAlready: Record<string, string> = {
  ...Object.fromEntries(['greenbeans', 'corn', 'broccoli', 'cauliflower', 'asparagus', 'brussels_sprouts', 'potato_skin']
    .map((food) => [food, 'weighs the same raw, frozen and cooked']),
  ),
  ...Object.fromEntries(['mussel_cooked', 'shrimp_cooked', 'clam_cooked', 'octopus_cooked', 'tripe_cooked', 'fish_ball', 'turkey_roast',
    'beef_roast_cold', 'rot_breast', 'gnocchi', 'spaetzli', 'klosse', 'semmelknoedel', 'udon', 'mash', 'toor_dal_cooked', 'quinoa', 'spelt_cooked',
    'wild_rice_c', 'red_cabbage_c', 'beet_cooked', 'nopal'].map((food) => [food, 'sold cooked'])),
  egg_boiled: 'boiled first, then laid into the sauce',
  rice_cooked: 'left over from yesterday, fried or stirred into soup',
  wood_ear_c: 'only soaked',
  cassava_leaves_c: 'no table has the raw leaves',
}
const animal = ['meat', 'fish', 'crustacean', 'mollusc', 'egg']

/** The foods a step works on. No foods means everything so far. */
function touched(steps: CookbookStep[], fits: (step: CookbookStep) => boolean) {
  const soFar = new Set<string>()
  const hit = new Set<string>()
  for (const step of steps) {
    for (const food of step[1]) soFar.add(food)
    if (fits(step)) for (const food of step[1].length ? step[1] : soFar) hit.add(food)
  }
  return hit
}
/** The number of add_water is millilitres, every other one is minutes. */
const minutesOf = ([action, , number]: CookbookStep) => (action === 'add_water' ? 0 : number ?? 0)
const isCooked = (steps: CookbookStep[]) => touched(steps, ([action, , minutes]) => actions[action].cooks === true && minutes != null)

test('a dish lists every allergen that its name promises', () => {
  const names = read('names/en').dishes as Record<string, string>
  const words: Record<string, RegExp> = {
    peanut: /peanut|groundnut/, nuts: /almond|walnut|cashew|pecan|pistachio|hazelnut/, egg: /\beggs?\b|omelette|mayonnaise/,
    crustacean: /prawn|shrimp|crab|lobster/, mollusc: /mussel|clam|squid|octopus|scallop/, fish: /salmon|tuna|\bcod\b|trout|mackerel|sardine|herring/,
    mustard: /mustard(?! green)/, celery: /celery|celeriac/, sesame: /sesame|tahini/, soy: /\bsoya?\b|tofu|tempeh|miso/, lupin: /lupin/,
  }
  const missing = dishes.flatMap((dish) => Object.entries(words)
    .filter(([tag, word]) => word.test(names[dish.id].toLowerCase()) && !dish.contains.includes(tag)).map(([tag]) => `${dish.id} ${tag}`))
  assert.deepEqual(missing, ['TX244 egg'], 'TX244 only looks like fried eggs')
})

test('a kitchen that has steps has them for every dish', () => {
  const missing = dishes.filter((dish) => kitchens[dish.kitchen] && !kitchens[dish.kitchen][dish.id])
  assert.deepEqual(missing.map((dish) => dish.id), [])
})

test('every step is a known action on foods of its dish', () => {
  for (const { dish, steps } of cooked) {
    const own = new Set(dish.foods.map(([food]) => food))
    assert.ok(steps.length >= 1 && steps.length <= 8, `${dish.id} has ${steps.length} steps`)
    assert.ok(steps[0][1].length > 0 || steps[0][0] === 'add_water', `${dish.id} starts with nothing in the hand`)
    for (const [action, list, minutes, degrees] of steps) {
      assert.ok(actions[action], `${dish.id}: ${action}`)
      assert.deepEqual(list.filter((food) => !own.has(food)), [], `${dish.id}: ${action}`)
      assert.equal(new Set(list).size, list.length, `${dish.id}: ${action} names a food twice`)
      if (action === 'add_water') assert.ok(minutes && minutes >= 5 && minutes <= 900 && minutes % 5 === 0, `${dish.id}: ${minutes} ml of water`)
      else assert.ok(minutes == null || (Number.isInteger(minutes) && minutes > 0), `${dish.id}: ${action} ${minutes} min`)
      assert.equal(degrees != null, actions[action].needs === 'oven', `${dish.id}: ${action} and its degrees`)
      assert.ok(degrees == null || (degrees >= 80 && degrees <= 260), `${dish.id}: ${action} at ${degrees}`)
    }
  }
})

test('every raw animal food is cooked through unless the dish is meant to be eaten raw', () => {
  for (const { dish, steps } of cooked) {
    const done = isCooked(steps)
    const left = dish.foods.map(([food]) => food).filter((food) =>
      foods[food].state === 'raw' && foods[food].tags.some((tag) => animal.includes(tag)) && !done.has(food))
    if (raw.includes(dish.id)) assert.ok(left.length > 0, `${dish.id} is on the raw list but nothing in it is raw`)
    const never = left.filter((food) => /mince|chicken|turkey|duck|goose|quail|pork|sausage|chorizo|merguez/.test(food))
    assert.deepEqual(raw.includes(dish.id) ? never : left, [], `${dish.id} leaves raw`)
  }
  const known = new Set(dishes.map((dish) => dish.id))
  assert.deepEqual(raw.filter((id) => !known.has(id)), [])
})

test('what a step cooks is weighed dry or raw', () => {
  for (const { dish, steps } of cooked) {
    for (const [action, list] of steps) {
      if (!actions[action].cooks) continue
      const done = list.filter((food) => foods[food].state === 'cooked' && !(food in cookedAlready && action !== 'cook_rice'))
      assert.deepEqual(done, [], `${dish.id}: ${action} cooks what is cooked already`)
    }
  }
})

test('dry beans boil and roots that are poisonous raw are cooked', () => {
  for (const { dish, steps } of cooked) {
    const done = isCooked(steps)
    const boiled = touched(steps, ([action]) => action === 'boil')
    const soaked = touched(steps, ([action]) => action === 'soak_overnight')
    const fried = touched(steps, ([action]) => action === 'fry_golden')
    for (const [food] of dish.foods) {
      // Sattu is roasted already. Split moong soaked overnight is the one pulse that is eaten uncooked (kosambari).
      if (food === 'sattu' || (food === 'moong_dal_dry' && soaked.has(food))) continue
      if (/^(kidney|pinto|borlotti|brown_beans|black_beans|white_beans|butter_beans|beans).*_dry$/.test(food)) assert.ok(boiled.has(food), `${dish.id}: boil ${food}`)
      else if (foods[food].kind === 'pulse' && foods[food].state === 'dry') assert.ok(done.has(food) || fried.has(food), `${dish.id}: cook ${food}`)
      if (/^(cassava|taro_raw|yam_raw|potato_raw)$/.test(food)) assert.ok(done.has(food), `${dish.id}: cook ${food}`)
    }
  }
})

test('dry beans soak overnight, marinades say how long, and a dish says when it starts the evening before', () => {
  const split = ['fava_dry', 'blackeye_dry']
  for (const { dish, steps } of cooked) {
    const night = steps.some(([action, , minutes]) => action.endsWith('_overnight') || (action !== 'add_water' && (minutes ?? 0) >= 300))
    assert.equal(dish.ahead === true, night, `${dish.id}: started the evening before`)
    const soaked = touched(steps, ([action]) => action === 'soak_overnight')
    for (const [food] of dish.foods) {
      if (/bean|chickpea_dry|chana_dry|(kidney|pinto|borlotti|fava|blackeye)_dry/.test(food) && foods[food].state === 'dry' && !split.includes(food)) {
        assert.ok(soaked.has(food), `${dish.id}: soak ${food}`)
      }
    }
    for (const [action, , minutes] of steps) if (action === 'marinate') assert.ok(minutes, `${dish.id}: marinate for how long`)
  }
})

test('soups, doughs and whatever drinks water or thickens while it cooks get a liquid', () => {
  const names = read('names/en').dishes as Record<string, string>
  const wet = /milk|kefir|yog|greek|quark|drink|broth|stock|dashi|soup|gazpacho|passata|pelati|juice|coconut|wine|beer|cream|^egg|skyr|mentsuyu|mayo|^tomato$/
  const thirsty = /_dal_dry$|lentils_dry$|pea_dry$|rice_dry$|polenta_dry|grits_dry|gruenkern|barley|farro|semolina|^oats$/
  const dry: string[] = []
  for (const { dish, steps } of cooked) {
    let water = false
    for (const [action, list] of steps) {
      if (action === 'add_water' || action === 'pour_over' || list.some((food) => wet.test(food))) water = true
      if (water) continue
      const thirst = list.some((food) => thirsty.test(food)) && ['simmer', 'add_simmer', 'microwave_through'].includes(action)
      const dough = action === 'knead' && list.some((food) => /flour|semolina|^atta$/.test(food))
      if (thirst || dough) dry.push(`${dish.id} ${action} ${list}`)
    }
    const pot = steps.some(([action]) => ['simmer', 'add_simmer', 'fall_apart', 'microwave_through', 'boil'].includes(action))
    const sauce = steps.some(([action, list]) => ['stir_in', 'reduce', 'add_simmer', 'simmer'].includes(action) && list.includes('flour'))
    if (sauce && !water) dry.push(`${dish.id} flour without a liquid`)
    if (pot && !water && /soup|\bstew\b|broth|porridge/i.test(names[dish.id])) dry.push(`${dish.id} ${names[dish.id]}`)
  }
  assert.deepEqual(dry, [])
})

test('onions, roots and other firm vegetables are cut before they go into the pan', () => {
  const firm = ['onion', 'shallot', 'garlic', 'carrot', 'leek', 'celery', 'celeriac', 'courgette_raw', 'cauliflower', 'broccoli', 'pumpkin_raw']
  const cuts = ['cut', 'slice', 'chop', 'grate', 'halve', 'hollow', 'shred', 'blend', 'crush', 'mash']
  const pan = ['soften', 'stir_fry', 'fry_through', 'fry_golden', 'add_simmer']
  const whole: string[] = []
  for (const { dish, steps } of cooked) {
    for (const food of firm) {
      const first = steps.findIndex(([action, list]) => pan.includes(action) && list.includes(food))
      if (first >= 0 && !steps.slice(0, first).some(([action, list]) => cuts.includes(action) && list.includes(food))) whole.push(`${dish.id} ${food}`)
    }
  }
  assert.deepEqual(whole, [])
})

test('every food that needs handling stands in a step, and tinned beans are drained', () => {
  for (const { dish, steps } of cooked) {
    const named = new Set(steps.flatMap(([, list]) => list))
    const drained = touched(steps, ([action]) => action === 'drain')
    for (const [food] of dish.foods) {
      const { state, kind } = foods[food]
      if (state !== 'cooked' && state !== 'ready' && kind !== 'taste') assert.ok(named.has(food), `${dish.id} never uses ${food}`)
      if (state === 'drained' && kind === 'pulse') assert.ok(drained.has(food), `${dish.id}: drain ${food}`)
    }
  }
})

test('the minutes of the steps agree with the minutes of the dish', () => {
  for (const { dish, steps } of cooked) {
    const minutes = steps.map(minutesOf)
    const sum = minutes.reduce((all, one) => all + one, 0)
    assert.ok(Math.max(...minutes) <= dish.wait, `${dish.id} waits ${dish.wait} min, a step takes ${Math.max(...minutes)}`)
    if (dish.wait - dish.work >= 5) assert.ok(sum >= (dish.wait - dish.work) / 2, `${dish.id} waits ${dish.wait} min, its steps say ${sum}`)
  }
})

test('joining writes what a dish needs and which dishes are raw', () => {
  const [first, second] = [{ id: 'A', kitchen: 'k', raw: true }, { id: 'B', kitchen: 'k', needs: ['oven'] }]
  const steps = { k: { A: [['bake', ['egg'], 20, 180], ['boil', ['rice_dry'], 10], ['mix', []]], B: [['mix', ['egg']]] } }
  const joined = joinSteps([first, second], actions, steps, ['B'])
  assert.deepEqual(joined.dishes, [{ id: 'A', kitchen: 'k', needs: ['hob', 'oven'] }, { id: 'B', kitchen: 'k', raw: true }])
  assert.deepEqual(joined.steps, steps.k)
  assert.throws(() => joinSteps([first], actions, { k: { C: [] } }, []), /no dish C/)
})

test('the joined file says the same as the kitchens', () => {
  for (const [id, steps] of Object.entries(read('steps') as Record<string, CookbookStep[]>)) {
    const dish = dishes.find((one) => one.id === id)
    assert.ok(dish, id)
    assert.deepEqual(steps, kitchens[dish.kitchen]?.[id], `${id}: run node tools/cookbook/join-steps.mjs`)
  }
})
