import { motion, useReducedMotion } from 'framer-motion'
import { translateInterfaceText, useLanguage } from '../../lib/i18n'

export function QuestTrail({ count }: { count: number }) {
  const { language } = useLanguage()
  const t = (key: string) => translateInterfaceText(key, language)
  const reduced = useReducedMotion()
  const done = count >= 3
  return <div className="grid w-full gap-2 text-left" data-quest-week>
    <div className={'flex items-center justify-between gap-2 font-display text-lg font-bold ' + (done ? 'text-yellow-200' : 'text-teal-200')}>
      <span>{t(done ? 'Weekly quest complete' : 'Weekly quest')}</span>
      <span className="shrink-0 font-mono text-base">{Math.min(count, 3)} / 3</span>
    </div>
    <div aria-hidden className="flex h-9 items-center px-1">
      {[1,2,3].map(n => <div key={n} className="flex flex-1 items-center">
        <motion.span initial={reduced ? false : {scale:0.72}} animate={{scale:count >= n ? 1 : 0.84}}
          transition={reduced ? {duration:0} : {type:'spring', delay:n * 0.12}}
          className={'grid size-7 place-items-center font-bold ' + (count >= n ? 'text-slate-950' : 'text-white/65')}>
          <span className={'col-start-1 row-start-1 size-6 rotate-45 rounded-md ' + (count >= n ? 'bg-teal-200 shadow-[0_0_16px_#52f6db66]' : 'bg-white/15')}/>
          <span className="relative col-start-1 row-start-1">{count >= n ? '✓' : '✦'}</span>
        </motion.span>
        <span className="h-1 flex-1 rounded-full bg-white/15">
          <motion.span className="block h-full origin-left rounded-full bg-teal-200" initial={reduced ? false : {scaleX:0}}
            animate={{scaleX:count >= n ? 1 : 0}} transition={reduced ? {duration:0} : {delay:n * 0.12, duration:0.24}}/>
        </span>
      </div>)}
      <svg className={'ml-1 size-8 ' + (done ? 'text-yellow-300 drop-shadow-[0_0_8px_#ffdc5c88]' : 'text-white/45')} fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" viewBox="0 0 24 24">
        <path d="M7 5H2q0 7 6 7M17 5h5q0 7-6 7M12 16v4m-4 1h8"/>
        <path fill="currentColor" d="M7 3h10v6c0 9-10 9-10 0z"/>
      </svg>
    </div>
    <p className="text-[15px] font-medium text-white/85">{t(done ? 'Three different exercises this week.' : 'Try 3 different medal or rank exercises this week.')}</p>
  </div>
}
