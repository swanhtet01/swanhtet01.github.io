// The public Contact surface is closed. These tests pin the locale-paired
// closed state and fail if any mailbox, form, API marker, response promise, or
// executable inline Contact code returns to the generated artifact.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'

const staticDir = resolve('.vercel', 'output', 'static')
const readStatic = path => readFileSync(resolve(staticDir, path), 'utf8')
const contactControlPattern = /href=["']mailto:|swanhtet@supermega\.dev|<form\b|<button\b[^>]*type=["']submit|<input\b|<textarea\b|data-contact-form|\/api\/contact-submissions|\bfetch\s*\(/i
const responsePromisePattern = /(?:\b(?:we|supermega)\b.{0,48}\b(?:will|usually|aims? to|can)\b.{0,24}\b(?:reply|respond)\b)|(?:\b(?:reply|response)\b.{0,24}\b(?:within|in)\b)|(?:ပြန်ကြား|တုံ့ပြန်).{0,32}(?:မည်|ပေးမည်|အတွင်း)/i

const contacts = [
  {
    route: '/contact/',
    file: 'contact/index.html',
    required: [
      '<h1>Shop pilot access is not open yet.</h1>',
      'class="contact-closed journey-panel"',
      'This website isn’t taking pilot applications or support requests.',
      'href="/privacy/">Privacy notice</a>',
    ],
  },
  {
    route: '/my/contact/',
    file: 'my/contact/index.html',
    required: [
      '<h1>Shop စမ်းသပ်အသုံးပြုခွင့် မဖွင့်သေးပါ။</h1>',
      'class="contact-closed journey-panel"',
      'ဤဝဘ်ဆိုက်မှ စမ်းသပ်အသုံးပြုခွင့် လျှောက်ထားမှုများ သို့မဟုတ် အကူအညီတောင်းဆိုမှုများကို လက်မခံသေးပါ။',
      'href="/my/privacy/">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အသိပေးချက်</a>',
    ],
  },
]

test('generated EN and MY Contact pages remain closed without an intake surface', () => {
  for (const { route, file, required } of contacts) {
    const html = readStatic(file)
    const main = html.slice(html.indexOf('<main'), html.indexOf('</main>') + '</main>'.length)
    assert.ok(main, `contact_main_missing:${route}`)
    for (const token of required) assert.ok(main.includes(token), `contact_closed_contract_missing:${route}:${token}`)
    assert.doesNotMatch(html, /business workflow|workflow you want to improve|Tell us a little about your business|which company workflow should run better|သင့်လုပ်ငန်းစဉ်|သင့်လုပ်ငန်းနှင့် လိုအပ်ချက်/, `contact_broad_scope_present:${route}`)
    assert.doesNotMatch(main, contactControlPattern, `contact_intake_surface_present:${route}`)
    assert.doesNotMatch(main, responsePromisePattern, `contact_response_promise_present:${route}`)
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

test('generated EN and MY Privacy pages explain measurement and keep privacy contact closed', () => {
  const privacyContracts = [
    ['privacy/index.html', [
      'This site is configured to use Vercel Web Analytics and Speed Insights on the production domains for page visits and site performance.',
      'If these tools run, Vercel may add the time of a visit, referrer, approximate location, browser, operating system and device information to its reports.',
      'This website isn’t accepting new email enquiries, pilot applications or support requests.',
      'The public privacy contact route is not open yet.',
    ]],
    ['my/privacy/index.html', [
      'Vercel Web Analytics နှင့် Speed Insights အသုံးပြုနိုင်အောင် စီစဉ်ထားပါသည်။',
      'ဤကိရိယာများ လည်ပတ်ပါက Vercel သည် အစီရင်ခံချက်တွင် လာရောက်ကြည့်ရှုသည့်အချိန်၊ ရည်ညွှန်းလာသည့်စာမျက်နှာ၊ ခန့်မှန်းတည်နေရာ၊ ဘရောက်ဇာ၊ လည်ပတ်မှုစနစ်နှင့် စက်ပစ္စည်းအချက်အလက်တို့ကို ထည့်နိုင်ပါသည်။',
      'ဤဝဘ်ဆိုက်မှ အီးမေးလ်မေးမြန်းမှုအသစ်များ၊ စမ်းသပ်အသုံးပြုခွင့် လျှောက်ထားမှုများ သို့မဟုတ် အကူအညီတောင်းဆိုမှုများကို လက်မခံသေးပါ။',
      'အများပြည်သူသုံး ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ ဆက်သွယ်မှုလမ်းကြောင်းကို မဖွင့်သေးပါ။',
    ]],
  ]
  const pages = privacyContracts.map(([file, required]) => {
    const html = readStatic(file)
    for (const token of required) assert.ok(html.includes(token), `privacy_closed_contract_missing:${file}:${token}`)
    assert.doesNotMatch(html, contactControlPattern, `privacy_intake_surface_present:${file}`)
    assert.doesNotMatch(html, responsePromisePattern, `privacy_response_promise_present:${file}`)
    return html
  })
  const combined = pages.join('\n')
  assert.doesNotMatch(combined, /<a class="button primary" href="\/(?:my\/)?contact\/">/, 'privacy_intake_surface_present')
  assert.doesNotMatch(combined, /How the public site measures visits|အများပြည်သူသုံး ဝဘ်ဆိုက်က လာရောက်ကြည့်ရှုမှုများကို တိုင်းတာပုံ|The public site uses Vercel Web Analytics|handle delivery to the SuperMega company mailbox|SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ ပို့ဆောင်ပါသည်။|seven English page paths|Core Web Vitals|Source code or a reachable script|No response time is promised|အင်္ဂလိပ်စာမျက်နှာလမ်းကြောင်း ခုနစ်ခု|ပြန်ကြားမည့်အချိန်ကို ကတိမပေးပါ။|telemetry/, 'privacy_unverified_or_editorial_claim_present')
  assert.doesNotMatch(combined, /\b[0-9]+\s*(?:minutes?|hours?|days?|weeks?|months?|years?)\b|[0-9၀-၉]+\s*(?:မိနစ်|နာရီ|ရက်|ပတ်|လ|နှစ်)/i, 'unsupported_contact_retention_duration_present')
  assert.doesNotMatch(combined, /\b(?:messages?|copies?)\s+(?:will|are)\s+(?:be\s+)?(?:redacted|deleted)\b|(?:ဖုံးကွယ်|ဖျက်).{0,24}(?:ပေးမည်|ပြုမည်)/i, 'unsupported_contact_deletion_promise_present')
})
