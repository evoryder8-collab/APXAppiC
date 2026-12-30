import { useEffect, useState } from 'react'
import type { AdvantageTip } from '../../lib/cookbook/load'
import type { Appliance, Mood } from '../../lib/cookbook/types'
import { PlanSheet } from './PlanSheet'
import { ToolTiles } from './Tools'
import type { PlateWords } from './words'

/** One question, at most five answers. The answers that fit come from the engine, which takes a moment, so the sheet opens first. */
export function MoodSheet({ words, findMoods, onPick, onClose }: { words: PlateWords; findMoods: () => Mood[]; onPick: (mood: Mood | undefined) => void; onClose: () => void }) {
  const [moods, setMoods] = useState<Mood[] | null>(null)
  useEffect(() => {
    const timer = window.setTimeout(() => setMoods(findMoods()), 60)
    return () => window.clearTimeout(timer)
  }, []) // eslint-disable-line react-hooks/exhaustive-deps
  return (
    <PlanSheet title={words.feel} kicker={words.recommend} close={words.close} onClose={onClose}>
      <div className="moods" aria-busy={!moods}>
        <button type="button" onClick={() => onPick(undefined)}>{words.moods.any}</button>
        {moods?.map((mood) => <button key={mood} type="button" onClick={() => onPick(mood)}>{words.moods[mood]}</button>)}
      </div>
    </PlanSheet>
  )
}

/** The answer counts when the sheet closes, so a tool ticked off by mistake and on again changes no week. */
export function EquipmentSheet({ words, has, onChange, onClose }: { words: PlateWords; has: Appliance[]; onChange: (has: Appliance[]) => void; onClose: () => void }) {
  const [now, setNow] = useState(has), isSame = now.length === has.length && now.every((each) => has.includes(each))
  return (
    <PlanSheet title={words.equipmentTitle} close={words.close} onClose={() => { if (!isSame) onChange(now); onClose() }}>
      <p className="hint">{words.equipmentText}</p>
      <ToolTiles words={words} has={now} onChange={setNow} />
    </PlanSheet>
  )
}

export function AdvantageSheet({ words, tip, onNext, onClose }: { words: PlateWords; tip: AdvantageTip; onNext?: () => void; onClose: () => void }) {
  const parts = [[words.how, tip.do], [words.get, tip.get], [words.stronger, tip.more], [words.careful, tip.careful]] as const
  return (
    <PlanSheet title={tip.name} kicker={words.advantage} close={words.close} onClose={onClose}
      footer={onNext && <button type="button" className="main-button quiet" onClick={onNext}>{words.another}</button>}>
      <p className="advantage-text">{tip.text}</p>
      {parts.map(([head, text]) => text && <div key={head} className="advantage-part"><h3>{head}</h3><p>{text}</p></div>)}
    </PlanSheet>
  )
}
