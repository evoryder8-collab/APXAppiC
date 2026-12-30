import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { AnimatePresence, motion } from 'framer-motion'
import { photoAddress } from '../../lib/cookbook/load'
import { ChevronRightIcon } from '../Icons'
import { createSwap } from './swap'
import { ToolSign } from './Tools'

export type PlateLine = { key: string; name: string; amount: string }

/** The dinner. A dish without a photo says in large letters what is on it, because drawn food would be a promise nobody keeps. */
export function PlatePhoto({ dish, photo, title, lacks, small, lines, near, stop = 0 }: {
  dish: string; photo?: string; title: string; lines: PlateLine[]
  /** The tool this dish needs and the person does not have, in words. It puts the yellow sign on the photo. */
  lacks?: string | null
  /** The small plate: the line under the name, and what a tap on it does. */
  small?: { facts: string; back: string }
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
  // On a phone the kitchens lie below the plate. Once it has scrolled away a small one stays on top, so a tap on a kitchen still shows its dinner.
  const plate = useRef<HTMLDivElement>(null), [isGone, setGone] = useState(false)
  useEffect(() => {
    const watch = new IntersectionObserver(([{ isIntersecting, boundingClientRect }]) => setGone(!isIntersecting && boundingClientRect.top < 0), { rootMargin: '-72px 0px 0px' })
    watch.observe(plate.current!)
    return () => watch.disconnect()
  }, [])
  const goUp = () => window.scrollTo({ top: 0, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' })
  const soon = near.join()
  useEffect(() => {
    const timer = window.setTimeout(() => swap.current?.warm(soon ? soon.split(',') : []), 900)
    return () => window.clearTimeout(timer)
  }, [soon])
  return (<>
    <div ref={plate} className="plate" data-photo={shows ? '' : undefined} role="img" aria-label={lacks ? `${title}. ${lacks}` : title}>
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
      {lacks && shows && <ToolSign />}
    </div>
    <AnimatePresence>
      {isGone && small && (
        <motion.button type="button" className="plate-small" onClick={goUp} initial={{ opacity: 0, y: -14 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -14 }} transition={{ duration: .28, ease: [.2, .8, .2, 1] }}>
          <i>
            <img src={photoAddress('plate.webp')} alt="" />
            {shows && <motion.img key={photo} src={photoAddress(`${photo}.avif`)} alt="" initial={{ opacity: 0 }} animate={{ opacity: 1 }} transition={{ duration: .3 }} />}
            {lacks && <ToolSign />}
          </i>
          <span><strong>{title}</strong><small>{lacks ?? small.facts}</small></span>
          <ChevronRightIcon className="link-arrow" /><span className="sr-only">. {small.back}</span>
        </motion.button>
      )}
    </AnimatePresence>
  </>)
}
