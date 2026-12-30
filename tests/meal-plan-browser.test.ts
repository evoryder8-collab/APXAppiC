import { after, before, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import type { Page } from '@playwright/test'
import { PLATE_WORDS } from '../src/components/plan/words.ts'
import { draftPlan } from '../src/lib/cookbook/facts.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import type { Cookbook, MealPlan } from '../src/lib/cookbook/types.ts'
import { fillPlan } from '../src/lib/cookbook/week.ts'
import { todaysNutrition } from '../src/lib/todaysNutrition.ts'
import { EMPTY_DATA, type AppData } from '../src/lib/types.ts'
import { mealsOf } from '../tools/cookbook/people.mjs'
import { Backend, newAccount, startWebsite, TODAY, type Website } from './fixtures/website.ts'

const ME = '00000000-0000-4000-8000-000000000001', email = 'first@example.test', hash = '/meal-plan/plate'
const read = (name: string) => JSON.parse(readFileSync(new URL(`../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps') }
const names = read('names/en'), words = PLATE_WORDS.en
const photoOf = (photo: string, language = 'en'): string => read(`names/${language}`).dishes[book.dishes.find((dish) => dish.photo === photo)!.id]

/** A server on which this plan runs, and what the website saved there. */
function withPlan(plan: MealPlan) {
  const backend = new Backend({ [email]: newAccount(ME) }), answer = backend.answer.bind(backend), saved: MealPlan[] = []
  const row = { id: '00000000-0000-4000-8000-0000000000b1', user_id: ME, revision: 1, plan, ended_at: null }
  backend.rows('meal_plans').push(row)
  backend.replies.meal_plan_my_access = { allowed: true, paid_only: false }
  backend.answer = async (route) => {
    if (route.request().method() !== 'POST' || !route.request().url().endsWith('/rpc/save_meal_plan')) return answer(route)
    const { p_plan } = route.request().postDataJSON()
    saved.push(p_plan)
    Object.assign(row, { revision: row.revision + 1, plan: p_plan })
    return route.fulfill({ json: { accepted: true, row }, headers: { 'access-control-allow-origin': '*' } })
  }
  return { backend, saved }
}
const week = (): MealPlan => {
  const goal = { kcal: 1900, protein: 110, carbs: 220, fat: 58 }
  return fillPlan(draftPlan(goal, 'en', 7), TODAY, 7, { goal, lowest: 1200, meals: mealsOf('breakfast', 'lunch', 'snack', 'dinner') }, book).plan
}

describe('the plate of the meal plan', () => {
  let site: Website
  before(async () => { site = await startWebsite() })
  after(() => site.close())
  const open = async (backend: Backend, options: Parameters<Website['open']>[1] = {}) => {
    const page = await site.open(backend, { email, hash, ...options }), errors: string[] = []
    page.setDefaultTimeout(30_000)
    page.on('pageerror', (error) => errors.push(error.message))
    return Object.assign(page, { errors })
  }
  const title = (page: Page, text: string) => page.getByRole('heading', { level: 1, name: text, exact: true }).waitFor()
  const until = async (done: () => boolean) => {
    for (let tries = 0; tries < 100 && !done(); tries++) await new Promise((resolve) => setTimeout(resolve, 100))
    assert.ok(done())
  }

  it('opens on the person\'s own goal without a question, and the arrow keys change the dinner', async () => {
    const backend = new Backend({ [email]: newAccount(ME) }), page = await open(backend)
    await title(page, photoOf('mediterranean-0'))
    const slider = page.getByRole('slider', { name: words.simple }), place = () => page.evaluate(() => document.querySelector('.rail')!.getBoundingClientRect().top - document.querySelector('.plate-room')!.getBoundingClientRect().top), before = await place()
    await slider.focus()
    for (const [key, photo, stop] of [['ArrowRight', 'mediterranean-1', 1], ['End', 'mediterranean-3', 3], ['ArrowLeft', 'mediterranean-2', 2]] as const) {
      await page.keyboard.press(key)
      await title(page, photoOf(photo))
      assert.equal(await slider.getAttribute('aria-valuetext'), `${words.stops[stop]}, ${words.than[stop]}`)
    }
    assert.ok(Math.abs(await place() - before) < .5, 'the slider stays under the finger')
    await page.getByRole('button', { name: 'Italian', exact: true }).click()
    await title(page, photoOf('italian-2'))

    await page.getByRole('button', { name: `${words.eats.self.join('')}, ${words.ways.tailored.toLowerCase()}` }).click()
    const { rows } = newAccount(ME), { targets } = todaysNutrition({ ...EMPTY_DATA, profile: rows.profile[0], settings: rows.settings[0], programs: rows.programs, program_days: rows.program_days, exercises: rows.exercises } as unknown as AppData, TODAY)!
    const said = Number(/(\d+) kcal/.exec(await page.getByRole('dialog').innerText())![1])
    assert.ok(said > targets.kcal * .2 && said < targets.kcal * .5, `${said} of ${targets.kcal} kcal for one main meal`)
    assert.equal(await page.getByRole('dialog').getByRole('slider').count(), 0, 'nothing is asked about the person')
    assert.equal(backend.writes.some(({ table }) => table === 'save_meal_plan'), false, 'without a plan nothing is saved')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('a dish changed by hand is logged with the grams on the screen, and can be taken out again', async () => {
    const backend = new Backend({ [email]: newAccount(ME) }), page = await open(backend)
    await page.getByRole('button', { name: words.ingredients, exact: true }).click()
    const sheet = page.getByRole('dialog'), first = sheet.locator('.food').first(), name = (await first.locator('.food-name').innerText()).trim()
    for (let i = 0; i < 6; i++) await first.getByRole('button', { name: words.plus(name) }).click()
    const grams = await first.locator('output').innerText()
    await sheet.getByRole('button', { name: words.fit }).click()
    assert.equal(await first.locator('output').innerText(), grams, 'what the hand set stays')
    const kcal = Number(await sheet.locator('.goals b').last().innerText())
    await sheet.getByRole('button', { name: /^Add all \d+ foods to lunch$/ }).click()
    await sheet.getByText(words.inYours.lunch, { exact: true }).waitFor()
    const { p_entries: entries } = backend.writes.find(({ table }) => table === 'log_structured_meal')!.body as unknown as { p_entries: { food_id: string; equivalent_amount: number; snapshot_kcal_100: number }[] }
    const key = Object.keys(names.foods).find((each) => names.foods[each] === name)!
    assert.deepEqual([entries[0].food_id, entries[0].equivalent_amount], [book.foods[key].id, Number.parseInt(grams)])
    const logged = entries.reduce((sum, each) => sum + each.snapshot_kcal_100 * each.equivalent_amount / 100, 0)
    assert.ok(Math.abs(logged - kcal) < 1, `${logged} kcal logged, ${kcal} on the screen`)
    await page.keyboard.press('Escape')
    await sheet.waitFor({ state: 'detached' })
    assert.match(await page.locator('.dish-facts').innerText(), new RegExp(`, ${kcal}\\skcal$`), 'the plate shows what was logged')
    await page.getByRole('button', { name: words.ingredients, exact: true }).click()
    assert.equal(await first.locator('output').innerText(), grams, 'and so does the sheet when it opens again')
    await sheet.getByRole('button', { name: words.takeOut.lunch }).click()
    await sheet.getByRole('button', { name: /^Add all/ }).waitFor()
    await page.keyboard.press('Escape')
    await sheet.waitFor({ state: 'detached' })
    assert.equal(await page.evaluate(() => document.activeElement?.textContent), words.ingredients, 'the focus goes back to its button')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('saves the slider once after it has come to rest, also when the person leaves at once', async () => {
    const { backend, saved } = withPlan(week()), page = await open(backend)
    await page.getByRole('slider', { name: words.simple }).focus()
    for (const key of ['ArrowRight', 'ArrowRight', 'ArrowRight', 'ArrowLeft']) await page.keyboard.press(key)
    await until(() => saved.length > 0)
    assert.deepEqual(saved.map(({ answers }) => answers.stop), [2])
    await page.keyboard.press('Home')
    await title(page, photoOf('mediterranean-0'))
    await page.evaluate(() => { location.hash = '/' })
    await until(() => saved.length > 1)
    assert.deepEqual(saved.map(({ answers }) => answers.stop), [2, 0])
    await page.context().close()
  })

  it('opened on one dinner of the plan, it changes that dinner and nothing else', async () => {
    const plan = week(), dinner = plan.days[TODAY].dinner!, { backend, saved } = withPlan(plan)
    const page = await open(backend, { hash: `${hash}?day=${TODAY}&meal=dinner` })
    await title(page, names.dishes[dinner.dish])
    await page.getByRole('slider', { name: words.simple }).focus()
    await page.keyboard.press('ArrowRight')
    await page.getByRole('button', { name: words.tonight }).click()
    await page.getByText('Only for tonight.').waitFor()
    await until(() => saved.length > 0)
    const [now] = saved
    assert.notEqual(now.days[TODAY].dinner!.dish, dinner.dish)
    assert.deepEqual(now.answers, plan.answers)
    assert.deepEqual({ ...now.days, [TODAY]: { ...now.days[TODAY], dinner } }, plan.days)
    assert.ok(now.days[addDays(TODAY, 1)])
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('speaks Romanian and Thai, the names of the dishes included', async () => {
    for (const language of ['ro', 'th'] as const) {
      const say = PLATE_WORDS[language], page = await open(new Backend({ [email]: newAccount(ME) }), { language })
      await title(page, photoOf(language === 'ro' ? 'romanian-0' : 'thai-0', language))
      for (const text of [say.simple, say.ingredients, say.recommend, say.stops[3], say.advantage]) await page.getByText(text, { exact: true }).first().waitFor()
      assert.equal(await page.getByText(/undefined|\{\w+\}/).count(), 0)
      assert.deepEqual(page.errors, [])
      await page.context().close()
    }
  })

  it('asks for the target first when there is none', async () => {
    const page = await open(new Backend({ [email]: newAccount(ME, { profile: { weight_kg: null } }) }))
    await title(page, words.noGoal)
    await page.getByRole('link', { name: words.openSettings }).click()
    await page.waitForFunction(() => location.hash === '#/settings')
    await page.context().close()
  })

  it('costs a visit without the plan nothing', async () => {
    const backend = new Backend({ [email]: newAccount(ME) }), page = await open(backend, { hash: '/' }), asked: string[] = []
    page.on('request', (request) => asked.push(request.url()))
    await page.reload()
    await page.getByRole('link', { name: 'Settings' }).waitFor()
    await page.waitForTimeout(1500)
    assert.deepEqual(asked.filter((url) => /assets\/(dishes|foods|kitchens|steps|MealPlanPlate|en-|layers|meal-photos)/.test(url)), [])
    await page.evaluate(() => { location.hash = '/meal-plan/plate' })
    await title(page, photoOf('mediterranean-0'))
    assert.ok(asked.some((url) => /assets\/dishes/.test(url)))
    await page.context().close()
  })
})
