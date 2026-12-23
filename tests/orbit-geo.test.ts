import test from 'node:test'
import assert from 'node:assert/strict'
import { calculateRunMetrics, filterGpsSamples, geographicDistanceM, routeDeviationM, routeNavigationCue, trackLegs, trimRoutePrivacy } from '../src/orbit/domain/geo.ts'
import { exportGpx, importGpx } from '../src/orbit/domain/gpx.ts'
import { posterMetadata, posterSvg } from '../src/orbit/domain/poster.ts'
import { cardiacDriftPct, segmentEffort, segmentSummary } from '../src/orbit/domain/analysis.ts'
import type { OrbitRun, PersonalSegment, TrackSample } from '../src/orbit/domain/types.ts'

function track(count = 180): TrackSample[] {
  return Array.from({ length: count }, (_, index) => ({
    lat: 47.37,
    lng: 8.54 + index * 0.00009,
    elevation_m: 410 + index * 0.08,
    recorded_at: 1_720_000_000_000 + index * 10_000,
    accuracy_m: 5,
    heart_rate_bpm: 135 + Math.floor(index / 40),
    cadence_spm: 168,
  }))
}

function runWith(samples: TrackSample[]): OrbitRun {
  const metrics = calculateRunMetrics(samples, [], 70)
  return {
    id: '00000000-0000-4000-8000-000000000101', user_id: '00000000-0000-4000-8000-000000000001', client_idempotency_key: 'run-1',
    local_date: '2026-07-13', started_at: new Date(samples[0].recorded_at).toISOString(), ended_at: new Date(samples.at(-1)!.recorded_at).toISOString(),
    mission: 'aerobic_base', route_id: null, campaign_session_id: null, shoe_id: null, samples, pauses: [], manual_laps_m: [], metrics,
    check_in: { perceived_effort: 4, legs: 'normal', discomfort: 'none', note: '' }, status: 'completed', sync_state: 'local',
    created_at: '2026-07-13T08:00:00.000Z', updated_at: '2026-07-13T09:00:00.000Z',
  }
}

test('GPS engine rejects impossible jumps but keeps defensible running samples', () => {
  const samples = track()
  samples.splice(30, 0, { ...samples[29], lat: 50, lng: 12, recorded_at: samples[29].recorded_at + 3_000 })
  const filtered = filterGpsSamples(samples)
  assert.equal(filtered.rejected.length, 1)
  assert.equal(filtered.accepted.length, samples.length - 1)
  const metrics = calculateRunMetrics(samples, [], 70)
  assert.ok(metrics.distance_m > 1_000 && metrics.distance_m < 1_500)
  assert.ok(metrics.splits.length >= 1)
  assert.equal(metrics.calories_kcal, Math.round(70 * metrics.distance_m / 1000))
  assert.notEqual(metrics.gps_confidence, 'low')
})

test('pause intervals reduce elapsed time and missing sensor facts remain missing', () => {
  const samples = track(40).map((sample) => ({ ...sample, heart_rate_bpm: null, cadence_spm: null, elevation_m: null }))
  const pause = { started_at: samples[10].recorded_at, ended_at: samples[16].recorded_at }
  const metrics = calculateRunMetrics(samples, [pause], 58)
  assert.equal(metrics.elapsed_s, 330)
  assert.equal(metrics.heart_rate_avg, null)
  assert.equal(metrics.cadence_avg, null)
  assert.equal(metrics.elevation_gain_m, null)
})

test('route deviation and navigation cues are factual and deterministic', () => {
  const route = track(20)
  const onRoute = { lat: route[8].lat, lng: route[8].lng }
  const farAway = { lat: route[8].lat + 0.01, lng: route[8].lng }
  assert.ok((routeDeviationM(onRoute, route) ?? 999) < 2)
  assert.ok((routeDeviationM(farAway, route) ?? 0) > 500)
  const cue = routeNavigationCue(onRoute, route)
  assert.ok(cue)
  assert.match(cue.instruction, /Continue|finish/)
  assert.ok(cue.remaining_m > 0)
})

test('privacy trimming removes both exact ends before poster export', () => {
  const samples = track(160)
  const trimmed = trimRoutePrivacy(samples, 200)
  assert.ok(trimmed.length < samples.length)
  assert.ok(geographicDistanceM(samples[0], trimmed[0]) >= 190)
  assert.ok(geographicDistanceM(samples.at(-1)!, trimmed.at(-1)!) >= 190)
  const run = runWith(samples)
  const metadata = posterMetadata(run, 'constellation', '<Constantine>', 200, true)
  const svg = posterSvg(metadata, '<private note>')
  assert.ok(metadata.visible_points.length > 1)
  assert.doesNotMatch(svg, /<private note>/)
  assert.match(svg, /&lt;private note&gt;/)
  assert.match(svg, /TRIMMED 200 M/)
  const thai = posterSvg(metadata, '', (text) => `<${text}>`)
  for (const words of ['PACE', 'START AND FINISH TRIMMED', '200 M', 'PRIVATE BY DEFAULT', run.local_date]) assert.ok(thai.includes(`&lt;${words}&gt;`), words)
  assert.match(svg, /cx="55\.0" cy="585\.0" r="11" fill="#34d399"/)
  assert.match(svg, /cx="825\.0" cy="585\.0" r="11" fill="#fbbf24"/)
})

test('GPX import and export preserve usable private route geometry', () => {
  const points = track(6)
  const xml = exportGpx('River & Hill', points)
  assert.match(xml, /River &amp; Hill/)
  const restored = importGpx(xml)
  assert.equal(restored.name, 'River & Hill')
  assert.equal(restored.points.length, points.length)
  assert.ok(Math.abs(restored.points[2].lng - points[2].lng) < 0.000001)
  assert.throws(() => importGpx('<gpx></gpx>'), /No usable route points/)
})

/* 5:30 per kilometre, one fix every 3 s, a five minute pause after 2.5 km. */
function pausedFiveKilometres(movedM: number, climbedM: number) {
  const lngPerM = 1 / (111_194.93 * Math.cos(47 * Math.PI / 180))
  const samples: TrackSample[] = []
  let time = 1_800_000_000_000
  let metres = 0
  let elevation = 400
  const record = (): void => { samples.push({ lat: 47, lng: 8 + metres * lngPerM, elevation_m: elevation, recorded_at: time, accuracy_m: 5, heart_rate_bpm: 150, cadence_spm: null }) }
  const runTo = (target: number): void => { while (metres < target) { time += 3_000; metres += 3_000 / 330; record() } }
  record()
  runTo(2_500)
  const pause = { started_at: time + 500, ended_at: time + 300_500 }
  time += 300_000
  metres += movedM
  elevation += climbedM
  time += 1_000
  record()
  runTo(5_020 + movedM)
  return { samples, pause }
}

test('a pause adds no distance, time, split or climb, however far the person moved in it', () => {
  for (const [movedM, climbedM] of [[0, 0], [100, 0], [4_000, 60]]) {
    const { samples, pause } = pausedFiveKilometres(movedM, climbedM)
    const metrics = calculateRunMetrics(samples, [pause], 70)
    assert.deepEqual(metrics.splits.map((split) => split.pace_sec_km), [330, 330, 330, 330, 330], `moved ${movedM} m`)
    assert.ok(Math.abs(metrics.distance_m - 5_020) <= 10, `moved ${movedM} m, got ${metrics.distance_m} m`)
    assert.ok(Math.abs(metrics.moving_s - 5_020 * 0.33) <= 5)
    assert.ok(Math.abs(metrics.elapsed_s - 5_020 * 0.33) <= 5)
    assert.equal(metrics.avg_pace_sec_km, 330)
    assert.equal(metrics.best_pace_sec_km, 330)
    assert.equal(metrics.elevation_gain_m, 0)
    assert.equal(metrics.rejected_samples, 0)
    assert.deepEqual(metrics.splits.map((split) => split.elevation_delta_m), [0, 0, 0, 0, 0])
  }
})

test('finishing while paused does not subtract the time after the last fix', () => {
  const samples = track(40)
  const last = samples.at(-1)!.recorded_at
  assert.equal(calculateRunMetrics(samples, [{ started_at: last + 1_000, ended_at: last + 600_000 }], 70).elapsed_s, 390)
  assert.equal(calculateRunMetrics(samples, [{ started_at: last + 1_000, ended_at: null }], 70).elapsed_s, 390)
})

test('a segment compares completed runs of its own route and its recent time is the newest run', () => {
  const segment: PersonalSegment = { id: 'segment', user_id: 'user', route_id: 'route', name: 'Bridge', start_distance_m: 0, end_distance_m: 500, created_at: '', updated_at: '', sync_state: 'local' }
  const attempt = (id: string, started_at: string, seconds: number, patch: Partial<OrbitRun> = {}): OrbitRun => ({
    ...runWith(track(90).map((sample, index) => ({ ...sample, recorded_at: 1_800_000_000_000 + index * seconds * 1_000 }))), id, started_at, route_id: 'route', ...patch,
  })
  const runs = [
    attempt('newest', '2027-01-20T07:00:00Z', 3), attempt('fastest', '2027-01-12T07:00:00Z', 2), attempt('oldest', '2027-01-02T07:00:00Z', 7),
    attempt('elsewhere', '2027-01-25T07:00:00Z', 1, { route_id: null }), attempt('discarded', '2027-01-26T07:00:00Z', 1, { status: 'discarded' }),
  ]
  for (const order of [runs, [...runs].reverse()]) {
    const summary = segmentSummary(segment, order)!
    assert.deepEqual([summary.recent.run_id, summary.best.run_id], ['newest', 'fastest'])
    assert.equal(summary.typical_s, summary.recent.duration_s, 'typical is the middle attempt, as on the iPhone')
  }
  assert.equal(segmentSummary(segment, runs.slice(3)), null)
})

test('the line of a run stops at a pause and every number stays', () => {
  const { samples, pause } = pausedFiveKilometres(4_000, 0)
  const first = samples.findIndex((sample) => sample.recorded_at > pause.started_at)
  assert.deepEqual(trackLegs(samples, []), [samples])
  assert.deepEqual(trackLegs(samples, [pause]), [samples.slice(0, first), samples.slice(first)])

  const recorded = { ...runWith(samples), pauses: [pause], metrics: calculateRunMetrics(samples, [pause], 70) }
  const old = { ...recorded, metrics: { ...recorded.metrics, pauses_excluded: undefined } }
  const poster = (run: OrbitRun) => posterSvg(posterMetadata(run, 'minimal', 'Runner', 200, false))
  const route = (run: OrbitRun) => /<path d="([^"]+)"/.exec(poster(run))![1]
  assert.match(route(recorded), /^M[^ML]+L[^ML]+M[^ML]+L[^ML]+$/)
  assert.match(route(old), /^M[^ML]+L[^ML]+$/, 'its distance counts the pause, so its line does too')
  assert.equal(poster(recorded).replace(route(recorded), ''), poster(old).replace(route(old), ''))
})

test('segments and cardiac drift leave the pause out of a new run and keep the numbers of an old one', () => {
  const { samples, pause } = pausedFiveKilometres(100, 0)
  const segment: PersonalSegment = { id: 'segment', user_id: 'user', route_id: 'route', name: 'Bridge', start_distance_m: 2_000, end_distance_m: 3_000, created_at: '', updated_at: '', sync_state: 'local' }
  const recorded = { ...runWith(samples), pauses: [pause], metrics: calculateRunMetrics(samples, [pause], 70) }
  const old = { ...recorded, metrics: { ...recorded.metrics, pauses_excluded: undefined } }

  assert.equal(segmentEffort(recorded, segment)!.pace_sec_km, 330)
  assert.ok(Math.abs(segmentEffort(recorded, segment)!.duration_s - 330) <= 3)
  assert.equal(segmentEffort(old, segment)!.duration_s, 598)
  const long = track(400).map((sample, index) => index < 100 ? sample : { ...sample, recorded_at: sample.recorded_at + 900_000 })
  const rest = { started_at: long[99].recorded_at + 1_000, ended_at: long[100].recorded_at - 1_000 }
  const steady = long.map((sample) => ({ ...sample, heart_rate_bpm: 150 }))
  assert.equal(cardiacDriftPct(steady, [rest]), 0)
  assert.notEqual(cardiacDriftPct(steady), 0)
})
