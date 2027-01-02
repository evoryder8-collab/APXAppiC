import type { IntroLanguage } from '../../lib/introLanguage.ts'

/** The card that leads to the meal plan is part of the first download, so everything it needs stands here: its words, and the
 * light and the photo of the kitchen a new plan starts with in this language (draftPlan, shared/cookbook/kitchens.json). */
type Door = {
  kitchen: string; light: [warm: string, deep: string]
  day: (kcal: string, protein: string) => string; any: string; beta: string; paid: string; go: string; away: string; plan: string; week: string; onNow: (dish: string) => string
}

export const DOOR: Record<IntroLanguage, Door> = {
  en: {
    kitchen: 'mediterranean', light: ['#4fd0ff', '#4f7dff'],
    day: (kcal, protein) => `Your day is ${kcal}\u00a0kcal with ${protein}\u00a0g protein. Let's make it easy to eat.`,
    any: 'One meal, one pot for days or your whole week', beta: 'Part of the paid plan. Free during the beta.', paid: 'Part of the paid plan. Your first day is free to see.',
    go: 'Make it easy', away: 'Put this card away', plan: 'Meal plan', week: 'Your week', onNow: (dish) => `On the stove now: ${dish}`,
  },
  ro: {
    kitchen: 'romanian', light: ['#ffd95a', '#ff8a2b'],
    day: (kcal, protein) => `Ziua ta are ${kcal}\u00a0kcal cu ${protein}\u00a0g de proteine. Hai să fie ușor de mâncat.`,
    any: 'O masă, o oală pentru mai multe zile sau toată săptămâna', beta: 'Face parte din abonament. Gratuit în perioada beta.', paid: 'Face parte din abonament. Prima zi o vezi gratuit.',
    go: 'Fă-o ușor', away: 'Pune deoparte acest card', plan: 'Plan de mese', week: 'Săptămâna ta', onNow: (dish) => `Acum pe foc: ${dish}`,
  },
  th: {
    kitchen: 'thai', light: ['#c9ec5a', '#ff6a3d'],
    day: (kcal, protein) => `วันของคุณคือ ${kcal}\u00a0แคลอรี กับโปรตีน ${protein}\u00a0กรัม มาทำให้กินง่ายกันเถอะ`,
    any: 'มื้อเดียว หม้อเดียวกินหลายวัน หรือทั้งสัปดาห์', beta: 'เป็นส่วนหนึ่งของแพ็กเกจแบบชำระเงิน ใช้ฟรีในช่วงเบต้า', paid: 'เป็นส่วนหนึ่งของแพ็กเกจแบบชำระเงิน ดูวันแรกได้ฟรี',
    go: 'ทำให้ง่าย', away: 'เก็บการ์ดนี้', plan: 'แผนมื้ออาหาร', week: 'สัปดาห์ของคุณ', onNow: (dish) => `ตอนนี้อยู่บนเตา: ${dish}`,
  },
}
