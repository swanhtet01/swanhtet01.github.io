// The public Contact surface has no on-site receipt or submission flow. These
// tests pin the current locale-paired email handoff and fail if intake controls
// or executable inline Contact code return to the generated artifact.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'

const staticDir = resolve('.vercel', 'output', 'static')
const readStatic = path => readFileSync(resolve(staticDir, path), 'utf8')
const contactControlPattern = /<form\b|<button\b[^>]*type=["']submit|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|\bfetch\s*\(/i

const contacts = [
  {
    route: '/contact/',
    file: 'contact/index.html',
    required: [
      'Ask a question about Shop or SuperMega.',
      'Write a short question about Shop or SuperMega.',
      'href="mailto:swanhtet@supermega.dev">Email us</a>',
      '<p class="contact-fallback">swanhtet@supermega.dev</p>',
      'Please do not send payment details or customer records.',
      'Shop pilot access is not open yet.',
      'href="/privacy/">Privacy notice</a>',
    ],
  },
  {
    route: '/my/contact/',
    file: 'my/contact/index.html',
    required: [
      'Shop သို့မဟုတ် SuperMega အကြောင်း မေးမြန်းနိုင်ပါသည်။',
      'Shop သို့မဟုတ် SuperMega အကြောင်း မေးလိုသည်ကို အတိုချုံး ရေးပါ။',
      'href="mailto:swanhtet@supermega.dev">အီးမေးလ်ပို့ရန်</a>',
      '<p class="contact-fallback">swanhtet@supermega.dev</p>',
      'ငွေပေးချေမှုအချက်အလက် သို့မဟုတ် ဖောက်သည်မှတ်တမ်းများ မပို့ပါနှင့်။',
      'Shop စမ်းသပ်အသုံးပြုခွင့် မဖွင့်သေးပါ။',
      'href="/my/privacy/">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်</a>',
    ],
  },
]

test('generated EN and MY Contact pages use email handoff without on-site intake', () => {
  for (const { route, file, required } of contacts) {
    const html = readStatic(file)
    const main = html.slice(html.indexOf('<main'), html.indexOf('</main>') + '</main>'.length)
    assert.ok(main, `contact_main_missing:${route}`)
    for (const token of required) assert.ok(main.includes(token), `contact_email_contract_missing:${route}:${token}`)
    assert.doesNotMatch(html, /business workflow|workflow you want to improve|Tell us a little about your business|which company workflow should run better|သင့်လုပ်ငန်းစဉ်|သင့်လုပ်ငန်းနှင့် လိုအပ်ချက်/, `contact_broad_scope_present:${route}`)
    assert.doesNotMatch(main, contactControlPattern, `contact_onsite_submission_present:${route}`)
    for (const retired of ['data-trial-proof', 'proof_digest', 'Request received:', '>Send message</button>']) {
      assert.ok(!main.includes(retired), `retired_contact_receipt_present:${route}:${retired}`)
    }
    const executableScripts = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi)]
      .filter(([, attributes]) => attributes.trim() !== 'type="application/ld+json"')
    assert.equal(executableScripts.length, 1, `contact_executable_script_count:${route}`)
    assert.equal(executableScripts[0][1].trim(), 'src="/vercel-insights.js"', `contact_script_source:${route}`)
    assert.equal(executableScripts[0][2].trim(), '', `contact_external_script_body:${route}`)
  }
})

test('generated EN and MY Privacy pages explain email providers and pair locale routes', () => {
  const privacyContracts = [
    ['privacy/index.html', [
      'This site is configured to use Vercel Web Analytics and Speed Insights on the production domains for page visits and site performance.',
      'If these tools run, Vercel may add the time of a visit, referrer, approximate location, browser, operating system and device information to its reports.',
      'Choosing the email link opens a draft in your email app; the message is sent only after you press Send.',
      'Sending uses your email app and email providers, and the message may reach the SuperMega company mailbox.',
      'Copies may remain with your provider, in that mailbox, and in replies or internal forwards.',
      'do not send payment details or customer records.',
      'SuperMega does not promise deletion or a retention period.',
      'For a privacy question, email the SuperMega company mailbox directly.',
      'href="mailto:swanhtet@supermega.dev">Open privacy email draft</a>',
    ]],
    ['my/privacy/index.html', [
      'Vercel Web Analytics နှင့် Speed Insights အသုံးပြုနိုင်အောင် စီစဉ်ထားပါသည်။',
      'ဤကိရိယာများ လည်ပတ်ပါက Vercel သည် အစီရင်ခံချက်တွင် လာရောက်ကြည့်ရှုသည့်အချိန်၊ ရည်ညွှန်းလာသည့်စာမျက်နှာ၊ ခန့်မှန်းတည်နေရာ၊ ဘရောက်ဇာ၊ လည်ပတ်မှုစနစ်နှင့် စက်ပစ္စည်းအချက်အလက်တို့ကို ထည့်နိုင်ပါသည်။',
      'သင် “ပို့ရန်” ကိုနှိပ်ပြီးမှသာ မက်ဆေ့ချ်ကို ပို့ပါမည်။',
      'မက်ဆေ့ချ်သည် SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ ရောက်ရှိနိုင်ပါသည်။',
      'မိတ္တူများသည် သင့်အီးမေးလ်ဝန်ဆောင်မှုပေးသူထံ၊ ထိုစာတိုက်ပုံးနှင့် ကုမ္ပဏီဘက်မှ ပြန်ကြားစာများ သို့မဟုတ် ကုမ္ပဏီအတွင်း ပြန်လည်ပို့စာများတွင် ကျန်ရှိနိုင်ပါသည်။',
      'မျှဝေရန် သင်ရွေးချယ်သည့် အချက်အလက်များကိုသာ ထည့်ပါ။',
      'ငွေပေးချေမှုအချက်အလက် သို့မဟုတ် ဖောက်သည်မှတ်တမ်းများ မပို့ပါနှင့်။',
      'ဖျက်ခြင်း သို့မဟုတ် သိမ်းဆည်းထားမည့်ကာလတစ်ခုနှင့်ပတ်သက်၍ SuperMega က ကတိမပေးပါ။',
      'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ မေးခွန်းရှိပါက SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ တိုက်ရိုက် အီးမေးလ်ပို့ပါ။',
      'href="mailto:swanhtet@supermega.dev">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အီးမေးလ်မူကြမ်းဖွင့်ရန်</a>',
    ]],
  ]
  const pages = privacyContracts.map(([file, required]) => {
    const html = readStatic(file)
    for (const token of required) assert.ok(html.includes(token), `privacy_email_contract_missing:${file}:${token}`)
    return html
  })
  const combined = pages.join('\n')
  assert.doesNotMatch(combined, /<a class="button primary" href="\/(?:my\/)?contact\/">/, 'privacy_shop_contact_route_present')
  assert.doesNotMatch(combined, /How the public site measures visits|အများပြည်သူသုံး ဝဘ်ဆိုက်က လာရောက်ကြည့်ရှုမှုများကို တိုင်းတာပုံ|The public site uses Vercel Web Analytics|handle delivery to the SuperMega company mailbox|SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ ပို့ဆောင်ပါသည်။|seven English page paths|Core Web Vitals|Source code or a reachable script|No response time is promised|အင်္ဂလိပ်စာမျက်နှာလမ်းကြောင်း ခုနစ်ခု|ပြန်ကြားမည့်အချိန်ကို ကတိမပေးပါ။|telemetry/, 'privacy_unverified_or_editorial_claim_present')
  assert.doesNotMatch(combined, /\b[0-9]+\s*(?:minutes?|hours?|days?|weeks?|months?|years?)\b|[0-9၀-၉]+\s*(?:မိနစ်|နာရီ|ရက်|ပတ်|လ|နှစ်)/i, 'unsupported_contact_retention_duration_present')
  assert.doesNotMatch(combined, /\b(?:messages?|copies?)\s+(?:will|are)\s+(?:be\s+)?(?:redacted|deleted)\b|(?:ဖုံးကွယ်|ဖျက်).{0,24}(?:ပေးမည်|ပြုမည်)/i, 'unsupported_contact_deletion_promise_present')
})
