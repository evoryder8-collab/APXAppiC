import { Fragment } from 'react'
import type { Goal, Guest } from '../../lib/cookbook/types'
import { PlanSheet } from './PlanSheet'
import { ReasonLine } from './ReasonLine'
import type { Eats, PlateWords } from './words'

const whole = ({ kcal, protein, carbs, fat }: Goal): Goal => ({ kcal: Math.round(kcal), protein: Math.round(protein), carbs: Math.round(carbs), fat: Math.round(fat) })

function Pick<Value extends string>({ options, value, label, onPick }: { options: readonly (readonly [Value, string])[]; value: string; label: string; onPick: (value: Value) => void }) {
  return (
    <div className="choice" role="group" aria-label={label}>
      {options.map(([each, name]) => <button key={each} type="button" aria-pressed={each === value} onClick={() => onPick(each)}>{name}</button>)}
    </div>
  )
}

const Numbers = ({ goal, words }: { goal: Goal; words: PlateWords }) => <b>{words.numbers(whole(goal)).map((each) => <Fragment key={each}><span>{each}</span> </Fragment>)}</b>

/** What the app has to know about someone else before it can weigh a plate for them. */
export function GuestForm({ words, guest, onGuest }: { words: PlateWords; guest: Guest; onGuest: (guest: Guest) => void }) {
  const names = Object.entries(words.goalOf) as [Guest['goal'], string][], sexes = Object.entries(words.sex) as [Guest['sex'], string][]
  return (
    <>
      <h3 className="ask-one">{words.who.guest}</h3>
      <Pick label={words.who.guest} options={sexes} value={guest.sex} onPick={(sex) => onGuest({ ...guest, sex })} />
      <label className="weight">
        <span>{words.weight}</span><b>{guest.kg} {words.kg}</b>
        <input type="range" min={35} max={250} step={1} value={guest.kg} aria-valuetext={`${guest.kg} ${words.kg}`} onChange={(event) => onGuest({ ...guest, kg: Number(event.target.value) })} />
      </label>
      <h3 className="ask-one">{words.theyWant}</h3>
      <Pick label={words.theyWant} options={names} value={guest.goal} onPick={(goal) => onGuest({ ...guest, goal })} />
      <h3 className="ask-one">{words.theyMove}</h3>
      <Pick label={words.theyMove} options={Object.entries(words.moves)} value={guest.level} onPick={(level) => onGuest({ ...guest, level })} />
    </>
  )
}

/** "Who is this for?" The app knows the person, so it only ever asks about someone else, and only once. */
export function EaterSheet({ words, eats, onEats, wants, mine, theirs, guest, onGuest, onReason, onClose }: {
  words: PlateWords; eats: Eats; onEats: (eats: Eats) => void; wants: Guest['goal']; mine: Goal; theirs: Goal
  guest: Guest; onGuest: (guest: Guest) => void; onReason?: (topic: string) => void; onClose: () => void
}) {
  return (
    <PlanSheet title={words.forWhom} close={words.close} onClose={onClose}>
      <Pick label={words.forWhom} options={(['self', 'guest', 'both'] as const).map((each) => [each, words.who[each]] as const)} value={eats} onPick={onEats} />
      {eats !== 'guest' && <p className="day">{words.yourGoal}: <b>{words.wants[wants]}</b><br />{words.yourMeal}: <Numbers goal={mine} words={words} /></p>}
      {eats === 'self' ? <p className="hint">{words.change}</p> : (
        <>
          <GuestForm words={words} guest={guest} onGuest={onGuest} />
          <p className="day" role="status">{words.theirMeal}: <Numbers goal={theirs} words={words} /></p>
          <ReasonLine topic="someone_else" text={words.remembered} onOpen={onReason} />
        </>
      )}
    </PlanSheet>
  )
}
