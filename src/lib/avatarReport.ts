// A standalone document: the downloaded report needs neither a login nor a network connection.
import { athleteTitle, type TrainingProfile } from './trainingProfile.ts'
import { datedChartAxis, distinctSessionPositions } from './datedChartAxis.ts'
import { buildExerciseFamilies, dumbbellsMoved, exerciseChartTitle, finishedWorkouts, performedWorkoutObservations, recordIndex, totalRecordedWork, weighedProfile, workingLoads, type ExerciseFrequencyFamily, type RecordedWork, type RankedExerciseHistory, type PushUpSetup } from './strengthProgress.ts'
import { formattedMass, heroLiftCaption, liftedMassCaption } from './liftedMassComparison.ts'
import guide from '../../shared/unilateral-load-guide.json' with { type: 'json' }
import pushUpGuide from '../../shared/push-up-load-guide.json' with { type: 'json' }
import { oneDumbbellBase } from '../data/exerciseCatalog.ts'
import { MOVEMENT_ALIASES, MOVEMENTS } from '../data/movements.ts'
import { bespokeProtocolFor } from './profilePolicy.ts'
import { isIsoDate } from './activeDate.ts'
import { weightFromKg, type WeightUnit } from './simpleMode.ts'
import type { AppData, RpgSnapshot } from './types'
import type { AvatarReportRange } from './avatarReportRange'
import type { StatBlock } from './rpg'
import { rankNames, exerciseRanks } from './exerciseRanks.ts'
import { formatCopy, MEDAL_LEVEL_NAMES, medalStandings, type MedalLevel } from './skillMedals.ts'
import { weeklyQuest } from './quests.ts'

export function reportAwards(data: AppData, range: AvatarReportRange) {
  const owner = data.profile?.user_id
  const skills = medalStandings(owner, data)
  const ranks = exerciseRanks(owner, data)
  const inRange = (day: string) => day >= range.from && day <= range.to
  const rows: {day: string; title: string; detail: string[]; kind: 'rank' | 'medal' | 'trophy'; reps?: number; practiceDays?: number}[] = []
  let medals = 0, promotions = 0
  // Keep pre-period unlocks in the ladder. Only their first-earned dates select rows.
  for (const item of [...skills, ...ranks]) {
    for (const day of new Set(item.earnedOn.filter(inRange))) {
      const tiers = item.earnedOn.flatMap((date, index) => date === day ? [index] : [])
      if ('track' in item) {
        promotions += tiers.length
        rows.push({day, title:item.track.name, detail:tiers.map(i => rankNames[i]), kind:'rank',
          reps:item.bestRepsByDay.get(day), practiceDays:item.track.days ? item.practiceDates.indexOf(day) + 1 : undefined})
      } else {
        medals += tiers.length
        rows.push({day, title:item.drill.name, detail:tiers.map(i => MEDAL_LEVEL_NAMES[(i + 1) as MedalLevel]), kind:'medal'})
      }
    }
  }
  const trophies = weeklyQuest(skills, ranks, range.to).trophies.filter(row => inRange(row.date))
  for (const item of trophies) rows.push({day:item.date, title:'Weekly quest complete', detail:item.names, kind:'trophy'})
  rows.sort((a,b) => b.day.localeCompare(a.day))
  return {medals, promotions, trophies:trophies.length, rows}
}

type ReportPoint = { date: string; value: number; reps?: number | null }
type ReportWorkRow = Pick<ExerciseFrequencyFamily, 'name' | 'sessionCount' | 'work'>
type ReportFamily = ReportWorkRow & {
  key?: string
  region?: ExerciseFrequencyFamily['region']
  variants: Array<ReportWorkRow & { key?: string } & Pick<RankedExerciseHistory, 'points'> & Partial<Pick<RankedExerciseHistory, 'sessions'>>>
}
type WorkingSet = { sessionId: string; date: string; weight: number | null; reps: number | null
  pushUp?: { setup: PushUpSetup; added: number | null }
}
/** before: the first session with a recorded working load, the same session the chart starts with. */
type ExerciseRecord = { before?: WorkingSet; sets: WorkingSet[]; bestSingle?: WorkingSet }
type ReportInput = {
  awards?: ReturnType<typeof reportAwards>
  habits?: {label: string; count: number}[]
  name: string; locale: string; today: string; snapshots: RpgSnapshot[]; weightUnit?: WeightUnit
  currentBodyweight?: number | null; range?: AvatarReportRange
  sessionBodyweights?: ReadonlyMap<string, number>; exerciseRecords?: ReadonlyMap<string, ExerciseRecord>; joined?: string
  observed: Partial<StatBlock>; training: TrainingProfile; families: ReportFamily[]; translate: (text: string) => string
}
type Illustration = { filename: string; dataURL: string }
type Score = keyof StatBlock | 'overall' | 'strength'

const loadGuides = new Map(Object.entries(guide))
const normalizedName = (name: string) => name.toLocaleLowerCase('en').replace(/[^\p{L}\p{N}]/gu, '')
const exactMovementNames = new Map<string, string | null>()
for (const [name, id] of [...MOVEMENTS.map(m => [m.name, m.id]), ...Object.entries(MOVEMENT_ALIASES)]) {
  const key = normalizedName(name)
  exactMovementNames.set(key, !exactMovementNames.has(key) || exactMovementNames.get(key) === id ? id : null)
}

function loadGuide(variant: ReportFamily['variants'][number]) {
  const key = variant.key
  const name = variant.points.at(-1)?.topSetName ?? variant.name
  const id = key?.startsWith('movement:') ? key.slice('movement:'.length) : exactMovementNames.get(normalizedName(oneDumbbellBase(name) ?? name))
  const kind = id ? loadGuides.get(id) : undefined
  if (!id || !kind) return null
  const supportQualifier = /[+/]|\b(?:or|support(?:ed)?|assisted|smith|cable|machine|counterweight(?:ed)?)\b/i
  const supported = variant.points.some(point => supportQualifier.test(point.topSetName ?? variant.name))
  return { id, kind: supported ? 'externalOnly' : kind }
}

/** The sessions of a variant that carry a working load, each as its heaviest set. */
function loadedSessions(variant: ReportFamily['variants'][number]): WorkingSet[] {
  return (variant.sessions ?? []).flatMap(({ sessionId, date, heaviestSet }) =>
    heaviestSet ? [{ sessionId, date, weight: heaviestSet.kg, reps: heaviestSet.reps }] : [])
}

function recordSet(sets: WorkingSet[]): WorkingSet | undefined {
  const index = recordIndex(sets.map(set => ({ kg: set.weight ?? 0, reps: set.reps })))
  return index == null ? undefined : sets[index]
}

function validMass(kg: unknown): kg is number {
  return typeof kg === 'number' && Number.isFinite(kg) && kg >= 10 && kg <= 500
}

export function reportSessionBodyweights(data: AppData, through: string): Map<string, number> {
  const owner = data.profile?.user_id
  type Weight = { kg: number; priority: number; time: number; imported: string; id: string }
  const days = new Map<string, Weight[]>()
  function add(date: string, record: Weight) {
    if (!isIsoDate(date) || date > through || !validMass(record.kg)) return
    const values = days.get(date) ?? []
    values.push(record)
    days.set(date, values)
  }
  for (const [priority, rows] of [data.daily_logs, data.health_metrics].entries()) {
    for (const row of rows) {
      if (row.user_id === owner && validMass(row.weight_kg)) add(row.date, {
        kg: row.weight_kg, priority: priority + 1, time: -Infinity, imported: '', id: row.id,
      })
    }
  }
  const evidence = data.fitness_evidence.filter(row => row.user_id === owner)
  const superseded = new Set(evidence.map(row => row.supersedes_id))
  for (const row of evidence) {
    const time = Date.parse(row.measured_at)
    if (row.metric === 'body_mass' && row.unit === 'kg' && !superseded.has(row.id) && Number.isFinite(time)) {
      add(row.measured_at.slice(0,10), { kg: row.value, priority: 0, time, imported: row.imported_at, id: row.id })
    }
  }
  for (const values of days.values()) values.sort((a,b) => b.priority - a.priority || b.time - a.time
    || b.imported.localeCompare(a.imported) || b.id.localeCompare(a.id))

  const dates = [...days.keys()].sort()
  const result = new Map<string, number>()
  const sessions = finishedWorkouts(owner, data.workout_sessions).filter(s => s.date <= through && isIsoDate(s.date))
    .sort((a,b) => a.date.localeCompare(b.date))
  let day = 0
  let previous: number | undefined
  for (const session of sessions) {
    while (day < dates.length && dates[day] < session.date) previous = days.get(dates[day++])![0].kg
    const start = Date.parse(session.started_at ?? session.completed_at ?? '')
    const sameDay = days.get(session.date)?.find(weight => weight.time === -Infinity || weight.time <= start)
    const kg = sameDay?.kg ?? previous
    if (kg != null) result.set(session.id, kg)
  }
  return result
}

export function reportExerciseRecords(data: AppData, range: { from: string; to: string }): Map<string, ExerciseRecord> {
  const sessionTime = (session: AppData['workout_sessions'][number]) =>
    Date.parse(session.started_at ?? session.completed_at ?? '') || 0
  const observations = [...performedWorkoutObservations(data, { from: '0001-01-01', to: range.to })]
    .filter(o => o.repBased
      && (o.movement.descriptor.kind === 'strength' || o.movement.descriptor.kind === 'bodyweight'))
    .sort((a,b) => a.session.date.localeCompare(b.session.date)
      || sessionTime(a.session) - sessionTime(b.session)
      || a.session.id.localeCompare(b.session.id) || a.log.set_no - b.log.set_no || a.log.id.localeCompare(b.log.id))
  const firstLoads = new Map(buildExerciseFamilies(data, { from: '0001-01-01', to: range.to })
    .flatMap(family => family.variants.flatMap(variant => {
      const first = loadedSessions(variant)[0]
      return first ? [[variant.key, first] as const] : []
    })))
  const records = new Map<string, ExerciseRecord>()
  for (const { movement, session, reps, loggedKg: weight } of observations) {
    const setup = movement.pushUpSetup
    if (!movement.measuresExternalWeight && !setup) continue
    const added = weight != null && Number.isFinite(weight) && weight >= 0 ? weight : null
    const set: WorkingSet = { sessionId: session.id, date: session.date, reps,
      weight: movement.measuresExternalWeight ? added : null }
    if (setup && reps != null && (weight == null || added != null)) {
      set.pushUp = { setup, added }
    }
    const record: ExerciseRecord = records.get(movement.key) ?? { before: firstLoads.get(movement.key), sets: [] }
    records.set(movement.key, record)
    if (session.date < range.from) continue
    record.sets.push(set)
    if (reps === 1 && set.weight != null && set.weight > (record.bestSingle?.weight ?? 0)) record.bestSingle = set
  }
  return records
}

export function reportBodyweight(data: AppData, today: string): number | null {
  const profile = weighedProfile(data, today)
  if (!profile || !validMass(profile.weight_kg)) return null
  if (profile.weight_kg !== 70 || bespokeProtocolFor(profile)) return profile.weight_kg
  // A new database profile defaults to 70 kg even when nobody has entered a weight.
  const recorded = (row: { user_id: string; date: string; weight_kg: number | null }) =>
    row.user_id === profile.user_id && isIsoDate(row.date) && row.date <= today && row.weight_kg === profile.weight_kg
  if (data.daily_logs.some(recorded) || data.health_metrics.some(recorded)) return profile.weight_kg
  const owned = data.fitness_evidence.filter(row => row.user_id === profile.user_id)
  const superseded = new Set(owned.map(row => row.supersedes_id))
  return owned.some(row => row.metric === 'body_mass' && row.unit === 'kg' && row.value === profile.weight_kg
    && !superseded.has(row.id) && isIsoDate(row.measured_at.slice(0,10)) && row.measured_at.slice(0,10) <= today) ? profile.weight_kg : null
}

const scoreLabels: Record<Score, string> = {
  overall: 'Overall Fitness Level', health: 'Health', joint: 'Joint Health Balance',
  flexibility: 'Body Flexibility', endurance: 'Endurance', strength: 'Strength',
  strength_lower: 'Lower Body Strength', strength_core: 'Core Strength', strength_upper: 'Upper Body Strength',
}

function escape(value: string) {
  return value.replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!))
}

export function avatarReportHTML(options: ReportInput, illustration?: Illustration, legArt: ReadonlyMap<string, string> = new Map()) {
  const { name, locale, snapshots, observed, families, training, today, translate } = options
  const t = (s: string) => escape(translate(s))
  const fmt = new Intl.NumberFormat(locale, { maximumFractionDigits: 1 })
  const bodyMass = (kg: number) => `${fmt.format(weightFromKg(kg, options.weightUnit ?? 'kg'))} ${options.weightUnit ?? 'kg'}`
  const dates = new Intl.DateTimeFormat(locale, { month: 'short', day: 'numeric', year: 'numeric', timeZone: 'UTC', calendar: 'gregory' })
  const stamp = (d: string) => dates.format(new Date(d + 'T12:00:00Z'))
  const repCount = (n: number) => fmt.format(n) + ' ' + t(n === 1 ? 'rep' : 'reps')
  const metric = (p: ReportPoint, unit: string) => (p.reps != null && p.reps > 0 ? repCount(p.reps) + ' × ' : '') + fmt.format(p.value) + unit
  const chart = (series: ReportPoint[], unit: string, label: string, perSession = false, zeroIsBodyweight = false) => {
    if (series.length < 2) return ''
    const repAxis = perSession && series.every(p => p.value === series[0].value && p.reps != null)
      && series.some(p => p.reps !== series[0].reps)
    const ordinate = (p: ReportPoint) => repAxis ? p.reps! : p.value
    const max = unit ? series.reduce((peak, p) => Math.max(peak, ordinate(p)), 0) : 100
    const caption = repAxis ? formatCopy(t('Reps at %@'), fmt.format(series[0].value) + unit) : ''
    const axis = datedChartAxis(series.map(point => point.date), locale)
    const positions = perSession ? distinctSessionPositions(axis.positions) : axis.positions
    const pointLabel = (index: number) => (perSession ? '#' + fmt.format(index + 1) + ' · ' : '')
      + stamp(series[index].date) + ' · ' + (zeroIsBodyweight && series[index].value === 0
        ? [series[index].reps && repCount(series[index].reps!), t('Bodyweight only')].filter(Boolean).join(' · ') : metric(series[index], unit))
    const plotX = (fraction: number) => 48 + 406 * fraction
    const xy = series.map((p, i) => [
      plotX(positions[i]),
      max ? 55 - 45 * ordinate(p) / max : 55,
    ].map(v => v.toFixed(1)))

    return `${caption ? `<b>${caption}</b>` : ''}<svg role="img" aria-label="${caption || label}" viewBox="0 0 490 82">
      <path d="M48 10H468 M48 32H468 M48 55H468" fill="none" stroke="#ddd9ec" stroke-dasharray="3 5"/>
      <g font-size="11" fill="#584d69"><text x="0" y="13">${fmt.format(max)}</text><text x="0" y="58">0</text></g>
      <polyline points="${xy.map(pair => pair.join(',')).join(' ')}" fill="none" stroke="#733fc1" stroke-width="3" stroke-linejoin="round" stroke-linecap="round"/>
      ${xy.map(([x,y],i) => `<circle cx="${x}" cy="${y}" r="${i === xy.length - 1 ? 3.8 : 2.6}" fill="#512790"><title>${pointLabel(i)}</title></circle>`).join('')}
      ${axis.ticks.map(tick => `<text x="${plotX(tick.fraction)}" y="77" text-anchor="middle" font-size="11" fill="#584d69">${tick.label}</text>`).join('')}</svg>
      <div class="ends"><span>${pointLabel(0)}</span>${series.length > 1 ? `<span>${pointLabel(series.length - 1)}</span>` : ''}</div>`
  }
  const tiles = Object.entries(scoreLabels).flatMap(([key, label]) => {
    const points = snapshots.flatMap(s => {
      const value = s[key as Score]
      return value != null && Number.isFinite(value) ? [{ date: s.date, value }] : []
    })
    const value = points.at(-1)?.value ?? observed[key as keyof StatBlock]
    if (value == null || !Number.isFinite(value)) return []
    return [`<article><h3>${t(label)}</h3><b class="score">${fmt.format(value)}<small> / 100</small></b>${chart(points,'',t(label))}</article>`]
  })
  function repsTotal(work: RecordedWork) {
    return work.recordedReps == null ? null : fmt.format(work.recordedReps) + (work.missingReps ? '*' : '')
  }
  function volumeTotal(work: RecordedWork) {
    return work.liftedKg == null ? null : formattedMass(work.liftedKg, locale, work.missingVolume)
  }
  function setLabel(set: WorkingSet) {
    return [set.reps != null && repCount(set.reps), set.weight != null && fmt.format(set.weight) + ' kg'].filter(Boolean).join(' × ')
  }
  // The load typed is one dumbbell's, so a pair reads "2 × 18 kg".
  function addedLoad(kg: number, dumbbells: number) {
    return (dumbbells > 1 && kg > 0 ? fmt.format(dumbbells) + ' × ' : '') + fmt.format(kg) + ' kg'
  }
  function personalRecord(set: WorkingSet, combinedKg?: number | null, single?: WorkingSet, dumbbells = 1) {
    const value = (label: string, kg: number | null, added = false) =>
      `<div><dt>${t(label)}</dt><dd>${kg == null ? '&ndash;' : added ? addedLoad(kg, dumbbells) : fmt.format(kg) + ' kg'}</dd></div>`
    const detail = [set.reps != null && repCount(set.reps), stamp(set.date),
      options.range && !options.range.allTime && t('Best in range')].filter(Boolean).join(' · ')
    return `<section class="personal-record"><h4>${t('Personal record')}</h4><p>${detail}</p>
      <dl>${value('Added weight', set.weight, true)}${combinedKg !== undefined ? value('Body + load', combinedKg) : ''}</dl>
      ${single && single !== set
        ? `<p class="single-record"><b>${t('Best single')}</b> · ${setLabel(single)} · ${stamp(single.date)}</p>` : ''}</section>`
  }
  function workingLeg(variant: ReportFamily['variants'][number], record: ExerciseRecord) {
    const load = loadGuide(variant)
    // Before, after and the record all come from sessions with a recorded working load, like the chart.
    const eligible = loadedSessions(variant)
    const before = record.before, latest = eligible.at(-1)
    if (!load || !before || !latest) return ''
    const kind = load.kind
    const dumbbells = dumbbellsMoved(variant.name, load.id)
    function bodyFor(set: WorkingSet) {
      const mass = options.sessionBodyweights?.get(set.sessionId)
      if (validMass(mass)) return mass
      return set.date === today && validMass(options.currentBodyweight) ? options.currentBodyweight : null
    }
    function combined(set: WorkingSet) {
      const body = bodyFor(set)
      return kind !== 'externalOnly' && body != null && set.weight != null ? body + set.weight * dumbbells : null
    }
    // A personal record is the heaviest working load (then most reps); bodyweight changes cannot set one.
    const best = recordSet(eligible)
    const art = legArt.get(load.id)
    const image = art?.startsWith('data:image/webp;base64,') ? `<img alt="" src="${escape(art)}">` : ''
    function stage(label: 'Before' | 'After', set: WorkingSet) {
      const total = combined(set)
      const body = bodyFor(set)
      const added = set.weight
      const values: [string,string | null,string?][] = [['Added weight', added == null ? null : addedLoad(added, dumbbells)]]
      if (kind !== 'externalOnly') {
        const breakdown = total != null && body != null && added != null ? fmt.format(body) + ' + ' + addedLoad(added, dumbbells) : undefined
        values.push(['Body + load', total == null ? null : fmt.format(total) + ' kg', breakdown])
      }
      const reps = set.reps != null ? repCount(set.reps) : ''
      return `<div class="leg-stage"><div class="leg-dates"><h5>${t(label)}</h5>
        <time datetime="${escape(set.date)}">${stamp(set.date)}</time>${reps ? `<span>${reps}</span>` : ''}
        ${label === 'Before' && isIsoDate(options.joined) ? `<small>${t('Joined FITR MAX')} · ${stamp(options.joined)}</small>` : ''}</div>
        ${image}<dl>${values.map(([key,value,detail]) =>
          `<div><dt>${t(key)}</dt><dd>${value ?? '&ndash;'}</dd>${detail ? `<small>${detail}</small>` : ''}</div>`).join('')}</dl></div>`
    }
    return `<aside class="leg-load"><h4>${t('Working leg')}</h4><div class="leg-stages">${stage('Before',before)}${stage('After',latest)}</div>
      ${load.kind === 'sharedSupport' ? `<p class="leg-note">${t('The share on each foot varies with stance and support.')}</p>` : ''}
      ${best ? personalRecord(best, kind === 'externalOnly' ? undefined : combined(best), record.bestSingle, dumbbells) : ''}</aside>`
  }
  function pushUpSessions(record?: ExerciseRecord) {
    const sessions = new Map<string, WorkingSet>()
    for (const set of record?.sets ?? []) {
      if (!set.pushUp) continue
      const saved = sessions.get(set.sessionId)
      if (!saved || (set.pushUp.added ?? -1) > (saved.pushUp?.added ?? -1)
          || (set.pushUp.added === saved.pushUp?.added && (set.reps ?? 0) > (saved.reps ?? 0))) sessions.set(set.sessionId, set)
    }
    return [...sessions.values()]
  }
  function pushUpPanel(sessions: WorkingSet[]) {
    const estimates = sessions.filter(set => set.pushUp?.setup === 'floor' || set.pushUp?.setup === 'alternative').map(set => {
      const measured = options.sessionBodyweights?.get(set.sessionId)
      const body = validMass(measured) ? measured : options.currentBodyweight
      if (!validMass(body)) return null
      const { setup, added } = set.pushUp!
      if (added != null && added > pushUpGuide.maxStudiedAddedKg) return null
      const fromBody = pushUpGuide.bodyweightFraction * body
      const kg = fromBody + pushUpGuide.addedWeightFraction * (added ?? 0)
      return { set, body, fromBody, kg, added, floorReference: setup === 'alternative', currentMass: !validMass(measured) }
    })
    if (!estimates.some(Boolean)) return ''
    type Estimate = NonNullable<typeof estimates[number]>
    function stage(label: string, e: Estimate, isRecord = false) {
      const detail = [e.currentMass ? t('At current bodyweight') : '', e.floorReference ? t('Level-floor reference') : '',
        e.added == null ? t('Added weight not recorded') : ''].filter(Boolean).join(' · ')
      return `<div><b>${t(label)}${isRecord ? ' · ' + t('Personal record') : ''}</b><time datetime="${escape(e.set.date)}">${stamp(e.set.date)}</time>
        <span>${t('Bodyweight')} ${bodyMass(e.body)}</span><b>${t('Without backpack')}</b><strong>≈ ${fmt.format(Math.round(e.fromBody))} kg</strong>
        ${e.added == null ? '' : e.added === 0 ? `<span>${t('Bodyweight only')}</span>` : `<b>${t('With backpack')}</b><strong>≈ ${fmt.format(Math.round(e.kg))} kg</strong><span>${t('Added weight')} ${fmt.format(e.added)} kg</span>`}
        ${detail ? `<small>${detail}</small>` : ''}</div>`
    }
    const first = estimates[0], latest = estimates.at(-1)
    // The record is the heaviest added load, as on the chart; a heavier body on another day cannot set one.
    const dated = estimates.filter((e): e is Estimate => e != null && !e.currentMass && !e.floorReference && e.added != null)
    const peak = recordIndex(dated.map(e => ({ kg: e.added!, reps: e.set.reps })))
    const best = peak == null ? null : dated[peak]
    const stages = [first && first !== latest && stage('First', first, first === best), latest && stage('Latest', latest, latest === best),
      best && best !== first && best !== latest && stage('Personal record', best)].filter(Boolean)
    if (!stages.length) return ''
    return `<aside class="push-load"><h4>${t('Estimated load at the hands')}</h4><div>${stages.join('')}</div></aside>`
  }
  function bodyweightReferencePanel(sessions: WorkingSet[]) {
    const sets = sessions.filter(set => set.pushUp && set.pushUp.setup !== 'floor')
    if (!sets.length) return ''
    const dated = [...sets].reverse().find(set => validMass(options.sessionBodyweights?.get(set.sessionId)))
    const body = dated ? options.sessionBodyweights!.get(dated.sessionId) : options.currentBodyweight
    if (!validMass(body)) return ''
    const date = dated ? stamp(dated.date) : t('At current bodyweight')
    const last = sets[sets.length - 1]
    const unknown = last.pushUp?.added == null ? `<small>${t('Latest')} · ${stamp(last.date)} · ${t('Added weight not recorded')}</small>` : ''
    const details = `<p>${t('Bodyweight')} ${bodyMass(body)} · ${t('Without backpack')} · ${date}</p>${unknown}`
    const narrow = (dated ?? sets[0]).pushUp?.setup === 'narrow'
    function heights(body: number, added?: number) {
      const levels = added == null ? pushUpGuide.feetElevatedReferences : pushUpGuide.feetElevatedStaticReferences
      return levels.map(({heightCm, bodyweightFraction}) => {
        const kg = body * bodyweightFraction + (added ?? 0) * pushUpGuide.addedWeightFraction
        return `<div><b>${fmt.format(Math.round(heightCm))} cm</b><strong>≈ ${fmt.format(Math.round(kg))} kg</strong></div>`
      }).join('')
    }
    const unweighted = narrow
      ? `<aside class="push-load narrow"><h4>${t('Narrow-grip reference · Half shoulder width')}</h4>${details}
          <strong>≈ ${fmt.format(Math.round(body * pushUpGuide.narrowGripBodyweightFraction))} kg</strong></aside>`
      : `<aside class="push-load elevated"><h4>${t('Feet elevated · Peak load from bodyweight')}</h4>
          ${details}<small>${t('Reference heights')}</small><div>${heights(body)}</div></aside>`
    const weighted = sets.flatMap(set => {
      const added = set.pushUp?.added
      if (added == null || added <= 0 || added > pushUpGuide.maxStudiedAddedKg) return []
      const datedMass = options.sessionBodyweights?.get(set.sessionId)
      const mass = validMass(datedMass) ? datedMass : options.currentBodyweight
      if (!validMass(mass)) return []
      return [{ set, mass, added, fallback: !validMass(datedMass) }]
    })
    const endpoints = weighted.length > 1 ? [weighted[0], weighted[weighted.length - 1]] : weighted
    if (!endpoints.length) return unweighted
    const model = endpoints.map(({set, mass, added, fallback}, i) => {
      const figure = narrow
        ? `<strong>≈ ${fmt.format(Math.round(mass * pushUpGuide.narrowGripBodyweightFraction + added * pushUpGuide.addedWeightFraction))} kg</strong>`
        : `<div class="height-models">${heights(mass, added)}</div>`
      return `<div><b>${t(i === 0 && endpoints.length > 1 ? 'First' : 'Latest')} · ${stamp(set.date)}</b>
        <span>${t('Bodyweight')} ${bodyMass(mass)} · ${t('Added weight')} ${fmt.format(added)} kg</span>
        ${fallback ? `<small>${t('At current bodyweight')}</small>` : ''}${figure}</div>`
    })
    return unweighted + `<aside class="push-load setup-model"><h4>${t('With backpack')}</h4>
      <p>${t(narrow ? 'Narrow-grip reference · Half shoulder width' : 'Reference heights')}</p><div>${model.join('')}</div></aside>`
  }
  const regionNames = { lower: 'Lower body', upper: 'Upper body', core: 'Core', other: 'Other' }
  const repRows: string[] = []
  const lifts = families.flatMap(family => family.variants.flatMap(variant => {
    const record = options.exerciseRecords?.get(variant.key ?? '')
    const loads = workingLoads(variant)
    const points: ReportPoint[] = loads.map(load => ({ date: load.date, value: load.kg, reps: load.reps }))
    const { title, subtitle } = exerciseChartTitle(family, variant.name, t)
    const bodyRegion = family.region ? `<p class="body-region">${t(regionNames[family.region])}</p>` : ''
    const heading = [title, subtitle].filter(Boolean).join(' · ')
    const pushUps = pushUpSessions(record)
    const bodyweightSets = record?.sets.filter(set => set.pushUp?.added === 0 && (set.reps ?? 0) > 0) ?? []
    const performed = bodyweightSets.length ? `<p class="bodyweight-sets"><b>${t('Bodyweight only')}</b> · ${t('Performed sets')} ${fmt.format(bodyweightSets.length)} · ${repCount(bodyweightSets.reduce((sum,set) => sum + set.reps!, 0))}</p>` : ''
    let hands = performed + bodyweightReferencePanel(pushUps) + pushUpPanel(pushUps)
    if (points.length < 2) {
      const sessions = variant.sessions?.filter(({work}) => !work.missingReps && (work.recordedReps ?? 0) > 0) ?? []
      if (sessions.length >= 2) {
        const cells = [sessions[0], sessions[sessions.length - 1]].map(({work, date}) =>
          `<td><b>${fmt.format(work.recordedReps!)}</b><time datetime="${escape(date)}">${stamp(date)}</time></td>`)
        repRows.push(`<tr><th scope="row">${bodyRegion}${heading}</th>${cells.join('')}</tr>`)
        if (hands) {
          repRows.push(`<tr><td colspan="3">${hands}</td></tr>`)
          hands = ''
        }
      }
    }
    const leg = record ? workingLeg(variant, record) : ''
    if (points.length < 2 && !leg && !record?.bestSingle && !hands) return []
    const best = !leg && record ? recordSet(loadedSessions(variant).filter(set => (set.weight ?? 0) > 0)) : undefined
    const card = leg || (best ? personalRecord(best, undefined, record?.bestSingle) : '')
    const peak = card ? null : recordIndex(loads)
    const chartBest = peak != null && points[peak]
    const reps = repsTotal(variant.work)
    const volume = volumeTotal(variant.work)
    const stats = [
      reps && `<div><dt>${t('Recorded reps')}</dt><dd>${reps}</dd></div>`,
      volume && `<div><dt>${t('Lifted volume')}</dt><dd>${volume}</dd></div>`,
    ].join('')
    const change = points.length >= 2 ? points[points.length - 1].value - points[0].value : null
    const first = points[0], last = points.at(-1)
    const repDelta = change === 0 && first.reps && last?.reps ? last.reps - first.reps : 0
    const gain = repDelta ? (repDelta > 0 ? '+' : '−') + repCount(Math.abs(repDelta))
      : change == null ? '' : (change > 0 ? '+' : '') + fmt.format(change) + ' kg'
    const later = last && variant.sessions?.some(s => s.date > last.date)
    return [{ change, name: variant.name, html: `<article>${bodyRegion}<h3>${heading}</h3>
      ${chart(points, ' kg', t(variant.name), true, pushUps.length > 0)}
      ${gain ? `<p class="load-change">${t(repDelta ? 'Same weight' : 'Load change')} · <strong>${gain}</strong></p>` : ''}
      ${gain && later && last ? `<p>${formatCopy(t('Last recorded load · %@'), stamp(last.date))}</p>` : ''}
      ${chartBest ? `<p>${t(options.range && !options.range.allTime ? 'Best in range' : 'Personal best')} · <strong>${metric(chartBest, ' kg')}</strong></p>` : ''}
      ${hands}${stats ? `<dl>${stats}</dl>` : ''}${card}</article>` }]
  })).sort((a,b) => {
    if (a.change === null || b.change === null) return Number(a.change === null) - Number(b.change === null) || a.name.localeCompare(b.name, locale)
    return Math.abs(b.change) - Math.abs(a.change) || b.change - a.change || a.name.localeCompare(b.name, locale)
  })
  const total = totalRecordedWork(families)
  const object = liftedMassCaption(total.liftedKg ?? 0, locale, translate)
  const hero = heroLiftCaption(total.liftedKg ?? 0, locale, translate)
  const picture = object && illustration?.filename === object.artwork && illustration.dataURL.startsWith('data:image/webp;base64,')
    ? `<img class="award-art" alt="" src="${escape(illustration.dataURL)}">` : ''
  const analogy = object || hero ? `<div class="comparison">${picture}<div>
    ${object ? `<h4><a href="${escape(object.source)}">${escape(object.caption)}</a></h4><p class="fact"><a href="${escape(object.factSource)}">${escape(object.fact)}</a></p>` : ''}
    ${hero ? `<p class="hero"><a href="${escape(hero.source)}">${escape(hero.caption)}</a></p>` : ''}</div></div>` : ''
  const volume = volumeTotal(total)
  const volumePanel = volume == null ? '' : `<article class="volume-panel"><h3>${t('Lifted volume')}</h3><b class="score">${volume}</b>${analogy}</article>`
  const totals: Array<[string, string | null]> = [
    ['Performed sets', total.sets ? fmt.format(total.sets) : null],
    ['Recorded reps', repsTotal(total)],
  ]
  const totalTiles = totals.flatMap(([label, value]) => value == null ? [] : [
    `<article><h3>${t(label)}</h3><b class="score">${value}</b></article>`,
  ])
  const headers = ['Sessions', 'Recorded reps', 'Lifted volume', 'Load per rep'].map(t)
  function workRow(row: ReportWorkRow, rank?: number) {
    const { liftedKg, loadedReps, missingVolume } = row.work
    const partial = missingVolume ? '*' : ''
    const mean = liftedKg != null && loadedReps > 0 ? fmt.format(liftedKg / loadedReps) + ' kg' + partial : '–'
    const values = [fmt.format(row.sessionCount), repsTotal(row.work) ?? '–', volumeTotal(row.work) ?? '–', mean]
    return `<tr class="${rank == null ? 'variant' : 'family'}"><th scope="row">${rank == null ? '' : fmt.format(rank) + '. '}${t(row.name)}</th>${values.map((value,i) =>
      `<td data-label="${headers[i]}"${i === 2 && liftedKg != null ? ` title="${fmt.format(liftedKg)} kg"` : ''}>${value}</td>`).join('')}</tr>`
  }
  const rankings = families.map((family,i) => {
    const showVariants = family.variants.length > 1 || family.variants[0]?.name !== family.name
    return `<tbody>${workRow(family, i + 1)}${showVariants ? family.variants.map(v => workRow(v)).join('') : ''}</tbody>`
  })
  const range = options.range
  const bounds = (from: string, to: string) => stamp(from) + ' – ' + stamp(to)
  const awards = options.awards
  const awardPanel = awards?.rows.length ? `<section class="honours"><h2>${t('Awards & quests')}</h2>
    <div class="honour-totals">${[['Medals',awards.medals], ['New ranks',awards.promotions], ['Weekly trophies',awards.trophies]]
      .map(([label,count]) => `<div><strong>${fmt.format(Number(count))}</strong>${t(String(label))}</div>`).join('')}</div>
    ${awards.rows.map(row => `<article class="${row.kind}"><div class="award-result">${row.reps ? `<strong>${repCount(row.reps)}</strong>` : ''}<time>${stamp(row.day)}</time></div>
      <div><b>${t(row.title)}</b><div>${row.detail.map(t).join(row.kind === 'rank' ? ' → ' : ' · ')}${row.practiceDays
        ? ' · ' + (row.practiceDays === 1 ? t('1 day') : formatCopy(t('%d days'), row.practiceDays)) : ''}</div></div></article>`).join('')}</section>` : ''
  const profileStart = training.from
  const profileDetails = training.workouts ? [
    t('Classified workouts') + ' ' + fmt.format(training.workouts),
    // A weekly rate from less than a week of history would extrapolate, not describe.
    ...(training.days >= 7 ? [t('Workouts per week') + ' ' + fmt.format(training.workouts * 7 / training.days)] : []),
    ...Object.entries(training.counts).filter(([,count]) => count > 0).map(([label,count]) => t(label) + ' ' + fmt.format(count)),
  ].join(' · ') : ''
  return `<!doctype html><html lang="${escape(locale)}"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${t('Avatar report')} · FITR MAX</title><style>
*{box-sizing:border-box}body{margin:0;background:#f7f5fc;color:#271942;font:16px/1.5 system-ui,sans-serif}main{max-width:920px;margin:auto;padding:clamp(16px,4vw,52px)}h1{font-size:clamp(32px,7vw,64px);line-height:1.05;margin:.25em 0}h2{margin:1.6em 0 .45em}h3,p{margin:.25em 0}p,.ends,small{color:#584d69}.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,290px),1fr));gap:12px}article,table{background:white;border:1px solid #ded8e9;border-radius:16px}article{padding:18px;break-inside:avoid}h1,h2,h3,th,p{overflow-wrap:anywhere}.work .family{background:#f8f5fd;font-weight:650}.work .variant th{padding-inline-start:26px;font-weight:400}.work .variant{color:#584d69;font-size:.88em}.work td{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}.work td:nth-child(4){white-space:normal;overflow-wrap:anywhere}.work th:not(:first-child){text-align:right}.work-note{margin-top:.65em;font-size:.85em}@media screen and (max-width:600px){.work,.work tbody{display:block}.work thead{position:absolute;clip-path:inset(50%);width:1px;height:1px;overflow:hidden}.work tr{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));padding:9px 12px;gap:6px}.work tr>th{grid-column:1/-1}.work th,.work td,.work .variant th{padding:0;border:0;text-align:left}.work td:before{display:block;content:attr(data-label);color:#62576b;font-size:.74em;font-weight:400;white-space:normal}.work .variant{padding-inline-start:24px;border-top:1px solid #eee9f3}.work .family{border-top:1px solid #ded8e9}}.score{font-size:1.7em}.score small{font-size:.5em}svg{display:block;width:100%;margin-top:14px}.ends{display:flex;justify-content:space-between;gap:12px;flex-wrap:wrap;font-size:.78em;font-variant-numeric:tabular-nums}.lifts article{border-left:5px solid #ab82dc;margin-bottom:10px}.lifts svg{max-height:130px}table{border-spacing:0;width:100%;margin-top:.75em}td,th{padding:8px 14px;border-bottom:1px solid #eee9f3;text-align:left}td:last-child,th:last-child{text-align:right}thead{background:#f7efca}tr{break-inside:avoid}@page{margin:14mm}@media print{body{background:white;font-size:11pt}main{padding:0}.grid{display:block;columns:2}.grid article{margin-bottom:10px}.lifts>p,h2,h3{break-after:avoid}*{print-color-adjust:exact}}
.totals{grid-template-columns:repeat(auto-fit,minmax(min(100%,135px),1fr))}.totals article{padding:12px 16px}.totals h3{margin:0;font-size:1em}.totals .score{font-size:1.5em}
.volume-panel{background:#eef6f1;border-color:#d1e4da;color:#145442;margin-bottom:12px}.volume-panel h3{margin:0}.volume-panel>.score{display:block;font-size:clamp(2.25em,6vw,3em);line-height:1.1;overflow-wrap:anywhere}
.comparison{display:flex;align-items:flex-start;gap:clamp(12px,3vw,26px);margin-top:10px}.comparison h4{margin:0;font-size:1.2em;overflow-wrap:anywhere}.comparison a{color:inherit;text-decoration:none}.comparison .fact{font-size:.9em}.comparison .hero{font-weight:650;color:#3e3566;margin-top:.55em}.award-art{width:clamp(88px,28%,150px);aspect-ratio:1;object-fit:cover;border-radius:15.52%;flex:none}.profile-details{font-size:.86em;margin:16px 0}.totals-section{break-inside:avoid}
.profile{background:linear-gradient(115deg,#f1eafa,#e2d7f7);border-left:6px solid #7442be;border-radius:0 18px 18px 0;padding:clamp(18px,4vw,32px);break-inside:avoid}
.profile h1{color:#41246b;font-size:clamp(32px,6.8vw,58px);margin:.16em 0 .25em}
.report-range{margin:0 0 8px;font-weight:600}.profile .period{font-size:.82em;font-weight:700;color:#563280}
.profile p{margin:.15em 0}
.masthead{display:flex;align-items:baseline;justify-content:space-between;flex-wrap:wrap;gap:4px 16px;margin-bottom:12px}
.masthead strong{letter-spacing:.12em}.masthead p{font-size:.88em}
.lifts dl{display:flex;flex-wrap:wrap;gap:4px 22px;margin:10px 0 0;padding-top:8px;border-top:1px solid #e6e0ed}
.lifts dl div{display:flex;gap:6px;align-items:baseline}.lifts dt{color:#584d69;font-size:.82em}.lifts dd{font-weight:700;margin:0}
.lifts>p{margin-bottom:8px}.body-region{font-size:.9em;font-weight:650;color:#563280}.rep-progress th,.rep-progress td{text-align:start;vertical-align:top}.rep-progress time{display:block;font-size:.85em;color:#584d69}.lifts h3{font-size:1.35em;line-height:1.25}.lifts dl{margin:14px 0 0;padding:12px 0 0;gap:8px 28px}
.leg-load{background:#edf5f1;border-radius:14px;margin-top:16px;padding:12px}.leg-load h4{margin:4px 0 18px;font-size:1.8rem;line-height:1.2;font-weight:800}.leg-stages{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.leg-stage{display:grid;grid-template-rows:subgrid;grid-row:span 3;row-gap:0;border-radius:12px;background:#fff;padding:12px}.leg-stage .leg-dates{grid-row:1}.leg-stage img{grid-row:2}.leg-stage dl{grid-row:3}.leg-stage+.leg-stage{background:#d9efe6}.leg-dates{min-height:4.3em}.leg-stage h5{margin:0 0 8px;font-size:1.45rem;line-height:1.1;font-weight:850;text-transform:uppercase;letter-spacing:.04em}.leg-dates time{display:block;font-size:1.1rem;line-height:1.3;font-weight:650;margin-bottom:6px;color:#122729}.leg-stage small{display:block;font-size:.76em;color:#425e55}.leg-stage img{display:block;width:100%;height:116px;object-fit:contain;margin:8px 0}.leg-stage dl{display:grid;align-content:start;margin:8px 0 0;border:0;padding:0;gap:12px}.leg-stage dl div{display:block}.leg-stage dt{font-size:1rem;line-height:1.25;font-weight:650;color:#183633}.leg-stage dd{font-size:1.25rem;font-weight:700}.leg-stage dl div:nth-child(2) dd{font-size:1.5rem;color:#00695c}.leg-note{font-size:.8em;margin:8px 0}
.push-load{margin-top:12px;padding:14px 18px;background:#eef6f1;border-radius:12px;break-inside:avoid}.push-load h4{font-size:1.1em;margin:0 0 8px}.push-load>div{display:flex;flex-wrap:wrap;gap:12px 30px}.push-load time,.push-load span,.push-load small{display:block;font-size:.85em}.height-models{display:flex;gap:1rem}.push-load strong{display:block;font-size:1.4em;color:#145442}
.personal-record{margin-top:14px;padding:clamp(14px,3vw,24px);background:#ecf7f2;color:#183633;border-radius:12px;break-inside:avoid;overflow-wrap:anywhere}
.personal-record h4{margin:0;font-size:clamp(1.5rem,4vw,2.2rem);line-height:1.1;letter-spacing:.025em;text-transform:uppercase}.personal-record p,.personal-record dt{color:#35584e}
.personal-record dl{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,140px),1fr));border-color:#c7dfd4;margin:12px 0 0;padding:10px 0 0;gap:10px}
.personal-record dl div{display:block}.personal-record dt{font-size:.9em}.personal-record dd{color:#145442;font-size:clamp(1.5rem,4vw,2.2rem);line-height:1.15}.single-record{margin-top:12px}
.honour-totals{display:grid;grid-template-columns:repeat(3,1fr);border-radius:20px;background:linear-gradient(110deg,#05211c,#075c53,#18284d);color:white;padding:20px;text-align:center;gap:8px;break-inside:avoid;print-color-adjust:exact}.honour-totals strong{display:block;font-size:2.2em}.honours article{display:flex;align-items:center;justify-content:space-between;gap:12px;margin-top:10px;break-inside:avoid;background:white;border-left:5px solid #09816c}.honours .trophy{background:#fff4da;border-color:#c78000}.honours .rank{background:#f1eeff;border-color:#7154cb}.award-result{order:1;text-align:right;white-space:nowrap}.award-result strong{display:block;font-size:1.5em;color:#5140b8}.honours time{font-size:.9em}
@media print{.award-art{width:27mm}.leg-stage img{height:24mm}}
@media screen and (max-width:600px){svg text{font-size:17px}.profile p:not(.period){font-size:.9em}.lifts article{padding:14px}.ends{gap:2px 10px}}
@media print{.profile{padding:14px 20px}.profile h1{font-size:29pt}.totals{display:flex;columns:auto;align-items:flex-start}.totals article{flex:1;min-width:0}}
</style><main><div class="masthead"><strong>FITR MAX · ${t('Avatar report')}</strong><p>${escape(name)} · ${stamp(today)}</p></div>
${range && (range.allTime || profileStart !== range.from) ? `<p class="report-range">${t(range.allTime ? 'All time' : 'Date range')} · ${bounds(range.from, range.to)}</p>` : ''}
<header class="profile"><p class="period">${t(training.period ? 'Training profile' : '90-day training profile')}${range ? ' · ' + bounds(profileStart, range.to) : ''}</p><h1>${t(athleteTitle(training))}</h1></header>
${volumePanel || totalTiles.length ? `<section class="totals-section"><h2>${t(range && !range.allTime ? 'Training totals' : 'All-time training totals')}</h2>${volumePanel}${totalTiles.length ? `<div class="grid totals">${totalTiles.join('')}</div>` : ''}</section>` : ''}
${profileDetails ? `<p class="profile-details">${profileDetails}</p>` : ''}

${awardPanel}
${total.missingReps || total.missingVolume ? `<p class="work-note">* ${t('Incomplete records')}</p>` : ''}
${lifts.length ? `<section class="lifts"><h2>${t('Recorded load')}</h2><p>${t('Heaviest recorded set per session, in kilograms.')}</p>${lifts.map(lift => lift.html).join('')}</section>` : ''}
${repRows.length ? `<section class="rep-progress"><h2>${t('Reps per session')}</h2><table><thead><tr><th>${t('Exercise')}</th><th>${t('First')}</th><th>${t('Latest')}</th></tr></thead><tbody>${repRows.join('')}</tbody></table></section>` : ''}
${options.habits?.length ? `<section><h2>${t('Training habits')}</h2><div class="grid totals">${options.habits.map(({label,count}) =>
  `<article><h3>${t(label)}</h3><b class="score">${count === 1 ? t('1 day') : formatCopy(t('%d days'), count)}</b></article>`).join('')}</div></section>` : ''}
${tiles.length ? `<section><h2>${t('Stats')}</h2><p>${t('Legacy game scores. Not medical measurements.')}</p><div class="grid">${tiles.join('')}</div></section>` : ''}
${rankings.length ? `<section><h2>${t('Most trained exercises')}</h2><p>${t('Each completed workout counts once per exercise family.')}</p>${total.repsBeyondTyped || total.volumeBeyondTyped ? `<p class="work-note">${t('Each dumbbell and each side counts.')}</p>` : ''}<table class="work"><thead><tr><th>${t('Exercise')}</th>${headers.map(label => `<th>${label}</th>`).join('')}</tr></thead>${rankings.join('')}</table></section>` : ''}</main></html>`
}

async function embeddedWebP(url: string) {
  try {
    const response = await fetch(url, { signal: AbortSignal.timeout(8000) })
    if (!response.ok) return
    const bytes = new Uint8Array(await response.arrayBuffer())
    const tag = (from: number) => String.fromCharCode(...bytes.subarray(from, from + 4))
    if (tag(0) === 'RIFF' && tag(8) === 'WEBP') {
      return 'data:image/webp;base64,' + btoa(Array.from(bytes, byte => String.fromCharCode(byte)).join(''))
    }
  } catch {
    // An unavailable illustration leaves a complete text report.
  }
}

export async function downloadableAvatarReport(options: ReportInput, baseURL: string) {
  const kg = totalRecordedWork(options.families).liftedKg
  const filename = kg == null ? undefined : liftedMassCaption(kg, options.locale, options.translate)?.artwork
  const ids = new Set(options.families.flatMap(family => family.variants.flatMap(variant => {
    const load = options.exerciseRecords?.get(variant.key ?? '')?.sets.length ? loadGuide(variant) : null
    return load ? [load.id] : []
  })))
  const [award, anatomy] = await Promise.all([
    filename && /^[a-z0-9-]+\.webp$/.test(filename) ? embeddedWebP(baseURL + 'award-objects/' + filename) : undefined,
    Promise.all([...ids].map(async id => [id, await embeddedWebP(baseURL + 'leg-anatomy/' + id + '.webp')] as const)),
  ])
  return avatarReportHTML(options, filename && award ? { filename, dataURL: award } : undefined,
    new Map(anatomy.filter((entry): entry is readonly [string, string] => entry[1] != null)))
}
