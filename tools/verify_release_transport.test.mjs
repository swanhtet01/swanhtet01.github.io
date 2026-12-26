import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import test from 'node:test'
import vm from 'node:vm'
const app = await readFile(new URL('./verify_app_release_live.mjs', import.meta.url), 'utf8')
const preview = await readFile(new URL('./public_deployment_live_verifier.mjs', import.meta.url), 'utf8')
const publicSource = await readFile(new URL('./verify_public_release_live.mjs', import.meta.url), 'utf8')
const extract = (s, start, end) => {
  const from = s.indexOf(start)
  assert.notEqual(from, -1, `missing start marker: ${start}`)
  const to = s.indexOf(end, from + start.length)
  assert.notEqual(to, -1, `missing end marker: ${end}`)
  return s.slice(from, to)
}
const stripModuleExports = (source) => source.replace(/^export\s+/gm, '')
const appReleasePath = stripModuleExports(extract(app, 'export function releaseVerificationPath', 'export function verifyCurrentReleaseAssets'))
const appGet = `${appReleasePath}\n${extract(app, 'async function get(', 'const pages = new Map()')}`

test('app fetch rejects redirects without following another release endpoint', async () => {
  let options
  await assert.rejects(vm.runInNewContext(`${appGet}; get('/__release.json', 1)`, {
    protectedPreview: false, baseUrl: 'https://app.supermega.dev', expectedCommit: '', AbortSignal,
    fetch: async (_, opts) => { options = opts; throw Error('redirect rejected') },
  }), /redirect rejected/)
  assert.equal(options.redirect, 'error')
  assert.equal(options.cache, 'no-store')
  assert.equal(options.headers['cache-control'], 'no-cache')
})

test('protected app and public page CLI reads have deadlines and preserve deployment arguments', async () => {
  for (const [code, invocation, publicPreview] of [[appGet, "get('/__release.json', 1)", false], [extract(preview, 'function get(', 'function validateClosedContactJourney'), "get('/__release.json')", true]]) {
    let call
    const value = await vm.runInNewContext(`${code}; ${invocation}`, {
      protectedPreview: true, baseUrl: 'https://candidate.vercel.app', expectedCommit: '', process: {platform:'linux'}, cliEnv:{}, maxAttempts:1,
      execFileSync: (exe,args,options) => { call={exe,args,options};return publicPreview ? 'receipt\n__SUPERMEGA_HTTP_STATUS__:200' : 'receipt' },
    })
    assert.ok(value)
    assert.equal(call.options.timeout,15000)
    assert.equal(call.options.killSignal,'SIGKILL')
    assert.equal(call.args[call.args.indexOf('--deployment')+1],'https://candidate.vercel.app')
    if (publicPreview) {
      assert.ok(call.args.includes('--write-out'))
      assert.ok(call.args.includes('\n__SUPERMEGA_HTTP_STATUS__:%{http_code}'))
    }
  }
})

test('all deployment inspection calls have the same timeout', () => {
  for (const [source, count] of [[app,2],[preview,4]]) {
    const calls=[...source.matchAll(/maxBuffer: 8 \* 1024 \* 1024, timeout: 15000, killSignal: 'SIGKILL'/g)]
    assert.equal(calls.length,count)
  }
})

test('public content fails redirects while explicit redirect probes remain manual', async () => {
  const code=extract(publicSource,'async function request(', 'async function readPage(')
  const seen=[]
  const context={url:path=>`https://supermega.dev${path}`, timeoutMs:15000, AbortSignal, fetch:async (_,options)=>{seen.push(options.redirect);return {status:200}}}
  await vm.runInNewContext(`${code}; request('/__release.json')`,context)
  await vm.runInNewContext("request('/legacy/', {redirect:'manual'})",context)
  assert.deepEqual(seen,['error','manual'])
})
