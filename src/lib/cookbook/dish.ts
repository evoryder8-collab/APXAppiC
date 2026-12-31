import { simpleDish } from './simple.ts'
import type { Cookbook, CookbookDish, OwnRecipe } from './types'

export function ownDish(recipe: OwnRecipe): CookbookDish {
  return {
    id: recipe.id.startsWith('own:') ? recipe.id : `own:${recipe.id}`, kitchen: 'own', stop: 0, score: 0, work: 0, wait: 0, serves: recipe.serves,
    meal: recipe.meal, foods: recipe.foods.map(([food, grams]) => [food, grams / Math.max(1, recipe.serves)]), contains: [],
    ...(recipe.unknown?.length && { unknown: true }),
  }
}

/** The parts of the cookbook that say which dish an id stands for. */
export type DishBook = Pick<Cookbook, 'dishes' | 'foods' | 'actions' | 'simple'>

/** Every place that knows a dish only by its id asks here. The recipes of the person answer to `own:`, the simple plate to
 * `simple:`. The iPhone has the same in PlanTable.swift. */
export const findDish = (id: string, recipes: readonly OwnRecipe[], book: DishBook): CookbookDish | undefined =>
  id.startsWith('own:') ? recipes.map(ownDish).find((dish) => dish.id === id) : simpleDish(id, book) ?? book.dishes.find((dish) => dish.id === id)
