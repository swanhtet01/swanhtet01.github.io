import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { readFile } from 'node:fs/promises'
import { resolve } from 'node:path'
import { activeProductContracts } from '../showroom/src/core/product-visibility.ts'
import { publicAnchorHrefs } from './public_preview_profile.mjs'

const verifyCurrentHead = process.argv.includes('--current-head')
const configuredExpectedCommit = String(process.env.EXPECTED_RELEASE_COMMIT || '').trim().toLowerCase()

function readCurrentHead() {
  try {
    const commit = execFileSync('git', ['rev-parse', 'HEAD'], {
      cwd: resolve(import.meta.dirname, '..'),
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
      windowsHide: true,
    }).trim().toLowerCase()
    if (!/^[0-9a-f]{40}$/.test(commit)) throw new Error('invalid_commit')
    return commit
  } catch {
    throw new Error('current_head_commit_unavailable')
  }
}

const currentHeadCommit = verifyCurrentHead ? readCurrentHead() : ''
if (configuredExpectedCommit && currentHeadCommit && configuredExpectedCommit !== currentHeadCommit) {
  throw new Error('configured_expected_commit_differs_from_current_head')
}
const expectedCommit = configuredExpectedCommit || currentHeadCommit
const verificationScope = expectedCommit ? 'exact_release' : 'availability_and_contract'
const manifest = JSON.parse(await readFile(new URL('../site-manifest.json', import.meta.url), 'utf8'))
const publicProducts = activeProductContracts(manifest).filter(product => manifest.publicDiscoverableProductIds.includes(product.id))
const activeLandingPages = manifest.pages.filter(page => publicProducts.some(product => product.id === page.productId))
const declaredPublicRoutes = new Set([
  ...manifest.pages.map(page => page.route),
  ...manifest.publicLocaleRoutes.flatMap(pair => [pair.englishRoute, pair.myanmarRoute]),
])
const productionOrigin = new URL(manifest.release.productionDomain).origin
const baseUrl = String(process.env.PUBLIC_BASE_URL || manifest.release.productionDomain).replace(/\/$/, '')
const attempts = Number(process.env.PUBLIC_VERIFY_ATTEMPTS || (verifyCurrentHead ? 1 : 6))
const retryDelayMs = Number(process.env.PUBLIC_VERIFY_RETRY_MS || 5000)
const timeoutMs = Number(process.env.PUBLIC_VERIFY_TIMEOUT_MS || 15000)

function assert(condition, code, detail = {}) {
  if (!condition) throw new Error(`${code}:${JSON.stringify(detail)}`)
}

const intakeSurfacePattern = /<form\b|<button\b[^>]*type=["']submit|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|\bfetch\s*\(/i
  const responsePromisePattern = /(?:\b(?:we|supermega)\b.{0,48}\b(?:will|usually|aims? to|can)\b.{0,24}\b(?:reply|respond)\b)|(?:\b(?:reply|response)\b.{0,24}\b(?:within|in)\b)|(?:ပြန်ကြား|တုံ့ပြန်).{0,32}(?:မည်|ပေးမည်|အတွင်း)/i
  const truthfulMyPrivacyForwarding = 'မိတ္တူများသည် သင့်အီးမေးလ်ဝန်ဆောင်မှုပေးသူထံ၊ ထိုစာတိုက်ပုံးနှင့် ကုမ္ပဏီဘက်မှ ပြန်ကြားစာများ သို့မဟုတ် ကုမ္ပဏီအတွင်း ပြန်လည်ပို့စာများတွင် ကျန်ရှိနိုင်ပါသည်။'

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms))
}

function url(path, origin = baseUrl) {
  return new URL(path, `${origin}/`).href
}

function parseCspDirectives(value) {
  const directives = new Map()
  let duplicate = false
  for (const segment of value.split(';')) {
    const tokens = segment.trim().split(/\s+/).filter(Boolean)
    if (!tokens.length) continue
    const name = tokens.shift().toLowerCase()
    if (directives.has(name)) duplicate = true
    else directives.set(name, tokens)
  }
  return { directives, duplicate }
}

function exactDirective(directives, name, expected) {
  const actual = directives.get(name)
  return Array.isArray(actual)
    && actual.length === expected.length
    && actual.every((token, index) => token === expected[index])
}

function verifyPageScripts(html, route) {
  const openings = html.match(/<script\b/gi) || []
  const elements = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi)]
  assert(elements.length === openings.length, 'page_script_element_wrong', {
    route,
    reason: 'unmatched_script_element',
    openings: openings.length,
    elements: elements.length,
  })

  let observabilityBootstraps = 0
  for (const [, rawAttributes, body] of elements) {
    const attributes = rawAttributes.trim()
    if (attributes === 'src="/vercel-insights.js"') {
      assert(body.trim() === '', 'page_script_element_wrong', {
        route,
        reason: 'external_script_body_present',
      })
      observabilityBootstraps += 1
      continue
    }
    if (attributes === 'type="application/ld+json"') {
      try {
        JSON.parse(body)
      } catch {
        assert(false, 'structured_data_not_json', { route })
      }
      continue
    }
    assert(false, attributes.includes('src=')
      ? 'page_script_element_wrong'
      : 'page_inline_executable_script_present', { route, attributes })
  }

  assert(observabilityBootstraps === 1, 'page_script_element_wrong', {
    route,
    reason: 'observability_bootstrap_count',
    actual: observabilityBootstraps,
    expected: 1,
  })
  assert(!/<[a-z][^>]*\s+on[a-z0-9_:-]+\s*=/i.test(html), 'page_inline_event_handler_present', { route })
  assert(!/\b(?:href|src|action|formaction)\s*=\s*["']\s*javascript:/i.test(html), 'page_javascript_url_present', { route })
}

function verifyPageLinks(html, route) {
  const openings = html.match(/<a\b/gi) || []
  const links = [...html.matchAll(/<a\b[^>]*\bhref\s*=\s*(["'])(.*?)\1[^>]*>/gi)]
  assert(links.length === openings.length, 'page_link_unavailable', {
    route,
    reason: 'anchor_without_quoted_href',
    openings: openings.length,
    links: links.length,
  })

  for (const [, , href] of links) {
    if (href.startsWith('mailto:')) {
      assert(href === 'mailto:swanhtet@supermega.dev'
        && ['/contact/', '/my/contact/', '/privacy/', '/my/privacy/'].includes(route), 'closed_intake_link_present', { route, href })
      continue
    }
    let target
    try {
      target = new URL(href, new URL(route, `${productionOrigin}/`))
    } catch {
      assert(false, 'page_link_unavailable', { route, href, reason: 'invalid_url' })
    }
    assert(target.origin === productionOrigin
      && declaredPublicRoutes.has(target.pathname)
      && target.search === ''
      && (target.hash === '' || (href === '#content' && target.hash === '#content')), 'page_link_unavailable', {
      route,
      href,
      target: target.href,
    })
  }
}

async function request(path, options = {}) {
  return fetch(url(path, options.origin), {
    redirect: options.redirect || 'error',
    cache: 'no-store',
    headers: {
      accept: options.accept || 'text/html,application/json',
      'cache-control': 'no-cache',
      pragma: 'no-cache',
      'user-agent': 'SuperMegaVerifiedRelease/2.0',
    },
    signal: AbortSignal.timeout(timeoutMs),
  })
}

async function readPage(route) {
  const response = await request(route)
  assert(response.status === 200, 'page_http_error', { route, status: response.status })
  const csp = response.headers.get('content-security-policy') || ''
  const { directives, duplicate } = parseCspDirectives(csp)
  assert(!duplicate
    && exactDirective(directives, 'script-src', ["'self'"])
    && exactDirective(directives, 'script-src-attr', ["'none'"])
    && !directives.has('script-src-elem')
    && csp.includes("default-src 'self'")
    && csp.includes("frame-ancestors 'none'")
    && csp.includes("style-src-attr 'none'")
    && /style-src 'self' 'sha256-[A-Za-z0-9+/=]+'/.test(csp)
    && !csp.includes("'unsafe-inline'")
    && !csp.includes("'unsafe-eval'"), 'page_csp_wrong', { route, csp })
  for (const [name, value] of Object.entries({ 'cross-origin-opener-policy': 'same-origin', 'cross-origin-resource-policy': 'same-origin', 'permissions-policy': 'camera=(), microphone=(), geolocation=(), payment=(), usb=()', 'referrer-policy': 'no-referrer', 'x-content-type-options': 'nosniff', 'x-frame-options': 'DENY' })) {
    assert(response.headers.get(name) === value, 'page_security_header_wrong', { route, name, expected: value, actual: response.headers.get(name) })
  }
  const html = await response.text()
  verifyPageScripts(html, route)
  assert(!html.includes('href="https://app.supermega.dev/login"'), 'unavailable_login_exposed', { route })
  const myanmar = route.startsWith('/my/')
  for (const token of [
    `meta name="supermega-brand-version" content="${manifest.brand.version}"`,
    `meta name="supermega-context-version" content="${manifest.contextVersion}"`,
    myanmar ? '<a class="brand" href="/my/" aria-label="SuperMega ပင်မစာမျက်နှာ">' : '<a class="brand" href="/" aria-label="SuperMega home">',
    myanmar ? 'href="/my/privacy/">ကိုယ်ရေးအချက်အလက်</a>' : 'href="/privacy/">Privacy</a>',
  ]) assert(html.includes(token), 'page_shared_contract_missing', { route, token })
  const contactRouteToken = myanmar ? 'href="/my/contact/">ဆက်သွယ်ရန်</a>' : 'href="/contact/">Contact</a>'
  assert(html.includes(contactRouteToken), 'page_contact_route_missing', { route, token: contactRouteToken })
  for (const token of manifest.retiredPublicNames) assert(!html.toLowerCase().includes(token.toLowerCase()), 'retired_context_live', { route, token })
  verifyPageLinks(html, route)
  return html
}

async function readJson(path) {
  const response = await request(path, { accept: 'application/json' })
  assert(response.status === 200, 'json_http_error', { path, status: response.status })
  return { body: await response.json(), headers: response.headers }
}

async function verifyRedirect(path, destination) {
  const response = await request(path, { redirect: 'manual' })
  assert(response.status === 308, 'redirect_status_wrong', { path, status: response.status })
  const location = response.headers.get('location') || ''
  const expected = destination.startsWith('http') ? destination : url(destination)
  const actual = location.startsWith('http') ? location : url(location)
  assert(actual === expected, 'redirect_destination_wrong', { path, expected, actual })
}

// Pages marked liveGate: "post-release" ship with a release, so before that release is
// promoted the deployed site legitimately serves a redirect or 404 for them. Without an
// exact expected commit (availability scope) those routes are skipped while pending; the
// post-deploy release verification always runs with EXPECTED_RELEASE_COMMIT set, which
// asserts every manifest page — including gated landing pages — against the promoted build.
async function readPageOrPending(page, pendingRoutes) {
  if (page.liveGate === 'post-release' && !expectedCommit) {
    const probe = await request(page.route, { redirect: 'manual' })
    if (probe.status !== 200) {
      pendingRoutes.add(page.route)
      return [page.route, null]
    }
  }
  return [page.route, await readPage(page.route)]
}

async function verifyOnce() {
  const pendingRoutes = new Set()
  const englishPageResults = await Promise.all(manifest.pages.map(async (page) => readPageOrPending(page, pendingRoutes)))
  const myanmarRoutes = manifest.publicLocaleRoutes.filter(pair => !pair.noindex).map(pair => pair.myanmarRoute)
  const myanmarPageResults = await Promise.all(myanmarRoutes.map(async route => [route, await readPage(route)]))
  const pageResults = [...englishPageResults, ...myanmarPageResults]
  const pages = new Map(pageResults)
  assert(pages.get('/')?.includes('Business software for Myanmar.'), 'homepage_headline_wrong')
  assert(!pages.get('/')?.includes('href="https://app.supermega.dev/login"'), 'unavailable_login_exposed')
  const homepage = pages.get('/') || ''
  const shopClosedStatus = 'Shop is in development. Pilot access is not open.'
  const homepageClosedStatus = '<p class="home-status">Pilot access is not open.</p>'
  assert(homepage.includes(homepageClosedStatus), 'homepage_shop_status_missing')
  for (const [route, action] of [
    ['/', '<a class="button primary" href="/shop/">Explore Shop</a>'],
    ['/my/', '<a class="button primary" href="/my/shop/">Shop ကို ကြည့်ရန်</a>'],
  ]) assert(pages.get(route)?.includes(action), 'homepage_shop_action_missing', { route, action })
  for (const route of ['/', '/my/']) {
    const main = pages.get(route)?.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
    const contact = route === '/' ? '/contact/' : '/my/contact/'
    const isMyanmar = route === '/my/'
    assert(main.includes('class="editorial-hero home-identity"')
      && main.includes('class="home-product-entry journey-panel"')
      && main.includes('id="home-shop-entry"')
      && !main.includes('home-contact-link')
      && !main.includes(`href="${contact}"`)
      && (main.match(/class="home-workflow-index"/g) || []).length === 1
      && (main.match(/class="home-index-list"/g) || []).length === 1
      && (main.match(/<li\b/g) || []).length === 3
      && (main.match(/<picture\b|<img\b/g) || []).length === 0
      && !/shop-hero-proof|shop-mobile-sale|shop-checkout-820|shop-checkout-1200/.test(main)
      && main.includes(isMyanmar
        ? '<h1>ရောင်းချပုံ မတူသလို POS လည်း ကိုက်ညီသင့်ပါသည်။</h1>'
        : '<h1>Selling happens differently. Your POS should, too.</h1>')
      && main.includes(isMyanmar
          ? '<p class="home-job">SuperMega သည် မြန်မာနိုင်ငံရှိ ဆိုင်များ၊ ကဖေးများနှင့် ဝန်ဆောင်မှုလုပ်ငန်းများအတွက် POS ထုတ်ကုန်တစ်ခုကို တည်ဆောက်နေပါသည်။</p>'
          : '<p class="home-job">SuperMega is building one point-of-sale product for Myanmar shops, cafés and service businesses.</p>')
      && main.includes(isMyanmar
          ? '<p class="home-status">စမ်းသပ်အသုံးပြုခွင့်ကို ယခု မဖွင့်သေးပါ။</p>'
          : '<p class="home-status">Pilot access is not open.</p>')
      && main.includes(isMyanmar
          ? 'ဆိုင်ကောင်တာနမူနာကို သရုပ်ပြရန် ပြထားပြီး ကဖေးနှင့် ဝန်ဆောင်မှုလုပ်ငန်းပုံစံများကို ဖွံ့ဖြိုးနေဆဲဖြစ်သည်။'
          : 'Shop is an illustrative counter preview. Café and Service templates are in development.')
      && main.indexOf('class="home-job"') < main.indexOf('class="home-workflow-index"')
      && main.indexOf('class="home-workflow-index"') < main.indexOf('id="home-shop-entry"'), 'homepage_company_product_distinction_missing', { route })
  }
  assert(!/href="\/(?:website|ecommerce|plant)\//.test(homepage), 'internal_product_link_marketed')
  const shop = publicProducts.find(product => product.id === 'shop')
  const shopAction = `href="${shop.primaryCta.url}">${shop.primaryCta.label}</a>`
  for (const product of publicProducts) {
    const landingRoute = `/${product.id}/`
    const landing = pages.get(landingRoute)
    if (pendingRoutes.has(landingRoute) || landing == null) continue
    assert(landing.includes('class="platform-image shop-checkout-visual"'), 'landing_headline_missing', { product: product.id })
    assert(!landing.includes('href="https://app.supermega.dev/login"'), 'landing_unavailable_login_exposed', { product: product.id })
    assert(!landing.includes(shopAction), 'retired_shop_action_present')
    assert(landing.includes(shopClosedStatus), 'landing_status_missing', { product: product.id })
  }
  for (const [route, headline] of [
    ['/shop/', 'A Shop counter preview.'],
    ['/my/shop/', 'Shop ကောင်တာ နမူနာမြင်ကွင်း'],
  ]) {
    const landing = pages.get(route)
    if (landing != null) assert(landing.includes(`<h1>${headline}</h1>`), 'landing_preview_scope_missing', { route })
  }
  for (const [route, contactRoute, closedStatus] of [
    ['/shop/', '/contact/', shopClosedStatus],
    ['/my/shop/', '/my/contact/', 'Shop ကို ဖွံ့ဖြိုးနေဆဲဖြစ်သည်။ စမ်းသပ်အသုံးပြုခွင့်ကို ယခု မဖွင့်သေးပါ။'],
  ]) {
    const landing = pages.get(route)
    const main = landing?.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
    if (landing != null) assert(main.includes(closedStatus)
      && !main.includes(`href="${contactRoute}"`)
      && !main.includes('class="shop-contact-link"')
      && !main.includes('?product=shop')
      && !intakeSurfacePattern.test(main), 'landing_closed_intake_boundary_missing', { route })
  }
  for (const product of manifest.customerProducts.filter(product => !publicProducts.includes(product))) {
    assert(!homepage.includes(`href="/${product.id}/"`) && !homepage.includes(`product=${product.id}`), 'retired_product_marketed', { product: product.id })
    const retained = pages.get(`/${product.id}/`)
    const internalCopy = product.id === 'plant' ? 'This product is not offered for new setup.' : 'not a current product offer'
    if (retained != null) assert(retained.includes('content="noindex,nofollow"') && retained.includes(internalCopy) && !/"@type"\s*:\s*"Product"/.test(retained), 'retired_product_boundary_missing', { product: product.id })
  }
  for (const internalLabel of ['SuperMega HQ', 'One next action for the company', 'Gated R&amp;D']) assert(!pages.get('/')?.includes(internalLabel), 'internal_system_exposed', { internalLabel })
  assert(pages.get('/')?.includes('href="/privacy/"'), 'privacy_navigation_missing')
  const contactPages = [
    ['/contact/', [
      '<h1>Get in touch.</h1>',
      'class="contact-closed journey-panel"',
      'This website isn’t taking pilot applications or support requests.',
      '<a class="button primary contact-email" href="mailto:swanhtet@supermega.dev">Open email draft</a>',
      'Nothing is sent until you press Send in your email app.',
      'href="/privacy/">Privacy notice</a>',
    ]],
    ['/my/contact/', [
      '<h1>ဆက်သွယ်လိုက်ပါ။</h1>',
      'class="contact-closed journey-panel"',
      'ဤဝဘ်ဆိုက်မှ စမ်းသပ်အသုံးပြုခွင့် လျှောက်ထားမှုများ သို့မဟုတ် အကူအညီတောင်းဆိုမှုများကို လက်မခံသေးပါ။',
      '<a class="button primary contact-email" href="mailto:swanhtet@supermega.dev">အီးမေးလ်မူကြမ်းဖွင့်ရန်</a>',
      'သင့်အီးမေးလ်အက်ပ်တွင် “ပို့ရန်” ကိုနှိပ်မှသာ စာပို့မည်။',
      'href="/my/privacy/">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်</a>',
    ]],
  ]
  for (const [route, required] of contactPages) {
    const contactPage = pages.get(route) || ''
    const contactMain = contactPage.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
    for (const token of required) assert(contactMain.includes(token), 'contact_closed_contract_missing', { route, token })
    const mailtoLinks = publicAnchorHrefs(contactPage).filter(href => /^mailto:/i.test(href))
    const mainMailtoLinks = publicAnchorHrefs(contactMain).filter(href => /^mailto:/i.test(href))
    assert(mailtoLinks.length === 1 && mailtoLinks[0] === 'mailto:swanhtet@supermega.dev'
      && mainMailtoLinks.length === 1 && mainMailtoLinks[0] === mailtoLinks[0], 'contact_mailto_wrong', { route })
    assert(!intakeSurfacePattern.test(contactPage), 'contact_intake_surface_present', { route })
    assert(!responsePromisePattern.test(contactPage), 'public_response_promise_present', { route })
    assert(!/business workflow|workflow you want to improve|Tell us a little about your business|which company workflow should run better|သင့်လုပ်ငန်းစဉ်|သင့်လုပ်ငန်းနှင့် လိုအပ်ချက်/.test(contactPage), 'contact_broad_scope_present', { route })
  }
  const contactPage = pages.get('/contact/') || ''
  for (const token of ['Request managed company intelligence.', "submit.textContent='Request managed pilot'", 'managedIntelligenceRequest']) {
    assert(!contactPage.includes(token), 'retired_managed_pilot_pitch_present', { token })
  }
  const privacyPages = [
    ['/privacy/', [
      'This site is configured to use Vercel Web Analytics and Speed Insights on the production domains for page visits and site performance.',
      'If these tools run, Vercel may add the time of a visit, referrer, approximate location, browser, operating system and device information to its reports.',
      'Choosing the email link opens a draft in your email app; the message is sent only after you press Send.',
      'For a privacy question, email the SuperMega company mailbox directly.',
      '<a href="mailto:swanhtet@supermega.dev">Open privacy email draft</a>',
    ]],
    ['/my/privacy/', [
      'Vercel Web Analytics နှင့် Speed Insights အသုံးပြုနိုင်အောင် စီစဉ်ထားပါသည်။',
      'အီးမေးလ်လင့်ခ်ကို ရွေးချယ်ပါက သင့်အီးမေးလ်အက်ပ်တွင် မူကြမ်းတစ်စောင် ဖွင့်ပါမည်။',
      'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ မေးခွန်းရှိပါက SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ တိုက်ရိုက် အီးမေးလ်ပို့ပါ။',
      '<a href="mailto:swanhtet@supermega.dev">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အီးမေးလ်မူကြမ်းဖွင့်ရန်</a>',
    ]],
  ]
  for (const [route, required] of privacyPages) {
    const privacyPage = pages.get(route) || ''
    const privacyMain = privacyPage.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
    for (const token of required) assert(privacyMain.includes(token), 'privacy_closed_contract_missing', { route, token })
    const mailtoLinks = publicAnchorHrefs(privacyPage).filter(href => /^mailto:/i.test(href))
    const mainMailtoLinks = publicAnchorHrefs(privacyMain).filter(href => /^mailto:/i.test(href))
    assert(mailtoLinks.length === 1 && mailtoLinks[0] === 'mailto:swanhtet@supermega.dev'
      && mainMailtoLinks.length === 1 && mainMailtoLinks[0] === mailtoLinks[0], 'privacy_mailto_wrong', { route })
    assert(!intakeSurfacePattern.test(privacyPage)
      && !/<a class="button primary" href="\/(?:my\/)?contact\/">/.test(privacyPage), 'privacy_intake_surface_present', { route })
    assert(!responsePromisePattern.test(route === '/my/privacy/'
      ? privacyPage.replace(truthfulMyPrivacyForwarding, '') : privacyPage), 'public_response_promise_present', { route })
  }
  const privacyHtml = privacyPages.map(([route]) => pages.get(route) || '').join('\n')
  assert(!/How the public site measures visits|အများပြည်သူသုံး ဝဘ်ဆိုက်က လာရောက်ကြည့်ရှုမှုများကို တိုင်းတာပုံ|The public site uses Vercel Web Analytics|handle delivery to the SuperMega company mailbox|SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ ပို့ဆောင်ပါသည်။|seven English page paths|Core Web Vitals|Source code or a reachable script|No response time is promised|အင်္ဂလိပ်စာမျက်နှာလမ်းကြောင်း ခုနစ်ခု|ပြန်ကြားမည့်အချိန်ကို ကတိမပေးပါ။|telemetry/.test(privacyHtml), 'privacy_unverified_or_editorial_claim_present')
  assert(!/\b[0-9]+\s*(?:minutes?|hours?|days?|weeks?|months?|years?)\b|[0-9၀-၉]+\s*(?:မိနစ်|နာရီ|ရက်|ပတ်|လ|နှစ်)/i.test(privacyHtml), 'unsupported_contact_retention_duration_present')
  assert(!/\b(?:messages?|copies?)\s+(?:will|are)\s+(?:be\s+)?(?:redacted|deleted)\b|(?:ဖုံးကွယ်|ဖျက်).{0,24}(?:ပေးမည်|ပြုမည်)/i.test(privacyHtml), 'unsupported_contact_deletion_promise_present')

  // The share-and-schema surface (og-card asset, og:image/twitter metadata,
  // JSON-LD structured data, skip-to-content link) ships with a release, exactly
  // like liveGate: "post-release" landing pages above: before that release is
  // promoted the deployed site legitimately serves pages without it. Without an
  // exact expected commit (availability scope) the surface is probed and skipped
  // while pending; the post-deploy release verification always runs with
  // EXPECTED_RELEASE_COMMIT set, which asserts the full surface.
  const pendingFeatures = new Set()
  const shareImage = new URL('/og-card.png', `${manifest.release.productionDomain}/`).href
  const shareSchemaLive = (pages.get('/') || '').includes('/og-card.png')
  if (!shareSchemaLive && !expectedCommit) {
    pendingFeatures.add('share-and-schema')
  } else {
    const jsonLdSchemas = (html, route) => [...html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)].map((match) => {
      try {
        return JSON.parse(match[1])
      } catch {
        assert(false, 'structured_data_not_json', { route })
        return null
      }
    })
    // Per-product share cards (og:image = /og-card-<productId>.png on each
    // landing page) ship with a release under the same liveGate: "post-release"
    // pattern: without an exact expected commit the previously released
    // generic-card surface stays valid while the per-product release is
    // pending; the post-deploy release verification always runs with
    // EXPECTED_RELEASE_COMMIT set, which asserts the per-product surface.
    const landingShareImages = new Map()
    for (const entry of activeLandingPages) {
      const image = new URL(`/og-card-${entry.productId}.png`, `${manifest.release.productionDomain}/`).href
      landingShareImages.set(entry.route, image)
      const locale = manifest.publicLocaleRoutes.find(pair => pair.englishRoute === entry.route && !pair.noindex)
      if (locale) landingShareImages.set(locale.myanmarRoute, image)
    }
    const loadedLandingRoutes = [...landingShareImages.keys()].filter((route) => pages.get(route) != null)
    const perProductCardsLive = loadedLandingRoutes.length > 0 && loadedLandingRoutes.every((route) => pages.get(route).includes(landingShareImages.get(route)))
    const perProductCardsActive = Boolean(expectedCommit) || perProductCardsLive
    if (!perProductCardsActive) pendingFeatures.add('per-product-share-cards')
    for (const [route, html] of pages) {
      if (html == null) continue
      const expectedShareImage = perProductCardsActive && landingShareImages.has(route) ? landingShareImages.get(route) : shareImage
      assert(html.includes(`<meta property="og:image" content="${expectedShareImage}" />`)
        && html.includes('<meta property="og:image:width" content="1200" />')
        && html.includes('<meta property="og:image:height" content="630" />'), 'page_share_image_missing', { route })
      assert(html.includes('<meta name="twitter:card" content="summary_large_image" />')
        && html.includes(`<meta name="twitter:image" content="${expectedShareImage}" />`), 'page_twitter_card_wrong', { route })
      const skipLink = route.startsWith('/my/')
        ? '<a class="skip-link" href="#content">အဓိကအကြောင်းအရာသို့ ကျော်ရန်</a>'
        : '<a class="skip-link" href="#content">Skip to content</a>'
      assert(html.includes(skipLink) && html.includes('id="content"'), 'page_skip_link_missing', { route })
    }
    const [homeSchema, ...extraHomeSchemas] = jsonLdSchemas(pages.get('/') || '', '/')
    assert(extraHomeSchemas.length === 0
      && homeSchema?.['@type'] === 'Organization'
      && homeSchema?.name === 'SuperMega'
      && homeSchema?.url === new URL('/', `${manifest.release.productionDomain}/`).href
      && homeSchema?.description === manifest.pages.find(page => page.route === '/').description, 'organization_schema_wrong_live', { homeSchema })
    for (const page of activeLandingPages) {
      const landing = pages.get(page.route)
      if (landing == null) continue
      const product = manifest.customerProducts.find((candidate) => candidate.id === page.productId)
      const [schema, ...extraSchemas] = jsonLdSchemas(landing, page.route)
      assert(extraSchemas.length === 0
        && schema?.['@type'] === 'Product'
        && schema?.name === product.name
        && schema?.url === new URL(page.route, `${manifest.release.productionDomain}/`).href
        && schema?.description === (page.description || product.description), 'product_schema_wrong_live', { route: page.route, schema })
    }
    const cardPaths = ['/og-card.png', ...(perProductCardsActive ? activeLandingPages.map((entry) => `/og-card-${entry.productId}.png`) : [])]
    await Promise.all(cardPaths.map(async (path) => {
      const card = await request(path, { accept: 'image/png' })
      assert(card.status === 200, 'share_image_http_error', { path, status: card.status })
      assert((card.headers.get('content-type') || '').includes('image/png'), 'share_image_content_type_wrong', { path, contentType: card.headers.get('content-type') })
    }))
  }

  // The screenshots are part of the release, not optional decoration. Verify
  // their actual response bytes; a 200 HTML fallback must never pass as an image.
  const interfaceImages = [
    { filename: 'shop-checkout-820-en.png', route: '/shop/' },
    { filename: 'shop-checkout-1200-en.png', route: '/shop/' },
    { filename: 'shop-checkout-820-my.png', route: '/my/shop/' },
    { filename: 'shop-checkout-1200-my.png', route: '/my/shop/' },
  ]
  for (const { filename, route } of interfaceImages) {
    const path = `/images/${filename}`
    const html = pages.get(route)
    if (html != null) assert(html.includes(filename), 'interface_image_reference_missing', { route, path })
    const response = await request(path, { accept: 'image/png' })
    assert(response.status === 200, 'interface_image_http_error', { path, status: response.status })
    assert((response.headers.get('content-type') || '').split(';')[0].trim().toLowerCase() === 'image/png', 'interface_image_content_type_wrong', { path })
    const bytes = Buffer.from(await response.arrayBuffer())
    assert(bytes.length > 10000 && bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10])), 'interface_image_invalid', { path })
    const source = await readFile(new URL(`./public-assets/native-shop-checkout/${filename}`, import.meta.url))
    assert(bytes.length === source.length, 'interface_image_byte_count_wrong', { path, expected: source.length, actual: bytes.length })
    assert(createHash('sha256').update(bytes).digest('hex') === createHash('sha256').update(source).digest('hex'), 'interface_image_release_mismatch', { path })
  }

  const [{ body: release, headers: releaseHeaders }, { body: health }] = await Promise.all([
    readJson(manifest.release.releaseEndpoint),
    readJson('/api/health'),
  ])
  assert(release.service === 'supermega-public-site', 'release_service_wrong', release)
  assert(/^[0-9a-f]{40}$/.test(String(release.commit || '')), 'release_commit_not_immutable', release)
  assert(release.brandVersion === manifest.brand.version, 'release_brand_version_wrong', release)
  assert(release.contextVersion === manifest.contextVersion, 'release_context_version_wrong', release)
  assert(release.catalogVersion === manifest.catalogVersion, 'release_catalog_version_wrong', release)
  if (expectedCommit) assert(release.commit === expectedCommit, 'release_commit_wrong', { expectedCommit, actual: release.commit })
  assert(/no-store/i.test(releaseHeaders.get('cache-control') || ''), 'release_metadata_cacheable')
  assert(health.ok === true && health.status === 'ready' && health.service === 'supermega-public-site', 'health_contract_wrong', health)
  assert(health.brand_version === manifest.brand.version && health.context_version === manifest.contextVersion && health.catalog_version === manifest.catalogVersion, 'health_version_wrong', health)

  await Promise.all(['/api/contact-submissions', '/api/contact-submissions/status'].map(async (path) => {
    const retired = await request(path, { accept: 'application/json' })
    assert(retired.status === 404, 'contact_api_active', { path, status: retired.status })
    const retiredBody = await retired.json().catch(() => null)
    assert(retiredBody !== null && retiredBody.status === 'not_found' && Object.keys(retiredBody).length === 1, 'contact_api_active', { path, retiredBody })
  }))

  // Retired public API surface. The legacy ops endpoints (for example
  // /api/pipeline-control/status) were deliberately removed in the public-site
  // consolidation (f8c5299e). The live contract for anonymous requests is
  // 404 {"status":"not_found"} — not the retired ops-key 401 — because the
  // endpoints no longer exist and carry no auth surface.
  await Promise.all(['/api/pipeline-control/status', '/api/pipeline-control'].map(async (path) => {
    const retired = await request(path, { accept: 'application/json' })
    assert(retired.status === 404, 'retired_api_status_wrong', { path, status: retired.status })
    const retiredBody = await retired.json().catch(() => null)
    assert(retiredBody !== null && retiredBody.status === 'not_found' && Object.keys(retiredBody).length === 1, 'retired_api_body_wrong', { path, retiredBody })
  }))

  await Promise.all([
    verifyRedirect('/solutions/', '/'),
    verifyRedirect('/offers/', '/'),
    verifyRedirect('/templates/example/', '/'),
    verifyRedirect('/work/example/', '/'),
    verifyRedirect('/products/', '/'),
    verifyRedirect('/products/website/', '/website/'),
    verifyRedirect('/products/shop/', '/shop/'),
    verifyRedirect('/products/factory/', '/plant/'),
    verifyRedirect('/products/ecommerce/', '/ecommerce/'),
    verifyRedirect('/ai-agent-solutions/', '/'),
    verifyRedirect('/trust/', '/privacy/'),
    verifyRedirect('/demo/', 'https://app.supermega.dev/'),
  ])

  const www = await fetch('https://www.supermega.dev/', { redirect: 'follow', cache: 'no-store', headers: { 'user-agent': 'SuperMegaVerifiedRelease/2.0' }, signal: AbortSignal.timeout(timeoutMs) })
  assert(www.status === 200, 'www_http_error', { status: www.status })
  const wwwHtml = await www.text()
  assert(wwwHtml.includes('Business software for Myanmar.'), 'www_release_drift')

  return {
    pages: [...manifest.pages.map((page) => page.route).filter((route) => !pendingRoutes.has(route)), ...myanmarRoutes],
    pendingGatedRoutes: [...pendingRoutes],
    pendingGatedFeatures: [...pendingFeatures],
    release,
    contact: 'email_draft',
  }
}

let lastError
let verified = false
for (let attempt = 1; attempt <= attempts; attempt += 1) {
  try {
    const result = await verifyOnce()
    console.log(JSON.stringify({ ok: true, contract: 'supermega_public_live_release', baseUrl, verificationScope, attempt, expectedCommit: expectedCommit || null, ...result }, null, 2))
    verified = true
    break
  } catch (error) {
    lastError = error
    if (attempt < attempts) {
      console.warn(`public_release_retry=${attempt} reason=${error.message}`)
      await sleep(retryDelayMs)
    }
  }
}

if (!verified) {
  console.error(JSON.stringify({ ok: false, contract: 'supermega_public_live_release', baseUrl, verificationScope, expectedCommit: expectedCommit || null, reason: lastError?.message || 'unknown_failure' }, null, 2))
  process.exitCode = 1
}
