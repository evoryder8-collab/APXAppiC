/** The cookbook ships with the app and is the same for everyone. A plan belongs to one person. */

export type Stop = 0 | 1 | 2 | 3 // almost none, quick, normal, I like cooking
export type FoodKind = 'protein' | 'starch' | 'pulse' | 'fat' | 'veg' | 'taste' | 'other'
export const ALLERGENS = ['gluten', 'crustacean', 'egg', 'fish', 'peanut', 'soy', 'milk', 'nuts', 'celery', 'mustard',
  'sesame', 'sulphite', 'lupin', 'mollusc'] as const
export type Allergen = (typeof ALLERGENS)[number]
/** What a food nobody knows may hold: everything a person can leave out or not eat. */
export const ANYTHING: readonly string[] = [...ALLERGENS, 'meat', 'pork']
/** Warnings that no answer filters out, in the order they are shown. Their sentences stand in names/<lang>.json. */
export const CAUTIONS = ['broad_beans', 'blood_thinners', 'grapefruit', 'iodine', 'vitamin_a', 'choking'] as const
export type Caution = (typeof CAUTIONS)[number]
export type Diet = 'everything' | 'no_pork' | 'pescatarian' | 'vegetarian' | 'vegan'
/** In the order the question shows them. */
export const APPLIANCES = ['microwave', 'hob', 'oven', 'air_fryer', 'kettle', 'blender', 'grill', 'rice_cooker'] as const
export type Appliance = (typeof APPLIANCES)[number]
/** What someone can feel like, for lunch and dinner and for breakfast and snacks. */
export const MOODS = { main: ['soup', 'fresh', 'grill', 'hearty'], light: ['sweet', 'savoury'] } as const
export type Mood = (typeof MOODS)[keyof typeof MOODS][number]
export type PlanMeal = 'breakfast' | 'lunch' | 'dinner' | 'snack' | 'post_workout'

/** Amounts are per 100 g of the food in the state it is weighed in. */
export type CookbookFood = {
  id: string // the shared row on the server
  state: 'raw' | 'dry' | 'cooked' | 'drained' | 'ready'
  kind: FoodKind
  kcal: number
  protein: number
  carbs: number
  fat: number
  salt: number
  fibre: number
  sugar?: number
  saturated?: number
  step: number
  max: number
  unit?: string
  unitGrams?: number
  /** Comes in whole pieces: an egg, a slice. */
  whole?: boolean
  /** Cooked grams from one gram. */
  cooked?: number
  tags: string[]
  caution?: Caution
  animal?: boolean
  /** Only stands beside a dish without animal food. */
  plain?: boolean
  /** Bread or cooked rice that lies next to the food anyway. */
  free?: boolean
  family?: string
  /** One thing with nothing added, see "Pure" in docs/MEAL-PLAN.md. */
  pure?: boolean
  /** What the shop sells, and how many days it keeps once open. */
  pack?: { grams: number; days: number }
  /** The food to buy for it, gram for gram: a boiled egg is bought as an egg. */
  buyAs?: string
  source: string
}

export type CookbookDish = {
  id: string
  kitchen: string
  stop: Stop
  score: number
  work: number // minutes with hands on
  wait: number // minutes until it is ready
  serves: number
  meal: 'breakfast' | 'lunch' | 'dinner' | 'snack'
  foods: [food: string, grams: number][] // one portion
  contains: string[]
  diet?: 'vegetarian' | 'vegan'
  rennet?: boolean
  alcohol?: boolean
  mood?: Mood
  needs?: Appliance[]
  /** Meant to be eaten raw: ceviche, sashimi, tartare. */
  raw?: boolean
  /** Something soaks or rests overnight, so it starts the evening before. */
  ahead?: boolean
  photo?: string
  own?: string
  latin?: string
  place?: string
  source?: string
  note?: string
  /** What `dishFor` and the person changed: old food to new food, and what was taken off. */
  instead?: Record<string, string>
  off?: string[]
  /** A person's own recipe with a line nobody found a food for, so it may hold anything. */
  unknown?: true
  /** Fits into one basket of an air fryer, without liquid and in pieces. Every dish with this mark was looked at. */
  airFryer?: true
  /** How the microwave steps of this one dish go on the stove, before what actions.json says. */
  stove?: StoveWay[]
  /** What `inKitchen` found out: the tools that are missing, who stands in for whom, and the steps for the tools at home. */
  missing?: Appliance[]
  madeWith?: Partial<Record<Appliance, Appliance>>
  steps?: CookbookStep[]
}

/** The words of one language. A unit has its singular and its plural. */
export type CookbookWords = {
  foods: Record<string, string>
  dishes: Record<string, string>
  how: Record<string, string>
  kitchens: Record<string, string>
  regions: Record<string, string>
  tips: Record<string, string[]>
  actions: Record<string, string>
  /** Of Cook along: whole sentences, so nothing has to be fitted together. {n} and {foods} are filled in. */
  cook: Record<string, string>
  units: Record<string, [one: string, many: string]>
  cautions: Record<Caution, string>
  recipe: RecipeWords
  /** From simple.json, see simple.ts. */
  simple?: SimpleWords
}

/** How people write a recipe in this language, for finder.ts. Words stand apart by a space, groups and names by a comma. */
export type RecipeWords = {
  /** Words between words, which nobody needs to say: a, of, the. */
  small: string
  /** Say nothing about which food it is either: large, chopped, to taste. */
  plain: string
  /** The same, unless the food is dry, drained or cooked. A name does not need them: "Fresh coriander" is coriander. */
  fresh: string
  water: string
  /** What follows is what the food lies in or comes with. */
  with: string
  /** What follows is another food, and the person has to choose. */
  or: string
  /** What follows does not name the food: "to" taste, "until" soft. */
  ends: string
  /** The same, and a line that begins with one and gives no amount is a heading: "For the sauce". */
  heads: string
  and: string
  /** Headings over the method. */
  stops: string
  /** The food lay in a tin. */
  drained: string
  /** Smaller than the piece the cookbook weighs: cherry tomatoes. */
  tiny: string
  /** What a shop sells, a handful, and a glass or a bowl, which nobody can weigh. */
  pack: string
  handful: string
  cup: string
  /** What a word stands for when the cookbook has no food of that name, and what that holds: "cheese milk, nut nuts". */
  kinds: string
  /** Patterns that only sound like a food: "cream the butter", or a "nuez de mantequilla", which is a knob. */
  fakes?: string
  /** The last word of a name says what the food is: peanut butter. Elsewhere it is the first one. */
  headLast?: boolean
  /** Endings that one word takes in one and many, "-" for none: "- s es, y ies". */
  endings: string
  /** Writes words together, so the end of one names the food too: Käse, Hüttenkäse. */
  compounds?: boolean
  /** Another spelling or word, then the one the names use: "yogurt yoghurt". */
  same: string
  /** What else a food of the cookbook is called. */
  also: Record<string, string>
}

/** The words of an action stand in names/<lang>.json. */
export type CookbookStep = [action: string, foods: string[], minutes?: number | null, degrees?: number]

/** What foods become on the stove: minutes of the whole piece, then of the cut one. The first way that knows a food of the step
 * takes all of them, or with `apart` only those it knows. "" is for a food nobody named. */
export type StoveWay = [action: string, minutes: Record<string, number[]>, apart?: 'apart']
export type StandIn = {
  tool: Appliance; action?: string; ways?: StoveWay[]
  /** On the minutes of the step, and its degrees. */
  times?: number; more?: number; warmer?: number; degrees?: number
  /** Minutes beside the step: at the pot, and until the water boils. */
  work?: number; wait?: number
}
export type CookbookAction = { needs?: Appliance; cooks?: boolean; /** Which tool does it when that one is missing, the best first. */ instead?: StandIn[] }

export type Cookbook = {
  foods: Record<string, CookbookFood>
  dishes: CookbookDish[]
  kitchens: CookbookKitchen[]
  /** By dish id, in cooking order. */
  steps: Record<string, CookbookStep[]>
  actions: Record<string, CookbookAction>
  keeping?: Keeping
  simple?: SimpleBook
}

/** How food keeps in a box (shared/cookbook/keeping.json). `foods` holds only what differs from the rule every food has, `dishes`
 * only those somebody has read and would cook a big pot of. `fresh` never goes into the box, and `why` is a key of `sources`. */
export type Keeping = {
  foods: Record<string, { days?: number; freezes?: boolean; fresh?: boolean; why?: string }>
  dishes: Record<string, { days?: number; freezes?: boolean; fresh?: string[]; why?: string }>
}

/** The parts and seasonings of the simple plate (shared/cookbook/simple.json, which says what each word means). */
export type SimpleBook = {
  /** Four ways of making each part, one for every stop. */
  proteins: Record<string, SimplePart[]>
  sides: Record<string, SimplePart[]>
  greens: Record<string, SimplePart[]>
  kitchens: Record<string, SimpleStyle>
  order: string[]
  pure: Record<string, string>
  also: Record<string, string[]>
  words: Record<string, SimpleWords>
}
export type SimplePart = {
  foods: [food: string, grams: number][]; steps: CookbookStep[]; work: number; wait: number; head: number
  look?: string; raw?: boolean; box?: { freezes?: boolean; why?: string }
}
export type SimpleStyle = {
  foods: [food: string, grams: number][]; salt: number; prep?: CookbookStep[]; rub?: string[]; dress?: string[]
  quick?: [food: string, grams: number][]; marinade: [food: string, grams: number][]
}
export type SimpleWords = { name: string; parts: Record<string, string>; styles: Record<string, string> }

export type CookbookKitchen = { id: string; region: string; light: [string, string]; sides: string[] }

export type Goal = { kcal: number; protein: number; carbs: number; fat: number }
export type Way = 'tailored' | 'original'
/** 0 lands on the goal, 1 is close, 2 cannot do it. */
export type Hit = 0 | 1 | 2

/** Someone other than the person whose account this is. The only one the app ever asks about. */
export type Guest = {
  id: string; name: string; sex: 'female' | 'male'; kg: number; goal: 'recomp' | 'maintain' | 'bulk'; level: string
  /** Picked on a plate as "Someone else": remembered, but not at every dinner (`eatAlong`). */
  onPlate?: true
}

export type PlanAnswers = {
  diet: Diet
  leaveOut: Allergen[]
  stop: Stop
  kitchens: string[] // the first counts most
  way: Way
  appliances: Appliance[]
  guests: Guest[]
  /** False for whoever plans no week: only what they choose is in the plan, and the app fills no meal by itself. */
  week?: boolean
}

/** Why the plan did something by itself. Every kind has a page in the guide (tests/meal-plan-guide.test.ts). */
export type PlanReason =
  | { kind: 'leftover'; food: string; grams: number; day: string }
  | { kind: 'cook_twice'; day: string }
  | { kind: 'training_day'; part: 'before' | 'after' }
  | { kind: 'short_night'; minutes: number }
  | { kind: 'tonight_only' }
  | { kind: 'bigger_earlier' }
  | { kind: 'smaller_earlier' }
  | { kind: 'your_hand'; food: string }
  | { kind: 'your_habit' }
  | { kind: 'less_salt' }
  | { kind: 'plain_chicken'; food: string }
  | { kind: 'second_kitchen'; kitchen: string }
  | { kind: 'swapped_away'; food: string }
  | { kind: 'goal_moved' }

export type PlannedDish = {
  dish: string // a cookbook id, or own:<uuid> for a recipe of the person
  foods: [food: string, grams: number][] // what lies next to the dish comes last
  sides?: string[]
  way: Way
  /** Cooked on this day, eaten again today. */
  from?: string
  /** Foods whose grams the person set. Gone from `foods` means taken off the plate. */
  hand?: string[]
  /** Old food to new food. Whoever weighs the dish puts the new one in the place of the old one, and the steps name it. */
  instead?: Record<string, string>
  /** The person chose this dish or changed what is in it, so nothing replaces it. */
  mine?: true
  /** The box it comes out of. Only in what `withBoxes` gives back, and never saved. */
  box?: { batch: string; id: string }
  why?: PlanReason[]
}

export type OwnRecipe = {
  id: string; name: string; serves: number; meal: CookbookDish['meal']; foods: [food: string, grams: number][]
  /** Pasted lines nobody found a food for, as they were typed. Only there when there are any. */
  unknown?: string[]
}

/** One box of a pot that was cooked ahead. */
export type Box = {
  id: string
  of: string // "me" or a guest's id
  /** `pot` until it is cooked. */
  place: 'pot' | 'fridge' | 'freezer'
  /** The day it moved from the freezer to the fridge. */
  thawed?: string
  /** `meal` when it was eaten in another one than the batch is for. */
  gone?: { day: string; how: 'eaten' | 'away'; meal?: PlanMeal }
}

/** A dish cooked once for several days (docs/MEAL-PREP.md). No count is stored, every number comes from the boxes. */
export type Batch = {
  id: string
  dish: string
  meal: 'breakfast' | 'lunch' | 'dinner'
  day: string // cooked on, or to be cooked on
  instead?: Record<string, string>
  /** One box of each eater: "me" or a guest's id. */
  portions: Record<string, [food: string, grams: number][]>
  boxes: Box[]
}

export type MealPlan = {
  v: 1
  answers: PlanAnswers
  madeFor: Goal
  seed: number
  days: Record<string, Partial<Record<PlanMeal, PlannedDish>>>
  swaps: { day: string; meal: PlanMeal; dish: string; food?: string }[]
  recipes: OwnRecipe[]
  /** Foods crossed off the shopping list, by the first day the list is for. */
  bought: Record<string, string[]>
  /** What was cooked ahead, see prep.ts. */
  batches?: Batch[]
}
