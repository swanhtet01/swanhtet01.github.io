import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import {
  validateSanitizedClosure,
  verifyEvidenceDirectory,
} from './postgres17_windows_evidence_contract.mjs'

import {
  ACTIONS_PYTHON_VERSIONS_TOOLCACHE_METHOD,
  combinedPolicySha256,
  inspectOfficialRegistryPolicy,
  OFFICIAL_REGISTRY_OBSERVATION_CONTRACT,
  OFFICIAL_REGISTRY_SOURCE_METHOD,
  PINNED_SETUP_PYTHON_ACTION_SHA,
  PYPI_RELEASE_JSON_METHOD,
  reconstructOfficialRegistryEvidence,
  verifyOfficialRegistryEvidence,
} from './postgres17_source_registry.mjs'

const sha256 = (value) => createHash('sha256').update(value).digest('hex')

function closureFixture() {
  const digest = 'a'.repeat(64)
  return {
    contract: 'supermega.windows-process-image-observer.v2', exactSha: 'b'.repeat(40),
    captureStartedBeforeSpawn: true, rehearsalObserved: true, droppedEvents: 0,
    droppedBuffers: 0,
    descendantCorrelationComplete: true, runtimeModulesComplete: true,
    importCaptureStartedBeforeSpawn: true, importCaptureDrainedAfterExit: true,
    droppedImportEvents: 0, lateImportEvents: 0, importCount: 1,
    processTreeComplete: true, allProcessesExited: true, serviceInventoryUnchanged: true,
    allSelectedPortsClosed: true, selectedPorts: [54321], temporaryDataRemoved: true,
    profileId: 'fixture-profile', runtimeClosureEvidenceSha256: digest,
    sourceDigest: digest, bindingDigest: digest, receiptSha256: digest,
    rawReceiptSha256: digest, processCount: 2, runtimeFileCount: 3,
    systemModuleCount: 1,
    sourceIdentity: { gitBindingId: 'git-binding', gitSourceId: 'git-source',
      head: 'b'.repeat(40), tree: 'c'.repeat(40), clean: true,
      headEvidenceSha256: digest, treeEvidenceSha256: digest,
      statusEvidenceSha256: digest },
    processes: [{ sequence: 0, parentSequence: null, imageBindingId: 'node-binding',
      sourceId: 'node-source', startEventOrdinal: 0, endEventOrdinal: 5, exitCode: 0 },
    { sequence: 1, parentSequence: 0, imageBindingId: 'git-binding',
      sourceId: 'git-source', startEventOrdinal: 1, endEventOrdinal: 4, exitCode: 0 }],
    runtimeFiles: [{ bindingId: 'node-binding', sourceId: 'node-source',
      relativePath: 'node/node.exe', bytes: 10, sha256: digest, uses: ['executed'] },
    { bindingId: 'git-binding', sourceId: 'git-source',
      relativePath: 'git/cmd/git.exe', bytes: 10, sha256: digest, uses: ['executed'] },
    { bindingId: 'node-module-binding', sourceId: 'node-source',
      relativePath: 'node/npm/node_modules/semver/index.js', bytes: 10, sha256: digest,
      uses: ['imported'] }],
    imports: [{ processSequence: 0, eventOrdinal: 2,
      bindingId: 'node-module-binding', sourceId: 'node-source',
      relativePath: 'node/npm/node_modules/semver/index.js', sha256: digest }],
    systemModules: [{ fileName: 'kernel32.dll', bytes: 10, sha256: digest }],
  }
}

function registryFixture() {
  const artifactBytes = 123
  const artifactSha256 = sha256('artifact')
  const metadata = Buffer.from(JSON.stringify({
    info: { name: 'psycopg', version: '3.3.4' },
    urls: [{ filename: 'psycopg-3.3.4-py3-none-any.whl',
      url: 'https://files.pythonhosted.org/packages/psycopg-3.3.4-py3-none-any.whl',
      yanked: false,
      packagetype: 'bdist_wheel', size: artifactBytes,
      digests: { sha256: artifactSha256 } }],
  }))
  const artifact = {
    sourceId: 'psycopg-3.3.4-win-amd64', component: 'psycopg',
    artifactHost: 'files.pythonhosted.org', metadataHost: 'pypi.org',
    artifactUrl: 'https://files.pythonhosted.org/packages/psycopg-3.3.4-py3-none-any.whl',
    metadataUrl: 'https://pypi.org/pypi/psycopg/3.3.4/json',
    packageName: 'psycopg', packageVersion: '3.3.4', platform: 'any',
    fileName: 'psycopg-3.3.4-py3-none-any.whl', bytes: artifactBytes,
    sha256: artifactSha256, metadataKind: 'pypi-json-v1',
    authenticationMethod: PYPI_RELEASE_JSON_METHOD,
    authenticationRequirements: {
      nonYanked: true, packageType: 'bdist_wheel', requiredWheelTag: 'py3-none-any',
    },
    metadataBytes: metadata.length, metadataSha256: sha256(metadata),
  }
  const policy = {
    contract: 'supermega.postgres17-official-registry-policy.v1',
    policyId: 'fixture-registry-policy', status: 'reviewed', testOnly: false,
    requiredComponents: ['python', 'psycopg', 'psycopg_binary', 'openssl', 'node', 'git'],
    artifacts: [artifact],
    approval: { status: 'reviewed', reviewedBy: 'independent-reviewer',
      reviewedAt: '2026-10-31T00:00:00.000Z' },
  }
  const source = {
    sourceId: artifact.sourceId, component: artifact.component,
    fileName: artifact.fileName, bytes: artifact.bytes, sha256: artifact.sha256,
  }
  const authentication = { method: OFFICIAL_REGISTRY_SOURCE_METHOD,
    policyId: policy.policyId }
  const evidence = {
    contract: OFFICIAL_REGISTRY_OBSERVATION_CONTRACT, status: 'reviewed',
    sourceId: artifact.sourceId, component: artifact.component,
    artifactHost: artifact.artifactHost, metadataHost: artifact.metadataHost,
    artifactUrl: artifact.artifactUrl,
    metadataUrl: artifact.metadataUrl, packageName: artifact.packageName,
    packageVersion: artifact.packageVersion, platform: artifact.platform,
    fileName: artifact.fileName, artifactBytes: artifact.bytes,
    artifactSha256: artifact.sha256, metadataKind: artifact.metadataKind,
    metadataBytes: artifact.metadataBytes, metadataSha256: artifact.metadataSha256,
    authenticationMethod: artifact.authenticationMethod,
    authenticationRequirements: artifact.authenticationRequirements,
    retainedMetadata: { mediaType: 'text/plain', bodyBase64: metadata.toString('base64') },
    retainedAuthenticationEvidence: null,
    approval: { status: 'reviewed', reviewedBy: 'other-reviewer',
      reviewedAt: '2026-10-31T00:01:00.000Z' },
  }
  return { artifact, policy, source, authentication, evidence }
}

function assertCaptureAmbientBoundary(workflow) {
  const step = workflow.split('      - name: Run non-executing Capture\n')[1]
    ?.split('\n      - name: Verify exact sanitized evidence contract')[0]
  assert.ok(step)
  assert.equal([...workflow.matchAll(/^      PGUSER: ''$/gm)].length, 1)
  assert.equal([...workflow.matchAll(/^      PGPASSWORD: ''$/gm)].length, 1)
  const postgresNames = step.match(/\$postgresAmbientNames = @\(([^\n]+)\)/)?.[1] ?? ''
  assert.deepEqual([...postgresNames.matchAll(/'([^']+)'/g)].map((match) => match[1]),
    ['PGUSER', 'PGPASSWORD'])
  const list = step.match(/\$unexpectedAmbientOverrides = @\(([\s\S]*?)\n          \)/)?.[1] ?? ''
  assert.deepEqual([...list.matchAll(/'([^']+)'/g)].map((match) => match[1]), [
    'PYTHONPATH', 'PYTHONHOME', 'NODE_PATH', 'GIT_CONFIG', 'GIT_CONFIG_COUNT',
    'PGHOST', 'PGPORT', 'PGDATABASE', 'PGPASSWORD', 'PGSERVICE',
    'PGSERVICEFILE', 'CL', '_CL_', 'LINK',
  ])
  const diagnosticLines = step.split('\n').map((line) => line.trim())
    .filter((line) => line.includes('capture_unexpected_ambient_override'))
  assert.deepEqual(diagnosticLines, [
    "throw ('capture_unexpected_ambient_override_' + $name.ToLowerInvariant())",
  ])
  const postgresDiagnosticLines = step.split('\n').map((line) => line.trim())
    .filter((line) => line.includes('capture_postgres_'))
  assert.deepEqual(postgresDiagnosticLines, [
    "throw ('capture_postgres_ambient_override_' + $name.ToLowerInvariant())",
    "throw ('capture_postgres_sanitize_failed_' + $name.ToLowerInvariant())",
  ])
  assert.ok(step.includes(`
          foreach ($name in $postgresAmbientNames) {
            if (-not [string]::IsNullOrEmpty(
                [Environment]::GetEnvironmentVariable($name, 'Process'))) {
              throw ('capture_postgres_ambient_override_' + $name.ToLowerInvariant())
            }
          }`))
  assert.ok(step.includes(`
          foreach ($name in $postgresAmbientNames) {
            [Environment]::SetEnvironmentVariable($name, $null, 'Process')
            if (-not [string]::IsNullOrEmpty(
                [Environment]::GetEnvironmentVariable($name, 'Process'))) {
              throw ('capture_postgres_sanitize_failed_' + $name.ToLowerInvariant())
            }
          }`))
  assert.equal([...step.matchAll(/SetEnvironmentVariable\(\$name, \$null, 'Process'\)/g)].length, 1)
  assert.doesNotMatch(step,
    /(?:Write-(?:Host|Output|Error)|ConvertTo-Json).*?(?:Ambient|PGUSER|PGPASSWORD)/i)
}

test('labeled PR workflow admits only the exact reviewed Windows 2022 Capture successor', async () => {
  const workflow = await readFile(new URL('../.github/workflows/postgres17-windows-evidence.yml', import.meta.url), 'utf8')
  assert.match(workflow, /^on:\n  pull_request:\n    types: \[labeled\]$/m)
  assert.doesNotMatch(workflow, /^  (workflow_dispatch|push|schedule):/m)
  assert.match(workflow, /^permissions:\n  contents: read$/m)
  assert.match(workflow, /github\.event_name == 'pull_request'/)
  assert.match(workflow, /github\.event\.action == 'labeled'/)
  assert.match(workflow, /github\.event\.label\.name == 'pg17-windows-capture'/)
  assert.match(workflow, /github\.actor_id == '98728123'/)
  assert.match(workflow, /github\.event\.pull_request\.number == 752/)
  assert.match(workflow, /github\.event\.pull_request\.state == 'open'/)
  assert.match(workflow, /github\.event\.pull_request\.draft == true/)
  assert.match(workflow, /github\.event\.pull_request\.user\.id == 98728123/)
  assert.match(workflow, /github\.event\.pull_request\.head\.repo\.full_name == github\.repository/)
  assert.match(workflow, /github\.event\.pull_request\.base\.repo\.full_name == github\.repository/)
  assert.match(workflow,
    /github\.event\.pull_request\.head\.ref == 'codex\/postgres17-provenance-integration-20261031'/)
  assert.match(workflow,
    /github\.event\.pull_request\.base\.ref == 'codex\/shop-main-integration-20261022'/)
  assert.match(workflow, /runs-on: windows-2022/)
  assert.match(workflow, /timeout-minutes: 30/)
  assert.match(workflow, /git config --global core\.autocrlf false/)
  assert.match(workflow, /capture_autocrlf_invalid/)
  assert.match(workflow, /persist-credentials: false/)
  assert.match(workflow, /fetch-depth: 2/)
  assert.match(workflow, /EXPECTED_PARENT_SHA: 2cd7d6818c7886c615d1adbb5658b2c6516ba865/)
  assert.match(workflow, /EXPECTED_PARENT_TREE: 1046a7c8231e6b2fbd2cd8eb6d2bdebf734776d8/)
  assert.match(workflow, /EXPECTED_WORKFLOW_PREIMAGE_BLOB: ffb65d79564f25b2fb676a726bb4574d20e94a54/)
  assert.match(workflow, /capture_parent_mismatch/)
  assert.match(workflow, /capture_parent_tree_mismatch/)
  assert.match(workflow, /capture_workflow_preimage_mismatch/)
  assert.match(workflow, /\$changed\.Count -ne 2/)
  assert.match(workflow, /\$expectedChanged = @\(\s*'\.github\/workflows\/postgres17-windows-evidence\.yml',\s*'tools\/postgres17_windows_evidence_bootstrap\.test\.mjs'\s*\)/)
  assert.match(workflow, /tools\/postgres17_windows_evidence_bootstrap\.ps1/)

  assert.match(workflow, /capture_changed_paths_invalid/)
  assert.match(workflow, /\[System\.IO\.File\]::ReadAllBytes/)
  assert.match(workflow, /capture_checkout_line_endings_invalid/)
  assertCaptureAmbientBoundary(workflow)
  assert.match(workflow, /checkout_not_clean/)
  assert.match(workflow, /retention-days: 7/)
  assert.match(workflow, /if: success\(\)/)
  assert.match(workflow, /postgres17-stage1-candidate\.json/)
  assert.match(workflow,
    /node --test\s+tools\/postgres17_windows_evidence_bootstrap\.test\.mjs\s+tools\/postgres17_windows_trace_observer\.test\.mjs/)
  assert.doesNotMatch(workflow, /postgres17-(?:stage2|rehearsal|observer-probe)/)
  assert.match(workflow, /-Stage Capture/)
  assert.match(workflow, /-SelectedRef \$env:SELECTED_REF/)
  assert.doesNotMatch(workflow, /-Stage Rehearsal/)
  assert.doesNotMatch(workflow, /inputs\./)
  assert.doesNotMatch(workflow, /secrets\./)
  assert.doesNotMatch(workflow, /permissions:[\s\S]*id-token:\s*write/)
  for (const uses of workflow.matchAll(/^\s*uses:\s*([^\s]+)$/gm)) {
    assert.match(uses[1], /@[0-9a-f]{40}$/)
  }
  assert.equal(workflow.includes('record_postgres17_rehearsal.mjs'), false,
    'Capture cannot call the rehearsal recorder')
  assert.match(workflow, /EXACT_SHA: \$\{\{ github\.event\.pull_request\.head\.sha \}\}/)
  assert.match(workflow,
    /SELECTED_REF: refs\/heads\/codex\/postgres17-provenance-integration-20261031/)
})

test('Capture ambient boundary rejects missing blank overrides and expanded clearing', async () => {
  const workflow = await readFile(new URL(
    '../.github/workflows/postgres17-windows-evidence.yml', import.meta.url), 'utf8')
  for (const [from, to] of [
    ["      PGUSER: ''", "      PGUSER: inherited"],
    ["      PGPASSWORD: ''", "      PGPASSWORD: inherited"],
    ["@('PGUSER', 'PGPASSWORD')", "@('PGUSER', 'PGPASSWORD', 'NODE_PATH')"],
  ]) {
    const mutated = workflow.replace(from, to)
    assert.notEqual(mutated, workflow)
    assert.throws(() => assertCaptureAmbientBoundary(mutated))
  }
})

test('Capture ambient diagnostic rejects value concatenation', async () => {
  const workflow = await readFile(new URL(
    '../.github/workflows/postgres17-windows-evidence.yml', import.meta.url), 'utf8')
  for (const [from, to] of [
    [
      "throw ('capture_unexpected_ambient_override_' + $name.ToLowerInvariant())",
      "throw ('capture_unexpected_ambient_override_' + $name.ToLowerInvariant() + [Environment]::GetEnvironmentVariable($name, 'Process'))",
    ],
    [
      "throw ('capture_postgres_ambient_override_' + $name.ToLowerInvariant())",
      "throw ('capture_postgres_ambient_override_' + $name.ToLowerInvariant() + [Environment]::GetEnvironmentVariable($name, 'Process'))",
    ],
  ]) {
    const mutated = workflow.replace(from, to)
    assert.notEqual(mutated, workflow)
    assert.throws(() => assertCaptureAmbientBoundary(mutated))
  }
})

function assertStrictModeComparisonContract(source) {
  assert.match(source,
    /if \(@\(Compare-Object \$actual \$wanted\)\.Count -ne 0\)/)
  assert.match(source,
    /if \(@\(Compare-Object \$serviceBefore \$serviceAfter\)\.Count -ne 0\)/)
}

test('PowerShell strict-mode comparisons cover equal and different inventories', {
  skip: process.platform !== 'win32',
}, () => {
  const script = [
    'Set-StrictMode -Version Latest',
    '$same = @(Compare-Object @(\'alpha\') @(\'alpha\')).Count',
    '$different = @(Compare-Object @(\'alpha\') @(\'beta\')).Count',
    'Write-Output "$same,$different"',
  ].join('; ')
  const output = execFileSync('pwsh', [
    '-NoLogo', '-NoProfile', '-NonInteractive', '-Command', script,
  ], { encoding: 'utf8', timeout: 10000, windowsHide: true })
  assert.equal(output.trim(), '0,2')
})

test('bootstrap strict-mode comparison contract rejects unwrapped mutations', async () => {
  const source = await readFile(new URL(
    './postgres17_windows_evidence_bootstrap.ps1', import.meta.url), 'utf8')
  assertStrictModeComparisonContract(source)
  for (const [from, to] of [
    [
      '@(Compare-Object $actual $wanted).Count',
      '(Compare-Object $actual $wanted).Count',
    ],
    [
      '@(Compare-Object $serviceBefore $serviceAfter).Count',
      '(Compare-Object $serviceBefore $serviceAfter).Count',
    ],
  ]) {
    const mutated = source.replace(from, to)
    assert.notEqual(mutated, source)
    assert.throws(() => assertStrictModeComparisonContract(mutated))
  }
})

test('bootstrap inspector obeys host script policy and retains refusal and cleanup', async () => {
  const source = await readFile(new URL('./postgres17_windows_evidence_bootstrap.ps1', import.meta.url), 'utf8')
  assert.ok(source.includes("& 'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe' `"))
  assert.match(source, /-NoLogo -NoProfile -NonInteractive -File \$inspector/)
  assert.doesNotMatch(source, /-ExecutionPolicy\b/i)
  assert.ok(source.includes("if ($LASTEXITCODE -ne 0) { Fail 'bootstrap_authenticode_inspection_failed' }"))
  assert.ok(source.includes('Remove-Item Env:\\SUPERMEGA_AUTHENTICODE_TARGET -ErrorAction SilentlyContinue'))
})

test('bootstrap policy pins exact installer and documented service-free flags but remains disabled', async () => {
  const policy = JSON.parse(await readFile(new URL('../hq/research/postgres17-windows-bootstrap-policy.json', import.meta.url)))
  assert.equal(policy.status, 'pending-closure-observer')
  assert.equal(policy.installer.fileName, 'postgresql-17.12-4-windows-x64.exe')
  assert.equal(policy.installer.bytes, 416766016)
  assert.equal(policy.installer.sha256,
    '26f260324a9e78330f8d7b2d5cac2e2aab32c6662cf38a9f11bb78f1e20315e2')
  assert.equal(policy.execution.authoritativeDocumentationSha256,
    '6b60234851ac72ff5d2447058d4d2826d0aef8652b9ba31da6c05e02c12133e0')
  assert.deepEqual(policy.execution.arguments, [
    '--extract-only', '1', '--mode', 'unattended', '--unattendedmodeui', 'none',
    '--prefix', '{runtimeRoot}', '--install_runtimes', '0', '--create_shortcuts', '0',
  ])
  assert.equal(policy.execution.serviceInstallationAllowed, false)
  assert.equal(policy.platform.runner, 'windows-2022')
  assert.deepEqual(policy.captureAdmission, {
    mode: 'capture-only', defaultEnabled: false,
    selectedRef: 'refs/heads/codex/postgres17-provenance-integration-20261031',
    installerExecutionAllowed: false, databaseStartAllowed: false,
    rehearsalReceiptAllowed: false,
  })
  assert.equal(policy.closureObserver.status, 'pending')
  assert.equal(policy.closureObserver.contract, 'supermega.windows-process-image-observer.v2')
  assert.equal(policy.closureObserver.launcherKind, 'native-executable-v1')
  assert.equal(policy.closureObserver.requiresDroppedEvents, 0)
  assert.equal(policy.closureObserver.requiresDroppedBuffers, 0)
  assert.equal(policy.approval.status, 'pending')
})

test('PowerShell bootstrap separates non-executing capture from reviewed full-rehearsal observation', async () => {
  const source = await readFile(new URL('./postgres17_windows_evidence_bootstrap.ps1', import.meta.url), 'utf8')
  const download = source.indexOf('GetByteArrayAsync')
  const stage2 = source.indexOf("if ($Stage -eq 'Rehearsal')")
  const gate = source.indexOf("Fail 'bootstrap_closure_observer_unapproved'")
  const execute = source.indexOf('$process.StartInfo.FileName = $observer')
  assert.ok(download > 0 && download < stage2 && stage2 < gate && gate < execute)
  assert.match(source, /bootstrap_closure_observer_launcher_invalid/)
  assert.match(source, /Assert-NoReparsePath \$root \$observer/)
  assert.match(source, /\$process\.StartInfo\.WorkingDirectory = \$root/)
  assert.match(source, /bootstrap_import_inventory_invalid/)
  const workspaceCreation = source.indexOf('[System.IO.Directory]::CreateDirectory($workRoot)')
  const installerDownload = source.indexOf('Download-Exact ([Uri]$policy.installer.url)')
  assert.ok(workspaceCreation > 0 && workspaceCreation < installerDownload)
  const observerPathGuard = source.indexOf(
    "Assert-SafeRelativePath $policy.closureObserver.command 'bootstrap_closure_observer_launcher_invalid'",
  )
  const observerPathJoin = source.indexOf('Join-Path $root $policy.closureObserver.command')
  assert.ok(observerPathGuard > gate && observerPathGuard < workspaceCreation)
  assert.ok(observerPathGuard < observerPathJoin && observerPathJoin < execute)
  // The invoked guard rejects ADS, path aliases, traversal and trailing-dot
  // Win32 normalization before a reviewed launcher can be resolved or run.
  const relativeGuard = source.slice(
    source.indexOf('function Assert-SafeRelativePath('),
    source.indexOf('function Get-ReviewedBinding('),
  )
  for (const rejection of [
    'IsPathFullyQualified($Value)', "$Value.Contains(':')", "$_ -in @('', '.', '..')",
    "$_ -match '[. ]$'", 'com[1-9]|lpt[1-9]',
  ]) assert.ok(relativeGuard.includes(rejection), rejection)
  for (const prerequisite of [
    "Fail 'bootstrap_stage2_authority_unapproved'",
    "Fail 'bootstrap_closure_observer_unapproved'",
    'Fail "bootstrap_registry_component_missing_$component"',
  ]) {
    const rejection = source.indexOf(prerequisite)
    assert.ok(rejection > stage2 && rejection < workspaceCreation, prerequisite)
  }
  for (const required of [
    'bootstrap_source_head_mismatch', 'bootstrap_source_tree_dirty',
    'control-plane-only', 'bootstrap_source_tree_invalid',
    'bootstrap_ambient_override_rejected_', 'bootstrap_source_identity_mismatch',
    'bootstrap_authenticode_identity_mismatch', 'captureStartedBeforeSpawn', 'rehearsalObserved',
    'droppedEvents', 'droppedBuffers', 'requiresDroppedBuffers',
    'descendantCorrelationComplete', 'runtimeModulesComplete',
    'runtimeClosureEvidenceSha256', 'receiptSha256', 'rawReceiptSha256',
    'bootstrap_closure_inventory_incomplete', 'bootstrap_closure_inventory_invalid',
    'bootstrap_service_cleanup_failed', 'bootstrap_data_cleanup_failed',
    'bootstrap_stage2_authority_unapproved', 'bootstrap_registry_component_missing_',
    "$rawReceiptPath = $receiptPath + '.raw.json'", 'executionPerformed = $false',
    'Get-ReviewedBinding', 'Assert-MaterializedBinding', 'Assert-AuthorityRuntimeBinding',
    'Assert-NoReparsePath', 'bootstrap_runtime_binding_reparse_rejected',
    "--verified-node', $nodePath", "--verified-git', $gitPath",
    "'--require-observed-source-identity'", 'bootstrap_observed_source_identity_invalid',
    'bootstrap_authority_runtime_artifact_missing',
  ]) assert.ok(source.includes(required), required)
  assert.equal(source.includes('Get-Process).Modules'), false)
  assert.equal(source.includes('Get-FileHash'), false)
  assert.equal(source.includes('Start-Service'), false)
  assert.ok(source.includes("Assert-SafeRelativePath $file.relativePath 'bootstrap_closure_inventory_invalid'"))
  assert.ok(source.includes("$_ -match '[. ]$'"))
  assert.ok(source.includes('com[1-9]|lpt[1-9]'))
})

test('official registry contract requires official metadata and independent approvals', () => {
  const input = registryFixture()
  // Keep the evidence-verifier fixture focused on Psycopg. Other component
  // method shapes are covered by fail-closed policy tests below.
  input.policy.requiredComponents = ['psycopg']
  input.policy.artifacts = [input.artifact]
  assert.throws(() => inspectOfficialRegistryPolicy(input.policy), /registry_policy_invalid/)
  input.policy.requiredComponents = ['python', 'psycopg', 'psycopg_binary', 'openssl', 'node', 'git']
  input.policy.artifacts = [input.artifact]
  const inspection = inspectOfficialRegistryPolicy(input.policy)
  assert.equal(inspection.ready, false)
  assert.ok(inspection.blockers.includes('registry_component_missing:python'))
  // Synthetic verification uses a structurally complete policy assembled by
  // the dedicated fixture helper below.
  input.policy = completeSyntheticRegistryPolicy(input.policy, input.artifact)
  const result = verifyOfficialRegistryEvidence(input)
  assert.equal(result.sourceId, input.source.sourceId)
  assert.equal(result.registryPolicyId, input.policy.policyId)
  for (const mutate of [
    (value) => { value.evidence.metadataSha256 = sha256('other') },
    (value) => { value.evidence.retainedMetadata.bodyBase64 = Buffer.from('other').toString('base64') },
    (value) => { value.evidence.artifactUrl = 'https://mirror.example.invalid/file.zip' },
    (value) => { value.evidence.approval.status = 'pending' },
    (value) => { value.evidence.approval.reviewedBy = value.policy.approval.reviewedBy },
    (value) => { value.evidence.approval.reviewedBy = value.policy.approval.reviewedBy.toUpperCase() },
    (value) => { value.evidence.approval.reviewedBy = ' ' },
    (value) => { value.authentication.policyId = 'other' },
  ]) {
    const changed = structuredClone(input); mutate(changed)
    assert.throws(() => verifyOfficialRegistryEvidence(changed), /registry_/)
  }
})

function completeSyntheticRegistryPolicy(policy, psycopgArtifact) {
  const metadata = Buffer.from('{"status":"reviewed"}')
  const digest = sha256(metadata)
  const artifactFor = (component, method, kind, requirements) => ({
    ...psycopgArtifact,
    sourceId: `${component}-fixture`, component,
    artifactUrl: `https://${component === 'node' ? 'nodejs.org' : component === 'python' ? 'python.org' : 'example.invalid'}/${component}.zip`,
    metadataUrl: `https://${component === 'node' ? 'nodejs.org' : component === 'python' ? 'python.org' : 'example.invalid'}/${component}.json`,
    artifactHost: component === 'node' ? 'nodejs.org' : component === 'python' ? 'python.org' : 'example.invalid',
    metadataHost: component === 'node' ? 'nodejs.org' : component === 'python' ? 'python.org' : 'example.invalid',
    packageName: component, fileName: `${component}.zip`,
    metadataKind: kind, metadataBytes: metadata.length, metadataSha256: digest,
    authenticationMethod: method, authenticationRequirements: requirements,
  })
  const authenticode = (evidenceId, seed) => ({
    evidencePath: `evidence/${evidenceId}.json`, evidenceBytes: 1,
    evidenceSha256: seed.repeat(64), requiredEkuOids: ['1.3.6.1.5.5.7.3.3'],
    signerCertificateSha256: String(Number(seed) + 1).repeat(64),
    timestampCertificateSha256: String(Number(seed) + 2).repeat(64),
  })
  const alignAuthenticodeMetadata = (artifact) => {
    artifact.metadataUrl = artifact.artifactUrl
    artifact.authenticationRequirements.evidenceBytes = artifact.metadataBytes
    artifact.authenticationRequirements.evidenceSha256 = artifact.metadataSha256
  }
  const pythonArtifact = artifactFor('python', 'windows-authenticode-artifact-v1',
    'windows-authenticode-observation-v1', {
      ...authenticode('python-policy', '1'),
    })
  pythonArtifact.fileName = 'python.exe'
  pythonArtifact.packageName = 'Python'
  pythonArtifact.artifactHost = 'www.python.org'; pythonArtifact.metadataHost = 'www.python.org'
  pythonArtifact.artifactUrl = 'https://www.python.org/ftp/python/3.12.15/python.exe'
  alignAuthenticodeMetadata(pythonArtifact)
  const postgresArtifact = artifactFor('postgresql', 'windows-authenticode-artifact-v1',
    'windows-authenticode-observation-v1', {
      evidencePath: 'evidence/postgres.json', evidenceBytes: 1,
      evidenceSha256: '9'.repeat(64), requiredEkuOids: ['1.3.6.1.5.5.7.3.3'],
      signerCertificateSha256: '8'.repeat(64), timestampCertificateSha256: '7'.repeat(64),
    })
  postgresArtifact.fileName = 'postgresql.exe'
  postgresArtifact.packageName = 'PostgreSQL'
  postgresArtifact.artifactHost = 'get.enterprisedb.com'
  postgresArtifact.metadataHost = 'get.enterprisedb.com'
  postgresArtifact.artifactUrl = 'https://get.enterprisedb.com/postgresql/postgresql.exe'
  alignAuthenticodeMetadata(postgresArtifact)
  const psycopgBinaryArtifact = artifactFor('psycopg_binary', 'pypi-release-json-v1',
    'pypi-json-v1', {
      nonYanked: true, packageType: 'bdist_wheel',
      requiredWheelTag: 'cp312-cp312-win_amd64',
    })
  psycopgBinaryArtifact.packageName = 'psycopg-binary'
  psycopgBinaryArtifact.artifactHost = 'files.pythonhosted.org'
  psycopgBinaryArtifact.metadataHost = 'pypi.org'
  psycopgBinaryArtifact.artifactUrl =
    'https://files.pythonhosted.org/packages/psycopg_binary-3.3.4-cp312-cp312-win_amd64.whl'
  psycopgBinaryArtifact.metadataUrl = 'https://pypi.org/pypi/psycopg-binary/3.3.4/json'
  psycopgBinaryArtifact.fileName = 'psycopg_binary-3.3.4-cp312-cp312-win_amd64.whl'
  psycopgBinaryArtifact.platform = 'win_amd64'
  const opensslArtifact = artifactFor('openssl', 'authenticated-bundle-member-v1',
    'bundle-entry-manifest-v1', {
      parentSourceId: 'postgresql-fixture', bundleRelativePath: 'bin/openssl.exe',
      inventoryEvidencePath: 'evidence/openssl.json', inventoryEvidenceBytes: 1,
      inventoryEvidenceSha256: 'd'.repeat(64),
    })
  for (const key of ['artifactUrl', 'artifactHost', 'packageVersion', 'platform']) {
    opensslArtifact[key] = postgresArtifact[key]
  }
  opensslArtifact.authenticationRequirements.inventoryEvidenceBytes = metadata.length
  opensslArtifact.authenticationRequirements.inventoryEvidenceSha256 = digest
  const nodeArtifact = artifactFor('node', 'windows-authenticode-artifact-v1',
    'windows-authenticode-observation-v1', authenticode('node-policy', '4'))
  nodeArtifact.packageName = 'Node.js'
  nodeArtifact.fileName = 'node.msi'
  nodeArtifact.artifactUrl = 'https://nodejs.org/dist/v3.3.4/node.msi'
  alignAuthenticodeMetadata(nodeArtifact)
  return {
    ...policy,
    artifacts: [psycopgArtifact,
      psycopgBinaryArtifact,
      postgresArtifact,
      pythonArtifact,
      opensslArtifact,
      nodeArtifact,
      (() => {
        const git = artifactFor('git', 'windows-authenticode-artifact-v1',
          'windows-authenticode-observation-v1', {
          evidencePath: 'evidence/git.json', evidenceBytes: 1,
          evidenceSha256: '1'.repeat(64), requiredEkuOids: ['1.3.6.1.5.5.7.3.3'],
          signerCertificateSha256: '2'.repeat(64), timestampCertificateSha256: '3'.repeat(64),
          })
        git.fileName = 'git.exe'; git.packageName = 'Git for Windows'
        git.artifactHost = 'github.com'; git.metadataHost = 'github.com'
        git.artifactUrl = 'https://github.com/git-for-windows/git/releases/download/v1/git.exe'
        alignAuthenticodeMetadata(git)
        return git
      })(),
    ],
  }
}

function useActionsPythonVersionsToolcache(policy) {
  const python = policy.artifacts.find(({ component }) => component === 'python')
  const releaseTag = '3.12.15-20261020'
  const fileName = 'python-3.12.15-win32-x64.zip'
  const artifactUrl =
    `https://github.com/actions/python-versions/releases/download/${releaseTag}/${fileName}`
  const metadataUrl =
    `https://api.github.com/repos/actions/python-versions/releases/tags/${releaseTag}`
  const metadata = Buffer.from(JSON.stringify({
    url: metadataUrl,
    html_url: `https://github.com/actions/python-versions/releases/tag/${releaseTag}`,
    tag_name: releaseTag,
    draft: false,
    prerelease: false,
    assets: [{ name: fileName, browser_download_url: artifactUrl,
      size: python.bytes, digest: `sha256:${python.sha256}`, id: 123 }],
    id: 456,
  }))
  Object.assign(python, {
    sourceId: 'python-3.12.15-actions-toolcache-win-x64',
    artifactHost: 'github.com',
    metadataHost: 'api.github.com',
    artifactUrl,
    metadataUrl,
    packageName: 'actions/python-versions',
    packageVersion: '3.12.15',
    platform: 'windows-x64',
    fileName,
    metadataKind: 'github-release-json-v1',
    metadataBytes: metadata.length,
    metadataSha256: sha256(metadata),
    authenticationMethod: ACTIONS_PYTHON_VERSIONS_TOOLCACHE_METHOD,
    authenticationRequirements: {
      repository: 'actions/python-versions',
      releaseTag,
      assetName: fileName,
      operatingSystem: 'windows',
      architecture: 'x64',
      setupPythonActionSha: PINNED_SETUP_PYTHON_ACTION_SHA,
      releaseMetadataBytes: metadata.length,
      releaseMetadataSha256: sha256(metadata),
    },
  })
  return policy
}

function componentEvidence(policy, component) {
  const artifact = policy.artifacts.find((candidate) => candidate.component === component)
  let metadata
  let retainedAuthenticationEvidence = null
  if (artifact.authenticationMethod === 'pypi-release-json-v1') {
    metadata = Buffer.from(JSON.stringify({
      info: { name: artifact.packageName, version: artifact.packageVersion },
      urls: [{ filename: artifact.fileName, url: artifact.artifactUrl, yanked: false,
        packagetype: 'bdist_wheel', size: artifact.bytes,
        digests: { sha256: artifact.sha256 } }],
    }))
  } else if (artifact.authenticationMethod === ACTIONS_PYTHON_VERSIONS_TOOLCACHE_METHOD) {
    metadata = Buffer.from(JSON.stringify({
      url: artifact.metadataUrl,
      html_url:
        `https://github.com/actions/python-versions/releases/tag/${artifact.authenticationRequirements.releaseTag}`,
      tag_name: artifact.authenticationRequirements.releaseTag,
      draft: false,
      prerelease: false,
      assets: [{ name: artifact.fileName, browser_download_url: artifact.artifactUrl,
        size: artifact.bytes, digest: `sha256:${artifact.sha256}`, id: 123 }],
      id: 456,
    }))
  } else if (artifact.authenticationMethod === 'windows-authenticode-artifact-v1') {
    metadata = Buffer.from(JSON.stringify({
      contract: 'supermega.windows-authenticode-observation.v1',
      artifactFileName: artifact.fileName, artifactBytes: artifact.bytes,
      artifactSha256: artifact.sha256, signatureStatus: 'Valid', signatureType: 'Authenticode',
      signerCertificateSha256: artifact.authenticationRequirements.signerCertificateSha256,
      signerSubject: 'CN=Fixture Publisher', signerIssuer: 'CN=Fixture Issuer',
      timestampCertificateSha256: artifact.authenticationRequirements.timestampCertificateSha256,
      timestampSubject: 'CN=Fixture Timestamp',
      ekuOids: artifact.authenticationRequirements.requiredEkuOids,
    }))
    artifact.metadataUrl = artifact.artifactUrl
    retainedAuthenticationEvidence = { mediaType: 'application/json',
      bodyBase64: metadata.toString('base64') }
  } else {
    const body = { contract: `supermega.${artifact.authenticationMethod}.v1`,
      sourceId: artifact.sourceId, artifactSha256: artifact.sha256,
      artifactBytes: artifact.bytes, status: 'reviewed' }
    if (artifact.authenticationMethod === 'authenticated-bundle-member-v1') {
      Object.assign(body, {
        parentSourceId: artifact.authenticationRequirements.parentSourceId,
        parentArtifactSha256: policy.artifacts.find(({ sourceId }) =>
          sourceId === artifact.authenticationRequirements.parentSourceId).sha256,
        bundleRelativePath: artifact.authenticationRequirements.bundleRelativePath,
        entries: [{ relativePath: artifact.authenticationRequirements.bundleRelativePath,
          bytes: artifact.bytes, sha256: artifact.sha256 }],
      })
    }
    metadata = Buffer.from(JSON.stringify(body))
  }
  artifact.metadataBytes = metadata.length
  artifact.metadataSha256 = sha256(metadata)
  if (artifact.authenticationMethod === ACTIONS_PYTHON_VERSIONS_TOOLCACHE_METHOD) {
    artifact.authenticationRequirements.releaseMetadataBytes = metadata.length
    artifact.authenticationRequirements.releaseMetadataSha256 = artifact.metadataSha256
  }
  if (artifact.authenticationMethod === 'authenticated-bundle-member-v1') {
    artifact.authenticationRequirements.inventoryEvidenceBytes = metadata.length
    artifact.authenticationRequirements.inventoryEvidenceSha256 = artifact.metadataSha256
  }
  if (artifact.authenticationMethod === 'windows-authenticode-artifact-v1') {
    artifact.authenticationRequirements.evidenceBytes = metadata.length
    artifact.authenticationRequirements.evidenceSha256 = sha256(metadata)
  }
  const parentArtifact = artifact.authenticationMethod === 'authenticated-bundle-member-v1'
    ? policy.artifacts.find(({ sourceId }) =>
      sourceId === artifact.authenticationRequirements.parentSourceId)
    : null
  const verifiedParentAuthentication = parentArtifact ? {
    sourceId: parentArtifact.sourceId,
    sourceArtifactSha256: parentArtifact.sha256,
    signerCertificateSha256:
      parentArtifact.authenticationRequirements.signerCertificateSha256,
    timestampCertificateSha256:
      parentArtifact.authenticationRequirements.timestampCertificateSha256,
  } : null
  return {
    source: { sourceId: artifact.sourceId, component: artifact.component,
      fileName: artifact.fileName, bytes: artifact.bytes, sha256: artifact.sha256 },
    authentication: { method: OFFICIAL_REGISTRY_SOURCE_METHOD,
      policyId: policy.policyId },
    policy,
    observedAuthentication: retainedAuthenticationEvidence
      ? JSON.parse(Buffer.from(retainedAuthenticationEvidence.bodyBase64, 'base64').toString())
      : null,
    verifiedParentAuthentication,
    evidence: {
      contract: OFFICIAL_REGISTRY_OBSERVATION_CONTRACT, status: 'reviewed',
      sourceId: artifact.sourceId, component: artifact.component,
      artifactHost: artifact.artifactHost, metadataHost: artifact.metadataHost,
      artifactUrl: artifact.artifactUrl, metadataUrl: artifact.metadataUrl,
      packageName: artifact.packageName, packageVersion: artifact.packageVersion,
      platform: artifact.platform, fileName: artifact.fileName,
      artifactBytes: artifact.bytes, artifactSha256: artifact.sha256,
      metadataKind: artifact.metadataKind, metadataBytes: artifact.metadataBytes,
      metadataSha256: artifact.metadataSha256,
      authenticationMethod: artifact.authenticationMethod,
      authenticationRequirements: artifact.authenticationRequirements,
      retainedMetadata: { mediaType: 'application/json',
        bodyBase64: metadata.toString('base64') },
      retainedAuthenticationEvidence,
      approval: { status: 'reviewed', reviewedBy: 'component-reviewer',
        reviewedAt: '2026-10-31T00:02:00.000Z' },
    },
  }
}

test('retained component authentication evidence is parsed and exact-bound', () => {
  for (const component of ['python', 'node', 'git', 'psycopg_binary', 'openssl']) {
    const fixture = registryFixture()
    const policy = completeSyntheticRegistryPolicy(fixture.policy, fixture.artifact)
    const input = componentEvidence(policy, component)
    assert.equal(verifyOfficialRegistryEvidence(input).sourceId, input.source.sourceId)
    const changed = structuredClone(input)
    if (changed.evidence.retainedAuthenticationEvidence) {
      const body = JSON.parse(Buffer.from(
        changed.evidence.retainedAuthenticationEvidence.bodyBase64, 'base64').toString())
      body.signatureStatus = 'NotSigned'
      const bytes = Buffer.from(JSON.stringify(body))
      changed.evidence.retainedAuthenticationEvidence.bodyBase64 = bytes.toString('base64')
      const artifact = changed.policy.artifacts.find((value) => value.component === component)
      const requirements = artifact.authenticationRequirements
      const bytesKey = 'evidenceBytes'
      const hashKey = 'evidenceSha256'
      requirements[bytesKey] = bytes.length; requirements[hashKey] = sha256(bytes)
      artifact.metadataBytes = bytes.length; artifact.metadataSha256 = sha256(bytes)
      changed.evidence.retainedMetadata.bodyBase64 = bytes.toString('base64')
      changed.evidence.metadataBytes = bytes.length
      changed.evidence.metadataSha256 = artifact.metadataSha256
      changed.evidence.authenticationRequirements = requirements
    } else {
      const body = JSON.parse(Buffer.from(
        changed.evidence.retainedMetadata.bodyBase64, 'base64').toString())
      if (component === 'openssl') body.bundleRelativePath = 'bin/substituted.exe'
      else body.urls[0].yanked = true
      const bytes = Buffer.from(JSON.stringify(body))
      changed.evidence.retainedMetadata.bodyBase64 = bytes.toString('base64')
      const artifact = changed.policy.artifacts.find((value) => value.component === component)
      artifact.metadataBytes = bytes.length; artifact.metadataSha256 = sha256(bytes)
      if (component === 'openssl') {
        artifact.authenticationRequirements.inventoryEvidenceBytes = bytes.length
        artifact.authenticationRequirements.inventoryEvidenceSha256 = artifact.metadataSha256
      }
      changed.evidence.metadataBytes = bytes.length
      changed.evidence.metadataSha256 = artifact.metadataSha256
    }
    assert.throws(() => verifyOfficialRegistryEvidence(changed), /registry_metadata_/)
  }
})

test('actions/python-versions toolcache requires exact release, asset, platform and setup action', () => {
  const fixture = registryFixture()
  const policy = useActionsPythonVersionsToolcache(
    completeSyntheticRegistryPolicy(fixture.policy, fixture.artifact),
  )
  assert.equal(inspectOfficialRegistryPolicy(policy).ready, true)
  const input = componentEvidence(policy, 'python')
  assert.equal(verifyOfficialRegistryEvidence(input).sourceId, input.source.sourceId)

  const invalidPolicies = [
    (value) => { value.artifactHost = 'objects.githubusercontent.com' },
    (value) => { value.authenticationRequirements.repository = 'other/python-versions' },
    (value) => { value.authenticationRequirements.releaseTag = '../latest' },
    (value) => { value.authenticationRequirements.assetName = 'other.zip' },
    (value) => { value.platform = 'linux-x64' },
    (value) => { value.authenticationRequirements.architecture = 'arm64' },
    (value) => { value.authenticationRequirements.setupPythonActionSha = 'a'.repeat(40) },
    (value) => { value.authenticationRequirements.releaseMetadataSha256 = 'b'.repeat(64) },
  ]
  for (const mutate of invalidPolicies) {
    const changed = structuredClone(policy)
    mutate(changed.artifacts.find(({ component }) => component === 'python'))
    assert.throws(() => inspectOfficialRegistryPolicy(changed), /registry_policy_invalid/)
  }

  const changed = structuredClone(input)
  const metadata = JSON.parse(Buffer.from(
    changed.evidence.retainedMetadata.bodyBase64, 'base64').toString())
  metadata.assets[0].digest = `sha256:${'f'.repeat(64)}`
  const bytes = Buffer.from(JSON.stringify(metadata))
  const python = changed.policy.artifacts.find(({ component }) => component === 'python')
  python.metadataBytes = bytes.length
  python.metadataSha256 = sha256(bytes)
  python.authenticationRequirements.releaseMetadataBytes = bytes.length
  python.authenticationRequirements.releaseMetadataSha256 = sha256(bytes)
  changed.evidence.metadataBytes = bytes.length
  changed.evidence.metadataSha256 = sha256(bytes)
  changed.evidence.authenticationRequirements = python.authenticationRequirements
  changed.evidence.retainedMetadata.bodyBase64 = bytes.toString('base64')
  assert.throws(() => verifyOfficialRegistryEvidence(changed),
    /registry_metadata_binding_invalid/)

  for (const mutateMetadata of [
    (value) => { value.tag_name = 'other-tag' },
    (value) => { value.url = 'https://api.github.com/repos/other/python/releases/tags/x' },
    (value) => { value.html_url = 'https://github.com/other/python/releases/tag/x' },
    (value) => { value.draft = true },
    (value) => { value.prerelease = true },
    (value) => { value.assets[0].browser_download_url = 'https://github.com/other/file.zip' },
    (value) => { value.assets[0].size += 1 },
  ]) {
    const tampered = structuredClone(input)
    const body = JSON.parse(Buffer.from(
      tampered.evidence.retainedMetadata.bodyBase64, 'base64').toString())
    mutateMetadata(body)
    const changedBytes = Buffer.from(JSON.stringify(body))
    const changedPython = tampered.policy.artifacts.find(
      ({ component }) => component === 'python')
    changedPython.metadataBytes = changedBytes.length
    changedPython.metadataSha256 = sha256(changedBytes)
    changedPython.authenticationRequirements.releaseMetadataBytes = changedBytes.length
    changedPython.authenticationRequirements.releaseMetadataSha256 = sha256(changedBytes)
    tampered.evidence.metadataBytes = changedBytes.length
    tampered.evidence.metadataSha256 = sha256(changedBytes)
    tampered.evidence.authenticationRequirements = changedPython.authenticationRequirements
    tampered.evidence.retainedMetadata.bodyBase64 = changedBytes.toString('base64')
    assert.throws(() => verifyOfficialRegistryEvidence(tampered),
      /registry_metadata_binding_invalid/)
  }
})

test('receipt reconstruction is explicit and cannot replace fresh runtime authentication', () => {
  const fixture = registryFixture()
  const policy = completeSyntheticRegistryPolicy(fixture.policy, fixture.artifact)
  const input = componentEvidence(policy, 'python')
  const withoutFreshObservation = { ...input, observedAuthentication: null }
  assert.throws(() => verifyOfficialRegistryEvidence(withoutFreshObservation),
    /registry_metadata_binding_invalid/)
  assert.equal(reconstructOfficialRegistryEvidence(withoutFreshObservation).sourceId,
    input.source.sourceId)
  const tampered = structuredClone(withoutFreshObservation)
  tampered.evidence.retainedAuthenticationEvidence.bodyBase64 = Buffer.from('{}').toString('base64')
  assert.throws(() => reconstructOfficialRegistryEvidence(tampered), /registry_/)
})

test('generic digest metadata and unsupported component schemes cannot become production trust', () => {
  const input = registryFixture()
  input.policy.artifacts[0].component = 'python'
  assert.throws(() => inspectOfficialRegistryPolicy(input.policy), /registry_policy_invalid/)
  const opaque = registryFixture()
  opaque.policy = completeSyntheticRegistryPolicy(opaque.policy, opaque.artifact)
  opaque.evidence.retainedMetadata.bodyBase64 = Buffer.from('opaque approved bytes').toString('base64')
  assert.throws(() => verifyOfficialRegistryEvidence(opaque), /registry_metadata_/)
})

test('pending source registry policy cannot authenticate any production artifact', async () => {
  const policy = JSON.parse(await readFile(new URL('../hq/research/postgres17-official-source-policy.json', import.meta.url)))
  const inspection = inspectOfficialRegistryPolicy(policy)
  assert.equal(inspection.ready, false)
  assert.ok(inspection.blockers.includes('registry_policy_not_reviewed'))
  assert.ok(inspection.blockers.includes('registry_policy_independent_approval_missing'))
  for (const component of ['python', 'psycopg_binary', 'openssl', 'node', 'git']) {
    assert.ok(inspection.blockers.includes(`registry_component_missing:${component}`))
  }
})

test('component policies reject weak signatures, unknown methods and unbound bundle members', () => {
  const fixture = registryFixture()
  const complete = completeSyntheticRegistryPolicy(fixture.policy, fixture.artifact)
  assert.equal(inspectOfficialRegistryPolicy(complete).ready, true)
  const mutations = [
    (policy) => { policy.artifacts.find(({ component }) => component === 'node')
      .authenticationRequirements.requiredEkuOids = [] },
    (policy) => { policy.artifacts.find(({ component }) => component === 'python')
      .authenticationRequirements.signerCertificateSha256 = null },
    (policy) => { policy.artifacts.find(({ component }) => component === 'git')
      .authenticationRequirements.requiredEkuOids = [] },
    (policy) => { policy.artifacts.find(({ component }) => component === 'openssl')
      .authenticationRequirements.bundleRelativePath = '../openssl.exe' },
    (policy) => { policy.artifacts.find(({ component }) => component === 'psycopg')
      .authenticationMethod = 'reviewed-source-digest-v1' },
    (policy) => { policy.artifacts.find(({ component }) => component === 'psycopg_binary')
      .fileName = 'psycopg_binary-3.3.4-cp313-cp313-win_amd64.whl' },
    (policy) => {
      const git = policy.artifacts.find(({ component }) => component === 'git')
      git.artifactHost = 'mirror.example.invalid'
      git.artifactUrl = 'https://mirror.example.invalid/git.exe'
    },
  ]
  for (const mutate of mutations) {
    const changed = structuredClone(complete); mutate(changed)
    assert.throws(() => inspectOfficialRegistryPolicy(changed), /registry_policy_invalid/)
  }
  const missingParent = structuredClone(complete)
  missingParent.artifacts.find(({ component }) => component === 'openssl')
    .authenticationRequirements.parentSourceId = 'unknown'
  const inspection = inspectOfficialRegistryPolicy(missingParent)
  assert.equal(inspection.ready, false)
  assert.ok(inspection.blockers.some((value) => value.startsWith('registry_bundle_parent_invalid:')))
  const mismatchedPair = structuredClone(complete)
  mismatchedPair.artifacts.find(({ component }) => component === 'psycopg_binary')
    .packageVersion = '3.3.5'
  assert.ok(inspectOfficialRegistryPolicy(mismatchedPair).blockers.includes(
    'registry_psycopg_pair_mismatch'))
  const duplicateParent = structuredClone(complete)
  const secondParent = structuredClone(duplicateParent.artifacts.find(
    ({ component }) => component === 'postgresql'))
  secondParent.sourceId = 'postgresql-second-fixture'
  secondParent.artifactUrl = 'https://get.enterprisedb.com/postgresql/postgresql-second.exe'
  secondParent.metadataUrl = secondParent.artifactUrl
  secondParent.fileName = 'postgresql-second.exe'
  duplicateParent.artifacts.push(secondParent)
  assert.ok(inspectOfficialRegistryPolicy(duplicateParent).blockers.includes(
    'registry_component_duplicate:postgresql'))
})

test('bundle member is bound to the freshly verified primary PostgreSQL source', () => {
  const fixture = registryFixture()
  const policy = completeSyntheticRegistryPolicy(fixture.policy, fixture.artifact)
  const input = componentEvidence(policy, 'openssl')
  assert.equal(verifyOfficialRegistryEvidence(input).sourceId, input.source.sourceId)
  for (const mutate of [
    (value) => { value.verifiedParentAuthentication = null },
    (value) => { value.verifiedParentAuthentication.sourceId = 'other-postgresql' },
    (value) => { value.verifiedParentAuthentication.sourceArtifactSha256 = 'f'.repeat(64) },
    (value) => { value.verifiedParentAuthentication.signerCertificateSha256 = 'e'.repeat(64) },
    (value) => { value.verifiedParentAuthentication.timestampCertificateSha256 = 'd'.repeat(64) },
  ]) {
    const changed = structuredClone(input)
    mutate(changed)
    assert.throws(() => verifyOfficialRegistryEvidence(changed),
      /registry_metadata_binding_invalid/)
  }
})

test('combined policy digest is domain-separated and length-framed', () => {
  assert.notEqual(combinedPolicySha256(Buffer.from('ab'), Buffer.from('c')),
    combinedPolicySha256(Buffer.from('a'), Buffer.from('bc')))
  assert.notEqual(combinedPolicySha256(Buffer.from('publisher'), Buffer.from('registry')),
    combinedPolicySha256(Buffer.from('registry'), Buffer.from('publisher')))
})

test('sanitized closure schema rejects omissions, wrong types, surplus fields, and rooted paths', () => {
  const valid = closureFixture()
  assert.deepEqual(validateSanitizedClosure(valid, valid.exactSha),
    { processCount: 2, runtimeFileCount: 3, systemModuleCount: 1 })
  const mutations = [
    (value) => { delete value.processes[0].exitCode },
    (value) => { value.processes[0].sequence = '0' },
    (value) => { delete value.processes[0].startEventOrdinal },
    (value) => { value.processes[0].endEventOrdinal = 0 },
    (value) => { value.processes[0].sourceId = ' ' },
    (value) => { delete value.runtimeFiles[0].bytes },
    (value) => { value.runtimeFiles[0].uses = [] },
    (value) => { value.runtimeFiles[0].extra = true },
    (value) => { delete value.systemModules[0].bytes },
    (value) => { value.processCount = '1' },
    (value) => { value.selectedPorts = [54321, 54321] },
    (value) => { value.droppedBuffers = 1 },
    (value) => { value.droppedImportEvents = 1 },
    (value) => { value.lateImportEvents = 1 },
    (value) => { value.importCaptureStartedBeforeSpawn = false },
    (value) => { value.importCaptureDrainedAfterExit = false },
    (value) => { value.temporaryDataRemoved = false },
    (value) => { value.runtimeFiles[0].relativePath = '/absolute/node.exe' },
    (value) => { value.runtimeFiles[0].relativePath = '\\server\\share\\node.exe' },
    (value) => { value.runtimeFiles[0].relativePath = '\\?\\C:\\node.exe' },
    (value) => { value.runtimeFiles[0].relativePath = 'C:\\node.exe' },
    (value) => { value.runtimeFiles[0].relativePath = '../node.exe' },
    (value) => { value.runtimeFiles[0].relativePath = 'node/node.exe.' },
    (value) => { value.runtimeFiles[0].relativePath = 'node/node.exe ' },
    (value) => { value.runtimeFiles[0].relativePath = 'node/CON.txt' },
    (value) => { value.runtimeFiles[0].relativePath = 'node/no\u0000de.exe' },
    (value) => { delete value.sourceIdentity },
    (value) => { value.sourceIdentity.head = 'd'.repeat(40) },
    (value) => { value.sourceIdentity.tree = 'not-a-tree' },
    (value) => { value.sourceIdentity.clean = false },
    (value) => { value.sourceIdentity.gitBindingId = 'other-git' },
    (value) => { value.sourceIdentity.statusEvidenceSha256 = 'short' },
    (value) => { value.runtimeFiles[1].uses = ['loaded'] },
    (value) => { value.processes[1].imageBindingId = 'other-git' },
  ]
  for (const mutate of mutations) {
    const changed = structuredClone(valid); mutate(changed)
    assert.throws(() => validateSanitizedClosure(changed, valid.exactSha), /bootstrap_closure_/)
  }
})

test('import closure binds each observed import to a process and exact runtime file', () => {
  const valid = closureFixture()
  const cases = [
    [(value) => { value.imports = []; value.importCount = 0 }, 'inventory_invalid'],
    [(value) => { value.imports[0].processSequence = 4 }, 'import_invalid'],
    [(value) => { delete value.imports[0].eventOrdinal }, 'import_invalid'],
    [(value) => { value.imports[0].eventOrdinal = 0 }, 'import_invalid'],
    [(value) => { value.imports[0].eventOrdinal = 5 }, 'import_invalid'],
    [(value) => { value.imports[0].eventOrdinal = 1 }, 'import_invalid'],
    [(value) => { value.imports[0].bindingId = 'other' }, 'import_unbound'],
    [(value) => { value.imports[0].sourceId = 'other' }, 'import_unbound'],
    [(value) => { value.imports[0].relativePath = 'node/other.exe' }, 'import_unbound'],
    [(value) => { value.imports[0].relativePath = '../node.exe' }, 'import_invalid'],
    [(value) => { value.imports[0].sha256 = 'd'.repeat(64) }, 'import_unbound'],
    [(value) => { value.imports[0].sha256 = 'short' }, 'import_invalid'],
    [(value) => { value.runtimeFiles[2].uses = ['loaded'] }, 'import_unbound'],
    [(value) => { const replay = structuredClone(value.imports[0]);
      replay.eventOrdinal = 3; value.imports.push(replay); value.importCount++ },
      'import_duplicate'],
    [(value) => {
      const secondFile = structuredClone(value.runtimeFiles[2])
      secondFile.bindingId = 'second-module'
      secondFile.relativePath = 'node/npm/node_modules/other/index.js'
      value.runtimeFiles.push(secondFile); value.runtimeFileCount++
      const secondImport = structuredClone(value.imports[0])
      secondImport.bindingId = secondFile.bindingId
      secondImport.relativePath = secondFile.relativePath
      value.imports.push(secondImport); value.importCount++
    }, 'import_invalid'],
    [(value) => { value.imports[0].extra = true }, 'import_invalid'],
  ]
  for (const [mutate, reason] of cases) {
    const changed = structuredClone(valid)
    mutate(changed)
    assert.throws(() => validateSanitizedClosure(changed, valid.exactSha),
      new RegExp(`bootstrap_closure_${reason}`), reason)
  }
})

test('closure process graph and executed-image inventory reject fabricated ancestry', () => {
  const valid = closureFixture()
  const cases = [
    [(value) => { value.processes[1].sequence = 0 }, 'process_graph_invalid'],
    [(value) => { value.processes[1].startEventOrdinal = 0 }, 'process_graph_invalid'],
    [(value) => { value.processes[0].startEventOrdinal = 3 }, 'process_graph_invalid'],
    [(value) => { value.processes[0].endEventOrdinal = 3;
      value.processes[1].startEventOrdinal = 4;
      value.processes[1].endEventOrdinal = 6 }, 'process_graph_invalid'],
    [(value) => { value.processes[1].parentSequence = null }, 'process_graph_invalid'],
    [(value) => { value.processes[1].parentSequence = 7 }, 'process_graph_invalid'],
    [(value) => { value.processes[0].sequence = 2 }, 'process_graph_invalid'],
    [(value) => { value.processes[0].imageBindingId = 'other' }, 'process_image_unbound'],
    [(value) => { value.runtimeFiles[0].uses = ['loaded'] }, 'process_image_unbound'],
    [(value) => { value.runtimeFiles[1].bindingId = 'node-binding';
      value.runtimeFiles[1].sourceId = 'node-source' }, 'runtime_binding_ambiguous'],
    [(value) => { value.runtimeFiles[1].relativePath = 'NODE\\NODE.EXE' },
      'runtime_binding_ambiguous'],
    [(value) => {
      value.runtimeFiles.push({ bindingId: 'orphan', sourceId: 'orphan-source',
        relativePath: 'orphan.exe', bytes: 10, sha256: 'a'.repeat(64), uses: ['executed'] })
      value.runtimeFileCount++
    }, 'process_image_unobserved'],
  ]
  for (const [mutate, reason] of cases) {
    const changed = structuredClone(valid)
    mutate(changed)
    assert.throws(() => validateSanitizedClosure(changed, valid.exactSha),
      new RegExp(`bootstrap_closure_${reason}`), reason)
  }
})

test('retained evidence verifier requires exact stage schemas and cross-file digests', async () => {
  const exactSha = 'b'.repeat(40)
  const directory = await mkdtemp(join(tmpdir(), 'postgres17-evidence-contract-'))
  try {
    const bootstrapPolicy = JSON.parse(await readFile(new URL(
      '../hq/research/postgres17-windows-bootstrap-policy.json', import.meta.url)))
    const publisherPolicy = JSON.parse(await readFile(new URL(
      '../hq/research/postgres17-publisher-policy.json', import.meta.url)))
    const signer = publisherPolicy.approvedSigners[0]
    const candidate = {
      contract: 'supermega.postgres17-stage1-candidate.v1', authoritative: false,
      exactSha,
      platform: { os: 'windows', arch: 'x64', runner: 'windows-2022' },
      admission: { mode: 'capture-only', defaultEnabled: false,
        selectedRef: 'refs/heads/codex/postgres17-provenance-integration-20261031',
        installerExecutionAllowed: false, databaseStartAllowed: false,
        rehearsalReceiptAllowed: false },
      installer: {
        contract: 'supermega.windows-authenticode-observation.v1',
        artifactFileName: bootstrapPolicy.installer.fileName,
        artifactBytes: bootstrapPolicy.installer.bytes,
        artifactSha256: bootstrapPolicy.installer.sha256,
        signatureStatus: 'Valid', signatureType: 'Authenticode',
        signerCertificateSha256: signer.certificateSha256,
        signerSubject: signer.subject, signerIssuer: signer.issuer,
        timestampCertificateSha256: publisherPolicy.approvedTimestampCertificateSha256[0],
        timestampSubject: 'timestamp', ekuOids: ['1.3.6.1.5.5.7.3.3'],
      },
      documentation: { url: bootstrapPolicy.execution.authoritativeDocumentationUrl,
        sha256: bootstrapPolicy.execution.authoritativeDocumentationSha256 },
      executionPerformed: false, databaseRehearsalReceiptCreated: false,
      cleanup: { serviceInventoryUnchanged: true, temporaryDataRemoved: true,
        processOrPortCheckApplicable: false },
      secretValuesExposed: false,
    }
    const candidatePath = join(directory, 'postgres17-stage1-candidate.json')
    await writeFile(candidatePath, JSON.stringify(candidate))
    assert.deepEqual(await verifyEvidenceDirectory(directory, 'capture', exactSha),
      { stage: 'capture', exactSha, runner: 'windows-2022',
        selectedRef: 'refs/heads/codex/postgres17-provenance-integration-20261031' })
    for (const mutate of [
      (value) => { value.unexpected = true },
      (value) => { value.platform.runner = 'windows-2025' },
      (value) => { value.admission.defaultEnabled = true },
      (value) => { value.admission.selectedRef = 'refs/heads/main' },
      (value) => { value.admission.installerExecutionAllowed = true },
      (value) => { value.admission.databaseStartAllowed = true },
      (value) => { value.admission.rehearsalReceiptAllowed = true },
      (value) => { value.installer.artifactFileName = 'another-postgresql.exe' },
      (value) => { value.installer.artifactBytes++ },
      (value) => { value.installer.artifactSha256 = 'a'.repeat(64) },
      (value) => { value.installer.signerCertificateSha256 = 'c'.repeat(64) },
      (value) => { value.installer.signerSubject = 'other publisher' },
      (value) => { value.installer.signerIssuer = 'other issuer' },
      (value) => { value.installer.timestampCertificateSha256 = 'd'.repeat(64) },
      (value) => { value.installer.ekuOids = ['1.2.3'] },
      (value) => { value.documentation.url = 'https://example.invalid/docs' },
      (value) => { value.documentation.sha256 = 'e'.repeat(64) },
    ]) {
      const changed = structuredClone(candidate)
      mutate(changed)
      await writeFile(candidatePath, JSON.stringify(changed))
      await assert.rejects(verifyEvidenceDirectory(directory, 'capture', exactSha),
        /stage1_candidate_invalid/)
    }
  } finally {
    await rm(directory, { recursive: true, force: true })
  }

  const rehearsalDirectory = await mkdtemp(join(tmpdir(), 'postgres17-evidence-contract-'))
  try {
    const receiptBytes = Buffer.from('{"receipt":true}')
    const rawBytes = Buffer.from('{"raw":true}')
    const closure = closureFixture()
    closure.exactSha = exactSha
    closure.receiptSha256 = sha256(receiptBytes)
    closure.rawReceiptSha256 = sha256(rawBytes)
    const closureBytes = Buffer.from(JSON.stringify(closure))
    const cleanup = {
      contract: 'supermega.postgres17-stage2-cleanup.v1', authoritative: false,
      exactSha, serviceInventoryUnchanged: true, allSelectedPortsClosed: true,
      selectedPortCount: 1, temporaryDataRemoved: true, allProcessesExited: true,
      closureEvidenceSha256: sha256(closureBytes), receiptSha256: sha256(receiptBytes),
      rawReceiptSha256: sha256(rawBytes), receiptReconstructionRawRetained: true,
      secretValuesExposed: false,
    }
    await Promise.all([
      writeFile(join(rehearsalDirectory, 'postgres17-stage2-closure.json'), closureBytes),
      writeFile(join(rehearsalDirectory, 'postgres17-stage2-cleanup.json'), JSON.stringify(cleanup)),
      writeFile(join(rehearsalDirectory, 'postgres17-rehearsal.json'), receiptBytes),
      writeFile(join(rehearsalDirectory, 'postgres17-rehearsal.json.raw.json'), rawBytes),
    ])
    assert.deepEqual(await verifyEvidenceDirectory(rehearsalDirectory, 'rehearsal', exactSha),
      { stage: 'rehearsal', exactSha, receiptSha256: sha256(receiptBytes) })
    cleanup.selectedPortCount = 2
    await writeFile(join(rehearsalDirectory, 'postgres17-stage2-cleanup.json'), JSON.stringify(cleanup))
    await assert.rejects(verifyEvidenceDirectory(rehearsalDirectory, 'rehearsal', exactSha),
      /stage2_evidence_invalid/)
  } finally {
    await rm(rehearsalDirectory, { recursive: true, force: true })
  }
})

test('retained pure psycopg source metadata stays exact and pending', async () => {
  const [policyBytes, metadataBytes] = await Promise.all([
    readFile(new URL('../hq/research/postgres17-official-source-policy.json', import.meta.url)),
    readFile(new URL('../hq/research/postgres17-psycopg-3.3.4-pypi-release.json',
      import.meta.url)),
  ])
  const policy = JSON.parse(policyBytes)
  const artifact = policy.artifacts.find(({ component }) => component === 'psycopg')
  assert.deepEqual(artifact, {
    sourceId: 'psycopg-3.3.4-py3-none-any',
    component: 'psycopg',
    artifactHost: 'files.pythonhosted.org',
    metadataHost: 'pypi.org',
    artifactUrl:
      'https://files.pythonhosted.org/packages/5c/e0/7b3dee031daae7743609ce3c746565d4a3ed7c2c186479eb48e34e838c64/psycopg-3.3.4-py3-none-any.whl',
    metadataUrl: 'https://pypi.org/pypi/psycopg/3.3.4/json',
    packageName: 'psycopg',
    packageVersion: '3.3.4',
    platform: 'any',
    fileName: 'psycopg-3.3.4-py3-none-any.whl',
    bytes: 213001,
    sha256: 'b6bbc25ccf05c8fad3b061d9db2ef0909a555171b84b07f29458a447253d679a',
    metadataKind: 'pypi-json-v1',
    authenticationMethod: PYPI_RELEASE_JSON_METHOD,
    authenticationRequirements: {
      nonYanked: true,
      packageType: 'bdist_wheel',
      requiredWheelTag: 'py3-none-any',
    },
    metadataBytes: 5932,
    metadataSha256: '6803e7a5c0bf202fce4b9fd01d8cd1a1d036271652f538baacbc7fe0b88f2f93',
  })
  assert.equal(metadataBytes.length, artifact.metadataBytes)
  assert.equal(sha256(metadataBytes), artifact.metadataSha256)

  const metadata = JSON.parse(metadataBytes)
  assert.equal(metadata.info.name, artifact.packageName)
  assert.equal(metadata.info.version, artifact.packageVersion)
  const wheels = metadata.urls.filter(({ filename }) => filename === artifact.fileName)
  assert.equal(wheels.length, 1)
  assert.deepEqual({
    url: wheels[0].url,
    size: wheels[0].size,
    sha256: wheels[0].digests.sha256,
    packageType: wheels[0].packagetype,
    yanked: wheels[0].yanked,
  }, {
    url: artifact.artifactUrl,
    size: artifact.bytes,
    sha256: artifact.sha256,
    packageType: artifact.authenticationRequirements.packageType,
    yanked: false,
  })

  const inspection = inspectOfficialRegistryPolicy(policy)
  assert.equal(inspection.ready, false)
  assert.equal(inspection.artifactCount, 1)
  assert.ok(inspection.blockers.includes('registry_policy_not_reviewed'))
  assert.ok(inspection.blockers.includes('registry_policy_independent_approval_missing'))
  assert.ok(!inspection.blockers.includes('registry_component_missing:psycopg'))
  for (const component of ['python', 'psycopg_binary', 'openssl', 'node', 'git']) {
    assert.ok(inspection.blockers.includes('registry_component_missing:' + component))
  }
  assert.ok(inspection.blockers.includes('registry_bundle_parent_missing:postgresql'))
})
