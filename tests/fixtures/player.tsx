import { createRoot } from 'react-dom/client'
import { flushSync } from 'react-dom'
import App from '../../src/App'
import { buildSeedData } from '../../src/data/seed'
import '../../src/index.css'

const user = '00000000-0000-4000-8000-000000000001'
const root = createRoot(document.getElementById('root')!)
const spoken: SpeechSynthesisUtterance[] = []
let current: SpeechSynthesisUtterance | undefined
let mode: string
let obsolete: (() => void) | undefined
let plays = 0

// The clock runs many ticks within one browser task. Commit each one before
// the next so the player's reducer sees the same sequence as in a workout.
const interval = window.setInterval
window.setInterval = (run, ms, ...args) => {
  if (typeof run !== 'function' || ms !== 100) return interval(run, ms, ...args)
  return interval(() => flushSync(() => run(...args)), ms)
}
const timeout = window.setTimeout
window.setTimeout = (run, ms, ...args) => {
  if (ms === 2700 && spoken.length === 1 && typeof run === 'function') obsolete = () => run(...args)
  return timeout(run, ms, ...args)
}
const speech = window.speechSynthesis
Object.assign(Object.getPrototypeOf(speech), {
  speak(u: SpeechSynthesisUtterance) {
    spoken.push(u)
    if (mode === 'throws') throw new Error('speech unavailable')
    current = u
    if (mode === 'sync') u.dispatchEvent(new Event('end'))
  },
  cancel() {
    if (mode === 'cancel') current?.dispatchEvent(new Event('error'))
    current = undefined
  },
})
const play = HTMLVideoElement.prototype.play
HTMLVideoElement.prototype.play = function () { plays++; return play.call(this) }

function mount(changes = {}, speechMode = '', language = 'en') {
  flushSync(() => root.render(null))
  localStorage.clear()
  spoken.length = 0
  current = undefined
  obsolete = undefined
  plays = 0
  mode = speechMode
  if (mode === 'missing') Reflect.deleteProperty(window, 'speechSynthesis')
  else Object.defineProperty(window, 'speechSynthesis', { configurable: true, value: speech })
  const data = buildSeedData(user)
  data.settings!.ticks_on = false
  data.settings!.addons.training_protocol!.start_date = '2026-12-17'
  const exercise = data.exercises.find(e => e.name === 'Posture and Wrist Circuit' && !e.is_lite)!
  const day = exercise.program_day_id
  data.program_days.find(d => d.id === day)!.warmup_note = ''
  Object.assign(exercise, {
    name: 'Push-up', movement_id: 'push_up', sets: 3, rep_unit: 'reps', rep_min: 2, rep_max: 2,
    rest_sec: 60, tempo_up_s: 1, tempo_down_s: 1, tempo_pause_s: 0, ...changes,
  })
  localStorage.setItem('apex.cache.v2.' + user, JSON.stringify(data))
  localStorage.setItem('apex.selected-persona.v1', 'constantine')
  localStorage.setItem('apex.intro-language.v1', language)
  sessionStorage.setItem('apex.entry-granted.v1', '1')
  history.replaceState(null, '', '#/player/main/2026-12-17?day=' + day)
  flushSync(() => root.render(<App />))
}

export const player = {
  mount,
  unmount: () => flushSync(() => root.render(null)),
  /** The page loaded again, with the saved workout as it is or changed. */
  reopen(changes = {}) {
    player.unmount()
    const key = Object.keys(localStorage).find(k => k.startsWith('apex.player.v2.'))!
    localStorage.setItem(key, JSON.stringify({ ...JSON.parse(localStorage.getItem(key)!), ...changes }))
    flushSync(() => root.render(<App />))
  },
  obsolete: () => {
    if (!obsolete) throw new Error('No original announcement timer')
    flushSync(obsolete)
  },
  finishAtNextCheckpoint() {
    // Deliver the old event after navigation commits, before the replacement speech starts.
    const save = Storage.prototype.setItem
    Storage.prototype.setItem = function (key, value) {
      save.call(this, key, value)
      if (!key.startsWith('apex.player.v2.')) return
      Storage.prototype.setItem = save
      spoken[0].dispatchEvent(new Event('end'))
    }
  },
  event: (i: number, event: string) => flushSync(() => spoken[i].dispatchEvent(new Event(event))),
  snapshot() {
    const key = Object.keys(localStorage).find(k => k.startsWith('apex.player.v2.'))!
    const { idx, paused, elapsed, countedReps } = JSON.parse(localStorage.getItem(key)!)
    return { idx, paused, elapsed, countedReps, plays, spoken: spoken.map(u => u.text) }
  },
}
Object.assign(window, { player })
