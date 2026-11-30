import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { join, relative, resolve } from 'node:path'
import { activeProductContracts } from '../showroom/src/core/product-visibility.ts'

const root = process.cwd()
const staticDir = resolve(root, '.vercel', 'output', 'static')
const functionsDir = resolve(root, '.vercel', 'output', 'functions', 'api')
const configPath = resolve(root, '.vercel', 'output', 'config.json')
const manifest = JSON.parse(readFileSync(resolve(root, 'site-manifest.json'), 'utf8'))

function fail(code, detail = {}) {
  console.error(JSON.stringify({ ok: false, contract: 'supermega_public_output', code, ...detail }, null, 2))
  process.exit(1)
}

function requireFile(path, label) {
  if (!existsSync(path) || !statSync(path).isFile()) fail('required_file_missing', { label, path })
}

function readStatic(path) {
  const fullPath = resolve(staticDir, path)
  requireFile(fullPath, path)
  return readFileSync(fullPath, 'utf8')
}

function countOccurrences(value, token) {
  return value.split(token).length - 1
}

function walkFiles(directory) {
  return readdirSync(directory, { withFileTypes: true }).flatMap((entry) => {
    const fullPath = join(directory, entry.name)
    return entry.isDirectory() ? walkFiles(fullPath) : [relative(staticDir, fullPath).replaceAll('\\', '/')]
  })
}

requireFile(configPath, 'config.json')
if (manifest.schemaVersion !== 'supermega.site-context.v2') fail('manifest_schema_changed')
if (manifest.company?.publicPricing !== false) fail('public_pricing_enabled')
if (manifest.release?.sourceBranch !== 'main') fail('release_source_not_main')
if (manifest.customerProducts?.map((product) => `${product.id}:${product.runtimeId}:${product.name}`).join(',') !== 'shop:commerce:Shop,plant:production:Plant,website:website:Sites,ecommerce:ecommerce:Commerce') fail('customer_product_portfolio_drift')
if (manifest.customerProducts?.map((product) => product.appRoute).join(',') !== 'https://app.supermega.dev/shop/,https://app.supermega.dev/plant/,https://app.supermega.dev/website/,https://app.supermega.dev/ecommerce/') fail('customer_product_routes_drift')
const operatingProducts = manifest.customerProducts?.filter((product) => product.kind === 'operating-product') || []
const makerProducts = manifest.customerProducts?.filter((product) => product.kind === 'maker-product') || []
const publicProducts = activeProductContracts(manifest)
const publicProductNames = publicProducts.map(product => product.name).join(', ')
const discoverableProductIds = manifest.publicDiscoverableProductIds
if (!Array.isArray(discoverableProductIds) || discoverableProductIds.join(',') !== 'shop') fail('public_discovery_product_set_invalid')
const discoverablePages = manifest.pages.filter(page => !page.productId || discoverableProductIds.includes(page.productId))
const localePairs = manifest.publicLocaleRoutes
if (!Array.isArray(localePairs) || localePairs.map(pair => pair.englishRoute).join(',') !== '/,/shop/,/contact/,/privacy/,/404.html') fail('public_locale_route_surface_invalid')
const shop = publicProducts.find((product) => product.id === 'shop')
if (operatingProducts.map((product) => product.id).join(',') !== 'shop,plant') fail('operating_product_portfolio_drift')
if (makerProducts.map((product) => `${product.id}:${product.status}`).join(',') !== 'website:available-in-app,ecommerce:release-candidate-local') fail('maker_product_portfolio_drift')
const website = manifest.customerProducts?.find((product) => product.id === 'website')
if (website?.views?.join(',') !== 'Start,Edit,Preview,Download'
  || website?.templates?.some((template) => template.workflow?.at(-1) !== 'Download website')
  || website?.headline !== 'Make your business easy to find.') fail('website_download_trial_contract_drift')
const ecommerce = manifest.customerProducts?.find((product) => product.id === 'ecommerce')
if (ecommerce?.views?.join(',') !== 'Storefront,Cart and quote,Request receipt,Shop review,Returns'
  || !ecommerce?.workflow?.includes('Review a 15-minute whole-MMK quote')
  || !ecommerce?.proof?.includes('Deterministic 15-minute checkout quote')
  || !ecommerce?.proof?.includes('Recoverable cart and request state')
  || !ecommerce?.proof?.includes('Idempotent receipt and exact managed replay')
  || !ecommerce?.proof?.includes('Exact retained-ledger membership')
  || !ecommerce?.proof?.includes('Revision, action-identity, and cross-tenant conflict rejection')
  || !ecommerce?.proof?.includes('Bootstrap recovery')
  || !ecommerce?.proof?.includes('Human-confirmed source-locked Shop draft')
  || !ecommerce?.proof?.includes('Payment remains unauthorized before Shop')
  || !ecommerce?.proof?.includes('23 Ecommerce buying runtime checks')
  || !ecommerce?.boundaries?.includes('No isolated hosted tenant proof')
  || !ecommerce?.boundaries?.includes('Managed inbox uses a 100-entry revisioned Shop workspace pilot envelope; a normalized indexed queue is gated on measured scale')
  || !ecommerce?.boundaries?.includes('No Shop order or stock reservation before separate accountable confirmation')
  || !ecommerce?.boundaries?.includes('No payment authorization or charge')
  || !ecommerce?.boundaries?.includes('Delivery stays an intent until Shop confirms fee and fulfilment')
  || !ecommerce?.boundaries?.includes('Returns and refunds are completed in Shop')) fail('ecommerce_request_receipt_contract_drift')
if (manifest.sharedCapabilities?.map((capability) => `${capability.id}:${capability.status}`).join(',') !== 'ai-assistance:gated-r-and-d') fail('shared_capability_drift')
for (const product of publicProducts) {
  if (product.templates?.length !== 3) fail('public_template_count_wrong', { product: product.id })
  for (const template of product.templates || []) {
    if (!template.outcome?.trim() || !template.metric?.trim() || template.workflow?.length < 5 || template.entryPoints?.length < 3) fail('public_template_contract_incomplete', { product: product.id, template: template.id })
  }
}
if (manifest.pages?.map((page) => page.route).join(',') !== '/,/shop/,/plant/,/website/,/ecommerce/,/contact/,/privacy/') fail('public_page_surface_not_minimal')
for (const landingPage of manifest.pages.filter((page) => page.productId)) {
  if (landingPage.route !== `/${landingPage.productId}/` || landingPage.file !== `${landingPage.productId}/index.html`) fail('landing_page_route_drift', { route: landingPage.route })
  if (landingPage.liveGate !== 'post-release') fail('landing_page_live_gate_missing', { route: landingPage.route })
}

const expectedStaticFiles = new Set([
  ...manifest.pages.map((page) => page.file),
  ...localePairs.map((pair) => pair.myanmarFile),
  '404.html',
  '__release.json',
  'favicon.svg',
  'vercel-insights.js',
  'images/platform-pages.jpg',
  'images/platform-catalog.jpg',
  'images/shop-checkout-820-en.png',
  'images/shop-checkout-1200-en.png',
  'images/shop-checkout-820-my.png',
  'images/shop-checkout-1200-my.png',
  'og-card.png',
  ...manifest.customerProducts.map((product) => `og-card-${product.id}.png`),
  'robots.txt',
  'site.webmanifest',
  'sitemap.xml',
])
const actualStaticFiles = walkFiles(staticDir)
for (const path of actualStaticFiles) {
  if (!expectedStaticFiles.has(path)) fail('unapproved_public_artifact', { path })
}
for (const path of expectedStaticFiles) {
  if (!actualStaticFiles.includes(path)) fail('expected_public_artifact_missing', { path })
}

const sharedRequired = [
  `meta name="supermega-brand-version" content="${manifest.brand.version}"`,
  `meta name="supermega-context-version" content="${manifest.contextVersion}"`,
  `data-brand-version="${manifest.brand.version}"`,
  'href="/favicon.svg?v=',
  '<a class="skip-link" href="#content">Skip to content</a>',
  'id="content"',
  '.skip-link { position: fixed; z-index: 60; top: 12px; left: 12px; min-width: 44px; min-height: 44px; display: inline-flex; align-items: center; justify-content: center; padding: 10px 14px; border-radius: 10px; background: var(--ink); color: #ffffff; font-size: 13px; font-weight: 720; text-decoration: none; transform: translateY(-160%); }',
  '.skip-link:focus { transform: translateY(0); }',
  'aria-label="SuperMega home"',
  '<span class="brand-name">SuperMega</span>',
  '<nav class="nav" aria-label="Primary navigation">',
  '<script src="/vercel-insights.js"></script>',
  'href="/privacy/">Privacy</a>',
  '--bg-raised: #f1f1fb;',
  '--ink: #151521;',
  '--blue: #5b4ee8;',
  '.platform-image {margin:0;padding:24px;background:#f1f0fb;border:1px solid #dedbf4;',
]

const forbiddenCopy = [
  'Accountable company software.',
  'You stay in control',
  'You review before anything is published, sent or charged.',
  'Start when it is ready',
  'Managed activation proceeds only after',
  ...manifest.retiredPublicNames,
  'Custom software at SaaS prices',
  'Three products',
  'public agent',
  'agent company',
  'autonomous employee',
  'Vision',
  'foundry',
  'console.supermega.dev',
  'ops.supermega.dev',
  'ytf.supermega.dev',
  'Yangon Tyre Factory',
  'Counter to close',
  'Register and local payments',
  'Service bookings',
  'Material receiving',
  'Start with one live workflow.',
  'Send one real workflow, screenshot, spreadsheet, or recurring handoff.',
  'Capture orders from Messenger, Viber, phone, web, or walk-in channels',
  'Four managed products',
  'Working product samples',
  'Choose the system that fits your work.',
  'Open Shop, Plant, Website, or Ecommerce and try the working sample before you contact us.',
  'Need a workspace for your company?',
  'AI may prepare drafts from approved records.',
  'Keep every order and stock movement accountable.',
  'Give the plant floor one operational memory.',
  'Turn a short business brief into a usable website.',
  'Create a Shop-backed storefront and hand customer intent to human review.',
  'Configure Shop',
  'Configure Plant',
]
const encodingCorruption = ['\uFFFD', '\u00e2\u20ac\u201d', '\u00e2\u20ac\u201c', '\u00c2', '\u00f0\u0178']

const pages = new Map(manifest.pages.map((page) => {
  const product = manifest.customerProducts.find(candidate => candidate.id === page.productId)
  const internal = product && !discoverableProductIds.includes(product.id)
  return [page.route, { ...page, ...(internal ? {
    title: 'Internal review | SuperMega',
    description: 'Direct internal review route. Not listed for public discovery.',
  } : {}), html: readStatic(page.file) }]
}))
const homePage = manifest.pages.find((page) => page.route === '/')
for (const [route, page] of pages) {
  if (!page.html.includes(`<title>${page.title}</title>`)) fail('page_title_drift', { route, expected: page.title })
  for (const token of sharedRequired) {
    if (!page.html.includes(token)) fail('shared_brand_contract_missing', { route, token })
  }
  for (const token of forbiddenCopy) {
    if (page.html.toLowerCase().includes(token.toLowerCase())) fail('retired_public_context_present', { route, token })
  }
  for (const marker of encodingCorruption) {
    if (page.html.includes(marker)) fail('public_copy_encoding_corrupt', { route })
  }
  for (const path of ['/shop/', '/contact/']) {
    if (!page.html.includes(`href="${path}"`)) fail('shared_primary_navigation_missing', { route, path })
  }
  const expectedCurrent = route === '/shop/' ? 'href="/shop/" aria-current="page"' : route === '/contact/' ? 'href="/contact/" aria-current="page"' : null
  if (expectedCurrent && !page.html.includes(expectedCurrent)) fail('primary_navigation_current_page_missing', { route })
  if (/\b(?:USD|MMK)\b|\$\s*\d|\d[\d,]*\s*(?:MMK|kyat)/i.test(page.html)) fail('public_price_present', { route })
  if (/target\s*=\s*["']?_blank/i.test(page.html) || page.html.includes('window.open(')) fail('new_tab_navigation_present', { route })
  if (page.html.includes('href="/solutions/"') || page.html.includes('href="/trust/"')) fail('retired_public_navigation_present', { route })
  if (!page.html.includes(`<link rel="canonical" href="${new URL(route, `${manifest.release.productionDomain}/`).href}"`)) fail('canonical_url_wrong', { route })
  if (!/<meta name="description" content="[^"]{20,}" \/>/.test(page.html)) fail('page_description_missing', { route })
  if (!page.html.includes(`<meta property="og:title" content="${page.title}" />`)) fail('page_open_graph_title_drift', { route, expected: page.title })
  if (page.description) {
    if (!page.html.includes(`<meta name="description" content="${page.description}" />`)) fail('page_description_drift', { route, expected: page.description })
    if (!page.html.includes(`<meta property="og:description" content="${page.description}" />`)) fail('page_open_graph_description_drift', { route, expected: page.description })
  }
  // Landing pages carry their per-product share card; every other page keeps the generic card.
  const activeLanding = discoverableProductIds.includes(page.productId)
  const pageShareImage = new URL(activeLanding ? `/og-card-${page.productId}.png` : '/og-card.png', `${manifest.release.productionDomain}/`).href
  for (const token of [
    '<meta property="og:type" content="website" />',
    '<meta property="og:site_name" content="SuperMega" />',
    `<meta property="og:url" content="${new URL(route, `${manifest.release.productionDomain}/`).href}" />`,
    `<meta property="og:image" content="${pageShareImage}" />`,
    '<meta property="og:image:width" content="1200" />',
    '<meta property="og:image:height" content="630" />',
    '<meta name="twitter:card" content="summary_large_image" />',
    `<meta name="twitter:image" content="${pageShareImage}" />`,
  ]) {
    if (!page.html.includes(token)) fail('page_open_graph_missing', { route, token })
  }
  if (activeLanding && page.html.includes(`content="${new URL('/og-card.png', `${manifest.release.productionDomain}/`).href}"`)) fail('landing_page_generic_share_card_present', { route })
  if (route !== '/' && !page.html.includes('href="/contact/">Contact</a>')) fail('support_footer_contact_missing', { route })
}
const pageTitles = manifest.pages.map((page) => page.title)
if (new Set(pageTitles).size !== pageTitles.length) fail('page_titles_not_unique')

// JSON-LD structured data: the homepage carries one Organization schema and each
// product landing page one Product schema, sourced verbatim from the manifest.
// Every JSON-LD element must keep type="application/ld+json" so it remains an
// HTML data block that browsers never execute — that is what keeps the pinned
// single-hash script-src contract valid without hashing these blocks.
const jsonLdBlocks = (html) => [...html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)].map((match) => match[1])
const executableScriptCount = (html) => (html.match(/<script(?![^>]*type="application\/ld\+json")[\s>]/g) || []).length
for (const [route, page] of pages) {
  const expectedExecutable = route === '/contact/' ? 2 : 1
  if (executableScriptCount(page.html) !== expectedExecutable) fail('unexpected_executable_script_element', { route, expected: expectedExecutable })
  const blocks = jsonLdBlocks(page.html)
  const landingProduct = discoverableProductIds.includes(route.split('/')[1])
    ? publicProducts.find((product) => `/${product.id}/` === route)
    : null
  const expectedBlocks = route === '/' || landingProduct ? 1 : 0
  if (blocks.length !== expectedBlocks) fail('structured_data_block_count_wrong', { route, expected: expectedBlocks, actual: blocks.length })
  if (!expectedBlocks) continue
  let schema
  try { schema = JSON.parse(blocks[0]) } catch { fail('structured_data_not_json', { route }) }
  if (schema['@context'] !== 'https://schema.org') fail('structured_data_context_wrong', { route, schema })
  if (Object.keys(schema).sort().join(',') !== '@context,@type,description,name,url') fail('structured_data_field_surface_drift', { route, keys: Object.keys(schema) })
  if (route === '/') {
    if (schema['@type'] !== 'Organization'
      || schema.name !== 'SuperMega'
      || schema.url !== new URL('/', `${manifest.release.productionDomain}/`).href
      || schema.description !== homePage.description) fail('organization_schema_drift', { route, schema })
  } else {
    const pageEntry = manifest.pages.find((entry) => entry.route === route)
    if (schema['@type'] !== 'Product'
      || schema.name !== landingProduct.name
      || schema.url !== new URL(route, `${manifest.release.productionDomain}/`).href
      || schema.description !== (pageEntry.description || landingProduct.description)) fail('product_schema_drift', { route, schema })
  }
}
const publicObservability = readStatic('vercel-insights.js')
for (const token of [
  '["supermega.dev","www.supermega.dev"]',
  '["/","/shop/","/plant/","/website/","/ecommerce/","/contact/","/privacy/","/my/","/my/shop/","/my/contact/","/my/privacy/"]',
  "window.va('beforeSend'",
  "window.si('beforeSend'",
  "event.type !== expectedType",
  "url.origin !== location.origin",
  "url.origin + url.pathname",
  "'pageview'",
  "'vital'",
  "'/_vercel/insights/script.js'",
  "'/_vercel/speed-insights/script.js'",
]) {
  if (!publicObservability.includes(token)) fail('public_observability_contract_missing', { token })
}
if (/https?:\/\//i.test(publicObservability)) fail('public_observability_not_same_origin')
if (publicObservability.indexOf("window.va('beforeSend'") > publicObservability.indexOf("'/_vercel/insights/script.js'")) fail('public_analytics_before_send_order_invalid')
if (publicObservability.indexOf("window.si('beforeSend'") > publicObservability.indexOf("'/_vercel/speed-insights/script.js'")) fail('public_speed_before_send_order_invalid')
if (/(?:conversion|contact-form|customer|email|payment|proof_|window\.va\('event')/i.test(publicObservability)) fail('public_observability_private_or_custom_event_surface')

const home = pages.get('/')?.html || ''
const expectedHomeDescription = 'SuperMega builds business software. Shop is its product for Myanmar shops. It is in development; pilot access is not open yet.'
if (homePage?.file !== 'index.html') fail('home_manifest_entry_invalid')
if (homePage.title !== 'SuperMega | Business software') fail('home_manifest_title_drift')
if (homePage.description !== expectedHomeDescription) fail('home_manifest_description_source_drift')
for (const staleToken of [
  '<title>SuperMega | Four products</title>',
  '<meta property="og:title" content="SuperMega | Four products" />',
  `<meta name="description" content="${manifest.company.statement}" />`,
  `<meta property="og:description" content="${manifest.company.statement}" />`,
]) {
  if (home.includes(staleToken)) fail('stale_home_metadata_present', { token: staleToken })
}
if (/\.brand-name\s*\{[^}]*display\s*:\s*none/i.test(home)) fail('mobile_brand_name_hidden')
for (const token of ['Business software for Myanmar operators.', 'Shop is a SuperMega product for counter sales, order follow-up and stock management in Myanmar.', 'In development. Pilot access is not open yet.', 'Explore Shop', 'href="#home-shop-preview"', 'Illustrative Shop screen with sample records. No sale or payment is processed here.', 'Contact SuperMega', 'href="/contact/"']) {
  if (!home.includes(token)) fail('homepage_contract_missing', { token })
}
for (const token of ['Illustrative Shop preview', 'A sample screen shows a product list, on-hand counts and a sale summary.', 'Sample records only. No sale or payment is processed here.', 'home-preview-note']) {
  if (home.includes(token)) fail('homepage_illustrative_card_present', { token })
}
if (!home.includes('.locale-switch a { min-width: 44px; min-height: 44px;') || home.includes('.locale-switch a{min-width:36px}')) fail('locale_switch_target_too_small')
if (home.includes('See a sample Shop product list beside a sale summary.') || home.includes('id="products"') || home.includes('id="shop"') || (home.match(/class="home-preview-visual"/g) || []).length !== 1) fail('homepage_shop_preview_missing_or_duplicated')
if (!home.includes('<section class="editorial-hero home-identity">') || !home.includes('<aside class="home-next-step"') || !home.includes('id="home-shop-preview"') || !home.includes('class="home-preview-picture"')) fail('homepage_contract_missing', { token: 'company/product hierarchy and preview' })
if (!home.includes('<div class="shell home-shell">')) fail('homepage_contract_missing', { token: 'company layout wrapper' })
if (home.includes('id="website"') || home.includes('id="ecommerce"')) fail('homepage_internal_product_pitch_present')
if (home.includes('Sites is managed internally') || home.includes('Commerce is managed internally')) fail('homepage_internal_product_pitch_present')
for (const token of ['Manage sales and stock. Publish your website. Take orders online.', 'Turn your catalog into orders.', 'A website that works for you.']) {
  if (home.includes(token)) fail('homepage_unqualified_product_claim_present', { token })
}
if (home.includes('class="feature-line"')) fail('homepage_feature_availability_claim_present')
const notFound = readStatic('404.html')
if (!notFound.includes('Return to the SuperMega homepage to find Shop or contact information.')
  || /Find Shop, Sites and Commerce on the home page/i.test(notFound)) fail('not_found_stale_product_pitch_present')
for (const retiredToken of [
  'Four focused products',
  'Pick one product and try the working sample.',
  'Choose one product to try.',
  'Name the business, choose its type, and start with one guided job.',
  'Create a Shop-connected ordering page.',
  'Storefront from real stock',
]) {
  if (home.includes(retiredToken)) fail('superseded_home_offer_copy_present', { token: retiredToken })
}
for (const product of publicProducts) {
  if (home.includes(`href="${product.appRoute}"`)) fail('direct_product_route_remains_primary', { product: product.id })
}
if (countOccurrences(home, 'id="shop"') !== 0) fail('homepage_shop_story_duplicated')
for (const internalLabel of ['SuperMega HQ', 'One next action for the company', 'Owners, evidence, review, and release', 'Gated R&amp;D']) {
  if (home.includes(internalLabel)) fail('internal_system_exposed_on_public_home', { internalLabel })
}
for (const retiredLabel of ['>Open Commerce<', '>Open Production<']) {
  if (home.includes(retiredLabel)) fail('ambiguous_demo_cta_present', { retiredLabel })
}
if (home.includes('Commerce and Production carry real records and actions.')) fail('unsupported_live_record_claim_present')
// Navigation is shared across all marketing pages, with two locale-switch links.
for (const [route, html] of [['/', home], ...publicProducts.map(product => [`/${product.id}/`, pages.get(`/${product.id}/`).html])]) {
  const body = html.slice(html.indexOf('<body'))
  const expectedLinks = route === '/' ? 10 : route === '/shop/' ? 10 : localePairs.some(pair => pair.englishRoute === route) ? 8 : 6
  if ((body.match(/<a\b/g) || []).length !== expectedLinks) fail('marketing_link_surface_drift', { route, expectedLinks })
  if (countOccurrences(body, 'href="https://app.supermega.dev/login"') !== 0) fail('unavailable_login_exposed', { route })
  const internalDirectRoute = ['/website/', '/ecommerce/'].includes(route)
  if (!['/', '/my/'].includes(route) && !internalDirectRoute && !body.includes('class="platform-image"') && !body.includes('class="platform-image shop-checkout-visual"')) fail('product_visual_missing', { route })
  if (route === '/shop/') {
    for (const token of ['Sales, orders and stock for a shop counter', 'Shop is a SuperMega product for Myanmar shops. Development focuses on counter sales, order follow-up and stock management.', 'Pilot access is not open yet.', 'A counter sale, step by step', 'Choose a product', 'Add the requested items to a basket', 'Review the items and total', 'Illustrative screen and flow use synthetic records. This page does not record a real sale or accept payment; installed or merchant use has not been verified.', 'shop-checkout-820-en.png', 'shop-checkout-1200-en.png', 'See the counter flow', 'href="#shop-focus"', 'id="shop-focus"', 'Contact SuperMega']) {
      if (!body.includes(token)) fail('shop_development_disclosure_missing', { route, token })
    }
    if (countOccurrences(body, 'class="shop-sample-disclosure"') !== 1 || countOccurrences(body, 'class="home-status"') !== 1) fail('shop_single_disclosure_or_status_missing', { route })
    if (!body.includes('<figcaption>Illustrative Shop screen with sample records. No sale or payment is processed here.</figcaption>')) fail('shop_visible_sample_caption_missing', { route })
    for (const repeated of ['Bananas (bunch) · sample on-hand count 34', '2 bananas + 1 mango to the sample basket', 'Sample total: 8,500 (fictional example)', 'Current focus', 'Illustrative sample workflow', 'Static app-interface render using synthetic sample records. No sale or payment is processed here.']) {
      if (body.includes(repeated)) fail('shop_repeats_sample_screen_copy', { route, repeated })
    }
    if (!body.includes('aria-label="Illustrative Shop counter flow"') || !body.includes('class="shop-sample-steps"')) fail('shop_cta_target_does_not_describe_flow', { route })
    if (!body.includes('href="/contact/"')) fail('shop_contact_path_missing', { route })
    if (body.includes('class="feature-line"')) fail('shop_status_feature_line_present', { route })
    if (body.includes('Part of the SuperMega platform.')) fail('shop_platform_filler_present', { route })
  } else if (route === '/') {
    for (const token of ['Business software for Myanmar operators.', 'Shop is a SuperMega product for counter sales, order follow-up and stock management in Myanmar.', 'In development. Pilot access is not open yet.', 'Explore Shop', 'Contact SuperMega']) {
      if (!body.includes(token)) fail('homepage_status_copy_missing', { route, token })
    }
    if (!body.includes('href="#home-shop-preview"') || !body.includes('id="home-shop-preview"')) fail('homepage_shop_screen_preview_path_missing', { route })
    if (route === '/my/' && (!body.includes('Shop နမူနာမျက်နှာပြင်') || !body.includes('နမူနာမှတ်တမ်းများပါသော Shop နမူနာမျက်နှာပြင်'))) fail('homepage_myanmar_shop_preview_not_localized', { route })
    if (body.includes('See a sample Shop product list beside a sale summary.') || body.includes('id="products"') || !body.includes('class="home-preview-picture"')) fail('homepage_shop_preview_missing', { route })
    if (body.includes('id="website"') || body.includes('id="ecommerce"')) fail('homepage_internal_product_pitch_present', { route })
    if (body.includes('class="feature-line"')) fail('homepage_feature_availability_claim_present', { route })
  } else if (internalDirectRoute) {
    if (!body.includes('This direct route is retained for internal reference and is not a current product offer.')) fail('internal_direct_route_offer_boundary_missing', { route })
    if (body.includes('class="platform-image"') || body.includes('class="feature-line"')) fail('internal_direct_route_product_pitch_present', { route })
  } else if (!body.includes('class="feature-line"')) fail('product_visual_missing', { route })
  for (const token of ['Request assisted setup', 'Open Shop', 'Open Ecommerce', 'Open Website', 'Profit Control', 'Choose shop type', 'theme-toggle', 'Start guided trial']) {
    if (body.includes(token)) fail('retired_acquisition_surface', { route, token })
  }
}

const contact = pages.get('/contact/')?.html || ''
for (const token of ['data-contact-form', 'action="/api/contact-submissions"', 'name="name"', 'name="email"', 'name="company"', 'name="product"', 'name="template"', 'name="goal"', 'name="idempotency_key"', 'name="proof_contract"', 'name="proof_version"', 'name="proof_digest"', 'name="proof_product"', 'name="proof_template"', 'name="proof_readiness"', 'name="proof_sources"', 'name="proof_behavior"', 'name="proof_decisions"', 'proof_outcome', 'proof_outcome_digest', 'proof_outcome_accepted', 'name="proof_raw_records"', 'class="contact-honeypot" name="website" tabindex="-1" autocomplete="off" aria-hidden="true" inert', 'x-idempotency-key', 'rate_limited', 'trial_proof_invalid', 'Tell us what your business needs.', 'Keep this reference if you follow up.', 'Send another enquiry', '<input type="hidden" name="template" maxlength="120"', '>Send message</button>', 'We use your email to reply about this request.', 'data-contact-heading', 'data-contact-lede', 'data-contact-copy-heading', 'data-contact-copy', 'data-trial-proof', 'Request summary', 'it does not verify a managed account.', 'digest-bound aggregate summary', 'location.hash.slice(1)', `${JSON.stringify(['guide', ...publicProducts.map(product => product.id)])}.includes(requestedProduct||'')`, "handoff.get('company')", "handoff.get('goal')", "history.replaceState(null,'',location.pathname+location.search)", "heading.textContent='Finish your '+productName+' request.'", 'Add your contact details, review your brief, and send.', 'An aggregate summary is attached. Raw business records and account details are not included.', 'Your brief will be sent with your contact details.', 'Request summary attached for review. Nothing has been sent.', 'Attached summary removed. Review the updated request before sending.', 'Your brief is ready. Nothing has been sent.', 'Request received:', 'Keep this for follow-up.', 'Too many requests from this connection. Please wait ten minutes and try again.', 'We could not confirm receipt. Your details are still here.', 'receipt_unconfirmed', 'Promise.race', 'controller.abort()', 'clearTimeout(deadline)']) {
  if (!contact.includes(token)) fail('contact_contract_missing', { token })
}
const contactSurface = contact.slice(contact.indexOf('<main class="frame contact-page"'), contact.indexOf('</main>') + '</main>'.length)
for (const token of ['<label>Name<input name="name"', '<label>Email<input name="email"', '<label class="wide">Company (optional)<input name="company" autocomplete="organization" maxlength="180"', '<label class="wide">Message<textarea name="goal"', '<input type="hidden" name="product" value="guide"', 'We use your email to reply about this request.']) {
  if (!contactSurface.includes(token)) fail('contact_simple_form_field_missing', { token })
}
if (/<input\b(?=[^>]*\bname="company")(?=[^>]*\brequired\b)[^>]*>/i.test(contactSurface)) fail('contact_company_not_optional')
for (const token of ['<select', 'Choose a service', 'What would you like us to prepare?', 'Brief tips', 'Attached request details', 'trial-proof-summary', 'data-contact-service', 'data-contact-brief']) {
  if (contactSurface.includes(token)) fail('contact_simple_form_clutter_present', { token })
}
for (const token of ['Template, if known', '>Send workflow</button>', "body.request_id||'confirmed'"]) {
  if (contact.includes(token)) fail('retired_contact_contract_present', { token })
}
if (contact.includes('mailto:') || contact.includes('tel:') || contact.includes('Email swanhtet@supermega.dev')) fail('contact_bypass_links_returned')
for (const token of ['Request managed company intelligence.', "submit.textContent='Request managed pilot'", 'managedIntelligenceRequest']) {
  if (contact.includes(token)) fail('retired_managed_pilot_pitch_present', { token })
}
if (!contact.includes('source.value=location.href')) fail('contact_source_attribution_missing')

if (/<(?:input|textarea)\b(?=[^>]*\bname="(?:name|email|company|template|goal)")(?=[^>]*\bvalue=)[^>]*>/i.test(contact)
  || /<textarea\b(?=[^>]*\bname="goal")[^>]*>\s*[^<\s]/i.test(contact)) fail('contact_user_field_prefilled')
if (contact.includes('value="agents"') || contact.includes('>AI Agent Solutions<')) fail('shared_capability_listed_as_contact_product')
if (/<[^>]+\sstyle=/.test(contact)) fail('contact_inline_style_returned')

const privacy = pages.get('/privacy/')?.html || ''
const privacyRequestTokens = [
  'Privacy requests',
  'to ask about correcting or deleting a public contact record. This page does not change or delete records, and no handling time is promised.',
]
for (const token of ['Contact requests', 'Product data', 'AI processing', ...privacyRequestTokens, 'optional attached request summary, outcome status, and digest', 'digest-bound aggregate outcome', 'excludes raw product records, questions, approval contents, and account details']) {
  if (!privacy.includes(token)) fail('privacy_contract_missing', { token })
}
const localizedPrivacy = readStatic('my/privacy/index.html')
for (const token of [
  'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ မေးမြန်းချက်များ',
  'သို့ ဆက်သွယ်ပြီး အများပြည်သူသုံး ဆက်သွယ်ရန်မှတ်တမ်းကို ပြင်ဆင်ခြင်း သို့မဟုတ် ဖျက်ခြင်းအကြောင်း မေးမြန်းနိုင်ပါသည်။',
  'ဤစာမျက်နှာမှ မှတ်တမ်းများကို တိုက်ရိုက် ပြင်ဆင်ခြင်း သို့မဟုတ် ဖျက်ခြင်း မပြုနိုင်ပါ။ ဆောင်ရွက်မည့်အချိန်ကိုလည်း ကတိမပေးထားပါ။',
]) {
  if (!localizedPrivacy.includes(token)) fail('localized_privacy_request_contract_missing', { token })
}

const favicon = readStatic('favicon.svg')
for (const token of ['SuperMega terminal mark', manifest.brand.colors.background, manifest.brand.colors.accent, manifest.brand.colors.ink]) {
  if (!favicon.includes(token)) fail('brand_mark_contract_missing', { token })
}

for (const cardFile of ['og-card.png', ...manifest.customerProducts.map((product) => `og-card-${product.id}.png`)]) {
  const ogCardPath = resolve(staticDir, cardFile)
  requireFile(ogCardPath, cardFile)
  const ogCard = readFileSync(ogCardPath)
  if (!ogCard.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) fail('og_card_not_png', { cardFile })
  if (ogCard.readUInt32BE(16) !== 1200 || ogCard.readUInt32BE(20) !== 630) fail('og_card_dimensions_wrong', { cardFile, width: ogCard.readUInt32BE(16), height: ogCard.readUInt32BE(20) })
}

const release = JSON.parse(readStatic('__release.json'))
for (const [key, value] of Object.entries({
  service: 'supermega-public-site',
  brandVersion: manifest.brand.version,
  contextVersion: manifest.contextVersion,
  catalogVersion: manifest.catalogVersion,
})) {
  if (release[key] !== value) fail('release_metadata_drift', { key, expected: value, actual: release[key] })
}
if (!/^(?:[0-9a-f]{40}|preview-[a-z0-9-]{8,64}|unknown)$/.test(release.commit)) fail('release_commit_invalid', { commit: release.commit })
if (!/^\d{4}-\d{2}-\d{2}T/.test(release.generatedAt)) fail('release_timestamp_invalid')

const sitemap = readStatic('sitemap.xml')
const localizedDiscoverable = localePairs.filter(pair => !pair.noindex && discoverablePages.some(page => page.route === pair.englishRoute))
const expectedSitemapRoutes = [...discoverablePages.map(page => page.route), ...localizedDiscoverable.map(pair => pair.myanmarRoute)]
if ((sitemap.match(/<url>/g) || []).length !== expectedSitemapRoutes.length) fail('sitemap_url_count', { expected: expectedSitemapRoutes.length })
for (const route of expectedSitemapRoutes) {
  const canonical = new URL(route, `${manifest.release.productionDomain}/`).href
  if (!sitemap.includes(`<loc>${canonical}</loc>`)) fail('sitemap_route_missing', { route })
}
for (const pair of localePairs.filter(pair => pair.noindex)) {
  const html = readStatic(pair.myanmarFile)
  if (!html.includes('name="robots" content="noindex,nofollow"')) fail('localized_not_found_must_remain_noindex')
  if (sitemap.includes(`<loc>${new URL(pair.myanmarRoute, `${manifest.release.productionDomain}/`).href}</loc>`)) fail('localized_not_found_in_sitemap')
}
for (const pair of localePairs.filter(pair => !pair.noindex)) {
  const html = readStatic(pair.myanmarFile)
  const canonical = new URL(pair.myanmarRoute, `${manifest.release.productionDomain}/`).href
  const englishCanonical = new URL(pair.englishRoute, `${manifest.release.productionDomain}/`).href
  if (!html.startsWith('<!doctype html>\n<html lang="my">')) fail('localized_document_language_invalid', { route: pair.myanmarRoute })
  if (!html.includes(`<link rel="canonical" href="${canonical}" />`)) fail('localized_canonical_invalid', { route: pair.myanmarRoute })
  if (!html.includes(`<link rel="alternate" hreflang="en" href="${englishCanonical}" />`)
    || !html.includes(`<link rel="alternate" hreflang="my" href="${canonical}" />`)) fail('localized_alternate_links_invalid', { route: pair.myanmarRoute })
  if (!html.includes('href="/my/shop/"') || !html.includes('href="/my/contact/"')) fail('localized_primary_navigation_invalid', { route: pair.myanmarRoute })
  if (!html.includes('href="/my/"')) fail('localized_home_navigation_invalid', { route: pair.myanmarRoute })
  if (/<meta name="description" content="[^"]{20,}" \/>/.test(html) === false) fail('localized_description_missing', { route: pair.myanmarRoute })
}
const localizedShop = readStatic('my/shop/index.html')
if (!localizedShop.includes('<a class="button primary" href="#shop-focus">ကောင်တာအရောင်းလုပ်ငန်းစဉ်ကို ကြည့်ရန်</a>') || !localizedShop.includes('id="shop-focus"') || !localizedShop.includes('class="shop-sample-steps"')) fail('localized_shop_flow_anchor_missing')
for (const token of ['ဆိုင်ကောင်တာအတွက် အရောင်း၊ အော်ဒါနှင့် လက်ကျန်စာရင်း', 'ကောင်တာအရောင်းကို အဆင့်လိုက် ကြည့်ရန်', 'ကုန်ပစ္စည်းတစ်ခု ရွေးချယ်ရန်', 'လိုအပ်သောပစ္စည်းများကို ခြင်းတောင်းထဲ ထည့်ရန်', 'ပစ္စည်းများနှင့် စုစုပေါင်းကို ပြန်လည်စစ်ဆေးရန်', 'aria-label="Shop ကောင်တာအရောင်း နမူနာလုပ်ငန်းစဉ်"', 'SuperMega သို့ ဆက်သွယ်ရန်', 'href="/my/contact/"']) {
  if (!localizedShop.includes(token)) fail('localized_shop_scope_missing', { token })
}
const localizedShopBody = localizedShop.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
if (['shop-checkout-820-my.png', 'shop-checkout-1200-my.png'].some(asset => !localizedShop.includes(`/images/${asset}`))
  || ['shop-checkout-390-en.png', 'shop-checkout-390-sale-sheet-en.png', 'shop-checkout-820-en.png', 'shop-checkout-1200-en.png'].some(asset => localizedShop.includes(asset))
  || !localizedShop.includes('data-shop-locale-proof="myanmar"')
  || countOccurrences(localizedShopBody, 'class="shop-sample-disclosure"') !== 1
  || !localizedShopBody.includes('သရုပ်ပြမျက်နှာပြင်နှင့် လုပ်ငန်းစဉ်တွင် ဖန်တီးထားသော နမူနာမှတ်တမ်းများကို အသုံးပြုထားပါသည်။')
  || !localizedShopBody.includes('စမ်းသပ်အသုံးပြုခွင့်ကို မဖွင့်ရသေးပါ။')
  || !localizedShopBody.includes('<figcaption>နမူနာမှတ်တမ်းများပါသော Shop နမူနာမျက်နှာပြင်ဖြစ်သည်။ ဤနေရာတွင် အရောင်း သို့မဟုတ် ငွေပေးချေမှု မလုပ်ဆောင်ပါ။</figcaption>')
  || localizedShopBody.includes('ငှက်ပျောသီး (တစ်ဖီး) · နမူနာလက်ကျန် ၃၄')) fail('localized_shop_capture_or_disclosure_invalid')
const localizedContact = readStatic('my/contact/index.html')
for (const token of ['name="product"', 'name="template"', 'name="idempotency_key"', 'name="proof_contract"', 'data-contact-form', 'data-form-status']) {
  if (!localizedContact.includes(token)) fail('localized_contact_machine_contract_missing', { token })
}
for (const page of manifest.pages) {
  const canonical = new URL(page.route, `${manifest.release.productionDomain}/`).href
  if (!discoverablePages.includes(page)) {
    if (sitemap.includes(`<loc>${canonical}</loc>`)) fail('retained_product_in_sitemap', { route: page.route })
    const retained = readStatic(page.file)
    if (!retained.includes('name="robots" content="noindex,nofollow"')
      || !retained.includes('<title>Internal review | SuperMega</title>')
      || !retained.includes('Direct internal review route. Not listed for public discovery.')
      || retained.includes('<script type="application/ld+json">')
      || !retained.includes('Internal review route')
      || retained.includes('class="trade-card')) fail('internal_product_discovery_boundary_missing', { route: page.route })
    if (page.productId === 'plant' && (!retained.includes('not offered for new setup') || !retained.includes('Existing workspace records are preserved'))) fail('retained_product_boundary_missing', { route: page.route })
    if (['website', 'ecommerce'].includes(page.productId)) {
      const offerCopy = page.productId === 'website'
        ? ['A website that works for you.', 'Manage your pages, services and inquiries without rebuilding your website.', 'Page editing', 'Search metadata', 'Inquiry inbox', 'platform-pages.jpg']
        : ['Turn your catalog into orders.', 'Browse products and send an order.', 'Your team confirms each order and payment.', 'Arrange delivery with your customer.', 'Manage stock in Shop.', 'Product catalog', 'Cart and requests', 'Order follow-through', 'platform-catalog.jpg']
      if (!retained.includes('This direct route is retained for internal reference and is not a current product offer.')) fail('internal_direct_route_offer_boundary_missing', { route: page.route })
      if (retained.includes('<h1>Internal review route</h1>') !== true) fail('internal_direct_route_heading_missing', { route: page.route })
      for (const token of offerCopy) if (retained.includes(token)) fail('internal_direct_route_offer_copy_present', { route: page.route, token })
      if (retained.includes('class="platform-image"') || retained.includes('class="feature-line"')) fail('internal_direct_route_product_pitch_present', { route: page.route })
    }
    continue
  }
  if (!sitemap.includes(`<loc>${canonical}</loc>`)) fail('sitemap_route_missing', { route: page.route })
}

const functionNames = readdirSync(functionsDir, { withFileTypes: true }).filter((entry) => entry.isDirectory()).map((entry) => entry.name).sort()
const expectedFunctionNames = ['contact-submissions.js.func', 'health.js.func', 'not-found.js.func']
if (functionNames.join(',') !== expectedFunctionNames.join(',')) fail('public_function_set_drift', { expectedFunctionNames, functionNames })
for (const name of expectedFunctionNames) {
  const functionDir = resolve(functionsDir, name)
  requireFile(resolve(functionDir, 'index.js'), `${name}/index.js`)
  const functionConfig = JSON.parse(readFileSync(resolve(functionDir, '.vc-config.json'), 'utf8'))
  if (functionConfig.handler !== 'index.js' || functionConfig.runtime !== 'nodejs24.x') fail('function_runtime_drift', { name, functionConfig })
}
const contactFunction = readFileSync(resolve(functionsDir, 'contact-submissions.js.func', 'index.js'), 'utf8')
for (const token of ['supermega_leads', 'SUPABASE_SERVICE_ROLE_KEY', 'RESEND_API_KEY', 'TELEGRAM_BOT_TOKEN', 'SUPERMEGA_LEAD_WEBHOOK_URL', 'SUPERMEGA_CONTACT_IDEMPOTENCY_SECRET', 'required_fields_missing', 'product_not_supported', 'idempotency_key_required', 'idempotency_conflict', 'rate_limited', 'supermega.managed_trial_proof.v2', 'proof_outcome', 'proof_outcome_digest', 'proof_outcome_accepted', 'trial_proof_invalid', 'client_provided_summary', 'CONTACT_FINGERPRINT_CURRENT_VERSION', 'proof_bound', 'privacyUrl', 'resolution=ignore-duplicates,return=representation', "'idempotency-key'"]) {
  if (!contactFunction.includes(token)) fail('contact_runtime_contract_missing', { token })
}
if (/\bvision\b/i.test(contactFunction)) fail('retired_product_present_in_contact_runtime')
if (/require\(['"]pg['"]\)|DATABASE_URL|postgres/i.test(contactFunction)) fail('public_contact_has_direct_postgres_access')

const config = JSON.parse(readFileSync(configPath, 'utf8'))
if (config.version !== 3 || !Array.isArray(config.routes)) fail('vercel_config_shape_invalid')
if (config.crons) fail('public_artifact_must_not_define_crons')
const securityRoute = config.routes.find((entry) => entry.src === '^/(.*)$' && entry.continue === true && entry.headers?.['content-security-policy'])
if (!securityRoute) fail('public_security_header_route_missing')
const csp = securityRoute.headers['content-security-policy']
const styleBody = contact.match(/<style>([\s\S]*?)<\/style>/)?.[1] ?? ''
const scriptBody = contact.match(/<script>([\s\S]*?)<\/script>/)?.[1] ?? ''
const expectedStyleHash = `'sha256-${createHash('sha256').update(styleBody).digest('base64')}'`
const expectedScriptHash = `'sha256-${createHash('sha256').update(scriptBody).digest('base64')}'`
for (const token of ["default-src 'self'", "base-uri 'none'", "object-src 'none'", "frame-ancestors 'none'", "form-action 'self'", "script-src-attr 'none'", "style-src-attr 'none'", expectedStyleHash, expectedScriptHash]) {
  if (!csp.includes(token)) fail('public_csp_contract_missing', { token })
}
if (csp.includes("'unsafe-inline'") || csp.includes("'unsafe-eval'")) fail('public_csp_unsafe_policy')
for (const [name, value] of Object.entries({ 'cross-origin-opener-policy': 'same-origin', 'cross-origin-resource-policy': 'same-origin', 'permissions-policy': 'camera=(), microphone=(), geolocation=(), payment=(), usb=()', 'referrer-policy': 'no-referrer', 'x-content-type-options': 'nosniff', 'x-frame-options': 'DENY' })) {
  if (securityRoute.headers[name] !== value) fail('public_security_header_missing', { name, expected: value, actual: securityRoute.headers[name] })
}
for (const redirect of manifest.redirects) {
  const route = config.routes.find((entry) => entry.src === redirect.source)
  const internal = manifest.customerProducts.find(product => product.publicAnchor === redirect.destination && !discoverableProductIds.includes(product.id))
  const destination = internal ? `/${internal.id}/` : redirect.destination
  if (route?.status !== 308 || route?.headers?.Location !== destination) fail('retired_route_redirect_missing', { redirect, actual: route })
}
for (const route of [
  ['^/api/contact-submissions/status/?$', '/api/contact-submissions.js'],
  ['^/api/contact-submissions/?$', '/api/contact-submissions.js'],
  ['^/api/health/?$', '/api/health.js'],
]) {
  if (!config.routes.some((entry) => entry.src === route[0] && entry.dest === route[1])) fail('public_api_route_missing', { route })
}
if (!config.routes.some((entry) => entry.src === '^/vercel-insights\\.js$' && entry.continue === true && entry.headers?.['cache-control'] === 'no-store, max-age=0')) fail('public_observability_no_store_route_missing')
if (!config.routes.some((entry) => entry.src === '^/(?:favicon\\.svg|site\\.webmanifest|og-card(?:-(?:shop|plant|website|ecommerce))?\\.png)$' && entry.continue === true && entry.headers?.['cache-control'])) fail('static_asset_cache_route_missing')
if (!config.routes.some((entry) => entry.handle === 'filesystem')) fail('filesystem_route_missing')
if (!config.routes.some((entry) => entry.src === '^/(.*)$' && entry.status === 404 && entry.dest === '/404.html')) fail('not_found_route_missing')

// Retired public API surface. The legacy ops endpoints were deliberately removed
// in the public-site consolidation (f8c5299e); their old ops-key 401 contract is
// retired with them. Every unknown /api/* path must resolve to the not-found
// function, which answers 404 {"status":"not_found"} with no auth semantics.
const apiFallthrough = config.routes.find((entry) => entry.src === '^/api/(.*)$')
if (apiFallthrough?.dest !== '/api/not-found.js') fail('retired_api_fallthrough_route_missing', { apiFallthrough })
const firstApiMatch = (path) => config.routes.find((entry) => typeof entry.src === 'string' && entry.continue !== true && new RegExp(entry.src).test(path))
const retiredApiPaths = [
  '/api/pipeline-control/status',
  '/api/pipeline-control',
  '/api/commercial-control/status',
  '/api/commercial-control',
  '/api/checkout-start',
  '/api/product-activation',
  '/api/sales-daily',
  '/api/behavior-events',
  '/api/campaign-clicks',
  '/api/public-app-handoff',
]
for (const path of retiredApiPaths) {
  const match = firstApiMatch(path)
  if (match?.dest !== '/api/not-found.js') fail('retired_api_path_not_retired', { path, match })
}
for (const path of ['/api/health', '/api/contact-submissions', '/api/contact-submissions/status']) {
  const match = firstApiMatch(path)
  if (match?.dest === '/api/not-found.js' || !match?.dest) fail('active_api_path_retired', { path, match })
}
const notFoundFunction = readFileSync(resolve(functionsDir, 'not-found.js.func', 'index.js'), 'utf8')
if (!notFoundFunction.includes('res.statusCode = 404')
  || !notFoundFunction.includes("JSON.stringify({ status: 'not_found' })")) fail('retired_api_not_found_contract_drift')
if (/\b401\b|unauthorized|SUPERMEGA_OPS_KEY|authorization|x-ops-key/i.test(notFoundFunction)) fail('retired_api_function_carries_auth_semantics')

console.log(JSON.stringify({
  ok: true,
  contract: 'supermega_public_output',
  pages: [...pages.keys()],
  functions: functionNames,
  staticFiles: actualStaticFiles.length,
  release,
}, null, 2))
