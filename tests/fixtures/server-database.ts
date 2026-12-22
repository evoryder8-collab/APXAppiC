import { execFileSync, spawnSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { applyFiles, rebuildOrder } from '../../tools/rebuild-database.mjs'

// On macOS the server refuses to start when the shell sets no locale, as app-launched shells do.
const env = { ...process.env, LC_ALL: 'C' }

export const postgresAvailable = ['initdb', 'pg_ctl', 'psql']
  .every((tool) => spawnSync(tool, ['--version'], { stdio: 'ignore' }).status === 0)

/** A throwaway Postgres that holds the platform stub and everything `supabase/` builds. */
export function startServerDatabase(files: string[] = rebuildOrder()) {
  const root = mkdtempSync(join(tmpdir(), 'fitr-db-'))
  const data = join(root, 'data')
  const socket = join(root, 's')
  mkdirSync(socket)
  const connection = (user: string, database = 'fitr') => ['-h', socket, '-U', user, '-d', database]
  const psql = (args: string[], input?: string) =>
    execFileSync('psql', [...args, '-X', '-q', '-v', 'ON_ERROR_STOP=1'], { input, encoding: 'utf8', stdio: 'pipe', env, maxBuffer: 1 << 28 }).trim()
  const stop = () => {
    spawnSync('pg_ctl', ['-D', data, '-m', 'immediate', '-w', 'stop'], { stdio: 'pipe', env })
    rmSync(root, { recursive: true, force: true })
  }
  const apply = (paths: string[]) => applyFiles(connection('postgres'), paths, { env })
  try {
    execFileSync('initdb', ['-D', data, '--auth=trust', '--no-locale', '--encoding=UTF8', '--username=root'], { stdio: 'pipe', env })
    execFileSync('pg_ctl', [
      '-D', data, '-l', join(root, 'postgres.log'), '-w',
      '-o', `-F -k ${socket} -c listen_addresses='' -c wal_level=logical -c max_connections=200`, 'start',
    ], { stdio: 'pipe', env })
    psql([...connection('root', 'postgres'), '-c', 'create database fitr'])
    psql([...connection('root'), '-f', fileURLToPath(new URL('./supabase-platform.sql', import.meta.url))])
    apply(files)
  } catch (error) {
    stop()
    throw error
  }
  return {
    connection,
    apply,
    stop,
    /** Runs as the owner of the database, the way a migration does. */
    sql: (statement: string) => psql([...connection('postgres'), '-At'], statement),
    /** Runs as a signed-in person in one transaction, the way the API does. The change stays. */
    as: (userId: string, statement: string, email = '') => psql([...connection('postgres'), '-At', '-1'],
      `select set_config('request.jwt.claims', '${JSON.stringify({ sub: userId, role: 'authenticated', email })}', true) \\g /dev/null
       set local role authenticated;
       ${statement}`),
  }
}
