import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { test } from 'node:test'
import { resolve } from 'node:path'
import { runInNewContext } from 'node:vm'
import { activeProductContracts } from '../showroom/src/core/product-visibility.ts'
import { activeSetupProductContracts, productContracts, seedSetupForProduct,
  rememberProductSetup, readProductSetup, setupProductFromQuery } from '../showroom/src/core/product-setup.ts'

const root = resolve(import.meta.dirname, '..')
const manifest = JSON.parse(await readFile(resolve(root, 'site-manifest.json'), 'utf8'))
const html = async path => readFile(resolve(root, '.vercel/output/static', path), 'utf8')
const main = value => value.match(/<main[\s\S]*?<\/main>/)?.[0] ?? ''

test('retired direct setup stops before write-capable onboarding hooks mount', async () => {
  const source = await readFile(resolve(root, 'showroom/src/core/ProductOnboardingPage.tsx'), 'utf8')
  const gate = source.slice(source.indexOf('export function ProductOnboardingPage('), source.indexOf('function ActiveProductOnboardingPage('))
  assert.match(gate, /!activeSetupProductContracts\.some\(contract => contract\.id === product\)/)
  assert.match(gate, /Open retained Plant workspace/)
  assert.match(gate, /return <ActiveProductOnboardingPage key=\{product\}/)
  assert.doesNotMatch(gate, /useSetupWorkspace|useProductionWorkspace|rememberProductSetup|useEffect/)
})

test('new trial choices consume active products and reject retired query selection', async () => {
  const source = await readFile(resolve(root, 'showroom/src/core/SignupPage.tsx'), 'utf8')
  assert.match(source, /activeSetupProductContracts\.map/)
  assert.match(source, /activeTrialChoices\.some\(choice => choice\.id === requested\) \? requested : 'commerce'/)
  assert.match(source, /activeTrialChoices\.map\(\(choice\) => <option/)
  assert.doesNotMatch(source, /TRIAL_SIGNUP_PRODUCT_CHOICES\.map\(/)
})

test('unavailable sign-in offers saved work and assisted setup without demo entry', async () => {
  const source = await readFile(resolve(root, 'showroom/src/core/ManagedLoginPage.tsx'), 'utf8')
  const unavailable = source.slice(source.indexOf('<section className="managed-login-panel" aria-label="Login unavailable">'))
  assert.match(unavailable, /to="\/\?choose=1">Saved work on this device/)
  assert.match(unavailable, /Contact support/)
  assert.doesNotMatch(unavailable, /Free trial|Try free demo|Try a sample/)
  assert.match(source, /Date\.now\(\) < cooldownUntil/)
})

test('release assets require the current login choices and local workspace boundary', async () => {
  const source = await readFile(resolve(root, 'tools/verify_app_release_live.mjs'), 'utf8')
  const body = source.slice(source.indexOf('const knownLegacyReleaseCommit ='), source.indexOf('async function readArtifactChunk('))
    .replaceAll('export function', 'function')
  // Extract only the pure validator: importing this CLI would make live requests.
  const validate = runInNewContext(`${body}; verifyCurrentReleaseAssets`)
  const inspectGroups = runInNewContext(`${body.replace('let checks = 0', 'return groups; let checks = 0')}; verifyCurrentReleaseAssets`)
  const setupChunkReference = 'product-setup-fixture.js'
  const keys = ['assetCorpus', 'operationsChunk', 'productSystemNavigatorChunk', 'productOnboardingChunk', 'productSetupChunk', 'settingsChunk', 'ecommerceProductCorpus', 'websiteChunk', 'clientDataOnboardingChunk', 'managedLoginChunk', 'managedAccountChunk', 'companyBackupCorpus', 'activationRunbookChunk']
  const input = {
    manifest: { brand: { colors: { accent: '#fixture-accent', ink: '#fixture-ink' } } },
    ...Object.fromEntries(keys.map(key => [key, key])),
    productSetupChunkReference: setupChunkReference,
    expectedContactContract: 'closed-intake-v1',
  }
  input.productOnboardingChunk += `\n${setupChunkReference}`
  input.settingsChunk += `\n${setupChunkReference}`
  const groups = inspectGroups(input)
  const groupedRequirements = groups.map(([name, corpus, required]) => [
    name,
    keys.find(key => input[key] === corpus),
    required,
  ])
  assert.ok(groupedRequirements.every(([, key]) => key), 'fixture corpus must map to one input key')
  for (const key of keys) input[key] = ''
  for (const [, key, required] of groupedRequirements) input[key] += `${required.join('\n')}\n`
  input.productOnboardingChunk += setupChunkReference
  input.settingsChunk += setupChunkReference
  assert.doesNotThrow(() => validate(input))
  assert.throws(() => validate({ ...input, expectedContactContract: undefined }), /unsupported_current_release_contact_contract:undefined/)
  assert.throws(() => validate({ ...input, expectedContactContract: 'open-intake-v1' }), /unsupported_current_release_contact_contract:open-intake-v1/)
  const requiredLogin = groups.find(([name]) => name === 'company_login')[2]
  for (const label of ['Saved work on this device', 'Contact support', 'Contact support for account access. Your saved work is still available on this device.']) {
    assert.ok(requiredLogin.includes(label), `missing login contract: ${label}`)
  }
  for (const label of requiredLogin) {
    assert.throws(() => validate({ ...input, managedLoginChunk: input.managedLoginChunk.replaceAll(label, '') }), /missing_current_release_asset:company_login:/)
  }
  assert.throws(() => validate({ ...input, managedLoginChunk: 'Open your company. Try free demo Request company account' }), /missing_current_release_asset:company_login:/)
})

test('launcher consumes active policy without discarding retained or assigned access', async () => {
  const source = await readFile(resolve(root, 'showroom/src/core/CoreShell.tsx'), 'utf8')
  assert.match(source, /setActiveSetupIds\(activeSetupProductContracts\.map\(product => product\.id\)\)/)
  assert.ok(source.includes("Boolean(productSetups?.[PRODUCT_SETUP_KEY[name]]?.startedAt) || (name === 'Website' && Boolean(savedWebsiteName))"), 'local cards require saved work')
  assert.match(source, /!managedPortal && !activeSetupIds\.includes\(setupKey\) && !setup/)
  assert.match(source, /managedPortal && !managedProductIsVisible\(portalAccess\.products, setupKey\)/)
  assert.match(source, /readProductSetup\(window\.localStorage, 'production'\)/)
  assert.match(source, /setSetupLoadFailed\(true\)/)
  assert.match(source, /\[managedPortal, setupLoadAttempt\]/)
  assert.match(source, /setSetupLoadAttempt\(attempt => attempt \+ 1\)/)
  assert.match(source, /Workspace unavailable/)
})

test('one source policy declares exactly three active acquisition doors', () => {
  const before = JSON.stringify(manifest)
  assert.deepEqual(activeProductContracts(manifest).map(p => p.id), ['shop', 'ecommerce', 'website'])
  assert.deepEqual(activeSetupProductContracts.map(p => p.id), ['commerce', 'ecommerce', 'website'])
  assert.equal(JSON.stringify(manifest), before)
  assert.deepEqual(Object.keys(productContracts), ['commerce', 'production', 'website', 'ecommerce'])
})

test('missing, overlapping, unknown or destructive visibility fails closed', () => {
  for (const mutate of [
    m => { delete m.productVisibility },
    m => { m.productVisibility.activeProductIds.push('plant') },
    m => { m.productVisibility.activeProductIds.push('unknown') },
    m => { m.productVisibility.activeProductIds.pop() },
    m => { m.productVisibility.activeProductIds.push('shop') },
    m => { m.productVisibility.deleteRetainedData = true },
    m => { m.productVisibility.retainedWorkspaceAccess = false },
    m => { m.customerProducts[1].runtimeId = 'commerce' },
  ]) {
    const altered = structuredClone(manifest); mutate(altered)
    assert.throws(() => activeProductContracts(altered), /product_visibility_contract_invalid/)
  }
})

test('saved Plant setup survives visibility projection byte-for-byte', () => {
  const values = new Map(), storage = {getItem:key=>values.get(key)??null,setItem:(key,value)=>values.set(key,value)}
  const saved = {...seedSetupForProduct('production'), workspace:'Retained fixture plant',owner:'Fixture owner',startedAt:'2026-09-15T00:00:00.000Z'}
  assert.equal(rememberProductSetup(storage, saved), true)
  const before = [...values]
  activeProductContracts(manifest)
  assert.equal(readProductSetup(storage, 'production').workspace, saved.workspace)
  assert.equal(setupProductFromQuery('plant'), 'production')
  assert.deepEqual([...values], before)
  assert.ok(productContracts.production.templates.length > 0)
})

test('generated public home distinguishes SuperMega from Shop and keeps other product routes internal', async () => {
  const home = main(await html('index.html')), contact = main(await html('contact/index.html'))
  assert.match(home, /Business software for Myanmar\./)
  assert.match(home, /<h2>SuperMega POS<\/h2>/)
  assert.match(home, /Shop is an illustrative counter preview\. Café and Service templates are in development\./)
  assert.doesNotMatch(home, /Shop is a SuperMega product/)
  assert.match(home, /Pilot access is not open\./)
  assert.match(home, /href="\/shop\/">Explore Shop<\/a>/)
  assert.match(home, /class="home-product-entry journey-panel"[^>]*id="home-shop-entry"/)
  assert.doesNotMatch(home, /class="home-contact-link"|href="\/contact\/"/)
  assert.doesNotMatch(home, /id="(?:website|ecommerce|plant)"|href="\/(?:website|ecommerce|plant)\//)
  const contactMy = main(await html('my/contact/index.html'))
  assert.match(contact, /This website isn’t taking pilot applications or support requests\./)
  assert.match(contact, /href="mailto:swanhtet@supermega\.dev">Open email draft<\/a>/)
  assert.match(contact, /Nothing is sent until you press Send in your email app\./)
  assert.match(contact, /href="\/privacy\/">Privacy notice<\/a>/)
  assert.match(contactMy, /ဤဝဘ်ဆိုက်မှ စမ်းသပ်အသုံးပြုခွင့် လျှောက်ထားမှုများ သို့မဟုတ် အကူအညီတောင်းဆိုမှုများကို လက်မခံသေးပါ။/)
  assert.match(contactMy, /href="mailto:swanhtet@supermega\.dev">အီးမေးလ်မူကြမ်းဖွင့်ရန်<\/a>/)
  assert.match(contactMy, /သင့်အီးမေးလ်အက်ပ်တွင် “ပို့ရန်” ကိုနှိပ်မှသာ စာပို့မည်။/)
  assert.match(contactMy, /href="\/my\/privacy\/">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်<\/a>/)
  assert.doesNotMatch(contact + contactMy, /<form\b|<button\b[^>]*type="submit|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|fetch\(/i)
  assert.deepEqual(manifest.publicDiscoverableProductIds, ['shop'])
  const shop = main(await html('shop/index.html'))
  assert.match(shop, /SuperMega POS \/ Shop/)
  assert.match(shop, /class="platform-image shop-checkout-visual"/)
  assert.match(shop, /shop-checkout-820-en\.png/)
  assert.match(shop, /Shop sample screen — sample data only\. No real sale or payment occurs on this page\./)
  assert.match(shop, /Shop is in development\. Pilot access is not open\./)
  for (const id of ['website', 'ecommerce']) {
    const page = await html(`${id}/index.html`)
    assert.match(page, /name="robots" content="noindex,nofollow"/)
    assert.match(page, /Internal review route/)
    assert.match(page, /not a current product offer/)
    assert.doesNotMatch(page, /<meta property="product:|"@type":"Product"/)
    assert.doesNotMatch(home, new RegExp(`href="/${id}/`))
  }
})

test('Plant public route becomes compatibility-only, not sales or new setup', async () => {
  const page = await html('plant/index.html'), content = main(page)
  assert.match(page, /name="robots" content="noindex,nofollow"/)
  assert.match(content, /not offered for new setup/)
  assert.match(content, /Existing workspace records are preserved/)
  assert.match(content, /href="\/shop\/">View Shop/)
  assert.doesNotMatch(content, /Open retained workspace|href="[^\"]*\/plant\//)
  assert.doesNotMatch(content, /first-job-templates|Start free sample|Request assisted setup|product=plant|\?template=|\?pack=/)
  assert.doesNotMatch(await html('sitemap.xml'), /<loc>https:\/\/supermega.dev\/plant\/<\/loc>/)
  const config = JSON.parse(await readFile(resolve(root,'.vercel/output/config.json'),'utf8'))
  const destinations = config.routes.filter(route => route.status === 308).map(route => route.headers?.Location)
  assert.ok(destinations.includes('/shop/'))
  assert.ok(destinations.includes('/'))
  assert.ok(destinations.includes('/privacy/'))
  assert.ok(destinations.includes('/plant/'))
  assert.ok(destinations.includes('/website/'))
  assert.ok(destinations.includes('/ecommerce/'))
  assert.ok(!destinations.some(destination => typeof destination === 'string' && destination.includes('#')))
  const redirectTo = path => config.routes.find(route => route.status === 308 && new RegExp(route.src).test(path))?.headers?.Location
  for (const [path, destination] of [
    ['/solutions/', '/'], ['/offers/', '/'], ['/templates/example/', '/'], ['/work/example/', '/'],
    ['/products/', '/'], ['/trust/', '/privacy/'], ['/products/shop/', '/shop/'],
    ['/products/factory/', '/plant/'], ['/products/website/', '/website/'],
    ['/products/ecommerce/', '/ecommerce/'], ['/ai-agent-solutions/', '/'],
  ]) assert.equal(redirectTo(path), destination, `${path} redirect`)
})
