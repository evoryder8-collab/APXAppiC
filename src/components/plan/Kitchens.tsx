import { useState } from 'react'
import type { CookbookKitchen, CookbookWords } from '../../lib/cookbook/types'
import type { PlateWords } from './words'

const PURE = 'pure'

/** Regions first, then the kitchens in one. A tap shows a kitchen. "Add another kitchen" lets more than one stay on, and the first counts most. */
export function Kitchens({ kitchens, chosen, onChoose, names, words }: {
  kitchens: CookbookKitchen[]; chosen: string[]; onChoose: (kitchens: string[]) => void; names: CookbookWords; words: PlateWords
}) {
  const regionOf = (id: string) => kitchens.find((each) => each.id === id)?.region ?? ''
  const [region, setRegion] = useState(() => regionOf(chosen[0])), [adding, setAdding] = useState(false)
  const regions = [...new Set(kitchens.map((each) => each.region))].sort((a, b) => Number(b === PURE) - Number(a === PURE))
  const here = kitchens.filter((each) => each.region === region)
  const open = (next: string) => {
    setRegion(next)
    if ((!adding || next === PURE) && !chosen.some((id) => regionOf(id) === next)) onChoose([kitchens.find((each) => each.region === next)!.id])
  }
  const tap = (id: string) => {
    if (chosen[0] === PURE) return onChoose([id]) // Pure stands alone
    if (adding) return onChoose(chosen.includes(id) ? chosen.length > 1 ? chosen.filter((each) => each !== id) : chosen : [...chosen, id])
    onChoose([id, ...(chosen.includes(id) ? chosen : chosen.slice(1)).filter((each) => each !== id)])
  }
  return (
    <div className="kitchens">
      <div className="regions" role="group" aria-label={words.regions}>
        {regions.map((each) => <button key={each} type="button" aria-pressed={each === region} onClick={() => open(each)}>{names.regions[each] ?? each}</button>)}
      </div>
      {region !== PURE && (
        <div className="chips" role="group" aria-label={words.kitchens}>
          {here.map(({ id }) => (
            <button key={id} type="button" aria-pressed={chosen.includes(id)} onClick={() => tap(id)}>
              {chosen.length > 1 && chosen.includes(id) && <i>{chosen.indexOf(id) + 1}</i>}{names.kitchens[id] ?? id}
            </button>
          ))}
        </div>
      )}
      {chosen[0] !== PURE && (
        <p className="kitchens-more">
          <span>{adding ? words.adding : chosen.length > 1 ? words.firstCounts(chosen.map((id) => names.kitchens[id] ?? id)) : null}</span>
          <button type="button" className="quiet-link" aria-pressed={adding} onClick={() => setAdding(!adding)}>{adding ? words.done : words.addKitchen}</button>
        </p>
      )}
    </div>
  )
}
