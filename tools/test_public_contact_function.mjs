// Verifies that the retired on-site Contact intake stays absent from the built
// public artifact. Customer contact is an email handoff; these API paths must
// share the exact anonymous not-found contract and expose no function bundle.
import assert from 'node:assert/strict'
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { resolve } from 'node:path'
import './test_retired_contact_notification_minimization.mjs'

const require = createRequire(import.meta.url)
const functionsDir = resolve('.vercel', 'output', 'functions', 'api')
const config = JSON.parse(readFileSync(resolve('.vercel', 'output', 'config.json'), 'utf8'))
let checks = 0

function check(condition, label) {
  checks += 1
  assert.ok(condition, label)
}

const functionNames = readdirSync(functionsDir, { withFileTypes: true })
  .filter(entry => entry.isDirectory())
  .map(entry => entry.name)
  .sort()
check(functionNames.join(',') === 'health.js.func,not-found.js.func', 'contact_retirement_function_set')
check(!existsSync(resolve(functionsDir, 'contact-submissions.js.func')), 'contact_function_bundle_absent')
check(!existsSync(resolve(functionsDir, 'contact-submissions.js.func', 'index.js')), 'contact_handler_absent')
check(!existsSync(resolve(functionsDir, 'contact.js.func')), 'contact_operator_function_absent')
check(!config.routes.some(entry => /contact-submissions/.test(entry.src || '') || /contact-submissions/.test(entry.dest || '')), 'contact_route_absent')

const firstApiMatch = path => config.routes.find(entry => typeof entry.src === 'string' && entry.continue !== true && new RegExp(entry.src).test(path))
const paths = ['/api/contact', '/api/contact-submissions', '/api/contact-submissions/status']
for (const path of paths) check(firstApiMatch(path)?.dest === '/api/not-found.js', `contact_api_routes_to_not_found:${path}`)

const handler = require(resolve(functionsDir, 'not-found.js.func', 'index.js'))
function invoke(path, method = 'GET') {
  const response = {
    statusCode: 0,
    headers: {},
    payload: '',
    setHeader(name, value) { this.headers[String(name).toLowerCase()] = String(value) },
    end(value = '') { this.payload = String(value) },
  }
  handler({ method, url: path, headers: { host: 'supermega.dev', accept: 'application/json' } }, response)
  return response
}

for (const path of paths) {
  for (const method of ['GET', 'POST']) {
    const response = invoke(path, method)
    check(response.statusCode === 404, `contact_api_status:${method}:${path}`)
    check(response.headers['content-type'] === 'application/json; charset=utf-8', `contact_api_content_type:${method}:${path}`)
    check(response.headers['cache-control'] === 'no-store', `contact_api_cache_control:${method}:${path}`)
    check(response.payload === JSON.stringify({ status: 'not_found' }), `contact_api_body:${method}:${path}`)
  }
}

console.log(JSON.stringify({ ok: true, contract: 'supermega_public_contact_retirement', checks }, null, 2))
