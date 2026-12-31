import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { foodFinder } from '../src/lib/cookbook/finder.ts'
import type { Cookbook, CookbookWords } from '../src/lib/cookbook/types.ts'
import type { IntroLanguage } from '../src/lib/introLanguage.ts'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const book: Pick<Cookbook, 'foods' | 'dishes'> = { foods: read('foods'), dishes: read('dishes') }
const finders = new Map<IntroLanguage, ReturnType<typeof foodFinder>>()
const finder = (language: IntroLanguage) => finders.get(language) ?? finders.set(language, foodFinder(book, read(`names/${language}`) as CookbookWords, language)).get(language)!

test('a pasted recipe becomes foods and grams, and what is a guess says so', () => {
  const { title, lines } = finder('en').read('Tomato pasta\n\nIngredients:\n- 200 g pasta\n- 1 tin chopped tomatoes\n2 tbsp olive oil\n2 eggs\n1 1/2 cups milk\n300 g dragon scales\nSalt\n\nMethod:\nBoil the pasta until it is soft and then drain it well in the sink.', 2)
  assert.equal(title, 'Tomato pasta')
  assert.deepEqual(lines.map(({ food, grams, isGuess }) => [food, grams, isGuess]), [
    ['pasta_dry', 200, false], ['pelati', 400, false], ['olive_oil', 27, false], ['egg', 110, false], ['milk', 200, true], [undefined, 0, true], ['salt', 1, true],
  ])
  assert.equal(lines[5].text, '300 g dragon scales', 'what nobody knows is shown, not dropped')
})

test('the nearest name is the right one, and water is no food', () => {
  const foods = (language: IntroLanguage, line: string) => finder(language).read(line, 2).lines.map(({ food }) => food)
  for (const [language, line, food] of [['en', '1 onion, chopped as fine as the celery', 'onion'], ['en', '100 g Greek yoghurt 10 %', 'greek10'], ['en', '100 g celery', 'celery'],
    ['ro', '3 cepe', 'onion'], ['ro', '100 g mango', 'mango']] as const) assert.deepEqual(foods(language, line), [food], line)
  for (const [language, line] of [['en', '200 ml water'], ['ro', '200 ml apă'], ['th', 'น้ำ 200 มล']] as const) assert.deepEqual(foods(language, line), [], line)
  for (const language of ['en', 'ro', 'th'] as const) {
    const names = read(`names/${language}`).foods as Record<string, string>
    const wrong = Object.keys(names).filter((key) => names[foods(language, `100 g ${names[key]}`)[0] ?? ''] !== names[key])
    assert.ok(wrong.length <= 1, `${language}: ${wrong.join(' ')}`)
  }
})

test('Romanian and Thai recipes are read too', () => {
  const foods = (language: IntroLanguage, text: string) => finder(language).read(text, 2).lines.map(({ food, grams }) => [food, grams])
  assert.deepEqual(foods('ro', '1 conservă de roșii\n2 căței de usturoi\n0,5 kg piept de pui\n2 ouă'), [['pelati', 400], ['garlic', 8], ['chicken_breast_raw', 500], ['egg', 110]])
  assert.deepEqual(foods('th', 'ข้าวสาร 200 กรัม\nไข่ 2 ฟอง\nน้ำปลา 1 ช้อนโต๊ะ'), [['rice_dry', 200], ['egg', 110], ['fish_sauce', 18]])
})

test('amounts as recipes write them', () => {
  const { amountIn } = finder('en')
  for (const [line, count, unit] of [['1 ½ cups milk', 1.5, 'cup'], ['1/2 onion', 0.5, undefined], ['2-3 cloves garlic', 2.5, 'clove'], ['1,5 kg potatoes', 1.5, 'kg'], ['200g rice', 200, 'g'], ['Salt', undefined, undefined]] as const) {
    const read = amountIn(line)
    assert.deepEqual([read.count, read.unit], [count, unit], line)
  }
})

test('a food is found by the start of its name, with and without accents', () => {
  assert.ok(finder('en').search('chickp').includes('chickpeas_tin'))
  assert.ok(finder('ro').search('naut').includes('chickpeas_tin'))
  assert.ok(finder('th').search('ไก่').includes('chicken_breast_raw'), 'the end of a Thai word names the animal')
  assert.ok(finder('th').search('ไข่').every((key) => key.includes('egg') || key === 'kaviar'), 'egg is not fat')
  assert.ok(finder('th').search('นม').every((key) => !key.includes('bread')), 'milk is not bread')
  assert.deepEqual(finder('en').search(''), [])
  assert.deepEqual(finder('en').search('zzzz'), [])
})

test('a line that names no food for sure is shown as it was pasted', () => {
  const one = (line: string) => finder('en').read(line, 2).lines.map(({ food, isUnsure }) => [food, isUnsure])
  for (const line of ['2 tbsp cashew butter', '200 g butter noodles', '6 tbsp satay sauce']) assert.ok(one(line).every(([food, isUnsure]) => !food || isUnsure), line)
  assert.deepEqual(one('500 g chicken'), [['chicken_breast_raw', true]], 'chicken may be any part of it')
  assert.deepEqual(one('2 tbsp butter'), [['butter', false]])
  for (const line of ['200 ml water', 'Serves 4', 'For the sauce:']) assert.deepEqual(one(line), [], line)
  assert.deepEqual(['Salt', '1 pinch of pepper', 'Salt and pepper to taste'].flatMap(one).filter(([food, isUnsure]) => !food || isUnsure), [], 'nobody has to look at salt')
  assert.ok(finder('en').read('1 pinch of cinnamon', 2).lines[0].grams >= 1, 'a pinch does not weigh nothing, or it would be lost when the recipe is saved')
})

/** Lines of real recipes, with the foods each one may become. A wrong food without a sign is what an allergy does not forgive, and so
 * is a line that goes missing. Where no food stands behind a line, a person has to look. The iPhone reads the same list in nine languages. */
test('no line of a real recipe becomes the wrong food without a sign', () => {
  for (const language of ['en', 'ro', 'th'] as const) {
    const lines = read('recipe-lines')[language] as [line: string, wanted: string][], wrong: string[] = []
    let right = 0
    for (const [line, allowed] of lines) {
      const found = finder(language).read(line, 2).lines, wanted = allowed.split('+').map((each) => each.split(' ')), sure = found.flatMap(({ food, isUnsure }) => food && !isUnsure ? [food] : [])
      const isRead = found.length > 0 && sure.length === found.length
      const isRight = allowed === '-' ? !found.length : isRead && sure.length === wanted.length && sure.every((food, i) => wanted[i].includes(food))
      const isShown = allowed === '-' ? found.every(({ food }) => !food) : found.length > 0 && !isRead && sure.every((food) => wanted.some((each) => each.includes(food)))
      if (isRight) right++
      else if (!isShown) wrong.push(`${line} becomes ${found.map(({ food }) => food)}`)
    }
    assert.deepEqual(wrong, [], language)
    const known = lines.filter(([, allowed]) => allowed).length
    assert.ok(right > .9 * known, `${language}: ${right} of ${known}`)
  }
})

/** Whole pages, with the foods that are sure and what a person has to look at: a food that only a step names is asked about, one of
 * the list is not. The spoons of the other six languages are known on the iPhone only. */
test('nothing a pasted page names goes missing, and a normal page asks next to nothing', () => {
  for (const [language, page, sure, asked] of read('recipe-lines').pages as [IntroLanguage, string, string, string][]) {
    const { lines } = finder(language).read(page, 2), keys = (isSure: boolean) => lines.flatMap(({ food, isUnsure, text }) => ((!!food && !isUnsure) === isSure ? [food ?? text] : [])).sort()
    const wanted = [sure.split(' '), asked ? asked.split(', ') : []].map((each) => each.sort()), name = `${language}: ${page.split('\n')[0]}`
    if (['en', 'ro', 'th'].includes(language)) assert.deepEqual([keys(true), keys(false)], wanted, name)
    else assert.deepEqual([...keys(true), ...keys(false)].sort(), wanted.flat().sort(), name)
  }
})

test('a thousand grams, a pack, a handful and drained beans weigh what they weigh', () => {
  const grams = (language: IntroLanguage, line: string) => finder(language).read(line, 2).lines.map(({ food, grams: each, isGuess }) => [food, each, isGuess])
  for (const [language, line, food, amount, isGuess] of [
    ['en', '1,000 g potatoes', 'potato_raw', 1000, false], ['en', '1.000 g potatoes', 'potato_raw', 1000, false], ['en', '1 000 g potatoes', 'potato_raw', 1000, false], ['en', '1,5 kg potatoes', 'potato_raw', 1500, false],
    ['ro', '1.000 g cartofi', 'potato_raw', 1000, false], ['th', 'แป้งสาลี 1,000 กรัม', 'flour', 1000, false], ['en', '2 x 200 g salmon fillets', 'salmon_raw', 400, false],
    ['en', '1 pack bacon', 'bacon', 150, true], ['en', '1 loaf of bread', 'bread', 100, true], ['en', '1 jar olives', 'olives', 150, true], ['en', '1 bag of carrots', 'carrot', 120, true], ['en', '1 pack butter (200 g)', 'butter', 200, true],
    ['en', 'handful of almonds', 'almond', 30, true], ['ro', '2 mâini de nuci', 'walnut', 60, true], ['en', '10 cherry tomatoes', 'tomato', 220, true], ['en', '240 g chickpeas, drained', 'chickpeas_tin', 240, false],
    ['en', '2 tbsp olive oil', 'olive_oil', 27, false], ['en', '2 slices of bread', 'bread', 80, false], ['en', '2 eggs', 'egg', 110, false],
  ] as const) assert.deepEqual(grams(language, line), [[food, amount, isGuess]], line)
})

test('"or" is a choice, and somebody has to make it', () => {
  const one = (line: string) => finder('en').read(line, 2).lines.map(({ food, isUnsure }) => [food, isUnsure])
  for (const [line, food] of [['2 corn or flour tortillas', 'corn_tortilla'], ['1 tbsp olive or rapeseed oil', 'olive_oil'], ['100 g butter or margarine', 'butter'], ['200 g tofu or prawns', 'tofu']]) assert.deepEqual(one(line), [[food, true]], line)
  for (const [line, food] of [['2 or 3 onions', 'onion'], ['Salt or more to taste', 'salt']]) assert.deepEqual(one(line), [[food, false]], line)
})

test('every name of a food is read as that food, and so is what else people call it', () => {
  for (const language of ['en', 'ro', 'th', 'de', 'de-CH', 'it', 'es', 'pt', 'ja']) {
    const words = read(`names/${language}`) as CookbookWords, { read: readRecipe } = foodFinder(book, words, language as IntroLanguage), also = Object.entries(words.recipe.also)
    assert.deepEqual(also.filter(([key]) => !book.foods[key]), [], language)
    const called = new Map(Object.keys(book.foods).map((key) => [key, [words.foods[key], ...words.recipe.also[key]?.split(', ') ?? []]]))
    const wrong = [...called].flatMap(([, names]) => names).filter((name) => {
      const [found, more] = readRecipe(`100 g ${name}`, 2).lines
      return more || !found?.food || found.isUnsure || !called.get(found.food)!.includes(name)
    })
    assert.deepEqual(wrong, [], language)
  }
})
