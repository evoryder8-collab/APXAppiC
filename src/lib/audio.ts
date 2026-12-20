/* Voice announcements (Web Speech) + subtle WebAudio ticks for the player. */
import type { IntroLanguage } from './introLanguage'

let ctx: AudioContext | null = null

function audioCtx(): AudioContext | null {
  try {
    if (!ctx) ctx = new AudioContext()
    if (ctx.state === 'suspended') void ctx.resume()
    return ctx
  } catch {
    return null
  }
}

export function tick(kind: 'soft' | 'accent' = 'soft'): void {
  const ac = audioCtx()
  if (!ac) return
  const osc = ac.createOscillator()
  const gain = ac.createGain()
  osc.frequency.value = kind === 'accent' ? 880 : 620
  gain.gain.setValueAtTime(0.0001, ac.currentTime)
  gain.gain.exponentialRampToValueAtTime(kind === 'accent' ? 0.12 : 0.06, ac.currentTime + 0.012)
  gain.gain.exponentialRampToValueAtTime(0.0001, ac.currentTime + 0.14)
  osc.connect(gain).connect(ac.destination)
  osc.start()
  osc.stop(ac.currentTime + 0.16)
}

const VOICE_LANG: Record<IntroLanguage, string> = { en: 'en-US', ro: 'ro-RO', th: 'th-TH' }

export interface SpeakOptions {
  cancel?: boolean
  onEnd?: () => void
}

export function speak(text: string, language: IntroLanguage = 'en', options: SpeakOptions = {}): boolean {
  try {
    if (!('speechSynthesis' in window)) return false
    if (options.cancel !== false) window.speechSynthesis.cancel()
    const u = new SpeechSynthesisUtterance(text)
    u.lang = VOICE_LANG[language]
    const matchingVoice = window.speechSynthesis.getVoices().find((voice) => voice.lang.toLowerCase().startsWith(VOICE_LANG[language].slice(0, 2).toLowerCase()))
    if (matchingVoice) u.voice = matchingVoice
    u.rate = 1.05
    u.pitch = 1
    u.volume = 0.9
    if (options.onEnd) {
      u.onend = options.onEnd
      u.onerror = options.onEnd
    }
    window.speechSynthesis.speak(u)
    return true
  } catch {
    /* speech is a nicety, never an error */
    return false
  }
}

/** Each player owns one gate. Revisiting the same set still starts a new intro. */
export function createSetAnnouncementGate() {
  type Intro = { timer?: number }
  let pending: Intro | null = null

  function cancel() {
    if (pending?.timer != null) window.clearTimeout(pending.timer)
    pending = null
  }

  function begin(text: string, language: IntroLanguage, fallbackMs: number, onReady: () => void) {
    cancel()
    const intro: Intro = {}
    pending = intro
    const release = () => {
      // A cancelled utterance can report an error after its replacement starts.
      if (pending !== intro) return
      cancel()
      onReady()
    }
    if (!speak(text, language, { onEnd: release })) release()
    else if (pending === intro) intro.timer = window.setTimeout(release, fallbackMs)
  }

  return { begin, cancel }
}

export function stopSpeech(): void {
  try {
    window.speechSynthesis.cancel()
  } catch {
    /* noop */
  }
}
