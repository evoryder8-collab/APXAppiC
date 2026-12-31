import type { CookbookWords } from '../../lib/cookbook/types.ts'
import type { IntroLanguage } from '../../lib/introLanguage.ts'
import { roCount } from './flowWords.ts'

/** What the cooking page says on the website alone. What it shares with the iPhone stands under `cook` in shared/cookbook/names. */
export type CookPageWords = {
  steps: string; stove: string; how: string
  water: string; forWhat: (foods: string) => string
  onlyOpen: string
  /** For a browser that makes no sound: what may not promise a call. */
  silent: { leave: string; again: string }
  /** For a browser that keeps nothing. */
  notKept: string
  busy: string; busyText: (dish: string) => string; backTo: string; stopThem: string
  plates: (count: number) => string
  enjoy: string; eaten: (kcal: number, protein: number) => string; wasIn: string; taught: (minutes: number) => string
}

export const COOK_WORDS: Record<IntroLanguage, CookPageWords> = {
  en: {
    steps: 'All steps', stove: 'What is cooking', how: 'How this works',
    water: 'Water', forWhat: (foods) => `For: ${foods}`,
    onlyOpen: 'This browser rings only while this site is open, so leave it open and turn the sound on. The iPhone app also calls when the phone is locked.',
    silent: { leave: 'Leave it alone, and look at the clock at the bottom now and then. This browser makes no sound.', again: '{n} more minutes.' },
    notKept: 'This browser cannot save what is cooking. Stay on this page until you eat.',
    busy: 'Something is still cooking', busyText: (dish) => `I still have to call you for this: ${dish}. If you start the new dish, those clocks stop.`, backTo: 'Back to what is cooking', stopThem: 'Stop those clocks and start this',
    plates: (count) => `These amounts are for ${count} plates.`,
    enjoy: 'Enjoy your meal', eaten: (kcal, protein) => `${kcal}\u00a0kcal and ${protein}\u00a0g protein are in your day.`, wasIn: 'It was in your day already.',
    taught: (minutes) => `Your stove needed ${minutes} minutes more. Next time I count them in from the start.`,
  },
  ro: {
    steps: 'Toți pașii', stove: 'Ce se gătește', how: 'Cum merge',
    water: 'Apă', forWhat: (foods) => `Pentru: ${foods}`,
    onlyOpen: 'Browserul sună doar cât timp site-ul e deschis, așa că lasă-l deschis și pornește sunetul. Aplicația de iPhone te cheamă și cu telefonul blocat.',
    silent: { leave: 'Lasă așa și mai uită-te din când în când la ceasul de jos. Browserul acesta nu scoate niciun sunet.', again: 'Încă {n} minute.' },
    notKept: 'Browserul acesta nu poate ține minte ce se gătește. Rămâi pe pagina asta până mănânci.',
    busy: 'Încă se gătește ceva', busyText: (dish) => `Mai am să te chem pentru asta: ${dish}. Dacă începi felul nou, ceasurile acelea se opresc.`, backTo: 'Înapoi la ce se gătește', stopThem: 'Oprește ceasurile și începe felul nou',
    plates: (count) => `Cantitățile sunt pentru ${roCount(count, 'o porție', 'porții')}.`,
    enjoy: 'Poftă bună', eaten: (kcal, protein) => `${kcal}\u00a0kcal și ${protein}\u00a0g proteine sunt în ziua ta.`, wasIn: 'Era deja în ziua ta.',
    taught: (minutes) => `Aragazul tău a avut nevoie de încă ${roCount(minutes, 'un minut', 'minute')}. Data viitoare le pun la socoteală de la început.`,
  },
  th: {
    steps: 'ทุกขั้นตอน', stove: 'กำลังทำอยู่', how: 'ใช้งานอย่างไร',
    water: 'น้ำ', forWhat: (foods) => `สำหรับ: ${foods}`,
    onlyOpen: 'เบราว์เซอร์นี้ส่งเสียงได้เฉพาะตอนที่เปิดเว็บนี้ไว้ เปิดค้างไว้และเปิดเสียงด้วย แอปบน iPhone เรียกได้แม้ล็อกหน้าจออยู่',
    silent: { leave: 'ปล่อยไว้อย่างนั้น แล้วคอยดูเวลาด้านล่างเป็นระยะ เบราว์เซอร์นี้ไม่มีเสียง', again: 'อีก {n} นาที' },
    notKept: 'เบราว์เซอร์นี้บันทึกสิ่งที่กำลังทำอยู่ไม่ได้ อยู่หน้านี้ไว้จนกว่าจะกิน',
    busy: 'ยังมีอะไรอยู่บนเตา', busyText: (dish) => `เรายังต้องเรียกคุณสำหรับจานนี้: ${dish} ถ้าเริ่มจานใหม่ การจับเวลาเดิมจะหยุด`, backTo: 'กลับไปจานที่ทำอยู่', stopThem: 'หยุดเวลาเดิมแล้วเริ่มจานนี้',
    plates: (count) => `ปริมาณนี้สำหรับ ${count} จาน`,
    enjoy: 'กินให้อร่อยนะ', eaten: (kcal, protein) => `บันทึก ${kcal}\u00a0kcal และโปรตีน ${protein}\u00a0กรัม ในวันของคุณแล้ว`, wasIn: 'จานนี้อยู่ในวันของคุณแล้ว',
    taught: (minutes) => `เตาของคุณใช้เวลาเพิ่มอีก ${minutes} นาที ครั้งหน้าเราจะนับรวมให้ตั้งแต่แรก`,
  },
}

/** The words of a browser that makes no sound. */
export const silenced = (names: CookbookWords, language: IntroLanguage): CookbookWords => ({ ...names, cook: { ...names.cook, ...COOK_WORDS[language].silent } })
