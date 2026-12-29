import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { resolve } from 'node:path'
import { runInNewContext } from 'node:vm'
import test from 'node:test'

const root = process.cwd()
const previewWorkflow = readFileSync(resolve(root, '.github/workflows/supermega-public-preview.yml'), 'utf8')
const admissionScripts = [...previewWorkflow.matchAll(/^          script: \|\n((?: {12}.*\n)+)/gm)]
  .map(match => match[1].split('\n').map(line => line.slice(12)).join('\n'))
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor
const source = readFileSync(resolve(root, 'tools/verify_public_deploy_guard.mjs'), 'utf8')
  .replace(/^import .* from 'node:(?:crypto|fs|path)'\r?\n/gm, '')

function evaluate(transform = value => value, sourceTransforms = {}) {
  const output = []
  const stopped = new Error('guard_exit')
  let exitCode = 0
  const capture = value => output.push(JSON.parse(value))
  try {
    runInNewContext(source, {
      createHash, existsSync, readdirSync, resolve,
      readFileSync(path, encoding) {
        let value = readFileSync(path, encoding)
        for (const [relativePath, transformSource] of Object.entries(sourceTransforms)) {
          if (resolve(path) === resolve(root, relativePath)) value = transformSource(value)
        }
        if (resolve(path) !== resolve(root, 'package.json')) return value
        const pkg = JSON.parse(value)
        pkg.scripts['public:verify'] = transform(pkg.scripts['public:verify'])
        return JSON.stringify(pkg)
      },
      process: { cwd: () => root, exit(code) { exitCode = code; throw stopped } },
      console: { log: capture, error: capture },
    }, { timeout: 5000 })
  } catch (error) {
    if (error !== stopped) throw error
  }
  return { exitCode, report: output.at(-1) }
}

test('current exact public verification chain passes the actual guard', () => {
  const result = evaluate()
  assert.equal(result.exitCode, 0)
  assert.equal(result.report.ok, true)
})

const exactPull = {
  number: 755,
  state: 'open',
  draft: true,
  merged: false,
  base: { repo: { full_name: 'swanhtet01/swanhtet01.github.io' }, ref: 'main' },
  head: { repo: { full_name: 'swanhtet01/swanhtet01.github.io' }, sha: 'c57ef830865a0d0dcc08755c87ea557797d8d828' },
}

async function runAdmission(pull = exactPull, env = {}) {
  const calls = []
  const github = { rest: { pulls: { get: async (request) => {
    calls.push(request)
    return { data: pull }
  } } } }
  const context = { repo: { owner: 'swanhtet01', repo: 'swanhtet01.github.io' } }
  const process = { env: {
    REQUESTED_PREVIEW_PULL_REQUEST: '755',
    REQUESTED_PREVIEW_COMMIT: exactPull.head.sha,
    ...env,
  } }
  await new AsyncFunction('github', 'context', 'process', admissionScripts[0])(github, context, process)
  return calls
}

test('both admission points use the same read-only exact-head contract', async () => {
  assert.equal(admissionScripts.length, 2)
  assert.equal(admissionScripts[0], admissionScripts[1])
  assert.deepEqual(await runAdmission(), [{ owner: 'swanhtet01', repo: 'swanhtet01.github.io', pull_number: 755 }])
})

for (const [label, pull, error] of [
  ['closed PR', { ...exactPull, state: 'closed' }, 'preview_pull_request_state_wrong'],
  ['ready-for-review PR', { ...exactPull, draft: false }, 'preview_pull_request_state_wrong'],
  ['merged PR', { ...exactPull, merged: true }, 'preview_pull_request_state_wrong'],
  ['wrong PR response', { ...exactPull, number: 754 }, 'preview_pull_request_state_wrong'],
  ['wrong base', { ...exactPull, base: { ...exactPull.base, ref: 'release' } }, 'preview_pull_request_base_wrong'],
  ['fork head', { ...exactPull, head: { ...exactPull.head, repo: { full_name: 'fork/site' } } }, 'preview_pull_request_head_wrong'],
  ['changed head', { ...exactPull, head: { ...exactPull.head, sha: 'a'.repeat(40) } }, 'preview_pull_request_head_wrong'],
]) {
  test(`draft PR admission rejects ${label}`, async () => {
    await assert.rejects(runAdmission(pull), new RegExp(error))
  })
}

test('draft PR admission rejects a non-canonical pull request input before lookup', async () => {
  await assert.rejects(runAdmission(exactPull, { REQUESTED_PREVIEW_PULL_REQUEST: '0755' }), /preview_pull_request_wrong/)
})

for (const command of [
  'node --test --test-concurrency=1 tools/verify_public_release_live.test.mjs',
  'node --test --test-concurrency=1 tools/public_preview_profile.test.mjs',
  'node --test tools/test_public_contact_receipt.mjs',
  'node tools/verify_public_vercel_artifact_budget.mjs',
  'npm run hq:verify',
]) {
  test(`removing ${command} remains blocked`, () => {
    const result = evaluate(value => value.split(' && ').filter(part => part !== command).join(' && '))
    assert.equal(result.exitCode, 1)
    assert.equal(result.report.ok, false)
    assert.ok(result.report.failures.includes('package_script_drift:public:verify'))
  })
}

for (const [path, token, failure] of [
  ['tools/public_deployment_live_verifier.mjs', 'validatePreviewContact(contact)', 'preview_contact_readiness_not_verified'],
  ['tools/public_preview_profile.mjs', "contact?.status !== 'not_found'", 'preview_contact_policy_missing'],
  ['tools/public_preview_profile.mjs', 'Object.keys(contact).length !== 1', 'preview_contact_policy_missing'],
  ['tools/public_preview_profile.mjs', 'public_preview_mailto_unavailable', 'preview_contact_policy_missing'],
  ['tools/public_deployment_live_verifier.mjs', 'validatePreviewLinks(homepage, policy, manifest.customerProducts, linkOptions)', 'preview_navigation_consumer_missing'],
  ['tools/public_deployment_live_verifier.mjs', 'validatePreviewLinks(html, policy, manifest.customerProducts,', 'preview_navigation_consumer_missing'],
  ['tools/public_preview_profile.mjs', 'public_preview_production_escape', 'preview_navigation_policy_missing'],
  ['tools/public_preview_profile.mjs', 'public_preview_retired_entry', 'preview_navigation_policy_missing'],
  ['tools/public_preview_profile.mjs', 'public_preview_app_link_unavailable', 'preview_navigation_policy_missing'],
  ['tools/verify_public_release_live.mjs', 'homepage_shop_action_missing', 'live_navigation_contract_missing'],
  ['tools/verify_public_release_live.mjs', 'retired_product_marketed', 'live_navigation_contract_missing'],
  ...['retired_shop_action_present', 'landing_closed_intake_boundary_missing', 'closed_intake_link_present',
    'contact_intake_surface_present', 'public_response_promise_present', 'privacy_intake_surface_present',
    'interface_image_reference_missing', 'interface_image_http_error', 'interface_image_content_type_wrong',
    'interface_image_invalid', 'interface_image_release_mismatch'].map(token => ['tools/verify_public_release_live.mjs', token, 'live_navigation_contract_missing']),
]) {
  test(`removing ${token} remains blocked`, () => {
    const result = evaluate(value => value, { [path]: value => {
      assert.ok(value.includes(token), 'adversarial mutation must match current source')
      return value.replaceAll(token, 'REMOVED_CONTRACT')
    } })
    assert.equal(result.exitCode, 1)
    assert.ok(result.report.failures.some(value => value.startsWith(failure)))
  })
}

for (const [path, token] of [
  ['tools/verify_public_preview_live.mjs', "verifyPublicDeployment({ kind: 'preview' })"],
  ['tools/verify_public_production_candidate_live.mjs', "verifyPublicDeployment({ kind: 'production-candidate' })"],
  ['tools/public_deployment_live_verifier.mjs', "if (kind === 'preview') validatePreviewDeployment(deployment, expectedDeployment)"],
  ['tools/public_deployment_live_verifier.mjs', 'else validateProductionCandidateDeployment(deployment, expectedDeployment)'],
  ['tools/public_preview_profile.mjs', "deployment.target !== 'production'"],
]) {
  test(`removing candidate split token ${token} remains blocked`, () => {
    const result = evaluate(value => value, { [path]: value => value.replace(token, 'REMOVED_CANDIDATE_SPLIT') })
    assert.equal(result.exitCode, 1)
    assert.ok(result.report.failures.includes('public_candidate_target_split_missing'))
  })
}

test('dead production-mode text cannot hide a Preview-mode production wrapper', () => {
  const result = evaluate(value => value, { 'tools/verify_public_production_candidate_live.mjs': value =>
    `${value.replace("verifyPublicDeployment({ kind: 'production-candidate' })", "verifyPublicDeployment({ kind: 'preview' })")}\n// verifyPublicDeployment({ kind: 'production-candidate' })\n` })
  assert.equal(result.exitCode, 1)
  assert.ok(result.report.failures.includes('public_candidate_target_split_missing'))
})

for (const [label, transformSource, failure] of [
  ['pull request input', value => value.replace('      preview_pull_request:\n', '      removed_input:\n'), 'preview_workflow_missing'],
  ['canonical controller identity', value => value.replace("github.workflow_sha == github.sha", 'true'), 'preview_workflow_missing'],
  ['read-only pull request permission', value => value.replace('pull-requests: read', 'pull-requests: write'), 'preview_workflow_missing'],
  ['first draft PR admission', value => value.replace('Admit exact open draft PR head', 'Removed first draft PR admission'), 'preview_workflow_pr_revalidation_order_wrong'],
  ['second draft PR admission', value => value.replace('Revalidate exact open draft PR head before deploy', 'Removed second draft PR admission'), 'preview_workflow_pr_revalidation_order_wrong'],
  ['exact PR response check', value => value.replaceAll('pull.number !== pullNumber', 'false'), 'preview_workflow_missing'],
  ['open PR state check', value => value.replaceAll("pull.state !== 'open'", 'false'), 'preview_workflow_missing'],
  ['draft PR state check', value => value.replaceAll('pull.draft !== true', 'false'), 'preview_workflow_missing'],
  ['unmerged PR state check', value => value.replaceAll('pull.merged !== false', 'false'), 'preview_workflow_missing'],
  ['same-repository main base check', value => value.replaceAll("pull.base?.repo?.full_name !== repository || pull.base?.ref !== 'main'", 'false'), 'preview_workflow_missing'],
  ['same-repository exact head check', value => value.replaceAll('pull.head?.repo?.full_name !== repository || pull.head?.sha !== process.env.REQUESTED_PREVIEW_COMMIT', 'false'), 'preview_workflow_missing'],
  ['read-only PR lookup', value => value.replace('github.rest.pulls.get', 'github.rest.pulls.update'), 'preview_workflow_github_api_not_read_only'],
  ['second read-only PR lookup', value => value.replaceAll('github.rest.pulls.get', 'github.rest.pulls.update'), 'preview_workflow_github_api_not_read_only'],
  ['rerun actor check', value => value.replace('[ "$PREVIEW_TRIGGERING_ACTOR" != "swanhtet01" ]', '[ "$PREVIEW_TRIGGERING_ACTOR" = "" ]'), 'preview_workflow_missing'],
  ['post-checkout SHA comparison', value => value.replace('[ "$ACTUAL_SHA" != "$REQUESTED_PREVIEW_COMMIT" ]', '[ "$ACTUAL_SHA" = "" ]'), 'preview_workflow_missing'],
  ['project protection read', value => value.replace('node tools/verify_vercel_project_state.mjs public', 'node removed-project-state-check'), 'preview_workflow_missing'],
  ['linked project receipt check', value => value.replace('node tools/verify_public_preview_project_link.mjs', 'node removed-project-link-check'), 'preview_workflow_missing'],
  ['strict Preview verifier', value => value.replace('node tools/verify_public_preview_live.mjs', 'node removed-preview-verifier'), 'preview_workflow_missing'],
  ['explicit Preview profile', value => value.replace('PUBLIC_PREVIEW_PROFILE: production-contract', 'PUBLIC_PREVIEW_PROFILE: removed'), 'preview_workflow_missing'],
  ['Preview deployment ID', value => value.replace('PUBLIC_PREVIEW_DEPLOYMENT_ID: ${{ steps.inspect.outputs.deployment_id }}', 'PUBLIC_PREVIEW_DEPLOYMENT_ID: removed'), 'preview_workflow_missing'],
  ['Preview deployment ID output', value => value.replace("printf 'deployment_id=%s\\n' \"$DEPLOYMENT_ID\" >> \"$GITHUB_OUTPUT\"", 'echo removed-deployment-id-output'), 'preview_workflow_missing'],
  ['production target injection', value => value.replace('--target=preview', '--prod'), 'preview_workflow_can_target_production'],
  ['second dynamic target', value => value.replace('--target=preview --yes', '--target=preview --target="$DEPLOY_TARGET" --yes'), 'preview_workflow_deploy_shape_wrong'],
  ['second pull environment', value => value.replace('--environment=preview --token', '--environment=preview --environment=staging --token'), 'preview_workflow_pull_shape_wrong'],
  ['automatic trigger injection', value => value.replace('  workflow_dispatch:', '  workflow_dispatch:\n  push:'), 'preview_workflow_has_automatic_trigger'],
  ['workflow-run trigger injection', value => value.replace('  workflow_dispatch:', '  workflow_dispatch:\n  workflow_run:'), 'preview_workflow_trigger_surface_wrong'],
  ['promotion injection', value => `${value}\n# npx --yes vercel@56.1.0 promote candidate\n`, 'preview_workflow_has_forbidden_provider_action'],
  ['extra provider API command', value => `${value}\n# npx --yes vercel@56.1.0 api /v9/projects/other --raw\n`, 'preview_workflow_provider_command_surface_wrong'],
  ['mutating project API method', value => value.replace('--raw --token="$VERCEL_TOKEN" | node tools/verify_vercel_project_state.mjs public', '--raw --method DELETE --token="$VERCEL_TOKEN" | node tools/verify_vercel_project_state.mjs public'), 'preview_workflow_api_not_read_only'],
  ['ignored project protection failure', value => value.replace('node tools/verify_vercel_project_state.mjs public', 'node tools/verify_vercel_project_state.mjs public || true'), 'preview_workflow_can_ignore_failure'],
  ['unknown provider mutation', value => `${value}\n# npx --yes vercel@56.1.0 project rm supermega-public\n`, 'preview_workflow_provider_command_surface_wrong'],
  ['different provider CLI version', value => `${value}\n# npx --yes vercel@56.1.1 project rm supermega-public\n`, 'preview_workflow_provider_command_surface_wrong'],
  ['direct provider REST write', value => `${value}\n# curl -X DELETE https://api.vercel.com/v9/projects/example\n`, 'preview_workflow_has_unapproved_network_client'],
  ['linked project selector drift', value => value.replace('VERCEL_PROJECT_ID: prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR', 'VERCEL_PROJECT_ID: prj_wrong'), 'preview_workflow_missing'],
  ['public project identity drift', value => value.replaceAll('prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR', 'prj_wrong'), 'preview_workflow_missing'],
  ['quoted workflow-run trigger', value => value.replace('  workflow_dispatch:', '  workflow_dispatch:\n  "workflow_run":'), 'preview_workflow_digest_wrong'],
  ['short-form npx provider command', value => `${value}\n# npx -y vercel@56.1.1 project rm supermega-public\n`, 'preview_workflow_digest_wrong'],
  ['npm-exec provider command', value => `${value}\n# npm exec --yes --package=vercel -- vercel project rm supermega-public\n`, 'preview_workflow_digest_wrong'],
  ['bunx provider command', value => `${value}\n# bunx vercel project rm supermega-public\n`, 'preview_workflow_digest_wrong'],
  ['early owner-gate success', value => value.replace('run: |\n          if ! [[ "$REQUESTED_PREVIEW_PULL_REQUEST"', 'run: |\n          exit 0\n          if ! [[ "$REQUESTED_PREVIEW_PULL_REQUEST"'), 'preview_workflow_digest_wrong'],
  ['disabled PR-number syntax gate', value => value.replace('if ! [[ "$REQUESTED_PREVIEW_PULL_REQUEST" =~ ^[1-9][0-9]*$ ]]; then', 'if false; then'), 'preview_workflow_digest_wrong'],
  ['disabled rerun-actor gate', value => value.replace('if [ "$PREVIEW_TRIGGERING_ACTOR" != "swanhtet01" ]; then', 'if false && [ "$PREVIEW_TRIGGERING_ACTOR" != "swanhtet01" ]; then'), 'preview_workflow_digest_wrong'],
  ['removed confirmation comparison', value => value.replace('if [ "$PREVIEW_CONFIRMATION" != "DEPLOY SUPERMEGA PUBLIC PREVIEW" ]; then', 'if false; then'), 'preview_workflow_digest_wrong'],
  ['dead linked-project gate', value => value.replace('run: node tools/verify_public_preview_project_link.mjs', 'run: if false; then node tools/verify_public_preview_project_link.mjs; fi'), 'preview_workflow_digest_wrong'],
]) {
  test(`Preview workflow rejects ${label}`, () => {
    const result = evaluate(value => value, { '.github/workflows/supermega-public-preview.yml': transformSource })
    assert.equal(result.exitCode, 1)
    assert.ok(result.report.failures.some(value => value.startsWith(failure)), JSON.stringify(result.report))
  })
}

test('production workflow cannot fall back to the strict Preview verifier', () => {
  const result = evaluate(value => value, { '.github/workflows/supermega-public-release.yml': value =>
    value.replace('node tools/verify_public_production_candidate_live.mjs', 'node tools/verify_public_preview_live.mjs') })
  assert.equal(result.exitCode, 1)
  assert.ok(result.report.failures.includes('production_workflow_uses_preview_verifier'))
})

test('production workflow cannot hide an indirect Preview verifier behind dead production text', () => {
  const result = evaluate(value => value, { '.github/workflows/supermega-public-release.yml': value =>
    value.replace('run: node tools/verify_public_production_candidate_live.mjs', 'run: node "${CANDIDATE_VERIFIER:-tools/verify_public_preview_live.mjs}" # node tools/verify_public_production_candidate_live.mjs') })
  assert.equal(result.exitCode, 1)
  assert.ok(result.report.failures.includes('production_workflow_candidate_verifier_wrong'))
})
