import assert from 'node:assert/strict'
import { existsSync } from 'node:fs'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'

/** A browser that plays nothing outside of a tap, until one tap has opened this sound. */
class Sound {
  static isTapped = false
  static isAble = true
  static all: Sound[] = []
  static isSlow = false
  loop = false; muted = false; currentTime = 0; isPlaying = false; isAllowed = false; stop?: () => void
  src: string
  constructor(src: string) { this.src = src; Sound.all.push(this) }
  async play() {
    if (!Sound.isAble) throw new Error('no such sound')
    if (Sound.isTapped) this.isAllowed = true
    if (!this.isAllowed) throw new Error('nobody tapped')
    this.isPlaying = true
    if (Sound.isSlow) await new Promise((_, stopped) => { this.stop = () => stopped(new DOMException('stopped', 'AbortError')) })
  }
  pause() { this.isPlaying = false; this.stop?.() }
  get isHeard() { return this.isPlaying && !this.muted }
}
Object.assign(globalThis, { Audio: Sound })
const settle = () => new Promise((done) => setImmediate(done))

test('a tap opens the real bell without a sound, and then a call can be heard', async (context) => {
  context.mock.timers.enable({ apis: ['setTimeout'] })
  const { openBell, ringBell } = await import('../src/components/plan/cookBell.ts'), heard = () => Sound.all.some((each) => each.isHeard)
  Sound.isAble = false
  assert.equal(await openBell(), false, 'a browser without this sound says so')
  Sound.isAble = true

  // The page was loaded again and a call waits already: silent until somebody taps anywhere.
  const stop = ringBell()
  await settle()
  assert.equal(heard(), false)
  Sound.isTapped = true
  assert.equal(await openBell(), true)
  assert.equal(heard(), true)
  stop()
  assert.equal(heard(), false, 'the answer makes it quiet')

  Sound.isTapped = false
  const next = ringBell()
  await settle()
  assert.equal(heard(), true, 'a later call needs no tap')
  context.mock.timers.tick(20_000)
  assert.equal(heard(), false, 'it does not ring for ever')
  next()
  assert.equal(Sound.all.length, 1)
  assert.ok(Sound.all[0].loop && existsSync(fileURLToPath(Sound.all[0].src)), 'the recording of the iPhone')
})

test('the tap that starts a clock makes no sound of its own', async () => {
  const { openBell } = await import(`../src/components/plan/cookBell.ts?${'again'}`)
  Sound.isTapped = true
  await openBell()
  assert.equal(Sound.all.at(-1)!.isPlaying, false)
})

test('an answer that stops the bell in the same tap still leaves it open', async () => {
  const { openBell, ringBell } = await import(`../src/components/plan/cookBell.ts?${'slow'}`)
  Object.assign(Sound, { isTapped: false, isSlow: false })
  const stop = ringBell()
  Object.assign(Sound, { isTapped: true, isSlow: true })
  const opened = openBell()
  stop()
  assert.equal(await opened, true)
})
