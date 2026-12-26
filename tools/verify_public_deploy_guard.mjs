import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { resolve } from 'node:path'
import { createHash } from 'node:crypto'

const root = process.cwd()
const read = (path) => readFileSync(resolve(root, path), 'utf8').replaceAll('\r\n', '\n')
const manifest = JSON.parse(read('site-manifest.json'))
const packageJson = JSON.parse(read('package.json'))
const vercelConfig = JSON.parse(read('vercel.json'))
const releaseWorkflow = read('.github/workflows/supermega-public-release.yml')
const previewWorkflow = read('.github/workflows/supermega-public-preview.yml')
const ciWorkflow = read('.github/workflows/showroom-ci.yml')
const healthWorkflow = read('.github/workflows/supermega-public-live-health.yml')
const previewVerifier = read('tools/verify_public_preview_live.mjs')
const productionCandidateVerifier = read('tools/verify_public_production_candidate_live.mjs')
const deploymentVerifier = read('tools/public_deployment_live_verifier.mjs')
const previewProfile = read('tools/public_preview_profile.mjs')
const liveVerifier = read('tools/verify_public_release_live.mjs')
const rollbackResolver = read('tools/resolve_vercel_rollback_target.mjs')
const firewallVerifier = read('tools/verify_public_firewall_state.mjs')
const publicGenerator = read('tools/create_public_vercel_output.mjs')
const releaseWrapper = read('tools/deploy_website_actions.ps1')
const localMachine = read('tools/supermega_machine.ps1')
const localControlServer = read('tools/serve_solution.py')
const denyScript = read('tools/deny_stale_public_deploy.mjs')
const failures = []
const exactPreviewVerifier = "import { verifyPublicDeployment } from './public_deployment_live_verifier.mjs'\n\nconst report = await verifyPublicDeployment({ kind: 'preview' })\nconsole.log(JSON.stringify(report, null, 2))\n"
const exactProductionCandidateVerifier = "import { verifyPublicDeployment } from './public_deployment_live_verifier.mjs'\n\nconst report = await verifyPublicDeployment({ kind: 'production-candidate' })\nconsole.log(JSON.stringify(report, null, 2))\n"
const previewWorkflowDigest = createHash('sha256').update(previewWorkflow).digest('hex')
if (previewWorkflowDigest !== 'a0e57837142bbc4259dffcc3ec5fc40cb64fdd45cc74236c8b960880d65e8d0d') failures.push('preview_workflow_digest_wrong')
const prBlocks = [...ciWorkflow.matchAll(/^  pull_request:\n([\s\S]*?)(?=^  \S|^\S|$(?![\s\S]))/gm)]
const allPullRequests = prBlocks.length === 1 && prBlocks[0][0] === '  pull_request:\n    types: [opened, synchronize, reopened, ready_for_review]\n'
if (!allPullRequests) failures.push('ci_must_review_all_pull_requests')

function requireToken(text, token, label) {
  if (!text.includes(token)) failures.push(`${label}:${token}`)
}

if (manifest.release?.sourceBranch !== 'main') failures.push('manifest_release_source_not_main')
if (manifest.release?.workflow !== '.github/workflows/supermega-public-release.yml') failures.push('manifest_release_workflow_drift')
if (manifest.release?.productionDomain !== 'https://supermega.dev') failures.push('manifest_release_domain_drift')
if (existsSync(resolve(root, '.github/workflows/supermega-public-deploy.yml'))) failures.push('competing_public_deploy_workflow_present')
const retiredReleasePaths = [
  'tools/run_vercel_release_gate.ps1',
  'tools/deploy_supermega_gcp.ps1',
  'tools/deploy_showroom_cloud_run.ps1',
  'tools/cloudrun_preflight.ps1',
]
for (const path of retiredReleasePaths) {
  if (existsSync(resolve(root, path))) failures.push(`legacy_release_bypass_present:${path}`)
  if (!allPullRequests) failures.push(`legacy_release_path_not_watched:${path}`)
}
if (!allPullRequests) failures.push('local_control_server_not_watched')
if (localControlServer.includes('/api/cloud/deployments/production') || localControlServer.includes('_run_production_deploy') || localControlServer.includes('command.append("--prod")') || localControlServer.includes('vercel deploy --prebuilt --prod')) failures.push('local_production_deploy_endpoint_present')
if (vercelConfig.git?.deploymentEnabled !== false) failures.push('native_git_deployments_not_disabled')
if (!deploymentVerifier.includes('validatePreviewContact(contact)')
  || !deploymentVerifier.includes("from './public_preview_profile.mjs'")) failures.push('preview_contact_readiness_not_verified')
for (const token of ["contact?.status !== 'not_found'", 'Object.keys(contact).length !== 1',
  'public_preview_contact_posture_wrong', 'public_preview_mailto_unavailable']) {
  requireToken(previewProfile, token, 'preview_contact_policy_missing')
}
if (!deploymentVerifier.includes('deployment_function_surface_wrong')) failures.push('preview_function_inventory_not_verified')
if (!deploymentVerifier.includes('const maxAttempts = 6') || !deploymentVerifier.includes('protected_preview_retry:')) failures.push('preview_propagation_retry_missing')
for (const token of ['validatePreviewLinks(homepage, policy, manifest.customerProducts, linkOptions)',
  'validatePreviewLinks(html, policy, manifest.customerProducts,']) {
  requireToken(deploymentVerifier, token, 'preview_navigation_consumer_missing')
}
for (const token of ['public_preview_app_link_unavailable', 'public_preview_production_escape',
  'public_preview_retired_entry']) {
  requireToken(previewProfile, token, 'preview_navigation_policy_missing')
}
for (const token of ['homepage_shop_action_missing', 'retired_shop_action_present', 'landing_closed_intake_boundary_missing',
  'closed_intake_link_present', 'contact_intake_surface_present', 'public_response_promise_present',
  'privacy_intake_surface_present',
  'retired_product_marketed', 'retired_product_boundary_missing',
  'interface_image_reference_missing', 'interface_image_http_error',
  'interface_image_content_type_wrong', 'interface_image_invalid', 'interface_image_release_mismatch']) {
  requireToken(liveVerifier, token, 'live_navigation_contract_missing')
}
// The retired ops endpoints (for example /api/pipeline-control/status) must stay
// pinned to 404 {"status":"not_found"} in the live health contract — never the
// retired ops-key 401 — so the mismatch cannot silently reappear.
if (!liveVerifier.includes('retired_api_status_wrong') || !liveVerifier.includes('retired_api_body_wrong') || !liveVerifier.includes('/api/pipeline-control/status')) failures.push('retired_api_live_contract_missing')
if (deploymentVerifier.includes("'--silent'") || deploymentVerifier.includes("'--show-error'") || deploymentVerifier.includes("'--location'")) failures.push('preview_verifier_uses_platform_specific_curl_flags')
if (deploymentVerifier.includes("'--token'") || !deploymentVerifier.includes('protected_preview_inspect_failed:') || !deploymentVerifier.includes('process.env.VERCEL_TOKEN')) failures.push('preview_verifier_credential_handling_unsafe')
if (previewVerifier !== exactPreviewVerifier
  || productionCandidateVerifier !== exactProductionCandidateVerifier
  || !deploymentVerifier.includes("if (kind === 'preview') validatePreviewDeployment(deployment, expectedDeployment)")
  || !deploymentVerifier.includes('else validateProductionCandidateDeployment(deployment, expectedDeployment)')
  || !previewProfile.includes("deployment.target !== 'production'")) failures.push('public_candidate_target_split_missing')
if (!rollbackResolver.includes("mode === 'alias'") || !rollbackResolver.includes("mode === 'deployment'") || !rollbackResolver.includes("state.projectId !== expectedProjectId") || !rollbackResolver.includes("nestedDeploymentId !== deploymentId") || !rollbackResolver.includes("state.id !== expectedDeploymentId") || !rollbackResolver.includes("state.target !== 'production'") || !rollbackResolver.includes("state.readyState !== 'READY'")) failures.push('rollback_alias_resolver_incomplete')
for (const token of ['SUPERMEGA_CONTACT_IDEMPOTENCY_SECRET', 'idempotency_key_required', 'rate_limited', 'resolution=ignore-duplicates,return=representation', "'idempotency-key'"]) {
  if (!publicGenerator.includes(token)) failures.push(`contact_abuse_control_missing:${token}`)
}
for (const token of ['SuperMega contact intake - 5 per 10 minutes', "rateLimit?.window !== 600", "rateLimit?.limit !== 5", "JSON.stringify(['ip'])"]) {
  if (!firewallVerifier.includes(token)) failures.push(`firewall_verifier_missing:${token}`)
}

for (const [name, expected] of Object.entries({
  build: 'npm run public:build',
  'vercel:guard': 'node tools/verify_public_deploy_guard.mjs',
  'vercel:deploy': 'node tools/deny_stale_public_deploy.mjs',
  'vercel:deploy:prod': 'node tools/deny_stale_public_deploy.mjs',
  'public:build': 'node tools/create_public_vercel_output.mjs',
  'public:verify': 'node tools/verify_public_vercel_artifact_budget.mjs && node tools/verify_public_vercel_output.mjs && node --test tools/product_visibility.test.mjs && node --test --test-concurrency=1 tools/verify_public_release_live.test.mjs && node --test --test-concurrency=1 tools/public_preview_profile.test.mjs && node tools/test_public_contact_function.mjs && node --test tools/test_public_contact_receipt.mjs && node tools/test_public_retired_api_function.mjs && node tools/test_public_landing_pages.mjs && npm run vercel:contracts:test && npm run hq:verify',
  'public:prebuilt': 'npm run public:build && npm run public:verify',
  'public:verify:live': 'node tools/verify_public_release_live.mjs',
  'deploy:public:prod': 'node tools/deny_stale_public_deploy.mjs',
})) {
  if (packageJson.scripts?.[name] !== expected) failures.push(`package_script_drift:${name}`)
}

for (const token of [
  'group: supermega-coordinated-production',
  "if: ${{ github.ref == 'refs/heads/main' && github.repository == 'swanhtet01/swanhtet01.github.io' }}",
  'workflow_dispatch:',
  'release_commit:',
  'confirmation:',
  'REQUESTED_RELEASE_COMMIT: ${{ inputs.release_commit }}',
  'RELEASE_CONFIRMATION: ${{ inputs.confirmation }}',
  'RELEASE_ACTOR: ${{ github.actor }}',
  '[ "$RELEASE_ACTOR" != "swanhtet01" ]',
  'VERCEL_PROJECT_ID: prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR',
  'APP_VERCEL_PROJECT_ID: prj_1GAMPH8qlSAXno5BhO1wkYx1jkGG',
  'npx --yes vercel@56.1.0 pull',
  'npm run public:prebuilt',
  'tools/resolve_vercel_rollback_target.mjs',
  'api "/now/aliases/app.supermega.dev" --raw',
  'api "/now/aliases/supermega.dev" --raw',
  'resolve_vercel_rollback_target.mjs alias app.supermega.dev prj_1GAMPH8qlSAXno5BhO1wkYx1jkGG',
  'resolve_vercel_rollback_target.mjs alias supermega.dev prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR',
  'read -r PREVIOUS_URL PREVIOUS_ID',
  'resolve_vercel_rollback_target.mjs deployment "$PREVIOUS_URL" "$PREVIOUS_ID"',
  'npx --yes vercel@56.1.0 deploy --prebuilt',
  'deploy --prebuilt --prod --skip-domain --yes',
  'npx --yes vercel@56.1.0 inspect',
  'node tools/verify_app_release_live.mjs',
  'node tools/verify_public_production_candidate_live.mjs',
  'node tools/verify_vercel_project_state.mjs public',
  'node tools/verify_vercel_project_state.mjs app',
  '/v9/projects/$PUBLIC_VERCEL_PROJECT_ID/domains?teamId=$VERCEL_ORG_ID',
  '/v9/projects/$APP_VERCEL_PROJECT_ID/domains?teamId=$VERCEL_ORG_ID',
  'node tools/verify_vercel_domain_state.mjs public',
  'node tools/verify_vercel_domain_state.mjs app',
  '/v10/projects/$PUBLIC_VERCEL_PROJECT_ID/env?teamId=$VERCEL_ORG_ID',
  '/v10/projects/$APP_VERCEL_PROJECT_ID/env?teamId=$VERCEL_ORG_ID',
  'node tools/verify_vercel_environment_state.mjs public',
  'node tools/verify_vercel_environment_state.mjs app',
  'node tools/verify_public_firewall_state.mjs',
  '/v1/security/firewall/config/active?',
  'npx --yes vercel@56.1.0 promote',
  'npx --yes vercel@56.1.0 rollback',
  'EXPECTED_RELEASE_COMMIT:',
  'EXPECTED_OPERATING_MODE:',
  'npm run public:verify:live',
  'githubCommitRef=${{ github.ref_name }}',
]) requireToken(releaseWorkflow, token, 'release_workflow_missing')
if (/^\s*push:/m.test(releaseWorkflow)) failures.push('release_workflow_has_automatic_push_trigger')
const productionCandidateStep = releaseWorkflow.split('      - name: Verify isolated production candidate content\n')[1]?.split('      - name:')[0] || ''
const productionCandidateRunLines = productionCandidateStep.split('\n').map(line => line.trim()).filter(line => line.startsWith('run:'))
if (releaseWorkflow.includes('verify_public_preview_live.mjs')) failures.push('production_workflow_uses_preview_verifier')
if (JSON.stringify(productionCandidateRunLines) !== JSON.stringify(['run: node tools/verify_public_production_candidate_live.mjs'])) failures.push('production_workflow_candidate_verifier_wrong')

const orderedReleaseSteps = [
  'Enforce exact app runtime database and RLS gate',
  'Deploy isolated app production candidate',
  'Inspect and verify app candidate',
  'Capture current production rollback target',
  'Deploy isolated production candidate',
  'Inspect candidate deployment',
  'Verify isolated production candidate content',
  'Verify candidate release identity barrier',
  'Promote the verified app artifact',
  'Promote the verified artifact',
  'Verify production aliases and exact release',
  'Verify production project controls',
  'Roll back a failed production verification',
]
const releasePositions = orderedReleaseSteps.map((step) => releaseWorkflow.indexOf(step))
if (!releasePositions.every((position) => position >= 0) || !releasePositions.every((position, index) => index === 0 || position > releasePositions[index - 1])) failures.push('public_release_steps_out_of_order')
if (releaseWorkflow.includes('ls supermega-public --environment production')) failures.push('rollback_target_can_select_unaliased_candidate')

for (const token of [
  'name: SuperMega Public - Protected Preview QA',
  'workflow_dispatch:',
  'preview_pull_request:',
  'preview_commit:',
  'confirmation:',
  "if: ${{ github.ref == 'refs/heads/main' && github.repository == 'swanhtet01/swanhtet01.github.io' && github.workflow_ref == 'swanhtet01/swanhtet01.github.io/.github/workflows/supermega-public-preview.yml@refs/heads/main' && github.workflow_sha == github.sha }}",
  'environment: public-preview',
  'pull-requests: read',
  'REQUESTED_PREVIEW_PULL_REQUEST: ${{ inputs.preview_pull_request }}',
  'REQUESTED_PREVIEW_COMMIT: ${{ inputs.preview_commit }}',
  'PREVIEW_CONFIRMATION: ${{ inputs.confirmation }}',
  'PREVIEW_ACTOR: ${{ github.actor }}',
  'PREVIEW_TRIGGERING_ACTOR: ${{ github.triggering_actor }}',
  '[ "$PREVIEW_ACTOR" != "swanhtet01" ]',
  '[ "$PREVIEW_TRIGGERING_ACTOR" != "swanhtet01" ]',
  'actions/github-script@ed597411d8f924073f98dfc5c65a23a2325f34cd',
  'github.rest.pulls.get',
  'pull.number !== pullNumber',
  "pull.state !== 'open'",
  'pull.draft !== true',
  'pull.merged !== false',
  "pull.base?.repo?.full_name !== repository || pull.base?.ref !== 'main'",
  'pull.head?.repo?.full_name !== repository || pull.head?.sha !== process.env.REQUESTED_PREVIEW_COMMIT',
  'ref: ${{ inputs.preview_commit }}',
  'persist-credentials: false',
  'ACTUAL_SHA="$(git rev-parse HEAD)"',
  '[ "$ACTUAL_SHA" != "$REQUESTED_PREVIEW_COMMIT" ]',
  'VERCEL_ORG_ID: team_wI4l7ZgSxcEztQPSlCCYVeJ5',
  'VERCEL_PROJECT_ID: prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR',
  'PUBLIC_PREVIEW_PROJECT_ID: prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR',
  'pull --yes --environment=preview',
  'node tools/verify_public_preview_project_link.mjs',
  'api "/v9/projects/$PUBLIC_PREVIEW_PROJECT_ID?teamId=$VERCEL_ORG_ID" --raw',
  'node tools/verify_vercel_project_state.mjs public',
  'SUPERMEGA_RELEASE_COMMIT: ${{ inputs.preview_commit }}',
  'npm run public:prebuilt',
  'deploy --prebuilt --target=preview --yes',
  'githubCommitSha=${{ inputs.preview_commit }}',
  'inspect "$PUBLIC_BASE_URL" --format=json',
  "printf 'deployment_id=%s\\n' \"$DEPLOYMENT_ID\" >> \"$GITHUB_OUTPUT\"",
  'PUBLIC_PREVIEW_DEPLOYMENT_ID: ${{ steps.inspect.outputs.deployment_id }}',
  'PUBLIC_PREVIEW_PROFILE: production-contract',
  'EXPECTED_RELEASE_COMMIT: ${{ inputs.preview_commit }}',
  'node tools/verify_public_preview_live.mjs',
]) requireToken(previewWorkflow, token, 'preview_workflow_missing')
if ((previewWorkflow.match(/vercel@56\.1\.0 deploy --prebuilt --target=preview --yes/g) || []).length !== 1) failures.push('preview_workflow_deploy_shape_wrong')
const previewVercelCommands = [...previewWorkflow.matchAll(/\b(?:npx(?:[ \t]+--yes)?|npm[ \t]+exec|pnpm[ \t]+dlx|yarn[ \t]+dlx)[ \t]+(?:vercel|vc)(?:@[^\s"'()]+)?[ \t]+(?:--[ \t]+)?[a-z][a-z-]*/g)].map(match => match[0])
const exactPreviewProjectRead = 'npx --yes vercel@56.1.0 api "/v9/projects/$PUBLIC_PREVIEW_PROJECT_ID?teamId=$VERCEL_ORG_ID" --raw --token="$VERCEL_TOKEN" | node tools/verify_vercel_project_state.mjs public'
const previewApiLines = previewWorkflow.split('\n').map(line => line.trim()).filter(line => line.includes('vercel@56.1.0 api '))
const exactPreviewPull = 'npx --yes vercel@56.1.0 pull --yes --environment=preview --token="$VERCEL_TOKEN"'
const previewPullLines = previewWorkflow.split('\n').map(line => line.trim()).filter(line => line.includes('vercel@56.1.0 pull '))
const exactPreviewDeploy = 'DEPLOYMENT_URL="$(npx --yes vercel@56.1.0 deploy --prebuilt --target=preview --yes --token="$VERCEL_TOKEN" --meta "githubCommitSha=${{ inputs.preview_commit }}" --meta "githubCommitRef=${{ github.ref_name }}")"'
const previewDeployLines = previewWorkflow.split('\n').map(line => line.trim()).filter(line => line.includes('vercel@56.1.0 deploy '))
const previewTriggerBlock = previewWorkflow.match(/^on:\n([\s\S]*?)^permissions:/m)?.[1] || ''
const previewTriggers = [...previewTriggerBlock.matchAll(/^  ([a-z_]+):/gm)].map(match => match[1])
const previewGithubRestCalls = [...previewWorkflow.matchAll(/github\.rest\.[A-Za-z0-9_.]+/g)].map(match => match[0])
if (JSON.stringify(previewVercelCommands) !== JSON.stringify([
  'npx --yes vercel@56.1.0 pull', 'npx --yes vercel@56.1.0 api',
  'npx --yes vercel@56.1.0 deploy', 'npx --yes vercel@56.1.0 inspect',
])
  || (previewWorkflow.match(/vercel@56\.1\.0/g) || []).length !== 4
  || (previewWorkflow.match(/vercel@56\.1\.0 pull --yes --environment=preview/g) || []).length !== 1
  || (previewWorkflow.match(/vercel@56\.1\.0 api /g) || []).length !== 1
  || (previewWorkflow.match(/vercel@56\.1\.0 inspect /g) || []).length !== 1
  || /(?:^|[;&|()])[ \t]*(?:vercel|vc)(?:@[^\s"'()]+)?[ \t]+[a-z]/m.test(previewWorkflow)) failures.push('preview_workflow_provider_command_surface_wrong')
if (previewApiLines.length !== 1 || previewApiLines[0] !== exactPreviewProjectRead) failures.push('preview_workflow_api_not_read_only')
if (previewPullLines.length !== 1 || previewPullLines[0] !== exactPreviewPull
  || (previewWorkflow.match(/--environment(?:=|\s+)/g) || []).length !== 1) failures.push('preview_workflow_pull_shape_wrong')
if (previewDeployLines.length !== 1 || previewDeployLines[0] !== exactPreviewDeploy
  || (previewWorkflow.match(/--target(?:=|\s+)/g) || []).length !== 1) failures.push('preview_workflow_deploy_shape_wrong')
if (JSON.stringify(previewTriggers) !== JSON.stringify(['workflow_dispatch'])) failures.push('preview_workflow_trigger_surface_wrong')
if (JSON.stringify(previewGithubRestCalls) !== JSON.stringify(['github.rest.pulls.get', 'github.rest.pulls.get'])) failures.push('preview_workflow_github_api_not_read_only')
if ((previewWorkflow.match(/actions\/github-script@ed597411d8f924073f98dfc5c65a23a2325f34cd/g) || []).length !== 2) failures.push('preview_workflow_pr_revalidation_wrong')
const firstAdmission = previewWorkflow.indexOf('Admit exact open draft PR head')
const exactCheckout = previewWorkflow.indexOf('Checkout the exact Preview commit')
const exactBuild = previewWorkflow.indexOf('Generate and verify the exact Preview artifact')
const secondAdmission = previewWorkflow.indexOf('Revalidate exact open draft PR head before deploy')
const previewDeploy = previewWorkflow.indexOf('Deploy isolated protected Preview candidate')
if (!(firstAdmission >= 0 && firstAdmission < exactCheckout && exactCheckout < exactBuild
  && exactBuild < secondAdmission && secondAdmission < previewDeploy)) failures.push('preview_workflow_pr_revalidation_order_wrong')
if (/^\s{2}(?:push|pull_request|schedule|workflow_call):/m.test(previewWorkflow)) failures.push('preview_workflow_has_automatic_trigger')
if (/--prod(?:\s|\b)|--target[=\s]production|--environment[=\s]production/.test(previewWorkflow)) failures.push('preview_workflow_can_target_production')
if (/vercel@56\.1\.0\s+(?:promote|rollback|alias|domains?|env)\b/.test(previewWorkflow)
  || previewWorkflow.includes('--skip-domain') || previewWorkflow.includes('--no-wait')
  || previewWorkflow.includes('APP_VERCEL_PROJECT_ID')) failures.push('preview_workflow_has_forbidden_provider_action')
if (/\b(?:curl|wget)\b|api\.vercel\.com|\bgh\s+api\b/.test(previewWorkflow)) failures.push('preview_workflow_has_unapproved_network_client')
if (/\bcontinue-on-error:\s*true\b|\|\|\s*true\b/.test(previewWorkflow)) failures.push('preview_workflow_can_ignore_failure')

for (const token of ['workflow_dispatch:', 'schedule:', 'npm run public:verify:live']) requireToken(healthWorkflow, token, 'health_workflow_missing')
if (/vercel@\S+\s+(?:deploy|promote)/.test(healthWorkflow)) failures.push('health_workflow_can_deploy')

for (const token of ['dispatch_ref = "main"', 'source_ref = "main"', 'workflow = $workflowFile']) requireToken(releaseWrapper, token, 'release_wrapper_missing')
if (!releaseWrapper.includes('gh run list --repo $Repo --workflow $workflowFile') || releaseWrapper.includes('$workflowName')) failures.push('release_wrapper_run_lookup_drift')
if (/cloudrun|gcloud/i.test(`${releaseWrapper}\n${localMachine}`)) failures.push('legacy_cloud_release_surface_present')
for (const token of ['canonicalBranch = \'main\'', 'supermega-public-release.yml']) requireToken(denyScript, token, 'direct_deploy_guard_missing')

const workflowsDir = resolve(root, '.github', 'workflows')
const publicProjectId = 'prj_Yaf0cZYbiFXcLkMcKaAm4alPWMhR'
const projectAuthorities = []
for (const entry of readdirSync(workflowsDir, { withFileTypes: true })) {
  if (!entry.isFile() || !/\.ya?ml$/i.test(entry.name)) continue
  const source = read(`.github/workflows/${entry.name}`)
  if (source.includes(publicProjectId)) projectAuthorities.push(entry.name)
  if (/uses:\s+[^\s#]+@v\d+/m.test(source)) failures.push(`mutable_action_ref:${entry.name}`)
}
projectAuthorities.sort()
if (projectAuthorities.join(',') !== 'supermega-public-preview.yml,supermega-public-release.yml') failures.push(`public_vercel_project_authority_drift:${projectAuthorities.join(',')}`)

if (failures.length) {
  console.error(JSON.stringify({ ok: false, contract: 'supermega_public_release_authority', failures }, null, 2))
  process.exit(1)
}

console.log(JSON.stringify({
  ok: true,
  contract: 'supermega_public_release_authority',
  sourceBranch: 'main',
  workflow: manifest.release.workflow,
  projectOwner: 'supermega-public-release.yml',
  previewAuthority: 'supermega-public-preview.yml',
  directDeploy: 'blocked',
}, null, 2))
