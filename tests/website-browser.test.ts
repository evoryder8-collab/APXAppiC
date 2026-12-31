import { after, before, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import type { Locator, Page } from '@playwright/test'
import { EXERCISE_CATALOG } from '../src/data/exerciseCatalog.ts'
import { COMMON_FOODS } from '../src/data/foodSeeds.ts'
import { eatingMinutes, nextMinutes, type EatingTimes } from '../src/lib/eatingTime.ts'
import { todaysNutrition } from '../src/lib/todaysNutrition.ts'
import { UI_TRANSLATIONS } from '../src/lib/translations.ts'
import { EMPTY_DATA, type AppData } from '../src/lib/types.ts'
import { composerItemFromSelection, snapshotEntry } from '../src/lib/food.ts'
import { createCampaign, EMPTY_INDUCTION_ANSWERS, generateCampaignSessions } from '../src/orbit/domain/campaign.ts'
import { calculateRunMetrics } from '../src/orbit/domain/geo.ts'
import type { MarathonInduction } from '../src/orbit/domain/types.ts'
import { Backend, newAccount, NOW, PASSWORD, startWebsite, stopTime, TODAY, type Row, type Website } from './fixtures/website.ts'

const FIRST = '00000000-0000-4000-8000-000000000001'
const SECOND = '00000000-0000-4000-8000-000000000002'
const first = 'first@example.test'
const second = 'second@example.test'

async function waitFor(done: () => boolean) {
  for (let tries = 0; tries < 150 && !done(); tries++) await new Promise(resolve => setTimeout(resolve, 100))
  assert.ok(done())
}

const go = (page: Page, hash: string) => page.evaluate(next => { location.hash = next }, hash)
const egg = COMMON_FOODS.find(food => food.name === 'Whole egg, raw')!

function accountWithPreset(food: { id: string } = egg) {
  const account = newAccount(FIRST)
  const preset = '00000000-0000-4000-8000-0000000000a1'
  account.rows.meal_presets = [{
    id: preset, user_id: FIRST, name: 'My eggs', meal_slot: 'breakfast', source_planned_meal_id: null,
    archived: false, version: 1, created_at: NOW, updated_at: NOW,
  }]
  account.rows.meal_preset_items = [{
    id: '00000000-0000-4000-8000-0000000000a2', preset_id: preset, user_id: FIRST, food_id: food.id, quantity: 120, unit: 'g',
    sort_order: 0, adjustable: true, locked: false, minimum_amount: null, maximum_amount: null, step_amount: null,
  }]
  return account
}

/** The page moves the focus one frame after it has drawn. Fails when the focus never arrives. */
async function focused(field: Locator) {
  await field.page().waitForFunction(element => element === document.activeElement, await field.elementHandle())
}

/** Types over the current value the way a person does, key by key. */
async function typeOver(field: Locator, text: string) {
  await field.click()
  await field.press('ControlOrMeta+A')
  await field.pressSequentially(text)
}

const openBreakfast = async (page: Page) => {
  await page.getByRole('button', { name: /^Breakfast/ }).first().click()
  return page.getByRole('dialog').first()
}

describe('the website for a stranger', () => {
  let site: Website
  before(async () => { site = await startWebsite() })
  after(() => site.close())
  const open = async (backend: Backend, options: Parameters<Website['open']>[1]) => {
    const page = await site.open(backend, options)
    page.setDefaultTimeout(30_000)
    const errors: string[] = []
    page.on('pageerror', error => errors.push(error.message))
    return Object.assign(page, { errors })
  }

  it('a test that stops the time takes nobody their access', async () => {
    const page = await open(new Backend({ [first]: newAccount(FIRST) }), { email: first })
    const settings = page.getByRole('link', { name: 'Settings' })
    await settings.waitFor()
    await stopTime(page)
    await settings.click()
    await page.getByRole('heading', { level: 1 }).filter({ hasText: 'Settings' }).waitFor()
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('a tracked session keeps typed sets until it is saved', async () => {
    const backend = new Backend({ [first]: newAccount(FIRST), [second]: newAccount(SECOND) })
    const day = backend.rows('program_days').find(row => row.user_id === FIRST && row.weekday === 1)!
    const form = `/log/transition/${TODAY}`
    const page = await open(backend, { email: first, hash: form })
    const reps = page.getByLabel('Reps', { exact: true })
    const done = page.getByRole('button', { name: /^Done, Controlled Chair Squat/ })
    await reps.waitFor()
    assert.equal(await reps.inputValue(), '10', 'a set nobody has done starts with the number of the plan')
    await reps.fill('11')
    await done.click()
    const first_set = page.getByRole('button', { name: 'Controlled Chair Squat, Set 1, 11 reps, Done' })
    await first_set.waitFor()
    await reps.fill('12')
    const kept = async () => {
      await first_set.waitFor()
      assert.equal(await reps.inputValue(), '12')
    }
    await page.waitForTimeout(1_000)

    await page.getByRole('link', { name: 'Portal' }).click()
    await reps.waitFor({ state: 'detached' })
    await page.goBack()
    await kept()

    await page.reload()
    await kept()

    for (const other of [`${form}?lite=1`, `/log/transition/2026-12-21`]) {
      await go(page, other)
      await page.waitForFunction(hash => location.hash === `#${hash}`, other)
      await first_set.waitFor({ state: 'detached' })
    }

    // Another person on the same device starts with an untouched form.
    const storage = await page.evaluate(() => ({ ...localStorage }))
    const { startedAt } = JSON.parse(Object.entries(storage).find(([key]) => key.startsWith('apex.tracked.'))![1])
    const stranger = await open(backend, { email: second, hash: form, storage })
    await stranger.getByLabel('Reps', { exact: true }).waitFor()
    assert.equal(await stranger.getByLabel('Reps', { exact: true }).inputValue(), '10')
    await stranger.context().close()

    // A day whose exercises changed does not receive the old sets.
    const changed = new Backend({ [first]: newAccount(FIRST) })
    const [exercise] = changed.rows('exercises').filter(row => row.program_day_id === day.id && !row.is_lite)
    exercise.id = '00000000-0000-4000-8000-0000000000ff'
    delete storage[`apex.cache.v2.${FIRST}`]
    const edited = await open(changed, { email: first, hash: form, storage })
    await edited.getByLabel('Reps', { exact: true }).waitFor()
    assert.equal(await edited.getByLabel('Reps', { exact: true }).inputValue(), '10')
    assert.deepEqual(edited.errors, [])
    await edited.context().close()

    await go(page, form)
    await kept()
    await done.click()
    await page.waitForTimeout(500) // a second tap within 0.4 seconds is a slip of the thumb
    await page.getByRole('button', { name: 'Finish workout' }).click()
    const save = page.getByRole('button', { name: 'Save as skipped' })
    await save.evaluate((button: HTMLButtonElement) => { button.click(); button.click() })
    await save.waitFor({ state: 'detached' })
    await page.waitForFunction(() => !Object.keys(localStorage).some(key => key.startsWith('apex.tracked.')))
    await waitFor(() => backend.rows('workout_logs').length > 0)
    const sessions = backend.rows('workout_sessions')
    assert.equal(sessions.length, 1)
    assert.equal(sessions[0].started_at, startedAt)
    assert.deepEqual(backend.rows('workout_logs').filter(row => !row.skipped).map(row => row.reps), [11, 12], 'only confirmed sets count as done')
    assert.ok(backend.rows('workout_logs').filter(row => row.skipped).every(row => row.reps == null && row.weight_kg == null))
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('a tracked set starts with last time and the older draft keeps what was typed', async () => {
    const account = newAccount(FIRST)
    const day = account.rows.program_days.find(row => row.weekday === 1)!
    const squat = account.rows.exercises.find(row => row.program_day_id === day.id && !row.is_lite && row.name === 'Controlled Chair Squat')!
    const session = '00000000-0000-4000-8000-0000000000a1'
    account.rows.workout_sessions = [{ id: session, user_id: FIRST, date: '2026-12-07', program_day_id: day.id, is_lite: false, is_deload: false,
      is_event_recovery: false, completed: true, quality_score: 1, started_at: '2026-12-07T17:00:00Z', completed_at: '2026-12-07T18:00:00Z', notes: '' }]
    account.rows.workout_logs = [1, 2].map(set_no => ({ id: `00000000-0000-4000-8000-0000000000b${set_no}`, user_id: FIRST, session_id: session,
      exercise_id: squat.id, exercise_name: squat.name, movement_id: squat.movement_id, set_no, weight_kg: 10 + set_no, reps: 13 - set_no, rir: 2,
      skipped: false, override_flag: false, created_at: `2026-12-07T17:0${set_no}:00Z` }))
    const backend = new Backend({ [first]: account })
    const form = `/log/transition/${TODAY}`
    const page = await open(backend, { email: first, hash: form })
    await page.getByText('Last time 11 kg × 12').waitFor()
    assert.equal(await page.getByLabel('Reps', { exact: true }).inputValue(), '12')
    await page.getByRole('button', { name: 'Controlled Chair Squat, Set 2, 12 kg × 11, Not completed' }).waitFor()
    await page.getByRole('button', { name: 'Load kg (+/−), increase' }).click()
    await page.getByRole('button', { name: 'Controlled Chair Squat, Set 2, 13 kg × 11, Not completed' }).waitFor()
    await page.getByRole('button', { name: 'Done, Controlled Chair Squat, Set 1, 13 kg × 12' }).click()
    await page.getByText('Last time 12 kg × 11').waitFor()

    // The page before this one wrote every set, without saying which was confirmed, and under a name of its own:
    // still open in another tab, it would save the suggestions of this page as sets that were lifted.
    const storage = await page.evaluate(() => ({ ...localStorage }))
    const [key, text] = Object.entries(storage).find(([name]) => name.startsWith('apex.tracked.'))!
    const draft = JSON.parse(text)
    const empty = { weight: 11, reps: null, rir: null, durationSeconds: null, distanceMeters: null }
    draft.entries = Object.fromEntries(Object.entries(draft.entries as Record<string, { sets: unknown[] }>).map(([index, entry]) => [index, {
      ...entry, sets: entry.sets.map((_, set) => index === '0' && set === 0 ? { ...empty, weight: 20, reps: 9 } : index === '0' ? { ...empty, weight: 25 } : { ...empty, weight: null }),
    }]))
    delete storage[key]
    const older = await open(backend, { email: first, hash: form, storage: { ...storage, [key.replace('.v2.', '.v1.')]: JSON.stringify(draft) } })
    await older.getByRole('button', { name: 'Controlled Chair Squat, Set 1, 20 kg × 9, Done' }).waitFor()
    assert.equal(await older.getByLabel('Load kg (+/−)', { exact: true }).inputValue(), '25')
    assert.deepEqual([...page.errors, ...older.errors], [])
    await older.context().close()
    await page.context().close()
  })

  it('a plan that gets another set does not stop the workout that is open', async () => {
    const backend = new Backend({ [first]: newAccount(FIRST) })
    const plan = (sets: number) => { for (const row of backend.rows('exercises')) if (row.name === 'Knee Push-Up') row.sets = sets }
    plan(1)
    const page = await open(backend, { email: first, hash: `/log/transition/${TODAY}` })
    await page.getByRole('button', { name: /^Done, Controlled Chair Squat, Set 1/ }).click()
    await page.waitForFunction(owner => localStorage.getItem(`apex.cache.v2.${owner}`)?.includes('Knee Push-Up'), FIRST)
    // The browser opens with the plan it remembers, and the server then sends the new one.
    plan(2)
    backend.latency = 900
    const arrived = page.waitForResponse(response => response.url().includes('/rest/v1/exercises'))
    await page.reload()
    const confirmed = page.getByRole('button', { name: /^Controlled Chair Squat, Set 1, .*Done$/ })
    await confirmed.waitFor()
    await (await arrived).finished()
    await page.waitForTimeout(2_000)
    assert.equal(await confirmed.isVisible(), true)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('a weight typed over a zero is the weight that was typed', async () => {
    const page = await open(new Backend({ [first]: newAccount(FIRST) }), { email: first, hash: `/log/transition/${TODAY}` })
    const weight = page.getByLabel('Load kg (+/−)', { exact: true }).first()
    await weight.waitFor()
    for (const [typed, shown] of [['10', '10'], ['22.5', '22.5'], ['22,5', '22.5']]) {
      for (const at of [0.05, 0.3, 0.5]) { // the ± button takes the right end
        await weight.fill('0')
        await weight.blur()
        const box = (await weight.boundingBox())!
        const tap = () => weight.click({ position: { x: box.width * at, y: box.height / 2 } })
        await tap()
        assert.equal(await weight.inputValue(), '')
        await weight.blur()
        assert.equal(await weight.inputValue(), '0')
        await tap()
        await page.keyboard.type(typed)
        await weight.blur()
        assert.equal(await weight.inputValue(), shown)
      }
    }
    await weight.focus()
    assert.equal(await weight.inputValue(), '22.5')
    await page.getByRole('button', { name: 'Load kg (+/−) (+/−)' }).first().click()
    await weight.blur()
    assert.equal(await weight.inputValue(), '-22.5')
    await page.context().close()
  })

  it('the four food amounts keep what is typed', async () => {
    const backend = new Backend({ [first]: accountWithPreset() })
    const page = await open(backend, { email: first, hash: '/nutrition' })
    const meal = await openBreakfast(page)
    const kcal = (quantity: number) => `${Math.round(egg.kcal_100! * quantity / 100)} kcal`
    const types = async (field: Locator, line: Locator) => {
      for (const [text, quantity] of [['1.5', 1.5], ['1,5', 1.5], ['0.5', 0.5], ['2.25', 2.25], ['0', 0], ['250,5', 250.5]] as const) {
        await typeOver(field, text)
        assert.equal(await field.inputValue(), text)
        if (quantity) assert.match(await line.innerText(), new RegExp(kcal(quantity)), text)
      }
      await field.press('ControlOrMeta+A')
      await field.press('Backspace')
      assert.equal(await field.inputValue(), '')
      await field.evaluate((input: HTMLInputElement) => input.blur())
      assert.equal(await field.inputValue(), '0')
      await typeOver(field, '250,5')
    }

    await meal.getByRole('button', { name: /My eggs/ }).click()
    const review = page.getByRole('dialog', { name: 'Review preset items' })
    await types(review.getByRole('textbox'), review)
    await review.getByRole('button', { name: /^Add preset items/ }).click()
    await review.waitFor({ state: 'detached' })

    const amount = meal.getByLabel('Amount for Whole egg, raw')
    const card = meal.locator('div').filter({ has: page.locator('h3', { hasText: 'Whole egg, raw' }) }).last().locator('..')
    await types(amount, card)
    await meal.getByRole('button', { name: 'Expanded' }).click()
    await types(amount, meal)

    await meal.getByPlaceholder(/Search foods/).fill('egg')
    await meal.getByRole('button', { name: /^Configure amount · Whole egg, raw/ }).first().click()
    const quantity = page.getByLabel('Food quantity')
    await types(quantity, page.getByRole('button', { name: /^Add food/ }))
    await typeOver(quantity, '1,5')
    await page.getByRole('button', { name: /^Add food/ }).click()
    await quantity.waitFor({ state: 'detached' })
    await meal.getByRole('button', { name: /^Save meal/ }).click()
    await waitFor(() => backend.writes.some(write => write.table === 'log_structured_meal'))
    const saved = backend.writes.find(write => write.table === 'log_structured_meal')!.body as { p_entries: { quantity: number }[] }
    assert.deepEqual(saved.p_entries.map(entry => entry.quantity), [250.5, 1.5])
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('a saved meal gives the page back on a weak line, and the server still gets it', async () => {
    const backend = new Backend({ [first]: accountWithPreset() })
    const page = await open(backend, { email: first, hash: '/nutrition' })
    const meal = await openBreakfast(page)
    await meal.getByRole('button', { name: /My eggs/ }).click()
    await page.getByRole('button', { name: /^Add preset items/ }).click()
    const sent = () => backend.writes.some(write => write.table === 'log_structured_meal')
    backend.latency = 10_000
    await meal.getByRole('button', { name: /^Save meal/ }).click()
    await meal.waitFor({ state: 'detached', timeout: 9_000 })
    assert.equal(sent(), false)
    backend.latency = 0
    await waitFor(sent)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('a meal shows about when it started, and a typed start is kept with the settings', async () => {
    const backend = new Backend({ [first]: accountWithPreset() })
    const page = await open(backend, { email: first, hash: '/nutrition' })
    const meal = await openBreakfast(page)
    const about = meal.getByLabel('You started about')
    assert.equal(await about.count(), 0, 'an empty meal has no start')
    await meal.getByRole('button', { name: /My eggs/ }).click()
    await page.getByRole('button', { name: /^Add preset items/ }).click()
    await meal.getByLabel('Meal finished at').fill('07:45')
    const eggs = { kind: 'breakfast' as const, kcal: Math.round(egg.kcal_100! * 1.2), drink: false }
    assert.equal(await about.inputValue(), `07:${45 - eatingMinutes(eggs, 1)}`)
    const [finish, start] = [await meal.getByText('This time places the meal on your Dayline').boundingBox(), await about.boundingBox()]
    assert.ok(finish!.y + finish!.height <= start!.y, 'the sentence about the finish time stands with it, not under the start')
    await about.fill('07:50')
    await meal.getByText('This start does not fit the finish time.').waitFor()
    await about.fill('07:25')
    await meal.getByText(`Next time the app counts on about ${nextMinutes({}, '', eggs, 20)} min for a meal like this.`).waitFor()
    assert.equal(await meal.getByLabel('You started at').inputValue(), '07:25')
    await meal.getByRole('button', { name: /^Save meal/ }).click()
    const kept = () => Object.values((backend.rows('settings')[0].addons as { eating_times?: EatingTimes }).eating_times ?? {})
    await waitFor(() => kept().length > 0)
    assert.deepEqual(kept().map(({ minutes }) => minutes), [20])
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('own foods and foods of a preset are there behind a thousand shared foods', async () => {
    const id = (kind: string, number: number) => `00000000-0000-4000-${kind}-${String(number).padStart(12, '0')}`
    const shared = Array.from({ length: 1_600 }, (_, index) => ({ ...egg, id: id('9000', index), name: `Shared food ${index}`, names_i18n: {}, updated_at: NOW }))
    const own = { ...egg, id: id('a000', 1), owner_user_id: FIRST, name: 'Grandma stew', names_i18n: {}, kcal_100: 200, updated_at: NOW }
    const account = accountWithPreset(own)
    account.rows.foods = [...shared, own]
    account.rows.meal_preset_items.push({ ...account.rows.meal_preset_items[0], id: id('8000', 2), food_id: shared[1_500].id, quantity: 100, sort_order: 1 })
    const backend = new Backend({ [first]: account })
    const page = await open(backend, { email: first, hash: '/nutrition' })
    for (const visit of ['first', 'second']) {
      const meal = await openBreakfast(page)
      await meal.getByPlaceholder('Search foods').fill('Grandma')
      await meal.getByText('Grandma stew').first().waitFor()
      await meal.getByRole('button', { name: /My eggs/ }).click()
      await page.getByRole('button', { name: `Add preset items · ${240 + egg.kcal_100!} kcal` }).waitFor()
      if (visit === 'first') await page.reload()
    }

    // A preset must not come back without one of its foods.
    backend.tables.foods = backend.rows('foods').filter(food => food.id !== own.id)
    const other = await open(backend, { email: first, hash: '/nutrition' })
    const meal = await openBreakfast(other)
    await meal.getByRole('button', { name: /My eggs/ }).click()
    await other.getByText('A food in this preset did not load. Reload the page and try again.').waitFor()
    assert.equal(await other.getByRole('button', { name: /^Add preset items/ }).count(), 0)
    await page.context().close()
    await other.context().close()
  })

  it('an own food typed without a connection waits as a step every open tab can send', async () => {
    const backend = new Backend({ [first]: newAccount(FIRST) })
    const page = await open(backend, { email: first, hash: '/nutrition' })
    // Reads what waits to be sent, after adding a step if one is given.
    const queue = (step?: object) => page.evaluate(step => new Promise<string[]>((resolve, reject) => {
      const request = indexedDB.open('apex-private-v1')
      request.onerror = () => reject(request.error)
      request.onsuccess = () => {
        const store = request.result.transaction('private_outbox', 'readwrite').objectStore('private_outbox')
        if (step) store.put(step)
        const all = store.getAll()
        all.onsuccess = () => { request.result.close(); resolve(all.result.map(value => value.operation)) }
      }
    }), step)
    const meal = await openBreakfast(page)
    const add = meal.getByRole('button', { name: '+ Add your own food' })
    await add.waitFor()
    await page.context().setOffline(true)
    await add.click()
    const label = page.getByRole('dialog', { name: 'Your own food' })
    for (const [field, amount] of [['Name', 'My bread'], ['Calories', '250'], ['Protein', '9'], ['Carbs', '48'], ['Fat', '2']]) {
      await label.getByLabel(field, { exact: true }).fill(amount)
    }
    await label.getByRole('button', { name: 'Save', exact: true }).click()
    await label.waitFor({ state: 'detached' })
    assert.deepEqual(await queue(), ['save_food'], 'a tab from before own foods knows this step and drops any other')
    await page.context().setOffline(false)
    await waitFor(() => backend.rows('foods').some(food => food.name === 'My bread' && food.kcal_100 === 250))

    // The other way round, this page keeps a step it does not know.
    await page.waitForTimeout(500)
    assert.deepEqual(await queue({
      id: 'newer', user_id: FIRST, domain: 'food', operation: 'from_a_newer_page', entity_id: 'x', payload: {}, created_at: NOW, attempts: 0,
    }), ['from_a_newer_page'])
    await page.reload()
    await page.getByRole('button', { name: /^Breakfast/ }).first().waitFor()
    await page.waitForTimeout(1_500)
    assert.deepEqual(await queue(), ['from_a_newer_page'])
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('the usual breakfast is one tap, and an own food is typed once, corrected and deleted', async () => {
    const account = newAccount(FIRST)
    const eggs = composerItemFromSelection({ food: egg, quantity: 120, unit: 'g' }, 0)
    for (const [index, day] of ['2026-12-10', '2026-12-13'].entries()) {
      const meal = `00000000-0000-4000-8000-0000000000b${index}`
      ;(account.rows.logged_meals ??= []).push({
        id: meal, user_id: FIRST, local_date: day, meal_slot: 'breakfast', display_name: 'Breakfast', source_preset_id: null,
        source_planned_meal_id: null, logged_at: `${day}T07:00:00Z`, client_idempotency_key: meal, logged_as: 'custom',
        total_kcal: 172, total_protein_g: 15, total_carbs_g: 1, total_fat_g: 11, created_at: NOW, updated_at: NOW,
      })
      ;(account.rows.logged_food_entries ??= []).push({ ...snapshotEntry(eggs, FIRST, meal) })
    }
    const backend = new Backend({ [first]: account })
    const code = '2000000000015'
    backend.replies['food-lookup'] = { state: 'not_found', results: [] }
    const page = await open(backend, { email: first, hash: '/nutrition' })
    let meal = await openBreakfast(page)
    await meal.getByRole('button', { name: /Your usual · 172\s?kcal/ }).click()
    await meal.getByRole('button', { name: /^Save meal/ }).filter({ hasText: '172 kcal' }).waitFor()

    const scan = async () => {
      await meal.getByRole('button', { name: 'Scan a food barcode' }).click()
      await page.getByPlaceholder('Enter barcode manually').fill(code)
      await page.getByRole('button', { name: 'Look up' }).click()
    }
    const label = page.getByRole('dialog', { name: 'Your own food' })
    const amount = page.getByRole('dialog', { name: 'Configure food amount' })
    const type = async (values: Record<string, string>) => {
      for (const [field, value] of Object.entries(values)) await label.getByLabel(field, { exact: true }).fill(value)
    }
    await scan()
    await meal.getByText('This product is not in the nutrition database yet.').waitFor()
    const add = meal.getByRole('button', { name: /^Add your own food/ })
    await add.press('Enter')
    await page.keyboard.press('Escape')
    await label.waitFor({ state: 'detached' })
    await focused(add) // the keyboard goes on where it was
    await add.click()
    await label.getByText(`The next scan of barcode ${code} finds this food.`).waitFor()
    await label.getByRole('button', { name: 'Save', exact: true }).click()
    await label.getByText('Give the food a name.').waitFor()
    await focused(label.getByLabel('Name', { exact: true }))
    await label.getByLabel('The label says').selectOption('Per serving')
    await type({ Name: 'Oat bar', 'Weight of one serving': '40', Calories: '16', Protein: '4', Carbs: '24', Fat: '5,2' })
    await label.getByRole('button', { name: 'Save', exact: true }).click()
    await label.getByText('Protein, carbs and fat give about 159 kcal, not 16. Is this what the label says?').waitFor()
    await type({ Calories: '160' })
    await label.getByRole('button', { name: 'Save', exact: true }).click()
    await amount.getByRole('button', { name: 'Add food · 160 kcal' }).click()
    await meal.getByRole('button', { name: /^Save meal/ }).filter({ hasText: '332 kcal' }).waitFor()
    assert.equal(await add.count(), 0, 'the answer to the scan is over')
    await waitFor(() => backend.rows('foods').some(food => food.barcode === code))
    const stored = () => backend.rows('foods').find(food => food.barcode === code)!
    assert.deepEqual([stored().owner_user_id, stored().source, stored().kcal_100, stored().serving_unit, stored().serving_grams_or_ml], [FIRST, 'private', 400, 'serving', 40])

    await scan()
    await amount.getByRole('button', { name: 'Edit' }).click()
    assert.equal(await label.getByLabel('Calories', { exact: true }).inputValue(), '160')
    await type({ Calories: '180' })
    await label.getByRole('button', { name: 'Save', exact: true }).click()
    await amount.getByRole('button', { name: 'Add food · 180 kcal' }).waitFor()
    await meal.getByRole('button', { name: /^Save meal/ }).filter({ hasText: '352 kcal' }).waitFor()
    await waitFor(() => stored().kcal_100 === 450)

    await amount.getByRole('button', { name: 'Edit' }).click()
    await label.getByRole('button', { name: 'Delete this food' }).click()
    await label.getByRole('button', { name: 'Delete', exact: true }).click()
    await amount.waitFor({ state: 'detached' })
    await waitFor(() => backend.rows('food_preferences').some(row => row.food_id === stored().id && row.hidden))
    await scan()
    await meal.getByText('This product is not in the nutrition database yet.').waitFor()
    await meal.getByRole('button', { name: /^Save meal/ }).filter({ hasText: '352 kcal' }).click()
    await meal.waitFor({ state: 'detached' })
    assert.deepEqual(page.errors, [])
    await page.context().close()

    // The page translator knows "milk" and "eggs", but a name stays the way it was typed.
    Object.assign(stored(), { name: 'Oat milk with eggs' })
    backend.tables.food_preferences = []
    const romanian = await open(backend, { email: first, hash: '/nutrition', language: 'ro' })
    await romanian.getByRole('button', { name: /^Mic dejun/ }).first().click()
    await romanian.getByPlaceholder('Caută alimente, denumiri sau mărci').fill('Oat milk with')
    await romanian.getByRole('button', { name: 'Configurează cantitatea · Oat milk with eggs' }).getByText('Oat milk with eggs').waitFor()
    await romanian.getByRole('button', { name: /^Adaugă un aliment propriu/ }).getByText('Oat milk with', { exact: true }).waitFor()
    await romanian.context().close()
  })

  it('the reminder switch is on only where reminders arrive', async () => {
    const account = newAccount(FIRST)
    account.rows.supplements = [{
      id: '00000000-0000-4000-8000-0000000000c1', user_id: FIRST, name: 'Creatine', dose: '5 g', timing: 'clock', clock_time: '11:00',
      offset_min: null, group_label: 'Morning', training_days_only: false, sort_order: 1, archived: false,
    }]
    account.rows.settings[0].notifications_on = true
    const backend = new Backend({ [first]: account })
    const page = await open(backend, { email: first, hash: '/settings' })
    const reminders = page.getByRole('button', { name: 'Meal and supplement reminders' })
    const rung = () => page.evaluate(() => Object.keys(JSON.parse(localStorage.getItem('apex.notified') ?? '{}')))
    await page.context().grantPermissions([])
    await page.reload()
    await page.getByText('This browser does not allow notifications from FITR MAX. Allow them in the browser settings and the reminders start.').waitFor()
    assert.equal(await reminders.getAttribute('aria-pressed'), 'false')
    assert.deepEqual(await rung(), [])

    await page.context().grantPermissions(['notifications'])
    await page.reload()
    await page.getByText('One quiet reminder at your own meal and supplement times').waitFor()
    assert.equal(await reminders.getAttribute('aria-pressed'), 'true')
    await page.waitForFunction(() => localStorage.getItem('apex.notified')?.includes('supplements-660'))
    await reminders.click()
    await waitFor(() => backend.rows('settings')[0].notifications_on === false)

    for (const browser of ['on Android', 'without notifications']) {
      await page.addInitScript(android => {
        if (android) Object.defineProperty(navigator, 'userAgent', { configurable: true, value: 'Mozilla/5.0 (Linux; Android 16) Chrome/143.0 Mobile' })
        else delete (window as { Notification?: unknown }).Notification
      }, browser === 'on Android')
      await page.reload()
      await page.getByText('Overload Guardian sensitivity').first().waitFor()
      assert.equal(await reminders.count(), 0, browser)
    }
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('a first plan built on the website starts in Simple on the phone too', async () => {
    const account = newAccount(FIRST)
    account.rows = { settings: [{ ...account.rows.settings[0], addons: {} }] }
    const backend = new Backend({ [first]: account })
    const page = await open(backend, { email: first })
    await page.getByRole('button', { name: 'Build my plan' }).click()
    for (const answers of [['1-3 months', '3 days / week'], ['Nothing to flag'], [/^At home/], [/Build muscle/i], [/^8/]]) {
      for (const name of answers) await page.getByRole('button', { name }).first().click()
      await page.getByRole('button', { name: 'Continue' }).click()
    }
    await page.getByRole('button', { name: 'Install my plan' }).click()
    const addons = () => backend.rows('settings')[0].addons as Row
    await waitFor(() => Boolean(addons().training_induction))
    assert.equal(addons().uiMode, 'simple')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('a weight from Apple Health is shown as measured, and a typed one wins', async () => {
    const account = newAccount(FIRST)
    account.rows.health_metrics = [{ id: '00000000-0000-4000-8000-0000000000d1', user_id: FIRST, date: TODAY, weight_kg: 72.4, vo2max: null, resting_hr: null }]
    const backend = new Backend({ [first]: account })
    const saved = () => backend.rows('daily_logs').find(row => row.user_id === FIRST && row.date === TODAY)?.weight_kg
    for (const hash of ['', '/nutrition']) {
      const page = await open(backend, { email: first, hash })
      const weight = page.getByLabel('Morning weight in kilograms')
      const measured = page.getByText('72.4 kg from Apple Health')
      await measured.waitFor()
      assert.equal(await weight.inputValue(), '')
      await weight.focus()
      await weight.blur()
      assert.equal(saved() ?? null, null, 'a measured weight is never saved as typed')
      await typeOver(weight, '73')
      await weight.press('Enter')
      await waitFor(() => saved() === 73)
      await measured.waitFor({ state: 'detached' })
      await weight.fill('')
      await weight.press('Enter')
      await waitFor(() => saved() == null)
      await measured.waitFor()
      assert.deepEqual(page.errors, [])
      await page.context().close()
      const romanian = await open(backend, { email: first, hash, language: 'ro' })
      await romanian.getByText('72.4 kg din Apple Health').waitFor()
      await romanian.context().close()
    }
  })

  it('180 pounds stay 180 pounds', async () => {
    const backend = new Backend({ [first]: newAccount(FIRST, { addons: { weight_unit: 'lb' } }) })
    const saved = () => backend.rows('daily_logs').find(row => row.user_id === FIRST && row.date === TODAY)?.weight_kg as number | undefined
    const page = await open(backend, { email: first })
    const weight = page.getByLabel('Morning weight in pounds')
    await weight.waitFor()
    for (const pounds of ['180', '165.4', '199.9', '150']) {
      await typeOver(weight, pounds)
      await weight.press('Enter')
      await waitFor(() => Math.abs((saved() ?? 0) - Number(pounds) / 2.2046226218) < 1e-9)
      assert.equal(await weight.inputValue(), pounds)
    }
    await page.reload()
    await page.waitForFunction(() => document.querySelector<HTMLInputElement>('[aria-label="Morning weight in pounds"]')?.value === '150')

    // Looking at a weight that came from a scale in kilograms does not change it.
    backend.rows('daily_logs').find(row => row.date === TODAY)!.weight_kg = 80
    await page.reload()
    await page.waitForFunction(() => document.querySelector<HTMLInputElement>('[aria-label="Morning weight in pounds"]')?.value === '176.4')
    const writes = backend.writes.length
    await weight.click()
    await weight.press('Enter')
    await page.waitForTimeout(1_500)
    assert.equal(saved(), 80)
    // The page saves the day's energy by itself, with the same weight.
    const weights = backend.writes.slice(writes).filter(write => write.table === 'daily_logs').map(write => (write.body as { weight_kg?: number }).weight_kg)
    assert.deepEqual(weights.filter(value => value !== undefined && value !== 80), [])

    // Settings and a new photo show the newest weigh-in, not the weight typed at setup, and a step in Settings is today's weigh-in.
    await go(page, '/settings')
    const step = page.getByRole('group', { name: 'Weight' })
    await step.getByText('176.4').waitFor()
    await step.getByRole('button', { name: 'increase' }).click()
    await step.getByText('177.4').waitFor()
    await waitFor(() => Math.abs((saved() ?? 0) - 177.4 / 2.2046226218) < 1e-9)
    await waitFor(() => backend.rows('profile').find(row => row.user_id === FIRST)!.weight_kg === saved())
    await go(page, '/progress')
    await page.getByRole('button', { name: 'Take progress photo' }).click()
    assert.equal(await page.getByPlaceholder('Weight lb (optional)').inputValue(), '177.4')
    await page.context().close()
  })

  /** Reloads the page with a live channel, and says a day that another device saved. */
  const hearingDays = async (page: Page) => {
    let live: ((record: object) => void) | undefined
    await page.context().routeWebSocket(url => url.pathname.startsWith('/realtime/'), socket => socket.onMessage(raw => {
      const [join, ref, topic, event, payload] = JSON.parse(String(raw))
      const send = (id: string | null, name: string, body: object) => socket.send(JSON.stringify([join, id, topic, name, body]))
      const wanted = (payload?.config?.postgres_changes ?? []) as object[]
      send(ref, 'phx_reply', { status: 'ok', response: event === 'phx_join' ? { postgres_changes: wanted.map((item, index) => ({ ...item, id: index + 1 })) } : {} })
      if (event === 'phx_join' && topic.includes(':apex-sync-')) live = record => send(null, 'postgres_changes', { ids: [1], data: {
        schema: 'public', table: 'daily_logs', type: 'UPDATE', commit_timestamp: NOW, columns: [], record, old_record: {}, errors: null,
      } })
    }))
    await page.reload()
    await waitFor(() => live !== undefined)
    return live!
  }

  it('a day the phone saved under two ids stands once on an open page', async () => {
    const backend = new Backend({ [first]: newAccount(FIRST) })
    const page = await open(backend, { email: first }), live = await hearingDays(page)
    const day = { user_id: FIRST, date: '2026-12-13', kcal: 700, water_l: 0, activity_mode: 'quick' }
    const heard = () => page.evaluate(owner => (JSON.parse(localStorage.getItem(`apex.cache.v2.${owner}`) ?? '{}').daily_logs ?? [])
      .filter((log: { date: string }) => log.date === '2026-12-13').map((log: { water_l: number }) => log.water_l) as number[], FIRST)
    live({ ...day, id: '00000000-0000-4000-8000-0000000000a1' })
    await page.waitForTimeout(600)
    assert.deepEqual(await heard(), [0])
    live({ ...day, id: '00000000-0000-4000-8000-0000000000a2', water_l: 0.5 })
    await page.waitForTimeout(600)
    assert.deepEqual(await heard(), [0.5])
    await page.context().close()
  })

  it('a page of another version that counts the day differently is corrected once, not without end', async () => {
    const backend = new Backend({ [first]: newAccount(FIRST) })
    const saves = () => backend.writes.filter(write => write.table === 'daily_logs').length
    const page = await open(backend, { email: first })
    await waitFor(() => saves() > 0)
    const live = await hearingDays(page)
    /** The number of saves once none has come for a while, however late the page's own first save is. */
    const settled = async () => {
      for (let tries = 0, last = -1; tries < 20 && last !== saves(); tries++) {
        last = saves()
        await page.waitForTimeout(1_500)
      }
      return saves()
    }
    const before = await settled()
    const other = { ...backend.rows('daily_logs').find(row => row.date === TODAY)!, estimated_tdee: 1_234 }
    live(other)
    await waitFor(() => saves() > before)
    for (let answer = 0; answer < 3; answer++) {
      assert.equal(await settled(), before + 1)
      live(other)
    }
    assert.equal(await settled(), before + 1)
    await page.context().close()
  })

  it('the weight on the Nutrition page takes a comma and refuses nonsense', async () => {
    const backend = new Backend({ [first]: newAccount(FIRST) })
    const saved = () => backend.rows('daily_logs').find(row => row.user_id === FIRST && row.date === TODAY)?.weight_kg
    const page = await open(backend, { email: first, hash: '/nutrition' })
    const weight = page.getByLabel('Morning weight in kilograms')
    await weight.waitFor()
    for (const [typed, stored] of [['72,4', 72.4], ['81.3', 81.3], ['72.4', 72.4]] as const) {
      await typeOver(weight, typed)
      await weight.press('Enter')
      await waitFor(() => saved() === stored)
      assert.equal(await weight.inputValue(), String(stored))
    }
    for (const typed of ['724', '0', '-70', '27', 'abc']) {
      await typeOver(weight, typed)
      await weight.press('Enter')
      await page.getByText('Enter a weight between 30 and 300 kg.').first().waitFor()
      assert.equal(await weight.inputValue(), '72.4')
    }
    await page.waitForTimeout(1_500)
    assert.equal(saved(), 72.4)
    assert.ok(backend.writes.every(({ table, body }) => table !== 'daily_logs' || [72.4, 81.3, null, undefined].includes((body as Record<string, never>).weight_kg)))
    await typeOver(weight, '')
    await weight.press('Backspace')
    await weight.press('Enter')
    await waitFor(() => saved() === null)
    await page.context().close()
  })

  it("the energy of the day follows the last weight on the scale, as the Nutrition page shows it", async () => {
    const account = newAccount(FIRST)
    account.rows.daily_logs = [{ id: '00000000-0000-4000-8000-0000000000b1', user_id: FIRST, date: '2026-12-13', weight_kg: 60 }]
    const backend = new Backend({ [first]: account })
    const page = await open(backend, { email: first })
    const saved = () => backend.rows('daily_logs').find(row => row.date === TODAY)?.estimated_tdee
    await waitFor(() => saved() != null)
    const { profile: [profile], settings: [settings], daily_logs } = account.rows
    const expected = todaysNutrition({ ...EMPTY_DATA, profile, settings, daily_logs } as unknown as AppData, TODAY)!
    assert.equal(expected.profile.weight_kg, 60)
    assert.equal(saved(), expected.targets.tdee)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('an open run survives a reload, a note on an older run and its cancelled plan, and counts with the last weight on the scale', async () => {
    const induction = {
      id: '00000000-0000-4000-8000-0000000000c1', user_id: FIRST, current_step: 24, completed: true, outcome: 'ready', outcome_reason: '',
      created_at: NOW, updated_at: NOW, sync_state: 'synced', answers: {
        ...EMPTY_INDUCTION_ANSWERS, race_name: 'Marathon', race_date: '2027-05-09', race_goal: 'finish_comfortably',
        course_profile: 'rolling', course_surface: 'road', climate_familiar: 'yes', running_frequency: 'three', weekly_distance: '20_35',
        longest_run: '10_15', consistency: 'three_six_months', race_experience: 'half', marathon_experience: 'never',
        structured_plan: 'completed_one', running_style: 'continuous', available_days: 'four', long_run_day: 'sunday',
        previous_issue: 'none', previous_surgery: 'no', issue_status: 'resolved', medication: 'none', strength_days_per_week: 3,
      },
    } as MarathonInduction
    const campaign = createCampaign(induction, TODAY)
    const [todays, past] = generateCampaignSessions(campaign, induction.answers, [], TODAY)
    const session = { ...todays, date: TODAY, prescribed_date: TODAY }
    const older = {
      id: '00000000-0000-4000-8000-0000000000d1', user_id: FIRST, client_idempotency_key: 'older', local_date: '2026-12-12',
      started_at: '2026-12-12T09:00:00Z', ended_at: '2026-12-12T09:30:00Z', mission: 'easy', route_id: null, campaign_session_id: past.id,
      shoe_id: null, samples: [], pauses: [], manual_laps_m: [], metrics: { ...calculateRunMetrics([], []), distance_m: 5_000, moving_s: 1_800 },
      check_in: { perceived_effort: null, legs: null, discomfort: null, note: '' }, status: 'completed', created_at: NOW, updated_at: NOW,
    }
    const waiting = { ...older, id: '00000000-0000-4000-8000-0000000000d2', client_idempotency_key: 'waiting' }
    const replaced = { ...campaign, id: '00000000-0000-4000-8000-0000000000c2', status: 'completed', created_at: '2026-10-01T08:00:00Z' }
    const account = newAccount(FIRST)
    account.rows.orbit_campaigns = [{ ...campaign }, replaced]
    account.rows.orbit_campaign_sessions = [session, { ...past, date: '2026-12-12', status: 'completed', completion_run_id: older.id }]
    account.rows.orbit_runs = [older, waiting]
    account.rows.daily_logs = [{ id: '00000000-0000-4000-8000-0000000000b1', user_id: FIRST, date: '2026-12-13', weight_kg: 60 }]
    const backend = new Backend({ [first]: account })
    const page = await open(backend, { email: first, hash: '/orbit/campaign' })
    // A straight track, 30 m every 10 s.
    await page.context().addInitScript(() => Object.defineProperty(navigator, 'geolocation', { configurable: true, value: {
      getCurrentPosition: () => {}, clearWatch: () => {},
      watchPosition: (send: PositionCallback) => {
        for (let step = 0; step < 40; step++) send({
          timestamp: Date.now() + step * 10_000,
          coords: { latitude: 47 + step * 30 / 111_195, longitude: 8, altitude: null, accuracy: 5 },
        } as GeolocationPosition)
        return 1
      },
    } }))
    await page.reload()
    await page.getByRole('button', { name: 'Cancel marathon campaign' }).waitFor()
    await go(page, '/orbit')
    await page.getByRole('button', { name: 'START RUN' }).click()
    await page.getByRole('button', { name: 'START RUN' }).click()
    await page.getByRole('button', { name: 'Finish', exact: true }).waitFor()
    await page.waitForTimeout(1_000)
    await page.reload()
    await page.getByRole('button', { name: 'Finish', exact: true }).waitFor()

    // This run's upload waits while its plan is cancelled.
    let blocked = 0
    const uploads = (url: URL) => url.pathname.endsWith('/orbit_runs')
    await page.context().route(uploads, route => {
      if (route.request().method() !== 'POST') return route.fallback()
      blocked += 1
      return route.abort()
    })
    await go(page, `/orbit/debrief/${waiting.id}`)
    await page.getByRole('button', { name: 'Save check-in' }).click()
    await waitFor(() => blocked > 0)

    await go(page, '/orbit/campaign')
    await page.getByRole('button', { name: 'Cancel marathon campaign' }).click()
    await page.getByRole('button', { name: 'Cancel campaign and remove planned runs' }).click()
    await waitFor(() => backend.rows('orbit_campaigns').length === 1 && backend.rows('orbit_campaign_sessions').length === 0)
    await page.context().unroute(uploads)
    // The plan that this one had replaced does not come back.
    await go(page, '/orbit/campaign')
    await page.getByText('An expert running journey without the planning burden.').waitFor()
    assert.equal(await page.getByRole('button', { name: 'Cancel marathon campaign' }).count(), 0)
    await go(page, `/orbit/debrief/${older.id}`)
    await page.getByRole('button', { name: 'Save check-in' }).click()
    const sent = () => backend.writes.filter(write => write.table === 'orbit_runs' && write.method === 'POST').map(write => write.body as { id: string; campaign_session_id: unknown })
    await waitFor(() => new Set(sent().map(run => run.id)).size === 2)
    assert.ok(sent().every(run => run.campaign_session_id === null))
    await go(page, '/orbit')
    await page.getByRole('button', { name: 'CONTINUE RUN' }).click()
    await page.getByRole('button', { name: 'Finish', exact: true }).click()
    await waitFor(() => backend.rows('orbit_runs').length === 3 && backend.rows('activity_logs').length === 1)
    const run = backend.rows('orbit_runs').find(row => row.id !== older.id && row.id !== waiting.id) as { id: string; campaign_session_id: string | null; metrics: { distance_m: number; calories_kcal: number } }
    assert.notEqual(run.id, FIRST)
    assert.equal(run.campaign_session_id, null)
    assert.ok(run.metrics.distance_m >= 1_100)
    assert.equal(run.metrics.calories_kcal, Math.round(60 * run.metrics.distance_m / 1_000))
    assert.equal(backend.rows('activity_logs')[0].computed_kcal, run.metrics.calories_kcal)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('the map of a run draws no line across a pause', async () => {
    // 1.8 km to the east, a pause in which the person moves on by 3 km, then 1.8 km more.
    const start = Date.parse('2026-12-12T09:00:00Z')
    const samples = Array.from({ length: 122 }, (_, index) => ({
      lat: 47, lng: 8 + (index * 30 + (index > 60 ? 3_000 : 0)) / 75_834, elevation_m: null, accuracy_m: 5,
      recorded_at: start + index * 10_000 + (index > 60 ? 600_000 : 0), heart_rate_bpm: null, cadence_spm: null,
    }))
    const pauses = [{ started_at: start + 601_000, ended_at: start + 1_209_000 }]
    const paused = {
      id: '00000000-0000-4000-8000-0000000000e1', user_id: FIRST, client_idempotency_key: 'paused', local_date: '2026-12-12',
      started_at: '2026-12-12T09:00:00Z', ended_at: '2026-12-12T09:31:00Z', mission: 'easy', route_id: null, campaign_session_id: null,
      shoe_id: null, samples, pauses, manual_laps_m: [], metrics: calculateRunMetrics(samples, pauses),
      check_in: { perceived_effort: null, legs: null, discomfort: null, note: '' }, status: 'completed', created_at: NOW, updated_at: NOW,
    }
    // A run saved before pauses were left out counts the stretch in its distance, and shows it.
    const old = { ...paused, id: '00000000-0000-4000-8000-0000000000e2', client_idempotency_key: 'old', metrics: { ...paused.metrics, pauses_excluded: undefined } }
    const account = newAccount(FIRST)
    account.rows.orbit_runs = [paused, old]
    const page = await open(new Backend({ [first]: account }), { email: first, hash: `/orbit/debrief/${paused.id}` })
    /** The widths of the pieces of the line, from left to right. */
    const pieces = () => page.evaluate(() => {
      const canvas = document.querySelector<HTMLCanvasElement>('.leaflet-orbitProgress-pane canvas')
      if (!canvas?.width) return []
      const { data, width, height } = canvas.getContext('2d')!.getImageData(0, 0, canvas.width, canvas.height)
      const drawn = Array.from({ length: width }, (_, x) => Array.from({ length: height }, (_, y) => data[(y * width + x) * 4 + 3]).some(ink => ink > 0))
      return drawn.map(ink => ink ? '#' : ' ').join('').split(/ +/).filter(Boolean).map(piece => piece.length)
    })
    for (const [run, count] of [[paused, 2], [old, 1]] as const) {
      await go(page, `/orbit/debrief/${run.id}`)
      let seen: number[] = []
      // The map flies to the run first.
      for (let tries = 0; tries < 80; tries++) {
        await page.waitForTimeout(100)
        seen = await pieces()
        if (seen.length === count && Math.min(...seen) > 40) break
      }
      assert.equal(seen.length, count, `${seen}`)
      assert.ok(Math.min(...seen) > 40, `${seen}`)
    }
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('an invitation from a person without a name does not call them APEX', async () => {
    const backend = new Backend({})
    const invitation = (host_name: string, exercises: object[]) => ({
      kind: 'friends', title: 'Push day', host_name, starts_at: NOW, status: 'scheduled', member_count: 1, exercises, paid_only: false,
    })
    for (const [host, exercises, heading, title] of [
      ['Maria', [{ name: 'Push-up', movement_id: null }], "Maria's workout", 'Push day'],
      ['APEX', [{ name: 'Push-up', movement_id: null }], 'Group workout', 'Push day'],
      ['APEX', [], 'Group workout', null],
    ] as const) {
      backend.replies.group_workout_preview = invitation(host, [...exercises])
      const page = await open(backend, { hash: '/join/ABCDEF' })
      await page.getByRole('heading', { name: heading, exact: true }).waitFor()
      assert.equal(await page.getByText('Push day').count(), title ? 1 : 0)
      assert.equal(await page.getByText('Group workout').count(), heading === 'Group workout' ? 1 : 0)
      assert.doesNotMatch(await page.locator('main').innerText(), /APEX/)
      assert.deepEqual(page.errors, [])
      await page.context().close()
    }
  })

  it('two people have two names, and a long one stays inside the page', async () => {
    const advanced = { addons: { uiMode: 'advanced' } }
    const backend = new Backend({ [first]: newAccount(FIRST, advanced), [second]: newAccount(SECOND, advanced) })
    const stored = (id: string) => backend.rows('profile').find(row => row.user_id === id)!.display_name
    const long = 'Maximiliana-Alexandrina-Konstantinopolsk'
    assert.equal(long.length, 40)

    const other = await open(backend, { email: second })
    await other.getByRole('heading', { name: 'Good morning, Athlete.' }).waitFor()
    await go(other, '/settings')
    await typeOver(other.getByLabel('Name', { exact: true }), '  May Rose ')
    await other.getByLabel('Name', { exact: true }).press('Enter')
    await waitFor(() => stored(SECOND) === 'May Rose')
    await other.context().close()

    const page = await open(backend, { email: first, hash: '/settings' })
    const name = page.getByLabel('Name', { exact: true })
    await typeOver(name, 'Somchai')
    await page.getByRole('heading', { name: 'Body profile' }).click()
    await waitFor(() => stored(FIRST) === 'Somchai')
    for (const refused of ['   ', `${long}y`]) {
      await name.fill(refused)
      await name.press('Enter')
      await page.getByText('Use 1 to 40 characters for your name.').first().waitFor()
      assert.equal(await name.inputValue(), 'Somchai')
    }
    await name.fill(long)
    await name.press('Enter')
    await waitFor(() => stored(FIRST) === long)
    assert.equal(stored(SECOND), 'May Rose')

    for (const [route, title] of [['/', 'NUTRITION'], ['/avatar', 'Export Avatar report'], ['/settings', 'Body profile']]) {
      await go(page, route)
      await page.getByText(title).first().waitFor()
      for (const width of [320, 375, 402, 430]) {
        await page.setViewportSize({ width, height: 844 })
        const outside = await page.evaluate(text => {
          const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, node => node.nodeValue?.includes(text) ? 1 : 2)
          const found: number[] = []
          while (walk.nextNode()) {
            const range = document.createRange()
            range.selectNodeContents(walk.currentNode)
            let clipped = walk.currentNode.parentElement
            while (clipped && getComputedStyle(clipped).textOverflow !== 'ellipsis') clipped = clipped.parentElement
            found.push(...[...(clipped ?? range).getClientRects()].filter(rect => rect.left < 0 || rect.right > innerWidth).map(rect => rect.right))
          }
          return found
        }, long)
        assert.deepEqual(outside, [], `${route} at ${width}`)
      }
    }
    assert.deepEqual(page.errors, [])
    await page.context().close()

    // May is a person here, not a month.
    const romanian = await open(backend, { email: second, language: 'ro' })
    await romanian.getByRole('heading', { name: 'May Rose' }).waitFor()
    await go(romanian, '/avatar')
    await romanian.getByRole('heading', { name: 'May Rose' }).waitFor()
    await romanian.context().close()
  })

  it('a page opens although the one before it had only just appeared', async () => {
    const backend = new Backend({ [first]: newAccount(FIRST, { addons: { uiMode: 'advanced' } }) })
    const page = await open(backend, { email: first, hash: '/settings' })
    await page.getByText('Body profile').first().waitFor()
    for (let round = 0; round < 12; round++) {
      await go(page, '/')
      await page.getByText('NUTRITION').first().waitFor()
      await page.waitForTimeout(round % 4 * 70)
      await go(page, '/avatar')
      await page.getByText('Export Avatar report').first().waitFor()
    }
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('the original programme is offered only to a person who has one', async () => {
    const returning = newAccount(SECOND)
    const own = { ...returning.rows.program_days[0], id: '00000000-0000-4000-8000-0000000000b1', title: 'My own day', is_active: true }
    returning.rows.program_days.push(own)
    const backend = new Backend({ [first]: newAccount(FIRST, { addons: { newbie_mode: false } }), [second]: returning })
    const plan = (id: string) => (backend.rows('settings').find(row => row.user_id === id)!.addons as Record<string, unknown>)
    const answers: string[] = []
    let accept = true
    const visit = async (email: string) => {
      const page = await open(backend, { email, hash: '/settings' })
      page.on('dialog', dialog => { answers.push(dialog.message()); void (accept ? dialog.accept() : dialog.dismiss()) })
      await page.getByRole('heading', { name: 'Body profile' }).waitFor()
      await page.waitForTimeout(1_000)
      return page
    }
    const restore = { name: 'Restore my original programme' }

    const page = await visit(first)
    const starter = page.getByRole('button', { name: /newbie/ })
    assert.equal(await page.getByRole('button', restore).count(), 0)
    // Trying the starter switch must not take the only plan away.
    assert.equal(await starter.getAttribute('aria-pressed'), 'false')
    await starter.click()
    await waitFor(() => plan(FIRST).newbie_mode === true)
    assert.equal(await starter.getAttribute('aria-pressed'), 'true')
    await starter.click()
    await waitFor(() => plan(FIRST).newbie_mode === false)
    assert.equal(answers.length, 1)
    assert.ok(plan(FIRST).training_induction)
    await page.context().close()

    const other = await visit(second)
    answers.length = 0
    accept = false
    await other.getByRole('button', restore).click()
    await other.waitForTimeout(1_000)
    assert.ok(plan(SECOND).training_induction)
    accept = true
    await other.getByRole('button', restore).click()
    await waitFor(() => plan(SECOND).training_induction === null)
    assert.equal(answers.length, 2)
    await other.context().close()
  })

  it('a double tap saves once', async () => {
    const doubleTap = async (page: Page, button: Locator) => {
      await button.dblclick()
      await page.waitForTimeout(2_000)
    }
    const saved = (backend: Backend, table: string) => new Set(backend.writes
      .filter(write => write.table === table).map(write => (write.body as { id: string }).id)).size
    const backend = new Backend({ [first]: accountWithPreset() })
    const page = await open(backend, { email: first })

    for (const drink of ['250 ml', 'Custom']) {
      const before = saved(backend, 'hydration_events')
      await page.getByRole('button', { name: /water/i }).first().click()
      if (drink === 'Custom') {
        await page.getByRole('button', { name: drink, exact: true }).click()
        await page.getByPlaceholder(/750 ml/).fill('500 ml')
      }
      await doubleTap(page, page.getByRole('button', { name: drink === 'Custom' ? 'Add' : drink, exact: true }))
      assert.equal(saved(backend, 'hydration_events') - before, 1, drink)
    }

    const meal = await openBreakfast(page)
    await meal.getByRole('button', { name: '+ Add your own food' }).click()
    const label = page.getByRole('dialog', { name: 'Your own food' })
    for (const [field, amount] of [['Name', 'My bread'], ['Calories', '250'], ['Protein', '9'], ['Carbs', '48'], ['Fat', '2']]) {
      await label.getByLabel(field, { exact: true }).fill(amount)
    }
    // The save is quick here and slow on an old phone, so the second tap follows at once.
    await label.getByRole('button', { name: 'Save', exact: true }).evaluate(async (button: HTMLButtonElement) => {
      button.click()
      await new Promise(resolve => setTimeout(resolve))
      button.click()
    })
    await page.waitForTimeout(2_000)
    assert.equal(saved(backend, 'foods'), 1)
    await page.getByRole('button', { name: 'Cancel', exact: true }).click()

    await meal.getByText('My eggs').first().click()
    await doubleTap(page, page.getByRole('button', { name: /^Add preset items/ }))
    await meal.getByRole('button', { name: /^Save meal/ }).filter({ hasText: '172 kcal' }).waitFor()
    await page.context().close()

    const plan = new Backend({ [first]: newAccount(FIRST, { addons: { uiMode: 'advanced' } }) })
    const calendar = await open(plan, { email: first, hash: '/transition' })
    await calendar.getByRole('button', { name: '+ Add', exact: true }).click()
    await calendar.getByPlaceholder('CISMM Monterrey').fill('Race')
    await doubleTap(calendar, calendar.getByRole('button', { name: 'Save event' }))
    assert.equal(saved(plan, 'events'), 1)
    assert.deepEqual([...page.errors, ...calendar.errors], [])
    await calendar.context().close()
  })

  it('the numbers of a custom workout are the numbers that were typed', async () => {
    const backend = new Backend({ [first]: newAccount(FIRST, { addons: { uiMode: 'advanced' } }) })
    const page = await open(backend, { email: first, hash: '/custom-workouts' })
    await page.getByRole('button', { name: /Build a workout/ }).click()
    await page.getByPlaceholder('e.g. Full-body power').fill('Arms')
    await page.getByLabel('Search by movement, muscle or equipment').fill('Goblet squat')
    await page.getByRole('button', { name: /Goblet squat/i }).first().click()
    const field = (name: string) => page.getByLabel(name, { exact: true })
    for (const [name, text, stays] of [['Sets', '4', '4'], ['Repetitions', '25', '25'], ['Rest, Minutes', '', ''], ['Rest, Seconds', '45', '45'], ['Sets', '40', '12'], ['Sets', '', '1'], ['Sets', '3', '3']]) {
      await field(name).click()
      await field(name).press('ControlOrMeta+A')
      await field(name).press('Backspace')
      assert.equal(await field(name).inputValue(), '', name)
      await field(name).pressSequentially(text)
      assert.equal(await field(name).inputValue(), text, name)
      await field(name).blur()
      assert.equal(await field(name).inputValue(), stays, name)
    }
    await page.getByRole('button', { name: /^Save/ }).last().click()
    await waitFor(() => backend.rows('exercises').some(row => row.sets === 3 && row.rep_min === 25 && row.rest_sec === 45))
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('every field in Settings has a name for a screen reader', async () => {
    for (const uiMode of ['simple', 'advanced']) {
      const page = await open(new Backend({ [first]: newAccount(FIRST, { addons: { uiMode } }) }), { email: first, hash: '/settings' })
      await page.getByRole('heading', { name: 'Body profile' }).waitFor()
      const fields = page.locator('main').locator('input, select, textarea, button').filter({ visible: true })
      assert.ok(await fields.count() > 10)
      const nameless = await fields.evaluateAll(all => all.filter(field => {
        const { labels } = field as HTMLInputElement
        return !field.getAttribute('aria-label')?.trim() && ![...labels ?? []].some(label => label.textContent?.trim())
          && !(field.tagName === 'BUTTON' && field.textContent?.trim())
      }).map(field => field.outerHTML))
      assert.deepEqual(nameless, [], uiMode)
      for (const name of ['Birthdate', 'Default training time']) assert.equal(await page.getByLabel(name).count(), 1, name)
      for (const name of ['Weight', 'Height']) await page.getByRole('group', { name }).getByRole('button', { name: 'increase' }).waitFor()
      await page.context().close()
    }
    const romanian = await open(new Backend({ [first]: newAccount(FIRST) }), { email: first, hash: '/settings', language: 'ro' })
    await romanian.getByRole('button', { name: 'Anunțuri vocale' }).waitFor()
    await romanian.context().close()
  })

  it('one password opens the app, and only a founder account sees a founder', async () => {
    const founder = 'founder@example.test'
    const accounts = {
      [first]: newAccount(FIRST), [second]: newAccount(SECOND),
      [founder]: newAccount('00000000-0000-4000-8000-000000000003', { metadata: { persona: 'june' } }),
    }
    accounts[first].rows.logged_meals = [{
      id: '00000000-0000-4000-8000-0000000000b1', user_id: FIRST, local_date: TODAY, meal_slot: 'breakfast',
      display_name: 'Breakfast of the first person', source_preset_id: null, source_planned_meal_id: null, logged_at: NOW,
      client_idempotency_key: 'seed', logged_as: 'custom', total_kcal: 321, total_protein_g: 20, total_carbs_g: 30, total_fat_g: 9,
      created_at: NOW, updated_at: NOW,
    }]
    const signIn = async (page: Page, email: string) => {
      await page.getByText('Enter APEX').click()
      await page.locator('input[type=email]').fill(email)
      await page.locator('input[type=password]').fill(PASSWORD)
      await page.keyboard.press('Enter')
      const reveal = await page.waitForFunction(() => {
        const greeting = document.querySelector<HTMLElement>('[data-testid="authenticated-persona-reveal"]')
        return greeting && { text: greeting.innerText, pictures: greeting.querySelectorAll('img').length }
      })
      const seen = (await reveal.jsonValue())!
      await page.getByRole('link', { name: 'Settings' }).waitFor()
      return seen
    }
    for (const latency of [50, 300, 1_000, 2_500]) {
      const backend = new Backend(accounts)
      backend.latency = latency
      const page = await open(backend, {})
      const seen = await signIn(page, first)
      assert.equal(seen.pictures, 0)
      assert.doesNotMatch(seen.text, /Constantine|Welcome/)
      assert.equal(backend.signIns, 1, `${latency} ms`)
      await page.context().close()
    }

    const backend = new Backend(accounts)
    const page = await open(backend, {})
    await signIn(page, first)
    await go(page, '/nutrition')
    await page.getByText('321').first().waitFor()
    for (const [email, name] of [[first, null], [second, null], [founder, 'June']] as const) {
      await page.getByTestId('profile-switcher').click()
      await page.getByRole('button', { name: 'Yes' }).click()
      const seen = await signIn(page, email)
      assert.equal(seen.pictures, name ? 1 : 0)
      assert.equal(seen.text.includes('Welcome'), name != null)
      if (name) assert.match(seen.text, new RegExp(name))
      await go(page, '/nutrition')
      await page.getByRole('button', { name: /^Breakfast/ }).first().waitFor()
      if (email === first) await page.getByText('321').first().waitFor()
      else assert.equal(await page.getByText('321').count(), 0)
    }
    assert.equal(backend.signIns, 4)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('a page that cannot load says so and opens again', async () => {
    const backend = new Backend({ [first]: accountWithPreset() })
    const page = await open(backend, { email: first })
    let loads = 0
    page.on('load', () => { loads += 1 })
    const home = page.getByRole('button', { name: 'Add water' })
    const breakfast = page.getByRole('button', { name: /^Breakfast/ }).first()
    const problem = page.getByRole('heading', { name: 'This page could not open' })
    const reload = page.getByRole('button', { name: 'Reload FITR MAX' })
    await home.waitFor()

    // The file never comes back: one reload, then a readable page.
    const restore = site.remove('Nutrition')
    await go(page, '/nutrition')
    await waitFor(() => loads === 1)
    await problem.waitFor()
    await page.waitForTimeout(2_000)
    assert.equal(loads, 1)
    await page.getByRole('link', { name: 'FITR MAX home' }).click()
    await home.waitFor()
    await page.goBack()
    await problem.waitFor()
    restore()
    await reload.click()
    await breakfast.waitFor()
    assert.equal(loads, 2)

    // Without a connection the message stays until there is one again.
    await page.getByRole('link', { name: 'FITR MAX home' }).click()
    await home.waitFor()
    await page.context().setOffline(true)
    await go(page, '/settings')
    await problem.waitFor()
    await reload.click()
    await page.getByText('Still no connection. Try again when you are online.').waitFor()
    assert.equal(loads, 2)
    await page.context().setOffline(false)
    await reload.click()
    await page.getByRole('heading', { name: 'Settings' }).waitFor()
    await page.context().close()

    // After a deploy the old files are gone, but the new page has them.
    const tab = await open(backend, { email: first })
    await tab.getByRole('button', { name: 'Add water' }).waitFor()
    const deployed = site.remove('Nutrition')
    tab.on('request', request => { if (request.isNavigationRequest()) deployed() })
    await go(tab, '/nutrition')
    await tab.getByRole('button', { name: /^Breakfast/ }).first().waitFor()

    // A missing scanner must not take the typed meal with it.
    const scanner = site.remove('BarcodeScanner')
    const meal = await openBreakfast(tab)
    await meal.getByRole('button', { name: /My eggs/ }).click()
    await tab.getByRole('button', { name: /^Add preset items/ }).click()
    await meal.getByRole('button', { name: 'Scan a food barcode' }).click()
    await tab.getByText('The barcode scanner could not open. Search for the food by name.').waitFor()
    assert.equal(await meal.getByLabel('Amount for Whole egg, raw').inputValue(), '120')
    scanner()
    await tab.context().close()
  })

  it('an account without a finished setup is told where to finish it', async () => {
    const skipped = newAccount(SECOND)
    const finished = '00000000-0000-4000-8000-000000000004'
    const backend = new Backend({
      [first]: { id: FIRST, rows: {} },
      [second]: { id: SECOND, rows: { settings: [{ ...skipped.rows.settings[0], addons: { training_induction_skipped: true } }] } },
      'finished@example.test': newAccount(finished),
    })
    const notice = { name: 'Finish your setup on the iPhone' }
    for (const [email, routes] of [[first, ['/', '/nutrition', '/settings']], [second, ['/nutrition', '/settings']]] as const) {
      const page = await open(backend, { email, hash: routes[0] })
      for (const route of routes) {
        await go(page, route)
        await page.getByRole('heading', notice).waitFor()
      }
      await page.getByRole('button', { name: 'Sign out' }).click()
      await page.getByText('Enter APEX').waitFor()
      assert.deepEqual(page.errors, [])
      await page.context().close()
    }

    backend.latency = 800
    const page = await open(backend, { email: 'finished@example.test' })
    const seen = page.getByRole('heading', notice).waitFor({ timeout: 6_000 }).then(() => true, () => false)
    await page.getByRole('button', { name: 'Add water' }).waitFor()
    assert.equal(await seen, false)
    await page.context().close()
  })

  // Words an English sentence can hardly do without. Romanian and Thai have none of them.
  const english = /(?<!\p{L})(the|your|you|this|that|not|from|when|before|after|today|choose|tap|yet|of|with|for|and|sets|reps|workout|meal|week|athlete)(?!\p{L})/iu
  const technical = /\d{4}-\d\d-\d\d|\b25[67]\d\b|undefined|\bnull\b|NaN|TypeError|Cannot read|permission denied/
  const names = new Set(EXERCISE_CATALOG.map(exercise => exercise.name))
  const said = (page: Page) => page.evaluate(() => {
    const lines: string[] = []
    const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT)
    while (walk.nextNode()) if (!walk.currentNode.parentElement?.closest('[data-no-translate], [lang=en], script, style')) lines.push(walk.currentNode.textContent!.trim())
    for (const name of ['placeholder', 'aria-label', 'title', 'alt']) {
      for (const element of document.querySelectorAll(`[${name}]`)) if (!element.closest('[data-no-translate]')) lines.push(element.getAttribute(name)!)
    }
    return lines.filter(Boolean)
  })
  /** The lines of a page that are still English or technical, once `ready` is there. */
  const untranslated = async (page: Page, route: string, ready: Locator) => {
    await ready.waitFor()
    const wrong = async () => (await said(page)).filter(line => !names.has(line) && (english.test(line) || technical.test(line)))
    // The words change a moment after the page appears.
    for (let tries = 0; tries < 50 && (await wrong()).length; tries++) await page.waitForTimeout(100)
    return [...new Set((await wrong()).map(line => `${route}: ${line}`))]
  }

  it('Lena keeps her first letter, and reads and hears the planned exercise at home and in the guided player', async () => {
    const profile = { display_name: 'Lena' }
    const backend = new Backend({ [first]: newAccount(FIRST, { profile }), [second]: newAccount(SECOND, { profile, addons: { uiMode: 'advanced' } }) })
    const initial = (page: Page) => page.locator('[data-no-translate]', { hasText: /^L$/ }).first().waitFor()
    const left: string[] = []
    for (const language of ['en', 'ro', 'th'] as const) {
      // Its history counts as Sit-to-Stand.
      const planned = 'Controlled Chair Squat'
      const squat = language === 'en' ? planned : UI_TRANSLATIONS[planned][language]
      const page = await open(backend, { email: first, language })
      const session = page.getByTestId(/^simple-training-session-/).first()
      await session.getByText(squat, { exact: true }).first().waitFor()
      await initial(page)
      if (language !== 'en') left.push(...await untranslated(page, `${language} simple home`, session))
      await page.evaluate(() => {
        const heard: string[] = []
        Object.assign(window, { heard })
        speechSynthesis.speak = ({ text }) => { heard.push(text) }
      })
      await session.getByRole('button').last().click()
      // The first step is the warm-up, the second is the first set.
      await page.locator('[role=navigation] button').nth(1).click()
      const step = page.getByRole('heading', { name: squat, exact: true })
      await step.waitFor()
      const heard = await page.evaluate(() => (window as unknown as { heard: string[] }).heard)
      assert.ok(heard.some(text => text.startsWith(`${squat}.`)), heard.join(' | '))
      if (language !== 'en') left.push(...await untranslated(page, `${language} player`, step))
      assert.deepEqual(page.errors, [])
      await page.context().close()
    }
    assert.deepEqual(left, [])

    const thai = await open(backend, { email: second, language: 'th' })
    for (const [route, heading] of [['/', 'อรุณสวัสดิ์'], ['/avatar', 'จังหวะเมตาบอลิซึม']]) {
      await go(thai, route)
      await thai.getByRole('heading', { name: heading }).first().waitFor()
      await initial(thai)
    }
    await thai.context().close()
  })

  it('the most used pages read as Romanian and as Thai, with a day in words and never a technical text', async () => {
    const account = newAccount(FIRST, { addons: { uiMode: 'advanced', hybrid_athlete_enabled: true } })
    const days = account.rows.program_days as unknown as { id: string; weekday: number }[]
    const session = '00000000-0000-4000-8000-0000000000e1'
    account.rows.workout_sessions = [{
      id: session, user_id: FIRST, date: TODAY, program_day_id: days.find(day => day.weekday === 1)!.id, is_lite: false, is_deload: false,
      is_event_recovery: false, completed: true, quality_score: 1, started_at: `${TODAY}T07:00:00Z`, completed_at: `${TODAY}T07:42:00Z`, notes: '', created_at: NOW,
    }]
    account.rows.workout_logs = [['Pull-Up', { reps: 1, weight_kg: 5, rir: 2 }], ['Plank', { duration_seconds: 40 }]].map(([name, facts], index) => ({
      id: `00000000-0000-4000-8000-0000000000e${index + 2}`, user_id: FIRST, session_id: session, exercise_id: null, exercise_name: name, movement_id: null,
      set_no: 1, weight_kg: null, reps: null, rir: null, duration_seconds: null, distance_meters: null, contacts: null, rounds: null, work_seconds: null,
      recovery_seconds: null, skipped: false, override_flag: false, created_at: NOW, ...facts as object,
    }))
    account.rows.events = [{ id: '00000000-0000-4000-8000-0000000000e6', user_id: FIRST, name: 'Camp', type: 'travel', start_date: '2026-12-20', end_date: '2026-12-21', notes: '' }]
    account.rows.daily_logs = [{ id: '00000000-0000-4000-8000-0000000000e7', user_id: FIRST, date: '2026-12-12', weight_kg: 67, water_l: 1.5 }]
    account.rows.orbit_runs = [{
      id: '00000000-0000-4000-8000-0000000000e8', user_id: FIRST, client_idempotency_key: 'run', local_date: '2026-12-12', started_at: '2026-12-12T09:00:00Z',
      ended_at: '2026-12-12T09:30:00Z', mission: 'easy', route_id: null, campaign_session_id: null, shoe_id: null, samples: [], pauses: [], manual_laps_m: [],
      metrics: { ...calculateRunMetrics([], []), distance_m: 5_000, moving_s: 1_800 }, check_in: { perceived_effort: null, legs: null, discomfort: null, note: '' },
      status: 'completed', created_at: NOW, updated_at: NOW,
    }]
    account.rows.orbit_shoes = [{
      id: '00000000-0000-4000-8000-0000000000e9', user_id: FIRST, name: 'Glide', brand: 'Swift', first_use_date: '2026-10-01', preferred_surfaces: ['road'], notes: '',
      archived: false, created_at: NOW, updated_at: NOW,
    }]
    const backend = new Backend({ [first]: account })
    const left: string[] = []
    for (const language of ['ro', 'th'] as const) {
      const page = await open(backend, { email: first, language })
      for (const [route, ro, th] of [
        ['/', 'Bună dimineața', 'อรุณสวัสดิ์'],
        ['/nutrition', 'Mese și antrenament', 'มื้ออาหารและการฝึก'],
        ['/transition', 'Evenimente și călătorii', 'งานและการเดินทาง'],
        ['/avatar', 'Ritm metabolic', 'จังหวะเมตาบอลิซึม'],
        ['/progress', 'Fă progresul mic vizibil.', 'ทำให้เห็นความก้าวหน้าเล็กๆ'],
        ['/orbit', 'Performanță recentă', 'ผลงานล่าสุด'],
        ['/orbit/library', 'Alergări recente', 'การวิ่งล่าสุด'],
        ['/orbit/library?view=shoes', 'Pantofi de alergare', 'รองเท้าวิ่ง'],
        ['/orbit/plan', 'Planificator de traseu', 'วางแผนเส้นทาง'],
        ['/settings', 'Profil corporal', 'โปรไฟล์ร่างกาย'],
        ['/coach/invite/gone', 'Acceptă invitația antrenorului', 'ยอมรับคำเชิญจากโค้ช'],
      ]) {
        await go(page, route)
        left.push(...await untranslated(page, `${language} ${route}`, page.getByRole('heading', { name: language === 'ro' ? ro : th }).first()))
      }
      assert.deepEqual(page.errors, [])
      await page.context().close()
    }
    assert.deepEqual(left, [])
  })
})
