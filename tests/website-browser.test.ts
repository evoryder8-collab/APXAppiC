import test from 'node:test'
import assert from 'node:assert/strict'
import type { Page } from '@playwright/test'
import { Backend, newAccount, startWebsite, TODAY } from './fixtures/website.ts'

const FIRST = '00000000-0000-4000-8000-000000000001'
const SECOND = '00000000-0000-4000-8000-000000000002'
const first = 'first@example.test'
const second = 'second@example.test'

const go = (page: Page, hash: string) => page.evaluate(next => { location.hash = next }, hash)

test('the website for a stranger', async t => {
  const site = await startWebsite()
  t.after(() => site.close())
  const open = async (backend: Backend, options: Parameters<typeof site.open>[1]) => {
    const page = await site.open(backend, options)
    page.setDefaultTimeout(15_000)
    const errors: string[] = []
    page.on('pageerror', error => errors.push(error.message))
    return Object.assign(page, { errors })
  }

  await t.test('a tracked session keeps typed sets until it is saved', async () => {
    const backend = new Backend({ [first]: newAccount(FIRST), [second]: newAccount(SECOND) })
    const day = backend.rows('program_days').find(row => row.user_id === FIRST && row.weekday === 1)!
    const form = `/log/transition/${TODAY}`
    const page = await open(backend, { email: first, hash: form })
    const reps = page.getByLabel('Reps', { exact: true })
    const typed = () => reps.evaluateAll(fields => fields.slice(0, 4).map(field => (field as HTMLInputElement).value))
    await reps.first().waitFor()
    for (const [index, count] of ['11', '12', '13'].entries()) await reps.nth(index).fill(count)
    await page.waitForTimeout(1_000)

    await page.getByRole('link', { name: 'Portal' }).click()
    await reps.first().waitFor({ state: 'detached' })
    await page.goBack()
    await reps.first().waitFor()
    assert.deepEqual(await typed(), ['11', '12', '13', ''])

    await page.reload()
    await reps.first().waitFor()
    assert.deepEqual(await typed(), ['11', '12', '13', ''])

    for (const other of [`${form}?lite=1`, `/log/transition/2026-12-21`]) {
      await go(page, other)
      await page.waitForFunction(hash => location.hash === `#${hash}` && [...document.querySelectorAll<HTMLInputElement>('[aria-label="Reps"]')]
        .slice(0, 3).every(field => field.value === ''), other)
    }

    // Another person on the same device starts empty.
    const storage = await page.evaluate(() => ({ ...localStorage }))
    const { startedAt } = JSON.parse(Object.entries(storage).find(([key]) => key.startsWith('apex.tracked.'))![1])
    const stranger = await open(backend, { email: second, hash: form, storage })
    await stranger.getByLabel('Reps', { exact: true }).first().waitFor()
    assert.equal(await stranger.getByLabel('Reps', { exact: true }).first().inputValue(), '')
    await stranger.context().close()

    // A day whose exercises changed does not receive the old sets.
    const changed = new Backend({ [first]: newAccount(FIRST) })
    const [exercise] = changed.rows('exercises').filter(row => row.program_day_id === day.id && !row.is_lite)
    exercise.id = '00000000-0000-4000-8000-0000000000ff'
    delete storage[`apex.cache.v2.${FIRST}`]
    const edited = await open(changed, { email: first, hash: form, storage })
    await edited.getByLabel('Reps', { exact: true }).first().waitFor()
    assert.equal(await edited.getByLabel('Reps', { exact: true }).first().inputValue(), '')
    assert.deepEqual(edited.errors, [])
    await edited.context().close()

    await go(page, form)
    await page.waitForFunction(() => document.querySelector<HTMLInputElement>('[aria-label="Reps"]')?.value === '11')
    for (let index = 0; index < await reps.count(); index++) await reps.nth(index).fill('10')
    for (const label of ['Load kg (+/−)', 'Kg / dumbbell', 'Time sec']) {
      const fields = page.getByLabel(label, { exact: true }).and(page.locator('input'))
      for (let index = 0; index < await fields.count(); index++) await fields.nth(index).fill('20')
    }
    const finish = page.getByRole('button', { name: 'Finish session' })
    await finish.evaluate((button: HTMLButtonElement) => { button.click(); button.click() })
    await finish.waitFor({ state: 'detached' })
    await page.waitForFunction(() => !Object.keys(localStorage).some(key => key.startsWith('apex.tracked.')))
    await assert.doesNotReject(async () => {
      for (let tries = 0; tries < 50 && !backend.rows('workout_logs').length; tries++) await page.waitForTimeout(100)
    })
    const sessions = backend.rows('workout_sessions')
    assert.equal(sessions.length, 1)
    assert.equal(sessions[0].started_at, startedAt)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })
})
