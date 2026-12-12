import type { AppData, RpgSnapshot } from './types'
import type { SynergyEvent, SynergyKind } from './rpg.ts'
import type { OrbitRun } from '../orbit/domain/types'
import { isIsoDate } from './activeDate.ts'
import { visibleImportedActivitiesForOwner } from './importedActivityVisibility.ts'
import { finishedWorkouts } from './strengthProgress.ts'

export const reportPeriods = { month: '1 month', quarter: '3 months', half: '6 months', year: '1 year', all: 'All time', custom: 'Custom' } as const
export type ReportPeriod = keyof typeof reportPeriods
export type AvatarReportRange = { from: string; to: string; allTime: boolean }

export function avatarReportRange(period: ReportPeriod, today: string, earliest: string, customFrom: string, customTo: string): AvatarReportRange | null {
  if (period === 'custom') {
    return isIsoDate(customFrom) && isIsoDate(customTo) && customFrom <= customTo && customTo <= today
      ? { from: customFrom, to: customTo, allTime: false } : null
  }
  if (period === 'all') return { from: earliest, to: today, allTime: true }
  const months = { month: 1, quarter: 3, half: 6, year: 12 }[period]
  const first = new Date(today + 'T12:00:00Z')
  const day = first.getUTCDate()
  // Day zero of the following month gives the last valid day of the target month.
  first.setUTCMonth(first.getUTCMonth() - months + 1, 0)
  first.setUTCDate(Math.min(day, first.getUTCDate()) + 1)
  return { from: first.toISOString().slice(0, 10), to: today, allTime: false }
}

export function reportRecoveryDates(data: AppData) {
  if (!data.profile || data.settings?.user_id !== data.profile.user_id) return new Set<string>()
  return new Set((data.settings.addons?.recovery_history ?? []).filter(row =>
    isIsoDate(row.date) && Number.isFinite(row.source === 'apple' ? row.sleep_score : row.recovery_pct)
  ).map(row => row.date))
}

export function reportHabits(data: AppData, events: SynergyEvent[], range: AvatarReportRange) {
  if (!data.profile) return []
  const inRange = (day: string) => range.from <= day && day <= range.to
  const days = (kind: SynergyKind) => new Set(events.filter(e => e.kind === kind && inRange(e.date)).map(e => e.date)).size
  return [
    { label: 'Protein goal on strength days', count: days('protein_strength') },
    { label: 'Mobility after leg training', count: days('mobility_after_legs') },
    { label: 'Hydration goal on T25 days', count: days('hydration_endurance') },
    { label: 'Recovery check-ins', count: [...reportRecoveryDates(data)].filter(inRange).length },
  ].filter(item => item.count > 0)
}

export function earliestReportDate(data: AppData, runs: OrbitRun[], snapshots: RpgSnapshot[], today: string): string {
  const owner = data.profile?.user_id
  const sessions = new Map(finishedWorkouts(owner, data.workout_sessions).map(s => [s.id, s.date]))
  const dates = [...sessions.values(), ...reportRecoveryDates(data),
    ...visibleImportedActivitiesForOwner(data).flatMap(a => {
      const date = a.apex_workout_session_id ? sessions.get(a.apex_workout_session_id) : a.date
      return date && a.duration_min > 0 ? [date] : []
    }),
    ...runs.filter(r => r.user_id === owner && r.status === 'completed' && r.metrics.distance_m > 0).map(r => r.local_date),
    ...snapshots.filter(s => s.user_id === owner).map(s => s.date),
  ]
  return dates.reduce((first, date) => isIsoDate(date) && date < first ? date : first, today)
}
