import assert from 'node:assert/strict'
import { test } from 'node:test'
import { readFileSync } from 'node:fs'
import { bindPreviewNavigation } from './public_preview_navigation.mjs'
import { previewProfile, validatePreviewContact, validatePreviewLinks, validatePreviewDeployment } from './public_preview_profile.mjs'
const commit = 'a'.repeat(40)
const app = { origin: 'https://megaos-123456789-swanhtet01s-projects.vercel.app',
  projectId: 'prj_1GAMPH8qlSAXno5BhO1wkYx1jkGG', deploymentId: 'dpl_12345678', commit }
const policy = previewProfile({ profile: 'isolated-pair', expectedCommit: commit, appBinding: JSON.stringify(app) })
const products = ['shop', 'website', 'ecommerce', 'plant'].map(id => ({ id }))
const html = '<a href="/shop/">Shop</a><a href="/contact/">Contact</a><a href="/privacy/">Privacy</a>'
test('requires explicit profile, exact SHA and app binding', () => {
  for (const input of [{}, { profile: 'isolated-pair', expectedCommit: commit },
    { profile: 'isolated-pair', expectedCommit: 'main' }, { profile: 'unknown', expectedCommit: commit }]) assert.throws(() => previewProfile(input))
  assert.throws(() => previewProfile({ profile: 'isolated-pair', expectedCommit: commit, appBinding: JSON.stringify({ ...app, commit: 'b'.repeat(40) }) }))
})
test('paired public pages keep unavailable account access closed', () => {
  assert.equal(validatePreviewLinks(html, policy, products).activeProducts.length, 3)
  for (const wrong of [html + `<a href="${app.origin}/login">Login</a>`, html + `<a href="${app.origin}/shop/">Shop</a>`,
    html + '<a href="/plant/">Plant</a>', html + '<a href="/settings/?product=production">Setup</a>',
    html + '<a href="https://other.vercel.app/shop/">Other</a>']) assert.throws(() => validatePreviewLinks(wrong, policy, products))
})
test('isolated contact cannot accept while production contract still requires acceptance', () => {
  const contact = { service: 'supermega-contact', status: 'attention', accepting: false,
    controls: { idempotency: 'required', edge_rate_limit: 'required' } }
  validatePreviewContact(contact, policy)
  const production = previewProfile({ profile: 'production-contract', expectedCommit: commit })
  assert.throws(() => validatePreviewContact(contact, production))
  const accepting = { ...contact, status: 'ready', accepting: true }
  validatePreviewContact(accepting, production)
  assert.throws(() => validatePreviewContact(accepting, policy))
})
test('provider readback must bind exact immutable app identity', () => {
  const deployed = { id: app.deploymentId, projectId: app.projectId, url: app.origin.slice(8), readyState: 'READY', target: null, meta: { githubCommitSha: commit } }
  validatePreviewDeployment(deployed, app)
  for (const bad of [{ ...deployed, target: 'production' }, { ...deployed, projectId: 'other' },
    { ...deployed, url: 'megaos.vercel.app' }, { ...deployed, meta: {} }, { ...deployed, id: 'other' },
    { ...deployed, target: undefined }, { ...deployed, target: {} }, { ...deployed, target: 'custom' }]) {
    assert.throws(() => validatePreviewDeployment(bad, app), /binding_mismatch/)
  }
})
test('rejects extra escape links even when all good actions remain', () => {
  for (const href of ['https://evil.example/shop/', 'https://supermega.dev/shop/', '//app.supermega.dev/shop/',
    `${app.origin.replace('https://', 'https://user@')}/shop/?tab=today`, `${app.origin}/shop/?tab=wrong`,
    'javascript:alert(1)', '&#47;&#47;app.supermega.dev/shop/', '/%70lant/', '/settings/?product=plant']) {
    assert.throws(() => validatePreviewLinks(html + `<A HREF='${href}'>Open</A>`, policy, products,
      { publicOrigin: 'https://public-preview.example' }), undefined, href)
  }
})
test('all-page mode permits informational tombstone but not a retired tool action', () => {
  const options = { publicOrigin: 'https://public-preview.example' }
  validatePreviewLinks('<h1>Plant retained records</h1><a href="/shop/">View Shop</a>', policy, products, options)
  assert.throws(() => validatePreviewLinks(`<a href="${app.origin}/plant/">Open retained workspace</a>`, policy, products, options))
  validatePreviewLinks('<a href="mailto:swanhtet@supermega.dev">Contact</a>', policy, products, options)
})


test('public site rejects product pickers, setup routes and app access links', () => {
  for (const suffix of ['/?choose=1', '/shop/?tab=today', '/settings/?product=website', '/login?product=shop', '/login']) {
    assert.throws(() => validatePreviewLinks(html + `<a href="${app.origin}${suffix}">Open</a>`, policy, products))
  }
  assert.doesNotThrow(() => validatePreviewLinks('<h1>Products</h1>', policy, products))
})

test('current generated pages keep app login private while retaining paired identity', () => {
  for (const path of ['index.html', 'shop/index.html', 'website/index.html', 'ecommerce/index.html', 'contact/index.html', 'privacy/index.html']) {
    const source = readFileSync(new URL(`../.vercel/output/static/${path}`, import.meta.url), 'utf8')
    const bound = bindPreviewNavigation(source, app)
    assert.equal(validatePreviewLinks(bound, policy, products, { publicOrigin: 'https://public-preview.example' }).pairedOrigin, app.origin)
    assert.doesNotMatch(bound, /href="https:\/\/app\.supermega\.dev\//)
    assert.ok(!bound.includes('href="https://app.supermega.dev/'))
  }
})

test('public-only preview binds a public commit without requiring an app preview', () => {
  const publicPolicy = previewProfile({ profile: 'public-only-preview', expectedCommit: commit })
  assert.equal(publicPolicy.app, null)
  assert.throws(() => previewProfile({ profile: 'public-only-preview', expectedCommit: commit, appBinding: '{}' }), /binding_unexpected/)
  assert.throws(() => previewProfile({ profile: 'public-only-preview', expectedCommit: 'main' }), /commit_required/)
  const contact = { service: 'supermega-contact', status: 'attention', accepting: false,
    controls: { idempotency: 'required', edge_rate_limit: 'required' } }
  validatePreviewContact(contact, publicPolicy)
  assert.throws(() => validatePreviewContact({ ...contact, status: 'ready', accepting: true }, publicPolicy), /posture_wrong/)
})

test('public-only preview checks localized public links and rejects internal routes', () => {
  const publicPolicy = previewProfile({ profile: 'public-only-preview', expectedCommit: commit })
  const localized = '<a href="/my/">မြန်မာ</a><a href="/my/shop/">Shop</a><a href="/my/contact/">Contact</a><a href="/my/privacy/">Privacy</a>'
  assert.deepEqual(validatePreviewLinks(localized, publicPolicy, products).activeProducts, ['shop'])
  for (const href of ['/website/', '/ecommerce/', '/plant/', 'https://app.supermega.dev/login']) {
    assert.throws(() => validatePreviewLinks(localized + `<a href="${href}">Internal</a>`, publicPolicy, products), undefined, href)
  }
})

test('public-only preview provider identity must match exact project deployment and commit', () => {
  const deployment = { id: 'dpl_12345678', projectId: 'prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR',
    url: 'supermega-public-123456789-swanhtet01s-projects.vercel.app', readyState: 'READY', target: null,
    meta: { githubCommitSha: commit } }
  const expected = { origin: `https://${deployment.url}`, projectId: deployment.projectId,
    deploymentId: deployment.id, commit }
  validatePreviewDeployment(deployment, expected)
  for (const bad of [
    { ...deployment, id: 'dpl_other1234' }, { ...deployment, projectId: 'prj_other' },
    { ...deployment, target: 'production' }, { ...deployment, meta: { githubCommitSha: 'b'.repeat(40) } },
    { ...deployment, readyState: 'BUILDING' },
  ]) assert.throws(() => validatePreviewDeployment(bad, expected), /binding_mismatch/)
})
