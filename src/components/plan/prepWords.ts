import type { PrepMeal } from '../../lib/cookbook/prep.ts'
import type { PlanMeal } from '../../lib/cookbook/types.ts'
import type { IntroLanguage } from '../../lib/introLanguage.ts'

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
  fromOne: (meals: string, day: string) => string; onList: string; isCooked: string
  notNow: string; drop: string; dropText: string; dropIt: string; keepIt: string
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
  fromOne: (meals, day) => `${meals} from one pot: ${day}`, onList: 'The whole pot is on it', isCooked: "It's cooked",
  notNow: 'Not this one after all', drop: 'Take this pot out of the plan?', dropText: 'Its foods leave the shopping list, and other dishes come back into your week.', dropIt: 'Take it out', keepIt: 'Keep it',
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
  fromOne: (meals, day) => `${meals} dintr-o oală: ${day}`, onList: 'Toată oala e pe ea', isCooked: 'E gătit',
  notNow: 'Până la urmă, nu asta', drop: 'Scoți oala asta din plan?', dropText: 'Alimentele ei ies de pe listă, iar în săptămâna ta revin alte feluri.', dropIt: 'Scoate-o', keepIt: 'Păstreaz-o',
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
  fromOne: (meals, day) => `${meals}จากหม้อเดียว: ${day}`, onList: 'มีของสำหรับทั้งหม้อแล้ว', isCooked: 'ทำเสร็จแล้ว',
  notNow: 'ไม่เอาจานนี้แล้ว', drop: 'เอาหม้อนี้ออกจากแผนไหม', dropText: 'วัตถุดิบจะออกจากรายการซื้อของ และจานอื่นจะกลับมาในสัปดาห์ของคุณ', dropIt: 'เอาออก', keepIt: 'เก็บไว้',
}

export const PREP_WORDS: Record<IntroLanguage, PrepWords> = { en, ro, th }

/** Whether a planned meal is one that boxes can be for. */
export const isPrepMeal = (meal: PlanMeal): meal is PrepMeal => meal === 'breakfast' || meal === 'lunch' || meal === 'dinner'
