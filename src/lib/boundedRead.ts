// Give a slow first byte more time on the second GET. AbortError also tells
// PostgREST not to restart our own retry loop. Never replay a write here.
export async function boundedRead(input: RequestInfo | URL, init?: RequestInit, timeoutMs = 20_000): Promise<Response> {
  const request = input instanceof Request ? input : undefined
  const method = (init?.method ?? request?.method ?? 'GET').toUpperCase()
  const path = (request?.url ?? String(input)).split('?')[0]
  // Slow progress photo uploads can legitimately take longer than 40 s on poor uplinks.
  if ((method === 'POST' || method === 'PUT')
    && path.includes('/storage/v1/object/')
    && !/\/storage\/v1\/object\/(?:sign|list|info)\//.test(path)) {
    return fetch(input, init)
  }
  const caller = init?.signal ?? request?.signal
  for (let attempt = 0; ; attempt++) {
    const deadline = new AbortController()
    const onCallerAbort = () => deadline.abort(caller?.reason)
    if (caller?.aborted) onCallerAbort()
    else caller?.addEventListener('abort', onCallerAbort, { once: true })
    const detachCaller = () => caller?.removeEventListener('abort', onCallerAbort)
    const timeout = () => deadline.abort(new DOMException('The server stopped responding.', 'AbortError'))
    const timer = setTimeout(timeout, timeoutMs * (method === 'GET' && !attempt ? 1 : 2))
    let streaming = false
    try {
      const response = await fetch(input, { ...init, signal: deadline.signal })
      // Chromium can expose an empty stream even for a bodyless PATCH response.
      if (!response.body || method === 'HEAD' || [0, 204, 205, 304].includes(response.status)) return response
      // A long page can take minutes. Bound each idle gap, not the total download.
      const reader = response.body.getReader()
      streaming = true
      return new Response(new ReadableStream({
        async pull(controller) {
          const idle = setTimeout(timeout, timeoutMs * 3)
          try {
            const chunk = await reader.read()
            if (chunk.done) {
              detachCaller()
              controller.close()
            } else {
              controller.enqueue(chunk.value)
            }
          } catch (error) {
            detachCaller()
            throw error
          } finally {
            clearTimeout(idle)
          }
        },
        cancel: reason => {
          detachCaller()
          return reader.cancel(reason)
        },
      }), response)
    } catch (error) {
      if (caller?.aborted || !deadline.signal.aborted) throw error
      if (attempt || method !== 'GET') throw deadline.signal.reason
    } finally {
      clearTimeout(timer)
      if (!streaming) detachCaller()
    }
  }
}
