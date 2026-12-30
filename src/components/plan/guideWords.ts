import type { IntroLanguage } from '../../lib/introLanguage.ts'

/** The words around the guide. Its pages stand in shared/guide. */
type GuideFrame = { title: string; hint: string; search: string; nothing: string; example: string; isNew: string; tips: string; chapters: string; close: string; failed: string }

export const GUIDE_FRAME: Record<IntroLanguage, GuideFrame> = {
  en: { title: 'How FITR MAX works', hint: 'What the app does for you, and why. One short page each.', search: 'Search', nothing: 'Nothing matches that search yet.', example: 'For example', isNew: 'New', tips: 'The fifteen tips', chapters: 'Chapters', close: 'Close', failed: 'The guide did not open. Check your connection and try again.' },
  ro: { title: 'Cum funcționează FITR MAX', hint: 'Ce face aplicația pentru tine și de ce. Câte o pagină scurtă.', search: 'Caută', nothing: 'Nu am găsit încă nimic la căutarea asta.', example: 'De exemplu', isNew: 'Nou', tips: 'Cele cincisprezece sfaturi', chapters: 'Capitole', close: 'Închide', failed: 'Ghidul nu s-a deschis. Verifică conexiunea și încearcă din nou.' },
  th: { title: 'FITR MAX ทำงานอย่างไร', hint: 'แอปทำอะไรให้คุณ และเพราะอะไร เรื่องละหนึ่งหน้าสั้น ๆ', search: 'ค้นหา', nothing: 'ยังไม่พบอะไรที่ตรงกับคำค้นนี้', example: 'ตัวอย่างเช่น', isNew: 'ใหม่', tips: 'เคล็ดลับทั้งสิบห้าข้อ', chapters: 'หมวด', close: 'ปิด', failed: 'เปิดคู่มือไม่ได้ ตรวจการเชื่อมต่อแล้วลองอีกครั้ง' },
}
