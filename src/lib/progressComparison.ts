import type { IntroLanguage } from './introLanguage'
import { formatProgressPhotoMoment, progressFramingMode, type ComparisonView, type ComparisonViews, type ProgressPhoto } from './progressPhoto.ts'
import { resolveHydrationDay, type HydrationEvent } from './hydrationLedger.ts'
import { shownWeight, type WeightUnit } from './simpleMode.ts'
import { buildExerciseFamilies, recordIndex, workingLoads } from './strengthProgress.ts'
import { APP_NAME } from './brand.ts'
import { joinedDay, orbitStandIns, type ProfileRun } from './trainingProfile.ts'
import { romanianJoint } from './translations.ts'
import type { AppData, Settings } from './types'
import { workoutInsights } from './workoutInsights.ts'

export type ProgressExportMode = NonNullable<Settings['addons']['comparison_export_mode']>

export function resolveProgressExportMode(value: unknown): ProgressExportMode {
  return value === 'minimal' ? 'minimal' : 'detailed'
}

/** includeStats: the person's "Totals on photos" switch; a minimal export never carries them. */
export function progressPosterContent(mode: ProgressExportMode, includeStats = true): {
  stats: boolean
  athlete: boolean
  pose: boolean
  privateFooter: boolean
} {
  const detailed = mode === 'detailed'
  return { stats: detailed && includeStats, athlete: detailed, pose: detailed, privateFooter: detailed }
}

export interface JourneyGain { name: string; kg: number }

/** What it took to get to a photo: the work one person recorded up to and including its day. */
export interface ProgressJourney {
  movedKg: number
  distanceKm: number
  sets: number
  reps: number
  waterMl: number
  /** Finished workouts, a workout and its Watch recording once, as Workout insights counts them. */
  workouts: number
  /** Each lift's best working load minus its first, keyed as the strength history keys it. */
  gains: Record<string, JourneyGain>
}

export const EMPTY_JOURNEY: ProgressJourney = { movedKg: 0, distanceKm: 0, sets: 0, reps: 0, waterMl: 0, workouts: 0, gains: {} }

/** Everything one person recorded up to and including `through`, read through the rules every other total uses:
    Workout insights for the work and the distance, the strength panel for each lift, the nutrition report for water.
    joined: the account's creation time, when the data is the signed-in person's own. */
export function progressJourney({ data, ownerId, through, runs = [], joined }: {
  data: AppData
  ownerId: string
  through: string
  runs?: readonly ProfileRun[]
  joined?: string | null
}): ProgressJourney {
  const joinDay = joinedDay(joined)
  const standIns = orbitStandIns(runs, ownerId)
  // A first Health sync brings in Watch history from before the account; work logged in the app counts whatever its date.
  const importedActivities = joinDay
    ? data.imported_activities.filter((activity) => activity.date >= joinDay || standIns.has(activity.id))
    : data.imported_activities
  const insights = workoutInsights({
    ownerID: ownerId, from: '0000-01-01', to: through, sessions: data.workout_sessions, logs: data.workout_logs,
    exercises: data.exercises, importedActivities, orbitRuns: runs, settings: data.settings,
  })

  const gains: Record<string, JourneyGain> = {}
  for (const family of buildExerciseFamilies({ ...data, profile: { user_id: ownerId } }, { from: '0000-01-01', to: through })) {
    for (const lift of family.variants) {
      const loads = workingLoads(lift)
      const best = recordIndex(loads)
      if (best != null) gains[lift.key] = { name: lift.name, kg: loads[best].kg - loads[0].kg }
    }
  }

  const legacyLitres = new Map<string, number>()
  for (const log of data.daily_logs) {
    if (log.user_id === ownerId && log.date <= through && !legacyLitres.has(log.date)) legacyLitres.set(log.date, log.water_l)
  }
  const events = new Map<string, HydrationEvent[]>()
  for (const event of data.hydration_events) {
    if (event.user_id === ownerId && event.local_date <= through) events.set(event.local_date, [...(events.get(event.local_date) ?? []), event])
  }
  let waterMl = 0
  for (const date of new Set([...legacyLitres.keys(), ...events.keys()])) {
    waterMl += resolveHydrationDay({ ownerID: ownerId, date, events: events.get(date) ?? [], legacyDrinkLiters: legacyLitres.get(date) ?? 0 }).drinkML
  }

  return {
    movedKg: insights.volumeKg ?? 0, distanceKm: insights.distanceKm ?? 0, sets: insights.sets, reps: insights.reps,
    waterMl, workouts: insights.workouts, gains,
  }
}

/** What happened between two photos: each total of the later one minus the earlier one's. */
export function journeyBetween(later: ProgressJourney, earlier: ProgressJourney): ProgressJourney {
  const gains = { ...later.gains }
  for (const [key, gain] of Object.entries(earlier.gains)) {
    const kept = gains[key] ?? { name: gain.name, kg: 0 }
    gains[key] = { name: kept.name, kg: kept.kg - gain.kg }
  }
  return {
    movedKg: later.movedKg - earlier.movedKg, distanceKm: later.distanceKm - earlier.distanceKm, sets: later.sets - earlier.sets,
    reps: later.reps - earlier.reps, waterMl: later.waterMl - earlier.waterMl, workouts: later.workouts - earlier.workouts, gains,
  }
}

/** Strength added across lifts, and the biggest single gain; an exact tie goes to the name that sorts first. */
export function journeyStrength(journey: ProgressJourney): { addedKg: number; lifts: number; biggest: JourneyGain | null } {
  const gains = Object.values(journey.gains)
  const gained = gains.filter((gain) => gain.kg > 0)
  const biggest = gained.reduce<JourneyGain | null>((top, gain) =>
    !top || gain.kg > top.kg || (gain.kg === top.kg && gain.name < top.name) ? gain : top, null)
  return { addedKg: gains.reduce((total, gain) => total + gain.kg, 0), lifts: gained.length, biggest }
}

export interface JourneyFigure {
  kind: 'days' | 'moved' | 'strength' | 'distance' | 'sets' | 'reps' | 'water'
  value: string
  caption: string
  detail?: string
  /** The figure read out whole, units in words. */
  spoken: string
}

const JOURNEY_COPY: Record<IntroLanguage, {
  lifted: string; covered: string; water: string; day: string; days: string; set: string; sets: string; rep: string; reps: string
  lifts: (count: number) => string; biggest: (name: string, gain: string) => string
  /** Tonnes read out, which Intl has no unit for: the number as shown and the plural it takes. */
  tonnes: (number: string, plural: Intl.LDMLPluralRule) => string
}> = {
  en: { lifted: 'lifted', covered: 'covered', water: 'water', day: 'day', days: 'days', set: 'set', sets: 'sets', rep: 'rep', reps: 'reps',
    lifts: (count) => `across ${count} lifts`, biggest: (name, gain) => `Biggest: ${name} ${gain}`,
    tonnes: (number, plural) => `${number} ${plural === 'one' ? 'tonne' : 'tonnes'}` },
  ro: { lifted: 'ridicate', covered: 'parcurși', water: 'apă', day: 'zi', days: 'zile', set: 'set', sets: 'seturi', rep: 'rep.', reps: 'repetări',
    lifts: (count) => `la ${count}${romanianJoint(count)} exerciții`, biggest: (name, gain) => `Cel mai mare salt: ${name} ${gain}`,
    tonnes: (number, plural) => `${number} ${plural === 'one' ? 'tonă' : plural === 'few' ? 'tone' : 'de tone'}` },
  th: { lifted: 'ที่ยก', covered: 'ระยะทาง', water: 'น้ำ', day: 'วัน', days: 'วัน', set: 'เซต', sets: 'เซต', rep: 'ครั้ง', reps: 'ครั้ง',
    lifts: (count) => `ใน ${count} ท่า`, biggest: (name, gain) => `เพิ่มมากที่สุด: ${name} ${gain}`,
    tonnes: (number) => `${number} ตัน` },
}

type Amount = { shown: string; spoken: string }

/** What a photo shows, the work first and `days` before it on a comparison. A total that rounds to nothing is left out.
    translate: a lift's name in the person's language. */
export function journeyFigures(journey: ProgressJourney, language: IntroLanguage,
  { days, translate = (text: string) => text }: { days?: number; translate?: (text: string) => string } = {}): JourneyFigure[] {
  const copy = JOURNEY_COPY[language]
  // One decimal below 100, none above. The no-break space keeps a number on its unit's line.
  const quantity = (value: number, symbol: string, unit: string | typeof copy.tonnes): Amount | null => {
    if (!Number.isFinite(value) || value < 0.05) return null
    const digits = { maximumFractionDigits: value >= 99.95 ? 0 : 1 }
    const number = new Intl.NumberFormat(language, digits).format(value)
    return { shown: number + '\u00A0' + symbol, spoken: typeof unit === 'string'
      ? new Intl.NumberFormat(language, { ...digits, style: 'unit', unit, unitDisplay: 'long' }).format(value)
      : unit(number, new Intl.PluralRules(language, digits).select(value)) }
  }
  const kg = (value: number) => quantity(value, 'kg', 'kilogram')
  const figure = (kind: JourneyFigure['kind'], amount: Amount | null, caption: string, sign = '', detail?: Amount | null): JourneyFigure | null =>
    amount && { kind, value: sign + amount.shown, caption, ...(detail ? { detail: detail.shown } : {}),
      spoken: [`${sign}${amount.spoken} ${caption}`, ...(detail ? [detail.spoken] : [])].join('. ') }
  const count = (value: number, kind: JourneyFigure['kind'], one: string, many: string): JourneyFigure | null => {
    if (!(value > 0)) return null
    const shown = new Intl.NumberFormat(language).format(value)
    const caption = value === 1 ? one : many
    return { kind, value: shown, caption, spoken: `${shown} ${caption}` }
  }

  const lifted = kg(journey.movedKg)
  const moved = lifted && journey.movedKg >= 999.5 ? quantity(journey.movedKg / 1_000, 't', copy.tonnes) : lifted
  const strength = journeyStrength(journey)
  const name = strength.biggest && translate(strength.biggest.name)
  const top = strength.biggest && kg(strength.biggest.kg)
  const strengthFigure = !name ? null : strength.lifts > 1
    ? figure('strength', kg(strength.addedKg), copy.lifts(strength.lifts), '+',
      top && { shown: copy.biggest(name, '+' + top.shown), spoken: copy.biggest(name, '+' + top.spoken) })
    : figure('strength', kg(strength.addedKg), name, '+')
  return [
    days == null ? null : count(days, 'days', copy.day, copy.days),
    figure('moved', moved, copy.lifted),
    strengthFigure,
    figure('distance', quantity(journey.distanceKm, 'km', 'kilometer'), copy.covered),
    count(journey.sets, 'sets', copy.set, copy.sets),
    count(journey.reps, 'reps', copy.rep, copy.reps),
    figure('water', quantity(journey.waterMl / 1_000, 'L', 'liter'), copy.water),
  ].filter((value): value is JourneyFigure => value != null)
}

const POSTER_COPY = {
  en: {
    kicker: 'PRIVATE PROGRESS', before: 'BEFORE', after: 'AFTER', weight: 'BODY WEIGHT', kg: 'KG', lb: 'LB', private: 'CREATED PRIVATELY ON DEVICE', profile: 'PROFILE', side: 'SIDE', back: 'BACK', front: 'FRONT',
  },
  ro: {
    kicker: 'PROGRES PRIVAT', before: 'ÎNAINTE', after: 'DUPĂ', weight: 'GREUTATE', kg: 'KG', lb: 'LB', private: 'CREAT PRIVAT PE DISPOZITIV', profile: 'PROFIL', side: 'PROFIL', back: 'SPATE', front: 'FAȚĂ',
  },
  th: {
    kicker: 'ความก้าวหน้าส่วนตัว', before: 'ก่อน', after: 'หลัง', weight: 'น้ำหนักตัว', kg: 'กก.', lb: 'ปอนด์', private: 'สร้างแบบส่วนตัวบนอุปกรณ์', profile: 'ด้านข้าง', side: 'ด้านข้าง', back: 'ด้านหลัง', front: 'ด้านหน้า',
  },
} satisfies Record<IntroLanguage, Record<string, string>>

interface DecodedPosterImage {
  source: CanvasImageSource
  width: number
  height: number
  close: () => void
}

async function decodePosterImage(url: string): Promise<DecodedPosterImage> {
  const response = await fetch(url)
  if (!response.ok) throw new Error('A private comparison photo could not be loaded for export.')
  const blob = await response.blob()
  if (typeof createImageBitmap === 'function') {
    try {
      const bitmap = await createImageBitmap(blob, { imageOrientation: 'from-image' })
      return { source: bitmap, width: bitmap.width, height: bitmap.height, close: () => bitmap.close() }
    } catch {
      try {
        const bitmap = await createImageBitmap(blob)
        return { source: bitmap, width: bitmap.width, height: bitmap.height, close: () => bitmap.close() }
      } catch {
        /* Some mobile browsers expose createImageBitmap without supporting
           every image type. The HTMLImageElement path below is slower but
           dependable for a private on-device export. */
      }
    }
  }
  const objectUrl = URL.createObjectURL(blob)
  const image = new Image()
  image.decoding = 'async'
  await new Promise<void>((resolve, reject) => {
    image.onload = () => resolve()
    image.onerror = () => reject(new Error('A private comparison photo could not be decoded for export.'))
    image.src = objectUrl
  })
  return { source: image, width: image.naturalWidth, height: image.naturalHeight, close: () => URL.revokeObjectURL(objectUrl) }
}

function roundedPath(context: CanvasRenderingContext2D, x: number, y: number, width: number, height: number, radius: number): void {
  const r = Math.min(radius, width / 2, height / 2)
  context.beginPath()
  context.moveTo(x + r, y)
  context.lineTo(x + width - r, y)
  context.quadraticCurveTo(x + width, y, x + width, y + r)
  context.lineTo(x + width, y + height - r)
  context.quadraticCurveTo(x + width, y + height, x + width - r, y + height)
  context.lineTo(x + r, y + height)
  context.quadraticCurveTo(x, y + height, x, y + height - r)
  context.lineTo(x, y + r)
  context.quadraticCurveTo(x, y, x + r, y)
  context.closePath()
}

function drawCover(
  context: CanvasRenderingContext2D,
  image: DecodedPosterImage,
  photo: ProgressPhoto,
  view: ComparisonView,
  x: number,
  y: number,
  width: number,
  height: number,
): void {
  context.save()
  context.beginPath()
  context.rect(x, y, width, height)
  context.clip()
  context.translate(x + width / 2 + view.x / 100 * width, y + height / 2 + view.y / 100 * height)
  const userScale = Math.max(1, view.scale * photo.crop_scale)
  context.scale(userScale, userScale)
  const coverScale = Math.max(width / image.width, height / image.height)
  const drawWidth = image.width * coverScale
  const drawHeight = image.height * coverScale
  const drawX = -width / 2 - Math.max(0, drawWidth - width) * photo.crop_x
  const drawY = -height / 2 - Math.max(0, drawHeight - height) * photo.crop_y
  context.imageSmoothingEnabled = true
  context.imageSmoothingQuality = 'high'
  context.drawImage(image.source, drawX, drawY, drawWidth, drawHeight)
  context.restore()
}

function fitText(context: CanvasRenderingContext2D, text: string, maxWidth: number, startSize: number, weight = 800, family = 'Space Grotesk Variable, Arial, sans-serif'): number {
  let size = startSize
  while (size >= 10) {
    context.font = `${weight} ${size}px ${family}`
    if (context.measureText(text).width <= maxWidth) return size
    size -= 2
  }
  context.font = `${weight} 10px ${family}`
  return 10
}

function poseText(photo: ProgressPhoto, language: IntroLanguage): string {
  const copy = POSTER_COPY[language]
  return copy[photo.pose]
}

function canvasPng(canvas: HTMLCanvasElement): Promise<Blob> {
  return new Promise((resolve, reject) => canvas.toBlob((blob) => blob ? resolve(blob) : reject(new Error('The progress card could not be encoded.')), 'image/png', 1))
}

interface PosterLine { text: string; font: string; color: string; height: number }

/** A figure's lines at a width, broken only at ordinary spaces: the no-break space keeps a number with its unit. */
function posterFigureLines(context: CanvasRenderingContext2D, figure: JourneyFigure, width: number,
  value: { font: string; height: number }, quiet: { font: string; height: number }): PosterLine[] {
  const parts = [
    { text: figure.value, color: '#ffffff', ...value },
    { text: figure.caption, color: 'rgba(255,255,255,.62)', ...quiet },
    ...(figure.detail ? [{ text: figure.detail, color: 'rgba(255,255,255,.45)', ...quiet }] : []),
  ]
  return parts.flatMap((part) => {
    context.font = part.font
    const lines: string[] = []
    for (const word of part.text.split(' ')) {
      const joined = lines.length ? `${lines.at(-1)} ${word}` : word
      if (lines.length && context.measureText(joined).width <= width) lines[lines.length - 1] = joined
      else lines.push(word)
    }
    return lines.map((text) => ({ ...part, text }))
  })
}

function drawPosterLines(context: CanvasRenderingContext2D, lines: PosterLine[], x: number, y: number): void {
  for (const line of lines) {
    context.font = line.font
    context.fillStyle = line.color
    context.fillText(line.text, x, y)
    y += line.height
  }
}

/** The work between the photos leads, large and lit; the other figures sit quiet in two columns beside it.
    The panel grows upward from just above the body-weight line, so nothing is cut or shrunk to fit. */
function drawJourneyFigures(context: CanvasRenderingContext2D, figures: JourneyFigure[]): void {
  const lead = figures.find((figure) => figure.kind !== 'days') ?? figures[0]
  if (!lead) return
  const rest = figures.filter((figure) => figure !== lead)
  const boxX = 60, boxWidth = 960, bottom = 1196, pad = 34, columnGap = 40, rowGap = 18
  const leadWidth = rest.length ? 330 : boxWidth - pad * 2
  const cellWidth = (boxWidth - pad * 2 - leadWidth - columnGap) / 2
  const display = (size: number, weight: number) => ({ font: `${weight} ${size}px Space Grotesk Variable, Arial, sans-serif`, height: Math.round(size * 1.12) })
  const mono = (size: number) => ({ font: `700 ${size}px JetBrains Mono Variable, monospace`, height: Math.round(size * 1.45) })
  const height = (lines: PosterLine[]) => lines.reduce((total, line) => total + line.height, 0)

  const leadLines = posterFigureLines(context, lead, leadWidth, display(72, 900), mono(17))
  const cells = rest.map((figure) => posterFigureLines(context, figure, cellWidth - 16, display(32, 800), mono(14)))
  const rows = Array.from({ length: Math.ceil(cells.length / 2) }, (_, index) => cells.slice(index * 2, index * 2 + 2))
  const rowHeights = rows.map((row) => Math.max(...row.map(height)))
  const quietHeight = rowHeights.reduce((total, value) => total + value, 0) + rowGap * Math.max(0, rows.length - 1)
  const boxHeight = pad * 2 + Math.max(height(leadLines), quietHeight)
  const top = bottom - boxHeight

  context.save()
  roundedPath(context, boxX, top, boxWidth, boxHeight, 32)
  context.fillStyle = 'rgba(7,9,17,.52)'
  context.fill()
  context.strokeStyle = 'rgba(255,255,255,.16)'
  context.stroke()
  context.textAlign = 'left'
  context.textBaseline = 'top'
  context.save()
  context.shadowColor = 'rgba(139,92,246,.75)'
  context.shadowBlur = 28
  drawPosterLines(context, leadLines, boxX + pad, top + pad)
  context.restore()
  let y = top + pad
  rows.forEach((row, index) => {
    row.forEach((lines, column) => drawPosterLines(context, lines, boxX + pad + leadWidth + columnGap + column * cellWidth, y))
    y += rowHeights[index] + rowGap
  })
  context.restore()
}

export async function createProgressComparisonPoster(input: {
  left: ProgressPhoto
  right: ProgressPhoto
  leftUrl: string
  rightUrl: string
  views: ComparisonViews
  /** What happened between the two photos, as the screen shows it: days first, then each total's difference. */
  figures: JourneyFigure[]
  /** The person's "Totals on photos" switch. */
  includeStats: boolean
  athleteName: string
  language: IntroLanguage
  mode: ProgressExportMode
  weightUnit: WeightUnit
}): Promise<Blob> {
  await document.fonts?.ready
  const [leftImage, rightImage] = await Promise.all([decodePosterImage(input.leftUrl), decodePosterImage(input.rightUrl)])
  try {
    const canvas = document.createElement('canvas')
    canvas.width = 1080
    canvas.height = 1350
    const context = canvas.getContext('2d')
    if (!context) throw new Error('Canvas is unavailable.')
    const copy = POSTER_COPY[input.language]
    const content = progressPosterContent(input.mode, input.includeStats)
    const outer = { x: 20, y: 20, width: 1040, height: 1310, radius: 62 }

    context.clearRect(0, 0, canvas.width, canvas.height)
    context.save()
    roundedPath(context, outer.x, outer.y, outer.width, outer.height, outer.radius)
    context.clip()
    context.fillStyle = '#080a12'
    context.fillRect(outer.x, outer.y, outer.width, outer.height)

    const torsoLayout = progressFramingMode(input.left) === 'torso' && progressFramingMode(input.right) === 'torso'
    const photoX = 36
    const photoY = torsoLayout ? 92 : 36
    const photoWidth = 1008
    const photoHeight = torsoLayout ? 1120 : 1278
    const paneWidth = photoWidth / 2
    context.save()
    roundedPath(context, photoX, photoY, photoWidth, photoHeight, 48)
    context.clip()
    drawCover(context, leftImage, input.left, input.views.left, photoX, photoY, paneWidth, photoHeight)
    drawCover(context, rightImage, input.right, input.views.right, photoX + paneWidth, photoY, paneWidth, photoHeight)

    const topShade = context.createLinearGradient(0, photoY, 0, photoY + 330)
    topShade.addColorStop(0, 'rgba(3,5,12,.94)')
    topShade.addColorStop(0.56, 'rgba(3,5,12,.56)')
    topShade.addColorStop(1, 'rgba(3,5,12,0)')
    context.fillStyle = topShade
    context.fillRect(photoX, photoY, photoWidth, 330)
    const bottomShadeHeight = content.stats ? 420 : 220
    const bottomShade = context.createLinearGradient(0, photoY + photoHeight - bottomShadeHeight, 0, photoY + photoHeight)
    bottomShade.addColorStop(0, 'rgba(3,5,12,0)')
    bottomShade.addColorStop(0.44, 'rgba(3,5,12,.62)')
    bottomShade.addColorStop(1, 'rgba(3,5,12,.96)')
    context.fillStyle = bottomShade
    context.fillRect(photoX, photoY + photoHeight - bottomShadeHeight, photoWidth, bottomShadeHeight)
    const violetGlow = context.createRadialGradient(930, 90, 0, 930, 90, 390)
    violetGlow.addColorStop(0, 'rgba(139,92,246,.31)')
    violetGlow.addColorStop(1, 'rgba(139,92,246,0)')
    context.fillStyle = violetGlow
    context.fillRect(photoX, photoY, photoWidth, photoHeight)
    const cyanGlow = context.createRadialGradient(120, 1240, 0, 120, 1240, 370)
    cyanGlow.addColorStop(0, 'rgba(34,211,238,.19)')
    cyanGlow.addColorStop(1, 'rgba(34,211,238,0)')
    context.fillStyle = cyanGlow
    context.fillRect(photoX, photoY, photoWidth, photoHeight)
    context.restore()

    context.strokeStyle = 'rgba(255,255,255,.2)'
    context.lineWidth = 2
    roundedPath(context, photoX, photoY, photoWidth, photoHeight, 48)
    context.stroke()
    const divider = context.createLinearGradient(0, photoY, 0, photoY + photoHeight)
    divider.addColorStop(0, 'rgba(255,255,255,.08)')
    divider.addColorStop(0.5, 'rgba(255,255,255,.95)')
    divider.addColorStop(1, 'rgba(255,255,255,.08)')
    context.fillStyle = divider
    context.fillRect(photoX + paneWidth - 1, photoY, 2, photoHeight)

    if (content.stats) {
      context.fillStyle = '#c5b8ff'
      context.font = '800 21px JetBrains Mono Variable, monospace'
      context.fillText(copy.kicker, 72, 88)
    }
    // With the totals switched off the labels move up to where the name sits, as on the iPhone.
    if (content.stats && content.athlete) {
      context.fillStyle = 'rgba(255,255,255,.72)'
      fitText(context, input.athleteName, 430, 25, 700)
      context.fillText(input.athleteName, 72, 128)
    }

    const labels = [
      { x: photoX + 28, align: 'left' as const, label: copy.before, photo: input.left },
      { x: photoX + photoWidth - 28, align: 'right' as const, label: copy.after, photo: input.right },
    ]
    for (const item of labels) {
      context.textAlign = item.align
      context.fillStyle = '#ffffff'
      context.font = '800 22px JetBrains Mono Variable, monospace'
      context.fillText(item.label, item.x, content.stats ? 198 : 118)
      context.fillStyle = 'rgba(255,255,255,.78)'
      context.font = '700 16px JetBrains Mono Variable, monospace'
      context.fillText(formatProgressPhotoMoment(item.photo, input.language), item.x, content.stats ? 228 : 148)
      if (content.pose) {
        context.fillStyle = 'rgba(255,255,255,.58)'
        context.font = '700 15px JetBrains Mono Variable, monospace'
        context.fillText(poseText(item.photo, input.language), item.x, 255)
      }
    }
    context.textAlign = 'left'

    if (content.stats) {
      drawJourneyFigures(context, input.figures)

      if (input.left.weight_kg != null && input.right.weight_kg != null) {
        const [before, after] = [input.left.weight_kg, input.right.weight_kg].map((kg) => shownWeight(kg, input.weightUnit))
        const delta = Math.round((after - before) * 10) / 10
        const unit = copy[input.weightUnit]
        const weightLine = `${copy.weight}  ${before} → ${after} ${unit}  (${delta > 0 ? '+' : ''}${delta} ${unit})`
        context.fillStyle = 'rgba(184,167,255,.18)'
        roundedPath(context, 72, 1210, 560, 50, 25)
        context.fill()
        context.fillStyle = '#e0d9ff'
        context.font = '800 16px JetBrains Mono Variable, monospace'
        context.fillText(weightLine, 94, 1242)
      }

      if (content.privateFooter) {
        context.fillStyle = 'rgba(255,255,255,.48)'
        context.font = '700 14px JetBrains Mono Variable, monospace'
        context.fillText(copy.private, 72, 1287)
      }
    }
    context.textAlign = 'right'
    context.fillStyle = '#ffffff'
    context.font = '900 25px Space Grotesk Variable, Arial, sans-serif'
    // The app's one name, once: the top line says what the card is, not who made it.
    context.fillText(APP_NAME, 1008, 1289)
    context.restore()
    return canvasPng(canvas)
  } finally {
    leftImage.close()
    rightImage.close()
  }
}
