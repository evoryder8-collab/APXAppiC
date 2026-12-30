/** Changes the dinner on the plate. Only whole photos are ever seen: the new one comes in over the old one through one wide soft edge
 * (.plate-change in plate.css). Both show the same plate in the same place, so the plate stands still and only the food changes.
 * The last one asked for wins, and nothing ever queues. */

const isCalm = () => matchMedia('(prefers-reduced-motion: reduce)').matches

export function createSwap(place: HTMLElement, address: (file: string) => string) {
  let now: HTMLElement | null = null, on: string | null = null, wanted: string | null = null

  const image = (name: string) => Object.assign(new Image(), { className: 'plate-whole', src: address(`${name}.avif`), alt: '', draggable: false })

  /** A change that still runs is itself the old picture of the next one, so a quick hand on the slider sees no jump. */
  function change(next: HTMLImageElement | null, back = false) {
    const old = now, box = now = document.createElement('div'), hasEdge = !!old?.hasChildNodes() && !!next && !isCalm()
    const move = (each: HTMLElement, comes: boolean) => {
      if (!hasEdge) return each.animate({ opacity: comes ? [0, 1] : [1, 0] }, { duration: 260, easing: 'ease', fill: 'forwards' })
      each.dataset.side = comes === back ? 'right' : 'left'
      const way = back ? ['0 0', '100% 0'] : ['100% 0', '0 0']
      return each.animate({ maskPosition: way, webkitMaskPosition: way }, { duration: 450, easing: 'cubic-bezier(.3, .2, .6, .9)', fill: 'forwards' })
    }
    box.className = 'plate-change'
    if (old) box.append(old)
    if (next) box.append(next)
    place.replaceChildren(box)
    const moves = [old && move(old, false), next && move(next, true)]
    void Promise.all(moves.map((each) => each?.finished)).then(() => {
      old?.remove()
      delete next?.dataset.side
    })
  }

  function clear() {
    if (on) change(null)
    on = null
  }

  return {
    /** Null leaves the place empty, for a dish without a photo. False when the photo could not be read. `back`: the edge travels to the left. */
    async show(name: string | null, back?: boolean): Promise<boolean> {
      wanted = name
      if (name === on) return true
      if (!name) { clear(); return true }
      const next = image(name)
      // On a slow connection the last dinner must not lie under the name of this one.
      const slow = window.setTimeout(() => { if (wanted === name) clear() }, 400), ready = await next.decode().then(() => true, () => false)
      window.clearTimeout(slow)
      if (wanted !== name || on === name) return true
      if (!ready) { clear(); return false }
      on = name
      change(next, back)
      return true
    },
    /** Reads photos ahead, so that the next step of the slider does not wait for them. */
    warm: (names: string[]) => names.forEach((name) => { void image(name).decode().catch(() => {}) }),
    /** Takes everything off, so that a second mount starts with an empty plate. */
    remove() {
      now = on = wanted = null
      place.replaceChildren()
    },
  }
}
