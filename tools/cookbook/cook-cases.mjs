/** Writes shared/cookbook/cook-cases.json: some pages of Cook along with their photos, and a fingerprint of the page of every
 * dish in five kitchens. The iPhone must give the same (CookPageTests.swift). Run it again whenever the engine, its table or a recipe changes.
 *
 *   node tools/cookbook/cook-cases.mjs */
import { readFileSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { cookPage } from '../../src/lib/cookbook/cook.ts'
import { cookPhotos } from '../../src/lib/cookbook/cookPhotos.ts'
import { inKitchen } from '../../src/lib/cookbook/tools.ts'
import { APPLIANCES } from '../../src/lib/cookbook/types.ts'

const file = new URL('../../shared/cookbook/cook-cases.json', import.meta.url)
const read = (name) => JSON.parse(readFileSync(new URL(`../../shared/cookbook/${name}.json`, import.meta.url)))
export const book = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions') }
export const cooking = read('cooking')
export const photos = read('cook-photos')

const all = [...APPLIANCES]
export const KITCHENS = {
  'every tool': all, 'only a stove': ['hob'], 'no stove': ['oven', 'microwave', 'air_fryer'],
  'no oven': all.filter((each) => each !== 'oven'), 'no microwave and no kettle': all.filter((each) => !['microwave', 'kettle'].includes(each)),
}

/** `plates` is how many equal portions go into the pot, `instead` a swap, `off` what was taken off. */
const QUESTIONS = [
  { name: 'a marinade, the oven and the grill side by side', dish: 'PU072' },
  { name: 'beans from the day before, and rice while the stew simmers', dish: 'BR151' },
  { name: 'nobody can say whether it is the same pan, so the order of the recipe stands', dish: 'WA162' },
  { name: 'two temperatures in one oven', dish: 'NO159' },
  { name: 'a second topping belongs to the toast', dish: 'MIX110' },
  { name: 'three pots, and cod as late as it can be', dish: 'ME160' },
  { name: 'dough that rises and an oven that has to be hot', dish: 'US208' },
  { name: 'chicken is looked at before it is pulled into strips', dish: 'MA151' },
  { name: 'mussels open in the pot they are added to', dish: 'VN126' },
  { name: 'cabbage that the recipe only slices comes onto the plate', dish: 'JP152' },
  { name: 'nothing warm at all', dish: 'IT112' },
  { name: 'frozen potatoes on a stove instead of the microwave', dish: 'NO131', appliances: ['hob'] },
  { name: 'an air fryer in the place of the oven', dish: 'MIX197', appliances: ['hob', 'air_fryer', 'microwave'] },
  { name: 'dinner for two and a box for tomorrow', dish: 'US175', plates: 3 },
  { name: 'a stove that browns slowly', dish: 'TX145', learned: { 'fry_through no_pink': 4 } },
  { name: 'pork in the place of beef is looked at', dish: 'NO145', instead: { sirloin_raw: 'pork_loin_raw' } },
  { name: 'raw chicken in a dish that cooks nothing', dish: 'AR103', instead: { rot_breast: 'chicken_breast_raw' } },
  { name: 'without the onion', dish: 'ET116', off: ['onion'] },
]

/** The dish as it is on the plate of this question. */
export function asked({ dish: id, appliances = all, plates = 1, instead, off = [], learned }) {
  const dish = book.dishes.find((each) => each.id === id)
  const foods = dish.foods.filter(([food]) => !off.includes(food)).map(([food, grams]) => [instead?.[food] ?? food, grams])
  const mine = inKitchen({ ...dish, foods, ...(instead && { instead }), ...(off.length && { off }) }, { appliances }, book)
  const page = cookPage(mine, Array(plates).fill(foods), book, cooking, learned)
  return { ...page, photos: cookPhotos(page, mine, book, photos) }
}

/** Everything a page says, in one line. */
const textOf = ({ cards, minutes, uncooked, unsure }, shown) => [
  ...cards.map(({ parts, start, waits, ahead, wash }, at) => [
    ...parts.map(({ action, foods, water, minutes: takes, degrees }) =>
      [action, ...foods.map(([food, grams]) => `${food}:${grams === undefined ? '' : Math.round(grams * 10)}`), water, takes, degrees].map((each) => each ?? '').join(' ')),
    start && [start.place, start.minutes, start.heat, start.look, start.stay && 'stay', start.bubbles && 'bubbles', start.drains && 'drains', start.over && 'over', start.more, start.key,
      ...start.calls.map((call) => `${call.after}${call.do}${call.card ?? ''}`)].map((each) => each ?? '').join(' '),
    waits, ahead && 'ahead', wash && 'wash', shown[at].card.join(' '), shown[at].done,
  ].map((each) => each ?? '').join('|')), minutes, uncooked.join(' '), unsure ? 'unsure' : '',
].join('\n')

/** FNV-1a over the UTF-8 bytes, the last four digits. */
const print = (text) => {
  let hash = 0x811c9dc5
  for (const byte of new TextEncoder().encode(text)) hash = Math.imul(hash ^ byte, 0x01000193) >>> 0
  return (hash & 0xffff).toString(16).padStart(4, '0')
}
const printsOf = (appliances) => book.dishes.map((each) => {
  const dish = inKitchen(each, { appliances }, book), page = cookPage(dish, [dish.foods], book, cooking)
  return print(textOf(page, cookPhotos(page, dish, book, photos)))
}).join('')

export function write() {
  const line = JSON.stringify
  const about = 'Written by tools/cookbook/cook-cases.mjs, never by hand. `prints` holds four digits for every dish of dishes.json, in its order.'
  return `{\n"about": ${line(about)},\n"cases": [\n${QUESTIONS.map((each) => `{ "in": ${line(each)},\n  "out": ${line(asked(each))} }`).join(',\n')}\n],\n"prints": [\n${
    Object.entries(KITCHENS).map(([name, appliances]) => `{ "name": ${line(name)}, "appliances": ${line(appliances)},\n  "prints": ${line(printsOf(appliances))} }`).join(',\n')}\n]\n}\n`
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const text = write()
  writeFileSync(file, text)
  console.log(QUESTIONS.length, 'pages,', Math.round(text.length / 1024), 'KB')
}
