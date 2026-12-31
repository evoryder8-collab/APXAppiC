import assert from 'node:assert/strict'
import { describe, test } from 'node:test'
import { build } from 'vite'
import dishes from '../shared/cookbook/dishes.json' with { type: 'json' }
import foods from '../shared/cookbook/foods.json' with { type: 'json' }
import shared from '../shared/cookbook/merge-cases.json' with { type: 'json' }
import { answersOn, mergePlan, sameJSON } from '../src/lib/cookbook/mergePlan.ts'
import {
  changePlan, endPlan, NO_PLAN, storedPlan, syncPlan, type PlanRecord, type PlanRow, type PlanServer, type SaveReply,
} from '../src/lib/cookbook/planStore.ts'
import type { Cookbook, MealPlan, PlannedDish } from '../src/lib/cookbook/types.ts'
import { launchChrome } from './fixtures/browser.ts'

const book = { foods, dishes } as unknown as Cookbook
const TODAY = '2026-12-30'
type Fields = Record<string, unknown>

/** Sets fields by path, the way merge-cases.json describes them. */
function filled(plan: MealPlan, fields: Fields = {}): MealPlan {
  const next = structuredClone(plan) as unknown as Fields
  for (const [path, value] of Object.entries(fields)) {
    const keys = path.split('.'), last = keys.pop()!
    const place = keys.reduce((at, key) => (at[key] ??= {}) as Fields, next)
    if (value === null) delete place[last]
    else place[last] = value
  }
  const named = (value: unknown): unknown => typeof value === 'string' && value.startsWith('@') ? (shared.meals as Fields)[value.slice(1)]
    : Array.isArray(value) ? value.map(named)
      : value && typeof value === 'object' ? Object.fromEntries(Object.entries(value).map(([key, each]) => [key, named(each)])) : value
  const plain = named(next) as MealPlan
  plain.days = Object.fromEntries(Object.entries(plain.days).filter(([, meals]) => Object.keys(meals).length))
  return plain
}
const START = filled(shared.start as unknown as MealPlan)
const nuts = (meal: PlannedDish) => dishes.find(({ id }) => id === meal.dish)?.contains.includes('nuts')
  || meal.foods.some(([key]) => (foods as unknown as Cookbook['foods'])[key]?.tags.includes('nuts'))
const meals = (plan: MealPlan) => Object.values(plan.days).flatMap((day) => Object.values(day))

describe('two devices changed the same plan', () => {
  for (const each of shared.cases as { name: string; base?: Fields | null; mine: Fields; theirs: Fields; merged: Fields }[]) {
    test(each.name, () => {
      const base = filled(START, each.base ?? {})
      assert.deepEqual(mergePlan(each.base === null ? null : base, filled(base, each.mine), filled(base, each.theirs), book), filled(base, each.merged))
    })
  }

  test('no dish of the cookbook that holds nuts comes back after someone left nuts out', () => {
    const lunch = (dish: typeof dishes[number]) => ({ dish: dish.id, foods: dish.foods, way: 'original' }) as unknown as PlannedDish
    const mine = { ...START, days: Object.fromEntries(dishes.map((dish) => [dish.id, { lunch: lunch(dish) }])) }
    const kept = mergePlan(START, mine, filled(START, { 'answers.leaveOut': ['nuts'] }), book)
    const holding = dishes.filter((dish) => nuts(lunch(dish)))
    assert.ok(holding.length > 100)
    assert.deepEqual(meals(kept).filter(nuts), [])
    assert.equal(meals(kept).length, dishes.length - holding.length, 'only those with nuts go')
  })
})

/** Answers like save_meal_plan and end_meal_plan. tests/server-database.test.ts runs two devices on the real ones. */
class Server implements PlanServer {
  row: PlanRow | null = null
  ended = new Set<string>()
  down = false
  closed = false
  saves = 0
  /** Something that happens while a request is on its way. */
  meanwhile?: () => void
  loseReply = false
  private async arrive() {
    await Promise.resolve()
    if (this.down) throw new Error('Failed to fetch')
    const now = this.meanwhile
    this.meanwhile = undefined
    now?.()
  }
  async read() { await this.arrive(); return { row: structuredClone(this.row), allowed: !this.closed } }
  async end(id: string) { await this.arrive(); this.ended.add(id); if (this.row?.id === id) this.row = null }
  async save(id: string, revision: number, plan: MealPlan): Promise<SaveReply> {
    await this.arrive()
    if (this.closed) return 'closed'
    this.saves += 1
    const accepted = this.row?.id === id ? this.row.revision === revision && this.row.plan.v <= plan.v : !this.row && !this.ended.has(id)
    if (accepted) this.row = { id, revision: (this.row?.revision ?? 0) + 1, plan: JSON.parse(JSON.stringify(plan)) as MealPlan }
    if (this.loseReply) { this.loseReply = false; throw new Error('Failed to fetch') }
    return { accepted, row: structuredClone(this.row) }
  }
}

/** One device: what it stores survives as text, the way localStorage keeps it. */
class Device {
  stored = JSON.stringify(NO_PLAN)
  server: Server
  constructor(server: Server) { this.server = server }
  load = () => JSON.parse(this.stored) as PlanRecord
  store = (record: PlanRecord) => { this.stored = JSON.stringify(record) }
  active = () => true
  get sees() { return storedPlan(this.load()) }
  change(fields: Fields) { this.store(changePlan(this.load(), (plan) => filled(plan ?? START, fields), TODAY)) }
  end() { this.store(endPlan(this.load())) }
  sync = () => syncPlan(this, this.server, async () => book)
}

async function twoDevices() {
  const server = new Server(), phone = new Device(server), laptop = new Device(server)
  phone.change({})
  await phone.sync()
  await laptop.sync()
  assert.deepEqual(laptop.sees.plan, START)
  return { server, phone, laptop }
}

test('what two tabs answered at the same time is all there, and an untouched list stays as it stands', () => {
  const seen = { ...START.answers, leaveOut: ['soy', 'milk'], appliances: ['hob', 'oven'] } as MealPlan['answers']
  const on = (now: object, theirs: object) => answersOn(seen, { ...seen, ...now }, { ...seen, ...theirs })
  assert.deepEqual(on({ leaveOut: ['egg', 'soy', 'milk'] }, { leaveOut: ['nuts', 'soy', 'milk'], stop: 4 }), { ...seen, leaveOut: ['egg', 'soy', 'milk', 'nuts'], stop: 4 })
  assert.deepEqual(on({ leaveOut: ['soy'] }, { leaveOut: ['egg', 'soy', 'milk'] }).leaveOut, ['egg', 'soy'], 'taken off here, added there')
  assert.deepEqual(on({ leaveOut: ['milk', 'soy'] }, {}), seen, 'off and on again')
  assert.deepEqual(on({ appliances: ['oven'] }, { appliances: ['hob', 'oven', 'grill'], leaveOut: ['soy', 'milk', 'newer'] }), { ...seen, appliances: ['oven', 'grill'], leaveOut: ['soy', 'milk', 'newer'] })
  assert.deepEqual(on({ leaveOut: ['egg', 'soy', 'milk'] }, { leaveOut: ['soy', 'milk', 'newer'] }).leaveOut, ['egg', 'soy', 'milk', 'newer'], 'an allergen only a newer app knows')
})

describe('a plan on this device and on the server', () => {
  test('a change made without a connection is there after a restart and goes out later', async () => {
    const { server, phone, laptop } = await twoDevices()
    server.down = true
    phone.change({ 'days.2026-12-31.lunch': '@sardines' })
    await assert.rejects(phone.sync())
    assert.equal(phone.sees.plan?.days['2026-12-31'].lunch?.dish, 'BR101')
    assert.equal(phone.sees.waiting, true)
    server.down = false
    await phone.sync()
    await laptop.sync()
    assert.equal(phone.sees.waiting, false)
    assert.deepEqual(laptop.sees.plan, phone.sees.plan)
  })

  test('a nut allergy from the new phone survives the old phone that comes back and saves', async () => {
    const { server, phone, laptop } = await twoDevices()
    laptop.change({ 'days.2026-12-31.dinner': '@nut sauce', 'days.2027-01-01.lunch': '@yoghurt soup with walnuts', 'days.2027-01-01.snack': '@sardines' })
    phone.change({ 'answers.leaveOut': ['nuts'], 'days.2026-12-31.lunch': '@sardines', 'days.2026-12-31.dinner': '@steak' })
    await phone.sync()
    await laptop.sync()
    await phone.sync()
    for (const plan of [server.row!.plan, phone.sees.plan!, laptop.sees.plan!]) {
      assert.deepEqual(plan.answers.leaveOut, ['nuts'])
      assert.deepEqual(meals(plan).filter(nuts), [])
      assert.equal(plan.days['2027-01-01'].snack?.dish, 'BR101', 'what else the old phone planned is kept')
    }
  })

  test('a reply that got lost changes nothing the second time', async () => {
    const { server, phone } = await twoDevices()
    server.loseReply = true
    phone.change({ seed: 8 })
    await assert.rejects(phone.sync())
    phone.change({ 'bought.2026-12-30': ['onion', 'salt'] })
    await phone.sync()
    assert.deepEqual(server.row!.plan, filled(START, { seed: 8, 'bought.2026-12-30': ['onion', 'salt'] }))
    assert.equal(phone.sees.waiting, false)
  })

  test('a change made while a save is on its way is sent after it, and undoing it is too', async () => {
    const { server, phone } = await twoDevices()
    phone.change({ seed: 8 })
    server.meanwhile = () => phone.change({ seed: 7 })
    await phone.sync()
    assert.equal(server.row!.plan.seed, 7)
    assert.equal(phone.sees.plan?.seed, 7)
    assert.equal(phone.sees.waiting, false)
  })

  test('a read that began before a change does not take it back', async () => {
    const { server, phone, laptop } = await twoDevices()
    laptop.change({ seed: 9 })
    await laptop.sync()
    server.meanwhile = () => phone.change({ 'bought.2026-12-30': [] })
    await phone.sync()
    assert.deepEqual(phone.sees.plan?.bought['2026-12-30'], [])
    await phone.sync()
    assert.deepEqual([server.row!.plan.seed, server.row!.plan.bought['2026-12-30']], [9, []])
  })

  test('a slow read does not take back what another tab saved since', async () => {
    const { server, phone } = await twoDevices()
    const newer = { ...phone.load().row!, revision: 2, plan: filled(START, { seed: 9 }) }
    server.meanwhile = () => phone.store({ ...phone.load(), row: newer })
    await phone.sync()
    assert.equal(phone.sees.plan?.seed, 9)
  })

  test('ending works without a connection, and a late change of another device does not bring the plan back', async () => {
    const { server, phone, laptop } = await twoDevices()
    server.down = true
    phone.end()
    assert.equal(phone.sees.plan, null)
    await assert.rejects(phone.sync())
    server.down = false
    await phone.sync()
    laptop.change({ seed: 8 })
    await laptop.sync()
    assert.deepEqual([server.row, laptop.sees.plan, phone.sees.plan, laptop.sees.waiting], [null, null, null, false])
    laptop.change({ seed: 10 })
    await laptop.sync()
    assert.equal(server.row!.plan.seed, 10, 'the next plan starts')
  })

  test('two devices start a plan without knowing of each other: one plan runs, and nobody loses an allergy or a recipe', async () => {
    const server = new Server(), phone = new Device(server), laptop = new Device(server)
    const recipe = { id: '7c1d2a90-8f45-4b6e-a1c3-2e9b0d4f6a21', name: 'Lentil pan', serves: 2, meal: 'lunch', foods: [] }
    phone.change({ seed: 1 })
    laptop.change({ seed: 2, 'answers.leaveOut': ['nuts'], 'answers.diet': 'pescatarian', recipes: [recipe], days: { [TODAY]: { dinner: '@sardines' } } })
    await phone.sync()
    await laptop.sync()
    const { answers, seed, recipes, days } = server.row!.plan
    assert.deepEqual([seed, answers.leaveOut, answers.diet, recipes.at(-1), days], [1, ['nuts'], 'pescatarian', recipe, {}])
    assert.deepEqual(laptop.sees.plan, server.row!.plan)
  })

  test('an old change to a plan that was replaced takes no allergen off the new one and brings no old answer back', async () => {
    const { server, phone, laptop } = await twoDevices()
    phone.change({ 'answers.leaveOut': ['nuts', 'egg'], 'answers.diet': 'pescatarian', days: {} })
    await phone.sync()
    await laptop.sync()
    laptop.change({ 'answers.leaveOut': ['egg'] })
    phone.end()
    phone.change({ 'answers.leaveOut': ['nuts'], days: {} })
    await phone.sync()
    await laptop.sync()
    assert.deepEqual([server.row!.plan.answers.leaveOut, server.row!.plan.answers.diet], [['nuts'], 'everything'])
    assert.equal(laptop.sees.waiting, false)
  })

  test('a plan of a newer app is neither shown, changed nor overwritten, and what waits here is kept', async () => {
    const { server, phone, laptop } = await twoDevices()
    phone.change({ seed: 8 })
    const newer = { ...server.row!, revision: 2, plan: { ...START, v: 2, courses: [] } as unknown as MealPlan }
    server.row = structuredClone(newer)
    await phone.sync()
    await laptop.sync()
    for (const device of [phone, laptop]) {
      assert.deepEqual([device.sees.plan, device.sees.needsNewerApp], [null, true])
      const before = device.stored
      device.change({ seed: 11 })
      device.end()
      assert.equal(device.stored, before)
      await device.sync()
    }
    assert.deepEqual(server.row, newer)
    assert.equal(phone.load().unsent?.plan.seed, 8)
  })

  test('a plan that lost a part of itself is not shown and not changed, but can be ended', async () => {
    const { answers: { guests: _, ...answers }, ...rest } = START, { recipes: _recipes, ...noRecipes } = START, { days: _days, ...noDays } = START
    for (const damaged of [{ v: 1 }, { ...rest, answers }, noRecipes, noDays]) {
      const { server, phone, laptop } = await twoDevices()
      server.row = { ...server.row!, revision: 2, plan: damaged as unknown as MealPlan }
      await phone.sync()
      assert.deepEqual([phone.sees.plan, phone.sees.isBroken, phone.sees.needsNewerApp], [null, true, false])
      phone.change({ seed: 8 })
      assert.equal(phone.load().unsent, null)
      phone.end()
      await phone.sync()
      assert.deepEqual([server.row, phone.sees.isBroken], [null, false])
      assert.equal(laptop.sees.isBroken, false)
    }
  })

  test('the gate closes: nothing is saved, nothing is lost, and it goes out when the gate opens', async () => {
    const { server, phone } = await twoDevices()
    server.closed = true
    phone.change({ seed: 8 })
    await phone.sync()
    assert.deepEqual([phone.sees.allowed, phone.sees.plan?.seed, server.row!.plan.seed], [false, 8, 7])
    server.closed = false
    await phone.sync()
    assert.deepEqual([phone.sees.allowed, server.row!.plan.seed], [true, 8])
  })

  test('days and shopping lists older than eight weeks go, so a plan never outgrows the server', () => {
    const device = new Device(new Server())
    device.change({ 'days.2026-11-03.dinner': '@steak', 'days.2026-11-04.dinner': '@steak', 'bought.2026-11-03': ['onion'] })
    assert.deepEqual(Object.keys(device.sees.plan!.days).sort(), ['2026-11-04', '2026-12-30', '2026-12-31'])
    assert.deepEqual(Object.keys(device.sees.plan!.bought), ['2026-12-30'])
  })

  test('boxes stay as long as one is there, and thirty days after the last one is gone', () => {
    const device = new Device(new Server())
    const pot = (id: string, day: string, ...gone: (string | null)[]) => ({
      id, dish: 'RO103', meal: 'lunch', day, portions: {}, boxes: gone.map((on, i) => ({ id: `${id}${i}`, of: 'me', place: 'freezer', ...(on && { gone: { day: on, how: 'eaten' } }) })),
    })
    device.change({ batches: [
      pot('old, one left', '2026-09-01', '2026-09-02', null), pot('thirty days', '2026-11-20', '2026-11-22', '2026-11-30'),
      pot('one day more', '2026-11-20', '2026-11-29', '2026-11-22'),
    ] })
    assert.deepEqual(device.sees.plan!.batches!.map(({ id }) => id), ['old, one left', 'thirty days'])
  })

  test('boxes filled without a connection go over to the plan that runs now, and none are made up', async () => {
    const { server, phone, laptop } = await twoDevices()
    const boxes = [{ id: 'a', dish: 'RO103', meal: 'lunch', day: TODAY, portions: {}, boxes: [{ id: 'b', of: 'me', place: 'fridge' }] }]
    phone.change({ batches: boxes })
    laptop.end()
    laptop.change({ seed: 8 })
    await laptop.sync()
    await phone.sync()
    assert.deepEqual([server.row!.plan.seed, server.row!.plan.batches], [8, boxes])
    phone.change({ 'answers.stop': 4 })
    laptop.end()
    laptop.change({ seed: 9 })
    await laptop.sync()
    await phone.sync()
    assert.deepEqual([server.row!.plan.seed, 'batches' in server.row!.plan], [9, false])
  })

  test('no plan here says nothing until the server has answered once', async () => {
    const { server } = await twoDevices(), tablet = new Device(server)
    server.down = true
    await assert.rejects(tablet.sync())
    assert.deepEqual([tablet.sees.plan, tablet.sees.isKnown], [null, false])
    server.down = false
    await tablet.sync()
    assert.deepEqual([tablet.sees.plan, tablet.sees.isKnown], [START, true])
    const other = new Device(new Server())
    await other.sync()
    assert.deepEqual([other.sees.plan, other.sees.isKnown], [null, true], 'nobody has a plan, and that is an answer too')
  })

  test('a plan that did not change is not sent', async () => {
    const { server, phone } = await twoDevices()
    const saves = server.saves
    phone.change({})
    await phone.sync()
    assert.equal(server.saves, saves)
    assert.equal(phone.sees.waiting, false)
    assert.ok(sameJSON(phone.sees.plan, START))
  })
})

test('the store of the website keeps a change through a restart, merges it, and keeps two accounts apart', async (t) => {
  process.env.NODE_ENV = 'production'
  const output = await build({
    configFile: false, envFile: false, logLevel: 'error',
    define: {
      'process.env.NODE_ENV': JSON.stringify('production'),
      'import.meta.env.VITE_SUPABASE_URL': JSON.stringify('https://service.test'),
      'import.meta.env.VITE_SUPABASE_ANON_KEY': JSON.stringify('synthetic'),
    },
    build: { write: false, lib: { entry: 'tests/fixtures/meal-plan-store.tsx', name: 'Plan', formats: ['iife'] } },
  })
  const browser = await launchChrome()
  t.after(() => browser.close())
  const page = await browser.newPage()
  const errors: Error[] = []
  page.on('pageerror', (error) => errors.push(error))
  await page.route('**/*', (route) => route.request().isNavigationRequest()
    ? route.fulfill({ contentType: 'text/html', body: '<body></body>' }) : route.abort())
  const open = async () => {
    await page.goto('http://127.0.0.1/')
    await page.addScriptTag({ content: [output].flat()[0].output[0].code })
    await page.waitForFunction(() => window.fixture?.ready)
  }
  const settled = () => page.waitForFunction(() => window.fixture.ready && !window.fixture.mealPlan.waiting)
  const ann = '00000000-0000-4000-8000-00000000000a', bob = '00000000-0000-4000-8000-00000000000b'
  await open()
  assert.equal(await page.evaluate(() => window.fixture.mealPlan.plan), null)
  await page.evaluate((plan) => window.fixture.change(plan), START)
  await settled()
  assert.deepEqual(await page.evaluate((id) => window.fixture.server()[id].plan, ann), START)

  // Without a server: nuts for tomorrow, then the tab is closed. Meanwhile the phone adds the allergy.
  await page.evaluate(() => { sessionStorage.down = '1' })
  const days = filled(START, { 'days.2026-12-31.lunch': '@nut sauce', 'days.2027-01-01.dinner': '@sardines' }).days
  await page.evaluate((change) => window.fixture.change(change), { days })
  await page.evaluate(([id, answers]) => window.fixture.otherDevice(id, { answers }),
    [ann, { ...START.answers, leaveOut: ['nuts'] }] as const)
  await open()
  assert.deepEqual(await page.evaluate(() => [window.fixture.mealPlan.plan.days['2026-12-31'].lunch.dish, window.fixture.syncStatus]), ['MX151', 'queued'])

  // Coming back to the tab sends it.
  await page.evaluate(() => { delete sessionStorage.down; document.dispatchEvent(new Event('visibilitychange')) })
  await settled()
  const { here, there } = await page.evaluate((id) => ({ here: window.fixture.mealPlan.plan, there: window.fixture.server()[id].plan }), ann)
  assert.deepEqual(here, there)
  assert.deepEqual(here.answers.leaveOut, ['nuts'])
  assert.deepEqual([meals(here).filter(nuts), here.days['2027-01-01'].dinner.dish], [[], 'BR101'])

  // Whose plan it is decides who keeps it up to today. Its own save is not the phone's, a plan it finds on coming back is.
  const isHeard = () => page.evaluate(() => window.fixture.mealPlan.isHeard)
  assert.equal(await isHeard(), false)
  await page.evaluate((id) => { window.fixture.otherDevice(id, { seed: 99 }); document.dispatchEvent(new Event('visibilitychange')) }, ann)
  await page.waitForFunction(() => window.fixture.mealPlan.plan.seed === 99)
  assert.equal(await isHeard(), true)
  await page.evaluate(() => window.fixture.change({ seed: 100 }))
  await settled()
  assert.equal(await isHeard(), false)

  await page.evaluate(() => window.fixture.signOut())
  await page.waitForFunction(() => window.fixture.mealPlan.plan === null)
  await page.evaluate((id) => window.fixture.signIn(id), bob)
  await page.waitForFunction(() => window.fixture.mealPlan.isKnown)
  assert.equal(await page.evaluate(() => window.fixture.mealPlan.plan), null)
  await page.evaluate((id) => window.fixture.signIn(id), ann)
  await page.waitForFunction(() => window.fixture.mealPlan.plan !== null)
  assert.deepEqual(await page.evaluate((id) => window.fixture.server()[id], bob), undefined)
  assert.deepEqual(errors, [])
})
