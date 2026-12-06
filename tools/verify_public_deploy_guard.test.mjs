import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { resolve } from 'node:path'
import { runInNewContext } from 'node:vm'
import test from 'node:test'

const root = process.cwd()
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
  ['tools/public_deployment_live_verifier.mjs', 'validatePreviewContact(contact, policy)', 'preview_contact_readiness_not_verified'],
  ['tools/public_preview_profile.mjs', 'contact.accepting !== accepting', 'preview_contact_policy_missing'],
  ['tools/public_preview_profile.mjs', "contact.status !== (accepting ? 'ready' : 'attention')", 'preview_contact_policy_missing'],
  ['tools/public_preview_profile.mjs', "contact.controls?.idempotency !== 'required'", 'preview_contact_policy_missing'],
  ['tools/public_preview_profile.mjs', "contact.controls?.edge_rate_limit !== 'required'", 'preview_contact_policy_missing'],
  ['tools/public_deployment_live_verifier.mjs', 'validatePreviewLinks(homepage, policy, manifest.customerProducts, linkOptions)', 'preview_navigation_consumer_missing'],
  ['tools/public_deployment_live_verifier.mjs', 'validatePreviewLinks(html, policy, manifest.customerProducts,', 'preview_navigation_consumer_missing'],
  ['tools/public_preview_profile.mjs', 'public_preview_production_escape', 'preview_navigation_policy_missing'],
  ['tools/public_preview_profile.mjs', 'public_preview_retired_entry', 'preview_navigation_policy_missing'],
  ['tools/public_preview_profile.mjs', 'public_preview_app_link_unavailable', 'preview_navigation_policy_missing'],
  ['tools/verify_public_release_live.mjs', 'homepage_shop_action_missing', 'live_navigation_contract_missing'],
  ['tools/verify_public_release_live.mjs', 'retired_product_marketed', 'live_navigation_contract_missing'],
  ...['retired_shop_action_present', 'interface_image_reference_missing', 'interface_image_http_error', 'interface_image_content_type_wrong', 'interface_image_invalid', 'interface_image_release_mismatch'].map(token => ['tools/verify_public_release_live.mjs', token, 'live_navigation_contract_missing']),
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
  ['exact SHA check', value => value.replace('[ "$REQUESTED_PREVIEW_COMMIT" != "$GITHUB_SHA" ]', '[ "$REQUESTED_PREVIEW_COMMIT" = "" ]'), 'preview_workflow_missing'],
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
  ['early owner-gate success', value => value.replace('run: |\n          if ! [[ "$REQUESTED_PREVIEW_COMMIT"', 'run: |\n          exit 0\n          if ! [[ "$REQUESTED_PREVIEW_COMMIT"'), 'preview_workflow_digest_wrong'],
  ['disabled requested-SHA gate', value => value.replace('if [ "$REQUESTED_PREVIEW_COMMIT" != "$GITHUB_SHA" ]; then', 'if false && [ "$REQUESTED_PREVIEW_COMMIT" != "$GITHUB_SHA" ]; then'), 'preview_workflow_digest_wrong'],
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
