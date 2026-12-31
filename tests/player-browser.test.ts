import test from 'node:test'
import assert from 'node:assert/strict'
import { once } from 'node:events'
import { createServer as createViteServer } from 'vite'
import { launchChrome } from './fixtures/browser.ts'
import type { player } from './fixtures/player.tsx'

declare global { interface Window { player: typeof player } }

test('guided player in local mode', async t => {
  const vite = await createViteServer({
    envDir: false, publicDir: false, cacheDir: 'node_modules/.vite-player',
    resolve: { preserveSymlinks: true },
    define: { 'import.meta.env.VITE_SUPABASE_URL': 'undefined', 'import.meta.env.VITE_SUPABASE_ANON_KEY': 'undefined' },
    server: { hmr: false, watch: null },
    plugins: [{ name: 'player-fixture', transformIndexHtml: {
      order: 'pre', handler: html => html.replace('/src/main.tsx', '/tests/fixtures/player.tsx'),
    } }],
  })
  t.after(() => vite.close())
  const server = vite.httpServer!
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  const address = server.address()
  assert.ok(address && typeof address === 'object')
  const browser = await launchChrome()
  t.after(() => browser.close())
  const page = await browser.newPage()
  const errors: Error[] = []
  page.on('pageerror', error => errors.push(error))
  await page.clock.install({ time: new Date('2026-12-17T10:00:00Z') })
  await page.goto('http://127.0.0.1:' + address.port)
  await page.waitForFunction(() => !!window.player)
  const mount = (changes = {}, mode = '', language = 'en') => page.evaluate(
    options => window.player.mount(options.changes, options.mode, options.language), { changes, mode, language })
  const unmount = () => page.evaluate(() => window.player.unmount())
  const run = (ms: number) => page.clock.runFor(ms)
  const click = (name: string) => page.getByRole('button', {name, exact: true}).evaluate(button => button.click())
  const snap = () => page.evaluate(() => window.player.snapshot())
  const event = (i: number, event: 'end' | 'error') =>
    page.evaluate(({i, event}) => window.player.event(i, event), {i, event})
  const lunge = {name: 'Reverse Lunge', movement_id: 'reverse_lunge', per_side: true}
  const circuit = {name: 'Posture and Wrist Circuit', movement_id: null, rep_unit: 'rounds', sets: 2, rep_min: 1, rep_max: 1}
  const plank = {name: 'Side Plank', movement_id: 'side_plank', rep_unit: 'seconds'}

  // Warm the lazy route, then start each mount on the first set at a known time.
  await mount()
  await page.locator('[aria-label="Session checkpoints"]').waitFor()
  await unmount()
  await t.test('the log card offers the same session recovery dialog', async () => {
    await mount(circuit)
    await click('Checkpoint 4')
    await page.getByText('Save & continue').waitFor({timeout: 5000})
    const button = page.getByRole('button', { name: 'Already finished?' })
    assert.equal(await button.count(), 1)
    await button.click()
    assert.equal(await page.getByRole('dialog').count(), 1)
  })

  await t.test('a loop seek keeps the movement named without covering the decoded clip', async () => {
    await mount(circuit)
    const caption = page.getByText('1/5 · Bird-Dog')
    await caption.waitFor()
    // The still picture covers the clip until its first frame is there.
    await page.locator('video + img').waitFor({ state: 'detached' })
    const clip = page.locator('video')
    await clip.evaluate(video => {
      Object.defineProperty(video, 'seeking', { configurable: true, value: true })
      video.dispatchEvent(new Event('seeking'))
    })
    assert.equal(await caption.isVisible(), true)
    assert.equal(await page.locator('video + img').count(), 0)
    assert.equal(await clip.evaluate(video => getComputedStyle(video).opacity), '1')
  })

  await page.setViewportSize({width: 320, height: 568})
  for (const lang of ['en', 'ro']) {
    await t.test('side plank keeps both controls in view at 320×568 in ' + lang, async () => {
      await mount({...plank, sets: 2, rep_min: 30, rep_max: 30}, '', lang)
      await page.evaluate(() => document.fonts.ready)
      const done = page.getByRole('button', {name: lang === 'en' ? 'Done' : 'Gata', exact: true})
      await done.waitFor()
      await page.evaluate(() => Promise.all(document.getAnimations().filter(a => a.effect?.getTiming().iterations !== Infinity).map(a => a.finished.catch(() => {}))))
      for (const button of [done, page.locator('[data-already-finished]')]) {
        const box = await button.evaluate(el => {
          const {left, right, top, bottom} = el.getBoundingClientRect()
          const hit = document.elementFromPoint((left + right) / 2, (top + bottom) / 2)
          return { left, right, top, bottom, hit: el.contains(hit) }
        })
        assert.ok(box.left >= 0 && box.top >= 0 && box.bottom <= 568 && box.right <= 320 && box.hit, JSON.stringify(box))
      }
    })
  }
  await t.test('the second round of a circuit begins with the first movement', async () => {
    await mount(circuit, 'sync')
    await page.getByText('1/5 · Bird-Dog').waitFor()
    for (let step = 0; step < 4; step++) await click('Next')
    await page.waitForTimeout(700)
    await page.getByRole('button', { name: 'Done', exact: true }).click()
    await page.getByRole('button', { name: 'Skip', exact: true }).waitFor()
    await page.waitForTimeout(700)
    // The buttons of the next set lie where Skip was, so the second tap of a double tap must not reach them.
    await page.evaluate(() => new Promise<void>(done => {
      const button = (name: string) => [...document.querySelectorAll('button')].find(b => b.textContent === name)
      const first = performance.now()
      button('Skip')!.click()
      const second = setInterval(() => {
        const next = button('Next')
        if (!next) return
        clearInterval(second)
        // A busy machine can need longer than a double tap to draw the set, so the time of the second tap is given.
        const now = performance.now
        performance.now = () => first + 300
        button('Pause')!.click()
        next.click()
        performance.now = now
        done()
      }, 10)
    }))
    await page.getByText('1/5 · Bird-Dog').waitFor()
    const set = await snap()
    assert.deepEqual([set.idx, set.paused, set.countedReps], [2, false, { '0-1': 1 }])
    await page.waitForTimeout(700)
    await click('Next')
    await page.getByText('2/5 · Wall Slide').waitFor()
  })
  await unmount()
  await page.setViewportSize({ width: 390, height: 844 })
  // From here on the page's clock is ahead of its animations: a finished card no longer fades out.
  await page.clock.pauseAt(new Date('2026-12-17T10:01:00Z'))

  await t.test('a circuit waits for the athlete on every movement', async () => {
    await mount(circuit, 'sync')
    const clip = page.locator('video')
    const caption = page.getByText(/^\d\/5 · /)
    const shows = async (step: number, name: string, dose: string) => {
      assert.equal(await caption.textContent(), `${step}/5 · ${name}`)
      assert.equal((await page.locator('[aria-live="polite"]').last().innerText()).replace(/\s+/g, ' '), dose)
    }
    await caption.waitFor()
    // June's report: every movement was gone after five seconds, whatever the athlete did.
    await run(60000)
    await shows(1, 'Bird-Dog', '6 reps per side')
    assert.equal((await snap()).idx, 0)
    assert.ok(await clip.evaluate(video => video.currentTime < 5))
    const back = page.getByRole('button', { name: 'Previous' })
    assert.equal(await back.getAttribute('aria-disabled'), 'true')
    await click('Previous')
    await shows(1, 'Bird-Dog', '6 reps per side')
    await click('Next')
    await run(12000)
    await shows(2, 'Wall Slide', '10 reps')
    await click('Pause')
    await click('Next')
    await run(6000)
    await shows(3, 'Band Pull-Apart', '15 reps')
    assert.ok((await snap()).elapsed > 5, 'moving on resumes a paused round')
    await click('Previous')
    await shows(2, 'Wall Slide', '10 reps')
    await click('Next')
    await click('Next')
    await shows(4, 'Side Plank', '20–30 seconds per side')
    assert.equal(await page.getByRole('button', { name: 'Done', exact: true }).count(), 0)
    assert.deepEqual((await snap()).countedReps, {})
    // Done takes the place of Next, so a double tap must not end the round.
    await click('Next')
    await click('Done')
    await run(300)
    assert.deepEqual([(await snap()).idx, (await snap()).countedReps], [0, {}])
    await run(30000)
    await shows(5, 'Wrist Extensor Isometric', '20 seconds per side')
    assert.equal(await page.getByRole('button', { name: 'Next', exact: true }).count(), 0)
    await click('Done')
    await run(100)
    const rest = await snap()
    assert.deepEqual([rest.idx, rest.countedReps], [1, { '0-1': 1 }])
  })

  await t.test('a reload keeps the movement of a circuit and its checkpoint starts the round again', async () => {
    await mount(circuit, 'sync')
    await page.getByText('1/5 · Bird-Dog').waitFor()
    for (let step = 0; step < 3; step++) await click('Next')
    await run(6000)
    await page.evaluate(() => window.player.reopen())
    await page.getByText('4/5 · Side Plank').waitFor()
    await click('Checkpoint 1')
    await page.getByText('1/5 · Bird-Dog').waitFor()
    for (const damaged of ['1', 'length', 9, 1.5, null]) {
      await page.evaluate(circuitStep => window.player.reopen({ circuitStep }), damaged)
      await page.getByText('1/5 · Bird-Dog').waitFor()
      assert.equal(await page.getByRole('button', { name: 'Next', exact: true }).count(), 1, String(damaged))
    }
  })

  await t.test('the buttons of a circuit stay where they are and are large enough to hit', async t => {
    t.after(() => page.setViewportSize({ width: 390, height: 844 }))
    await page.setViewportSize({ width: 320, height: 568 })
    await mount(circuit, 'sync')
    await page.getByText('1/5 · Bird-Dog').waitFor()
    const place = async (name: string) => (await page.getByRole('button', { name, exact: true }).boundingBox())!
    const first = await place('Next')
    for (let step = 1; step < 4; step++) {
      await click('Next')
      assert.deepEqual(await place('Next'), first, `movement ${step + 1}`)
    }
    // The layout size: the card is still growing to its full size on the stopped clock.
    const back = await page.getByRole('button', { name: 'Previous' }).evaluate(({ offsetWidth, offsetHeight }: HTMLElement) => [offsetWidth, offsetHeight])
    assert.ok(Math.min(...back) >= 44, String(back))
  })

  await t.test('an introduction that ends late keeps the movement the athlete moved on to', async () => {
    await mount(circuit)
    await page.getByText('1/5 · Bird-Dog').waitFor()
    await click('Next')
    await event(0, 'end')
    await run(4000)
    assert.equal(await page.getByText('2/5 · Wall Slide').isVisible(), true)
    const state = await snap()
    assert.ok(state.elapsed > 3)
    assert.deepEqual(state.spoken, ['Posture and Wrist Circuit. Set 1 of 2. Bird-Dog.', 'Wall Slide'])
  })

  await t.test('reduced motion names the current circuit step under a still without adding captions to other exercises', async t => {
    await page.emulateMedia({ reducedMotion: 'reduce' })
    t.after(() => page.emulateMedia({ reducedMotion: 'no-preference' }))
    const step = page.getByText(/^\d\/5 · /)
    for (const exercise of [{}, { name: 'Flying Lunge', movement_id: 'flying_lunge', per_side: true }]) {
      await mount(exercise, 'sync')
      await run(100)
      assert.equal(await step.count(), 0)
    }
    await mount(circuit, 'sync')
    const first = page.getByText('1/5 · Bird-Dog')
    await first.waitFor({ timeout: 3000 })
    const still = page.locator('img[src*="posture_wrist_circuit"]')
    assert.equal(await still.isVisible(), true)
    assert.equal(await page.locator('video').count(), 0)
    await run(12000)
    assert.equal(await first.isVisible(), true)
    await click('Next')
    const second = page.getByText('2/5 · Wall Slide')
    assert.equal(await second.isVisible(), true)
    assert.equal(await page.locator('video').count(), 0)
    const picture = await still.boundingBox()
    const label = await second.boundingBox()
    assert.ok(picture && label && label.y >= picture.y + picture.height)
  })

  await t.test('pausing a stalled circuit keeps the poster until the seek finishes', async () => {
    await mount(circuit, 'sync')
    const clip = page.locator('video')
    const poster = page.locator('video + img')
    await page.getByText('1/5 · Bird-Dog').waitFor()
    await click('Next')
    await clip.evaluate(video => {
      Object.defineProperty(video, 'seeking', { configurable: true, value: true })
      video.dispatchEvent(new Event('seeking'))
    })
    await run(1600)
    assert.equal(await poster.isVisible(), true)
    await click('Pause')
    await run(1100)
    assert.equal(await clip.evaluate(video => video.paused), true)
    assert.equal(await poster.isVisible(), true)
    assert.equal(await clip.evaluate(video => getComputedStyle(video).opacity), '0')
    await clip.evaluate(video => {
      Reflect.deleteProperty(video, 'seeking')
      video.dispatchEvent(new Event('seeked'))
    })
    await poster.waitFor({ state: 'detached', timeout: 3000 })
    assert.equal(await page.getByText('2/5 · Wall Slide').isVisible(), true)
    assert.equal(await clip.evaluate(video => getComputedStyle(video).opacity), '1')
    assert.ok(await clip.evaluate(video => video.paused && !video.seeking && Math.abs(video.currentTime - 6.6) < 0.1))
  })

  await t.test('a sustained stall covers the decoded frame until playback catches up', async () => {
    await mount(circuit, 'sync')
    const clip = page.locator('video')
    const poster = page.locator('video + img')
    await page.getByText('1/5 · Bird-Dog').waitFor()
    await clip.evaluate(video => {
      Object.defineProperty(video, 'readyState', { configurable: true, value: video.HAVE_CURRENT_DATA })
      video.dispatchEvent(new Event('waiting'))
    })
    await run(1200)
    assert.equal(await poster.count(), 0)
    await run(200)
    assert.equal(await poster.isVisible(), true)
    assert.equal(await clip.evaluate(video => getComputedStyle(video).opacity), '0')
    await run(4200)
    assert.equal(await poster.isVisible(), true)
    await clip.evaluate(video => {
      Reflect.deleteProperty(video, 'readyState')
      video.dispatchEvent(new Event('canplay'))
    })
    await poster.waitFor({ state: 'detached', timeout: 3000 })
    assert.equal(await clip.evaluate(video => getComputedStyle(video).opacity), '1')
  })

  for (const outcome of ['end', 'error'] as const) {
    await t.test('late first ' + outcome + ' cannot freeze a silent second set', async () => {
      await mount()
      await run(100)
      await click('Checkpoint 3')
      await run(50)
      await event(0, outcome)
      await run(2649)
      const held = await snap()
      assert.deepEqual(held.spoken, ['Push-Up. Set 1 of 3.', 'Push-Up. Set 2 of 3.'])
      assert.equal(held.elapsed, 0)
      await run(1)
      const deadline = await snap()
      await run(7100)
      const rest = await snap()
      assert.deepEqual(rest.countedReps, {'0-2': 2})
      assert.equal(deadline.elapsed, 0)
      assert.equal(rest.idx, 3)
      assert.ok(rest.elapsed > 0)
    })

    await t.test('a new visit to set 1 ignores the original ' + outcome, async () => {
      await mount()
      await click('Checkpoint 3')
      await click('Checkpoint 1')
      await event(0, outcome)
      await run(2600)
      assert.equal((await snap()).elapsed, 0)
      await event(2, 'end')
      await run(500)
      assert.ok((await snap()).elapsed > 0)
    })
  }

  await t.test('the clip holds its first frame until a current error releases it once', async () => {
    await mount(circuit)
    await run(600)
    assert.equal((await snap()).plays, 0)
    assert.equal(await page.locator('video').evaluate(v => v.currentTime), 0)
    await event(0, 'error')
    await run(600)
    assert.ok((await snap()).plays > 0)
    await event(0, 'end')
    await run(100)
    assert.ok((await snap()).elapsed > 0.5)
  })

  await t.test('synchronous cancellation during navigation starts only the new set', async () => {
    await mount({}, 'cancel')
    await click('Checkpoint 3')
    await run(2500)
    assert.equal((await snap()).elapsed, 0)
    await run(700)
    const state = await snap()
    assert.ok(state.idx === 2 && state.elapsed > 0)
  })

  await t.test('an obsolete timer forced after three jumps cannot release a new visit', async () => {
    await mount()
    await click('Checkpoint 3')
    await click('Checkpoint 5')
    await click('Checkpoint 1')
    await page.evaluate(() => window.player.obsolete())
    await run(1000)
    assert.equal((await snap()).elapsed, 0)
  })

  await t.test('an end after the fallback cannot restart counting', async () => {
    await mount()
    await click('Checkpoint 3')
    await run(3200)
    await event(1, 'end')
    await run(200)
    assert.ok((await snap()).elapsed > 0.5)
  })

  await t.test('set 2 starts by its own deadline even if its end arrives later', async () => {
    await mount()
    await click('Checkpoint 3')
    await event(0, 'error')
    await run(3300)
    await event(1, 'end')
    await run(100)
    assert.ok((await snap()).elapsed > 0.5)
  })

  for (const [mode, reason] of [['sync', 'synchronous speech completion'], ['throws', 'speech startup failure'], ['missing', 'an unavailable speech API']]) {
    await t.test('no hold after ' + reason, async () => {
      await mount({}, mode)
      await run(500)
      assert.ok((await snap()).elapsed > 0)
    })
  }

  await t.test('muting releases the clock and a delayed error cannot reset it', async () => {
    await mount()
    await click('VOICE')
    await run(900)
    const muted = await snap()
    assert.ok(muted.elapsed > 0)
    await event(0, 'error')
    await run(200)
    assert.ok((await snap()).elapsed > muted.elapsed)
  })

  await t.test('pausing through the deadline waits for resume', async () => {
    await mount()
    await click('Checkpoint 3')
    await run(500)
    await click('Pause')
    await run(3500)
    assert.equal((await snap()).elapsed, 0)
    await click('Resume')
    await run(500)
    assert.ok((await snap()).elapsed > 0)
  })

  await t.test('unmount during an intro leaves no running draft', async () => {
    await mount()
    const before = await snap()
    await unmount()
    await event(0, 'end')
    await run(4000)
    assert.deepEqual(await snap(), before)
  })

  await t.test('a timed hold uses only time after the intro', async () => {
    await mount(plank)
    await run(2200)
    assert.equal((await snap()).elapsed, 0)
    await event(0, 'end')
    await run(1600)
    assert.deepEqual((await snap()).countedReps, {})
    await run(600)
    assert.deepEqual((await snap()).countedReps, {'0-1': 2})
  })

  await t.test('alternating lunges count both sides after a stale error', async () => {
    await mount(lunge)
    await click('Checkpoint 3')
    await event(0, 'error')
    await run(9500)
    assert.deepEqual((await snap()).countedReps, {})
    await run(5000)
    const state = await snap()
    assert.deepEqual(state.countedReps, {'0-2': 2})
    assert.deepEqual(state.spoken.filter(s => /^\d+$/.test(s)), ['1', '2'])
  })

  await t.test('manual completion during the intro starts rest immediately', async () => {
    await mount()
    await page.evaluate(() => window.player.finishAtNextCheckpoint())
    await click('End set at 1')
    await run(500)
    const state = await snap()
    assert.deepEqual(state.countedReps, {'0-1': 1})
    assert.ok(state.idx === 1 && state.elapsed > 0)
  })

  await t.test('the rest card types over a zero wherever the cursor lands', async () => {
    await mount({ name: 'Goblet Squat', movement_id: 'goblet_squat', increment_kg: 2.5 })
    await click('End set at 1')
    await run(500)
    const weight = page.getByLabel('Weight used in kilograms')
    const reps = page.getByRole('spinbutton', { name: 'Actual reps' })
    const leave = () => weight.evaluate(() => (document.activeElement as HTMLElement).blur())
    for (const [field, typed, shown] of [[weight, '10', '10'], [weight, '22,5', '22.5'], [weight, '11.25', '11.25'], [reps, '12', '12']] as const) {
      for (const at of [0.1, 0.5, 0.75]) {
        await field.fill('0')
        await leave()
        const box = (await field.boundingBox())!
        await field.click({ position: { x: box.width * at, y: box.height / 2 }, timeout: 5000 })
        assert.equal(await field.inputValue(), '')
        await leave()
        assert.equal(await field.inputValue(), '0')
        await field.click({ position: { x: box.width * at, y: box.height / 2 } })
        await page.keyboard.type(typed)
        await leave()
        assert.equal(await field.inputValue(), shown)
      }
    }
  })

  await t.test('switching leg order at the same index preserves the deadline', async () => {
    await mount(lunge)
    await run(1000)
    await page.getByRole('checkbox', { name: 'Alternate legs' }).evaluate(el => el.click())
    await run(2000)
    assert.equal((await snap()).elapsed, 0)
    await run(600)
    assert.ok((await snap()).elapsed > 0)
  })

  await t.test('long announcements retain the nine-second cap', async () => {
    await mount({name: 'Lengthy exercise name '.repeat(6)})
    await click('Checkpoint 3')
    await run(8900)
    assert.equal((await snap()).elapsed, 0)
    await run(400)
    assert.ok((await snap()).elapsed > 0)
  })

  await t.test('a late callback while hidden waits for an explicit resume', async () => {
    const hide = (hidden: boolean) => page.evaluate(value => {
      Object.defineProperty(document, 'hidden', { value, configurable: true })
      document.dispatchEvent(new Event('visibilitychange'))
    }, hidden)
    await mount()
    await hide(true)
    await event(0, 'error')
    await run(3600)
    await hide(false)
    const paused = await snap()
    assert.ok(paused.paused && paused.elapsed === 0)
    await click('Resume')
    await run(500)
    assert.ok((await snap()).elapsed > 0)
  })

  assert.deepEqual(errors, [])
})
