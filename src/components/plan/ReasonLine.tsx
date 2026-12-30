import type { CookbookWords } from '../../lib/cookbook/types'
import { ChevronRightIcon } from '../Icons'

/** One sentence that says why something is as it is. With `onOpen` a tap opens its page in the guide. */
export function ReasonLine({ topic, text, onOpen }: { topic: string; text: string; onOpen?: (topic: string) => void }) {
  if (!onOpen) return <p className="reason">{text}</p>
  return <button type="button" className="reason" onClick={() => onOpen(topic)}>{text}<ChevronRightIcon className="reason-more" /></button>
}

/** Who must not eat what is on the plate now, although nobody asked them. Always in sight, never behind a tap. */
export function Cautions({ keys, names }: { keys: readonly string[]; names: CookbookWords & { cautions?: Record<string, string> } }) {
  return <>{keys.flatMap((key) => names.cautions?.[key] ?? []).map((text) => <p key={text} className="reason">{text}</p>)}</>
}
