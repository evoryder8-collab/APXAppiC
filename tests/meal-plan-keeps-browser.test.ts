import { after, before, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import type { Page, WebSocketRoute } from '@playwright/test'
import { FLOW_WORDS } from '../src/components/plan/flowWords.ts'
import { PLATE_WORDS } from '../src/components/plan/words.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { setTable } from '../src/lib/cookbook/table.ts'
import type { MealPlan, PlannedDish } from '../src/lib/cookbook/types.ts'
import { mealsOf } from '../tools/cookbook/people.mjs'
import { book, email, ME, planBackend, plannedWeek, read } from './fixtures/mealPlan.ts'
import { NOW, startWebsite, TODAY, type Backend, type Website } from './fixtures/website.ts'

// What a person chose, ticked or typed in the plan stays, whatever else happens to the page.
const words = FLOW_WORDS.en, plate = PLATE_WORDS.en, week = plannedWeek()
const dishesOf = (plan: MealPlan) => Object.entries(plan.days).flatMap(([day, meals]) => Object.entries(meals).map(([meal, { dish }]) => `${day} ${meal} ${dish}`))
const withMilk = (plan: MealPlan) => Object.values(plan.days).flatMap((meals) => Object.values(meals)).filter(({ foods }) => foods.some(([key]) => book.foods[key].tags.includes('milk'))).length

describe('the meal plan keeps what a person did', () => {
  let site: Website
  before(async () => { site = await startWebsite() })
  after(() => site.close())
  const watched = (page: Page) => {
    const errors: string[] = []
    page.setDefaultTimeout(30_000)
    // WebKit calls a request that a reload cuts off an error of the page.
    page.on('pageerror', ({ message }) => { if (!/due to access control checks/.test(message)) errors.push(message) })
    return Object.assign(page, {
      errors, press: (name: string | RegExp) => page.getByRole('button', { name, exact: true }).last().click(),
      tick: (name: string) => page.getByRole('checkbox', { name: new RegExp(`^${name}`) }).click(),
      record: () => page.evaluate((key) => { const { unsent, row } = JSON.parse(localStorage.getItem(key)!); return (unsent ?? row).plan as MealPlan }, `apex.meal-plan.v1.${ME}`),
    })
  }
  type Watched = ReturnType<typeof watched>
  const open = async (backend: Backend, hash = '/meal-plan', options: Parameters<Website['open']>[1] = {}) => watched(await site.open(backend, { email, hash, ...options }))
  /** The same page after this ran before everything else in it. */
  const prepared = async (page: Watched, script: () => void) => { await page.addInitScript(script); await page.reload() }
  /** Every job of the plan takes a second longer, as on a slow phone. */
  const slowly = () => {
    const Real = Worker
    window.Worker = class extends Real { postMessage(message: unknown) { setTimeout(() => super.postMessage(message), 1000) } }
  }
  const until = async (done: () => boolean | Promise<boolean>) => {
    for (let tries = 0; tries < 150 && !await done(); tries++) await new Promise((resolve) => setTimeout(resolve, 100))
    assert.ok(await done())
  }
  /** Another app was in front. The website reads the day's food again. */
  const comeBack = async (page: Page) => {
    const again = page.waitForResponse((response) => response.url().includes('/logged_food_entries') && response.request().method() === 'GET')
    await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')))
    await again
    await page.waitForTimeout(700)
  }
  const ask = async (page: Watched, question: string) => {
    await page.press(words.plan)
    await page.getByRole('button', { name: new RegExp(`^${question}`) }).click()
  }
  const leavesOut = async (page: Watched, name: string) => { await ask(page, words.settings.eat); await page.press(words.choose); await page.tick(name) }
  const done = async (page: Watched) => { await page.getByRole('dialog').last().getByRole('button', { name: words.plan, exact: true }).click(); await page.locator('dialog').nth(1).waitFor({ state: 'detached' }) }
  const [milk] = words.hides.milk, [egg] = words.hides.egg, [peanut] = words.hides.peanut
  /** A question takes an answer once somebody can have read it. */
  const answer = async (page: Watched, name: string) => { await page.getByRole('button', { name, exact: true }).waitFor(); await page.waitForTimeout(550); await page.press(name) }
  const wantsWeek = async (page: Watched) => { await page.getByRole('radio', { name: new RegExp(`^${words.ask.week}`) }).check(); await answer(page, words.next) }

  it('stands as it was when the person comes back to it', async () => {
    const { backend, saved } = planBackend(week)
    const page = await open(backend, '/meal-plan/recipes')
    backend.latency = 100
    await page.press(words.recipe.add)
    await page.getByRole('dialog').getByRole('textbox').first().fill('Moussaka')
    await comeBack(page)
    assert.equal(await page.getByRole('dialog').getByRole('textbox').first().inputValue(), 'Moussaka')

    await page.goto(`${new URL(page.url()).origin}/#/meal-plan`)
    await leavesOut(page, peanut)
    await comeBack(page)
    assert.ok(await page.getByRole('checkbox', { name: new RegExp(`^${peanut}`) }).isChecked())
    await done(page)
    await until(() => saved.some(({ answers }) => answers.leaveOut.includes('peanut')))
    await page.keyboard.press('Escape')

    await page.goto(`${new URL(page.url()).origin}/#/meal-plan/shopping`)
    await page.locator('.reach button').nth(1).click()
    const list = () => page.locator('.ticks li').allInnerTexts(), two = await list(), at = await page.evaluate(() => { scrollTo(0, 300); return scrollY })
    await comeBack(page)
    assert.deepEqual([await list(), await page.evaluate(() => scrollY)], [two, at])
    assert.deepEqual(page.errors, [])
    await page.context().close()

    const setup = await open(planBackend(null).backend)
    await wantsWeek(setup)
    await answer(setup, words.myKitchen)
    await setup.press(words.choose)
    await setup.tick(peanut)
    await comeBack(setup)
    assert.ok(await setup.getByRole('checkbox', { name: new RegExp(`^${peanut}`) }).isChecked())
    assert.deepEqual(setup.errors, [])
    await setup.context().close()
  })

  it('still offers "Undo" when the server says that a meal was logged', async () => {
    const { backend } = planBackend(week), page = await open(backend), tell: (() => void)[] = []
    // As much of the realtime protocol as it takes to hear of a new row.
    await page.routeWebSocket(/realtime/, (socket: WebSocketRoute) => socket.onMessage((raw) => {
      const message = JSON.parse(String(raw)), isList = Array.isArray(message), [join, ref, topic, event, payload] = isList ? message : [message.join_ref, message.ref, message.topic, message.event, message.payload]
      const send = (name: string, body: object, to: string | null = null) => socket.send(JSON.stringify(isList ? [join, to, topic, name, body] : { topic, event: name, payload: body, ref: to, join_ref: join }))
      if (event !== 'phx_join') { if (event === 'heartbeat' || event === 'phx_leave') send('phx_reply', { status: 'ok', response: {} }, ref); return }
      const changes = (payload.config?.postgres_changes ?? []).map((each: object, index: number) => ({ ...each, id: index + 1 })) as { id: number; table: string }[]
      send('phx_reply', { status: 'ok', response: { postgres_changes: changes } }, ref)
      setTimeout(() => send('system', { status: 'ok', extension: 'postgres_changes', channel: topic, message: 'Subscribed to PostgreSQL' }), 20)
      for (const { id, table } of changes) if (table === 'logged_meals') tell.push(() => send('postgres_changes', { ids: [id], data: { type: 'INSERT', schema: 'public', table, commit_timestamp: NOW, columns: [], record: {}, errors: null } }))
    }))
    await page.reload()
    await page.getByRole('heading', { name: words.week }).waitFor()
    await until(() => tell.length > 0)
    await page.waitForTimeout(1500)
    await page.press(words.log)
    await until(() => backend.writes.some(({ table }) => table === 'log_structured_meal'))
    const { p_meal: meal, p_entries: entries } = backend.writes.find(({ table }) => table === 'log_structured_meal')!.body as unknown as { p_meal: { id: string }; p_entries: object[] }
    backend.rows('logged_meals').push({ ...meal, user_id: ME, total_kcal: 600, total_protein_g: 30, total_carbs_g: 50, total_fat_g: 20 })
    for (const each of entries) backend.rows('logged_food_entries').push({ ...each, meal_id: meal.id, user_id: ME })
    backend.latency = 200
    const heard = page.waitForResponse((response) => response.url().includes('/logged_food_entries'))
    for (const each of tell) each()
    await heard
    await page.waitForTimeout(1500)
    assert.equal(await page.getByRole('button', { name: words.undo, exact: true }).count(), 1)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('shows at once what the phone saved, and does not answer it', async () => {
    const { backend, saved } = planBackend(week), page = await open(backend)
    let tell: (() => void) | undefined
    await page.routeWebSocket(/realtime/, (socket: WebSocketRoute) => socket.onMessage((raw) => {
      const [join, ref, topic, event, payload] = JSON.parse(String(raw)), send = (id: string | null, name: string, body: object) => socket.send(JSON.stringify([join, id, topic, name, body]))
      const changes = ((payload?.config?.postgres_changes ?? []) as object[]).map((each, index) => ({ ...each, id: index + 1 }))
      send(ref, 'phx_reply', { status: 'ok', response: event === 'phx_join' ? { postgres_changes: changes } : {} })
      if (event === 'phx_join' && topic.includes(':apex-sync-')) tell = () => send(null, 'postgres_changes', { ids: [1], data: {
        schema: 'public', table: 'meal_plans', type: 'UPDATE', commit_timestamp: NOW, columns: [['id', 'uuid'], ['revision', 'int4'], ['ended_at', 'timestamptz']]
          .map(([name, type]) => ({ name, type })), record: (({ id, revision, ended_at }) => ({ id, revision, ended_at: ended_at ?? null }))(backend.rows('meal_plans')[0]),
        old_record: {}, errors: null,
      } })
    }))
    await page.reload()
    await page.getByRole('heading', { name: words.week }).waitFor()
    await until(() => tell !== undefined)
    await page.waitForTimeout(1500)
    let reads = 0
    page.on('request', (request) => { if (new URL(request.url()).pathname.endsWith('/meal_plans')) reads++ })
    tell!() // its own save
    await page.waitForTimeout(1000)
    assert.equal(reads, 0)
    // The phone has another target for the day than this page, and weighed the week for it.
    const theirs = plannedWeek({ leaveOut: ['milk'] }), row = backend.rows('meal_plans')[0], count = saved.length
    theirs.madeFor = { kcal: 2900, protein: 170, carbs: 330, fat: 90 }
    Object.assign(row, { revision: Number(row.revision) + 1, plan: theirs })
    tell!()
    await until(async () => (await page.record()).answers.leaveOut.join() === 'milk')
    await page.waitForTimeout(2500)
    assert.equal(saved.length, count)
    assert.equal((await page.record()).madeFor.kcal, 2900)

    // Nor two minutes later on another page of the plan. What the person ticks goes out at once.
    const pass = (minutes: number) => page.evaluate((minutes) => {
      const Now = Date
      window.Date = class extends Now {
        constructor(...parts: []) { if (parts.length) super(...parts); else super(Now.now() + minutes * 60_000) }
        static now() { return Now.now() + minutes * 60_000 }
      } as DateConstructor
      document.dispatchEvent(new Event('visibilitychange'))
    }, minutes)
    await page.evaluate(() => { location.hash = '/meal-plan/shopping' })
    await page.getByRole('checkbox').first().waitFor()
    await pass(2)
    await page.waitForTimeout(2500)
    assert.equal(saved.length, count)
    await page.getByRole('checkbox').first().click()
    await until(() => saved.length > count && Object.values(saved.at(-1)!.bought).flat().length === 1)
    // That was the plan of this page again, so it weighed the week for its own target. The phone answers, and has ten minutes once more.
    await until(() => saved.at(-1)!.madeFor.kcal !== 2900)
    await page.waitForTimeout(1000)
    const again = saved.length
    Object.assign(row, { revision: Number(row.revision) + 1, plan: theirs })
    await pass(3)
    await until(async () => (await page.record()).madeFor.kcal === 2900)
    await page.waitForTimeout(2500)
    assert.equal(saved.length, again)
    await pass(11)
    await until(() => saved.length > again)
    assert.notEqual(saved.at(-1)!.madeFor.kcal, 2900)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('hears of the other tab, and takes nothing back that was ticked there', async () => {
    const { backend, saved } = planBackend(week), a = await open(backend), b = watched(await a.context().newPage())
    await b.addInitScript(() => sessionStorage.setItem('apex.entry-granted.v1', '1'))
    await b.goto(a.url())
    await b.getByRole('heading', { name: words.week }).waitFor()
    // A person has the tab in front where they tap. The system gives one behind it next to no time.
    await a.bringToFront()
    await ask(a, words.settings.eat)
    await b.bringToFront()
    await leavesOut(b, milk)
    await done(b)
    await until(() => saved.some(({ answers }) => answers.leaveOut.includes('milk')))
    await a.bringToFront()
    // The question was open here all the time, without the milk.
    await a.press(words.choose)
    await a.tick(egg)
    await done(a)
    await until(() => saved.some(({ answers }) => answers.leaveOut.join() === 'egg,milk'))
    await a.getByRole('dialog').getByText(`${words.settings.leavesOut} ${egg.toLowerCase()}${words.and}${milk.toLowerCase()}`).waitFor()
    await a.getByRole('button', { name: new RegExp(`^${words.settings.who}`) }).click()
    await a.getByRole('button', { name: new RegExp(`^${words.someone}`) }).click()
    await done(a)
    await until(() => saved.some(({ answers }) => answers.guests.length === 1))
    await until(async () => { const { answers } = await b.record(); return answers.guests.length === 1 && answers.leaveOut.join() === 'egg,milk' })
    assert.equal(withMilk(saved.at(-1)!), 0)

    for (const page of [a, b]) await page.evaluate(() => { location.hash = '/meal-plan/shopping' })
    await a.getByRole('checkbox').nth(0).click()
    await until(() => b.getByRole('checkbox').nth(0).isChecked())
    await b.bringToFront()
    await b.getByRole('checkbox').nth(1).click()
    await until(() => a.getByRole('checkbox').nth(1).isChecked())
    assert.equal(Object.values((await a.record()).bought).flat().length, 2)
    // Two tabs that answer each other would save for ever.
    const count = await until(() => true).then(() => a.waitForTimeout(2500)).then(() => saved.length)
    await a.waitForTimeout(2500)
    assert.equal(saved.length, count)
    assert.deepEqual([...a.errors, ...b.errors], [])
    await a.context().close()
  })

  it('lets go of a tapped dish when the other tab leaves out what is in it', async () => {
    const { backend, saved } = planBackend(week), a = await open(backend), b = watched(await a.context().newPage()), names = read('names/en').dishes
    const goal = week.madeFor, known = { goal, lowest: 1200, meals: mealsOf('breakfast', 'lunch', 'snack', 'dinner') }
    const without = new Set(setTable({ ...week, answers: { ...week.answers, leaveOut: ['milk'] } }, known, book).listed.map(({ id }) => id))
    await b.addInitScript(() => sessionStorage.setItem('apex.entry-granted.v1', '1'))
    await b.goto(a.url().replace(/#.*/, `#/meal-plan/plate?day=${TODAY}&meal=dinner`))
    await b.locator('.dish-row-photos label').first().waitFor()
    // The slider came to rest, so this plate has answers of its own.
    await b.getByRole('slider').focus()
    await b.keyboard.press('ArrowRight')
    await b.waitForTimeout(2000)
    const gone = book.dishes.filter(({ id, kitchen }) => kitchen === 'mediterranean' && !without.has(id)).map(({ id }) => names[id] as string), row = b.locator('.dish-row-photos label')
    const shown = await row.evaluateAll((all) => all.map((each) => each.textContent!)), at = shown.findIndex((text) => gone.some((name) => text.includes(name)))
    assert.ok(at >= 0, shown.join())
    const name = gone.find((each) => shown[at].includes(each))!
    await row.nth(at).click()
    await b.getByRole('heading', { level: 1, name }).waitFor()
    await a.bringToFront()
    await leavesOut(a, milk)
    await done(a)
    await until(() => saved.some(({ answers }) => answers.leaveOut.includes('milk')))
    await b.bringToFront()
    await b.getByRole('heading', { level: 1, name }).waitFor({ state: 'detached' })
    const left = await row.evaluateAll((all) => all.map((each) => each.textContent!))
    assert.ok(left.length > 0 && !left.some((text) => gone.some((each) => text === each)), left.join())
    assert.deepEqual([...a.errors, ...b.errors], [])
    await a.context().close()
  })

  it('keeps what two tabs leave out at the same time', async () => {
    const { backend, saved } = planBackend(week), a = await open(backend), b = watched(await a.context().newPage())
    await b.addInitScript(() => sessionStorage.setItem('apex.entry-granted.v1', '1'))
    await b.goto(a.url())
    await b.getByRole('heading', { name: words.week }).waitFor()
    // Here the new week waits until the other tab has saved.
    await a.evaluate(() => {
      const send = Worker.prototype.postMessage, held: (() => void)[] = []
      Worker.prototype.postMessage = function (this: Worker, message: unknown) { held.push(() => send.call(this, message)) } as typeof send
      Object.assign(window, { goOn: () => { Worker.prototype.postMessage = send; held.forEach((each) => each()) } })
    })
    await a.bringToFront()
    await leavesOut(a, egg)
    await done(a)
    await b.bringToFront()
    await leavesOut(b, milk)
    await done(b)
    await until(() => saved.some(({ answers }) => answers.leaveOut.join() === 'milk'))
    await a.bringToFront()
    await a.evaluate(() => (window as unknown as { goOn: () => void }).goOn())
    await until(() => saved.some(({ answers }) => answers.leaveOut.includes('egg')))
    for (const page of [a, b]) await until(async () => (await page.record()).answers.leaveOut.join() === 'egg,milk')
    assert.equal(withMilk(saved.at(-1)!), 0)
    assert.deepEqual([...a.errors, ...b.errors], [])
    await a.context().close()
  })

  it('keeps what the phone left out while this page did not know of it', async () => {
    const { backend, saved } = planBackend(week), page = await open(backend)
    await page.getByRole('heading', { name: words.week }).waitFor()
    await page.waitForTimeout(2500) // the week is saved for this person's own target
    const [row] = backend.rows('meal_plans') as unknown as { revision: number; plan: MealPlan }[]
    Object.assign(row, { revision: row.revision + 1, plan: { ...row.plan, answers: { ...row.plan.answers, leaveOut: ['egg'] } } })
    await leavesOut(page, milk)
    await done(page)
    await until(() => saved.at(-1)?.answers.leaveOut.join() === 'egg,milk')
    await until(async () => (await page.record()).answers.leaveOut.join() === 'egg,milk')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('keeps what the phone said and chose while the plate before a whole week was open', async () => {
    const own = (day: string) => ({ dinner: { ...week.days[day].dinner!, mine: true as const } }), [first, second] = [addDays(TODAY, 1), addDays(TODAY, 3)]
    const { backend, saved } = planBackend({ ...week, days: { [first]: own(first) }, answers: { ...week.answers, week: false } }), page = await open(backend)
    await wantsWeek(page)
    await page.locator('.dish-row').waitFor()
    await page.waitForTimeout(2500) // the meal is saved for this person's own target
    const [row] = backend.rows('meal_plans') as unknown as { revision: number; plan: MealPlan }[]
    Object.assign(row, { revision: row.revision + 1, plan: { ...row.plan, days: { ...row.plan.days, [second]: own(second) }, answers: { ...row.plan.answers, leaveOut: ['milk'] } } })
    const chosen = [first, second].filter((day) => !own(day).dinner.foods.some(([key]) => book.foods[key].tags.includes('milk')))
    assert.ok(chosen.includes(second))
    await comeBack(page)
    await answer(page, words.make)
    await page.getByRole('heading', { name: words.ready }).waitFor()
    await until(() => saved.at(-1)?.answers.week === true)
    const { answers, days } = saved.at(-1)!
    assert.deepEqual(answers.leaveOut, ['milk'])
    assert.equal(withMilk(saved.at(-1)!), 0)
    for (const day of chosen) assert.equal(days[day].dinner!.dish, week.days[day].dinner!.dish, day)
    assert.ok(Object.values(days).filter((meals) => Object.keys(meals).length >= 3).length >= 6, 'and the week is there')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('keeps a tick when the person leaves with the browser\'s way back, or reloads at once', async () => {
    const { backend, saved } = planBackend(week), page = await open(backend, '/')
    await prepared(page, slowly)
    const go = async (hash: string) => { await page.evaluate((to) => { location.hash = to }, hash) }
    await go('/meal-plan')
    await leavesOut(page, milk)
    await page.goBack()
    await until(() => saved.some(({ answers }) => answers.leaveOut.includes('milk')))
    assert.equal(withMilk(saved.at(-1)!), 0)

    await go('/meal-plan/plate')
    await page.locator('.equipment').click()
    await page.press(plate.appliances.air_fryer)
    await page.goBack()
    await until(() => saved.some(({ answers }) => answers.appliances.includes('air_fryer')))

    await go('/meal-plan')
    await leavesOut(page, egg)
    await done(page)
    await page.reload()
    await until(async () => (await page.record()).answers.leaveOut.join() === 'egg,milk')
    await leavesOut(page, peanut)
    await page.reload() // with the question still open
    await until(async () => (await page.record()).answers.leaveOut.join() === 'egg,peanut,milk')

    await go('/meal-plan/plate')
    const { answers: { stop } } = await page.record()
    await page.getByRole('slider', { name: plate.simple }).focus()
    await page.keyboard.press(stop < 3 ? 'ArrowRight' : 'ArrowLeft')
    await page.reload()
    await until(async () => (await page.record()).answers.stop === (stop < 3 ? stop + 1 : stop - 1))
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('answers one question with a double tap, and is ready again after half a second', async () => {
    const page = await open(planBackend(null).backend), button = page.getByRole('button', { name: words.myKitchen, exact: true })
    await wantsWeek(page)
    await button.waitFor()
    await page.waitForTimeout(550)
    const { x, y, width, height } = (await button.boundingBox())!, tap = () => page.mouse.click(x + width / 2, y + height / 2)
    for (const [title, wait] of [[words.eat, 250], [words.safety, 400]] as const) {
      await tap()
      await page.waitForTimeout(wait)
      await tap()
      await page.waitForTimeout(550)
      assert.equal(await page.locator('h1').innerText(), title)
    }
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('closes the ingredients of a meal that is gone', async () => {
    const { backend } = planBackend(week), page = await open(backend)
    await page.getByRole('heading', { name: words.week }).waitFor()
    await page.press(plate.ingredients)
    await page.getByRole('dialog').getByRole('button', { name: /^Add all/ }).waitFor()
    await page.waitForTimeout(2500) // the week is saved for this person's own target
    // On the phone the person took a break.
    const [row] = backend.rows('meal_plans') as unknown as { revision: number; plan: MealPlan }[], back = addDays(TODAY, 3)
    Object.assign(row, { revision: row.revision + 1, plan: { ...row.plan, days: Object.fromEntries(Object.entries(row.plan.days).filter(([day]) => day >= back)) } })
    await comeBack(page)
    await page.getByRole('button', { name: words.goOn }).waitFor()
    await page.locator('dialog').waitFor({ state: 'detached' })
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('shows a dish of a newer app without its figures and its id, and leaves it alone', async () => {
    const strange: PlannedDish = { dish: 'ZZ99', foods: [['moon_rice', 200]], way: 'tailored', mine: true }, plan = plannedWeek()
    plan.days[TODAY].dinner = strange
    const { backend, saved } = planBackend(plan), page = await open(backend), body = () => page.locator('body').innerText()
    const row = page.locator('.day-meals > li').filter({ hasText: words.newerDish })
    await row.getByText(words.newerDishText).waitFor()
    assert.doesNotMatch(await row.innerText(), /\d\s*(kcal|g|min)\b/)
    assert.equal(await row.getByRole('button').count(), 0)
    await until(() => saved.length > 0) // the meals around it are weighed for this person
    await leavesOut(page, milk)
    await page.press(words.nothing)
    await done(page)
    await page.press(words.settings.cards)
    await page.getByRole('dialog').getByText(words.newerDish).waitFor()
    assert.doesNotMatch(await body(), /ZZ99|moon_rice/)
    await page.keyboard.press('Escape')
    await page.evaluate(() => { location.hash = '/meal-plan/shopping' })
    await page.getByText(words.newerFoods).waitFor()
    assert.doesNotMatch(await body(), /ZZ99|moon_rice/)
    await page.evaluate(() => { location.hash = '/meal-plan/plate' })
    await page.getByRole('slider', { name: plate.simple }).focus()
    await page.keyboard.press('End')
    await until(() => saved.some(({ answers }) => answers.stop === 3))
    for (const { days } of saved) assert.deepEqual(days[TODAY].dinner, strange)
    assert.notDeepEqual(dishesOf(saved.at(-1)!), dishesOf(plan), 'the rest goes on')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('counts a slider that is moved the moment the plate appears', async () => {
    const { backend, saved } = planBackend(week), page = await open(backend, '/meal-plan/shopping')
    await page.getByRole('heading', { level: 1 }).waitFor()
    // Right after the slider is drawn, before anything else of the page runs.
    await page.evaluate(() => {
      new MutationObserver((_, observer) => {
        const slider = document.querySelector('.rail input')
        if (!slider) return
        observer.disconnect()
        slider.dispatchEvent(new KeyboardEvent('keydown', { key: 'End', bubbles: true, cancelable: true }))
      }).observe(document, { childList: true, subtree: true })
      location.hash = '/meal-plan/plate'
    })
    await until(() => saved.some(({ answers }) => answers.stop === 3))
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('keeps the place of the keyboard after "Log it" and after "Undo"', async () => {
    const { backend } = planBackend(week), page = await open(backend), focused = () => page.evaluate(() => document.activeElement!.textContent)
    await page.getByRole('button', { name: words.log, exact: true }).focus()
    await page.keyboard.press('Enter')
    await until(async () => await focused() === words.undo)
    await page.keyboard.press('Enter')
    await until(async () => await focused() === words.log)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('moves the keyboard to "Undo" also when "Log it" is pressed the moment it appears', async () => {
    const { backend } = planBackend(week), page = await open(backend)
    await prepared(page, () => {
      const seen = new MutationObserver(() => {
        const button = [...document.querySelectorAll<HTMLButtonElement>('.meal-ends button')].find(({ textContent }) => textContent === 'Log it')
        if (!button) return
        seen.disconnect()
        button.focus()
        button.click()
      })
      seen.observe(document, { subtree: true, childList: true })
    })
    await until(() => page.evaluate((undo) => document.activeElement!.textContent === undo, words.undo))
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('makes no new week when a food is unticked by mistake and ticked again', async () => {
    const { backend } = planBackend(plannedWeek({ leaveOut: ['milk', 'nuts'] })), page = await open(backend)
    await prepared(page, slowly)
    await page.getByRole('heading', { name: words.week }).waitFor()
    await page.waitForTimeout(3000)
    const had = dishesOf(await page.record())
    await ask(page, words.settings.eat)
    await page.tick(milk)
    await page.tick(milk)
    await done(page)
    await page.waitForTimeout(500)
    assert.equal(await page.locator('.week.making').count(), 0)
    assert.deepEqual(dishesOf(await page.record()), had)
    await page.context().close()
  })

  it('sees the day go by while it stays open', async () => {
    const { backend } = planBackend(week), page = await open(backend)
    await prepared(page, () => {
      const real = window.setInterval
      window.setInterval = ((run: () => void, wait: number) => real(run, wait === 60_000 ? 200 : wait)) as typeof window.setInterval
    })
    await page.locator('.day-meals [aria-expanded=true]').filter({ hasText: words.meal.lunch }).waitFor()
    await page.evaluate(() => {
      const Then = Date, later = 9 * 3_600_000 // seven in the evening
      window.Date = class extends Then {
        constructor(...parts: []) { if (parts.length) super(...parts); else super(Then.now() + later) }
        static now() { return Then.now() + later }
      } as DateConstructor
    })
    await page.locator('.day-meals [aria-expanded=true]').filter({ hasText: words.meal.dinner }).waitFor()
    await page.context().close()
  })

  it('leaves the plate of a dinner once its day is over', async () => {
    const { backend } = planBackend({ ...week, days: {}, answers: { ...week.answers, week: false } }), page = await open(backend, `/meal-plan/plate?day=${TODAY}&meal=dinner`)
    await prepared(page, () => {
      const real = window.setInterval
      window.setInterval = ((run: () => void, wait: number) => real(run, wait === 60_000 ? 200 : wait)) as typeof window.setInterval
    })
    await page.locator('.plate-meal').waitFor()
    await page.evaluate(() => {
      const Then = Date, later = 20 * 3_600_000 // six in the morning
      window.Date = class extends Then {
        constructor(...parts: []) { if (parts.length) super(...parts); else super(Then.now() + later) }
        static now() { return Then.now() + later }
      } as DateConstructor
    })
    await page.waitForFunction(() => location.hash === '#/meal-plan')
    await page.getByRole('heading', { level: 1, name: words.meals }).waitFor()
    await page.context().close()
  })

  it('offers to end a plan that lost a part of itself', async () => {
    const { backend } = planBackend({ v: 1 } as MealPlan), answered = backend.answer.bind(backend)
    backend.answer = (route) => {
      if (route.request().url().endsWith('/rpc/end_meal_plan')) backend.rows('meal_plans')[0].ended_at = NOW
      return answered(route)
    }
    const page = await open(backend, '/meal-plan/shopping')
    await page.getByRole('heading', { name: words.broken }).waitFor()
    await page.evaluate(() => { location.hash = '/meal-plan' })
    await page.press(words.settings.end)
    await page.getByRole('heading', { name: words.ask.title }).waitFor()
    await until(() => backend.writes.some(({ table }) => table === 'end_meal_plan'))
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('knows a meal again that was logged in another language', async () => {
    const { backend } = planBackend(week), id = '00000000-0000-4000-8000-000000000201', at = `${TODAY}T09:30:00Z`, lunch = week.days[TODAY].lunch!
    backend.rows('logged_meals').push({
      id, user_id: ME, local_date: TODAY, meal_slot: 'lunch', display_name: read('names/ro').dishes[lunch.dish], source_preset_id: null, source_planned_meal_id: null, logged_at: at, client_idempotency_key: id,
      logged_as: 'custom', total_kcal: 500, total_protein_g: 30, total_carbs_g: 50, total_fat_g: 15, created_at: at, updated_at: at,
    })
    lunch.foods.forEach(([key, grams], index) => backend.rows('logged_food_entries').push({
      id: `00000000-0000-4000-8000-0000000003${index + 10}`, meal_id: id, user_id: ME, food_id: book.foods[key].id, sort_order: index, snapshot_name: key, snapshot_brand: null, snapshot_preparation_state: 'raw',
      snapshot_nutrition_basis: 'per_100g', snapshot_kcal_100: 100, snapshot_protein_100: 5, snapshot_carbs_100: 10, snapshot_fat_100: 3, snapshot_fibre_100: 1, snapshot_sugar_100: 1,
      snapshot_saturated_fat_100: 1, snapshot_salt_100: 0, snapshot_water_ml_100: null, quantity: grams, unit: 'g', equivalent_amount: grams, kcal: grams, protein_g: 5, carbs_g: 5, fat_g: 1, fibre_g: 1, sugar_g: 1, saturated_fat_g: 1, salt_g: 0, water_ml: null, created_at: at,
    }))
    const page = await open(backend)
    await page.locator('.meal-row').filter({ hasText: words.meal.lunch }).first().click()
    await page.press(plate.ingredients)
    await page.getByRole('dialog').getByRole('button', { name: plate.takeOut.lunch }).waitFor()
    assert.equal(await page.getByRole('dialog').getByRole('button', { name: /^Add all/ }).count(), 0)
    await page.context().close()
  })

  it('ends on the finished week when somebody goes back while it is made', async () => {
    const { backend, saved } = planBackend(null), page = await open(backend, '/')
    await prepared(page, slowly)
    await page.evaluate(() => { location.hash = '/meal-plan' })
    await wantsWeek(page)
    for (const name of [words.myKitchen, words.everything, words.none, words.next, words.make]) await answer(page, name)
    await page.getByRole('heading', { name: words.making }).waitFor()
    await page.goBack()
    await page.getByRole('heading', { name: words.ready }).waitFor()
    await page.waitForTimeout(500)
    assert.equal(await page.evaluate(() => location.hash), '#/meal-plan')
    assert.equal(await page.locator('h1').innerText(), words.ready)
    assert.equal(saved.length, 1)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('has days and steps a thumb can hit on every phone, in all three languages', async () => {
    for (const language of ['en', 'ro', 'th'] as const) {
      const page = await open(planBackend(week).backend, '/meal-plan/shopping', { language })
      for (const [hash, buttons] of [['/meal-plan/shopping', '.reach button'], ['/meal-plan/plate', '.stops button']]) {
        await page.evaluate((to) => { location.hash = to }, hash)
        await page.locator(buttons).last().waitFor()
        for (const width of [320, 360, 375, 390]) {
          await page.setViewportSize({ width, height: 800 })
          const { small, meets, wide } = await page.evaluate((all) => {
            const boxes = [...document.querySelectorAll(all)].map((each) => { const { left, right, top, width, height } = each.getBoundingClientRect(); return { name: each.textContent, left, right, top, width, height } })
            return {
              small: boxes.filter(({ width, height }) => width < 43.99 || height < 43.99).map(({ name, width }) => `${name} ${width}`),
              meets: boxes.filter(({ left, top }, at) => at && boxes[at - 1].top === top && left < boxes[at - 1].right - .5).map(({ name }) => name),
              wide: document.documentElement.scrollWidth > innerWidth,
            }
          }, buttons)
          assert.deepEqual({ small, meets, wide }, { small: [], meets: [], wide: false }, `${language} ${buttons} at ${width}`)
        }
      }
      await page.context().close()
    }
  })
})
