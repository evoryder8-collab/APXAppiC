import { lazy, Suspense, useEffect, useState } from 'react'
import { displayFoodName, type FoodRecord } from '../../lib/food'
import { otherFood } from '../../lib/cookbook/serving'
import { ErrorBoundary } from '../Recovery'
import { BarcodeIcon } from '../Icons'
import type { PlateKit } from './kit'
import { PlanSheet } from './PlanSheet'
import type { PlateWords } from './words'

const BarcodeScanner = lazy(() => import('../food/BarcodeScanner').then((module) => ({ default: module.BarcodeScanner })))

/** The app's own food search and barcode lookup. */
export type Finder = { search: (query: string) => Promise<FoodRecord[]>; scan: (code: string) => Promise<FoodRecord | null>; frontCamera: boolean }

/** "I don't have this": five foods that do the same work, anything the app can find or scan, or nothing at all. */
export function MissingFood({ name, suggested, words, kit, find, close, onTake, onLeaveOut, onClose }: {
  name: string; suggested: string[]; words: PlateWords; kit: PlateKit; find: Finder; close: string
  onTake: (other: string | FoodRecord) => void; onLeaveOut: () => void; onClose: () => void
}) {
  const [query, setQuery] = useState(''), [found, setFound] = useState<FoodRecord[] | null>(null), [searching, setSearching] = useState(false)
  const [scanning, setScanning] = useState(false), [unknown, setUnknown] = useState(false)
  const asked = query.trim(), { search } = find
  useEffect(() => {
    setFound(null)
    setSearching(asked.length >= 2)
    if (asked.length < 2) return
    let active = true
    const timer = window.setTimeout(() => {
      void search(asked).catch(() => []).then((rows) => {
        if (!active) return
        setFound(rows.filter((row) => otherFood(row)).slice(0, 12))
        setSearching(false)
      })
    }, 420)
    return () => { active = false; window.clearTimeout(timer) }
  }, [asked, search])
  const scan = async (code: string) => {
    setScanning(false)
    setUnknown(false)
    const row = await find.scan(code).catch(() => null)
    if (row && otherFood(row)) onTake(row)
    else setUnknown(true)
  }
  const per = (kcal: number, protein: number) => <span>100 {words.gram}: {words.protein(Math.round(protein))}, {words.kcal(Math.round(kcal))}</span>
  return (
    <PlanSheet title={name} kicker={words.missing} close={close} back={close} onClose={onClose}
      footer={<button type="button" className="main-button quiet" onClick={onLeaveOut}>{words.leaveOut}</button>}>
      <div className="find">
        <input type="search" value={query} onChange={(event) => setQuery(event.target.value)} placeholder={words.search} aria-label={words.search} enterKeyHint="search" />
        <button type="button" aria-label={words.scan} title={words.scan} onClick={() => setScanning(true)}><BarcodeIcon className="find-scan" /></button>
      </div>
      <p className="hint" role="status">{unknown ? words.unknownCode : searching ? words.searching : found && !found.length ? words.nothing : ''}</p>
      {found?.length ? (
        <ul className="rows">
          {found.map((row) => <li key={row.id}><button type="button" onClick={() => onTake(row)}><b>{[displayFoodName(row, kit.language), row.brand].filter((each, index, [title]) => each && !(index && title!.includes(each))).join(', ')}</b>{per(row.kcal_100!, row.protein_100!)}</button></li>)}
        </ul>
      ) : suggested.length > 0 && asked.length < 2 && (
        <>
          <h3>{words.takeThese}</h3>
          <ul className="rows">
            {suggested.map((key) => <li key={key}><button type="button" onClick={() => onTake(key)}><b>{kit.names.foods[key] ?? key}</b>{per(kit.book.foods[key].kcal, kit.book.foods[key].protein)}</button></li>)}
          </ul>
        </>
      )}
      {scanning && (
        // Its own place on top, because a sheet with frosted glass would hold the camera picture inside itself.
        <dialog className="scan-sheet" ref={(dialog) => { if (dialog && !dialog.open) dialog.showModal() }} onCancel={() => setScanning(false)}>
          <ErrorBoundary fallback={null} onError={() => { setScanning(false); setUnknown(true) }}><Suspense fallback={null}>
            <BarcodeScanner allowFrontCamera={find.frontCamera} onDetected={(code) => void scan(code)} onClose={() => setScanning(false)} />
          </Suspense></ErrorBoundary>
        </dialog>
      )}
    </PlanSheet>
  )
}
