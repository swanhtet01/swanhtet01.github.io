#!/usr/bin/env node
import assert from 'node:assert/strict'
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { resolve } from 'node:path'

import { Cdp, findBrowser, launchBrowser } from './verify_app_entry_rendered.mjs'

const args = process.argv.slice(2)
const valueFor = (name, fallback = '') => {
  const index = args.indexOf(name)
  return index >= 0 && args[index + 1] ? args[index + 1] : fallback
}

const baseUrl = new URL(valueFor('--base-url', 'http://127.0.0.1:4173/'))
const screenshotDir = resolve(valueFor('--screenshot-dir', ''))
if (!valueFor('--screenshot-dir')) throw new Error('screenshot_dir_required')
if (!['127.0.0.1', 'localhost'].includes(baseUrl.hostname) || baseUrl.protocol !== 'http:') {
  throw new Error('local_http_base_url_required')
}

const routes = [
  { name: 'home-en', path: '/', language: 'en', shop: '/shop/', contact: '/contact/', proofCount: 0, homeAction: 'Explore Shop' },
  { name: 'shop-en', path: '/shop/', language: 'en', shop: '/shop/', contact: '/contact/', proofCount: 1, contactAction: 'Contact us' },
  { name: 'contact-en', path: '/contact/', language: 'en', shop: '/shop/', contact: '/contact/', proofCount: 0 },
  { name: 'home-my', path: '/my/', language: 'my', shop: '/my/shop/', contact: '/my/contact/', proofCount: 0, homeAction: 'Shop ကို ကြည့်ရန်' },
  { name: 'shop-my', path: '/my/shop/', language: 'my', shop: '/my/shop/', contact: '/my/contact/', proofCount: 1, contactAction: 'ဆက်သွယ်ရန်' },
  { name: 'contact-my', path: '/my/contact/', language: 'my', shop: '/my/shop/', contact: '/my/contact/', proofCount: 0 },
]
const viewports = [
  { width: 390, height: 844, mobile: true },
  { width: 820, height: 1000, mobile: false },
  { width: 1280, height: 900, mobile: false },
]

async function evaluate(cdp, sessionId, expression) {
  const response = await cdp.send('Runtime.evaluate', {
    expression,
    returnByValue: true,
    awaitPromise: true,
  }, sessionId)
  if (response.exceptionDetails) throw new Error(response.exceptionDetails.text || 'page_evaluation_failed')
  return response.result.value
}

async function key(cdp, sessionId, keyName, code, keyCode) {
  for (const type of ['keyDown', 'keyUp']) {
    await cdp.send('Input.dispatchKeyEvent', {
      type,
      key: keyName,
      code,
      windowsVirtualKeyCode: keyCode,
      nativeVirtualKeyCode: keyCode,
    }, sessionId)
  }
}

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
      reject(new Error(`navigation_timeout:${url}`))
    }, 20_000)
  })
  await cdp.send('Page.navigate', { url }, sessionId)
  await loaded
}

function pngDimensions(payload) {
  assert.ok(payload.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10])), 'screenshot_png_signature')
  return { width: payload.readUInt32BE(16), height: payload.readUInt32BE(20) }
}

async function reviewCase(cdp, route, viewport) {
  const { targetId } = await cdp.send('Target.createTarget', { url: 'about:blank' })
  const { sessionId } = await cdp.send('Target.attachToTarget', { targetId, flatten: true })
  const errors = []
  const failedRequests = []
  const requestUrls = new Map()
  const disposers = []
  try {
    await cdp.send('Page.enable', {}, sessionId)
    await cdp.send('Runtime.enable', {}, sessionId)
    await cdp.send('Log.enable', {}, sessionId)
    await cdp.send('Network.enable', {}, sessionId)
    await cdp.send('Emulation.setDeviceMetricsOverride', {
      width: viewport.width,
      height: viewport.height,
      deviceScaleFactor: 1,
      mobile: viewport.mobile,
    }, sessionId)
    disposers.push(
      cdp.on(sessionId, 'Runtime.exceptionThrown', event => errors.push(event.exceptionDetails?.text || 'runtime_exception')),
      cdp.on(sessionId, 'Log.entryAdded', event => {
        if (event.entry?.level === 'error' && !/favicon/iu.test(event.entry.text || '')) errors.push(event.entry.text || 'browser_log_error')
      }),
      cdp.on(sessionId, 'Network.requestWillBeSent', event => requestUrls.set(event.requestId, String(event.request?.url || ''))),
      cdp.on(sessionId, 'Network.loadingFailed', event => {
        const url = requestUrls.get(event.requestId)
        if (url?.startsWith(baseUrl.origin)) failedRequests.push(url)
      }),
    )

    const url = new URL(route.path, baseUrl).href
    await navigate(cdp, sessionId, url)
    const state = await evaluate(cdp, sessionId, `(() => {
      const contactAction = document.querySelector('.shop-hero-actions .button.primary')
      const contactActionRect = contactAction?.getBoundingClientRect()
      const contactStatusRect = document.querySelector('.shop-hero-copy .home-status')?.getBoundingClientRect()
      const homeAction = document.querySelector('.home-entry-actions .button.primary')
      const homeContact = document.querySelector('.home-entry-actions .home-contact-link')
      return {
        language: document.documentElement.lang,
        innerWidth,
        scrollWidth: document.documentElement.scrollWidth,
        forms: document.querySelectorAll('form').length,
        shopHref: document.querySelector('nav.nav a[href="${route.shop}"]')?.getAttribute('href') || '',
        contactHref: document.querySelector('nav.nav a[href="${route.contact}"]')?.getAttribute('href') || '',
        contactActionHref: contactAction?.getAttribute('href') || '',
        contactActionText: contactAction?.textContent.trim() || '',
        contactActionTop: contactActionRect?.top ?? -1,
        contactActionBottom: contactActionRect?.bottom ?? -1,
        contactActionHeight: contactActionRect?.height ?? 0,
        contactActionWidth: contactActionRect?.width ?? 0,
        contactStatusGap: contactActionRect && contactStatusRect ? contactStatusRect.top - contactActionRect.bottom : -1,
        homeActionHref: homeAction?.getAttribute('href') || '',
        homeActionText: homeAction?.textContent.trim() || '',
        homeActionTop: homeAction?.getBoundingClientRect().top ?? -1,
        homeContactHref: homeContact?.getAttribute('href') || '',
        homeContactWidth: homeContact?.getBoundingClientRect().width ?? 0,
        homeContactHeight: homeContact?.getBoundingClientRect().height ?? 0,
        homeEntryCount: document.querySelectorAll('.home-product-entry').length,
        proofCount: document.querySelectorAll('.shop-checkout-visual').length,
      }
    })()`)
    assert.equal(state.language, route.language, 'document_language')
    assert.equal(state.innerWidth, viewport.width, 'viewport_width')
    assert.ok(state.scrollWidth <= viewport.width, `horizontal_overflow:${state.scrollWidth}`)
    assert.equal(state.forms, 0, 'unexpected_form')
    assert.equal(state.shopHref, route.shop, 'locale_matched_shop_link')
    assert.equal(state.contactHref, route.contact, 'locale_matched_contact_link')
    assert.equal(state.proofCount, route.proofCount, 'expected_product_capture_count')
    assert.equal(state.homeEntryCount, route.homeAction ? 1 : 0, 'company_entry_only_on_home')
    if (route.contactAction) {
      assert.equal(state.contactActionHref, route.contact, 'in_content_contact_link')
      assert.equal(state.contactActionText, route.contactAction, 'in_content_contact_label')
      assert.ok(state.contactActionTop > 0 && state.contactActionTop <= viewport.height, `in_content_contact_action_below_first_fold:${state.contactActionTop}`)
      assert.ok(state.contactActionBottom <= viewport.height, `in_content_contact_action_not_fully_visible:${state.contactActionBottom}`)
      assert.ok(state.contactActionHeight >= 44, `in_content_contact_action_too_small:${state.contactActionHeight}`)
      assert.ok(state.contactStatusGap >= 14 && state.contactStatusGap <= 20, `in_content_contact_status_spacing:${state.contactStatusGap}`)
      if (viewport.mobile) assert.ok(state.contactActionWidth >= viewport.width - 32, `mobile_contact_action_not_full_width:${state.contactActionWidth}`)
      else assert.ok(state.contactActionWidth >= 168 && state.contactActionWidth <= 320, `desktop_contact_action_width:${state.contactActionWidth}`)
    } else {
      assert.equal(state.contactActionHref, '', 'home_has_no_contact_funnel')
    }
    if (route.homeAction) {
      assert.equal(state.homeActionHref, route.shop, 'home_action_opens_locale_matched_shop')
      assert.equal(state.homeActionText, route.homeAction, 'home_action_describes_shop')
      assert.ok(state.homeActionTop > 0 && state.homeActionTop <= viewport.height, `home_action_below_first_fold:${state.homeActionTop}`)
      assert.equal(state.homeContactHref, route.contact, 'home_contact_opens_locale_matched_contact')
      assert.ok(state.homeContactWidth >= 44 && state.homeContactHeight >= 44, `home_contact_target_too_small:${state.homeContactWidth}x${state.homeContactHeight}`)
    } else {
      assert.equal(state.homeActionHref, '', 'shop_has_no_duplicate_home_action')
      assert.equal(state.homeContactHref, '', 'shop_has_no_home_contact_link')
    }

    await key(cdp, sessionId, 'Tab', 'Tab', 9)
    const firstFocus = await evaluate(cdp, sessionId, `(() => ({
      className: document.activeElement?.className || '',
      href: document.activeElement?.getAttribute?.('href') || '',
    }))()`)
    assert.match(String(firstFocus.className), /skip-link/, 'first_tab_reaches_skip_link')
    assert.equal(firstFocus.href, '#content', 'skip_link_target')
    await key(cdp, sessionId, 'Enter', 'Enter', 13)
    const skipResult = await evaluate(cdp, sessionId, `(() => ({
      hash: location.hash,
      targetVisible: Boolean(document.querySelector('#content')),
    }))()`)
    assert.equal(skipResult.hash, '#content', 'skip_link_activated')
    assert.equal(skipResult.targetVisible, true, 'skip_target_exists')

    await navigate(cdp, sessionId, url)
    const focusOrder = []
    for (let index = 0; index < 9; index += 1) {
      await key(cdp, sessionId, 'Tab', 'Tab', 9)
      focusOrder.push(await evaluate(cdp, sessionId, `(() => {
        const element = document.activeElement
        const rect = element?.getBoundingClientRect?.() || { width: 0, height: 0 }
        return {
          href: element?.getAttribute?.('href') || '',
          className: element?.className || '',
          width: rect.width,
          height: rect.height,
        }
      })()`))
    }
    assert.match(String(focusOrder[0].className), /skip-link/, 'focus_order_starts_with_skip_link')
    const englishLocaleIndex = focusOrder.findIndex(item => item.href === (route.language === 'my' ? route.path.replace(/^\/my/, '') || '/' : route.path))
    const myanmarLocaleIndex = focusOrder.findIndex(item => item.href === (route.language === 'my' ? route.path : route.path === '/' ? '/my/' : `/my${route.path}`))
    const primaryShopIndex = focusOrder.findIndex(item => item.href === route.shop && String(item.className).includes('nav-link'))
    assert.ok(englishLocaleIndex > 0 && myanmarLocaleIndex > 0 && englishLocaleIndex < primaryShopIndex && myanmarLocaleIndex < primaryShopIndex, 'locale_switch_precedes_primary_navigation')
    for (const item of focusOrder.filter(item => item.href)) {
      assert.ok(item.width >= 44 && item.height >= 44, `focus_target_too_small:${item.href}:${item.width}x${item.height}`)
    }

    const { contentSize } = await cdp.send('Page.getLayoutMetrics', {}, sessionId)
    const capture = await cdp.send('Page.captureScreenshot', {
      format: 'png',
      fromSurface: true,
      captureBeyondViewport: true,
      clip: { x: 0, y: 0, width: viewport.width, height: Math.ceil(contentSize.height), scale: 1 },
    }, sessionId)
    const payload = Buffer.from(capture.data, 'base64')
    const dimensions = pngDimensions(payload)
    assert.equal(dimensions.width, viewport.width, 'screenshot_width')
    assert.ok(dimensions.height >= viewport.height, 'screenshot_height')
    const screenshotName = `${route.name}-${viewport.width}.png`
    await writeFile(resolve(screenshotDir, screenshotName), payload, { flag: 'wx' })
    if (route.homeAction) {
      for (const path of [route.contact, route.language === 'my' ? '/my/privacy/' : '/privacy/']) {
        await navigate(cdp, sessionId, new URL(path, baseUrl).href)
        const secondaryLinks = await evaluate(cdp, sessionId, `(() => [...document.querySelectorAll('main a, footer a')].map(link => {
          const rect = link.getBoundingClientRect()
          return { href: link.getAttribute('href'), width: rect.width, height: rect.height }
        }))()`)
        assert.ok(secondaryLinks.length >= 3, `secondary_links_missing:${path}`)
        for (const link of secondaryLinks) {
          assert.ok(link.width >= 44 && link.height >= 44, `secondary_target_too_small:${path}:${link.href}:${link.width}x${link.height}`)
        }
      }
    }
    assert.deepEqual(errors, [], 'browser_errors')
    assert.deepEqual(failedRequests, [], 'failed_local_requests')
    return {
      route: route.path,
      language: route.language,
      viewport,
      screenshot: screenshotName,
      dimensions,
      focusOrder,
      primaryAction: route.contactAction
        ? { kind: 'contact', href: state.contactActionHref, text: state.contactActionText, top: state.contactActionTop, bottom: state.contactActionBottom, width: state.contactActionWidth, height: state.contactActionHeight, statusGap: state.contactStatusGap }
        : route.homeAction
          ? { kind: 'shop', href: state.homeActionHref, text: state.homeActionText, top: state.homeActionTop }
          : null,
    }
  } finally {
    for (const dispose of disposers) dispose()
    await cdp.send('Target.closeTarget', { targetId }).catch(() => {})
  }
}

async function main() {
  await mkdir(screenshotDir, { recursive: true })
  const browserBin = findBrowser({ explicit: valueFor('--chromium', process.env.CHROMIUM_BIN || '') })
  const userDataDir = await mkdtemp(resolve(tmpdir(), 'supermega-public-review-'))
  let browser
  let cdp
  try {
    const started = await launchBrowser(browserBin, userDataDir)
    browser = started.browser
    cdp = await Cdp.connect(started.wsUrl)
    const results = []
    for (const route of routes) {
      for (const viewport of viewports) results.push(await reviewCase(cdp, route, viewport))
    }
    const report = {
      ok: true,
      contract: 'supermega.public-site-private-visual-review.v1',
      baseUrl: baseUrl.origin,
      browser: (await cdp.send('Browser.getVersion')).product,
      cases: results,
      checks: results.length,
    }
    await writeFile(resolve(screenshotDir, 'review.json'), `${JSON.stringify(report, null, 2)}\n`, { flag: 'wx' })
    console.log(JSON.stringify({ ok: report.ok, contract: report.contract, browser: report.browser, checks: report.checks, screenshotDir }))
  } finally {
    if (cdp) {
      await cdp.send('Browser.close', {}, '', 2_000).catch(() => {})
      await cdp.close().catch(() => {})
    }
    browser?.kill()
    await rm(userDataDir, { recursive: true, force: true }).catch(() => {})
  }
}

main().catch(error => {
  console.error(JSON.stringify({ ok: false, contract: 'supermega.public-site-private-visual-review.v1', error: error.message }))
  process.exit(1)
})
