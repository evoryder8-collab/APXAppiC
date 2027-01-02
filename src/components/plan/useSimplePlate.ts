import { useMemo, useState } from 'react'
import { simpleParts, simplePlate } from '../../lib/cookbook/day'
import type { PlanFacts } from '../../lib/cookbook/goal'
import { simpleChoice } from '../../lib/cookbook/simple'
import type { Cookbook, MealPlan, PlanMeal, PlannedDish } from '../../lib/cookbook/types'
import { useStore } from '../../store/AppStore'
import { planMark, savePlanMark } from './planMarks'
import { keep, partsFrom, partsOf, seasoning, type Parts } from './simpleParts'

/** The simple plate under every kitchen. What is on it and whether it is open stays in this browser, so the next kitchen and the
 * next evening start with it. Opened on a meal of the plan it is that meal. */
export function useSimplePlate({ plan, facts, book, day, meal, isSingle, planned, stays }: {
  plan: MealPlan; facts: PlanFacts; book: Cookbook; day: string; meal: PlanMeal
  /** The plate is for this one meal. It opens on the dish that stands there, and nothing of it is remembered for the next plate. */
  isSingle: boolean; planned?: PlannedDish
  /** The kitchens are still those the page was opened with. */
  stays?: boolean
}) {
  const owner = useStore().data.profile?.user_id, opened = planned && simpleChoice(planned.dish)
  const [isOn, setOn] = useState(() => isSingle ? !!opened : !!planMark('simple-on', owner))
  const [picked, setPicked] = useState(() => partsFrom(opened ? keep(opened) : planMark('simple', owner)))
  const { stop } = plan.answers, home = opened && stays && !picked.isPlain ? opened.kitchen : plan.answers.kitchens[0], kitchen = seasoning(picked, home)
  const can = useMemo(() => isOn ? simpleParts(plan, { kitchen, stop }, facts, book) : null, [isOn, plan, kitchen, stop, facts, book])
  const parts = useMemo(() => can && partsOf(picked, can), [can, picked])
  const offer = useMemo(() => parts && simplePlate(plan, day, meal, { ...parts, kitchen, stop }, facts, book), [parts, kitchen, stop, plan, day, meal, facts, book])
  return {
    isOn, home, can, parts, offer,
    turn(on: boolean) {
      setOn(on)
      if (owner && !isSingle) savePlanMark('simple-on', owner, on ? '1' : null)
    },
    pick(next: Parts) {
      setPicked(next)
      if (owner) savePlanMark('simple', owner, keep({ ...next, kitchen: next.isPlain ? seasoning(next, '') : '' }))
    },
  }
}
