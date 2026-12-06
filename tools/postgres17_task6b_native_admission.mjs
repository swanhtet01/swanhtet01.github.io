import { createHash, randomUUID } from 'node:crypto'
import { copyFile, lstat, mkdir, mkdtemp, readFile, readdir, realpath,
  writeFile } from 'node:fs/promises'
import { dirname, isAbsolute, join, relative, resolve, sep } from 'node:path'
import { spawnSync } from 'node:child_process'
import { pathToFileURL } from 'node:url'
import { implementationPaths } from '../kernel/database-rehearsal-evidence.mjs'

export const TASK6B_SOURCE_CONTRACT = 'supermega.pg17.task6b-source-admission.v1'
export const TASK6B_BINARY_CONTRACT = 'supermega.pg17.task6b-native-binary-admission.v1'
export const TASK6B_RUN_CONTRACT = 'supermega.pg17.task6b-native-run-receipt.v1'
export const TASK6C_TOOLCHAIN_CONTRACT = 'supermega.pg17.task6c-toolchain-candidate.v1'
export const TASK6C_BUILD_CONTRACT = 'supermega.pg17.task6c-native-build-candidate.v1'

// These source candidates remain outside database rehearsal authority. A future
// independently reviewed binary admission receipt must bind built artifacts;
// this module never treats source presence as binary admission.
export const TASK6B_NATIVE_CANDIDATE_PATHS = Object.freeze([
  '.gitattributes',
  'native-capture-integration/qualify_capture.mjs',
  'native-capture-integration/qualify_capture.test.mjs',
  'native-etl-file-reader/RECEIPT.json',
  'native-etl-file-reader/WindowsEtlFileReader.cs',
  'native-etl-file-reader/run_reader_negatives.mjs',
  'native-etl-file-reader/verify_etl_layout.cpp',
  'native-kernel-probe/WindowsKernelCaptureProbe.cs',
  'native-kernel-probe/run_probe_validation.mjs',
  'native-kernel-session/CaptureOfflineTests.cs',
  'native-kernel-session/WindowsKernelCapture.cs',
  'native-kernel-session/WindowsKernelCaptureHost.cs',
  'native-kernel-session/run_host_validation.mjs',
  'native-kernel-session/verify_kernel_capture_layout.cpp',
  'native-owned-process/RECEIPT.json',
  'native-owned-process/WindowsOwnedProcess.cs',
  'native-owned-process/owned_windows_process.mjs',
  'native-owned-process/owned_windows_process.test.mjs',
  'native-tool-build/BUILD-MANIFEST.json',
  'native-tool-build/SOURCE-COMPOSITION-RECEIPT.json',
])

const SHA256 = /^[0-9a-f]{64}$/
const GIT_OBJECT = /^[0-9a-f]{40}$/
const RUN_ID = /^[a-z0-9][a-z0-9._-]{7,127}$/
const MAX_SOURCE_BYTES = 16 * 1024 * 1024
const MAX_TRACE_BYTES = 256 * 1024 * 1024
const MAX_JSON_BYTES = 4 * 1024 * 1024
const BINARY_ROLES = Object.freeze([
  ['owned-process', 'WindowsOwnedProcess.exe'],
  ['capture-qualifier', 'WindowsKernelCaptureProbe.exe'],
  ['capture-host', 'WindowsKernelCaptureHost.exe'],
  ['etl-reader', 'WindowsEtlFileReader.exe'],
])
const RUN_PHASES = Object.freeze([
  'source-preflight', 'collectors-armed', 'workload-started', 'workload-exited',
  'trace-finalized', 'reader-completed', 'collectors-drained', 'cleanup-confirmed',
  'source-rechecked',
])

function fail(code) { throw new Error(code) }
function record(value) { return Boolean(value) && typeof value === 'object' && !Array.isArray(value) }
function exact(value, keys) {
  return record(value)
    && Object.keys(value).sort().join('\0') === [...keys].sort().join('\0')
}
function integer(value, minimum, maximum = Number.MAX_SAFE_INTEGER) {
  return Number.isSafeInteger(value) && value >= minimum && value <= maximum
}
function digest(bytes) { return createHash('sha256').update(bytes).digest('hex') }
function gitBlob(bytes) {
  return createHash('sha1').update(`blob ${bytes.length}\0`).update(bytes).digest('hex')
}
function safeJson(bytes, label, maximum = MAX_JSON_BYTES) {
  if (!Buffer.isBuffer(bytes) || bytes.length < 2 || bytes.length > maximum) {
    fail(`task6b_${label}_bytes_invalid`)
  }
  const text = bytes.toString('utf8')
  if (text.includes('\ufffd')) fail(`task6b_${label}_not_sanitized`)
  let value
  try { value = JSON.parse(text) } catch { fail(`task6b_${label}_json_invalid`) }
  const visit = (current) => {
    if (typeof current === 'string') {
      if (/postgres(?:ql)?:\/\//i.test(current) || /C:\\Users\\|runneradmin/i.test(current)) {
        fail(`task6b_${label}_not_sanitized`)
      }
      return
    }
    if (Array.isArray(current)) { current.forEach(visit); return }
    if (record(current)) {
      for (const [key, nested] of Object.entries(current)) {
        if (/^(?:password|connectionString|rowContents)$/i.test(key)) {
          fail(`task6b_${label}_not_sanitized`)
        }
        visit(nested)
      }
    }
  }
  visit(value)
  return value
}
function validDigest(value) { return typeof value === 'string' && SHA256.test(value) }
function validImplementationDigest(value) {
  return typeof value === 'string' && /^sha256:[0-9a-f]{64}$/.test(value)
}
function sameArray(left, right) {
  return Array.isArray(left) && Array.isArray(right)
    && left.length === right.length && left.every((value, index) => value === right[index])
}

function git(repositoryRoot, gitExecutable, args, { binary = false } = {}) {
  if (!isAbsolute(repositoryRoot || '') || !isAbsolute(gitExecutable || '')) {
    fail('task6b_source_git_arguments_invalid')
  }
  const environment = Object.fromEntries(Object.entries(process.env)
    .filter(([key]) => !key.toUpperCase().startsWith('GIT_')))
  const result = spawnSync(gitExecutable, ['--no-optional-locks',
    '-c', 'core.fsmonitor=false', '-c', 'core.untrackedCache=false', ...args], {
    cwd: repositoryRoot,
    encoding: binary ? null : 'utf8',
    windowsHide: true,
    timeout: 20_000,
    maxBuffer: 16 * 1024 * 1024,
    env: { ...environment, GIT_OPTIONAL_LOCKS: '0', GIT_TERMINAL_PROMPT: '0',
      GIT_CONFIG_NOSYSTEM: '1', GIT_ATTR_NOSYSTEM: '1' },
  })
  if (result.status !== 0 || result.error) fail('task6b_source_git_failed')
  return binary ? result.stdout : result.stdout.trim()
}

function parseIndex(buffer) {
  const rows = new Map()
  for (const entry of buffer.toString('utf8').split('\0').filter(Boolean)) {
    const match = entry.match(/^(100644|100755) ([0-9a-f]{40}) 0\t(.+)$/)
    if (!match || rows.has(match[3])) fail('task6b_source_index_invalid')
    rows.set(match[3], { mode: match[1], gitBlob: match[2] })
  }
  return rows
}

function parseFlags(buffer) {
  const rows = new Map()
  for (const entry of buffer.toString('utf8').split('\0').filter(Boolean)) {
    const match = entry.match(/^(.?) (.+)$/s)
    if (!match || rows.has(match[2])) fail('task6b_source_index_flags_invalid')
    rows.set(match[2], match[1])
  }
  return rows
}

export function validateTask6bSourceSnapshot(snapshot, expected) {
  const keys = ['contract', 'authoritative', 'binaryAdmission', 'runEvidence',
    'rehearsalAccepted', 'head', 'tree', 'clean', 'statusSha256',
    'indexFlagsSha256', 'authority', 'nativeCandidates']
  if (!exact(snapshot, keys) || snapshot.contract !== TASK6B_SOURCE_CONTRACT
    || snapshot.authoritative !== false || snapshot.binaryAdmission !== false
    || snapshot.runEvidence !== false || snapshot.rehearsalAccepted !== false
    || snapshot.clean !== true || !GIT_OBJECT.test(snapshot.head || '')
    || !GIT_OBJECT.test(snapshot.tree || '')
    || snapshot.statusSha256 !== digest(Buffer.alloc(0))
    || snapshot.indexFlagsSha256 !== digest(Buffer.from(
      implementationPaths.map((path) => `H ${path}\0`).join('')))
    || !record(expected) || snapshot.head !== expected.head
    || snapshot.tree !== expected.tree) {
    fail('task6b_source_identity_invalid')
  }
  const authority = snapshot.authority
  if (!exact(authority, ['fileCount', 'paths', 'implementationDigest',
    'pathManifestSha256']) || !Array.isArray(authority.paths)
    || authority.fileCount !== implementationPaths.length
    || authority.paths.length !== implementationPaths.length
    || !validImplementationDigest(authority.implementationDigest)
    || !validDigest(authority.pathManifestSha256)) {
    fail('task6b_source_authority_invalid')
  }
  const names = authority.paths.map((entry) => entry?.path)
  if (!sameArray(names, implementationPaths) || new Set(names).size !== names.length
    || names.some((path) => TASK6B_NATIVE_CANDIDATE_PATHS.includes(path))) {
    fail('task6b_source_authority_paths_invalid')
  }
  for (const entry of authority.paths) {
    if (!exact(entry, ['path', 'mode', 'gitBlob', 'bytes', 'sha256'])
      || !['100644', '100755'].includes(entry.mode)
      || !GIT_OBJECT.test(entry.gitBlob || '')
      || !integer(entry.bytes, 1, MAX_SOURCE_BYTES)
      || !validDigest(entry.sha256)) fail('task6b_source_authority_manifest_invalid')
  }
  if (digest(Buffer.from(JSON.stringify(authority.paths))) !== authority.pathManifestSha256) {
    fail('task6b_source_authority_manifest_invalid')
  }
  const native = snapshot.nativeCandidates
  if (!exact(native, ['pathCount', 'pathsSha256', 'admitted'])
    || native.pathCount !== TASK6B_NATIVE_CANDIDATE_PATHS.length
    || native.pathsSha256 !== digest(Buffer.from(JSON.stringify(TASK6B_NATIVE_CANDIDATE_PATHS)))
    || native.admitted !== false) fail('task6b_native_candidates_invalid')
  if (expected.authorityDigest !== undefined
    && authority.implementationDigest !== expected.authorityDigest) {
    fail('task6b_source_authority_stale')
  }
  if (expected.authorityManifestSha256 !== undefined
    && authority.pathManifestSha256 !== expected.authorityManifestSha256) {
    fail('task6b_source_authority_stale')
  }
  return snapshot
}

export async function inspectTask6bSource({ repositoryRoot, gitExecutable,
  expectedHead, expectedTree, expectedAuthorityDigest,
  expectedAuthorityManifestSha256 } = {}) {
  if (!GIT_OBJECT.test(expectedHead || '') || !GIT_OBJECT.test(expectedTree || '')) {
    fail('task6b_source_expected_identity_invalid')
  }
  const head = git(repositoryRoot, gitExecutable, ['rev-parse', '--verify', 'HEAD'])
  const tree = git(repositoryRoot, gitExecutable, ['rev-parse', '--verify', 'HEAD^{tree}'])
  const status = git(repositoryRoot, gitExecutable,
    ['status', '--porcelain=v1', '-z', '--untracked-files=all'], { binary: true })
  if (status.length !== 0) fail('task6b_source_not_clean')
  const indexBytes = git(repositoryRoot, gitExecutable,
    ['ls-files', '-s', '-z', '--', ...implementationPaths], { binary: true })
  const flagBytes = git(repositoryRoot, gitExecutable,
    ['ls-files', '-v', '-z', '--', ...implementationPaths], { binary: true })
  const index = parseIndex(indexBytes)
  const flags = parseFlags(flagBytes)
  if (index.size !== implementationPaths.length || flags.size !== implementationPaths.length
    || implementationPaths.some((path) => flags.get(path) !== 'H')) {
    fail('task6b_source_index_flags_invalid')
  }
  const sourceDigest = createHash('sha256')
  const paths = []
  for (const path of implementationPaths) {
    const item = await lstat(resolve(repositoryRoot, path))
    const indexed = index.get(path)
    if (!indexed || !item.isFile() || item.isSymbolicLink()
      || item.size < 1 || item.size > MAX_SOURCE_BYTES) {
      fail('task6b_source_file_invalid')
    }
    const bytes = await readFile(resolve(repositoryRoot, path))
    const after = await lstat(resolve(repositoryRoot, path))
    if (bytes.length !== item.size || gitBlob(bytes) !== indexed.gitBlob
      || !after.isFile() || after.isSymbolicLink() || after.size !== item.size
      || after.dev !== item.dev || after.ino !== item.ino
      || after.mtimeMs !== item.mtimeMs) {
      fail('task6b_source_file_changed')
    }
    let text
    try { text = new TextDecoder('utf-8', { fatal: true }).decode(bytes) }
    catch { fail('task6b_source_utf8_invalid') }
    sourceDigest.update(path, 'utf8')
    sourceDigest.update('\0', 'utf8')
    sourceDigest.update(text.replace(/\r\n/g, '\n'), 'utf8')
    sourceDigest.update('\0', 'utf8')
    paths.push({ path, mode: indexed.mode, gitBlob: indexed.gitBlob,
      bytes: bytes.length, sha256: digest(bytes) })
  }
  const headAfter = git(repositoryRoot, gitExecutable, ['rev-parse', '--verify', 'HEAD'])
  const treeAfter = git(repositoryRoot, gitExecutable,
    ['rev-parse', '--verify', 'HEAD^{tree}'])
  const statusAfter = git(repositoryRoot, gitExecutable,
    ['status', '--porcelain=v1', '-z', '--untracked-files=all'], { binary: true })
  const indexAfter = git(repositoryRoot, gitExecutable,
    ['ls-files', '-s', '-z', '--', ...implementationPaths], { binary: true })
  const flagsAfter = git(repositoryRoot, gitExecutable,
    ['ls-files', '-v', '-z', '--', ...implementationPaths], { binary: true })
  if (headAfter !== head || treeAfter !== tree || statusAfter.length !== 0
    || !indexAfter.equals(indexBytes) || !flagsAfter.equals(flagBytes)) {
    fail('task6b_source_changed_during_inspection')
  }
  const snapshot = {
    contract: TASK6B_SOURCE_CONTRACT,
    authoritative: false,
    binaryAdmission: false,
    runEvidence: false,
    rehearsalAccepted: false,
    head,
    tree,
    clean: true,
    statusSha256: digest(status),
    indexFlagsSha256: digest(flagBytes),
    authority: {
      fileCount: paths.length,
      paths,
      implementationDigest: `sha256:${sourceDigest.digest('hex')}`,
      pathManifestSha256: digest(Buffer.from(JSON.stringify(paths))),
    },
    nativeCandidates: {
      pathCount: TASK6B_NATIVE_CANDIDATE_PATHS.length,
      pathsSha256: digest(Buffer.from(JSON.stringify(TASK6B_NATIVE_CANDIDATE_PATHS))),
      admitted: false,
    },
  }
  return validateTask6bSourceSnapshot(snapshot, {
    head: expectedHead,
    tree: expectedTree,
    authorityDigest: expectedAuthorityDigest,
    authorityManifestSha256: expectedAuthorityManifestSha256,
  })
}

async function inspectTrackedFiles(repositoryRoot, gitExecutable, paths, label) {
  const index = parseIndex(git(repositoryRoot, gitExecutable,
    ['ls-files', '-s', '-z', '--', ...paths], { binary: true }))
  if (index.size !== paths.length) fail(`task6c_${label}_index_invalid`)
  const entries = []
  for (const path of paths) {
    const indexed = index.get(path)
    const item = await lstat(resolve(repositoryRoot, path)).catch(() => null)
    if (!indexed || !item?.isFile() || item.isSymbolicLink()
      || item.size < 1 || item.size > MAX_SOURCE_BYTES) {
      fail(`task6c_${label}_file_invalid`)
    }
    const bytes = await readFile(resolve(repositoryRoot, path))
    const after = await lstat(resolve(repositoryRoot, path))
    if (bytes.length !== item.size || gitBlob(bytes) !== indexed.gitBlob
      || !after.isFile() || after.isSymbolicLink() || after.size !== item.size
      || after.dev !== item.dev || after.ino !== item.ino || after.mtimeMs !== item.mtimeMs) {
      fail(`task6c_${label}_file_changed`)
    }
    entries.push({ path, mode: indexed.mode, gitBlob: indexed.gitBlob,
      bytes: bytes.length, sha256: digest(bytes) })
  }
  return entries
}

function validateBuildManifest(manifest) {
  const fixedOptions = ['/nologo', '/noconfig', '/nostdlib+', '/platform:x64',
    '/optimize+', '/warnaserror+', '/deterministic+', '/codepage:65001',
    '/langversion:5']
  const fixedReferences = [
    ['mscorlib.dll', 5495096, 'c7d93dde7d295c9c40c6b92c13b4e602369c05d81368d811b6418234f6ab22ef'],
    ['System.dll', 3561272, '09787b4f38f4f020c6b8a3894146085d4df7b8ae337577ed42d9acf1419660e8'],
    ['System.Core.dll', 1540408, 'd1bafee1a4dd7e7bd9adf6859e7b1b654d1b4e0d031a38795e33ba040508c09d'],
    ['System.Web.Extensions.dll', 1832288, '6f2545e5ba378f6836ea0fed1067d089181e27dbd3c81e9db418c8bb32e6af51'],
  ]
  if (!record(manifest) || manifest.schema !== 'supermega.reviewed_native_tool_build_manifest.v1'
    || manifest.disposition !== 'CANDIDATE_BUILD_ONLY_NOT_ADMITTED'
    || !record(manifest.compilerDistribution) || !record(manifest.referenceDirectory)
    || !record(manifest.compilerOptions) || !record(manifest.output)
    || !record(manifest.limits) || !record(manifest.receipt)
    || !Array.isArray(manifest.compilerDistribution.inventoryFiles)
    || manifest.compilerDistribution.inventoryFiles.length !== 111
    || manifest.compilerDistribution.inventoryFileCount !== 111
    || manifest.compilerDistribution.inventoryTotalBytes !== 38581501
    || manifest.compilerDistribution.payloadManifestSha256
      !== 'c98f6e57b861465edfadf8d567474482b28238b778f6692c5a4d4a9b4888438e'
    || manifest.compilerDistribution.executableRelativePath !== 'csc.exe'
    || manifest.compilerDistribution.version !== '4.14.0-3.26364.8 (3f384626)'
    || manifest.compilerDistribution.executableBytes !== 59672
    || manifest.compilerDistribution.executableSha256
      !== 'f895c265b8fa8ed9601f6d8ec87d1e2079f5e851c70d0719a90007564ae8f6ab'
    || digest(Buffer.from(JSON.stringify(manifest.compilerDistribution.inventoryFiles)))
      !== manifest.compilerDistribution.payloadManifestSha256
    || !Array.isArray(manifest.referenceDirectory.assemblies)
    || manifest.referenceDirectory.assemblies.length !== 4
    || !Array.isArray(manifest.sourceFiles) || manifest.sourceFiles.length !== 5
    || !Array.isArray(manifest.toolBuilds) || manifest.toolBuilds.length !== BINARY_ROLES.length
    || !Array.isArray(manifest.compilerOptions.fixed)
    || !sameArray(manifest.compilerOptions.fixed, fixedOptions)
    || manifest.compilerOptions.pathMap !== '/pathmap:<per-run-source-root>=/_source'
    || manifest.compilerDistribution.distributionRootEnvironmentVariable
      !== 'SUPERMEGA_ROSLYN_ROOT'
    || manifest.referenceDirectory.rootEnvironmentVariable
      !== 'SUPERMEGA_FRAMEWORK_REF_ROOT'
    || manifest.output.parentEnvironmentVariable !== 'RUNNER_TEMP'
    || manifest.output.uniqueRunDirectoryPrefix !== 'supermega-native-tool-build-'
    || manifest.output.keepInsideRunnerTemp !== true
    || manifest.output.scratchDisposition
      !== 'retained-inside-disposable-runner-temp-for-independent-review'
    || manifest.output.freshRoots !== 2
    || manifest.limits.perCompilerProcessMilliseconds !== 120000
    || manifest.limits.totalBuildMilliseconds !== 600000
    || manifest.limits.maximumCompilerOutputBytes !== 65536) {
    fail('task6c_build_manifest_invalid')
  }
  for (const [index, [name, bytes, sha256]] of fixedReferences.entries()) {
    const reference = manifest.referenceDirectory.assemblies[index]
    if (!exact(reference, ['name', 'bytes', 'sha256']) || reference.name !== name
      || reference.bytes !== bytes || reference.sha256 !== sha256) {
      fail('task6c_build_manifest_reference_invalid')
    }
  }
  const requiredSources = [
    ['ownedProcess', 'native-owned-process/WindowsOwnedProcess.cs'],
    ['kernelCapture', 'native-kernel-session/WindowsKernelCapture.cs'],
    ['kernelCaptureProbe', 'native-kernel-probe/WindowsKernelCaptureProbe.cs'],
    ['kernelCaptureHost', 'native-kernel-session/WindowsKernelCaptureHost.cs'],
    ['etlFileReader', 'native-etl-file-reader/WindowsEtlFileReader.cs'],
  ]
  for (const [index, [id, path]] of requiredSources.entries()) {
    const source = manifest.sourceFiles[index]
    if (!exact(source, ['id', 'path', 'bytes', 'sha256']) || source.id !== id
      || source.path !== path || !integer(source.bytes, 1, MAX_SOURCE_BYTES)
      || !validDigest(source.sha256)) fail('task6c_build_manifest_source_invalid')
  }
  const expectedBuilds = [
    ['helper', 'WindowsOwnedProcess.exe', ['ownedProcess']],
    ['captureQualifier', 'WindowsKernelCaptureProbe.exe',
      ['kernelCapture', 'kernelCaptureProbe']],
    ['captureHost', 'WindowsKernelCaptureHost.exe',
      ['kernelCapture', 'kernelCaptureHost']],
    ['etlReader', 'WindowsEtlFileReader.exe', ['etlFileReader']],
  ]
  for (const [index, [id, output, sources]] of expectedBuilds.entries()) {
    const build = manifest.toolBuilds[index]
    if (!exact(build, ['id', 'output', 'sources', 'references', 'target'])
      || build.id !== id || build.output !== output || !sameArray(build.sources, sources)
      || !sameArray(build.references, manifest.referenceDirectory.assemblies
        .map(({ name }) => name)) || build.target !== 'exe') {
      fail('task6c_build_manifest_tool_invalid')
    }
  }
  return manifest
}

function toolSourceReceiptSha256(manifest, tool) {
  const sourceBinding = tool.sources.map((id) => manifest.sourceFiles.find(
    (source) => source.id === id)).map(({ id, path, bytes, sha256 }) =>
    ({ id, path, bytes, sha256 }))
  return digest(Buffer.from(JSON.stringify({ sources: sourceBinding,
    compilerOptions: manifest.compilerOptions, references: tool.references })))
}

async function walkRegularFiles(root) {
  const result = []
  async function visit(directory) {
    for (const entry of await readdir(directory, { withFileTypes: true })) {
      const full = join(directory, entry.name)
      const item = await lstat(full)
      if (item.isSymbolicLink()) fail('task6c_toolchain_reparse_invalid')
      if (item.isDirectory()) await visit(full)
      else if (item.isFile()) {
        const bytes = await readFile(full)
        result.push({ path: relative(root, full).split(sep).join('/'),
          bytes: bytes.length, sha256: digest(bytes) })
      } else fail('task6c_toolchain_entry_invalid')
    }
  }
  await visit(root)
  return result.sort((left, right) => left.path < right.path ? -1
    : left.path > right.path ? 1 : 0)
}

async function canonicalDirectory(input, code) {
  const item = await lstat(input).catch(() => null)
  const canonical = await realpath(input).catch(() => null)
  if (!item?.isDirectory() || item.isSymbolicLink() || !canonical
    || canonical.toLowerCase() !== resolve(input).toLowerCase()) fail(code)
  return canonical
}

function runCompiler(executable, args, cwd, limits) {
  const result = spawnSync(executable, args, { cwd, encoding: null, windowsHide: true,
    shell: false, timeout: limits.perCompilerProcessMilliseconds,
    maxBuffer: limits.maximumCompilerOutputBytes })
  const outputBytes = (result.stdout?.length || 0) + (result.stderr?.length || 0)
  if (result.error || result.signal || result.status !== 0
    || outputBytes > limits.maximumCompilerOutputBytes) {
    fail('task6c_compiler_failed')
  }
  return outputBytes
}

function validateToolchainReceipt(receipt, manifest, manifestSha256) {
  if (!exact(receipt, ['contract', 'authoritative', 'admitted', 'platform',
    'architecture', 'buildManifestSha256', 'compiler', 'references', 'claims'])
    || receipt.contract !== TASK6C_TOOLCHAIN_CONTRACT
    || receipt.authoritative !== false || receipt.admitted !== false
    || receipt.platform !== 'win32' || receipt.architecture !== 'x64'
    || receipt.buildManifestSha256 !== manifestSha256
    || !exact(receipt.compiler, ['version', 'bytes', 'sha256', 'inventoryFiles',
      'inventoryBytes', 'inventorySha256'])
    || typeof receipt.compiler.version !== 'string' || receipt.compiler.version.length < 1
    || receipt.compiler.version.length > 128
    || receipt.compiler.version !== manifest.compilerDistribution.version
    || !integer(receipt.compiler.bytes, 1, 64 * 1024 * 1024)
    || receipt.compiler.bytes !== manifest.compilerDistribution.executableBytes
    || !integer(receipt.compiler.inventoryFiles, 1, 10000)
    || receipt.compiler.inventoryFiles !== manifest.compilerDistribution.inventoryFileCount
    || !integer(receipt.compiler.inventoryBytes, 1, 1024 * 1024 * 1024)
    || receipt.compiler.inventoryBytes !== manifest.compilerDistribution.inventoryTotalBytes
    || !validDigest(receipt.compiler.sha256)
    || receipt.compiler.sha256 !== manifest.compilerDistribution.executableSha256
    || !validDigest(receipt.compiler.inventorySha256)
    || receipt.compiler.inventorySha256
      !== manifest.compilerDistribution.payloadManifestSha256
    || !Array.isArray(receipt.references) || receipt.references.length !== 4
    || receipt.references.some((entry) => !exact(entry, ['name', 'bytes', 'sha256'])
      || !integer(entry.bytes, 1) || !validDigest(entry.sha256))
    || JSON.stringify(receipt.references)
      !== JSON.stringify(manifest.referenceDirectory.assemblies)
    || !exact(receipt.claims, ['compilerExecuted', 'producedBinariesExecuted',
      'publisherAuthenticated', 'runtimeClosureComplete', 'promotionEligible'])
    || receipt.claims.compilerExecuted !== true
    || receipt.claims.producedBinariesExecuted !== false
    || receipt.claims.publisherAuthenticated !== false
    || receipt.claims.runtimeClosureComplete !== false
    || receipt.claims.promotionEligible !== false) {
    fail('task6c_toolchain_receipt_invalid')
  }
  return receipt
}

function validateBuildReceipt(receipt, source, toolchainSha256) {
  if (!exact(receipt, ['contract', 'authoritative', 'admitted', 'promotionEligible',
    'buildId', 'source', 'nativeCandidates', 'buildManifestSha256',
    'toolchainReceiptSha256', 'freshRoots', 'deterministicOutputsEqual',
    'binaries', 'claims'])
    || receipt.contract !== TASK6C_BUILD_CONTRACT
    || receipt.authoritative !== false || receipt.admitted !== false
    || receipt.promotionEligible !== false
    || !RUN_ID.test(receipt.buildId || '')
    || !exact(receipt.source, ['head', 'tree', 'receiptSha256',
      'authorityFileCount', 'authorityDigest', 'authorityManifestSha256'])
    || receipt.source.head !== source.head || receipt.source.tree !== source.tree
    || receipt.source.authorityFileCount !== implementationPaths.length
    || receipt.source.authorityDigest !== source.authority.implementationDigest
    || receipt.source.authorityManifestSha256 !== source.authority.pathManifestSha256
    || !validDigest(receipt.source.receiptSha256)
    || !exact(receipt.nativeCandidates, ['pathCount', 'pathsSha256', 'paths'])
    || receipt.nativeCandidates.pathCount !== TASK6B_NATIVE_CANDIDATE_PATHS.length
    || !Array.isArray(receipt.nativeCandidates.paths)
    || receipt.nativeCandidates.paths.length !== TASK6B_NATIVE_CANDIDATE_PATHS.length
    || receipt.nativeCandidates.pathsSha256 !== digest(Buffer.from(
      JSON.stringify(receipt.nativeCandidates.paths)))
    || receipt.nativeCandidates.paths.some((entry, index) =>
      !exact(entry, ['path', 'mode', 'gitBlob', 'bytes', 'sha256'])
      || entry.path !== TASK6B_NATIVE_CANDIDATE_PATHS[index]
      || !['100644', '100755'].includes(entry.mode)
      || !GIT_OBJECT.test(entry.gitBlob || '') || !integer(entry.bytes, 1, MAX_SOURCE_BYTES)
      || !validDigest(entry.sha256))
    || !validDigest(receipt.buildManifestSha256)
    || receipt.toolchainReceiptSha256 !== toolchainSha256
    || receipt.freshRoots !== 2 || receipt.deterministicOutputsEqual !== true
    || !Array.isArray(receipt.binaries) || receipt.binaries.length !== BINARY_ROLES.length
    || !exact(receipt.claims, ['binariesExecuted', 'independentlyReviewed',
      'runtimeClosureComplete', 'rehearsalRun', 'promotionEligible'])
    || receipt.claims.binariesExecuted !== false
    || receipt.claims.independentlyReviewed !== false
    || receipt.claims.runtimeClosureComplete !== false
    || receipt.claims.rehearsalRun !== false
    || receipt.claims.promotionEligible !== false) fail('task6c_build_receipt_invalid')
  for (const [index, [role, fileName]] of BINARY_ROLES.entries()) {
    const binary = receipt.binaries[index]
    if (!exact(binary, ['role', 'fileName', 'bytes', 'sha256',
      'sourceReceiptSha256', 'compilerOutputBytes', 'buildCount'])
      || binary.role !== role || binary.fileName !== fileName
      || !integer(binary.bytes, 1, 64 * 1024 * 1024)
      || !validDigest(binary.sha256) || !validDigest(binary.sourceReceiptSha256)
      || !integer(binary.compilerOutputBytes, 0, 2 * 65536)
      || binary.buildCount !== 2) fail('task6c_build_receipt_invalid')
  }
  return receipt
}

export function validateTask6cBuildOutputs(outputs) {
  if (!(outputs instanceof Map) || outputs.size !== BINARY_ROLES.length) {
    fail('task6c_binary_set_invalid')
  }
  for (const [, fileName] of BINARY_ROLES) {
    const builds = outputs.get(fileName)
    if (!Array.isArray(builds) || builds.length !== 2
      || builds.some((build) => !record(build) || !Buffer.isBuffer(build.bytes)
        || build.bytes.length < 1 || build.bytes.length > 64 * 1024 * 1024
        || !integer(build.compilerOutputBytes, 0, 65536))
      || !builds[0].bytes.equals(builds[1].bytes)) {
      fail('task6c_binary_nondeterministic')
    }
  }
  return true
}

export async function buildTask6cNativeCandidates({ repositoryRoot, gitExecutable,
  expectedHead, expectedTree, expectedAuthorityDigest,
  expectedAuthorityManifestSha256, runnerTemp, compilerRoot, referenceRoot,
  outputDirectory } = {}) {
  if (process.platform !== 'win32' || process.arch !== 'x64') {
    fail('task6c_windows_x64_only')
  }
  for (const value of [repositoryRoot, gitExecutable, runnerTemp, compilerRoot,
    referenceRoot, outputDirectory]) if (!isAbsolute(value || '')) fail('task6c_path_invalid')
  const runnerCanonical = await canonicalDirectory(runnerTemp,
    'task6c_runner_temp_invalid')
  const outputParent = await realpath(dirname(outputDirectory))
  if (outputParent.toLowerCase() !== runnerCanonical.toLowerCase()
    || resolve(outputDirectory) === runnerCanonical) fail('task6c_output_boundary_invalid')
  await mkdir(outputDirectory, { recursive: false })

  const sourceBefore = await inspectTask6bSource({ repositoryRoot, gitExecutable,
    expectedHead, expectedTree, expectedAuthorityDigest,
    expectedAuthorityManifestSha256 })
  const sourceReceiptBytes = Buffer.from(`${JSON.stringify(sourceBefore, null, 2)}\n`)
  const candidatePaths = await inspectTrackedFiles(repositoryRoot, gitExecutable,
    TASK6B_NATIVE_CANDIDATE_PATHS, 'native_candidates')
  const manifestBytes = await readFile(resolve(repositoryRoot,
    'native-tool-build/BUILD-MANIFEST.json'))
  const manifest = validateBuildManifest(safeJson(manifestBytes, 'build_manifest'))
  for (const declared of manifest.sourceFiles) {
    const actual = candidatePaths.find(({ path }) => path === declared.path)
    if (!actual || actual.bytes !== declared.bytes || actual.sha256 !== declared.sha256) {
      fail('task6c_build_source_binding_invalid')
    }
  }

  const compilerCanonical = await canonicalDirectory(compilerRoot,
    'task6c_compiler_root_invalid')
  const compilerInventory = await walkRegularFiles(compilerCanonical)
  if (JSON.stringify(compilerInventory)
    !== JSON.stringify(manifest.compilerDistribution.inventoryFiles)) {
    fail('task6c_compiler_inventory_invalid')
  }
  const compilerExecutable = resolve(compilerCanonical,
    manifest.compilerDistribution.executableRelativePath)
  const compilerBytes = await readFile(compilerExecutable)
  if (compilerBytes.length !== manifest.compilerDistribution.executableBytes
    || digest(compilerBytes) !== manifest.compilerDistribution.executableSha256) {
    fail('task6c_compiler_identity_invalid')
  }
  const referenceCanonical = await canonicalDirectory(referenceRoot,
    'task6c_reference_root_invalid')
  const references = []
  for (const declared of manifest.referenceDirectory.assemblies) {
    const filename = resolve(referenceCanonical, declared.name)
    const item = await lstat(filename)
    const bytes = await readFile(filename)
    if (!item.isFile() || item.isSymbolicLink() || bytes.length !== declared.bytes
      || digest(bytes) !== declared.sha256) fail('task6c_reference_identity_invalid')
    references.push({ ...declared })
  }

  const versionResult = spawnSync(compilerExecutable, ['/version'], { encoding: 'utf8',
    windowsHide: true, shell: false,
    timeout: manifest.limits.perCompilerProcessMilliseconds,
    maxBuffer: manifest.limits.maximumCompilerOutputBytes })
  if (versionResult.error || versionResult.signal || versionResult.status !== 0
    || versionResult.stdout.trim() !== manifest.compilerDistribution.version
    || Buffer.byteLength(versionResult.stdout || '')
      + Buffer.byteLength(versionResult.stderr || '') > manifest.limits.maximumCompilerOutputBytes) {
    fail('task6c_compiler_version_invalid')
  }

  const buildRoot = await mkdtemp(join(runnerCanonical,
    manifest.output.uniqueRunDirectoryPrefix))
  const roots = [join(buildRoot, 'one'), join(buildRoot, 'two')]
  const compiled = new Map()
  const deadline = Date.now() + manifest.limits.totalBuildMilliseconds
  for (const root of roots) {
    const sourceRoot = join(root, 'source')
    const binaryRoot = join(root, 'bin')
    await mkdir(sourceRoot, { recursive: true }); await mkdir(binaryRoot, { recursive: true })
    for (const source of manifest.sourceFiles) {
      const target = join(sourceRoot, source.path)
      await mkdir(dirname(target), { recursive: true })
      await copyFile(resolve(repositoryRoot, source.path), target)
      const copied = await readFile(target)
      if (copied.length !== source.bytes || digest(copied) !== source.sha256) {
        fail('task6c_source_copy_invalid')
      }
    }
    for (const tool of manifest.toolBuilds) {
      const output = join(binaryRoot, tool.output)
      const args = [...manifest.compilerOptions.fixed,
        manifest.compilerOptions.pathMap.replace('<per-run-source-root>', sourceRoot),
        `/target:${tool.target}`, `/out:${output}`,
        ...tool.references.map((name) => `/reference:${join(referenceCanonical, name)}`),
        ...tool.sources.map((id) => join(sourceRoot,
          manifest.sourceFiles.find((source) => source.id === id).path))]
      const remaining = deadline - Date.now()
      if (remaining < 1) fail('task6c_build_deadline')
      const compilerOutputBytes = runCompiler(compilerExecutable, args, root, {
        ...manifest.limits,
        perCompilerProcessMilliseconds: Math.min(
          manifest.limits.perCompilerProcessMilliseconds, remaining),
      })
      if (Date.now() > deadline) fail('task6c_build_deadline')
      const bytes = await readFile(output).catch(() => null)
      if (!Buffer.isBuffer(bytes) || bytes.length < 1 || bytes.length > 64 * 1024 * 1024) {
        fail('task6c_binary_missing')
      }
      const list = compiled.get(tool.output) || []
      list.push({ bytes, compilerOutputBytes })
      compiled.set(tool.output, list)
    }
  }
  validateTask6cBuildOutputs(compiled)
  const binDirectory = join(outputDirectory, 'bin')
  await mkdir(binDirectory, { recursive: false })
  const binaries = []
  for (const [index, [role, fileName]] of BINARY_ROLES.entries()) {
    const builds = compiled.get(fileName)
    const tool = manifest.toolBuilds[index]
    const sourceReceiptSha256 = toolSourceReceiptSha256(manifest, tool)
    await writeFile(join(binDirectory, fileName), builds[0].bytes, { flag: 'wx' })
    binaries.push({ role, fileName, bytes: builds[0].bytes.length,
      sha256: digest(builds[0].bytes), sourceReceiptSha256,
      compilerOutputBytes: builds[0].compilerOutputBytes + builds[1].compilerOutputBytes,
      buildCount: 2 })
  }

  const toolchainReceipt = validateToolchainReceipt({
    contract: TASK6C_TOOLCHAIN_CONTRACT, authoritative: false, admitted: false,
    platform: 'win32', architecture: 'x64', buildManifestSha256: digest(manifestBytes),
    compiler: { version: manifest.compilerDistribution.version,
      bytes: compilerBytes.length, sha256: digest(compilerBytes),
      inventoryFiles: compilerInventory.length,
      inventoryBytes: compilerInventory.reduce((sum, item) => sum + item.bytes, 0),
      inventorySha256: digest(Buffer.from(JSON.stringify(compilerInventory))) },
    references,
    claims: { compilerExecuted: true, producedBinariesExecuted: false,
      publisherAuthenticated: false, runtimeClosureComplete: false,
      promotionEligible: false },
  }, manifest, digest(manifestBytes))
  const toolchainReceiptBytes = Buffer.from(`${JSON.stringify(toolchainReceipt, null, 2)}\n`)
  const buildReceipt = validateBuildReceipt({
    contract: TASK6C_BUILD_CONTRACT, authoritative: false, admitted: false,
    promotionEligible: false, buildId: `build-${randomUUID()}`,
    source: { head: sourceBefore.head, tree: sourceBefore.tree,
      receiptSha256: digest(sourceReceiptBytes),
      authorityFileCount: sourceBefore.authority.fileCount,
      authorityDigest: sourceBefore.authority.implementationDigest,
      authorityManifestSha256: sourceBefore.authority.pathManifestSha256 },
    nativeCandidates: { pathCount: candidatePaths.length,
      pathsSha256: digest(Buffer.from(JSON.stringify(candidatePaths))), paths: candidatePaths },
    buildManifestSha256: digest(manifestBytes),
    toolchainReceiptSha256: digest(toolchainReceiptBytes), freshRoots: 2,
    deterministicOutputsEqual: true, binaries,
    claims: { binariesExecuted: false, independentlyReviewed: false,
      runtimeClosureComplete: false, rehearsalRun: false, promotionEligible: false },
  }, sourceBefore, digest(toolchainReceiptBytes))
  const buildReceiptBytes = Buffer.from(`${JSON.stringify(buildReceipt, null, 2)}\n`)

  const sourceAfter = await inspectTask6bSource({ repositoryRoot, gitExecutable,
    expectedHead, expectedTree, expectedAuthorityDigest,
    expectedAuthorityManifestSha256 })
  if (JSON.stringify(sourceAfter) !== JSON.stringify(sourceBefore)) {
    fail('task6c_source_changed_during_build')
  }
  const candidatesAfter = await inspectTrackedFiles(repositoryRoot, gitExecutable,
    TASK6B_NATIVE_CANDIDATE_PATHS, 'native_candidates')
  if (JSON.stringify(candidatesAfter) !== JSON.stringify(candidatePaths)) {
    fail('task6c_native_candidates_changed_during_build')
  }
  if (JSON.stringify(await walkRegularFiles(compilerCanonical))
    !== JSON.stringify(compilerInventory)) fail('task6c_toolchain_changed_during_build')
  const referenceAfter = await canonicalDirectory(referenceRoot,
    'task6c_reference_root_changed_during_build')
  if (referenceAfter.toLowerCase() !== referenceCanonical.toLowerCase()) {
    fail('task6c_reference_root_changed_during_build')
  }
  for (const expected of references) {
    const filename = resolve(referenceAfter, expected.name)
    const item = await lstat(filename).catch(() => null)
    const bytes = await readFile(filename).catch(() => null)
    if (!item?.isFile() || item.isSymbolicLink() || !Buffer.isBuffer(bytes)
      || bytes.length !== expected.bytes || digest(bytes) !== expected.sha256) {
      fail('task6c_reference_changed_during_build')
    }
  }
  if (Date.now() > deadline) fail('task6c_build_deadline')
  await writeFile(join(outputDirectory, 'SOURCE-ADMISSION-RECEIPT.json'),
    sourceReceiptBytes, { flag: 'wx' })
  await writeFile(join(outputDirectory, 'TOOLCHAIN-CANDIDATE-RECEIPT.json'),
    toolchainReceiptBytes, { flag: 'wx' })
  await writeFile(join(outputDirectory, 'BUILD-CANDIDATE-RECEIPT.json'),
    buildReceiptBytes, { flag: 'wx' })
  if (Date.now() > deadline) fail('task6c_build_deadline')
  return { sourceReceiptBytes, toolchainReceiptBytes, buildReceiptBytes,
    binaries: Object.fromEntries([...compiled].map(([name, builds]) =>
      [name, Buffer.from(builds[0].bytes)])), outputDirectory }
}

function validateBinaryAdmission(bytes, expected, source, evidence = {}) {
  if (!validDigest(expected.binaryAdmissionSha256)
    || digest(bytes) !== expected.binaryAdmissionSha256) {
    fail('task6b_binary_admission_binding_invalid')
  }
  const admission = safeJson(bytes, 'binary_admission', 1024 * 1024)
  if (!exact(admission, ['contract', 'status', 'independentlyReviewed',
    'exactHead', 'exactTree', 'authorityManifestSha256', 'buildReceiptSha256',
    'toolchainReceiptSha256', 'binaries'])
    || admission.contract !== TASK6B_BINARY_CONTRACT || admission.status !== 'reviewed'
    || admission.independentlyReviewed !== true || admission.exactHead !== source.head
    || admission.exactTree !== source.tree
    || admission.authorityManifestSha256 !== source.authorityManifestSha256
    || !validDigest(admission.buildReceiptSha256)
    || !validDigest(admission.toolchainReceiptSha256)
    || !Array.isArray(admission.binaries)
    || admission.binaries.length !== BINARY_ROLES.length) {
    fail('task6b_binary_admission_invalid')
  }
  for (const [index, [role, fileName]] of BINARY_ROLES.entries()) {
    const binary = admission.binaries[index]
    if (!exact(binary, ['role', 'fileName', 'bytes', 'sha256', 'sourceReceiptSha256'])
      || binary.role !== role || binary.fileName !== fileName
      || !integer(binary.bytes, 1, 64 * 1024 * 1024)
      || !validDigest(binary.sha256) || !validDigest(binary.sourceReceiptSha256)) {
      fail('task6b_binary_admission_invalid')
    }
  }
  const buildReceiptBytes = evidence.buildReceiptBytes
  const toolchainReceiptBytes = evidence.toolchainReceiptBytes
  const buildManifestBytes = evidence.buildManifestBytes
  if (!Buffer.isBuffer(buildReceiptBytes)
    || digest(buildReceiptBytes) !== admission.buildReceiptSha256
    || !Buffer.isBuffer(toolchainReceiptBytes)
    || digest(toolchainReceiptBytes) !== admission.toolchainReceiptSha256
    || !Buffer.isBuffer(buildManifestBytes)) {
    fail('task6b_binary_evidence_binding_invalid')
  }
  const buildReceipt = safeJson(buildReceiptBytes, 'build_receipt', 2 * 1024 * 1024)
  const toolchainReceipt = safeJson(toolchainReceiptBytes, 'toolchain_receipt', 2 * 1024 * 1024)
  if (digest(buildManifestBytes) !== buildReceipt.buildManifestSha256) {
    fail('task6b_build_manifest_binding_invalid')
  }
  const manifest = validateBuildManifest(safeJson(buildManifestBytes, 'build_manifest'))
  validateToolchainReceipt(toolchainReceipt, manifest, buildReceipt.buildManifestSha256)
  validateBuildReceipt(buildReceipt, {
    head: source.head,
    tree: source.tree,
    authority: {
      fileCount: implementationPaths.length,
      implementationDigest: source.authorityDigest,
      pathManifestSha256: source.authorityManifestSha256,
    },
  }, admission.toolchainReceiptSha256)
  if (buildReceipt.source.receiptSha256 !== source.sourceReceiptSha256
    || buildReceipt.nativeCandidates.paths.map(({ path }) => path).join('\0')
      !== TASK6B_NATIVE_CANDIDATE_PATHS.join('\0')) {
    fail('task6b_binary_source_binding_invalid')
  }
  const manifestEntry = buildReceipt.nativeCandidates.paths.find(
    ({ path }) => path === 'native-tool-build/BUILD-MANIFEST.json')
  if (!manifestEntry || manifestEntry.bytes !== buildManifestBytes.length
    || manifestEntry.sha256 !== digest(buildManifestBytes)) {
    fail('task6b_build_manifest_binding_invalid')
  }
  for (const [index, [role, fileName]] of BINARY_ROLES.entries()) {
    const admitted = admission.binaries[index]
    const built = buildReceipt.binaries[index]
    const actual = evidence.binaryBytes?.[role] ?? evidence.binaryBytes?.[fileName]
    if (!Buffer.isBuffer(actual) || actual.length !== admitted.bytes
      || digest(actual) !== admitted.sha256
      || admitted.role !== built.role || admitted.fileName !== built.fileName
      || admitted.bytes !== built.bytes || admitted.sha256 !== built.sha256
      || admitted.sourceReceiptSha256 !== built.sourceReceiptSha256
      || built.sourceReceiptSha256 !== toolSourceReceiptSha256(
        manifest, manifest.toolBuilds[index])) {
      fail('task6b_binary_bytes_invalid')
    }
  }
  return admission
}

function exactRunIds(value, run) {
  return record(value) && value.nonce === run.nonce
    && value.sessionId === run.sessionId && value.runId === run.runId
}

export function validateTask6bRunReceipt({ receiptBytes, sourceReceiptBeforeBytes,
  sourceReceiptAfterBytes, binaryAdmissionBytes, buildReceiptBytes,
  toolchainReceiptBytes, buildManifestBytes, binaryBytes, traceBytes, readerOutputBytes,
  workloadReceiptBytes, expected } = {}) {
  if (!record(expected) || !GIT_OBJECT.test(expected.head || '')
    || !GIT_OBJECT.test(expected.tree || '')
    || !validImplementationDigest(expected.authorityDigest)
    || !validDigest(expected.authorityManifestSha256)
    || !validDigest(expected.sourceReceiptSha256)) {
    fail('task6b_run_expected_identity_invalid')
  }
  if (!Buffer.isBuffer(traceBytes) || traceBytes.length < 1
    || traceBytes.length > MAX_TRACE_BYTES) fail('task6b_trace_bytes_invalid')
  const receipt = safeJson(receiptBytes, 'run_receipt')
  if (digest(sourceReceiptBeforeBytes || Buffer.alloc(0)) !== expected.sourceReceiptSha256
    || digest(sourceReceiptAfterBytes || Buffer.alloc(0)) !== expected.sourceReceiptSha256) {
    fail('task6b_source_receipt_binding_invalid')
  }
  for (const [label, bytes] of [
    ['source_receipt_before', sourceReceiptBeforeBytes],
    ['source_receipt_after', sourceReceiptAfterBytes],
  ]) {
    validateTask6bSourceSnapshot(safeJson(bytes, label, 2 * 1024 * 1024), {
      head: expected.head,
      tree: expected.tree,
      authorityDigest: expected.authorityDigest,
      authorityManifestSha256: expected.authorityManifestSha256,
    })
  }
  const admission = validateBinaryAdmission(binaryAdmissionBytes, expected, {
    head: expected.head, tree: expected.tree,
    authorityDigest: expected.authorityDigest,
    authorityManifestSha256: expected.authorityManifestSha256,
    sourceReceiptSha256: expected.sourceReceiptSha256,
  }, { buildReceiptBytes, toolchainReceiptBytes, buildManifestBytes, binaryBytes })
  const keys = ['contract', 'authoritative', 'rehearsalAccepted', 'source',
    'binaryAdmissionSha256', 'run', 'trace', 'reader', 'cleanup', 'claims']
  if (!exact(receipt, keys) || receipt.contract !== TASK6B_RUN_CONTRACT
    || receipt.authoritative !== false || receipt.rehearsalAccepted !== false
    || receipt.binaryAdmissionSha256 !== expected.binaryAdmissionSha256
    || !exact(receipt.source, ['head', 'tree', 'clean', 'authorityFileCount',
      'authorityDigest', 'authorityManifestSha256'])
    || receipt.source.head !== expected.head || receipt.source.tree !== expected.tree
    || receipt.source.clean !== true
    || receipt.source.authorityFileCount !== implementationPaths.length
    || receipt.source.authorityDigest !== expected.authorityDigest
    || receipt.source.authorityManifestSha256 !== expected.authorityManifestSha256) {
    fail('task6b_run_source_invalid')
  }
  const run = receipt.run
  if (!exact(run, ['contract', 'nonce', 'sessionId', 'runId', 'phases',
    'sourceReceiptBeforeSpawnSha256', 'sourceReceiptAfterCleanupSha256',
    'ownedProcessBinarySha256', 'createdSuspended',
    'assignedToOwnedJobBeforeResume', 'resumedExactlyOnce',
    'collectorsArmedBeforeSpawn', 'workloadExitCode', 'ownedProcessExitCode',
    'allProcessesExited', 'ownedProcessCleanupConfirmed',
    'workloadReceiptBytes', 'workloadReceiptSha256'])
    || run.contract !== 'supermega.pg17.task6b-run.v1'
    || ![run.nonce, run.sessionId, run.runId].every((value) => RUN_ID.test(value || ''))
    || !sameArray(run.phases, RUN_PHASES)
    || run.sourceReceiptBeforeSpawnSha256 !== expected.sourceReceiptSha256
    || run.sourceReceiptAfterCleanupSha256 !== expected.sourceReceiptSha256
    || run.ownedProcessBinarySha256 !== admission.binaries.find(
      ({ role }) => role === 'owned-process').sha256
    || run.createdSuspended !== true || run.assignedToOwnedJobBeforeResume !== true
    || run.resumedExactlyOnce !== true
    || run.collectorsArmedBeforeSpawn !== true || run.workloadExitCode !== 0
    || run.ownedProcessExitCode !== 0 || run.allProcessesExited !== true
    || run.ownedProcessCleanupConfirmed !== true
    || run.workloadReceiptBytes !== workloadReceiptBytes?.length
    || run.workloadReceiptSha256 !== digest(workloadReceiptBytes || Buffer.alloc(0))) {
    fail('task6b_run_lifecycle_invalid')
  }
  safeJson(workloadReceiptBytes, 'workload_receipt')
  const trace = receipt.trace
  const captureHost = admission.binaries.find(({ role }) => role === 'capture-host')
  if (!exact(trace, ['contract', 'nonce', 'sessionId', 'runId', 'binarySha256',
    'bytes', 'sha256', 'finalized', 'eventsLost', 'buffersLost',
    'buffersWritten',
    'descendantCorrelationComplete', 'completeOrdering',
    'importCaptureStartedBeforeSpawn', 'importCaptureDrainedAfterExit',
    'droppedImportEvents', 'lateImportEvents'])
    || trace.contract !== 'supermega.pg17.task6b-trace.v1'
    || !exactRunIds(trace, run) || trace.binarySha256 !== captureHost.sha256
    || trace.bytes !== traceBytes.length || trace.sha256 !== digest(traceBytes)
    || trace.finalized !== true || trace.eventsLost !== 0 || trace.buffersLost !== 0
    || !integer(trace.buffersWritten, 1)
    || trace.descendantCorrelationComplete !== true || trace.completeOrdering !== true
    || trace.importCaptureStartedBeforeSpawn !== true
    || trace.importCaptureDrainedAfterExit !== true
    || trace.droppedImportEvents !== 0 || trace.lateImportEvents !== 0) {
    fail('task6b_trace_receipt_invalid')
  }
  const reader = receipt.reader
  const admittedReader = admission.binaries.find(({ role }) => role === 'etl-reader')
  if (!exact(reader, ['contract', 'nonce', 'sessionId', 'runId', 'binarySha256',
    'inputTraceBytes', 'inputTraceSha256', 'outputBytes', 'outputSha256',
    'headerFinalized', 'processTraceReturnedSuccess', 'closeTraceReturnedSuccess',
    'eventsLost', 'buffersLost', 'buffersRead', 'buffersWritten',
    'bufferCallbacks', 'recordCallbacks', 'allInputConsumed'])
    || reader.contract !== 'supermega.pg17.task6b-reader.v1'
    || !exactRunIds(reader, run) || reader.binarySha256 !== admittedReader.sha256
    || reader.inputTraceBytes !== trace.bytes || reader.inputTraceSha256 !== trace.sha256
    || reader.outputBytes !== readerOutputBytes?.length
    || reader.outputSha256 !== digest(readerOutputBytes || Buffer.alloc(0))
    || reader.headerFinalized !== true
    || reader.processTraceReturnedSuccess !== true
    || reader.closeTraceReturnedSuccess !== true
    || reader.eventsLost !== 0 || reader.buffersLost !== 0
    || !integer(reader.buffersRead, 1) || reader.buffersRead !== reader.buffersWritten
    || reader.buffersWritten !== trace.buffersWritten
    || !integer(reader.bufferCallbacks, 1) || !integer(reader.recordCallbacks, 1)
    || reader.allInputConsumed !== true) fail('task6b_reader_receipt_invalid')
  const readerOutput = safeJson(readerOutputBytes, 'reader_output', 1024 * 1024)
  if (!exact(readerOutput, ['contract', 'nonce', 'sessionId', 'runId',
    'traceBytes', 'traceSha256', 'eventsLost', 'buffersLost', 'buffersRead',
    'buffersWritten', 'bufferCallbacks', 'recordCallbacks', 'headerFinalized',
    'processTraceReturnedSuccess', 'closeTraceReturnedSuccess', 'callbackFailure',
    'allInputConsumed'])
    || readerOutput.contract !== 'supermega.pg17.task6b-reader-output.v1'
    || !exactRunIds(readerOutput, run)
    || readerOutput.traceBytes !== trace.bytes || readerOutput.traceSha256 !== trace.sha256
    || readerOutput.eventsLost !== reader.eventsLost
    || readerOutput.buffersLost !== reader.buffersLost
    || readerOutput.buffersRead !== reader.buffersRead
    || readerOutput.buffersWritten !== reader.buffersWritten
    || readerOutput.bufferCallbacks !== reader.bufferCallbacks
    || readerOutput.recordCallbacks !== reader.recordCallbacks
    || readerOutput.headerFinalized !== true
    || readerOutput.processTraceReturnedSuccess !== true
    || readerOutput.closeTraceReturnedSuccess !== true
    || readerOutput.callbackFailure !== false
    || readerOutput.allInputConsumed !== true) fail('task6b_reader_output_invalid')
  if (!exact(receipt.cleanup, ['nonce', 'sessionId', 'runId', 'allProcessesExited',
    'serviceInventoryUnchanged', 'allSelectedPortsClosed', 'temporaryDataRemoved',
    'cleanupConfirmed']) || !exactRunIds(receipt.cleanup, run)
    || receipt.cleanup.allProcessesExited !== true
    || receipt.cleanup.serviceInventoryUnchanged !== true
    || receipt.cleanup.allSelectedPortsClosed !== true
    || receipt.cleanup.temporaryDataRemoved !== true
    || receipt.cleanup.cleanupConfirmed !== true) fail('task6b_cleanup_invalid')
  if (!exact(receipt.claims, ['calibrationOnly', 'authenticatedRehearsal',
    'productionMutated', 'secretsExposed', 'nativeCandidatesAdmittedBySource',
    'promotionEligible']) || receipt.claims.calibrationOnly !== true
    || receipt.claims.authenticatedRehearsal !== false
    || receipt.claims.productionMutated !== false || receipt.claims.secretsExposed !== false
    || receipt.claims.nativeCandidatesAdmittedBySource !== false
    || receipt.claims.promotionEligible !== false) fail('task6b_claims_invalid')
  return {
    ok: true,
    contract: TASK6B_RUN_CONTRACT,
    sourceBound: true,
    binaryAdmissionReceiptBound: true,
    runTraceReaderBound: true,
    admissionAuthorityVerified: false,
    executionAccepted: false,
    authoritative: false,
    rehearsalAccepted: false,
  }
}

async function main() {
  const args = process.argv.slice(2)
  if (args.length !== 11 || args[0] !== '--build-native-candidates') {
    fail('task6c_build_arguments_invalid')
  }
  const result = await buildTask6cNativeCandidates({
    repositoryRoot: args[1], gitExecutable: args[2], expectedHead: args[3],
    expectedTree: args[4], expectedAuthorityDigest: args[5],
    expectedAuthorityManifestSha256: args[6], runnerTemp: args[7],
    compilerRoot: args[8], referenceRoot: args[9], outputDirectory: args[10],
  })
  const build = JSON.parse(result.buildReceiptBytes.toString('utf8'))
  console.log(JSON.stringify({
    contract: 'supermega.pg17.task6c-native-build-summary.v1',
    authoritative: false,
    admitted: false,
    sourceReceiptSha256: digest(result.sourceReceiptBytes),
    toolchainReceiptSha256: digest(result.toolchainReceiptBytes),
    buildReceiptSha256: digest(result.buildReceiptBytes),
    binaries: build.binaries.map(({ role, fileName, bytes, sha256 }) =>
      ({ role, fileName, bytes, sha256 })),
  }))
}

if (import.meta.url === pathToFileURL(process.argv[1] || '').href) {
  main().catch((error) => {
    const code = error instanceof Error && /^task6[bc]_[a-z0-9_]+$/.test(error.message)
      ? error.message : 'task6c_native_build_failed'
    console.error(JSON.stringify({ ok: false,
      contract: 'supermega.pg17.task6c-native-build-summary.v1', error: code,
      secretsExposed: false, admitted: false, authoritative: false }))
    process.exitCode = 1
  })
}
