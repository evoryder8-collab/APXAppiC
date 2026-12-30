import { useEffect, useMemo, useState } from 'react'
import { ADVANTAGE, filled, guideTopics, ownNumbers } from '../../lib/cookbook/guide'
import { loadAdvantage, loadGuide, type AdvantageTip, type GuideWords } from '../../lib/cookbook/load'
import { useLanguage } from '../../lib/i18n'
import { GUIDE_FRAME } from './guideWords'
import { PlanSheet } from './PlanSheet'
import { AdvantageSheet } from './SmallSheets'
import { useFacts } from './usePlan'
import { PLATE_WORDS } from './words'

const NO_FOODS = {}

/** The guide in this language, its fifteen tips, and the person's own numbers for the examples. */
export function useGuide() {
  const { language } = useLanguage(), known = useFacts(NO_FOODS)
  const [read, setRead] = useState<{ guide: GuideWords; tips: AdvantageTip[]; language: string } | null>(null), [failed, setFailed] = useState(false), [tries, setTries] = useState(0)
  useEffect(() => {
    let active = true
    setFailed(false)
    Promise.all([loadGuide(language), loadAdvantage(language)])
      .then(([guide, tips]) => { if (active) setRead({ guide, tips: Object.values(tips), language }) }, () => { if (active) setFailed(true) })
    return () => { active = false }
  }, [language, tries])
  const topics = useMemo(() => read ? guideTopics(read.guide) : [], [read]), values = useMemo(() => ownNumbers(known, language), [known, language])
  return { language, frame: GUIDE_FRAME[language], ready: read, topics, values, failed, again: () => setTries(tries + 1) }
}

/** One page of the guide on top of the screen that asked for it. */
export function GuideSheet({ topic, onClose }: { topic: string; onClose: () => void }) {
  const { language, frame, ready, topics, values, failed, again } = useGuide(), [tip, setTip] = useState<number | null>(null)
  const page = topics.find(({ id }) => id === topic), example = page && filled(page.example, values), words = PLATE_WORDS[language]
  if (ready && !page) return null // a page from a newer app
  return (
    <PlanSheet title={page?.title ?? frame.title} close={frame.close} onClose={onClose}>
      {!page ? <div className="verdict" role="status"><p>{failed ? frame.failed : ''}</p>{failed && <button type="button" onClick={again}>{words.again}</button>}</div> : (
        <>
          <p className="guide-text">{filled(page.text, values)}</p>
          {example && <div className="guide-example"><h3>{frame.example}</h3><p>{example}</p></div>}
          {topic === ADVANTAGE && (
            <>
              <h3>{frame.tips}</h3>
              <ul className="rows">{ready!.tips.map((each, index) => <li key={each.name}><button type="button" aria-haspopup="dialog" onClick={() => setTip(index)}><b>{each.name}</b><span>{each.hook}</span></button></li>)}</ul>
            </>
          )}
        </>
      )}
      {tip !== null && <AdvantageSheet words={words} tip={ready!.tips[tip]} onNext={() => setTip((tip + 1) % ready!.tips.length)} onClose={() => setTip(null)} />}
    </PlanSheet>
  )
}
