import { useRef, useState } from 'react'
import { motion, useReducedMotion } from 'framer-motion'
import { EXERCISE_CATALOG } from '../../data/exerciseCatalog'
import { rankNames, type ExerciseRank, type PracticeArea } from '../../lib/exerciseRanks'
import { translateInterfaceText, useLanguage } from '../../lib/i18n'
import { formatCopy } from '../../lib/skillMedals'
import { ChallengeDemo, challengePose } from '../workout/GuidedMotion'

const tints = ['#b4b8c7','#5cddff','#70f7d6','#91bfff','#c5a1ff','#ff8dbd','#ffad61','#ffe170']
const glass = 'rounded-[32px] bg-[radial-gradient(ellipse_at_top_right,#20474b,transparent_55%),linear-gradient(135deg,#0e0b21,#211136)] p-5 text-white shadow-xl'
const moveName = (id: string) => EXERCISE_CATALOG.find(item => item.movementID === id)?.name ?? id
type Translate = (key: string) => string

function amount(days: boolean, n: number, t: Translate) {
  if (days) return n === 1 ? t('1 day') : formatCopy(t('%d days'), n)
  return n === 1 ? t('1 rep') : formatCopy(t('%d reps'), n)
}

function progress({track, value, tier}: ExerciseRank, t: Translate) {
  return tier === rankNames.length ? amount(track.days, value, t) + ' · ' + t('Top rank')
    : value + ' / ' + amount(track.days, track.goals[tier], t)
}

function Badge({tier, size = 56}: {tier: number; size?: number}) {
  const tint = tints[tier]
  const clipPath = 'polygon(50% 0,94% 15%,90% 64%,50% 100%,10% 64%,6% 15%)'
  return <div aria-hidden className="shrink-0" style={{width:size,filter:'drop-shadow(0px 5px 11px '+tint+'44)'}}>
    <div className="grid aspect-[10/11] place-items-center" style={{clipPath,background:'linear-gradient(145deg,white,'+tint+',#343549,'+tint+')'}}>
      <div className="grid size-[88%] place-items-center bg-[#131126]" style={{clipPath}}>
        <span className="grid size-[92%] place-items-center pb-[10%] font-display font-black" style={{
          clipPath,background:'linear-gradient(215deg,'+tint+'bc,transparent)',fontSize:size*0.35,
        }}>{['–','I','II','III','IV','V','VI','VII'][tier]}</span>
      </div>
    </div>
  </div>
}

export function ExerciseRanksCard({ranks, mix}: {ranks: ExerciseRank[]; mix: PracticeArea[]}) {
  const {language} = useLanguage()
  const t = (key:string) => translateInterfaceText(key, language)
  const dialog = useRef<HTMLDialogElement>(null)
  const [selected, select] = useState<string>()
  const [areaID, setAreaID] = useState<string>()
  const selectedRank = ranks.find(row => row.track.id === selected)
  const focus = mix.find(area => area.id === areaID) ?? mix[0]
  const open = (id:string) => {
    select(id)
    setAreaID(undefined)
    dialog.current?.showModal()
    dialog.current?.scrollTo(0,0)
  }
  return <section className={glass}>
    <h2 className="font-display text-[27px] font-bold">{t('Exercise ranks')}</h2>
    {ranks.map(row => <button key={row.track.id} type="button" onClick={() => open(row.track.id)}
      className="flex w-full items-center gap-3 rounded-2xl py-3 text-left hover:bg-white/5">
      <Badge tier={row.tier} />
      <span className="grid min-w-0 flex-1 gap-1">
        <span className="font-display text-xl font-bold">{t(row.track.name)}</span>
        <span className="flex flex-wrap items-center justify-between gap-x-2 font-semibold">
          <strong style={{color:tints[row.tier]}}>{t(rankNames[row.tier-1] ?? 'Unranked')}</strong>
          <span className="text-sm tabular-nums">{progress(row,t)}</span>
        </span>
        <span aria-hidden className="mt-1 flex gap-1">{rankNames.map((name,i) =>
          <span key={name} className="h-1.5 flex-1 rounded-full bg-white/15" style={{backgroundColor:i < row.tier ? tints[row.tier] : undefined}} />)}</span>
      </span>
      <span aria-hidden className="text-xl text-white/70">›</span>
    </button>)}
    {mix[0] && <button type="button" onClick={() => open('mix')} className="mt-2 flex w-full items-center gap-4 border-t border-white/20 pt-5 text-left">
      <img className="h-20 w-16 rounded-2xl bg-teal-200 object-contain p-1" alt="" src={challengePose(mix[0].id)} />
      <span className="grid flex-1 gap-1">
        <span className="text-sm font-bold text-teal-200">{t('Training mix')}</span>
        <strong className="font-display text-xl">{t(mix[0].name)}</strong>
        <span className="font-semibold">{t(moveName(mix[0].id))}</span>
      </span><span aria-hidden className="text-xl text-teal-200">↗</span>
    </button>}
    <dialog ref={dialog} onClose={() => select(undefined)} aria-label={t(selectedRank?.track.name ?? 'Training mix')}
      className="fixed m-auto max-h-[90dvh] w-[min(95vw,30rem)] overscroll-contain rounded-[28px] bg-[#0e0c1d] text-white backdrop:bg-black/55 backdrop:backdrop-blur-sm">
      <div className="sticky top-0 z-10 flex items-center gap-2 bg-[#0e0c1d]/95 p-3 backdrop-blur">
        <h2 className="flex-1 pl-2 font-display text-xl font-bold">{t(selectedRank?.track.name ?? 'Training mix')}</h2>
        <button type="button" aria-label={t('Close')} className="size-11 rounded-full bg-white/10 text-xl" onClick={() => dialog.current?.close()}>×</button>
      </div>
      {selectedRank && <RankDetail row={selectedRank} />}
      {selected === 'mix' && focus && <div className="grid gap-3 px-5 pb-6">
        <h3 className="text-center font-display text-2xl font-bold">{t(moveName(focus.id))}</h3>
        <ChallengeDemo key={focus.id} id={focus.id} name={t(moveName(focus.id))} />
        <h3 className="text-center font-display text-lg font-bold">{t('Practice days · Last 28 days')}</h3>
        <p className="text-center text-sm text-white/85">{t(mix.some(x => x.days)
          ? 'Your least practiced areas come first. Tap one to try a movement.'
          : 'Log a workout to personalize your suggestions.')}</p>
        {mix.map(area => <button key={area.id} type="button" aria-pressed={focus.id === area.id}
          onClick={() => { setAreaID(area.id); dialog.current?.scrollTo(0,0) }}
          className="flex items-center gap-2 rounded-2xl bg-white/5 p-3 text-left aria-pressed:bg-teal-300/15">
          <span className="grid flex-1"><strong>{t(area.name)}</strong><span className="text-sm text-white/80">{t(moveName(area.id))}</span></span>
          <strong className="text-teal-200">{amount(true,area.days,t)}</strong><span aria-hidden>▷</span>
        </button>)}
      </div>}
    </dialog>
  </section>
}

function RankDetail({row}: {row: ExerciseRank}) {
  const {language} = useLanguage()
  const t = (key:string) => translateInterfaceText(key, language)
  const [id, setID] = useState(row.track.id)
  const date = new Intl.DateTimeFormat(language, { dateStyle:'medium', timeZone:'UTC', calendar:'gregory' })
  return <div className="grid gap-4 px-5 pb-6">
    <div className="flex items-center gap-4">
      <Badge tier={row.tier} size={70} />
      <div className="grid font-semibold">
        <h3 className="font-display text-3xl font-bold">{t(rankNames[row.tier-1] ?? 'Unranked')}</h3>
        <span>{progress(row,t)}</span>
        {row.tier < rankNames.length && <span className="text-teal-200">{t('Next rank')} · {t(rankNames[row.tier])}</span>}
      </div>
    </div>
    {row.track.id === 'push_up' && <div className="grid grid-cols-3 rounded-2xl bg-white/10">
      {[['push_up','Standard'],['feet_elevated_push_up','Feet elevated'],['diamond_push_up','Diamond']].map(([variant,name]) =>
        <button key={variant} type="button" className="min-h-12 rounded-2xl p-1 text-sm font-bold aria-pressed:bg-teal-200 aria-pressed:text-slate-950"
          aria-pressed={variant === id} onClick={() => setID(variant)}>{t(name)}</button>)}
    </div>}
    <ChallengeDemo key={id} id={id} name={t(moveName(id))} />
    <p className="text-center">{t(row.track.days ? 'Each practice day counts once, even with several sets.' :
      'Your best unassisted set counts. Added weight is optional.')}</p>
    {rankNames.map((name,i) => <div key={name} className={'flex items-center gap-3 rounded-2xl p-3 ' + (i===row.tier?'bg-teal-300/15':'bg-white/5')}>
      <Badge tier={i+1} size={38} />
      <div className="grid flex-1">
        <strong className="font-display text-lg">{t(name)}</strong>
        {row.earnedOn[i] && <span className="text-sm text-white/80">{date.format(new Date(row.earnedOn[i] + 'T00:00:00Z'))}</span>}
        {row.tier===i && <span className="text-sm font-bold text-teal-200">{t('Next rank')}</span>}
      </div>
      <strong>{amount(row.track.days,row.track.goals[i],t)}</strong>
      {i<row.tier && <span aria-hidden className="text-teal-200">✓</span>}
    </div>)}
  </div>
}

export function RankPromotion({row}: {row: ExerciseRank}) {
  const {language} = useLanguage()
  const t = (key:string) => translateInterfaceText(key, language)
  const reduced = useReducedMotion()
  return <div className={glass + ' mt-4 flex items-center gap-4'} role="status">
    <motion.div initial={reduced ? false : {scale:0.5}} animate={{scale:1}} transition={{type:'spring',bounce:0.35}}>
      <Badge tier={row.tier} size={72} />
    </motion.div>
    <div className="grid gap-1 font-semibold">
      <span className="text-teal-200">{t('Rank up')}</span>
      <strong className="font-display text-2xl">{t(rankNames[row.tier-1])}</strong>
      <span>{t(row.track.name)} · {amount(row.track.days,row.value,t)}</span>
    </div>
  </div>
}
