// Which dishes keep in boxes: `node tools/cookbook/keeping.mjs` counts them per kitchen and stop,
// `node tools/cookbook/keeping.mjs strange` lists the 40 decisions that most deserve a second look.
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

const read = name => JSON.parse(readFileSync(new URL(`../../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
export const book = { foods: read('foods'), dishes: read('dishes'), steps: read('steps'), actions: read('actions'), keeping: read('keeping') }

/** The strictest food decides. What is fresh never goes into the box and does not count. */
export function keeps(dish, { foods, dishes } = book.keeping) {
  const own = dishes[dish.id]
  if (!own) return
  const fresh = dish.foods.map(([food]) => food).filter(food => foods[food]?.fresh || own.fresh?.includes(food))
  const boxed = dish.foods.map(([food]) => foods[food]).filter((food, at) => food && !fresh.includes(dish.foods[at][0]))
  return {
    fresh,
    days: Math.min(2, own.days ?? 2, ...boxed.map(food => food.days)),
    freezes: own.freezes !== false && boxed.every(food => food.freezes),
    why: [...new Set([...boxed.map(food => food.why), ...(own.why ? [own.why] : [])])],
  }
}

function counts() {
  const kitchens = [...new Set(book.dishes.map(dish => dish.kitchen))]
  console.log(`${'kitchen'.padEnd(17)}stop 0   1   2   3   mains  frozen  breakfasts`)
  for (const kitchen of kitchens) {
    const kept = book.dishes.filter(dish => dish.kitchen === kitchen && keeps(dish))
    const mains = kept.filter(dish => dish.meal !== 'breakfast')
    const stops = [0, 1, 2, 3].map(stop => String(mains.filter(dish => dish.stop === stop).length).padStart(4)).join('')
    console.log(`${kitchen.padEnd(18)} ${stops}  ${String(mains.length).padStart(5)}  ${String(mains.filter(dish => keeps(dish).freezes).length).padStart(6)}  ${String(kept.length - mains.length).padStart(10)}`)
  }
}

function strange() {
  const names = read('names/en').dishes
  const inPot = dish => dish.foods.map(([food]) => food).filter(food => !keeps(dish)?.fresh.includes(food))
  const pot = dish => Math.max(0, ...book.steps[dish.id].filter(([action]) => ['simmer', 'add_simmer', 'fall_apart', 'boil'].includes(action)).map(([, , minutes]) => minutes ?? 0))
  const kinds = {
    'simmers long and is not in': [dish => !keeps(dish) && pot(dish) >= 40, pot],
    'holds fish': [dish => keeps(dish) && inPot(dish).some(food => book.foods[food].tags.some(tag => ['fish', 'crustacean', 'mollusc'].includes(tag)) && book.foods[food].kind === 'protein'), dish => -pot(dish)],
    'holds cream, yoghurt or cheese in the pot': [dish => keeps(dish)?.freezes && inPot(dish).some(food => /cream|^yog|^greek|quark|coconut_milk|feta/.test(food)), dish => -pot(dish)],
    'one day in the fridge': [dish => keeps(dish)?.days === 1, dish => keeps(dish).fresh.length],
  }
  for (const [kind, [fits, weight]] of Object.entries(kinds)) {
    const found = book.dishes.filter(fits).sort((a, b) => weight(b) - weight(a))
    console.log(`\n${kind} (${found.length})`)
    for (const dish of found.slice(0, 10)) {
      const kept = keeps(dish)
      console.log(`  ${dish.id} ${names[dish.id]} | ${kept ? `${kept.days} d, ${kept.freezes ? 'freezes' : 'no freezer'} ${kept.why} | fresh: ${kept.fresh}` : `${pot(dish)} min`}`)
    }
  }
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) process.argv[2] === 'strange' ? strange() : counts()
