import type { CookbookDish, Stop } from '../../lib/cookbook/types'
import { ChevronRightIcon } from '../Icons'
import type { PlateKit } from './kit'
import { dishTitle } from './say'
import { SmallPlate, toolText } from './Tools'
import type { PlateWords } from './words'

/** Every dish of the kitchen at this stop, beside each other. The slider says how much cooking, and here the person says which dish. */
export function PlateRow({ kit, words, dishes, onPlate, stop, onPick, onAll }: {
  kit: PlateKit; words: PlateWords; dishes: CookbookDish[]; onPlate?: string; stop: Stop; onPick: (dish: CookbookDish) => void; onAll: () => void
}) {
  const others = dishes.filter(({ id }) => id !== onPlate).length, title = words.more(others, stop)
  return (
    <div className="dish-row">
      <div className="dish-row-top">
        {others > 0 && <h2>{title}</h2>}
        <button type="button" className="quiet-link" aria-haspopup="dialog" onClick={onAll}>{words.allDishes}<ChevronRightIcon className="link-arrow" /></button>
      </div>
      {others > 0 && (
        <div className="dish-row-photos" role="radiogroup" aria-label={title}>
          {dishes.map((dish) => {
            const isOn = dish.id === onPlate, lacks = dish.missing && toolText(dish, words)
            return (
              <label key={dish.id}>
                {/* One that is on the plate already can still be chosen, and that is no change for the browser. */}
                <input type="radio" name="dish-row" checked={isOn} onChange={() => onPick(dish)} onClick={() => isOn && onPick(dish)} />
                <SmallPlate dish={dish} /><b>{dishTitle(dish, kit.names)}</b><span>{words.time(dish.work)}</span>{lacks && <span className="sr-only">. {lacks}</span>}
              </label>
            )
          })}
        </div>
      )}
    </div>
  )
}
