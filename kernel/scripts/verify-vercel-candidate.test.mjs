import assert from 'node:assert/strict'
import test from 'node:test'
import { verifyVercelCandidate } from './verify-vercel-candidate.mjs'

const candidate = 'https://kernel-candidate.vercel.app/'
const html = '<title>SuperMega Operations</title><main id="ownerGate"></main>'
const reply = (body, status, type) => `${body}\n${status}\n${type}`

function runner(pathOverride = {}) {
  return async (_command, args) => {
    assert.equal(args[2], 'curl')
    assert.equal(args[4], '--deployment')
    assert.equal(args[5], candidate)
    assert.equal(args.find((value) => value.startsWith('--token='))?.slice(8), 'synthetic')
    const path = args[3]
    const stdout = pathOverride[path] || (path === '/'
      ? reply(html, 200, 'text/html')
      : reply(JSON.stringify({ ok: false, reason: 'unauthorized' }), 401, 'application/json'))
    return { stdout }
  }
}

const verify = (responses) => verifyVercelCandidate(candidate, { token: 'synthetic', runner: runner(responses) })

test('admits the protected console page and auth-gated agent-company route', async () => {
  const result = await verify()
  assert.equal(result.ok, true)
  assert.deepEqual(result.routes, ['/', '/api/agent-company'])
})

test('rejects a non-candidate URL', async () => {
  await assert.rejects(verifyVercelCandidate('https://example.com/', {
    token: 'synthetic', runner: runner(),
  }), /invalid_candidate_url/)
})

test('rejects a misrouted console page', async () => {
  await assert.rejects(verify({ '/': reply('Not Found', 404, 'text/plain') }), /candidate_home_route_invalid/)
})

test('rejects a substituted console page', async () => {
  await assert.rejects(verify({ '/': reply('<title>Other</title>', 200, 'text/html') }), /candidate_home_content_invalid/)
})

test('rejects a misrouted agent-company API', async () => {
  await assert.rejects(verify({
    '/api/agent-company': reply('Not Found', 404, 'text/plain'),
  }), /candidate_company_route_invalid/)
})

test('rejects an API route that loses its auth gate', async () => {
  await assert.rejects(verify({
    '/api/agent-company': reply(JSON.stringify({ ok: true }), 200, 'application/json'),
  }), /candidate_company_route_invalid/)
})

test('does not reveal a Vercel token when a protected request fails', async () => {
  const fakeToken = 'synthetic'
  await assert.rejects(verifyVercelCandidate(candidate, {
    token: fakeToken,
    runner: async () => { throw new Error(fakeToken) },
  }), (error) => error.message === 'candidate_protected_request_failed')
})
