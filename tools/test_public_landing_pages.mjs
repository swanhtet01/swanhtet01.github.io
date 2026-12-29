import { managedPortalEntryPath, managedAccountRequestUrl } from '../showroom/src/core/account-routes.ts'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { copyFileSync, cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { basename, resolve, sep } from 'node:path'
import { runInNewContext } from 'node:vm'

import { validatePlantBusinessTemplates } from '../showroom/src/products/plant/business-templates.ts'
import { validateShopBusinessTemplates } from '../showroom/src/products/shop/business-templates.ts'
import { activeProductContracts } from '../showroom/src/core/product-visibility.ts'
import { MY_PUBLIC_COPY } from './public_site_locales.mjs'
import { APP_DESCRIPTION } from './app_metadata.mjs'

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
const narrowNavigationCss = '.site-header .nav{grid-column:1 / -1;grid-row:2;display:grid;grid-template-columns:repeat(2,minmax(0,1fr));width:100%;border-top:1px solid var(--line);gap:0}'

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
check(publicGeneratorSource.includes('@media(max-width:500px){.site-header .header-inner{display:grid;')
  && countOccurrences(publicGeneratorSource, narrowNavigationCss) === 1
  && publicGeneratorSource.includes('.site-header .nav-link{min-height:44px;justify-content:center;')
  && !publicGeneratorSource.includes('@media (max-width: 360px) { .nav-link { display: none; }'), 'landing_narrow_navigation_remains_visible_source_contract')
check(publicGeneratorSource.includes('.locale-switch a { min-width: 44px; min-height: 44px;')
  && !publicGeneratorSource.includes('.locale-switch a{min-width:36px}')
  && publicGeneratorSource.includes('.locale-switch a:focus-visible, .nav-link:focus-visible'), 'locale_switch_target_and_focus_source_contract')
check(manifest.brand.version === 'cobalt-v1-2026-12'
  && manifest.brand.colors.accent === '#2563eb'
  && manifest.brand.colors.ink === '#14243d'
  && publicGeneratorSource.includes('--blue: ${brand.colors.accent};')
  && publicGeneratorSource.includes('--green: ${brand.colors.accent};')
  && publicGeneratorSource.includes('--shop: ${brand.colors.accent};')
  && publicGeneratorSource.includes('background:#eef4ff;border:1px solid #d7e4fb;')
  && publicGeneratorSource.includes('font-family:inherit; font-weight:650;')
  && !/#5b4ee8|#4538c8|rgba\(91,78,232|font-family:Georgia/.test(publicGeneratorSource), 'landing_cobalt_visual_system_source_contract')
check(publicGeneratorSource.includes('html[lang="my"] .home-index-list strong{line-height:1.5}')
  && publicGeneratorSource.includes('html[lang="my"] .home-index-state{font-size:13px;line-height:1.7}')
  && publicGeneratorSource.includes('html[lang="my"] .home-job{line-height:1.75}'), 'myanmar_mobile_label_spacing_source_contract')
check(!publicGeneratorSource.includes('#edf4f0') && !publicGeneratorSource.includes('#dce8e1'), 'landing_legacy_green_frames_removed')
const myanmarFont = readFileSync(resolve(staticDir, 'fonts/NotoSansMyanmar-variable.ttf'))
const myanmarFontLicense = readFileSync(resolve(staticDir, 'fonts/OFL-NotoSansMyanmar.txt'), 'utf8')
check(createHash('sha256').update(myanmarFont).digest('hex') === '7abbbfbe2514105d7ce94937aee3feb2ba89b73a256c8b77b5866bd9b83e32ec'
  && createHash('sha256').update(myanmarFontLicense).digest('hex') === 'c000d317288b00ee3c2bb72f30c57367df29fd9dc31c83bf6e362e21e9178680'
  && myanmarFontLicense.includes('SIL OPEN FONT LICENSE Version 1.1')
  && publicGeneratorSource.includes('url("/fonts/NotoSansMyanmar-variable.ttf")')
  && publicGeneratorSource.includes('html[lang="my"] .eyebrow { font-family: "Noto Sans Myanmar"'), 'myanmar_font_is_self_hosted_with_license')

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
    for (const disclosure of ['The counter, in one view.', 'Products, basket and total together.', 'Sample data only.', 'Shop is in development. Pilot access is not open.']) {
      check(html.includes(disclosure), `landing_shop_clear_scope:${disclosure}`)
    }
    for (const repeatedExample of ['1 · Find', '2 · Add', '3 · Review', 'A counter sale, step by step', 'Illustrative screen and flow use synthetic records.', 'Bananas (bunch) · sample on-hand count 34', 'Sample total: 8,500 (fictional example)', 'Static app-interface render using synthetic sample records. No sale or payment is processed here.']) {
      check(!html.includes(repeatedExample), `landing_shop_avoids_repeating_screen_example:${repeatedExample}`)
    }
    check(countOccurrences(html, 'class="shop-sample-disclosure"') === 0, 'landing_shop_has_no_duplicate_synthetic_data_disclosure')
    check(countOccurrences(html, 'class="home-status"') === 1 && html.includes('Shop is in development. Pilot access is not open.'), 'landing_shop_has_one_pilot_status_notice')
    check(countOccurrences(html, 'src="/images/shop-checkout-820-en.png"') === 4
      && countOccurrences(html, '<source media="(min-width: 1101px)" srcset="/images/shop-checkout-1200-en.png" width="1200" height="900">') === 1
      && countOccurrences(html, 'class="shop-mobile-proof"') === 1
      && html.includes('class="shop-proof-crop shop-proof-product"')
      && html.includes('class="shop-proof-crop shop-proof-basket"')
      && html.includes('class="shop-proof-crop shop-proof-total"')
      && !html.includes('/images/shop-checkout-390-en.png')
      && !html.includes('class="shop-mobile-capture"')
      && !html.includes('class="shop-mobile-sale"')
      && !html.includes('/images/sample-banana.png')
      && !html.includes('/images/sample-mango.png')
      && !html.includes('shop-sell-390-en.png')
      && !html.includes('data:image/gif;base64'), 'landing_shop_mobile_shows_product_total_basket_from_one_capture')
    const productIndex = html.indexOf('class="shop-proof-crop shop-proof-product"')
    const totalIndex = html.indexOf('class="shop-proof-crop shop-proof-total"')
    const basketIndex = html.indexOf('class="shop-proof-crop shop-proof-basket"')
    check(productIndex >= 0 && productIndex < totalIndex && totalIndex < basketIndex,
      'landing_shop_mobile_product_total_basket_order')
    check(html.includes('class="shop-mobile-proof" role="group" aria-label="Product, total and basket details cropped from one Shop sample screen"'),
      'landing_shop_mobile_group_label_matches_order')
    check(html.includes('.shop-page-hero { display:grid; grid-template-columns:minmax(300px,.68fr) minmax(0,1.32fr);'), 'landing_shop_desktop_proof_beside_copy')
    check(html.includes('aria-label="Illustrative Shop counter sale"') && html.includes('alt="Shop sell screen with sample products, basket and total"'), 'landing_shop_proof_is_labeled_as_sell_screen')
    check(html.includes('<figcaption>Shop sample screen — sample data only. No real sale or payment occurs on this page.</figcaption>'), 'landing_shop_figure_has_visible_sample_caption')
    check(!html.includes('/images/platform-stock.jpg'), 'landing_shop_does_not_scale_old_stock_image')
    check(!html.includes('id="shop-focus"') && !html.includes('class="shop-guide"') && !html.includes('class="shop-contact-bridge"'), 'landing_shop_omits_redundant_guide_and_contact_card')
    check(!html.includes('class="shop-hero-actions"')
      && !html.includes('<a class="button primary" href="/contact/">Contact us</a>'), 'landing_shop_has_no_pilot_or_support_intake_action')
    check(!html.includes('Ask about Shop') && !html.includes('See Shop screens') && !html.includes('Discuss Shop'), 'landing_shop_omits_rejected_hero_actions')
    check(html.indexOf('class="shop-hero-copy"') < html.indexOf('class="shop-hero-proof"'), 'landing_shop_copy_precedes_visual')
    check(countOccurrences(html, 'loading="eager"') === 4
      && countOccurrences(html, 'loading="eager" fetchpriority="high"') === 2,
      'landing_shop_sample_captures_load_before_first_view')
    check(html.slice(html.indexOf('<main class="frame" id="content">')).indexOf('class="shop-hero-copy"') < html.slice(html.indexOf('<main class="frame" id="content">')).indexOf('class="shop-hero-proof"')
      && html.includes('.shop-page-hero{margin:18px auto 36px;border-radius:22px;padding:28px 18px 22px;')
      && html.includes('@media(max-width:560px){')
      && html.includes('.shop-checkout-picture { display:none; }')
      && html.includes('.shop-mobile-proof { display:grid;')
      && !html.includes('.shop-page-hero .shop-hero-proof{display:none}')
      && !html.includes('.shop-page-hero .shop-hero-proof,.shop-page-hero .shop-my-visual{order:-1}'), 'landing_shop_mobile_copy_and_proof_visible_in_order')
    check(html.includes('aria-label="Illustrative Shop counter sale"'), 'landing_shop_sample_visual_is_labeled')
    check(!html.includes('Part of the SuperMega platform.'), 'landing_shop_has_no_empty_platform_filler')
    check(!html.includes('class="feature-line"'), 'landing_shop_has_no_feature_line')
  } else {
    check(html.includes('class="feature-line"'), `landing_interface_and_features:${page.route}`)
  }
  check(!html.includes('href="https://app.supermega.dev/login"'), 'landing_unverified_signin_route_absent:' + page.route)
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
check(shopContact.includes('Shop pilot access is not open yet.')
  && shopContact.includes('This website isn’t taking pilot applications or support requests.')
  && shopContact.includes('<a class="button primary contact-email" href="mailto:swanhtet@supermega.dev">Open email draft</a>')
  && shopContact.includes('Nothing is sent until you press Send in your email app.')
  && !/<form\b/i.test(shopContact)
  && shopContact.includes('href="/privacy/"'), 'landing_shop_contact_has_draft_without_pilot_intake')
check(!readStatic('shop/index.html').includes('Nothing is sent until you press Send.'), 'landing_shop_has_no_email_mechanics_in_hero')
check(myanmarShop.includes('href="/my/contact/">'), 'landing_myanmar_shop_contact_uses_local_contact_page')
check(myanmarShop.includes('html[lang="my"] .shop-page-hero h1{font-size:clamp(26px,7vw,32px);line-height:1.48}'), 'landing_myanmar_shop_narrow_type_is_readable')
check(countOccurrences(myanmarShop, 'src="/images/shop-checkout-820-my.png"') === 4
  && countOccurrences(myanmarShop, '<source media="(min-width: 1101px)" srcset="/images/shop-checkout-1200-my.png" width="1200" height="900">') === 1
  && !myanmarShop.includes('/images/shop-checkout-390-my.png')
  && !myanmarShop.includes('/images/shop-sell-390-my.png')
  && !myanmarShop.includes('/images/shop-sell-390-en.png')
  && !myanmarShop.includes('/images/shop-checkout-390-en.png')
  && !myanmarShop.includes('data:image/gif;base64')
  && myanmarShop.includes('data-shop-locale-proof="myanmar"'), 'landing_myanmar_shop_uses_localized_actual_app_captures')
check(!myanmarShop.includes('id="shop-focus"') && !myanmarShop.includes('class="shop-guide-list"'), 'landing_myanmar_shop_omits_redundant_basket_guide')
check(myanmarShop.includes('aria-label="ဆိုင်အရောင်းလုပ်ငန်းစဉ် နမူနာ"')
  && myanmarShop.includes('alt="နမူနာကုန်ပစ္စည်းများနှင့် စုစုပေါင်းငွေပါသော ဆိုင်အရောင်းမျက်နှာပြင်"')
  && myanmarShop.includes('နမူနာခြင်းတောင်း')
  && countOccurrences(myanmarShop, 'class="shop-sample-disclosure"') === 0
  && countOccurrences(myanmarShop, 'class="home-status"') === 1
  && myanmarShop.includes('စမ်းသပ်အသုံးပြုခွင့်ကို ယခု မဖွင့်သေးပါ။')
  && myanmarShop.includes('ကောင်တာအရောင်းကို တစ်မျက်နှာတည်းမှာ ကြည့်ပါ။')
  && myanmarShop.includes('ပစ္စည်း၊ ခြင်းတောင်းနှင့် စုစုပေါင်းငွေကို တစ်နေရာတည်းတွင် ကြည့်ပါ။')
  && myanmarShop.includes('နမူနာဒေတာသာ ပြထားသည်။')
  && !myanmarShop.includes('class="shop-hero-actions"')
  && !myanmarShop.includes('<a class="button primary" href="/my/contact/">ဆက်သွယ်ရန်</a>')
  && myanmarShop.includes('alt="ဆိုင်နမူနာခြင်းတောင်းရှိ ပစ္စည်းများနှင့် အရေအတွက်များ"')
  && myanmarShop.includes('alt="ဆိုင်နမူနာ စုစုပေါင်းငွေနှင့် ငွေသားအရောင်းခလုတ်"')
  && !myanmarShop.includes('shop-grocery-photos/'), 'landing_myanmar_shop_flow_disclosure_is_localized_and_truthful')
check(myanmarShop.includes('<figcaption>ဆိုင်နမူနာမျက်နှာပြင် — နမူနာဒေတာသာ ဖြစ်သည်။ ဤစာမျက်နှာတွင် အမှန်တကယ် အရောင်း သို့မဟုတ် ငွေပေးချေမှု မရှိပါ။</figcaption>'), 'landing_myanmar_shop_figure_has_visible_sample_caption')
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
for (const token of ['Site measurement', 'How the public site is configured for site measurement and the current privacy-contact status.', 'This site is configured to use Vercel Web Analytics and Speed Insights on the production domains for page visits and site performance.', 'The site configuration does not add names, email addresses, messages, customer records, payment details or commercial records.', 'If these tools run, Vercel may add the time of a visit, referrer, approximate location, browser, operating system and device information to its reports.', 'Public contact', 'Choosing the email link opens a draft in your email app; the message is sent only after you press Send.', 'Privacy questions', 'For a privacy question, email the SuperMega company mailbox directly.']) {
  check(privacy.includes(token), `public_observability_privacy_disclosure:${token}`)
}
check(privacy.includes('<a href="mailto:swanhtet@supermega.dev">Open privacy email draft</a>')
  && !/<form\b|<button\b[^>]*type=["']submit|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|fetch\(/i.test(privacy), 'privacy_has_email_draft_without_form')

const contact = readStatic('contact/index.html')
const contactMy = readStatic('my/contact/index.html')
for (const [route, html, heading, closedBody, privacyPath, privacyLabel] of [
  ['/contact/', contact, 'Get in touch.', 'This website isn’t taking pilot applications or support requests.', '/privacy/', 'Privacy notice'],
  ['/my/contact/', contactMy, 'ဆက်သွယ်လိုက်ပါ။', 'ဤဝဘ်ဆိုက်မှ စမ်းသပ်အသုံးပြုခွင့် လျှောက်ထားမှုများ သို့မဟုတ် အကူအညီတောင်းဆိုမှုများကို လက်မခံသေးပါ။', '/my/privacy/', 'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်'],
]) {
  const main = html.slice(html.indexOf('<main'), html.indexOf('</main>') + '</main>'.length)
  check(html.includes('<html lang=\"' + (route.startsWith('/my/') ? 'my' : 'en') + '\">'), `contact_locale:${route}`)
  check(main.includes(heading) && main.includes(closedBody), `contact_closed_state:${route}`)
  check(main.split('href="mailto:swanhtet@supermega.dev"').length === 2, `contact_has_one_company_email_draft:${route}`)
  check(main.includes(route.startsWith('/my/') ? 'အီးမေးလ်မူကြမ်းဖွင့်ရန်' : 'Open email draft'), `contact_draft_action_localized:${route}`)
  check(main.includes(route.startsWith('/my/') ? 'သင့်အီးမေးလ်အက်ပ်တွင် “ပို့ရန်” ကိုနှိပ်မှသာ စာပို့မည်။' : 'Nothing is sent until you press Send in your email app.'), `contact_draft_requires_user_send:${route}`)
  check(main.includes(`href=\"${privacyPath}\">${privacyLabel}</a>`), `contact_privacy_link:${route}`)
  if (route.startsWith('/my/')) check(!/\bContact\b/.test(main), `contact_myanmar_has_no_english_contact_label:${route}`)
  check(!/<form\b|<button\b[^>]*type=[\"']submit|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|fetch\(/i.test(main), `contact_has_no_submission_controls:${route}`)
  check(!/business workflow|workflow you want to improve|Tell us a little about your business|which company workflow should run better|သင့်လုပ်ငန်းစဉ်|သင့်လုပ်ငန်းနှင့် လိုအပ်ချက်/.test(html), `contact_has_no_broad_workflow_offer:${route}`)
}
const contactConfig = JSON.parse(readFileSync(resolve(root, '.vercel/output/config.json'), 'utf8'))
check(contact.includes('<meta name="description" content="Contact SuperMega with a question about Shop or the company. Shop pilot access is not open yet." />'), 'contact_metadata_draft_scope')
check(!contactConfig.routes.some(route => /contact-submissions/.test(route.src || '') || /contact-submissions/.test(route.dest || '')), 'contact_submission_route_absent')

// Homepage links each product to its landing page without replacing the guided sample CTA.
const home = readStatic('index.html')
const homeMain = home.match(/<main class="frame" id="content">[\s\S]*?<\/main>/)?.[0] || ''
const homePage = manifest.pages.find((page) => page.route === '/')
const expectedHomeDescription = APP_DESCRIPTION
check(homePage?.file === 'index.html', 'home_manifest_entry_exact')
check(homePage?.title === 'SuperMega | Business software', 'home_manifest_business_title_exact')
check(!/first customer product|first product|first customer-facing product|ပထမဆုံး\s*ထုတ်ကုန်|ပထမဆုံးထုတ်ကုန်/i.test(`${JSON.stringify(manifest.company)}\n${home}\n${readStatic('my/index.html')}`), 'unsupported_first_product_claim_absent')
for (const token of [
  `<title>${homePage.title}</title>`,
  `<meta name="description" content="${expectedHomeDescription}" />`,
  `<meta property="og:title" content="${homePage.title}" />`,
  `<meta property="og:description" content="${expectedHomeDescription}" />`,
]) {
  check(home.includes(token), `home_metadata_shared_app_copy:${token}`)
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
for (const [route, html] of [['home', home], ['shop', shopLanding]]) {
  check(!/\bsync(?:ed|ing)?\b/i.test(html), `${route}_does_not_claim_unverified_sync`)
}
for (const [route, html] of [['/', home], ['/shop/', shopLanding], ['/contact/', contact]]) {
  const header = html.match(/<header class="site-header">([\s\S]*?)<\/header>/)?.[0] || ''
  check(header.includes('<svg class="brand-mark" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 72 44" width="54" height="44" aria-hidden="true" focusable="false"><path d="M10 9 26 22 10 35M35 35h27" fill="none" stroke="#2563eb" stroke-width="6" stroke-linecap="round" stroke-linejoin="round"/></svg>'), `shared_company_mark:${route}`)
  check(header.includes('<nav class="nav" aria-label="Primary navigation">'), `shared_primary_navigation:${route}`)
  check(header.includes('<a class="nav-link" href="/shop/"'), `shared_shop_navigation:${route}`)
  check(header.includes('<a class="nav-link" href="/contact/"'), `shared_contact_navigation:${route}`)
  check(!header.includes('app.supermega.dev/login'), 'shared_unverified_signin_absent:' + route)
}
check(home.includes(manifest.company.positioning), 'company_homepage_positioning_from_manifest')
check(home.includes('<h2>SuperMega POS</h2>') && home.includes('Shop is an illustrative counter preview. Café and Service templates are in development.') && !home.includes('Shop is a SuperMega product'), 'company_homepage_distinguishes_company_and_pos_template')
check(!homeMain.includes('SuperMega is the company.') && !homeMain.includes('Visible basket details'), 'company_homepage_omits_meta_copy')
check(!home.includes('Product proof')
  && !home.includes('choosing a product')
  && !home.includes('changing the basket quantity')
  && !home.includes('sample task described above'), 'company_homepage_does_not_claim_static_interaction')
check(home.includes('Pilot access is not open.'), 'homepage_shop_status')
check(home.includes('.home-workflow-index { align-self:start; border:0; border-top:2px solid #12203a;')
  && home.includes('.home-index-list li:nth-child(1) { border-left-color:#2563eb; }')
  && home.includes('.home-index-list li:nth-child(2) { border-left-color:#a85e43; }')
  && home.includes('.home-index-list li:nth-child(3) { border-left-color:#60738c; }'), 'homepage_workflow_cues_are_distinct_and_restrained')
check(homeMain.indexOf('class="home-workflow-index"') < homeMain.indexOf('id="home-shop-entry"'), 'homepage_workflow_index_precedes_product_explanation_on_mobile')
check(homeMain.includes('<h1>One POS. Three ways to sell.</h1>')
  && homeMain.includes('<p class="home-job">SuperMega is building one point-of-sale product for Myanmar shops, cafés and service businesses.</p>')
  && homeMain.indexOf('class="home-job"') < homeMain.indexOf('class="home-workflow-index"'), 'homepage_company_story_precedes_workflow_index')
check(homeMain.indexOf('<a class="button primary" href="/shop/">Explore Shop</a>') < homeMain.indexOf('class="home-workflow-index"')
  && countOccurrences(homeMain, '<a class="button primary" href="/shop/">Explore Shop</a>') === 1, 'homepage_single_shop_action_precedes_workflows')
check(home.includes('<section class="editorial-hero home-identity">')
  && !homeMain.includes('class="hero-brand"')
  && !home.includes('<aside class="home-next-step"'), 'homepage_company_and_product_hierarchy')
check(home.includes('<a class="button primary" href="/shop/">Explore Shop</a>') && home.includes('id="home-shop-entry"'), 'homepage_shop_entry_present')
check(!home.includes('class="home-contact"')
  && home.includes('<a class="nav-link" href="/contact/">Contact</a>')
  && !homeMain.includes('href="/contact/"'), 'homepage_restrained_contact_path')
check(home.includes('<div class="shell home-shell">'), 'homepage_company_layout_fills_viewport')
check(!homeMain.includes('See a sample Shop product list beside a sale summary.') && !homeMain.includes('id="products"') && !homeMain.includes('home-preview'), 'homepage_stale_preview_copy_absent')
check(countOccurrences(homeMain, 'class="home-product-entry journey-panel"') === 1
  && countOccurrences(homeMain, 'class="home-workflow-index"') === 1
  && countOccurrences(homeMain, 'class="home-index-list"') === 1
  && homeMain.indexOf('<strong>Shop</strong>') < homeMain.indexOf('<strong>Café</strong>')
  && homeMain.indexOf('<strong>Café</strong>') < homeMain.indexOf('<strong>Service</strong>')
  && homeMain.includes('Sample data only. No sale or payment occurs on this website.')
  && !/shop-hero-proof|shop-mobile-proof|shop-mobile-sale|shop-checkout-(?:390|820|1200)|\bMMK\b/.test(homeMain), 'homepage_distinct_workflow_index_without_repeated_shop_capture')
check(checkoutCredits.includes('shop-checkout-820-en.png') && checkoutCredits.includes('shop-checkout-1200-en.png')
  && checkoutCredits.includes('All renders contain fictional records.')
  && checkoutCredits.includes('They are widget captures, not installed-app, payment integration, physical printer, device, or merchant acceptance.'), 'shop_capture_assets_have_source_and_rights_boundary')
check(!home.includes('id="website"') && !home.includes('id="ecommerce"'), 'homepage_internal_routes_not_customer_offerings')
check(!home.includes('Sites is managed internally') && !home.includes('Commerce is managed internally'), 'homepage_no_internal_product_pitches')
check(!home.includes('Manage sales and stock. Publish your website. Take orders online.'), 'homepage_old_availability_lede_absent')
check(!home.includes('class="feature-line"'), 'homepage_no_unqualified_feature_bullets')
for (const [route, html] of [['/', home], ...activeIds.map(id => [`/${id}/`, readStatic(`${id}/index.html`)])]) {
  const body = html.slice(html.indexOf('<body')).replace(/<script[\s\S]*?<\/script>/g, '')
  check(!body.includes('href="https://app.supermega.dev/login"'), 'no_unverified_signin_route:' + route)
  check(!/<button\b/.test(body), `no_extra_buttons:${route}`)
  for (const forbidden of ['Open Shop', 'Open Ecommerce', 'Open Website', 'Profit Control', 'Choose shop type', 'Request assisted setup', 'trial', 'demo', 'theme-toggle', 'dark mode']) {
    check(!body.toLowerCase().includes(forbidden.toLowerCase()), `no_clutter:${route}:${forbidden}`)
  }
  check(!/<(a|button)\b[^>]*>[^<]*\bpreview\b[^<]*<\/\1>/i.test(body), `no_unlabeled_preview_cta:${route}`)
  check(!/href="https:\/\/app\.supermega\.dev\//.test(body), 'no_unverified_app_detours:' + route)
}
check(!home.includes('id="shop"'), 'homepage_shop_story_absent')
for (const id of ['website', 'ecommerce']) check(!home.includes(`id="${id}"`), `homepage_internal_story_absent:${id}`)
for (const filename of ['platform-pages.jpg', 'platform-catalog.jpg']) {
  const image = readFileSync(resolve(staticDir, 'images', filename))
  check(image.subarray(0, 3).equals(Buffer.from([255,216,255])), `screenshot_jpeg:${filename}`)
  check(image.length > 10000, `screenshot_not_empty:${filename}`)
}
for (const [filename, dimensions, sha256] of [
  ['shop-checkout-390-en.png', [390, 844], '1d23a0987670526169e3c463d6dd7869b8ea7c5776c1f244da1418a476add32f'],
  ['shop-checkout-820-en.png', [820, 1000], 'd24c883fd853a300263058ad5fd9640d164095c720fec575986d25914c58f32d'],
  ['shop-checkout-1200-en.png', [1200, 900], '4d5a53f9fe3feda58fde3817cc8b346539d720806772fcc03e9f72790871d2d5'],
  ['shop-checkout-390-my.png', [390, 844], '4624a4c557e79cb27d0e3dee52f888ee8f0442363a73b2f6d67da263f84eb52f'],
  ['shop-checkout-820-my.png', [820, 1000], '2720a0044d0141678e428c9094b25a3176147be69f7dd9f8a08c08ecf77780b6'],
  ['shop-checkout-1200-my.png', [1200, 900], 'f608854e353282b426c3fff856eaf4d94b1898c943a005d850b1afdea889729e'],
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
  check(!html.includes('href="https://app.supermega.dev/login"'), productId + '_unverified_signin_absent')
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

// Homepage carries exactly one Organization JSON-LD block sourced from shared app metadata.
const homeSchemaBlocks = [...home.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)]
check(homeSchemaBlocks.length === 1, 'home_structured_data_count')
const homeSchema = JSON.parse(homeSchemaBlocks[0]?.[1] || '{}')
check(homeSchema['@context'] === 'https://schema.org'
  && homeSchema['@type'] === 'Organization'
  && homeSchema.name === 'SuperMega'
  && homeSchema.url === new URL('/', `${manifest.release.productionDomain}/`).href
  && homeSchema.description === expectedHomeDescription, 'home_structured_data')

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
    && !localizedNav.includes('app.supermega.dev/login'), 'localized_primary_nav_without_unverified_signin:' + pair.myanmarRoute)
  check(html.includes('aria-current="page"'), `localized_current_route:${pair.myanmarRoute}`)
  check(!localizedNav.includes('href="/shop/"') && !localizedNav.includes('href="/contact/"'), `localized_internal_links_stay_local:${pair.myanmarRoute}`)
}
const localizedHome = readStatic('my/index.html')
const localizedHomeMain = localizedHome.match(/<main class="frame" id="content">[\s\S]*?<\/main>/)?.[0] || ''
const localizedShop = readStatic('my/shop/index.html')
const localizedContact = readStatic('my/contact/index.html')
const localizedPrivacy = readStatic('my/privacy/index.html')
const localizedShopMain = localizedShop.match(/<main class="frame" id="content">[\s\S]*?<\/main>/)?.[0] || ''
const myProductIndex = localizedShopMain.indexOf('class="shop-proof-crop shop-proof-product"')
const myTotalIndex = localizedShopMain.indexOf('class="shop-proof-crop shop-proof-total"')
const myBasketIndex = localizedShopMain.indexOf('class="shop-proof-crop shop-proof-basket"')
check(myProductIndex >= 0 && myProductIndex < myTotalIndex && myTotalIndex < myBasketIndex,
  'localized_shop_mobile_product_total_basket_order')
check(localizedShopMain.includes('class="shop-mobile-proof" role="group" aria-label="ဆိုင်နမူနာမျက်နှာပြင်တစ်ခုမှ ပစ္စည်း၊ စုစုပေါင်းငွေနှင့် ခြင်းတောင်း အသေးစိတ်"'),
  'localized_shop_mobile_group_label_matches_order')
check(!/\b(?:Sites|Commerce)\b/.test(localizedHomeMain) && !/\b(?:Sites|Commerce)\b/.test(localizedShopMain), 'localized_home_and_shop_do_not_pitch_internal_products')
for (const [route, html] of [['localized_home', localizedHome], ['localized_shop', localizedShop]]) {
  check(!/\bsync(?:ed|ing)?\b/i.test(html), `${route}_does_not_claim_unverified_sync`)
}
const localizedTypeCss = localizedHome.match(/<style>([\s\S]*?)<\/style>/)?.[1] || ''
check(localizedTypeCss.includes('html[lang="my"] .editorial-hero h1, html[lang="my"] .page-hero h1 { font-size: clamp(30px, 4vw, 46px); line-height: 1.4; letter-spacing: 0; }'), 'burmese_hero_type_hierarchy')
check(localizedContact.includes('.contact-page .contact-closed {') && localizedContact.includes('padding: clamp(22px,3vw,30px);'), 'myanmar_contact_closed_layout_style')
check(readStatic('contact/index.html').includes('.contact-page .contact-closed {'), 'english_contact_closed_layout_style')
check(localizedHome.includes('မြန်မာလုပ်ငန်းများအတွက် ဆော့ဖ်ဝဲ'), 'localized_home_company_positioning')
check(localizedHome.includes('ဆိုင်ကောင်တာနမူနာကို သရုပ်ပြရန် ပြထားပြီး')
  && localizedHome.includes('စမ်းသပ်အသုံးပြုခွင့်ကို ယခု မဖွင့်သေးပါ။'), 'localized_home_company_product_scope')
check(!localizedHome.includes('ကုန်ပစ္စည်းရွေးခြင်း')
  && !localizedHome.includes('အရေအတွက်ပြင်ခြင်း')
  && !localizedHome.includes('နမူနာလုပ်ငန်း'), 'localized_home_does_not_claim_static_interaction')
check(localizedHome.includes('ဆိုင်ကို ကြည့်ရန်') && localizedHome.includes('href="/my/shop/"'), 'localized_home_shop_action_opens_localized_product_page')
check(localizedHomeMain.includes('<h1>POS တစ်ခု၊ အရောင်းပုံစံ သုံးမျိုး။</h1>')
  && localizedHomeMain.includes('<p class="home-job">SuperMega သည် မြန်မာနိုင်ငံရှိ ဆိုင်များ၊ ကဖေးများနှင့် ဝန်ဆောင်မှုလုပ်ငန်းများအတွက် POS ထုတ်ကုန်တစ်ခုကို တည်ဆောက်နေပါသည်။</p>')
  && localizedHomeMain.indexOf('class="home-job"') < localizedHomeMain.indexOf('class="home-workflow-index"')
  && !localizedHomeMain.includes('One POS. Three ways to sell.'), 'localized_home_company_story_precedes_workflows')
check(localizedHomeMain.indexOf('<a class="button primary" href="/my/shop/">ဆိုင်ကို ကြည့်ရန်</a>') < localizedHomeMain.indexOf('class="home-workflow-index"')
  && countOccurrences(localizedHomeMain, '<a class="button primary" href="/my/shop/">ဆိုင်ကို ကြည့်ရန်</a>') === 1, 'localized_home_single_shop_action_precedes_workflows')
check(!localizedHomeMain.includes('class="home-contact"')
  && localizedHome.includes('<a class="nav-link" href="/my/contact/">ဆက်သွယ်ရန်</a>'), 'localized_home_no_closed_contact_cta_shared_navigation_retained')
check(!localizedHomeMain.includes('home-preview')
  && countOccurrences(localizedHomeMain, 'class="home-product-entry journey-panel"') === 1
  && countOccurrences(localizedHomeMain, 'class="home-workflow-index"') === 1
  && localizedHomeMain.includes('aria-label="ဖွံ့ဖြိုးတည်ဆောက်နေသော POS လုပ်ငန်းစဉ်များ"')
  && localizedHomeMain.includes('သရုပ်ပြနမူနာ')
  && localizedHomeMain.includes('ဖွံ့ဖြိုးတည်ဆောက်နေဆဲ')
  && localizedHomeMain.includes('နမူနာဒေတာသာ ဖြစ်သည်။ ဤဝဘ်ဆိုက်တွင် အရောင်း သို့မဟုတ် ငွေပေးချေမှု မလုပ်ဆောင်ပါ။')
  && !/shop-hero-proof|shop-mobile-proof|shop-mobile-sale|shop-checkout-(?:390|820|1200)|\bMMK\b/.test(localizedHomeMain)
  && !localizedHomeMain.includes('href="/my/contact/"'), 'localized_home_distinct_workflow_index_without_shop_capture')
check(countOccurrences(localizedShop, 'src="/images/shop-checkout-820-my.png"') === 4
  && countOccurrences(localizedShop, '<source media="(min-width: 1101px)" srcset="/images/shop-checkout-1200-my.png" width="1200" height="900">') === 1
  && !localizedShop.includes('/images/shop-checkout-390-my.png')
  && !localizedShop.includes('/images/shop-sell-390-my.png')
  && !localizedShop.includes('/images/shop-sell-390-en.png')
  && !localizedShop.includes('/images/shop-checkout-390-en.png')
  && localizedShop.includes('data-shop-locale-proof="myanmar"')
  && !localizedShop.includes('class="shop-guide"')
  && localizedShop.includes('ကောင်တာအရောင်းကို တစ်မျက်နှာတည်းမှာ ကြည့်ပါ။')
  && localizedShop.includes('ဆက်သွယ်ရန်')
  && localizedShop.includes('နမူနာခြင်းတောင်း')
  && !localizedShop.includes('id="shop"'), 'localized_shop_has_localized_basket_guide_without_english_screenshot')
check(!/\b(?:USD|MMK)\b|\$\s*\d|Mango \(each\)|Bananas \(bunch\)/i.test(localizedShopMain)
  && countOccurrences(localizedShopMain, 'class="shop-mobile-proof"') === 1
  && countOccurrences(localizedShopMain, 'class="shop-mobile-sale"') === 0, 'localized_shop_has_no_english_sale_fragment')
for (const token of ['Vercel Web Analytics နှင့် Speed Insights အသုံးပြုနိုင်အောင် စီစဉ်ထားပါသည်။', 'ဤကိရိယာများ လည်ပတ်ပါက Vercel သည် အစီရင်ခံချက်တွင် လာရောက်ကြည့်ရှုသည့်အချိန်၊ ရည်ညွှန်းလာသည့်စာမျက်နှာ၊ ခန့်မှန်းတည်နေရာ၊ ဘရောက်ဇာ၊ လည်ပတ်မှုစနစ်နှင့် စက်ပစ္စည်းအချက်အလက်တို့ကို ထည့်နိုင်ပါသည်။', 'အများပြည်သူ ဆက်သွယ်မှု', 'အီးမေးလ်လင့်ခ်ကို ရွေးချယ်ပါက သင့်အီးမေးလ်အက်ပ်တွင် မူကြမ်းတစ်စောင် ဖွင့်ပါမည်။ သင် “ပို့ရန်” ကိုနှိပ်ပြီးမှသာ မက်ဆေ့ချ်ကို ပို့ပါမည်။ စာပို့ရာတွင် သင့်အီးမေးလ်အက်ပ်နှင့် အီးမေးလ်ဝန်ဆောင်မှုပေးသူများကို အသုံးပြုပြီး မက်ဆေ့ချ်သည် SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ ရောက်ရှိနိုင်ပါသည်။ မိတ္တူများသည် သင့်အီးမေးလ်ဝန်ဆောင်မှုပေးသူထံ၊ ထိုစာတိုက်ပုံးနှင့် ကုမ္ပဏီဘက်မှ ပြန်ကြားစာများ သို့မဟုတ် ကုမ္ပဏီအတွင်း ပြန်လည်ပို့စာများတွင် ကျန်ရှိနိုင်ပါသည်။ မျှဝေရန် သင်ရွေးချယ်သည့် အချက်အလက်များကိုသာ ထည့်ပါ။ ငွေပေးချေမှုအချက်အလက် သို့မဟုတ် ဖောက်သည်မှတ်တမ်းများ မပို့ပါနှင့်။ ဖျက်ခြင်း သို့မဟုတ် သိမ်းဆည်းထားမည့်ကာလတစ်ခုနှင့်ပတ်သက်၍ SuperMega က ကတိမပေးပါ။', 'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ မေးခွန်းများ', 'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ မေးခွန်းရှိပါက SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ တိုက်ရိုက် အီးမေးလ်ပို့ပါ။']) {
  check(localizedPrivacy.includes(token), `localized_privacy_copy:${token}`)
}
check(!localizedPrivacy.includes('Collect what the work requires.') && !localizedPrivacy.includes('The public site uses the details you choose')
  && !localizedPrivacy.includes('We receive your name'), 'localized_privacy_english_copy_absent')
check(!localizedPrivacy.includes('သင့်မေးမြန်းချက်ကို ဖြည့်ပါ။'), 'localized_privacy_no_unrelated_fragment_replacement')
check(!/How the public site measures visits|အများပြည်သူသုံး ဝဘ်ဆိုက်က လာရောက်ကြည့်ရှုမှုများကို တိုင်းတာပုံ|The public site uses Vercel Web Analytics|handle delivery to the SuperMega company mailbox|SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ ပို့ဆောင်ပါသည်။|seven English page paths|Core Web Vitals|Source code or a reachable script|No response time is promised|အင်္ဂလိပ်စာမျက်နှာလမ်းကြောင်း ခုနစ်ခု|ပြန်ကြားမည့်အချိန်ကို ကတိမပေးပါ။|telemetry/.test(privacy + localizedPrivacy), 'privacy_unverified_or_editorial_claim_absent')
check(!/\bContact\b/.test(localizedPrivacy), 'localized_privacy_has_no_english_contact_label')
check(!/<a class="button primary" href="\/(?:my\/)?contact\/">/.test(privacy + localizedPrivacy), 'privacy_shop_contact_route_absent')
check((privacy.match(/href="mailto:swanhtet@supermega\.dev"/g) || []).length === 1
  && (localizedPrivacy.match(/href="mailto:swanhtet@supermega\.dev"/g) || []).length === 1
  && !/<form\b|<button\b[^>]*type=["']submit|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|fetch\(/i.test(privacy + localizedPrivacy), 'privacy_draft_without_form_in_both_locales')
check(!/\b(?:we|supermega)\s+(?:will|shall)\s+(?:reply|respond)|\b(?:reply|response)\s+(?:within|in)\b|(?:ပြန်ကြား|အကြောင်းပြန်).{0,24}(?:မည်|ပေးမည်)/i.test(privacy + localizedPrivacy), 'privacy_response_promise_absent')
check(!/\b[0-9]+\s*(?:minutes?|hours?|days?|weeks?|months?|years?)\b|[0-9၀-၉]+\s*(?:မိနစ်|နာရီ|ရက်|ပတ်|လ|နှစ်)/i.test(privacy + localizedPrivacy), 'unsupported_contact_retention_duration_absent')
check(!/\b(?:messages?|copies?)\s+(?:will|are)\s+(?:be\s+)?(?:redacted|deleted)\b|(?:ဖုံးကွယ်|ဖျက်).{0,24}(?:ပေးမည်|ပြုမည်)/i.test(privacy + localizedPrivacy), 'unsupported_contact_deletion_promise_absent')


check((home.match(/class="product-story"/g) || []).length === 0, 'home_has_no_product_story_duplicate')
check(home.includes('Myanmar Text'), 'home_myanmar_language_and_font_fallback')
for (const id of activeIds) {
  const html = readStatic(`${id}/index.html`)
  check(!html.includes('<details class="frame product-details">'), `workflows_not_hidden:${id}`)
  check(!html.includes('id="trades"') && !html.includes('id="free-sample"'), `no_sample_catalog:${id}`)
}

// Run the real output verifier against a copied build. A second SVG shape
// must fail even when the expected path, color and viewBox remain present.
const tempRoot = resolve(tmpdir())
const brandScratch = mkdtempSync(resolve(tempRoot, 'supermega-brand-check-'))
try {
  mkdirSync(resolve(brandScratch, '.vercel'), { recursive: true })
  cpSync(resolve(root, '.vercel', 'output'), resolve(brandScratch, '.vercel', 'output'),
    { recursive: true })
  copyFileSync(resolve(root, 'site-manifest.json'), resolve(brandScratch, 'site-manifest.json'))
  const verifyBrandOutput = () => spawnSync(process.execPath,
    [resolve(root, 'tools', 'verify_public_vercel_output.mjs')],
    { cwd: brandScratch, encoding: 'utf8', timeout: 90_000, maxBuffer: 2 * 1024 * 1024 })
  const baseline = verifyBrandOutput()
  check(baseline.status === 0, 'brand_unmodified_output_verifier_passes')
  const faviconPath = resolve(brandScratch, '.vercel', 'output', 'static', 'favicon.svg')
  const favicon = readFileSync(faviconPath, 'utf8')
  check(favicon.includes('</svg>'), 'brand_mutation_has_svg_close')
  writeFileSync(faviconPath, favicon.replace('</svg>', '<circle cx="36" cy="36" r="35" fill="#14243d"/></svg>'))
  const altered = verifyBrandOutput()
  check(altered.status === 1 && /"code": "brand_mark_exact_svg_mismatch"/.test(altered.stderr || ''),
    'brand_extra_svg_shape_rejected_by_output_verifier')
} finally {
  if (!brandScratch.startsWith(`${tempRoot}${sep}`) || !basename(brandScratch).startsWith('supermega-brand-check-')) {
    throw new Error('brand_scratch_cleanup_target_invalid')
  }
  rmSync(brandScratch, { recursive: true, force: true })
}
console.log(JSON.stringify({ ok: true, contract: 'supermega_public_landing_pages', checks, routes: landingPages.map((page) => page.route) }))
