import assert from 'node:assert/strict'
import { after, before, describe, it, type TestContext } from 'node:test'
import type { Browser } from '@playwright/test'
import { build } from 'vite'
import { launchChrome } from './fixtures/browser.ts'

describe('Health import through AppStore', () => {
  let browser: Browser
  let script: string
  before(async () => {
    // All test files share one process, and a Vite dev server in another file leaves it in development mode.
    process.env.NODE_ENV = 'production'
    const output = await build({
      configFile: false, envFile: false, logLevel: 'error',
      define: {
        'process.env.NODE_ENV': JSON.stringify('production'),
        'import.meta.env.VITE_SUPABASE_URL': JSON.stringify('https://service.test'),
        'import.meta.env.VITE_SUPABASE_ANON_KEY': JSON.stringify('synthetic'),
      },
      build: {
        write: false,
        lib: { entry: 'tests/fixtures/health-store.tsx', name: 'Health', formats: ['iife'] },
      },
    })
    script = [output].flat()[0].output[0].code
    browser = await launchChrome()
  })
  after(async () => { await browser?.close() })

  async function mount(t: TestContext) {
    const page = await browser.newPage({ timezoneId: 'UTC' })
    t.after(() => page.close())
    const errors: Error[] = []
    page.on('pageerror', e => errors.push(e))
    t.after(() => assert.deepEqual(errors, []))
    await page.clock.install({ time: new Date('2026-12-15T07:59Z') })
    await page.clock.pauseAt(new Date('2026-12-15T08:00Z'))
    await page.route('**/*', route => route.request().isNavigationRequest()
      ? route.fulfill({ contentType: 'text/html', body: '<body></body>' })
      : route.abort())
    const load = async () => {
      await page.goto('http://127.0.0.1/')
      await page.addScriptTag({ content: script })
      await page.waitForFunction(() => window.fixture?.ready, null, { timeout: 5_000 })
    }
    await load()
    return { page, load }
  }

  it('retries a 30 s PGRST002 outage and flushes today’s drink in order', async t => {
    const { page } = await mount(t)
    await page.evaluate(() => window.fixture.begin('PGRST002', 30_000))
    await page.clock.runFor(4_000)
    await page.evaluate(() => window.fixture.drink(1750))
    await page.evaluate(() => window.fixture.drink(750, '2026-12-14'))
    // Let the browser finish reading each PATCH response before advancing again.
    await page.clock.runFor(1_000)
    await page.clock.runFor(15_000)
    await page.clock.runFor(29_999)
    assert.deepEqual(await page.evaluate(() => window.fixture.writes.map(w => w.date)), ['2026-12-14'])
    await page.clock.runFor(1)
    await page.clock.runFor(70_000)
    const { attempts, writes } = await page.evaluate(() => window.fixture)
    assert.deepEqual(attempts.map(a => a.ms), [0, 5_000, 20_000, 50_000])
    assert.deepEqual(writes.map(w => w.water_l ?? w.kcal), [0.75, 1.5, 1250, 1.75])
    assert.deepEqual(await page.evaluate(() => window.fixture.queue()), [])
  })

  it('retries PGRST301 and uses the refreshed session', async t => {
    const { page } = await mount(t)
    await page.evaluate(() => window.fixture.begin('PGRST301'))
    await page.clock.runFor(5_000)
    assert.deepEqual(await page.evaluate(() => window.fixture.attempts.map(a => a.ms)), [0, 5_000])
    await page.evaluate(() => window.fixture.refresh())
    await page.waitForFunction(() => !window.fixture.queue().length, null, { timeout: 5_000 })
    const { attempts, rows } = await page.evaluate(() => window.fixture)
    assert.equal(attempts.at(-1).token, 'Bearer refreshed')
    assert.equal(rows[0].water_l, 1.5)
  })

  it('parks a 23514 import without blocking a water edit or replaying over it after reload', async t => {
    const { page, load } = await mount(t)
    await page.evaluate(() => window.fixture.begin('23514', Infinity, true))
    await page.clock.runFor(4_000)
    await page.evaluate(() => window.fixture.drink(500))
    await page.clock.runFor(116_000)
    const { attempts, rows } = await page.evaluate(() => window.fixture)
    assert.equal(attempts.length, 1)
    assert.equal(rows[0].water_l, 0.5)
    await load()
    await page.waitForFunction(() => !window.fixture.queue().length, null, { timeout: 5_000 })
    const saved = await page.evaluate(() => window.fixture.rows)
    assert.deepEqual(saved.map(row => [row.date, row.water_l, row.kcal]),
      [['2026-12-15', 0.5, 1250], ['2026-12-14', 1.5, 1250]])
  })

  it('releases a drink already waiting when a permanent refusal arrives', async t => {
    const { page } = await mount(t)
    await page.evaluate(() => window.fixture.begin('23514', 2_500, false, 2_000))
    await page.clock.runFor(1_000)
    await page.evaluate(() => window.fixture.drink(0))
    assert.deepEqual(await page.evaluate(() => window.fixture.writes), [])
    await page.clock.runFor(2_000)
    assert.equal(await page.evaluate(() => window.fixture.rows[0].water_l), 0)
    await page.evaluate(() => window.dispatchEvent(new Event('online')))
    await page.clock.runFor(6_000)
    assert.equal(await page.evaluate(() => window.fixture.rows[0].water_l), 0)
    assert.deepEqual(await page.evaluate(() => window.fixture.queue()), [])
  })

  it('keeps one in-flight import across a session refresh so a late write cannot undo a reset', async t => {
    const { page } = await mount(t)
    await page.evaluate(() => window.fixture.begin('', 0, false, 2_000))
    await page.clock.runFor(500)
    await page.evaluate(() => window.fixture.drink(0))
    await page.evaluate(() => window.fixture.refresh())
    await page.waitForFunction(() => window.fixture.refreshed(), null, { timeout: 5_000 })
    await page.clock.runFor(1_500)
    await page.clock.runFor(500)
    const { attempts, rows } = await page.evaluate(() => window.fixture)
    assert.equal(rows[0].water_l, 0)
    assert.equal(attempts.length, 1)
  })

  it('uses the main save loop’s schema-cache exception even on 42P01', async t => {
    const { page } = await mount(t)
    await page.evaluate(() => window.fixture.begin('42P01', 4_000))
    await page.clock.runFor(5_000)
    assert.equal(await page.evaluate(() => window.fixture.rows[0].water_l), 1.5)
  })
})
