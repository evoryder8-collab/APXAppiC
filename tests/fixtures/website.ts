import { randomUUID } from 'node:crypto'
import { readdirSync, renameSync } from 'node:fs'
import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { webkit, type Browser, type Page, type Route } from '@playwright/test'
import { build, preview } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'
import { commitTrainingPlanAddons, generateTrainingPlan, type TrainingInductionInput } from '../../src/lib/trainingInduction.ts'
import { launchChrome } from './browser.ts'

// The production bundle against an in-memory Supabase. Every request to the
// backend host is answered here, so nothing leaves the machine.
const HOST = 'https://backend.test'
export const NOW = '2026-12-14T10:00:00Z'
export const TODAY = NOW.slice(0, 10)
export const PASSWORD = 'synthetic-pass-1'

export type Row = Record<string, unknown>
export type Account = { id: string; metadata?: Row; rows: Record<string, Row[]> }

export function newAccount(id: string, changes: { profile?: Row; addons?: Row; metadata?: Row } = {}): Account {
  const intake: TrainingInductionInput = {
    start_date: TODAY, inactivity: 'one_to_three_months', venue: 'home', equipment: ['dumbbells', 'resistance-bands'],
    pain_areas: ['none'], recent_operation: false, chronic_lower_back_pain: false, acute_symptoms: false,
    sessions_per_week: 3, plan_weeks: 26, available_minutes: 40, goal: 'general_fitness',
  }
  const plan = generateTrainingPlan(id, intake, [], NOW, 0)
  return {
    id, metadata: changes.metadata,
    rows: {
      profile: [{
        id, user_id: id, persona: 'constantine', display_name: 'APEX Athlete', sex: 'female', weight_kg: 68, height_cm: 168,
        birthdate: '1994-05-17', activity_level: 'moderate', goal: 'maintain', training_time: '08:00', baseline_date: TODAY,
        profile_note: '', seed_version: 8, calibration_k: 1, calibration_history: [], profile_kind: 'standard',
        bespoke_protocol_id: null, avatar_starting_points_required: true,
        avatar_starting_points: { health: 50, joint: 50, flexibility: 50, endurance: 50, strength_upper: 50, strength_lower: 50 },
        updated_at: NOW, ...changes.profile,
      }],
      settings: [{
        user_id: id, avatar_rules_from: TODAY, voice_on: true, ticks_on: true, notifications_on: false, guardian_factor: 1.5,
        addons: { ...commitTrainingPlanAddons({ endurance1: false, endurance2: false, endurance3: false }, plan), ...changes.addons },
      }],
      programs: plan.programs as unknown as Row[],
      program_days: plan.program_days as unknown as Row[],
      exercises: plan.exercises as unknown as Row[],
    },
  }
}

const encode = (value: object) => Buffer.from(JSON.stringify(value)).toString('base64url')
const owner = (table: string, row: Row) => table === 'foods' ? row.owner_user_id : row.user_id

export class Backend {
  tables: Record<string, Row[]> = {}
  writes: { table: string; method: string; body: Row | Row[] }[] = []
  latency = 0
  signIns = 0
  /** The answers of server functions a test needs, by name. */
  replies: Record<string, unknown> = {}
  accounts: Record<string, Account>

  constructor(accounts: Record<string, Account>) {
    this.accounts = accounts
    for (const { rows } of Object.values(accounts)) {
      for (const [table, items] of Object.entries(rows)) this.rows(table).push(...structuredClone(items))
    }
  }

  rows(table: string): Row[] { return this.tables[table] ??= [] }

  session(email: string) {
    const { id, metadata = {} } = this.accounts[email]
    const expires_at = Math.floor(Date.parse(NOW) / 1000) + 86_400
    return {
      access_token: `${encode({ alg: 'HS256', typ: 'JWT' })}.${encode({ sub: id, role: 'authenticated', exp: expires_at })}.${randomUUID()}`,
      token_type: 'bearer', expires_in: 86_400, expires_at, refresh_token: email,
      user: { id, aud: 'authenticated', role: 'authenticated', email, user_metadata: metadata, app_metadata: {}, identities: [], created_at: NOW },
    }
  }

  async answer(route: Route): Promise<void> {
    const request = route.request()
    const url = new URL(request.url())
    const headers = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*' }
    if (request.method() === 'OPTIONS') return route.fulfill({ headers })
    if (this.latency) await new Promise(resolve => setTimeout(resolve, this.latency))
    const send = (status: number, body?: unknown) => route.fulfill({
      status, headers: { ...headers, 'content-type': 'application/json' }, body: body === undefined ? '' : JSON.stringify(body),
    })
    const name = url.pathname.split('/').at(-1)!
    const body = request.postData() ? request.postDataJSON() : null
    if (url.pathname.startsWith('/auth/v1/token')) {
      const email = String(body.email ?? body.refresh_token)
      if (body.email) this.signIns += 1
      const known = this.accounts[email] && (body.refresh_token || body.password === PASSWORD)
      return known ? send(200, this.session(email)) : send(400, { error_code: 'invalid_credentials', msg: 'Invalid login credentials' })
    }
    if (url.pathname.startsWith('/auth/v1/logout')) return send(204)
    const token = (await request.headerValue('authorization'))?.split('.')[1] ?? ''
    const user = JSON.parse(Buffer.from(token, 'base64url').toString() || '{}').sub as string | undefined
    if (url.pathname.startsWith('/rest/v1/rpc/')) {
      if (name === 'get_my_app_access') return send(200, [{
        user_id: user, state: 'granted', expires_at: '2027-12-31T00:00:00Z', entitlement_updated_at: NOW, server_now: NOW,
        sponsored_seat_active: false, minimum_build: 0, update_required: false, web_beta_codes_enabled: false,
      }])
      if (name in this.replies) return send(200, this.replies[name])
      this.writes.push({ table: name, method: 'RPC', body })
      return send(200, name === 'save_meal_preset' ? { ...body.p_preset, user_id: user, version: 1, created_at: NOW, updated_at: NOW } : null)
    }
    if (url.pathname.startsWith('/functions/v1/') && name in this.replies) return send(200, this.replies[name])
    return this.table(name, url.searchParams, request.method(), body, user, (await request.headerValue('accept')) ?? '', send)
  }

  private matches(row: Row, column: string, filter: string): boolean {
    const [, operator, value] = /^(\w+)\.(.*)$/s.exec(filter) ?? []
    const actual = row[column]
    if (operator === 'eq') return String(actual) === value
    if (operator === 'is') return value === 'null' ? actual == null : String(actual) === value
    if (operator === 'in') return value.slice(1, -1).split(',').map(item => item.replaceAll('"', '')).includes(String(actual))
    if (actual == null) return false
    if (operator === 'gte') return String(actual) >= value
    if (operator === 'lte') return String(actual) <= value
    if (operator === 'gt') return String(actual) > value
    if (operator === 'lt') return String(actual) < value
    return true
  }

  // The live database returns at most 1,000 rows for one request.
  private table(
    table: string, params: URLSearchParams, method: string, body: Row | Row[], user: string | undefined, accept: string,
    send: (status: number, body?: unknown) => Promise<void>,
  ) {
    let rows = this.rows(table).filter(row => owner(table, row) === user
      || (table === 'foods' && row.owner_user_id == null) || table === 'activity_types')
    for (const [column, filter] of params) {
      if (['select', 'order', 'limit', 'offset', 'on_conflict', 'columns'].includes(column)) continue
      rows = rows.filter(row => column === 'or'
        ? filter.slice(1, -1).split(',').some(part => this.matches(row, part.split('.')[0], part.slice(part.indexOf('.') + 1)))
        : this.matches(row, column, filter))
    }
    if (method === 'GET') {
      const [column, direction] = (params.get('order') ?? '').split(/[.,]/)
      if (column) rows = [...rows].sort((a, b) => String(a[column]).localeCompare(String(b[column])) * (direction === 'desc' ? -1 : 1))
      const start = Number(params.get('offset') ?? 0)
      rows = rows.slice(start, start + Math.min(1_000, Number(params.get('limit') ?? 1_000)))
      if (!accept.includes('pgrst.object')) return send(200, rows)
      return rows.length === 1 ? send(200, rows[0]) : send(406, { code: 'PGRST116', details: `The result contains ${rows.length} rows` })
    }
    this.writes.push({ table, method, body })
    if (method === 'PATCH') rows.forEach(row => Object.assign(row, body))
    if (method === 'DELETE') this.tables[table] = this.rows(table).filter(row => !rows.includes(row))
    if (method === 'POST') {
      const keys = (params.get('on_conflict') ?? (table === 'settings' ? 'user_id' : 'id')).split(',')
      for (const item of [body].flat()) {
        const saved = this.rows(table).find(row => keys.every(key => row[key] === item[key]))
        if (saved) Object.assign(saved, item)
        else this.rows(table).push({ ...item })
      }
    }
    // A change that asks for its rows gets them, so the website sees whether there was one to change.
    if (method === 'PATCH' && params.has('select')) return send(200, rows)
    return send(method === 'POST' ? 201 : 204)
  }
}

export interface Website {
  browser: Browser
  open: (backend: Backend, options?: {
    email?: string; hash?: string; language?: string; storage?: Record<string, string>; timezone?: string
  }) => Promise<Page>
  /** Takes the file of a page off the server, as a new deploy does. Returns how to put it back. */
  remove: (chunk: string) => () => void
  close: () => Promise<void>
}

/** From here on the test moves the time. Playwright starts the steady clock at zero again, and for a moment the wall clock too. No
 * browser does that, and an access with an end is refused when a clock runs backwards. So both go on from where they were. */
export async function stopTime(page: Page): Promise<void> {
  const time = await page.evaluate(() => {
    const time = Date.now()
    let wall = Date, steady = performance
    Date.now = () => time
    Object.defineProperties(window, {
      Date: { configurable: true, get: () => wall, set: (next: DateConstructor) => {
        const now = next.now
        wall = Object.assign(next, { now: () => Math.max(time, now()) })
      } },
      performance: { configurable: true, get: () => steady, set: (next: Performance) => {
        const now = next.now, passed = steady.now()
        steady = Object.assign(next, { now: () => now() + passed })
      } },
    })
    return time
  })
  await page.clock.install({ time })
}

export async function startWebsite(): Promise<Website> {
  // All test files share one process, and a Vite dev server in another file leaves it in development mode.
  process.env.NODE_ENV = 'production'
  const outDir = await mkdtemp(join(tmpdir(), 'website-'))
  await build({
    configFile: false, envDir: false, publicDir: false, base: '/', logLevel: 'error',
    plugins: [react(), tailwindcss()],
    define: { 'import.meta.env.VITE_SUPABASE_URL': JSON.stringify(HOST), 'import.meta.env.VITE_SUPABASE_ANON_KEY': '"anon"' },
    build: { outDir, minify: false, reportCompressedSize: false, chunkSizeWarningLimit: 9_999 },
  })
  const server = await preview({ configFile: false, envDir: false, appType: 'mpa', build: { outDir }, preview: { port: 0, host: '127.0.0.1' }, logLevel: 'error' })
  const address = server.httpServer.address()
  if (!address || typeof address !== 'object') throw new Error('The preview server has no address')
  const origin = `http://127.0.0.1:${address.port}`
  const browser = process.env.TEST_BROWSER === 'webkit' ? await webkit.launch() : await launchChrome()
  return {
    browser,
    async open(backend, { email, hash = '/', language = 'en', storage = {}, timezone = 'Europe/Zurich' } = {}) {
      const context = await browser.newContext({ viewport: { width: 390, height: 844 }, timezoneId: timezone, locale: 'en-GB' })
      await context.route(url => url.origin !== origin, async route => {
        if (!route.request().url().startsWith(HOST)) return route.abort()
        // A slow answer may arrive after its page has closed.
        await backend.answer(route).catch(error => { if (!/closed/.test(String(error))) throw error })
      })
      await context.routeWebSocket(url => url.host === new URL(HOST).host, () => {})
      await context.addInitScript(saved => {
        if (localStorage.getItem('test.ready')) return
        for (const [key, value] of Object.entries(saved)) localStorage.setItem(key, value)
        if (saved['apex.selected-persona.v1']) sessionStorage.setItem('apex.entry-granted.v1', '1')
      }, {
        'test.ready': '1', 'apex.intro-language.v1': language, ...storage,
        ...(email && { 'sb-backend-auth-token': JSON.stringify(backend.session(email)), 'apex.selected-persona.v1': 'constantine' }),
      })
      // Only the calendar moves. Playwright's clock also takes over the animation frames, which stalls route changes.
      await context.addInitScript(start => {
        const Real = Date
        const shift = start - Real.now()
        window.Date = class extends Real {
          constructor(...parts: []) { if (parts.length) super(...parts); else super(Real.now() + shift) }
          static now() { return Real.now() + shift }
        } as DateConstructor
      }, Date.parse(NOW))
      // React says only that it recovered (error 520). What was thrown stands behind that, and no `pageerror` shows it.
      await context.addInitScript(() => addEventListener('error', ({ error }) => {
        if (error?.cause) setTimeout(() => { throw new Error(`because of ${error.cause.stack ?? error.cause}`) })
      }))
      const page = await context.newPage()
      await page.goto(`${origin}/#${hash}`)
      return page
    },
    remove(chunk) {
      const file = join(outDir, 'assets', readdirSync(join(outDir, 'assets')).find(name => name.startsWith(`${chunk}-`) && name.endsWith('.js'))!)
      renameSync(file, `${file}.gone`)
      return () => { renameSync(`${file}.gone`, file) }
    },
    async close() {
      await browser.close()
      await server.close()
      await rm(outDir, { recursive: true, force: true })
    },
  }
}
