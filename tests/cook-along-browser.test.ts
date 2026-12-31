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
import { startWebsite, TODAY, type Backend, type Website } from './fixtures/website.ts'

// Jerk chicken: 0 blend, 1 marinate 20 min, 2 oven on, 3 cut, 4 potatoes 30 min in the oven, 5 salad, 6 chicken on the grill, turned after 12 and
// checked after 25 min, 7 potatoes onto the plate, 8 eat. Feijoada: black beans soaked the evening before, then beans, meat and rice on the stove.
const JERK = 'PU072', FEIJOADA = 'BR151', KEY = `fitrmax.cook-along.cooking.${ME}`
const words = COOK_WORDS.en, names = read('names/en'), { cook, dishes } = names, plate = PLATE_WORDS.en
const potOf = (dish: string): PlannedDish => ({ dish, foods: book.dishes.find(({ id }) => id === dish)!.foods, way: 'tailored' })
const withDinner = (dish: string): MealPlan => {
  const plan = plannedWeek({ appliances: [...APPLIANCES] })
  return { ...plan, days: { ...plan.days, [TODAY]: { ...plan.days[TODAY], dinner: potOf(dish) } } }
}
const cooking = (dish: string, run: CookingMeal['run'], touched: number): Record<string, string> => ({ [KEY.replace('.cooking.', '.told.')]: 'true', [KEY]: JSON.stringify({
  day: TODAY, meal: 'dinner', name: dishes[dish], pot: potOf(dish), plates: 1, appliances: [...APPLIANCES], others: {}, logged: null, learned: {}, run, touched,
} satisfies CookingMeal) })

describe('cooking along', () => {
  let site: Website
  before(async () => { site = await startWebsite() })
  after(() => site.close())

  const open = async (backend: Backend, hash = '/meal-plan', options: { language?: string; storage?: Record<string, string> } = {}) => {
    const page = await site.open(backend, { email, hash, ...options }), errors: string[] = []
    page.setDefaultTimeout(20_000)
    page.on('pageerror', (error) => errors.push(error.message))
    const card = (at: number) => page.locator(`#cook-${at}`), bar = page.locator('.cook-bar')
    return Object.assign(page, {
      errors, card, bar,
      press: (name: string) => page.getByRole('button', { name, exact: true }).first().click(),
      /** From the week over the dish page to the stove. */
      async cookDinner(dish: string) {
        await page.getByRole('button', { name: dishes[dish] }).first().click()
        await page.getByRole('button', { name: plate.ingredients, exact: true }).click()
        await page.getByRole('link', { name: cook.now, exact: true }).click()
        await page.getByRole('heading', { level: 1, name: dishes[dish] }).waitFor()
      },
      /** Only now, because this clock also takes the frames that a change of pages needs. */
      async pass(minutes: number) { await page.clock.fastForward(minutes * 60_000 + 1000) },
      async stopTime() { await page.clock.install({ time: await page.evaluate(() => Date.now()) }) },
      /** The card at the top of the window. */
      async isAt(at: number) { await page.waitForFunction((at) => document.querySelector('.cook-card[data-state=now]')?.id === `cook-${at}`, at) },
    })
  }
  const logged = (backend: Backend) => backend.writes.filter(({ table }) => table === 'log_structured_meal')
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
    assert.match(await page.title(), new RegExp(cook.call_next))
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
    assert.equal(logged(backend).length, 1)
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
    await page.getByRole('heading', { name: words.enjoy }).waitFor()
    await page.evaluate(() => { location.hash = '/meal-plan' })
    await page.cookDinner(JERK)
    assert.equal(await page.card(6).locator('.cook-facts').innerText(), '27 min')
    await page.card(6).getByText(cook.learned).waitFor()
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('leads back to the stove, and asks before a second dish takes it', async () => {
    const now = Date.parse('2026-12-14T10:00:00Z'), { backend } = planBackend(withDinner(JERK))
    const page = await open(backend, '/', { storage: cooking(FEIJOADA, { 1: { from: now, shift: 0, answered: [] } }, now) })
    await page.getByRole('link', { name: DOOR.en.onNow(dishes[FEIJOADA]) }).click()
    await page.getByRole('heading', { level: 1, name: dishes[FEIJOADA] }).waitFor()
    await page.isAt(2)
    await page.evaluate(() => { location.hash = '/meal-plan' })
    await page.cookDinner(JERK)
    await page.bar.getByText(dishes[FEIJOADA], { exact: true }).waitFor()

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
    await page.evaluate((label) => {
      const button = [...document.querySelectorAll('button')].find((each) => each.textContent === label)!
      addEventListener('scroll', () => button.click(), { once: true })
    }, cook.tap_stand)
    await page.mouse.wheel(0, 40)
    await page.card(1).locator('.cook-on').waitFor()
    await page.waitForTimeout(700)
    assert.equal(await page.evaluate(() => scrollY), 40)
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
          small: boxes('.cook :is(button, a)').filter(([, { width, height }]) => width < 44 || height < 44).map(([each]) => each.outerHTML.slice(0, 120)),
          low: boxes('.call-two button').filter(([, { height }]) => height < 56).length,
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

  it('says so when it is over for the day it was cooked, and opens nothing without a dish', async () => {
    const page = await open(planBackend(withDinner(JERK)).backend, '/meal-plan/cook', { storage: cooking(JERK, { 1: { from: 0, shift: 0, answered: [] } }, 0) })
    await page.getByRole('heading', { name: FLOW_WORDS.en.week }).waitFor()
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })
})
