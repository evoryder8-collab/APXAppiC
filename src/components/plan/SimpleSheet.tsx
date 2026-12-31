import { useState } from 'react'
import type { SimpleParts } from '../../lib/cookbook/day'
import type { Stop } from '../../lib/cookbook/types'
import type { PlateKit } from './kit'
import { PlanSheet } from './PlanSheet'
import { PREP_WORDS } from './prepWords'
import { ReasonLine } from './ReasonLine'
import { capital, partName } from './say'
import { PURE, type Parts } from './simpleParts'
import type { SimplePlateWords } from './simpleWords'
import { SmallPlate } from './Tools'

const ROWS = [['protein', 'proteins'], ['side', 'sides'], ['green', 'greens']] as const

/** "Your simple plate": a protein, a side and a green, picked once for every kitchen. Each photo is the whole plate this tap makes. */
export function SimpleSheet({ kit, words, close, can, now, kitchen, stop, onUse, onReason, onClose }: {
  kit: PlateKit; words: SimplePlateWords; close: string; can: SimpleParts; now: Parts; kitchen: string; stop: Stop; onUse: (parts: Parts) => void; onReason: (topic: string) => void; onClose: () => void
}) {
  const [parts, setParts] = useState(now)
  return (
    <PlanSheet title={words.yours} close={close} onClose={onClose} footer={<button type="button" className="main-button" onClick={() => onUse(parts)}>{words.use}</button>}>
      <p className="simple-lead">{words.lead}</p>
      {ROWS.map(([row, all]) => (
        <section key={row} className="simple-row" role="group" aria-label={words.rows[row]}>
          <h3 aria-hidden>{words.rows[row]}</h3>
          <div>{can[all].map((part) => {
            const { protein, side, green, isPlain }: Parts = { ...parts, [row]: part }
            return (
              <button key={part} type="button" aria-pressed={parts[row] === part} onClick={() => setParts({ protein, side, green, isPlain })}>
                <SmallPlate dish={{ photo: `simple-${protein}-${side}-${green}` }} />{capital(partName(part, stop, kit.names), kit.language)}
              </button>
            )
          })}</div>
        </section>
      ))}
      {kitchen !== PURE && <button type="button" className="simple-plain" aria-pressed={parts.isPlain} onClick={() => setParts({ ...parts, isPlain: !parts.isPlain })}>
        {capital(kit.names.simple!.styles.plain, kit.language)}<i aria-hidden><svg viewBox="0 0 16 16"><path d="m2.6 8.6 3.6 3.6 7.2-8" /></svg></i>
      </button>}
      <p className="simple-weighed"><b>{words.weighed}</b> {words.weighedText}</p>
      <ReasonLine topic="simple_plate" text={PREP_WORDS[kit.language].how} onOpen={onReason} />
    </PlanSheet>
  )
}
