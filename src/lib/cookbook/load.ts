import type { IntroLanguage } from '../introLanguage.ts'
import type { CookPhotos } from './cookPhotos.ts'
import type { Cooking } from './cookSteps.ts'
import type { Cookbook, CookbookWords } from './types.ts'

/** Reads the cookbook when a screen of the plan opens. Nothing here is part of the first download, and only the words of one
 * language are read. English stands in for a language whose file is not there yet, and for a single name that is missing. */

export type GuidePage = { title: string; text: string; example: string; moments?: Record<string, string> }
export type GuideWords = { chapters: Record<string, string>; topics: Record<string, GuidePage> }
export type AdvantageTip = { name: string; hook: string; text: string; do: string; get?: string; more?: string; careful: string }

const kept = new Map<string, Promise<unknown>>()
/** Reads once. What failed is read again the next time. */
function once<T>(key: string, read: () => Promise<T>): Promise<T> {
  const before = kept.get(key) as Promise<T> | undefined
  if (before) return before
  const now = read()
  kept.set(key, now)
  now.catch(() => kept.delete(key))
  return now
}

export const loadCookbook = (): Promise<Cookbook> => once('book', async () => {
  const [keepingFile] = Object.values(import.meta.glob('../../../shared/cookbook/keeping.json', { import: 'default' }))
  const [foods, dishes, kitchens, steps, actions, simple, keeping] = await Promise.all([
    import('../../../shared/cookbook/foods.json'), import('../../../shared/cookbook/dishes.json'),
    import('../../../shared/cookbook/kitchens.json'), import('../../../shared/cookbook/steps.json'),
    import('../../../shared/cookbook/actions.json'), import('../../../shared/cookbook/simple.json'), keepingFile?.(), // without the file no dish is offered for boxes
  ])
  return { foods: foods.default, dishes: dishes.default, kitchens: kitchens.default, steps: steps.default, actions: actions.default, simple: simple.default, keeping } as unknown as Cookbook
})

/** What Cook along needs beside the cookbook: how each action behaves on the stove, and the photos of the steps. */
export const loadCooking = (): Promise<{ cooking: Cooking; photos: CookPhotos }> => once('cooking', async () => {
  const [cooking, photos] = await Promise.all([import('../../../shared/cookbook/cooking.json'), import('../../../shared/cookbook/cook-photos.json')])
  return { cooking: cooking.default, photos: photos.default } as unknown as { cooking: Cooking; photos: CookPhotos }
})

type Files = Record<string, () => Promise<unknown>>
const fileOf = (files: Files, language: IntroLanguage) => files[Object.keys(files).find((path) => path.endsWith(`/${language}.json`)) ?? '']
const inLanguage = async <T>(files: Files, language: IntroLanguage): Promise<T> =>
  await (fileOf(files, language) ?? fileOf(files, 'en'))() as T

export const loadWords = (language: IntroLanguage): Promise<CookbookWords> => once(`words ${language}`, async () => {
  const files = import.meta.glob('../../../shared/cookbook/names/{en,ro,th}.json', { import: 'default' })
  const [own, book] = await Promise.all([inLanguage<CookbookWords>(files, language), loadCookbook()])
  const words = language === 'en' || hasEveryName(own, book) ? own : fillGaps(own, await inLanguage<CookbookWords>(files, 'en'))
  return { ...words, simple: book.simple!.words[language] }
})

export const loadGuide = (language: IntroLanguage): Promise<GuideWords> => once(`guide ${language}`, () =>
  inLanguage(import.meta.glob('../../../shared/guide/{en,ro,th}.json', { import: 'default' }), language))

export const loadAdvantage = (language: IntroLanguage): Promise<Record<string, AdvantageTip>> => once(`advantage ${language}`, () =>
  inLanguage(import.meta.glob('../../../shared/cookbook/advantage/{en,ro,th}.json', { import: 'default' }), language))

export const photoAddress = (file: string): string => `${import.meta.env.BASE_URL}meal-photos/${file}`

export const hasEveryName = (words: CookbookWords, book: Pick<Cookbook, 'foods' | 'dishes' | 'kitchens'>): boolean =>
  Object.keys(book.foods).every((key) => words.foods?.[key]) && book.dishes.every(({ id }) => words.dishes?.[id])
  && book.kitchens.every(({ id, region }) => words.kitchens?.[id] && words.regions?.[region] && words.tips?.[id])
  && !!words.actions && !!words.cook && !!words.units && !!words.how

export function fillGaps(own: Partial<CookbookWords>, english: CookbookWords): CookbookWords {
  const parts = Object.keys(english) as (keyof CookbookWords)[]
  return Object.fromEntries(parts.map((part) => [part, { ...english[part], ...own[part] }])) as CookbookWords
}
