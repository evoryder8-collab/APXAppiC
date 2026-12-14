import { translateInterfaceText, useLanguage } from '../../lib/i18n'

export function QuestTrail({ count, names = [] }: { count: number; names?: string[] }) {
  const { language } = useLanguage()
  const t = (key: string) => translateInterfaceText(key, language)
  const completed = Math.min(count, 3)
  const done = completed === 3
  const prompts = ['Try 3 different medal or rank exercises this week.', 'Try 2 other medal or rank exercises.',
    'Try 1 more medal or rank exercise to win.', 'Three different exercises this week.']
  return <div className="grid w-full gap-2.5 text-left" data-quest-week>
    <div className={'flex items-center justify-between gap-2 font-display text-lg font-bold ' + (done ? 'text-yellow-200' : 'text-teal-200')}>
      <span><span aria-hidden>🏆 </span>{t(done ? 'Weekly trophy earned' : 'Weekly trophy')}</span>
      <span className="shrink-0 font-mono text-base">{completed} / 3</span>
    </div>
    <div className="flex gap-1.5" aria-hidden>
      {[1, 2, 3].map(n => <span key={n} className={'h-2 flex-1 rounded-full motion-safe:transition-colors ' +
        (done ? 'bg-yellow-200' : completed >= n ? 'bg-teal-200' : 'bg-white/15')}/>)}
    </div>
    {names.length > 0 && <p className="text-sm font-semibold text-white/80">{t('Counted this week')} · {names.map(t).join(' · ')}</p>}
    {(!done || names.length === 0) && <p className="text-[15px] font-bold">{t(prompts[completed])}</p>}
  </div>
}
