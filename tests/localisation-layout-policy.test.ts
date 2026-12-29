import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { globSync } from 'node:fs'
import { test } from 'node:test'

const swiftFiles = globSync('ios/APEXNative/{APEX,APEXWidgets}/**/*.swift')
test('localized layout never defeats Dynamic Type by scaling text down', () => {
  for (const path of swiftFiles) {
    const source = readFileSync(path, 'utf8').replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*/g, '')
    for (const match of source.matchAll(/\.minimumScaleFactor\s*\(/g)) {
      // Only a FITR MAX wordmark, optionally inside its shimmer mask, may shrink.
      assert.match(source.slice(0, match.index), /Text\(verbatim: (?:AppBrand\.name|"FITR MAX")\)(?:\s*\.(?:font\(APEXFont\.display\(\d+\)\)|tracking\(\d+\)|lineLimit\(1\)))*\s*$/, path)
    }
  }
})

test('no page uses the two keyboard parts of iOS that lose a field or a number', () => {
  for (const path of swiftFiles) {
    const source = readFileSync(path, 'utf8').replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*/g, '')
    assert.doesNotMatch(source, /placement: \.keyboard/, `${path}: iOS counts this bar again under the next keyboard. Use HideKeyboardButton.`)
    assert.doesNotMatch(source, /TextField\([^{}]*?value:[^{}]*?format:/, `${path}: this field brings a deleted digit back. Use TypedNumberField.`)
  }
})

test('a box that takes a tap for its field holds no button, because it also took taps meant for the button', () => {
  const depth = (line: string) => line.length - line.trimStart().length
  for (const path of swiftFiles) {
    const lines = readFileSync(path, 'utf8').split('\n')
    lines.forEach((line, end) => {
      if (!/\.(tapFocusesField\(\)|onTapGesture)/.test(line) || line.includes('func ')) return
      // Climb from the modifier to the first line of the view it stands on.
      let start = end
      while (start > 0 && (!lines[start].trim() || depth(lines[start]) > depth(line) || /^[.})/]/.test(lines[start].trim()))) start -= 1
      assert.doesNotMatch(lines.slice(start, end + 1).join('\n'), /\bButton\b|[hH]ideKeyboard/, `${path}:${end + 1}`)
    })
  }
})

test('hard-width controls use authored compact labels and preserve Thai height', () => {
  const localization = readFileSync(
    'ios/APEXNative/APEX/Core/DesignSystem/APEXLocalization.swift',
    'utf8',
  )
  const modeSelector = readFileSync(
    'ios/APEXNative/APEX/Features/Portal/PortalUIMode.swift',
    'utf8',
  )

  assert.match(localization, /func shortText\(_ \w+: String\) -> String/)
  assert.match(modeSelector, /language\.shortText\(mode == \.simple/)
  assert.match(modeSelector, /fixedSize\(horizontal: false, vertical: true\)/)
  assert.match(modeSelector, /frame\(minHeight:/)
})
