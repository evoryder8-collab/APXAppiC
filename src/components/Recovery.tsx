import { Component, useState, type ReactNode } from 'react'
import { translateInterfaceText, useLanguage } from '../lib/i18n'
import { useStore } from '../store/AppStore'
import { GlassCard } from './ui'

const RELOADED_BUILD = 'apex.reloaded-build.v1'
let filesMissing = false
window.addEventListener('vite:preloadError', () => { filesMissing = true })

async function reloadIfReachable(): Promise<boolean> {
  const reachable = await fetch(window.location.pathname, { cache: 'no-store', signal: AbortSignal.timeout(10_000) }).then((response) => response.ok, () => false)
  if (!reachable) return false
  // WebKit keeps a failed preload in memory across a reload. Asking for the file again replaces it.
  const preloads = document.querySelectorAll<HTMLLinkElement>('link[rel="modulepreload"]')
  await Promise.allSettled([...preloads].map((link) => fetch(link.href, { cache: 'reload', signal: AbortSignal.timeout(10_000) })))
  window.location.reload()
  return true
}

/** A deploy removes the files an open tab still points to. Reload once per build, so a file that never comes back cannot loop. */
async function reloadForNewBuild(): Promise<void> {
  try {
    if (sessionStorage.getItem(RELOADED_BUILD) === import.meta.url) return
    sessionStorage.setItem(RELOADED_BUILD, import.meta.url)
    if (!await reloadIfReachable()) sessionStorage.removeItem(RELOADED_BUILD)
  } catch { /* Without session storage nothing would stop a loop, so the button is the only way. */ }
}

function Notice({ title, body, children }: { title: string; body: string; children?: ReactNode }) {
  const { language } = useLanguage()
  const t = (value: string): string => translateInterfaceText(value, language)
  const [checking, setChecking] = useState(false)
  const [offline, setOffline] = useState(false)
  const reload = async (): Promise<void> => {
    setChecking(true)
    if (await reloadIfReachable()) return
    setOffline(true)
    setChecking(false)
  }
  return (
    <div className="flex min-h-[55dvh] items-center justify-center">
      <GlassCard className="w-full max-w-md p-6 sm:p-8">
        <h1 className="font-display text-2xl leading-tight font-black text-ink">{t(title)}</h1>
        <p role="status" className="mt-3 text-sm leading-relaxed font-medium text-ink-soft">
          {t(offline ? 'Still no connection. Try again when you are online.' : body)}
        </p>
        <div className="mt-6 grid gap-3">
          <button type="button" disabled={checking} onClick={() => void reload()} className="rounded-2xl bg-emerald-600 px-5 py-3.5 text-sm font-black text-white shadow-sm disabled:opacity-55">
            {t('Reload FITR MAX')}
          </button>
          {children}
        </div>
      </GlassCard>
    </div>
  )
}

/** Shows a readable page instead of an empty one. A new `route` tries again; with a `fallback` only that part disappears. */
export class ErrorBoundary extends Component<
  { children: ReactNode; route?: string; fallback?: ReactNode; onError?: () => void }, { failed: boolean }
> {
  state = { failed: false }

  static getDerivedStateFromError() { return { failed: true } }

  componentDidCatch() {
    this.props.onError?.()
    if (filesMissing && this.props.fallback === undefined) void reloadForNewBuild()
  }

  componentDidUpdate(previous: { route?: string }) {
    if (this.state.failed && previous.route !== this.props.route) this.setState({ failed: false })
  }

  render() {
    if (!this.state.failed) return this.props.children
    if (this.props.fallback !== undefined) return this.props.fallback
    return (
      <main className="px-4 pt-24">
        <Notice title="This page could not open" body="Check your connection, then reload. Everything you saved is safe." />
      </main>
    )
  }
}

/** The website cannot create a profile; only the iPhone setup can. */
export function SetupNotice() {
  const { signOut } = useStore()
  const { language } = useLanguage()
  return (
    <Notice
      title="Finish your setup on the iPhone"
      body="This account is not set up yet. Open FITR MAX on your iPhone, sign in with the same account and complete the setup. Then reload this page."
    >
      <button type="button" onClick={() => void signOut()} className="rounded-2xl border border-slate-300/80 bg-white/65 px-5 py-3.5 text-sm font-black text-ink">
        {translateInterfaceText('Sign out', language)}
      </button>
    </Notice>
  )
}
