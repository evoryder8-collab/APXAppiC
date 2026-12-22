import { lazy, Suspense, useEffect, useMemo, useState } from 'react'
import { useLocation } from 'react-router-dom'
import { ACCENTS } from '../lib/theme'
import {
  formatProgressPhotoMoment,
  progressPoseLabel,
  progressFramingMode,
  type ProcessedProgressPhoto,
  type ProgressFramingMode,
  type ProgressPhoto,
  type ProgressPose,
} from '../lib/progressPhoto'
import { parseDecimalInput } from '../lib/food'
import { weightRefusal, weightToKg, weightUnitFromSettings } from '../lib/simpleMode'
import { localDay } from '../lib/wearableWorkoutLinking'
import { useProgressPhotoStore } from '../store/ProgressPhotoStore'
import { useStore } from '../store/AppStore'
import { nameText } from '../components/PersonName'
import { AccentChip, GlassCard, GradientButton, SectionHeader, Toggle } from '../components/ui'
import { CameraIcon } from '../components/Icons'
import { JourneyStrip, PhotoComparison } from '../components/progress/PhotoComparison'
import { useOrbitText } from '../orbit/ui/i18n'
import { translateInterfaceText, useLanguage } from '../lib/i18n'
import { EMPTY_JOURNEY, journeyBetween, journeyFigures, progressJourney, resolveProgressExportMode } from '../lib/progressComparison'
import { useOrbitStore } from '../orbit/store/OrbitStore'

const ProgressCamera = lazy(() => import('../components/progress/ProgressCamera').then((module) => ({ default: module.ProgressCamera })))
const violet = ACCENTS.violet

function PhotoImage({ photo, thumbnail = false, className = '' }: { photo: ProgressPhoto; thumbnail?: boolean; className?: string }) {
  const store = useProgressPhotoStore()
  const { language } = useLanguage()
  const url = thumbnail ? store.thumbnailUrls[photo.id] : store.fullUrls[photo.id]
  useEffect(() => { if (!url) void store.ensurePhotoUrl(photo, thumbnail) }, [photo, store, thumbnail, url])
  if (!url) return <div className={`${className} skeleton bg-white/60`} aria-label="Loading private photo" />
  return <img src={url} alt={`${progressPoseLabel(photo.pose, language)} · ${formatProgressPhotoMoment(photo, language)}`} className={className} style={{ objectPosition: `${photo.crop_x * 100}% ${photo.crop_y * 100}%`, transform: `scale(${photo.crop_scale})` }} />
}

export function VisualProgress() {
  const { data, accountCreatedAt } = useStore()
  const { state: { runs } } = useOrbitStore()
  const store = useProgressPhotoStore()
  const t = useOrbitText()
  const { language } = useLanguage()
  const location = useLocation()
  const backTo = (location.state as { from?: string } | null)?.from === '/nutrition' ? '/nutrition' : '/avatar'
  const [guide, setGuide] = useState(false)
  const [camera, setCamera] = useState(false)
  const [pose, setPose] = useState<ProgressPose>('front')
  const [framingMode, setFramingMode] = useState<ProgressFramingMode>('full')
  const [weight, setWeight] = useState(data.profile?.weight_kg ? String(data.profile.weight_kg) : '')
  const [note, setNote] = useState('')
  const [selected, setSelected] = useState<ProgressPhoto | null>(null)
  const [selecting, setSelecting] = useState(false)
  const [compareIds, setCompareIds] = useState<string[]>([])
  const [compareOpen, setCompareOpen] = useState(false)
  const [deleteConfirm, setDeleteConfirm] = useState<string | null>(null)
  const [deleteSelectionConfirm, setDeleteSelectionConfirm] = useState(false)
  // Not stored, as on the iPhone: the page opens with the totals on.
  const [showTotals, setShowTotals] = useState(true)

  const reference = useMemo(() => store.photos.find((photo) => photo.pose === pose && progressFramingMode(photo) === framingMode)
    ?? store.photos.find((photo) => photo.pose === pose)
    ?? store.photos[0]
    ?? null, [framingMode, pose, store.photos])
  const comparisonPhotos = compareIds
    .map((id) => store.photos.find((photo) => photo.id === id))
    .filter((photo): photo is ProgressPhoto => photo != null)
    .sort((a, b) => a.captured_at.localeCompare(b.captured_at))
  const left = comparisonPhotos[0] ?? null
  const right = comparisonPhotos[1] ?? null
  const referenceUrl = reference ? store.fullUrls[reference.id] ?? store.thumbnailUrls[reference.id] : null
  useEffect(() => { if (reference && !referenceUrl) void store.ensurePhotoUrl(reference) }, [reference, referenceUrl, store])

  useEffect(() => {
    setCompareIds((current) => current.filter((id) => store.photos.some((photo) => photo.id === id)))
  }, [store.photos])

  // Read when shown, for the one photo or pair on screen, never for every tile of the timeline.
  const between = useMemo(() => {
    if (!left || !right || left.user_id !== right.user_id) return EMPTY_JOURNEY
    const journey = (through: string) => progressJourney({ data, ownerId: left.user_id, through, runs, joined: accountCreatedAt })
    const [earlier, later] = [left.local_date, right.local_date].sort()
    return journeyBetween(journey(later), journey(earlier))
  }, [accountCreatedAt, data, left, right, runs])
  const openedFigures = useMemo(() => selected && showTotals
    ? journeyFigures(progressJourney({ data, ownerId: selected.user_id, through: selected.local_date, runs, joined: accountCreatedAt }), language, { translate: (text) => translateInterfaceText(text, language) })
    : [], [accountCreatedAt, data, language, runs, selected, showTotals])
  // A photo just taken is saved under the person's own day: its review shows the totals up to it, as the iPhone's does.
  const ownerId = data.profile?.user_id
  const captureFigures = useMemo(() => camera && showTotals && ownerId
    ? journeyFigures(progressJourney({ data, ownerId, through: localDay(Date.now()), runs, joined: accountCreatedAt }), language, { translate: (text) => translateInterfaceText(text, language) })
    : [], [accountCreatedAt, camera, data, language, ownerId, runs, showTotals])

  const begin = () => setGuide(true)
  const openCamera = () => { setGuide(false); setCamera(true) }
  const toggleComparePhoto = (photoId: string) => {
    setCompareIds((current) => current.includes(photoId)
      ? current.filter((id) => id !== photoId)
      : [...current, photoId])
  }
  const cancelCompareSelection = () => {
    setSelecting(false)
    setCompareIds([])
  }
  const openComparison = () => {
    if (comparisonPhotos.length !== 2) return
    setCompareOpen(true)
  }
  const deleteSelectedPhotos = async () => {
    const ids = [...compareIds]
    await Promise.all(ids.map((id) => store.deletePhoto(id)))
    setCompareIds([])
    setDeleteSelectionConfirm(false)
    setSelecting(false)
  }
  const weightUnit = weightUnitFromSettings(data.settings)
  const typed = parseDecimalInput(weight)
  const typedWeight = typed == null ? null : weightToKg(typed, weightUnit)
  const weightProblem = weight.trim() ? weightRefusal(typedWeight, weightUnit) : null
  const saveCapture = async (blob: Blob, capturedPose: ProgressPose, capturedFramingMode: ProgressFramingMode, processed?: ProcessedProgressPhoto) => {
    await store.savePhoto({
      raw: blob,
      processed,
      pose: capturedPose,
      framingMode: capturedFramingMode,
      weightKg: weightProblem ? null : typedWeight,
      note,
      // The alignment guide can remain local, but server metadata may only
      // reference a row that has already crossed the sync boundary.
      referencePhotoId: reference?.sync_status === 'synced' ? reference.id : null,
    })
    setCamera(false)
    setNote('')
  }

  return (
    <div className="mx-auto w-full max-w-4xl">
      <SectionHeader accent={violet} title="Visual Progress" subtitle="A private, consistent record of physical change" backTo={backTo} backLabel={backTo === '/nutrition' ? 'Nutrition' : 'Avatar'} right={store.photos.some((photo) => photo.sync_status === 'failed') && !store.syncing
        ? <button type="button" onClick={() => { void store.retrySync() }} aria-label="Retry private photo sync"><AccentChip accent={violet}>RETRY SYNC</AccentChip></button>
        : <AccentChip accent={violet}>{store.syncing ? 'SYNCING' : store.photos.some((photo) => photo.sync_status === 'queued') ? 'QUEUED OFFLINE' : 'PRIVATE'}</AccentChip>} />

      <div className="space-y-5">
        <GlassCard accent={violet} className="overflow-hidden p-5 sm:p-7">
          <div className="grid items-center gap-5 sm:grid-cols-[1fr_auto]">
            <div>
              <p className="font-mono text-[10px] font-bold tracking-[0.18em] text-violet-700 uppercase">Evidence, not judgement</p>
              <h2 className="mt-2 font-display text-2xl font-bold text-ink">Make subtle progress visible.</h2>
              <div className="mt-4 flex flex-wrap gap-2 text-[10px] font-bold text-ink-soft"><span className="rounded-full bg-white/70 px-3 py-1.5">🔒 Per-user storage</span><span className="rounded-full bg-white/70 px-3 py-1.5">⌖ GPS stripped</span><span className="rounded-full bg-white/70 px-3 py-1.5">↔ Pose matching</span></div>
            </div>
            <GradientButton accent={violet} breathe onClick={begin} className="sm:min-w-44">Take progress photo</GradientButton>
          </div>
        </GlassCard>

        {store.photos.length === 0 ? (
          <GlassCard className="p-8 text-center">
            <div className="mx-auto grid h-20 w-20 place-items-center rounded-[2rem] bg-violet-500/10 text-violet-600"><CameraIcon className="h-9 w-9" /></div>
            <h2 className="mt-4 font-display text-lg font-bold text-ink">Your private timeline starts here</h2>
            <p className="mx-auto mt-2 max-w-md text-sm font-medium text-ink-soft">Take front, side and back photos under similar lighting. Every two to four weeks is enough to reveal trends without encouraging daily body checking.</p>
          </GlassCard>
        ) : (
          <>
            <div>
              <div className="mb-3 flex items-end justify-between gap-3">
                <div><h2 className="font-display text-lg font-bold text-ink">Private timeline</h2><p className="text-xs font-medium text-ink-soft">{store.photos.length} photo{store.photos.length === 1 ? '' : 's'} · newest first</p></div>
                {store.photos.length > 0 && (
                  <button type="button" onClick={() => selecting ? cancelCompareSelection() : setSelecting(true)} className={`shrink-0 rounded-full px-3 py-2 text-[10px] font-bold ${selecting ? 'bg-ink/8 text-ink-soft' : 'bg-violet-500 text-white shadow-sm'}`}>
                    {selecting ? t('Cancel') : t('Select photos')}
                  </button>
                )}
              </div>
              <GlassCard className="mb-3 flex items-center justify-between gap-3 p-3">
                <div className="min-w-0"><p className="text-xs font-bold text-ink">{t('Totals on photos')}</p><p className="mt-0.5 text-[10px] font-medium text-ink-soft">{t('Weight lifted, distance, sets, reps, water and strength gained up to each photo')}</p></div>
                <Toggle on={showTotals} onChange={setShowTotals} accent={violet} label={t('Totals on photos')} />
              </GlassCard>
              {selecting && (
                <GlassCard accent={violet} className="mb-3 flex items-center justify-between gap-3 p-3">
                  <div className="min-w-0 flex-1"><p className="text-xs font-bold text-ink">{t('Choose photos')}</p><p className="mt-0.5 truncate text-[10px] font-medium text-ink-soft">{compareIds.length} {t('selected · choose exactly 2 to compare')}</p></div>
                  <div className="flex shrink-0 items-center gap-2">
                    {compareIds.length > 0 && <button type="button" onClick={() => setDeleteSelectionConfirm(true)} className="rounded-xl border border-rose-200 bg-rose-50/70 px-3 py-2 text-[10px] font-bold text-rose-600">{t('Delete')}</button>}
                    <button type="button" disabled={comparisonPhotos.length !== 2 || compareIds.length !== 2} onClick={openComparison} className="rounded-xl bg-violet-500 px-4 py-2.5 text-xs font-bold text-white shadow-sm disabled:opacity-35">{t('Compare')}</button>
                  </div>
                </GlassCard>
              )}
              <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 md:grid-cols-4">
                {store.photos.map((photo) => {
                  const compareIndex = compareIds.indexOf(photo.id)
                  const chosen = compareIndex >= 0
                  return (
                  <button key={photo.id} type="button" aria-pressed={selecting ? chosen : undefined} onClick={() => selecting ? toggleComparePhoto(photo.id) : setSelected(photo)} className={`glass overflow-hidden rounded-3xl text-left transition ${chosen ? 'ring-2 ring-violet-500 ring-offset-2 ring-offset-transparent' : ''}`}>
                    <div className="relative aspect-[2/3] overflow-hidden bg-white/50"><PhotoImage photo={photo} thumbnail className="h-full w-full object-cover" />{selecting && <span className={`absolute top-2 left-2 grid h-7 w-7 place-items-center rounded-full border text-[10px] font-bold backdrop-blur ${chosen ? 'border-violet-300 bg-violet-500 text-white' : 'border-white/70 bg-black/25 text-white'}`}>{chosen ? compareIndex + 1 : ''}</span>}<span className="absolute right-2 bottom-2 rounded-full bg-black/45 px-2 py-1 text-[9px] font-bold text-white uppercase backdrop-blur">{progressPoseLabel(photo.pose, language)}</span></div>
                    <div className="p-3"><p className="font-mono text-[10px] font-bold text-ink">{formatProgressPhotoMoment(photo, language)}</p><p className="mt-1 truncate text-[10px] text-ink-faint">{photo.weight_kg ? `${photo.weight_kg} kg · ` : ''}{photo.sync_status}</p></div>
                  </button>
                )})}
              </div>
            </div>
          </>
        )}

        <details className="group glass overflow-hidden rounded-2xl border border-white/80 shadow-[0_12px_30px_-26px_rgba(24,24,32,.55)]">
          <summary className="flex min-h-12 cursor-pointer list-none items-center justify-between gap-3 px-4 text-xs font-bold text-ink marker:content-none">
            <span className="flex items-center gap-2"><span className="grid h-6 w-6 place-items-center rounded-full bg-emerald-500/10 text-[10px] text-emerald-700">⌁</span>{t('Privacy design')}</span>
            <span className="grid h-7 w-7 place-items-center rounded-full bg-ink/5 font-mono text-base text-ink-soft transition-transform group-open:rotate-45">+</span>
          </summary>
          <p className="border-t border-white/70 px-4 pt-3 pb-4 text-[11px] leading-relaxed font-medium text-ink-soft">{t('The bucket is private, paths begin with your authenticated user ID, and row-level policies require the same ID. The app requests short-lived signed URLs only after you open this page. Deleting removes both image objects and metadata.')}</p>
        </details>
      </div>

      {guide && (
        <div className="fixed inset-0 z-[90] grid place-items-end bg-black/45 px-3 pt-10 pb-[max(.75rem,env(safe-area-inset-bottom))] sm:place-items-center sm:p-4" style={{ WebkitBackdropFilter: 'blur(12px)', backdropFilter: 'blur(12px)' }} role="dialog" aria-modal="true">
          <GlassCard accent={violet} className="flex min-h-[78dvh] max-h-[94dvh] w-full max-w-lg flex-col overflow-y-auto p-5 sm:min-h-0 sm:p-6" style={{ background: 'linear-gradient(155deg, rgba(253,253,255,.985), rgba(246,245,252,.97))', WebkitBackdropFilter: 'blur(30px) saturate(120%)', backdropFilter: 'blur(30px) saturate(120%)' }}>
            <p className="font-mono text-[10px] font-bold tracking-[0.18em] text-violet-700 uppercase">{t('Before the camera opens')}</p>
            <h2 className="mt-2 font-display text-2xl font-bold text-ink">{t('Build a repeatable image')}</h2>
            <ol className="mt-6 space-y-4 text-sm font-semibold text-ink-soft">
              {[
                'Same room and similar light',
                'Camera around waist height',
                'Neutral stance, no forced flex',
                'Feet on the guide line',
              ].map((step, index) => (
                <li key={step} className="flex min-h-11 items-center gap-4 px-1">
                  <span className="grid h-9 w-9 shrink-0 place-items-center rounded-full bg-violet-500/12 font-mono text-xs font-black text-violet-700">{index + 1}</span>
                  <span className="leading-snug">{t(step)}</span>
                </li>
              ))}
            </ol>
            <div className="mt-6 flex gap-2">{(['front', 'side', 'back'] as const).map((value) => <button key={value} type="button" onClick={() => setPose(value)} className={`flex-1 rounded-xl px-3 py-2.5 text-xs font-bold uppercase ${pose === value ? 'bg-violet-500 text-white' : 'bg-white/70 text-ink-soft'}`}>{progressPoseLabel(value, language)}</button>)}</div>
            <div className="mt-3 grid grid-cols-3 gap-2" aria-label={t('Photo framing')}>
              {(['full', 'torso', 'free'] as const).map((value) => <button key={value} type="button" onClick={() => setFramingMode(value)} aria-pressed={framingMode === value} className={`rounded-xl px-2 py-2.5 text-[10px] font-bold uppercase ${framingMode === value ? 'bg-ink text-white' : 'bg-white/70 text-ink-soft'}`}>{t(value === 'full' ? 'Full body' : value === 'torso' ? 'Torso only' : 'Free')}</button>)}
            </div>
            <div className="mt-3 grid gap-2 sm:grid-cols-2"><input inputMode="decimal" value={weight} onChange={(event) => setWeight(event.target.value)} placeholder={t(weightUnit === 'lb' ? 'Weight lb (optional)' : 'Weight kg (optional)')} aria-invalid={weightProblem != null} className="rounded-xl bg-white/70 px-3 py-2.5 text-sm outline-none" /><input value={note} onChange={(event) => setNote(event.target.value)} placeholder={t('Short note (optional)')} className="rounded-xl bg-white/70 px-3 py-2.5 text-sm outline-none" /></div>
            {weightProblem && <p role="alert" className="mt-2 text-xs font-semibold text-red-700">{t(weightProblem)}</p>}
            <p className="mt-4 text-[10px] leading-relaxed font-medium text-ink-faint">{t('Camera access begins only after you confirm below. Nothing is uploaded until you review and save.')}</p>
            <div className="mt-auto flex gap-2 pt-5"><button type="button" onClick={() => setGuide(false)} className="rounded-2xl bg-white/75 px-4 py-3 text-sm font-bold text-ink">{t('Cancel')}</button><GradientButton accent={violet} onClick={openCamera} className="flex-1">{t('Got it, open camera')}</GradientButton></div>
          </GlassCard>
        </div>
      )}

      {camera && <Suspense fallback={null}><ProgressCamera initialPose={pose} initialFramingMode={framingMode} referenceUrl={referenceUrl} figures={captureFigures} onSave={saveCapture} onClose={() => setCamera(false)} /></Suspense>}

      {compareOpen && left && right && (
        <PhotoComparison
          left={left}
          right={right}
          between={between}
          includeTotals={showTotals}
          athleteName={nameText(data.profile?.display_name, t)}
          exportMode={resolveProgressExportMode(data.settings?.addons.comparison_export_mode)}
          photoUrls={{ ...store.thumbnailUrls, ...store.fullUrls }}
          fullPhotoUrls={store.fullUrls}
          ensurePhotoUrl={store.ensurePhotoUrl}
          onClose={() => setCompareOpen(false)}
        />
      )}

      {selected && (
        <div className="fixed inset-0 z-[85] flex flex-col bg-[#090a0f] text-white" role="dialog" aria-modal="true">
          <div className="flex items-center justify-between px-4 pt-[calc(1rem+env(safe-area-inset-top))] pb-3"><div><p className="font-mono text-xs font-bold">{formatProgressPhotoMoment(selected, language)} · {progressPoseLabel(selected.pose, language)}</p><p className="text-[10px] text-white/55">{selected.weight_kg ? `${selected.weight_kg} kg · ` : ''}{selected.sync_status}</p></div><button type="button" onClick={() => setSelected(null)} className="rounded-full bg-white/12 px-4 py-2 text-sm font-bold">Close</button></div>
          <div className="min-h-0 flex-1 overflow-hidden"><PhotoImage photo={selected} className="h-full w-full object-contain" /></div>
          <div className="px-4 pt-3 pb-[calc(1rem+env(safe-area-inset-bottom))]">{openedFigures.length > 0 && <div className="mb-3"><JourneyStrip figures={openedFigures} /></div>}<p className="text-xs text-white/70">{selected.note || 'No note'}</p>{deleteConfirm === selected.id ? <div className="mt-3 flex gap-2"><button type="button" onClick={() => { void store.deletePhoto(selected.id); setSelected(null); setDeleteConfirm(null) }} className="rounded-xl bg-red-600 px-4 py-2 text-xs font-bold">Delete forever</button><button type="button" onClick={() => setDeleteConfirm(null)} className="rounded-xl bg-white/12 px-4 py-2 text-xs font-bold">Cancel</button></div> : <button type="button" onClick={() => setDeleteConfirm(selected.id)} className="mt-3 text-xs font-bold text-red-300">Delete private photo</button>}</div>
        </div>
      )}

      {deleteSelectionConfirm && (
        <div className="fixed inset-0 z-[110] grid place-items-center bg-black/45 p-5 backdrop-blur-md" role="alertdialog" aria-modal="true" aria-label={t('Delete selected photos?')}>
          <div className="w-full max-w-xs rounded-[26px] border border-white/90 bg-white p-5 text-ink shadow-2xl">
            <h2 className="font-display text-lg font-black">{t('Delete selected photos?')}</h2>
            <p className="mt-2 text-xs leading-relaxed font-medium text-ink-soft">{t(`${compareIds.length} ${compareIds.length === 1 ? 'private photo' : 'private photos'} will be permanently removed.`)}</p>
            <div className="mt-5 flex gap-2"><button type="button" onClick={() => setDeleteSelectionConfirm(false)} className="flex-1 rounded-2xl bg-ink/5 px-4 py-3 text-xs font-bold">{t('Cancel')}</button><button type="button" onClick={() => void deleteSelectedPhotos()} className="flex-1 rounded-2xl bg-rose-600 px-4 py-3 text-xs font-bold text-white">{t('Delete')}</button></div>
          </div>
        </div>
      )}
    </div>
  )
}
