import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { AnimatePresence, motion } from 'framer-motion'
import { photoAddress } from '../../lib/cookbook/load'
import { createSwap } from './swap'

export type PlateLine = { key: string; name: string; amount: string }

/** The dinner. A dish without a photo says in large letters what is on it, because drawn food would be a promise nobody keeps. */
export function PlatePhoto({ dish, photo, title, lines, near, stop = 0 }: {
  dish: string; photo?: string; title: string; lines: PlateLine[]
  /** Photos one step of the slider away. */
  near: string[]
  /** Where the slider stands. The new dinner comes in the way it moved. */
  stop?: number
}) {
  const place = useRef<HTMLDivElement>(null), swap = useRef<ReturnType<typeof createSwap> | null>(null)
  useLayoutEffect(() => {
    const made = createSwap(place.current!, photoAddress)
    swap.current = made
    return () => made.remove()
  }, [])
  const [broken, setBroken] = useState<string>(), shows = photo && photo !== broken
  const last = useRef(stop)
  useEffect(() => {
    void swap.current?.show(photo ?? null, stop < last.current).then((ok) => { if (!ok) setBroken(photo) })
    last.current = stop
  }, [photo, stop])
  const soon = near.join()
  useEffect(() => {
    const timer = window.setTimeout(() => swap.current?.warm(soon ? soon.split(',') : []), 900)
    return () => window.clearTimeout(timer)
  }, [soon])
  return (
    <div className="plate" data-photo={shows ? '' : undefined} role="img" aria-label={title}>
      <img className="plate-whole plate-empty" src={photoAddress('plate.webp')} alt="" draggable={false} />
      <div ref={place} className="plate-place" />
      <AnimatePresence>
        {!shows && (
          <motion.ul key={dish} className="plate-lines" aria-hidden exit={{ opacity: 0, transition: { duration: .16 } }}>
            {lines.map(({ key, name, amount }, index) => (
              <motion.li key={key} initial={{ opacity: 0, y: 22 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: .62, delay: .16 + index * .05, ease: [.16, 1, .3, 1] }}>
                <span>{name}</span><b>{amount}</b>
              </motion.li>
            ))}
          </motion.ul>
        )}
      </AnimatePresence>
    </div>
  )
}
