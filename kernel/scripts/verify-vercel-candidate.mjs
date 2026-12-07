import { execFile } from 'node:child_process'
import { resolve } from 'node:path'
import { promisify } from 'node:util'
import { fileURLToPath } from 'node:url'

const execFileAsync = promisify(execFile)
const MAX_RESPONSE_BYTES = 512 * 1024

async function protectedRequest(path, base, token, runner) {
  let stdout
  try {
    ({ stdout } = await runner('npx', [
      '--yes', 'vercel@56.1.0', 'curl', path,
      '--deployment', base.href, '--yes', `--token=${token}`,
      '--silent', '--show-error', '--max-time', '20',
      '--write-out', '\\n%{http_code}\\n%{content_type}',
    ], { maxBuffer: MAX_RESPONSE_BYTES + 64 * 1024 }))
  } catch {
    throw new Error('candidate_protected_request_failed')
  }
  const lines = stdout.trimEnd().split('\n')
  const type = lines.pop()
  const status = Number(lines.pop())
  const body = lines.join('\n')
  if (!Number.isInteger(status) || status < 100 || status > 599 || !type
    || Buffer.byteLength(body, 'utf8') > MAX_RESPONSE_BYTES) {
    throw new Error('candidate_response_invalid')
  }
  return { status, type, body }
}

export async function verifyVercelCandidate(baseUrl, options = {}) {
  const base = new URL(baseUrl)
  if (base.protocol !== 'https:' || !/^[a-z0-9-]+\.vercel\.app$/i.test(base.hostname)
    || base.port || base.username || base.password || base.pathname !== '/'
    || base.search || base.hash) {
    throw new Error('invalid_candidate_url')
  }
  const token = options.token ?? process.env.VERCEL_TOKEN
  if (!token) throw new Error('missing_vercel_token')
  const runner = options.runner ?? execFileAsync

  const home = await protectedRequest('/', base, token, runner)
  if (home.status !== 200 || !home.type.includes('text/html')) {
    throw new Error('candidate_home_route_invalid')
  }
  if (!home.body.includes('<title>SuperMega Operations</title>')
    || !home.body.includes('id="ownerGate"')) {
    throw new Error('candidate_home_content_invalid')
  }

  const company = await protectedRequest('/api/agent-company', base, token, runner)
  if (company.status !== 401 || !company.type.includes('application/json')) {
    throw new Error('candidate_company_route_invalid')
  }
  let response
  try {
    response = JSON.parse(company.body)
  } catch {
    throw new Error('candidate_company_body_invalid')
  }
  if (response.ok !== false || response.reason !== 'unauthorized') {
    throw new Error('candidate_company_auth_invalid')
  }
  return { ok: true, contract: 'supermega.kernel-candidate-routes.v1', routes: ['/', '/api/agent-company'] }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    console.log(JSON.stringify(await verifyVercelCandidate(process.env.CANDIDATE_URL)))
  } catch (error) {
    console.error(`kernel_candidate_invalid:${error.message}`)
    process.exitCode = 1
  }
}
