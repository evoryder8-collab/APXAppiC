import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { foodFinder } from '../src/lib/cookbook/finder.ts'
import type { Cookbook, CookbookWords } from '../src/lib/cookbook/types.ts'
import type { IntroLanguage } from '../src/lib/introLanguage.ts'

const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const book: Pick<Cookbook, 'foods' | 'dishes'> = { foods: read('foods'), dishes: read('dishes') }
const finder = (language: IntroLanguage) => foodFinder(book, read(`names/${language}`) as CookbookWords, language)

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
