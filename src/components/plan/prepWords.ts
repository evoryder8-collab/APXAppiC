import type { PrepMeal } from '../../lib/cookbook/prep.ts'
import type { PlanMeal } from '../../lib/cookbook/types.ts'
import type { IntroLanguage } from '../../lib/introLanguage.ts'
import { roCount } from './flowWords.ts'

/** The words of meal prep: cook once, eat for days. A language with a missing one does not compile. */

type PerPrep = Record<PrepMeal, string>
/** Why a dish is not for the freezer, by the keys of keeping.json. */
type Why = 'bacillus' | 'raw' | 'once' | 'crisp' | 'splits' | 'rubbery' | 'mushy'

export type PrepWords = {
  way: string; wayHint: string; how: string
  /** Under the name of the dish. */
  once: (meals: number) => string; ofWork: PerPrep; ready: (time: string) => string
  many: PerPrep; meals: Record<PrepMeal, (count: number) => string>; yours: PerPrep
  places: (fridge: number, freezer: number) => string
  /** Why the slider ends before 7. `why` goes on with the food, where one decides. */
  ends: (most: number, why: string) => string; why: Record<Why, string>; noFreezer: string; meat: string
  cook: { on: (weekday: string) => string; today: string; tomorrow: string }; otherDay: string; whichDay: string
  freezeWell: (count: number) => string; keepToo: (count: number) => string; choose: string; none: string; noneText: string
  /** The pot that waits to be cooked. */
  fromOne: (meals: string, day: string) => string; onList: string; isCooked: string; isOff: string
  notNow: string; drop: string; dropText: string; /** Without a week. */ dropMine: string; dropIt: string; keepIt: string
  /** The cooked pot goes into its boxes. The name is the one of a guest, and may be empty. */
  fill: string; holds: (grams: string) => string; weigh: string; weighHint: string
  inBox: { one: string; mine: string; theirs: (name: string) => string }; ofPot: (where: string) => string; fresh: (foods: string) => string
  fridge: string; freezer: string; eatBy: (day: string) => string; bestBy: (date: string) => string; later: string; boxes: (count: number) => string
  steam: string; callYou: string; shallow: string; cold: string; lids: string; away: (count: number) => string; notYet: string; showMe: string
  /** The card that counts the boxes. */
  place: { fridge: string; freezer: string; eaten: string; away: string; old: string }
  left: (fridge: number, freezer: number) => string; enough: (day: string) => string; enoughToday: string
  ateOne: string; change: string; logs: (kcal: string, protein: string, meal?: string) => string; heat: string; frozen: string
  which: string; ate: string; there: string; thrown: string; onlyCount: string
  tooOld: (count: number) => string; throwIt: (count: number) => string; notFor: (foods: string) => string; notForDiet: string
  again: { on: (weekday: string) => string; today: string; tomorrow: string }; out: (day: string) => string; outNow: string; same: string; other: string
  /** The one thing to do in the evening. */
  thaw: (weekday: string, count: number) => string; thawNow: (count: number) => string; late: (count: number) => string; freezeNow: (count: number) => string; done: string
  takeOut: (dish: string) => string; takeOutNow: string; still: (meals: string, day: string) => string
  /** Where a meal of the plan comes from, in the place of its minutes. */
  from: { fridge: string; freezer: string }
  /** Next to what ends with the plan. */
  endPlan: string
  potGone: (weekday: string, holds: string) => string; leftOver: (count: number, weekday: string) => string
}

const en: PrepWords = {
  way: 'Cook once, eat for days', wayHint: 'Up to 7 meals from one pot, and nothing to remember', how: 'How this works',
  once: (meals) => meals > 5 ? 'Cook once, eat all week' : `Cook once, eat ${meals} times`,
  ofWork: { breakfast: 'of work per breakfast', lunch: 'of work per lunch', dinner: 'of work per dinner' }, ready: (time) => `once, ready in ${time}`,
  many: { breakfast: 'How many breakfasts?', lunch: 'How many lunches?', dinner: 'How many dinners?' },
  meals: { breakfast: (count) => count === 1 ? 'one breakfast' : `${count} breakfasts`, lunch: (count) => count === 1 ? 'one lunch' : `${count} lunches`, dinner: (count) => count === 1 ? 'one dinner' : `${count} dinners` },
  yours: { breakfast: 'Your breakfasts', lunch: 'Your lunches', dinner: 'Your dinners' },
  places: (fridge, freezer) => !freezer ? `All ${fridge} go in the fridge` : !fridge ? `All ${freezer} go in the freezer`
    : `${fridge} ${fridge === 1 ? 'goes' : 'go'} in the fridge, ${freezer} in the freezer`,
  ends: (most, why) => `It ends at ${most}. ${why}.`,
  why: {
    bacillus: 'Once cooked, this keeps one day and is not for the freezer', raw: 'Not for the freezer, it would go limp', once: 'Not for the freezer, it was frozen once already',
    crisp: 'Not for the freezer, it would go soft', splits: 'Not for the freezer, it would split', rubbery: 'Not for the freezer, it would turn rubbery', mushy: 'Not for the freezer, it would turn mushy',
  },
  noFreezer: 'This dish is not for the freezer', meat: 'More would be more meat of this kind than a week should have',
  cook: { on: (weekday) => `Cook this on ${weekday}`, today: 'Cook this today', tomorrow: 'Cook this tomorrow' }, otherDay: 'Another day', whichDay: 'When do you want to cook?',
  freezeWell: (count) => `${count} more that ${count === 1 ? 'freezes' : 'freeze'} well`, keepToo: (count) => `${count} more that ${count === 1 ? 'keeps' : 'keep'} as long`, choose: 'Choose for me',
  none: 'No dish for a big pot here yet', noneText: 'A second kitchen under your plate opens more.',
  fromOne: (meals, day) => `${meals} from one pot: ${day}`, onList: 'The whole pot is on it', isCooked: "It's cooked", isOff: "Everything is off, it's cooked",
  notNow: 'Not this one after all', drop: 'Take this pot out of the plan?', dropText: 'Its foods leave the shopping list, and other dishes come back into your week.', dropMine: 'Its foods leave the shopping list.', dropIt: 'Take it out', keepIt: 'Keep it',
  fill: 'Fill the boxes', holds: (grams) => `Your pot holds ${grams}`, weigh: 'How much food is in the pot?', weighHint: 'In grams, without the pot. No scale? Leave it empty.',
  inBox: { one: 'in each box', mine: 'in each of yours', theirs: (name) => name ? `in each box for ${name}` : 'in each of the others' }, ofPot: (where) => `of the pot ${where}`,
  fresh: (foods) => `Not in the boxes, but fresh on the day: ${foods}.`,
  fridge: 'Fridge', freezer: 'Freezer', eatBy: (day) => `eat by ${day}`, bestBy: (date) => `best before ${date}`, later: 'Later', boxes: (count) => count === 1 ? 'one box' : `${count} boxes`,
  steam: 'Let the steam out, lids open.', callYou: 'I call you when the boxes should go in the cold.', shallow: 'Several shallow boxes, lids on when cool.',
  cold: 'Into the cold with the boxes', lids: 'Lids on now.', away: (count) => count === 1 ? 'The box is away' : `All ${count} boxes are away`, notYet: 'Not cooked yet', showMe: 'Show me which',
  place: { fridge: 'in the fridge', freezer: 'in the freezer', eaten: 'eaten', away: 'thrown away', old: 'too old' },
  left: (fridge, freezer) => !freezer ? 'left in the fridge' : !fridge ? 'left in the freezer' : `left, ${fridge} in the fridge and ${freezer} in the freezer`,
  enough: (day) => `Enough until ${day}`, enoughToday: 'Enough for today',
  ateOne: 'I ate one', change: 'Change', logs: (kcal, protein, meal) => `One tap also logs ${kcal} and ${protein}${meal ? ` as ${meal}` : ''}`,
  heat: 'Heat it until it steams all through, 70 °C for 2 minutes, and only once.', frozen: 'Heat it from frozen, it only takes twice as long.',
  which: 'Which box?', ate: 'Eaten', there: 'Still there', thrown: 'Thrown away', onlyCount: 'This only changes the count. What you logged stays.',
  tooOld: (count) => count === 1 ? 'One box is too old by now' : `${count} boxes are too old by now`, throwIt: (count) => count === 1 ? 'Throw this one away' : 'Throw them away',
  notFor: (foods) => `These boxes hold something you leave out now: ${foods}. So I do not offer them.`, notForDiet: 'These boxes do not fit what you eat now, so I do not offer them.',
  again: { on: (weekday) => `Cook again on ${weekday}?`, today: 'Cook again today?', tomorrow: 'Cook again tomorrow?' }, out: (day) => `You run out on ${day}. One tap, and the shopping list is ready.`,
  outNow: 'No box is left. One tap, and the shopping list is ready.', same: 'Same again', other: 'Something new',
  thaw: (weekday, count) => count === 1 ? `${weekday}'s box is still frozen` : `${weekday}'s boxes are still frozen`, thawNow: (count) => count === 1 ? 'Put it in the fridge tonight.' : 'Put them in the fridge tonight.',
  late: (count) => count === 1 ? 'One box will not be eaten in time' : `${count} boxes will not be eaten in time`, freezeNow: (count) => count === 1 ? 'Put it in the freezer tonight, and it waits for you.' : 'Put them in the freezer tonight, and they wait for you.', done: 'Done',
  takeOut: (dish) => `Take tomorrow's box out: ${dish}`, takeOutNow: 'Freezer to fridge now, then you only warm it up tomorrow.', still: (meals, day) => `${meals} left, enough until ${day}.`,
  from: { fridge: 'From the fridge', freezer: 'From the freezer' }, endPlan: 'I no longer count your boxes then.',
  potGone: (weekday, holds) => `The pot for ${weekday} is gone. It holds ${holds}.`,
  leftOver: (count, weekday) => count === 1 ? `One box is left over. Eat it by ${weekday} or give it away.` : `${count} boxes are left over. Eat them by ${weekday} or give them away.`,
}

const ro: PrepWords = {
  way: 'Gătești o dată, mănânci zile întregi', wayHint: 'Până la 7 mese dintr-o oală, fără să ții minte nimic', how: 'Cum merge',
  once: (meals) => meals > 5 ? 'Gătești o dată, mănânci toată săptămâna' : `Gătești o dată, mănânci de ${meals} ori`,
  ofWork: { breakfast: 'de lucru pe mic dejun', lunch: 'de lucru pe prânz', dinner: 'de lucru pe cină' }, ready: (time) => `o dată, gata în ${time}`,
  many: { breakfast: 'Câte dimineți?', lunch: 'Câte prânzuri?', dinner: 'Câte seri?' },
  meals: { breakfast: (count) => count === 1 ? 'un mic dejun' : `mic dejun de ${count} ori`, lunch: (count) => count === 1 ? 'un prânz' : `${count} prânzuri`, dinner: (count) => count === 1 ? 'o cină' : `cină de ${count} ori` },
  yours: { breakfast: 'Micul tău dejun', lunch: 'Prânzurile tale', dinner: 'Cinele tale' },
  places: (fridge, freezer) => !freezer ? `Toate ${fridge} merg în frigider` : !fridge ? `Toate ${freezer} merg în congelator`
    : `${fridge} ${fridge === 1 ? 'merge' : 'merg'} în frigider, ${freezer} în congelator`,
  ends: (most, why) => `Se oprește la ${most}. ${why}.`,
  why: {
    bacillus: 'Gătit, ține o zi și nu e pentru congelator', raw: 'Nu e pentru congelator, s-ar ofili', once: 'Nu e pentru congelator, a fost deja congelat o dată',
    crisp: 'Nu e pentru congelator, s-ar înmuia', splits: 'Nu e pentru congelator, s-ar tăia', rubbery: 'Nu e pentru congelator, s-ar face ca guma', mushy: 'Nu e pentru congelator, s-ar terciui',
  },
  noFreezer: 'Felul acesta nu e pentru congelator', meat: 'Mai mult ar însemna mai multă carne de felul ăsta decât e bine într-o săptămână',
  cook: { on: (weekday) => `Gătește ${weekday}`, today: 'Gătește azi', tomorrow: 'Gătește mâine' }, otherDay: 'Altă zi', whichDay: 'Când vrei să gătești?',
  freezeWell: (count) => count === 1 ? 'Încă un fel care se congelează bine' : `Încă ${count} care se congelează bine`, keepToo: (count) => count === 1 ? 'Încă un fel care ține la fel' : `Încă ${count} care țin la fel`, choose: 'Alege pentru mine',
  none: 'Încă nu e niciun fel pentru o oală mare aici', noneText: 'O a doua bucătărie, sub farfurie, aduce mai multe.',
  fromOne: (meals, day) => `${meals} dintr-o oală: ${day}`, onList: 'Toată oala e pe ea', isCooked: 'E gătit', isOff: 'Totul e oprit, e gătit',
  notNow: 'Până la urmă, nu asta', drop: 'Scoți oala asta din plan?', dropText: 'Alimentele ei ies de pe listă, iar în săptămâna ta revin alte feluri.', dropMine: 'Alimentele ei ies de pe listă.', dropIt: 'Scoate-o', keepIt: 'Păstrează',
  fill: 'Umple cutiile', holds: (grams) => `În oala ta sunt ${grams}`, weigh: 'Câtă mâncare e în oală?', weighHint: 'În grame, fără oală. Nu ai cântar? Lasă gol.',
  inBox: { one: 'în fiecare cutie', mine: 'în fiecare cutie a ta', theirs: (name) => name ? `în fiecare cutie pentru ${name}` : 'în fiecare dintre celelalte' }, ofPot: (where) => `din oală ${where}`,
  fresh: (foods) => `Nu în cutii, ci proaspăt în ziua aceea: ${foods}.`,
  fridge: 'Frigider', freezer: 'Congelator', eatBy: (day) => `de mâncat până ${day}`, bestBy: (date) => `cel mai bun înainte de ${date}`, later: 'Mai târziu', boxes: (count) => roCount(count, 'o cutie', 'cutii'),
  steam: 'Lasă aburul să iasă, cu capacele deschise.', callYou: 'Te chem când cutiile trebuie puse la rece.', shallow: 'Mai multe cutii joase, capacele puse când s-au răcit.',
  cold: 'Acum cutiile merg la rece', lids: 'Pune capacele.', away: (count) => count === 1 ? 'Cutia e la rece' : `Toate cele ${roCount(count, 'o cutie', 'cutii')} sunt la rece`, notYet: 'Încă nu e gătit', showMe: 'Arată-mi care',
  place: { fridge: 'în frigider', freezer: 'în congelator', eaten: 'mâncată', away: 'aruncată', old: 'prea veche' },
  left: (fridge, freezer) => !freezer ? 'încă în frigider' : !fridge ? 'încă în congelator' : `încă aici, ${fridge} în frigider și ${freezer} în congelator`,
  enough: (day) => `Ai până ${day}`, enoughToday: 'Ai pentru azi',
  ateOne: 'Am mâncat una', change: 'Schimbă', logs: (kcal, protein, meal) => `O atingere notează și ${kcal} cu ${protein}${meal ? `, la ${meal}` : ''}`,
  heat: 'Încălzește până iese abur din toată mâncarea, 70 °C timp de 2 minute, și o singură dată.', frozen: 'Încălzește direct din congelator, durează doar de două ori mai mult.',
  which: 'Care cutie?', ate: 'Mâncată', there: 'E încă acolo', thrown: 'Aruncată', onlyCount: 'Se schimbă doar numărul. Ce ai notat rămâne.',
  tooOld: (count) => count === 1 ? 'O cutie e prea veche acum' : `${roCount(count, 'o cutie', 'cutii')} sunt prea vechi acum`, throwIt: (count) => count === 1 ? 'Arunc-o pe asta' : 'Aruncă-le',
  notFor: (foods) => `În cutiile astea e ceva ce lași deoparte acum: ${foods}. De aceea nu ți le mai propun.`, notForDiet: 'Cutiile astea nu se mai potrivesc cu ce mănânci acum, de aceea nu ți le mai propun.',
  again: { on: (weekday) => `Gătești din nou ${weekday}?`, today: 'Gătești din nou azi?', tomorrow: 'Gătești din nou mâine?' }, out: (day) => `Ultima cutie e pentru ${day}. O atingere, și lista de cumpărături e gata.`,
  outNow: 'Nu mai e nicio cutie. O atingere, și lista de cumpărături e gata.', same: 'La fel din nou', other: 'Altceva',
  thaw: (weekday, count) => count === 1 ? `Cutia de ${weekday} e încă înghețată` : `Cutiile de ${weekday} sunt încă înghețate`, thawNow: (count) => count === 1 ? 'Pune-o în frigider diseară.' : 'Pune-le în frigider diseară.',
  late: (count) => count === 1 ? 'O cutie nu va fi mâncată la timp' : `${roCount(count, 'o cutie', 'cutii')} nu vor fi mâncate la timp`, freezeNow: (count) => count === 1 ? 'Pune-o în congelator diseară și te așteaptă.' : 'Pune-le în congelator diseară și te așteaptă.', done: 'Gata',
  takeOut: (dish) => `Scoate cutia de mâine: ${dish}`, takeOutNow: 'Acum din congelator în frigider, iar mâine doar o încălzești.', still: (meals, day) => `Mai ai ${meals}, până ${day}.`,
  from: { fridge: 'Din frigider', freezer: 'Din congelator' }, endPlan: 'Atunci nu îți mai număr cutiile.',
  potGone: (weekday, holds) => `Oala pentru ${weekday} nu mai e în plan. Conține ${holds}.`,
  leftOver: (count, weekday) => count === 1 ? `Rămâne o cutie în plus. Mănânc-o până ${weekday} sau dă-o cuiva.` : `Rămân ${roCount(count, 'o cutie', 'cutii')} în plus. Mănâncă-le până ${weekday} sau dă-le cuiva.`,
}

const th: PrepWords = {
  way: 'ทำครั้งเดียว กินได้หลายวัน', wayHint: 'ได้ถึง 7 มื้อจากหม้อเดียว ไม่ต้องจำอะไรเลย', how: 'ใช้งานอย่างไร',
  once: (meals) => meals > 5 ? 'ทำครั้งเดียว กินได้ทั้งสัปดาห์' : `ทำครั้งเดียว กินได้ ${meals} ครั้ง`,
  ofWork: { breakfast: 'ลงมือทำต่อมื้อเช้า', lunch: 'ลงมือทำต่อมื้อกลางวัน', dinner: 'ลงมือทำต่อมื้อเย็น' }, ready: (time) => `ครั้งเดียว เสร็จใน ${time}`,
  many: { breakfast: 'มื้อเช้ากี่มื้อ', lunch: 'มื้อกลางวันกี่มื้อ', dinner: 'มื้อเย็นกี่มื้อ' },
  meals: { breakfast: (count) => `มื้อเช้า ${count} มื้อ`, lunch: (count) => `มื้อกลางวัน ${count} มื้อ`, dinner: (count) => `มื้อเย็น ${count} มื้อ` },
  yours: { breakfast: 'มื้อเช้าของคุณ', lunch: 'มื้อกลางวันของคุณ', dinner: 'มื้อเย็นของคุณ' },
  places: (fridge, freezer) => !freezer ? `เข้าตู้เย็นทั้ง ${fridge} กล่อง` : !fridge ? `เข้าช่องแช่แข็งทั้ง ${freezer} กล่อง` : `ตู้เย็น ${fridge} กล่อง ช่องแช่แข็ง ${freezer} กล่อง`,
  ends: (most, why) => `ได้ถึง ${most} มื้อ ${why}`,
  why: {
    bacillus: 'พอสุกแล้วเก็บได้หนึ่งวัน และแช่แข็งไม่ได้', raw: 'แช่แข็งไม่ได้ เพราะจะเหี่ยว', once: 'แช่แข็งไม่ได้ เพราะเคยแช่แข็งมาแล้วครั้งหนึ่ง',
    crisp: 'แช่แข็งไม่ได้ เพราะจะนิ่มไม่กรอบ', splits: 'แช่แข็งไม่ได้ เพราะจะแยกชั้น', rubbery: 'แช่แข็งไม่ได้ เพราะจะเหนียวเหมือนยาง', mushy: 'แช่แข็งไม่ได้ เพราะจะเละ',
  },
  noFreezer: 'จานนี้แช่แข็งไม่ได้', meat: 'ถ้ามากกว่านี้ เนื้อแบบนี้จะเกินที่ควรกินในหนึ่งสัปดาห์',
  cook: { on: (weekday) => `ทำ${weekday}`, today: 'ทำวันนี้', tomorrow: 'ทำพรุ่งนี้' }, otherDay: 'วันอื่น', whichDay: 'อยากทำวันไหน',
  freezeWell: (count) => `อีก ${count} จานที่แช่แข็งได้ดี`, keepToo: (count) => `อีก ${count} จานที่เก็บได้นานเท่ากัน`, choose: 'เลือกให้ฉัน',
  none: 'ยังไม่มีจานสำหรับหม้อใหญ่ที่นี่', noneText: 'เพิ่มครัวที่สองใต้จาน แล้วจะมีให้เลือกมากขึ้น',
  fromOne: (meals, day) => `${meals}จากหม้อเดียว: ${day}`, onList: 'มีของสำหรับทั้งหม้อแล้ว', isCooked: 'ทำเสร็จแล้ว', isOff: 'ปิดเตาหมดแล้ว ทำเสร็จแล้ว',
  notNow: 'ไม่เอาจานนี้แล้ว', drop: 'เอาหม้อนี้ออกจากแผนไหม', dropText: 'วัตถุดิบจะออกจากรายการซื้อของ และจานอื่นจะกลับมาในสัปดาห์ของคุณ', dropMine: 'วัตถุดิบจะออกจากรายการซื้อของ', dropIt: 'เอาออก', keepIt: 'เก็บไว้',
  fill: 'ใส่กล่อง', holds: (grams) => `ในหม้อมี ${grams}`, weigh: 'ในหม้อมีอาหารเท่าไร', weighHint: 'เป็นกรัม ไม่รวมหม้อ ไม่มีตาชั่งก็เว้นไว้ได้',
  inBox: { one: 'ต่อกล่อง', mine: 'ต่อกล่องของคุณ', theirs: (name) => name ? `ต่อกล่องของ ${name}` : 'ต่อกล่องของอีกคน' }, ofPot: (where) => `ของทั้งหม้อ ${where}`,
  fresh: (foods) => `ไม่ใส่ในกล่อง แต่เติมสดในวันที่กิน: ${foods}`,
  fridge: 'ตู้เย็น', freezer: 'ช่องแช่แข็ง', eatBy: (day) => `กินภายใน${day}`, bestBy: (date) => `ควรกินก่อน ${date}`, later: 'ไว้ทีหลัง', boxes: (count) => `${count} กล่อง`,
  steam: 'เปิดฝาไว้ให้ไอน้ำออก', callYou: 'เราจะเรียกเมื่อถึงเวลาเอากล่องเข้าที่เย็น', shallow: 'แบ่งใส่กล่องตื้นหลายกล่อง แล้วปิดฝาเมื่อเย็น',
  cold: 'ได้เวลาเอากล่องเข้าที่เย็น', lids: 'ปิดฝาได้เลย', away: (count) => count === 1 ? 'เก็บกล่องแล้ว' : `เก็บครบทั้ง ${count} กล่องแล้ว`, notYet: 'ยังทำไม่เสร็จ', showMe: 'ดูว่ากล่องไหน',
  place: { fridge: 'ในตู้เย็น', freezer: 'ในช่องแช่แข็ง', eaten: 'กินแล้ว', away: 'ทิ้งแล้ว', old: 'เก่าเกินไป' },
  left: (fridge, freezer) => !freezer ? 'เหลือในตู้เย็น' : !fridge ? 'เหลือในช่องแช่แข็ง' : `กล่องที่เหลือ ตู้เย็น ${fridge} ช่องแช่แข็ง ${freezer}`,
  enough: (day) => `พอถึง${day}`, enoughToday: 'พอสำหรับวันนี้',
  ateOne: 'กินไปหนึ่งกล่อง', change: 'เปลี่ยน', logs: (kcal, protein, meal) => `แตะครั้งเดียว บันทึก ${kcal} กับ ${protein} ให้ด้วย${meal ? ` เป็น${meal}` : ''}`,
  heat: 'อุ่นจนไอน้ำขึ้นทั่วทั้งกล่อง 70 °C นาน 2 นาที และอุ่นแค่ครั้งเดียว', frozen: 'อุ่นจากที่แช่แข็งได้เลย แค่ใช้เวลานานขึ้นสองเท่า',
  which: 'กล่องไหน', ate: 'กินแล้ว', there: 'ยังอยู่', thrown: 'ทิ้งแล้ว', onlyCount: 'แก้แค่จำนวนกล่อง สิ่งที่บันทึกไว้ยังอยู่',
  tooOld: (count) => `มี ${count} กล่องที่เก่าเกินไปแล้ว`, throwIt: (count) => count === 1 ? 'ทิ้งกล่องนี้' : 'ทิ้งกล่องเหล่านี้',
  notFor: (foods) => `กล่องเหล่านี้มีสิ่งที่ตอนนี้คุณไม่กิน: ${foods} เราจึงไม่เสนอให้`, notForDiet: 'กล่องเหล่านี้ไม่ตรงกับสิ่งที่คุณกินตอนนี้ เราจึงไม่เสนอให้',
  again: { on: (weekday) => `ทำอีกครั้ง${weekday}ไหม`, today: 'ทำอีกครั้งวันนี้ไหม', tomorrow: 'ทำอีกครั้งพรุ่งนี้ไหม' }, out: (day) => `กล่องสุดท้ายคือ${day} แตะครั้งเดียว รายการซื้อของก็พร้อม`,
  outNow: 'ไม่เหลือกล่องแล้ว แตะครั้งเดียว รายการซื้อของก็พร้อม', same: 'แบบเดิมอีกครั้ง', other: 'อย่างอื่น',
  thaw: (weekday) => `กล่องของ${weekday}ยังแช่แข็งอยู่`, thawNow: () => 'คืนนี้ย้ายลงตู้เย็นนะ',
  late: (count) => `มี ${count} กล่องที่จะกินไม่ทัน`, freezeNow: () => 'คืนนี้ย้ายเข้าช่องแช่แข็ง แล้วจะเก็บไว้ได้ต่อ', done: 'เสร็จ',
  takeOut: (dish) => `เอากล่องของพรุ่งนี้ออกมา: ${dish}`, takeOutNow: 'ย้ายจากช่องแช่แข็งลงตู้เย็นตอนนี้ พรุ่งนี้แค่อุ่น', still: (meals, day) => `เหลือ${meals} พอถึง${day}`,
  from: { fridge: 'จากตู้เย็น', freezer: 'จากช่องแช่แข็ง' }, endPlan: 'หลังจากนั้นเราจะไม่นับกล่องให้แล้ว',
  potGone: (weekday, holds) => `หม้อของ${weekday}ออกจากแผนแล้ว ในหม้อมี${holds}`,
  leftOver: (count, weekday) => `เหลืออยู่ ${count} กล่อง กินภายใน${weekday} หรือแบ่งให้คนอื่น`,
}

export const PREP_WORDS: Record<IntroLanguage, PrepWords> = { en, ro, th }

/** Whether a planned meal is one that boxes can be for. */
export const isPrepMeal = (meal: PlanMeal): meal is PrepMeal => meal === 'breakfast' || meal === 'lunch' || meal === 'dinner'
