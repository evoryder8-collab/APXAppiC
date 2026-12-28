import { useId, useLayoutEffect, useRef, useState } from 'react'
import { translateInterfaceText, useLanguage } from '../../lib/i18n'
import { ACCENTS } from '../../lib/theme'
import type { FoodRecord } from '../../lib/food'
import {
  OPTIONAL_FIELDS, OWN_FOOD_FIELDS, ownFoodProblems, ownFoodRecord, questionableEnergy,
  type OwnFoodBasis, type OwnFoodDraft, type OwnFoodField,
} from '../../lib/ownFood'

const LABELS: Record<OwnFoodField, string> = {
  name: 'Name', serving: 'Weight of one serving', kcal: 'Calories', protein: 'Protein', carbs: 'Carbs', fat: 'Fat',
  fibre: 'Dietary fibre', sugar: 'Total sugars', saturated_fat: 'Saturated fat', salt: 'Salt',
}
const isOptional = (field: OwnFoodField): boolean => (OPTIONAL_FIELDS as readonly string[]).includes(field)
const plain = 'min-h-11 rounded-xl bg-white/85 px-4 py-3 text-sm font-bold text-ink-soft disabled:opacity-40'

/** One food as its label describes it: typed in, completed or corrected. */
export function OwnFoodSheet({ start, ownerId, onSave, onDelete, onClose }: {
  start: OwnFoodDraft
  ownerId: string
  onSave: (food: FoodRecord) => Promise<void>
  onDelete: (food: FoodRecord) => Promise<void>
  onClose: () => void
}) {
  const { language } = useLanguage()
  const t = (value: string): string => translateInterfaceText(value, language)
  const id = useId()
  const dialog = useRef<HTMLDialogElement>(null)
  const [foodId] = useState(() => crypto.randomUUID())
  const [draft, setDraft] = useState(start)
  const [showsMore, setShowsMore] = useState(OPTIONAL_FIELDS.some((field) => start.text[field]))
  const [showsProblems, setShowsProblems] = useState(false)
  const [energy, setEnergy] = useState<ReturnType<typeof questionableEnergy>>(null)
  const [asking, setAsking] = useState<'delete' | 'discard' | null>(null)
  const [busy, setBusy] = useState(false)
  const [failed, setFailed] = useState(false)
  const problems = showsProblems ? ownFoodProblems(draft) : {}
  const focusField = (field: OwnFoodField) => document.getElementById(`${id}-${field}`)?.focus()

  useLayoutEffect(() => {
    const sheet = dialog.current
    sheet?.showModal()
    if (!start.existing) focusField(start.text.name ? 'kcal' : 'name')
    // Closed before it leaves the page, the browser gives the focus back to the button that opened it.
    return () => sheet?.close()
  }, [])

  const edit = (change: Partial<OwnFoodDraft>) => {
    setDraft((current) => ({ ...current, ...change }))
    setEnergy(null)
    setFailed(false)
  }
  const run = async (action: () => Promise<void>) => {
    setBusy(true)
    setFailed(false)
    try {
      await action()
    } catch {
      setFailed(true)
      setBusy(false)
    }
  }
  const save = () => {
    const first = OWN_FOOD_FIELDS.find((field) => ownFoodProblems(draft)[field])
    if (first) {
      setShowsProblems(true)
      if (isOptional(first)) setShowsMore(true)
      // The field may only be there after this render.
      requestAnimationFrame(() => focusField(first))
      return
    }
    const question = energy ? null : questionableEnergy(draft)
    if (question) return setEnergy(question)
    const food = ownFoodRecord(draft, ownerId, foodId, new Date().toISOString())
    if (food) void run(() => onSave(food))
  }
  const close = () => {
    if (busy) return
    if (JSON.stringify(draft) === JSON.stringify(start)) onClose()
    else setAsking('discard')
  }

  const field = (key: OwnFoodField) => {
    const problem = problems[key]
    const unit = key === 'name' ? null : key === 'kcal' ? 'kcal' : 'g'
    return (
      <div key={key}>
        <div className={key === 'name' ? 'grid gap-1.5' : 'grid grid-cols-[minmax(0,1fr)_9rem] items-center gap-3'}>
          <label htmlFor={`${id}-${key}`} className="min-w-0 text-sm font-bold break-words text-ink">{t(LABELS[key])}</label>
          <div className="flex min-w-0 items-center gap-2">
            <input
              id={`${id}-${key}`}
              value={draft.text[key]}
              onChange={(event) => edit({ text: { ...draft.text, [key]: event.target.value } })}
              inputMode={unit ? 'decimal' : 'text'}
              autoComplete="off"
              placeholder={unit ? undefined : t('Food name')}
              aria-invalid={Boolean(problem)}
              aria-describedby={problem ? `${id}-${key}-problem` : undefined}
              className={`min-h-11 w-full min-w-0 rounded-xl border bg-white/90 px-3 py-2 text-base font-bold text-ink ring-amber-400/40 outline-none focus:ring-2 ${unit ? 'text-right font-mono' : ''} ${problem ? 'border-red-500' : 'border-ink/10'}`}
            />
            {unit && <span className="w-9 shrink-0 text-xs font-bold text-ink-soft">{unit}</span>}
          </div>
        </div>
        {problem && <p id={`${id}-${key}-problem`} role="alert" className="mt-1.5 text-xs font-semibold text-red-700">{t(problem)}</p>}
      </div>
    )
  }

  return (
    <dialog
      ref={dialog}
      aria-labelledby={`${id}-title`}
      onCancel={(event) => { event.preventDefault(); close() }}
      onPointerDown={(event) => { if (event.target === event.currentTarget) close() }}
      className="fixed m-auto max-h-[92dvh] w-[min(94vw,30rem)] overflow-y-auto overscroll-contain rounded-[1.9rem] border border-white/90 bg-canvas text-ink shadow-[0_32px_90px_-32px_rgba(15,23,42,.65)] backdrop:bg-slate-950/48 backdrop:backdrop-blur-md"
    >
      <form onSubmit={(event) => { event.preventDefault(); save() }} noValidate className="p-5">
        <div className="flex items-start justify-between gap-4">
          <div className="min-w-0">
            <h3 id={`${id}-title`} className="font-display text-2xl leading-tight font-bold text-ink">{t('Your own food')}</h3>
            <p className="mt-1 text-sm font-medium text-ink-soft">{t('Type the numbers from the label. Only you can see this food.')}</p>
          </div>
          <button type="button" disabled={busy} onClick={close} aria-label={t('Close')} className="grid size-11 shrink-0 place-items-center rounded-full bg-white/75 text-lg font-bold text-ink-soft disabled:opacity-40">×</button>
        </div>

        <div className="mt-5 grid gap-3">
          {field('name')}
          <label className="grid gap-1.5">
            <span className="text-sm font-bold text-ink">{t('The label says')}</span>
            <select value={draft.basis} onChange={(event) => edit({ basis: event.target.value as OwnFoodBasis })} className="min-h-11 w-full rounded-xl border border-ink/10 bg-white/90 px-3 py-2 text-base font-bold text-ink">
              <option value="per_100g">{t('Per 100')} g</option>
              <option value="per_100ml">{t('Per 100')} ml</option>
              <option value="per_serving">{t('Per serving')}</option>
            </select>
          </label>
          {draft.basis === 'per_serving' && field('serving')}
          {(['kcal', 'protein', 'carbs', 'fat'] as const).map(field)}
          {showsMore ? OPTIONAL_FIELDS.map(field) : (
            <button type="button" onClick={() => setShowsMore(true)} className="min-h-11 text-left text-sm font-bold text-amber-800">
              {t('More: fibre, sugar, saturated fat, salt')} <span aria-hidden>⌄</span>
            </button>
          )}
          {draft.barcode && <p className="text-xs font-medium text-ink-soft">{t('The next scan of barcode {code} finds this food.').replace('{code}', draft.barcode)}</p>}
        </div>

        {energy && (
          <p role="alert" className="mt-4 rounded-2xl bg-amber-500/12 px-4 py-3 text-sm font-semibold text-ink">
            {t('Protein, carbs and fat give about {macros} kcal, not {typed}. Is this what the label says?')
              .replace('{macros}', String(energy.fromMacros)).replace('{typed}', String(energy.typed))}
          </p>
        )}
        {failed && <p role="alert" className="mt-4 text-sm font-semibold text-red-700">{t('Could not save this food')}. {t('Please try again.')}</p>}

        {asking ? (
          <div role="alertdialog" aria-labelledby={`${id}-asking`} className="mt-5 rounded-2xl bg-white/80 p-4">
            <p id={`${id}-asking`} className="text-sm font-bold text-ink">{t(asking === 'delete' ? 'Delete this food?' : 'Discard unsaved changes?')}</p>
            {asking === 'delete' && <p className="mt-1 text-xs font-medium text-ink-soft">{t('It no longer appears in your searches. Meals you already logged keep it.')}</p>}
            <div className="mt-3 flex flex-wrap gap-2">
              <button type="button" autoFocus disabled={busy} onClick={() => setAsking(null)} className={plain}>{t(asking === 'delete' ? 'Cancel' : 'Keep editing')}</button>
              <button
                type="button"
                disabled={busy}
                onClick={() => { if (asking === 'discard') onClose(); else if (draft.existing) { const { existing } = draft; void run(() => onDelete(existing)) } }}
                className="min-h-11 rounded-xl bg-red-600 px-4 py-3 text-sm font-bold text-white disabled:opacity-40"
              >{t(asking === 'delete' ? 'Delete' : 'Discard')}</button>
            </div>
          </div>
        ) : (
          <div className="mt-5 grid gap-2">
            <button type="submit" disabled={busy} className="min-h-12 rounded-xl px-4 py-3 text-base font-black text-white disabled:opacity-45" style={{ background: ACCENTS.amber.gradient }}>
              {t(energy ? 'Save anyway' : 'Save')}
            </button>
            {draft.existing && <button type="button" disabled={busy} onClick={() => setAsking('delete')} className="min-h-11 rounded-xl px-4 py-2 text-sm font-bold text-red-700 disabled:opacity-40">{t('Delete this food')}</button>}
          </div>
        )}
      </form>
    </dialog>
  )
}
