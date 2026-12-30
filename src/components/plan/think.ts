import type { Cookbook } from '../../lib/cookbook/types.ts'
import { JOBS } from './planWorker.ts'

type Jobs = typeof JOBS
type ButLast<All extends unknown[]> = All extends [...infer Rest, unknown] ? Rest : never

let worker: Worker | null | undefined, told: Cookbook | undefined, count = 0
const waiting = new Map<number, { done: (answer: unknown) => void; failed: () => void }>()

/** Null where a browser cannot start it. */
function start(): Worker | null {
  try {
    const made = new Worker(new URL('./planWorker.ts', import.meta.url), { type: 'module' })
    made.onmessage = ({ data }) => { waiting.get(data.id)?.done(data.answer); waiting.delete(data.id) }
    made.onerror = () => {
      worker = null
      for (const { failed } of waiting.values()) failed()
      waiting.clear()
    }
    return made
  } catch { return null }
}

/** Runs a job of the plan in the background, or right here when that does not work. */
export function think<Job extends keyof Jobs>(book: Cookbook, job: Job, ...args: ButLast<Parameters<Jobs[Job]>>): Promise<ReturnType<Jobs[Job]>> {
  const here = () => (JOBS[job] as (...all: unknown[]) => ReturnType<Jobs[Job]>)(...args, book)
  if (worker === undefined) worker = start()
  if (!worker) return Promise.resolve().then(here)
  if (told !== book) { worker.postMessage({ book }); told = book }
  const id = ++count
  return new Promise((done, broken) => {
    waiting.set(id, { done: done as (answer: unknown) => void, failed: () => { try { done(here()) } catch (error) { broken(error) } } })
    worker!.postMessage({ id, job, args })
  })
}
