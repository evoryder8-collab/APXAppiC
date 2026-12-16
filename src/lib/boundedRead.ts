// Retry only stalled reads. A long paginated history gets a fresh deadline per page.
export async function boundedRead(input: RequestInfo | URL, init?: RequestInit, timeoutMs = 20_000): Promise<Response> {
  const request = input instanceof Request ? input : undefined
  const method = init?.method ?? request?.method ?? 'GET'
  const url = request?.url ?? String(input)
  if (method !== 'GET' && !url.split('?')[0].endsWith('/rpc/coach_get_my_context')) return fetch(input, init)
  const caller = init?.signal ?? request?.signal
  for (let attempt = 0; ; attempt++) {
    const deadline = AbortSignal.timeout(timeoutMs)
    const signal = caller ? AbortSignal.any([caller, deadline]) : deadline
    try {
      return await fetch(input, { ...init, signal })
    } catch (error) {
      if (attempt || !deadline.aborted || caller?.aborted || method !== 'GET') throw error
    }
  }
}
