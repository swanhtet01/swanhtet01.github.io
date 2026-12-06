import { managedPortalEntryPath, managedAccountRequestUrl } from '../showroom/src/core/account-routes.ts'
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { runInNewContext } from 'node:vm'

import { validatePlantBusinessTemplates } from '../showroom/src/products/plant/business-templates.ts'
import { validateShopBusinessTemplates } from '../showroom/src/products/shop/business-templates.ts'
import { activeProductContracts } from '../showroom/src/core/product-visibility.ts'
import { MY_PUBLIC_COPY } from './public_site_locales.mjs'

const root = process.cwd()
const staticDir = resolve(root, '.vercel', 'output', 'static')
const checkoutCredits = readFileSync(resolve(root, 'tools/public-assets/native-shop-checkout/README.md'), 'utf8')
const manifest = JSON.parse(readFileSync(resolve(root, 'site-manifest.json'), 'utf8'))
const activeIds = activeProductContracts(manifest).map(product => product.id)
const discoverableIds = manifest.publicDiscoverableProductIds
const discoverablePages = manifest.pages.filter(page => !page.productId || discoverableIds.includes(page.productId))
const config = JSON.parse(readFileSync(resolve(root, '.vercel', 'output', 'config.json'), 'utf8'))
const readStatic = (path) => readFileSync(resolve(staticDir, path), 'utf8')
const publicObservabilitySource = readStatic('vercel-insights.js')
const publicGeneratorSource = readFileSync(resolve(root, 'tools/create_public_vercel_output.mjs'), 'utf8')
const skipLinkTouchTargetCss = '.skip-link { position: fixed; z-index: 60; top: 12px; left: 12px; min-width: 44px; min-height: 44px; display: inline-flex; align-items: center; justify-content: center; padding: 10px 14px; border-radius: 10px; background: var(--ink); color: #ffffff; font-size: 13px; font-weight: 720; text-decoration: none; transform: translateY(-160%); }'
const narrowNavigationCss = '@media (max-width: 360px) { .header-inner { flex-wrap: wrap; justify-content: center; gap: 0 8px; padding-block: 6px; } .header-inner > .brand { flex-basis: 100%; justify-content: center; min-height: 36px; } .header-actions { width: 100%; justify-content: space-between; } .nav { flex: 1; justify-content: flex-start; } .nav-link { padding-inline: 8px; } .locale-switch { margin-left: auto; } }'

let checks = 0
function check(condition, label) {
  checks += 1
  assert.ok(condition, label)
}

check(Array.isArray(discoverableIds) && discoverableIds.join(',') === 'shop', 'public_discovery_shop_only')
check(new Set(MY_PUBLIC_COPY.map(([english]) => english)).size === MY_PUBLIC_COPY.length, 'locale_copy_keys_unique')

function countOccurrences(source, token) {
  return source.split(token).length - 1
}

const landingPages = manifest.pages.filter((page) => page.productId)
check(landingPages.map((page) => page.route).join(',') === '/shop/,/plant/,/website/,/ecommerce/', 'landing_route_set')
check(countOccurrences(publicGeneratorSource, skipLinkTouchTargetCss) === 1, 'landing_skip_link_touch_target_source_contract')
check(countOccurrences(publicGeneratorSource, narrowNavigationCss) === 1
  && !publicGeneratorSource.includes('@media (max-width: 360px) { .nav-link { display: none; }'), 'landing_narrow_navigation_remains_visible_source_contract')
check(publicGeneratorSource.includes('.locale-switch a { min-width: 44px; min-height: 44px;')
  && !publicGeneratorSource.includes('.locale-switch a{min-width:36px}')
  && publicGeneratorSource.includes('.locale-switch a:focus-visible, .nav-link:focus-visible'), 'locale_switch_target_and_focus_source_contract')
check(publicGeneratorSource.includes('--blue: #5b4ee8;') && publicGeneratorSource.includes('background:#f1f0fb;border:1px solid #dedbf4;'), 'landing_indigo_visual_system_source_contract')
check(!publicGeneratorSource.includes('#edf4f0') && !publicGeneratorSource.includes('#dce8e1'), 'landing_legacy_green_frames_removed')

// Route resolution: landing routes must reach the filesystem handler untouched, while the
// slash-less and deep variants must 308 onto the canonical landing route.
const redirectRoutes = config.routes.filter((route) => route.status === 308 && route.src)
for (const page of landingPages) {
  const productId = page.productId
  for (const path of [page.route]) {
    const intercepted = redirectRoutes.find((route) => new RegExp(route.src).test(path))
    check(!intercepted, `landing_route_not_redirected:${path}:${intercepted?.src || ''}`)
  }
  for (const path of [`/${productId}`, `/${productId}/legacy-deep-link`]) {
    const redirect = redirectRoutes.find((route) => new RegExp(route.src).test(path))
    check(redirect?.headers?.Location === page.route, `landing_variant_redirects:${path}`)
  }
  check(page.liveGate === 'post-release', `landing_live_gate_declared:${page.route}`)
}
check(config.routes.at(-1)?.dest === '/404.html' && config.routes.at(-1)?.status === 404, 'not_found_fallback_last')
check(config.routes.some((route) => route.src === '^/my(?:/.*)?$' && route.status === 404 && route.dest === '/my/404.html'), 'myanmar_not_found_fallback')
const notFound = readStatic('404.html')
check(notFound.includes('Return to the SuperMega homepage to find Shop or contact information.'), 'not_found_uses_current_product_scope')
check(!notFound.includes('Find Shop, Sites and Commerce on the home page.'), 'not_found_legacy_product_pitch_absent')

// Page content markers, SEO metadata, and CTA wiring.
const descriptions = []
for (const page of landingPages) {
  const product = manifest.customerProducts.find((candidate) => candidate.id === page.productId)
  check(Boolean(product), `landing_product_exists:${page.productId}`)
  const html = readStatic(page.file)
  if (!discoverableIds.includes(page.productId)) {
    check(html.includes('name="robots" content="noindex,nofollow"'), `internal_route_noindex_nofollow:${page.route}`)
    check(html.includes('<title>Internal review | SuperMega</title>'), `internal_route_generic_title:${page.route}`)
    check(html.includes('Direct internal review route. Not listed for public discovery.'), `internal_route_generic_description:${page.route}`)
    check(!html.includes(`href="${product.appRoute}"`) && !html.includes('Open retained workspace'), `internal_route_no_tool_link:${page.route}`)
    check(!html.includes('<script type="application/ld+json">'), `internal_route_no_product_schema:${page.route}`)
    check(html.includes('Internal review route') && html.includes('not listed for public discovery'), `internal_route_disclosure:${page.route}`)
    check(!html.includes('class="trade-card') && !html.includes('Request assisted setup'), `internal_route_no_acquisition:${page.route}`)
    if (page.productId === 'plant') {
      check(html.includes('Existing workspace records are preserved') && html.includes('nothing is deleted or migrated'), 'plant_retained_record_boundary')
    }
    if (['website', 'ecommerce'].includes(page.productId)) {
      check(page.route === `/${page.productId}/`, `internal_direct_route_preserved:${page.productId}`)
      check(html.includes('This direct route is retained for internal reference and is not a current product offer.'), `internal_direct_route_offer_boundary:${page.productId}`)
      const offerCopy = page.productId === 'website'
        ? ['A website that works for you.', 'Manage your pages, services and inquiries without rebuilding your website.', 'Page editing', 'Search metadata', 'Inquiry inbox', 'platform-pages.jpg']
        : ['Turn your catalog into orders.', 'Browse products and send an order.', 'Your team confirms each order and payment.', 'Arrange delivery with your customer.', 'Manage stock in Shop.', 'Product catalog', 'Cart and requests', 'Order follow-through', 'platform-catalog.jpg']
      for (const token of offerCopy) check(!html.includes(token), `internal_direct_route_no_offer_copy:${page.productId}:${token}`)
      check(!html.includes('class="platform-image"') && !html.includes('class="feature-line"'), `internal_direct_route_no_product_pitch:${page.productId}`)
    }
    continue
  }
  const canonical = new URL(page.route, `${manifest.release.productionDomain}/`).href
  const description = page.description || product.description
  check(Array.isArray(product.firstOperatingLoop) && product.firstOperatingLoop.length === 4, `landing_first_loop_manifest:${page.route}`)
  check(typeof description === 'string' && description.length >= 40, `landing_description_present:${page.route}`)
  descriptions.push(description)
  check(html.includes(`<title>${page.title}</title>`), `landing_title:${page.route}`)
  check(html.includes(`<link rel="canonical" href="${canonical}" />`), `landing_canonical:${page.route}`)
  check(html.includes(`<meta name="description" content="${description}" />`), `landing_meta_description:${page.route}`)
  check(html.includes(`<meta property="og:title" content="${page.title}" />`), `landing_og_title:${page.route}`)
  check(html.includes(`<meta property="og:url" content="${canonical}" />`), `landing_og_url:${page.route}`)
  const shareImage = new URL(`/og-card-${page.productId}.png`, `${manifest.release.productionDomain}/`).href
  check(html.includes(`<meta property="og:image" content="${shareImage}" />`), `landing_og_image:${page.route}`)
  check(!html.includes(`content="${new URL('/og-card.png', `${manifest.release.productionDomain}/`).href}"`), `landing_generic_share_card_absent:${page.route}`)
  check(html.includes('<meta property="og:image:width" content="1200" />') && html.includes('<meta property="og:image:height" content="630" />'), `landing_og_image_dimensions:${page.route}`)
  check(html.includes('<meta name="twitter:card" content="summary_large_image" />') && html.includes(`<meta name="twitter:image" content="${shareImage}" />`), `landing_twitter_card:${page.route}`)
  check(html.includes('<a class="skip-link" href="#content">Skip to content</a>') && html.includes('id="content"'), `landing_skip_link:${page.route}`)
  check(countOccurrences(html, skipLinkTouchTargetCss) === 1, `landing_skip_link_touch_target_output_contract:${page.route}`)
  check(countOccurrences(html, narrowNavigationCss) === 1
    && html.includes('aria-label="Primary navigation"')
    && html.includes('class="nav-link" href="/shop/"')
    && html.includes('class="nav-link" href="/contact/"'), `landing_narrow_header_navigation:${page.route}`)
  const schemaBlocks = [...html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)]
  check(schemaBlocks.length === 1, `landing_structured_data_count:${page.route}`)
  const schema = JSON.parse(schemaBlocks[0]?.[1] || '{}')
  check(schema['@context'] === 'https://schema.org' && schema['@type'] === 'Product' && schema.name === product.name && schema.url === canonical && schema.description === description, `landing_structured_data:${page.route}`)
    check(html.includes('<meta name="robots" content="index,follow" />'), `landing_indexable:${page.route}`)
  check((html.match(/<h1>/g) || []).length === 1, `landing_single_headline:${page.route}`)
  check(html.includes('class="platform-image"') || html.includes('class="platform-image shop-checkout-visual"'), `landing_interface:${page.route}`)
  if (page.route === '/shop/') {
    for (const disclosure of ['Sales, orders and stock for a shop counter', 'Shop is a SuperMega product for Myanmar shops. Development focuses on counter sales, order follow-up and stock management.', 'Pilot access is not open yet.', 'A counter sale, step by step', '1 · Find', 'Choose a product', '2 · Add', 'Add the requested items to a basket', '3 · Review', 'Review the items and total', 'Illustrative screen and flow use synthetic records. This page does not record a real sale or accept payment; installed or merchant use has not been verified.']) {
      check(html.includes(disclosure), `landing_shop_development_disclosure:${disclosure}`)
    }
    for (const repeatedExample of ['Bananas (bunch) · sample on-hand count 34', '2 bananas + 1 mango to the sample basket', 'Sample total: 8,500 (fictional example)', 'Current focus', 'Illustrative sample workflow', 'Static app-interface render using synthetic sample records. No sale or payment is processed here.']) {
      check(!html.includes(repeatedExample), `landing_shop_avoids_repeating_screen_example:${repeatedExample}`)
    }
    check(countOccurrences(html, 'class="shop-sample-disclosure"') === 1, 'landing_shop_has_one_synthetic_data_disclosure')
    check(countOccurrences(html, 'class="home-status"') === 1 && html.includes('Pilot access is not open yet.'), 'landing_shop_has_one_pilot_status_notice')
    for (const image of ['shop-checkout-820-en.png', 'shop-checkout-1200-en.png']) {
      check(html.includes(`/images/${image}`), `landing_shop_uses_native_checkout_render:${image}`)
    }
    check(html.includes('<source media="(max-width: 480px)" srcset="/images/shop-sell-390-en.png"')
      && html.includes('<source media="(max-width: 900px)" srcset="/images/shop-checkout-820-en.png"')
      && !html.includes('shop-checkout-390-en.png')
      && !html.includes('shop-checkout-390-sale-sheet-en.png')
      && !html.includes('data:image/gif;base64'), 'landing_shop_phone_and_tablet_use_full_native_captures')
    check(html.includes('@media(min-width:761px) and (max-width:900px){.shop-page-hero{grid-template-columns:1fr;gap:32px}}'), 'landing_shop_tablet_proof_uses_full_width')
    check(html.includes('aria-label="Illustrative Shop app screen"') && html.includes('alt="Shop sell screen showing sample products and counts"'), 'landing_shop_phone_proof_is_labeled_as_sell_screen')
    check(html.includes('<figcaption>Illustrative sample data. No sale or payment is processed on this page.</figcaption>'), 'landing_shop_figure_has_visible_sample_caption')
    check(!html.includes('/images/platform-stock.jpg'), 'landing_shop_does_not_scale_old_stock_image')
    check(html.includes('<a class="button primary" href="#shop-focus">View the sample counter flow</a>') && html.includes('id="shop-focus"') && html.includes('aria-label="Illustrative Shop counter flow"') && html.includes('class="shop-sample-steps"'), 'landing_shop_primary_action_matches_counter_flow_destination')
    check(html.includes('@media(min-width:901px){.shop-page-hero{grid-template-columns:minmax(0,.7fr) minmax(0,1.3fr);align-items:center;gap:clamp(28px,5vw,64px)}}'), 'landing_shop_desktop_proof_shares_hero_row')
    check(html.includes('.shop-my-focus-list { display:grid; gap:12px;'), 'landing_shop_myanmar_focus_card_layout')
    check(html.includes('<a class="shop-contact-link" href="/contact/">Contact SuperMega</a>'), 'landing_shop_contact_uses_closed_contact_page')
    check(html.indexOf('class="shop-hero-proof"') < html.indexOf('class="shop-scope"'), 'landing_shop_proof_precedes_workflow_detail')
    check(html.includes('loading="eager" fetchpriority="high"'), 'landing_shop_hero_proof_loads_eagerly')
    check(html.slice(html.indexOf('<main class="frame" id="content">')).indexOf('class="shop-hero-copy"') < html.slice(html.indexOf('<main class="frame" id="content">')).indexOf('class="shop-hero-proof"')
      && html.includes('.shop-page-hero{grid-template-columns:1fr;gap:22px;padding:32px 0 28px}.shop-page-hero .shop-hero-proof{min-width:0}')
      && html.includes('.shop-checkout-picture img { width:100%; max-width:100%; height:auto;') && !html.includes('.shop-page-hero .shop-checkout-picture{height:clamp(340px,100vw,410px);overflow:hidden')
      && !html.includes('.shop-page-hero .shop-hero-proof{display:none}')
      && !html.includes('.shop-page-hero .shop-hero-proof,.shop-page-hero .shop-my-visual{order:-1}'), 'landing_shop_mobile_copy_and_proof_visible_in_order')
    check(html.includes('aria-label="Illustrative Shop counter flow"'), 'landing_shop_workflow_is_labeled')
    check(!html.includes('Part of the SuperMega platform.'), 'landing_shop_has_no_empty_platform_filler')
    check(!html.includes('class="feature-line"'), 'landing_shop_has_no_feature_line')
  } else {
    check(html.includes('class="feature-line"'), `landing_interface_and_features:${page.route}`)
  }
  check(countOccurrences(html, 'href="https://app.supermega.dev/login"') === 1, 'landing_shared_sign_in_link:' + page.route)
  check(!html.includes('Request assisted setup') && !html.includes('id="first-loop"'), `landing_no_setup_funnel:${page.route}`)
  for (const unsupportedClaim of ['AI may help prepare drafts', 'AI assisted', 'Ranked next actions', 'approved AI context']) {
    check(!html.includes(unsupportedClaim), `landing_unverified_ai_offer_absent:${page.route}:${unsupportedClaim}`)
  }
  check(!html.includes(`href="${product.appRoute}"`), `landing_no_direct_app_route:${page.route}`)
  check(html.includes('href="/contact/">Contact</a>') && html.includes('href="/privacy/">Privacy</a>'), `landing_footer_parity:${page.route}`)
  check(html.includes('aria-label="SuperMega home"'), `landing_home_navigation:${page.route}`)
}
const shopContact = readStatic('contact/index.html')
const myanmarShop = readStatic('my/shop/index.html')
check(shopContact.includes('Shop is in development; pilot access is not open yet.')
  && shopContact.includes('href="mailto:swanhtet@supermega.dev">Email SuperMega about Shop</a>')
  && shopContact.includes('<code>swanhtet@supermega.dev</code>')
  && shopContact.includes('href="/privacy/"'), 'landing_shop_contact_uses_shop_email_and_privacy')
check(myanmarShop.includes('href="/my/contact/">'), 'landing_myanmar_shop_contact_uses_closed_contact_page')
check(myanmarShop.includes('/images/shop-sell-390-my.png') && myanmarShop.includes('/images/shop-checkout-820-my.png') && myanmarShop.includes('/images/shop-checkout-1200-my.png')
  && myanmarShop.includes('<source media="(max-width: 480px)" srcset="/images/shop-sell-390-my.png"')
  && !myanmarShop.includes('/images/shop-sell-390-en.png')
  && !myanmarShop.includes('/images/shop-checkout-390-my.png')
  && !myanmarShop.includes('data:image/gif;base64')
  && myanmarShop.includes('data-shop-locale-proof="myanmar"'), 'landing_myanmar_shop_uses_localized_phone_tablet_and_desktop_captures')
check(myanmarShop.includes('<a class="button primary" href="#shop-focus">နမူနာကောင်တာအရောင်းလုပ်ငန်းစဉ်ကို ကြည့်ရန်</a>') && myanmarShop.includes('id="shop-focus"') && myanmarShop.includes('aria-label="Shop ကောင်တာအရောင်း နမူနာလုပ်ငန်းစဉ်"') && myanmarShop.includes('class="shop-sample-steps"'), 'landing_myanmar_shop_action_matches_counter_flow_destination')
check(myanmarShop.includes('aria-label="Shop အက်ပ်မျက်နှာပြင် နမူနာ"')
  && myanmarShop.includes('alt="နမူနာကုန်ပစ္စည်းများနှင့် အရေအတွက်များပါသော Shop အရောင်းမျက်နှာပြင်"')
  && countOccurrences(myanmarShop, 'class="shop-sample-disclosure"') === 1
  && countOccurrences(myanmarShop, 'class="home-status"') === 1
  && myanmarShop.includes('စမ်းသပ်အသုံးပြုခွင့်ကို မဖွင့်ရသေးပါ။')
  && !myanmarShop.includes('ငှက်ပျောသီး (တစ်ဖီး)')
  && !myanmarShop.includes('shop-grocery-photos/'), 'landing_myanmar_shop_flow_disclosure_is_localized_and_truthful')
check(myanmarShop.includes('<figcaption>သရုပ်ပြနမူနာအချက်အလက်များသာ ဖြစ်သည်။ ဤစာမျက်နှာတွင် အမှန်တကယ်အရောင်း သို့မဟုတ် ငွေပေးချေမှု မလုပ်ဆောင်ပါ။</figcaption>'), 'landing_myanmar_shop_figure_has_visible_sample_caption')
check(new Set(descriptions).size === descriptions.length, 'landing_descriptions_unique')
const titles = manifest.pages.map((page) => page.title)
check(new Set(titles).size === titles.length, 'page_titles_unique')

// The generated public bootstrap is inert everywhere except the two exact
// production hosts. Both provider queues receive their privacy boundary before
// either same-origin provider script is appended.
function executePublicObservability(hostname, protocol = 'https:') {
  const appended = []
  const window = {}
  const location = { protocol, hostname, origin: `${protocol}//${hostname}` }
  const document = {
    createElement: (type) => ({ type, defer: false, src: '' }),
    head: { append: (script) => appended.push(script) },
  }
  runInNewContext(publicObservabilitySource, { URL, Set, window, location, document })
  return { appended, window }
}

for (const page of manifest.pages) {
  const html = readStatic(page.file)
  check((html.match(/<script src="\/vercel-insights\.js"><\/script>/g) || []).length === 1, `public_observability_bootstrap_once:${page.route}`)
}
const securityRoute = config.routes.find((route) => route.src === '^/(.*)$' && route.continue === true)
check(securityRoute?.headers?.['content-security-policy']?.includes("script-src 'self'"), 'public_observability_csp_allows_same_origin_script_only')
const observabilityCacheRoute = config.routes.find((route) => route.src === '^/vercel-insights\\.js$')
check(observabilityCacheRoute?.continue === true && observabilityCacheRoute.headers?.['cache-control'] === 'no-store, max-age=0', 'public_observability_bootstrap_not_stale_cached')
check(!/https?:\/\//i.test(publicObservabilitySource), 'public_observability_provider_scripts_same_origin')
for (const forbidden of ['conversion', 'contact-form', 'customer', 'email', 'payment', 'proof_', "window.va('event'"]) {
  check(!publicObservabilitySource.includes(forbidden), `public_observability_private_or_custom_field_absent:${forbidden}`)
}

for (const hostname of ['supermega.dev', 'www.supermega.dev']) {
  const execution = executePublicObservability(hostname)
  check(execution.appended.map((script) => script.src).join(',') === '/_vercel/insights/script.js,/_vercel/speed-insights/script.js', `public_observability_provider_order:${hostname}`)
  check(execution.appended.every((script) => script.defer === true), `public_observability_provider_scripts_deferred:${hostname}`)
  check(execution.window.vaq?.[0]?.[0] === 'beforeSend' && typeof execution.window.vaq[0][1] === 'function', `public_analytics_before_send_registered:${hostname}`)
  check(execution.window.siq?.[0]?.[0] === 'beforeSend' && typeof execution.window.siq[0][1] === 'function', `public_speed_before_send_registered:${hostname}`)
  const analyticsBeforeSend = execution.window.vaq[0][1]
  const speedBeforeSend = execution.window.siq[0][1]
  check(JSON.stringify(analyticsBeforeSend({ type: 'pageview', url: `https://${hostname}/shop/?campaign=private#fragment` })) === JSON.stringify({ type: 'pageview', url: `https://${hostname}/shop/` }), `public_analytics_strips_query_and_hash:${hostname}`)
  check(analyticsBeforeSend({ type: 'event', url: `https://${hostname}/shop/` }) === null, `public_analytics_custom_event_rejected:${hostname}`)
  check(analyticsBeforeSend({ type: 'pageview', url: `https://${hostname}/private/` }) === null, `public_analytics_unknown_path_rejected:${hostname}`)
  check(analyticsBeforeSend({ type: 'pageview', url: 'https://example.test/shop/' }) === null, `public_analytics_cross_origin_rejected:${hostname}`)
  check(JSON.stringify(speedBeforeSend({ type: 'vital', url: `https://${hostname}/contact/?email=private#fragment`, route: '/unsafe' })) === JSON.stringify({ type: 'vital', url: `https://${hostname}/contact/`, route: '/contact/' }), `public_speed_strips_query_hash_and_route:${hostname}`)
  check(speedBeforeSend({ type: 'custom', url: `https://${hostname}/` }) === null, `public_speed_non_vital_rejected:${hostname}`)
}
for (const [hostname, protocol] of [['preview.vercel.app', 'https:'], ['supermega.dev', 'http:']]) {
  const execution = executePublicObservability(hostname, protocol)
  check(execution.appended.length === 0 && execution.window.vaq === undefined && execution.window.siq === undefined, `public_observability_non_production_inert:${protocol}//${hostname}`)
}
const privacy = readStatic('privacy/index.html')
for (const token of ['Site measurement', 'seven English page paths and four Burmese public counterparts', 'removes query strings and fragments', 'SuperMega supplies no custom or conversion event', 'Vercel may add a timestamp, referrer', 'Source code or a reachable script does not prove that provider telemetry was observed.']) {
  check(privacy.includes(token), `public_observability_privacy_disclosure:${token}`)
}

const contact = readStatic('contact/index.html')
const contactMy = readStatic('my/contact/index.html')
for (const [route, html, status, development, emailLabel, privacyPath, privacyLabel, fallback] of [
  ['/contact/', contact, 'For a question about Shop, use the email link. It opens your email app; nothing is sent until you choose to send it.', 'Shop is in development; pilot access is not open yet.', 'Email SuperMega about Shop', '/privacy/', 'Privacy notice', 'If your email app does not open, copy this address:'],
  ['/my/contact/', contactMy, 'Shop အကြောင်း မေးမြန်းရန် အီးမေးလ်လင့်ခ်ကို အသုံးပြုပါ။ ဤလင့်ခ်က သင့်အီးမေးလ်အက်ပ်ကို ဖွင့်ပေးပြီး သင်ကိုယ်တိုင် မပို့မချင်း မည်သည့်အီးမေးလ်မျှ ပို့မည်မဟုတ်ပါ။', 'Shop ကို ဖွံ့ဖြိုးတည်ဆောက်နေဆဲဖြစ်ပြီး စမ်းသပ်အသုံးပြုခွင့်ကို မဖွင့်ရသေးပါ။', 'Shop အကြောင်း SuperMega သို့ အီးမေးလ်ပို့ရန်', '/my/privacy/', 'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်', 'သင့်အီးမေးလ်အက်ပ် မပွင့်ပါက ဤလိပ်စာကို ကူးယူပါ:'],
]) {
  const main = html.slice(html.indexOf('<main'), html.indexOf('</main>') + '</main>'.length)
  check(html.includes('<html lang=\"' + (route.startsWith('/my/') ? 'my' : 'en') + '\">'), `contact_locale:${route}`)
  check(main.includes('role=\"status\"') && main.includes(status) && main.includes(development), `contact_closed_state:${route}`)
  check(main.includes(`href=\"mailto:swanhtet@supermega.dev\">${emailLabel}</a>`), `shop_contact_email_action:${route}`)
  check(main.includes(fallback) && main.includes('<code>swanhtet@supermega.dev</code>'), `shop_contact_email_fallback:${route}`)
  check(main.includes(`href=\"${privacyPath}\">${privacyLabel}</a>`), `contact_privacy_link:${route}`)
  if (route.startsWith('/my/')) check(!/\bContact\b/.test(main), `contact_myanmar_has_no_english_contact_label:${route}`)
  check(!/<form\b|<button\b[^>]*type=[\"']submit|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|fetch\(/i.test(main), `contact_has_no_submission_controls:${route}`)
}
const contactConfig = JSON.parse(readFileSync(resolve(root, '.vercel/output/config.json'), 'utf8'))
check(!contactConfig.routes.some(route => /contact-submissions/.test(route.src || '') || /contact-submissions/.test(route.dest || '')), 'contact_submission_route_absent')

// Homepage links each product to its landing page without replacing the guided sample CTA.
const home = readStatic('index.html')
const homeMain = home.match(/<main class="frame" id="content">[\s\S]*?<\/main>/)?.[0] || ''
const homePage = manifest.pages.find((page) => page.route === '/')
const expectedHomeDescription = 'SuperMega builds business software. Shop is its product for Myanmar shops. It is in development; pilot access is not open yet.'
check(homePage?.file === 'index.html', 'home_manifest_entry_exact')
check(homePage?.title === 'SuperMega | Business software', 'home_manifest_business_title_exact')
check(homePage?.description === expectedHomeDescription, 'home_manifest_description_derived_from_supported_copy')
for (const token of [
  `<title>${homePage.title}</title>`,
  `<meta name="description" content="${homePage.description}" />`,
  `<meta property="og:title" content="${homePage.title}" />`,
  `<meta property="og:description" content="${homePage.description}" />`,
]) {
  check(home.includes(token), `home_metadata_manifest_bound:${token}`)
}
for (const staleToken of [
  '<title>SuperMega | Four products</title>',
  '<meta property="og:title" content="SuperMega | Four products" />',
  `<meta name="description" content="${manifest.company.statement}" />`,
  `<meta property="og:description" content="${manifest.company.statement}" />`,
]) {
  check(!home.includes(staleToken), `home_stale_metadata_absent:${staleToken}`)
}
const shopLanding = readStatic('shop/index.html')
const shopProduct = manifest.customerProducts.find(product => product.id === 'shop')
const shopLandingMain = shopLanding.match(/<main class="frame" id="content">[\s\S]*?<\/main>/)?.[0] || ''
check(!/\b(?:Sites|Commerce)\b/.test(homeMain) && !/\b(?:Sites|Commerce)\b/.test(shopLandingMain), 'home_and_shop_do_not_pitch_internal_products')
for (const [route, html] of [['/', home], ['/shop/', shopLanding], ['/contact/', contact]]) {
  const header = html.match(/<header class="site-header">([\s\S]*?)<\/header>/)?.[0] || ''
  check(header.includes('<span class="brand-name">SuperMega</span>'), `shared_company_wordmark:${route}`)
  check(header.includes('<nav class="nav" aria-label="Primary navigation">'), `shared_primary_navigation:${route}`)
  check(header.includes('<a class="nav-link" href="/shop/"'), `shared_shop_navigation:${route}`)
  check(header.includes('<a class="nav-link" href="/contact/"'), `shared_contact_navigation:${route}`)
  check(header.includes('<a class="nav-link" href="https://app.supermega.dev/login">Sign in</a>'), 'shared_sign_in_link:' + route)
}
check(home.includes('Business software for Myanmar operators.'), 'company_homepage_positioning_from_manifest')
check(home.includes('Shop is SuperMega’s first customer-facing product, in development for counter sales, order follow-up and stock management in Myanmar.'), 'company_homepage_explains_shop_first_product_scope')
for (const token of ['Illustrative Shop preview', 'A sample screen shows a product list, on-hand counts and a sale summary.', 'Sample records only. No sale or payment is processed here.', 'class=\"home-preview-note\"']) {
  check(!home.includes(token), `homepage_illustrative_shop_copy_removed:${token}`)
}
check(home.includes('In development. Pilot access is not open yet.'), 'homepage_shop_status')
check(home.includes('<section class="editorial-hero home-identity">') && home.includes('<aside class="home-next-step"'), 'homepage_company_and_product_hierarchy')
check(home.includes('<a class="button primary" href="/shop/">Explore Shop</a>') && !home.includes('id="home-shop-preview"'), 'homepage_shop_action_opens_product_page')
check(!home.includes('class="home-contact"')
  && home.includes('<a class="nav-link" href="/contact/">Contact</a>'), 'homepage_no_closed_contact_cta_shared_navigation_retained')
check(home.includes('<div class="shell home-shell">'), 'homepage_company_layout_fills_viewport')
check(!homeMain.includes('See a sample Shop product list beside a sale summary.') && !homeMain.includes('id="products"') && !homeMain.includes('home-preview') && !homeMain.includes('/images/shop-checkout-'), 'homepage_does_not_duplicate_shop_landing_preview')
check(!home.includes('id="website"') && !home.includes('id="ecommerce"'), 'homepage_internal_routes_not_customer_offerings')
check(!home.includes('Sites is managed internally') && !home.includes('Commerce is managed internally'), 'homepage_no_internal_product_pitches')
check(!home.includes('Manage sales and stock. Publish your website. Take orders online.'), 'homepage_old_availability_lede_absent')
check(!home.includes('class="feature-line"'), 'homepage_no_unqualified_feature_bullets')
for (const [route, html] of [['/', home], ...activeIds.map(id => [`/${id}/`, readStatic(`${id}/index.html`)])]) {
  const body = html.slice(html.indexOf('<body')).replace(/<script[\s\S]*?<\/script>/g, '')
  check(countOccurrences(body, 'href="https://app.supermega.dev/login"') === 1, 'one_shared_sign_in_link:' + route)
  check(!/<button\b/.test(body), `no_extra_buttons:${route}`)
  for (const forbidden of ['Open Shop', 'Open Ecommerce', 'Open Website', 'Profit Control', 'Choose shop type', 'Request assisted setup', 'trial', 'demo', 'theme-toggle', 'dark mode']) {
    check(!body.toLowerCase().includes(forbidden.toLowerCase()), `no_clutter:${route}:${forbidden}`)
  }
  const visibleText = body.replace(/<style[\s\S]*?<\/style>/g, '').replace(/<[^>]+>/g, ' ')
  check(!visibleText.toLowerCase().includes('preview'), `no_unlabeled_preview_cta:${route}`)
  check(!/href="https:\/\/app\.supermega\.dev\/(?!login(?:["?#]|$))/.test(body), 'no_app_detours_except_sign_in:' + route)
}
check(!home.includes('id="shop"'), 'homepage_shop_story_absent')
for (const id of ['website', 'ecommerce']) check(!home.includes(`id="${id}"`), `homepage_internal_story_absent:${id}`)
for (const filename of ['platform-pages.jpg', 'platform-catalog.jpg']) {
  const image = readFileSync(resolve(staticDir, 'images', filename))
  check(image.subarray(0, 3).equals(Buffer.from([255,216,255])), `screenshot_jpeg:${filename}`)
  check(image.length > 10000, `screenshot_not_empty:${filename}`)
}
for (const [filename, dimensions, sha256] of [
  ['shop-checkout-820-en.png', [820, 1000], '13bc517a8601cae077ed41722e4f12356ea9d358528aa629b27c15d686f72e41'],
  ['shop-checkout-1200-en.png', [1200, 900], 'c773b8bc6f6ba9d51292829dbfac2e0b940d80aa46776279b37bfea485364402'],
  ['shop-sell-390-en.png', [390, 844], 'a90bb0826e8a3ebb47af4106576f52770fa6dec4cc6127a94a18dc2b3a93e99a'],
  ['shop-sell-390-my.png', [390, 844], 'f88e7ec2ec7666f242e410653c86b14227bd9db21dd4ff9b5ca61f3b8b0ecf2f'],
  ['shop-checkout-820-my.png', [820, 1000], 'd2b7a96c979f18c23f8a802a84b4a6e46b0a28e842321e5ce6ab141c3b752327'],
  ['shop-checkout-1200-my.png', [1200, 900], '56bb2e3cf450a10998168e9cfd766de4a9a640a04c3581fc6197aa85c2a57cdb'],
]) {
  const image = readFileSync(resolve(staticDir, 'images', filename))
  check(image.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10])), `shop_checkout_png:${filename}`)
  check(image.readUInt32BE(16) === dimensions[0] && image.readUInt32BE(20) === dimensions[1], `shop_checkout_dimensions:${filename}`)
  check(image.length > 40000, `shop_checkout_not_empty:${filename}`)
  check(createHash('sha256').update(image).digest('hex') === sha256, `shop_checkout_asset_sha256:${filename}`)
  check(checkoutCredits.includes(sha256), `shop_checkout_asset_hash_documented:${filename}`)
}
for (const sourceHash of [
  '73d51b6e4f878cfc8cb258e04893b931775e79a54870772daf49ba185fb12bb9',
  '2a6bd2e7bbadc87853604216b6c7e2e3e7fe38a899295da455cba606edfd8405',
  '4de1eb5c433f10867327d8b6303bfc45635028e8c0eb416f167f10ddf3dbdf08',
  'ea7ad3bc36734e3f6ae76f6f0fa891bc7688c9dc948559f6299bb701e5396035',
  '2972c978b0ea9bd05164161184cd53f44335df49bec8767cede7c3e3e8d4e2f2',
]) check(checkoutCredits.includes(sourceHash), `shop_photo_source_hash_documented:${sourceHash}`)
const shopTemplates = validateShopBusinessTemplates()
const shopTemplateIds = shopTemplates.map((template) => template.id)
const publicShopTemplateIds = [...shopLanding.matchAll(/<a class="trade-card" href="https:\/\/app\.supermega\.dev\/shop\/\?template=([a-z0-9-]+)">/g)]
  .map((match) => match[1])
check(shopTemplateIds.length === 10, 'shop_trade_registry_count')
const shopTemplateCopy = shopProduct?.modules?.filter((module) => /^\d+ Myanmar trade templates — /.test(module)) || []
const expectedShopTemplateCopy = `${shopTemplates.length} Myanmar trade templates — ${shopTemplates.map((template) => template.name.en).join(', ')}`
check(shopTemplateCopy.length === 1, 'shop_trade_manifest_copy_once')
check(shopTemplateCopy[0] === expectedShopTemplateCopy, 'shop_trade_manifest_copy_matches_registry_exactly')
check(publicShopTemplateIds.length === 0, 'shop_sample_trade_links_removed')
check(!shopLanding.includes('id="first-job-templates"'), 'shop_sample_template_section_removed')

const allLandingHtml = landingPages.map((page) => readStatic(page.file)).join('\n')
for (const product of manifest.customerProducts) {
  check(!allLandingHtml.includes(`Set up ${product.name} data`), `assisted_setup_old_label_absent:${product.id}`)
}
for (const id of activeIds) {
  check(countOccurrences(readStatic(`${id}/index.html`), `href="/contact/?product=${id}">Request assisted setup</a>`) === 0, `assisted_setup_product_specific_count:${id}`)
}

const ecommerceLanding = readStatic('ecommerce/index.html')
for (const token of [
  'Your team confirms each order and payment.',
  'Arrange delivery with your customer.',
]) {
  check(!ecommerceLanding.includes(token), `ecommerce_internal_route_has_no_offer_copy:${token}`)
}
for (const forbidden of ['Storefront from real stock', 'Send the reviewed request into Shop.', 'Create a Shop-connected ordering page.']) {
  check(!`${JSON.stringify(manifest)}\n${ecommerceLanding}`.includes(forbidden), `ecommerce_old_claim_absent:${forbidden}`)
}

function productContract(id) {
  const product = manifest.customerProducts.find((candidate) => candidate.id === id)
  assert.ok(product, `missing product contract ${id}`)
  return product
}

function escapedHtml(value) {
  return String(value)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;')
}

function publicFirstJobDoors(html) {
  return [...html.matchAll(/<a class="trade-card first-job-card" data-template="([a-z0-9-]+)" href="([^"]+)">/g)]
    .map((match) => ({ id: match[1], href: match[2] }))
}

const plantProduct = productContract('plant')
const plantPrimaryWorkflow = plantProduct.templates.find((template) => template.id === 'production-control')
check(Boolean(plantPrimaryWorkflow), 'plant_primary_workflow_template_present')
const plantTemplates = validatePlantBusinessTemplates()
const plantLanding = readStatic('plant/index.html')
const plantDoors = publicFirstJobDoors(plantLanding)
check(plantTemplates.length === 2, 'plant_shipped_template_registry_count')
check(plantDoors.length === 0, 'plant_acquisition_doors_retired')
check(!plantLanding.includes('Open retained workspace') && plantLanding.includes('Existing workspace records are preserved'), 'plant_retained_records_without_tool_action')

for (const productId of ['website', 'ecommerce']) {
  const html = readStatic(`${productId}/index.html`)
  check(publicFirstJobDoors(html).length === 0, `${productId}_sample_doors_removed`)
  check(!html.includes('https://app.supermega.dev/settings/?'), `${productId}_no_local_setup_detour`)
  check(countOccurrences(html, 'href="https://app.supermega.dev/login"') === 1, productId + '_shared_sign_in_link')
}

const productOnboardingSource = readFileSync(resolve(root, 'showroom', 'src', 'core', 'ProductOnboardingPage.tsx'), 'utf8')
for (const token of [
  "const [businessTypeOpen, setBusinessTypeOpen] = useState(() => product === 'commerce')",
  '<optgroup label="Service businesses">',
  'Continue your saved ${onboardingProduct.name} workspace.',
  'resolveSetupTemplateDoor(product, setup, requestedTemplateId)',
  'Saved setup protected',
  'Continue saved {onboardingTemplate.name}',
  'Use {pendingRequestedWorkflowTemplate.name} for reviewed setup',
  'Existing ${onboardingProduct.name} records were not overwritten',
  "if (pendingRequestedWorkflowTemplate || pendingRequestedPlantIndustryPack) {",
]) {
  check(productOnboardingSource.includes(token), `public_template_door_saved_setup_guard:${token}`)
}

const coreCssSource = readFileSync(resolve(root, 'showroom', 'src', 'core', 'core-app.css'), 'utf8')
const mobileStepperColumns = '.shop-quantity-stepper { grid-template-columns: 44px 30px 44px; }'
const mobileStepperButtons = '.shop-quantity-stepper button { width: 44px; min-height: 44px; }'
check(countOccurrences(coreCssSource, mobileStepperColumns) === 2, 'shop_mobile_quantity_stepper_columns_44px_both_ranges')
check(countOccurrences(coreCssSource, mobileStepperButtons) === 2, 'shop_mobile_quantity_stepper_buttons_44_by_44_both_ranges')
check(!coreCssSource.includes('grid-template-columns: 40px 30px 40px'), 'shop_mobile_quantity_stepper_legacy_columns_absent')
check(!coreCssSource.includes('.shop-quantity-stepper button { width: 40px;'), 'shop_mobile_quantity_stepper_legacy_button_width_absent')

// Homepage carries exactly one Organization JSON-LD block sourced from the manifest.
const homeSchemaBlocks = [...home.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)]
check(homeSchemaBlocks.length === 1, 'home_structured_data_count')
const homeSchema = JSON.parse(homeSchemaBlocks[0]?.[1] || '{}')
check(homeSchema['@context'] === 'https://schema.org'
  && homeSchema['@type'] === 'Organization'
  && homeSchema.name === 'SuperMega'
  && homeSchema.url === new URL('/', `${manifest.release.productionDomain}/`).href
  && homeSchema.description === homePage.description, 'home_structured_data')

// Sitemap covers every public route exactly once with a well-formed lastmod.
const sitemap = readStatic('sitemap.xml')
const localizedDiscoverable = manifest.publicLocaleRoutes.filter((pair) => !pair.noindex && discoverablePages.some((page) => page.route === pair.englishRoute))
check((sitemap.match(/<url>/g) || []).length === discoverablePages.length + localizedDiscoverable.length, 'sitemap_url_count')
for (const id of ['plant', 'website', 'ecommerce']) {
  check(!sitemap.includes(`<loc>https://supermega.dev/${id}/</loc>`), `product_not_discoverable:${id}`)
}
for (const page of discoverablePages) {
  const canonical = new URL(page.route, `${manifest.release.productionDomain}/`).href
  check(sitemap.includes(`<loc>${canonical}</loc>`), `sitemap_route:${page.route}`)
}
for (const pair of localizedDiscoverable) {
  const canonical = new URL(pair.myanmarRoute, `${manifest.release.productionDomain}/`).href
  check(sitemap.includes(`<loc>${canonical}</loc>`), `sitemap_localized_route:${pair.myanmarRoute}`)
}
check(!sitemap.includes('/my/404.html') && !sitemap.includes('/my/plant/'), 'localized_sitemap_excludes_noindex_and_retained_routes')
check(/<lastmod>\d{4}-\d{2}-\d{2}<\/lastmod>/.test(sitemap), 'sitemap_lastmod_format')
check(readStatic('robots.txt').includes('Sitemap: https://supermega.dev/sitemap.xml'), 'robots_references_sitemap')

// Burmese pages share machine contracts while localizing visible copy and route metadata.
for (const pair of manifest.publicLocaleRoutes) {
  const html = readStatic(pair.myanmarFile)
  check(html.startsWith('<!doctype html>\n<html lang="my">'), `localized_document_language:${pair.myanmarRoute}`)
  if (pair.noindex) {
    check(html.includes('name="robots" content="noindex,nofollow"'), 'localized_404_noindex')
    continue
  }
  const canonical = new URL(pair.myanmarRoute, `${manifest.release.productionDomain}/`).href
  const englishCanonical = new URL(pair.englishRoute, `${manifest.release.productionDomain}/`).href
  check(html.includes(`<link rel="canonical" href="${canonical}" />`), `localized_canonical:${pair.myanmarRoute}`)
  check(html.includes(`<link rel="alternate" hreflang="en" href="${englishCanonical}" />`), `localized_alternate_en:${pair.myanmarRoute}`)
  check(html.includes(`<link rel="alternate" hreflang="my" href="${canonical}" />`), `localized_alternate_my:${pair.myanmarRoute}`)
  const localeSwitch = html.match(/<nav class="locale-switch"[\s\S]*?<\/nav>/)?.[0] || ''
  check(localeSwitch.includes(`href="${pair.englishRoute}" lang="en" hreflang="en"`)
    && localeSwitch.includes(`href="${pair.myanmarRoute}" lang="my" hreflang="my"`), `locale_switch_pair:${pair.myanmarRoute}`)
  const localizedNav = html.match(/<nav class="nav"[\s\S]*?<\/nav>/)?.[0] || ''
  check(localizedNav.includes('href="/my/shop/"') && localizedNav.includes('href="/my/contact/"')
    && localizedNav.includes('<a class="nav-link" href="https://app.supermega.dev/login">အကောင့်သို့ ဝင်ရန်</a>')
    && countOccurrences(localizedNav, 'href="https://app.supermega.dev/login"') === 1, 'localized_primary_nav:' + pair.myanmarRoute)
  check(html.includes('aria-current="page"'), `localized_current_route:${pair.myanmarRoute}`)
  check(!localizedNav.includes('href="/shop/"') && !localizedNav.includes('href="/contact/"'), `localized_internal_links_stay_local:${pair.myanmarRoute}`)
}
const localizedHome = readStatic('my/index.html')
const localizedHomeMain = localizedHome.match(/<main class="frame" id="content">[\s\S]*?<\/main>/)?.[0] || ''
const localizedShop = readStatic('my/shop/index.html')
const localizedContact = readStatic('my/contact/index.html')
const localizedPrivacy = readStatic('my/privacy/index.html')
const localizedShopMain = localizedShop.match(/<main class="frame" id="content">[\s\S]*?<\/main>/)?.[0] || ''
check(!/\b(?:Sites|Commerce)\b/.test(localizedHomeMain) && !/\b(?:Sites|Commerce)\b/.test(localizedShopMain), 'localized_home_and_shop_do_not_pitch_internal_products')
const localizedTypeCss = localizedHome.match(/<style>([\s\S]*?)<\/style>/)?.[1] || ''
check(localizedTypeCss.includes('html[lang="my"] .editorial-hero h1, html[lang="my"] .page-hero h1 { font-size: clamp(30px, 4vw, 46px); line-height: 1.4; letter-spacing: 0; }'), 'burmese_hero_type_hierarchy')
check(localizedContact.includes('.contact-page .contact-closed {') && localizedContact.includes('padding: 24px;')
  && localizedContact.includes('.contact-page .contact-email { max-width: 100%; overflow-wrap: anywhere; }'), 'myanmar_contact_email_layout_style')
check(readStatic('contact/index.html').includes('.contact-page .contact-closed {'), 'english_contact_closed_card_style')
check(localizedHome.includes('မြန်မာနိုင်ငံရှိ လုပ်ငန်းလုပ်ကိုင်သူများအတွက် လုပ်ငန်းသုံးဆော့ဖ်ဝဲ။'), 'localized_home_company_positioning')
check(localizedHome.includes('Shop သည် SuperMega ၏ သုံးစွဲသူများအတွက် ပထမဆုံးထုတ်ကုန်ဖြစ်ပြီး မြန်မာနိုင်ငံရှိ ကောင်တာအရောင်း၊ အော်ဒါနောက်ဆက်တွဲနှင့် လက်ကျန်စာရင်းအတွက် ဖွံ့ဖြိုးတည်ဆောက်နေပါသည်။'), 'localized_home_shop_first_product_scope')
check(localizedHome.includes('Shop ကို လေ့လာရန်') && localizedHome.includes('href="/my/shop/"'), 'localized_home_shop_action_opens_localized_product_page')
check(!localizedHomeMain.includes('class="home-contact"')
  && localizedHome.includes('<a class="nav-link" href="/my/contact/">ဆက်သွယ်ရန်</a>'), 'localized_home_no_closed_contact_cta_shared_navigation_retained')
check(!localizedHomeMain.includes('home-preview') && !localizedHomeMain.includes('/images/shop-checkout-'), 'localized_home_does_not_duplicate_shop_landing_preview')
check(localizedShop.includes('/images/shop-sell-390-my.png') && localizedShop.includes('/images/shop-checkout-820-my.png') && localizedShop.includes('/images/shop-checkout-1200-my.png')
  && localizedShop.includes('<source media="(max-width: 480px)" srcset="/images/shop-sell-390-my.png"')
  && !localizedShop.includes('/images/shop-sell-390-en.png')
  && !localizedShop.includes('/images/shop-checkout-390-my.png')
  && localizedShop.includes('data-shop-locale-proof="myanmar"')
  && localizedShop.includes('class="shop-scope"')
  && localizedShop.includes('ကောင်တာအရောင်းကို အဆင့်လိုက် ကြည့်ရန်')
  && localizedShop.includes('ကုန်ပစ္စည်းတစ်ခု ရွေးချယ်ရန်')
  && localizedShop.includes('လိုအပ်သောပစ္စည်းများကို ခြင်းတောင်းထဲ ထည့်ရန်')
  && localizedShop.includes('ပစ္စည်းများနှင့် စုစုပေါင်းကို ပြန်လည်စစ်ဆေးရန်')
  && localizedShop.includes('SuperMega သို့ ဆက်သွယ်ရန်')
  && !localizedShop.includes('id="shop"'), 'localized_shop_has_localized_scope_without_english_screenshot')
for (const token of ['Shop အကြောင်း SuperMega သို့ အီးမေးလ်ပို့ပါက', 'ဤဆိုက်က သင့်အစား မပို့ပါ။', 'Vercel Web Analytics က စာမျက်နှာကြည့်ရှုမှု စုစုပေါင်းကို', 'ဝန်ဆောင်မှုပေးသူအလိုက် အီးမေးလ်သိမ်းဆည်းသည့်ကာလကို ဤစာမျက်နှာတွင် မဖော်ပြထားပါ။']) {
  check(localizedPrivacy.includes(token), `localized_privacy_copy:${token}`)
}
check(!localizedPrivacy.includes('Collect what the work requires.') && !localizedPrivacy.includes('The public site uses the details you choose')
  && !localizedPrivacy.includes('We receive your name'), 'localized_privacy_english_copy_absent')
check(!localizedPrivacy.includes('သင့်မေးမြန်းချက်ကို ဖြည့်ပါ။'), 'localized_privacy_no_unrelated_fragment_replacement')
check(localizedPrivacy.includes('လွတ်လပ်စွာ ရေးသားထားသော စာသား') && !localizedPrivacy.includes('အခမဲ့စာသား'), 'localized_privacy_free_form_text_meaning')
check(!/\bContact\b/.test(localizedPrivacy), 'localized_privacy_has_no_english_contact_label')


check((home.match(/class="product-story"/g) || []).length === 0, 'home_has_no_product_story_duplicate')
check(home.includes('Myanmar Text'), 'home_myanmar_language_and_font_fallback')
for (const id of activeIds) {
  const html = readStatic(`${id}/index.html`)
  check(!html.includes('<details class="frame product-details">'), `workflows_not_hidden:${id}`)
  check(!html.includes('id="trades"') && !html.includes('id="free-sample"'), `no_sample_catalog:${id}`)
}
console.log(JSON.stringify({ ok: true, contract: 'supermega_public_landing_pages', checks, routes: landingPages.map((page) => page.route) }))
