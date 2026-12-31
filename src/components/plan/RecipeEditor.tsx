import { useMemo, useRef, useState } from 'react'
import { foodFinder } from '../../lib/cookbook/finder'
import { knowing, withRecipe } from '../../lib/cookbook/flow'
import type { OwnRecipe } from '../../lib/cookbook/types'
import { displayFoodName, type FoodRecord } from '../../lib/food'
import { FLOW_WORDS } from './flowWords'
import { FoodSearch } from './MissingFood'
import { PlanSheet } from './PlanSheet'
import type { PlanDesk } from './usePlan'
import { PLATE_WORDS } from './words'

type Row = { id: string; food: string; grams: number; /** The pasted line, when the app guessed the amount or is not sure of the food. */ guess?: string; unsure?: string }
export type Draft = Omit<OwnRecipe, 'foods'> & { rows: Row[]; /** Lines of a pasted recipe the app found no food for. */ unknown: string[]; /** Foods a search or a scan brought in. */ added: FoodRecord[] }
export const emptyDraft = (): Draft => ({ id: crypto.randomUUID(), name: '', serves: 2, meal: 'dinner', rows: [], unknown: [], added: [] })
export function savedDraft(own: OwnRecipe, finder: ReturnType<typeof foodFinder>): Draft {
  const { rows, unknown } = finder.reopen(own)
  return { ...own, rows: rows.map((row) => ({ id: crypto.randomUUID(), ...row })), unknown, added: [] }
}

const MOST_GRAMS = 20_000
/** The server takes a plan of 256 KB, and someone may paste a whole page. The recipe counts as unknown while one line stands. */
const MOST_LINES = 60, LONGEST_LINE = 200

/** A name, for how many, and the foods: searched, scanned, or read out of a recipe someone pastes. */
export function RecipeEditor({ desk, draft, isNew, onChange, onSaved, onClose }: {
  desk: PlanDesk; draft: Draft; isNew: boolean; onChange: (change: (now: Draft) => Partial<Draft>) => void; onSaved: () => void; onClose: () => void
}) {
  const { kit, known, language, food } = desk, all = FLOW_WORDS[language], words = all.recipe, plate = PLATE_WORDS[language], { name, serves, meal, rows, unknown, added } = draft
  const [pasting, setPasting] = useState(false), [pasted, setPasted] = useState(''), [failed, setFailed] = useState(''), [busy, setBusy] = useState(false)
  /** The line someone looks for a food for, and the row whose food it is not. */
  const [looking, setLooking] = useState<{ line: string; id?: string }>({ line: '' })
  const { diet, leaveOut } = desk.running!.answers, eatsAll = diet === 'everything' && !leaveOut.length
  const finder = useMemo(() => foodFinder(kit!.book, kit!.names, language), [kit, language]), list = useRef<HTMLUListElement>(null)
  const nameOf = (key: string) => {
    const row = [...added, ...food.foods].find(({ id }) => id.toLowerCase() === key)
    return kit!.names.foods[key] ?? (row ? displayFoodName(row, language) : key)
  }
  const setRow = (id: string, change: Partial<Row>) => onChange((now) => ({ rows: now.rows.map((row) => row.id === id ? { ...row, ...change } : row) }))
  /** A food found for a line takes its place, with its amount or the one a person typed. */
  const add = (key: string, { line, id }: typeof looking) => {
    const amount = line ? finder.amountIn(line) : {}, { grams, isGuess } = finder.weigh(key, amount, serves), row = { food: key, grams, ...(line && isGuess && { guess: line }) }
    const instead = (old: Row): Row => old.grams === finder.weigh(old.food, amount, serves).grams ? { id: old.id, ...row } : { id: old.id, food: key, grams: old.grams }
    onChange((now) => ({
      rows: now.rows.some((each) => each.id === id) ? now.rows.map((each) => each.id === id ? instead(each) : each) : [...now.rows, { id: crypto.randomUUID(), ...row }],
      unknown: now.unknown.filter((each) => each !== line),
    }))
  }

  /** Another device reads this recipe too, so a food from outside gets its row on the server first. */
  const take = async (other: string | FoodRecord) => {
    const wanted = looking
    setFailed('')
    setLooking({ line: '' })
    if (typeof other === 'string') return add(other, wanted)
    // Nobody could keep the salt of its day.
    if (other.salt_100 == null) return setFailed(words.noLabel)
    try {
      const row = await desk.rowOf(other)
      await food.keepFood(row)
      onChange((now) => ({ added: [...now.added, row] }))
      add(row.id.toLowerCase(), wanted)
    } catch { setFailed(words.notAdded) }
  }
  const read = () => {
    const found = finder.read(pasted, serves)
    onChange((now) => ({
      name: now.name || (found.title ?? '').slice(0, 80),
      unknown: [...new Set([...now.unknown, ...found.lines.flatMap(({ food: key, text }) => key ? [] : [text.slice(0, LONGEST_LINE)])])].slice(0, MOST_LINES),
      rows: [...now.rows, ...found.lines.flatMap(({ food: key, grams, isUnsure, isGuess, text }) => key ? [{ id: crypto.randomUUID(), food: key, grams, ...(isUnsure && { unsure: text }), ...(isGuess && { guess: text }) }] : [])],
    }))
    setPasted('')
    setPasting(false)
  }
  const foods = new Map<string, number>()
  for (const { food: key, grams } of rows) if (grams > 0) foods.set(key, Math.min(MOST_GRAMS, (foods.get(key) ?? 0) + grams))
  const isComplete = !!name.trim() && foods.size > 0
  // "Rice with furikake" was read as rice. Until a person says that this is right it may hold anything, like a line nobody found a food for.
  const unclear = [...new Set([...rows.flatMap(({ unsure }) => unsure ? [unsure.slice(0, LONGEST_LINE)] : []), ...unknown])].slice(0, MOST_LINES)
  const wasSaved = (line: string) => !!desk.running!.recipes.find(({ id }) => id === draft.id)?.unknown?.includes(line)
  const save = () => {
    setBusy(true)
    const recipe: OwnRecipe = { id: draft.id, name: name.trim(), serves, meal, foods: [...foods], ...(unclear.length && { unknown: unclear }) }, { today, facts } = known!
    desk.change((plan) => {
      const { book } = knowing(kit!, { ...plan, recipes: [...plan.recipes, recipe] }, [...food.foods, ...added])
      return withRecipe(plan, recipe, today, facts, book)
    })
    onSaved()
  }
  return (
    <PlanSheet title={isNew ? words.add : words.one} close={all.close} onClose={onClose}
      footer={<button type="button" className="main-button" disabled={!isComplete || busy} onClick={save}>{words.save}</button>}>
      <label className="line-field"><span>{words.name}</span><input value={name} maxLength={80} autoComplete="off" onChange={(event) => onChange(() => ({ name: event.target.value }))} /></label>
      <div className="people" role="group" aria-label={words.people(serves)}>
        <b aria-live="polite">{words.people(serves)}</b>
        <span className="stepper two">
          <button type="button" aria-label={words.fewer} disabled={serves <= 1} onClick={() => onChange((now) => ({ serves: now.serves - 1 }))}>−</button>
          <button type="button" aria-label={words.morePeople} disabled={serves >= 12} onClick={() => onChange((now) => ({ serves: now.serves + 1 }))}>+</button>
        </span>
      </div>
      <div className="choice wrap">
        {(['breakfast', 'lunch', 'dinner', 'snack'] as const).map((each) => <button key={each} type="button" aria-pressed={meal === each} onClick={() => onChange(() => ({ meal: each }))}>{all.meal[each]}</button>)}
      </div>
      <h3>{words.foods}</h3>
      <p className="hint">{words.foodsHint}</p>
      <FoodSearch kit={kit!} words={plate} find={desk.find} label={words.find} asking={looking.line && finder.wordOf(looking.line)} onEmpty={() => setLooking({ line: '' })} onTake={(other) => void take(other)}>
        <button type="button" className="quiet-link" aria-haspopup="dialog" onClick={() => setPasting(true)}>{words.paste}</button>
      </FoodSearch>
      {failed && <p className="failed" role="alert">{failed}</p>}
      <ul className="recipe-foods" ref={list}>
        {rows.map(({ id, food: key, grams, guess, unsure }) => (
          <li key={id}>
            <b>{nameOf(key)}</b>
            <label><input type="number" inputMode="numeric" min={0} max={MOST_GRAMS} value={grams || ''} aria-label={words.grams(nameOf(key))}
              onChange={(event) => setRow(id, { grams: Math.min(MOST_GRAMS, Math.max(0, Math.round(event.target.valueAsNumber || 0))), guess: undefined })} /> {plate.gram}</label>
            <button type="button" aria-label={words.takeOut(nameOf(key))} onClick={() => { onChange((now) => ({ rows: now.rows.filter((row) => row.id !== id) })); list.current?.focus() }}>×</button>
            {(unsure || guess) && <span>{unsure ? words.unsure(unsure) : words.guess(guess!)}</span>}
            {unsure && (
              <span className="line-links">
                <button type="button" className="quiet-link" aria-label={`${words.right}: ${nameOf(key)}`} onClick={() => { setRow(id, { unsure: undefined }); if (id === looking.id) setLooking({ line: '' }); list.current?.focus() }}>{words.right}</button>
                <button type="button" className="quiet-link" aria-label={`${words.findIt}: ${unsure}`} onClick={() => setLooking({ line: unsure, id })}>{words.findIt}</button>
              </span>
            )}
          </li>
        ))}
        {unknown.map((line) => (
          <li key={line} className="unknown">{!eatsAll ? words.nobodyKnows(line) : wasSaved(line) ? words.unsure(line) : words.unknown(line)}
            <span className="line-links">
              <button type="button" className="quiet-link" aria-label={`${words.findIt}: ${line}`} onClick={() => setLooking({ line })}>{words.findIt}</button>
              <button type="button" className="quiet-link" aria-label={`${words.skip}: ${line}`} onClick={() => { onChange((now) => ({ unknown: now.unknown.filter((each) => each !== line) })); if (line === looking.line) setLooking({ line: '' }); list.current?.focus() }}>{words.skip}</button>
            </span></li>
        ))}
      </ul>
      {pasting && (
        <PlanSheet title={words.paste} close={all.close} back={isNew ? words.add : words.one} onClose={() => setPasting(false)}
          footer={<button type="button" className="main-button" disabled={!pasted.trim()} onClick={read}>{words.read}</button>}>
          <p className="hint">{words.pasteHint}</p>
          <textarea className="paste" rows={9} value={pasted} aria-label={words.pasteLabel} onChange={(event) => setPasted(event.target.value)} />
        </PlanSheet>
      )}
    </PlanSheet>
  )
}
