import { useEffect, useState, useRef, type ReactElement } from 'react'
import { useReducedMotion } from 'framer-motion'
import { postureCircuit, previewPhotoID } from '../../lib/guidedPreviewPhoto'
import { flyingLungePlayback, guidedFrame, isGuidedVideoSynchronized, shouldSeekGuidedVideo, showsExamplePace } from '../../lib/guidedMotion'
import postureClip from '../../../ios/APEXNative/APEX/Resources/GuidedArtwork/posture_wrist_circuit.mp4?url'
import flyingLungeClip from '../../../ios/APEXNative/APEX/Resources/GuidedArtwork/flying_lunge.mp4?url'
import { translateInterfaceText, useLanguage } from '../../lib/i18n'
import type { Block } from '../../lib/playerTimeline'
import { ExercisePreviewPhoto, previewPhotoURL } from './ExercisePreviewPhoto'

const sheets = import.meta.glob<string>(
  '../../../ios/APEXNative/APEX/Resources/GuidedArtwork/*-motion.webp',
  { eager: true, import: 'default', query: '?url&no-inline' },
)

const challengePhotos = import.meta.glob<string>(
  '../../../ios/APEXNative/APEX/Resources/GuidedArtwork/*-challenge.webp',
  { eager: true, import: 'default', query: '?url&no-inline' },
)
export function challengePose(id: string): string {
  return challengePhotos[`../../../ios/APEXNative/APEX/Resources/GuidedArtwork/${id}-challenge.webp`]
    ?? import.meta.env.BASE_URL + 'exercise-assets/' + id + '.png'
}

const motionPreference = typeof window === 'undefined' ? null : window.matchMedia('(prefers-reduced-motion: reduce)')

function GuidedVideo({ clip, poster, running, rate, seconds, loopSeconds, fallback, caption, name }: {
  clip: string; poster?: string; running: boolean; rate: number; seconds?: number; loopSeconds?: number; fallback: ReactElement; caption?: ReactElement | null; name: string
}) {
  const ref = useRef<HTMLVideoElement>(null)
  const [failed, setFailed] = useState(false)
  const [readyTick, setReadyTick] = useState(0)
  const [hasFrame, setHasFrame] = useState(false)
  const [synchronized, setSynchronized] = useState(false)
  const [stalled, setStalled] = useState(false)
  const playing = running && rate > 0
  useEffect(() => {
    const video = ref.current
    if (!poster || !hasFrame || !video) return
    // A normal loop seek finishes before the poster is needed.
    if (playing && !synchronized) {
      const timer = window.setTimeout(() => setStalled(true), 1250)
      return () => window.clearTimeout(timer)
    }
    if (!stalled || !synchronized) return
    // After a stall, currentTime can jump before the new frame reaches the screen.
    if (playing && video.requestVideoFrameCallback) {
      const frame = video.requestVideoFrameCallback(() => setStalled(false))
      return () => video.cancelVideoFrameCallback(frame)
    }
    setStalled(false)
  }, [playing, synchronized, stalled, hasFrame, poster])
  useEffect(() => {
    const video = ref.current
    if (!video) return
    if (video.readyState >= HTMLMediaElement.HAVE_CURRENT_DATA) setHasFrame(true)
    if (!playing) video.pause()
    if (seconds != null) {
      const buffered: Array<[number, number]> = []
      for (let i = 0; i < video.buffered.length; i++) buffered.push([video.buffered.start(i), video.buffered.end(i)])
      if (shouldSeekGuidedVideo({
        currentTime: video.currentTime,
        targetSeconds: seconds,
        playing,
        readyState: video.readyState,
        seeking: video.seeking,
        buffered,
      })) {
        video.currentTime = seconds
      }
    }
    if (playing) {
      video.playbackRate = Math.min(4, Math.max(0.25, rate))
      if (video.paused) void video.play().catch(error => {
        if (error.name !== 'AbortError') setFailed(true)
      })
    }
    setSynchronized(isGuidedVideoSynchronized({
      currentTime: video.currentTime,
      targetSeconds: seconds,
      readyState: video.readyState,
      seeking: video.seeking,
      loopSeconds,
    }))
  }, [playing, seconds, rate, loopSeconds, readyTick])
  if (failed) return fallback
  const bump = () => setReadyTick(n => n + 1)
  const showPoster = (!hasFrame || stalled) && Boolean(poster)
  return <>
    <div className="relative mx-auto mt-3 aspect-[4/3] h-[clamp(100px,23svh,240px)] max-w-full overflow-hidden rounded-2xl">
      <video ref={ref} muted playsInline loop disablePictureInPicture aria-label={name} src={clip} poster={poster}
        onLoadedData={bump}
        onCanPlay={bump}
        onCanPlayThrough={bump}
        onWaiting={bump}
        onStalled={bump}
        onSeeking={bump}
        onSeeked={bump}
        onTimeUpdate={bump}
        onError={() => setFailed(true)}
        className={`h-full w-full object-cover ${showPoster ? 'opacity-0' : ''}`} />
      {showPoster && <img src={poster} alt="" aria-hidden className="pointer-events-none absolute inset-0 h-full w-full object-cover" />}
    </div>
    {synchronized && !showPoster ? caption : null}
  </>
}

export function GuidedMotion({ block, elapsed, paused }: { block: Extract<Block, { kind: 'set' }>; elapsed: number; paused: boolean }) {
  const [reduced, setReduced] = useState(() => motionPreference?.matches ?? false)
  useEffect(() => {
    const sync = () => setReduced(motionPreference?.matches ?? false)
    motionPreference?.addEventListener('change', sync)
    sync()
    return () => motionPreference?.removeEventListener('change', sync)
  }, [])
  const { language } = useLanguage()
  const id = previewPhotoID(block.exercise)
  const poster = previewPhotoURL(block.exercise)
  const src = sheets[`../../../ios/APEXNative/APEX/Resources/GuidedArtwork/${id}-motion.webp`]
  const frame = id && src ? guidedFrame(id, block, reduced ? 0 : elapsed) : null
  const still = <ExercisePreviewPhoto exercise={block.exercise} className="mx-auto mt-3 h-[clamp(100px,23svh,240px)] max-w-full" />
  const caption = id && showsExamplePace(id, block) ? translateInterfaceText('Example pace', language) : null
  const pose = frame == null ? still : <Pose key={src} src={src} frame={frame} still={still} caption={caption} />
  if (id === postureCircuit.stem) {
    const { steps, secondsPerExample } = postureCircuit
    // Fifty 100 ms ticks can add up to just under five seconds.
    const clock = reduced ? Math.round(elapsed * 1000) / 1000 : elapsed
    const seconds = (Number.isFinite(clock) ? Math.max(0, clock) : 0) % (steps.length * secondsPerExample)
    const index = Math.floor(seconds / secondsPerExample)
    const step = <p className="mt-1 text-sm font-semibold text-ink-soft">{index + 1}/{steps.length} · {translateInterfaceText(steps[index], language)}</p>
    if (reduced) return <>{still}{step}</>
    return <GuidedVideo key={id} clip={postureClip} poster={poster} seconds={seconds} loopSeconds={steps.length * secondsPerExample} rate={1} running={!paused}
      name={block.exercise.name} fallback={still} caption={step} />
  }
  if (id !== 'flying_lunge' || reduced || frame == null) return pose
  const playback = caption ? { rate: 1, seconds: elapsed % 3.4 } : flyingLungePlayback(block, elapsed)
  return <GuidedVideo clip={flyingLungeClip} poster={poster} {...playback} loopSeconds={3.4} running={!paused} name={block.exercise.name}
    fallback={pose} caption={caption ? <p className="text-center text-xs text-ink-soft">{caption}</p> : null} />
}

function Pose({ src, frame, still, caption }: { src: string; frame: number; still: ReactElement; caption: string | null }) {
  const [aspect, setAspect] = useState<number | null | undefined>(undefined)
  if (aspect === null) return still
  return (
    <figure className="mt-3">
      <div aria-hidden className="grid h-[clamp(100px,23svh,240px)] place-items-center [container-type:size]">
        <div className="relative overflow-hidden" style={{
          aspectRatio: aspect, width: aspect ? `min(100%, ${aspect * 100}cqh)` : 0,
        }}>
          <img src={src} alt="" className="absolute top-0 left-0 w-[400%] max-w-none"
            onError={() => setAspect(null)}
            onLoad={({ currentTarget: img }) => setAspect(img.naturalWidth % 4 === 0 && img.naturalHeight % 2 === 0
              ? img.naturalWidth / (2 * img.naturalHeight) : null)}
            style={{ transform: `translate(${-(frame % 4) * 25}%, ${-Math.floor(frame / 4) * 50}%)` }} />
        </div>
      </div>
      {caption && aspect && <figcaption className="text-center text-xs text-ink-soft">{caption}</figcaption>}
    </figure>
  )
}

// Keep the preview clock local. Pausing, changing speed or closing the sheet never touches a workout.
export function ChallengeDemo({ id, name }: { id: string; name: string }) {
  const { language } = useLanguage()
  const t = (text: string) => translateInterfaceText(text, language)
  const reduced = useReducedMotion()
  const [play, setPlay] = useState<boolean>()
  const [slow, setSlow] = useState(false)
  const elapsed = useRef(0)
  const [frame, setFrame] = useState(() => guidedFrame(id, null, 0))
  const src = sheets[`../../../ios/APEXNative/APEX/Resources/GuidedArtwork/${id}-motion.webp`]
  const running = play ?? !reduced
  const animated = !!src && frame != null

  useEffect(() => {
    if (!animated || !running) return
    const started = performance.now()
    const offset = elapsed.current
    const timer = window.setInterval(() => {
      elapsed.current = offset + (performance.now() - started) / (slow ? 2000 : 1000)
      setFrame(guidedFrame(id, null, elapsed.current))
    }, 50)
    return () => clearInterval(timer)
  }, [id, animated, running, slow])

  const still = <img className="mx-auto mt-3 h-[clamp(155px,26svh,240px)] w-full object-contain" alt={name}
    src={challengePose(id)} />
  return (
    <div className="overflow-hidden rounded-[26px] bg-gradient-to-br from-[#f5f7ff] to-[#cfc9f2]">
      <div className="px-3 pb-3 drop-shadow-lg" role="img" aria-label={name}>
        {animated && id === 'flying_lunge'
          ? <GuidedVideo clip={flyingLungeClip} running={running} rate={slow ? 0.5 : 1} name={name} fallback={still} />
          : animated ? <Pose src={src} frame={frame} still={still} caption={null} /> : still}
      </div>
      {animated && <div className="flex items-center gap-2 bg-[#251d3d] p-1.5 font-bold">
        <button type="button" aria-label={running ? t('Pause') : t('Play demo')} onClick={() => setPlay(!running)}
          className="size-11 shrink-0 rounded-full text-lg">{running ? 'Ⅱ' : '▶'}</button>
        <span className="text-sm">{t('Example pace')}</span>
        <button type="button" aria-label={t('Playback speed')} aria-pressed={slow} onClick={() => setSlow(!slow)}
          className="ml-auto h-11 min-w-16 rounded-full bg-white/15 font-mono">{slow ? '0.5×' : '1×'}</button>
      </div>}
    </div>
  )
}
