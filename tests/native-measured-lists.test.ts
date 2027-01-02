import assert from 'node:assert/strict'
import { readdirSync, readFileSync } from 'node:fs'
import test from 'node:test'

const root = new URL('../ios/APEXNative/', import.meta.url)

/** From an opening brace to the one that closes it. */
function block(text: string, open: number) {
  let end = open + 1
  for (let depth = 1; depth && end < text.length; end++) depth += text[end] === '{' ? 1 : text[end] === '}' ? -1 : 0
  return text.slice(open, end)
}

/** What iOS builds when it opens, never while something is measured. */
const LATER = /(\.(sheet|fullScreenCover|popover|contextMenu|confirmationDialog|alert)|\b(Picker|Menu|NavigationLink))\b[^{\n]*\{/
function drawn(text: string): string {
  const at = text.match(LATER)
  if (!at) return text
  const open = at.index! + at[0].length - 1
  return text.slice(0, at.index) + drawn(text.slice(open + block(text, open).length))
}

// `ForEach(ready:)` says why: an ordinary list in there stopped the app when a page was measured while it still moved.
test('a list that ViewThatFits measures is made before, also inside the views it is built of', () => {
  const found: string[] = []
  for (const folder of ['APEX', 'APEXWatch']) {
    const files = (readdirSync(new URL(folder, root), { recursive: true }) as string[]).filter((file) => file.endsWith('.swift'))
      .map((file) => ({ file, text: readFileSync(new URL(`${folder}/${file}`, root), 'utf8') }))
    const types = new Map<string, string>(), places: { from: number; file: string; type: string; text: string }[] = []
    for (const { file, text } of files) for (const match of text.matchAll(/\b(?:struct|class|extension) (\w+)[^\n{]*\{/g)) {
      const from = match.index + match[0].length - 1, type = block(text, from)
      types.set(match[1], (types.get(match[1]) ?? '') + type)
      places.push({ from, file, type: match[1], text: type })
    }
    /** The lists of this piece, of the members it names and of the views it is built of. */
    const lists = (piece: string, type: string, seen: Set<string>): string[] => {
      const text = drawn(piece), own = [...text.matchAll(/\bForEach\((?!ready:)[^\n]{0,60}/g)].map(([list]) => `${type}: ${list}`)
      const look = (name: string, inside: string, next: string, as: RegExp) => {
        if (seen.has(`${next}.${name}`)) return []
        seen.add(`${next}.${name}`)
        return [...inside.matchAll(as)].flatMap((match) => lists(block(inside, match.index + match[0].length - 1), next, seen))
      }
      const members = [...new Set([...text.matchAll(/(?<![.\w"])([a-z]\w+)\b/g)].map(([, name]) => name))].filter((name) => name !== 'body')
        .flatMap((name) => look(name, types.get(type) ?? '', type, new RegExp(`\\b(?:var|func) ${name}\\b[^\\n{]*some View[^\\n{]*\\{`, 'g')))
      const views = [...new Set([...text.matchAll(/\b([A-Z]\w+)\s*[({]/g)].map(([, name]) => name))].filter((name) => types.has(name))
        .flatMap((name) => look('body', types.get(name)!, name, /\b(?:var body: some View|func body\(content: Content\) -> some View) \{/g))
      return [...own, ...members, ...views]
    }
    for (const { file, text } of files) for (const match of text.matchAll(/ViewThatFits(\([^)]*\))?\s*\{/g)) {
      const around = places.findLast((each) => each.file === file && each.from < match.index && match.index < each.from + each.text.length)
      for (const list of lists(block(text, match.index + match[0].length - 1), around?.type ?? '', new Set())) found.push(`${file} > ${list}`)
    }
  }
  assert.deepEqual([...new Set(found)], [])
})
