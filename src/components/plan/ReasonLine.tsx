import { ChevronRightIcon } from '../Icons'

/** One sentence that says why something is as it is. With `onOpen` a tap opens its page in the guide. */
export function ReasonLine({ topic, text, onOpen }: { topic: string; text: string; onOpen?: (topic: string) => void }) {
  if (!onOpen) return <p className="reason">{text}</p>
  return <button type="button" className="reason" onClick={() => onOpen(topic)}>{text}<ChevronRightIcon className="reason-more" /></button>
}
