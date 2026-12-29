#!/usr/bin/env node
import assert from 'node:assert/strict'
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { basename, join, resolve, sep } from 'node:path'

import { Cdp, findBrowser, launchBrowser } from './verify_app_entry_rendered.mjs'

const args = process.argv.slice(2)
function valueFor(name) {
  const index = args.indexOf(name)
  return index >= 0 ? args[index + 1] : undefined
}

const base = valueFor('--base-url')
const screenshotDir = valueFor('--screenshot-dir')
assert.ok(base && screenshotDir, 'shop_proof_capture_arguments_required')
const baseUrl = new URL(base)
assert.ok(baseUrl.protocol === 'http:' && ['127.0.0.1', 'localhost'].includes(baseUrl.hostname),
  'shop_proof_capture_local_server_required')
const outputDir = resolve(screenshotDir)
const browserBin = findBrowser({ explicit: valueFor('--chromium') || process.env.CHROMIUM_BIN || '' })

const viewports = [
  { name: 'mobile', width: 390, height: 844, mobile: true },
  { name: 'desktop', width: 1280, height: 800, mobile: false },
  { name: 'tablet', width: 760, height: 800, mobile: false },
  { name: 'breakpoint', width: 1101, height: 800, mobile: false },
]

async function navigate(cdp, sessionId, url) {
  const loaded = new Promise((resolveLoaded, reject) => {
    let timer
    const off = cdp.on(sessionId, 'Page.loadEventFired', () => {
      off()
      clearTimeout(timer)
      resolveLoaded()
    })
    timer = setTimeout(() => {
      off()
      reject(new Error('shop_proof_navigation_timeout'))
    }, 20_000)
  })
  const navigation = await cdp.send('Page.navigate', { url }, sessionId)
  assert.ok(!navigation.errorText, 'shop_proof_navigation_failed')
  await loaded
}

async function captureCase(cdp, locale, viewport) {
  const { targetId } = await cdp.send('Target.createTarget', { url: 'about:blank' })
  const { sessionId } = await cdp.send('Target.attachToTarget', { targetId, flatten: true })
  try {
    await cdp.send('Page.enable', {}, sessionId)
    await cdp.send('Runtime.enable', {}, sessionId)
    await cdp.send('Emulation.setDeviceMetricsOverride', {
      width: viewport.width,
      height: viewport.height,
      deviceScaleFactor: 1,
      mobile: viewport.mobile,
    }, sessionId)
    const path = locale === 'en' ? '/shop/' : '/my/shop/'
    await navigate(cdp, sessionId, new URL(path, baseUrl).href)

    const response = await cdp.send('Runtime.evaluate', {
      expression: `(async () => {
        const proof = document.querySelector('.shop-checkout-visual')
        if (!proof) return { reason: 'proof_missing' }
        const mobileProof = proof.querySelector('.shop-mobile-proof')
        const expectedCount = getComputedStyle(mobileProof).display === 'none' ? 1 : 3
        const images = [...proof.querySelectorAll('img')]
          .filter(image => image.getClientRects().length > 0)
        let timeoutId
        const timed = new Promise(resolve => {
          timeoutId = setTimeout(() => resolve({ reason: 'decode_timeout' }), 5000)
        })
        const decoded = Promise.allSettled(images.map(image => image.decode()))
          .then(results => ({ results }))
        const outcome = await Promise.race([decoded, timed])
        clearTimeout(timeoutId)
        if (outcome.reason) return { reason: outcome.reason, count: images.length, expectedCount }
        return {
          count: images.length,
          expectedCount,
          decoded: outcome.results.every(result => result.status === 'fulfilled')
            && images.every(image => image.complete && image.naturalWidth >= 820 && image.naturalHeight >= 900),
        }
      })()`,
      returnByValue: true,
      awaitPromise: true,
    }, sessionId)
    assert.ok(!response.exceptionDetails, `shop_proof_page_exception:${locale}:${viewport.name}`)
    const proof = response.result?.value
    assert.equal(proof?.reason, undefined, `shop_proof_not_decoded:${locale}:${viewport.name}:${proof?.reason}`)
    assert.equal(proof.count, proof.expectedCount, `shop_proof_visible_image_count:${locale}:${viewport.name}`)
    assert.equal(proof.decoded, true, `shop_proof_not_decoded:${locale}:${viewport.name}`)

    const shot = await cdp.send('Page.captureScreenshot', {
      format: 'png',
      fromSurface: true,
      captureBeyondViewport: false,
      clip: { x: 0, y: 0, width: viewport.width, height: viewport.height, scale: 1 },
    }, sessionId)
    const image = Buffer.from(shot.data, 'base64')
    assert.ok(image.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10])),
      'shop_proof_capture_not_png')
    assert.equal(image.readUInt32BE(16), viewport.width, 'shop_proof_capture_width')
    assert.equal(image.readUInt32BE(20), viewport.height, 'shop_proof_capture_height')
    await writeFile(resolve(outputDir, `shop-${locale}-${viewport.name}.png`), image, { flag: 'wx' })
  } finally {
    await cdp.send('Target.closeTarget', { targetId }).catch(() => {})
  }
}

async function main() {
  await mkdir(outputDir, { recursive: true })
  const userDataDir = await mkdtemp(join(tmpdir(), 'supermega-public-shop-proof-'))
  let browser
  let cdp
  try {
    const started = await launchBrowser(browserBin, userDataDir)
    browser = started.browser
    cdp = await Cdp.connect(started.wsUrl)
    for (const locale of ['en', 'my']) {
      for (const viewport of viewports) await captureCase(cdp, locale, viewport)
    }
    console.log(JSON.stringify({ ok: true, contract: 'supermega.public-shop-proof-capture.v1', captures: 8 }))
  } finally {
    if (cdp) {
      await cdp.send('Browser.close', {}, '', 2_000).catch(() => {})
      await cdp.close().catch(() => {})
    }
    browser?.kill()
    const root = resolve(tmpdir())
    if (resolve(userDataDir).startsWith(`${root}${sep}`)
        && basename(userDataDir).startsWith('supermega-public-shop-proof-')) {
      await rm(userDataDir, { recursive: true, force: true }).catch(() => {})
    }
  }
}

main().catch(error => {
  console.error(error.stack || String(error))
  process.exitCode = 1
})
