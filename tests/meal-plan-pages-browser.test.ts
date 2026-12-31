import { after, before, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { FLOW_WORDS, SAFETY } from '../src/components/plan/flowWords.ts'
import { DOOR } from '../src/components/plan/doorWords.ts'
import { PLATE_WORDS } from '../src/components/plan/words.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import type { MealPlan, PlanMeal } from '../src/lib/cookbook/types.ts'
import { book, email, ME, planBackend, plannedWeek, read } from './fixtures/mealPlan.ts'
import { Backend, startWebsite, TODAY, type Website } from './fixtures/website.ts'

const words = FLOW_WORDS.en, plate = PLATE_WORDS.en, names = read('names/en'), LUNCH = plannedWeek().days[TODAY].lunch!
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
    return Object.assign(page, { errors, press, answer })
  }
  const until = async (done: () => boolean | Promise<boolean>) => {
    for (let tries = 0; tries < 100 && !await done(); tries++) await new Promise((resolve) => setTimeout(resolve, 100))
    assert.ok(await done())
  }

  it('makes a week in six taps for someone who eats everything alone', async () => {
    const { backend, saved } = planBackend(null), page = await open(backend, '/')
    await page.getByRole('link', { name: DOOR.en.go }).click()
    for (const name of [words.myKitchen, words.everything, words.none, words.next, words.make]) await page.answer(name)
    await page.getByRole('heading', { name: words.ready }).waitFor()
    await until(() => saved.length > 0)
    assert.equal(saved.length, 1)
    assert.ok(meals(saved[0]).every((count) => count >= 3), String(meals(saved[0])))
    await page.press(words.toWeek)
    await page.getByRole('heading', { name: words.week }).waitFor()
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
    assert.equal(await page.getByRole('button', { name: words.myKitchen }).count(), 0)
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
    await page.getByRole('heading', { name: plate.equipmentTitle }).waitFor()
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
    await page.getByRole('heading', { name: plate.equipmentTitle }).waitFor()
    assert.deepEqual(await ticked(), usual)
    await page.context().close()

    backend.rows('meal_plans').push({ id: 'old', user_id: ME, revision: 3, plan: plannedWeek({ appliances: ['microwave', 'air_fryer'] }), created_at: '2026-10-01', ended_at: '2026-11-01' })
    const again = await open(backend, '/meal-plan')
    await again.getByText(words.toolsBefore).waitFor()
    assert.deepEqual(await again.locator('.tools button[aria-pressed=true]').allInnerTexts(), [plate.appliances.microwave, plate.appliances.air_fryer])
    assert.deepEqual([...page.errors, ...again.errors], [])
    await again.context().close()
  })

  it('shows a dish that lacks a tool last, says why, and takes a new oven without touching the week', async () => {
    const plan = plannedWeek({ appliances: ['microwave', 'hob', 'kettle', 'blender'], kitchens: ['italian'], stop: 3 })
    const { backend, saved } = planBackend(plan), page = await open(backend, '/meal-plan/plate'), needs = plate.needs(['oven'])
    await page.locator('.dish-links').getByRole('button').last().click()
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
    await rows.filter({ hasText: needs }).first().click()
    const sheet = page.getByRole('dialog').last()
    await sheet.getByRole('heading', { name: plate.lacking(['oven']) }).waitFor()
    await sheet.getByRole('button', { name: plate.anyway, exact: true }).click()
    await sheet.getByText(needs, { exact: true }).waitFor()
    assert.match(await page.evaluate(() => document.activeElement!.textContent!), /^Add /, 'the way on has the focus')
    await page.keyboard.press('Escape')
    await page.locator('dialog').nth(1).waitFor({ state: 'detached' })
    await rows.filter({ hasText: needs }).first().click()
    await page.getByRole('dialog').last().getByRole('button', { name: plate.haveNow(1), exact: true }).click()
    await until(() => saved.some(({ answers }) => answers.appliances.includes('oven')))
    for (const [day, meals] of Object.entries(plan.days)) for (const [meal, { dish }] of Object.entries(meals)) assert.equal(saved.at(-1)!.days[day][meal as PlanMeal]!.dish, dish, `${day} ${meal}`)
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
