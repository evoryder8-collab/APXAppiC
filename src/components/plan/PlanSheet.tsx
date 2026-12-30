import { useEffect, useId, useLayoutEffect, useRef, type ReactNode } from 'react'
import { ChevronLeftIcon } from '../Icons'

/** A sheet from below on a phone, a card in the middle on a desk. Several may lie on each other, and Escape closes the top one. */
export function PlanSheet({ title, kicker, close, back, onClose, children, footer }: {
  title: string; kicker?: string; close: string; back?: string; onClose: () => void; children: ReactNode; footer?: ReactNode
}) {
  const sheet = useRef<HTMLDialogElement>(null), id = useId()
  useLayoutEffect(() => {
    const dialog = sheet.current!
    dialog.showModal()
    dialog.querySelector('h2')!.focus() // a screen reader starts with what this is, not with the way out
    // Closed before it leaves the page, the browser gives the focus back to the button that opened it.
    return () => dialog.close()
  }, [])
  useEffect(() => { sheet.current!.scrollTop = 0 }, [title])
  const leave = () => sheet.current?.close()
  return (
    <dialog ref={sheet} className="plan-sheet" aria-labelledby={id}
      // The browser tells it late: when React mounts twice in development, the sheet is open again by then.
      onClose={(event) => { if (event.target === sheet.current && !sheet.current.open) window.setTimeout(onClose, 260) }}
      onClick={(event) => { if (event.target === sheet.current) leave() }}>
      <div className="sheet-inside">
        <div className="sheet-top">
          <button type="button" className="sheet-back" onClick={leave} aria-label={back ? undefined : close}><ChevronLeftIcon className="sheet-arrow" />{back}</button>
          {!back && kicker && <p className="kicker">{kicker}</p>}
        </div>
        {back && kicker && <p className="kicker">{kicker}</p>}
        <h2 id={id} tabIndex={-1}>{title}</h2>
        {children}
      </div>
      {footer && <div className="sheet-ends">{footer}</div>}
    </dialog>
  )
}
