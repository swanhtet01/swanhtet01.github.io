import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { resolve } from 'node:path'
import { test } from 'node:test'

const root = resolve(import.meta.dirname, '..')
const read = (path) => readFile(resolve(root, path), 'utf8')

const [coreApp, onboarding, productSetup, settings] = await Promise.all([
  read('showroom/src/core/CoreApp.tsx'),
  read('showroom/src/core/ProductOnboardingPage.tsx'),
  read('showroom/src/core/product-setup.ts'),
  read('showroom/src/core/SettingsPage.tsx'),
])

test('closed public Contact copy is source-bound and bilingual on both app journeys', () => {
  assert.match(productSetup, /en: 'This website isn’t taking pilot applications or support requests\.'/)
  assert.match(productSetup, /my: 'ဤဝဘ်ဆိုက်မှ စမ်းသပ်အသုံးပြုခွင့် လျှောက်ထားမှုများ သို့မဟုတ် အကူအညီတောင်းဆိုမှုများကို လက်မခံသေးပါ။'/)
  for (const source of [onboarding, settings]) {
    assert.match(source, /publicContactClosedCopy\.en/)
    assert.match(source, /<span lang="my">\{publicContactClosedCopy\.my\}<\/span>/)
  }
})

test('reachable onboarding and settings actions do not hand off to closed Contact', () => {
  for (const source of [onboarding, settings]) {
    assert.doesNotMatch(source, /managedTrialRequestUrl\(/)
    assert.doesNotMatch(source, /href=["'{][^\n>]*\/?contact\//)
  }
  assert.doesNotMatch(onboarding, /Ask SuperMega to set up/)
  assert.doesNotMatch(settings, />Request managed (?:AI|pilot|trial)<\/a>/)
  assert.doesNotMatch(settings, />Talk to us about this\.<\/a>/)
})

test('self-service remains the ready-state action while historical builders stay inert', () => {
  assert.match(onboarding, /className="core-button primary" disabled=\{!workflowReady \|\| workspaceBusy \|\| accountCheckPending\} type="submit"/)
  const readyLinks = settings.match(/managedTrialProofReady \? <Link className="core-button primary" to=\{setupProductPreviewPath\(setup\.product\)\}>Open \{productDisplayName\(setup\.product\)\}<\/Link>/g) || []
  assert.equal(readyLinks.length, 2)
  assert.match(productSetup, /return `https:\/\/supermega\.dev\/contact\/\?\$\{query\.toString\(\)\}`/)
  assert.match(coreApp, /return `https:\/\/supermega\.dev\/contact\/\?\$\{query\.toString\(\)\}\$\{handoff \? `#\$\{handoff\}` : ''\}`/)
})
