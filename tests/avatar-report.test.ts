import assert from 'node:assert/strict'
import { test } from 'node:test'
import { reportAwards, avatarReportHTML, downloadableAvatarReport, reportBodyweight, reportExerciseRecords, reportSessionBodyweights } from '../src/lib/avatarReport.ts'
import { avatarReportRange, reportHabits } from '../src/lib/avatarReportRange.ts'
import { buildExerciseFamilies, exerciseChartTitle } from '../src/lib/strengthProgress.ts'
import { EMPTY_DATA } from '../src/lib/types.ts'
import { seedProfile } from '../src/data/seed.ts'
import { liftedMassCaption } from '../src/lib/liftedMassComparison.ts'

const noWork = { sets: 0, recordedReps: null, liftedKg: null, loadedReps: 0, missingReps: false, missingVolume: false }
const loads = (...rows: Array<[string, number, number | null]>) =>
  rows.map(([date, kg, reps], i) => ({ sessionId: 'session-' + i, date, work: noWork, heaviestSet: { kg, reps } }))
const input = { name: 'A <B>', locale: 'en', today: '2026-11-08', snapshots: [],
  observed: { flexibility: 0 }, training: { focus: 'Limited history' as const, workouts: 0,
    counts: { Resistance: 0, Cardio: 0, Mobility: 0 }, running: 0, medianReps: null, comparison: null, from: '2026-08-11', days: 90 },
  families: [], translate: (s: string) => s }

test('report preserves partial scores and only charts recorded data', () => {
  const html = avatarReportHTML(input)
  assert.match(html, /Body Flexibility<\/h3><b class="score">0</)
  assert.doesNotMatch(html, /Overall Fitness Level|All-time training totals|Most trained exercises|No data/)
  assert.doesNotMatch(avatarReportHTML({ ...input, observed: {} }), /<section>/)
  assert.doesNotMatch(html, /<svg/)
  assert.match(html, /A &lt;B&gt;/)
  assert.match(html, /<h1>Building your baseline<\/h1>/)
  assert.doesNotMatch(html, /Classified workouts 0/)
})

test('report exports every frequency rank, graphs only loaded exercises and escapes names', () => {
  const families = Array.from({ length: 11 }, (_,i) => ({
    key: 'lift-' + i, sessions: [], name: 'Lift '+i+' <test>', work: noWork, sessionCount: 20-i, variants: [{
      name: 'Variation '+i, work: noWork, sessionCount: 20-i,
      points: [], sessions: i ? loads(['2026-10-01',50,8], ['2026-11-06',52.5,6]) : [],
    }],
  }))
  const html = avatarReportHTML({ ...input, families })
  assert.equal((html.match(/<tr class="family">/g) || []).length, 11)
  assert.equal((html.match(/<svg/g) || []).length, 10)
  assert.match(html, /Personal best · <strong>6 reps × 52.5 kg/)
  assert.match(html, /Lift 10 &lt;test&gt;/)
  assert.doesNotMatch(html, /<test>|NaN|Infinity/)
})

test('family frequency keeps each variation while charts require comparable sessions of the same variation', () => {
  const html = avatarReportHTML({ ...input, families: [{
    key: 'family:hip_thrust', sessions: [], name: 'Hip Thrust', work: { ...noWork, recordedReps: 123, liftedKg: 1500, loadedReps: 100, missingVolume: true }, sessionCount: 3, variants: [
      { name: 'Dumbbell Hip Thrust', work: { ...noWork, recordedReps: 83, liftedKg: 1200, loadedReps: 80 }, sessionCount: 2, points: [], sessions: loads(['2026-09-01',24,8], ['2026-09-12',28,6]) },
      { name: 'Single-Leg Hip Thrust', work: { ...noWork, recordedReps: 40, liftedKg: 300, loadedReps: 20, missingVolume: true }, sessionCount: 2, points: [], sessions: loads(['2026-09-01',8,10]) },
    ],
  }] })
  assert.equal((html.match(/<tr class="family">/g) ?? []).length, 1)
  assert.match(html, /1\. Hip Thrust<\/th><td data-label="Sessions">3<\/td>/)
  assert.match(html, /data-label="Recorded reps">123</)
  assert.match(html, /data-label="Lifted volume" title="1,500 kg">at least 1.5 tons</)
  assert.match(html, /data-label="Load per rep">15 kg\*</)
  assert.match(html, /data-label="Lifted volume" title="300 kg">at least 300 kg</)
  assert.equal((html.match(/<tr class="variant">/g) ?? []).length, 2)
  assert.match(html, /<h3>Hip Thrust · With Dumbbells<\/h3>/)
  assert.doesNotMatch(html, /<h3>Single-Leg Hip Thrust<\/h3>/)
  assert.match(html, /<dt>Recorded reps<\/dt><dd>83<\/dd>/)
  assert.match(html, /<dt>Lifted volume<\/dt><dd>1.2 tons<\/dd>/)
})

test('report leads with the athlete category, totals and comparison before secondary detail or charts', () => {
  const work = { ...noWork, sets:4, recordedReps:28, liftedKg:160, loadedReps:16, missingReps:true, missingVolume:true }
  const family = { name:'Split Squat', work, sessionCount:2,
    variants:[{ name:'Bulgarian Split Squat', work, sessionCount:2, points: [], sessions: loads(['2026-11-07',10,8], ['2026-11-07',14,null]) }] }
  const training = { ...input.training, focus:'Resistance-focused' as const, workouts:3, counts:{ Resistance:3, Cardio:0, Mobility:0 }, comparison:{name:'Split Squat', reps:8, previous:10, recent:14} }
  const html = avatarReportHTML({ ...input, training, families:[family] })
  assert.match(html, /<header class="profile">.*<h1>Strength athlete<\/h1>.*<\/header>/)
  const order = ['</header>', '<h2>All-time training totals</h2>', '<h3>Lifted volume</h3>', '<div class="comparison">', 'Fictional one-lift benchmark', '<h3>Performed sets</h3>', '<h3>Recorded reps</h3>', 'Classified workouts 3', '<h2>Recorded load</h2>'].map(value => html.indexOf(value))
  assert.ok(order.every((position, i) => position >= 0 && (!i || position > order[i - 1])))
  assert.doesNotMatch(html,/Matched working load|Median session-best|Known external load|Volume sums each/)
  assert.match(html,/\* Incomplete records/)
  assert.ok(html.indexOf('<h2>Recorded load</h2>') < html.indexOf('<h2>Most trained exercises</h2>'))
  assert.match(html, /Performed sets<\/h3><b class="score">4<\/b>/)
  assert.match(html, /Recorded reps<\/h3><b class="score">28\*<\/b>/)
  assert.match(html, /Lifted volume<\/h3><b class="score">at least 160 kg<\/b>/)
  assert.doesNotMatch(html, /<h2>Reps per session|<h2>Recorded volume per session|≈/)
  assert.ok(html.includes(liftedMassCaption(160, 'en')!.caption))
  assert.match(html, /#1 · Nov 7, 2026 · 8 reps × 10 kg/)
  assert.match(html, /#2 · Nov 7, 2026 · 14 kg/)
  assert.equal(new Set([...html.matchAll(/<circle cx="([^"]+)"/g)].map(match => match[1])).size,2)
  assert.match(html, /<\/svg>[\s\S]*?<dl><div><dt>Recorded reps<\/dt><dd>28\*<\/dd><\/div><div><dt>Lifted volume<\/dt><dd>at least 160 kg<\/dd>/)
})

test('strength pages lead with the greatest load change across regions, including logged push-up weight', () => {
  const data = recordedHistory()
  const log = (session_id: string, exercise_name: string, movement_id: string, weight_kg: number | null, reps: number | null = 10) => ({
    session_id, exercise_name, movement_id, weight_kg, reps, id: session_id + movement_id,
    user_id:'user', exercise_id:null, set_no:1, skipped:false,
  })
  data.workout_logs = [
    log('s0','Dumbbell Hip Thrust','hip_thrust_dumbbell',10), log('s1','Dumbbell Hip Thrust','hip_thrust_dumbbell',15),
    // A plain push-up saved blank carried no added load; a weighted one saved blank stays unknown.
    log('s0','Strict Push-Up','push_up',null), log('s1','Strict Push-Up','push_up',16),
    log('s2','Weighted Push-Up','weighted_push_up',null),
    log('s0','Dumbbell Romanian Deadlift','dumbbell_romanian_deadlift',16),
    log('s1','Dumbbell Romanian Deadlift','dumbbell_romanian_deadlift',16,null),
    log('s0','Reverse Lunge','reverse_lunge',30), log('s1','Reverse Lunge','reverse_lunge',14),
    log('s0','Incline Push-Up','incline_push_up',0), log('s1','Incline Push-Up','incline_push_up',0),
    log('s0','Bench Press','barbell_bench_press',20,1),
  ]
  const range = {from:'2026-01-01',to:'2026-11-07',allTime:true}
  const families = buildExerciseFamilies(data, range)
  const html = avatarReportHTML({...input, families, range, exerciseRecords:reportExerciseRecords(data, range)})
  const progress = html.split('<section class="lifts">')[1].split('</article></section>')[0]
  assert.deepEqual([...progress.matchAll(/<article>.*?<h3>(.*?)<\/h3>/g)].map(match => match[1]), [
    'Push-Up · Strict', 'Lunge · Reverse', 'Hip Thrust · With Dumbbells', 'Romanian Deadlift · With Dumbbells', 'Bench Press',
  ])
  assert.match(progress, /Upper body<\/p><h3>Push-Up · Strict<\/h3>/)
  assert.match(progress, /#1 · Jan 1, 2026 · 10 reps · Bodyweight only/)
  assert.match(progress, /#2 · Nov 1, 2026 · 10 reps × 16 kg/)
  assert.match(progress, /#2 · Nov 1, 2026 · 16 kg/)
  assert.doesNotMatch(progress, /Incline Push-Up|Nov 2, 2026|NaN/)
})

test('rep-only progress compares complete sessions per variation once, including equipment without comparable kg', () => {
  const data = recordedHistory()
  const log = (day, name, movement, reps, setNo = 1, weight = null) => ({
    session_id:day, exercise_name:name, movement_id:movement, weight_kg:weight, reps, id:[day,name,setNo].join('-'),
    user_id:'user', exercise_id:null, set_no:setNo, skipped:false,
  })
  data.workout_logs = [
    log('s0','Strict Push-Up','push_up',10), log('s0','Strict Push-Up','push_up',8,2),
    log('s1','Strict Push-Up','push_up',24), log('s2','Incline Push-Up','incline_push_up',40),
    log('s0','Incline Push-Up','incline_push_up',35),
    log('s2','Knee Push-Up','knee_push_up',2),
    log('s1','Band Row','band_row',12), log('s2','Band Row','band_row',22),
    log('s0','Reverse Lunge','reverse_lunge',8,1,4), log('s1','Reverse Lunge','reverse_lunge',8,1,6),
  ]
  const range = {from:'2026-01-01',to:'2026-11-07',allTime:true}
  const families = buildExerciseFamilies(data, range)
  const html = avatarReportHTML({...input, families, range, exerciseRecords:reportExerciseRecords(data,range)})
  const section = html.split('<section class="rep-progress">')[1].split('</section>')[0]
  assert.match(section, /Upper body<\/p>Push-Up · Strict<\/th><td><b>18<\/b>.*?Jan 1, 2026.*?<td><b>24<\/b>/)
  assert.match(section, /Push-Up · Incline<\/th><td><b>35<\/b>.*?<td><b>40<\/b>/)
  assert.match(section, /Row · Band<\/th><td><b>12<\/b>.*?<td><b>22<\/b>/)
  assert.doesNotMatch(section, /Knee|Lunge|<svg/)
  assert.ok(html.indexOf('<section class="lifts">') < html.indexOf('<section class="rep-progress">'))
})

test('push-up hand estimates separate body contribution, recorded added load and dated personal records', () => {
  const data = recordedHistory()
  data.workout_logs = [0,10,4].map((weight,i) => ({
    session_id:'s'+i, exercise_name:'Strict Push-Up', movement_id:'push_up', weight_kg:weight, reps:10,
    id:'lift'+i, user_id:'user', exercise_id:null, set_no:1, skipped:false,
  }))
  const range = {from:'2026-01-01',to:'2026-11-07',allTime:true}
  const report = (weights = new Map([['s0',41],['s1',41],['s2',41]]), currentBodyweight = null) => {
    const families = buildExerciseFamilies(data,range), exerciseRecords = reportExerciseRecords(data,range)
    return avatarReportHTML({...input,families,exerciseRecords,sessionBodyweights:weights,currentBodyweight})
  }
  const panel = (html: string) => html.split('<aside class="push-load">')[1]?.split('</aside>')[0]
  assert.match(panel(report()), /First.*?Jan 1, 2026[\s\S]*?Bodyweight 41 kg[\s\S]*?Without backpack[\s\S]*?≈ 26 kg[\s\S]*?Bodyweight only/)
  assert.match(panel(report()), /Personal record.*?Nov 1, 2026[\s\S]*?Without backpack[\s\S]*?≈ 26 kg[\s\S]*?With backpack[\s\S]*?≈ 33 kg[\s\S]*?Added weight 10 kg/)
  assert.match(report(), /<h3>Lifted volume<\/h3><b class="score">140 kg</)
  assert.match(avatarReportHTML({...input,weightUnit:'lb',families:buildExerciseFamilies(data,range),exerciseRecords:reportExerciseRecords(data,range),sessionBodyweights:new Map([['s0',82.1]])}), /Bodyweight 181 lb/)
  assert.match(panel(report(new Map(),41)), /At current bodyweight/)
  assert.doesNotMatch(panel(report(new Map(),41)), /Personal record/)
  assert.equal(panel(report(new Map())),undefined)
  // A plain push-up saved without a weight carried no added load, as on the iPhone
  // (testEstimatedPushUpHandLoadUsesDatedBodyweightAndExplicitAddedLoad); a weighted one saved blank stays unknown.
  data.workout_logs.forEach(log => { log.weight_kg = null })
  assert.match(panel(report()), /≈ 26 kg[\s\S]*?Bodyweight only/)
  assert.doesNotMatch(panel(report()), /Added weight not recorded/)
  data.workout_logs.forEach(log => { log.exercise_name = 'Weighted Push-Up'; log.movement_id = 'weighted_push_up' })
  assert.match(panel(report()), /≈ 26 kg[\s\S]*?Added weight not recorded/)
  assert.doesNotMatch(panel(report()), /Added weight 0 kg|Personal record/)
  data.workout_logs.forEach(log => { log.weight_kg = 10; log.exercise_name = 'Weighted or Feet-Elevated Push-Up'; log.movement_id = 'weighted_push_up' })
  assert.match(panel(report()), /≈ 33 kg[\s\S]*?Level-floor reference/)
  assert.doesNotMatch(panel(report()), /Personal record/)
  data.workout_logs.forEach(log => { log.exercise_name = 'Strict Push-Up'; log.movement_id = 'push_up' })
  const bodyweightSets = [{...data.workout_logs[1],id:'zero1',weight_kg:0,reps:7,set_no:2},
    {...data.workout_logs[1],id:'zero2',weight_kg:0,reps:5,set_no:3},
    {...data.workout_logs[1],id:'skipped',weight_kg:0,reps:99,set_no:4,skipped:true},
    {...data.workout_logs[1],id:'blank',weight_kg:null,reps:99,set_no:5}]
  data.workout_logs.push(...bodyweightSets)
  // The blank set counts as bodyweight work alongside the explicit 0 kg sets.
  assert.match(report(), /<b>Bodyweight only<\/b> · Performed sets 3 · 111 reps/)
  const high = { ...data.workout_logs[2], set_no:2, id:'outside', weight_kg:40 }
  data.workout_logs.push(high)
  assert.match(report(), /#3 · Nov 2, 2026 · 10 reps × 40 kg/)
  assert.doesNotMatch(panel(report()), /Nov 2, 2026/)
  assert.match(panel(report()), /First · Personal record/)
  data.workout_logs.pop()
  for (const [name, id, weight] of [['Incline Push-Up','incline_push_up',10], ['Bench Press','barbell_bench_press',10],
    ['Custom push-up','push_up',10], ['Strict Push-Up','push_up',31], ['Strict Push-Up','push_up',-2]]) {
    data.workout_logs.forEach(log => { log.exercise_name = name; log.movement_id = id; log.weight_kg = weight })
    assert.equal(panel(report()),undefined,name)
  }
})

test('feet-elevated push-up references compare peak load on the floor and at two example heights and exclude diamond and incline setups', () => {
  const data = recordedHistory()
  const range = {from:'2026-01-01',to:'2026-11-07',allTime:true}
  function render(name: string, id: string, added: number | number[], sessionBodyweights = new Map([['s1',41]]), currentBodyweight = null) {
    data.workout_logs = ['s0','s1'].map((session_id,i) => ({session_id, exercise_name:name, movement_id:id,
      weight_kg:Array.isArray(added) ? added[i] : added, reps:6, id:session_id+'-set', user_id:'user', exercise_id:null, set_no:1, skipped:false}))
    return avatarReportHTML({...input,families:buildExerciseFamilies(data,range),exerciseRecords:reportExerciseRecords(data,range),
      sessionBodyweights,currentBodyweight})
  }
  const panel = html => html.split('<aside class="push-load elevated">')[1]?.split('</aside>')[0]
  const model = html => html.split('<aside class="push-load setup-model">')[1]?.split('</aside>')[0]
  for (const [name, id] of [['Feet-Elevated Push-Up','feet_elevated_push_up'],['Weighted or Feet-Elevated Push-Up','weighted_push_up'],
    ['Decline Push-Up','decline_push_up_high_feet']]) {
    const html = render(name,id,10)
    assert.match(panel(html), /Feet elevated · Peak load from bodyweight/)
    assert.match(panel(html), /41 kg · Without backpack · Nov 1, 2026/)
    assert.match(panel(html), /Reference heights.*?<b>0 cm<\/b><strong>≈ 26 kg.*?30 cm<\/b><strong>≈ 29 kg.*?61 cm<\/b><strong>≈ 30 kg/)
    assert.equal(panel(html),panel(render(name,id,30)))
    assert.match(model(html), /With backpack/)
    assert.match(model(html), /Bodyweight 41 kg · Added weight 10 kg[\s\S]*?30 cm<\/b><strong>≈ 37 kg.*?61 cm<\/b><strong>≈ 37 kg/)
    assert.doesNotMatch(model(html), /Personal record/)
    for (const added of [null,0,31]) assert.equal(model(render(name,id,added)),undefined)
    assert.doesNotMatch(panel(html), /Added weight|record|33 kg/)
    if (id !== 'weighted_push_up') assert.doesNotMatch(html, /<h4>Estimated load at the hands/)
  }
  assert.match(panel(render('Decline Push-Up','decline_push_up_high_feet',10,new Map(),50)), /50 kg · Without backpack · At current bodyweight/)
  assert.equal(panel(render('Decline Push-Up','decline_push_up_high_feet',10,new Map())),undefined)
  const endpoints = model(render('Weighted or Feet-Elevated Push-Up','weighted_push_up',[5,10],new Map([['s0',40],['s1',41]])))
  assert.match(endpoints, /First · Jan 1, 2026[\s\S]*?40 kg · Added weight 5 kg[\s\S]*?Latest · Nov 1, 2026[\s\S]*?41 kg · Added weight 10 kg/)
  assert.match(model(render('Decline Push-Up','decline_push_up_high_feet',10,new Map(),50)), /At current bodyweight/)
  for (const [name,id] of [['Diamond Push-Up','diamond_push_up'],['Diamond or Close-Grip Push-Up','diamond_push_up'],
    ['Close-Grip Push-Up','close_grip_push_up']]) {
    const html = render(name,id,10)
    const narrow = html.split('<aside class="push-load narrow">')[1]?.split('</aside>')[0]
    assert.match(narrow, /Narrow-grip reference · Half shoulder width.*?41 kg · Without backpack · Nov 1, 2026[\s\S]*?≈ 27 kg/)
    assert.doesNotMatch(narrow, /Added weight|Personal record/)
    assert.match(model(html), /Half shoulder width[\s\S]*?41 kg · Added weight 10 kg[\s\S]*?≈ 34 kg/)
    assert.doesNotMatch(model(html), /Personal record/)
    assert.match(html, /#2 · Nov 1, 2026 · 6 reps × 10 kg/)
    assert.match(html, /Lifted volume<\/h3><b class="score">120 kg</)
    assert.doesNotMatch(html, /<h4>Estimated load at the hands|<h4>Feet elevated/)
  }
  for (const [name,id] of [['Incline Push-Up','incline_push_up'],['Decline Push-Up','push_up'],['Diamond or Close-Grip Push-Up','band_row']]) {
    assert.doesNotMatch(render(name,id,0), /<aside class="push-load/)
  }
})

test('the cover distinguishes zero volume from unrecorded volume', () => {
  const cover = (liftedKg: number | null) => avatarReportHTML({ ...input, families:[{
    name:'Squat', work:{ ...noWork, sets:1, liftedKg }, sessionCount:1, variants:[],
  }] }).split('<section class="totals-section">')[1].split('</section>')[0]
  assert.match(cover(0), /Lifted volume<\/h3><b class="score">0 kg<\/b>/)
  assert.doesNotMatch(cover(0), /class="comparison"/)
  assert.doesNotMatch(cover(null), /Lifted volume/)
  assert.match(cover(null), /Performed sets/)
})

test('one observed score snapshot shows its values without drawing any trend', () => {
  const snapshot = { id:'sample', user_id:'u', date:'2026-11-05', overall:42, health:40, joint:50,
    flexibility:60, endurance:55, strength:50, strength_lower:36, strength_upper:64 }
  const html = avatarReportHTML({ ...input, snapshots:[snapshot] })
  assert.match(html, /Overall Fitness Level<\/h3><b class="score">42</)
  assert.doesNotMatch(html, /<svg/)
  assert.equal((avatarReportHTML({ ...input, snapshots:[snapshot,{ ...snapshot, date:'2026-11-06' }] }).match(/<svg /g) ?? []).length,8)
})

test('download fetches only the selected object and embeds its WebP next to the localized fact', async t => {
  const family = { key:'squat', name:'Squat', sessionCount:1, variants:[], sessions:[],
    work:{ ...noWork, sets:1, recordedReps:10, liftedKg:200, loadedReps:10 } }
  const options = { ...input, locale:'de', families:[family] }
  const object = liftedMassCaption(200, 'de')!
  const webp = 'UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEAAUAmJaQAA3AA/v89WAAAAA=='
  const fetchImage = t.mock.method(globalThis, 'fetch', async () => new Response(Buffer.from(webp, 'base64')))
  const html = await downloadableAvatarReport(options, '/APXAppiC/')
  assert.equal(fetchImage.mock.callCount(),1)
  assert.equal(fetchImage.mock.calls[0].arguments[0], '/APXAppiC/award-objects/' + object.artwork)
  assert.deepEqual([...html.matchAll(/<img[^>]+src="([^"]+)"/g)].map(match => match[1]), ['data:image/webp;base64,' + webp])
  assert.match(html, /<article class="volume-panel"><h3>Lifted volume<\/h3><b class="score">200 kg<\/b><div class="comparison"><img class="award-art"/)
  assert.ok(html.includes(object.fact.replaceAll('&', '&amp;').replaceAll("'", '&#39;')))

  const textOnly = avatarReportHTML(options)
  fetchImage.mock.mockImplementation(async () => new Response('<html>missing</html>'))
  assert.equal(await downloadableAvatarReport(options, '/APXAppiC/'),textOnly)
  fetchImage.mock.mockImplementation(async () => { throw new TypeError('Offline') })
  assert.equal(await downloadableAvatarReport(options, '/APXAppiC/'),textOnly)
  const before = fetchImage.mock.callCount()
  assert.equal(await downloadableAvatarReport(input, '/APXAppiC/'),avatarReportHTML(input))
  assert.equal(fetchImage.mock.callCount(),before)
})

test('an unconfirmed default profile mass cannot supply bodyweight in a report', () => {
  const profile = seedProfile('user')
  profile.weight_kg = 70
  const data = { ...EMPTY_DATA, profile, health_metrics: [
    { id:'future',user_id:'user',date:'2027-01-01',weight_kg:70,vo2max:null,resting_hr:null },
    { id:'other',user_id:'other',date:'2026-11-07',weight_kg:70,vo2max:null,resting_hr:null },
  ] }
  assert.equal(reportBodyweight(data, input.today),null)
  data.health_metrics.push({ ...data.health_metrics[0], id:'known', date:'2026-11-07' })
  assert.equal(reportBodyweight(data, input.today),70)
})

test('the report takes the newest weigh-in and prints it in the chosen unit', () => {
  const profile = { ...seedProfile('user'), weight_kg: 82 }
  const day = '2026-11-20'
  const weighIn = { id: 'today', user_id: 'user', date: day, weight_kg: 78.5 } as (typeof EMPTY_DATA)['daily_logs'][number]
  assert.equal(reportBodyweight({ ...EMPTY_DATA, profile, daily_logs: [weighIn] }, day), 78.5)
})

function recordedHistory() {
  const profile = seedProfile('user')
  const session = (id, date) => ({id, date, user_id:'user', completed:true})
  const log = (session_id, exercise_name, movement_id, set_no, weight_kg, reps, changes = {}) => ({
    id:[session_id,movement_id,set_no].join('-'), user_id:'user', exercise_id:null, exercise_name, movement_id,
    session_id, set_no, weight_kg, reps, skipped:false, ...changes,
  })
  const lunge = (day, set, weight, reps, changes = {}) => log(day,'Reverse Lunge','reverse_lunge',set,weight,reps,changes)
  return {...EMPTY_DATA,profile,workout_sessions:[session('s0','2026-01-01'),session('s1','2026-11-01'),session('s2','2026-11-02'),session('s3','2026-11-07')],
    workout_logs:[lunge('s0',1,0,8),lunge('s0',2,10,8),lunge('s1',2,24,1),lunge('s1',1,25,6),lunge('s1',3,26,null),lunge('s2',1,12,10),
      lunge('s3',1,100,1),lunge('s2',2,1000,1,{skipped:true}), log('s2','Bench Press','barbell_bench_press',1,35,1),
      log('s2','Bench Press','barbell_bench_press',2,40,3),
      log('s2','Bench Press','barbell_bench_press',3,1000,1,{user_id:'another'})]}
}

const period = {from:'2026-11-01',to:'2026-11-06',allTime:false}
function exampleReport() {
  const data = recordedHistory()
  return {...input,joined:'2025-08-05',range:period,currentBodyweight:88,exerciseRecords:reportExerciseRecords(data, period),
    sessionBodyweights:new Map([['s0',39],['s1',42],['s2',41]]), families:buildExerciseFamilies(data, period)}
}
test('split records keep the first recorded load, current in-range work, mid-period best and a lighter real single', () => {
  const html = avatarReportHTML(exampleReport())
  // Before is the first session's working load: its heaviest set, 10 kg, not its first set at 0 kg.
  // A reverse lunge holds a dumbbell in each hand: the body carries both.
  assert.match(html, /<h5>Before<\/h5>[\s\S]*?Jan 1, 2026<\/time><span>8 reps<\/span>[\s\S]*?Joined FITR MAX · Aug 5, 2025[\s\S]*?Added weight<\/dt><dd>2 × 10 kg[\s\S]*?Body \+ load<\/dt><dd>59 kg/)
  assert.match(html, /<h5>After<\/h5>[\s\S]*?Nov 2, 2026<\/time>[\s\S]*?Added weight<\/dt><dd>2 × 12 kg[\s\S]*?Body \+ load<\/dt><dd>65 kg/)
  // 26 kg saved with its reps cleared is still the heaviest working load of the period.
  assert.match(html, /class="personal-record"><h4>Personal record<\/h4><p>Nov 1, 2026 · Best in range<\/p>\s*<dl><div><dt>Added weight<\/dt><dd>2 × 26 kg<\/dd><\/div><div><dt>Body \+ load<\/dt><dd>94 kg<\/dd>/)
  assert.match(html, /class="personal-record"><h4>Personal record<\/h4><p>3 reps · Nov 2, 2026 · Best in range<\/p>\s*<dl><div><dt>Added weight<\/dt><dd>40 kg<\/dd>/)
  assert.match(html, /Best single<\/b> · 1 rep × 24 kg · Nov 1, 2026/)
  assert.match(html, /Best single<\/b> · 1 rep × 35 kg · Nov 2, 2026/)
  assert.doesNotMatch(html,/1RM|1000 kg|Nov 7, 2026/)
})

test('an ordinary exercise performed once needs an actual single for a record card', () => {
  const data = recordedHistory()
  data.workout_logs = data.workout_logs.filter(log => log.reps !== 1)
  const report = exampleReport()
  const bench = buildExerciseFamilies(data, period).filter(family => family.variants.some(v => v.key === 'movement:barbell_bench_press'))
  const html = avatarReportHTML({...report, families: bench, exerciseRecords: reportExerciseRecords(data, period)})
  assert.doesNotMatch(html, /<section class="lifts">/)
})

test('a session without a recorded load is no starting point and old sessions do not borrow current profile mass', () => {
  const data = recordedHistory()
  data.workout_logs.filter(log => log.session_id === 's0').forEach(log => { log.weight_kg = null })
  const exerciseRecords = reportExerciseRecords(data,period)
  const { date, weight, reps } = exerciseRecords.get('movement:reverse_lunge').before
  assert.deepEqual({ date, weight, reps }, { date:'2026-11-01', weight:26, reps:null })
  const html=avatarReportHTML({...exampleReport(),exerciseRecords,joined:undefined,sessionBodyweights:new Map()})
  assert.match(html,/<h5>Before<\/h5>\s*<time datetime="2026-11-01">Nov 1, 2026<\/time>[\s\S]*?Added weight<\/dt><dd>2 × 26 kg<\/dd>[\s\S]*?Body \+ load<\/dt><dd>&ndash;<\/dd>/)
  assert.match(html,/Personal record<\/h4><p>Nov 1, 2026 · Best in range<\/p>\s*<dl><div><dt>Added weight<\/dt><dd>2 × 26 kg<\/dd><\/div><div><dt>Body \+ load<\/dt><dd>&ndash;<\/dd>/)
  assert.doesNotMatch(html,/Joined FITR MAX|88 kg/)
})

test('a mixed-era hip thrust history starts at its first recorded load and keeps the chart and actual record for its owner', () => {
  const profile = seedProfile('user')
  const name = 'B-Stance or Single-Leg Hip Thrust'
  const days = [
    { date: '2026-08-07', count: 2, weight: null, movementId: null },
    { date: '2026-08-14', count: 3, weight: 8, movementId: null },
    { date: '2026-11-06', count: 3, weight: 36, movementId: 'b_stance_hip_thrust' },
  ]
  const data = { ...EMPTY_DATA, profile,
    workout_sessions: days.map(({date}) => ({ id: date, date, completed: true, user_id: profile.user_id })),
    workout_logs: days.flatMap(({date, count, weight, movementId}) => Array.from({length: count}, (_, i) => ({
      id: date + '-' + i, user_id: profile.user_id, session_id: date, set_no: i+1,
      reps: 10, weight_kg: weight, exercise_name: name, movement_id: movementId, exercise_id: null, skipped: false,
    }))),
  }
  const range = {from: days[0].date, to: input.today, allTime: true}
  const families = buildExerciseFamilies(data, range)
  assert.equal(families.length, 1)
  assert.equal(families[0].variants.length, 1)
  const variant = families[0].variants[0]
  assert.equal(variant.sessionCount, 3)
  assert.deepEqual(variant.points.map(p => [p.date,p.topWeight]), [['2026-08-14',8],['2026-11-06',36]])
  // Typed per side: 80 reps a side are 160 (iPhone recordedReps 160).
  assert.deepEqual(variant.work, {sets:8, recordedReps:160, liftedKg:2640, loadedReps:120, missingReps:false, missingVolume:true,
    repsBeyondTyped:true, volumeBeyondTyped:true})
  const exerciseRecords = reportExerciseRecords(data, range)
  const html = avatarReportHTML({...input, range, families, exerciseRecords})
  // The before panel starts at the first recorded load, the same session the chart starts with.
  assert.match(html, /<h5>Before<\/h5>\s*<time datetime="2026-08-14">Aug 14, 2026<\/time><span>10 reps<\/span>[\s\S]*?Added weight<\/dt><dd>8 kg<\/dd>/)
  assert.doesNotMatch(legPanel(html), /Aug 7, 2026|Recorded reps · 20|&ndash;/)
  assert.match(html, /#1 · Aug 14, 2026 · 10 reps × 8 kg/)
  assert.match(html, /<h4>Personal record<\/h4><p>10 reps · Nov 6, 2026<\/p>\s*<dl><div><dt>Added weight<\/dt><dd>36 kg<\/dd>/)
  assert.doesNotMatch(html, /<dt>Body \+ load|Best single|1RM/)
})

test('strength headings show variant modifiers once and keep custom names intact', () => {
  const family = { key:'family:hip_thrust', name:'Hip Thrust' }
  assert.deepEqual(exerciseChartTitle(family, 'Weighted Dumbbell Hip Thrusts', s => s),
    { title:'Hip Thrust', subtitle:'With Dumbbells' })
  assert.deepEqual(exerciseChartTitle(family, 'Hip Thrust', s => s), { title:'Hip Thrust', subtitle:'' })
  assert.deepEqual(exerciseChartTitle({ key:'name:custom', name:'Personal lift' }, 'My Lift', s => s),
    { title:'My Lift', subtitle:'' })
  assert.deepEqual(exerciseChartTitle(family, 'Cable Setup', s => s), { title:'Hip Thrust', subtitle:'Cable Setup' })
})

test('report periods use inclusive calendar boundaries, clamped months, and reject invalid custom dates', () => {
  const start = (period, end) => avatarReportRange(period, end, '2020-01-01','','')?.from
  assert.equal(start('month','2024-03-31'),'2024-03-01')
  assert.equal(start('month','2026-11-08'),'2026-10-09')
  assert.equal(start('quarter','2026-11-08'),'2026-08-09')
  assert.equal(start('half','2026-11-08'),'2026-05-09')
  assert.equal(start('year','2024-02-29'),'2023-03-01')
  assert.equal(start('all','2026-11-08'),'2020-01-01')
  const custom = (from,to) => avatarReportRange('custom','2026-11-08','2020-01-01',from,to)
  assert.deepEqual(custom('2026-07-01','2026-07-01'),{from:'2026-07-01',to:'2026-07-01',allTime:false})
  for (const dates of [['2026-02-30','2026-03-01'],['2026-05-03','2026-05-02'],['2026-10-01','2026-11-09']]) assert.equal(custom(...dates),null)
})
test('download embeds the same exercise illustration in both columns and keeps values when offline', async t => {
  const webp = 'UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEAAUAmJaQAA3AA/v89WAAAAA=='
  const fetchImage = t.mock.method(globalThis,'fetch',async () => new Response(Buffer.from(webp,'base64')))
  const html = await downloadableAvatarReport(exampleReport(),'/app/')
  assert.deepEqual(fetchImage.mock.calls.map(call=>call.arguments[0]).filter(url=>url.includes('leg-anatomy')),['/app/leg-anatomy/reverse_lunge.webp'])
  assert.equal((html.match(/<img alt="" src="data:image\/webp;base64,/g) ?? []).length,2)
  fetchImage.mock.mockImplementation(async () => new Response('missing',{status:404}))
  const offline = await downloadableAvatarReport(exampleReport(),'/app/')
  assert.doesNotMatch(offline,/<img/)
  assert.match(offline,/65 kg/)
})

test('session bodyweights exclude other accounts, superseded data, unsupported values and later weigh-ins', () => {
  const profile = seedProfile('user')
  const health = (id,date,kg,owner='user')=>({ id,date,user_id:owner,weight_kg:kg })
  const ev = (id,date,kg,changes={})=>({id,user_id:'user',metric:'body_mass',unit:'kg',measured_at:date,imported_at:date,value:kg,...changes})
  const session = (id,date,started)=>({id,date,user_id:'user',completed:true,started_at:started,completed_at:null})
  const masses=reportSessionBodyweights({...EMPTY_DATA,profile,
    daily_logs:[health('d1','2026-10-30',68),health('d2','2026-10-31',70)],
    health_metrics:[health('hk','2026-10-31',72),health('bad','2026-11-01',700),health('other','2026-11-01',99,'else')],
    fitness_evidence:[ev('old','2026-11-01T10:00:00Z',77),ev('correction','2026-11-01T11:00:00Z',69,{supersedes_id:'old'}),
      ev('later','2026-11-01T20:00:00Z',74),ev('future','2026-12-01T20:00:00Z',90)],
    workout_sessions:[session('early','2026-10-29',null),session('am','2026-11-01','2026-11-01T10:30:00Z'),
      session('pm','2026-11-01','2026-11-01T12:00:00Z'),session('next','2026-11-02',null)]},'2026-11-02')
  assert.deepEqual([...masses],[['am',72],['pm',69],['next',74]])
})

function splitSquatReport(rows: Array<[string, number | null, number | null]>, options: { range?: { from: string; to: string; allTime: boolean };
  weights?: Array<[string, number]>; joined?: string } = {}) {
  const profile = seedProfile('user')
  const data = { ...EMPTY_DATA, profile,
    workout_sessions: rows.map(([date], i) => ({ id: 'leg' + i, date, user_id: 'user', completed: true, started_at: date + 'T10:00:00Z' })),
    workout_logs: rows.map(([, weight_kg, reps], i) => ({ id: 'leg-set' + i, user_id: 'user', session_id: 'leg' + i, exercise_id: null,
      exercise_name: 'Bulgarian Split Squat', movement_id: 'bulgarian_split_squat', set_no: 1, weight_kg, reps, rir: 2, skipped: false })),
    health_metrics: [...(options.weights ?? []).map(([date, weight_kg], i) => ({ id: 'weight' + i, user_id: 'user', date, weight_kg })),
      { id: 'foreign', user_id: 'another', date: '2026-03-17', weight_kg: 150 }],
  }
  const range = options.range ?? { from: rows[0][0], to: rows.at(-1)![0], allTime: true }
  return avatarReportHTML({ ...input, range, joined: options.joined, families: buildExerciseFamilies(data, range),
    exerciseRecords: reportExerciseRecords(data, range), sessionBodyweights: reportSessionBodyweights(data, range.to) })
}
const legPanel = (html: string) => html.split('<aside class="leg-load">')[1]?.split('</aside>')[0] ?? ''

test('a load without reps reaches the working-leg panel as it reaches the chart', () => {
  const html = splitSquatReport([['2026-11-03', 20, 8], ['2026-11-10', 25, null]])
  // The chart's latest and best is the 25 kg day, so the panel's record cannot be the 20 kg day before it.
  assert.match(legPanel(html), /<h4>Personal record<\/h4><p>Nov 10, 2026<\/p>\s*<dl><div><dt>Added weight<\/dt><dd>2 × 25 kg/)
  assert.doesNotMatch(legPanel(html), /8 reps · Nov 3, 2026/)
  assert.doesNotMatch(html, /\b0 reps/)
})

test('the working-leg record is the heaviest working load, not the heaviest body plus load', () => {
  const html = splitSquatReport([['2026-02-01', 0, 8], ['2026-03-03', 12, 8], ['2026-03-10', 24, 8], ['2026-03-17', 20, 8],
    ['2026-03-24', 20, 8], ['2026-03-31', 18, 8], ['2026-04-01', 200, 8]], {
    range: { from: '2026-03-01', to: '2026-03-31', allTime: false }, joined: '2026-01-30',
    weights: [['2026-01-31', 61], ['2026-02-28', 60], ['2026-03-10', 45], ['2026-03-16', 70], ['2026-03-31', 55]],
  })
  const panel = legPanel(html)
  assert.match(panel, /<h5>Before<\/h5>\s*<time datetime="2026-02-01">Feb 1, 2026<\/time>[\s\S]*?Added weight<\/dt><dd>0 kg[\s\S]*?Body \+ load<\/dt><dd>61 kg/)
  // 18 kg in each hand on a 55 kg body: 91 kg (iPhone testTheWorkingLegRecordIsTheHeaviestWorkingLoad after 6ddd2dd7).
  assert.match(panel, /<h5>After<\/h5>\s*<time datetime="2026-03-31">Mar 31, 2026<\/time>[\s\S]*?Added weight<\/dt><dd>2 × 18 kg[\s\S]*?Body \+ load<\/dt><dd>91 kg<\/dd><small>55 \+ 2 × 18 kg/)
  // 20 kg a hand at 70 kg of body is 110 kg in all, yet 24 kg a hand is the heaviest load lifted.
  assert.match(panel, /<h4>Personal record<\/h4><p>8 reps · Mar 10, 2026 · Best in range<\/p>\s*<dl><div><dt>Added weight<\/dt><dd>2 × 24 kg<\/dd><\/div><div><dt>Body \+ load<\/dt><dd>93 kg/)
  assert.match(html, /Joined FITR MAX/)
  assert.doesNotMatch(html, /200 kg|150 kg/)
})

test('one dumbbell on both legs counts one weight and keeps its own chart and leg panel', () => {
  const data = recordedHistory()
  const range = {from:'2026-01-01',to:'2026-01-31',allTime:true}
  data.workout_sessions = ['05','07','09'].map(d => ({id:d,date:'2026-01-'+d,user_id:'user',completed:true}))
  data.workout_logs = data.workout_sessions.map(({id}, i) => ({
    id,session_id:id,user_id:'user',set_no:1,skipped:false,weight_kg:10,reps:10,
    movement_id:'single_leg_romanian_deadlift',
    exercise_name:'Single-Leg Romanian Deadlift' + (i < 2 ? ' · One Dumbbell' : ' · Two Dumbbells')
  }))
  const families = buildExerciseFamilies(data,range)
  assert.equal(families[0].variants.length,2)
  assert.equal(families[0].work.liftedKg,800)
  const html = avatarReportHTML({...input,range,families,exerciseRecords:reportExerciseRecords(data,range),
    sessionBodyweights:new Map([['05',41],['07',42],['09',43]])})
  assert.match(html,/Body \+ load<\/dt><dd>51 kg/)
  assert.match(html,/Body \+ load<\/dt><dd>52 kg/)
  assert.match(html,/Body \+ load<\/dt><dd>63 kg/)
  assert.match(html,/Single-Leg Romanian Deadlift · One Dumbbell/)
  assert.doesNotMatch(html,/Romanian Deadlift · Single-Leg Romanian Deadlift/)
})

test('the report counts both dumbbells and the export keeps the typed set', async () => {
  // iPhone testThePDFCountsBothDumbbellsAndTheExportKeepsTheTypedSet
  const { buildReport } = await import('../src/lib/exportReport.ts')
  const profile = seedProfile('user')
  const data = { ...EMPTY_DATA, profile,
    workout_sessions: [{ id: 'press', user_id: 'user', date: '2026-01-05', program_day_id: 'day', is_lite: false, is_deload: false,
      is_event_recovery: false, completed: true, quality_score: 1, started_at: null, completed_at: null, notes: '' }],
    workout_logs: [{ id: 'press-1', user_id: 'user', session_id: 'press', exercise_id: null, exercise_name: 'Flat Dumbbell Press',
      movement_id: 'dumbbell_bench_press', set_no: 1, weight_kg: 20, reps: 10, rir: 2, skipped: false, override_flag: false,
      created_at: '2026-01-05T10:00:00Z' }] }
  const range = { from: '2026-01-05', to: '2026-01-05', allTime: true }
  const html = avatarReportHTML({ ...input, range, families: buildExerciseFamilies(data, range), exerciseRecords: reportExerciseRecords(data, range) })
  // Two 20 kg dumbbells pressed 10 times.
  assert.match(html, /<h3>Lifted volume<\/h3><b class="score">400 kg<\/b>/)
  assert.ok(html.includes(liftedMassCaption(400, 'en')!.caption))
  const rankings = html.slice(html.indexOf('<h2>Most trained exercises</h2>'))
  assert.match(rankings, /data-label="Lifted volume" title="400 kg">400 kg</)
  assert.match(rankings, /data-label="Load per rep">40 kg</)
  assert.match(rankings, /Each dumbbell and each side counts\./)
  // The export lists the set as it was typed: the load of one dumbbell.
  assert.match(buildReport({ ...data, programs: [] }, 'main', '2026-01-01', '2026-01-31'), /  - Set 1: 20 kg, 10 reps, RIR 2/)
  for (const assumed of [true, false]) {
    const logs = [{ ...data.workout_logs[0], rir: 0, rir_defaulted: assumed }]
    const report = buildReport({ ...data, programs: [], workout_logs: logs }, 'main', '2026-01-01', '2026-01-31')
    assert.match(report, /10 reps, RIR 0/)
    assert.equal(report.includes('RIR 0 (assumed)'), assumed)
  }
  // A barbell lift moved what was typed, so the rankings say nothing more.
  data.workout_logs[0] = { ...data.workout_logs[0], exercise_name: 'Barbell Bench Press', movement_id: 'barbell_bench_press' }
  assert.doesNotMatch(avatarReportHTML({ ...input, range, families: buildExerciseFamilies(data, range) }), /Each dumbbell and each side counts/)
})

test('the push-up personal record is the heaviest added load, not the heaviest body', () => {
  const data = recordedHistory()
  data.workout_sessions = [{ id:'p0', date:'2026-01-05', user_id:'user', completed:true }, { id:'p1', date:'2026-01-12', user_id:'user', completed:true }]
  data.workout_logs = [['p0',10],['p1',5]].map(([session_id, weight_kg]) => ({ id:session_id+'-set', session_id, weight_kg, reps:8,
    exercise_name:'Strict Push-Up', movement_id:'push_up', user_id:'user', exercise_id:null, set_no:1, skipped:false }))
  const range = {from:'2026-01-01',to:'2026-01-31',allTime:true}
  const html = avatarReportHTML({...input, range, families:buildExerciseFamilies(data,range), exerciseRecords:reportExerciseRecords(data,range),
    sessionBodyweights:new Map([['p0',60],['p1',70]]), currentBodyweight:70})
  const panel = html.split('<aside class="push-load">')[1]?.split('</aside>')[0] ?? ''
  // 60 kg of body with 10 kg added is about 45 kg at the hands; 70 kg with 5 kg added is about 47 kg.
  assert.match(panel, /≈ 45 kg[\s\S]*?≈ 47 kg/)
  assert.match(panel, /First · Personal record/, 'the 10 kg day is the record, as it is on the chart')
  assert.doesNotMatch(panel, /Latest · Personal record/)
})

test('award exports honor the unlock date even across a partial week and disappear when omitted', () => {
  const data = recordedHistory()
  const range = { from: '2026-01-07', to: '2026-01-07', allTime: false }
  data.workout_sessions = ['05','07','09'].map(d => ({id:d, date:'2026-01-'+d, user_id:'user', completed:true}))
  data.workout_logs = [
    ['05','single_leg_stand', 0, 15], ['05','heel_toe_walk', 1], ['07','single_leg_stand',0,60],
    ['07','push_up',31], ['07','push_up',44], ['09','push_up',90],
  ].map(([session_id,movement_id,reps,duration_seconds],i)=>({id:String(i), user_id:'user', session_id,
    exercise_name:movement_id, movement_id, reps, duration_seconds, skipped:false, weight_kg:0, set_no:1}))
  const awards = reportAwards(data,range)
  assert.equal(awards.medals,2)
  assert.equal(awards.trophies,1)
  assert.ok(awards.promotions > 0)
  const html = avatarReportHTML({...input, range, awards})
  assert.match(html,/Awards &amp; quests/)
  assert.match(html,/Weekly quest complete/)
  assert.match(html,/Silver · Gold/)
  assert.match(html,/44 reps/)
  assert.doesNotMatch(html,/31 reps|90 reps|75 reps/)
  const bandData = {...data, workout_logs:data.workout_sessions.map((s,i)=>({
    ...data.workout_logs[0], id:String(i), session_id:s.id, movement_id:'band_pull_apart',
    exercise_name:'Band Pull-Apart', duration_seconds:null, reps:[40,25,17][i]
  }))}
  const bandRange = {...range,from:'2026-01-09',to:'2026-01-09'}
  const band = avatarReportHTML({...input,range:bandRange,awards:reportAwards(bandData,bandRange)})
  assert.match(band,/Band Pull-Aparts[\s\S]*?3 days/)
  assert.match(band,/17 reps/)
  assert.doesNotMatch(html,/Bronze|Mythical/)
  assert.doesNotMatch(avatarReportHTML({...input, range}), /Weekly quest complete|Awards &amp; quests/)
  assert.equal(reportAwards(data,{...range,from:'2026-01-08',to:'2026-01-08'}).rows.length,0)
  assert.equal(reportAwards({...data,profile:{...data.profile,user_id:'elsewhere'}},range).rows.length,0)
})

test('the change card celebrates extra reps only at exactly equal working weights', () => {
  const compare = (kg:number, reps:number|null) => avatarReportHTML({...input, families:[{name:'Press', work:noWork,sessionCount:2,
    variants:[{name:'Press',work:noWork,sessionCount:2,points:[],sessions:loads(['2026-01-05',40,8],['2026-01-12',kg,reps])}]}]})
  assert.match(compare(40,11),/Reps at 40 kg/)
  assert.doesNotMatch(compare(40,8),/Reps at 40 kg/)
  assert.match(compare(40,11),/Same weight · <strong>\+3 reps/)
  assert.match(compare(40,7),/Same weight · <strong>−1 rep/)
  assert.doesNotMatch(compare(40,null),/Same weight/)
  assert.doesNotMatch(compare(40.01,11),/Same weight/)
  assert.match(compare(45,6),/\+5 kg/)
})

test('recovery and training habits count real in-range dates, once per day and source rule', () => {
  const data = recordedHistory()
  const range = {from:'2026-01-01',to:'2026-01-31',allTime:false}
  const hit = {date:range.from,kind:'protein_strength',label:''}
  const events = [hit,hit,{...hit,date:range.to},{...hit,date:'2026-02-01',kind:'mobility_after_legs'}]
  const settings = {user_id:'user',addons:{recovery_history:[
    {date:range.from,source:'apple',sleep_score:0},
    {date:range.from,source:'other',recovery_pct:49},
    {date:range.to,source:'apple',recovery_pct:72},
  ]}}
  const habits = reportHabits({...data,settings},events,range)
  assert.deepEqual(habits,[{label:'Protein goal on strength days',count:2},{label:'Recovery check-ins',count:1}])
  assert.deepEqual(reportHabits({...data,settings:{...settings,user_id:'other'}},[],range),[])
  assert.match(avatarReportHTML({...input,habits}), /Protein goal on strength days<\/h3><b class="score">2 days/)
})
