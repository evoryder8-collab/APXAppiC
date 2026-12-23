import { motion } from 'framer-motion'
import { format } from 'date-fns'
import { PortalCard } from '../components/PortalCard'
import { CoachName, isDefaultName, nameText, PersonName } from '../components/PersonName'
import { FitnessPlanDisclosure } from '../components/FitnessPlanDisclosure'
import { ACCENTS } from '../lib/theme'
import { DumbbellIcon, LeafIcon, OrbitIcon } from '../components/Icons'
import { useStore } from '../store/AppStore'
import { useAccountPortrait } from '../lib/useAccountPortrait'
import { bespokeProtocolFor } from '../lib/profilePolicy'
import { personaBySlug } from '../lib/persona'
import { PortalLanguageMenu } from '../components/PortalLanguageMenu'
import { useOrbitText } from '../orbit/ui/i18n'
import { useLanguage } from '../lib/i18n'
import { UI_TRANSLATIONS } from '../lib/translations'
import { clientPolicyForAccount } from '../lib/coachAccess'
import { hasActiveCoaching } from '../lib/coachPlatform'
import { coachText } from '../lib/coachCopy'

const EASE = [0.22, 1, 0.36, 1] as const

function greeting(now: Date, name: string): string {
  const h = now.getHours()
  if (h < 5) return `Up late, ${name}.`
  if (h < 12) return `Good morning, ${name}.`
  if (h < 18) return `Good afternoon, ${name}.`
  return `Good evening, ${name}.`
}

export function Portal() {
  const { appAccess, data, coachContext, setSettings } = useStore()
  const t = useOrbitText()
  const { language } = useLanguage()
  const portalText = (value: string): string => language === 'en' ? value : UI_TRANSLATIONS[value]?.[language] ?? t(value)
  const now = new Date()
  const profile = data.profile
  const persona = personaBySlug(profile?.persona ?? 'constantine')
  const portrait = useAccountPortrait(profile)
  const bespoke = profile && bespokeProtocolFor(profile)
  const name = profile?.display_name
  const firstName = name && !isDefaultName(name) ? name.split(' ')[0] : bespoke ? persona.firstName : portalText('Athlete')
  const coachPolicy = clientPolicyForAccount(appAccess, coachContext)
  const showCoachPlan = coachContext.capabilities.sponsored_client && hasActiveCoaching(coachContext.sponsorship)

  return (
    <div className="mx-auto flex w-full max-w-3xl flex-col sm:min-h-[calc(100dvh-13rem)] sm:justify-center">
      <motion.header
        className="mt-2 mb-8 sm:mt-6 sm:mb-10"
        initial={{ opacity: 0, y: 18 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ duration: 0.5, ease: EASE }}
      >
        <p className="font-mono text-[12px] font-medium tracking-[0.18em] text-ink-faint uppercase">
          {format(now, 'EEEE, d MMMM yyyy')}
        </p>
        <h1 className="mt-2 font-display text-[32px] leading-tight font-bold tracking-tight [overflow-wrap:anywhere] text-ink sm:text-4xl">
          {greeting(now, firstName)}
        </h1>
        {bespoke && <p className="mt-2 text-sm font-medium text-ink-soft">{persona.signature}</p>}
      </motion.header>

      <div className="grid gap-4 sm:grid-cols-2 sm:gap-5">
        {coachPolicy.can_use_avatar && <div className="sm:col-span-2">
          <PortalCard
            to="/avatar"
            accent={ACCENTS.emerald}
            title={<PersonName name={profile?.display_name || firstName} />}
            subtitle="Stats, level and what your body needs"
            portrait={profile?.avatar_path ? undefined : portrait}
            icon={portrait ? <img src={portrait} alt="" className="size-full rounded-2xl object-cover" /> : <span data-no-translate>{firstName.charAt(0)}</span>}
            portraitAlt={`${nameText(profile?.display_name, t)} portrait`}
            index={0}
          />
        </div>}
        {coachPolicy.can_use_nutrition && <div className="sm:col-span-2">
          <PortalCard
            to="/nutrition"
            accent={ACCENTS.amber}
            title="NUTRITION"
            subtitle="Meals, supplement stack, daily log"
            icon={<LeafIcon className="h-7 w-7" />}
            index={1}
          />
        </div>}
        {coachContext.capabilities.coach_workspace && (
          <PortalCard
            to="/coach"
            accent={ACCENTS.violet}
            title={coachText('Coach workspace', language).toUpperCase()}
            subtitle={coachText('Your clients, plans and reviews in one private place.', language)}
            icon={<DumbbellIcon className="h-7 w-7" />}
            index={2}
          />
        )}
        {showCoachPlan && (
          <PortalCard
            to="/coach-plan"
            accent={ACCENTS.violet}
            title={coachText('Your coach plan', language).toUpperCase()}
            subtitle={<>{coachText('Provided by', language)} <CoachName name={coachContext.sponsorship?.coach_display_name} /></>}
            icon={<DumbbellIcon className="h-7 w-7" />}
            index={2}
          />
        )}
        {coachPolicy.can_rebuild_fitness_plan && <div className="sm:col-span-2">
          <FitnessPlanDisclosure
            introSeen={Boolean(data.settings?.addons.fitness_plan_intro_seen)}
            onIntroSeen={() => {
              const addons = data.settings?.addons
              if (!addons) return
              setSettings({
                addons: {
                  ...addons,
                  fitness_plan_intro_seen: true,
                },
              })
            }}
            transitionTitle={portalText('Transition phase')}
            mainTitle={portalText('Main phase')}
            text={portalText}
          />
        </div>}
        {coachPolicy.can_create_custom_workouts && data.programs.some((program) => program.slug === 'custom') && (
          <PortalCard
            to="/custom-workouts"
            accent={ACCENTS.violet}
            title={portalText('Custom workouts').toUpperCase()}
            subtitle={portalText('Sessions you built yourself')}
            icon={<DumbbellIcon className="h-7 w-7" />}
            index={3}
          />
        )}
        {coachPolicy.can_use_orbit && <PortalCard
          to="/orbit"
          accent={ACCENTS.ice}
          title="FITR MAX ORBIT"
          subtitle="Run intelligence and marathon conditioning"
          icon={<OrbitIcon className="h-8 w-8" />}
          index={4}
        />}
      </div>
      <PortalLanguageMenu />
    </div>
  )
}
