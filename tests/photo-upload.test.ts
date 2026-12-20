import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { after, before, describe, it } from 'node:test'
import { setTimeout as delay } from 'node:timers/promises'
import { build } from 'vite'
import { launchChrome } from './fixtures/browser.ts'
import type { Browser } from '@playwright/test'

describe('browser progress photo uploads', () => {
  const size = 500 * 1024
  // Run FITR_SLOW_UPLOAD=1 to exercise the production 40 s idle timeout at 10 KiB/s.
  const full = process.env.FITR_SLOW_UPLOAD === '1'
  const timeout = full ? 20_000 : 400
  const transferMs = full ? 50_000 : 1_400
  let received = 0
  let browser: Browser
  let script: string
  let url: string
  const server = createServer(async (req, res) => {
    if (req.method !== 'POST') return res.end('<body></body>')
    if (req.url?.endsWith('/waiting.webp')) {
      req.resume()
      res.writeHead(200, { 'content-type': 'application/json' })
      const timer = setInterval(() => res.write(' '.repeat(2048)), 80)
      res.on('close', () => clearInterval(timer))
      return
    }
    try {
      for await (const chunk of req) {
        received += chunk.length
        await delay(chunk.length * transferMs / size)
      }
      res.end('{"Key":"apex-progress/user/photo.webp"}')
    } catch {
      // Closing the connection early is detected below by status and byte count.
      res.destroy()
    }
  })
  before(async () => {
    await new Promise<void>(resolve => server.listen(0, '127.0.0.1', resolve))
    const address = server.address()
    assert.ok(address && typeof address === 'object')
    url = `http://127.0.0.1:${address.port}/`
    const output = await build({
      configFile: false, envFile: false, logLevel: 'error',
      build: { write: false, lib: { entry: 'src/lib/boundedRead.ts', name: 'network', formats: ['iife'] } },
    })
    script = [output].flat()[0].output[0].code
    browser = await launchChrome()
  })
  after(async () => {
    await browser?.close()
    server.closeAllConnections()
    server.close()
  })
  async function upload(name: string, timeoutMs: number) {
    const page = await browser.newPage()
    await page.goto(url)
    await page.addScriptTag({ content: script })
    if (name === 'idle') await page.route('**/idle.webp', () => {}) // No request bytes reach the server.
    const result = await page.evaluate(async ({ name, size, timeoutMs }) => {
      const start = performance.now()
      let sentMs = -1
      const send = XMLHttpRequest.prototype.send
      XMLHttpRequest.prototype.send = function (body) {
        this.upload.addEventListener('load', () => { sentMs = Math.round(performance.now() - start) })
        return send.call(this, body)
      }
      const body = new Blob([new Uint8Array(size)], { type: 'image/webp' })
      const result = await Promise.race([
        window.network.boundedRead(`/storage/v1/object/apex-progress/user/${name}.webp`,
          { method: 'POST', body }, timeoutMs).then(response => response.status, error => error.name),
        new Promise(resolve => setTimeout(() => resolve('hung'), timeoutMs * 10 + 1_000)),
      ])
      return { result, sentMs, elapsedMs: Math.round(performance.now() - start) }
    }, { name, size, timeoutMs })
    await page.close()
    return result
  }

  it('keeps a buffered photo alive while a slow receiver is still reading', async t => {
    const photo = await upload('photo', timeout)
    t.diagnostic(JSON.stringify({ ...photo, received }))
    assert.equal(photo.result, 200)
    assert.equal(received, size)
    assert.ok(photo.sentMs >= 0 && photo.elapsedMs - photo.sentMs > timeout * 2)
  })

  it('aborts a request with no upload progress and bounds the final answer', async t => {
    const idle = await upload('idle', 200)
    const waiting = await upload('waiting', 200)
    t.diagnostic(JSON.stringify({ idle, waiting }))
    assert.equal(idle.sentMs, -1)
    assert.equal(idle.result, 'AbortError')
    assert.equal(waiting.result, 'AbortError')
    assert.ok(waiting.sentMs >= 0 && waiting.elapsedMs - waiting.sentMs >= 1_000)
  })
})
