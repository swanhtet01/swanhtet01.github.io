import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { join, relative, resolve } from 'node:path'
import { APP_DESCRIPTION } from './app_metadata.mjs'
import { activeProductContracts } from '../showroom/src/core/product-visibility.ts'
import { publicAnchorHrefs } from './public_preview_profile.mjs'

const root = process.cwd()
const staticDir = resolve(root, '.vercel', 'output', 'static')
const functionsDir = resolve(root, '.vercel', 'output', 'functions', 'api')
const configPath = resolve(root, '.vercel', 'output', 'config.json')
const manifest = JSON.parse(readFileSync(resolve(root, 'site-manifest.json'), 'utf8'))
// Pinned to the same unboxed path, cobalt and round stroke used by the Shop
// shell and native launchers. Compare whole SVGs so extra backing shapes fail.
const expectedHeaderMark = '<svg class="brand-mark" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 72 44" width="54" height="44" aria-hidden="true" focusable="false"><path d="M10 9 26 22 10 35M35 35h27" fill="none" stroke="#2563eb" stroke-width="6" stroke-linecap="round" stroke-linejoin="round"/></svg>'
const expectedFavicon = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 72 72" role="img" aria-label="SuperMega terminal mark" shape-rendering="geometricPrecision"><path d="M10 9 26 22 10 35M35 35h27" transform="translate(0 14)" fill="none" stroke="#2563eb" stroke-width="6" stroke-linecap="round" stroke-linejoin="round"/></svg>\n'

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

function classTokenCount(value, token) {
  return [...value.matchAll(/class="([^"]*)"/g)]
    .filter(([, classNames]) => classNames.split(/\s+/).includes(token)).length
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
  'fonts/NotoSansMyanmar-variable.ttf',
  'fonts/OFL-NotoSansMyanmar.txt',
  'images/platform-pages.jpg',
  'images/platform-catalog.jpg',
  'images/shop-checkout-390-en.png',
  'images/shop-checkout-820-en.png',
  'images/shop-checkout-1200-en.png',
  'images/shop-checkout-390-my.png',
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
  expectedHeaderMark,
  '<nav class="nav" aria-label="Primary navigation">',
  '<script src="/vercel-insights.js"></script>',
  'href="/privacy/">Privacy</a>',
  '--bg-raised: #f1f5fb;',
  '--ink: #14243d;',
  `--blue: ${manifest.brand.colors.accent};`,
  `--green: ${manifest.brand.colors.accent};`,
  `--shop: ${manifest.brand.colors.accent};`,
  '--blue-strong: #1d4ed8;',
  'html[lang="en"] .home-identity h1,html[lang="en"] .shop-page-hero h1 { font-family:inherit; font-weight:650;',
  '.platform-image {margin:0;padding:24px;background:#eef4ff;border:1px solid #d7e4fb;',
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
  const expectedDocumentLanguage = route === '/my' || route.startsWith('/my/') ? 'my' : 'en'
  if (!page.html.includes(`<html lang="${expectedDocumentLanguage}">`)) fail('page_document_language_drift', { route, expected: expectedDocumentLanguage })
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
  if (route === '/shop/') {
    if (countOccurrences(page.html, 'class="shop-mobile-proof"') !== 1
      || countOccurrences(page.html, 'src="/images/shop-checkout-820-en.png"') !== 4
      || countOccurrences(page.html, '<picture class="shop-checkout-picture"><source media="(min-width: 1101px)" srcset="/images/shop-checkout-1200-en.png" width="1200" height="900"><img src="/images/shop-checkout-820-en.png"') !== 1
      || countOccurrences(page.html, '/images/shop-checkout-1200-en.png') !== 1
      || page.html.includes('class="shop-mobile-sale"')
      || page.html.includes('/images/shop-checkout-390-en.png')
      || !page.html.includes('Shop sample screen — sample data only. No real sale or payment occurs on this page.')) fail('shop_sample_capture_boundary_invalid', { route })
  }
  if (route === '/' && (page.html.includes('class="shop-mobile-proof"')
    || page.html.includes('class="shop-hero-proof"')
    || !page.html.includes('class="home-workflow-index"')
    || !page.html.includes('Sample data only. No sale or payment occurs on this website.'))) fail('home_workflow_index_boundary_invalid')
  if (/\b(?:USD|MMK)\b|\$\s*\d|\d[\d,]*\s*(?:MMK|kyat)/i.test(page.html)) fail('public_price_present', { route })
  if (/target\s*=\s*["']?_blank/i.test(page.html) || page.html.includes('window.open(')) fail('new_tab_navigation_present', { route })
  if (page.html.includes('href="/solutions/"') || page.html.includes('href="/trust/"')) fail('retired_public_navigation_present', { route })
  if (!page.html.includes(`<link rel="canonical" href="${new URL(route, `${manifest.release.productionDomain}/`).href}"`)) fail('canonical_url_wrong', { route })
  if (!/<meta name="description" content="[^"]{20,}" \/>/.test(page.html)) fail('page_description_missing', { route })
  if (!page.html.includes(`<meta property="og:title" content="${page.title}" />`)) fail('page_open_graph_title_drift', { route, expected: page.title })
  const expectedDescription = route === '/' ? APP_DESCRIPTION : page.description
  if (expectedDescription) {
    if (!page.html.includes(`<meta name="description" content="${expectedDescription}" />`)) fail('page_description_drift', { route, expected: expectedDescription })
    if (!page.html.includes(`<meta property="og:description" content="${expectedDescription}" />`)) fail('page_open_graph_description_drift', { route, expected: expectedDescription })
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
  const expectedExecutable = 1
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
      || schema.description !== APP_DESCRIPTION) fail('organization_schema_drift', { route, schema })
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
const homeMain = home.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
if (homePage?.file !== 'index.html') fail('home_manifest_entry_invalid')
if (homePage.title !== 'SuperMega | Business software') fail('home_manifest_title_drift')
if (APP_DESCRIPTION.length < 40 || !APP_DESCRIPTION.includes('point-of-sale software')) fail('home_app_description_source_drift')
if (/first customer product|first product|first customer-facing product|ပထမဆုံး\s*ထုတ်ကုန်|ပထမဆုံးထုတ်ကုန်/i.test(`${JSON.stringify(manifest.company)}\n${home}\n${readStatic('my/index.html')}`)) fail('unsupported_first_product_claim_present')
for (const staleToken of [
  '<title>SuperMega | Four products</title>',
  '<meta property="og:title" content="SuperMega | Four products" />',
  `<meta name="description" content="${manifest.company.statement}" />`,
  `<meta property="og:description" content="${manifest.company.statement}" />`,
]) {
  if (home.includes(staleToken)) fail('stale_home_metadata_present', { token: staleToken })
}
if (/\.brand-mark\s*\{[^}]*display\s*:\s*none/i.test(home)) fail('mobile_brand_mark_hidden')
for (const token of ['Business software for Myanmar.', '<h2>SuperMega POS</h2>', 'Shop is an illustrative counter preview. Café and Service templates are in development.', 'Pilot access is not open.', 'Explore Shop', 'href="/shop/"']) {
  if (!home.includes(token)) fail('homepage_contract_missing', { token })
}
for (const staleToken of ['Product proof', 'choosing a product', 'changing the basket quantity', 'sample task described above']) {
  if (home.includes(staleToken)) fail('homepage_static_capture_claims_interaction', { staleToken })
}
if (home.includes('class="home-contact"') || !home.includes('<a class="nav-link" href="/contact/">Contact</a>')) fail('homepage_closed_contact_cta_or_shared_navigation_invalid')
if (!home.includes('.locale-switch a { min-width: 44px; min-height: 44px;') || home.includes('.locale-switch a{min-width:36px}')) fail('locale_switch_target_too_small')
if (home.includes('See a sample Shop product list beside a sale summary.') || home.includes('id="products"') || home.includes('id="shop"') || home.includes('class="home-preview-visual"')) fail('homepage_stale_shop_preview_present')
if (!home.includes('<section class="editorial-hero home-identity">') || home.includes('<aside class="home-next-step"') || !home.includes('<a class="button primary" href="/shop/">Explore Shop</a>')) fail('homepage_contract_missing', { token: 'company/product hierarchy and Shop route' })
if (classTokenCount(homeMain, 'home-product-entry') !== 1
  || !homeMain.includes('id="home-shop-entry"')
  || countOccurrences(homeMain, 'class="button primary"') !== 1
  || !homeMain.includes('<a class="button primary" href="/shop/">Explore Shop</a>')
  || homeMain.includes('href="/contact/"')
  || classTokenCount(homeMain, 'home-workflow-index') !== 1
  || classTokenCount(homeMain, 'home-index-list') !== 1
  || !homeMain.includes('<h1>One POS. Three ways to sell.</h1>')
  || !homeMain.includes('Sample data only. No sale or payment occurs on this website.')
  || /shop-hero-proof|shop-mobile-proof|shop-mobile-sale|shop-checkout-(?:390|820|1200)/.test(homeMain)) fail('homepage_distinct_workflow_index_missing')
if (!home.includes('<main class="frame" id="content">')) fail('homepage_contract_missing', { token: 'company layout wrapper' })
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
  const expectedLinks = route === '/' ? 9 : route === '/shop/' ? 8 : ['/website/', '/ecommerce/'].includes(route) ? 6 : 7
  if ((body.match(/<a\b/g) || []).length !== expectedLinks) fail('marketing_link_surface_drift', { route, expectedLinks })
  if (body.includes('href="https://app.supermega.dev/login"')) fail('unverified_public_signin_route_present', { route })
  const internalDirectRoute = ['/website/', '/ecommerce/'].includes(route)
  if (['/', '/shop/'].includes(route) && /\bsync(?:ed|ing)?\b/i.test(body)) fail('unverified_sync_claim_present', { route })
  if (!['/', '/my/'].includes(route) && !internalDirectRoute && !body.includes('class="platform-image"') && !body.includes('class="platform-image shop-checkout-visual"')) fail('product_visual_missing', { route })
  if (route === '/shop/') {
    for (const token of ['The counter, in one view.', 'Products, basket and total together.', 'Sample data only.', 'Shop is in development. Pilot access is not open.', 'shop-checkout-820-en.png', 'shop-proof-crop shop-proof-product', 'shop-proof-crop shop-proof-basket', 'shop-proof-crop shop-proof-total']) {
      if (!body.includes(token)) fail('shop_development_disclosure_missing', { route, token })
    }
    if (countOccurrences(body, 'class="shop-sample-disclosure"') !== 0 || countOccurrences(body, 'class="home-status"') !== 1) fail('shop_single_caption_or_status_missing', { route })
    if (!body.includes('<figcaption>Shop sample screen — sample data only. No real sale or payment occurs on this page.</figcaption>')) fail('shop_visible_sample_caption_missing', { route })
    if (body.includes('shop-sell-390-en.png') || body.includes('href="#shop-focus"') || body.includes('class="shop-page-actions"')) fail('shop_rejected_phone_capture_or_hero_action_present', { route })
    for (const repeated of ['1 · Find', '2 · Add', '3 · Review', 'A counter sale, step by step', 'Illustrative screen and flow use synthetic records.', 'Bananas (bunch) · sample on-hand count 34', 'Sample total: 8,500 (fictional example)', 'Static app-interface render using synthetic sample records. No sale or payment is processed here.']) {
      if (body.includes(repeated)) fail('shop_repeats_sample_screen_copy', { route, repeated })
    }
    if (body.includes('class="shop-guide-list"') || body.includes('class="shop-guide-item"') || body.includes('id="shop-focus"')) fail('shop_redundant_basket_guide_present', { route })
    if (!(body.indexOf('class="shop-hero-copy"') < body.indexOf('class="shop-hero-proof"'))) fail('shop_content_order_invalid', { route })
    if (body.includes('class="shop-hero-actions"')
      || body.includes('<a class="button primary" href="/contact/">Contact us</a>')
      || countOccurrences(body, 'class="button primary"') !== 0) fail('shop_intake_action_present', { route })
    if (body.includes('Ask about Shop') || body.includes('See Shop screens') || body.includes('Discuss Shop')) fail('shop_rejected_hero_action_present', { route })
    if (body.includes('class="feature-line"')) fail('shop_status_feature_line_present', { route })
    if (body.includes('Part of the SuperMega platform.')) fail('shop_platform_filler_present', { route })
  } else if (route === '/') {
    for (const token of ['Business software for Myanmar.', '<h2>SuperMega POS</h2>', 'Shop is an illustrative counter preview. Café and Service templates are in development.', 'Pilot access is not open.', 'Explore Shop']) {
      if (!body.includes(token)) fail('homepage_status_copy_missing', { route, token })
    }
    const shopHref = route === '/my/' ? 'href="/my/shop/"' : 'href="/shop/"'
    if (!body.includes(shopHref) || !body.includes('id="home-shop-entry"')) fail('homepage_shop_entry_not_localized_or_meaningful', { route })
    if (body.includes('class="home-contact"') || !body.includes(route === '/my/' ? 'href="/my/contact/"' : 'href="/contact/"')) fail('homepage_closed_contact_cta_or_shared_navigation_invalid', { route })
    if (body.includes('See a sample Shop product list beside a sale summary.') || body.includes('id="products"') || body.includes('class="home-preview-picture"')
      || classTokenCount(body, 'home-product-entry') !== 1
      || classTokenCount(body, 'home-workflow-index') !== 1
      || classTokenCount(body, 'home-index-list') !== 1
      || classTokenCount(body, 'shop-checkout-visual') !== 0
      || classTokenCount(body, 'shop-mobile-proof') !== 0) fail('homepage_distinct_workflow_index_missing', { route })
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
const localizedContact = readStatic('my/contact/index.html')
for (const [route, html, heading, closedBody, privacyPath, privacyLabel] of [
  ['/contact/', contact, 'Get in touch.', 'This website isn’t taking pilot applications or support requests.', '/privacy/', 'Privacy notice'],
  ['/my/contact/', localizedContact, 'ဆက်သွယ်လိုက်ပါ။', 'ဤဝဘ်ဆိုက်မှ စမ်းသပ်အသုံးပြုခွင့် လျှောက်ထားမှုများ သို့မဟုတ် အကူအညီတောင်းဆိုမှုများကို လက်မခံသေးပါ။', '/my/privacy/', 'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်'],
]) {
  const main = html.slice(html.indexOf('<main'), html.indexOf('</main>') + '</main>'.length)
  if (!html.includes(`<html lang="${route.startsWith('/my/') ? 'my' : 'en'}">`)) fail('contact_locale_missing', { route })
  if (!main || !main.includes(heading) || !main.includes(closedBody)) fail('contact_closed_state_missing', { route })
  if (!main.includes(`href="${privacyPath}">${privacyLabel}</a>`)) fail('contact_privacy_link_missing', { route })
  const action = route.startsWith('/my/')
    ? '<a class="button primary contact-email" href="mailto:swanhtet@supermega.dev">အီးမေးလ်မူကြမ်းဖွင့်ရန်</a>'
    : '<a class="button primary contact-email" href="mailto:swanhtet@supermega.dev">Open email draft</a>'
  const mailtoLinks = publicAnchorHrefs(html).filter(href => /^mailto:/i.test(href))
  const mainMailtoLinks = publicAnchorHrefs(main).filter(href => /^mailto:/i.test(href))
  if (!main.includes(action) || mailtoLinks.length !== 1 || mailtoLinks[0] !== 'mailto:swanhtet@supermega.dev'
    || mainMailtoLinks.length !== 1 || mainMailtoLinks[0] !== mailtoLinks[0]) fail('contact_email_draft_missing_or_unexpected', { route })
  if (!main.includes(route.startsWith('/my/') ? 'သင့်အီးမေးလ်အက်ပ်တွင် “ပို့ရန်” ကိုနှိပ်မှသာ စာပို့မည်။' : 'Nothing is sent until you press Send in your email app.')) fail('contact_draft_send_disclosure_missing', { route })
  if (route.startsWith('/my/') && /\bContact\b/.test(main)) fail('english_contact_label_in_myanmar', { route })
  if (/<form\b|<button\b[^>]*type=["']submit|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|fetch\(/i.test(main)) fail('contact_interactive_control_present', { route })
  if (/business workflow|workflow you want to improve|Tell us a little about your business|which company workflow should run better|သင့်လုပ်ငန်းစဉ်|သင့်လုပ်ငန်းနှင့် လိုအပ်ချက်/.test(html)) fail('broad_contact_prompt_present', { route })
}
if (!contact.includes('<meta name="description" content="Contact SuperMega with a question about Shop or the company. Shop pilot access is not open yet." />')
  || !localizedContact.includes('ဤဝဘ်ဆိုက်မှ စမ်းသပ်အသုံးပြုခွင့် လျှောက်ထားမှုများ သို့မဟုတ် အကူအညီတောင်းဆိုမှုများကို လက်မခံသေးပါ။')) fail('contact_metadata_scope_missing')
const contactFunctionPath = resolve(functionsDir, 'contact-submissions.js.func')
if (existsSync(contactFunctionPath)) fail('closed_contact_function_present')
if (existsSync(resolve(functionsDir, 'contact-submissions.js.func', 'index.js'))) fail('closed_contact_handler_present')
if (contact.includes('tel:') || localizedContact.includes('tel:')) fail('unexpected_contact_channel_present')

const privacy = pages.get('/privacy/')?.html || ''
for (const token of ['Privacy', 'How the public site is configured for site measurement and the current privacy-contact status.', 'Site measurement', 'This site is configured to use Vercel Web Analytics and Speed Insights on the production domains for page visits and site performance.', 'The site configuration does not add names, email addresses, messages, customer records, payment details or commercial records.', 'If these tools run, Vercel may add the time of a visit, referrer, approximate location, browser, operating system and device information to its reports.', 'Public contact', 'Choosing the email link opens a draft in your email app; the message is sent only after you press Send. Sending uses your email app and email providers, and the message may reach the SuperMega company mailbox. Copies may remain with your provider, in that mailbox, and in replies or internal forwards. Send only information you choose to share, and do not send payment details or customer records. SuperMega does not promise deletion or a retention period.', 'Privacy questions', 'For a privacy question, email the SuperMega company mailbox directly.']) {
  if (!privacy.includes(token)) fail('privacy_contract_missing', { token })
}
const localizedPrivacy = readStatic('my/privacy/index.html')
for (const token of [
  'ကိုယ်ရေးအချက်အလက်',
  'အများပြည်သူသုံး ဝဘ်ဆိုက်ကို ဆိုက်အသုံးပြုမှု တိုင်းတာရန် စီစဉ်ထားပုံနှင့် ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ ဆက်သွယ်မှု၏ လက်ရှိအခြေအနေ။',
  'ဤဆိုက်ကို ထုတ်လုပ်မှုဒိုမိန်းများတွင် စာမျက်နှာလာရောက်ကြည့်ရှုမှုနှင့် ဆိုက်စွမ်းဆောင်ရည်ကို တိုင်းတာရန် Vercel Web Analytics နှင့် Speed Insights အသုံးပြုနိုင်အောင် စီစဉ်ထားပါသည်။',
  'ဆိုက်၏ စီစဉ်ထားမှုက အမည်၊ အီးမေးလ်လိပ်စာ၊ မက်ဆေ့ချ်၊ ဖောက်သည်မှတ်တမ်း၊ ငွေပေးချေမှုအချက်အလက် သို့မဟုတ် ကုန်သွယ်ရေးမှတ်တမ်းများကို မထည့်ပါ။',
  'ဤကိရိယာများ လည်ပတ်ပါက Vercel သည် အစီရင်ခံချက်တွင် လာရောက်ကြည့်ရှုသည့်အချိန်၊ ရည်ညွှန်းလာသည့်စာမျက်နှာ၊ ခန့်မှန်းတည်နေရာ၊ ဘရောက်ဇာ၊ လည်ပတ်မှုစနစ်နှင့် စက်ပစ္စည်းအချက်အလက်တို့ကို ထည့်နိုင်ပါသည်။',
  'အများပြည်သူ ဆက်သွယ်မှု',
  'အီးမေးလ်လင့်ခ်ကို ရွေးချယ်ပါက သင့်အီးမေးလ်အက်ပ်တွင် မူကြမ်းတစ်စောင် ဖွင့်ပါမည်။ သင် “ပို့ရန်” ကိုနှိပ်ပြီးမှသာ မက်ဆေ့ချ်ကို ပို့ပါမည်။ စာပို့ရာတွင် သင့်အီးမေးလ်အက်ပ်နှင့် အီးမေးလ်ဝန်ဆောင်မှုပေးသူများကို အသုံးပြုပြီး မက်ဆေ့ချ်သည် SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ ရောက်ရှိနိုင်ပါသည်။ မိတ္တူများသည် သင့်အီးမေးလ်ဝန်ဆောင်မှုပေးသူထံ၊ ထိုစာတိုက်ပုံးနှင့် ကုမ္ပဏီဘက်မှ ပြန်ကြားစာများ သို့မဟုတ် ကုမ္ပဏီအတွင်း ပြန်လည်ပို့စာများတွင် ကျန်ရှိနိုင်ပါသည်။ မျှဝေရန် သင်ရွေးချယ်သည့် အချက်အလက်များကိုသာ ထည့်ပါ။ ငွေပေးချေမှုအချက်အလက် သို့မဟုတ် ဖောက်သည်မှတ်တမ်းများ မပို့ပါနှင့်။ ဖျက်ခြင်း သို့မဟုတ် သိမ်းဆည်းထားမည့်ကာလတစ်ခုနှင့်ပတ်သက်၍ SuperMega က ကတိမပေးပါ။',
  'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ မေးခွန်းများ',
  'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ မေးခွန်းရှိပါက SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ တိုက်ရိုက် အီးမေးလ်ပို့ပါ။',
]) {
  if (!localizedPrivacy.includes(token)) fail('localized_privacy_request_contract_missing', { token })
}
if (/\bContact\b/.test(localizedPrivacy)) fail('english_contact_label_in_myanmar_privacy')
if (/<a class="button primary" href="\/(?:my\/)?contact\/">/.test(privacy + localizedPrivacy)) fail('privacy_shop_contact_route_present')
const publicIntakePages = `${contact}\n${localizedContact}\n${privacy}\n${localizedPrivacy}`
for (const [route, html] of [['/privacy/', privacy], ['/my/privacy/', localizedPrivacy]]) {
  const main = html.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
  const action = route === '/privacy/'
    ? '<a href="mailto:swanhtet@supermega.dev">Open privacy email draft</a>'
    : '<a href="mailto:swanhtet@supermega.dev">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အီးမေးလ်မူကြမ်းဖွင့်ရန်</a>'
  const mailtoLinks = publicAnchorHrefs(html).filter(href => /^mailto:/i.test(href))
  const mainMailtoLinks = publicAnchorHrefs(main).filter(href => /^mailto:/i.test(href))
  if (!main.includes(action) || mailtoLinks.length !== 1 || mailtoLinks[0] !== 'mailto:swanhtet@supermega.dev'
    || mainMailtoLinks.length !== 1 || mainMailtoLinks[0] !== mailtoLinks[0]) fail('privacy_email_draft_missing_or_unexpected', { route })
}
if (/<form\b|<button\b[^>]*type=["']submit|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|fetch\(/i.test(publicIntakePages)) fail('public_form_intake_surface_present')
const truthfulMyPrivacyForwarding = 'မိတ္တူများသည် သင့်အီးမေးလ်ဝန်ဆောင်မှုပေးသူထံ၊ ထိုစာတိုက်ပုံးနှင့် ကုမ္ပဏီဘက်မှ ပြန်ကြားစာများ သို့မဟုတ် ကုမ္ပဏီအတွင်း ပြန်လည်ပို့စာများတွင် ကျန်ရှိနိုင်ပါသည်။'
if (/\b(?:we|supermega)\s+(?:will|shall)\s+(?:reply|respond)|\b(?:reply|response)\s+(?:within|in)\b|(?:ပြန်ကြား|အကြောင်းပြန်).{0,32}(?:မည်|ပေးမည်|အတွင်း)/i.test(publicIntakePages.replace(truthfulMyPrivacyForwarding, ''))) fail('public_response_promise_present')
for (const staleToken of ['How the public site measures visits and what happens when you choose to email SuperMega about Shop.', 'အများပြည်သူသုံး ဝဘ်ဆိုက်က လာရောက်ကြည့်ရှုမှုများကို တိုင်းတာပုံ', 'The public site uses Vercel Web Analytics', 'handle delivery to the SuperMega company mailbox', 'SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ ပို့ဆောင်ပါသည်။', 'seven English page paths and four Burmese public counterparts', 'Core Web Vitals', 'Source code or a reachable script', 'No response time is promised.', 'အင်္ဂလိပ်စာမျက်နှာလမ်းကြောင်း ခုနစ်ခု', 'ပြန်ကြားမည့်အချိန်ကို ကတိမပေးပါ။', 'telemetry']) {
  if ((privacy + localizedPrivacy).includes(staleToken)) fail('privacy_editorial_jargon_present', { staleToken })
}
if (/Your counter, in one view\.|ကောင်တာလုပ်ငန်း တစ်နေရာတည်းမှာ/.test(`${pages.get('/shop/')?.html || ''}\n${readStatic('my/shop/index.html')}`)) fail('shop_unverified_headline_present')
if (/\b[0-9]+\s*(?:minutes?|hours?|days?|weeks?|months?|years?)\b|[0-9၀-၉]+\s*(?:မိနစ်|နာရီ|ရက်|ပတ်|လ|နှစ်)/i.test(privacy + localizedPrivacy)) fail('unsupported_contact_retention_duration_present')
if (/\b(?:messages?|copies?)\s+(?:will|are)\s+(?:be\s+)?(?:redacted|deleted)\b|(?:ဖုံးကွယ်|ဖျက်).{0,24}(?:ပေးမည်|ပြုမည်)/i.test(privacy + localizedPrivacy)) fail('unsupported_contact_deletion_promise_present')

const favicon = readStatic('favicon.svg')
if (manifest.brand.colors.accent !== '#2563eb' || manifest.brand.colors.ink !== '#14243d') fail('brand_cobalt_ink_contract_missing')
if (/#5b4ee8|#4538c8|rgba\(91,78,232|#f1f0fb|#dedbf4|font-family:Georgia/.test(home)) fail('legacy_indigo_style_present')
if (home.includes('class="hero-brand"')) fail('homepage_duplicate_brand_lockup_present')
if (favicon !== expectedFavicon) fail('brand_mark_exact_svg_mismatch')
if (home.includes('class="brand-name"')) fail('text_only_header_returned')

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
const localizedHome = readStatic('my/index.html')
const localizedHomeMain = localizedHome.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
for (const [route, html] of [['/my/', localizedHome], ['/my/shop/', readStatic('my/shop/index.html')]]) {
  if (/\bsync(?:ed|ing)?\b/i.test(html)) fail('unverified_sync_claim_present', { route })
}
for (const token of ['မြန်မာလုပ်ငန်းများအတွက် ဆော့ဖ်ဝဲ', 'ဆိုင်ကောင်တာနမူနာကို သရုပ်ပြရန် ပြထားပြီး', 'href="/my/shop/"', 'ဆိုင်ကို ကြည့်ရန်', 'စမ်းသပ်အသုံးပြုခွင့်ကို ယခု မဖွင့်သေးပါ။']) {
  if (!localizedHomeMain.includes(token)) fail('localized_home_shop_first_product_or_action_missing', { token })
}
for (const staleToken of ['ကုန်ပစ္စည်းရွေးခြင်း', 'အရေအတွက်ပြင်ခြင်း', 'နမူနာလုပ်ငန်း']) {
  if (localizedHomeMain.includes(staleToken)) fail('localized_home_static_capture_claims_interaction', { staleToken })
}
if (localizedHomeMain.includes('home-preview') || classTokenCount(localizedHomeMain, 'home-product-entry') !== 1
  || countOccurrences(localizedHomeMain, 'class="button primary"') !== 1
  || !localizedHomeMain.includes('<a class="button primary" href="/my/shop/">ဆိုင်ကို ကြည့်ရန်</a>')
  || localizedHomeMain.includes('href="/my/contact/"')
  || classTokenCount(localizedHomeMain, 'home-workflow-index') !== 1
  || classTokenCount(localizedHomeMain, 'home-index-list') !== 1
  || !localizedHomeMain.includes('aria-label="ဖွံ့ဖြိုးတည်ဆောက်နေသော POS လုပ်ငန်းစဉ်များ"')
  || !localizedHomeMain.includes('သရုပ်ပြနမူနာ')
  || !localizedHomeMain.includes('ဖွံ့ဖြိုးတည်ဆောက်နေဆဲ')
  || /shop-hero-proof|shop-mobile-proof|shop-mobile-sale|shop-checkout-(?:390|820|1200)|\bMMK\b/.test(localizedHomeMain)) fail('localized_home_distinct_workflow_index_invalid')
if (/shop-hero-proof|shop-checkout-(?:390|820|1200)|ကျပ်/.test(localizedHomeMain)) fail('localized_home_sample_price_boundary_invalid')
if (localizedHomeMain.includes('class="home-contact"') || !localizedHome.includes('<a class="nav-link" href="/my/contact/">ဆက်သွယ်ရန်</a>')) fail('localized_home_closed_contact_cta_or_navigation_invalid')
const localizedShop = readStatic('my/shop/index.html')
if (localizedShop.includes('href="#shop-focus"') || localizedShop.includes('id="shop-focus"') || localizedShop.includes('class="shop-guide-list"')) fail('localized_shop_redundant_basket_guide_present')
for (const token of ['ကောင်တာအရောင်းကို တစ်မျက်နှာတည်းမှာ ကြည့်ပါ။', 'ပစ္စည်း၊ ခြင်းတောင်းနှင့် စုစုပေါင်းငွေကို တစ်နေရာတည်းတွင် ကြည့်ပါ။', 'နမူနာဒေတာသာ ပြထားသည်။']) {
  if (!localizedShop.includes(token)) fail('localized_shop_scope_missing', { token })
}
if (localizedShop.includes('class="shop-hero-actions"')
  || localizedShop.includes('<a class="button primary" href="/my/contact/">ဆက်သွယ်ရန်</a>')
  || countOccurrences(localizedShop, 'class="button primary"') !== 0) fail('localized_shop_intake_action_present')
const localizedShopBody = localizedShop.match(/<main\b[\s\S]*?<\/main>/)?.[0] || ''
if (countOccurrences(localizedShopBody, 'class="shop-mobile-proof"') !== 1
  || countOccurrences(localizedShopBody, 'src="/images/shop-checkout-820-my.png"') !== 4
  || countOccurrences(localizedShopBody, '<picture class="shop-checkout-picture"><source media="(min-width: 1101px)" srcset="/images/shop-checkout-1200-my.png" width="1200" height="900"><img src="/images/shop-checkout-820-my.png"') !== 1
  || countOccurrences(localizedShopBody, '/images/shop-checkout-1200-my.png') !== 1
  || /\b(?:USD|MMK)\b|\$\s*\d/i.test(localizedShopBody)
  || localizedShopBody.includes('Mango (each)')
  || localizedShopBody.includes('Bananas (bunch)')) fail('localized_shop_english_sample_residue')
if (!localizedShop.includes('/images/shop-checkout-820-my.png')
  || localizedShop.includes('/images/shop-checkout-390-my.png')
  || ['shop-sell-390-en.png', 'shop-checkout-390-en.png', 'shop-checkout-390-sale-sheet-en.png', 'shop-checkout-820-en.png', 'shop-checkout-1200-en.png'].some(asset => localizedShop.includes(asset))
  || localizedShop.includes('shop-sell-390-my.png')
  || !localizedShop.includes('class="shop-mobile-proof"')
  || localizedShop.includes('class="shop-mobile-sale"')
  || !localizedShop.includes('data-shop-locale-proof="myanmar"')
  || countOccurrences(localizedShopBody, 'class="shop-sample-disclosure"') !== 0
  || countOccurrences(localizedShopBody, 'class="home-status"') !== 1
  || !localizedShopBody.includes('စမ်းသပ်အသုံးပြုခွင့်ကို ယခု မဖွင့်သေးပါ။')
  || !localizedShopBody.includes('<figcaption>ဆိုင်နမူနာမျက်နှာပြင် — နမူနာဒေတာသာ ဖြစ်သည်။ ဤစာမျက်နှာတွင် အမှန်တကယ် အရောင်း သို့မဟုတ် ငွေပေးချေမှု မရှိပါ။</figcaption>')
  || localizedShopBody.includes('ငှက်ပျောသီး (တစ်ဖီး) · နမူနာလက်ကျန် ၃၄')) fail('localized_shop_capture_or_disclosure_invalid')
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
const expectedFunctionNames = ['health.js.func', 'not-found.js.func']
if (functionNames.join(',') !== expectedFunctionNames.join(',')) fail('public_function_set_drift', { expectedFunctionNames, functionNames })
for (const name of expectedFunctionNames) {
  const functionDir = resolve(functionsDir, name)
  requireFile(resolve(functionDir, 'index.js'), `${name}/index.js`)
  const functionConfig = JSON.parse(readFileSync(resolve(functionDir, '.vc-config.json'), 'utf8'))
  if (functionConfig.handler !== 'index.js' || functionConfig.runtime !== 'nodejs24.x') fail('function_runtime_drift', { name, functionConfig })
}
const contactFunctionDir = resolve(functionsDir, 'contact-submissions.js.func')
if (existsSync(contactFunctionDir)) fail('closed_contact_function_present')


const config = JSON.parse(readFileSync(configPath, 'utf8'))
if (config.version !== 3 || !Array.isArray(config.routes)) fail('vercel_config_shape_invalid')
if (config.crons) fail('public_artifact_must_not_define_crons')
const securityRoute = config.routes.find((entry) => entry.src === '^/(.*)$' && entry.continue === true && entry.headers?.['content-security-policy'])
if (!securityRoute) fail('public_security_header_route_missing')
const csp = securityRoute.headers['content-security-policy']
const styleBody = contact.match(/<style>([\s\S]*?)<\/style>/)?.[1] ?? ''
const scriptBody = contact.match(/<script>([\s\S]*?)<\/script>/)?.[1] ?? ''
const expectedStyleHash = `'sha256-${createHash('sha256').update(styleBody).digest('base64')}'`
for (const token of ["default-src 'self'", "base-uri 'none'", "object-src 'none'", "frame-ancestors 'none'", "form-action 'self'", "script-src 'self'", "script-src-attr 'none'", "style-src-attr 'none'", expectedStyleHash]) {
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
if (config.routes.some((entry) => /contact-submissions/.test(entry.src || '') || /contact-submissions/.test(entry.dest || ''))) fail('closed_contact_route_present')
if (!config.routes.some((entry) => entry.src === '^/api/health/?$' && entry.dest === '/api/health.js')) fail('public_api_route_missing', { path: '/api/health' })
if (!config.routes.some((entry) => entry.src === '^/vercel-insights\\.js$' && entry.continue === true && entry.headers?.['cache-control'] === 'no-store, max-age=0')) fail('public_observability_no_store_route_missing')
if (!config.routes.some((entry) => entry.src === '^/(?:favicon\\.svg|site\\.webmanifest|og-card(?:-(?:shop|plant|website|ecommerce))?\\.png)$' && entry.continue === true && entry.headers?.['cache-control'])) fail('static_asset_cache_route_missing')
if (!config.routes.some((entry) => entry.src === '^/fonts/(?:NotoSansMyanmar-variable\\.ttf|OFL-NotoSansMyanmar\\.txt)$' && entry.continue === true && entry.headers?.['cache-control'] === 'public, max-age=86400, stale-while-revalidate=604800')) fail('myanmar_font_cache_route_missing')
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
const healthMatch = firstApiMatch('/api/health')
if (healthMatch?.dest !== '/api/health.js') fail('public_api_route_missing', { path: '/api/health', match: healthMatch })
for (const path of ['/api/contact-submissions', '/api/contact-submissions/status']) {
  const match = firstApiMatch(path)
  if (match?.dest !== '/api/not-found.js') fail('closed_contact_api_route_present', { path, match })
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
