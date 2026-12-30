import { useEffect, useRef } from 'react'

/** Saves what is only on the screen so far when its page goes, by the browser's way back as well as by closing the tab.
 * `isClosing` says that nothing can be waited for any more. */
export function useLeaving(save: (isClosing?: boolean) => void) {
  const latest = useRef(save)
  latest.current = save
  useEffect(() => {
    const close = () => latest.current(true)
    window.addEventListener('pagehide', close)
    return () => { window.removeEventListener('pagehide', close); latest.current() }
  }, [])
  return latest
}
