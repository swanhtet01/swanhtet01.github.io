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
      'If you choose to email SuperMega about Shop, the message reaches the SuperMega company mailbox through your email app and email providers.',
      'This site does not send it for you.',
      'Copies may exist in that mailbox and, if the message is handled, in company replies or internal forwards.',
      'Include only information you choose to share.',
      'This page does not promise redaction, deletion, or a retention period.',
      'For a privacy question, email the SuperMega company mailbox directly.',
      'href="mailto:swanhtet@supermega.dev">Open privacy email draft</a>',
      'Nothing is sent until you press Send in your email app. No response time is promised.',
    ]],
    ['my/privacy/index.html', [
      'SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ ရောက်ရှိပါသည်။',
      'ဤဆိုက်က သင့်အစား မပို့ပါ။',
      'ကုမ္ပဏီဘက်မှ ပြန်ကြားစာများ သို့မဟုတ် ကုမ္ပဏီအတွင်း ပြန်လည်ပို့စာများတွင် မိတ္တူများ ကျန်ရှိနိုင်ပါသည်။',
      'မျှဝေရန် သင်ရွေးချယ်သည့် အချက်အလက်များကိုသာ ထည့်ပါ။',
      'အချက်အလက်ဖုံးကွယ်ခြင်း၊ ဖျက်ခြင်း သို့မဟုတ် သိမ်းဆည်းထားမည့်ကာလတစ်ခုနှင့်ပတ်သက်၍ ဤစာမျက်နှာက ကတိမပေးပါ။',
      'ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ မေးခွန်းရှိပါက SuperMega ၏ ကုမ္ပဏီအီးမေးလ်စာတိုက်ပုံးသို့ တိုက်ရိုက် အီးမေးလ်ပို့ပါ။',
      'href="mailto:swanhtet@supermega.dev">ကိုယ်ရေးအချက်အလက်ဆိုင်ရာ အီးမေးလ်မူကြမ်းဖွင့်ရန်</a>',
      'သင့်အီးမေးလ်အက်ပ်တွင် “ပို့ရန်” ကိုနှိပ်မှသာ စာပို့မည်။ ပြန်ကြားမည့်အချိန်ကို ကတိမပေးပါ။',
    ]],
  ]
  const pages = privacyContracts.map(([file, required]) => {
    const html = readStatic(file)
    for (const token of required) assert.ok(html.includes(token), `privacy_email_contract_missing:${file}:${token}`)
    return html
  })
  const combined = pages.join('\n')
  assert.doesNotMatch(combined, /href="\/(?:my\/)?contact\/">(?:Contact about Shop|Shop အကြောင်း ဆက်သွယ်ရန်)<\/a>/, 'privacy_shop_contact_route_present')
  assert.doesNotMatch(combined, /\b[0-9]+\s*(?:minutes?|hours?|days?|weeks?|months?|years?)\b|[0-9၀-၉]+\s*(?:မိနစ်|နာရီ|ရက်|ပတ်|လ|နှစ်)/i, 'unsupported_contact_retention_duration_present')
  assert.doesNotMatch(combined, /\b(?:messages?|copies?)\s+(?:will|are)\s+(?:be\s+)?(?:redacted|deleted)\b|(?:ဖုံးကွယ်|ဖျက်).{0,24}(?:ပေးမည်|ပြုမည်)/i, 'unsupported_contact_deletion_promise_present')
})
