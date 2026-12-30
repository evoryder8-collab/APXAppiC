import type { IntroLanguage } from '../../lib/introLanguage.ts'
import { loadAdvantage, loadCookbook, loadGuide, loadLayers, loadWords, type AdvantageTip, type GuideWords, type PhotoLayers } from '../../lib/cookbook/load.ts'
import { reasonLine } from '../../lib/cookbook/reasons.ts'
import type { Cookbook, CookbookWords, PlanReason } from '../../lib/cookbook/types.ts'
import { kitchenAmount } from './dayWords.ts'
import { PLATE_WORDS } from './words.ts'

/** Everything the screens of the plan read, in one language. */
export type PlateKit = {
  book: Cookbook; names: CookbookWords; guide: GuideWords; advantage: AdvantageTip[]; layers: PhotoLayers; language: IntroLanguage
  reason: (reason: PlanReason) => { topic: string; text: string } | null
}

export async function loadKit(language: IntroLanguage): Promise<PlateKit> {
  const [book, names, guide, advantage, layers] = await Promise.all([
    loadCookbook(), loadWords(language), loadGuide(language), loadAdvantage(language), loadLayers().catch(() => ({})),
  ])
  return withReasons({ book, names, guide, advantage: Object.values(advantage), layers, language })
}

/** The lines of the guide in the names of this kit. */
export const withReasons = (kit: Omit<PlateKit, 'reason'>): PlateKit => ({ ...kit, reason: (reason) => reasonLine(reason, kit.guide, kit.names, kit.language,
  reason.kind === 'leftover' ? kitchenAmount(reason.food, reason.grams, kit.book, kit.names, kit.language, PLATE_WORDS[kit.language]) : undefined) })
