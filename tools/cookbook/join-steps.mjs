// Joins tools/cookbook/steps/<kitchen>.json into shared/cookbook/steps.json and writes what follows from the
// steps, `needs` and `raw`, into shared/cookbook/dishes.json. Run: node tools/cookbook/join-steps.mjs
import { readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

const root = new URL('../../', import.meta.url)
const read = (path) => JSON.parse(readFileSync(new URL(path, root), 'utf8'))

/** Files called raw-*.json list the dishes meant to be eaten raw, the others are kitchens. */
export function readSteps() {
  const names = readdirSync(new URL('tools/cookbook/steps/', root)).filter((name) => name.endsWith('.json')).sort()
  const files = names.map((name) => [name.slice(0, -5), read(`tools/cookbook/steps/${name}`)])
  return {
    kitchens: Object.fromEntries(files.filter(([name]) => !name.startsWith('raw-'))),
    raw: files.filter(([name]) => name.startsWith('raw-')).flatMap(([, ids]) => ids),
  }
}

export function joinSteps(dishes, actions, kitchens, raw) {
  for (const [kitchen, steps] of Object.entries(kitchens)) {
    for (const id of Object.keys(steps)) {
      if (!dishes.some((dish) => dish.id === id && dish.kitchen === kitchen)) throw new Error(`${kitchen}.json: no dish ${id}`)
    }
  }
  const steps = {}
  const joined = dishes.map(({ needs: _needs, raw: _raw, ...dish }) => {
    const own = kitchens[dish.kitchen]?.[dish.id]
    if (own) steps[dish.id] = own
    const needs = [...new Set((own ?? []).flatMap(([action]) => {
      if (!actions[action]) throw new Error(`${dish.id}: no action ${action}`)
      return actions[action].needs ?? []
    }))].sort()
    return { ...dish, ...(needs.length ? { needs } : {}), ...(raw.includes(dish.id) ? { raw: true } : {}) }
  })
  return { steps, dishes: joined }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { kitchens, raw } = readSteps()
  const { steps, dishes } = joinSteps(read('shared/cookbook/dishes.json'), read('shared/cookbook/actions.json'), kitchens, raw)
  const lines = (list) => list.join(',\n')
  writeFileSync(new URL('shared/cookbook/dishes.json', root), `[\n${lines(dishes.map((dish) => JSON.stringify(dish)))}\n]\n`)
  writeFileSync(new URL('shared/cookbook/steps.json', root),
    `{\n${lines(Object.entries(steps).map(([id, list]) => `${JSON.stringify(id)}:${JSON.stringify(list)}`))}\n}\n`)
  const missing = dishes.filter((dish) => !steps[dish.id]).length
  console.log(`${Object.keys(steps).length} dishes with steps, ${missing} without`)
}
