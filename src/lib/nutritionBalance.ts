import type { IntroLanguage } from './introLanguage.ts'

export interface NutritionCalorieBalance {
  label: 'Remaining' | 'Exceeding by'
  amount: number
  isOverTarget: boolean
}

export function resolveNutritionCalorieBalance(
  targetKcal: number,
  consumedKcal: number,
): NutritionCalorieBalance {
  const isOverTarget = consumedKcal > targetKcal
  return {
    label: isOverTarget ? 'Exceeding by' : 'Remaining',
    amount: Math.abs(Math.round(targetKcal - consumedKcal)),
    isOverTarget,
  }
}

/** The Nutrition card's eyebrow: Today, or the date of any other day, so a past day never reads as today. */
export function nutritionDayLabel(date: string, today: string, language: IntroLanguage): string {
  if (date === today) return 'Today'
  const locale = language === 'ro' ? 'ro-RO' : language === 'th' ? 'th-TH-u-ca-gregory' : 'en-GB'
  return new Intl.DateTimeFormat(locale, { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' })
    .format(new Date(`${date}T00:00:00Z`))
}
