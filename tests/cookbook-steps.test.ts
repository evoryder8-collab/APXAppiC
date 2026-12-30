import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { inKitchen } from '../src/lib/cookbook/tools.ts'
import { APPLIANCES, type Appliance, type CookbookAction, type CookbookDish, type CookbookFood, type CookbookStep } from '../src/lib/cookbook/types.ts'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const foods = read('foods') as Record<string, CookbookFood>
const actions = read('actions') as Record<string, CookbookAction>
const dishes = read('dishes') as CookbookDish[]
const allSteps = read('steps') as Record<string, CookbookStep[]>
const cooked = dishes.flatMap((dish) => {
  const steps = allSteps[dish.id]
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

/** Kitchens that lack a tool. `cooked` is how each dish is made there, when nothing is missing for it. */
const lacking = (tools: Appliance[]) => cooked.flatMap(({ dish }) => {
  const made = inKitchen(dish, { appliances: tools }, { actions, steps: allSteps })
  return made.steps && !made.missing ? [{ dish: made, steps: made.steps }] : []
})
const without: Record<string, Appliance[]> = {
  ...Object.fromEntries(APPLIANCES.map((gone) => [`no ${gone}`, APPLIANCES.filter((each) => each !== gone)])),
  'only an air fryer and a microwave': ['air_fryer', 'microwave'], 'only an oven and a microwave': ['oven', 'microwave'], 'only a stove': ['hob'],
}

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

test('every dish has its steps, and no steps are left of a dish that is gone', () => {
  assert.deepEqual(Object.keys(allSteps).sort(), dishes.map((dish) => dish.id).sort())
})

test('every step is a known action on foods of its dish', () => {
  for (const { dish, steps } of cooked) {
    const own = new Set(dish.foods.map(([food]) => food))
    assert.ok(steps.length >= 1 && steps.length <= (dish.stop === 3 ? 9 : 8), `${dish.id} has ${steps.length} steps`)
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

test('every raw animal food is cooked through unless the dish is meant to be eaten raw, also with another tool', () => {
  for (const { dish, steps } of [...cooked, ...Object.values(without).flatMap(lacking)]) {
    const done = isCooked(steps)
    const left = dish.foods.map(([food]) => food).filter((food) =>
      foods[food].state === 'raw' && foods[food].tags.some((tag) => animal.includes(tag)) && !done.has(food))
    if (dish.raw) assert.ok(left.length > 0, `${dish.id} says raw but nothing in it is raw`)
    const never = left.filter((food) => /mince|chicken|turkey|duck|goose|quail|pork|sausage|chorizo|merguez/.test(food))
    assert.deepEqual(dish.raw ? never : left, [], `${dish.id} leaves raw`)
  }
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

test('a dish needs exactly the appliances its steps use', () => {
  for (const { dish, steps } of cooked) {
    assert.deepEqual(dish.needs ?? [], [...new Set(steps.flatMap(([action]) => actions[action].needs ?? []))].sort(), dish.id)
  }
})

test('another tool does the whole step: with minutes, with degrees where a dial has them, and only with what is there', () => {
  for (const [name, tools] of Object.entries(without)) for (const { dish, steps } of lacking(tools)) {
    const own = new Set(dish.foods.map(([food]) => food)), before = isCooked(allSteps[dish.id])
    const after = new Set([...isCooked(steps), ...touched(steps, ([action]) => action === 'soften')])
    assert.deepEqual([...before].filter((food) => !after.has(food) && ['raw', 'dry'].includes(foods[food].state) && !['taste', 'fat'].includes(foods[food].kind)), [], `${name}: ${dish.id} leaves something uncooked`)
    for (const [action, list, minutes, degrees] of steps) {
      const { needs } = actions[action]
      assert.ok(!needs || tools.includes(needs) || (needs === 'grill' && tools.includes('hob')), `${name}: ${dish.id} ${action}`)
      assert.equal(degrees != null, needs === 'oven' || needs === 'air_fryer', `${name}: ${dish.id} ${action} and its degrees`)
      assert.deepEqual(list.filter((food) => !own.has(food)), [], `${name}: ${dish.id} ${action}`)
    }
    const minutes = steps.map(minutesOf)
    assert.ok(Math.max(...minutes) <= dish.wait && dish.work <= dish.wait, `${name}: ${dish.id} waits ${dish.wait} min, a step takes ${Math.max(...minutes)}`)
    const water = dish.madeWith?.kettle ? 3 : 0 // until it boils
    if (dish.wait - dish.work >= 5) assert.ok(minutes.reduce((all, one) => all + one, 0) >= (dish.wait - dish.work) / 2 - water, `${name}: ${dish.id} waits ${dish.wait} min for nothing`)
  }
})

test('raw and dry food from the microwave has minutes of its own on the stove, never those of a food nobody named', () => {
  const [{ ways }] = actions.microwave_through.instead!, unnamed: string[] = []
  for (const { dish, steps } of cooked) {
    const listed = [...dish.stove ?? [], ...ways!].flatMap(([, minutes]) => Object.keys(minutes)), soFar = new Set<string>(), soft = new Set<string>()
    for (const [action, list] of steps) {
      for (const food of list) soFar.add(food)
      if (action === 'pour_over') for (const food of list) soft.add(food)
      if (action !== 'microwave_through') continue
      const heavy = (list.length ? list : [...soFar]).filter((food) => !soft.has(food) && ['raw', 'dry'].includes(foods[food].state) && !['taste', 'fat'].includes(foods[food].kind))
      if (heavy.length && !heavy.some((food) => listed.includes(food))) unnamed.push(`${dish.id} ${heavy}`)
      for (const food of heavy) if (foods[food].tags.some((tag) => animal.includes(tag)) && !listed.includes(food)) unnamed.push(`${dish.id} ${food}`)
    }
  }
  assert.deepEqual(unnamed, [])
})

test('a mark on a dish finds its step, and an air fryer only gets pieces that fit one basket', () => {
  for (const { dish, steps } of cooked) {
    if (dish.stove) assert.ok(steps.some(([action, list]) => action.startsWith('microwave') && (!list.length || list.some((food) => dish.stove!.some(([, minutes]) => minutes[food])))), `${dish.id}: stove`)
    const hot = steps.filter(([action]) => actions[action].needs === 'oven')
    if (!dish.airFryer) continue
    assert.ok(hot.length, `${dish.id} never goes into the oven`)
    for (const [action, list] of hot) {
      const at = steps.findIndex((step) => step[0] === action && step[1] === list), load = list.length ? list : steps.slice(0, at).flatMap((step) => step[1])
      const grams = [...new Set(load)].reduce((all, food) => all + (dish.foods.find(([each]) => each === food)?.[1] ?? 0), 0) * (dish.serves ?? 1)
      assert.ok(grams <= 800, `${dish.id}: ${grams} g in one basket`)
      assert.ok(!steps.slice(0, at).some(([each]) => ['add_water', 'layer', 'knead'].includes(each) && steps[at][1].length === 0), `${dish.id}: nothing wet, layered or raised`)
    }
  }
})
