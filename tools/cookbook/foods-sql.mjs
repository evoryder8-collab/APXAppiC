// Writes the server rows of the cookbook foods from shared/cookbook/foods.json and shared/cookbook/names/*.json.
// Run it again whenever a value or a name changed: node tools/cookbook/foods-sql.mjs
// It writes into the newest *_cookbook_foods.sql. A migration runs only once, so after the newest one ran on the live server,
// first add an empty file with today's date and that ending. Without it the server keeps the old values and no test notices.
import { readFileSync, readdirSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

const cookbook = new URL('../../shared/cookbook/', import.meta.url)
const migrations = new URL('../../supabase/migrations/', import.meta.url)
export const target = new URL(readdirSync(migrations).filter((name) => name.endsWith('_cookbook_foods.sql')).sort().at(-1), migrations)
const read = (path) => JSON.parse(readFileSync(new URL(path, cookbook), 'utf8'))

/** One file is one transaction on the server, and a larger one is refused by the tools that apply it. */
const MOST_BYTES = 900_000
const STATES = { raw: 'as_sold', ready: 'as_sold', dry: 'dry', cooked: 'cooked', drained: 'drained' }
/** A shop unit you can count is a piece in the food log. A spoon or a tin is a serving. */
const PIECES = ['piece', 'slice', 'egg', 'tortilla', 'ball', 'clove', 'sheet']
const COLUMNS = `name names_i18n preparation_state kcal_100 protein_100 carbs_100 fat_100 fibre_100 sugar_100
  saturated_fat_100 salt_100 serving_amount serving_unit serving_grams_or_ml piece_grams_or_ml confidence reference_note`.split(/\s+/)

const text = (value) => `'${value.replaceAll("'", "''")}'`
const number = (value) => value === undefined ? 'null' : String(value)

export function foodsSQL(foods, names) {
  const unnamed = Object.keys(foods).filter((key) => !names.en?.[key])
  const rows = Object.entries(foods).filter(([key]) => names.en?.[key]).map(([key, food]) => {
    const inAllLanguages = Object.fromEntries(Object.entries(names).flatMap(([language, own]) => own[key] ? [[language, own[key]]] : []))
    const piece = PIECES.includes(food.unit)
    return `  (${[
      text(food.id), text(key), text(names.en[key]), text(JSON.stringify(inAllLanguages)), text(STATES[food.state]),
      ...[food.kcal, food.protein, food.carbs, food.fat, food.fibre, food.sugar, food.saturated, food.salt].map(number),
      number(piece ? undefined : food.unitGrams), number(piece ? food.unitGrams : undefined), text(food.source),
    ].join(', ')})`
  })
  const sql = `-- The foods of the cookbook as shared rows, so a planned meal can be logged like any other.
-- Written by tools/cookbook/foods-sql.mjs. Change shared/cookbook/foods.json or names/, then run that script again.
-- The old date keeps these rows out of the 250 newest foods that every app loads at start.
-- Applying it twice changes nothing, and a row that is not ours is never touched.

insert into public.foods as kept (
  id, source, provider_product_id, nutrition_basis, updated_at,
  ${COLUMNS.join(', ')}
)
select id::uuid, 'apex_cache', 'fitr-kitchen:' || key, 'per_100g', '2020-01-01T00:00:00Z',
  name, names::jsonb, state::apex_preparation_state, kcal, protein, carbs, fat, fibre, sugar::numeric, saturated::numeric, salt,
  case when serving::numeric is not null then 1 end, case when serving::numeric is not null then 'serving'::apex_food_unit end,
  serving::numeric, piece::numeric, case when source like 'Estimate %' then 'complete' else 'provider_verified' end, source
from (values
${rows.join(',\n')}
) as food (id, key, name, names, state, kcal, protein, carbs, fat, fibre, sugar, saturated, salt, serving, piece, source)
on conflict (id) do update set
  ${COLUMNS.map((column) => `${column} = excluded.${column}`).join(',\n  ')}
where kept.provider_product_id = excluded.provider_product_id and kept.owner_user_id is null
  and (${COLUMNS.map((column) => `kept.${column}`).join(', ')})
    is distinct from (${COLUMNS.map((column) => `excluded.${column}`).join(', ')});
`
  if (Buffer.byteLength(sql) > MOST_BYTES) throw new Error(`The file has ${Buffer.byteLength(sql)} bytes, at most ${MOST_BYTES} are allowed. Split it.`)
  return { sql, rows: rows.length, unnamed }
}

export function cookbookFoodsSQL() {
  const files = readdirSync(new URL('names/', cookbook)).filter((name) => name.endsWith('.json')).sort()
  return foodsSQL(read('foods.json'), Object.fromEntries(files.map((name) => [name.replace('.json', ''), read(`names/${name}`).foods])))
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { sql, rows, unnamed } = cookbookFoodsSQL()
  writeFileSync(target, sql)
  console.log(`${rows} foods, ${Math.round(Buffer.byteLength(sql) / 1000)} KB`)
  if (unnamed.length) {
    console.error(`Left out, no English name: ${unnamed.join(', ')}`)
    process.exitCode = 1
  }
}
