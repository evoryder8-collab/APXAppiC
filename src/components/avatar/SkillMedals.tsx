import { useId, type ReactNode } from 'react'
import { motion, useReducedMotion } from 'framer-motion'
import { translateInterfaceText, useLanguage } from '../../lib/i18n'
import {
  formatCopy,
  MEDAL_LEVEL_NAMES,
  MEDAL_NAMES,
  MEDAL_TOTAL,
  medalsEarned,
  nextMedal,
  nextMedalStep,
  type MedalLevel,
  type MedalStanding,
} from '../../lib/skillMedals'

/* Three metals that stay apart on the dark card, the iPhone's: copper-red bronze, cool blue-white silver, yellow gold. */
const METALS: Record<MedalLevel, { light: string; mid: string; deep: string }> = {
  1: { light: '255,189,140', mid: '204,107,51', deep: '107,43,18' },
  2: { light: '247,252,255', mid: '179,196,224', deep: '84,99,128' },
  3: { light: '255,245,158', mid: '255,196,31', deep: '168,107,0' },
}

const rgb = (channels: string, alpha = 1) => `rgba(${channels},${alpha})`

/** A lit metal disc with a star struck into it. Shading comes from gradients and a soft highlight, never a drawn rim. */
export function MedalDisc({ level, size = 28 }: { level: MedalLevel; size?: number }) {
  const metal = METALS[level]
  const star = `medal-star-${useId().replace(/:/g, '')}`
  return (
    <span
      aria-hidden
      className="relative inline-grid shrink-0 place-items-center overflow-hidden rounded-full"
      style={{
        width: size, height: size,
        background: `linear-gradient(135deg, ${rgb(metal.light)}, ${rgb(metal.mid)}, ${rgb(metal.deep)})`,
        boxShadow: `0 0 ${size * 0.32}px ${rgb(metal.mid, 0.75)}`,
      }}
    >
      <span className="absolute rounded-full" style={{ inset: size * 0.13, background: `linear-gradient(135deg, ${rgb(metal.deep)}, ${rgb(metal.mid)}, ${rgb(metal.light)})` }} />
      <svg viewBox="0 0 24 24" className="relative" style={{ width: size * 0.4, height: size * 0.4, filter: `drop-shadow(0 ${size * 0.02}px ${size * 0.03}px ${rgb(metal.deep, 0.8)})` }}>
        <defs>
          <linearGradient id={star} x1="0" y1="0" x2="0" y2="1">
            <stop offset="0" stopColor={rgb(metal.light)} />
            <stop offset="1" stopColor={rgb(metal.mid)} />
          </linearGradient>
        </defs>
        <path fill={`url(#${star})`} d="M12 2.2l2.9 6.1 6.6.8-4.9 4.6 1.3 6.6L12 17.1l-5.9 3.2 1.3-6.6-4.9-4.6 6.6-.8z" />
      </svg>
      <span className="absolute rounded-[50%] bg-white/50" style={{ width: size * 0.46, height: size * 0.16, top: size * 0.15, filter: `blur(${size * 0.05}px)` }} />
    </span>
  )
}

/** Dark frosted glass lit from behind by the metal it holds, as the iPhone's MedalGlass. */
export function MedalGlass({ level, className = '', children }: { level: MedalLevel; className?: string; children: ReactNode }) {
  const glow = METALS[level].mid
  return (
    <div
      className={`relative overflow-hidden rounded-3xl text-white backdrop-blur-xl ${className}`}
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

/** How many of the 87 are earned, the closest next medal in plain words, and every earned drill on one line per metal. */
export function SkillMedalsCard({ standings }: { standings: MedalStanding[] }) {
  const { language } = useLanguage()
  const t = (value: string): string => translateInterfaceText(value, language)
  const earned = medalsEarned(standings)
  const next = nextMedal(standings)
  const highest = Math.max(0, ...standings.map((standing) => standing.level ?? 0))
  const glow: MedalLevel = next?.level ?? (highest === 0 ? 3 : highest as MedalLevel)
  const needed = next ? (next.level === 2 ? next.drill.silver : next.drill.gold) : 0
  return (
    <MedalGlass level={glow} className="p-5 sm:p-6">
      <div data-no-translate className="space-y-[18px]">
        <div className="flex flex-wrap items-baseline justify-between gap-x-2 gap-y-1">
          <h2 className="font-display text-2xl font-bold">{t('Medals')}</h2>
          <p className="font-mono text-[13px] font-bold text-white/78">{formatCopy(t('%d of %d'), earned, MEDAL_TOTAL).replaceAll(' ', '\u00A0')}</p>
        </div>
        {next ? (
          <div className="flex flex-wrap items-center gap-3.5">
            <MedalDisc level={next.level} size={46} />
            <div className="min-w-[12rem] flex-1 space-y-[9px]">
              <p className="text-base font-bold">{nextMedalStep(next, t)}</p>
              {next.missing != null && (
                <div aria-hidden className="h-[7px] overflow-hidden rounded-full bg-white/11">
                  <div
                    className="h-full rounded-full"
                    style={{
                      width: `${Math.min(1, Math.max(0.04, (needed - next.missing) / needed)) * 100}%`,
                      background: `linear-gradient(90deg, ${rgb(METALS[next.level].mid)}, ${rgb(METALS[next.level].light)})`,
                      boxShadow: `0 0 6px ${rgb(METALS[next.level].mid, 0.8)}`,
                    }}
                  />
                </div>
              )}
            </div>
          </div>
        ) : (
          <div className="flex flex-wrap items-center gap-3.5">
            <span className="flex -space-x-2.5">{([1, 2, 3] as const).map((level) => <MedalDisc key={level} level={level} size={30} />)}</span>
            <p className="min-w-[12rem] flex-1 text-[15px] font-semibold">
              {t(earned === 0 ? 'Your first skill or balance drill earns a Bronze medal.'
                : earned === MEDAL_TOTAL ? 'Every medal earned.' : 'Any new skill or balance drill earns Bronze.')}
            </p>
          </div>
        )}
        {([3, 2, 1] as const).map((level) => {
          const names = standings.filter((standing) => standing.level === level).map((standing) => standing.drill.name)
          if (names.length === 0) return null
          return (
            <div key={level} className="flex items-start gap-2.5">
              <span className="sr-only">{`${t(MEDAL_LEVEL_NAMES[level])}: ${names.join(', ')}`}</span>
              <MedalDisc level={level} size={22} />
              {/* Lines break between words, never at a name's hyphen or before a separator dot. */}
              <p aria-hidden className="text-sm font-semibold text-white/88">{names.map((name) => name.replaceAll('-', '\u2011')).join('\u00A0·  ')}</p>
            </div>
          )
        })}
      </div>
    </MedalGlass>
  )
}

/** The reward moment on a fresh receipt: each medal the workout earned lands once, with a gleam across the metal.
    Reduce Motion shows the same medals still. */
export function NewMedalsCard({ medals }: { medals: MedalStanding[] }) {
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
              <MedalDisc level={medal.level} size={62} />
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
              <p className="mt-[3px] text-sm font-semibold text-white/74">{medal.drill.name}</p>
            </div>
          </li>
        ))}
      </ul>
    </MedalGlass>
  )
}
