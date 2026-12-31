/** The bell of a call, the one the iPhone rings: a real glockenspiel, docs/moment-sounds.md. A browser stays silent until somebody has
 * tapped on the page, so a tap has to open it. */

let bell: HTMLAudioElement | undefined, isOpen = false, isRinging = false
const LONG = 20_000

const found = (): HTMLAudioElement =>
  bell ??= Object.assign(new Audio(new URL('../../../ios/APEXNative/APEX/Resources/MomentSounds/week.m4a', import.meta.url).href), { loop: true })

/** Only inside a tap. False where this browser makes no sound. A call that waits already is heard from here on. */
export async function openBell(): Promise<boolean> {
  if (isOpen) return true
  try {
    const audio = found()
    audio.muted = true
    await audio.play()
    isOpen = true
    if (!isRinging) audio.pause()
    audio.muted = false
  } catch (problem) {
    // The answer to a call stops the bell this very tap has begun. It was allowed all the same.
    isOpen = (problem as Error).name === 'AbortError'
  }
  return isOpen
}

/** Rings for as long as on the iPhone. What it returns makes it quiet. */
export function ringBell(): () => void {
  const stop = () => { clearTimeout(timer); isRinging = false; bell?.pause() }, timer = setTimeout(stop, LONG)
  isRinging = true
  try {
    const audio = found()
    audio.muted = false
    audio.currentTime = 0
    audio.play().catch(() => {}) // Not before the first tap.
  } catch { /* This browser has no sound at all. */ }
  return stop
}
