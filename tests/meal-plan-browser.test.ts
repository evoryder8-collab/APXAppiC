import { after, before, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import type { Page } from '@playwright/test'
import { SIMPLE_WORDS } from '../src/components/plan/simpleWords.ts'
import { PLATE_WORDS } from '../src/components/plan/words.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { todaysNutrition } from '../src/lib/todaysNutrition.ts'
import { EMPTY_DATA, type AppData } from '../src/lib/types.ts'
import { book, email, ME, planBackend, plannedWeek, read } from './fixtures/mealPlan.ts'
import { Backend, newAccount, startWebsite, TODAY, type Website } from './fixtures/website.ts'

const hash = '/meal-plan/plate'
const names = read('names/en'), words = PLATE_WORDS.en
const photoOf = (photo: string, language = 'en'): string => read(`names/${language}`).dishes[book.dishes.find((dish) => dish.photo === photo)!.id]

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
    // The kitchens lie below the plate on a phone. A small plate stays in sight and follows every tap, and brings the person back up.
    const small = page.locator('.plate-small')
    await page.evaluate(() => window.scrollTo(0, document.querySelector('.kitchens')!.getBoundingClientRect().top - 200))
    await small.getByText(photoOf('italian-2')).waitFor()
    await page.getByRole('button', { name: 'French', exact: true }).click()
    await small.getByText(photoOf('french-2')).waitFor()
    await page.waitForFunction(() => { const { top, bottom } = document.querySelector('.plate-small')!.getBoundingClientRect(); return top >= 64 && bottom < 170 })
    await small.click()
    await small.waitFor({ state: 'detached' })

    await page.getByRole('button', { name: `${words.eats.self.join('')}, ${words.ways.tailored.toLowerCase()}` }).click()
    const { rows } = newAccount(ME), { targets } = todaysNutrition({ ...EMPTY_DATA, profile: rows.profile[0], settings: rows.settings[0], programs: rows.programs, program_days: rows.program_days, exercises: rows.exercises } as unknown as AppData, TODAY)!
    const said = Number(/(\d+)\skcal/.exec(await page.getByRole('dialog').innerText())![1])
    assert.ok(said > targets.kcal * .2 && said < targets.kcal * .5, `${said} of ${targets.kcal} kcal for one main meal`)
    assert.equal(await page.getByRole('dialog').getByRole('slider').count(), 0, 'nothing is asked about the person')
    assert.equal(backend.writes.some(({ table }) => table === 'save_meal_plan'), false, 'without a plan nothing is saved')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('only ever shows whole photos, and the last dinner asked for stays', async () => {
    const page = await open(new Backend({ [email]: newAccount(ME) }))
    // The test website serves no files of public/.
    await page.route('**/meal-photos/*', (route) => route.fulfill({ path: `public${new URL(route.request().url()).pathname}` }))
    await page.reload()
    await title(page, photoOf('mediterranean-0'))
    // Safari calls every request that the reload cut off an error.
    page.errors.length = 0
    const onPlate = () => page.evaluate(() => [...document.querySelectorAll<HTMLImageElement>('.plate-place :not(div)')].map((each) => {
      const { width, height } = each.getBoundingClientRect(), plate = document.querySelector('.plate')!.getBoundingClientRect()
      return `${each.src?.split('/').pop()} ${width === plate.width && height === plate.height ? 'whole' : 'cut'}`
    }))
    const rests = (photo: string) => page.waitForFunction((file) => {
      const all = document.querySelectorAll<HTMLImageElement>('.plate-place img')
      return all.length === 1 && all[0].src.endsWith(file) && all[0].getAnimations().every(({ playState }) => playState === 'finished')
    }, `/${photo}.avif`)
    await rests('mediterranean-0')
    await page.getByRole('slider', { name: words.simple }).focus()
    const seen: string[] = []
    for (const key of ['ArrowRight', 'ArrowRight', 'ArrowRight', 'ArrowLeft', 'ArrowLeft']) {
      await page.keyboard.press(key)
      await page.waitForTimeout(90)
      seen.push(...await onPlate())
    }
    await rests('mediterranean-1')
    assert.deepEqual([...seen, ...await onPlate()].filter((each) => !/^mediterranean-\d\.avif whole$/.test(each)), [])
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
    await sheet.getByRole('button', { name: /^Add all \d+ foods to dinner$/ }).click()
    await sheet.getByText(words.inYours.dinner, { exact: true }).waitFor()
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
    await sheet.getByRole('button', { name: words.takeOut.dinner }).click()
    await sheet.getByRole('button', { name: /^Add all/ }).waitFor()
    await page.keyboard.press('Escape')
    await sheet.waitFor({ state: 'detached' })
    // Safari never gives a button the focus when it is clicked, so there is none to give back.
    if (process.env.TEST_BROWSER !== 'webkit') assert.equal(await page.evaluate(() => document.activeElement?.textContent), words.ingredients, 'the focus goes back to its button')
    const button = page.getByRole('button', { name: words.ingredients, exact: true }), box = (await button.boundingBox())!
    await button.click()
    await sheet.getByRole('button', { name: /^Add all/ }).waitFor()
    await page.evaluate(() => { document.querySelector<HTMLDialogElement>('.plan-sheet')!.close() })
    await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2)
    await page.waitForTimeout(600)
    assert.equal(await sheet.count(), 1, 'a tap while the sheet still goes away opens it again')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('saves the slider once after it has come to rest, also when the person leaves at once', async () => {
    const { backend, saved } = planBackend(plannedWeek()), page = await open(backend)
    await page.getByRole('slider', { name: words.simple }).focus()
    for (const key of ['ArrowRight', 'ArrowRight', 'ArrowRight', 'ArrowLeft']) await page.keyboard.press(key)
    // The week made for another target is weighed again first, with the stop it had.
    const stops = () => saved.map(({ answers }) => answers.stop).filter((stop, at, all) => at ? stop !== all[at - 1] || stop === 2 : stop > 0)
    await until(() => stops().length > 0)
    assert.deepEqual(stops(), [2])
    await page.keyboard.press('Home')
    await title(page, photoOf('mediterranean-0'))
    await page.evaluate(() => { location.hash = '/' })
    await until(() => stops().length > 1)
    assert.deepEqual(stops(), [2, 0])
    await page.context().close()
  })

  it('opened on one dinner of the plan, it changes that dinner and nothing else', async () => {
    const { backend, saved } = planBackend(plannedWeek()), page = await open(backend, { hash: `${hash}?day=${TODAY}&meal=dinner` })
    // The week made for another target is weighed again first.
    await until(() => saved.length > 0)
    const plan = saved.pop()!, dinner = plan.days[TODAY].dinner!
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

  it('says that the photo can be tapped until somebody tapped it, and opens every dish', async () => {
    const page = await open(planBackend(plannedWeek()).backend), photo = page.locator('.plate').getByRole('button', { name: words.allDishes }), says = page.locator('.plate-says'), sheet = page.getByRole('dialog')
    await says.getByText(words.moreChoices).waitFor()
    assert.notEqual(await page.locator('.plate-glow').evaluate((glow) => getComputedStyle(glow).animationName), 'none')
    await says.waitFor({ state: 'detached', timeout: 9000 })
    await page.emulateMedia({ reducedMotion: 'reduce' })
    await page.reload()
    await says.waitFor()
    assert.deepEqual(await page.locator('.plate-glow').evaluate((glow) => { const { animationName, opacity } = getComputedStyle(glow); return [animationName, opacity] }), ['none', '0'], 'nothing glows for someone who wants no movement')
    // The words lie on the photo and take no tap from it.
    const { x, y, width, height } = (await says.boundingBox())!
    await page.mouse.click(x + width / 2, y + height / 2)
    await sheet.getByRole('heading', { name: words.allDishes }).waitFor()
    await page.keyboard.press('Escape')
    await sheet.waitFor({ state: 'detached' })
    await page.reload()
    await photo.waitFor()
    await page.waitForTimeout(1500)
    assert.deepEqual([await says.count(), await page.locator('.plate-glow').count()], [0, 0], 'once known, it is quiet')

    // On a simple plate the photo opens its parts, and there are no other dishes to tap.
    await page.getByRole('button', { name: SIMPLE_WORDS.en.plate, exact: true }).click()
    await page.locator('.dish-row').waitFor({ state: 'detached' })
    await page.locator('.plate').getByRole('button', { name: /^Change / }).click()
    await sheet.getByRole('heading', { name: SIMPLE_WORDS.en.yours }).waitFor()
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('puts a dish of the row on the plate by hand and by keyboard, and never changes their order', async () => {
    const { backend, saved } = planBackend(plannedWeek()), page = await open(backend), row = page.locator('.dish-row-photos label'), order = () => row.locator('b').allInnerTexts()
    await row.first().waitFor()
    const before = await order(), slider = page.getByRole('slider', { name: words.simple }), stop = await slider.getAttribute('aria-valuetext')
    assert.equal(before[0].trim(), await page.locator('h1').innerText(), 'the one the app shows stands in front')
    await page.getByRole('heading', { level: 2, name: words.more(before.length - 1, 0) }).waitFor()
    await row.nth(3).click()
    await title(page, before[3].trim())
    await page.keyboard.press('ArrowRight')
    await title(page, before[4].trim())
    assert.ok(await row.nth(4).getByRole('radio').isChecked())
    assert.deepEqual([await order(), await slider.getAttribute('aria-valuetext')], [before, stop])
    await page.getByRole('button', { name: words.recommend, exact: true }).waitFor()
    await page.getByRole('button', { name: words.tonight, exact: true }).click()
    await page.getByText('On the table: Today, Dinner.').waitFor()
    await until(() => names.dishes[saved.at(-1)?.days[TODAY].dinner?.dish ?? ''] === before[4].trim())
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('a planned dish of another kitchen shows its own kitchen, and another one is a tap away', async () => {
    const week = plannedWeek(), day = addDays(TODAY, 1), { backend, saved } = planBackend({ ...week, answers: { ...week.answers, kitchens: ['thai'] } })
    const page = await open(backend, { hash: `${hash}?day=${day}&meal=lunch` }), chosen = () => page.locator('.kitchens [aria-pressed=true]').allInnerTexts()
    await title(page, names.dishes[week.days[day].lunch!.dish])
    await page.getByText('Tomorrow, Lunch', { exact: true }).waitFor()
    assert.ok((await chosen()).includes('Mediterranean'), String(await chosen()))
    await page.getByRole('button', { name: 'Asian', exact: true }).click()
    await page.getByRole('button', { name: 'Thai', exact: true }).click()
    await page.waitForFunction((old) => document.querySelector('h1')!.textContent !== old, names.dishes[week.days[day].lunch!.dish])
    const name = await page.locator('h1').innerText(), kitchens = book.dishes.filter(({ id }) => names.dishes[id] === name).map(({ kitchen }) => kitchen)
    assert.ok(kitchens.includes('thai'), `${name}: ${kitchens}`)
    await page.getByRole('button', { name: words.takeIt, exact: true }).click()
    await page.waitForFunction(() => location.hash === '#/meal-plan')
    await until(() => names.dishes[saved.at(-1)?.days[day].lunch?.dish ?? ''] === name)
    assert.deepEqual(saved.at(-1)!.answers.kitchens, ['thai'])
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('brings the planned dish back with its own grams after another kitchen was added', async () => {
    const week = plannedWeek(), day = addDays(TODAY, 1), lunch = week.days[day].lunch!, [[food, grams], ...rest] = lunch.foods
    week.days[day].lunch = { ...lunch, foods: [[food, grams + 45], ...rest], hand: [food], mine: true }
    const { backend, saved } = planBackend(week), page = await open(backend, { hash: `${hash}?day=${day}&meal=lunch` }), name: string = names.dishes[lunch.dish], sheet = page.getByRole('dialog')
    const weighed = async () => {
      await page.getByRole('button', { name: words.ingredients, exact: true }).click()
      const all = await sheet.locator('.food output').allInnerTexts()
      await page.keyboard.press('Escape')
      await sheet.waitFor({ state: 'detached' })
      return all
    }
    await title(page, name)
    await until(() => saved.length > 0) // first the week is fitted to the target of this person
    const planned = await weighed(), row = page.locator('.dish-row-photos label')
    assert.match(planned[0], new RegExp(`^${grams + 45}\\s`))
    // The list of all dishes and the page of the dish say the same number.
    await page.locator('.dish-row').getByRole('button', { name: words.allDishes }).click()
    const stands = sheet.locator('.with-plate[aria-current]'), kcalOf = (text: string) => text.match(/(\d+)\skcal/)?.[1]
    await stands.getByText(/kcal/).waitFor()
    const listed = kcalOf(await stands.innerText())
    await stands.click()
    assert.equal(kcalOf(`${await sheet.last().locator('.goals b').last().innerText()} kcal`), listed)
    await page.keyboard.press('Escape')
    await page.keyboard.press('Escape')
    await sheet.first().waitFor({ state: 'detached' })
    await page.getByRole('button', { name: words.addKitchen, exact: true }).click()
    await page.getByRole('button', { name: 'Italian', exact: true }).click()
    await row.filter({ hasNotText: name }).first().click()
    await page.waitForFunction((old) => document.querySelector('h1')!.textContent !== old, name)
    await row.filter({ hasText: name }).click()
    await title(page, name)
    assert.deepEqual(await weighed(), planned)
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
    assert.deepEqual(asked.filter((url) => /assets\/(dishes|foods|kitchens|steps|MealPlanPlate|en-|meal-photos)/.test(url)), [])
    await page.evaluate(() => { location.hash = '/meal-plan/plate' })
    await title(page, photoOf('mediterranean-0'))
    assert.ok(asked.some((url) => /assets\/dishes/.test(url)))
    await page.context().close()
  })
})
