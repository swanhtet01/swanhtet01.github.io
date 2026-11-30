import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'
import test from 'node:test'

const html = readFileSync('.vercel/output/static/contact/index.html', 'utf8')
const formMarkup = html.slice(html.indexOf('<main class="frame contact-page"'), html.indexOf('</main>') + '</main>'.length)
const script = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)]
  .map(match => match[1]).find(value => value.includes('[data-contact-form]'))
assert.ok(script, 'actual generated contact script exists')

test('normal contact form uses standard fields and retains submission controls', () => {
  assert.match(html, /Tell us what your business needs\./)
  assert.match(html, /We use your email to reply about this request\./)
  assert.match(html, /<input type="hidden" name="template" maxlength="120"/)
  assert.match(html, /<input type="hidden" name="product" value="guide"/)
  assert.match(html, /<label>Email<input name="email" type="email"/)
  assert.match(html, /<label class="wide">Message<textarea name="goal" required maxlength="4000" placeholder="How can we help\?"/)
  assert.match(html, /name="idempotency_key"/)
  assert.match(html, /class="contact-honeypot" name="website"/)
  assert.doesNotMatch(formMarkup, /<select|Choose a service|What would you like us to prepare\?|Brief tips|Attached request details|trial-proof-summary/)
  assert.doesNotMatch(html, /Template, if known|>Send workflow<|>Send the workflow</)
  assert.match(html, />Send message<\/button>/)
  assert.match(html, /name="goal" required maxlength="4000"/)
})

function harness(responses, search = '', hash = '') {
  const fields = new Map()
  const events = new Map()
  const windowEvents = new Map()
  let handler, resets = 0
  const calls = []
  const timers = new Map()
  const headings = new Map()
  const historyCalls = []
  const location = { search, hash, pathname: '/contact/', href: 'https://supermega.dev/contact/' + search + hash }
  let timerId = 0
  function field(selector) {
    if (!fields.has(selector)) fields.set(selector, {
      open: true, value: selector === '[name="product"]' ? 'guide' : '', textContent: '', disabled: false,
      validity: { valueMissing: false, typeMismatch: false, tooLong: false },
      addEventListener(name, callback) { events.set(selector + ':' + name, callback) },
      setCustomValidity(message) { this.validationMessage = message },
    })
    return fields.get(selector)
  }
  const form = {
    querySelector(selector) {
      if (['[data-contact-service]', '[data-contact-service-summary]', '[data-contact-brief]', '[data-contact-brief-summary]'].includes(selector)) return null
      return field(selector)
    },
    querySelectorAll(selector) { return selector === 'input[required],textarea[required]'
      ? ['name', 'email', 'company', 'goal'].map(name => field(`[name="${name}"]`)) : [] },
    addEventListener(name, callback) { if (name === 'submit') handler = callback; else events.set('form:' + name, callback) },
    reset() { events.get('form:reset')?.(); resets++; for (const [selector, field] of fields) field.value = selector === '[name="product"]' ? 'guide' : '' },
  }
  let keys = 0
  const crypto = { randomUUID: () => 'local-retry-key-' + ++keys }
  runInNewContext(script, {
    document: { documentElement: { lang: 'en' }, querySelector: selector => {
      if (selector === '[data-contact-form]') return form
      if (['[data-contact-heading]', '[data-contact-lede]'].includes(selector)) {
        if (!headings.has(selector)) headings.set(selector, { textContent: '' })
        return headings.get(selector)
      }
      return null
    }, referrer: '' },
    history: { replaceState(state, title, path) {
      historyCalls.push(path)
      const next = new URL(path, location.href)
      Object.assign(location, { href: next.href, hash: next.hash, search: next.search, pathname: next.pathname })
    } },
    location,
    URLSearchParams, window: { crypto, addEventListener(name, callback) { windowEvents.set(name, callback) }, removeEventListener(name, callback) { if (windowEvents.get(name) === callback) windowEvents.delete(name) } }, crypto,
    AbortController,
    setTimeout(callback, delay) { assert.equal(delay, 20000); timers.set(++timerId, callback); return timerId },
    clearTimeout(id) { timers.delete(id) },
    FormData: class { entries() { return [...fields].flatMap(([selector, field]) => {
      const name = selector.match(/^\[name="([^"]+)"\]$/)?.[1]
      return name ? [[name, field.value]] : []
    }) } },
    fetch: async (url, options) => {
      calls.push({ url, ...options })
      const next = await responses.shift()
      if (next instanceof Error) throw next
      return { ok: next.ok !== false, status: next.status ?? 200, json: async () => {
        if (next.invalidJson) throw new Error('invalid JSON')
        return next.body
      } }
    },
  })
  if (!hash) form.querySelector('[name="goal"]').value = 'Please build my business website'
  return { invalid: field => events.get('form:invalid')({ target: form.querySelector('[name="' + field + '"]') }), reset: () => form.reset(), fields, headings, calls, timers, windowEvents, historyCalls, location, changeProduct: value => { form.querySelector('[name="product"]').value = value; events.get('[name="product"]:change')() }, expire: () => { for (const callback of [...timers.values()]) callback() }, submit: () => handler({ preventDefault() {} }), resets: () => resets }
}

test('product handoffs retain hidden routing context without a service selector', () => {
  assert.doesNotMatch(formMarkup, /<select[^>]*name="product"/)
  for (const [product, label] of [['website', 'Sites'], ['ecommerce', 'Commerce'], ['shop', 'Shop']]) {
    const state = harness([], `?product=${product}&template=example-template`, '#company=Example&goal=Prepare%20our%20business')
    assert.equal(state.fields.get('[name="product"]').value, product)
    assert.equal(state.fields.get('[name="template"]').value, 'example-template')
    assert.equal(state.headings.get('[data-contact-heading]').textContent, `Finish your ${label} request.`)
    assert.equal(state.fields.get('[name="goal"]').value, 'Prepare our business')
    assert.equal(state.calls.length, 0)
  }
  assert.equal(harness([], '', '').fields.get('[name="product"]').value, 'guide')
})

test('prefilled brief does not claim that customer setup is complete', () => {
  const state = harness([], '?product=website', '#company=Example&goal=Prepare%20our%20website')
  assert.equal(state.headings.get('[data-contact-heading]').textContent, 'Finish your Sites request.')
  assert.equal(state.headings.has('[data-contact-copy-heading]'), false)
  assert.equal(state.fields.get('[name="company"]').value, 'Example')
  assert.equal(state.calls.length, 0)
  assert.doesNotMatch(script, /Your setup is ready\./)
})

test('product handoffs prefill hidden context and product changes discard stale templates only', () => {
  for (const product of ['shop', 'ecommerce', 'website']) {
    const state = harness([], '?product=' + product + '&template=example-template')
    assert.equal(state.fields.get('[name="product"]').value, product)
    assert.equal(state.fields.get('[name="template"]').value, 'example-template')
    state.fields.get('[name="company"]').value = 'Example business'
    state.changeProduct(product === 'shop' ? 'website' : 'shop')
    assert.equal(state.fields.get('[name="template"]').value, '')
    assert.equal(state.fields.get('[name="company"]').value, 'Example business')
    assert.equal(state.fields.get('[name="goal"]').value, 'Please build my business website')
    assert.equal(state.calls.length, 0)
  }
  for (const search of ['?product=unknown&template=example', '?product=guide&template=example', '?product=website&template=' + 'a'.repeat(121), '?product=website&template=%3Cbad%3E']) {
    assert.equal(harness([], search).fields.get('[name="template"]').value, '')
  }
})

const receipt = { status: 'ready', request_id: 'LEAD-0123456789ABCDEF', proof_bound: false }
test('simple message prompt is consistent across hidden product handoffs', () => {
  for (const product of ['website', 'ecommerce', 'shop', 'guide']) {
    const state = harness([], '?product=' + product)
    const goal = state.fields.get('[name="goal"]')
    assert.equal(goal.placeholder, 'How can we help?')
    goal.value = 'Keep my own brief exactly as written'
    state.changeProduct('website')
    assert.equal(goal.value, 'Keep my own brief exactly as written')
    assert.equal(goal.placeholder, 'How can we help?')
    state.changeProduct('unknown')
    assert.equal(goal.placeholder, 'How can we help?')
    assert.equal(state.calls.length, 0)
  }
})
test('navigation warning exists only during pending or unconfirmed delivery', async () => {
  let finish
  const pending = new Promise(resolve => { finish = resolve })
  const state = harness([pending, { body: receipt }])
  assert.equal(state.windowEvents.size, 0)
  const attempt = state.submit()
  const warning = state.windowEvents.get('beforeunload')
  assert.equal(typeof warning, 'function')
  let prevented = false
  const event = { preventDefault() { prevented = true }, returnValue: undefined }
  warning(event)
  assert.equal(prevented, true)
  assert.equal(event.returnValue, true)
  finish(new Error('response lost'))
  await attempt
  assert.equal(state.windowEvents.get('beforeunload'), warning)
  assert.match(state.fields.get('[data-form-status]').textContent, /reloading or closing it loses this retry state/)
  await state.submit()
  assert.equal(state.windowEvents.size, 0)
  assert.equal(state.calls[0].body, state.calls[1].body)
  prevented = false
  warning(event)
  assert.equal(prevented, false, 'stale callback cannot warn after confirmation')
  const rejected = harness([{ ok: false, status: 400, body: { status: 'error', reason: 'required_fields_missing' } }])
  await rejected.submit()
  assert.equal(rejected.windowEvents.size, 0)
})
test('three service-first doors retain product identity through uncertain delivery and confirmation', async () => {
  for (const product of ['website', 'ecommerce', 'shop']) {
    const state = harness([new Error('connection lost'), { body: receipt }], '?product=' + product + '&source=' + product + '-preview')
    assert.equal(state.calls.length, 0, 'opening a door does not send a brief')
    state.fields.get('[name="company"]').value = 'Synthetic service business'
    state.fields.get('[name="goal"]').value = 'Prepare our ' + product + ' for owner review'
    await state.submit()
    const original = JSON.parse(state.calls[0].body)
    assert.equal(state.calls[0].url, '/api/contact-submissions')
    assert.equal(state.calls[0].method, 'POST')
    assert.equal(original.product, product)
    assert.equal(original.template, '', 'no fabricated template or builder prerequisite')
    assert.equal(original.goal, 'Prepare our ' + product + ' for owner review')
    assert.equal(original.idempotency_key, state.calls[0].headers['x-idempotency-key'])
    assert.doesNotMatch(state.fields.get('[data-form-status]').textContent, /Request received/)
    await state.submit()
    assert.equal(state.calls[1].body, state.calls[0].body)
    assert.equal(state.calls[1].headers['x-idempotency-key'], state.calls[0].headers['x-idempotency-key'])
    assert.match(state.fields.get('[data-form-status]').textContent, /Request received: LEAD-0123456789ABCDEF/)
    assert.match(state.fields.get('[data-form-status]').textContent, /Keep this reference/)
    assert.match(state.fields.get('[data-form-status]').textContent, /Keep this reference if you follow up/)
    assert.doesNotMatch(state.fields.get('[data-form-status]').textContent, /scope, price, timing|setup|pilot access/i)
    assert.doesNotMatch(state.fields.get('[data-form-status]').textContent, /account created|payment received|website published/i)
    assert.doesNotMatch(state.fields.get('[data-form-status]').textContent, /No action is needed now|will .*reply|email (sent|delivered)/i)
    assert.equal(state.resets(), 1)
  }
})
test('only explicit pre-delivery validation failures unlock a corrected brief', async () => {
  for (const reason of ['invalid_request', 'required_fields_missing', 'product_not_supported', 'trial_proof_invalid', 'idempotency_key_required']) {
    const state = harness([{ ok: false, status: 400, body: { status: 'error', reason } }, { body: receipt }])
    await state.submit()
    assert.equal(state.resets(), 0)
    assert.equal(state.fields.get('[name="idempotency_key"]').value, '')
    assert.doesNotMatch(state.fields.get('[data-form-status]').textContent, /Request received|Retry sends/)
    state.fields.get('[name="goal"]').value = 'Corrected brief'
    await state.submit()
    assert.equal(JSON.parse(state.calls[1].body).goal, 'Corrected brief')
    assert.notEqual(state.calls[0].headers['x-idempotency-key'], state.calls[1].headers['x-idempotency-key'])
  }
  for (const status of [409, 429, 503]) {
    const state = harness([{ ok: false, status, body: { status: 'error', reason: 'invalid_request' } }, { body: receipt }])
    await state.submit()
    state.fields.get('[name="goal"]').value = 'Later edit'
    await state.submit()
    assert.equal(state.calls[0].body, state.calls[1].body)
    assert.equal(state.calls[0].headers['x-idempotency-key'], state.calls[1].headers['x-idempotency-key'])
    assert.equal(state.resets(), 0)
  }
})
test('late edits survive confirmation and uncertain retries resend the original brief', async () => {
  for (const failFirst of [false, true]) {
    let finish
    const pending = new Promise(resolve => { finish = resolve })
    const state = harness([pending, { body: receipt }, { body: receipt }])
    const first = state.submit()
    state.fields.get('[name="goal"]').value = 'Revised brief not yet sent'
    finish(failFirst ? new Error('network') : { body: receipt })
    await first
    if (failFirst) {
      assert.match(state.fields.get('[data-form-status]').textContent, /Retry sends the original brief/)
      await state.submit()
      assert.equal(state.calls[0].body, state.calls[1].body)
      assert.equal(state.calls[0].headers['x-idempotency-key'], state.calls[1].headers['x-idempotency-key'])
    }
    assert.equal(state.resets(), 0)
    assert.equal(state.fields.get('[name="goal"]').value, 'Revised brief not yet sent')
    assert.match(state.fields.get('[data-form-status]').textContent, /later edits.*have not been sent/)
    await state.submit()
    assert.equal(JSON.parse(state.calls.at(-1).body).goal, 'Revised brief not yet sent')
    assert.notEqual(state.calls.at(-1).headers['x-idempotency-key'], state.calls[0].headers['x-idempotency-key'])
    assert.equal(state.resets(), 1)
  }
})
test('product and company changes survive an original receipt without changing its retry payload', async () => {
  const state = harness([new Error('offline'), { body: receipt }, { body: receipt }], '?product=shop&template=retail')
  state.fields.get('[name="company"]').value = 'Original business'
  await state.submit()
  state.changeProduct('website')
  state.fields.get('[name="company"]').value = 'Revised business'
  await state.submit()
  assert.equal(state.calls[0].body, state.calls[1].body)
  assert.equal(state.resets(), 0)
  assert.equal(state.fields.get('[name="product"]').value, 'website')
  assert.equal(state.fields.get('[name="company"]').value, 'Revised business')
  await state.submit()
  const next = JSON.parse(state.calls[2].body)
  assert.equal(next.product, 'website')
  assert.equal(next.company, 'Revised business')
  assert.equal(next.template, '')
  assert.equal(next.idempotency_key, state.calls[2].headers['x-idempotency-key'])
  assert.notEqual(next.idempotency_key, JSON.parse(state.calls[0].body).idempotency_key)
})
test('valid generated receipt confirms and clears the brief', async () => {
  const state = harness([{ body: receipt }])
  await state.submit()
  assert.equal(state.resets(), 1)
  assert.equal(state.timers.size, 0)
  assert.equal(state.fields.get('[name="idempotency_key"]').value, '')
  assert.match(state.fields.get('[data-form-status]').textContent, /Request received: LEAD-0123456789ABCDEF/)
})

test('confirmed reset restores the default route and clears hidden proof fields', async () => {
  const state = harness([{ body: receipt }], '?product=ecommerce')
  assert.equal(state.fields.get('[name="goal"]').placeholder, 'How can we help?')
  state.fields.set('[name="proof_digest"]', { value: 'synthetic-old-summary' })
  await state.submit()
  assert.equal(state.resets(), 1)
  assert.equal(state.fields.get('[name="product"]').value, 'guide')
  assert.equal(state.fields.get('[name="goal"]').placeholder, 'How can we help?')
  assert.equal(state.fields.get('[name="proof_digest"]').value, '')
  assert.equal(state.calls.length, 1)
})

test('request and response-body stalls expire without accepting late receipts', async () => {
  for (const stalledBody of [false, true]) {
    let finish
    const delayed = new Promise(resolve => { finish = resolve })
    const state = harness([stalledBody ? { body: delayed } : delayed, { body: receipt }])
    const attempt = state.submit()
    await Promise.resolve()
    state.expire()
    await attempt
    assert.equal(state.calls[0].signal.aborted, true)
    assert.equal(state.resets(), 0)
    assert.equal(state.timers.size, 0)
    assert.equal(state.fields.get('button[type="submit"]').disabled, false)
    assert.equal(state.fields.get('[name="goal"]').value, 'Please build my business website')
    const failureMessage = state.fields.get('[data-form-status]').textContent
    finish(stalledBody ? receipt : { body: receipt })
    await new Promise(resolve => setImmediate(resolve))
    assert.equal(state.resets(), 0)
    assert.equal(state.fields.get('[data-form-status]').textContent, failureMessage)
    await state.submit()
    assert.equal(state.resets(), 1)
    assert.equal(state.calls[0].headers['x-idempotency-key'], state.calls[1].headers['x-idempotency-key'])
    assert.equal(state.calls[0].body, state.calls[1].body)
    assert.equal(state.timers.size, 0)
  }
})

test('a second submit while awaiting receipt cannot send another request', async () => {
  let resolveResponse
  const pending = new Promise(resolve => { resolveResponse = resolve })
  const state = harness([pending])
  const first = state.submit()
  await state.submit()
  assert.equal(state.calls.length, 1)
  assert.equal(state.resets(), 0)
  resolveResponse({ body: receipt })
  await first
  assert.equal(state.resets(), 1)
  assert.equal(state.fields.get('button[type="submit"]').disabled, false)
})

test('ambiguous and rejected responses retain brief and reuse the exact retry key', async () => {
  const failures = [
    { body: {} }, { body: null }, { invalidJson: true },
    { body: { ...receipt, status: 'pending' } },
    { body: { ...receipt, request_id: 'confirmed' } },
    { body: { ...receipt, proof_bound: undefined } },
    { ok: false, body: receipt }, new Error('offline'),
  ]
  for (const failure of failures) {
    const state = harness([failure, { body: receipt }])
    await state.submit()
    assert.equal(state.resets(), 0)
    assert.equal(state.fields.get('[name="goal"]').value, 'Please build my business website')
    assert.doesNotMatch(state.fields.get('[data-form-status]').textContent, /Request received/)
    assert.equal(state.fields.get('button[type="submit"]').disabled, false)
    await state.submit()
    assert.equal(state.resets(), 1)
    assert.equal(state.calls.length, 2)
    assert.equal(state.calls[0].headers['x-idempotency-key'], state.calls[1].headers['x-idempotency-key'])
    assert.equal(state.calls[0].body, state.calls[1].body)
    assert.ok(state.calls.every(call => call.url === '/api/contact-submissions'))
  }
})


test('actual business brief handoff preserves Myanmar text and reference through contact retry', async () => {
  const source = readFileSync('showroom/src/products/AssistedDeliveryScope.tsx', 'utf8')
  const submit = source.match(/<form onSubmit=\{event => \{([\s\S]*?)\n    \}\}>/)?.[1]
  assert.ok(submit, 'actual business brief submit handler found')
  for (const product of ['website', 'ecommerce']) {
    const company = '  မြန်မာ ဆိုင် & Co  '
    const description = '  ' + 'မြန်မာ & + # ? '.repeat(180) + '  '
    const reference = ' https://example.invalid/catalog?q=tea&lang=my#items '
    let destination
    runInNewContext(`(() => {${submit}})()`, { company, description, reference, product, onPreparePreview: undefined, URLSearchParams, setHandoffFailed() {},
      event: { preventDefault() {} }, window: { location: { assign: value => { destination = value } } } })
    const url = new URL(destination)
    assert.equal(url.origin + url.pathname, 'https://supermega.dev/contact/')
    assert.equal(url.searchParams.get('company'), null, 'business details stay out of query parameters')
    const goal = description.trim() + '\nExisting page or catalog: ' + reference.trim()
    assert.ok(goal.length < 4000)
    const state = harness([new Error('synthetic lost response'), { body: receipt }], url.search, url.hash)
    assert.equal(state.calls.length, 0)
    assert.equal(state.fields.get('[name="company"]').value, company.trim())
    assert.equal(state.fields.get('[name="goal"]').value, goal)
    assert.equal(state.fields.get('[name="product"]').value, product)
    await state.submit()
    const payload = JSON.parse(state.calls[0].body)
    assert.equal(payload.company, company.trim())
    assert.equal(payload.goal, goal)
    assert.equal(payload.product, product)
    await state.submit()
    assert.equal(state.calls[1].body, state.calls[0].body)
    assert.equal(state.resets(), 1)
  }
})


test('confirmed handoff resets entry guidance only when no later edits remain', async () => {
  for (const edited of [false, true]) {
    const state = harness([new Error('lost response'), { body: receipt }], '?product=website', '#company=Example&goal=Prepare%20our%20website')
    const originalHeading = state.headings.get('[data-contact-heading]').textContent
    await state.submit()
    assert.equal(state.headings.get('[data-contact-heading]').textContent, originalHeading)
    if (edited) state.fields.get('[name="goal"]').value = 'Later unsent brief'
    await state.submit()
    assert.equal(state.calls[0].body, state.calls[1].body)
    assert.equal(state.resets(), edited ? 0 : 1)
    assert.equal(state.headings.get('[data-contact-heading]').textContent, edited ? originalHeading : 'Request received.')
    assert.equal(state.headings.has('[data-contact-copy-heading]'), false)
    if (edited) assert.equal(state.fields.get('[name="goal"]').value, 'Later unsent brief')
    else {
      assert.equal(state.fields.get('button[type="submit"]').textContent, 'Send another enquiry')
      assert.equal(state.headings.get('[data-contact-lede]').textContent, 'Reference: '+receipt.request_id+'. Keep this for follow-up.')
    }
    assert.match(state.fields.get('[data-form-status]').textContent, /Request received: LEAD-/)
  }
})


test('Myanmar brief handoff preserves text and clears the fragment before submission', async () => {
  const company = 'ရွှေမေတ္တာ & Sons + မန္တလေး'
  const description = 'အဝတ်အထည်နှင့် လက်ဆောင်များ\nဈေးနှုန်း ၁၀,၀၀၀ ကျပ် — A&B + #1'
  const reference = 'https://example.invalid/catalog?q=A+B&lang=my#ပစ္စည်း'
  const goal = `${description}\nExisting page or catalog: ${reference}`
  for (const product of ['website', 'ecommerce']) {
    const search = `?product=${product}&source=${product}-brief`
    const hash = '#' + new URLSearchParams({ company, goal }).toString()
    const state = harness([{ body: receipt }], search, hash)
    assert.equal(state.fields.get('[name="company"]').value, company)
    assert.equal(state.fields.get('[name="goal"]').value, goal)
    assert.deepEqual(state.historyCalls, ['/contact/' + search])
    assert.equal(state.location.hash, '')
    assert.equal(state.calls.length, 0)
    await state.submit()
    const payload = JSON.parse(state.calls[0].body)
    assert.equal(payload.company, company)
    assert.equal(payload.goal, goal)
    assert.equal(payload.source_url, 'https://supermega.dev/contact/' + search)
    assert.equal(payload.source_url.includes(company), false)
  }
})


test('a failed second request cannot retain the earlier success heading', async () => {
  const state = harness([{ body: receipt }, new Error('offline'), { body: { ...receipt, request_id: 'LEAD-FEDCBA9876543210' } }])
  await state.submit()
  assert.equal(state.headings.get('[data-contact-heading]').textContent, 'Request received.')
  state.fields.get('[name="goal"]').value = 'A separate new brief'
  await state.submit()
  assert.equal(state.headings.get('[data-contact-heading]').textContent, 'Send another request.')
  assert.match(state.headings.get('[data-contact-lede]').textContent, /^Previous request — Reference: LEAD-0123456789ABCDEF/)
  assert.match(state.fields.get('[data-form-status]').textContent, /could not confirm receipt/)
  assert.notEqual(state.calls[0].headers['x-idempotency-key'], state.calls[1].headers['x-idempotency-key'])
  await state.submit()
  assert.equal(state.calls[1].body, state.calls[2].body)
  assert.equal(state.headings.get('[data-contact-heading]').textContent, 'Request received.')
  assert.match(state.headings.get('[data-contact-lede]').textContent, /^Reference: LEAD-FEDCBA9876543210/)
})

 test('message fields stay directly editable without disclosure panels', () => {
  assert.doesNotMatch(formMarkup, /data-contact-brief|Brief tips|Attached request details|trial-proof-summary/)
  for (const product of ['shop', 'website', 'ecommerce']) {
    const state = harness([], `?product=${product}`, '#company=Example&goal=Prepare%20our%20business')
    state.invalid('goal')
    assert.equal(state.fields.get('[name="company"]').value, 'Example')
    assert.equal(state.fields.get('[name="goal"]').value, 'Prepare our business')
    state.reset()
    assert.equal(state.fields.get('[name="product"]').value, 'guide')
    assert.equal(state.calls.length, 0)
  }
  const incomplete = harness([], '?product=website', '#company=Example')
  assert.equal(incomplete.fields.get('[name="company"]').value, 'Example')
})


test('synthetic business briefs survive service corrections without repeat entry', async () => {
  const briefs = [
    { product: 'shop', company: 'Synthetic Mandalay Grocery', goal: 'One counter, Android tablet, cash sales and a daily close. About 80 products.' },
    { product: 'website', company: 'Synthetic Yangon Salon', goal: 'Show services, opening hours and location. Visitors should call to book. Burmese and English.' },
    { product: 'ecommerce', company: 'Synthetic Gift Store', goal: 'Thirty gifts with sizes and prices. Customers request items for collection; staff confirm availability.' },
  ]
  for (const brief of briefs) {
    const state = harness([{ body: receipt }], `?product=${brief.product}&template=original`, '#' + new URLSearchParams({ company: brief.company, goal: brief.goal }))
    const corrected = brief.product === 'shop' ? 'ecommerce' : 'shop'
    state.changeProduct(corrected)
    assert.equal(state.fields.get('[name="company"]').value, brief.company)
    assert.equal(state.fields.get('[name="goal"]').value, brief.goal)
    assert.equal(state.fields.get('[name="template"]').value, '')
    assert.equal(state.calls.length, 0)
    await state.submit()
    const payload = JSON.parse(state.calls[0].body)
    assert.equal(payload.product, corrected)
    assert.equal(payload.company, brief.company)
    assert.equal(payload.goal, brief.goal)
    assert.equal(payload.template, '')
  }
})

test('legacy intelligence links retain normal contact presentation and source attribution', async () => {
  const receipt = { status: 'ready', request_id: 'LEAD-0123456789ABCDEF', proof_bound: false }
  const baseline = harness([])
  const legacy = harness([{ body: receipt }], '?source=managed-intelligence')
  assert.deepEqual([...legacy.headings], [...baseline.headings])
  assert.equal(legacy.fields.get('button[type="submit"]')?.textContent, baseline.fields.get('button[type="submit"]')?.textContent)
  assert.doesNotMatch(script, /Request managed pilot|Request managed company intelligence/)
  await legacy.submit()
  assert.equal(JSON.parse(legacy.calls[0].body).source_url, 'https://supermega.dev/contact/?source=managed-intelligence')
  assert.match(legacy.fields.get('[data-form-status]').textContent, /Request received/)
})
