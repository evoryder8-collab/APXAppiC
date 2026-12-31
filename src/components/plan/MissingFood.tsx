import { lazy, Suspense, useEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import { flushSync } from 'react-dom'
import { displayFoodName, type FoodRecord } from '../../lib/food'
import { foodFinder } from '../../lib/cookbook/finder'
import { otherFood } from '../../lib/cookbook/serving'
import { ErrorBoundary } from '../Recovery'
import { BarcodeIcon } from '../Icons'
import type { PlateKit } from './kit'
import { PlanSheet } from './PlanSheet'
import { untouched } from './untouched'
import type { PlateWords } from './words'

const BarcodeScanner = lazy(() => import('../food/BarcodeScanner').then((module) => ({ default: module.BarcodeScanner })))

/** The app's own food search and barcode lookup. */
export type Finder = { search: (query: string) => Promise<FoodRecord[]>; scan: (code: string) => Promise<FoodRecord | null>; frontCamera: boolean }

/** A food by its name or its barcode: the cookbook answers while someone types, then everything else the app can find. `children`
 * stand there until then. `asking` is typed in for the person, and `onEmpty` says when nothing is asked any more.
 * `fits` keeps out what the cookbook has and the person does not eat. */
export function FoodSearch({ kit, words, find, label = words.search, asking = '', onEmpty, fits = () => true, onTake, children }: {
  kit: PlateKit; words: PlateWords; find: Finder; label?: string; asking?: string; onEmpty?: () => void; fits?: (key: string) => boolean; onTake: (other: string | FoodRecord, scanned?: boolean) => void; children?: ReactNode
}) {
  const field = useRef<HTMLInputElement>(null), [query, setQuery] = useState(''), [found, setFound] = useState<FoodRecord[] | null>(null), [searching, setSearching] = useState(false)
  const [scanning, setScanning] = useState(false), [unknown, setUnknown] = useState(false)
  const asked = query.trim(), { search } = find, isAsked = asked.length >= 2
  const finder = useMemo(() => isAsked ? foodFinder(kit.book, kit.names, kit.language) : null, [isAsked, kit]), own = (finder?.search(asked, Infinity) ?? []).filter(fits).slice(0, 6)
  useEffect(() => {
    setFound(null)
    setSearching(isAsked)
    if (!isAsked) return
    let active = true
    const timer = window.setTimeout(() => {
      void search(asked).catch(() => []).then(async (rows) => {
        // More rows make the sheet taller and move the ones that are there.
        await untouched()
        if (!active) return
        flushSync(() => {
          setFound(rows.filter((row) => otherFood(row) && !row.provider_product_id?.startsWith('fitr-kitchen:')).slice(0, 12))
          setSearching(false)
        })
      })
    }, 420)
    return () => { active = false; window.clearTimeout(timer) }
  }, [asked, isAsked, search])
  useEffect(() => {
    setQuery(asking)
    if (asking) field.current?.focus()
  }, [asking])
  const take = (other: string | FoodRecord, scanned = false) => { setQuery(''); onTake(other, scanned) }
  const scan = async (code: string) => {
    setScanning(false)
    setUnknown(false)
    const row = await find.scan(code).catch(() => null)
    if (row && otherFood(row)) take(row, true)
    else setUnknown(true)
  }
  const { foods } = kit.book
  return (
    <>
      <div className="find">
        <input ref={field} type="search" value={query} onChange={(event) => { setQuery(event.target.value); if (!event.target.value) onEmpty?.() }} placeholder={label} aria-label={label} enterKeyHint="search" />
        <button type="button" aria-label={words.scan} title={words.scan} onClick={() => setScanning(true)}><BarcodeIcon className="find-scan" /></button>
      </div>
      <p className="hint" role="status">{unknown ? words.unknownCode : searching && !own.length ? words.searching : found && !found.length && !own.length ? words.nothing : ''}</p>
      {!isAsked ? children : (own.length > 0 || !!found?.length) && (
        <ul className="rows">
          {own.map((key) => <FoundFood key={key} name={kit.names.foods[key] ?? key} {...foods[key]} words={words} onTake={() => take(key)} />)}
          {found?.map((row) => (
            <FoundFood key={row.id} name={[displayFoodName(row, kit.language), row.brand].filter((each, index, [title]) => each && !(index && title!.includes(each))).join(', ')}
              kcal={row.kcal_100!} protein={row.protein_100!} words={words} onTake={() => take(row)} />
          ))}
        </ul>
      )}
      {scanning && (
        // Its own place on top, because a sheet with frosted glass would hold the camera picture inside itself.
        <dialog className="scan-sheet" ref={(dialog) => { if (dialog && !dialog.open) dialog.showModal() }} onCancel={() => setScanning(false)}>
          <ErrorBoundary fallback={null} onError={() => { setScanning(false); setUnknown(true) }}><Suspense fallback={null}>
            <BarcodeScanner allowFrontCamera={find.frontCamera} onDetected={(code) => void scan(code)} onClose={() => setScanning(false)} />
          </Suspense></ErrorBoundary>
        </dialog>
      )}
    </>
  )
}

const FoundFood = ({ name, kcal, protein, words, onTake }: { name: string; kcal: number; protein: number; words: PlateWords; onTake: () => void }) =>
  <li><button type="button" onClick={onTake}><b>{name}</b><span>100 {words.gram}: {words.protein(Math.round(protein))}, {words.kcal(Math.round(kcal))}</span></button></li>

/** "I don't have this": five foods that do the same work, anything the app can find or scan, or nothing at all. */
export function MissingFood({ name, suggested, fits, words, kit, find, close, onTake, onLeaveOut, onClose }: {
  name: string; suggested: string[]; fits: (key: string) => boolean; words: PlateWords; kit: PlateKit; find: Finder; close: string
  onTake: (other: string | FoodRecord) => void; onLeaveOut: () => void; onClose: () => void
}) {
  return (
    <PlanSheet title={name} kicker={words.missing} close={close} back={close} onClose={onClose}
      footer={<button type="button" className="main-button quiet" onClick={onLeaveOut}>{words.leaveOut}</button>}>
      <FoodSearch kit={kit} words={words} find={find} fits={fits} onTake={onTake}>
        {suggested.length > 0 && (
          <>
            <h3>{words.takeThese}</h3>
            <ul className="rows">{suggested.map((key) => <FoundFood key={key} name={kit.names.foods[key] ?? key} {...kit.book.foods[key]} words={words} onTake={() => onTake(key)} />)}</ul>
          </>
        )}
      </FoodSearch>
    </PlanSheet>
  )
}
