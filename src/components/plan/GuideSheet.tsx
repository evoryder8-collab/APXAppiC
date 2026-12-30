import { useEffect, useMemo, useState } from 'react'
import { ADVANTAGE, filled, guideTopics, ownNumbers, type GuideTopic } from '../../lib/cookbook/guide'
import { loadAdvantage, loadGuide, type AdvantageTip, type GuideWords } from '../../lib/cookbook/load'
import { useLanguage } from '../../lib/i18n'
import type { IntroLanguage } from '../../lib/introLanguage'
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

type OpenGuide = ReturnType<typeof useGuide>

/** What a page says, its example set apart, and on the page about the advantage the fifteen tips. */
export function GuidePage({ page, guide: { language, frame, ready, values } }: { page: GuideTopic; guide: OpenGuide }) {
  const example = filled(page.example, values)
  return (
    <>
      <p className="guide-text">{filled(page.text, values)}</p>
      {example && <div className="guide-example"><h3>{frame.example}</h3><p>{example}</p></div>}
      {page.id === ADVANTAGE && <><h3 className="guide-tips">{frame.tips}</h3><TipRows tips={ready!.tips} language={language} /></>}
    </>
  )
}

/** The tips by name. Each opens, and from there the next one. */
export function TipRows({ tips, language }: { tips: readonly AdvantageTip[]; language: IntroLanguage }) {
  const [tip, setTip] = useState<number | null>(null)
  return (
    <>
      <ul className="rows">{tips.map((each, index) => <li key={each.name}><button type="button" aria-haspopup="dialog" onClick={() => setTip(index)}><b>{each.name}</b><span>{each.hook}</span></button></li>)}</ul>
      {tip !== null && <AdvantageSheet words={PLATE_WORDS[language]} tip={tips[tip]} onNext={tips.length > 1 ? () => setTip((tip + 1) % tips.length) : undefined} onClose={() => setTip(null)} />}
    </>
  )
}

/** One page of the guide on top of the screen that asked for it. */
export function GuideSheet({ topic, onClose }: { topic: string; onClose: () => void }) {
  const guide = useGuide(), { language, frame, ready, topics, failed, again } = guide, page = topics.find(({ id }) => id === topic)
  if (ready && !page) return null // a page from a newer app
  return (
    <PlanSheet title={page?.title ?? frame.title} close={frame.close} onClose={onClose}>
      {page ? <GuidePage page={page} guide={guide} />
        : <div className="verdict" role="status"><p>{failed ? frame.failed : ''}</p>{failed && <button type="button" onClick={again}>{PLATE_WORDS[language].again}</button>}</div>}
    </PlanSheet>
  )
}
