import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { openFoodFactsSearchUrl, searchOpenFoodFacts } from '../shared/openFoodFacts.ts'

const edge = readFileSync(new URL('../supabase/functions/food-lookup/index.ts', import.meta.url), 'utf8')
const webStore = readFileSync(new URL('../src/store/FoodStore.tsx', import.meta.url), 'utf8')

test('name search asks the Open Food Facts search service that still answers', () => {
  const url = openFoodFactsSearchUrl('coquerli')
  assert.equal(`${url.origin}${url.pathname}`, 'https://search.openfoodfacts.org/search')
  assert.equal(url.searchParams.get('q'), 'coquerli')
  for (const source of [edge, webStore]) {
    assert.doesNotMatch(source, /cgi\/search\.pl|api\/v2\/search/)
    assert.match(source, /searchOpenFoodFacts\(/)
  }
})

test('search hits without nutrition are completed from the product API, in hit order', async (t) => {
  const products: Record<string, unknown> = {
    '7623186001765': { product_name: 'Coquerli Poulet', nutriments: { 'energy-kcal_100g': 227, proteins_100g: 13, carbohydrates_100g: 1, fat_100g: 19 } },
    '7613356494893': { product_name: 'Nuggets poulet', nutriments: { 'energy-kcal_100g': 218, proteins_100g: 16, carbohydrates_100g: 15, fat_100g: 10 } },
    '7617027081276': { product_name: 'No values yet', nutriments: {} },
  }
  const requested: string[] = []
  t.mock.method(globalThis, 'fetch', async (input: string | URL) => {
    const url = String(input)
    requested.push(url)
    if (url.startsWith('https://search.openfoodfacts.org/')) {
      // The search index returns names only, never nutriments, and may repeat a code.
      return Response.json({ hits: Object.keys(products).concat('7623186001765', 'not-a-barcode').map((code) => ({ code, product_name: 'x' })) })
    }
    const code = url.match(/product\/(\d+)\.json/)?.[1] ?? ''
    if (code === '7613356494893') throw new TypeError('network down')
    return Response.json({ status: 1, code, product: products[code] })
  })

  const foods = await searchOpenFoodFacts('poulet')
  assert.deepEqual(foods.map((food) => [food.name, food.kcal_100, food.protein_100]), [['Coquerli Poulet', 227, 13]])
  assert.equal(requested.filter((url) => url.includes('/product/')).length, 3, 'one read per distinct valid barcode')
})

test('a label word in another language still finds the product, and symbols are not query syntax', async (t) => {
  const searched: string[] = []
  t.mock.method(globalThis, 'fetch', async (input: string | URL) => {
    const url = new URL(String(input))
    if (url.hostname === 'search.openfoodfacts.org') {
      const q = url.searchParams.get('q') ?? ''
      searched.push(q)
      return Response.json({ hits: q.includes(' OR ') ? [{ code: '7623186001765' }] : [] })
    }
    return Response.json({ status: 1, product: { product_name: 'Coquerli Poulet', nutriments: { 'energy-kcal_100g': 227, proteins_100g: 13, carbohydrates_100g: 1, fat_100g: 19 } } })
  })
  const foods = await searchOpenFoodFacts('Coquerli - Geflügel')
  assert.deepEqual(searched, ['Coquerli Geflügel', 'Coquerli OR Geflügel'])
  assert.equal(foods[0]?.name, 'Coquerli Poulet')
  assert.deepEqual(await searchOpenFoodFacts(' -- '), [])
})

test('a failed search reports failure so callers can say the provider is down', async (t) => {
  t.mock.method(globalThis, 'fetch', async () => new Response('Page temporarily unavailable', { status: 503 }))
  await assert.rejects(searchOpenFoodFacts('kiwi'))
})

test('an unknown or nutrition-less barcode is an answer, not an error status', () => {
  // Phones and the website show "lookup unavailable" for any non-2xx reply.
  assert.doesNotMatch(edge, /'not_found'[^\n]*\b404\)|\b422\)/)
  assert.match(edge, /state: 'not_found', barcode \}\)/)
  assert.match(edge, /state: providerState, barcode \}\)/)
})
