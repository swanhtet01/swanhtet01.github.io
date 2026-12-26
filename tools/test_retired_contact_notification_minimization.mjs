import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { resolve } from 'node:path'
import vm from 'node:vm'

// The public output still routes Contact submissions to 404. Exercise the
// retained handler as private source so a later release cannot restore the
// old PII-bearing notification copies by accident.
const generator = readFileSync(resolve('tools/create_public_vercel_output.mjs'), 'utf8')
const marker = 'const contactFunction = '
const start = generator.indexOf(marker)
const pageFiles = generator.indexOf('const pageFiles', start)
const end = generator.lastIndexOf('`', pageFiles)
assert.ok(start >= 0 && end > start && pageFiles > end, 'retained_contact_source_present')
const literal = generator.slice(start + marker.length, end + 1)
const source = new Function('return ' + literal)()
const module = { exports: {} }
const calls = []
let stored
const fetch = async (url, options) => {
  if (String(url).startsWith('https://store.example.invalid/')) {
    assert.equal(options.method, 'POST')
    stored = JSON.parse(options.body)
    return { ok: true, status: 201, json: async () => [stored] }
  }
  calls.push({ url: String(url), body: JSON.parse(options.body) })
  return { ok: true, status: 200, json: async () => ({}) }
}
const env = {
  SUPABASE_URL: 'https://store.example.invalid',
  SUPABASE_SERVICE_ROLE_KEY: 'synthetic-service-role',
  SUPERMEGA_CONTACT_IDEMPOTENCY_SECRET: 'synthetic-secret-with-at-least-thirty-two-characters',
  RESEND_API_KEY: 'synthetic-resend-key',
  TELEGRAM_BOT_TOKEN: 'synthetic-telegram-token',
  TELEGRAM_CHAT_ID: 'synthetic-chat-id',
  SUPERMEGA_LEAD_WEBHOOK_URL: 'https://webhook.example.invalid/contact',
  SUPERMEGA_LEAD_WEBHOOK_SECRET: 'synthetic-webhook-secret',
}
vm.runInNewContext(source, {
  module, require: createRequire(import.meta.url), process: { env }, fetch,
  URL, URLSearchParams, Buffer, AbortSignal, console,
})
const request = {
  method: 'POST',
  headers: {
    host: 'supermega.dev',
    origin: 'https://supermega.dev',
    'content-type': 'application/json',
    'x-idempotency-key': 'retired-handler-private-notification-test-001',
  },
  body: {
    name: 'Private Person Name',
    company: 'Private Shop Name',
    email: 'person@example.invalid',
    product: 'shop',
    template: 'Private custom setup note',
    goal: 'Private business request that must stay in restricted storage.',
    source_url: 'https://supermega.dev/private-source-path',
    referrer: 'https://private-referrer.example.invalid/secret-path',
    trial_claim_code: 'SM-ABCD-EFGH',
  },
}
const response = {
  statusCode: 0,
  setHeader() {},
  end(value) { this.body = JSON.parse(value) },
}
await module.exports(request, response)
assert.equal(response.statusCode, 202)
assert.match(response.body.request_id, /^LEAD-[0-9A-F]{16}$/)
assert.equal(stored.email, request.body.email, 'restricted storage retains the submitted address')
assert.equal(stored.goal, request.body.goal, 'restricted storage retains the submitted brief')
assert.equal(stored.requested_package, request.body.template, 'restricted storage retains the setup note')
assert.equal(stored.raw.trial_claim_code, request.body.trial_claim_code, 'restricted storage retains the trial reference')
assert.equal(calls.length, 3, 'only the three operator notification channels run')
for (const call of calls) {
  const notification = JSON.stringify(call.body)
  assert.ok(notification.includes(response.body.request_id), 'notification carries the lookup reference')
  for (const privateValue of [
    request.body.name, request.body.company, request.body.email,
    request.body.template, request.body.goal, request.body.source_url,
    request.body.referrer, request.body.trial_claim_code,
  ]) {
    assert.ok(!notification.includes(privateValue), 'notification excludes the submitted brief and contact details')
  }
}
const mail = calls.find(call => call.url === 'https://api.resend.com/emails')
assert.ok(mail, 'owner email notification exists')
assert.equal(Object.hasOwn(mail.body, 'reply_to'), false, 'owner email cannot retain customer reply-to')
assert.equal(calls.some(call => call.body.to?.includes(request.body.email)), false, 'requester acknowledgement is off')
const webhook = calls.find(call => call.url === env.SUPERMEGA_LEAD_WEBHOOK_URL)
assert.deepEqual(Object.keys(webhook.body).sort(), ['event', 'lead_id'])
console.log(JSON.stringify({ ok: true, contract: 'retired_contact_notification_minimization', notifications: calls.length }))
