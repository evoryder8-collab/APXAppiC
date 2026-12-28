import { useEffect, useState } from 'react'
import { parseDecimalInput } from '../lib/food'
import { translateInterfaceText, useLanguage } from '../lib/i18n'
import { shownWeight, weightRefusal, weightText, weightToKg, type WeightUnit } from '../lib/simpleMode'
import { dayWeight } from '../lib/strengthProgress'
import { useStore } from '../store/AppStore'

const shown = (kg: number | null | undefined, unit: WeightUnit): string =>
  kg == null ? '' : String(shownWeight(kg, unit))

/** "72.4 kg from Apple Health" for a day the scale already answered. A typed weight stands instead of it. */
export function useMeasuredWeight(day: string, unit: WeightUnit): string | null {
  const { data } = useStore()
  const { language } = useLanguage()
  const weight = dayWeight(data, day)
  return weight?.source === 'measured'
    ? translateInterfaceText('{weight} from Apple Health', language).replace('{weight}', weightText(weight.kg, unit)) : null
}

/** Saved when the field is left. Only what is shown is rounded: 180 lb rounded to 81.6 kg would come back as 179.9 lb. */
export function MorningWeightInput({ day, kg, unit, onSave, className }: {
  day: string
  kg: number | null | undefined
  unit: WeightUnit
  onSave: (kg: number | null) => void
  className: string
}) {
  const { data, toast } = useStore()
  const { language } = useLanguage()
  const t = (value: string): string => translateInterfaceText(value, language)
  const saved = shown(kg, unit)
  const [text, setText] = useState(saved)
  useEffect(() => setText(saved), [saved])

  const commit = (): void => {
    if (text.trim() === saved) return
    if (!text.trim()) {
      onSave(null)
      return
    }
    const value = parseDecimalInput(text)
    const next = value == null ? null : weightToKg(value, unit)
    const refusal = weightRefusal(next, unit)
    if (next == null || refusal) {
      setText(saved)
      toast(t(refusal ?? ''), 'error')
      return
    }
    setText(shown(next, unit))
    onSave(next)
    toast(t('Morning weight saved'), 'ok')
  }

  return (
    <input
      type="text"
      inputMode="decimal"
      value={text}
      placeholder={shown(dayWeight(data, day)?.kg, unit)}
      onChange={(event) => setText(event.target.value)}
      onClick={(event) => event.stopPropagation()}
      onBlur={commit}
      onKeyDown={(event) => event.key === 'Enter' && event.currentTarget.blur()}
      className={className}
      aria-label={t(unit === 'lb' ? 'Morning weight in pounds' : 'Morning weight in kilograms')}
    />
  )
}
