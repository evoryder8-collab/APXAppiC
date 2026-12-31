import type { IntroLanguage } from '../../lib/introLanguage.ts'
import type { Eats } from './words.ts'

/** The words of the simple plate. What lies on it and how it is seasoned stands in shared/cookbook/simple.json. */
export type SimplePlateWords = {
  dishes: (kitchen: string) => string; plate: string
  protein: string; kcal: Record<Eats, (goal: string) => string>
  tonight: string; change: (protein: string, side: string, green: string) => string
  yours: string; lead: string; rows: Record<'protein' | 'side' | 'green', string>
  weighed: string; weighedText: string; use: string
  /** In "What do you feel like?" */
  plain: string
  without: (foods: string) => string; none: string
}

export const SIMPLE_WORDS: Record<IntroLanguage, SimplePlateWords> = {
  en: {
    dishes: (kitchen) => `${kitchen} dishes`, plate: 'Simple plate',
    protein: 'protein', kcal: { self: (goal) => `kcal, your goal is ${goal}`, guest: (goal) => `kcal, their goal is ${goal}`, both: (goal) => `kcal for you, your goal is ${goal}` },
    tonight: 'Eat this tonight', change: (protein, side, green) => `Change ${protein}, ${side} or ${green}`,
    yours: 'Your simple plate', lead: 'Pick once. It follows you into every kitchen.', rows: { protein: 'Protein', side: 'With', green: 'Green' },
    weighed: 'Weighed for you.', weighedText: 'The grams change with your goal, whatever you pick.', use: 'Use this plate',
    plain: 'Something plain',
    without: (foods) => `This seasoning takes ${foods}, which you leave out. So this plate only has salt, pepper and lemon.`,
    none: 'This kitchen has no simple plate that fits what you eat. Its dishes do.',
  },
  ro: {
    dishes: (kitchen) => `Bucătărie ${kitchen === 'Tex-Mex' ? kitchen : kitchen.toLocaleLowerCase('ro')}`, plate: 'Farfurie simplă',
    protein: 'proteine', kcal: { self: (goal) => `kcal, obiectivul tău e ${goal}`, guest: (goal) => `kcal, obiectivul lor e ${goal}`, both: (goal) => `kcal pentru tine, obiectivul tău e ${goal}` },
    tonight: 'Asta mănânc diseară', change: (protein, side, green) => `Altceva în loc de ${protein}, ${side} sau ${green}`,
    yours: 'Farfuria ta simplă', lead: 'Alegi o dată. Rămâne aceeași în fiecare bucătărie.', rows: { protein: 'Proteine', side: 'Garnitură', green: 'Legume' },
    weighed: 'Cântărită pentru tine.', weighedText: 'Gramele se schimbă după obiectivul tău, orice ai alege.', use: 'Folosește farfuria asta',
    plain: 'Ceva simplu',
    without: (foods) => `Condimentele de aici au ${foods}, iar tu nu mănânci așa ceva. De aceea farfuria are doar sare, piper și lămâie.`,
    none: 'Bucătăria asta nu are o farfurie simplă potrivită cu ce mănânci tu. Mâncărurile ei se potrivesc.',
  },
  th: {
    dishes: (kitchen) => `อาหาร${kitchen}`, plate: 'จานง่าย ๆ',
    protein: 'โปรตีน', kcal: { self: (goal) => `แคลอรี เป้าของคุณ ${goal}`, guest: (goal) => `แคลอรี เป้าของเขา ${goal}`, both: (goal) => `แคลอรีของคุณ เป้าของคุณ ${goal}` },
    tonight: 'คืนนี้กินจานนี้', change: (protein, side, green) => `เปลี่ยน${protein} ${side} หรือ${green}`,
    yours: 'จานง่าย ๆ ของคุณ', lead: 'เลือกครั้งเดียว แล้วใช้ได้ในทุกครัว', rows: { protein: 'โปรตีน', side: 'กินกับ', green: 'ผัก' },
    weighed: 'ชั่งให้คุณแล้ว', weighedText: 'ไม่ว่าเลือกอะไร ปริมาณจะปรับตามเป้าหมายของคุณ', use: 'ใช้จานนี้',
    plain: 'อะไรที่เรียบง่าย',
    without: (foods) => `เครื่องปรุงแบบนี้มี${foods} ซึ่งคุณไม่กิน จานนี้จึงมีแค่เกลือ พริกไทย และเลมอน`,
    none: 'ครัวนี้ไม่มีจานง่าย ๆ ที่เข้ากับสิ่งที่คุณกิน แต่เมนูอื่นของครัวนี้มี',
  },
}
