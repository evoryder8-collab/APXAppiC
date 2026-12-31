import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'

// What no simulator shows: which of two devices rings, a dark screen, a Focus. The rules are in docs/COOK-ALONG.md.
const read = (path: string) => readFileSync(`ios/APEXNative/${path}`, 'utf8')
// `assert.match` prints the whole file when it fails, and the reporter hangs on it.
const says = (source: string, what: RegExp) => assert.ok(what.test(source), String(what))
const between = (source: string, from: string, to: string) => source.slice(source.indexOf(from), source.indexOf(to, source.indexOf(from) + from.length))

test('the Watch rings by itself for every call it knows, because a dead phone cannot tell it to', () => {
  const store = read('APEXWatch/WatchCookStore.swift')
  says(store, /await Self\.set\(state\.rings\(after: now\)/)
  says(between(store, 'func ring(', '\n    }'), /guard !isCovered, rung\.insert/)
  // Asked as soon as something is on, or the first call of a dead phone finds the Watch without permission.
  says(between(store, 'func askToRing(', '\n    }'), /guard !state\.calls\.isEmpty else/)
})

test('a call on the Watch closes the sheet, and over another screen it brings its words along', () => {
  const view = read('APEXWatch/WatchHydrationView.swift')
  says(between(view, 'func followStove(', '\n    }'), /showsCustomAmount = false\s+page = \.cook/)
  says(view, /\.onAppear \{\s+cook\.isCovered = false/)
  says(view, /\.onDisappear \{ cook\.isCovered = true \}/)
  says(read('APEXWatch/WatchCookStore.swift'), /applicationState == \.active, !isCovered else \{ return \[\.banner, \.list, \.sound\] \}/)
})

test('a notification of the stove asks to pass a Focus, and the page says how', () => {
  for (const path of ['APEX/Core/Engine/CookCalls.swift', 'APEXWatch/WatchCookStore.swift']) says(read(path), /interruptionLevel = \.timeSensitive/)
  says(read('APEX/Core/Engine/CookCalls.swift'), /case silent = "[^"]*a Focus such as Do Not Disturb/)
})

test('after "Let\'s eat" the screen may go dark again', () => {
  const page = read('APEX/Features/CookAlong/CookAlong.swift')
  says(page.slice(page.indexOf('ending = .eaten(line')), /^[^\n]*\n[^\n]*\n\s+UIApplication\.shared\.isIdleTimerDisabled = stove\.cooking != nil/)
})
