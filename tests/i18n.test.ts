import assert from 'node:assert/strict'
import test, { after, before } from 'node:test'
import { fileURLToPath } from 'node:url'
import { createServer, type ViteDevServer } from 'vite'
import { isSelectableIntroLanguage, LANGUAGE_OPTIONS, localizedLoginError } from '../src/lib/introLanguage.ts'
import { coachText } from '../src/lib/coachCopy.ts'
import { ACTIVITY_TRANSLATIONS, UI_TRANSLATIONS } from '../src/lib/translations.ts'
import { translateAvatarAssessmentSummary } from '../src/lib/avatarLocalization.ts'
import { replaceInterfaceSegment } from '../src/lib/translationSegments.ts'
import { dayLabel } from '../src/lib/dayLabel.ts'
import { datedChartAxis } from '../src/lib/datedChartAxis.ts'
import { nutritionDayLabel } from '../src/lib/nutritionBalance.ts'
import { formatProgressPhotoMoment } from '../src/lib/progressPhoto.ts'
import { workoutLogFactSummary } from '../src/lib/exerciseLogging.ts'
import type { WorkoutLog } from '../src/lib/types.ts'

let vite: ViteDevServer
let translate: (source: string, language: 'en' | 'ro' | 'th') => string
let readable: (error: unknown, fallback: string) => string

before(async () => {
  vite = await createServer({ configFile: false, appType: 'custom', logLevel: 'silent', server: { middlewareMode: true, hmr: false, ws: false },
    optimizeDeps: { noDiscovery: true }, root: fileURLToPath(new URL('..', import.meta.url)) })
  ;({ translateInterfaceText: translate, readableError: readable } = await vite.ssrLoadModule('/src/lib/i18n.tsx') as never)
  await vite.ssrLoadModule('/src/orbit/ui/i18n.ts')
})

after(() => vite.close())

test('a saved set reads in the person’s language, one or many', () => {
  const set = (exercise_name: string, facts: Partial<WorkoutLog>) => workoutLogFactSummary({
    exercise_id: null, movement_id: null, weight_kg: null, reps: null, rir: null, duration_seconds: null, distance_meters: null,
    contacts: null, rounds: null, work_seconds: null, recovery_seconds: null, skipped: false, exercise_name, ...facts,
  } as WorkoutLog).join(' · ')
  const lines = [
    [set('Barbell Bench Press', { reps: 8, weight_kg: 62.5, rir: 2 }), '8 repetări · 62.5 kg · RIR 2', '8 ครั้ง · 62.5 กก. · RIR 2'],
    [set('Barbell Bench Press', { reps: 1, weight_kg: 100 }), '1 repetare · 100 kg', '1 ครั้ง · 100 กก.'],
    [set('Barbell Bench Press', { skipped: true }), 'Necompletat', 'ไม่เสร็จ'],
    [set('Plank', { duration_seconds: 40 }), '40 s', '40 วินาที'],
    [set('Walking', { duration_seconds: 1_800, distance_meters: 2_500 }), '30 min · 2500 m · 12:00 /km', '30 นาที · 2500 ม. · 12:00 /กม.'],
    [set('Box Jump', { contacts: 12 }), '12 contacte', '12 ครั้งที่เท้าแตะพื้น'],
    [set('Burpee', { rounds: 8, work_seconds: 30, recovery_seconds: 15 }), '8 runde · 30 s de lucru · 15 s de recuperare', '8 รอบ · ออกแรง 30 วินาที · พัก 15 วินาที'],
    [set('Burpee', { rounds: 3, work_seconds: 90, recovery_seconds: 120 }), '3 runde · 1:30 min de lucru · 2 min de recuperare', '3 รอบ · ออกแรง 1:30 นาที · พัก 2 นาที'],
  ]
  for (const [english, romanian, thai] of lines) {
    assert.equal(translate(english, 'ro'), romanian, english)
    assert.equal(translate(english, 'th'), thai, english)
  }
  for (const [english, romanian] of [['1 set', '1 set'], ['8 sets', '8 seturi'], ['25 days', '25 de zile'], ['100 reps', '100 de repetări'], ['119 days', '119 zile'], ['1,200 steps', '1,200 de pași'], ['8–20 reps', '8–20 de repetări'], ['8–12 reps', '8–12 repetări'], ['20 YEARS', '20 DE ANI'], ['Joint Health down 20.0 points', 'Sănătatea articulațiilor a scăzut cu 20.0 puncte'], ['22.5 minutes', '22.5 minute'], ['25 days since mobility work', '25 de zile de la ultima sesiune de mobilitate'], ['12 days since mobility work', '12 zile de la ultima sesiune de mobilitate'], ['Joint Health down 22.5 points', 'Sănătatea articulațiilor a scăzut cu 22.5 puncte'], ['25 kg', '25 kg'], ['1 day remaining', '1 zi rămasă'], ['1 working set', '1 set de lucru'], ['3 sets', '3 seturi'], ['1 exercise', '1 exercițiu'], ['1 day', '1 zi'], ['1 workout', '1 antrenament'], ['1 round', '1 rundă'], ['~42 min · 1 exercise', '~42 min · 1 exercițiu'], ['1 photo · newest first', '1 fotografie · cele mai noi primele'], ['1 day · 2 completed workouts between', '1 zi · 2 antrenamente finalizate']]) {
    assert.equal(translate(english, 'ro'), romanian, english)
  }
  // A coach page writes 45 and "minute" next to each other, and the page translator reads both again.
  assert.equal(translate(coachText('minutes', 'ro'), 'ro'), 'minute')
  assert.equal(translate('1 minute', 'ro'), '1 minut')
})

test('a sentence with a number, a unit or a name in it leaves no English behind', () => {
  for (const [english, romanian, thai] of [
    [' kg', ' kg', ' กก.'], [' spm', ' pași/min', ' ก้าว/นาที'], ['+200 mL', '+200 mL', '+200 มล.'], ['8-12 kg', '8-12 kg', '8-12 กก.'], ['82 kg', '82 kg', '82 กก.'],
    ['1,234 kg*', '1,234 kg*', '1,234 กก.*'], ['1 h 43 min', '1 h 43 min', '1 ชม. 43 นาที'], ['1 YEAR', '1 an', '1 ปี'],
    ['chest, shoulders', 'Piept, umeri', 'หน้าอก, ไหล่'], ['Nutrition· Settings', 'Nutriție· Setări', 'โภชนาการ· ตั้งค่า'],
    ['1 supplement checked', 'Suplimente bifate: 1', 'ติ๊กอาหารเสริมแล้ว 1 รายการ'], ['4 supplements reopened', 'Suplimente redeschise: 4', 'เปิดอาหารเสริมใหม่ 4 รายการ'],
    ['{meal} time', 'Este ora pentru: {meal}', 'ได้เวลา{meal}'], ['Vitamin D3 reopened', 'Vitamina D3: redeschis', 'เปิด วิตามินดี 3 ใหม่แล้ว'],
    ['Calibrated for Sam: age 30, 176 lb, 20% body fat and 180 cm. ', 'Calibrat pentru Sam: 30 de ani, 176 lb, 20% grăsime corporală și 180 cm.  ', 'ปรับเทียบสำหรับ Sam: อายุ 30 ปี น้ำหนัก 176 ปอนด์ ไขมัน 20% และส่วนสูง 180 ซม.  '],
    ['FITR MAX already knows: age 34 · 180.8 lb · 3 strength days in the Main Phase.', 'FITR MAX știe deja: vârsta 34 · 180.8 lb · 3 zile de antrenament de forță în Faza principală.', 'FITR MAX รู้แล้ว: อายุ 34 ปี · 180.8 ปอนด์ · ฝึกแรง 3 วันในโปรแกรมหลัก'],
    ['Calibrated for Sam: age 30, 80 kg and 180 cm. ', 'Calibrat pentru Sam: 30 de ani, 80 kg și 180 cm.  ', 'ปรับเทียบสำหรับ Sam: อายุ 30 ปี น้ำหนัก 80 กก. และส่วนสูง 180 ซม.  '],
  ]) {
    assert.equal(translate(english, 'ro'), romanian, english)
    assert.equal(translate(english, 'th'), thai, english)
  }
})

test('words that said something else say what the English says', () => {
  for (const [english, language, right] of [
    ['Wearable data is active', 'th', 'ข้อมูลจากอุปกรณ์สวมใส่เปิดใช้งานอยู่'], ['With caffeine', 'ro', 'Cu cofeină'],
    ['Below last time', 'ro', 'Mai puțin decât data trecută'], ['Lean dinner', 'ro', 'Cină ușoară'],
    ['Partner-sync block 2 of 3.', 'ro', 'Blocul 2 din 3, sincronizat cu partenerul.'],
  ] as const) assert.equal(translate(english, language), right)
  // The coach pages have their own table. A second set here said "Plan confirmed" on the button that confirms it.
  assert.equal(coachText('Coach note', 'ro'), 'Notă de la antrenor')
  assert.equal(UI_TRANSLATIONS['Acknowledge plan'], undefined)
})

test('a name that a person typed is not read as a sentence or a list of ours', () => {
  for (const name of ['Back, Biceps', 'Family time', 'Banana, fresh']) for (const language of ['ro', 'th'] as const) {
    assert.equal(translate(name, language), name)
  }
})

test('Thai dates count the same year as every other screen', () => {
  assert.equal(nutritionDayLabel('2026-12-21', '2026-12-22', 'th'), '21 ธ.ค. 2026')
  assert.match(formatProgressPhotoMoment({ captured_at: '2026-12-21T09:00:00Z', local_date: '2026-12-21' }, 'th', 'UTC'), /2026/)
  assert.equal(dayLabel('2026-12-21', 'ro'), '21 dec. 2026')
  assert.equal(dayLabel('not a day', 'th'), 'not a day')
  assert.match(datedChartAxis(['2025-01-01', '2026-12-21'], 'th').ticks.at(-1)!.label, /26$/)
})

test('a failure is told in our own words, never in technical text', () => {
  const said = 'Could not save this plan.'
  for (const cause of [new TypeError("Cannot read properties of null (reading 'requested_scopes')"), { message: 'permission denied for table coach_plans' },
    new Error('new row violates row-level security policy'), new Error(''), null, 'boom']) assert.equal(readable(cause, said), said)
  for (const words of ['Failed to fetch', 'TypeError: Load failed', 'NetworkError when attempting to fetch resource.', 'Failed to send a request to the Edge Function']) {
    assert.match(readable({ message: words }, said), /^The connection is unavailable/, words)
    assert.match(localizedLoginError(words, 'ro'), /^Conexiunea nu este disponibilă/, words)
  }
  assert.equal(readable(new Error('This meal changed. Reopen it before removing it.'), said), 'This meal changed. Reopen it before removing it.')
  assert.equal(readable(new Error('Location timed out. Move to an open area and try again.'), said), 'Location timed out. Move to an open area and try again.')
  for (const language of ['ro', 'th'] as const) assert.notEqual(translate(readable({ message: 'Failed to fetch' }, said), language), readable({ message: 'Failed to fetch' }, said))
})

test('a person whose other tab holds the storage is told to close it', async (t) => {
  t.after(() => { delete (globalThis as Record<string, unknown>).indexedDB })
  Object.defineProperty(globalThis, 'indexedDB', { configurable: true, value: { open: () => {
    const request = {} as IDBOpenDBRequest
    queueMicrotask(() => request.onblocked!({} as IDBVersionChangeEvent))
    return request
  } } })
  const said = 'Could not save this plan.'
  for (const [path, open] of [['/src/lib/privateDb.ts', 'openPrivateDb'], ['/src/orbit/data/orbitDb.ts', 'openOrbitDb']]) {
    const store = await vite.ssrLoadModule(path) as Record<string, () => Promise<unknown>>
    const cause = await store[open]().then(() => null, (error: unknown) => error)
    const words = readable(cause, said)
    assert.match(words, /blocked by another open app tab/, path)
    for (const language of ['ro', 'th'] as const) assert.ok(!/blocked|retry/.test(translate(words, language)), path)
  }
})

test('language selector always exposes English, Thai, and Romanian', () => {
  assert.deepEqual(LANGUAGE_OPTIONS.map((option) => option.value), ['en', 'th', 'ro'])
  assert.equal(isSelectableIntroLanguage('en'), true)
  assert.equal(isSelectableIntroLanguage('th'), true)
  assert.equal(isSelectableIntroLanguage('ro'), true)
})

test('critical app surfaces have complete Romanian and Thai copy', () => {
  const critical = [
    'Nutrition',
    "Today's Activities",
    'Daily targets',
    'Food tracker',
    'Visual Progress',
    'Settings',
    'What your body needs',
    'Include stats',
    'No FITR MAX stats for this date',
    'Totals on photos',
    'Weight lifted, distance, sets, reps, water and strength gained up to each photo',
    'Interface mode',
    'Today’s checklist',
    'FITR MAX Body Index',
    'Upper Body Strength',
    'Lower Body Strength',
    'Core Strength',
    'Muscle target map',
    'Holographic body',
    'You’re about to log out. Are you sure?',
    'Language',
    'Replace meal',
    'adaptive',
    'lock',
    'fixed',
    "Today's record",
    'Activity mode',
    'Estimated TDEE',
    'Eaten ✓',
    'Not checked',
    'Create your own workout',
    'Voice coach',
    'Measured BMR (optional)',
    'Enter a resting-energy value from 800 to 4000 kcal/day.',
    'Choose indirect calorimetry only when that test measured this value.',
    'protein / 100 g',
    'Built naturally. Refined intelligently.',
    'Your next run, already reasoned through',
    'Athletic Base',
    'Living profile',
    'LIFELONG ATHLETE',
    'ENDURANCE ATHLETE',
    'BALANCED PERFORMANCE',
    'Workout stats at a glance',
    'Log the weight used for this set.',
    'Four calm checks make every future comparison more meaningful.',
    'Shareable progress card',
    'Export PNG',
    'Camera & comparison',
    'Comparison export stats',
    'Minimal exports show only FITR MAX, Before/After, and each photo’s date and time.',
    'Detailed exports add the days between the photos and what you did in that time: weight lifted, strength gained, distance, sets, reps and water.',
    '12-Week Home Foundation',
    'Home Full Body B',
    'Natural Bodybuilding',
    'Reduced-volume gym re-entry',
    'This food could not be added. Please try again.',
    'This provider record is incomplete. Review the missing values before saving your private corrected copy.',
    'Product not found. Add it manually and keep it private.',
    'Nutrition is incomplete. Review it manually before logging.',
    'Barcode lookup is temporarily unavailable. Search by name or create a private food instead.',
    'This result is incomplete. Review all per-100 g values before saving it privately.',
    'Name and all four per-100 g nutrition values are required.',
    'Planned meal',
    'Transitional Training',
    'For beginners',
    'Main Training',
    'Bodybuilding',
    'Clean',
    'Allow front camera for food scanning',
    'Barcode scanner',
    'Exercise list',
    'Add exercise',
    'Change legs',
    'Exercise saved. Rest continues.',
    'Predefined list',
    'Your meal guide',
    'Save configuration',
    'Save meal & close',
    'Reorderable Simple Mode blocks',
    'Done editing',
    'Camera access is blocked. Allow camera access in Safari settings, or enter the barcode below.',
    'The scanner could not start. You can still enter the barcode manually.',
    'organic whole-grain oats',
    'Migros Oh! protein-rich milk',
    'saved protein or whey providing 35-40 g protein',
    'sweet potato or equivalent rice/bulgur',
    'Optional half avocado with a lean protein',
  ]
  for (const english of critical) {
    assert.ok(UI_TRANSLATIONS[english]?.ro, `missing Romanian: ${english}`)
    assert.ok(UI_TRANSLATIONS[english]?.th, `missing Thai: ${english}`)
  }
})

test('Iulian phase labels use the concise requested Romanian wording', () => {
  assert.equal(UI_TRANSLATIONS['Transitional Training']?.ro, 'Antrenament Transitional')
  assert.equal(UI_TRANSLATIONS['For beginners']?.ro, 'Pentru începători')
  assert.equal(UI_TRANSLATIONS['Main Training']?.ro, 'Antrenament principal')
  assert.equal(UI_TRANSLATIONS.Bodybuilding?.ro, 'Bodybuilding')
})

test('login errors are localized without translating June as a month', () => {
  assert.equal(localizedLoginError('Invalid login credentials', 'ro'), 'Adresa de e-mail sau parola sunt incorecte.')
  assert.equal(localizedLoginError('Invalid login credentials', 'th'), 'อีเมลหรือรหัสผ่านไม่ถูกต้อง')
  assert.equal(localizedLoginError('Those credentials belong to June. Choose that profile to continue.', 'ro'), 'Adresa de e-mail sau parola sunt incorecte.')
})

test('shared activity catalog names, categories and guidance are translated without per-user copies', () => {
  const byName = new Map(ACTIVITY_TRANSLATIONS.map(([english, ro, th]) => [english, { ro, th }]))
  for (const activity of [
    'Massage session given',
    'Handheld or gimbal filming',
    'Full gym session',
    'Steps not already covered by the blocks above.',
    'Moving while filming with handheld or stabilized camera equipment.',
  ]) {
    assert.ok(byName.get(activity)?.ro, `missing Romanian activity: ${activity}`)
    assert.ok(byName.get(activity)?.th, `missing Thai activity: ${activity}`)
  }
  for (const category of ['Hands-on therapy', 'Camera work', 'General work', 'Errands and life']) {
    assert.ok(UI_TRANSLATIONS[category]?.ro, `missing Romanian activity category: ${category}`)
    assert.ok(UI_TRANSLATIONS[category]?.th, `missing Thai activity category: ${category}`)
  }
})

test('camera framing and quick activity presets use exact native-language labels', () => {
  assert.equal(UI_TRANSLATIONS['Torso only']?.ro, 'Doar trunchi')
  assert.equal(replaceInterfaceSegment('Doar trunchi', 'run', 'alergare'), 'Doar trunchi')
  assert.equal(replaceInterfaceSegment('Morning run', 'run', 'alergare'), 'Morning alergare')
  const byName = new Map(ACTIVITY_TRANSLATIONS.map(([english, ro, th]) => [english, { ro, th }]))
  assert.deepEqual(byName.get('4h standing'), { ro: '4 h în picioare', th: 'ยืน 4 ชม.' })
  assert.deepEqual(byName.get('1h childcare'), { ro: '1 h îngrijire copii', th: 'ดูแลเด็ก 1 ชม.' })
})

test('advanced nutrition calendar copy and clear actions are fully localized', () => {
  for (const label of [
    'Previous month',
    'Next month',
    'Choose where to paste',
    'Calendar day actions',
    'Copy or clear this day’s meals and snacks.',
    'Paste copied day',
    'Select meals or snacks',
    'Choose individual meals or snacks',
    'All selected meals and snacks',
    'Clearing…',
    'Pasting…',
    'Paste selected',
    'Meal and snack selections cleared',
    'Could not clear this day.',
    'Could not paste this day.',
  ]) {
    assert.ok(UI_TRANSLATIONS[label]?.ro, `missing Romanian calendar action: ${label}`)
    assert.ok(UI_TRANSLATIONS[label]?.th, `missing Thai calendar action: ${label}`)
  }
})

test('Nutrition V3 supplement names, groups and guidance are localized', () => {
  for (const label of [
    'Training at',
    'now',
    'training days',
    'Daily core',
    'As needed',
    'Optional training support',
    'Creatine monohydrate',
    'Iodised salt',
    'Whey isolate',
    'Casein',
    'Citrulline malate',
    'Cluster Dextrin',
    'Collagen + Vitamin C',
    'Electrolytes',
    'Only as needed to close the daily protein gap',
    'Workload module only when food timing or session demand requires it',
    'Only for heat, high sweat or unusually long sessions',
  ]) {
    assert.ok(UI_TRANSLATIONS[label]?.ro, `missing Romanian supplement copy: ${label}`)
    assert.ok(UI_TRANSLATIONS[label]?.th, `missing Thai supplement copy: ${label}`)
  }
})

test('Avatar runtime titles and recommendation copy are available in both localized languages', () => {
  const avatarCopy = [
    'Endurance & VO2max',
    'Solid base with a clear next unlock',
    'Strong foundation. Refine the weak link',
    'Foundation phase. Make the basics repeatable',
    'Aerobic adaptations fade fastest, on a half-life of roughly 12 days without a stimulus.',
    'Make hydration, protein and a complete evening log the daily floor; those are the fastest controllable inputs to your Health score.',
  ]
  for (const english of avatarCopy) {
    assert.ok(UI_TRANSLATIONS[english]?.ro, `missing Romanian Avatar copy: ${english}`)
    assert.ok(UI_TRANSLATIONS[english]?.th, `missing Thai Avatar copy: ${english}`)
  }
})

test('Avatar assessment localizes every weakest-stat and trend sentence combination', () => {
  const trends = [
    'Your Overall score is broadly stable, so the next improvement will come from consistently feeding the weakest quality.',
    'Your Overall score has risen 1.7 points over the comparison window, so the current direction is productive.',
    'Your Overall score has fallen 2.1 points over the comparison window, which points to an underfed training or recovery input.',
  ]
  for (const trend of trends) {
    const english = `Joint health is the clearest limiter at 57, while Endurance currently leads at 72. ${trend}`
    const thai = translateAvatarAssessmentSummary(english, 'th')
    const romanian = translateAvatarAssessmentSummary(english, 'ro')
    assert.ok(thai?.includes('สุขภาพข้อต่อ เป็นข้อจำกัดหลักที่ 57'))
    assert.ok(thai?.includes('ความอดทน นำที่ 72'))
    assert.ok(romanian?.includes('Sănătatea articulațiilor este limita principală la 57'))
    assert.ok(romanian?.includes('Anduranță conduce la 72'))
    assert.equal(thai?.includes('clearest limiter'), false)
    assert.equal(romanian?.includes('clearest limiter'), false)
  }
})
