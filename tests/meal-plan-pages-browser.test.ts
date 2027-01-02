import { after, before, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import type { Page } from '@playwright/test'
import { FLOW_WORDS, SAFETY } from '../src/components/plan/flowWords.ts'
import { PREP_WORDS } from '../src/components/plan/prepWords.ts'
import { DOOR } from '../src/components/plan/doorWords.ts'
import { PLATE_WORDS } from '../src/components/plan/words.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import type { MealPlan, PlanMeal } from '../src/lib/cookbook/types.ts'
import { book, email, ME, planBackend, plannedWeek, read } from './fixtures/mealPlan.ts'
import { Backend, startWebsite, TODAY, type Website } from './fixtures/website.ts'

const words = FLOW_WORDS.en, plate = PLATE_WORDS.en, prep = PREP_WORDS.en, names = read('names/en'), LUNCH = plannedWeek().days[TODAY].lunch!
const DAYS = Array.from({ length: 7 }, (_, at) => addDays(TODAY, at)), dishes = new Map(book.dishes.map((dish) => [dish.id, dish]))
/** Every planned day with its meals, so a day without food shows. */
const meals = (plan: MealPlan) => DAYS.map((day) => Object.values(plan.days[day] ?? {}).filter(({ mine }) => !mine).length)

describe('the way into the meal plan, the week and its pages', () => {
  let site: Website
  before(async () => { site = await startWebsite() })
  after(() => site.close())
  const open = async (backend: Backend, hash: string) => {
    const page = await site.open(backend, { email, hash }), errors: string[] = []
    page.setDefaultTimeout(30_000)
    page.on('pageerror', (error) => errors.push(error.message))
    const press = (name: string | RegExp) => page.getByRole('button', { name, exact: true }).first().click()
    /** A question of the setup takes an answer once somebody can have read it. */
    const answer = async (name: string) => { await page.getByRole('button', { name, exact: true }).waitFor(); await page.waitForTimeout(550); await press(name) }
    /** What to cook, the first question of them all, and for which meal. */
    const wish = async (name: string, meal?: string) => {
      await page.getByRole('radio', { name: new RegExp(`^${name}`) }).check()
      if (meal) await press(meal)
      await answer(words.next)
    }
    return Object.assign(page, { errors, press, answer, wish })
  }
  const until = async (done: () => boolean | Promise<boolean>) => {
    for (let tries = 0; tries < 100 && !await done(); tries++) await new Promise((resolve) => setTimeout(resolve, 100))
    assert.ok(await done())
  }

  it('makes a whole week in eight taps for someone who eats everything alone', async () => {
    const { backend, saved } = planBackend(null), page = await open(backend, '/')
    await page.getByRole('link', { name: DOOR.en.go }).click()
    await page.getByRole('heading', { level: 1, name: words.ask.title }).waitFor()
    assert.ok(await page.getByRole('button', { name: words.next, exact: true }).isDisabled(), 'nothing is ticked for anybody')
    await page.wish(words.ask.week)
    for (const name of [words.myKitchen, words.everything, words.none, words.next, words.make]) await page.answer(name)
    await page.getByRole('heading', { name: words.ready }).waitFor()
    await until(() => saved.length > 0)
    assert.equal(saved.length, 1)
    assert.equal(saved[0].answers.week, true)
    assert.ok(meals(saved[0]).every((count) => count >= 3), String(meals(saved[0])))
    await page.press(words.toWeek)
    await page.getByRole('heading', { name: words.week }).waitFor()
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  const kitchenOf = ({ dish }: { dish: string }) => dishes.get(dish)?.kitchen
  /** Everything a plan says about a week that goes on. Nobody who cooks once should read any of it. */
  const ofAWeek = [words.follows, words.toWeek, words.goOn, words.settings.away, words.settings.noWeek, 'takes a break', 'Planned until', 'went on by itself', 'Tomorrow is as before']
  const noWeekIn = async (page: Page) => { const text = await page.locator('body').innerText(); for (const each of ofAWeek) assert.ok(!text.includes(each), `"${each}" in a plan without a week`) }

  it('cooks one Thai dinner for someone who wants no week', async () => {
    const { backend, saved } = planBackend(null), page = await open(backend, '/')
    await page.getByRole('link', { name: DOOR.en.go }).click()
    await page.wish(words.ask.one, words.meal.dinner)
    for (const name of [words.myKitchen, words.everything, words.none]) await page.answer(name)
    await page.getByRole('heading', { name: words.who }).waitFor()
    assert.equal(saved.length, 0, 'nothing is saved before the last question')
    await page.answer(words.ask.show)
    await page.getByText(`${words.today}, ${words.meal.dinner}`, { exact: true }).waitFor()
    await page.press('Asian')
    await page.press('Thai')
    // At every stop it stays Thai: the plate, and every dish beside each other under the slider.
    const row = page.locator('.dish-row-photos label'), slider = page.getByRole('slider', { name: plate.simple }), thai = new Set(book.dishes.filter(({ kitchen }) => kitchen === 'thai').map(({ id }) => names.dishes[id]))
    await slider.focus()
    for (const key of ['Home', 'ArrowRight', 'ArrowRight', 'ArrowRight']) {
      await page.keyboard.press(key)
      await page.waitForTimeout(300)
      const shown = [await page.locator('h1').innerText(), ...await row.locator('b').allInnerTexts()]
      assert.ok(shown.length > 3, `${shown.length} dishes at this stop`)
      assert.deepEqual(shown.filter((name) => !thai.has(name.trim())), [], 'no dish of another kitchen')
    }
    const stop = await slider.getAttribute('aria-valuetext'), nameOf = async (at: number) => (await row.nth(at).locator('b').innerText()).trim(), name = (await row.last().locator('b').innerText()).trim()
    await row.nth(2).click()
    await page.getByRole('heading', { level: 1, name: await nameOf(2), exact: true }).waitFor()
    assert.equal(await slider.getAttribute('aria-valuetext'), stop, 'a dish does not move the slider')
    assert.ok(await row.nth(2).getByRole('radio').isChecked())
    // Another one, and taken at once while its score still rolls.
    await row.last().click()
    await page.press(plate.tonight)
    await page.getByRole('heading', { level: 1, name: words.meals }).waitFor()
    await page.locator('.meal-row[aria-expanded=true]').filter({ hasText: name }).waitFor()
    await until(() => Object.keys(saved.at(-1)!.days).length > 0)
    const { days, answers } = saved.at(-1)!
    assert.deepEqual(Object.entries(days).map(([day, meals]) => [day, Object.keys(meals)]), [[TODAY, ['dinner']]])
    assert.equal(names.dishes[days[TODAY].dinner!.dish], name)
    assert.deepEqual([answers.week, answers.kitchens, answers.stop], [false, ['thai'], 3], 'the next plate starts where this one stood')
    await page.getByRole('heading', { level: 2, name: words.ask.title }).waitFor()
    await noWeekIn(page)
    await page.press(words.plan)
    await page.getByRole('dialog').getByRole('button', { name: new RegExp(`^${words.settings.eat}`) }).waitFor()
    await noWeekIn(page)
    await page.keyboard.press('Escape')
    await page.locator('dialog').waitFor({ state: 'detached' })
    await page.goBack()
    await page.waitForFunction(() => location.hash === '#/') // and to none of the questions
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('cooks one pot of lunches, and asks who eats along only for a dinner', async () => {
    const { backend, saved } = planBackend(null), page = await open(backend, '/meal-plan'), pot = page.getByRole('radio', { name: new RegExp(`^${prep.way}`) })
    await pot.check()
    assert.deepEqual(await page.locator('.wish[data-on] .picks button').allInnerTexts(), [words.meal.breakfast, words.meal.lunch, words.meal.dinner], 'no pot of snacks')
    assert.equal(await page.locator('.flow-steps i').count(), 4)
    await page.wish(prep.way, words.meal.lunch)
    await page.answer(words.myKitchen)
    await page.answer(words.everything)
    await page.answer(words.none)
    await page.getByRole('slider', { name: prep.many.lunch }).waitFor()
    await page.press('Asian')
    await page.press('Thai')
    const dish = page.locator('h1'), thai = new Set(book.dishes.filter(({ kitchen }) => kitchen === 'thai').map(({ id }) => names.dishes[id]))
    await until(async () => thai.has(await dish.innerText()))
    const name = await dish.innerText()
    await page.locator('.flow-ends').getByRole('button', { name: /^Cook/ }).click()
    await page.getByRole('button', { name: prep.isCooked, exact: true }).waitFor()
    await until(() => saved.at(-1)?.batches?.length === 1)
    await page.press(prep.notNow)
    await page.getByText(prep.dropMine, { exact: true }).waitFor()
    await page.press(prep.keepIt)
    await page.locator('dialog').waitFor({ state: 'detached' })
    assert.deepEqual([saved.at(-1)!.days, saved.at(-1)!.answers.week, saved.at(-1)!.answers.kitchens], [{}, false, ['thai']])
    await page.evaluate(() => { location.hash = '/meal-plan' })
    await page.getByRole('heading', { level: 1, name: words.meals }).waitFor()
    await page.getByRole('link', { name: new RegExp(name) }).or(page.getByRole('button', { name: new RegExp(name) })).first().waitFor()
    await page.getByRole('link', { name: new RegExp(`^${words.list}`) }).waitFor()
    await noWeekIn(page)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('fills a whole week later around the meal that is there, and gives it back again', async () => {
    const plan = plannedWeek(), dinner = { ...plan.days[DAYS[1]].dinner!, mine: true as const }
    const { backend, saved } = planBackend({ ...plan, days: { [DAYS[1]]: { dinner } }, answers: { ...plan.answers, week: false } }), page = await open(backend, '/meal-plan')
    await page.getByRole('heading', { level: 1, name: words.meals }).waitFor()
    await page.wish(words.ask.week)
    await page.getByText(plate.built, { exact: true }).waitFor()
    // A meal that is over is nothing a week is built around.
    const late = await open(planBackend({ ...plan, days: { [addDays(TODAY, -1)]: { dinner } }, answers: { ...plan.answers, week: false } }).backend, '/meal-plan')
    await late.wish(words.ask.week)
    await late.locator('.dish-row-photos label').nth(1).waitFor()
    assert.equal(await late.getByText(plate.built, { exact: true }).count(), 0)
    await late.locator('.dish-row-photos label').nth(1).click()
    await late.getByText(plate.built, { exact: true }).waitFor()
    assert.deepEqual(late.errors, [])
    await late.context().close()

    await page.answer(words.make)
    await page.getByRole('heading', { name: words.ready }).waitFor()
    await page.press(words.toWeek)
    await page.getByRole('heading', { level: 1, name: words.week }).waitFor()
    await until(() => saved.at(-1)?.answers.week === true)
    const { days } = saved.at(-1)!
    assert.equal(days[DAYS[1]].dinner!.dish, dinner.dish)
    assert.ok(DAYS.slice(1).every((day) => Object.keys(days[day] ?? {}).length >= 4), JSON.stringify(meals(saved.at(-1)!)))

    await page.press(words.plan)
    await page.press(words.settings.onlyMine)
    await page.getByRole('heading', { level: 1, name: words.meals }).waitFor()
    await until(() => saved.at(-1)!.answers.week === false)
    assert.deepEqual(Object.values(saved.at(-1)!.days).flatMap((day) => Object.values(day)).filter((each) => each && Object.keys(each).length).map(({ dish }) => dish), [dinner.dish], 'what the person chose stays, and nothing else')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('lays a tapped dish beside the dinner that is chosen already', async () => {
    const plan = plannedWeek(), dinner = { ...plan.days[TODAY].dinner!, mine: true as const }
    const { backend, saved } = planBackend({ ...plan, days: { [TODAY]: { dinner } }, answers: { ...plan.answers, week: false } }), page = await open(backend, '/meal-plan')
    await page.wish(words.ask.week)
    const row = page.locator('.dish-row-photos label').filter({ hasNotText: names.dishes[dinner.dish] }).nth(1), name = (await row.locator('b').innerText()).trim()
    await row.click()
    await page.answer(words.make)
    await page.getByRole('heading', { name: words.ready }).waitFor()
    await until(() => saved.at(-1)?.answers.week === true)
    assert.deepEqual([TODAY, DAYS[1]].map((day) => names.dishes[saved.at(-1)!.days[day].dinner!.dish]), [names.dishes[dinner.dish], name])
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('takes a chosen meal out again, and promises no other dish in its place', async () => {
    const plan = plannedWeek(), dinner = { ...plan.days[DAYS[1]].dinner!, mine: true as const }, recipe = { id: 'r', name: 'Plain rice', serves: 2, meal: 'dinner' as const, foods: [['rice_dry', 200]] as [string, number][] }
    const { backend, saved } = planBackend({ ...plan, recipes: [recipe], days: { [DAYS[1]]: { dinner } }, answers: { ...plan.answers, week: false } }), page = await open(backend, '/meal-plan/recipes')
    await page.press(`${words.recipe.remove}: ${recipe.name}`)
    await page.getByText(words.recipe.removeMine, { exact: true }).waitFor()
    await page.keyboard.press('Escape')
    await page.evaluate(() => { location.hash = '/meal-plan' })
    await page.press(prep.dropIt)
    await page.getByRole('button', { name: new RegExp(names.dishes[dinner.dish]) }).waitFor({ state: 'detached' })
    assert.equal(await page.evaluate(() => document.activeElement?.textContent), words.meals, 'the keyboard keeps a place')
    await until(() => saved.length > 0 && !Object.keys(saved.at(-1)!.days).length)
    assert.equal(await page.getByRole('link', { name: new RegExp(`^${words.list}`) }).count(), 0, 'nothing is left to buy')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('has a library for every kitchen, meal and day, and leaves the kitchens of the week alone', async () => {
    const plan = plannedWeek(), { backend, saved } = planBackend(plan), page = await open(backend, '/meal-plan'), library = page.getByRole('dialog')
    await page.press(new RegExp(`^${plate.allDishes}`))
    const rows = library.locator('.library > li')
    await rows.first().waitFor()
    assert.ok(await rows.count() > 40, `${await rows.count()} dishes for one meal of one kitchen`)
    await library.getByText(plate.chooseFrom(await rows.count()), { exact: true }).waitFor()
    assert.deepEqual(await library.locator('h3').allInnerTexts(), [...plate.stops])
    for (const name of ['Asian', 'Thai', words.meal.breakfast]) await library.getByRole('button', { name, exact: true }).click()
    const day = library.getByRole('combobox', { name: plate.whichDay })
    assert.deepEqual([await day.inputValue(), await day.locator('option').count()], [DAYS[1], 6], 'the breakfast of today is over')
    await day.selectOption(DAYS[3])
    const name = (await rows.nth(1).locator('b').innerText()).trim()
    await rows.nth(1).getByRole('button').click()
    await page.getByRole('dialog').last().getByRole('button', { name: plate.takeIt, exact: true }).click()
    await page.locator('dialog').waitFor({ state: 'detached' })
    const landed = page.locator('.meal-row[aria-expanded=true]').filter({ hasText: name })
    await landed.waitFor()
    await until(() => saved.at(-1)?.days[DAYS[3]].breakfast?.mine)
    const { days, answers } = saved.at(-1)!
    assert.deepEqual([kitchenOf(days[DAYS[3]].breakfast!), names.dishes[days[DAYS[3]].breakfast!.dish]], ['thai', name])
    assert.deepEqual(answers.kitchens, plan.answers.kitchens)
    assert.equal(kitchenOf(days[DAYS[4]].breakfast!), 'mediterranean', 'the other days stay as they were')
    await until(() => page.evaluate(() => document.activeElement?.matches('.meal-row[aria-expanded=true]')))

    // The dish of this day and meal has a tick, for eyes and for ears.
    await page.press(new RegExp(`^${plate.allDishes}`))
    await library.getByRole('button', { name: words.meal.dinner, exact: true }).click()
    const planned = names.dishes[days[TODAY].dinner!.dish]
    await library.locator('[aria-current=true]').filter({ hasText: planned }).locator('.tick').waitFor()
    assert.equal(await library.locator('[aria-current=true]').count(), 1)

    // The meal after training stays that meal. It is no snack.
    await library.getByRole('button', { name: words.meal.post_workout, exact: true }).click()
    await rows.first().getByRole('button').click()
    await page.getByRole('dialog').last().getByRole('button', { name: plate.takeIt, exact: true }).click()
    await until(() => Object.values(saved.at(-1)!.days).some(({ post_workout: own }) => own?.mine))
    assert.ok(!Object.values(saved.at(-1)!.days).some(({ snack }) => snack?.mine))
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('logs a dish of the library once and for today, also where the meal of today is over', async () => {
    const { backend } = planBackend(plannedWeek()), page = await open(backend, '/meal-plan'), sheet = page.getByRole('dialog')
    await page.press(new RegExp(`^${plate.allDishes}`))
    await sheet.getByRole('button', { name: words.meal.breakfast, exact: true }).click()
    assert.equal(await sheet.getByRole('combobox').inputValue(), DAYS[1])
    await sheet.locator('.library button').first().click()
    await sheet.last().getByRole('button', { name: /^Add all/ }).click()
    await sheet.last().getByRole('button', { name: plate.takeOut.breakfast }).waitFor()
    assert.equal(await sheet.last().getByRole('button', { name: /^Add all/ }).count(), 0)
    assert.deepEqual([...new Set(backend.writes.filter(({ table }) => table === 'log_structured_meal').map(({ body }) => (body as { p_meal: { local_date: string } }).p_meal.local_date))], [TODAY])
    // Another dish, tapped while this one still goes away, opens and stays.
    const second = await sheet.locator('.library b').nth(1).innerText()
    await page.evaluate(() => {
      const sheet = document.querySelectorAll('dialog')[1]
      sheet.addEventListener('close', () => setTimeout(() => document.querySelectorAll<HTMLElement>('.library button')[1].click(), 50))
      sheet.querySelector<HTMLElement>('button')!.click()
    })
    await page.waitForTimeout(1200)
    assert.deepEqual(await page.locator('dialog').nth(1).getByRole('heading', { level: 2 }).allInnerTexts(), [second])
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('offers no dish for a day of a break, because that would end it', async () => {
    const plan = plannedWeek(), { backend, saved } = planBackend({ ...plan, days: Object.fromEntries(Object.entries(plan.days).filter(([day]) => day >= DAYS[3])) })
    const page = await open(backend, '/meal-plan'), sheet = page.getByRole('dialog'), take = sheet.getByRole('button', { name: new RegExp(`^(${plate.tonight}|${plate.takeIt})$`) })
    await page.getByText(words.pause('Thursday'), { exact: true }).waitFor()
    await page.press(new RegExp(`^${plate.allDishes}`))
    await sheet.locator('.library button').nth(3).click()
    await sheet.last().getByRole('button', { name: /^Add all/ }).waitFor()
    assert.equal(await take.count(), 0)
    await page.keyboard.press('Escape')
    await sheet.getByRole('combobox').selectOption(DAYS[4])
    await sheet.locator('.library button').nth(3).click()
    await take.waitFor()
    await page.evaluate(() => { location.hash = '/meal-plan/plate' })
    await page.locator('.dish-row-photos label').nth(2).click()
    await page.getByRole('button', { name: plate.ingredients, exact: true }).waitFor()
    assert.equal(await page.getByRole('button', { name: plate.tonight, exact: true }).count(), 0)
    assert.ok(saved.every(({ days }) => !days[TODAY]), 'the break goes on')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('puts an own recipe on the next dinner of someone who plans no week', async () => {
    const plan = plannedWeek(), recipe = { id: 'r', name: 'Pasta', serves: 2, meal: 'dinner' as const, foods: [['pasta_dry', 200], ['chicken_breast_raw', 300]] as [string, number][] }
    const { backend, saved } = planBackend({ ...plan, recipes: [recipe], days: {}, answers: { ...plan.answers, week: false } }), page = await open(backend, '/meal-plan/recipes')
    await page.press(`${words.recipe.serve}: ${recipe.name}`)
    await until(() => saved.at(-1)?.days[TODAY]?.dinner?.dish === 'own:r')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('builds the week around a dish that was tapped and one from the library', async () => {
    const { backend, saved } = planBackend(null), page = await open(backend, '/meal-plan'), library = page.getByRole('dialog').first()
    await page.wish(words.ask.week)
    for (const name of [words.myKitchen, words.everything, words.none, words.next]) await page.answer(name)
    const row = page.locator('.dish-row-photos label'), name = (await row.nth(1).locator('b').innerText()).trim(), says = page.getByText(plate.built, { exact: true })
    assert.equal(await says.count(), 0)
    await row.nth(1).click()
    await says.waitFor()
    // The photo is the other door to the library.
    await page.locator('.plate').getByRole('button', { name: plate.allDishes }).click()
    for (const each of ['Asian', 'Indian', words.meal.lunch]) await library.getByRole('button', { name: each, exact: true }).click()
    await library.getByRole('combobox').selectOption(DAYS[2])
    await library.locator('.library button').first().click()
    await page.getByRole('dialog').last().getByRole('button', { name: plate.takeIt, exact: true }).click()
    await page.locator('dialog').waitFor({ state: 'detached' })
    assert.equal(saved.length, 0, 'it is a draft until the week is made')
    await page.answer(words.make)
    await page.getByRole('heading', { name: words.ready }).waitFor()
    await until(() => saved.length > 0)
    const { days, answers } = saved[0]
    assert.deepEqual([names.dishes[days[TODAY].dinner!.dish], days[TODAY].dinner!.mine], [name, true])
    assert.deepEqual([kitchenOf(days[DAYS[2]].lunch!), days[DAYS[2]].lunch!.mine], ['indian', true])
    assert.deepEqual([answers.week, answers.kitchens], [true, ['mediterranean']])
    assert.ok(DAYS.every((day) => Object.keys(days[day] ?? {}).length >= 3), JSON.stringify(meals(saved[0])))
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('offers no new plan before it knows whether one is running', async () => {
    const { backend } = planBackend(plannedWeek()), answer = backend.answer.bind(backend)
    let isDown = true
    backend.answer = (route) => isDown && route.request().url().includes('/meal_plans') ? route.abort() : answer(route)
    const page = await open(backend, '/')
    await page.getByRole('link', { name: 'Settings' }).waitFor()
    assert.equal(await page.locator('.plan-door').count(), 0)
    await page.evaluate(() => { location.hash = '/meal-plan' })
    await page.getByRole('heading', { name: words.notYet }).waitFor()
    assert.equal(await page.getByRole('heading', { name: words.ask.title }).count(), 0)
    isDown = false
    await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')))
    await page.getByRole('heading', { name: words.week }).waitFor()
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('opens the week by itself when the server was away for a while', async () => {
    const { backend } = planBackend(plannedWeek()), answer = backend.answer.bind(backend)
    // The library asks four times within seven seconds and then gives up. The browser itself never was offline.
    let lost = 0
    backend.answer = (route) => route.request().url().includes('/meal_plans') && route.request().method() === 'GET' && lost++ < 4 ? route.abort() : answer(route)
    const page = await open(backend, '/meal-plan')
    await page.getByRole('heading', { name: words.notYet }).waitFor()
    await page.getByRole('heading', { name: words.week }).waitFor()
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('opens the week without an error when the answer about a coach is lost', async () => {
    const { backend } = planBackend(plannedWeek()), answer = backend.answer.bind(backend)
    let lost = 0
    backend.answer = (route) => { if (!route.request().url().includes('/coach_get_my_context')) return answer(route); lost++; return route.abort() }
    const page = await open(backend, '/meal-plan')
    await page.getByRole('heading', { name: words.week }).waitFor()
    await until(() => lost > 0)
    // The next question leaves only after the first answer was dealt with.
    await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')))
    await until(() => lost > 1)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  /** Opens the week, and writes down how many lines stand above it the moment the plan's worker has answered. */
  const seesAnswer = () => {
    window.Worker = class extends Worker {
      constructor(...parts: ConstructorParameters<typeof Worker>) {
        super(...parts)
        // After the website's own listener.
        queueMicrotask(() => this.addEventListener('message', () => { document.body.dataset.lines ??= String(document.querySelectorAll('.notes .reason').length) }))
      }
    }
    location.hash = '/meal-plan'
  }

  it('draws the lines above the week at once, so that no touch comes in between', async () => {
    const page = await open(planBackend(plannedWeek()).backend, '/')
    await page.getByRole('link', { name: 'Settings' }).waitFor()
    await page.evaluate(seesAnswer)
    await page.locator('body[data-lines]').waitFor()
    assert.notEqual(await page.locator('body').getAttribute('data-lines'), '0')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('opens the meal that is touched while the lines above it come late', async () => {
    const page = await open(planBackend(plannedWeek()).backend, '/')
    await page.getByRole('link', { name: 'Settings' }).waitFor()
    let answer = () => {}
    const isTouched = new Promise<void>((resolve) => { answer = resolve })
    await page.route(/planWorker/, async (route) => { await isTouched; await route.continue() })
    await page.evaluate(seesAnswer)
    const row = page.locator('.meal-row').filter({ hasText: names.dishes[plannedWeek().days[TODAY].dinner!.dish] }).first(), late = page.locator('.notes .reason')
    // At its upper edge, so that one line more is enough to push it away from under the finger.
    await row.hover({ position: { x: 40, y: 6 } })
    assert.equal(await late.count(), 0)
    await page.mouse.down()
    answer()
    await page.locator('body[data-lines]').waitFor()
    await new Promise((resolve) => setTimeout(resolve, 300))
    await page.mouse.up()
    await late.first().waitFor()
    assert.equal(await row.getAttribute('aria-expanded'), 'true')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('takes the food that is touched while more foods are found', async () => {
    const page = await open(planBackend(plannedWeek()).backend, '/meal-plan'), carrot: string = names.foods.carrot
    let answer = () => {}
    const isTouched = new Promise<void>((resolve) => { answer = resolve })
    await page.route(/food-lookup/, async (route) => { await isTouched; await route.fallback() })
    await page.getByRole('heading', { name: words.week }).waitFor()
    await page.press(plate.ingredients)
    const sheet = page.getByRole('dialog').first(), rows = page.locator('.rows button')
    await sheet.locator('.food-name').first().click()
    const asked = page.waitForRequest(/food-lookup/)
    await page.getByRole('searchbox').fill(carrot)
    await asked
    const before = await rows.count()
    await rows.first().hover({ position: { x: 40, y: 6 } })
    await page.mouse.down()
    answer()
    await new Promise((resolve) => setTimeout(resolve, 1500))
    assert.equal(await rows.count(), before, 'nothing moves under a finger')
    await page.mouse.up()
    await sheet.getByRole('button', { name: `${carrot}. ${plate.missing}` }).waitFor()
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('makes no plan for the five groups, and keeps the answer nowhere', async () => {
    const { backend, saved } = planBackend(null), page = await open(backend, '/meal-plan'), sent: string[] = []
    page.on('request', (request) => sent.push(`${request.url()} ${request.postData() ?? ''}`))
    await page.wish(words.ask.week)
    await page.answer(words.myKitchen)
    await page.answer(words.everything)
    for (const group of SAFETY) {
      const [name, answer] = words.groups[group]
      const kept = () => page.evaluate(() => JSON.stringify([{ ...localStorage }, { ...sessionStorage }, history.state, location.href]))
      const before = await kept()
      await page.press(name)
      await page.getByText(answer, { exact: true }).waitFor()
      assert.equal(await page.getByRole('button', { name: words.next }).count(), 0)
      assert.equal(await kept(), before, group)
      await page.press(words.notMe)
    }
    const { [SAFETY[0]]: [first] } = words.groups
    await page.press(first)
    await page.reload()
    await page.getByRole('heading', { name: words.ask.title }).waitFor()
    assert.deepEqual(sent.filter((each) => /pregnan|insulin|kidney|eating.disorder|medical/i.test(each)), [])
    assert.equal(saved.length, 0)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('has kind words and no door for someone under 19', async () => {
    const { backend } = planBackend(null, { profile: { birthdate: '2010-03-01' } }), page = await open(backend, '/meal-plan')
    await page.getByText(words.young).waitFor()
    await page.evaluate(() => { location.hash = '/' })
    await page.getByRole('link', { name: 'Settings' }).waitFor()
    assert.equal(await page.locator('.plan-door').count(), 0)
    await page.context().close()
  })

  it('asks for the tools once, and finds the answer of an ended plan', async () => {
    const { backend } = planBackend(null), page = await open(backend, '/meal-plan')
    const ticked = () => page.locator('.tools button[aria-pressed=true]').allInnerTexts(), usual = [plate.appliances.microwave, plate.appliances.hob, plate.appliances.oven, plate.appliances.kettle, plate.appliances.blender]
    await page.wish(words.ask.week)
    await page.getByRole('heading', { name: plate.equipmentTitle }).waitFor()
    assert.deepEqual(await ticked(), usual)
    await page.context().close()

    backend.rows('meal_plans').push({ id: 'old', user_id: ME, revision: 3, plan: plannedWeek({ appliances: ['microwave', 'air_fryer'] }), created_at: '2026-10-01', ended_at: '2026-11-01' })
    const again = await open(backend, '/meal-plan')
    await again.wish(words.ask.one)
    await again.getByText(words.toolsBefore).waitFor()
    assert.deepEqual(await again.locator('.tools button[aria-pressed=true]').allInnerTexts(), [plate.appliances.microwave, plate.appliances.air_fryer])
    assert.deepEqual([...page.errors, ...again.errors], [])
    await again.context().close()
  })

  it('shows a dish that lacks a tool last, says why, and takes a new oven without touching the week', async () => {
    const plan = plannedWeek({ appliances: ['microwave', 'hob', 'kettle', 'blender'], kitchens: ['italian'], stop: 3 })
    const { backend, saved } = planBackend(plan), page = await open(backend, '/meal-plan/plate'), needs = plate.needs(['oven']), library = () => page.locator('.dish-row').getByRole('button', { name: plate.allDishes }).click()
    await library()
    const rows = page.getByRole('dialog').locator('section').first().locator('.with-plate')
    await rows.first().waitFor()
    const laid = await rows.evaluateAll((all) => all.map((row) => {
      const plate = row.querySelector('.small-plate')?.getBoundingClientRect(), photos = [...row.querySelectorAll('img')]
      return { clear: [...row.querySelectorAll('strong, small, .tool-line')].every((text) => text.getBoundingClientRect().left >= (plate?.right ?? 0)), broken: photos.some((photo) => photo.complete && !photo.naturalWidth && photo.checkVisibility()) }
    }))
    assert.deepEqual(laid.filter(({ clear, broken }) => !clear || broken), [], 'no text on a plate, and no broken frame where a photo cannot be read')
    const lacking = await rows.evaluateAll((all, text) => all.map((each) => each.textContent!.includes(text)), needs)
    assert.ok(lacking.includes(true) && !lacking[0], 'nothing is hidden, and it does not come first')
    assert.deepEqual(lacking, [...lacking].sort((a, b) => Number(a) - Number(b)))
    const picked = names.dishes, lacks = rows.filter({ hasText: needs }), name = (await lacks.first().locator('b').innerText()).trim()
    await lacks.first().click()
    const sheet = page.getByRole('dialog').last()
    await sheet.getByRole('heading', { name: plate.lacking(['oven']) }).waitFor()
    await sheet.getByRole('button', { name: plate.anyway, exact: true }).click()
    await until(() => picked[saved.at(-1)?.days[TODAY].dinner?.dish ?? ''] === name)
    await page.locator('dialog').waitFor({ state: 'detached' })
    await library()
    await lacks.filter({ hasNotText: name }).first().click()
    await page.getByRole('dialog').last().getByRole('button', { name: plate.haveNow(1), exact: true }).click()
    await until(() => saved.some(({ answers }) => answers.appliances.includes('oven')))
    for (const [day, meals] of Object.entries(plan.days)) for (const [meal, { dish }] of Object.entries(meals)) if (day !== TODAY || meal !== 'dinner') assert.equal(saved.at(-1)!.days[day][meal as PlanMeal]!.dish, dish, `${day} ${meal}`)
    await page.keyboard.press('Escape')
    await rows.filter({ hasText: needs }).first().waitFor({ state: 'detached' })
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('logs a planned meal once, and undoes it', async () => {
    const { backend } = planBackend(plannedWeek()), page = await open(backend, '/meal-plan')
    await page.press(words.log)
    // The stand-in keeps no meals, so the same one may be sent again.
    const logged = () => new Set(backend.writes.filter(({ table }) => table === 'log_structured_meal').map(({ body }) => (body as { p_meal: { id: string } }).p_meal.id)).size
    await until(() => logged() > 0)
    await page.press(plate.ingredients)
    await page.getByRole('dialog').getByRole('button', { name: plate.takeOut.lunch }).waitFor()
    assert.equal(await page.getByRole('dialog').getByRole('button', { name: /^Add all/ }).count(), 0, 'what is logged is not offered again')
    await page.keyboard.press('Escape')
    await page.press(words.undo)
    await page.getByRole('button', { name: words.log, exact: true }).first().waitFor()
    assert.equal(logged(), 1)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('warns for the food that is on the plate now, before anyone taps', { skip: !names.cautions && 'the names have no cautions yet' }, async () => {
    const plan = plannedWeek(), warning: string = names.cautions.broad_beans, beans: string = names.foods.fava_frozen, peas: string = names.foods.peas_frozen
    plan.days[TODAY].lunch = { dish: 'ME07', foods: dishes.get('ME07')!.foods, way: 'tailored', mine: true }
    const { backend, saved } = planBackend(plan), page = await open(backend, '/meal-plan'), says = page.getByText(warning, { exact: true })
    await page.getByRole('heading', { name: words.week }).waitFor()
    await says.waitFor()
    await page.press(plate.ingredients)
    const sheet = page.getByRole('dialog').first(), inSheet = sheet.getByText(warning, { exact: true })
    await inSheet.waitFor()
    const swap = async (from: string, to: string) => {
      await sheet.getByRole('button', { name: `${from}. ${plate.missing}` }).click()
      await page.getByRole('searchbox').fill(to)
      await page.getByRole('dialog').last().getByRole('button', { name: to }).first().click()
      await sheet.getByRole('button', { name: `${to}. ${plate.missing}` }).waitFor()
    }
    await swap(beans, names.foods.chickpeas_tin)
    assert.equal(await inSheet.count(), 0, 'gone with the food')
    await swap(peas, beans)
    await inSheet.waitFor()
    await swap(beans, names.foods.carrot)
    await sheet.getByRole('button', { name: plate.takeIt }).click()
    await until(() => saved.some(({ days }) => days[TODAY].lunch!.foods.some(([key]) => key === 'carrot')))
    assert.equal(await says.count(), 0, 'and the week knows')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('offers no food on the plate that the person leaves out, and any food in an own recipe', async () => {
    const { backend } = planBackend(plannedWeek({ leaveOut: ['milk'] })), page = await open(backend, '/meal-plan')
    const offers = async (query: string) => {
      await page.getByRole('searchbox').fill(query)
      await page.locator('.rows button').first().waitFor()
      return (await page.locator('.rows button b').allInnerTexts()).map((name) => name.trim())
    }
    await page.getByRole('heading', { name: words.week }).waitFor()
    await page.press(plate.ingredients)
    await page.getByRole('dialog').first().locator('.food-name').first().click()
    const found = await offers('milk')
    assert.ok(found.includes(names.foods.coconut_milk) && !found.includes(names.foods.milk), found.join())
    await page.goto(page.url().replace(/#.*/, '#/meal-plan/recipes'))
    await page.press(words.recipe.add)
    assert.ok((await offers('milk')).includes(names.foods.milk))
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('saves a new diet and its week in one step', async () => {
    const { backend, saved } = planBackend(plannedWeek()), page = await open(backend, '/meal-plan')
    await page.press(words.plan)
    await page.getByRole('button', { name: words.settings.eat }).click()
    await page.getByRole('dialog').getByRole('button', { name: words.diets.vegan, exact: true }).click()
    await page.keyboard.press('Escape')
    await until(() => saved.some(({ answers }) => answers.diet === 'vegan'))
    for (const plan of saved.filter(({ answers }) => answers.diet === 'vegan')) {
      assert.ok(meals(plan).every((count) => count >= 3), String(meals(plan)))
      const planned = Object.values(plan.days).flatMap((day) => Object.values(day)).map(({ dish }) => dishes.get(dish)!)
      assert.deepEqual(planned.filter(({ diet }) => diet !== 'vegan').map(({ id }) => id), [])
    }
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('remembers what was bought, and puts an own recipe on the table', async () => {
    const { backend, saved } = planBackend(plannedWeek()), page = await open(backend, '/meal-plan/shopping')
    await page.getByRole('checkbox').first().click()
    await until(() => Object.keys(saved.at(-1)?.bought ?? {}).length > 0)
    await page.evaluate(() => { location.hash = '/meal-plan/recipes' })
    await page.press(words.recipe.add)
    await page.press(words.recipe.paste)
    await page.locator('.paste').fill('Tomato pasta\n200 g pasta\n1 tin chopped tomatoes\n2 tbsp olive oil')
    await page.press(words.recipe.read)
    await page.press(words.recipe.save)
    await page.getByRole('button', { name: new RegExp(`^${words.recipe.serve}`) }).click()
    await until(() => saved.some(({ days, recipes }) => recipes.length === 1 && days[TODAY].dinner?.dish === `own:${recipes[0].id}`))
    assert.equal(saved.at(-1)!.recipes[0].name, 'Tomato pasta')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  const label = (id: string, over = {}) => ({
    id: `00000000-0000-4000-8000-00000000${id}`, owner_user_id: null, name: 'Satay sauce', names_i18n: {}, brand: null, barcode: null, source: 'open_food_facts', provider_product_id: `off:${id}`, external_image_url: null,
    package_quantity: null, nutrition_basis: 'per_100g', preparation_state: 'as_sold', kcal_100: 250, protein_100: 8, carbs_100: 16, fat_100: 17, fibre_100: 2, sugar_100: 10, saturated_fat_100: 4, salt_100: 1.8, water_ml_100: null,
    serving_amount: null, serving_unit: null, serving_grams_or_ml: null, piece_grams_or_ml: null, provider_updated_at: null, confidence: 'complete', created_at: '2026-01-01T00:00:00Z', updated_at: '2026-01-01T00:00:00Z', ...over,
  })

  it('keeps a line nobody found a food for, says why the recipe stays off the table, and lets a food take its place', async () => {
    const { backend, saved } = planBackend(plannedWeek({ leaveOut: ['milk'] })), page = await open(backend, '/meal-plan/recipes'), line = '6 tbsp satay sauce'
    const own = () => saved.at(-1)?.recipes[0], says = page.getByText(words.recipe.nobodyKnows(line)), jar = label('5a7a')
    backend.replies['food-lookup'] = { results: [label('5a7b', { name: 'Satay sauce, no salt told', salt_100: null }), jar] }
    await page.press(words.recipe.add)
    await page.press(words.recipe.paste)
    await page.locator('.paste').fill(`Satay rice\n200 g rice\n${line}\n200 ml water\nSalt to taste`)
    await page.press(words.recipe.read)
    await says.waitFor()
    await page.press(words.recipe.save)
    await until(() => !!own())
    assert.deepEqual([own()!.foods.map(([food]) => food), own()!.unknown], [['rice_dry', 'salt'], [line]], 'the line is kept, and water and salt are no riddle')
    await page.getByRole('button', { name: new RegExp(`^${words.recipe.serve}`) }).click()
    await says.waitFor()

    await page.getByRole('button', { name: /^Satay rice/ }).click()
    const find = `${words.recipe.findIt}: ${line}`, field = page.getByRole('searchbox', { name: words.recipe.find })
    await page.press(find)
    await until(async () => await field.inputValue() === 'satay sauce')
    await page.press(/^Satay sauce, no salt told/)
    await page.getByRole('alert').getByText(words.recipe.noLabel).waitFor()
    await page.press(find)
    await page.press(/^Satay sauce\s*100/)
    assert.equal(await page.getByRole('spinbutton', { name: words.recipe.grams('Satay sauce') }).inputValue(), '78', 'six spoons, as the line said')
    assert.equal(await page.getByRole('button', { name: find }).count(), 0)
    await page.press(words.recipe.save)
    await until(() => own()!.foods.length === 3)
    assert.deepEqual([own()!.foods.map(([food]) => food), 'unknown' in own()!], [['rice_dry', 'salt', jar.id], false])
    await page.getByRole('button', { name: new RegExp(`^${words.recipe.serve}`) }).click()
    await page.getByText(words.recipe.cannot).waitFor()
    assert.ok(!Object.values(saved.at(-1)!.days).some((day) => Object.values(day).some(({ dish }) => dish.startsWith('own:'))), 'milk is left out, and nobody knows what is in the jar')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('takes a line it is not sure of for unknown until someone says that the food is right', async () => {
    const { backend, saved } = planBackend(plannedWeek({ leaveOut: ['sesame'] })), page = await open(backend, '/meal-plan/recipes'), line = '200 g rice with furikake'
    const own = () => saved.at(-1)?.recipes[0]
    await page.press(words.recipe.add)
    await page.press(words.recipe.paste)
    await page.locator('.paste').fill(`Seaweed rice\n${line}\n2 eggs`)
    await page.press(words.recipe.read)
    await page.getByText(words.recipe.unsure(line)).waitFor()
    await page.press(words.recipe.save)
    await until(() => !!own())
    assert.deepEqual(own()!.unknown, [line])
    await page.getByRole('button', { name: new RegExp(`^${words.recipe.serve}`) }).click()
    await page.getByText(words.recipe.nobodyKnows(line)).waitFor()

    // Opened again, the line stands at its food, once.
    const foods = page.locator('.recipe-foods > li'), right = page.getByRole('button', { name: new RegExp(`^${words.recipe.right}`) }), reopen = () => page.getByRole('button', { name: /^Seaweed rice/ }).click()
    await reopen()
    await page.getByText(words.recipe.unsure(line)).waitFor()
    assert.deepEqual([await foods.count(), await page.locator('.recipe-foods .unknown').count()], [2, 0])
    await page.press(words.recipe.save)
    await until(() => saved.length > 1)
    assert.deepEqual([own()!.foods, own()!.unknown], [[['rice_dry', 200], ['egg', 110]], [line]], 'nothing changes by opening and saving')

    // The food someone finds takes the place of the wrong one, and is not weighed next to it.
    await reopen()
    await page.press(`${words.recipe.findIt}: ${line}`)
    await page.waitForFunction((label) => document.querySelector<HTMLInputElement>(`input[aria-label="${label}"]`)?.value === 'rice', words.recipe.find)
    await page.getByRole('searchbox', { name: words.recipe.find }).fill('rice noodles')
    await page.locator('.rows button').first().click()
    assert.equal(await foods.count(), 2)
    await page.press(words.recipe.save)
    await until(() => !('unknown' in own()!))
    assert.deepEqual(own()!.foods, [['rice_noodles_dry', 200], ['egg', 110]])

    await reopen()
    await page.press(words.recipe.paste)
    await page.locator('.paste').fill('100 g rice with sprinkles')
    await page.press(words.recipe.read)
    await right.click()
    await page.press(words.recipe.save)
    await until(() => own()!.foods.length === 3)
    assert.ok(!('unknown' in own()!))
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('knows the name of a food from the shared catalogue that only a recipe of another device names', async () => {
    const jar = label('5a7a', { name: 'Jar from the corner shop' }), recipe = { id: 'r', name: 'Satay rice', serves: 2, meal: 'dinner' as const, foods: [['rice_dry', 200], [jar.id, 78]] as [string, number][] }
    const { backend } = planBackend({ ...plannedWeek(), recipes: [recipe] })
    // The first request for foods brings the thousand newest, and this one is not among them.
    backend.rows('foods').push(jar, ...Array.from({ length: 1000 }, (_, i) => label(`${1000 + i}`, { name: `Pantry ${i}`, updated_at: '2026-12-01T00:00:00Z' })))
    const page = await open(backend, '/meal-plan/recipes')
    await page.getByRole('button', { name: /^Satay rice/ }).click()
    await page.getByRole('spinbutton', { name: words.recipe.grams(jar.name) }).waitFor()
    assert.equal(await page.getByText(jar.id).count(), 0)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('leaves the breakfast someone always has to them, and says so under the shopping list', async () => {
    const plan = plannedWeek(), { backend } = planBackend({ ...plan, days: Object.fromEntries(Object.entries(plan.days).map(([day, { breakfast: _, ...rest }]) => [day, rest])) })
    for (const back of [1, 2, 3, 4, 5, 6]) {
      const day = addDays(TODAY, -back), id = `00000000-0000-4000-8000-0000000002${back}0`, at = `${day}T07:30:00Z`, sum = { kcal: 370, protein_g: 13, carbs_g: 60, fat_g: 7 }
      backend.rows('logged_meals').push({
        id, user_id: ME, local_date: day, meal_slot: 'breakfast', display_name: 'Breakfast', source_preset_id: null, source_planned_meal_id: null, logged_at: at, client_idempotency_key: id,
        logged_as: 'custom', total_kcal: 370, total_protein_g: 13, total_carbs_g: 60, total_fat_g: 7, created_at: at, updated_at: at,
      })
      backend.rows('logged_food_entries').push({
        id: `00000000-0000-4000-8000-0000000003${back}0`, meal_id: id, user_id: ME, food_id: null, sort_order: 0, snapshot_name: 'My oats', snapshot_brand: null, snapshot_preparation_state: 'dry',
        snapshot_nutrition_basis: 'per_100g', snapshot_kcal_100: 370, snapshot_protein_100: 13, snapshot_carbs_100: 60, snapshot_fat_100: 7, snapshot_fibre_100: 10, snapshot_sugar_100: 1,
        snapshot_saturated_fat_100: 1, snapshot_salt_100: 0, snapshot_water_ml_100: null, quantity: 100, unit: 'g', equivalent_amount: 100, ...sum, fibre_g: 10, sugar_g: 1, saturated_fat_g: 1, salt_g: 0, water_ml: null, created_at: at,
      })
    }
    const page = await open(backend, '/meal-plan/shopping')
    await page.getByText(words.shop.always('My oats')).waitFor()
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('offers the plan\'s dish where a meal is logged', async () => {
    const { backend } = planBackend(plannedWeek()), page = await open(backend, '/nutrition')
    await page.getByRole('button').filter({ hasText: /^Lunch13:00/ }).click()
    const meal = page.getByRole('dialog').last()
    await meal.getByText('From your plan').first().waitFor()
    await meal.getByText(names.dishes[LUNCH.dish]).first().waitFor()
    await page.context().close()
  })

  it('stays calm on a server that does not know the plans yet', async () => {
    const { backend } = planBackend(null), answer = backend.answer.bind(backend)
    backend.answer = async (route) => /meal_plan/.test(new URL(route.request().url()).pathname) && route.request().method() !== 'OPTIONS'
      ? route.fulfill({ status: 404, json: { code: 'PGRST205', message: 'Could not find the table' }, headers: { 'access-control-allow-origin': '*' } }) : answer(route)
    const page = await open(backend, '/')
    await page.getByRole('link', { name: 'Settings' }).waitFor()
    assert.equal(await page.locator('.plan-door').count(), 0)
    await page.evaluate(() => { location.hash = '/meal-plan' })
    await page.getByRole('heading', { name: words.notYet }).waitFor()
    assert.equal(await page.getByRole('alert').count(), 0)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })
})
