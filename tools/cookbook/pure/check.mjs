// Proves the files of the Pure kitchen and prints how many pure dishes stand on each stop and mood.
// Run: node tools/cookbook/pure/check.mjs [folder of the cookbook, shared/cookbook by default]
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readdirSync, readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const read = (url) => JSON.parse(readFileSync(url, 'utf8'))
const own = (name) => read(new URL(`./${name}.json`, import.meta.url))
const stepsFolder = new URL('../steps/', import.meta.url)
const book = process.argv[2] ? pathToFileURL(`${resolve(process.argv[2])}/`) : new URL('../../../shared/cookbook/', import.meta.url)

const spices = own('foods'), pure = new Set(own('pure-foods')), dishes = own('dishes'), counts = own('counts')
const names = own('names'), moods = own('moods'), photos = own('photos'), steps = read(new URL('pure.json', stepsFolder))
const foods = { ...read(new URL('foods.json', book)), ...spices }
const actions = read(new URL('../../../shared/cookbook/actions.json', import.meta.url))
const english = read(new URL('names/en.json', book))
const others = read(new URL('dishes.json', book)).filter((dish) => dish.kitchen !== 'pure')
const rawList = readdirSync(stepsFolder).filter((name) => name.startsWith('raw-')).flatMap((name) => read(new URL(name, stepsFolder)))

const wrong = []
const must = (fits, words) => { if (!fits) wrong.push(words) }
const count = (list, fits) => list.filter(fits).length
const isMain = (dish) => dish.meal === 'lunch' || dish.meal === 'dinner'
const keys = (dish) => dish.foods.map(([food]) => food)
const tagsOf = (dish) => new Set(keys(dish).flatMap((food) => foods[food].tags))
const total = (dish, value) => dish.foods.reduce((sum, [food, grams]) => sum + foods[food][value] * grams / 100, 0)

// 1. The herbs and spices
const uuid5 = (name) => {
  const space = Buffer.from('6ba7b8119dad11d180b400c04fd430c8', 'hex')
  const hash = createHash('sha1').update(space).update(name).digest().subarray(0, 16)
  hash[6] = (hash[6] & 0x0f) | 0x50
  hash[8] = (hash[8] & 0x3f) | 0x80
  return hash.toString('hex').replace(/^(.{8})(.{4})(.{4})(.{4})/, '$1-$2-$3-$4-')
}
for (const [key, food] of Object.entries(spices)) {
  must(food.id === uuid5(`fitr-cookbook:${key}`), `${key}: id`)
  must(food.kind === 'taste' && food.source && food.unit && food.unitGrams > 0 && food.step > 0 && food.max >= food.step, `${key}: a field is missing`)
  must(food.protein + food.carbs + food.fat + food.fibre + food.salt <= 101 && food.kcal >= 0, `${key}: values are not possible`)
}

// 2. The list of pure foods
const NEVER = /smok|liver|tuna|swordfish|shark|marlin|sausage|bacon|(^|_)ham(_|$)|feta|mozzarella|brie|camembert|gorgonzola|ricotta|roquefort|goat_cheese|halloumi|burrata|cottage|cream|margarine|nitrit|stock_cube/
must(pure.size === own('pure-foods').length, 'pure-foods.json names a food twice')
for (const food of pure) {
  must(foods[food], `pure-foods.json: no food ${food}`)
  must(!NEVER.test(food) && !(/sprout/.test(food) && foods[food]?.state === 'raw') && !foods[food]?.tags.some((tag) => ['ultra', 'processed', 'alcohol'].includes(tag)), `${food} is never pure`)
}
for (const food of Object.keys(spices)) must(pure.has(food), `${food} is not on the pure list`)

// 3. The dishes
const ALLERGENS = 'gluten crustacean egg fish peanut soy milk nuts celery mustard sesame sulphite lupin mollusc'.split(' ')
const FLESH = ['meat', 'fish', 'crustacean', 'mollusc']
const PREP = ['peel', 'cut', 'slice', 'chop', 'grate', 'hollow']
const HERBS = new Set([...Object.keys(spices).filter((food) => food !== 'cider_vinegar' && food !== 'cocoa_natural'),
  ...'parsley coriander mint basil dill chives chile chile_dry ginger lemongrass curry_powder mustard_seed fenugreek_dried'.split(' ')])
/** Foods that meet the knife. An egg or a citrus fruit or a banana that is only peeled does not count. */
const knife = (list) => {
  const cut = new Set(list.flatMap(([action, on]) => PREP.slice(1).includes(action) ? on : []))
  const peeled = list.flatMap(([action, on]) => action === 'peel' ? on : []).filter((food) => !['egg_boiled', 'orange', 'banana', 'mandarin'].includes(food))
  return new Set([...cut, ...peeled].filter((food) => food !== 'egg_boiled')).size
}
dishes.forEach((dish, index) => {
  const { id, stop, work, wait } = dish, say = (fits, words) => must(fits, `${id}: ${words}`), has = tagsOf(dish)
  say(id === `PU${String(index + 1).padStart(3, '0')}` && dish.kitchen === 'pure' && /^https?:/.test(dish.source), 'id, kitchen or source')
  say(keys(dish).every((food) => pure.has(food)) && new Set(keys(dish)).size === dish.foods.length && dish.foods.every(([, grams]) => grams > 0), 'a food is not pure, twice in it or without grams')
  const energy = total(dish, 'kcal'), protein = total(dish, 'protein'), salt = total(dish, 'salt')
  if (isMain(dish)) {
    const green = dish.foods.reduce((sum, [food, grams]) => sum + (foods[food].kind === 'pulse' || foods[food].tags.some((tag) => tag === 'veg' || tag === 'fruit') ? grams : 0), 0)
    say(energy >= 380 && energy <= 720 && protein >= 25 && salt <= 1.8 && green >= 150, `${energy.toFixed(0)} kcal, ${protein.toFixed(0)} g protein, ${salt.toFixed(2)} g salt, ${green} g vegetables`)
    say(keys(dish).some((food) => HERBS.has(food)), 'no herb and no spice')
  } else if (dish.meal === 'breakfast') say(energy >= 250 && energy <= 620 && protein >= 15 && salt <= 1.5, `${energy.toFixed(0)} kcal, ${protein.toFixed(0)} g protein`)
  else say(energy >= 80 && energy <= 350 && salt <= 1.5, `${energy.toFixed(0)} kcal`)
  assert.deepEqual([...dish.contains].sort(), ALLERGENS.filter((tag) => has.has(tag)).sort(), `${id}: allergens`)
  const flesh = FLESH.some((tag) => has.has(tag)), animal = flesh || ['milk', 'egg', 'honey', 'rennet'].some((tag) => has.has(tag)) || keys(dish).some((food) => foods[food].animal)
  say(dish.diet === (flesh ? undefined : animal ? 'vegetarian' : 'vegan') && !!dish.rennet === has.has('rennet') && !!dish.broadBeans === has.has('favism'), 'diet, rennet or broad beans')

  // The minutes follow from what the hands do: least squares over the dishes that were counted before.
  const [cut, pans, watch, raw, craft, together] = counts[id]
  say(cut === knife(steps[id]) && raw === Number(keys(dish).some((food) => foods[food].state === 'raw' && foods[food].tags.some((tag) => FLESH.includes(tag)))), 'counts.json does not fit the steps')
  const minutes = 1.71 + 0.4 * dish.foods.length + 1.68 * cut + 4.83 * pans + 2.61 * watch + 2.2 * raw + 11.91 * craft + 2.61 * together
  const rest = wait - work, effort = work + (rest >= 300 ? 0 : rest / 5) + cut + 3 * pans + 3 * watch + 2 * raw + 5 * craft + 3 * together
  const place = effort <= 15 && (wait <= 20 || rest >= 300) && !pans && !raw ? 0 : effort <= 35 && wait <= 35 ? 1 : effort <= 58 ? 2 : 3
  say(Math.abs(work - minutes) <= 0.501 && wait >= work && dish.score === Math.round(100 * 2 ** (-effort / 40)) && stop === place, `minutes ${work} (${minutes.toFixed(1)}), stop ${stop} (${place})`)
})
const mains = dishes.filter(isMain)
must(dishes.length >= 160 && Object.keys(counts).length === dishes.length, 'too few dishes')
for (const meal of ['breakfast', 'snack']) {
  const list = dishes.filter((dish) => dish.meal === meal)
  must(list.length >= 30 && ['sweet', 'savoury'].every((mood) => count(list, (dish) => moods[dish.id] === mood) >= 5), `${meal}: too few`)
}
const MOODS = ['soup', 'fresh', 'grill', 'hearty']
for (const stop of [0, 1, 2, 3]) {
  must(count(mains, (dish) => dish.stop === stop) >= 24, `stop ${stop}: too few mains`)
  // Nothing on the lowest stop needs a pan, so nothing there comes from a grill.
  for (const mood of MOODS) must(count(mains, (dish) => dish.stop === stop && moods[dish.id] === mood) >= (stop === 0 && mood === 'grill' ? 0 : 5), `stop ${stop}: too few ${mood}`)
}
const noMeat = count(mains, (dish) => !tagsOf(dish).has('meat')), vegan = mains.filter((dish) => dish.diet === 'vegan')
must(noMeat * 2 >= mains.length && vegan.length >= 40 && vegan.some((dish) => total(dish, 'protein') >= 30), 'too much meat or too few vegan mains')

// 4. The words
const sameKeys = (one, two, words) => assert.deepEqual(Object.keys(one).sort(), Object.keys(two).sort(), words)
sameKeys(names.foods, spices, 'names of the foods')
sameKeys(names.dishes, steps, 'names or steps of the dishes')
must(Object.keys(names.dishes).length === dishes.length && new Set(Object.values(names.dishes)).size === dishes.length, 'a dish name is missing or used twice')
const taken = new Set(Object.entries(english.foods).filter(([food]) => !spices[food]).map(([, name]) => name.toLowerCase()))
for (const name of Object.values(names.foods)) must(!taken.has(name.toLowerCase()), `another food is called ${name}`)
for (const name of Object.values(names.dishes)) must(name.length <= 70, `too long: ${name}`)
must(names.tips.pure.length === 12 && names.tips.pure.every((tip) => tip.length <= 90), 'twelve tips of at most 90 letters')
must(names.kitchen.light.length === 2 && names.kitchen.light.every((color) => /^#[0-9a-f]{6}$/.test(color)) && names.kitchen.sides.every((food) => pure.has(food)), 'light or sides')
const words = [...Object.values(names.dishes), ...names.tips.pure, ...dishes.map((dish) => dish.note ?? ''), ...Object.values(photos).flatMap(({ title, how }) => [title, how])]
for (const text of words) must(!/[\u2013\u2014]|\b(heals?|cures?|protects?|prevents?|detox\w*|boosts?|healthy|superfood\w*|clean)\b/i.test(text), `a claim or a long dash: ${text}`)

// 5. The steps
const ANIMAL = [...FLESH, 'egg']
const COOK = /^(cassava|taro_raw|yam_raw|potato_raw|sweet_potato_raw|eggplant_raw|squash_raw|plantain_green_raw|edamame|(pasta|rice|quinoa|buckwheat|barley_pearl|millet|polenta)_dry)$/
for (const dish of dishes) {
  const { id, work, wait } = dish, list = steps[id], say = (fits, text) => must(fits, `${id}: ${text}`)
  const soFar = new Set(), hit = { cooked: new Set(), drained: new Set(), fried: new Set(), hot: new Set() }
  say(list.length >= 1 && list.length <= 7 && list[0][1].length > 0, 'one to seven steps, the first with a food')
  for (const [action, on, minutes, degrees] of list) {
    say(actions[action] && on.every((food) => keys(dish).includes(food)) && new Set(on).size === on.length, `${action}: unknown, or a food that is not in the dish`)
    say(minutes === undefined || (Number.isInteger(minutes) && minutes > 0 && minutes <= wait), `${action}: ${minutes} minutes`)
    say((degrees !== undefined) === (actions[action]?.needs === 'oven') && (degrees === undefined || (degrees >= 80 && degrees <= 260)), `${action}: ${degrees} degrees`)
    for (const food of on) soFar.add(food)
    for (const food of on.length ? on : soFar) {
      if (actions[action]?.cooks) hit.cooked.add(food)
      if (action === 'drain') hit.drained.add(food)
      if (action === 'fry_golden') hit.fried.add(food)
      // Frozen edamame are blanched and only need hot water, buckwheat groats are eaten toasted.
      if (action === (food === 'edamame' ? 'pour_over' : food === 'buckwheat_dry' ? 'toast_pan' : '')) hit.hot.add(food)
    }
  }
  for (const food of keys(dish)) {
    const { state, kind, tags } = foods[food]
    say(state !== 'raw' || !tags.some((tag) => ANIMAL.includes(tag)) || hit.cooked.has(food), `${food} stays raw`)
    say(!(kind === 'pulse' && state === 'dry') || hit.cooked.has(food) || hit.fried.has(food), `${food} is not cooked`)
    say(!COOK.test(food) || hit.cooked.has(food) || hit.hot.has(food), `${food} is not cooked`)
    say(state === 'cooked' || state === 'ready' || kind === 'taste' || soFar.has(food), `${food} is never used`)
    say(state !== 'drained' || kind !== 'pulse' || hit.drained.has(food), `${food} is not drained`)
  }
  say(wait - work < 5 || list.reduce((sum, step) => sum + (step[2] ?? 0), 0) >= (wait - work) / 2, 'the steps do not explain the wait')
}

// 6. The moods
const all = [...others, ...dishes]
for (const dish of all) must((isMain(dish) ? MOODS : ['sweet', 'savoury']).includes(moods[dish.id]), `${dish.id}: mood ${moods[dish.id]}`)
must(Object.keys(moods).length === all.length, 'moods.json holds a dish that is not in the cookbook')

// 8. The four photographs
assert.deepEqual(Object.keys(photos), ['pure-0', 'pure-1', 'pure-2', 'pure-3'])
for (const [key, { id, title, how, photo }] of Object.entries(photos)) {
  const dish = dishes.find((one) => one.id === id)
  must(dish?.meal === 'dinner' && `pure-${dish.stop}` === key && title.length <= 34 && how.length <= 92 && photo.includes(';'), `${key}: dish or words`)
}
must(new Set(Object.values(photos).map(({ id }) => moods[id])).size === 4, 'the four photographs share a mood')

if (wrong.length) {
  console.error(`${wrong.length} wrong\n${wrong.join('\n')}`)
  process.exit(1)
}

const print = (title, list) => {
  console.log(`\n${title}: ${list.length}`.padEnd(31) + 'stop 0     1     2     3   all')
  const row = (name, fits) => console.log(`  ${name.padEnd(27)}` + [0, 1, 2, 3].map((stop) => String(count(list, (dish) => fits(dish) && dish.stop === stop)).padStart(6)).join('') + String(count(list, fits)).padStart(6))
  row('lunch and dinner', isMain)
  for (const mood of MOODS) row(`  ${mood}`, (dish) => isMain(dish) && moods[dish.id] === mood)
  for (const meal of ['breakfast', 'snack']) for (const mood of ['sweet', 'savoury']) row(`${meal}, ${mood}`, (dish) => dish.meal === meal && moods[dish.id] === mood)
}
const olive = (food) => (food === 'oil' || food === 'sunflower_oil' ? 'olive_oil' : food)
const fits = others.filter((dish) => keys(dish).every((food) => pure.has(olive(food))))
const eatenRaw = fits.filter((dish) => dish.raw || rawList.includes(dish.id))
console.log(`${dishes.length} new dishes, ${mains.length} for lunch and dinner: ${vegan.length} vegan, ${noMeat} without meat. ${pure.size} of ${Object.keys(foods).length} foods are pure.`)
print('New', dishes)
print('All that is pure', [...dishes, ...fits.filter((dish) => !eatenRaw.includes(dish))])
console.log(`\nLeft out because something in it is eaten raw: ${eatenRaw.map((dish) => dish.id).join(' ') || 'none, the raw lists are not in this copy'}`)
