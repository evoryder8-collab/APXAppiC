import { useId, useState } from 'react'
import { loadTips, MAX_STORED_RIR, type ExerciseLoggingDescriptor, type ExerciseLoggingField } from '../../lib/exerciseLogging'
import { translateInterfaceText, useLanguage } from '../../lib/i18n'
import type { SetEntry } from '../../lib/workoutSession'

const FACTS: Record<ExerciseLoggingField, {
  label: string
  key: keyof SetEntry
  integer: boolean
}> = {
  reps: { label: 'Reps', key: 'reps', integer: true },
  signedLoad: { label: 'Load kg (+/−)', key: 'weight', integer: false },
  rir: { label: 'RIR', key: 'rir', integer: true },
  duration: { label: 'Time sec', key: 'durationSeconds', integer: true },
  distance: { label: 'Distance m', key: 'distanceMeters', integer: false },
  contacts: { label: 'Contacts', key: 'contacts', integer: true },
  completion: { label: 'Completed', key: 'reps', integer: true },
  rounds: { label: 'Rounds', key: 'rounds', integer: true },
  work: { label: 'Work sec', key: 'workSeconds', integer: true },
  recovery: { label: 'Recovery sec', key: 'recoverySeconds', integer: true },
}

export function useLoadTip(owner: string | undefined, category: ExerciseLoggingDescriptor['loadTip']) {
  const { language } = useLanguage()
  const key = owner && category ? `exercise-load-tip.${owner}.${category}` : null
  const [visible, show] = useState<string | null>(null)
  return {
    onFocus: () => {
      if (!key) return
      try {
        if (localStorage.getItem(key)) return
        localStorage.setItem(key, '1')
      } catch { return }
      show(key)
    },
    onBlur: () => show(null),
    popup: category && key && visible === key && (
      <p role="status" className="pointer-events-none absolute bottom-full left-0 z-20 mb-2 w-full rounded-2xl border border-white bg-white/95 px-4 py-3 text-left text-sm font-semibold text-ink shadow-lg">
        {translateInterfaceText(loadTips[category], language)}
      </p>
    ),
  }
}

export function FactNumberInput({
  label,
  ariaLabel = label,
  value,
  integer,
  allowNegative,
  maxWholeNumber,
  loadTip,
  disabled,
  onChange,
  onCommit,
}: {
  label: string
  ariaLabel?: string
  value: number | null | undefined
  integer: boolean
  allowNegative: boolean
  maxWholeNumber?: number
  loadTip?: ReturnType<typeof useLoadTip>
  disabled: boolean
  onChange: (value: number | null) => void
  onCommit?: () => void
}) {
  const inputId = useId()
  const displayValue = value == null ? '' : String(value)
  const [text, setText] = useState(displayValue)
  const [focused, setFocused] = useState(false)
  const inputText = focused ? text : displayValue

  const update = (raw: string) => {
    if (maxWholeNumber != null && (!/^\d*$/.test(raw) || Number(raw) > maxWholeNumber)) return
    setText(raw)
    if (raw === '') {
      onChange(null)
      return
    }
    if (raw === '-' || raw === '.' || raw === '-.') return
    const parsed = Number(raw)
    if (!Number.isFinite(parsed) || (!allowNegative && parsed < 0)) return
    onChange(integer ? Math.round(parsed) : parsed)
  }

  return (
    <div className="min-w-0">
      <label htmlFor={inputId} className="mb-1 block truncate text-center font-mono text-[8px] font-black uppercase text-ink-faint">{label}</label>
      <span className="relative block">
        <input
          id={inputId}
          aria-label={ariaLabel}
          type="text"
          inputMode={integer ? 'numeric' : 'decimal'}
          pattern={allowNegative ? '-?[0-9]*[.,]?[0-9]*' : '[0-9]*[.,]?[0-9]*'}
          disabled={disabled}
          value={inputText}
          placeholder={value === 0 ? '0' : undefined}
          onFocus={() => {
            // An empty field cannot turn a typed 20 into 200, wherever the cursor lands.
            setText(value === 0 ? '' : displayValue)
            setFocused(true)
            loadTip?.onFocus()
          }}
          onBlur={() => {
            setFocused(false)
            loadTip?.onBlur()
            onCommit?.()
          }}
          onKeyDown={(event) => { if (event.key === 'Enter') event.currentTarget.blur() }}
          onChange={(event) => update(event.target.value.replace(',', '.'))}
          className={`w-full rounded-xl bg-slate-50 px-2 py-2.5 text-center font-mono text-sm font-black text-ink outline-none focus:ring-2 focus:ring-cyan-200 disabled:opacity-40 ${allowNegative ? 'pr-9' : ''}`}
        />
        {allowNegative && (
          <button
            type="button"
            aria-label={`${label} (+/−)`}
            disabled={disabled}
            onMouseDown={(event) => event.preventDefault()}
            onClick={() => { if (Number(inputText)) update(String(-Number(inputText))) }}
            className="absolute inset-y-1 right-1 grid w-7 place-items-center rounded-lg bg-cyan-100 font-mono text-xs font-black text-cyan-900"
          >±</button>
        )}
      </span>
    </div>
  )
}

export function RirChoices({ value, defaulted = false, disabled = false, onChange }: {
  value: number | null
  defaulted?: boolean
  disabled?: boolean
  onChange: (value: number | null) => void
}) {
  const { language } = useLanguage()
  const t = (text: string): string => translateInterfaceText(text, language)
  const description = useId()

  return (
    <div className="mt-2 rounded-xl border border-cyan-100 bg-cyan-50/70 p-1.5">
      <div className="mb-1 flex items-center justify-between gap-1 pl-1">
        <p id={description} className="text-[10px] font-semibold text-cyan-950">
          {t('How many more clean reps? 0 = none.')}
        </p>
        <button
          type="button"
          disabled={disabled || value == null}
          aria-label={t('Clear RIR')}
          title={t('Clear RIR')}
          onClick={() => onChange(null)}
          className="h-6 w-6 shrink-0 rounded-md bg-white text-base font-bold leading-none text-cyan-950 hover:bg-cyan-100 focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-cyan-800 disabled:opacity-40"
        >×</button>
      </div>
      <div role="group" aria-label={t('Reps in reserve')} aria-describedby={description} className="grid grid-cols-[repeat(auto-fit,minmax(24px,1fr))] gap-0.5">
        {[0, 1, 2, 3, 4, 5].map((rir) => (
          <button
            key={rir}
            type="button"
            disabled={disabled}
            aria-pressed={value === rir && !defaulted}
            onClick={() => onChange(rir)}
            className={`h-8 rounded-lg font-mono text-xs font-black transition focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-cyan-800 disabled:opacity-50 ${value === rir && !defaulted ? 'bg-cyan-800 text-white shadow-sm' : 'bg-white text-cyan-950 hover:bg-cyan-100'}`}
          >{rir === 5 ? '5+' : rir}</button>
        ))}
      </div>
      {defaulted && <p className="px-1 pt-1 text-[10px] font-semibold text-cyan-900">{t('RIR set by your training preference.')}</p>}
    </div>
  )
}

export function GuidedRirInput({ value, onChange, disabled = false, defaulted = false }: {
  value: number | null
  onChange: (value: number | null) => void
  disabled?: boolean
  defaulted?: boolean
}) {
  const { language } = useLanguage()
  return (
    <div className="group/rir relative min-w-0" onKeyDown={event => {
      if (event.key === 'Escape') {
        event.stopPropagation()
        if (event.target instanceof HTMLElement) event.target.blur()
      }
    }}>
      <FactNumberInput label="RIR" ariaLabel={translateInterfaceText('Reps in reserve', language)}
        value={value} integer allowNegative={false} maxWholeNumber={MAX_STORED_RIR} disabled={disabled} onChange={onChange} />
      <div className="absolute right-0 bottom-full z-20 mb-1 hidden w-[min(17rem,72vw)] rounded-xl bg-white shadow-lg group-focus-within/rir:block"
        onMouseDown={event => event.preventDefault()}>
        <RirChoices value={value} defaulted={defaulted} disabled={disabled} onChange={next => {
          onChange(next)
          if (document.activeElement instanceof HTMLElement) document.activeElement.blur()
        }} />
      </div>
    </div>
  )
}

export function ExerciseFactFields({
  descriptor,
  ownerID,
  value,
  guided = false,
  rirDefaulted,
  onChange,
  disabled = false,
  onCommit,
}: {
  descriptor: ExerciseLoggingDescriptor
  ownerID?: string
  value: SetEntry
  guided?: boolean
  rirDefaulted?: boolean
  onChange: (patch: Partial<SetEntry>) => void
  disabled?: boolean
  onCommit?: () => void
}) {
  const { language } = useLanguage()
  const t = (text: string): string => translateInterfaceText(text, language)

  const loadTip = useLoadTip(ownerID, descriptor.loadTip)
  if (!descriptor.supported) {
    return (
      <p className="rounded-xl bg-amber-50 px-3 py-2 text-xs font-semibold text-amber-900">
        {t('Grouped rounds will arrive with supersets. This sequence cannot be logged as an ordinary set.')}
      </p>
    )
  }

  const carryDose = value.durationSeconds != null && value.distanceMeters == null ? 'duration' : 'distance'
  const editable = descriptor.fields.filter((field) => {
    if (field === 'completion') return false
    if (descriptor.kind !== 'carry') return true
    if (field === 'duration') return carryDose === 'duration'
    if (field === 'distance') return carryDose === 'distance'
    return true
  })
  return (
    <div>
      {descriptor.kind === 'carry' && (
        <div className="mb-2 grid grid-cols-2 rounded-xl bg-slate-100 p-1" aria-label={t('Carry target')}>
          {(['distance', 'duration'] as const).map((dose) => (
            <button
              key={dose}
              type="button"
              disabled={disabled}
              aria-pressed={carryDose === dose}
              onClick={() => onChange(dose === 'distance'
                ? { durationSeconds: null }
                : { distanceMeters: null })}
              className={`rounded-lg px-2 py-1.5 text-[10px] font-black ${carryDose === dose ? 'bg-white text-cyan-900 shadow-sm' : 'text-ink-faint'}`}
            >
              {t(dose === 'distance' ? 'Distance' : 'Time')}
            </button>
          ))}
        </div>
      )}
      {editable.length > 0 && (
        <div className={`relative grid gap-2 ${editable.length >= 3 ? 'grid-cols-3' : 'grid-cols-2'}`}>
          {loadTip.popup}
          {editable.map((field) => {
            if (guided && field === 'rir') return (
              <GuidedRirInput key={field} value={value.rir} defaulted={rirDefaulted} disabled={disabled}
                onChange={rir => onChange({ rir })} />
            )
            const fact = FACTS[field]
            return <FactNumberInput
              key={field}
              label={t(field === 'signedLoad' && descriptor.loadIsPerDumbbell ? 'Kg / dumbbell' : fact.label)}
              ariaLabel={field === 'rir' ? t('Reps in reserve') : undefined}
              value={value[fact.key] as number | null | undefined}
              integer={fact.integer}
              allowNegative={field === 'signedLoad'}
              loadTip={field === 'signedLoad' ? loadTip : undefined}
              maxWholeNumber={field === 'rir' ? MAX_STORED_RIR : undefined}
              disabled={disabled}
              onChange={(next) => onChange({ [fact.key]: next })}
              onCommit={onCommit}
            />
          })}
        </div>
      )}
      {!guided && descriptor.fields.includes('rir') && (
        <RirChoices value={value.rir} defaulted={rirDefaulted} disabled={disabled} onChange={(rir) => onChange({ rir })} />
      )}
      {descriptor.fields.includes('completion') && (
        <p className="rounded-xl bg-emerald-50 px-3 py-2 text-xs font-semibold text-emerald-800">
          {t('Saving records this movement as completed. Time is optional.')}
        </p>
      )}
    </div>
  )
}
