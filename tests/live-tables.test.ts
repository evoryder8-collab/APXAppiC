import assert from 'node:assert/strict'
import { readdirSync, readFileSync } from 'node:fs'
import { test } from 'node:test'

const root = new URL('../', import.meta.url)
const migrations = new URL('supabase/migrations/', root)
const sql = readdirSync(migrations).filter((file) => file.endsWith('.sql')).map((file) =>
  readFileSync(new URL(file, migrations), 'utf8').replace(/--.*$/gm, ''))

/** What the migrations publish, by name or in a loop over a list of names. */
const published = new Set(sql.flatMap((text) => [
  ...[...text.matchAll(/alter publication supabase_realtime add table (?:only )?(?:public\.)?(\w+)/gi)].map(([, table]) => table),
  ...(text.match(/do \$\$[\s\S]*?end \$\$/gi) ?? []).filter((block) => /add table (?:public\.)?%I/i.test(block))
    .flatMap((block) => [...block.matchAll(/'(\w+)'/g)].map(([, table]) => table)),
]))

test('the iPhone listens only to tables the server publishes', () => {
  const swift = readFileSync(new URL('ios/APEXNative/APEX/Core/Networking/LiveUpdates.swift', root), 'utf8')
  const list = /enum LiveTable: String[^{]*\{([\s\S]*?)\n\}/.exec(swift)?.[1] ?? ''
  const tables = [...list.matchAll(/^ +case (.+)$/gm)].flatMap(([, line]) => line.split(', ')).map((name) => /"(\w+)"/.exec(name)?.[1] ?? name)
  assert.ok(tables.length > 25 && tables.includes('meal_plans') && tables.includes('meals'), tables.join())
  assert.deepEqual(tables.filter((table) => !published.has(table)), [], 'Nobody will ever hear of a change to these. Publish them in a migration, or do not list them.')
})

test('the iPhone hears when its channel or its connection ends, and shows no spinner for what it reads by itself', () => {
  const swift = (path: string) => readFileSync(new URL(`ios/APEXNative/APEX/${path}`, root), 'utf8')
  const start = /func startRealtime\([\s\S]*?\n {4}\}\n/.exec(swift('Core/Networking/SupabaseService.swift'))?.[0] ?? ''
  // The library closes the connection for some codes and leaves the channel as "subscribed", so one of the two is not enough.
  assert.match(start, /channel\.onStatusChange \{ if \$0 == \.unsubscribed \{ onSignal\(\.ended\) \} \}/)
  assert.match(start, /realtimeV2\.onStatusChange \{ if \$0 == \.disconnected \{ onSignal\(\.ended\) \} \}/)
  assert.match(swift('Features/Portal/PortalHomeView.swift'), /if session\.isRefreshing, !session\.isReadingLive \{\s+ProgressView/)
})

test('the old iPhone builds stay deaf', () => {
  // Builds 402 to 484 ask for these by name and are refused as a whole. The migration of 31 December 2026 says why that must stay.
  for (const table of ['orbit_shoes', 'orbit_segments', 'orbit_posters', 'orbit_inductions']) assert.ok(!published.has(table), table)
  assert.doesNotMatch(sql.join('\n'), /publication supabase_realtime\b[^;]*\b(?:for all tables|tables in schema|set table)/i)
})
