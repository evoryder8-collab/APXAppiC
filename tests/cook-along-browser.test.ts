import { after, before, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import type { Page } from '@playwright/test'
import type { CookingMeal } from '../src/components/plan/cookStove.ts'
import { COOK_WORDS } from '../src/components/plan/cookWords.ts'
import { DOOR } from '../src/components/plan/doorWords.ts'
import { FLOW_WORDS } from '../src/components/plan/flowWords.ts'
import { PLATE_WORDS } from '../src/components/plan/words.ts'
import { APPLIANCES, type MealPlan, type PlannedDish } from '../src/lib/cookbook/types.ts'
import { book, email, ME, planBackend, plannedWeek, read } from './fixtures/mealPlan.ts'
import { startWebsite, stopTime, TODAY, type Backend, type Website } from './fixtures/website.ts'

// Jerk chicken: 0 blend, 1 marinate 20 min, 2 oven on, 3 cut, 4 potatoes 30 min in the oven, 5 salad, 6 chicken on the grill, turned after 12 and
// checked after 25 min, 7 potatoes onto the plate, 8 eat. Feijoada: black beans soaked the evening before, then beans, meat and rice on the stove.
const JERK = 'PU072', FEIJOADA = 'BR151', KEY = `fitrmax.cook-along.cooking.${ME}`
const words = COOK_WORDS.en, names = read('names/en'), { cook, dishes } = names, plate = PLATE_WORDS.en
const potOf = (dish: string): PlannedDish => ({ dish, foods: book.dishes.find(({ id }) => id === dish)!.foods, way: 'tailored' })
const withDinner = (dish: string, day = TODAY): MealPlan => {
  const plan = plannedWeek({ appliances: [...APPLIANCES] })
  return { ...plan, days: { ...plan.days, [day]: { ...plan.days[day], dinner: potOf(dish) } } }
}
const cooking = (dish: string, run: CookingMeal['run'], touched: number): Record<string, string> => ({ [KEY.replace('.cooking.', '.told.')]: 'true', [KEY]: JSON.stringify({
  day: TODAY, meal: 'dinner', name: dishes[dish], pot: potOf(dish), plates: 1, appliances: [...APPLIANCES], others: {}, logged: null, learned: {}, run, touched,
} satisfies CookingMeal) })

declare const rung: number[]
/** The browser of this test plays no such file, so it only writes down when the bell would be heard. */
const listen = (isAble: boolean) => {
  const heard: number[] = Object.assign(window, { rung: [] }).rung
  HTMLMediaElement.prototype.pause = () => {}
  HTMLMediaElement.prototype.play = async function () {
    if (!isAble) throw new DOMException('no', 'NotAllowedError')
    if (!this.muted) heard.push(Date.now())
  }
}

describe('cooking along', () => {
  let site: Website
  before(async () => { site = await startWebsite() })
  after(() => site.close())

  const open = async (backend: Backend, hash = '/meal-plan', { isAble = true, ...options }: { language?: string; storage?: Record<string, string>; isAble?: boolean } = {}) => {
    const page = await site.open(backend, { email, hash, ...options }), errors: string[] = []
    // The test site holds no photographs, and a step without one is far shorter than what people see.
    await page.route(/-photos\//, (route) => route.fulfill({ contentType: 'image/svg+xml', body: '<svg xmlns="http://www.w3.org/2000/svg" width="4" height="3"/>' }))
    await page.addInitScript(listen, isAble)
    await page.evaluate(listen, isAble)
    page.setDefaultTimeout(20_000)
    // WebKit calls a request that a reload cuts off an error of the page.
    page.on('pageerror', ({ message }) => { if (!/due to access control checks/.test(message)) errors.push(message) })
    const card = (at: number) => page.locator(`#cook-${at}`), bar = page.locator('.cook-bar')
    return Object.assign(page, {
      errors, card, bar,
      /** While the bar jumps in, Playwright tries again and again, and scrolls the page to another step in between. A finger does not. */
      async press(name: string) {
        const button = page.getByRole('button', { name, exact: true }).first()
        await button.click({ force: await button.evaluate((it) => it.closest('.cook-bar') !== null) })
      },
      /** From the week over the dish page to the stove. */
      async cookDinner(dish: string) {
        await page.getByRole('button', { name: dishes[dish] }).first().click()
        await page.getByRole('button', { name: plate.ingredients, exact: true }).click()
        await page.getByRole('link', { name: cook.now, exact: true }).click()
        await page.getByRole('heading', { level: 1, name: dishes[dish] }).waitFor()
      },
      /** Only now, because this clock also takes the frames that a change of pages needs. */
      async pass(minutes: number) { await page.clock.fastForward(minutes * 60_000 + 1000) },
      stopTime: () => stopTime(page),
      /** The title of the tab and the bell come a moment after the call is drawn. */
      async isTitled(name: string) { await page.waitForFunction((name) => document.title.includes(name), name) },
      /** The card at the top of the window. */
      async isAt(at: number) { await page.waitForFunction((at) => document.querySelector('.cook-card[data-state=now]')?.id === `cook-${at}`, at) },
    })
  }
  const logged = (backend: Backend) => backend.writes.filter(({ table }) => table === 'log_structured_meal')
  /** The page goes on after three seconds, when the server is slow. */
  const sent = async (backend: Backend) => {
    for (let i = 0; i < 100 && !logged(backend).length; i++) await new Promise((resolve) => setTimeout(resolve, 100))
    return logged(backend)
  }
  const buttons = (page: Page) => page.locator('.cook-card .cook-go').evaluateAll((all) => all.map((each) => each.closest('article')!.id))

  it('asks for a tap only at the stove, calls when it is time, and logs the dinner once', async () => {
    const { backend } = planBackend(withDinner(JERK)), page = await open(backend)
    await page.cookDinner(JERK)
    assert.deepEqual(await buttons(page), ['cook-1', 'cook-4', 'cook-6', 'cook-8'], 'the marinade, the oven, the grill and the plate')
    await page.bar.getByText(cook.scroll, { exact: true }).waitFor()
    assert.equal(await page.getByText(words.onlyOpen).count(), 1)
    const title = await page.title()
    await page.stopTime()

    await page.press(cook.tap_stand)
    await page.isAt(2)
    assert.equal(await page.getByText(words.onlyOpen).count(), 1, 'it does not vanish under the reading eye')
    await page.card(4).scrollIntoViewIfNeeded()
    await page.press(cook.tap_oven)
    await page.isAt(5)
    assert.match((await page.bar.locator('time').allTextContents()).join(), /^20 min,30 min$/, 'the soonest first')

    await page.pass(20)
    await page.bar.getByRole('heading', { name: cook.call_next }).waitFor()
    await page.isTitled(cook.call_next)
    assert.equal(await page.evaluate(() => rung.length), 1, 'the taps before made no sound')
    assert.equal(await page.bar.getByRole('button').count(), 1)
    await page.press(cook.yes_next)
    await page.isAt(6)
    assert.equal(await page.title(), title)
    await page.press(cook.tap_grill)
    await page.isAt(5) // back to the salad the call had interrupted

    await page.pass(10)
    await page.press(cook.yes_out)
    await page.isAt(7)
    await page.pass(2)
    await page.bar.getByRole('heading', { name: cook.call_turn }).waitFor()
    await page.press(cook.no_turn)
    await page.bar.getByText(cook.again.replace('{n}', '2')).waitFor()
    await page.pass(2)
    await page.press(cook.yes_turn)
    await page.pass(14)
    assert.match(await page.bar.innerText(), new RegExp(cook.late_check.slice(0, 20)), 'a minute late, it says what to save')
    await page.press(cook.yes_check)
    await page.isAt(7)

    await page.press(cook.eat_off)
    await page.getByRole('heading', { name: words.enjoy }).waitFor()
    await page.getByText(words.taught(2)).waitFor()
    assert.equal((await sent(backend)).length, 1)
    assert.equal(await page.evaluate((key) => localStorage.getItem(key), KEY), null, 'nobody is called for a dinner that is eaten')

    await page.evaluate(() => { location.hash = '/meal-plan' })
    await page.cookDinner(JERK)
    await page.press(cook.eat_off)
    await page.getByText(words.wasIn).waitFor()
    assert.equal(logged(backend).length, 1)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('goes on where it was after a reload, and the next time knows this stove', async () => {
    const { backend } = planBackend(withDinner(JERK)), page = await open(backend)
    await page.cookDinner(JERK)
    await page.stopTime()
    await page.press(cook.tap_grill)
    await page.pass(5)
    await page.reload()
    await page.bar.getByText('7 min', { exact: true }).waitFor()
    await page.pass(8)
    await page.press(cook.no_turn)
    await page.reload()
    await page.bar.getByText(/^[12] min$/).waitFor()
    assert.equal(await page.card(6).locator('.cook-facts').innerText(), '25 min', 'the page stays the one that was begun')
    await page.press(cook.eat_off)
    await page.locator('.cook-eaten').waitFor()
    // The clock that jumps also holds the frames in which pages change, so the next dinner is cooked in a new window that knows the same.
    const next = await open(backend, '/meal-plan', { storage: await page.evaluate(() => ({ ...localStorage })) })
    await next.cookDinner(JERK)
    assert.equal(await next.card(6).locator('.cook-facts').innerText(), '27 min')
    await next.card(6).getByText(cook.learned).waitFor()
    assert.deepEqual([...page.errors, ...next.errors], [])
    await page.context().close()
    await next.context().close()
  })

  it('leads back to the stove, and asks before a second dish takes it', async () => {
    const now = Date.parse('2026-12-14T10:00:00Z'), { backend } = planBackend(withDinner(JERK))
    const page = await open(backend, '/', { storage: cooking(FEIJOADA, { 1: { from: now, shift: 0, answered: [] } }, now) })
    await page.getByRole('link', { name: DOOR.en.onNow(dishes[FEIJOADA]) }).click()
    await page.getByRole('heading', { level: 1, name: dishes[FEIJOADA] }).waitFor()
    await page.isAt(2)
    await page.evaluate(() => { location.hash = '/meal-plan' })
    await page.cookDinner(JERK)
    assert.ok((await page.bar.getByRole('button', { name: dishes[FEIJOADA], exact: true }).boundingBox())!.height >= 44)

    await page.press(cook.tap_stand)
    const asks = page.getByRole('dialog')
    await asks.getByText(words.busyText(dishes[FEIJOADA])).waitFor()
    await asks.getByRole('button', { name: words.backTo }).click()
    await page.getByRole('heading', { level: 1, name: dishes[FEIJOADA] }).waitFor()
    await page.goBack()
    await page.getByRole('heading', { level: 1, name: dishes[JERK] }).waitFor()
    await page.press(cook.tap_stand)
    await asks.getByRole('button', { name: words.stopThem }).click()
    await asks.waitFor({ state: 'detached' })
    const rows = page.bar.locator('.cook-row')
    await rows.first().waitFor()
    assert.equal(await rows.count(), 1)
    assert.equal(await page.evaluate((key) => JSON.parse(localStorage.getItem(key)!).pot.dish, KEY), JERK)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('takes the last tap back, one time, and the page stays', async () => {
    const { backend } = planBackend(withDinner(JERK)), page = await open(backend), undo = page.bar.getByRole('button', { name: FLOW_WORDS.en.undo, exact: true })
    const kept = (what: string) => page.evaluate((key) => JSON.parse(localStorage.getItem(key) ?? 'null'), KEY.replace('.cooking.', `.${what}.`))
    await page.cookDinner(JERK)
    await page.stopTime()
    await page.press(cook.tap_grill)
    await page.bar.getByText(cook.tap_grill, { exact: true }).waitFor()
    assert.ok((await undo.boundingBox())!.height >= 44)
    await undo.click()
    await page.bar.getByText(cook.scroll, { exact: true }).waitFor()
    assert.equal(await kept('cooking'), null, 'the first tap had taken the stove')
    await page.getByRole('heading', { level: 1, name: dishes[JERK] }).waitFor()
    assert.ok((await buttons(page)).includes('cook-6'))

    await page.press(cook.tap_grill)
    await page.pass(12)
    assert.equal(await undo.count(), 0, 'an old tap does not stand under a call')
    await page.press(cook.no_turn)
    assert.deepEqual(await kept('learned'), { 'grill no_pink': 2 })
    await undo.click()
    await page.bar.getByRole('heading', { name: cook.call_turn }).waitFor()
    assert.deepEqual(await kept('learned'), {})
    assert.equal(await undo.count(), 0)
    await page.press(cook.yes_turn)
    await page.bar.getByText(cook.yes_turn, { exact: true }).waitFor()
    await page.pass(1)
    await undo.waitFor({ state: 'detached' })
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  const NOON = Date.parse('2026-12-14T10:00:00Z'), onGrill = () => cooking(JERK, { 6: { from: NOON, shift: 0, answered: [] } }, NOON)

  it('calls on every page of the site, each minute until somebody answers', async () => {
    const page = await open(planBackend(withDinner(JERK)).backend, '/', { storage: onGrill() }), away = page.locator('.stove-away')
    await page.locator('.plan-row-time').getByText(/^1[12] min$/).waitFor()
    assert.equal(await away.count(), 0)
    await page.stopTime()
    await page.pass(12)
    await away.getByRole('alert').getByRole('heading', { name: cook.call_turn }).waitFor()
    await page.locator('.plan-row-time').getByText(cook.call_turn, { exact: true }).waitFor()
    await page.isTitled(cook.call_turn)
    assert.equal(await page.evaluate(() => rung.length), 1)
    await page.pass(1)
    await page.waitForFunction(() => rung.length === 2)
    for (const width of [320, 1280]) {
      await page.setViewportSize({ width, height: 700 })
      const found = await away.evaluate((box) => {
        const { left, right, bottom } = box.getBoundingClientRect(), all = [...box.querySelectorAll<HTMLElement>('button, h2, p')]
        return { isIn: left >= 0 && right <= innerWidth && bottom <= innerHeight, low: all.filter((each) => each.matches('.main-button') && each.offsetHeight < 56).length, cut: all.filter((each) => each.scrollWidth > each.clientWidth + 1).length }
      })
      assert.deepEqual(found, { isIn: true, low: 0, cut: 0 }, `${width}`)
    }
    await page.evaluate(() => { location.hash = '/guide' })
    await page.locator('.plan-row-time').waitFor({ state: 'detached' })
    await away.getByRole('button', { name: cook.yes_turn, exact: true }).click()
    await away.waitFor({ state: 'detached' })
    assert.doesNotMatch(await page.title(), new RegExp(cook.call_turn))
    assert.deepEqual(await page.evaluate((key) => JSON.parse(localStorage.getItem(key)!).run[6].answered, KEY), [0])
    await page.pass(14)
    await away.getByRole('heading', { name: cook.call_check }).waitFor()
    await away.getByRole('button', { name: dishes[JERK], exact: true }).click()
    await page.getByRole('heading', { level: 1, name: dishes[JERK] }).waitFor()
    await page.bar.getByRole('heading', { name: cook.call_check }).waitFor()
    assert.equal(await page.locator('.cook-bar').count(), 1, 'one bar, the one of the page')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('takes an answer before the call comes', async () => {
    const page = await open(planBackend(withDinner(JERK)).backend, '/meal-plan/cook', { storage: onGrill() }), row = page.bar.locator('.cook-row')
    await row.click()
    await page.bar.getByRole('heading', { name: cook.call_turn }).waitFor()
    assert.equal(await page.getByRole('alert').count(), 0, 'nobody is called, somebody looks')
    await page.bar.getByRole('button', { name: FLOW_WORDS.en.back, exact: true }).click()
    await row.click()
    await page.bar.getByRole('button', { name: cook.yes_turn, exact: true }).click()
    await row.getByText(cook.call_check, { exact: true }).waitFor()
    assert.deepEqual(await page.evaluate((key) => JSON.parse(localStorage.getItem(key)!).run[6].answered, KEY), [0])
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('stays where somebody went while the dinner was still being saved', async () => {
    const { backend } = planBackend(withDinner(JERK)), page = await open(backend)
    await page.route(/log_structured_meal/, async (route) => { await new Promise((resolve) => setTimeout(resolve, 1200)); await route.fallback() })
    await page.cookDinner(JERK)
    await page.press(cook.eat_off)
    await page.evaluate(() => { location.hash = '/' })
    assert.equal((await sent(backend)).length, 1)
    await page.waitForTimeout(800)
    assert.equal(await page.evaluate(() => location.hash), '#/')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it("writes tomorrow's dinner into today when it is eaten today", async () => {
    const { backend } = planBackend(withDinner(JERK, '2026-12-15')), page = await open(backend)
    await page.locator('.day-card').nth(1).getByRole('button').first().click()
    await page.locator('.day-card').nth(1).locator('.day-meals').getByRole('button', { name: dishes[JERK] }).first().click()
    await page.getByRole('button', { name: plate.ingredients, exact: true }).click()
    await page.getByRole('link', { name: cook.now, exact: true }).click()
    await page.press(cook.eat_off)
    await page.getByRole('heading', { name: words.enjoy }).waitFor()
    assert.deepEqual((await sent(backend)).map(({ body }) => (body as { p_meal: { local_date: string } }).p_meal.local_date), [TODAY])
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('leads from the eaten dish to the one that is still on, and a keyboard stays with the call', async () => {
    const page = await open(planBackend(withDinner(JERK)).backend, '/meal-plan', { storage: cooking(FEIJOADA, { 4: { from: NOON, shift: 0, answered: [] } }, NOON) })
    await page.cookDinner(JERK)
    await page.press(cook.eat_off)
    await page.locator('.cook-eaten').waitFor()
    await page.bar.locator('.cook-row').first().click()
    await page.waitForFunction(() => document.activeElement?.className === 'cook-bar')
    await page.bar.getByRole('button', { name: dishes[FEIJOADA], exact: true }).click()
    await page.getByRole('heading', { level: 1, name: dishes[FEIJOADA] }).waitFor()
    await page.locator('.cook-card').first().waitFor()
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('keeps the call that was opened while the dinner was still being saved', async () => {
    const page = await open(planBackend(withDinner(JERK)).backend, '/meal-plan', { storage: cooking(FEIJOADA, { 4: { from: NOON, shift: 0, answered: [] } }, NOON) })
    await page.route(/log_structured_meal/, async (route) => { await new Promise((resolve) => setTimeout(resolve, 1200)); await route.fallback() })
    await page.cookDinner(JERK)
    await page.press(cook.eat_off)
    await page.bar.locator('.cook-row').first().click()
    await page.locator('.cook-eaten').waitFor()
    assert.equal(await page.bar.getByRole('button', { name: FLOW_WORDS.en.back, exact: true }).count(), 1, 'the call that was opened stays open')
    assert.equal(await page.evaluate(() => document.activeElement?.className), 'cook-bar')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('stays with the other dish somebody went to while the dinner was still being saved', async () => {
    const page = await open(planBackend(withDinner(JERK)).backend, '/meal-plan', { storage: cooking(FEIJOADA, { 4: { from: NOON, shift: 0, answered: [] } }, NOON) })
    await page.route(/log_structured_meal/, async (route) => { await new Promise((resolve) => setTimeout(resolve, 1200)); await route.fallback() })
    await page.cookDinner(JERK)
    await page.press(cook.eat_off)
    await page.bar.getByRole('button', { name: dishes[FEIJOADA], exact: true }).click()
    await page.getByRole('heading', { level: 1, name: dishes[FEIJOADA] }).waitFor()
    await page.locator('.cook-end .cook-go:enabled').waitFor()
    await page.getByRole('heading', { level: 1, name: dishes[FEIJOADA] }).waitFor()
    assert.equal(await page.locator('.cook-eaten').count(), 0)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('promises no call in a browser without sound, and says when it cannot remember', async () => {
    const page = await open(planBackend(withDinner(JERK)).backend, '/meal-plan', { isAble: false })
    await page.cookDinner(JERK)
    await page.getByText(words.onlyOpen).waitFor()
    await page.evaluate(() => { Storage.prototype.setItem = () => { throw new DOMException('full', 'QuotaExceededError') } })
    await page.press(cook.tap_stand)
    await page.getByText(words.silent.leave, { exact: true }).first().waitFor()
    assert.equal(await page.getByText(cook.leave, { exact: true }).count(), 0)
    assert.equal(await page.getByText(words.onlyOpen).count(), 0)
    await page.bar.getByText(words.notKept, { exact: true }).waitFor()
    assert.equal(await page.bar.locator('.cook-row').count(), 1, 'it still cooks')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('lets go of a stove nobody has touched for half a day, also in an open tab', async () => {
    const page = await open(planBackend(withDinner(JERK)).backend, '/meal-plan/cook', { storage: onGrill() })
    await page.bar.locator('.cook-row').waitFor()
    await page.stopTime()
    await page.pass(12 * 60)
    await page.getByRole('heading', { name: FLOW_WORDS.en.week }).waitFor()
    assert.equal(await page.locator('.cook-bar').count(), 0)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('does not pull the page away from someone who is scrolling', async () => {
    const { backend } = planBackend(withDinner(JERK)), page = await open(backend)
    await page.cookDinner(JERK)
    await page.press(cook.tap_grill)
    await page.mouse.move(195, 300)
    await page.mouse.wheel(0, -4000)
    await page.isAt(0)
    await page.waitForTimeout(700) // Chrome takes a wheel that turns again within half a second for the same movement.
    await page.evaluate((label) => {
      const button = [...document.querySelectorAll('button')].find((each) => each.textContent === label)!
      addEventListener('scroll', () => button.click(), { once: true })
    }, cook.tap_stand)
    await page.mouse.wheel(0, 40)
    await page.card(1).locator('.cook-on').waitFor()
    await page.waitForTimeout(700)
    // The browser itself lets a wheel roll out a few points. The next step would be a thousand further down.
    assert.ok(await page.evaluate(() => scrollY) < 100)
    await page.context().close()
  })

  for (const language of ['en', 'ro'] as const) {
    it(`fits a phone and a desk, for eyes, fingers and keys (${language})`, async () => {
      const own = read(`names/${language}`), now = Date.parse('2026-12-14T10:00:00Z')
      // The rice is on, and the meat has to be checked.
      const storage = cooking(FEIJOADA, { 1: { from: now - 106 * 60_000, shift: 0, answered: [0] }, 3: { from: now - 86 * 60_000, shift: 0, answered: [0] }, 4: { from: now - 5 * 60_000, shift: 0, answered: [] } }, now)
      const { backend } = planBackend(withDinner(FEIJOADA)), page = await open(backend, '/meal-plan/cook', { language, storage })
      await page.bar.getByRole('heading', { name: own.cook.call_check }).waitFor()
      const look = () => page.evaluate(() => {
        const wide = document.documentElement.scrollWidth > innerWidth, boxes = (what: string) => [...document.querySelectorAll<HTMLElement>(what)].map((each) => [each, each.getBoundingClientRect()] as const)
        return {
          wide,
          // WebKit says 43.999996 while a page glides in.
          small: boxes('.cook :is(button, a)').filter(([, { width, height }]) => width < 43.99 || height < 43.99).map(([each]) => each.outerHTML.slice(0, 120)),
          low: boxes('.call-two button').filter(([, { height }]) => height < 55.99).length,
          cut: boxes('.cook :is(button, h1, h2, p, li, b)').filter(([each]) => !each.closest('.cook-map') && each.scrollWidth > each.clientWidth + 1 && getComputedStyle(each).display !== 'inline').map(([each]) => each.outerHTML.slice(0, 120)),
          room: innerHeight - document.querySelector('.cook-bar')!.getBoundingClientRect().height,
        }
      })
      for (const [width, height] of [[320, 568], [375, 812], [1280, 800]]) {
        await page.setViewportSize({ width, height })
        const { wide, small, low, cut, room } = await look()
        assert.deepEqual({ wide, small, low, cut }, { wide: false, small: [], low: 0, cut: [] }, `${width}`)
        assert.ok(room > height * 0.45, `the call leaves room for the page at ${width}`)
      }
      // Card by card downwards, and the call at the end.
      await page.locator('h1').focus()
      const order: string[] = []
      for (let tab = 0; tab < 40; tab++) {
        await page.keyboard.press('Tab')
        const at = await page.evaluate(() => { const now = document.activeElement!; return now.closest('.cook-map') ? 'map' : now.closest('.cook-bar') ? 'bar' : now.closest('article')?.id ?? now.tagName })
        if (at === 'BODY') break
        if (order.at(-1) !== at) order.push(at)
        if (at === 'bar') break
      }
      assert.deepEqual(order, ['BUTTON', 'map', 'cook-7', 'bar'], 'how it works, the steps, what is left to tap, the call')
      await page.emulateMedia({ reducedMotion: 'reduce' })
      await page.setViewportSize({ width: 375, height: 812 })
      const isStill = await page.evaluate(() => {
        document.querySelectorAll<HTMLElement>('.cook-map button')[0].click()
        const { top } = document.querySelector('#cook-0')!.getBoundingClientRect()
        return top > 0 && top < innerHeight / 2
      })
      assert.ok(isStill, 'without a way there')
      assert.deepEqual(page.errors, [])
      await page.context().close()
    })
  }

  it('looks the same however it was opened, shows the whole plate, and lets nothing cover a call', async () => {
    const now = Date.parse('2026-12-14T10:00:00Z'), storage = cooking(FEIJOADA, { 3: { from: now - 86 * 60_000, shift: 0, answered: [0] } }, now)
    const looks: string[][] = []
    for (const hash of ['/meal-plan/cook', '/meal-plan']) {
      const page = await open(planBackend(withDinner(FEIJOADA)).backend, hash, { storage })
      // The test website serves no files of public/, and a photo that fails once is gone.
      await page.route('**/{meal,cook}-photos/**', (route) => route.fulfill({ path: `public${new URL(route.request().url()).pathname}` }))
      await page.reload()
      await page.getByRole('heading', { name: cook.call_check }).waitFor()
      await page.evaluate(() => { location.hash = '/meal-plan/cook' })
      await page.card(0).waitFor()
      looks.push(await page.evaluate(() => [...document.querySelectorAll('.cook :is(h1, h2, p)')].map((each) => `${each.textContent!.slice(0, 20)}: ${getComputedStyle(each).margin}`)))

      const plate = page.locator('.cook-photos[data-plate] img').last()
      await plate.scrollIntoViewIfNeeded()
      await page.waitForFunction(() => [...document.querySelectorAll<HTMLImageElement>('.cook-photos[data-plate] img')].at(-1)!.naturalWidth > 0)
      const [photo, frame] = [await plate.boundingBox(), await page.locator('.cook-photos[data-plate]').last().boundingBox()]
      assert.ok(photo!.height <= frame!.height + 1, `${photo!.height} in ${frame!.height}`)

      // Long words on a small screen: the call grows up to the photos of the steps.
      await page.addStyleTag({ content: '.cook-bar { min-height: 96dvh; }' })
      assert.equal(await page.evaluate(() => {
        const { left, top, width, height } = document.querySelector('.cook-map')!.getBoundingClientRect(), bar = document.querySelector('.cook-bar')!.getBoundingClientRect()
        return !!document.elementFromPoint(left + width / 2, Math.max(top + height / 2, bar.top + 20))!.closest('.cook-bar')
      }), true)

      // On a desk the steps stand beside the call, and its dark ground stays behind them.
      await page.setViewportSize({ width: 1280, height: 800 })
      await page.addStyleTag({ content: '.flow-ends { pointer-events: auto !important; }' })
      assert.deepEqual(await page.locator('.cook-map button').evaluateAll((all) => all.map((each) => [each, each.getBoundingClientRect()] as const)
        .filter(([, { bottom }]) => bottom <= innerHeight)
        .filter(([each, { right, top, height }]) => !each.contains(document.elementsFromPoint(right - 20, top + height / 2)[0])).map(([{ textContent }]) => textContent)), [])
      assert.deepEqual(page.errors, [])
      await page.context().close()
    }
    assert.deepEqual(looks[0], looks[1])
  })

  it('says so when it is over for the day it was cooked, and opens nothing without a dish', async () => {
    const page = await open(planBackend(withDinner(JERK)).backend, '/meal-plan/cook', { storage: cooking(JERK, { 1: { from: 0, shift: 0, answered: [] } }, 0) })
    await page.getByRole('heading', { name: FLOW_WORDS.en.week }).waitFor()
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })
})
