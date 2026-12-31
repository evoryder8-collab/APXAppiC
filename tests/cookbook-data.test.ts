import assert from 'node:assert/strict'
import { readdirSync, readFileSync } from 'node:fs'
import test from 'node:test'
import { simpleDish, simpleId } from '../src/lib/cookbook/simple.ts'
import { ALLERGENS, APPLIANCES, CAUTIONS, type Cookbook, type CookbookDish, type CookbookFood } from '../src/lib/cookbook/types.ts'
import { cookbookFoodsSQL, foodsSQL, target } from '../tools/cookbook/foods-sql.mjs'

const read = <T,>(name: string): T => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const foods = read<Record<string, CookbookFood>>('foods')
const dishes = read<CookbookDish[]>('dishes')
const actions = read<Cookbook['actions']>('actions'), simple = read<Cookbook['simple']>('simple')

const LANGUAGES = ['de', 'de-CH', 'en', 'es', 'it', 'ja', 'pt', 'ro', 'th']
const FLESH = ['meat', 'fish', 'crustacean', 'mollusc']
const TAGS = [...ALLERGENS, ...'meat beef pork veg fruit honey alcohol rennet red processed whole oily sweet ultra offal flour'.split(' ')]
/** Every tag that a dish must own up to: those of its foods, and what the dish itself may hold. */
const holds = (dish: CookbookDish) => new Set([...dish.contains, ...dish.foods.flatMap(([key]) => foods[key].tags)])
const wrongFoods = (wrong: (food: CookbookFood, has: (tag: string) => boolean) => boolean) =>
  Object.entries(foods).filter(([, food]) => wrong(food, tag => food.tags.includes(tag))).map(([key]) => key)
const wrongDishes = (wrong: (dish: CookbookDish, has: Set<string>) => boolean) =>
  dishes.filter(dish => wrong(dish, holds(dish))).map(dish => dish.id)

test('every food of a dish is known and has an amount', () => {
  assert.ok(dishes.length > 2000)
  assert.deepEqual(dishes.flatMap(dish => dish.foods.filter(([key, grams]) => !foods[key] || !(grams > 0)).map(([key]) => `${dish.id} ${key}`)), [])
})

test('a dish names every allergen of its foods', () => {
  assert.deepEqual(dishes.flatMap(dish => [...holds(dish)].filter(tag => ALLERGENS.includes(tag) && !dish.contains.includes(tag)).map(tag => `${dish.id} ${tag}`)), [])
  assert.deepEqual(wrongDishes(dish => dish.contains.some(tag => !ALLERGENS.includes(tag))), [])
})

test('a vegetarian dish holds no flesh, a vegan dish nothing of an animal', () => {
  const animal = [...FLESH, 'milk', 'egg', 'honey']
  assert.deepEqual(wrongDishes((dish, has) => !!dish.diet && FLESH.some(tag => has.has(tag))), [])
  assert.deepEqual(wrongDishes((dish, has) => dish.diet === 'vegan' && (animal.some(tag => has.has(tag)) || dish.foods.some(([key]) => foods[key].animal))), [])
  assert.deepEqual(wrongDishes((dish, has) => !dish.diet && !FLESH.some(tag => has.has(tag))), [], 'a dish without flesh says so')
  assert.deepEqual(wrongFoods((food, has) => !!food.animal !== animal.some(has)), [])
})

test('rennet and alcohol in a food are flags on the dish', () => {
  assert.deepEqual(wrongDishes((dish, has) => has.has('rennet') !== !!dish.rennet), [])
  assert.deepEqual(wrongDishes((dish, has) => has.has('alcohol') && !dish.alcohol), [])
})

test('every food that needs a caution has it, and every language has the sentence', () => {
  const kinds: Record<string, RegExp> = {
    broad_beans: /broad bean|falafel/i, blood_thinners: /natto/i, grapefruit: /grapefruit|pomelo/i, iodine: /^dashi|kombu|wakame|hijiki/i,
    vitamin_a: /liver|haggis/i, choking: /(peanuts|almonds|walnuts|pecans|cashews|hazelnuts|brazil nuts|pistachios)$|popcorn|mochi/i,
  }
  assert.deepEqual(Object.keys(kinds), [...CAUTIONS])
  const names = read<{ foods: Record<string, string> }>('names/en').foods
  for (const [kind, name] of Object.entries(kinds)) {
    assert.deepEqual(Object.keys(foods).filter(key => name.test(names[key]) && foods[key].caution !== kind), [], kind)
  }
  assert.deepEqual(wrongFoods(({ caution }) => !!caution && !CAUTIONS.includes(caution)), [])
  for (const language of LANGUAGES) {
    const { cautions } = read<{ cautions: Record<string, string> }>(`names/${language}`)
    assert.deepEqual(Object.keys(cautions), [...CAUTIONS], language)
    assert.match(cautions.broad_beans, /G6PD/, language)
  }
  // A note is English only, and it stays when the food is swapped away.
  assert.deepEqual(wrongDishes(({ note = '' }) => /favism|G6PD|blood thinner|warfarin|medicine|iodine|thyroid|vitamin A\b|\bchok|under five/i.test(note)), [])
})

test('what the app lays next to a dish by itself needs no caution and holds no nuts', () => {
  const sides = [...new Set(read<{ sides: string[] }[]>('kitchens').flatMap(kitchen => kitchen.sides))]
  assert.ok(sides.length > 10)
  assert.deepEqual(sides.filter(key => foods[key].caution || foods[key].tags.some(tag => ['nuts', 'peanut'].includes(tag))), [])
  assert.deepEqual(Object.keys(foods).filter(key => /liver$|gizzard|tripe|heart$|haggis/.test(key) && key !== 'palm_heart' && !foods[key].tags.includes('offal')), [])
})

test('no name calls the roast chicken bought', () => {
  // Whoever leaves out gluten, milk, soy, mustard or celery gets plain cooked breast in these dishes.
  const chicken = dishes.filter(dish => dish.foods.some(([key]) => ['rot_breast', 'rot_thigh', 'rotisserie_all', 'chicken_shop'].includes(key)))
  assert.ok(chicken.length > 100)
  for (const language of LANGUAGES) {
    const names = read<{ dishes: Record<string, string> }>(`names/${language}`)
    assert.deepEqual(chicken.map(({ id }) => names.dishes[id]).filter(name =>
      /bought|rotisserie|gekauft|grillhähnchen|grillpoulet|comprad|comprat|de compra|rotisor|市販|お店|จากร้าน/i.test(name)), [], language)
  }
})

test('a name promises coffee, vanilla or a cheese only when the list holds it', () => {
  const names = read<{ dishes: Record<string, string> }>('names/en').dishes
  const promised: Record<string, RegExp> = {
    coffee_instant: /coffee(?! ceremony)|espresso/i, vanilla: /vanilla/i, orange_blossom_water: /orange blossom/i, chipotle: /chipotle/i,
    quince_paste: /quince paste/i, zaatar: /za'atar/i, gruyere: /gruy/i, soy_drink: /glass of soy/i,
    // No food of the book, so no name may promise them.
    none: /comté|curry lea|lovage|\bcress|hogweed|golpar|poppy|annatto|achiote|ginseng|jujube|baby chicken|pretzel/i,
  }
  assert.deepEqual(dishes.flatMap(dish => Object.entries(promised)
    .filter(([key, word]) => word.test(names[dish.id]) && !dish.foods.some(([food]) => food === key)).map(([key]) => `${dish.id} ${key}`)), [])
})

test('tags are known and do not contradict each other', () => {
  assert.deepEqual(wrongFoods(food => food.tags.some(tag => !TAGS.includes(tag)) || new Set(food.tags).size < food.tags.length), [])
  assert.deepEqual(wrongFoods((food, has) => has('veg') && (has('fruit') || food.kind === 'pulse' || food.kind === 'starch')), [])
  for (const key of ['potato', 'chickpeas', 'lentils', 'orange_juice', 'raisins', 'dates']) {
    assert.ok(foods[key] && !foods[key].tags.some(tag => tag === 'veg' || tag === 'fruit'), `${key} does not count towards the 400 g`)
  }
  // A meat stock or a spoon of lard is no portion of red meat.
  assert.deepEqual(wrongFoods((_, has) => (has('beef') || has('pork')) && !has('red')).sort(), ['bone_broth_ns', 'curry_roux', 'lard', 'okonomi_sauce', 'ramen'])
  assert.deepEqual(wrongFoods((_, has) => (has('red') || has('processed')) && !has('meat')), [])
  assert.deepEqual(wrongFoods((_, has) => has('oily') && !has('fish')), [])
  assert.deepEqual(wrongFoods((food, has) => has('sweet') && !(food.sugar === undefined || food.sugar > 0)), [])
})

test('energy adds up, or the reason is known', () => {
  const known = {
    alcohol: ['wine_red', 'wine_white', 'beer', 'cider', 'sake', 'mirin', 'fondue_mix'],
    acids: ['vinegar', 'cider_vinegar', 'rice_vinegar', 'wine_vinegar', 'lemon_juice', 'lime_juice'],
    ownFactors: ['mung_cooked', 'black_beans_tin', 'pinto_tin', 'papad', 'moringa', 'pepper_black', 'nettle_blanched', 'yellowtail_raw'],
    noFibreInTable: ['lemongrass', 'methi_leaves'],
    roundedLabel: ['roasted_pepper_jar', 'curry_paste_vegan', 'bean_paste'],
  }
  const off = wrongFoods(food => {
    const parts = 4 * food.protein + 4 * food.carbs + 9 * food.fat + 2 * food.fibre
    return Math.abs(food.kcal - parts) > Math.max(10, 0.1 * food.kcal)
  })
  assert.deepEqual(off.sort(), Object.values(known).flat().sort())
})

test('the values of a food are possible', () => {
  assert.deepEqual(wrongFoods(food => [food.kcal, food.protein, food.carbs, food.fat, food.fibre, food.salt].some(value => !(value >= 0))
    || food.protein + food.carbs + food.fat + food.fibre + food.salt > 101
    || (food.sugar ?? 0) > food.carbs + 0.05 || (food.saturated ?? 0) > food.fat + 0.05), [])
  assert.ok(foods.rice_cooked.salt < 0.05 && foods.chicken_leg_roast.salt > 0.8 && foods.branza_vaci.salt < 0.2)
})

test('a source is a table we may use, or the food says that it is an estimate', () => {
  const tables = ['Swiss Food Composition Database (FSVO)', 'Canadian Nutrient File', 'Standard Tables of Food Composition in Japan (MEXT)',
    'USDA FoodData Central', 'BLS 4.0, Max Rubner-Institut', 'Norwegian Food Composition Table (Matvaretabellen)', 'UK CoFID 2021',
    'Livsmedelsdatabasen, Swedish Food Agency', 'Fineli, THL', 'New Zealand Food Composition Database', 'Frida, DTU National Food Institute',
    'Australian Food Composition Database', 'ISGEM, Matís', 'TACO, Tabela Brasileira de Composição de Alimentos (NEPA, UNICAMP)']
  const plain = ['Pure fat, by definition', 'Salt, by definition']
  assert.deepEqual(wrongFoods(({ source }) => !source.startsWith('Estimate ') && !plain.includes(source)
    && !tables.some(table => source.startsWith(`${table}: `) && source.length > table.length + 2)), [])
})

test('a pack is a shop size with the days it keeps', () => {
  assert.deepEqual(wrongFoods(({ pack }) => !!pack && !(pack.grams >= 20 && pack.grams <= 1500 && Number.isInteger(pack.days) && pack.days >= 1 && pack.days <= 21)), [])
  assert.deepEqual(wrongFoods(food => (food.unit === 'tin' || food.unit === 'pouch' && food.pack !== undefined) && food.pack?.grams !== food.unitGrams), [])
  for (const key of ['chickpeas_tin', 'yog', 'feta', 'cream', 'coconut_milk', 'parsley', 'cabbage']) assert.ok(foods[key].pack, `${key} comes in a pack`)
  for (const key of ['rice_dry', 'oil', 'salt', 'pepper_black']) assert.equal(foods[key].pack, undefined)
})

test('the server rows are written from the foods and names of today', () => {
  const { sql, rows, unnamed } = cookbookFoodsSQL()
  assert.deepEqual(unnamed, [], 'every food has an English name')
  assert.equal(rows, Object.keys(foods).length)
  assert.equal(new Set(Object.values(foods).map(food => food.id)).size, rows)
  assert.ok(readFileSync(target, 'utf8') === sql, 'foods.json or a name changed: run node tools/cookbook/foods-sql.mjs')
  const names = Object.values(read<{ foods: Record<string, string> }>('names/en').foods).map(name => name.toLowerCase())
  assert.equal(new Set(names).size, names.length, 'two foods share a name')
})

test('a server row keeps its quotes, its unit and its gaps', () => {
  const egg = { ...foods.egg, sugar: undefined, source: "Table: it's 1" }
  const { sql, unnamed } = foodsSQL({ egg, spoon: { ...egg, unit: 'tablespoon', unitGrams: 15 }, new: egg }, { en: { egg: "Hen's egg", spoon: 'Spoon' }, de: { egg: 'Ei' } })
  assert.ok(sql.includes(`'Hen''s egg', '{"en":"Hen''s egg","de":"Ei"}'`))
  assert.match(sql, /9\.8, 0, null, 2\.6, 0\.4, null, 55, 'Table: it''s 1'\)/)
  assert.match(sql, /'spoon', .*, 15, null, 'Table/)
  assert.deepEqual(unnamed, ['new'])
})

test('the food search leaves the cookbook rows out and is otherwise the one before', () => {
  const body = (file: string) => readFileSync(new URL(`../supabase/migrations/${file}`, import.meta.url), 'utf8')
    .match(/create or replace function public\.search_food_catalog[\s\S]*?\$function\$;/)![0]
  const condition = "      and coalesce(f.provider_product_id, '') not like 'fitr-kitchen:%'\n"
  const now = body('20261230131000_search_leaves_out_kitchen_rows.sql')
  assert.ok(now.includes(condition))
  assert.equal(now.replace(condition, ''), body('20261108181100_spicy_pork_leg_soup.sql'))
})

test('every dish has a photo, and every photo belongs to one dish: a dinner of its place, the meat-free second one, the dish it is named after, or a simple plate', () => {
  assert.deepEqual(wrongDishes(({ photo }) => !photo), [])
  const files = dishes.map(dish => `${dish.photo}.avif`), tools = APPLIANCES.map(tool => `tool-${tool}.avif`)
  assert.deepEqual(wrongDishes(({ id, photo, kitchen, stop, diet }) => !!photo && photo !== `${kitchen}-${stop}` && !(photo === `${kitchen}-${stop}v` && diet) && photo !== id.toLowerCase()), [])
  assert.equal(new Set(files).size, files.length)
  const there = readdirSync(new URL('../public/meal-photos/', import.meta.url))
  const { proteins, sides, greens, kitchens } = simple, of = (parts: object) => Object.keys(parts)
  const plates = of(proteins).flatMap(protein => of(sides).flatMap(side => of(greens).flatMap(green => of(kitchens).flatMap(kitchen => [0, 1, 2, 3].map(stop =>
    simpleDish(simpleId({ protein, side, green, kitchen, stop } as Parameters<typeof simpleId>[0]), { dishes, foods, actions, simple })!.photo)))))
  const simpler = [...new Set(plates)].map(photo => `${photo}.avif`)
  assert.deepEqual(there.filter(name => name.endsWith('.avif')).sort(), [...files, ...tools, ...simpler].sort())
  assert.deepEqual(there.filter(name => /-\d+\.webp$|^layers/.test(name)), [], 'no cut piece of a photo is ever shown')
})
