import type { SyntheticEvent } from 'react'
import { photoAddress } from '../../lib/cookbook/load'
import { lacks } from '../../lib/cookbook/tools'
import { APPLIANCES, type Appliance, type CookbookDish } from '../../lib/cookbook/types'
import { ReasonLine } from './ReasonLine'
import type { PlateWords } from './words'

/** The tools at home: the question, the sign on a dish that lacks one, and what the person can do about it. */

type Cooked = Pick<CookbookDish, 'missing' | 'madeWith'> | undefined

/** Without a connection the empty plate or the dark tile stays, never the frame of a broken picture. */
export const stayAway = (event: SyntheticEvent<HTMLImageElement>) => { event.currentTarget.hidden = true }

export function ToolTiles({ words, has, onChange }: { words: PlateWords; has: Appliance[]; onChange: (has: Appliance[]) => void }) {
  return (
    <div className="tools" role="group" aria-label={words.equipmentTitle}>
      {APPLIANCES.map((tool) => (
        <button key={tool} type="button" aria-pressed={has.includes(tool)} onClick={() => onChange(APPLIANCES.filter((each) => (each === tool) !== has.includes(each)))}>
          <img src={photoAddress(`tool-${tool}.avif`)} alt="" draggable={false} onError={stayAway} />
          <b>{words.appliances[tool]}</b>
          <i aria-hidden><svg viewBox="0 0 16 16"><path d="m2.6 8.6 3.6 3.6 7.2-8" /></svg></i>
        </button>
      ))}
    </div>
  )
}

export const ToolSign = () => (
  <svg className="tool-sign" viewBox="0 0 32 32" aria-hidden>
    <path d="M16 3.2 29.6 27a1.6 1.6 0 0 1-1.4 2.4H3.8A1.6 1.6 0 0 1 2.4 27Z" fill="#ffd21f" stroke="#0b0d12" strokeWidth="2.4" strokeLinejoin="round" />
    <path d="M16 11.4v8" stroke="#1a1400" strokeWidth="3" strokeLinecap="round" /><circle cx="16" cy="24.3" r="1.8" fill="#1a1400" />
  </svg>
)

/** "Needs an oven", or which tool at home does the work instead. */
export function toolText(dish: Cooked, words: PlateWords): string | null {
  if (dish?.missing) return words.needs(dish.missing)
  const instead = Object.entries(dish?.madeWith ?? {}) as [Appliance, Appliance][], tools = [...new Set(instead.map(([, tool]) => tool))]
  return tools.map((tool) => words.madeWith(tool, instead.flatMap(([gone, by]) => by === tool ? [gone] : []))).join('. ') || null
}

/** `sign` where no photo carries it. With `onOpen` a tap opens the page of the guide. */
export function ToolLine({ dish, words, sign, onOpen }: { dish: Cooked; words: PlateWords; sign?: boolean; onOpen?: (topic: string) => void }) {
  const text = toolText(dish, words)
  if (!text) return null
  return (
    <span className="tool-line" data-missing={dish!.missing ? '' : undefined}>
      {sign && dish!.missing && <ToolSign />}{onOpen ? <ReasonLine topic="your_tools" text={text} onOpen={onOpen} /> : text}
    </span>
  )
}

/** The whole dish, small. One without a photo has none, and its name begins the row. */
export const SmallPlate = ({ dish }: { dish: Pick<CookbookDish, 'photo' | 'missing'> | undefined }) => dish?.photo ? (
  <span className="small-plate" aria-hidden>
    <img src={photoAddress('plate.webp')} alt="" onError={stayAway} />
    <img key={dish.photo} src={photoAddress(`${dish.photo}.avif`)} alt="" loading="lazy" decoding="async" onError={stayAway} />
    {dish.missing && <ToolSign />}
  </span>
) : null

/** What can be cooked comes first in every list. That is worth a sentence only when something further down cannot. */
export const SortedHint = ({ dishes, words }: { dishes: readonly CookbookDish[]; words: PlateWords }) =>
  dishes.some(lacks) ? <p className="hint">{words.sorted}</p> : null

/** "You said you have no oven." The two ways on from there. */
export function NoTool({ missing, words, onAnyway, onHave }: { missing: Appliance[]; words: PlateWords; onAnyway: () => void; onHave: () => void }) {
  return (
    <section className="no-tool">
      <h3>{words.lacking(missing)}</h3>
      <p>{words.lackingText}</p>
      <div><button type="button" onClick={onAnyway}>{words.anyway}</button><button type="button" onClick={onHave}>{words.haveNow(missing.length)}</button></div>
    </section>
  )
}

export const BasketIcon = () => (
  <svg className="basket" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden><path d="m8 4-3 6m11-6 3 6M3 10h18l-1.6 8.3a2 2 0 0 1-2 1.7H6.6a2 2 0 0 1-2-1.7L3 10Zm6 4v3m6-3v3" /></svg>
)
/** A pot with its lid. */
export const PotIcon = () => (
  <svg className="basket" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden><path d="M5 10.5h14V17a3 3 0 0 1-3 3H8a3 3 0 0 1-3-3v-6.5ZM2.5 13H5m14 0h2.5M4 7.5h16M10.5 5h3" /></svg>
)
/** A knife and a fork. */
export const MealIcon = () => (
  <svg className="basket" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden><path d="M7 3v18M4 3v5a3 3 0 0 0 6 0V3m7 18V3c-2.4 1.2-3.5 4-3.5 8.5H17" /></svg>
)
export const WeekIcon = () => (
  <svg className="basket" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden><path d="M4 9.5h16M8 3v4m8-4v4M6 5h12a2 2 0 0 1 2 2v11a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2Zm2 8.5h2m4 0h2m-8 3h2" /></svg>
)
/** Books on a shelf. */
export const BooksIcon = () => (
  <svg className="basket" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden><path d="M4 20V5h4v15H4Zm4 0V8h4v12H8Zm5.2-10.6 3.8-1.2L20.6 19l-3.8 1.2-3.6-10.8ZM4 16h4m0-4.5h4" /></svg>
)
