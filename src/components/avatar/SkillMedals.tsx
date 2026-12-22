import { questInput, questChoices, type weeklyQuest, type QuestAttempt, type QuestResult } from '../../lib/quests'
import { MOVEMENT_BY_ID } from '../../data/movements'
import { testReps } from '../../lib/rankTest'
import { QuestTrail } from './QuestTrail'
import { useEffect, useId, useRef, useState, type ReactNode } from 'react'
import { ChallengeDemo, challengePose } from '../workout/GuidedMotion'
import { motion, useReducedMotion } from 'framer-motion'
import { translateInterfaceText, useLanguage } from '../../lib/i18n'
import {
  formatCopy,
  medalGoal,
  MEDAL_DRILLS,
  MEDAL_LEVEL_NAMES,
  MEDAL_NAMES,
  MEDAL_TOTAL,
  medalsEarned,
  nextMedal,
  nextMedalStep,
  type MedalAward,
  type MedalLevel,
  type MedalStanding,
  type NextMedal,
} from '../../lib/skillMedals'

/* Three metals that stay apart on the dark card, the iPhone's: copper-red bronze, cool blue-white silver, yellow gold. */
const METALS: Record<MedalLevel, { light: string; mid: string; deep: string }> = {
  1: { light: '255,189,140', mid: '204,107,51', deep: '107,43,18' },
  2: { light: '247,252,255', mid: '179,196,224', deep: '84,99,128' },
  3: { light: '255,245,158', mid: '255,196,31', deep: '168,107,0' },
}

const rgb = (channels: string, alpha = 1) => `rgba(${channels},${alpha})`

const tiers = [1, 2, 3] as const
export function MedalDisc({ level, size = 28, movementId }: { level: MedalLevel; size?: number; movementId?: string }) {
  const metal = METALS[level]
  const star = `medal-star-${useId().replace(/:/g, '')}`
  return (
    <span
      aria-hidden
      className="relative inline-grid shrink-0 place-items-center overflow-hidden rounded-full"
      style={{
        width: size, height: size,
        background: 'conic-gradient(' + [metal.mid, metal.deep, metal.light, '255,255,255', metal.mid, metal.deep, metal.mid, '255,255,255', metal.light, metal.mid].map(color => rgb(color)).join() + ')',
        boxShadow: '0 2px ' + size * 0.19 + 'px ' + rgb(metal.mid, 0.34),
      }}
    >
      <span className="absolute rounded-full" style={{ inset: '4%', boxShadow: 'inset 0 0 0 ' + size * 0.015 + 'px #0009' }} />
      <span className="absolute rounded-full" style={{ inset: '11.5%', background: 'linear-gradient(135deg,' + rgb(metal.mid, 0.46) + ', transparent,' + rgb(metal.mid, 0.18) + '),#100e20' }} />
      {size >= 60 && <span className="absolute rounded-full" style={{ inset: '14%', background: 'repeating-conic-gradient(' + rgb(metal.light, 0.85) + ' 0 1deg, transparent 1deg 8deg)', mask: 'radial-gradient(closest-side, transparent 92%, black 93%)' }} />}
      {movementId ? (
        <span className="absolute" style={{
          inset: '21%', background: 'linear-gradient(white,' + rgb(metal.light) + ',' + rgb(metal.mid) + ')',
          mask: 'url("' + challengePose(movementId) + '") center / contain no-repeat',
        }} />
      ) : (
        <svg viewBox="0 0 24 24" className="absolute" style={{ width: size * 0.4, height: size * 0.4, filter: `drop-shadow(0 ${size * 0.02}px ${size * 0.03}px ${rgb(metal.deep, 0.8)})` }}>
          <defs>
            <linearGradient id={star} x1="0" y1="0" x2="0" y2="1">
              <stop offset="0" stopColor={rgb(metal.light)} />
              <stop offset="1" stopColor={rgb(metal.mid)} />
            </linearGradient>
          </defs>
          <path fill={`url(#${star})`} d="M12 2.2l2.9 6.1 6.6.8-4.9 4.6 1.3 6.6L12 17.1l-5.9 3.2 1.3-6.6-4.9-4.6 6.6-.8z" />
        </svg>
      )}
    </span>
  )
}

/** Dark frosted glass lit from behind by the metal it holds, as the iPhone's MedalGlass. */
export function MedalGlass({ level, className = '', children }: { level: MedalLevel; className?: string; children: ReactNode }) {
  const glow = METALS[level].mid
  return (
    <div
      className={`relative overflow-clip rounded-3xl text-white backdrop-blur-xl ${className}`}
      style={{
        background: 'linear-gradient(135deg, rgba(9,8,22,0.92), rgba(22,11,41,0.88))',
        boxShadow: `0 26px 70px -32px ${rgb(glow, 0.7)}`,
      }}
    >
      <div className="pointer-events-none absolute -top-28 -right-20 h-60 w-60 rounded-full blur-3xl" style={{ background: rgb(glow, 0.34) }} />
      <div className="pointer-events-none absolute -bottom-28 -left-24 h-56 w-56 rounded-full bg-violet-500/30 blur-3xl" />
      <div className="relative">{children}</div>
    </div>
  )
}

function MedalMeter({ next }: { next: NextMedal }) {
  const reduceMotion = useReducedMotion()
  if (next.missing == null) return null
  const needed = medalGoal(next.drill, next.level)
  const metal = METALS[next.level]
  return (
    <span aria-hidden className="block h-[7px] overflow-hidden rounded-full bg-white/15">
      <motion.span className="block h-full origin-left rounded-full"
        initial={reduceMotion ? false : { scaleX: 0 }} animate={{ scaleX: 1 }} transition={{ duration: 0.55 }}
        style={{
          width: (needed - next.missing) / needed * 100 + '%',
          background: 'linear-gradient(90deg,' + rgb(metal.mid) + ',' + rgb(metal.light) + ')',
        }}
      />
    </span>
  )
}

type SaveQuest = (input: QuestAttempt) => Promise<QuestResult>

export function SkillMedalsCard({ standings: history, week, saveQuest }: {
  standings: MedalStanding[]; week: ReturnType<typeof weeklyQuest>; saveQuest?: SaveQuest
}) {
  const { language } = useLanguage()
  const t = (value: string): string => translateInterfaceText(value, language)
  const [selectedChapter, setChapter] = useState(2)
  const unlocked = history.length > MEDAL_DRILLS.length
  const [openChapter, setOpenChapter] = useState<number>()
  const [saving, setSaving] = useState(false)
  const [swap, setSwap] = useState(0)
  const chapter = openChapter ?? (unlocked ? selectedChapter : 1)
  const standings = chapter === 1 ? history.slice(0, MEDAL_DRILLS.length) : history.slice(MEDAL_DRILLS.length)
  const earned = medalsEarned(standings)
  const options = questChoices(standings, week.current)
  const featured = options[swap % (options.length || 1)]
  const next = featured && nextMedal([featured])
  const metal = next?.level ?? (featured ? 1 : 3)
  const reduced = useReducedMotion()
  const dialog = useRef<HTMLDialogElement>(null)
  const [selected, setSelected] = useState<string>()
  const item = standings.find(row => row.drill.movementId === selected)
  const heading = useRef<HTMLHeadingElement>(null)
  function open(id?: string) {
    setOpenChapter(chapter)
    setSelected(id)
    if (!dialog.current?.open) dialog.current?.showModal()
    requestAnimationFrame(() => {
      if (dialog.current) dialog.current.scrollTop = 0
      heading.current?.focus({ preventScroll: true })
    })
  }

  return (
    <MedalGlass level={metal} className="p-5 sm:p-6">
      <div data-no-translate className="flex flex-col gap-5">
        <h2 className="font-display text-[27px] font-bold">{t('Quest board')}</h2>
        <QuestTrail count={week.current.size} names={week.currentNames} />
        {week.trophies.length > 0 && <details className="rounded-2xl bg-amber-300/10 px-4">
          <summary className="cursor-pointer py-3 font-bold text-amber-200">{t('Weekly trophies')} · {week.trophies.length}</summary>
          <ul className="grid max-h-72 gap-3 overflow-auto pb-4">
            {week.trophies.map(win => <li key={win.date} className="grid gap-1">
              <strong className="text-amber-200">✦ {new Intl.DateTimeFormat(language, {dateStyle:'medium',timeZone:'UTC',calendar:'gregory'}).format(new Date(win.date))}</strong>
              <span>{win.names.map(t).join(' · ')}</span>
            </li>)}
          </ul>
        </details>}
        <div aria-hidden className="h-px bg-white/20" />
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h3 className="font-display text-xl font-bold">{t('Medals')}</h3>
          <p className="rounded-full bg-white/10 px-3 py-1.5 font-mono text-sm font-bold">{formatCopy(t('%d of %d'), medalsEarned(history), history.length * tiers.length).replaceAll(' ', '\u00A0')}</p>
        </div>
        {unlocked && <div className="flex gap-1 rounded-[18px] bg-white/10 p-1">
          {[1, 2].map(number => <button key={number} type="button" aria-pressed={chapter === number}
            className="min-h-11 flex-1 rounded-[14px] text-[15px] font-bold aria-pressed:bg-violet-200 aria-pressed:text-slate-950"
            onClick={() => {setSwap(0); setChapter(number)}}>
            {number === 1 ? <><span aria-hidden>✓ </span>{t('Chapter 1')}</> : t('Chapter 2')}
            <span className="block font-mono text-[13px]">{medalsEarned(number === 1 ? history.slice(0, MEDAL_DRILLS.length) : history.slice(MEDAL_DRILLS.length))} / {MEDAL_TOTAL}</span>
          </button>)}
        </div>}
        <div className="rounded-[24px] bg-gradient-to-tr from-indigo-500/35 to-white/5 px-4 pb-5 pt-1">
          <div className="mb-2 flex min-h-11 items-center justify-between gap-2 font-bold">
            <span>{t(earned === MEDAL_TOTAL ? 'Every medal earned.' : 'Next medal')}</span>
            {options.length > 1 && <button type="button" className="min-h-11 text-teal-200" onClick={() => setSwap((swap+1) % options.length)}>
              <span aria-hidden>⇄ </span>{t('Swap')}
            </button>}
          </div>
          {featured ? <motion.button type="button" key={featured.drill.movementId} onClick={() => open(featured.drill.movementId)}
            initial={reduced ? false : {opacity:0,scale:0.95}} animate={{opacity:1,scale:1}}
            className="flex w-full flex-wrap items-center justify-center gap-4 text-left">
            <span className="relative grid size-24 place-items-center rounded-full bg-[radial-gradient(circle,#fff,#73f3d7_58%,#786cff)]">
              <img className="absolute h-28 w-24 object-contain" alt="" src={challengePose(featured.drill.movementId)} />
              <span className="absolute -right-1 -bottom-2"><MedalDisc level={metal} size={36}/></span>
            </span>
            <span className="grid min-w-28 flex-1 gap-2">
              <span className="font-display text-xl font-bold leading-tight">{t(featured.drill.name)}</span>
              <span className="font-bold" style={{color:rgb(METALS[metal].light)}}>{t(MEDAL_LEVEL_NAMES[metal])} · {requirement(featured,metal,t)}</span>
              {next && <MedalMeter next={next}/>}
              <span className="w-fit rounded-full bg-teal-200 px-3 py-2 text-[15px] font-bold text-slate-950">▶ {t('View quest')}</span>
            </span>
          </motion.button> : <div className="grid justify-center"><MedalDisc level={3} size={96}/></div>}
        </div>
        {earned > 0 && <div className="grid grid-cols-3 gap-2">
          {tiers.map(tier => (
            <div key={tier} className="grid justify-items-center gap-0.5 rounded-2xl py-2.5" style={{ background: rgb(METALS[tier].mid, 0.11) }}>
              <span className="flex items-center gap-1.5 font-display text-xl font-bold">
                <MedalDisc level={tier} size={22} />{standings.filter(row => row.earnedOn[tier - 1]).length}
              </span>
              <span className="text-sm font-bold" style={{ color: rgb(METALS[tier].light) }}>{t(MEDAL_LEVEL_NAMES[tier])}</span>
            </div>
          ))}
        </div>}
        <button type="button" onClick={() => open()} className="flex min-h-12 w-full items-center justify-center gap-2 rounded-full bg-gradient-to-r from-white to-violet-200 px-5 font-bold text-slate-950 hover:to-white">
          {t('View all medals')}<span aria-hidden className="text-xl">↗</span>
        </button>
        {!unlocked && <p className="flex items-center justify-center gap-2 text-sm font-semibold text-white/80">
          <svg aria-hidden className="size-4 shrink-0" viewBox="0 0 20 20" fill="none" stroke="currentColor" strokeWidth="2">
            <rect x="4" y="8" width="12" height="10" rx="2" /><path d="M6 8V6a4 4 0 1 1 8 0v2" />
          </svg>{t('Earn all 87 medals to unlock Chapter 2.')}
        </p>}
        <dialog onCancel={event => { if (saving) event.preventDefault() }} onClose={() => { setSelected(undefined); setOpenChapter(undefined) }} ref={dialog} aria-label={t('Medals')} className="fixed m-auto max-h-[90dvh] w-[min(95vw,30rem)] overscroll-contain rounded-[28px] bg-[#0e0c1d] text-white backdrop:bg-black/55 backdrop:backdrop-blur-sm">
          <div className="sticky top-0 z-10 flex items-center gap-2 bg-[#0e0c1d]/95 p-3 backdrop-blur">
            {item && <button type="button" disabled={saving} aria-label={t('Back')} className="size-11 rounded-full bg-white/10 text-xl" onClick={() => open()}>←</button>}
            <h2 ref={heading} tabIndex={-1} className="flex-1 pl-2 font-display text-xl font-bold outline-none">{chapter === 1 ? t('Chapter 1') : t('Chapter 2')}</h2>
            <button type="button" disabled={saving} aria-label={t('Close')} className="size-11 rounded-full bg-white/10 text-xl" onClick={() => dialog.current?.close()}>×</button>
          </div>
          {item ? <MedalDetail key={selected} item={item} saveQuest={saveQuest} saving={saving} setSaving={setSaving} top={() => dialog.current?.scrollTo(0,0)} /> : <MedalCollection standings={standings} open={open} />}
        </dialog>
      </div>
    </MedalGlass>
  )
}

type Translate = (text: string) => string

function amount(item: MedalStanding, value: number, t: Translate) {
  if (item.drill.measure === 'holdSeconds') return value === 1 ? t('1 second') : formatCopy(t('%d seconds'), value)
  return value === 1 ? t('1 day') : formatCopy(t('%d days'), value)
}

function requirement(item: MedalStanding, tier: MedalLevel, t: Translate) {
  return tier === 1 && !item.drill.bronze ? t('First practice') : amount(item, medalGoal(item.drill, tier), t)
}

function current(item: MedalStanding, t: Translate) {
  if (item.drill.measure === 'practiceDays') return amount(item, item.practiceDays, t)
  return item.bestHoldSeconds ? t('Best hold') + ' · ' + amount(item, item.bestHoldSeconds, t) : t('First practice')
}

function MedalCollection({ standings, open }: { standings: MedalStanding[]; open: (id: string) => void }) {
  const { language } = useLanguage()
  const t = (text: string) => translateInterfaceText(text, language)
  const first = nextMedal(standings)?.drill.movementId
  const groups = [
    { title: t('In progress'), items: standings.filter(row => row.practiceDays && row.level !== 3)
      .sort((a, b) => Number(b.drill.movementId === first) - Number(a.drill.movementId === first)) },
    { title: t('Gold'), items: standings.filter(row => row.level === 3) },
    { title: t('To try'), items: standings.filter(row => !row.practiceDays) },
  ]
  return (
    <div className="space-y-6 px-4 pt-1 pb-6">
      {groups.filter(group => group.items.length).map(group => (
        <section key={group.title} className="space-y-2.5">
          <h3 className="font-display text-2xl font-bold">{group.title} <span className="font-mono text-base text-white/65">{group.items.length}</span></h3>
          {group.items.map(item => {
            const next = nextMedal([item])
            const goal = medalGoal(item.drill, next?.level ?? 1)
            const progress = next?.missing == null ? '' : (goal - next.missing) + ' / '
            return (
              <button type="button" key={item.drill.movementId} onClick={() => open(item.drill.movementId)}
                className="flex w-full items-center gap-3.5 rounded-[22px] bg-white/7 p-3.5 text-left hover:bg-white/13">
                <span className={item.level ? 'flex' : 'flex opacity-55 grayscale'}>
                  <MedalDisc level={item.level ?? 1} size={56} movementId={item.drill.movementId} />
                </span>
                <span className="grid flex-1 gap-1.5 text-sm font-semibold">
                  <span className="font-display text-lg leading-tight font-bold">{item.drill.name}</span>
                  {next ? <>
                    <MedalMeter next={next} />
                    <span style={{ color: rgb(METALS[next.level].light) }}>{t(MEDAL_LEVEL_NAMES[next.level])} · {progress}{requirement(item, next.level, t)}</span>
                  </> : <span className="text-white/75">{item.level ? current(item, t) : t('Bronze') + ' · ' + requirement(item, 1, t)}</span>}
                </span>
                <span aria-hidden className="text-xl text-white/70">›</span>
              </button>
            )
          })}
        </section>
      ))}
    </div>
  )
}

interface DetailProps {
  item: MedalStanding
  saveQuest?: SaveQuest
  saving: boolean
  setSaving: (value: boolean) => void
  top: () => void
}

function MedalDetail(props: DetailProps) {
  const { item, saveQuest, top } = props
  const [attempt, start] = useState<string>()
  const { language } = useLanguage()
  const t = (text: string) => translateInterfaceText(text, language)
  const level = item.level ?? 1
  const next = nextMedal([item])
  const date = new Intl.DateTimeFormat(language, { dateStyle: 'medium', timeZone: 'UTC', calendar: 'gregory' })
  if (attempt && saveQuest) return <PlayQuest {...props} sessionID={attempt} saveQuest={saveQuest} done={() => { start(undefined); top() }}/>
  return (
    <div className="grid justify-items-center gap-3 p-5 text-center" style={{ background: 'radial-gradient(circle at 50% 14%,' + rgb(METALS[level].mid, 0.24) + ',transparent 250px)' }}>
      <div className="relative w-full">
        <ChallengeDemo id={item.drill.movementId} name={item.drill.name} />
        {item.level && <span className="absolute top-3 right-3">
          <MedalDisc level={level} size={46} movementId={item.drill.movementId} />
        </span>}
      </div>
      <h3 className="font-display text-3xl font-bold">{item.drill.name}</h3>
      {(item.level || item.bestHoldSeconds || (item.drill.measure === 'practiceDays' && item.practiceDays > 0)) && <p className="text-lg font-bold" style={{ color: rgb(METALS[level].light) }}>{current(item, t)}</p>}
      {item.drill.movementId === 'rkc_plank' && <p className="font-semibold">{t('Keep your fists closed and your whole body tense.')}</p>}
      <p className="mb-1 text-[15px] font-medium text-white/80">{item.drill.measure === 'holdSeconds'
        ? t('Use one continuous hold. Separate holds don’t add up.') : t('Each practice day counts once, even with several sets.')}</p>
      {saveQuest && <button type="button" className={questAction} onClick={() => {start(crypto.randomUUID()); top()}}>
        {t(item.level === 3 ? 'Practice again' : 'Start quest')}
      </button>}
      {tiers.map(tier => {
        const day = item.earnedOn[tier - 1]
        const isNext = tier === (next?.level ?? (item.level ? null : 1))
        const color = rgb(METALS[tier].light)
        return (
          <div key={tier} className="w-full space-y-3 rounded-[22px] p-4" style={{
            background: rgb(METALS[tier].mid, isNext ? 0.15 : 0.08),
            boxShadow: isNext ? 'inset 0 0 0 1px ' + rgb(METALS[tier].light, 0.45) : undefined,
          }}>
            <div className="flex flex-wrap items-center gap-3 text-left">
              <MedalDisc level={tier} size={42} />
              <div className="min-w-24 flex-1 font-semibold">
                <h4 className="font-display text-xl font-bold" style={{ color }}>{t(MEDAL_LEVEL_NAMES[tier])}</h4>
                <p>{requirement(item, tier, t)}</p>
              </div>
              {day ? <time className="text-sm font-bold text-emerald-200" dateTime={day}>✓ {date.format(new Date(day))}</time>
                : isNext && <span className="text-sm font-bold" style={{ color }}>{t('Next medal')}</span>}
            </div>
            {isNext && next && <MedalMeter next={next} />}
          </div>
        )
      })}
      {next && <p className="mt-1 font-bold" style={{ color: rgb(METALS[next.level].light) }}>{nextMedalStep(next, t)}</p>}
    </div>
  )
}

/** The reward moment on a fresh receipt: each medal the workout earned lands once, with a gleam across the metal.
    Reduce Motion shows the same medals still. */
export function NewMedalsCard({ medals }: { medals: MedalAward[] }) {
  const { language } = useLanguage()
  const t = (value: string): string => translateInterfaceText(value, language)
  const reduceMotion = useReducedMotion()
  const top = Math.max(1, ...medals.map((medal) => medal.level ?? 1)) as MedalLevel
  return (
    <MedalGlass level={top} className="mt-4 p-5">
      <ul data-no-translate className="space-y-3.5">
        {medals.map((medal) => medal.level && (
          // A name that does not fit beside its disc wraps under it, between words.
          <li key={medal.drill.movementId} className="flex flex-wrap items-center gap-x-4 gap-y-2.5">
            <motion.span
              className="relative grid shrink-0"
              initial={reduceMotion ? false : { scale: 0.5, opacity: 0 }}
              animate={{ scale: 1, opacity: 1 }}
              transition={{ type: 'spring', duration: 0.55, bounce: 0.4 }}
            >
              <MedalDisc level={medal.level} size={62} movementId={medal.drill.movementId} />
              {!reduceMotion && (
                <span aria-hidden className="pointer-events-none absolute inset-0 overflow-hidden rounded-full">
                  <motion.span
                    className="absolute inset-y-0 left-1/2 -ml-[11px] w-[22px] rotate-[18deg] bg-gradient-to-r from-transparent via-white/90 to-transparent mix-blend-plus-lighter"
                    initial={{ x: -62 }}
                    animate={{ x: 62 }}
                    transition={{ duration: 0.9, delay: 0.45, ease: 'easeInOut' }}
                  />
                </span>
              )}
            </motion.span>
            <div className="min-w-[9rem] flex-1">
              <p className="font-display text-[22px] font-bold">{t(MEDAL_NAMES[medal.level])}</p>
              {medal.gained.length > 1 && <p className="text-sm font-bold" style={{ color: rgb(METALS[medal.level].light) }}>
                + {medal.gained.slice(0, -1).map(level => t(MEDAL_LEVEL_NAMES[level])).join(' · ')}
              </p>}
              <p className="mt-1 font-bold">{medal.drill.bronze ? t('Chapter 2') + ' · ' : ''}{medal.drill.name}</p>
              <p className="text-sm font-semibold text-white/75">{current(medal, t)}</p>
            </div>
          </li>
        ))}
      </ul>
    </MedalGlass>
  )
}

const questAction = 'w-full min-h-14 rounded-full bg-teal-200 px-5 py-3 text-lg font-bold text-slate-950 disabled:opacity-40'

function PlayQuest({item, sessionID, saveQuest, saving, setSaving, top, done}: DetailProps & {
  sessionID: string; saveQuest: SaveQuest; done: () => void
}) {
  const { language } = useLanguage()
  const t = (text: string) => translateInterfaceText(text, language)
  const [result, setResult] = useState<QuestResult>()
  const [failed, setFailed] = useState(false)
  const [raw, setRaw] = useState('')
  const [start, setStart] = useState<number>()
  const [elapsed, setElapsed] = useState(0)
  const busy = useRef(false)
  const reduced = useReducedMotion()
  const input = questInput(item.drill)
  const value = testReps(raw)
  const valid = start == null && (input === 'practice' || value != null)
  const next = nextMedal([result?.row ?? item])

  function stop(at: number) {
    const seconds = Math.floor((performance.now() - at) / 1000)
    if (seconds > 0) setRaw(String(Math.min(9999, seconds)))
    setStart(undefined)
  }

  useEffect(() => {
    if (start == null) return
    const id = window.setInterval(() => {
      const n = Math.floor((performance.now() - start) / 1000)
      if (n >= 9999) stop(start)
      else setElapsed(n)
    }, 100)
    const pause = () => { if (document.hidden) stop(start) }
    document.addEventListener('visibilitychange', pause)
    return () => {
      clearInterval(id)
      document.removeEventListener('visibilitychange', pause)
    }
  }, [start])

  async function submit() {
    if (busy.current || result || !valid) return
    busy.current = true
    setSaving(true)
    setFailed(false)
    try {
      const saved = await saveQuest({sessionID, id:item.drill.movementId, chapter:item.drill.bronze ? 2 : 1, value,
        title:t('Challenge test') + ' · ' + t(item.drill.name)})
      setResult(saved)
      top()
    } catch {
      setFailed(true)
    } finally {
      busy.current = false
      setSaving(false)
    }
  }

  const target = next?.level ?? (item.level === 3 ? 3 : 1)
  return <div className="grid gap-4 px-5 pb-6 text-center">
    <h3 className="font-display text-2xl font-bold">{t(item.drill.name)}</h3>
    {result ? <div role="status" className="grid gap-4">
      <div className="flex justify-evenly gap-1">
        {!result.gained.length && <span aria-hidden className="text-5xl text-teal-200">✓</span>}
        {result.gained.map((tier,i) => <motion.div key={tier} className="grid justify-items-center gap-2 font-bold"
          initial={reduced ? false : {scale:0.2, rotate:-18}} animate={{scale:1, rotate:0}}
          transition={reduced ? {duration:0} : {type:'spring', delay:i*0.18}} style={{color:rgb(METALS[tier].light)}}>
          <MedalDisc level={tier} size={result.gained.length === 3 ? 68 : 94} movementId={item.drill.movementId}/>
          {t(MEDAL_LEVEL_NAMES[tier])}
        </motion.div>)}
      </div>
      <strong className="font-display text-2xl">{t(result.gained.length ? 'Quest complete' :
        result.record ? 'New personal record' : result.repeatedDay ? 'Today already counts' : 'Set saved')}</strong>
      {value && input === 'seconds' && value !== result.row.bestHoldSeconds && <strong>{formatCopy(t('%d seconds'),value)}</strong>}
      {value && input === 'reps' && <strong>{value === 1 ? t('1 rep') : formatCopy(t('%d reps'),value)}</strong>}
      <strong className="text-xl text-teal-200">{current(result.row,t)}</strong>
      {result.unlocked && <strong className="text-yellow-200">{t('Chapter 2 unlocked')}</strong>}
      {next && <><MedalMeter next={next}/><strong>{nextMedalStep(next,t)}</strong></>}
      <QuestTrail count={result.week.size}/>
    </div> : <form className="grid gap-4" onSubmit={event=>{event.preventDefault(); void submit()}}>
      <ChallengeDemo id={item.drill.movementId} name={t(item.drill.name)}/>
      <strong style={{color:rgb(METALS[target].light)}}>{t(MEDAL_LEVEL_NAMES[target])} · {requirement(item,target,t)}</strong>
      {input === 'seconds' ? <>
        {start == null ? <p>{t(MOVEMENT_BY_ID.get(item.drill.movementId)?.unilateral
          ? 'Try both sides. Save the shorter hold.' : 'Time one hold or enter your seconds below.')}</p> :
          <div className="text-4xl font-bold text-teal-200 tabular-nums">{elapsed < 0 ? -elapsed : formatCopy(t('%d seconds'),elapsed)}</div>}
        <button type="button" disabled={saving} className="min-h-12 rounded-full bg-white/10 font-bold"
          onClick={() => { if (start != null) stop(start); else {setElapsed(-3); setStart(performance.now()+3000)} }}>
          {t(start == null ? 'Start timer' : 'Stop')}
        </button>
      </> : <p>{t('Each practice day counts once, even with several sets.')}</p>}
      {input !== 'practice' && start == null && <label className="grid gap-1 font-bold">
        {t(input === 'seconds' ? 'Seconds held' : 'Reps completed')}
        <input autoComplete="off" inputMode="numeric" value={raw} onChange={e=>setRaw(e.target.value)} placeholder="0"
          className="w-full rounded-2xl bg-white/10 p-3 text-center text-3xl font-bold text-white" disabled={saving}/>
        {raw && !valid && <span className="text-orange-200">{t('Enter a whole number from 1 to 9,999.')}</span>}
      </label>}
      {failed && <p role="alert" className="text-orange-200">{t('Couldn’t save the set. Try again.')}</p>}
      {start == null && <button type="submit" disabled={saving || !valid} className={questAction}>
        {t(input === 'practice' ? 'Complete practice' : 'Save result')}
      </button>}
    </form>}
    <button type="button" className={result ? questAction : 'min-h-12 font-bold'} disabled={saving} onClick={done}>{t(result ? 'Done' : 'Cancel')}</button>
  </div>
}
