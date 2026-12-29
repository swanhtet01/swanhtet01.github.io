import { test, before } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'

const root = resolve(import.meta.dirname, '..')
// Offline transport only. Readiness API responses are synthetic, not provider evidence.
const preload = `
import fs from 'node:fs';
const manifest=JSON.parse(fs.readFileSync('site-manifest.json'));
const config=JSON.parse(fs.readFileSync('.vercel/output/config.json'));
const release=JSON.parse(fs.readFileSync('.vercel/output/static/__release.json'));
const mode=process.env.TEST_PUBLIC_MUTATION;
globalThis.fetch=async input=>{
 const u=new URL(input);
 if(!['supermega.dev','www.supermega.dev'].includes(u.hostname)) throw Error('offline_fixture_unexpected_host');
 const headers={...config.routes.find(r=>r.headers?.['content-security-policy']).headers};
 if(mode==='privacy-header') headers['referrer-policy']='strict-origin-when-cross-origin';
 if(mode==='usb-policy') headers['permissions-policy']='camera=(), microphone=(), geolocation=(), payment=()';
 if(mode==='script-source-host') headers['content-security-policy']=headers['content-security-policy'].replace("script-src 'self'","script-src 'self' https://example.com");
 if(mode==='script-source-wildcard') headers['content-security-policy']=headers['content-security-policy'].replace("script-src 'self'","script-src 'self' *");
 if(mode==='script-source-data') headers['content-security-policy']=headers['content-security-policy'].replace("script-src 'self'","script-src 'self' data:");
 if(mode==='script-source-unsafe-inline') headers['content-security-policy']=headers['content-security-policy'].replace("script-src 'self'","script-src 'self' 'unsafe-inline'");
 if(mode==='script-source-unsafe-eval') headers['content-security-policy']=headers['content-security-policy'].replace("script-src 'self'","script-src 'self' 'unsafe-eval'");
 if(mode==='script-attribute-weakened') headers['content-security-policy']=headers['content-security-policy'].replace("script-src-attr 'none'","script-src-attr 'none' 'unsafe-inline'");
 if(mode==='script-source-duplicate') headers['content-security-policy']+="; script-src 'self'";
 if(mode==='script-element-override') headers['content-security-policy']+="; script-src-elem *";
 const json=(body,status=200)=>new Response(JSON.stringify(body),{status,headers:{...headers,'content-type':'application/json','cache-control':'no-store'}});
 if(u.pathname==='/__release.json') return json({...release,...(mode==='wrong-commit'?{commit:'0'.repeat(40)}:{})});
 if(u.pathname==='/api/health') return json({ok:true,status:'ready',service:'supermega-public-site',brand_version:release.brandVersion,context_version:release.contextVersion,catalog_version:release.catalogVersion});
 if(u.pathname.startsWith('/api/contact-submissions')) {
  if(mode==='active-contact-api'&&u.pathname==='/api/contact-submissions/status') return json({status:'ready',accepting:true});
  return json({status:'not_found'},404);
 }
 if(u.pathname.startsWith('/api/pipeline-control')) return json({status:'not_found'},404);
 const redirect=config.routes.find(r=>r.status===308 && new RegExp(r.src).test(u.pathname));
 if(redirect) return new Response(null,{status:308,headers:{location:mode==='old-redirect'&&u.pathname==='/products/factory/'?'/#plant':redirect.headers.Location}});
 if(u.pathname.startsWith('/images/')) {
  if(mode==='image-missing') return new Response('missing',{status:404});
  if(mode==='image-html') return new Response('<html>fallback</html>',{headers:{'content-type':'text/html'}});
  if(mode==='image-corrupt') return new Response('broken',{headers:{'content-type':'image/png'}});
  const path=mode==='image-stale'?'/images/shop-checkout-820-en.png':u.pathname;
  return new Response(fs.readFileSync('.vercel/output/static'+path),{headers:{'content-type':'image/png'}});
 }
 if(u.pathname.endsWith('.png')) return new Response(fs.readFileSync('.vercel/output/static'+u.pathname),{headers:{'content-type':'image/png'}});
 const page=manifest.pages.find(p=>p.route===u.pathname);
 const locale=manifest.publicLocaleRoutes.find(p=>p.myanmarRoute===u.pathname&&!p.noindex);
 if(!page&&!locale) throw Error('offline_fixture_unknown_route');
 let html=fs.readFileSync('.vercel/output/static/'+(page? page.file : locale.myanmarFile),'utf8');
 if(mode==='pilot-pitch'&&u.pathname==='/contact/') html+='<p>Request managed company intelligence.</p>';
 if(mode==='missing-offer'&&u.pathname==='/shop/') html=html.replaceAll('class="platform-image shop-checkout-visual"','REMOVED');
 if(mode==='landing-intake-reintroduced'&&u.pathname==='/shop/') html=html.replace('</main>','<a class="button primary" href="/contact/">Contact us</a></main>');
 if(mode==='unverified-shop-headline'&&u.pathname==='/shop/') html=html.replace('<h1>The counter, in one view.</h1>','<h1>Unverified Shop headline.</h1>');
 if(mode==='unverified-myanmar-shop-headline'&&u.pathname==='/my/shop/') html=html.replace('<h1>ကောင်တာအရောင်းကို တစ်မျက်နှာတည်းမှာ ကြည့်ပါ။</h1>','<h1>မစစ်ဆေးရသေးသော ခေါင်းစဉ်</h1>');
 if(mode==='missing-action'&&u.pathname==='/') html=html.replace('<a class="button primary" href="/shop/">Explore Shop</a>','<span class="button primary">REMOVED</span>');
 if(mode==='wrong-myanmar-action'&&u.pathname==='/my/') html=html.replace('<a class="button primary" href="/my/shop/">ဆိုင်ကို ကြည့်ရန်</a>','<a class="button primary" href="/shop/">ဆိုင်ကို ကြည့်ရန်</a>');
 if(mode==='home-capture-reintroduced'&&u.pathname==='/') html=html.replace('</main>','<img src="/images/shop-checkout-1200-en.png" alt="duplicate"></main>');
 if(mode==='home-contact-reintroduced'&&u.pathname==='/') html=html.replace('</main>','<a class="home-contact-link" href="/contact/">Contact</a></main>');
 if(mode==='dead-public-link'&&u.pathname==='/privacy/') html+='<a href="/missing/">Missing</a>';
 if(mode==='missing-guided') html += '<a href="https://app.supermega.dev/login">Login</a>';
 if(mode==='missing-assisted') html=html.replaceAll('>Contact</a>','>REMOVED</a>');
 if(mode==='plant-marketing'&&u.pathname==='/') html+='<a href="/plant/">Plant</a>';
 if(mode==='plant-indexed'&&u.pathname==='/plant/') html=html.replace('noindex,nofollow','index,follow');
 if(mode==='website-indexed'&&u.pathname==='/website/') html=html.replace('noindex,nofollow','index,follow');
 if(mode==='website-product-schema'&&u.pathname==='/website/') html+='<script type="application/ld+json">{ "@type" : "Product", "name" : "Sites" }</script>';
 if(mode==='inline-classic-script'&&u.pathname==='/') html+='<script>globalThis.unexpected=true</script>';
 if(mode==='inline-module-script'&&u.pathname==='/my/') html+='<script type="module">globalThis.unexpected=true</script>';
 if(mode==='unexpected-script-path'&&u.pathname==='/contact/') html=html.replace('src="/vercel-insights.js"','src="/unexpected.js"');
 if(mode==='cross-origin-script'&&u.pathname==='/my/contact/') html=html.replace('src="/vercel-insights.js"','src="https://example.com/unexpected.js"');
 if(mode==='script-onload-attribute'&&u.pathname==='/my/contact/') html=html.replace('src="/vercel-insights.js"','src="/vercel-insights.js" onload="globalThis.unexpected=true"');
 if(mode==='inline-event-handler'&&u.pathname==='/my/') html+='<button onclick="globalThis.unexpected=true">Unexpected</button>';
 if(mode==='missing-contact-closed-body'&&u.pathname==='/contact/') html=html.replace('<p>This website isn’t taking pilot applications or support requests.</p>','<p>REMOVED</p>');
 if(mode==='missing-contact-heading'&&u.pathname==='/contact/') html=html.replace('<h1>Get in touch.</h1>','<h1>REMOVED</h1>');
 if(mode==='missing-myanmar-contact-closed-body'&&u.pathname==='/my/contact/') html=html.replace('<p>ဤဝဘ်ဆိုက်မှ စမ်းသပ်အသုံးပြုခွင့် လျှောက်ထားမှုများ သို့မဟုတ် အကူအညီတောင်းဆိုမှုများကို လက်မခံသေးပါ။</p>','<p>REMOVED</p>');
 if(mode==='wrong-contact-privacy-locale'&&u.pathname==='/my/contact/') html=html.replace('href="/my/privacy/">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်</a>','href="/privacy/">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်</a>');
 if(mode==='contact-mailto-reintroduced'&&u.pathname==='/contact/') html=html.replace('</main>','<a href="mailto:swanhtet@supermega.dev">Email us</a></main>');
 if(mode==='contact-mailto-single'&&u.pathname==='/contact/') html=html.replace('</main>',"<a href='mailto:swanhtet@supermega.dev'>Apply for pilot</a></main>");
 if(mode==='contact-mailto-query'&&u.pathname==='/contact/') html=html.replace('href="mailto:swanhtet@supermega.dev"','href="mailto:swanhtet@supermega.dev?subject=Shop"');
 if(mode==='contact-mailto-other'&&u.pathname==='/my/contact/') html=html.replace('href="mailto:swanhtet@supermega.dev"','href="mailto:other@supermega.dev"');
 if(mode==='contact-form-reintroduced'&&u.pathname==='/contact/') html+='<form><input name="email"><button type="submit">Send</button></form>';
 if(mode==='contact-api-marker-reintroduced'&&u.pathname==='/my/contact/') html+='<div data-contact-form="/api/contact-submissions"></div>';
 if(mode==='contact-response-promise'&&u.pathname==='/contact/') html=html.replace('</main>','<p>We will respond promptly.</p></main>');
 if(mode==='broad-contact-scope'&&u.pathname==='/contact/') html=html.replace('</main>','<p>Tell us about a workflow you want to improve.</p></main>');
 if(mode==='missing-privacy-contact-closed'&&u.pathname==='/privacy/') html=html.replace('Choosing the email link opens a draft in your email app; the message is sent only after you press Send.','REMOVED');
 if(mode==='missing-privacy-route-closed'&&u.pathname==='/privacy/') html=html.replace('For a privacy question, email the SuperMega company mailbox directly.','REMOVED');
 if(mode==='missing-myanmar-privacy-route-closed'&&u.pathname==='/my/privacy/') html=html.replace('ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ မေးခွန်းရှိပါက SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ တိုက်ရိုက် အီးမေးလ်ပို့ပါ။','REMOVED');
 if(mode==='missing-privacy-provider-field'&&u.pathname==='/privacy/') html=html.replace('If these tools run, Vercel may add the time of a visit, referrer, approximate location, browser, operating system and device information to its reports.','REMOVED');
 if(mode==='privacy-editorial-jargon'&&u.pathname==='/privacy/') html+='<p>Speed Insights measures Core Web Vitals on seven English page paths. Source code or a reachable script does not prove telemetry.</p>';
 if(mode==='unverified-analytics-claim'&&u.pathname==='/privacy/') html+='<p>The public site uses Vercel Web Analytics now.</p>';
 if(mode==='mailbox-delivery-guarantee'&&u.pathname==='/privacy/') html+='<p>Your email app and email providers handle delivery to the SuperMega company mailbox.</p>';
 if(mode==='privacy-mailto-reintroduced'&&u.pathname==='/my/privacy/') html=html.replace('</main>','<a href="mailto:swanhtet@supermega.dev">အီးမေးလ်ပို့ရန်</a></main>');
 if(mode==='privacy-mailto-single'&&u.pathname==='/my/privacy/') html=html.replace('</main>',"<a href='mailto:swanhtet@supermega.dev'>Apply for pilot</a></main>");
 if(mode==='privacy-mailto-body'&&u.pathname==='/my/privacy/') html=html.replace('href="mailto:swanhtet@supermega.dev"','href="mailto:swanhtet@supermega.dev?body=Hello"');
 if(mode==='privacy-shop-contact-route'&&u.pathname==='/privacy/') html+='<a class="button primary" href="/contact/">Contact us</a>';
 if(mode==='privacy-form-reintroduced'&&u.pathname==='/privacy/') html+='<form><input name="email"><button type="submit">Send</button></form>';
 if(mode==='privacy-response-promise'&&u.pathname==='/privacy/') html=html.replace('</main>','<p>SuperMega will reply soon.</p></main>');
 if(mode==='privacy-response-promise-my'&&u.pathname==='/my/privacy/') html=html.replace('</main>','<p>ပြန်ကြားချက်ကို တစ်ပတ်အတွင်း ရရှိနိုင်ပါသည်။</p></main>');
 if(mode==='privacy-deletion-promise'&&u.pathname==='/privacy/') html+='<p>Messages are deleted after closure.</p>';
 if(mode==='provider-retention-claim'&&u.pathname==='/privacy/') html+='<p>Email is retained for 90 days.</p>';
 return new Response(html,{headers});
};
`

before(() => {
  const result = spawnSync('git', ['rev-parse', 'HEAD'], { cwd: root, encoding: 'utf8', timeout: 10000 })
  assert.equal(result.status, 0, result.stderr)
  const release = JSON.parse(readFileSync(resolve(root, '.vercel/output/static/__release.json'), 'utf8'))
  assert.equal(release.commit, result.stdout.trim(), 'Run public:build for the current candidate before public verification; tests never replace deployment artifacts.')
})

function run(mutation = '') {
  const release = JSON.parse(readFileSync(resolve(root, '.vercel/output/static/__release.json'), 'utf8'))
  const result = spawnSync(process.execPath, ['--import', `data:text/javascript;base64,${Buffer.from(preload).toString('base64')}`, 'tools/verify_public_release_live.mjs'], {
    cwd: root, encoding: 'utf8', timeout: 15000,
    env: { SystemRoot: process.env.SystemRoot, PATH: process.env.PATH, PUBLIC_VERIFY_ATTEMPTS: '1', EXPECTED_RELEASE_COMMIT: release.commit, TEST_PUBLIC_MUTATION: mutation },
  })
  return { ...result, output: result.stdout + result.stderr }
}

test('current generated Shop-only public pages pass exact-release checks through offline transport', () => {
  const result = run()
  assert.equal(result.status, 0, result.output)
  assert.equal(JSON.parse(result.stdout).verificationScope, 'exact_release')
})

for (const [mutation, failure] of [
  ['privacy-header', 'page_security_header_wrong'], ['usb-policy', 'page_security_header_wrong'],
  ['script-source-host', 'page_csp_wrong'], ['script-source-wildcard', 'page_csp_wrong'],
  ['script-source-data', 'page_csp_wrong'], ['script-source-unsafe-inline', 'page_csp_wrong'],
  ['script-source-unsafe-eval', 'page_csp_wrong'], ['script-attribute-weakened', 'page_csp_wrong'],
  ['script-source-duplicate', 'page_csp_wrong'], ['script-element-override', 'page_csp_wrong'],
  ['inline-classic-script', 'page_inline_executable_script_present'],
  ['inline-module-script', 'page_inline_executable_script_present'],
  ['unexpected-script-path', 'page_script_element_wrong'], ['cross-origin-script', 'page_script_element_wrong'],
  ['script-onload-attribute', 'page_script_element_wrong'], ['inline-event-handler', 'page_inline_event_handler_present'],
  ['missing-offer', 'landing_headline_missing'], ['landing-intake-reintroduced', 'landing_closed_intake_boundary_missing'],
  ['unverified-shop-headline', 'landing_preview_scope_missing'], ['unverified-myanmar-shop-headline', 'landing_preview_scope_missing'],
  ['missing-action', 'homepage_shop_action_missing'], ['wrong-myanmar-action', 'homepage_shop_action_missing'],
  ['home-capture-reintroduced', 'homepage_company_product_distinction_missing'], ['home-contact-reintroduced', 'homepage_company_product_distinction_missing'],
  ['dead-public-link', 'page_link_unavailable'],
  ['missing-guided', 'unavailable_login_exposed'], ['missing-assisted', 'page_contact_route_missing'],
  ['plant-marketing', 'internal_product_link_marketed'], ['plant-indexed', 'retired_product_boundary_missing'],
  ['website-indexed', 'retired_product_boundary_missing'], ['website-product-schema', 'retired_product_boundary_missing'],
  ['wrong-commit', 'release_commit_wrong'], ['active-contact-api', 'contact_api_active'],
  ['old-redirect', 'redirect_destination_wrong'],
  ['pilot-pitch', 'retired_managed_pilot_pitch_present'],
  ['missing-contact-closed-body', 'contact_closed_contract_missing'], ['missing-contact-heading', 'contact_closed_contract_missing'],
  ['missing-myanmar-contact-closed-body', 'contact_closed_contract_missing'], ['wrong-contact-privacy-locale', 'contact_closed_contract_missing'],
  ['contact-mailto-reintroduced', 'contact_mailto_wrong'], ['contact-mailto-single', 'contact_mailto_wrong'],
  ['contact-mailto-query', 'closed_intake_link_present'],
  ['contact-mailto-other', 'closed_intake_link_present'],
  ['contact-form-reintroduced', 'contact_intake_surface_present'], ['contact-api-marker-reintroduced', 'contact_intake_surface_present'],
  ['contact-response-promise', 'public_response_promise_present'],
  ['broad-contact-scope', 'contact_broad_scope_present'],
  ['missing-privacy-contact-closed', 'privacy_closed_contract_missing'], ['missing-privacy-route-closed', 'privacy_closed_contract_missing'],
  ['missing-myanmar-privacy-route-closed', 'privacy_closed_contract_missing'], ['privacy-mailto-reintroduced', 'privacy_mailto_wrong'],
  ['privacy-mailto-single', 'privacy_mailto_wrong'],
  ['privacy-mailto-body', 'closed_intake_link_present'],
  ['missing-privacy-provider-field', 'privacy_closed_contract_missing'], ['privacy-form-reintroduced', 'privacy_intake_surface_present'],
  ['privacy-response-promise', 'public_response_promise_present'], ['privacy-response-promise-my', 'public_response_promise_present'],
  ['privacy-editorial-jargon', 'privacy_unverified_or_editorial_claim_present'],
  ['unverified-analytics-claim', 'privacy_unverified_or_editorial_claim_present'], ['mailbox-delivery-guarantee', 'privacy_unverified_or_editorial_claim_present'],
  ['privacy-shop-contact-route', 'privacy_intake_surface_present'], ['privacy-deletion-promise', 'unsupported_contact_deletion_promise_present'],
  ['provider-retention-claim', 'unsupported_contact_retention_duration_present'],
  ['image-missing', 'interface_image_http_error'], ['image-html', 'interface_image_content_type_wrong'],
  ['image-corrupt', 'interface_image_invalid'], ['image-stale', 'interface_image_byte_count_wrong'],
]) test('rejects ' + mutation, () => {
  const result = run(mutation)
  assert.equal(result.status, 1, result.output)
  assert.ok(result.output.includes(failure), result.output)
})
