let free = Promise.resolve(), lift = () => {}
if (typeof window !== 'undefined') {
  window.addEventListener('pointerdown', () => { lift(); free = new Promise((resolve) => { lift = resolve }) }, true)
  // The tap itself comes a moment after the finger has left.
  for (const end of ['pointerup', 'pointercancel']) window.addEventListener(end, () => setTimeout(lift, 100), true)
}

/** Waits until no finger is on the page. When a page moves between touch and lift, the browser drops the tap or gives it to the
 * thing that slid under the finger. */
export async function untouched(): Promise<void> {
  for (let seen; seen !== free;) await (seen = free)
}
