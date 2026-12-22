import { useState, type ComponentPropsWithoutRef } from 'react'
import { parseDecimalInput } from '../lib/food'

/** Keeps the text as typed (1.5, 1,5, 0.) and reports the amount it means. */
export function DecimalInput({ value, onValue, integer = false, min = 0, max = Infinity, ...input }: {
  value: number
  onValue: (value: number) => void
  integer?: boolean
  min?: number
  max?: number
} & Omit<ComponentPropsWithoutRef<'input'>, 'value' | 'onChange' | 'onFocus' | 'onBlur' | 'type' | 'min' | 'max' | 'inputMode' | 'placeholder'>) {
  const [text, setText] = useState<string | null>(null)
  return (
    <input
      {...input}
      type="text"
      inputMode={integer ? 'numeric' : 'decimal'}
      placeholder="0"
      value={text ?? String(value)}
      onFocus={() => setText(value === 0 ? '' : String(value))}
      onBlur={() => setText(null)}
      onChange={(event) => {
        const next = event.target.value
        const amount = next === '' || (!integer && /^[.,]$/.test(next)) ? 0 : parseDecimalInput(next)
        if (amount == null || amount < 0 || (integer && !/^\d*$/.test(next))) return
        setText(next)
        onValue(Math.min(max, Math.max(min, amount)))
      }}
    />
  )
}
