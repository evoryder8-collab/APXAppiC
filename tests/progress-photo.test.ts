import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import {
  comparisonAspectRatio,
  coverCrop,
  daysBetweenPhotos,
  fitWithin,
  formatProgressPhotoMoment,
  mergePhotoUploadsIdempotently,
  normalizeCrop,
  normalizeComparisonView,
  preferSamePose,
  processProgressPhoto,
  progressCaptureAspectRatio,
  progressFramingMode,
  progressPhotoIdempotencyKey,
  progressPhotoSaveError,
  progressStoragePaths,
  isProgressCameraShutterKey,
  mergeProgressPhotoPendingOperations,
  replayProgressPhotoOutbox,
  runProgressPhotoSyncBatch,
  snapshotForProgressDate,
  updateComparisonViews,
  zoomComparisonView,
  type ProgressPhoto,
  photoWeight,
} from '../src/lib/progressPhoto.ts'
import { EMPTY_DATA, type AppData, type DailyLog, type ImportedActivity, type RpgSnapshot, type WorkoutLog, type WorkoutSession } from '../src/lib/types.ts'
import {
  EMPTY_JOURNEY, createProgressComparisonPoster, journeyBetween, journeyFigures, journeyStrength, progressJourney, progressPosterContent,
  resolveProgressExportMode, type JourneyFigure, type ProgressJourney,
} from '../src/lib/progressComparison.ts'
import { buildExerciseFamilies, recordIndex, workingLoads } from '../src/lib/strengthProgress.ts'
import { joinedDay } from '../src/lib/trainingProfile.ts'
import { localDay } from '../src/lib/wearableWorkoutLinking.ts'
import { APP_NAME } from '../src/lib/brand.ts'
import { importedActivityId } from '../src/lib/ids.ts'
import { openPrivateDb, resetPrivateDbConnection } from '../src/lib/privateDb.ts'
import { releaseProgressCamera } from '../src/lib/mediaCapture.ts'

function photo(id: string, date: string, pose: ProgressPhoto['pose'], ratio = 2 / 3): ProgressPhoto {
  return {
    id, user_id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', local_date: date,
    captured_at: `${date}T08:00:00Z`, pose, storage_path: `x/${id}.webp`, thumbnail_path: `x/${id}-t.webp`,
    width: 1000, height: 1500, aspect_ratio: ratio, crop_x: 0.5, crop_y: 0.5, crop_scale: 1,
    reference_photo_id: null, weight_kg: null, note: '', client_idempotency_key: id,
    created_at: `${date}T08:00:00Z`, updated_at: `${date}T08:00:00Z`, sync_status: 'synced',
  }
}

test('image helpers resize without upscaling and clamp comparison crop', () => {
  assert.deepEqual(fitWithin(4000, 3000, 1600, 2400), { width: 1600, height: 1200, scale: 0.4 })
  assert.deepEqual(fitWithin(800, 600, 1600, 2400), { width: 800, height: 600, scale: 1 })
  assert.deepEqual(normalizeCrop(-2, 4, 9), { x: 0, y: 1, scale: 3 })
})

test('camera cover crop matches a portrait preview without stretching', () => {
  assert.deepEqual(coverCrop(1920, 1080, 3 / 4), { sx: 555, sy: 0, width: 810, height: 1080 })
  assert.deepEqual(coverCrop(1080, 1920, 3 / 4), { sx: 0, sy: 240, width: 1080, height: 1440 })
})

test('comparison zoom and pan clamp safely and sync only when requested', () => {
  const identity = { scale: 1, x: 0, y: 0 }
  assert.deepEqual(normalizeComparisonView({ scale: 0, x: 50, y: -50 }), identity)
  const zoomed = zoomComparisonView(identity, 0.5)
  assert.deepEqual(zoomed, { scale: 1.5, x: 0, y: 0 })
  const views = { left: identity, right: identity }
  assert.deepEqual(updateComparisonViews(views, 'left', { scale: 2, x: 12, y: -8 }, true), {
    left: { scale: 2, x: 12, y: -8 }, right: { scale: 2, x: 12, y: -8 },
  })
  assert.deepEqual(updateComparisonViews(views, 'right', { scale: 2, x: 12, y: -8 }, false), {
    left: identity, right: { scale: 2, x: 12, y: -8 },
  })
})

test('private storage paths are deterministic and reject unsafe owner segments', () => {
  const paths = progressStoragePaths('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb')
  assert.equal(paths.full.split('/')[0], 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')
  assert.throws(() => progressStoragePaths('../other-user', 'safe'))
})

test('comparison helpers prefer same poses and report elapsed days', () => {
  const before = photo('a', '2026-06-01', 'front', 0.67)
  const after = photo('b', '2026-06-29', 'front', 0.66)
  const side = photo('c', '2026-07-01', 'side')
  assert.equal(daysBetweenPhotos(before, after), 28)
  assert.equal(comparisonAspectRatio(before, after), 0.66)
  assert.equal(preferSamePose(before, [side, after])[0].id, 'b')
})

test('photo moments retain the capture time for timeline and export labels', () => {
  const captured = photo('time', '2026-06-01', 'front')
  assert.match(formatProgressPhotoMoment(captured, 'en', 'UTC'), /08:00/)
  assert.match(formatProgressPhotoMoment(captured, 'ro', 'UTC'), /08:00/)
  assert.match(formatProgressPhotoMoment(captured, 'th', 'UTC'), /08:00/)
})

test('progress framing stays backward compatible and supports torso and free capture', () => {
  const legacy = photo('legacy', '2026-06-01', 'front')
  const torso = { ...legacy, client_idempotency_key: progressPhotoIdempotencyKey('torso', 'torso-id') }
  const free = { ...legacy, framing_mode: 'free' as const }
  assert.equal(progressFramingMode(legacy), 'full')
  assert.equal(progressFramingMode(torso), 'torso')
  assert.equal(progressFramingMode(free), 'free')
  assert.equal(progressCaptureAspectRatio('full', 3 / 4), 3 / 4)
  assert.equal(progressCaptureAspectRatio('free', 3 / 4), 3 / 4)
  assert.equal(progressCaptureAspectRatio('torso', 3 / 4), 4 / 5)
})

test('camera shutter key helper recognises exposed volume controls only', () => {
  assert.equal(isProgressCameraShutterKey('AudioVolumeUp'), true)
  assert.equal(isProgressCameraShutterKey('', 'VolumeDown'), true)
  assert.equal(isProgressCameraShutterKey('Enter'), false)
})

test('comparison export mode defaults safely and keeps minimal cards free of stats', () => {
  assert.equal(resolveProgressExportMode('minimal'), 'minimal')
  assert.equal(resolveProgressExportMode('detailed'), 'detailed')
  assert.equal(resolveProgressExportMode('unexpected'), 'detailed')
  assert.deepEqual(progressPosterContent('minimal'), {
    stats: false, athlete: false, pose: false, privateFooter: false,
  })
  assert.deepEqual(progressPosterContent('detailed'), {
    stats: true, athlete: true, pose: true, privateFooter: true,
  })
  assert.equal(progressPosterContent('detailed', false).stats, false, 'Totals on photos switched off leaves them off the card too.')
  // Settings describes the card the detailed export draws: the days between the photos and the totals.
  const settings = readFileSync(new URL('../src/pages/Settings.tsx', import.meta.url), 'utf8')
  assert.ok(settings.includes('Detailed exports add the days between the photos and what you did in that time: weight lifted, strength gained, distance, sets, reps and water.'))
  assert.ok(!settings.includes('completed workouts, and strength/load stats'))
})

// What it took to get to a photo: the iPhone's ProgressDepthTests cases, with their inputs and expected values.
const journeyOwner = '5a5a5a5a-0000-4000-8000-00000000a001'
let journeyIds = 0
const journeyId = () => `00000000-0000-4000-8000-${String(++journeyIds).padStart(12, '0')}`

function journeyReceipt(date: string, finished = 'T11:00:00Z', programDay = journeyId()): WorkoutSession {
  return { id: journeyId(), user_id: journeyOwner, date, program_day_id: programDay, is_lite: false, is_deload: false,
    is_event_recovery: false, completed: true, quality_score: 1, started_at: `${date}T10:00:00Z`, completed_at: date + finished, notes: '' }
}

function journeySet(session: WorkoutSession, name: string, kg: number | null, reps: number | null, extra: Partial<WorkoutLog> = {}): WorkoutLog {
  return { id: journeyId(), user_id: journeyOwner, session_id: session.id, exercise_id: null, exercise_name: name, set_no: 1,
    weight_kg: kg, reps, rir: null, skipped: false, override_flag: false, created_at: `${session.date}T10:15:00Z`, ...extra }
}

function journeyWater(date: string, litres: number): DailyLog {
  return { id: journeyId(), user_id: journeyOwner, date, kcal: null, protein_g: null, fat_g: null, carbs_g: null, water_l: litres,
    estimated_tdee: null, computed_pal: null, activity_mode: 'quick', weight_kg: null }
}

/** Squat 60 → 100 → 80, bench 40 → 65, row 30 → 50, and a deadlift done once. */
function journeyData(): AppData {
  const first = journeyReceipt('2026-09-01'), second = journeyReceipt('2026-09-15'), third = journeyReceipt('2026-09-29')
  return {
    ...EMPTY_DATA,
    workout_sessions: [first, second, third],
    workout_logs: [
      journeySet(first, 'Squat', 60, 5), journeySet(first, 'Bench press', 40, 5), journeySet(first, 'Barbell row', 30, 8),
      journeySet(second, 'Squat', 100, 5), journeySet(second, 'Bench press', 65, 5),
      journeySet(second, 'Barbell row', 50, 8), journeySet(second, 'Deadlift', 120, 5),
      journeySet(third, 'Squat', 80, 5),
    ],
    daily_logs: [journeyWater('2026-09-01', 2.5), journeyWater('2026-09-20', 3)],
    hydration_events: [{
      id: journeyId(), user_id: journeyOwner, client_idempotency_key: 'iphone:journey-1', local_date: '2026-09-15',
      occurred_at: '2026-09-15T08:00:00Z', amount_ml: 500, kind: 'water', palette_token: 'aqua', icon_token: 'drop.fill',
      source: 'iphone', healthkit_sample_id: null, created_at: '2026-09-15T08:00:00Z', updated_at: '2026-09-15T08:00:00Z',
    }],
  }
}

const journeyThrough = (data: AppData, through: string, joined?: string | null) =>
  progressJourney({ data, ownerId: journeyOwner, through, joined })

test('totals up to a photo leave out work logged after it', () => {
  const data = journeyData()
  const early = journeyThrough(data, '2026-09-14')
  assert.equal(early.movedKg, 60 * 5 + 40 * 5 + 30 * 8, 'only the first workout was done by then')
  assert.equal(early.sets, 3)
  assert.equal(early.reps, 18)
  assert.equal(early.waterMl, 2_500)
  assert.equal(journeyStrength(early).addedKg, 0)

  const late = journeyThrough(data, '2026-09-29')
  assert.equal(late.movedKg, 740 + 500 + 325 + 400 + 600 + 400)
  assert.equal(late.sets, 8)
  assert.equal(late.waterMl, 2_500 + 500 + 3_000)

  assert.deepEqual(progressJourney({ data, ownerId: 'bbbbbbbb-0000-4000-8000-000000000002', through: '2026-09-29' }), EMPTY_JOURNEY,
    'another person\'s work is never theirs')
})

test('a replayed workout counts once and a skipped set not at all', () => {
  const day = journeyId()
  const done = journeyReceipt('2026-09-01', 'T11:00:00Z', day)
  // An older client replayed the finished draft: the same performance again under a new id.
  const replay = journeyReceipt('2026-09-01', 'T11:05:00Z', day)
  const data: AppData = { ...EMPTY_DATA, workout_sessions: [done, replay], workout_logs: [
    journeySet(done, 'Squat', 60, 5), journeySet(done, 'Squat', 60, 5, { skipped: true }), journeySet(replay, 'Squat', 60, 5),
  ] }
  const journey = journeyThrough(data, '2026-09-01')
  assert.equal(journey.movedKg, 300)
  assert.equal(journey.sets, 1)
  assert.equal(journey.reps, 5)
})

test('a run the Watch also recorded adds its distance once', () => {
  const run = { id: 'run-journey', user_id: journeyOwner, client_idempotency_key: 'run-journey', local_date: '2026-09-11',
    started_at: '2026-09-11T12:00:00Z', ended_at: '2026-09-11T12:40:00Z', status: 'completed' as const, metrics: { distance_m: 5_000 } }
  const data: AppData = { ...EMPTY_DATA, imported_activities: [
    { id: importedActivityId(run.local_date, journeyOwner, `orbit:${run.id}`), user_id: journeyOwner, date: run.local_date,
      kind: 'endurance', activity: 'APEX Orbit: easy run', duration_min: 40, source: 'APEX Orbit' },
    { id: journeyId(), user_id: journeyOwner, date: run.local_date, kind: 'endurance', activity: 'Running', duration_min: 40,
      source: 'Apple Watch', healthkit_workout_id: journeyId(), started_at: '2026-09-11T12:00:30Z', ended_at: '2026-09-11T12:40:00Z',
      workout_name_key: 'health.workout.outdoor_run', distance_km: 5, source_bundle_id: 'com.apple.health' },
  ] }
  const distance = (through: string) => progressJourney({ data, ownerId: journeyOwner, through, runs: [run] }).distanceKm
  assert.ok(Math.abs(distance('2026-09-30') - 5) < 0.001)
  assert.equal(distance('2026-09-10'), 0)
})

test('a Watch walk from before the person joined adds no distance, one on the join day counts, and a distance typed into a set before it still counts', () => {
  const walk = (date: string, km: number): ImportedActivity => ({ id: journeyId(), user_id: journeyOwner, date, kind: 'endurance',
    activity: 'Walking', duration_min: 30, source: 'Apple Watch', healthkit_workout_id: journeyId(), started_at: `${date}T07:00:00Z`,
    ended_at: `${date}T07:30:00Z`, workout_name_key: 'health.workout.outdoor_walk', distance_km: km, source_bundle_id: 'com.apple.health' })
  // The first Health sync brings in Watch history from before the account existed.
  const typed = journeyReceipt('2026-09-05')
  const data: AppData = { ...EMPTY_DATA, workout_sessions: [typed],
    workout_logs: [journeySet(typed, 'Rowing', null, null, { distance_meters: 1_500, duration_seconds: 420 })],
    imported_activities: [walk('2026-09-01', 3), walk('2026-09-10', 2)] }
  assert.equal(journeyThrough(data, '2026-09-30', '2026-09-10T08:00:00Z').distanceKm, 2 + 1.5,
    'the walk on the join day and the rowing logged in the app count; the walk before joining does not')
  assert.equal(journeyThrough(data, '2026-09-30', null).distanceKm, 3 + 2 + 1.5, 'with no join day known, every recording counts')
})

test('the join day is the day the account was made where the person is, as the iPhone dates it', () => {
  // iPhone DashboardData.joinDay(of:): the creation time's day in the phone's own time zone.
  const zone = process.env.TZ ?? Intl.DateTimeFormat().resolvedOptions().timeZone
  try {
    process.env.TZ = 'America/Los_Angeles'
    assert.equal(joinedDay('2026-09-10T05:30:00Z'), '2026-09-09', 'made at 22:30 on the 9th in California')
    process.env.TZ = 'Asia/Bangkok'
    assert.equal(joinedDay('2026-09-09T19:30:00Z'), '2026-09-10', 'made at 02:30 on the 10th in Bangkok')
    const walk: ImportedActivity = { id: journeyId(), user_id: journeyOwner, date: '2026-09-09', kind: 'endurance', activity: 'Walking',
      duration_min: 30, source: 'Apple Watch', healthkit_workout_id: journeyId(), started_at: '2026-09-09T01:00:00Z',
      ended_at: '2026-09-09T01:30:00Z', workout_name_key: 'health.workout.outdoor_walk', distance_km: 4, source_bundle_id: 'com.apple.health' }
    assert.equal(journeyThrough({ ...EMPTY_DATA, imported_activities: [walk] }, '2026-09-30', '2026-09-09T19:30:00Z').distanceKm, 0,
      'a walk the day before the person joined in Bangkok is not theirs')
    assert.equal(joinedDay(null), null)
    assert.equal(joinedDay('not a time'), null)
  } finally {
    process.env.TZ = zone
  }
  const button = readFileSync(new URL('../src/components/avatar/AvatarReportButton.tsx', import.meta.url), 'utf8')
  assert.doesNotMatch(button, /accountCreatedAt\?\.slice/, 'the report names the same join day as the photo totals')
})

test('strength added is each lift\'s best over its first and never falls', () => {
  const data = journeyData()
  const journey = journeyThrough(data, '2026-09-29')
  const strength = journeyStrength(journey)
  assert.equal(strength.addedKg, 85, 'squat +40, bench +25, row +20; the squat\'s lower last load takes nothing back')
  assert.equal(strength.lifts, 3, 'a deadlift done once adds nothing')
  assert.equal(strength.biggest?.name, 'Squat')
  assert.equal(strength.biggest?.kg, 40)
  assert.equal(journeyStrength(journeyThrough(data, '2026-09-15')).addedKg, 85, 'a later photo never shows less')

  // Each lift's figure is the strength panel's Best working load minus its First load.
  const expected: Record<string, number> = { Squat: 40, 'Bench press': 25, 'Barbell row': 20, Deadlift: 0 }
  const lifts = buildExerciseFamilies({ ...data, profile: { user_id: journeyOwner } }).flatMap((family) => family.variants)
  assert.equal(lifts.length, 4)
  for (const lift of lifts) {
    const loads = workingLoads(lift)
    assert.equal(loads[recordIndex(loads)!].kg - loads[0].kg, expected[lift.name], lift.name)
    assert.equal(journey.gains[lift.key]?.kg, expected[lift.name], lift.name)
  }
})

test('each compared difference is the later total minus the earlier', () => {
  const data = journeyData()
  const earlier = journeyThrough(data, '2026-09-01')
  const later = journeyThrough(data, '2026-09-29')
  const between = journeyBetween(later, earlier)
  assert.equal(between.movedKg, 2_225)
  assert.equal(between.sets, 5)
  assert.equal(between.reps, 28)
  assert.equal(between.waterMl, 3_500)
  assert.equal(between.workouts, 2, 'the header\'s workouts between come from the same difference as the totals')
  const strength = journeyStrength(between)
  assert.equal(strength.addedKg, 85)
  assert.equal(strength.lifts, 3)
  assert.equal(strength.biggest?.name, 'Squat')
  for (const [key, gain] of Object.entries(later.gains)) {
    assert.equal(between.gains[key]?.kg, gain.kg - (earlier.gains[key]?.kg ?? 0), gain.name)
  }
})

test('a zero total is hidden', () => {
  assert.deepEqual(journeyFigures(EMPTY_JOURNEY, 'en'), [])
  const onlyHolds: ProgressJourney = { ...EMPTY_JOURNEY, sets: 3 }
  assert.deepEqual(journeyFigures(onlyHolds, 'en').map((figure) => figure.kind), ['sets'],
    'timed holds are sets without reps, and nothing else was done')
  assert.deepEqual(journeyFigures(EMPTY_JOURNEY, 'en', { days: 0 }), [])
  assert.deepEqual(journeyFigures(EMPTY_JOURNEY, 'en', { days: 74 }).map((figure) => figure.value), ['74'])
})

test('tonnes from a thousand kilograms, each figure held to its unit, in every language', () => {
  const nbsp = ' '
  const figure = (journey: ProgressJourney, kind: JourneyFigure['kind'], language: 'en' | 'ro' | 'th' = 'en') =>
    journeyFigures(journey, language).find((value) => value.kind === kind)
  const moved = (kg: number) => figure({ ...EMPTY_JOURNEY, movedKg: kg }, 'moved')?.value
  assert.equal(moved(999), '999' + nbsp + 'kg')
  assert.equal(moved(1_000), '1' + nbsp + 't')
  assert.equal(moved(12_440), '12.4' + nbsp + 't')
  assert.equal(moved(212_300), '212' + nbsp + 't')
  // A screen reader says the tonnes the eye reads, in the plural the number takes.
  const spoken = (kg: number, language: 'en' | 'ro' | 'th' = 'en') => figure({ ...EMPTY_JOURNEY, movedKg: kg }, 'moved', language)?.spoken
  assert.equal(spoken(999), '999 kilograms lifted')
  assert.equal(spoken(1_040), '1 tonne lifted')
  assert.equal(spoken(12_440), '12.4 tonnes lifted')
  assert.equal(spoken(12_440, 'ro'), '12,4 tone ridicate')
  assert.equal(spoken(220_300, 'ro'), '220 de tone ridicate')
  assert.equal(spoken(12_440, 'th'), '12.4 ตัน ที่ยก')

  const journey: ProgressJourney = { ...EMPTY_JOURNEY, movedKg: 12_440, distanceKm: 16.0934, waterMl: 3_785, sets: 1_240, reps: 9_870,
    gains: { squat: { name: 'Squat', kg: 40 }, bench: { name: 'Bench press', kg: 20 } } }
  assert.equal(figure(journey, 'distance')?.value, '16.1' + nbsp + 'km')
  assert.equal(figure(journey, 'water')?.value, '3.8' + nbsp + 'L')
  assert.equal(figure(journey, 'sets')?.value, '1,240')
  const strength = figure(journey, 'strength')
  assert.equal(strength?.value, '+60' + nbsp + 'kg')
  assert.equal(strength?.caption, 'across 2 lifts')
  assert.equal(strength?.detail, 'Biggest: Squat +40' + nbsp + 'kg')
  assert.match(strength?.spoken ?? '', /60 kilograms across 2 lifts/)
  assert.equal(figure({ ...EMPTY_JOURNEY, gains: { squat: { name: 'Squat', kg: 40 } } }, 'strength')?.caption, 'Squat',
    'one lift is named instead of counted')

  assert.equal(figure(journey, 'moved', 'ro')?.value, '12,4' + nbsp + 't')
  assert.deepEqual(journeyFigures(journey, 'ro').map((value) => value.caption),
    ['ridicate', 'la 2 exerciții', 'parcurși', 'seturi', 'repetări', 'apă'])
  assert.deepEqual(journeyFigures(journey, 'th').map((value) => value.caption),
    ['ที่ยก', 'ใน 2 ท่า', 'ระยะทาง', 'เซต', 'ครั้ง', 'น้ำ'])
  assert.equal(figure(journey, 'strength', 'ro')?.detail, 'Cel mai mare salt: Squat +40' + nbsp + 'kg')
})

test('the totals strip spaces its figures apart and never parts a number from its unit', () => {
  const strip = readFileSync(new URL('../src/components/progress/PhotoComparison.tsx', import.meta.url), 'utf8')
  const start = strip.indexOf('export function JourneyStrip')
  assert.ok(start >= 0, 'the strip exists')
  const body = strip.slice(start)
  assert.match(body, /flex-wrap/)
  assert.doesNotMatch(body.slice(0, body.indexOf('\n}\n')), /·/, 'no dot can be left hanging at the end of a line')
  assert.match(body, /whitespace-nowrap/)
})

test('photo stat overlays use the latest snapshot on or before capture and never borrow from the future', () => {
  const snapshot = (date: string, overall: number): RpgSnapshot => ({
    id: `snap-${date}`, user_id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', date,
    overall, health: 60, joint: 55, flexibility: 50, endurance: 52,
    strength: 58, strength_upper: 60, strength_lower: 56,
  })
  const history = [snapshot('2026-06-01', 50), snapshot('2026-06-14', 55), snapshot('2026-06-30', 62)]
  assert.equal(snapshotForProgressDate('2026-06-14', history)?.overall, 55)
  assert.equal(snapshotForProgressDate('2026-06-20', history)?.overall, 55)
  assert.equal(snapshotForProgressDate('2026-05-20', history), null)
})

test('offline photo upload queue de-duplicates retries', () => {
  const first = { entity_id: 'photo-1', operation: 'upload_photo', attempt: 0 }
  const retry = { entity_id: 'photo-1', operation: 'upload_photo', attempt: 1 }
  const merged = mergePhotoUploadsIdempotently([first], retry)
  assert.deepEqual(merged, [retry])
})

test('one rejected photo sync does not block later queued captures', async () => {
  const operations = [{ id: 'broken' }, { id: 'healthy' }]
  const attempted: string[] = []
  const result = await runProgressPhotoSyncBatch(operations, async (operation) => {
    attempted.push(operation.id)
    if (operation.id === 'broken') throw new Error('metadata rejected')
  })
  assert.deepEqual(attempted, ['broken', 'healthy'])
  assert.deepEqual(result.succeeded, [{ id: 'healthy' }])
  assert.equal(result.failed.length, 1)
  assert.equal(result.failed[0].operation.id, 'broken')
})

test('photo hydration replays concurrent edits and delete tombstones over stale remote rows', () => {
  const remoteEdited = photo('edited', '2026-06-01', 'front')
  const localEdited = { ...remoteEdited, note: 'newer local note', updated_at: '2026-07-01T12:00:00Z', sync_status: 'queued' as const }
  const remoteDeleted = photo('deleted', '2026-06-02', 'side')
  const before = [{ id: 'photo:update:edited', user_id: remoteEdited.user_id, domain: 'photo', operation: 'update_photo', entity_id: 'edited', created_at: '2026-07-01T12:00:00.001Z' }]
  const after = [{ id: 'photo:delete:deleted', user_id: remoteEdited.user_id, domain: 'photo', operation: 'delete_photo', entity_id: 'deleted', created_at: '2026-07-01T12:00:00.002Z' }]
  const pending = mergeProgressPhotoPendingOperations(before, after)
  const replayed = replayProgressPhotoOutbox([remoteEdited, remoteDeleted], [localEdited], pending)

  assert.deepEqual(replayed.map((value) => value.id), ['edited'])
  assert.equal(replayed[0].note, 'newer local note')
})

test('photo hydration treats the server as authoritative for synced local-only metadata', () => {
  const deletedOnAnotherDevice = photo('ghost', '2026-06-01', 'front')
  assert.deepEqual(replayProgressPhotoOutbox([], [deletedOnAnotherDevice], []), [])
})

test('photo storage errors are recoverable and user-facing', () => {
  assert.match(progressPhotoSaveError(new DOMException('full', 'QuotaExceededError')).message, /storage is full/i)
  assert.match(progressPhotoSaveError(new Error('IndexedDB transaction failed')).message, /temporarily unavailable/i)
  assert.match(progressPhotoSaveError(new Error('photo format could not be decoded')).message, /could not be decoded/i)
})

test('a rejected IndexedDB open is not cached for the next photo save', async () => {
  const original = globalThis.indexedDB
  let opens = 0
  const database = {
    close() {},
    onclose: null,
    onversionchange: null,
  } as unknown as IDBDatabase
  const fakeIndexedDb = {
    open() {
      opens += 1
      const request: Record<string, unknown> = { result: database, error: null }
      queueMicrotask(() => {
        if (opens === 1) {
          request.error = new DOMException('temporary open failure', 'UnknownError')
          ;(request.onerror as (() => void) | null)?.()
        } else {
          ;(request.onsuccess as (() => void) | null)?.()
        }
      })
      return request as unknown as IDBOpenDBRequest
    },
  } as IDBFactory
  Object.defineProperty(globalThis, 'indexedDB', { configurable: true, value: fakeIndexedDb })
  resetPrivateDbConnection()
  try {
    await assert.rejects(openPrivateDb(), /temporary open failure/)
    assert.equal(await openPrivateDb(), database)
    assert.equal(opens, 2)
  } finally {
    resetPrivateDbConnection()
    Object.defineProperty(globalThis, 'indexedDB', { configurable: true, value: original })
  }
})

test('gallery processing falls back when Safari exposes but rejects createImageBitmap', async () => {
  const originalBitmap = Object.getOwnPropertyDescriptor(globalThis, 'createImageBitmap')
  const originalImage = Object.getOwnPropertyDescriptor(globalThis, 'Image')
  const originalDocument = Object.getOwnPropertyDescriptor(globalThis, 'document')
  let bitmapAttempts = 0
  class FakeImage {
    decoding = ''
    naturalWidth = 3024
    naturalHeight = 4032
    onload: (() => void) | null = null
    onerror: (() => void) | null = null
    set src(_value: string) { queueMicrotask(() => this.onload?.()) }
  }
  const fakeDocument = {
    createElement(name: string) {
      assert.equal(name, 'canvas')
      return {
        width: 0,
        height: 0,
        getContext: () => ({
          imageSmoothingEnabled: false,
          imageSmoothingQuality: 'low',
          drawImage() {},
        }),
        toBlob(callback: (blob: Blob) => void, type: string) {
          callback(new Blob(['normalized'], { type }))
        },
      }
    },
  }
  Object.defineProperty(globalThis, 'createImageBitmap', {
    configurable: true,
    value: async () => { bitmapAttempts += 1; throw new TypeError('options unsupported') },
  })
  Object.defineProperty(globalThis, 'Image', { configurable: true, value: FakeImage })
  Object.defineProperty(globalThis, 'document', { configurable: true, value: fakeDocument })
  try {
    const processed = await processProgressPhoto(new Blob(['iphone-photo'], { type: 'image/heic' }))
    assert.equal(bitmapAttempts, 2)
    assert.equal(processed.width, 1600)
    assert.equal(processed.height, 2133)
    assert.equal(processed.full.type, 'image/webp')
    assert.equal(processed.thumbnail.type, 'image/webp')
  } finally {
    if (originalBitmap) Object.defineProperty(globalThis, 'createImageBitmap', originalBitmap)
    else delete (globalThis as { createImageBitmap?: unknown }).createImageBitmap
    if (originalImage) Object.defineProperty(globalThis, 'Image', originalImage)
    else delete (globalThis as { Image?: unknown }).Image
    if (originalDocument) Object.defineProperty(globalThis, 'document', originalDocument)
    else delete (globalThis as { document?: unknown }).document
  }
})

test('the comparison card prints the app\'s one name once and its words in the person\'s language', async () => {
  // iPhone ProgressPosterRenderer: the top line says what the card is, AppBrand.name signs it, never the old codename.
  const painted: string[] = []
  const context = new Proxy({}, {
    get: (_target, key) => key === 'fillText' ? (text: string) => { painted.push(text) }
      : key === 'measureText' ? (text: string) => ({ width: text.length * 10 })
      : key === 'createLinearGradient' || key === 'createRadialGradient' ? () => ({ addColorStop() {} })
      : () => {},
    set: () => true,
  })
  const fakeDocument = { createElement: () => ({ width: 0, height: 0, getContext: () => context,
    toBlob: (callback: (blob: Blob) => void, type: string) => callback(new Blob(['card'], { type })) }) }
  const saved = ['document', 'fetch', 'createImageBitmap'].map((name) => [name, Object.getOwnPropertyDescriptor(globalThis, name)] as const)
  Object.defineProperty(globalThis, 'document', { configurable: true, value: fakeDocument })
  Object.defineProperty(globalThis, 'fetch', { configurable: true, value: async () => new Response(new Blob(['photo'])) })
  Object.defineProperty(globalThis, 'createImageBitmap', { configurable: true, value: async () => ({ width: 1000, height: 1500, close() {} }) })
  try {
    const [left, right] = [{ ...photo('a', '2026-05-04', 'front'), weight_kg: 80 }, { ...photo('b', '2026-08-10', 'back'), weight_kg: 77.5 }]
    const view = { scale: 1, x: 0, y: 0 }
    await createProgressComparisonPoster({ left, right, leftUrl: 'blob:a', rightUrl: 'blob:b', views: { left: view, right: view },
      figures: journeyFigures({ ...EMPTY_JOURNEY, sets: 12 }, 'th', { days: 98 }), includeStats: true, athleteName: 'Ana', language: 'th',
      mode: 'detailed', weightUnit: 'kg' })
    await createProgressComparisonPoster({ left: { ...left, weight_kg: 181 / 2.2046226218 }, right: { ...right, weight_kg: 176 / 2.2046226218 }, leftUrl: 'blob:a', rightUrl: 'blob:b',
      views: { left: view, right: view }, figures: [], includeStats: true, athleteName: 'Ana', language: 'en', mode: 'detailed', weightUnit: 'lb' })
  } finally {
    for (const [name, descriptor] of saved) {
      if (descriptor) Object.defineProperty(globalThis, name, descriptor)
      else delete (globalThis as Record<string, unknown>)[name]
    }
  }
  assert.ok(painted.includes('BODY WEIGHT  181 → 176 LB  (-5 LB)'), 'body weight in the chosen unit, rounded')
  painted.length = painted.indexOf(APP_NAME) + 1 // the card in Thai
  assert.equal(painted.filter((text) => text.includes(APP_NAME)).length, 1, painted.join(' | '))
  assert.equal(painted.at(-1), APP_NAME)
  assert.ok(!painted.some((text) => /A P E X|APEX/.test(text)), 'the old codename')
  assert.ok(painted.includes('ความก้าวหน้าส่วนตัว'), 'the top line in Thai')
  assert.ok(painted.some((text) => text.startsWith('น้ำหนักตัว') && text.includes('กก.') && !text.includes('KG')), 'body weight in Thai units')
})

test('a photo is saved with the weight its field shows, in kilograms and in pounds', () => {
  assert.deepEqual(photoWeight(null, 82, 'kg'), { text: '82', kg: 82, refusal: null })
  assert.deepEqual(photoWeight(null, 82, 'lb'), { text: '180.8', kg: 82, refusal: null })
  assert.deepEqual(photoWeight(null, 60, 'lb'), { text: '132.3', kg: 60, refusal: null })
  assert.equal(Math.round(photoWeight('181', 82, 'lb').kg! * 10) / 10, 82.1)
  assert.equal(photoWeight('82,5', 80, 'kg').kg, 82.5)
  for (const empty of [photoWeight('', 82, 'lb'), photoWeight(null, null, 'lb')]) assert.deepEqual(empty, { text: '', kg: null, refusal: null })
  assert.deepEqual(photoWeight('20', 82, 'kg'), { text: '20', kg: null, refusal: 'Enter a weight between 30 and 300 kg.' })
})

test('progress camera release stops every attached track and clears the video element', () => {
  const stopped: string[] = []
  const track = (id: string) => ({
    enabled: true,
    stop() { stopped.push(id) },
  }) as unknown as MediaStreamTrack
  const videoTrack = track('video')
  const audioTrack = track('audio')
  const attachedTrack = track('attached')
  const retainedStream = { getTracks: () => [videoTrack, audioTrack] } as MediaStream
  const attachedStream = { getTracks: () => [attachedTrack, videoTrack] } as MediaStream
  let paused = 0
  const video = {
    srcObject: attachedStream,
    pause() { paused += 1 },
  } as unknown as HTMLVideoElement

  assert.equal(releaseProgressCamera(retainedStream, video), 3)
  assert.deepEqual(stopped, ['video', 'audio', 'attached'])
  assert.equal(videoTrack.enabled, false)
  assert.equal(audioTrack.enabled, false)
  assert.equal(attachedTrack.enabled, false)
  assert.equal(video.srcObject, null)
  assert.equal(paused, 1)
})

test('progress camera never requests audio and releases capture on page lifecycle boundaries', () => {
  const source = readFileSync(new URL('../src/components/progress/ProgressCamera.tsx', import.meta.url), 'utf8')
  assert.doesNotMatch(source, /audio:\s*true/)
  assert.match(source, /getUserMedia\(\{\s*audio:\s*false/)
  assert.match(source, /addEventListener\('pagehide',\s*suspend\)/)
  assert.match(source, /addEventListener\('visibilitychange',\s*visibility\)/)
  assert.match(source, /const encoded[\s\S]*?stop\(\)[\s\S]*?blob = await encoded/)
})

test('a photo just taken is filed under the person\'s own day and shows the totals up to it', () => {
  // iPhone ProgressPhotoEngine files a photo under takenAt.apexDateKey, the phone's own day, and VisualProgressView's
  // "New capture" card carries figures(through:) for that day while the switch is on.
  const zone = process.env.TZ ?? Intl.DateTimeFormat().resolvedOptions().timeZone
  try {
    process.env.TZ = 'Asia/Bangkok'
    const takenAt = Date.parse('2026-12-11T23:30:00Z')
    assert.equal(localDay(takenAt), '2026-12-12', 'taken at 06:30 on the 12th in Bangkok')
    const morning = { ...journeyReceipt('2026-12-12'), started_at: '2026-12-11T23:00:00Z', completed_at: '2026-12-11T23:20:00Z' }
    const data: AppData = { ...EMPTY_DATA, workout_sessions: [morning], workout_logs: [journeySet(morning, 'Squat', 60, 5)] }
    assert.equal(journeyThrough(data, localDay(takenAt)).workouts, 1, 'the 06:00 workout that morning is counted')
    assert.equal(journeyThrough(data, new Date(takenAt).toISOString().slice(0, 10)).workouts, 0, 'the UTC day, the 11th, would leave it out')
  } finally {
    process.env.TZ = zone
  }
  const page = readFileSync(new URL('../src/pages/VisualProgress.tsx', import.meta.url), 'utf8')
  const store = readFileSync(new URL('../src/store/ProgressPhotoStore.tsx', import.meta.url), 'utf8')
  const camera = readFileSync(new URL('../src/components/progress/ProgressCamera.tsx', import.meta.url), 'utf8')
  assert.match(store, /local_date: input\.localDate \?\? localDay\(Date\.parse\(now\)\), captured_at: now,/,
    'a new photo is saved under the day it was taken where the person is')
  assert.match(page, /camera && showTotals[\s\S]{0,120}progressJourney\(\{[^}]*through: localDay\(Date\.now\(\)\)/)
  assert.doesNotMatch(store + page, /todayIso/, 'neither reads the UTC day')
  assert.match(page, /<ProgressCamera [^>]*figures=\{captureFigures\}/)
  const review = camera.slice(camera.indexOf('{preview ? ('), camera.indexOf(') : (', camera.indexOf('{preview ? (')))
  assert.match(review, /<JourneyStrip figures=\{figures\} \/>[\s\S]*Retake/, 'the totals sit above the review buttons')
})

test('Avatar places private visual progress before the performance body', () => {
  const web = readFileSync(new URL('../src/pages/AvatarPage.tsx', import.meta.url), 'utf8')
  const native = readFileSync(new URL('../ios/APEXNative/APEX/Features/Avatar/AvatarView.swift', import.meta.url), 'utf8')
  assert.ok(web.indexOf("navigate('/progress'") < web.indexOf('Performance identity + radar'))
  assert.ok(native.indexOf('visualProgressLink') < native.indexOf('bodyIndexCard'))
})
