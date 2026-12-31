import type { IntroLanguage } from '../../lib/introLanguage.ts'
import { roCount } from './flowWords.ts'

/** What the cooking page says on the website alone. What it shares with the iPhone stands under `cook` in shared/cookbook/names. */
export type CookPageWords = {
  steps: string; stove: string; how: string
  water: string; forWhat: (foods: string) => string
  onlyOpen: string
  busy: string; busyText: (dish: string) => string; backTo: string; stopThem: string
  plates: (count: number) => string
  enjoy: string; eaten: (kcal: number, protein: number) => string; wasIn: string; taught: (minutes: number) => string
}

export const COOK_WORDS: Record<IntroLanguage, CookPageWords> = {
  en: {
    steps: 'All steps', stove: 'What is cooking', how: 'How this works',
    water: 'Water', forWhat: (foods) => `For: ${foods}`,
    onlyOpen: 'This browser only calls while this page is open. The iPhone app also calls when the phone is locked.',
    busy: 'Something is still cooking', busyText: (dish) => `I still have to call you for this: ${dish}. If you start the new dish, those clocks stop.`, backTo: 'Back to what is cooking', stopThem: 'Stop those clocks and start this',
    plates: (count) => `These amounts are for ${count} plates.`,
    enjoy: 'Enjoy your meal', eaten: (kcal, protein) => `${kcal}\u00a0kcal and ${protein}\u00a0g protein are in your day.`, wasIn: 'It was in your day already.',
    taught: (minutes) => `Your stove needed ${minutes} minutes more. Next time I count them in from the start.`,
  },
  ro: {
    steps: 'Toți pașii', stove: 'Ce se gătește', how: 'Cum merge',
    water: 'Apă', forWhat: (foods) => `Pentru: ${foods}`,
    onlyOpen: 'Browserul te cheamă doar cât timp pagina asta e deschisă. Aplicația de iPhone te cheamă și cu telefonul blocat.',
    busy: 'Încă se gătește ceva', busyText: (dish) => `Mai am să te chem pentru asta: ${dish}. Dacă începi felul nou, ceasurile acelea se opresc.`, backTo: 'Înapoi la ce se gătește', stopThem: 'Oprește ceasurile și începe felul nou',
    plates: (count) => `Cantitățile sunt pentru ${roCount(count, 'o porție', 'porții')}.`,
    enjoy: 'Poftă bună', eaten: (kcal, protein) => `${kcal}\u00a0kcal și ${protein}\u00a0g proteine sunt în ziua ta.`, wasIn: 'Era deja în ziua ta.',
    taught: (minutes) => `Aragazul tău a avut nevoie de încă ${roCount(minutes, 'un minut', 'minute')}. Data viitoare le pun la socoteală de la început.`,
  },
  th: {
    steps: 'ทุกขั้นตอน', stove: 'กำลังทำอยู่', how: 'ใช้งานอย่างไร',
    water: 'น้ำ', forWhat: (foods) => `สำหรับ: ${foods}`,
    onlyOpen: 'เบราว์เซอร์นี้เรียกได้เฉพาะตอนที่เปิดหน้านี้ไว้ แอปบน iPhone เรียกได้แม้ล็อกหน้าจออยู่',
    busy: 'ยังมีอะไรอยู่บนเตา', busyText: (dish) => `เรายังต้องเรียกคุณสำหรับจานนี้: ${dish} ถ้าเริ่มจานใหม่ การจับเวลาเดิมจะหยุด`, backTo: 'กลับไปจานที่ทำอยู่', stopThem: 'หยุดเวลาเดิมแล้วเริ่มจานนี้',
    plates: (count) => `ปริมาณนี้สำหรับ ${count} จาน`,
    enjoy: 'กินให้อร่อยนะ', eaten: (kcal, protein) => `บันทึก ${kcal}\u00a0kcal และโปรตีน ${protein}\u00a0กรัม ในวันของคุณแล้ว`, wasIn: 'จานนี้อยู่ในวันของคุณแล้ว',
    taught: (minutes) => `เตาของคุณใช้เวลาเพิ่มอีก ${minutes} นาที ครั้งหน้าเราจะนับรวมให้ตั้งแต่แรก`,
  },
}
