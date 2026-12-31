import { useEffect, useState } from 'react'
import type { AdvantageTip } from '../../lib/cookbook/load'
import { ticked } from '../../lib/cookbook/mergePlan'
import { APPLIANCES, type Appliance, type Mood } from '../../lib/cookbook/types'
import { PlanSheet } from './PlanSheet'
import { ToolTiles } from './Tools'
import { useLeaving } from './useLeaving'
import type { PlateWords } from './words'

/** One question, at most six answers. The answers that fit come from the engine, which takes a moment, so the sheet opens first. */
export function MoodSheet({ words, plain, findMoods, onPick, onPlain, onClose }: {
  words: PlateWords; /** "Something plain" */ plain: string; findMoods: () => Mood[]; onPick: (mood: Mood | undefined) => void; onPlain: () => void; onClose: () => void
}) {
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
        {moods && <button type="button" onClick={onPlain}>{plain}</button>}
      </div>
    </PlanSheet>
  )
}

/** The answer counts when the sheet leaves the screen, so a tool ticked off by mistake and on again changes no week. */
export function EquipmentSheet({ words, has, onChange, onClose }: { words: PlateWords; has: Appliance[]; onChange: (has: Appliance[], isClosing?: boolean) => void; onClose: () => void }) {
  const [opened] = useState(has), [now, setNow] = useState(has), isSame = now.length === opened.length && now.every((each) => opened.includes(each))
  useLeaving((isClosing) => { if (!isSame) onChange(ticked(APPLIANCES, opened, now, has), isClosing) })
  return (
    <PlanSheet title={words.equipmentTitle} close={words.close} onClose={onClose}>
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
