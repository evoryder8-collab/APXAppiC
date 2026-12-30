import { readFileSync } from 'node:fs'
import { draftPlan } from '../../src/lib/cookbook/facts.ts'
import type { Cookbook, MealPlan, PlanAnswers } from '../../src/lib/cookbook/types.ts'
import { fillPlan } from '../../src/lib/cookbook/week.ts'
import { mealsOf } from '../../tools/cookbook/people.mjs'
import { Backend, newAccount, TODAY } from './website.ts'

export const ME = '00000000-0000-4000-8000-000000000001', email = 'first@example.test'
export const read = (name: string) => JSON.parse(readFileSync(new URL(`../../shared/cookbook/${name}.json`, import.meta.url), 'utf8'))
export const book: Cookbook = { foods: read('foods'), dishes: read('dishes'), kitchens: read('kitchens'), steps: read('steps'), actions: read('actions') }

/** A server that knows the plans' table, with this plan running or none, and what the website saved there. Like the real one it
 * refuses an old revision, and answers with the newest plan. */
export function planBackend(plan: MealPlan | null, account?: Parameters<typeof newAccount>[1]) {
  const backend = new Backend({ [email]: newAccount(ME, account) }), answer = backend.answer.bind(backend), saved: MealPlan[] = []
  const row = { id: '00000000-0000-4000-8000-0000000000b1', user_id: ME, revision: 1, plan, ended_at: null }
  if (plan) backend.rows('meal_plans').push(row)
  backend.replies.meal_plan_my_access = { allowed: true, paid_only: false }
  backend.answer = async (route) => {
    if (route.request().method() !== 'POST' || !route.request().url().endsWith('/rpc/save_meal_plan')) return answer(route)
    const { p_id, p_revision, p_plan } = route.request().postDataJSON(), headers = { 'access-control-allow-origin': '*' }
    if (backend.rows('meal_plans').includes(row) && p_id === row.id && p_revision !== row.revision) return route.fulfill({ json: { accepted: false, row }, headers })
    saved.push(p_plan)
    if (!backend.rows('meal_plans').length) backend.rows('meal_plans').push(row)
    Object.assign(row, { id: p_id, revision: row.revision + 1, plan: p_plan })
    return route.fulfill({ json: { accepted: true, row }, headers })
  }
  return { backend, saved }
}

export const plannedWeek = (answers: Partial<PlanAnswers> = {}): MealPlan => {
  const goal = { kcal: 1900, protein: 110, carbs: 220, fat: 58 }, draft = draftPlan(goal, 'en', 7)
  return fillPlan({ ...draft, answers: { ...draft.answers, ...answers } }, TODAY, 7, { goal, lowest: 1200, meals: mealsOf('breakfast', 'lunch', 'snack', 'dinner') }, book).plan
}
