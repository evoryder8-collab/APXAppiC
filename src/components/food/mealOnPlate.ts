import type { ComposerFoodItem } from '../../lib/food.ts'

type Offer = { items: readonly ComposerFoodItem[] }

/** The meal of the plan this plate is. `opened` was put on it with one tap and stays it while anything of it is left, the same as in
 * MealComposerView.swift. `offered` was added food by food, so all of its foods have to be there. */
export const mealOnPlate = <Meal extends Offer>(plate: readonly ComposerFoodItem[], opened: Meal | null, offered: Meal | null): Meal | null =>
  opened?.items.some(({ id }) => plate.some((item) => item.id === id)) ? opened
    : offered?.items.every(({ food }) => plate.some((item) => item.food.id === food.id)) ? offered : null
