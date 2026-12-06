import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import test from 'node:test'
import { implementationPaths } from '../kernel/database-rehearsal-evidence.mjs'
import {
  TASK6B_BINARY_CONTRACT,
  TASK6B_NATIVE_CANDIDATE_PATHS,
  TASK6B_RUN_CONTRACT,
  TASK6B_SOURCE_CONTRACT,
  TASK6C_BUILD_CONTRACT,
  TASK6C_TOOLCHAIN_CONTRACT,
  buildTask6cNativeCandidates,
  inspectTask6bSource,
  validateTask6cBuildOutputs,
  validateTask6bRunReceipt,
  validateTask6bSourceSnapshot,
} from './postgres17_task6b_native_admission.mjs'

const sha = (bytes) => createHash('sha256').update(bytes).digest('hex')
const json = (value) => Buffer.from(`${JSON.stringify(value)}\n`)
const head = '1'.repeat(40)
const tree = '2'.repeat(40)
const authorityDigest = `sha256:${'3'.repeat(64)}`

function sourceSnapshot() {
  const paths = implementationPaths.map((path, index) => ({
    path,
    mode: '100644',
    gitBlob: `${(index % 15) + 1}`.repeat(40).slice(0, 40),
    bytes: index + 1,
    sha256: `${(index % 15) + 1}`.repeat(64).slice(0, 64),
  }))
  return {
    contract: TASK6B_SOURCE_CONTRACT,
    authoritative: false,
    binaryAdmission: false,
    runEvidence: false,
    rehearsalAccepted: false,
    head,
    tree,
    clean: true,
    statusSha256: sha(Buffer.alloc(0)),
    indexFlagsSha256: sha(Buffer.from(
      implementationPaths.map((path) => `H ${path}\0`).join(''))),
    authority: {
      fileCount: paths.length,
      paths,
      implementationDigest: authorityDigest,
      pathManifestSha256: sha(Buffer.from(JSON.stringify(paths))),
    },
    nativeCandidates: {
      pathCount: TASK6B_NATIVE_CANDIDATE_PATHS.length,
      pathsSha256: sha(Buffer.from(JSON.stringify(TASK6B_NATIVE_CANDIDATE_PATHS))),
      admitted: false,
    },
  }
}

function fixture() {
  const source = sourceSnapshot()
  const sourceReceiptBytes = json(source)
  const sourceReceiptBeforeBytes = Buffer.from(sourceReceiptBytes)
  const sourceReceiptAfterBytes = Buffer.from(sourceReceiptBytes)
  const binaryPayloads = {
    'owned-process': Buffer.from('synthetic owned process binary'),
    'capture-qualifier': Buffer.from('synthetic capture qualifier binary'),
    'capture-host': Buffer.from('synthetic capture host binary'),
    'etl-reader': Buffer.from('synthetic etl reader binary'),
  }
  const buildManifestBytes = readFileSync(new URL(
    '../native-tool-build/BUILD-MANIFEST.json', import.meta.url))
  const buildManifest = JSON.parse(buildManifestBytes)
  const binaries = [
    ['owned-process', 'WindowsOwnedProcess.exe'],
    ['capture-qualifier', 'WindowsKernelCaptureProbe.exe'],
    ['capture-host', 'WindowsKernelCaptureHost.exe'],
    ['etl-reader', 'WindowsEtlFileReader.exe'],
  ].map(([role, fileName], index) => {
    const tool = buildManifest.toolBuilds[index]
    const sources = tool.sources.map((id) => buildManifest.sourceFiles.find(
      (source) => source.id === id)).map(({ id, path, bytes, sha256 }) =>
      ({ id, path, bytes, sha256 }))
    return { role, fileName,
    bytes: binaryPayloads[role].length, sha256: sha(binaryPayloads[role]),
    sourceReceiptSha256: sha(Buffer.from(JSON.stringify({ sources,
      compilerOptions: buildManifest.compilerOptions, references: tool.references }))) }
  })
  const toolchainReceipt = {
    contract: TASK6C_TOOLCHAIN_CONTRACT,
    authoritative: false,
    admitted: false,
    platform: 'win32',
    architecture: 'x64',
    buildManifestSha256: sha(buildManifestBytes),
    compiler: { version: buildManifest.compilerDistribution.version,
      bytes: buildManifest.compilerDistribution.executableBytes,
      sha256: buildManifest.compilerDistribution.executableSha256,
      inventoryFiles: buildManifest.compilerDistribution.inventoryFileCount,
      inventoryBytes: buildManifest.compilerDistribution.inventoryTotalBytes,
      inventorySha256: buildManifest.compilerDistribution.payloadManifestSha256 },
    references: structuredClone(buildManifest.referenceDirectory.assemblies),
    claims: { compilerExecuted: true, producedBinariesExecuted: false,
      publisherAuthenticated: false, runtimeClosureComplete: false,
      promotionEligible: false },
  }
  const toolchainReceiptBytes = json(toolchainReceipt)
  const candidatePaths = TASK6B_NATIVE_CANDIDATE_PATHS.map((path, index) => ({
    path, mode: '100644', gitBlob: `${(index % 9) + 1}`.repeat(40).slice(0, 40),
    bytes: path === 'native-tool-build/BUILD-MANIFEST.json'
      ? buildManifestBytes.length : index + 1,
    sha256: path === 'native-tool-build/BUILD-MANIFEST.json'
      ? sha(buildManifestBytes) : `${(index % 9) + 1}`.repeat(64).slice(0, 64),
  }))
  const buildReceipt = {
    contract: TASK6C_BUILD_CONTRACT,
    authoritative: false,
    admitted: false,
    promotionEligible: false,
    buildId: 'build-synthetic-12345678',
    source: { head, tree, receiptSha256: sha(sourceReceiptBytes),
      authorityFileCount: implementationPaths.length, authorityDigest,
      authorityManifestSha256: source.authority.pathManifestSha256 },
    nativeCandidates: { pathCount: candidatePaths.length,
      pathsSha256: sha(Buffer.from(JSON.stringify(candidatePaths))), paths: candidatePaths },
    buildManifestSha256: toolchainReceipt.buildManifestSha256,
    toolchainReceiptSha256: sha(toolchainReceiptBytes),
    freshRoots: 2,
    deterministicOutputsEqual: true,
    binaries: binaries.map((binary) => ({ ...binary, compilerOutputBytes: 0, buildCount: 2 })),
    claims: { binariesExecuted: false, independentlyReviewed: false,
      runtimeClosureComplete: false, rehearsalRun: false, promotionEligible: false },
  }
  const buildReceiptBytes = json(buildReceipt)
  const admission = {
    contract: TASK6B_BINARY_CONTRACT,
    status: 'reviewed',
    independentlyReviewed: true,
    exactHead: head,
    exactTree: tree,
    authorityManifestSha256: source.authority.pathManifestSha256,
    buildReceiptSha256: sha(buildReceiptBytes),
    toolchainReceiptSha256: sha(toolchainReceiptBytes),
    binaries,
  }
  const binaryAdmissionBytes = json(admission)
  const traceBytes = Buffer.from('synthetic finalized trace; not ETL\n')
  const workloadReceiptBytes = json({ contract: 'synthetic-workload.v1', ok: true })
  const ids = { nonce: 'nonce-12345678', sessionId: 'session-12345678',
    runId: 'run-12345678' }
  const readerOutput = {
    contract: 'supermega.pg17.task6b-reader-output.v1',
    ...ids,
    traceBytes: traceBytes.length,
    traceSha256: sha(traceBytes),
    eventsLost: 0,
    buffersLost: 0,
    buffersRead: 2,
    buffersWritten: 2,
    bufferCallbacks: 2,
    recordCallbacks: 10,
    allInputConsumed: true,
    headerFinalized: true,
    processTraceReturnedSuccess: true,
    closeTraceReturnedSuccess: true,
    callbackFailure: false,
  }
  const readerOutputBytes = json(readerOutput)
  const receipt = {
    contract: TASK6B_RUN_CONTRACT,
    authoritative: false,
    rehearsalAccepted: false,
    source: {
      head,
      tree,
      clean: true,
      authorityFileCount: implementationPaths.length,
      authorityDigest,
      authorityManifestSha256: source.authority.pathManifestSha256,
    },
    binaryAdmissionSha256: sha(binaryAdmissionBytes),
    run: {
      contract: 'supermega.pg17.task6b-run.v1',
      ...ids,
      phases: ['source-preflight', 'collectors-armed', 'workload-started',
        'workload-exited', 'trace-finalized', 'reader-completed',
        'collectors-drained', 'cleanup-confirmed', 'source-rechecked'],
      sourceReceiptBeforeSpawnSha256: sha(sourceReceiptBytes),
      sourceReceiptAfterCleanupSha256: sha(sourceReceiptBytes),
      ownedProcessBinarySha256: binaries[0].sha256,
      createdSuspended: true,
      assignedToOwnedJobBeforeResume: true,
      resumedExactlyOnce: true,
      collectorsArmedBeforeSpawn: true,
      workloadExitCode: 0,
      ownedProcessExitCode: 0,
      allProcessesExited: true,
      ownedProcessCleanupConfirmed: true,
      workloadReceiptBytes: workloadReceiptBytes.length,
      workloadReceiptSha256: sha(workloadReceiptBytes),
    },
    trace: {
      contract: 'supermega.pg17.task6b-trace.v1',
      ...ids,
      binarySha256: binaries[2].sha256,
      bytes: traceBytes.length,
      sha256: sha(traceBytes),
      finalized: true,
      eventsLost: 0,
      buffersLost: 0,
      buffersWritten: 2,
      descendantCorrelationComplete: true,
      completeOrdering: true,
      importCaptureStartedBeforeSpawn: true,
      importCaptureDrainedAfterExit: true,
      droppedImportEvents: 0,
      lateImportEvents: 0,
    },
    reader: {
      contract: 'supermega.pg17.task6b-reader.v1',
      ...ids,
      binarySha256: binaries[3].sha256,
      inputTraceBytes: traceBytes.length,
      inputTraceSha256: sha(traceBytes),
      outputBytes: readerOutputBytes.length,
      outputSha256: sha(readerOutputBytes),
      headerFinalized: true,
      processTraceReturnedSuccess: true,
      closeTraceReturnedSuccess: true,
      eventsLost: 0,
      buffersLost: 0,
      buffersRead: 2,
      buffersWritten: 2,
      bufferCallbacks: 2,
      recordCallbacks: 10,
      allInputConsumed: true,
    },
    cleanup: { ...ids, allProcessesExited: true, serviceInventoryUnchanged: true,
      allSelectedPortsClosed: true, temporaryDataRemoved: true,
      cleanupConfirmed: true },
    claims: { calibrationOnly: true, authenticatedRehearsal: false,
      productionMutated: false, secretsExposed: false,
      nativeCandidatesAdmittedBySource: false, promotionEligible: false },
  }
  const expected = {
    head,
    tree,
    authorityDigest,
    authorityManifestSha256: source.authority.pathManifestSha256,
    sourceReceiptSha256: sha(sourceReceiptBytes),
    binaryAdmissionSha256: sha(binaryAdmissionBytes),
  }
  const args = { sourceReceiptBeforeBytes, sourceReceiptAfterBytes,
    binaryAdmissionBytes, buildReceiptBytes, toolchainReceiptBytes, buildManifestBytes,
    binaryBytes: binaryPayloads, traceBytes, readerOutputBytes,
    workloadReceiptBytes, expected }
  return { source, admission, buildReceipt, toolchainReceipt, readerOutput,
    receipt, args }
}

function run(fixture) {
  return validateTask6bRunReceipt({ ...fixture.args,
    receiptBytes: json(fixture.receipt) })
}

test('authority inventory adds only Task6b validator source and keeps native candidates excluded', () => {
  assert.equal(implementationPaths.length, 85)
  assert.ok(implementationPaths.includes('tools/postgres17_task6b_native_admission.mjs'))
  assert.ok(implementationPaths.includes('tools/postgres17_task6b_native_admission.test.mjs'))
  assert.equal(TASK6B_NATIVE_CANDIDATE_PATHS.length, 20)
  assert.deepEqual(implementationPaths.filter((path) =>
    TASK6B_NATIVE_CANDIDATE_PATHS.includes(path)), [])
})

test('source snapshot binds exact authority set without admitting native candidates', () => {
  const source = sourceSnapshot()
  assert.equal(validateTask6bSourceSnapshot(source, { head, tree,
    authorityDigest }).nativeCandidates.admitted, false)
  for (const mutate of [
    (value) => { value.head = '9'.repeat(40) },
    (value) => { value.clean = false },
    (value) => { value.authority.implementationDigest = `sha256:${'9'.repeat(64)}` },
    (value) => { value.authority.paths.pop(); value.authority.fileCount-- },
    (value) => { value.authority.paths.reverse() },
    (value) => { value.authority.paths[0].path = TASK6B_NATIVE_CANDIDATE_PATHS[0] },
    (value) => { value.nativeCandidates.admitted = true },
  ]) {
    const changed = structuredClone(source)
    mutate(changed)
    assert.throws(() => validateTask6bSourceSnapshot(changed, {
      head, tree, authorityDigest }), /task6b_/)
  }
  assert.throws(() => validateTask6bSourceSnapshot(source, { head, tree,
    authorityDigest: 'sha256:d13235aa827be8d4860a7f79b2b3f6aaa7e051f076f73025d796cd87f862614b' }),
  /task6b_source_authority_stale/)
})

test('matching source, reviewed binary receipt, run, trace and reader remain nonauthoritative', () => {
  const f = fixture()
  assert.deepEqual(run(f), {
    ok: true,
    contract: TASK6B_RUN_CONTRACT,
    sourceBound: true,
    binaryAdmissionReceiptBound: true,
    runTraceReaderBound: true,
    admissionAuthorityVerified: false,
    executionAccepted: false,
    authoritative: false,
    rehearsalAccepted: false,
  })
})

test('candidate build requires two identical outputs for all four native roles', () => {
  const outputs = new Map([
    ['WindowsOwnedProcess.exe', [{ bytes: Buffer.from('owned'), compilerOutputBytes: 0 },
      { bytes: Buffer.from('owned'), compilerOutputBytes: 0 }]],
    ['WindowsKernelCaptureProbe.exe', [{ bytes: Buffer.from('probe'), compilerOutputBytes: 1 },
      { bytes: Buffer.from('probe'), compilerOutputBytes: 1 }]],
    ['WindowsKernelCaptureHost.exe', [{ bytes: Buffer.from('host'), compilerOutputBytes: 0 },
      { bytes: Buffer.from('host'), compilerOutputBytes: 0 }]],
    ['WindowsEtlFileReader.exe', [{ bytes: Buffer.from('reader'), compilerOutputBytes: 0 },
      { bytes: Buffer.from('reader'), compilerOutputBytes: 0 }]],
  ])
  assert.equal(validateTask6cBuildOutputs(outputs), true)
  const changed = new Map(outputs)
  changed.set('WindowsKernelCaptureHost.exe', [
    { bytes: Buffer.from('host-one'), compilerOutputBytes: 0 },
    { bytes: Buffer.from('host-two'), compilerOutputBytes: 0 },
  ])
  assert.throws(() => validateTask6cBuildOutputs(changed),
    /task6c_binary_nondeterministic/)
  const missingHost = new Map(outputs)
  missingHost.delete('WindowsKernelCaptureHost.exe')
  assert.throws(() => validateTask6cBuildOutputs(missingHost),
    /task6c_binary_set_invalid/)
})

test('reviewed Roslyn inventory uses deterministic code-unit path ordering', () => {
  const manifest = JSON.parse(readFileSync(new URL(
    '../native-tool-build/BUILD-MANIFEST.json', import.meta.url)))
  const paths = manifest.compilerDistribution.inventoryFiles.map(({ path }) => path)
  assert.deepEqual(paths, [...paths].sort())
})

test('native candidate builder refuses a non-Windows x64 host before filesystem work', async () => {
  await assert.rejects(buildTask6cNativeCandidates(), /task6c_windows_x64_only/)
})

test('run receipt refuses stale, cross-run, lossy, partial, changed or overclaimed evidence', () => {
  const cases = [
    ['source head', (f) => { f.receipt.source.head = '9'.repeat(40) }],
    ['changed source after cleanup', (f) => {
      const changed = sourceSnapshot()
      changed.clean = false
      f.args.sourceReceiptAfterBytes = json(changed)
    }],
    ['binary admission digest', (f) => { f.args.expected.binaryAdmissionSha256 = '9'.repeat(64) }],
    ['unreviewed binary', (f) => { f.admission.independentlyReviewed = false;
      f.args.binaryAdmissionBytes = json(f.admission)
      f.args.expected.binaryAdmissionSha256 = sha(f.args.binaryAdmissionBytes)
      f.receipt.binaryAdmissionSha256 = f.args.expected.binaryAdmissionSha256 }],
    ['build receipt bytes', (f) => { f.args.buildReceiptBytes = json({ changed: true }) }],
    ['build manifest bytes', (f) => {
      f.args.buildManifestBytes = Buffer.from('{"schema":"substituted"}\n') }],
    ['toolchain receipt bytes', (f) => {
      f.args.toolchainReceiptBytes = json({ changed: true }) }],
    ['rehashed substituted compiler identity', (f) => {
      f.toolchainReceipt.compiler.version = 'substituted-compiler'
      f.args.toolchainReceiptBytes = json(f.toolchainReceipt)
      f.buildReceipt.toolchainReceiptSha256 = sha(f.args.toolchainReceiptBytes)
      f.args.buildReceiptBytes = json(f.buildReceipt)
      f.admission.toolchainReceiptSha256 = sha(f.args.toolchainReceiptBytes)
      f.admission.buildReceiptSha256 = sha(f.args.buildReceiptBytes)
      f.args.binaryAdmissionBytes = json(f.admission)
      f.args.expected.binaryAdmissionSha256 = sha(f.args.binaryAdmissionBytes)
      f.receipt.binaryAdmissionSha256 = f.args.expected.binaryAdmissionSha256 }],
    ['rehashed substituted native candidate path', (f) => {
      f.buildReceipt.nativeCandidates.paths[0].path = 'native-substitution.invalid'
      f.buildReceipt.nativeCandidates.pathsSha256 = sha(Buffer.from(
        JSON.stringify(f.buildReceipt.nativeCandidates.paths)))
      f.args.buildReceiptBytes = json(f.buildReceipt)
      f.admission.buildReceiptSha256 = sha(f.args.buildReceiptBytes)
      f.args.binaryAdmissionBytes = json(f.admission)
      f.args.expected.binaryAdmissionSha256 = sha(f.args.binaryAdmissionBytes)
      f.receipt.binaryAdmissionSha256 = f.args.expected.binaryAdmissionSha256 }],
    ['binary bytes', (f) => {
      f.args.binaryBytes = { ...f.args.binaryBytes,
        'capture-host': Buffer.from('substituted host binary') } }],
    ['build source receipt binding', (f) => {
      f.buildReceipt.source.receiptSha256 = '9'.repeat(64)
      f.args.buildReceiptBytes = json(f.buildReceipt)
      f.admission.buildReceiptSha256 = sha(f.args.buildReceiptBytes)
      f.args.binaryAdmissionBytes = json(f.admission)
      f.args.expected.binaryAdmissionSha256 = sha(f.args.binaryAdmissionBytes)
      f.receipt.binaryAdmissionSha256 = f.args.expected.binaryAdmissionSha256 }],
    ['run order', (f) => { f.receipt.run.phases.reverse() }],
    ['owned process', (f) => { f.receipt.run.assignedToOwnedJobBeforeResume = false }],
    ['cross-run trace', (f) => { f.receipt.trace.runId = 'run-other-1234' }],
    ['qualification probe substituted for workload host', (f) => {
      f.receipt.trace.binarySha256 = f.admission.binaries[1].sha256 }],
    ['trace bytes', (f) => { f.args.traceBytes = Buffer.from('changed trace') }],
    ['trace loss', (f) => { f.receipt.trace.eventsLost = 1 }],
    ['late import', (f) => { f.receipt.trace.lateImportEvents = 1 }],
    ['reader input', (f) => { f.receipt.reader.inputTraceSha256 = '9'.repeat(64) }],
    ['reader loss', (f) => { f.receipt.reader.buffersLost = 1 }],
    ['reader partial', (f) => { f.receipt.reader.buffersRead = 1 }],
    ['reader output finalization', (f) => {
      f.readerOutput.headerFinalized = false
      f.args.readerOutputBytes = json(f.readerOutput)
      f.receipt.reader.outputBytes = f.args.readerOutputBytes.length
      f.receipt.reader.outputSha256 = sha(f.args.readerOutputBytes)
    }],
    ['reader output', (f) => { f.args.readerOutputBytes = json({ changed: true }) }],
    ['workload receipt', (f) => { f.args.workloadReceiptBytes = json({ changed: true }) }],
    ['cleanup', (f) => { f.receipt.cleanup.cleanupConfirmed = false }],
    ['overclaim', (f) => { f.receipt.claims.authenticatedRehearsal = true }],
  ]
  for (const [name, mutate] of cases) {
    const f = fixture()
    mutate(f)
    assert.throws(() => run(f), /task6[bc]_/, name)
  }
})

test('sanitized JSON inputs refuse secrets and host paths', () => {
  for (const text of [
    '{"connectionString":"postgresql://secret"}',
    '{"path":"C:\\\\Users\\\\runneradmin\\\\trace.etl"}',
    '{"path":"postgre\\u0073ql://secret"}',
  ]) {
    const f = fixture()
    f.args.workloadReceiptBytes = Buffer.from(text)
    f.receipt.run.workloadReceiptBytes = f.args.workloadReceiptBytes.length
    f.receipt.run.workloadReceiptSha256 = sha(f.args.workloadReceiptBytes)
    assert.throws(() => run(f), /task6b_workload_receipt_not_sanitized/)
  }
})

test('real Git inspector refuses dirty, untracked and special-index source state', async (t) => {
  const git = '/usr/bin/git'
  const root = await mkdtemp(join(tmpdir(), 'task6b-source-inspector-'))
  t.after(() => rm(root, { recursive: true, force: true }))
  execFileSync(git, ['init', '-q'], { cwd: root })
  execFileSync(git, ['config', 'user.name', 'Task6b fixture'], { cwd: root })
  execFileSync(git, ['config', 'user.email', 'task6b@example.invalid'], { cwd: root })
  for (const path of implementationPaths) {
    await mkdir(dirname(join(root, path)), { recursive: true })
    await writeFile(join(root, path), `synthetic authority source: ${path}\n`)
  }
  execFileSync(git, ['add', '--', ...implementationPaths], { cwd: root })
  execFileSync(git, ['commit', '-q', '-m', 'synthetic Task6b source'], { cwd: root })
  const expectedHead = execFileSync(git, ['rev-parse', 'HEAD'], {
    cwd: root, encoding: 'utf8' }).trim()
  const expectedTree = execFileSync(git, ['rev-parse', 'HEAD^{tree}'], {
    cwd: root, encoding: 'utf8' }).trim()
  assert.equal((await inspectTask6bSource({ repositoryRoot: root,
    gitExecutable: git, expectedHead, expectedTree })).authority.fileCount, 85)

  const target = implementationPaths[0]
  await writeFile(join(root, 'untracked.txt'), 'untracked\n')
  await assert.rejects(inspectTask6bSource({ repositoryRoot: root,
    gitExecutable: git, expectedHead, expectedTree }), /task6b_source_not_clean/)
  await rm(join(root, 'untracked.txt'))
  await writeFile(join(root, target), 'changed\n')
  await assert.rejects(inspectTask6bSource({ repositoryRoot: root,
    gitExecutable: git, expectedHead, expectedTree }), /task6b_source_not_clean/)
  execFileSync(git, ['checkout', '-q', '--', target], { cwd: root })

  execFileSync(git, ['update-index', '--assume-unchanged', target], { cwd: root })
  await assert.rejects(inspectTask6bSource({ repositoryRoot: root,
    gitExecutable: git, expectedHead, expectedTree }), /task6b_source_index_flags_invalid/)
  execFileSync(git, ['update-index', '--no-assume-unchanged', target], { cwd: root })
  execFileSync(git, ['update-index', '--skip-worktree', target], { cwd: root })
  await assert.rejects(inspectTask6bSource({ repositoryRoot: root,
    gitExecutable: git, expectedHead, expectedTree }), /task6b_source_index_flags_invalid/)
})
