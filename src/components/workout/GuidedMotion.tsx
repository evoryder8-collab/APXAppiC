import { useEffect, useState, type ReactElement } from 'react'
import { previewPhotoID } from '../../lib/guidedPreviewPhoto'
import { guidedFrame, showsExamplePace } from '../../lib/guidedMotion'
import { translateInterfaceText, useLanguage } from '../../lib/i18n'
import type { Block } from '../../lib/playerTimeline'
import { ExercisePreviewPhoto } from './ExercisePreviewPhoto'

const sheets = import.meta.glob<string>(
  '../../../ios/APEXNative/APEX/Resources/GuidedArtwork/*-motion.webp',
  { eager: true, import: 'default', query: '?url&no-inline' },
)

const motionPreference = typeof window === 'undefined' ? null : window.matchMedia('(prefers-reduced-motion: reduce)')

export function GuidedMotion({ block, elapsed }: { block: Extract<Block, { kind: 'set' }>; elapsed: number }) {
  const [reduced, setReduced] = useState(() => motionPreference?.matches ?? false)
  useEffect(() => {
    const sync = () => setReduced(motionPreference?.matches ?? false)
    motionPreference?.addEventListener('change', sync)
    sync()
    return () => motionPreference?.removeEventListener('change', sync)
  }, [])
  const { language } = useLanguage()
  const id = previewPhotoID(block.exercise)
  const src = sheets[`../../../ios/APEXNative/APEX/Resources/GuidedArtwork/${id}-motion.webp`]
  const frame = id && src ? guidedFrame(id, block, reduced ? 0 : elapsed) : null
  const still = <ExercisePreviewPhoto exercise={block.exercise} className="mx-auto mt-3 h-[clamp(100px,23svh,240px)] max-w-full" />
  const caption = id && showsExamplePace(id, block) ? translateInterfaceText('Example pace', language) : null
  return frame == null ? still : <Pose key={src} src={src} frame={frame} still={still} caption={caption} />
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
