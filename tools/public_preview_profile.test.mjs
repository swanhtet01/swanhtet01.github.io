import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { test } from 'node:test'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { bindPreviewNavigation } from './public_preview_navigation.mjs'
import { previewProfile, validatePreviewContact, validatePreviewLinks, validatePreviewLocaleContent, validatePreviewDeployment, validateProductionCandidateDeployment } from './public_preview_profile.mjs'
import { validatePublicPreviewProjectLink } from './verify_public_preview_project_link.mjs'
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
    html + '<a href="https://other.vercel.app/shop/">Other</a>', html + '<a href="mailto:swanhtet@supermega.dev">Email</a>']) {
    assert.throws(() => validatePreviewLinks(wrong, policy, products))
  }
})
test('every preview profile requires the retired Contact API to remain exactly not found', () => {
  validatePreviewContact({ status: 'not_found' })
  for (const wrong of [null, {}, { status: 'ready', accepting: true }, { status: 'not_found', accepting: false }]) {
    assert.throws(() => validatePreviewContact(wrong), /posture_wrong/)
  }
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
  assert.throws(() => validatePreviewLinks('<a href="mailto:swanhtet@supermega.dev">Contact</a>', policy, products, options), /mailto_unavailable/)
})

test('only the fixed email draft is available on Contact and Privacy routes', () => {
  for (const route of ['/contact/', '/my/contact/', '/privacy/', '/my/privacy/']) {
    const options = { publicOrigin: 'https://public-preview.example', route }
    assert.doesNotThrow(() => validatePreviewLinks('<a href="mailto:swanhtet@supermega.dev">Email draft</a>', policy, products, options))
    for (const href of ['mailto:other@supermega.dev', 'mailto:swanhtet@supermega.dev?subject=Shop',
      'mailto:swanhtet@supermega.dev?body=Hello', 'mailto:swanhtet@supermega.dev#draft']) {
      assert.throws(() => validatePreviewLinks(`<a href="${href}">Email draft</a>`, policy, products, options), /mailto_unavailable/)
    }
  }
  assert.throws(() => validatePreviewLinks('<a href="mailto:swanhtet@supermega.dev">Email draft</a>', policy, products,
    { publicOrigin: 'https://public-preview.example', route: '/' }), /mailto_unavailable/)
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
    const route = path === 'index.html' ? '/' : `/${path.replace('index.html', '')}`
    assert.equal(validatePreviewLinks(bound, policy, products, { publicOrigin: 'https://public-preview.example', route }).pairedOrigin, app.origin)
    assert.doesNotMatch(bound, /href="https:\/\/app\.supermega\.dev\//)
    assert.ok(!bound.includes('href="https://app.supermega.dev/'))
  }
})

test('public-only preview binds a public commit without requiring an app preview', () => {
  const publicPolicy = previewProfile({ profile: 'public-only-preview', expectedCommit: commit })
  assert.equal(publicPolicy.app, null)
  assert.throws(() => previewProfile({ profile: 'public-only-preview', expectedCommit: commit, appBinding: '{}' }), /binding_unexpected/)
  assert.throws(() => previewProfile({ profile: 'public-only-preview', expectedCommit: 'main' }), /commit_required/)
  validatePreviewContact({ status: 'not_found' })
  assert.throws(() => validatePreviewContact({ status: 'ready', accepting: true }), /posture_wrong/)
})

test('public-only preview checks localized public links and rejects internal routes', () => {
  const publicPolicy = previewProfile({ profile: 'public-only-preview', expectedCommit: commit })
  const localized = '<a href="/my/">မြန်မာ</a><a href="/my/shop/">Shop</a><a href="/my/contact/">Contact</a><a href="/my/privacy/">Privacy</a>'
  assert.deepEqual(validatePreviewLinks(localized, publicPolicy, products).activeProducts, ['shop'])
  for (const href of ['/website/', '/ecommerce/', '/plant/', 'https://app.supermega.dev/login']) {
    assert.throws(() => validatePreviewLinks(localized + `<a href="${href}">Internal</a>`, publicPolicy, products), undefined, href)
  }
})

test('public-only preview requires distinct Burmese headings and meaningful Myanmar main copy', () => {
  const english = '<main><h1>Shop for local stores</h1><p>Shop is being developed for counter sales and stock checks.</p></main>'
  const myanmar = '<main><h1>ဆိုင်ကောင်တာအတွက် Shop</h1><p>ဆိုင်ကောင်တာအရောင်းနှင့် လက်ကျန်စာရင်းစစ်ဆေးရန် Shop ကို ဖွံ့ဖြိုးတည်ဆောက်နေပါသည်။</p></main>'
  assert.equal(validatePreviewLocaleContent(english, myanmar, '/my/shop/').route, '/my/shop/')
  assert.throws(() => validatePreviewLocaleContent(english, english, '/my/shop/'), /myanmar_heading_missing/)
  const headingOnly = myanmar.replace(/<p>[\s\S]*<\/p>/, '<p>Shop is being developed for counter sales and stock checks.</p>')
  assert.throws(() => validatePreviewLocaleContent(english, headingOnly, '/my/shop/'), /myanmar_body_matches_english/)
})

test('public-only live verifier compares each configured English and Myanmar page pair', () => {
  const source = readFileSync(new URL('./public_deployment_live_verifier.mjs', import.meta.url), 'utf8')
  assert.match(source, /const verifiedPages = new Map\(\)/)
  assert.match(source, /verifiedPages\.set\(route, html\)/)
  assert.match(source, /validatePreviewLocaleContent\(verifiedPages\.get\(pair\.englishRoute\), verifiedPages\.get\(pair\.myanmarRoute\), pair\.myanmarRoute\)/)
})

test('production candidate identity requires the exact isolated production target', () => {
  const deployment = { id: 'dpl_12345678', projectId: 'prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR',
    url: 'supermega-public-123456789-swanhtet01s-projects.vercel.app', readyState: 'READY', target: 'production',
    meta: { githubCommitSha: commit } }
  const expected = { origin: `https://${deployment.url}`, projectId: deployment.projectId,
    deploymentId: deployment.id, commit }
  validateProductionCandidateDeployment(deployment, expected)
  for (const bad of [
    { ...deployment, id: 'dpl_other1234' }, { ...deployment, projectId: 'prj_other' },
    { ...deployment, target: null }, { ...deployment, target: 'preview' }, { ...deployment, target: undefined },
    { ...deployment, meta: { githubCommitSha: 'b'.repeat(40) } }, { ...deployment, readyState: 'BUILDING' },
  ]) assert.throws(() => validateProductionCandidateDeployment(bad, expected), /binding_mismatch/)
})

test('Preview link receipt binds both CLI selectors to the canonical project and team', () => {
  const env = { VERCEL_PROJECT_ID: 'prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR',
    PUBLIC_PREVIEW_PROJECT_ID: 'prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR', VERCEL_ORG_ID: 'team_wI4l7ZgSxcEztQPSlCCYVeJ5' }
  const link = { projectId: env.VERCEL_PROJECT_ID, orgId: env.VERCEL_ORG_ID }
  assert.equal(validatePublicPreviewProjectLink(link, env).projectId, env.VERCEL_PROJECT_ID)
  for (const [badLink, badEnv] of [
    [{ ...link, projectId: 'prj_wrong' }, env], [{ ...link, orgId: 'team_wrong' }, env],
    [link, { ...env, VERCEL_PROJECT_ID: 'prj_wrong' }],
    [link, { ...env, PUBLIC_PREVIEW_PROJECT_ID: 'prj_wrong' }], [link, { ...env, VERCEL_ORG_ID: 'team_wrong' }],
  ]) assert.throws(() => validatePublicPreviewProjectLink(badLink, badEnv), /project_link_wrong/)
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

// Runs the real top-level Preview verifier against an offline Vercel CLI fixture.
// The preload replaces child_process before the verifier imports it, so these
// tests perform no provider, deployment, alias, credential, or customer writes.
const fixtureBaseUrl = 'https://supermega-public-123456789-swanhtet01s-projects.vercel.app'
const fixtureProjectId = 'prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR'
const fixtureTeamId = 'team_wI4l7ZgSxcEztQPSlCCYVeJ5'
const fixtureDeploymentId = 'dpl_12345678'
const fixturePreload = `
import fs from 'node:fs';
import path from 'node:path';
import { createRequire, syncBuiltinESMExports } from 'node:module';
const require=createRequire(process.cwd()+'/preview-fixture-preload.mjs');
const child=require('node:child_process');
const manifest=JSON.parse(fs.readFileSync('site-manifest.json','utf8'));
const release=JSON.parse(fs.readFileSync('.vercel/output/static/__release.json','utf8'));
const mutation=process.env.TEST_PREVIEW_MUTATION||'';
const candidateKind=process.env.TEST_CANDIDATE_KIND||'preview';
const base=process.env.PUBLIC_BASE_URL;
const deploymentId='${fixtureDeploymentId}';
const projectId=process.env.PUBLIC_VERCEL_PROJECT_ID;
const receipt=(body,status)=>String(body)+'\\n__SUPERMEGA_HTTP_STATUS__:'+status;
const expectArgs=(actual,expected,label)=>{
 if(JSON.stringify(actual)!==JSON.stringify(expected)) throw Error('offline_preview_fixture_'+label+'_args_wrong:'+JSON.stringify(actual));
};
function page(pathname){
 const entry=manifest.pages.find(item=>item.route===pathname);
 const locale=manifest.publicLocaleRoutes.find(item=>item.myanmarRoute===pathname&&!item.noindex);
 if(!entry&&!locale) throw Error('offline_preview_fixture_unknown_route:'+pathname);
 let html=fs.readFileSync('.vercel/output/static/'+(entry?entry.file:locale.myanmarFile),'utf8');
 if(mutation==='broken-locale'&&pathname==='/my/contact/') html=html.replace('href="/my/privacy/">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်</a>','href="/privacy/">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်</a>');
 if(mutation==='surprise-form'&&pathname==='/contact/') html+='<form><input name="email"><button type="submit">Send</button></form>';
 if(mutation==='surprise-mailto'&&pathname==='/contact/') html=html.replace('</main>','<a href="mailto:swanhtet@supermega.dev">Email us</a></main>');
 if(mutation==='surprise-mailto-single'&&pathname==='/contact/') html=html.replace('</main>',"<a href='mailto:swanhtet@supermega.dev'>Apply for pilot</a></main>");
 if(mutation==='surprise-mailto-single-privacy'&&pathname==='/my/privacy/') html=html.replace('</main>',"<a href='mailto:swanhtet@supermega.dev'>Apply for pilot</a></main>");
 if(mutation==='response-promise'&&pathname==='/contact/') html=html.replace('</main>','<p>We will respond promptly.</p></main>');
 if(mutation==='response-promise-my'&&pathname==='/my/privacy/') html=html.replace('</main>','<p>ပြန်ကြားချက်ကို တစ်ပတ်အတွင်း ရရှိနိုင်ပါသည်။</p></main>');
  if(mutation==='stale-shop-headline'&&pathname==='/shop/') html=html.replace('<h1>The counter, in one view.</h1>','<h1>Unverified Shop headline.</h1>');
  if(mutation==='stale-myanmar-shop-headline'&&pathname==='/my/shop/') html=html.replace('<h1>ကောင်တာအရောင်းကို တစ်မျက်နှာတည်းမှာ ကြည့်ပါ။</h1>','<h1>မစစ်ဆေးရသေးသော ခေါင်းစဉ်</h1>');
 return html;
}
child.execFileSync=(executable,args)=>{
 const onWindows=process.platform==='win32';
 const expectedExecutable=onWindows?process.execPath:'npx';
 const expectedCli=path.resolve(path.dirname(process.execPath),'node_modules','npm','bin','npx-cli.js');
 if(executable!==expectedExecutable||(onWindows&&args[0]!==expectedCli)) throw Error('offline_preview_fixture_cli_binding_wrong');
 const cliArgs=onWindows?args.slice(1):args;
 const command=cliArgs[2];
 if(command==='curl'){
  const pathname=cliArgs[3];
  expectArgs(cliArgs,['--yes','vercel@56.1.0','curl',pathname,'--deployment',base,'--','--write-out','\\n__SUPERMEGA_HTTP_STATUS__:%{http_code}'],'curl');
  if(pathname==='/__release.json') return receipt(JSON.stringify({...release,
   ...(mutation==='wrong-release'?{commit:'0'.repeat(40)}:{}),
   ...(mutation==='wrong-service'?{service:'wrong-service'}:{}),
   ...(mutation==='wrong-catalog'?{catalogVersion:'wrong-catalog'}:{}),
  }),200);
  if(pathname==='/api/contact-submissions/status'&&mutation==='active-contact-api') return receipt(JSON.stringify({status:'ready',accepting:true}),200);
  if(pathname==='/api/contact-submissions/status'&&mutation==='wrong-contact-json') return receipt(JSON.stringify({status:'not_found',extra:true}),404);
  if(pathname==='/api/contact-submissions'||pathname==='/api/contact-submissions/status') return receipt(JSON.stringify({status:'not_found'}),404);
  return receipt(page(pathname),200);
 }
 if(command==='api'){
  expectArgs(cliArgs,['--yes','vercel@56.1.0','api','/v9/projects/'+projectId+'?teamId=${fixtureTeamId}','--raw'],'api');
  return JSON.stringify({
  id:projectId,name:'supermega-public',gitProviderOptions:{createDeployments:'disabled'},
  ssoProtection:{deploymentType:mutation==='unprotected'?'none':'all_except_custom_domains'},
  protectionBypass:{automation:{scope:'automation-bypass'}},crons:{definitions:[]},
  });
 }
 if(command==='inspect'){
  expectArgs(cliArgs,['--yes','vercel@56.1.0','inspect',base,'--format=json'],'inspect');
  return JSON.stringify({
  id:deploymentId,projectId,url:base.slice(8),readyState:'READY',
  target:mutation==='incorrect-target'?(candidateKind==='preview'?'production':'preview'):(candidateKind==='preview'?null:'production'),meta:{githubCommitSha:release.commit},
  builds:[{output:[{type:'lambda',path:'api/health.js'},...(mutation==='missing-function'?[]:[{type:'lambda',path:'api/not-found.js'}])]}],
  });
 }
 throw Error('offline_preview_fixture_unexpected_command:'+cliArgs.join(' '));
};
syncBuiltinESMExports();
`

function runCandidateFixture(kind, mutation = '') {
  const release = JSON.parse(readFileSync(resolve('.vercel', 'output', 'static', '__release.json'), 'utf8'))
  const script = kind === 'preview' ? 'tools/verify_public_preview_live.mjs' : 'tools/verify_public_production_candidate_live.mjs'
  const result = spawnSync(process.execPath, [
    '--import', `data:text/javascript;base64,${Buffer.from(fixturePreload).toString('base64')}`,
    script,
  ], {
    cwd: resolve(import.meta.dirname, '..'),
    encoding: 'utf8',
    timeout: 20000,
    env: {
      SystemRoot: process.env.SystemRoot,
      PATH: process.env.PATH,
      EXPECTED_RELEASE_COMMIT: release.commit,
      PUBLIC_BASE_URL: fixtureBaseUrl,
      ...(kind === 'preview' && mutation !== 'missing-deployment-id'
        ? { PUBLIC_PREVIEW_DEPLOYMENT_ID: fixtureDeploymentId } : {}),
      PUBLIC_VERCEL_PROJECT_ID: fixtureProjectId,
      VERCEL_ORG_ID: fixtureTeamId,
      TEST_PREVIEW_MUTATION: mutation,
      TEST_CANDIDATE_KIND: kind,
      ...(kind === 'preview'
        ? { PUBLIC_PREVIEW_PROFILE: 'production-contract' }
        : mutation === 'profile-override' ? { PUBLIC_PREVIEW_PROFILE: 'public-only-preview' } : {}),
    },
  })
  return { ...result, output: result.stdout + result.stderr }
}

const candidateMutations = [
  ['wrong-release', 'preview_commit_wrong'],
  ['wrong-service', 'preview_service_wrong'],
  ['wrong-catalog', 'preview_catalog_version_wrong'],
  ['unprotected', 'public_preview_protection_wrong'],
  ['active-contact-api', 'protected_preview_http_status_wrong'],
  ['wrong-contact-json', 'preview_contact_api_body_wrong'],
  ['broken-locale', 'preview_contact_closed_contract_missing'],
  ['surprise-form', 'preview_contact_intake_surface_present'],
  ['surprise-mailto', 'preview_contact_mailto_wrong'],
  ['surprise-mailto-single', 'preview_contact_mailto_wrong'],
  ['surprise-mailto-single-privacy', 'preview_privacy_mailto_wrong'],
  ['response-promise', 'preview_public_response_promise_present'],
  ['response-promise-my', 'preview_public_response_promise_present'],
  ['stale-shop-headline', 'preview_shop_headline_unverified:/shop/'],
  ['stale-myanmar-shop-headline', 'preview_shop_headline_unverified:/my/shop/'],
  ['missing-function', 'deployment_function_surface_wrong'],
]

for (const kind of ['preview', 'production-candidate']) {
  test(`protected ${kind} verifier accepts exact email-draft, closed-pilot bilingual fixture`, () => {
    const result = runCandidateFixture(kind)
    assert.equal(result.status, 0, result.output)
    const report = JSON.parse(result.stdout)
    assert.equal(report.kind, kind)
    assert.equal(report.contact, 'email_draft')
    assert.equal(report.contactApiHttpStatus, 404)
    assert.equal(report.protectedDeployment, true)
    assert.equal(report.protectedPreview, kind === 'preview')
    assert.deepEqual(report.deploymentFunctions, ['api/health.js', 'api/not-found.js'])
  })

  for (const [mutation, failure] of [
    ...candidateMutations,
    ['incorrect-target', kind === 'preview' ? 'public_preview_provider_binding_mismatch' : 'public_production_candidate_provider_binding_mismatch'],
  ]) test(`protected ${kind} verifier rejects ${mutation}`, () => {
    const result = runCandidateFixture(kind, mutation)
    assert.equal(result.status, 1, result.output)
    assert.ok(result.output.includes(failure), result.output)
  })
}

test('production candidate wrapper rejects a Preview-profile override', () => {
  const result = runCandidateFixture('production-candidate', 'profile-override')
  assert.equal(result.status, 1, result.output)
  assert.ok(result.output.includes('production_candidate_profile_override_forbidden'), result.output)
})

test('strict Preview wrapper requires an expected deployment ID', () => {
  const result = runCandidateFixture('preview', 'missing-deployment-id')
  assert.equal(result.status, 1, result.output)
  assert.ok(result.output.includes('public_preview_identity_required'), result.output)
})
