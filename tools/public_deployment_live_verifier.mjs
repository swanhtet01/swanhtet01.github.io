import { execFileSync } from 'node:child_process'
import { readFile } from 'node:fs/promises'
import { dirname, resolve } from 'node:path'
import { previewProfile, validatePreviewContact, validatePreviewLinks, validatePreviewLocaleContent, validatePreviewDeployment, validateProductionCandidateDeployment } from './public_preview_profile.mjs'
import { validateShopBusinessTemplates } from '../showroom/src/products/shop/business-templates.ts'

export async function verifyPublicDeployment({ kind }) {
if (!['preview', 'production-candidate'].includes(kind)) throw new Error('public_candidate_kind_required')
const manifest = JSON.parse(await readFile(new URL('../site-manifest.json', import.meta.url), 'utf8'))
const baseUrl = String(process.env.PUBLIC_BASE_URL || '').replace(/\/$/, '')
const expectedCommit = String(process.env.EXPECTED_RELEASE_COMMIT || '').toLowerCase()
const configuredProfile = kind === 'preview' ? process.env.PUBLIC_PREVIEW_PROFILE || 'production-contract' : 'production-contract'
if (kind === 'production-candidate' && process.env.PUBLIC_PREVIEW_PROFILE !== undefined) throw new Error('production_candidate_profile_override_forbidden')
const policy = previewProfile({ profile: configuredProfile,
  expectedCommit, appBinding: process.env.SUPERMEGA_PREVIEW_APP_BINDING })
const publicOnlyPreview = policy.profile === 'public-only-preview'
const publicProjectId = 'prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR'
const publicTeamId = 'team_wI4l7ZgSxcEztQPSlCCYVeJ5'
const configuredPublicProjectId = String(process.env.PUBLIC_PREVIEW_PROJECT_ID || process.env.PUBLIC_VERCEL_PROJECT_ID || '')
const configuredDeploymentId = String(process.env.PUBLIC_PREVIEW_DEPLOYMENT_ID || '')
const configuredDeploymentIdValid = /^dpl_[A-Za-z0-9]{8,80}$/.test(configuredDeploymentId)
const vercelToken = String(process.env.VERCEL_TOKEN || '').trim()
const cliEnv = vercelToken ? { ...process.env, VERCEL_TOKEN: vercelToken } : process.env
const maxAttempts = 6
const linkOptions = { publicOrigin: baseUrl, shopTemplateIds: validateShopBusinessTemplates().map(item => item.id) }
const retryWaitBuffer = new Int32Array(new SharedArrayBuffer(4))

if (!baseUrl.startsWith('https://')) throw new Error('public_preview_url_required')
if (!/^https:\/\/supermega-public-[a-z0-9]{9}-swanhtet01s-projects\.vercel\.app$/.test(baseUrl)
  || configuredPublicProjectId !== publicProjectId
  || process.env.VERCEL_ORG_ID !== publicTeamId
  || (kind === 'preview' ? !configuredDeploymentIdValid : configuredDeploymentId && !configuredDeploymentIdValid)) throw new Error('public_preview_identity_required')

function describeFailure(error) {
  const status = Number.isInteger(error?.status) ? error.status : 'unknown'
  let stderr = String(error?.stderr || '').trim()
  if (vercelToken) stderr = stderr.replaceAll(vercelToken, '[redacted]')
  stderr = stderr.replace(/([?&](?:token|secret|key)=)[^&\s]+/gi, '$1[redacted]')
  const lastLine = stderr.split(/\r?\n/).map((line) => line.trim()).filter(Boolean).at(-1)
  return `exit=${status}${lastLine ? ` message=${lastLine.slice(0, 240)}` : ''}`
}

function get(path, expectedStatus = 200) {
  const statusMarker = '\n__SUPERMEGA_HTTP_STATUS__:'
  const npxArgs = ['--yes', 'vercel@56.1.0', 'curl', path, '--deployment', baseUrl, '--', '--write-out', `${statusMarker}%{http_code}`]
  const executable = process.platform === 'win32' ? process.execPath : 'npx'
  const executableArgs = process.platform === 'win32'
    ? [resolve(dirname(process.execPath), 'node_modules', 'npm', 'bin', 'npx-cli.js'), ...npxArgs]
    : npxArgs
  let lastFailure = 'unknown'
  let output = null
  for (let attempt = 1; attempt <= maxAttempts; attempt += 1) {
    try {
      output = execFileSync(executable, executableArgs, {
        encoding: 'utf8',
        env: cliEnv,
        maxBuffer: 8 * 1024 * 1024, timeout: 15000, killSignal: 'SIGKILL',
        stdio: ['ignore', 'pipe', 'pipe'],
      })
      break
    } catch (error) {
      lastFailure = describeFailure(error)
      if (attempt < maxAttempts) {
        console.error(`protected_preview_retry:${path}:attempt=${attempt}:${lastFailure}`)
        Atomics.wait(retryWaitBuffer, 0, 0, attempt * 2000)
      }
    }
  }
  if (output === null) throw new Error(`protected_preview_request_failed:${path}:attempts=${maxAttempts}:${lastFailure}`)
  const markerIndex = output.lastIndexOf(statusMarker)
  const rawStatus = markerIndex < 0 ? '' : output.slice(markerIndex + statusMarker.length).trim()
  if (!/^\d{3}$/.test(rawStatus)) throw new Error(`protected_preview_http_status_missing:${path}`)
  const status = Number(rawStatus)
  if (status !== expectedStatus) throw new Error(`protected_preview_http_status_wrong:${path}:expected=${expectedStatus}:actual=${status}`)
  return output.slice(0, markerIndex)
}

function validateEmailOnlyContactJourney(pages) {
  const contactContracts = [
    ['/contact/', [
      'Ask a question about Shop or SuperMega.',
      'Write a short question about Shop or SuperMega.',
      'href="mailto:swanhtet@supermega.dev">Email us</a>',
      '<p class="contact-fallback">swanhtet@supermega.dev</p>',
      'Please do not send payment details or customer records.',
      'Shop pilot access is not open yet.',
      'href="/privacy/">Privacy notice</a>',
    ]],
    ['/my/contact/', [
      'Shop သို့မဟုတ် SuperMega အကြောင်း မေးမြန်းနိုင်ပါသည်။',
      'Shop သို့မဟုတ် SuperMega အကြောင်း မေးလိုသည်ကို အတိုချုံး ရေးပါ။',
      'href="mailto:swanhtet@supermega.dev">အီးမေးလ်ပို့ရန်</a>',
      '<p class="contact-fallback">swanhtet@supermega.dev</p>',
      'ငွေပေးချေမှုအချက်အလက် သို့မဟုတ် ဖောက်သည်မှတ်တမ်းများ မပို့ပါနှင့်။',
      'Shop စမ်းသပ်အသုံးပြုခွင့် မဖွင့်သေးပါ။',
      'href="/my/privacy/">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်</a>',
    ]],
  ]
  for (const [route, required] of contactContracts) {
    const html = pages.get(route) || ''
    for (const token of required) {
      if (!html.includes(token)) throw new Error(`preview_contact_email_contract_missing:${route}:${token}`)
    }
    if (/<form\b|<button\b[^>]*type=["']submit|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|\bfetch\s*\(/i.test(html)) {
      throw new Error(`preview_contact_onsite_submission_present:${route}`)
    }
    if (/business workflow|workflow you want to improve|Tell us a little about your business|which company workflow should run better|သင့်လုပ်ငန်းစဉ်|သင့်လုပ်ငန်းနှင့် လိုအပ်ချက်/.test(html)) {
      throw new Error(`preview_contact_broad_scope_present:${route}`)
    }
  }

  for (const [route, required] of [
    ['/privacy/', [
      'This site is configured to use Vercel Web Analytics and Speed Insights on the production domains for page visits and site performance.',
      'If these tools run, Vercel may add the time of a visit, referrer, approximate location, browser, operating system and device information to its reports.',
      'the message is sent only after you press Send.',
      'Sending uses your email app and email providers, and the message may reach the SuperMega company mailbox.',
      'Copies may remain with your provider, in that mailbox, and in replies or internal forwards.',
      'do not send payment details or customer records.',
      'SuperMega does not promise deletion or a retention period.',
      'href="mailto:swanhtet@supermega.dev">Open privacy email draft</a>',
    ]],
    ['/my/privacy/', [
      'Vercel Web Analytics နှင့် Speed Insights အသုံးပြုနိုင်အောင် စီစဉ်ထားပါသည်။',
      'သင် “ပို့ရန်” ကိုနှိပ်ပြီးမှသာ မက်ဆေ့ချ်ကို ပို့ပါမည်။',
      'မက်ဆေ့ချ်သည် SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ ရောက်ရှိနိုင်ပါသည်။',
      'မိတ္တူများသည် သင့်အီးမေးလ်ဝန်ဆောင်မှုပေးသူထံ၊ ထိုစာတိုက်ပုံးနှင့် ကုမ္ပဏီဘက်မှ ပြန်ကြားစာများ သို့မဟုတ် ကုမ္ပဏီအတွင်း ပြန်လည်ပို့စာများတွင် ကျန်ရှိနိုင်ပါသည်။',
      'ငွေပေးချေမှုအချက်အလက် သို့မဟုတ် ဖောက်သည်မှတ်တမ်းများ မပို့ပါနှင့်။',
      'ဖျက်ခြင်း သို့မဟုတ် သိမ်းဆည်းထားမည့်ကာလတစ်ခုနှင့်ပတ်သက်၍ SuperMega က ကတိမပေးပါ။',
      'href="mailto:swanhtet@supermega.dev">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အီးမေးလ်မူကြမ်းဖွင့်ရန်</a>',
    ]],
  ]) {
    const html = pages.get(route) || ''
    for (const token of required) {
      if (!html.includes(token)) throw new Error(`preview_privacy_email_contract_missing:${route}:${token}`)
    }
    if (/<a class="button primary" href="\/(?:my\/)?contact\/">/.test(html)) {
      throw new Error(`preview_privacy_shop_contact_route_present:${route}`)
    }
  }
  const privacyHtml = `${pages.get('/privacy/') || ''}\n${pages.get('/my/privacy/') || ''}`
  if (/How the public site measures visits|အများပြည်သူသုံး ဝဘ်ဆိုက်က လာရောက်ကြည့်ရှုမှုများကို တိုင်းတာပုံ|The public site uses Vercel Web Analytics|handle delivery to the SuperMega company mailbox|SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ ပို့ဆောင်ပါသည်။|seven English page paths|Core Web Vitals|Source code or a reachable script|No response time is promised|အင်္ဂလိပ်စာမျက်နှာလမ်းကြောင်း ခုနစ်ခု|ပြန်ကြားမည့်အချိန်ကို ကတိမပေးပါ။|telemetry/.test(privacyHtml)) {
    throw new Error('preview_privacy_unverified_or_editorial_claim_present')
  }
  if (/\b[0-9]+\s*(?:minutes?|hours?|days?|weeks?|months?|years?)\b|[0-9၀-၉]+\s*(?:မိနစ်|နာရီ|ရက်|ပတ်|လ|နှစ်)/i.test(privacyHtml)) {
    throw new Error('preview_privacy_retention_duration_present')
  }
  if (/\b(?:messages?|copies?)\s+(?:will|are)\s+(?:be\s+)?(?:redacted|deleted)\b|(?:ဖုံးကွယ်|ဖျက်).{0,24}(?:ပေးမည်|ပြုမည်)/i.test(privacyHtml)) {
    throw new Error('preview_privacy_deletion_promise_present')
  }
  return { contact: 'email_only', locales: ['en', 'my'] }
}

function exactNotFoundJson(raw, path) {
  let body
  try {
    body = JSON.parse(raw)
  } catch {
    throw new Error(`preview_contact_api_body_wrong:${path}`)
  }
  if (body === null || body.status !== 'not_found' || Object.keys(body).length !== 1) {
    throw new Error(`preview_contact_api_body_wrong:${path}`)
  }
  return body
}

const pairedRoutes = manifest.publicLocaleRoutes.filter(pair => !pair.noindex)
const routeList = [...new Set([
  ...(publicOnlyPreview ? pairedRoutes.flatMap(pair => [pair.englishRoute, pair.myanmarRoute]) : manifest.pages.map(page => page.route)),
  ...pairedRoutes.flatMap(pair => [pair.englishRoute, pair.myanmarRoute]),
])]
const verifiedPages = new Map()
for (const route of routeList) {
  const html = get(route)
  verifiedPages.set(route, html)
  validatePreviewLinks(html, policy, manifest.customerProducts, linkOptions)
  for (const token of [
    `meta name="supermega-brand-version" content="${manifest.brand.version}"`,
    `meta name="supermega-context-version" content="${manifest.contextVersion}"`,
    route.startsWith('/my/') ? 'aria-label="SuperMega ပင်မစာမျက်နှာ"' : 'aria-label="SuperMega home"',
  ]) {
    if (!html.includes(token)) throw new Error(`preview_shared_contract_missing:${route}:${token}`)
  }
  for (const retired of manifest.retiredPublicNames) {
    if (html.toLowerCase().includes(retired.toLowerCase())) throw new Error(`retired_context_preview:${route}:${retired}`)
  }
}
for (const pair of pairedRoutes) {
  validatePreviewLocaleContent(verifiedPages.get(pair.englishRoute), verifiedPages.get(pair.myanmarRoute), pair.myanmarRoute)
}
for (const [route, headline] of [
  ['/shop/', 'A Shop counter preview.'],
  ['/my/shop/', 'Shop ကောင်တာ နမူနာမြင်ကွင်း'],
]) {
  if (!verifiedPages.get(route)?.includes(`<h1>${headline}</h1>`)) throw new Error(`preview_shop_headline_unverified:${route}`)
}
const contactJourney = validateEmailOnlyContactJourney(verifiedPages)

const homepage = get('/')
const navigation = validatePreviewLinks(homepage, policy, manifest.customerProducts, linkOptions)

const release = JSON.parse(get(manifest.release.releaseEndpoint))
if (release.service !== 'supermega-public-site') throw new Error('preview_service_wrong')
if (release.brandVersion !== manifest.brand.version) throw new Error('preview_brand_version_wrong')
if (release.contextVersion !== manifest.contextVersion) throw new Error('preview_context_version_wrong')
if (release.catalogVersion !== manifest.catalogVersion) throw new Error('preview_catalog_version_wrong')
if (expectedCommit && release.commit !== expectedCommit) throw new Error(`preview_commit_wrong:${release.commit}`)

const contact = exactNotFoundJson(get('/api/contact-submissions/status', 404), '/api/contact-submissions/status')
exactNotFoundJson(get('/api/contact-submissions', 404), '/api/contact-submissions')
let legacyContactPostureRejected = false
try {
  validatePreviewContact(contact, policy)
} catch (error) {
  if (error?.message !== 'public_preview_contact_posture_wrong') throw error
  legacyContactPostureRejected = true
}
if (!legacyContactPostureRejected) throw new Error('preview_active_contact_policy_reappeared')

const projectArgs = ['--yes', 'vercel@56.1.0', 'api', `/v9/projects/${publicProjectId}?teamId=${publicTeamId}`, '--raw']
const projectExecutable = process.platform === 'win32' ? process.execPath : 'npx'
const projectExecutableArgs = process.platform === 'win32'
  ? [resolve(dirname(process.execPath), 'node_modules', 'npm', 'bin', 'npx-cli.js'), ...projectArgs]
  : projectArgs
let project
try {
  project = JSON.parse(execFileSync(projectExecutable, projectExecutableArgs, {
    encoding: 'utf8', env: cliEnv, maxBuffer: 8 * 1024 * 1024, timeout: 15000, killSignal: 'SIGKILL', stdio: ['ignore', 'pipe', 'pipe'],
  }))
} catch (error) {
  throw new Error(`protected_preview_project_inspect_failed:${describeFailure(error)}`)
}
if (project.id !== publicProjectId || project.name !== 'supermega-public'
  || project.gitProviderOptions?.createDeployments !== 'disabled') throw new Error('public_preview_project_binding_mismatch')
if (project.ssoProtection?.deploymentType !== 'all_except_custom_domains'
  || !Object.values(project.protectionBypass || {}).some(entry => entry?.scope === 'automation-bypass')) {
  throw new Error('public_preview_protection_wrong')
}

const inspectArgs = ['--yes', 'vercel@56.1.0', 'inspect', baseUrl, '--format=json']
const inspectExecutable = process.platform === 'win32' ? process.execPath : 'npx'
const inspectExecutableArgs = process.platform === 'win32'
  ? [resolve(dirname(process.execPath), 'node_modules', 'npm', 'bin', 'npx-cli.js'), ...inspectArgs]
  : inspectArgs
let deploymentOutput
try {
  deploymentOutput = execFileSync(inspectExecutable, inspectExecutableArgs, {
    encoding: 'utf8',
    env: cliEnv,
    maxBuffer: 8 * 1024 * 1024, timeout: 15000, killSignal: 'SIGKILL',
    stdio: ['ignore', 'pipe', 'pipe'],
  })
} catch (error) {
  throw new Error(`protected_preview_inspect_failed:${describeFailure(error)}`)
}
const deployment = JSON.parse(deploymentOutput)
if (!/^dpl_[A-Za-z0-9]{8,80}$/.test(deployment?.id || '')
  || (configuredDeploymentId && deployment.id !== configuredDeploymentId)) throw new Error('public_preview_provider_binding_mismatch')
const expectedDeployment = { origin: baseUrl, projectId: publicProjectId,
  deploymentId: configuredDeploymentId || deployment.id, commit: expectedCommit }
if (kind === 'preview') validatePreviewDeployment(deployment, expectedDeployment)
else validateProductionCandidateDeployment(deployment, expectedDeployment)
if (policy.app) {
  const appArgs = [...inspectExecutableArgs]
  appArgs[appArgs.indexOf(baseUrl)] = policy.app.origin
  let appDeployment
  try {
    appDeployment = JSON.parse(execFileSync(inspectExecutable, appArgs, {
      encoding: 'utf8', env: cliEnv, maxBuffer: 8 * 1024 * 1024, timeout: 15000, killSignal: 'SIGKILL', stdio: ['ignore', 'pipe', 'pipe'],
    }))
  } catch (error) { throw new Error(`protected_preview_app_inspect_failed:${describeFailure(error)}`) }
  validatePreviewDeployment(appDeployment, policy.app)
}
const deploymentFunctions = (deployment.builds || [])
  .flatMap((build) => build.output || [])
  .filter((output) => output.type === 'lambda')
  .map((output) => output.path)
  .sort()
const expectedFunctions = ['api/health.js', 'api/not-found.js']
if (JSON.stringify(deploymentFunctions) !== JSON.stringify(expectedFunctions)) throw new Error(`deployment_function_surface_wrong:${deploymentFunctions.join(',')}`)

return { ok: true, contract: kind === 'preview' ? 'supermega_public_preview.v3' : 'supermega_public_production_candidate.v1',
  kind, profile: policy.profile, baseUrl,
  pages: routeList, release, contact: contactJourney.contact, contactLocales: contactJourney.locales,
  contactApis: 'not_found', contactApiHttpStatus: 404, protectedDeployment: true,
  protectedPreview: kind === 'preview', navigation, deploymentFunctions,
  deploymentId: deployment.id,
  browserTransitionProven: false, environmentIsolationProven: false, hostedCustomerAcceptanceProven: false }
}
