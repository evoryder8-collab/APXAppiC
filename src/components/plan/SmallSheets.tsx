import { useEffect, useState } from 'react'
import type { AdvantageTip } from '../../lib/cookbook/load'
import type { Appliance, Mood } from '../../lib/cookbook/types'
import { PlanSheet } from './PlanSheet'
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

export function EquipmentSheet({ words, has, onChange, onClose }: { words: PlateWords; has: Appliance[]; onChange: (has: Appliance[]) => void; onClose: () => void }) {
  return (
    <PlanSheet title={words.equipmentTitle} close={words.close} onClose={onClose}>
      <div className="choice wrap" role="group" aria-label={words.equipmentTitle}>
        {(Object.entries(words.appliances) as [Appliance, string][]).map(([each, name]) => (
          <button key={each} type="button" aria-pressed={has.includes(each)} onClick={() => onChange(has.includes(each) ? has.filter((one) => one !== each) : [...has, each])}>{name}</button>
        ))}
      </div>
      <p className="hint">{words.equipmentText}</p>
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
