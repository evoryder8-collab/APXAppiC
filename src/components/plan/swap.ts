import type { PhotoLayers } from '../../lib/cookbook/load.ts'

/** Changes the dinner on the plate. At rest the untouched photo lies there. Only while dinners change do its foods move: each is
 * the photo itself, seen through its own small stencil. The last one asked for wins, and nothing ever queues. */

const ARRIVE = 'cubic-bezier(.16,1,.3,1)', LEAVE = 'cubic-bezier(.5,0,.75,.2)'
/** Photos kept in memory. A decoded one takes about 4 MB. */
const KEPT = 10

type Food = { cut: HTMLCanvasElement; stencil: HTMLImageElement; box: PhotoLayers[string][number]['box']; way: [number, number] }
type Dinner = { photo: HTMLImageElement; foods: Food[]; ready: Promise<boolean> }

const isCalm = () => matchMedia('(prefers-reduced-motion: reduce)').matches

export function createSwap(plate: HTMLElement, layers: PhotoLayers, address: (file: string) => string) {
  const made = new Map<string, Dinner>()
  let on: string | null = null, wanted: string | null = null

  const image = (file: string) => Object.assign(new Image(), { src: address(file), alt: '', draggable: false })

  function cut({ cut, stencil, box }: Food, photo: HTMLImageElement) {
    const [left, top, right, bottom] = box.map((part) => part / 100 * photo.naturalWidth), brush = cut.getContext('2d')!
    cut.width = right - left
    cut.height = bottom - top
    brush.drawImage(stencil, 0, 0, cut.width, cut.height)
    brush.globalCompositeOperation = 'source-in'
    brush.drawImage(photo, left, top, right - left, bottom - top, 0, 0, cut.width, cut.height)
  }

  function get(name: string): Dinner {
    const before = made.get(name)
    if (before) { made.delete(name); made.set(name, before); return before } // the newest stands last
    const photo = image(`${name}.avif`)
    photo.className = 'plate-whole'
    const foods = isCalm() ? [] : (layers[name] ?? []).map(({ box }, index): Food => {
      const [left, top, right, bottom] = box, x = (left + right) / 2 - 50, y = (top + bottom) / 2 - 50, far = Math.hypot(x, y) || 1
      const cut = document.createElement('canvas')
      cut.className = 'plate-food'
      Object.assign(cut.style, { left: `${left}%`, top: `${top}%`, width: `${right - left}%`, height: `${bottom - top}%` })
      return { cut, stencil: image(`${name}-${index}.webp`), box, way: [x / far, y / far] }
    })
    for (const each of [...foods.map((food) => food.cut), photo]) { each.style.opacity = '0'; plate.append(each) }
    const ready = photo.decode().then(async () => {
      // Without its stencils a dinner still changes, it only fades.
      await Promise.all(foods.map(({ stencil }) => stencil.decode())).then(() => foods.forEach((food) => cut(food, photo)), () => { foods.forEach((food) => food.cut.remove()); foods.length = 0 })
      return true
    }, () => { if (made.get(name)?.photo === photo) forget(name); return false })
    made.set(name, { photo, foods, ready })
    for (const old of made.keys()) if (made.size > KEPT && old !== on && old !== wanted && old !== name) forget(old)
    return made.get(name)!
  }

  function forget(name: string) {
    const { photo, foods } = made.get(name)!
    for (const each of [photo, ...foods.map((food) => food.cut)]) each.remove()
    made.delete(name)
  }

  const animate = (each: HTMLElement, frames: Keyframe[], duration: number, delay: number, easing: string) => {
    each.getAnimations().forEach((old) => old.cancel())
    each.animate(frames, { duration, delay, easing, fill: 'both' })
  }
  const outside = ({ way: [x, y] }: Food) => `translate(${x * plate.clientWidth * .74}px, ${y * plate.clientWidth * .74}px) rotate(${x * 16}deg) scale(1.07)`

  function clear() {
    const old = on && made.get(on)
    on = null
    if (!old) return
    const seen = Number(getComputedStyle(old.photo).opacity) > .5
    if (isCalm()) return animate(old.photo, [{ opacity: getComputedStyle(old.photo).opacity }, { opacity: 0 }], 260, 0, 'ease')
    animate(old.photo, [{ opacity: getComputedStyle(old.photo).opacity }, { opacity: 0 }], old.foods.length ? 110 : 260, 40, 'linear')
    old.foods.forEach((food, index) => {
      const now = getComputedStyle(food.cut), from = seen ? { opacity: 1, transform: 'none' } : { opacity: now.opacity, transform: now.transform }
      animate(food.cut, [from, { opacity: from.opacity, offset: .55 }, { opacity: 0, transform: outside(food) }], 400, 20 + index * 22, LEAVE)
    })
  }

  return {
    /** Null leaves the place empty, for a dish without a photo. False when the photo could not be read. */
    async show(name: string | null): Promise<boolean> {
      wanted = name
      if (name === on) return true
      if (!name) { clear(); return true }
      const next = get(name)
      // On a slow connection the last dinner must not lie under the name of this one.
      const slow = window.setTimeout(() => { if (wanted === name) clear() }, 400), ready = await next.ready
      window.clearTimeout(slow)
      if (wanted !== name || on === name) return true
      if (!ready) { clear(); return false }
      const first = !on
      clear()
      on = name
      if (isCalm()) { plate.append(next.photo); animate(next.photo, [{ opacity: 0 }, { opacity: 1 }], 260, 0, 'ease'); return true }
      const start = first ? 0 : 200
      next.foods.forEach((food, index) => {
        plate.append(food.cut)
        animate(food.cut, [{ opacity: 0, transform: outside(food) }, { opacity: 1, offset: .22 }, { opacity: 1, transform: 'none' }], 680, start + index * 50, ARRIVE)
      })
      plate.append(next.photo)
      animate(next.photo, [{ opacity: 0 }, { opacity: 1 }], 240, next.foods.length ? start + 520 + next.foods.length * 50 : start, 'ease-out')
      return true
    },
    warm: (names: string[]) => names.forEach(get),
    /** Takes everything off, so that a second mount starts with an empty plate. */
    remove() {
      wanted = null
      for (const name of [...made.keys()]) forget(name)
    },
  }
}
