// Builds an empty database from this repository: every migration in order, plus the objects that were made in
// the Supabase dashboard and never got a migration. See supabase/baseline/README.md.
// Run: DATABASE_URL=postgres://... node tools/rebuild-database.mjs
import { execFileSync } from 'node:child_process'
import { readdirSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const supabase = fileURLToPath(new URL('../supabase/', import.meta.url))
const seed = '015_movement_library_seed.sql'
/** Never applied to the live project. It would refuse meals that installed builds send, see supabase/baseline/README.md. */
const neverApplied = '049_nutrient_evidence_unit_hardening.sql'

/** The seed was generated again after 016 to 019 had been applied, so it needs their columns first. */
export function rebuildOrder() {
  const files = readdirSync(join(supabase, 'migrations')).filter((name) => name.endsWith('.sql') && name !== seed && name !== neverApplied).sort()
  files.splice(files.indexOf('019_session_mode.sql') + 1, 0, '../baseline/dashboard-objects.sql', seed)
  return files.map((name) => join(supabase, 'migrations', name))
}

/** Each file runs in one transaction, so a file that fails leaves nothing behind. */
export function applyFiles(connection, files, options = {}) {
  for (const file of files) {
    execFileSync('psql', [...connection, '-X', '-q', '-1', '-v', 'ON_ERROR_STOP=1', '-f', file], { stdio: 'pipe', ...options })
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const url = process.env.DATABASE_URL
  if (!url) throw new Error('Set DATABASE_URL to an empty Supabase database.')
  const tables = execFileSync('psql', [url, '-X', '-Atc', "select count(*) from pg_tables where schemaname = 'public'"], { encoding: 'utf8' })
  if (tables.trim() !== '0') throw new Error('This database already holds tables. Rebuild only into an empty one.')
  applyFiles([url], rebuildOrder(), { stdio: 'inherit' })
}
