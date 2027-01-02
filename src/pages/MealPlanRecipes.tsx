import { useState } from 'react'
import { ChevronRightIcon } from '../components/Icons'
import { FLOW_WORDS } from '../components/plan/flowWords'
import { dayName } from '../components/plan/dayWords'
import { PlanSheet } from '../components/plan/PlanSheet'
import { emptyDraft, RecipeEditor, savedDraft, type Draft } from '../components/plan/RecipeEditor'
import { PageTop, Room, RunningPlan } from '../components/plan/Room'
import { think } from '../components/plan/think'
import type { PlanDesk } from '../components/plan/usePlan'
import { foodFinder } from '../lib/cookbook/finder'
import { lineInTheWay, placed, placeFor, withoutRecipe } from '../lib/cookbook/flow'
import type { MealPlan, OwnRecipe } from '../lib/cookbook/types'

/** The person's own recipes. The plan fits them like every other dish, and a tap puts one on the table. */
export function MealPlanRecipes() {
  return <RunningPlan>{(desk, plan) => <Recipes desk={desk} plan={plan} />}</RunningPlan>
}

function Recipes({ desk, plan }: { desk: PlanDesk; plan: MealPlan }) {
  const { kit, known, language } = desk, { today, facts } = known!, words = FLOW_WORDS[language], recipe = words.recipe
  // What someone typed is still there when the sheet was closed by accident.
  const [draft, setDraft] = useState<Draft>(emptyDraft), [isOpen, setIsOpen] = useState(false), [leaving, setLeaving] = useState<OwnRecipe | null>(null)
  /** What happened after "Put it on the table". */
  const [said, setSaid] = useState<Record<string, string>>({}), [busy, setBusy] = useState<string | null>(null)
  const isSaved = (id: string) => plan.recipes.some((each) => each.id === id)
  const edit = (next: Draft) => { if (next.id !== draft.id) setDraft(next); setIsOpen(true) }

  /** On the next meal of its kind. The engine only offers what this person eats. */
  const serve = async (own: OwnRecipe) => {
    const spot = placeFor(own, plan, today, facts), dish = `own:${own.id}`
    setBusy(own.id)
    const isThere = spot && plan.days[spot.day]?.[spot.meal]?.dish === dish
    const offer = spot && !isThere ? (await think(kit!.book, 'alternatives', plan, spot.day, spot.meal, facts)).find(({ planned }) => planned.dish === dish) : null
    if (spot && offer) desk.change((now) => placed(now, spot, offer.planned))
    setBusy(null)
    const line = lineInTheWay(own, plan.answers, kit!.book)
    setSaid({ ...said, [own.id]: spot && (offer || isThere) ? recipe.served(dayName(spot.day, today, language, words), words.meal[spot.meal]) : line ? recipe.nobodyKnows(line) : recipe.cannot })
  }
  return (
    <Room desk={desk} footer={<button type="button" className="main-button" aria-haspopup="dialog" onClick={() => edit(isSaved(draft.id) ? emptyDraft() : draft)}>{recipe.add}</button>}>
      <PageTop title={recipe.title} language={language}><p className="lead">{recipe.hint}</p></PageTop>
      <ul className="recipes">
        {plan.recipes.map((own) => (
          <li key={own.id}>
            <h2><button type="button" aria-haspopup="dialog" onClick={() => edit(savedDraft(own, foodFinder(kit!.book, kit!.names, language)))}>
              {own.name}<span>{words.meal[own.meal]}, {recipe.foodCount(own.foods.length)}</span><ChevronRightIcon className="link-arrow" />
            </button></h2>
            <div className="meal-ends">
              <button type="button" className="main-button" disabled={busy === own.id} aria-label={`${recipe.serve}: ${own.name}`} onClick={() => void serve(own)}>{recipe.serve}</button>
              <button type="button" className="quiet-link" aria-haspopup="dialog" aria-label={`${recipe.remove}: ${own.name}`} onClick={() => setLeaving(own)}>{recipe.remove}</button>
            </div>
            <p className="said" role="status">{said[own.id]}</p>
          </li>
        ))}
      </ul>
      {isOpen && <RecipeEditor desk={desk} isNew={!isSaved(draft.id)} draft={draft} onChange={(change) => setDraft((now) => ({ ...now, ...change(now) }))}
        onSaved={() => { setSaid({}); setDraft(emptyDraft()); setIsOpen(false) }} onClose={() => setIsOpen(false)} />}
      {leaving && (
        <PlanSheet title={recipe.removeAsk} kicker={leaving.name} close={words.settings.keep} onClose={() => setLeaving(null)} footer={(
          <>
            <button type="button" className="main-button" onClick={() => setLeaving(null)}>{words.settings.keep}</button>
            <button type="button" className="main-button quiet" onClick={() => { desk.change((now) => withoutRecipe(now, leaving.id)); setLeaving(null) }}>{recipe.remove}</button>
          </>
        )}><p>{desk.hasWeek ? recipe.removeText : recipe.removeMine}</p></PlanSheet>
      )}
    </Room>
  )
}
