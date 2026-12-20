import { existsSync } from 'node:fs'
import { chromium } from '@playwright/test'

// The Pages runner has Chrome but does not install Playwright browsers.
export function launchChrome() {
  return chromium.launch({ channel: existsSync(chromium.executablePath()) ? 'chromium' : 'chrome' })
}
