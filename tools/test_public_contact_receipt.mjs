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
      'href="mailto:swanhtet@supermega.dev">Open email draft</a>',
      'If your email app does not open, write to swanhtet@supermega.dev.',
      'Nothing is sent until you press Send in your email app.',
      'href="/privacy/">Privacy notice</a>',
    ],
  },
  {
    route: '/my/contact/',
    file: 'my/contact/index.html',
    required: [
      'href="mailto:swanhtet@supermega.dev">အီးမေးလ်မူကြမ်းဖွင့်ရန်</a>',
      'အီးမေးလ်အက်ပ် မပွင့်ပါက swanhtet@supermega.dev သို့ စာရေးပို့နိုင်ပါသည်။',
      'သင့်အီးမေးလ်အက်ပ်တွင် “ပို့ရန်” ကိုနှိပ်မှသာ စာပို့မည်။',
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
      'If you email SuperMega about Shop, the message goes through your email app and email providers.',
      'This site does not send it for you.',
      'Include only information you choose to share.',
      'This page does not state a provider-specific email retention period.',
      'href="/contact/">Contact about Shop</a>',
    ]],
    ['my/privacy/index.html', [
      'Shop အကြောင်း SuperMega သို့ အီးမေးလ်ပို့ပါက မက်ဆေ့ချ်သည် သင့်အီးမေးလ် app နှင့် အီးမေးလ်ဝန်ဆောင်မှုပေးသူများမှတစ်ဆင့် သွားပါမည်။',
      'ဤဆိုက်က သင့်အစား မပို့ပါ။',
      'မျှဝေရန် သင်ရွေးချယ်သည့် အချက်အလက်များကိုသာ ထည့်ပါ။',
      'ဝန်ဆောင်မှုပေးသူအလိုက် အီးမေးလ်သိမ်းဆည်းသည့်ကာလကို ဤစာမျက်နှာတွင် မဖော်ပြထားပါ။',
      'href="/my/contact/">Shop အကြောင်း ဆက်သွယ်ရန်</a>',
    ]],
  ]
  const pages = privacyContracts.map(([file, required]) => {
    const html = readStatic(file)
    for (const token of required) assert.ok(html.includes(token), `privacy_email_contract_missing:${file}:${token}`)
    return html
  })
  assert.doesNotMatch(pages.join('\n'), /\b[0-9]+\s*(?:days?|months?|years?)\b|[0-9၀-၉]+\s*(?:ရက်|လ|နှစ်)/i, 'unsupported_contact_retention_duration_present')
})
