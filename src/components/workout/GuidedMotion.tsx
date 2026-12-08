import { useState } from 'react'
import { useReducedMotion } from 'framer-motion'
import { previewPhotoID } from '../../lib/guidedPreviewPhoto'
import { guidedFrame } from '../../lib/guidedMotion'
import type { Block } from '../../lib/playerTimeline'

const sheets = import.meta.glob<string>(
  '../../../ios/APEXNative/APEX/Resources/GuidedArtwork/*-motion.webp',
  { eager: true, import: 'default', query: '?url&no-inline' },
)

export function GuidedMotion({ block, elapsed }: { block: Extract<Block, { kind: 'set' }>; elapsed: number }) {
  const reduced = useReducedMotion()
  const id = previewPhotoID(block.exercise)
  const src = sheets[`../../../ios/APEXNative/APEX/Resources/GuidedArtwork/${id}-motion.webp`]
  if (!id || !src) return null
  const frame = guidedFrame(id, block, reduced ? 0 : elapsed)
  return frame == null ? null : <Pose key={src} src={src} frame={frame} />
}

function Pose({ src, frame }: { src: string; frame: number }) {
  const [aspect, setAspect] = useState<number>()
  return (
    <div aria-hidden className="mt-3 grid h-[clamp(100px,23svh,240px)] place-items-center [container-type:size]">
      <div className="relative overflow-hidden" style={{
        aspectRatio: aspect, width: aspect ? `min(100%, ${aspect * 100}cqh)` : 0,
      }}>
        <img src={src} alt="" className="absolute top-0 left-0 w-[400%] max-w-none"
          onLoad={({ currentTarget: img }) => setAspect(img.naturalWidth / (2 * img.naturalHeight))}
          style={{ transform: `translate(${-(frame % 4) * 25}%, ${-Math.floor(frame / 4) * 50}%)` }} />
      </div>
    </div>
  )
}
