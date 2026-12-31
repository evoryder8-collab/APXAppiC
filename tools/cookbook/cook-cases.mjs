/** Writes shared/cookbook/cook-cases.json: some pages of Cook along with their photos, and a fingerprint of the page of every
 * dish in five kitchens. The iPhone must give the same (CookPageTests.swift). Run it again whenever the engine, its table or a recipe changes.
 *
 *   node tools/cookbook/cook-cases.mjs */
import { readFileSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { cookPage } from '../../src/lib/cookbook/cook.ts'
import { answer, callNow, openCalls, startClock } from '../../src/lib/cookbook/cookRun.ts'
import { sayCall } from '../../src/lib/cookbook/cookSay.ts'
import { cookPhotos } from '../../src/lib/cookbook/cookPhotos.ts'
import { bookOf } from '../../src/lib/cookbook/cookSteps.ts'
import { inKitchen } from '../../src/lib/cookbook/tools.ts'
import { ANYTHING, APPLIANCES } from '../../src/lib/cookbook/types.ts'

const file = new URL('../../shared/cookbook/cook-cases.json', import.meta.url)
const read = (name) => JSON.parse(readFileSync(new URL(`../../shared/cookbook/${name}.json`, import.meta.url)))
export const book = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions') }
export const cooking = read('cooking')
export const photos = read('cook-photos')
const words = read('names/en')

const all = [...APPLIANCES]
export const KITCHENS = {
  'every tool': all, 'only a stove': ['hob'], 'no stove': ['oven', 'microwave', 'air_fryer'],
  'no oven': all.filter((each) => each !== 'oven'), 'no microwave and no kettle': all.filter((each) => !['microwave', 'kettle'].includes(each)),
}

/** `plates` is how many equal portions go into the pot, `instead` a swap, `scanned` a food of it that came from a search or a scan,
 * `off` what was taken off. */
export const SCANNED = 'a5ca44ed-0000-4000-8000-000000000001'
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
  { name: 'raw chicken that only gets warm is not cooked', dish: 'US101', instead: { rot_breast: 'chicken_breast_raw' } },
  { name: 'pork from a scan is turned and looked at like the pork of the recipe', dish: 'TX145', instead: { pork_loin_raw: SCANNED }, scanned: SCANNED },
  { name: 'beef mince from a scan is looked at like the mince of the recipe', dish: 'US138', instead: { beef_mince_lean_raw: SCANNED }, scanned: SCANNED },
  { name: 'raw chicken from a scan that no step cooks', dish: 'AR103', instead: { rot_breast: SCANNED, chicken_breast_raw: SCANNED }, scanned: SCANNED },
  { name: 'without the onion', dish: 'ET116', off: ['onion'] },
]

/** The dish as it is on the plate of this question. */
export function asked({ dish: id, appliances = all, plates = 1, instead, scanned, off = [], learned }) {
  const dish = book.dishes.find((each) => each.id === id)
  const foods = dish.foods.filter(([food]) => !off.includes(food)).map(([food, grams]) => [instead?.[food] ?? food, grams * plates])
  const added = scanned && { [scanned]: { ...book.foods.ham, id: scanned, state: 'ready', kind: 'other', tags: [...ANYTHING] } }
  const known = bookOf({ instead }, { ...book, foods: { ...book.foods, ...added } })
  const mine = inKitchen(dish, { appliances }, known), page = cookPage(mine, { foods, instead }, known, cooking, learned)
  return { ...page, photos: cookPhotos(page, mine, known, photos) }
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
  const dish = inKitchen(each, { appliances }, book), page = cookPage(dish, dish, book, cooking)
  return print(textOf(page, cookPhotos(page, dish, book, photos)))
}).join('')

/** Evenings at the stove, by dish: someone starts what comes next, answers late, early or "Not yet", and what the page says after
 * every tap. Seconds since the first card. */
const COOKED = ['PU072', 'BR151', 'NO159', 'ME160', 'US208', 'MA151', 'VN126', 'US138', 'TX145', 'JP152', 'WA162', 'CH151']
function evening(id, nth) {
  const dish = book.dishes.find((each) => each.id === id), page = cookPage(dish, dish, book, cooking), taps = [], said = []
  const shown = cookPhotos(page, dish, book, photos), calls = []
  let run = {}, now = 0, luck = 7 + nth * 31
  const next = (below) => { // the dice of the same evening always fall the same way
    luck = (luck + 0x6d2b79f5) | 0
    const mixed = Math.imul(luck ^ (luck >>> 15), 1 | luck)
    return ((mixed ^ (mixed >>> 14)) >>> 0) % below
  }
  const tell = () => {
    const call = callNow(page, run, now * 1000)
    said.push([call ? `${call.card}.${call.call}` : '', ...openCalls(page, run).map(({ card, call, from, at }) => `${card}.${call}@${from / 1000}-${at / 1000}`)].join(' '))
  }
  const reply = (call, isDone) => { calls.push(Object.values(sayCall(call, page, shown, dish, book, words)).join('|')); taps.push([now, call.card, call.call, isDone]); run = answer(page, run, call, isDone, now * 1000); tell() }
  for (const [card, { start }] of page.cards.entries()) {
    now += 60 + next(400)
    for (let call = callNow(page, run, now * 1000); call; call = callNow(page, run, now * 1000)) reply(call, call.what.do === 'next' || next(3) > 0)
    if (start?.calls.length) { taps.push([now, card]); run = startClock(run, card, now * 1000); tell() }
  }
  for (let [call] = openCalls(page, run); call; [call] = openCalls(page, run)) { now = Math.max(now, call.at / 1000 + next(240) - 60); reply(call, call.what.do === 'next' || next(4) > 0) }
  return { dish: id, taps, said, calls }
}

export function write() {
  const line = JSON.stringify
  const about = 'Written by tools/cookbook/cook-cases.mjs, never by hand. `prints` holds four digits for every dish of dishes.json, in its order.'
  return `{\n"about": ${line(about)},\n"cases": [\n${QUESTIONS.map((each) => `{ "in": ${line(each)},\n  "out": ${line(asked(each))} }`).join(',\n')}\n],\n"evenings": [\n${COOKED.map((id, nth) => line(evening(id, nth))).join(',\n')}\n],\n"prints": [\n${
    Object.entries(KITCHENS).map(([name, appliances]) => `{ "name": ${line(name)}, "appliances": ${line(appliances)},\n  "prints": ${line(printsOf(appliances))} }`).join(',\n')}\n]\n}\n`
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const text = write()
  writeFileSync(file, text)
  console.log(QUESTIONS.length, 'pages,', Math.round(text.length / 1024), 'KB')
}
