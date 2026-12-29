import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { readFileSync, readdirSync } from 'node:fs'
import { test } from 'node:test'
import type { Page } from '@playwright/test'
import { launchChrome } from './fixtures/browser.ts'

const audit = 'ios/APEXNative/Tools/audit-translation-coverage.mjs'
const auditSource = readFileSync(audit, 'utf8')
const offeredLanguages = ['en', 'de', 'de-CH', 'it', 'es', 'pt', 'ja', 'ro', 'th']

test('translation coverage reports every offered language against the same source set', () => {
  const result = spawnSync(process.execPath, [audit], { encoding: 'utf8' })

  const corpusCount = result.stdout.match(/^(\d+) distinct user-facing strings in runtime corpus$/m)
  assert.ok(corpusCount, 'coverage output omitted its runtime denominator')
  assert.ok(Number(corpusCount[1]) > 3_000, 'the audit silently discarded most runtime copy')
  for (const language of offeredLanguages) {
    assert.match(
      result.stdout,
      new RegExp(`^\\s+${language.replace('-', '\\-')}: ${corpusCount[1]}/${corpusCount[1]} translated \\(100\\.0%\\)$`, 'm'),
      `coverage output omitted ${language}`,
    )
  }
  assert.equal(result.status, 0, result.stderr || result.stdout)
})

test('the runtime audit uses the sourced exercise policy as its only exercise allowlist', () => {
  const result = spawnSync(process.execPath, [audit, '--json'], { encoding: 'utf8' })
  const report = JSON.parse(result.stdout)

  assert.equal(report.excludedExerciseCount, 550)
  assert.ok(report.corpusCount > report.sourceLiteralCount)
  assert.deepEqual(report.gaps, [])
  assert.equal(result.status, 0)
})

test('translation coverage excludes storage identifiers, debug fixtures and translated values', () => {
  const result = spawnSync(process.execPath, [audit, '--list'], { encoding: 'utf8' })

  assert.doesNotMatch(result.stdout, /B72E51D1-5D0B-4585-B361-9AF511F98964/)
  assert.doesNotMatch(result.stdout, /UI fixture: server rejected this write/)
  assert.doesNotMatch(result.stdout, /"Alege limba"/)
  assert.doesNotMatch(result.stdout, /"yyyy-MM-dd HH:mm"/)
  assert.doesNotMatch(result.stdout, /FoodRegion\.swift\s+"AUT"/)
  assert.doesNotMatch(result.stdout, /APEX_MANUAL_V1/)
  assert.doesNotMatch(result.stdout, /__APEX_AUTOMATIC_TITLE__/)
  assert.doesNotMatch(result.stdout, /safeName\)\.gpx/)
  assert.doesNotMatch(result.stdout, /photo\.note\)/)
  assert.doesNotMatch(result.stdout, /lowercased\(with:/)
  assert.doesNotMatch(result.stdout, /\)\) kcal/)
  assert.doesNotMatch(result.stdout, /OrbitGPXService\.swift\s+" \.gpx"/)
  assert.doesNotMatch(result.stdout, /MuscleMap\.(?:facing|spin|xray)\(/)
  assert.doesNotMatch(result.stdout, /\(\^\|\[\^a-z\]\)/)
  assert.doesNotMatch(result.stdout, /<trkpt\s/)
  assert.doesNotMatch(result.stdout, /PortalHomeView\.swift\s+" ,/)
  assert.doesNotMatch(result.stdout, /FoodHydration\.swift\s+"(?:VITC|FASAT|CHOAVL)"/)
  assert.doesNotMatch(result.stdout, /FoodHydration\.swift\s+"mg α-TE"/)
})

test('translation coverage preserves the canonical alpha-tocopherol unit verbatim', () => {
  assert.match(auditSource, /'mg α-TE'/)
})

const brazilian = /\b(?:usuári[oa]s?|aplicativos?|telas?|salvar|salvando|planejamento|planejad[oa]s?|equipes?|sucos?|gerenciar|compartilh(?:ar|ad[oa]s?|ável)|carboidratos?|controle|registros?|treinamentos?)\b/i

test('the Portuguese table consistently uses the documented pt-PT market vocabulary', () => {
  const table = readFileSync(
    'ios/APEXNative/APEX/Resources/pt.lproj/Localizable.strings',
    'utf8',
  )
  const values = table
    .split('\n')
    .filter((line) => line.includes(' = '))
    .map((line) => line.slice(line.indexOf(' = ') + 3))
    .join('\n')

  assert.doesNotMatch(values, brazilian)
})

const native = 'ios/APEXNative'
const watchLanguages = offeredLanguages.filter((language) => language !== 'en')

type Catalogue = Record<string, Record<string, string>>

function catalogue(path: string): Catalogue {
  const { strings } = JSON.parse(readFileSync(`${native}/${path}`, 'utf8'))
  return Object.fromEntries(Object.entries<any>(strings).map(([key, entry]) => [key, Object.fromEntries(
    Object.entries<any>(entry.localizations).map(([language, value]) => [
      language,
      value.stringUnit?.value ?? value.variations.plural.other.stringUnit.value,
    ]),
  )]))
}

/** A Swift interpolation, with the brackets of its own calls up to five deep. */
const value = String.raw`\\` + Array.from({ length: 5 }).reduce<string>(
  (inner) => String.raw`\((?:[^()]|${inner})*\)`, String.raw`\([^()]*\)`,
)

/** "Add \(amount) milliliters" and "Add %lld milliliters" are one text; `{}` stands for the value. */
const shape = (text: string) => text
  .replace(new RegExp(`${value}|%(?:\\d\\$)?(?:lld|@)`, 'g'), '{}')
  .replace(/%%/g, '%')

const slots = (text: string) => [...text.matchAll(/%(?:\d\$)?(lld|@)/g)].map((match) => match[1]).sort().join()

test('every text on the Watch and its watch face is translated into every offered language', () => {
  const tables: Record<string, Catalogue> = Object.fromEntries(
    ['Localizable', 'WatchAmount', 'WatchMeals', 'WatchSupplements']
      .map((name) => [name, catalogue(`APEXWatch/${name}.xcstrings`)]),
  )
  const sources = ['APEXWatch', 'APEXWatchWidgets'].flatMap((folder) =>
    readdirSync(`${native}/${folder}`).filter((name) => name.endsWith('.swift')).map((name) => `${native}/${folder}/${name}`))
  const shown = new RegExp(
    String.raw`(?:\b(?:Text|Label|Button|Toggle|Picker|TextField|DatePicker|Section|ContentUnavailableView|IntentDescription)\(\s*`
    + String.raw`|\.(?:navigationTitle|confirmationDialog|accessibilityLabel|accessibilityHint|description)\(\s*`
    + String.raw`|localized: |\btitle: |DisplayRepresentation \{ |\.(?:percent|liters|gallons|progress): )`
    + String.raw`"((?:${value}|\\.|[^"\\])*)"([^\n]*)`,
    'g',
  )
  const missing: string[] = []
  let count = 0
  for (const path of sources) {
    for (const [, text, rest] of readFileSync(path, 'utf8').matchAll(shown)) {
      const words = shape(text).replace(/FITR MAX Watch|\bmL\b|\bL\b|\{\}/g, '')
      if (!/[A-Za-z]{2}/.test(words)) continue
      const named = rest.match(/(?:table|tableName): "(\w+)"/)?.[1]
      const candidates = named ? [tables[named]] : Object.values(tables)
      const entry = candidates.flatMap((table) => Object.entries(table)).find(([key]) => shape(key) === shape(text))
      count += 1
      for (const language of watchLanguages) {
        if (!entry?.[1][language]) missing.push(`${language}: ${text}`)
      }
    }
  }
  assert.ok(count > 100, `only ${count} texts were found`)
  assert.deepEqual(missing, [])
  for (const table of Object.values(tables)) {
    for (const [key, values] of Object.entries(table)) {
      for (const value of Object.values(values)) assert.equal(slots(value), slots(key), `${key} -> ${value}`)
    }
  }
})

test('every text of the iPhone widgets is translated into every offered language', () => {
  const texts = catalogue('APEXWidgets/Localizable.xcstrings')
  const shown = ['APEXWidgets', 'DayFaces', 'WorkoutFaces']
    .flatMap((name) => [...readFileSync(`${native}/APEXWidgets/${name}.swift`, 'utf8')
      .matchAll(/(?:Text|Label|Button|configurationDisplayName|description|accessibilityLabel|accessibilityValue)\("((?:\\.|[^"\\])*)"/g)])
    .map(([, text]) => text)
    // Everything else comes from the app, ready in its language.
    .filter((text) => /[A-Za-z]{2}/.test(shape(text).replace(/\{\}/g, '')))
  assert.ok(shown.length >= 5, `only ${shown.length} texts were found`)
  assert.deepEqual([...new Set(shown)].sort(), Object.keys(texts).sort())
  for (const [key, values] of Object.entries(texts)) assert.deepEqual(Object.keys(values).sort(), [...watchLanguages].sort(), key)
})

test('every permission question is translated into every offered language', () => {
  for (const [plist, translations] of [
    ['APEX/Info.plist', 'APEX/Resources/InfoPlist.xcstrings'],
    ['APEXWatch/Info.plist', 'APEXWatch/InfoPlist.xcstrings'],
    ['APEXWatchWidgets/Info.plist', 'APEXWatchWidgets/InfoPlist.xcstrings'],
  ]) {
    const asked = [...readFileSync(`${native}/${plist}`, 'utf8').matchAll(/<key>(NS\w+UsageDescription)<\/key>\s*<string>([^<]+)<\/string>/g)]
    const texts = catalogue(translations)
    assert.ok(asked.length > 0)
    assert.deepEqual(Object.keys(texts).sort(), asked.map(([, key]) => key).sort())
    for (const [, key, english] of asked) {
      assert.deepEqual(Object.keys(texts[key]).sort(), [...offeredLanguages].sort(), `${plist} ${key}`)
      // Without an English entry Xcode ships the name of the key as the English question.
      assert.equal(texts[key].en, english, `${plist} ${key}`)
    }
  }
})

test('every phrase for Siri is spoken in every offered language with the name of the app', () => {
  const provider = readFileSync(`${native}/APEX/App/StepIntents.swift`, 'utf8')
  const phrases = [...provider.matchAll(/phrases: \[([^\]]*)\]/g)].flatMap(([, list]) =>
    [...list.matchAll(/"((?:[^"\\]|\\.)*)"/g)].map(([, phrase]) =>
      phrase.replace('\\(.applicationName)', '${applicationName}').replace(/\\\(\\\.\$(\w+)\)/g, '${$1}')))
  const texts = catalogue('APEX/Resources/AppShortcuts.xcstrings')
  const fields = (text: string) => [...text.matchAll(/\$\{(\w+)\}/g)].map(([, name]) => name).sort().join()
  assert.ok(phrases.length > 10)
  assert.deepEqual(Object.keys(texts).sort(), phrases.toSorted())
  for (const phrase of phrases) {
    assert.equal(texts[phrase].en, phrase)
    assert.deepEqual(Object.keys(texts[phrase]).sort(), [...offeredLanguages].sort(), phrase)
    // Without the app's name Siri never offers the phrase, and a lost field is read out as it stands.
    assert.match(fields(phrase), /^applicationName(,meal)?$/)
    for (const [language, text] of Object.entries(texts[phrase])) {
      assert.equal(fields(text), fields(phrase), `${language}: ${text}`)
      if (language !== 'en') assert.notEqual(text, phrase, `${language}: ${text}`)
    }
  }
  for (const language of offeredLanguages) {
    const spoken = Object.values(texts).map((entry) => entry[language])
    assert.equal(new Set(spoken).size, spoken.length, `${language} says two phrases alike`)
  }
  assert.doesNotMatch(Object.values(texts).map((entry) => entry['de-CH']).join(), /ß/)
  assert.doesNotMatch(Object.values(texts).map((entry) => entry.pt).join(), brazilian)
})

test('the muscle map shows no English words while it loads', async () => {
  const folder = `${native}/APEX/Resources/MuscleMap`
  const browser = await launchChrome()
  try {
    const page: Page = await browser.newPage()
    const steps = new Set<string>()
    await page.exposeFunction('step', (text: string) => { steps.add(text) })
    await page.route('**/*', route => route.fulfill({ path: `${folder}/${new URL(route.request().url()).pathname.slice(1)}` }))
    await page.addInitScript(() => {
      const report = () => (window as unknown as { step: (text: string) => void }).step(document.body?.innerText.trim() ?? '')
      new MutationObserver(report).observe(document, { subtree: true, childList: true, characterData: true })
    })
    await page.goto('https://musclemap.test/musclemap.html?labels=0&controls=0&interactive=0')
    await page.waitForFunction(() => 'MuscleMap' in window)
    assert.deepEqual([...steps], [''])
  } finally {
    await browser.close()
  }
})
