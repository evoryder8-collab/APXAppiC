import type { IntroLanguage } from './introLanguage.ts'

const DATE_LOCALE: Record<IntroLanguage, string> = { en: 'en-GB', ro: 'ro-RO', th: 'th-TH-u-ca-gregory' }

/** A stored yyyy-MM-dd day in the person's words. Thai counts the common year, never the Buddhist one. */
export function dayLabel(
  day: string,
  language: IntroLanguage,
  options: Intl.DateTimeFormatOptions = { day: 'numeric', month: 'short', year: 'numeric' },
): string {
  const date = new Date(`${day}T00:00:00Z`)
  return Number.isNaN(date.getTime()) ? day : new Intl.DateTimeFormat(DATE_LOCALE[language], { ...options, timeZone: 'UTC' }).format(date)
}
