import assert from 'node:assert/strict'
import { afterEach, test } from 'node:test'
import { todayIso } from '../src/lib/plan.ts'
import { startReminderLoop } from '../src/lib/notify.ts'
import { bestStreak, currentStreak } from '../src/lib/streak.ts'
import { EMPTY_DATA, type AppData, type Settings } from '../src/lib/types.ts'

const zone = process.env.TZ
afterEach(() => { if (zone === undefined) delete process.env.TZ; else process.env.TZ = zone })

const trained = (...dates: string[]) => ({
  workout_sessions: dates.map((date) => ({ date, completed: true })),
}) as unknown as AppData

test('a streak counts every day, wherever the person lives and whenever the clocks change', () => {
  for (const [place, dates] of [
    ['Pacific/Auckland', ['2026-12-22', '2026-12-23', '2026-12-24', '2026-12-25']],
    ['Pacific/Auckland', ['2026-09-25', '2026-09-26', '2026-09-27', '2026-09-28']],
    ['Pacific/Auckland', ['2026-04-03', '2026-04-04', '2026-04-05', '2026-04-06']],
    ['Pacific/Kiritimati', ['2026-12-31', '2027-01-01', '2027-01-02', '2027-01-03']],
    ['Pacific/Pago_Pago', ['2026-12-31', '2027-01-01', '2027-01-02', '2027-01-03']],
    ['America/St_Johns', ['2026-10-30', '2026-10-31', '2026-11-01', '2026-11-02']],
    ['Europe/Zurich', ['2026-03-27', '2026-03-28', '2026-03-29', '2026-03-30']],
  ] as const) {
    process.env.TZ = place
    assert.equal(currentStreak(trained(...dates), dates[3]), 4, `${place} ${dates[3]}`)
    assert.equal(currentStreak(trained(...dates.slice(0, 3)), dates[3]), 3, `${place} before training`)
    assert.equal(currentStreak(trained(dates[0], dates[1], dates[3]), dates[3]), 1, `${place} after a missed day`)
    assert.equal(bestStreak(trained(...dates)), 4, place)
  }
})

test('today is the date on the wall, not in London', (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: Date.parse('2026-12-24T23:30:00Z') })
  process.env.TZ = 'Asia/Bangkok'
  assert.equal(todayIso(), '2026-12-25')
  process.env.TZ = 'America/Los_Angeles'
  assert.equal(todayIso(), '2026-12-24')
})

test('a reminder rings once, also when the day changes in London', (t) => {
  process.env.TZ = 'Asia/Bangkok'
  t.mock.timers.enable({ apis: ['Date', 'setInterval'], now: Date.parse('2026-12-24T23:59:10Z') })
  const rung: string[] = []
  const saved = new Map<string, string>()
  class Notification { static permission = 'granted'; constructor(title: string) { rung.push(title) } }
  const fakes = {
    Notification,
    window: { Notification, setInterval, clearInterval },
    localStorage: { getItem: (key: string) => saved.get(key) ?? null, setItem: (key: string, value: string) => { saved.set(key, value) } },
  }
  const before = Object.keys(fakes).map((name) => [name, Object.getOwnPropertyDescriptor(globalThis, name)] as const)
  for (const [name, value] of Object.entries(fakes)) Object.defineProperty(globalThis, name, { value, configurable: true, writable: true })
  t.after(() => {
    for (const [name, descriptor] of before) {
      if (descriptor) Object.defineProperty(globalThis, name, descriptor)
      else delete (globalThis as Record<string, unknown>)[name]
    }
  })
  const data = { ...EMPTY_DATA, settings: {
    notifications_on: true, addons: { timezone: 'Asia/Bangkok', meal_blocks: { blocks: [
      { id: 'breakfast', kind: 'breakfast', time: '06:59', enabled: true }, { id: 'lunch', kind: 'lunch', time: '13:00', enabled: false },
      { id: 'dinner', kind: 'dinner', time: '19:00', enabled: false },
    ] } },
  } as unknown as Settings }
  const stop = startReminderLoop(() => ({
    data, food: { ready: true, meals: [], entries: [], foods: [], preferences: [] }, language: 'ro',
    t: (text) => ({ Breakfast: 'Mic dejun' })[text] ?? text,
  }))
  const wait = (minutes: number) => { for (let i = 0; i < minutes * 2; i++) t.mock.timers.tick(30_000) }
  wait(3)
  assert.deepEqual(rung, ['Mic dejun'], 'in the language of the person')
  wait(24 * 60)
  stop()
  assert.equal(rung.length, 2, 'and again the next morning')
})
