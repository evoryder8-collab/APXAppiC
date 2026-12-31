import { useEffect, useMemo, useState } from 'react'
import type { CookbookDish, Goal } from '../../lib/cookbook/types'
import type { PlateKit } from './kit'
import { PlanSheet } from './PlanSheet'
import { dishTitle, facts } from './say'
import { SmallPlate, SortedHint, ToolLine } from './Tools'
import type { PlateWords } from './words'

export type ListedDish = { dish: CookbookDish; meal: 'breakfast' | 'main' | 'snack' }

/** All other dishes this simple. Names, minutes and scores stand there at once, and the plates are weighed a few at a time so that
 * scrolling never waits for them. */
export function DishesSheet({ kit, words, dishes, title, kicker, weigh, onOpen, onClose }: {
  kit: PlateKit; words: PlateWords; dishes: ListedDish[]; title: string; kicker: string
  weigh: (each: ListedDish) => Goal; onOpen: (each: ListedDish) => void; onClose: () => void
}) {
  const [weighed, setWeighed] = useState<ReadonlyMap<string, Goal>>(new Map())
  const groups = useMemo(() => ([['main', words.mains], ['breakfast', words.breakfasts], ['snack', words.snacks]] as const)
    .map(([meal, name]) => ({ name, rows: dishes.filter((each) => each.meal === meal) })).filter(({ rows }) => rows.length), [dishes, words])
  useEffect(() => {
    const order = groups.flatMap(({ rows }) => rows), done = new Map<string, Goal>()
    let timer = 0
    const some = () => {
      const start = performance.now()
      while (done.size < order.length && performance.now() - start < 8) done.set(order[done.size].dish.id, weigh(order[done.size]))
      setWeighed(new Map(done))
      if (done.size < order.length) timer = window.setTimeout(some, 16)
    }
    timer = window.setTimeout(some, 0)
    return () => window.clearTimeout(timer)
  }, [groups, weigh])
  return (
    <PlanSheet title={title} kicker={kicker} close={words.close} onClose={onClose}>
      <SortedHint dishes={dishes.map(({ dish }) => dish)} words={words} />
      {groups.map(({ name, rows }) => (
        <section key={name}>
          <h3>{name}</h3>
          <ul className="rows">
            {rows.map((each) => {
              const { dish } = each, plate = weighed.get(dish.id)
              return (
                <li key={dish.id}>
                  <button type="button" className="with-plate" onClick={() => onOpen(each)}>
                    <SmallPlate dish={dish} />
                    <b>{dishTitle(dish, kit.names)}</b>
                    <span>{plate ? facts(dish, plate, words) : words.work(words.time(dish.work), dish.serves)}</span>
                    <ToolLine dish={dish} words={words} sign={!dish.photo} />
                    <i>{dish.score}</i>
                  </button>
                </li>
              )
            })}
          </ul>
        </section>
      ))}
    </PlanSheet>
  )
}
