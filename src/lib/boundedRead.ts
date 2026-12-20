function isStorageObjectUpload(method: string, path: string): boolean {
  if (!path.includes('/storage/v1/object/')) return false
  if (method === 'PUT') {
    return !/\/storage\/v1\/object\/(?:sign|list|info|move|copy)(?:\/|$)/.test(path)
  }
  if (method === 'POST') {
    return !/\/storage\/v1\/object\/(?:sign|upload\/sign|list|info|move|copy)(?:\/|$)/.test(path)
  }
  return false
}

function parseXHRHeaders(raw: string): Headers {
  const headers = new Headers()
  for (const line of raw.trim().split(/\r?\n/)) {
    const colon = line.indexOf(':')
    if (colon <= 0) continue
    headers.append(line.slice(0, colon).trim(), line.slice(colon + 1).trim())
  }
  return headers
}

async function uploadWithIdleTimeout(
  input: RequestInfo | URL,
  init: RequestInit | undefined,
  method: string,
  caller: AbortSignal | undefined,
  idleMs: number,
): Promise<Response> {
  const url = input instanceof Request ? input.url : String(input)
  // In browsers, XMLHttpRequest exposes upload byte progress so slow uplinks finish while hung uploads abort.
  if (typeof XMLHttpRequest !== 'undefined') {
    const body = init?.body ?? (input instanceof Request ? await input.blob() : null)
    return await new Promise<Response>((resolve, reject) => {
      const xhr = new XMLHttpRequest()
      let settled = false
      let timer: ReturnType<typeof setTimeout> | null = null
      const clearTimer = () => {
        if (timer !== null) {
          clearTimeout(timer)
          timer = null
        }
      }
      const onCallerAbort = () => {
        if (settled) return
        settled = true
        clearTimer()
        xhr.abort()
        reject(caller?.reason ?? new DOMException('Aborted', 'AbortError'))
      }
      const detachCaller = () => caller?.removeEventListener('abort', onCallerAbort)
      const armTimeout = (duration: number) => {
        if (settled) return
        clearTimer()
        timer = setTimeout(() => {
          if (settled) return
          settled = true
          detachCaller()
          xhr.abort()
          reject(new DOMException('The server stopped responding.', 'AbortError'))
        }, duration)
      }
      if (caller?.aborted) {
        onCallerAbort()
        return
      }
      caller?.addEventListener('abort', onCallerAbort, { once: true })
      xhr.open(method, url, true)
      xhr.responseType = 'arraybuffer'
      const headers = new Headers(input instanceof Request ? input.headers : undefined)
      if (init?.headers) new Headers(init.headers).forEach((value, key) => headers.set(key, value))
      headers.forEach((value, key) => {
        if (key.toLowerCase() !== 'content-length') xhr.setRequestHeader(key, value)
      })
      // XHR can finish buffering before the server has read the body. Give
      // the answer one longer deadline, even if response bytes keep trickling in.
      let sent = false
      const waitForAnswer = () => {
        if (sent) return
        sent = true
        armTimeout(idleMs * 3)
      }
      xhr.upload.onprogress = event => {
        if (event.lengthComputable && event.loaded === event.total) waitForAnswer()
        else if (!sent) armTimeout(idleMs)
      }
      xhr.upload.onload = waitForAnswer
      xhr.onload = () => {
        if (settled) return
        settled = true
        clearTimer()
        detachCaller()
        const status = xhr.status
        const bodyData = [204, 205, 304].includes(status) ? null : xhr.response
        resolve(new Response(bodyData, {
          status,
          statusText: xhr.statusText,
          headers: parseXHRHeaders(xhr.getAllResponseHeaders()),
        }))
      }
      xhr.onerror = () => {
        if (settled) return
        settled = true
        clearTimer()
        detachCaller()
        reject(new TypeError('Failed to fetch'))
      }
      xhr.onabort = () => {
        if (settled) return
        settled = true
        clearTimer()
        detachCaller()
        reject(new DOMException('The server stopped responding.', 'AbortError'))
      }
      armTimeout(idleMs)
      xhr.send(body as XMLHttpRequestBodyInit | null)
    })
  }

  // Non-browser runtime (e.g. Node tests): wrap streaming request bodies so every chunk resets the idle timer.
  const deadline = new AbortController()
  const onCallerAbort = () => deadline.abort(caller?.reason)
  if (caller?.aborted) onCallerAbort()
  else caller?.addEventListener('abort', onCallerAbort, { once: true })
  const detachCaller = () => caller?.removeEventListener('abort', onCallerAbort)
  let timer: ReturnType<typeof setTimeout> | null = null
  const resetIdle = () => {
    if (timer !== null) clearTimeout(timer)
    timer = setTimeout(() => {
      deadline.abort(new DOMException('The server stopped responding.', 'AbortError'))
    }, idleMs)
  }
  let trackedBody = init?.body
  if (trackedBody instanceof ReadableStream) {
    const reader = trackedBody.getReader()
    trackedBody = new ReadableStream({
      async pull(controller) {
        try {
          const chunk = await reader.read()
          resetIdle()
          if (chunk.done) controller.close()
          else controller.enqueue(chunk.value)
        } catch (error) {
          controller.error(error)
        }
      },
      cancel: reason => reader.cancel(reason),
    })
  }
  resetIdle()
  try {
    return await fetch(input, { ...init, body: trackedBody, signal: deadline.signal })
  } catch (error) {
    if (caller?.aborted || !deadline.signal.aborted) throw error
    throw deadline.signal.reason
  } finally {
    if (timer !== null) clearTimeout(timer)
    detachCaller()
  }
}

// Give a slow first byte more time on the second GET. AbortError also tells
// PostgREST not to restart our own retry loop. Never replay a write here.
export async function boundedRead(input: RequestInfo | URL, init?: RequestInit, timeoutMs = 20_000): Promise<Response> {
  const request = input instanceof Request ? input : undefined
  const method = (init?.method ?? request?.method ?? 'GET').toUpperCase()
  const path = (request?.url ?? String(input)).split('?')[0]
  const caller = init?.signal ?? request?.signal
  // Slow progress photo uploads can take longer than 40 s on poor uplinks,
  // so bound each idle gap instead of total duration while still aborting hung uploads.
  if (isStorageObjectUpload(method, path)) {
    return uploadWithIdleTimeout(input, init, method, caller, timeoutMs * 2)
  }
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
