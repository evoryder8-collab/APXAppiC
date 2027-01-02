import type { CSSProperties } from 'react'
import { Link } from 'react-router-dom'
import { nextMeal, startsAgain } from '../../lib/cookbook/flow'
import { photoAddress } from '../../lib/cookbook/load'
import { useStore } from '../../store/AppStore'
import { ChevronRightIcon } from '../Icons'
import { dayName, weekday } from './dayWords'
import { DOOR } from './doorWords'
import { FLOW_WORDS } from './flowWords'
import { mealFigures, shownMeal, timeOf } from './Meal'
import { PlanBoxes } from './PlanBoxes'
import { stayAway } from './Tools'
import { usePlan } from './usePlan'

/** The next meal of the plan that runs. A tap opens the week. On the Simple page the boxes stand above it. */
export function PlanNow({ boxes }: { boxes: boolean }) {
  const { data } = useStore(), desk = usePlan(), { running, shown, kit, known, language, hasWeek } = desk, words = FLOW_WORDS[language]
  const next = shown && known && kit ? nextMeal(shown, known.today, known.facts) : null, meal = next && shownMeal(desk, shown!, next)
  const again = shown && known ? startsAgain(shown, known.today, known.facts) : null
  const [warm, deep] = kit?.book.kitchens.find(({ id }) => id === running?.answers.kitchens[0])?.light ?? DOOR[language].light
  return (
    <>
    {boxes && running && known && kit && (data.settings?.addons.simple_show_boxes ?? true) && <PlanBoxes desk={desk} plan={running} />}
    <Link to="/meal-plan" className="plan-door plan-now" data-no-translate lang={language} style={{ '--a': warm, '--b': deep } as CSSProperties}>
      {again ? <b className="door-pause">{words.pause(weekday(again, language))}</b> : meal ? (
        <>
          <span>{next.day === known!.today ? '' : `${dayName(next.day, known!.today, language, words)}, `}{timeOf(next, desk)}</span>
          <b>{meal.name}</b>
          <span>{mealFigures(meal, desk)}</span>
        </>
      ) : known && kit && !hasWeek && <><b>{words.ask.title}</b><span>{DOOR[language].any}</span></>}
      <span className="door-week">{hasWeek ? words.week : words.meals}<ChevronRightIcon className="door-more" /></span>
      {meal?.dish?.photo && <img src={photoAddress(`${meal.dish.photo}.avif`)} width={1000} height={1000} alt="" loading="lazy" draggable={false} onError={stayAway} />}
    </Link>
    </>
  )
}
