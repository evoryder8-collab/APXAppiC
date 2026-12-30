import { useEffect, useRef, useState, type CSSProperties } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { ChevronLeftIcon } from '../components/Icons'
import { GuidePage, TipRows, useGuide } from '../components/plan/GuideSheet'
import { planMark, savePlanMark } from '../components/plan/planMarks'
import { PlanStop } from '../components/plan/Room'
import { PLATE_WORDS } from '../components/plan/words'
import { ADVANTAGE, newTopics, searchGuide, type GuideTopic } from '../lib/cookbook/guide'
import { useStore } from '../store/AppStore'

const LIGHT = { '--a': '#b79bff', '--b': '#35d0ba' } as CSSProperties

/** What the app does by itself, to look up and to read: the whole list, or one page of it with `?topic=`. */
export function Guide() {
  const guide = useGuide(), { language, frame, ready, topics, failed, again } = guide, owner = useStore().data.profile?.user_id
  const [query, setQuery] = useState(''), [fresh, setFresh] = useState<ReadonlySet<string>>(new Set()), [params] = useSearchParams()
  const page = topics.find(({ id }) => id === params.get('topic')), heading = useRef<HTMLHeadingElement>(null)
  useEffect(() => {
    if (!owner || !topics.length) return
    // A dot stays while the person looks around, and is gone the next time.
    const added = newTopics(planMark('guide', owner), topics)
    setFresh((before) => new Set([...before, ...added]))
    savePlanMark('guide', owner, topics.map(({ id }) => id).join(' '))
  }, [owner, topics])
  useEffect(() => {
    document.documentElement.scrollTop = 0
    heading.current?.focus({ preventScroll: true })
  }, [page?.id, ready])

  if (!ready) return failed ? <PlanStop title={frame.failed}><button type="button" className="main-button" onClick={again}>{PLATE_WORDS[language].again}</button></PlanStop> : <PlanStop title={frame.title} />
  const rows = (pages: readonly GuideTopic[]) => (
    <ul className="rows guide-rows">
      {pages.map(({ id, title, text }) => (
        <li key={id}><Link to={`/guide?topic=${id}`}><b>{title}{fresh.has(id) && <i className="guide-new"><span className="sr-only">{frame.isNew}</span></i>}</b><span>{text}</span></Link></li>
      ))}
    </ul>
  )
  const found = searchGuide(query, topics, ready.tips), chapters = Object.entries(ready.guide.chapters).map(([id, title]) => ({ id, title, pages: topics.filter(({ chapter }) => chapter === id) })).filter(({ pages }) => pages.length)
  return (
    <div className={`plate-room flow-room guide ${page ? 'guide-one' : ''}`} data-no-translate lang={language} style={LIGHT}>
      <div className="plate-night" aria-hidden><div className="plate-light" /></div>
      {page ? (
        <>
          <Link to="/guide" className="guide-back"><ChevronLeftIcon className="round-icon" />{frame.title}</Link>
          <h1 ref={heading} tabIndex={-1}>{page.title}</h1>
          <GuidePage page={page} guide={guide} />
        </>
      ) : (
        <>
          <h1 ref={heading} tabIndex={-1}>{frame.title}</h1>
          <p className="lead">{frame.hint}</p>
          <input type="search" className="guide-search" value={query} placeholder={frame.search} aria-label={frame.search} autoComplete="off" onChange={(event) => setQuery(event.target.value)} />
          {query.trim() ? (
            <div role="region" aria-live="polite" aria-label={frame.search}>
              {rows(found.topics)}
              {found.tips.length > 0 && <><h2>{topics.find(({ id }) => id === ADVANTAGE)?.title}</h2><TipRows key={query} tips={found.tips} language={language} /></>}
              {!found.topics.length && !found.tips.length && <p className="lead">{frame.nothing}</p>}
            </div>
          ) : (
            <>
              <nav className="picks" aria-label={frame.chapters}>
                {chapters.map(({ id, title }) => <button key={id} type="button" onClick={() => { const place = document.getElementById(`guide-${id}`); place?.scrollIntoView({ behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' }); place?.focus({ preventScroll: true }) }}>{title}</button>)}
              </nav>
              {chapters.map(({ id, title, pages }) => <section key={id}><h2 id={`guide-${id}`} tabIndex={-1}>{title}</h2>{rows(pages)}</section>)}
            </>
          )}
        </>
      )}
    </div>
  )
}
