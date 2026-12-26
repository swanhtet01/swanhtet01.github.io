import assert from 'node:assert/strict'
import { mkdtemp, readdir, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { readFile } from 'node:fs/promises'
import test from 'node:test'

import { verifyShopNativeCiContract } from './verify_shop_native_ci_contract.mjs'

const workflow = (await readFile('.github/workflows/shop-native-ci.yml', 'utf8'))
  .replaceAll('\r\n', '\n')
const gradleWrapper = await readFile('mobile/shop_pos/android/gradle/wrapper/gradle-wrapper.properties', 'utf8')
const qaManifest = await readFile('mobile/shop_pos/android/app/src/qa/AndroidManifest.xml', 'utf8')
const windowsOverlayScript = await readFile('mobile/shop_pos/windows_overlay/apply.ps1', 'utf8')
const windowsSecurityBridge = await readFile(
  'mobile/shop_pos/windows_overlay/runner/connected_security_bridge.cpp',
  'utf8',
)
const windowsCoordinatorHost = await readFile(
  'mobile/shop_pos/windows_overlay/runner/connected_coordinator_host.cpp',
  'utf8',
)
const windowsSecurityStore = await readFile(
  'mobile/shop_pos/windows_overlay/runner/connected_security_store.cpp',
  'utf8',
)
const windowsSecurityStoreHeader = await readFile(
  'mobile/shop_pos/windows_overlay/runner/connected_security_store.h',
  'utf8',
)
const actualTestPaths = (await readdir('mobile/shop_pos/test', { withFileTypes: true }))
  .filter(entry => entry.isFile() && entry.name.endsWith('_test.dart'))
  .map(entry => `test/${entry.name}`)

function windowsMaterialFileName(alias, materialId) {
  const token = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$/
  if (!token.test(alias) || !token.test(materialId)) return null
  const field = value => {
    const bytes = Buffer.from(value, 'utf8')
    const length = Buffer.alloc(4)
    length.writeUInt32BE(bytes.length)
    return Buffer.concat([length, bytes])
  }
  return `${createHash('sha256')
    .update(Buffer.concat([Buffer.from('SMCS1'), field(alias), field(materialId)]))
    .digest('hex')}.dpapi`
}

test('Android QA source declares the exact fail-closed recovery capability tuple', () => {
  for (const token of [
    'android:name="dev.supermega.shop.qa.capabilityContract"',
    'android:value="supermega.shop.android-qa-capabilities.v1"',
    'android:name="dev.supermega.shop.qa.evidenceContract"',
    'android:value="supermega.shop.synthetic-qa-evidence.v1"',
    'android:name="dev.supermega.shop.qa.scopedEncryptedRestore"',
    'android:name="dev.supermega.shop.qa.scopedSyntheticExport"',
    'android:name="dev.supermega.shop.qa.generalExternalFileAccess"',
    'android:value="false"',
  ]) {
    assert.equal(qaManifest.split(token).length - 1, 1, token)
  }
  assert.equal(qaManifest.split('android:value="true"').length - 1, 2)
})

test('native CI retains checksums for the actual Android and Windows QA files', () => {
  const result = verifyShopNativeCiContract(workflow, gradleWrapper, actualTestPaths)
  assert.deepEqual(result.failures, [])
  assert.equal(result.ok, true)
  assert.equal(result.androidArtifactKind, 'debug')
  assert.equal(result.androidReleaseArtifactRetained, false)
  assert.equal(result.windowsArtifactKind, 'unsigned')
  assert.equal(result.iosArtifactRetained, false)
  assert.equal(result.minimumRetentionDays, 1)
  assert.equal(result.testableCandidateRetentionDays, 3)
  assert.equal(result.galleryRetentionDays, 14)
  assert.equal(result.flutterVersion, '3.47.8')
  assert.equal(result.gradleDistribution, 'gradle-9.3.1-bin.zip')
  assert.equal(result.gradleDistributionSha256, 'b266d5ff6b90eada6dc3b20cb090e3731302e553a27c5d3e4df1f0d76beaff06')
})

test('native CI contract treats LF and CRLF as the same workflow while preserving denials', () => {
  const lf = workflow.replaceAll('\r\n', '\n')
  const crlf = lf.replaceAll('\n', '\r\n')
  const clean = verifyShopNativeCiContract(lf, gradleWrapper, actualTestPaths)
  assert.equal(clean.ok, true)
  assert.deepEqual(
    verifyShopNativeCiContract(crlf, gradleWrapper, actualTestPaths).failures,
    clean.failures,
  )
  const unsafe = crlf.replace('persist-credentials: false', 'persist-credentials: true')
  assert.ok(verifyShopNativeCiContract(unsafe, gradleWrapper, actualTestPaths)
    .failures.includes('native_checkout_credentials_persisted_or_unspecified'))
})

test('Android release diagnostic stays executable inside the unsigned-release gate', () => {
  const invocation = 'printf \'%s\' "$release_output" | node "$GITHUB_WORKSPACE/tools/classify_shop_android_build_output.mjs"'
  const missing = verifyShopNativeCiContract(workflow.replace(invocation, ''), gradleWrapper, actualTestPaths)
  assert.ok(missing.failures.includes('android_release_diagnostic_invocation_missing'))

  const skipped = verifyShopNativeCiContract(
    workflow.replace('if [ "$release_marker" = absent ]; then', 'if false; then'),
    gradleWrapper,
    actualTestPaths,
  )
  assert.ok(skipped.failures.includes('android_release_diagnostic_invocation_missing'))

  const duplicated = verifyShopNativeCiContract(
    workflow.replace(invocation, `${invocation}\n            ${invocation}`),
    gradleWrapper,
    actualTestPaths,
  )
  assert.ok(duplicated.failures.includes('android_release_diagnostic_invocation_missing'))

  const noStatusLine = verifyShopNativeCiContract(
    workflow.replace('unsigned_release_flutter_status=%s marker=%s release_apk=%s', 'unsigned_release_status_removed'),
    gradleWrapper,
    actualTestPaths,
  )
  assert.ok(noStatusLine.failures.includes('android_release_diagnostic_invocation_missing'))

  const aggregateInvocation = 'printf \'%s\' "$aggregate_output" | node "$GITHUB_WORKSPACE/tools/classify_shop_android_build_output.mjs"'
  const missingAggregate = verifyShopNativeCiContract(
    workflow.replace(aggregateInvocation, ''), gradleWrapper, actualTestPaths,
  )
  assert.ok(missingAggregate.failures.includes('android_release_diagnostic_invocation_missing'))

  const skippedAggregate = verifyShopNativeCiContract(
    workflow.replace('if [ "$aggregate_marker" = absent ]; then', 'if false; then'),
    gradleWrapper, actualTestPaths,
  )
  assert.ok(skippedAggregate.failures.includes('android_release_diagnostic_invocation_missing'))

  const noAggregateStatus = verifyShopNativeCiContract(
    workflow.replace('unsigned_release_gradle_status=%s marker=%s release_apk=%s', 'unsigned_aggregate_status_removed'),
    gradleWrapper, actualTestPaths,
  )
  assert.ok(noAggregateStatus.failures.includes('android_release_diagnostic_invocation_missing'))
})

test('Native CI triggers for every Android release diagnostic source file', () => {
  const required = [
    'tools/classify_shop_android_build_output.mjs',
    'tools/classify_shop_android_build_output.test.mjs',
    'tools/verify_shop_native_ci_contract.mjs',
    'tools/verify_shop_native_ci_contract.test.mjs',
  ]
  assert.equal(verifyShopNativeCiContract(workflow, gradleWrapper, actualTestPaths).ok, true)
  for (const path of required) {
    const omitted = workflow.replace(`      - "${path}"\n`, '')
    assert.ok(verifyShopNativeCiContract(omitted, gradleWrapper, actualTestPaths)
      .failures.includes('native_diagnostic_path_filter_missing'), path)
  }
})

test('held-sale layout runs as a bounded isolated gate before Flutter shards', () => {
  const firstSale = '      - name: Check first-sale widget in isolation\n'
  const heldSale = [
    '      - name: Check held-sale desktop catalog in isolation',
    "        run: timeout --signal=TERM --kill-after=10s 90s flutter test test/widget_checkout_test.dart --plain-name 'held-sale desktop catalog keeps its product controls visible' --reporter expanded --timeout 60s",
  ].join('\n')
  const shards = '      - name: Run isolated Flutter test shards\n'
  assert.equal(workflow.split(heldSale).length - 1, 1)
  assert.notEqual(workflow.indexOf(firstSale), -1)
  assert.notEqual(workflow.indexOf(shards), -1)
  assert.ok(workflow.indexOf(firstSale) < workflow.indexOf(heldSale))
  assert.ok(workflow.indexOf(heldSale) < workflow.indexOf(shards))
  const nextStep = workflow.indexOf('\n      - name:', workflow.indexOf(heldSale) + heldSale.length)
  const block = workflow.slice(workflow.indexOf(heldSale), nextStep)
  assert.doesNotMatch(block, /continue-on-error:|\n        if:/)
})

test('compiled Local Pilot contract runs before the expensive Flutter shards', () => {
  const localPilot = '      - name: Build and inspect isolated Android Local Pilot\n'
  const shards = '      - name: Run isolated Flutter test shards\n'
  assert.ok(workflow.indexOf(localPilot) >= 0)
  assert.ok(workflow.indexOf(localPilot) < workflow.indexOf(shards))
  const reordered = workflow
    .replace(localPilot, '      - name: TEMP_SHARDS\n')
    .replace(shards, localPilot)
    .replace('      - name: TEMP_SHARDS\n', shards)
  assert.ok(verifyShopNativeCiContract(reordered, gradleWrapper, actualTestPaths)
    .failures.includes('native_local_pilot_not_before_flutter_shards'))
})

test('both built Android flavors must pass the compiled backup check before retention', () => {
  const productionStep = [
    '      - name: Verify compiled Android production backup policy',
    '        working-directory: ${{ github.workspace }}',
    '        run: python3 tools/verify_shop_android_apk_backup.py --profile production --apk mobile/shop_pos/build/app/outputs/flutter-apk/app-production-debug.apk',
  ].join('\n')
  const qaStep = [
    '      - name: Verify compiled Android QA backup policy',
    '        working-directory: ${{ github.workspace }}',
    '        run: python3 tools/verify_shop_android_apk_backup.py --profile qa --apk app-qa-debug.apk',
  ].join('\n')
  assert.ok(workflow.includes(productionStep), 'production APK check must be a real step')
  assert.ok(workflow.includes(qaStep), 'QA APK check must be a real step')

  for (const [mutated, expected] of [
    [workflow.replace(productionStep, ''), 'android_production_compiled_backup_policy_not_verified'],
    [workflow.replace(qaStep, ''), 'android_qa_compiled_backup_policy_not_verified'],
    [workflow.replace(productionStep, productionStep.replace('--profile production', '--profile qa')),
      'android_production_compiled_backup_policy_not_verified'],
    [workflow.replace(qaStep, qaStep.replace('--profile qa', '--profile production')),
      'android_qa_compiled_backup_policy_not_verified'],
    [workflow.replace(productionStep, productionStep.replace('app-production-debug.apk', 'app-qa-debug.apk')),
      'android_production_compiled_backup_policy_not_verified'],
    [workflow.replace(qaStep, qaStep.replace('app-qa-debug.apk', 'app-production-debug.apk')),
      'android_qa_compiled_backup_policy_not_verified'],
    [workflow.replace(productionStep, productionStep.replace('        run:', '        if: false\n        run:')),
      'android_production_compiled_backup_policy_not_verified'],
    [workflow.replace(qaStep, qaStep.replace('        run:', '        continue-on-error: true\n        run:')),
      'android_qa_compiled_backup_policy_not_verified'],
    [workflow.replace(productionStep, `${productionStep}\n\n${productionStep}`),
      'android_production_compiled_backup_policy_not_verified'],
    [workflow.replace(qaStep, `${qaStep}\n\n${qaStep}`),
      'android_qa_compiled_backup_policy_not_verified'],
  ]) {
    const result = verifyShopNativeCiContract(mutated, gradleWrapper, actualTestPaths)
    assert.ok(result.failures.includes(expected), expected)
  }

  const productionEarly = workflow.replace(productionStep, '')
    .replace('      - name: Build Android debug APK', `${productionStep}\n\n      - name: Build Android debug APK`)
  assert.ok(verifyShopNativeCiContract(productionEarly, gradleWrapper, actualTestPaths)
    .failures.includes('android_production_compiled_backup_policy_not_verified_order'))
  const qaLate = workflow.replace(qaStep, '')
    .replace('      - name: Hash Android QA artifact', `${qaStep}\n\n      - name: Hash Android QA artifact`)
  assert.ok(verifyShopNativeCiContract(qaLate, gradleWrapper, actualTestPaths)
    .failures.includes('android_qa_compiled_backup_policy_not_verified_order'))
})

test('visual capture remains bounded and reports its terminal status', () => {
  for (const [token, failure] of [
    [
      'visual_capture_start budget_seconds=420 per_test_timeout_seconds=60',
      'native_visual_capture_test_not_separately_bounded',
    ],
    [
      'timeout --signal=TERM --kill-after=10s 420s flutter test test/visual_capture_test.dart --update-goldens --reporter expanded --timeout 60s',
      'native_visual_capture_test_not_separately_bounded',
    ],
    [
      'visual_capture_status=$?',
      'native_visual_capture_status_not_captured',
    ],
    [
      'visual_capture_complete status=$visual_capture_status elapsed_seconds=$visual_capture_elapsed',
      'native_visual_capture_diagnostics_missing',
    ],
    [
      'if [ "$visual_capture_status" -ne 0 ]; then',
      'native_visual_capture_failure_not_propagated',
    ],
    [
      'exit "$visual_capture_status"',
      'native_visual_capture_failure_not_propagated',
    ],
  ]) {
    const result = verifyShopNativeCiContract(
      workflow.replace(token, 'visual-capture-control-omitted'),
      gradleWrapper,
      actualTestPaths,
    )
    assert.ok(result.failures.includes(failure), failure)
  }
  const staleBudget = workflow
    .replace(
      'visual_capture_start budget_seconds=420 per_test_timeout_seconds=60',
      'visual_capture_start budget_seconds=300 per_test_timeout_seconds=60',
    )
    .replace(
      'timeout --signal=TERM --kill-after=10s 420s flutter test test/visual_capture_test.dart --update-goldens --reporter expanded --timeout 60s',
      'timeout --signal=TERM --kill-after=10s 300s flutter test test/visual_capture_test.dart --update-goldens --reporter expanded --timeout 60s',
    )
  const staleResult = verifyShopNativeCiContract(
    staleBudget,
    gradleWrapper,
    actualTestPaths,
  )
  assert.equal(
    staleResult.failures.filter(
      (failure) => failure === 'native_visual_capture_test_not_separately_bounded',
    ).length,
    2,
  )
})

test('Android, iOS and Windows QA artifacts inspect signing and use canonical source binding', () => {
  for (const [command, failure] of [
    ['apksigner" verify --verbose --print-certs app-qa-debug.apk', 'android_qa_signature_not_verified'],
    ['flutter --version --machine > app-qa-debug.apk.toolchain.json', 'android_qa_observed_toolchain_missing'],
    [
      'node tools/write_shop_qa_artifact_manifest.mjs --platform android --artifact app-qa-debug.apk --checksum app-qa-debug.apk.sha256 --toolchain app-qa-debug.apk.toolchain.json --signing app-qa-debug.apk.signing.json --identity app-qa-debug.apk.identity.json --output app-qa-debug.apk.manifest',
      'android_qa_canonical_manifest_missing',
    ],
    ['codesign -dv --verbose=4', 'ios_qa_signature_not_inspected'],
    ['code object is not signed at all', 'ios_qa_unsigned_result_not_verified'],
    ['flutter --version --machine > Runner.app.zip.toolchain.json', 'ios_qa_observed_toolchain_missing'],
    [
      'node tools/write_shop_qa_artifact_manifest.mjs --platform ios --artifact Runner.app.zip --checksum Runner.app.zip.sha256 --toolchain Runner.app.zip.toolchain.json --signing Runner.app.zip.signing.json --output Runner.app.zip.manifest',
      'ios_qa_canonical_manifest_missing',
    ],
    ['Get-AuthenticodeSignature -LiteralPath $executable', 'windows_qa_signature_not_inspected'],
    ["$signature.Status -cne 'NotSigned'", 'windows_qa_unsigned_result_not_verified'],
    ["flutter --version --machine | Set-Content -LiteralPath 'supermega-shop-windows-qa.zip.toolchain.json' -Encoding utf8NoBOM", 'windows_qa_observed_toolchain_missing'],
    [
      'node tools/write_shop_qa_artifact_manifest.mjs --platform windows --artifact supermega-shop-windows-qa.zip --checksum supermega-shop-windows-qa.zip.sha256 --toolchain supermega-shop-windows-qa.zip.toolchain.json --signing supermega-shop-windows-qa.zip.signing.json --output supermega-shop-windows-qa.zip.manifest',
      'windows_qa_canonical_manifest_missing',
    ],
  ]) {
    const result = verifyShopNativeCiContract(
      workflow.replace(command, 'echo loose-source-binding'),
      gradleWrapper,
      actualTestPaths,
    )
    assert.ok(result.failures.includes(failure), failure)
  }
})

test('Android canonical publication rechecks exact source and clears release signing inputs', () => {
  for (const [token, failure] of [
    ['git diff --exit-code', 'android_qa_clean_source_precheck_missing'],
    ['test "$(git rev-parse HEAD)" = "${{ github.sha }}"', 'android_qa_source_head_recheck_missing'],
    ['sha256sum --check "${RUNNER_TEMP}/shop-build-identity.sha256"', 'android_qa_generated_identity_recheck_missing'],
    ['"buildIdentitySha256": os.environ["BUILD_IDENTITY_SHA256"]', 'android_qa_generated_identity_not_bound'],
    ["test -z \"$changed_paths\" || test \"$changed_paths\" = 'mobile/shop_pos/lib/shop_build_identity.g.dart'", 'android_qa_source_drift_recheck_missing'],
    ['test "$untracked_before_manifest" = "$expected_before_manifest"', 'android_qa_untracked_source_drift_recheck_missing'],
    ['test "$untracked_after_manifest" = "$expected_after_manifest"', 'android_qa_untracked_source_drift_recheck_missing'],
    ['re.fullmatch(r"lib/([^/]+)/[^/]+\\.so", line)', 'android_qa_abi_inventory_not_root_anchored'],
    ['apksigner_jar="$android_sdk_root/build-tools/$build_tools_version/lib/apksigner.jar"', 'android_qa_apksigner_jar_not_bound'],
    ["ORG_GRADLE_PROJECT_SHOP_ANDROID_KEYSTORE_PATH: ''", 'android_qa_ci_may_inherit_signing_credentials:SHOP_ANDROID_KEYSTORE_PATH'],
  ]) {
    const result = verifyShopNativeCiContract(
      workflow.replaceAll(token, 'android-canonical-control-omitted'),
      gradleWrapper,
      actualTestPaths,
    )
    assert.ok(result.failures.includes(failure), failure)
  }
})

test('both generated Windows runners apply the fail-closed security overlay', () => {
  assert.equal(
    workflow.split('& .\\windows_overlay\\apply.ps1').length - 1,
    2,
  )
  const missing = verifyShopNativeCiContract(
    workflow.replace('& .\\windows_overlay\\apply.ps1', 'echo overlay-omitted'),
    gradleWrapper,
    actualTestPaths,
  )
  assert.ok(
    missing.failures.includes('windows_connected_security_overlay_missing'),
  )
  for (const token of [
    'connected_coordinator_host.cpp',
    'connected_coordinator_host.h',
    'connected_security_bridge.cpp',
    'connected_security_store.cpp',
    'windows_security_overlay_registration_anchor_invalid',
    'advapi32.lib',
    'bcrypt.lib',
    'crypt32.lib',
    'windows_security_overlay_destination_exists',
  ]) {
    assert.ok(windowsOverlayScript.includes(token), token)
  }
  assert.ok(windowsSecurityBridge.includes('result->NotImplemented()'))
  assert.ok(windowsSecurityBridge.includes('SupportsPersistentNonExportableEd25519'))
  assert.ok(windowsSecurityBridge.includes('RegisterConnectedCoordinatorHostChannel(engine, false)'))
  for (const token of [
    'call.method_name() == "readTrustedTimeClock"',
    'supermega.connected-trusted-time-platform-clock-request.v1',
    'windows_system_boot_identifier_get_tick_count64_v1',
    'NtQuerySystemInformation',
    'kSystemBootEnvironmentInformation = 90',
    'environment.boot_identifier',
    'std::any_of(guid',
    'GetTickCount64()',
    'BCryptHashData',
    'connected_trusted_time_platform_clock_unavailable',
  ]) {
    assert.ok(windowsSecurityBridge.includes(token), token)
  }
  assert.ok(
    windowsSecurityBridge.indexOf(
      'call.method_name() == "readTrustedTimeClock"',
    ) < windowsSecurityBridge.indexOf('if (IsKnownMethod(call.method_name()))'),
  )
  assert.equal(windowsSecurityBridge.includes('GetSystemTime'), false)
  assert.equal(windowsSecurityBridge.includes('system_clock'), false)
  assert.ok(windowsSecurityStore.includes('CRYPTPROTECT_UI_FORBIDDEN'))
  assert.ok(windowsSecurityStore.includes('PROTECTED_DACL_SECURITY_INFORMATION'))
  assert.ok(windowsSecurityStore.includes("std::vector<uint8_t> identity{'S', 'M', 'C', 'S', '1'}"))
  assert.ok(windowsSecurityStore.includes('BCryptHashData'))
  assert.ok(windowsSecurityStore.includes('SupportsPersistentNonExportableEd25519() { return false; }'))
  assert.ok(windowsSecurityStoreHeader.includes('class IdentityMetadataStore'))
  assert.ok(windowsSecurityStoreHeader.includes('class PersistentEd25519KeyStore'))
})

test('Windows coordinator host stays visible, single-owner, and default-off', () => {
  for (const token of [
    'connected_coordinator_host_v1',
    'supermega.connected-coordinator-host-status.v1',
    'Local\\\\SuperMegaShopConnectedCoordinatorHostV1',
    'call.method_name() == "status"',
    'call.method_name() == "start"',
    'call.method_name() == "markListening"',
    'call.method_name() == "stop"',
    'supermega.connected-coordinator-host-request.v1',
    'connected_site_disabled',
    'coordinator_start_rejected',
    'transportListening',
    'sharedWritesAvailable',
    'restartCleanupComplete',
    'visibleStatusRequired',
    'CreateMutexW',
    'WAIT_ABANDONED',
    'ReleaseOwnership()',
    'coordinator_listener_transition_invalid',
    'coordinator_already_started',
  ]) {
    assert.ok(windowsCoordinatorHost.includes(token), token)
  }
  for (const forbidden of [
    /\bHttpServer\b/,
    /\bWSAStartup\b/,
    /\bsocket\s*\(/,
    /\blisten\s*\(/,
    /\bbind\s*\(/,
    /\bconnect\s*\(/,
  ]) {
    assert.equal(forbidden.test(windowsCoordinatorHost), false, forbidden)
  }
})

test('Windows sealed-state filenames are digest-only and collision resistant', () => {
  const colon = windowsMaterialFileName('shop:counter', 'tls:stream')
  const upper = windowsMaterialFileName('Foo', 'tls')
  const lower = windowsMaterialFileName('foo', 'tls')
  const reserved = windowsMaterialFileName('CON', 'NUL')
  for (const name of [colon, upper, lower, reserved]) {
    assert.match(name, /^[0-9a-f]{64}\.dpapi$/)
    assert.equal(name.includes(':'), false)
  }
  assert.notEqual(upper, lower)
  assert.equal(windowsMaterialFileName('../escape', 'tls'), null)
  assert.equal(windowsMaterialFileName('alias', '..\\escape'), null)
  assert.equal(windowsMaterialFileName('a'.repeat(129), 'tls'), null)
  assert.equal(windowsMaterialFileName('alias', 'm'.repeat(129)), null)
})

test('native CI retains exactly the contracted 20-file public gallery artifact', () => {
  const lastGalleryPath = 'mobile/shop_pos/test/goldens/shop_today_820_my.png'
  for (const changed of [
    workflow.replace('mobile/shop_pos/test/goldens/shop_checkout_1200_en.png\n', ''),
    workflow.replace('mobile/shop_pos/test/goldens/shop_sell_820_en.png\n', ''),
    workflow.replace(
      'mobile/shop_pos/test/goldens/shop_checkout_1200_en.png',
      'mobile/shop_pos/test/goldens/shop_checkout_1200_en.png\n            mobile/shop_pos/test/goldens/shop_checkout_1200_en.png',
    ),
    workflow.replace(
      'mobile/shop_pos/test/goldens/shop_checkout_1200_en.png',
      'mobile/shop_pos/test/goldens/shop_unreviewed_extra.png',
    ),
    workflow.replace(
      'mobile/shop_pos/test/goldens/shop_checkout_1200_en.png',
      'mobile/shop_pos/test/goldens/shop_*.png',
    ),
    workflow.replace('if-no-files-found: error', 'if-no-files-found: warn'),
    workflow.replace(
      lastGalleryPath,
      `${lastGalleryPath}\n            mobile/shop_pos/test/goldens/*.png`,
    ),
    workflow.replace(
      lastGalleryPath,
      `${lastGalleryPath}\n            mobile/shop_pos/test/goldens/unreviewed.png`,
    ),
    workflow.replace(
      '          if-no-files-found: error',
      '          path: |\n            mobile/shop_pos/test/goldens/*.png\n          if-no-files-found: error',
    ),
    workflow.replace(
      '          if-no-files-found: error',
      '          if-no-files-found: error\n          if-no-files-found: warn',
    ),
    workflow.replace(
      '          if-no-files-found: error',
      '          path: mobile/shop_pos/test/goldens/*.png\n          if-no-files-found: error',
    ),
    workflow.replace(
      '          if-no-files-found: error',
      '          if-no-files-found: error\n          if-no-files-found: warn # duplicate override',
    ),
  ]) {
    const result = verifyShopNativeCiContract(changed, gradleWrapper, actualTestPaths)
    assert.ok(result.failures.includes('native_public_gallery_artifact_contract_drift'))
  }
})

test('Android QA label is parsed structurally from the built manifest', () => {
  for (const token of [
    'xml.etree.ElementTree',
    'findall("application")',
    'apps[0].get(android + "label")',
    'raise SystemExit("shop_android_qa_identity_or_capability_mismatch")',
  ]) {
    const missing = verifyShopNativeCiContract(
      workflow.replace(token, 'label-inspection-omitted'),
      gradleWrapper,
    )
    assert.ok(missing.failures.includes('android_qa_postbuild_label_not_structurally_inspected'))
  }
})

test('Android QA analyzer is resolved from one consistent runner SDK root', () => {
  for (const token of [
    'android_sdk_root="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"',
    'test "$(readlink -f "$ANDROID_SDK_ROOT")" = "$(readlink -f "$ANDROID_HOME")"',
    'android_sdk_root="$(readlink -f "$android_sdk_root")"',
    'analyzer="$android_sdk_root/cmdline-tools/latest/bin/apkanalyzer"',
    'test -x "$analyzer"',
  ]) {
    const missing = verifyShopNativeCiContract(
      workflow.replaceAll(token, 'sdk-analyzer-discovery-omitted'),
      gradleWrapper,
    )
    assert.ok(missing.failures.includes('android_qa_postbuild_analyzer_not_pinned_to_sdk'))
  }
  const pathLookup = verifyShopNativeCiContract(
    workflow.replace(
      'analyzer="$android_sdk_root/cmdline-tools/latest/bin/apkanalyzer"',
      'analyzer="$(command -v apkanalyzer)"',
    ),
    gradleWrapper,
  )
  assert.ok(pathLookup.failures.includes('android_qa_postbuild_analyzer_not_pinned_to_sdk'))
  assert.ok(pathLookup.failures.includes('android_qa_analyzer_path_lookup_forbidden'))
})

test('Android QA label parser fails closed for wrong, missing, duplicate, and malformed manifests', async () => {
  const parser = workflow.match(/python3 - "\$manifest_xml" app-qa-debug\.apk\.files\.txt app-qa-debug\.apk\.identity\.json <<'PY'\n([\s\S]*?)\n          PY/)?.[1]
    ?.split('\n').map(line => line.replace(/^          /, '')).join('\n')
  assert.ok(parser, 'workflow must retain an executable Android manifest parser')
  const directory = await mkdtemp(join(tmpdir(), 'shop-android-qa-manifest-'))
  try {
    const fixtures = [
      { name: 'valid.xml', source: '<manifest xmlns:android="http://schemas.android.com/apk/res/android" platformBuildVersionCode="36"><application android:label="Shop QA"><meta-data android:name="dev.supermega.shop.qa.capabilityContract" android:value="supermega.shop.android-qa-capabilities.v1"/><meta-data android:name="dev.supermega.shop.qa.evidenceContract" android:value="supermega.shop.synthetic-qa-evidence.v1"/><meta-data android:name="dev.supermega.shop.qa.scopedEncryptedRestore" android:value="true"/><meta-data android:name="dev.supermega.shop.qa.scopedSyntheticExport" android:value="true"/><meta-data android:name="dev.supermega.shop.qa.generalExternalFileAccess" android:value="false"/></application></manifest>', files: '/assets/packages/printer/lib/resources/asset.bin\n/lib/\n/lib/armeabi-v7a/\n/lib/armeabi-v7a/libapp.so\n/lib/arm64-v8a/\n/lib/arm64-v8a/libapp.so\n/lib/x86_64/\n/lib/x86_64/libapp.so\n', status: 0 },
      { name: 'malformed-lib.xml', source: '<manifest xmlns:android="http://schemas.android.com/apk/res/android" platformBuildVersionCode="36"><application android:label="Shop QA"><meta-data android:name="dev.supermega.shop.qa.capabilityContract" android:value="supermega.shop.android-qa-capabilities.v1"/><meta-data android:name="dev.supermega.shop.qa.evidenceContract" android:value="supermega.shop.synthetic-qa-evidence.v1"/><meta-data android:name="dev.supermega.shop.qa.scopedEncryptedRestore" android:value="true"/><meta-data android:name="dev.supermega.shop.qa.scopedSyntheticExport" android:value="true"/><meta-data android:name="dev.supermega.shop.qa.generalExternalFileAccess" android:value="false"/></application></manifest>', files: '/lib/resources/not-a-shared-object\n', status: 1 },
      { name: 'wrong.xml', source: '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application android:label="Shop"/></manifest>', status: 1 },
      { name: 'wrong-capability.xml', source: '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application android:label="Shop QA"><meta-data android:name="dev.supermega.shop.qa.capabilityContract" android:value="supermega.shop.android-qa-capabilities.v999"/></application></manifest>', status: 1 },
      { name: 'unsafe-external.xml', source: '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application android:label="Shop QA"><meta-data android:name="dev.supermega.shop.qa.generalExternalFileAccess" android:value="true"/></application></manifest>', status: 1 },
      { name: 'duplicate-metadata.xml', source: '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application android:label="Shop QA"><meta-data android:name="dev.supermega.shop.qa.capabilityContract" android:value="supermega.shop.android-qa-capabilities.v1"/><meta-data android:name="dev.supermega.shop.qa.capabilityContract" android:value="supermega.shop.android-qa-capabilities.v1"/></application></manifest>', status: 1 },
      { name: 'missing.xml', source: '<manifest xmlns:android="http://schemas.android.com/apk/res/android"/>', status: 1 },
      { name: 'duplicate.xml', source: '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application android:label="Shop QA"/><application android:label="Shop QA"/></manifest>', status: 1 },
      { name: 'malformed.xml', source: '<manifest><application>', status: 1 },
    ]
    for (const fixture of fixtures) {
      const path = join(directory, fixture.name)
      const filesPath = join(directory, `${fixture.name}.files`)
      const outputPath = join(directory, `${fixture.name}.json`)
      await writeFile(path, fixture.source, 'utf8')
      await writeFile(filesPath, fixture.files ?? '/lib/arm64-v8a/libapp.so\n', 'utf8')
      const result = spawnSync('python3', ['-c', parser, path, filesPath, outputPath], {
        encoding: 'utf8',
        env: {
          ...process.env,
          PYTHONOPTIMIZE: '1',
          APPLICATION_ID: 'dev.supermega.supermega_shop.qa',
          VERSION_CODE: '1',
          VERSION_NAME: '1.0.0',
          MIN_SDK: '24',
          TARGET_SDK: '36',
          BUILD_IDENTITY_SHA256: '9'.repeat(64),
        },
      })
      assert.equal(result.status, fixture.status, fixture.name)
      if (fixture.status === 0) {
        const identity = JSON.parse(await readFile(outputPath, 'utf8'))
        assert.deepEqual(identity.abis, ['arm64-v8a', 'armeabi-v7a', 'x86_64'])
      }
    }
  } finally {
    await rm(directory, { recursive: true, force: true })
  }
})

test('native CI pins one exact Flutter SDK across production and QA native jobs', () => {
  const mutable = verifyShopNativeCiContract(
    workflow.replace("flutter-version: '3.47.8'", 'channel: stable'),
    gradleWrapper,
  )
  assert.ok(mutable.failures.includes('flutter_sdk_not_exactly_pinned_for_all_native_jobs'))
  assert.ok(mutable.failures.includes('flutter_sdk_uses_mutable_stable_channel'))

  const missingGuard = verifyShopNativeCiContract(
    workflow.replace('npm run shop:native:ci-contract:verify', 'true'),
    gradleWrapper,
  )
  assert.ok(missingGuard.failures.includes('native_toolchain_contract_command_missing'))

  const missingQaFormat = verifyShopNativeCiContract(
    workflow.replaceAll('lib/shop_runtime_scope.dart', 'lib/shop_runtime_scope_omitted.dart'),
    gradleWrapper,
  )
  assert.ok(missingQaFormat.failures.includes('qa_dart_format_gate_missing:lib/shop_runtime_scope.dart'))

  const missingCorrectionFormat = verifyShopNativeCiContract(
    workflow.replaceAll('lib/shop_correction_consumption.dart', 'lib/shop_correction_consumption_omitted.dart'),
    gradleWrapper,
  )

  const missingSuccessorFormat = verifyShopNativeCiContract(
    workflow.replace(
      '            lib/shop_connected_trusted_time_client_store.dart \\\n',
      '',
    ),
    gradleWrapper,
  )
  assert.ok(
    missingSuccessorFormat.failures.includes(
      'connected_successor_format_gate_missing:lib/shop_connected_trusted_time_client_store.dart',
    ),
  )
  assert.ok(
    missingCorrectionFormat.failures.includes(
      'qa_dart_format_gate_missing:lib/shop_correction_consumption.dart',
    ),
  )

  const wrongIosProduct = verifyShopNativeCiContract(
    workflow.replaceAll('build/ios/iphoneos/Runner.app', 'build/ios/iphoneos/Shop QA.app'),
    gradleWrapper,
  )
  assert.ok(wrongIosProduct.failures.includes('ios_qa_runner_bundle_not_staged'))
  assert.ok(wrongIosProduct.failures.includes('ios_qa_runner_bundle_not_inspected'))
})

test('native CI checkouts never persist the workflow credential', () => {
  const missingCheckout = verifyShopNativeCiContract(
    workflow.replace('uses: actions/checkout@', 'uses: actions/not-checkout@'),
    gradleWrapper,
  )
  assert.ok(missingCheckout.failures.includes('native_checkout_step_count_not_exactly_six'))

  const persisted = verifyShopNativeCiContract(
    workflow.replace('persist-credentials: false', 'persist-credentials: true'),
    gradleWrapper,
  )
  assert.ok(
    persisted.failures.includes('native_checkout_credentials_persisted_or_unspecified'),
  )

  const missing = verifyShopNativeCiContract(
    workflow.replace('          persist-credentials: false\n', ''),
    gradleWrapper,
  )
  assert.ok(
    missing.failures.includes('native_checkout_credentials_persisted_or_unspecified'),
  )

  const underEnvironment = verifyShopNativeCiContract(
    workflow.replace(
      '        with:\n          persist-credentials: false',
      '        env:\n          persist-credentials: false',
    ),
    gradleWrapper,
  )
  assert.ok(
    underEnvironment.failures.includes('native_checkout_credentials_persisted_or_unspecified'),
  )

  const afterRun = verifyShopNativeCiContract(
    workflow.replace(
      '        with:\n          persist-credentials: false',
      '        run: true\n        persist-credentials: false',
    ),
    gradleWrapper,
  )
  assert.ok(
    afterRun.failures.includes('native_checkout_credentials_persisted_or_unspecified'),
  )

  const conflicting = verifyShopNativeCiContract(
    workflow.replace(
      '          persist-credentials: false',
      '          persist-credentials: false\n          persist-credentials: true',
    ),
    gradleWrapper,
  )
  assert.ok(
    conflicting.failures.includes('native_checkout_credentials_persisted_or_unspecified'),
  )
})

test('Android QA readback checkout remains exact-source and same-run guarded', () => {
  const readback = workflow.match(/\n  android-qa-original-zip-readback:[\s\S]*?(?=\n  ios-qa:)/)?.[0]
  assert.ok(readback)
  const changeReadback = mutate => workflow.replace(readback, mutate(readback))
  const readbackCheckout = readback.match(
    /      - name: Check out exact merge source[\s\S]*?(?=\n\n      - name: Require)/,
  )?.[0]
  assert.ok(readbackCheckout)
  const cases = [
    [workflow.replace(readback, ''), 'android_qa_readback_job_missing_or_duplicate'],
    [workflow.replace('\n  ios-qa:', `${readback}\n  ios-qa:`), 'android_qa_readback_job_missing_or_duplicate'],
    [changeReadback(block => block.replace(`${readbackCheckout}\n\n`, '')),
      'android_qa_readback_checkout_invalid'],
    [changeReadback(block => block.replace('\n\n      - name: Require',
      `\n\n${readbackCheckout}\n\n      - name: Require`)), 'android_qa_readback_checkout_invalid'],
    [changeReadback(block => block.replace(
      'actions/checkout@d23441a48e516b6c34aea4fa41551a30e30af803',
      'actions/checkout@0000000000000000000000000000000000000000',
    )), 'android_qa_readback_checkout_invalid'],
    [changeReadback(block => block.replace('ref: ${{ github.sha }}', 'ref: ${{ github.ref }}')),
      'android_qa_readback_checkout_invalid'],
    [changeReadback(block => block.replace(
      '        with:\n          ref: ${{ github.sha }}',
      '        env:\n          ref: ${{ github.sha }}',
    )), 'android_qa_readback_checkout_invalid'],
    [changeReadback(block => block.replace('persist-credentials: false', 'persist-credentials: true')),
      'native_checkout_credentials_persisted_or_unspecified'],
    [changeReadback(block => block.replace(
      '          ref: ${{ github.sha }}\n          persist-credentials: false',
      '          ref: ${{ github.sha }}\n        env:\n          persist-credentials: false',
    )), 'native_checkout_credentials_persisted_or_unspecified'],
    [changeReadback(block => block.replace("github.event.pull_request.number == 752", 'true')),
      'android_qa_readback_job_unrestricted'],
    [changeReadback(block => block.replace(
      '[[ "$QA_ARTIFACT_ID" =~ ^[1-9][0-9]*$ ]]', 'true',
    )), 'android_qa_readback_artifact_binding_invalid'],
    [changeReadback(block => block.replace(
      '[[ "$QA_ARTIFACT_DIGEST" =~ ^[0-9a-f]{64}$ ]]',
      '[[ "$QA_ARTIFACT_DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]]',
    )), 'android_qa_readback_artifact_binding_invalid'],
    [changeReadback(block => block.replace('skip-decompress: true', 'skip-decompress: false')),
      'android_qa_readback_artifact_binding_invalid'],
    [changeReadback(block => block.replace(
      'test "$(git rev-parse HEAD)" = "$QA_MERGE_SHA"',
      'true',
    )), 'android_qa_readback_artifact_binding_invalid'],
    [changeReadback(block => block.replace(
      '      - name: Verify ZIP, six members and source identity',
      '      - name: Verify ZIP, six members and source identity\n        if: false',
    )), 'android_qa_readback_artifact_binding_invalid'],
    [changeReadback(block => block.replace(
      'artifact-ids: ${{ needs.android-qa.outputs.qa_artifact_id }}',
      'artifact-ids: 0',
    )), 'android_qa_readback_artifact_binding_invalid'],
    [workflow.replace('qa_artifact_digest: ${{ steps.qa_upload.outputs.artifact-digest }}',
      'qa_artifact_digest: unset'), 'android_qa_readback_artifact_binding_invalid'],
  ]
  for (const [changed, failure] of cases) {
    const result = verifyShopNativeCiContract(changed, gradleWrapper)
    assert.ok(result.failures.includes(failure), failure)
  }
})

test('production identity is generated only after every default-profile test shard', () => {
  const generatedTooEarly = verifyShopNativeCiContract(
    workflow.replace(
      '      - name: Check first-sale widget in isolation',
      '      - name: Generate Android production identity\n        run: node tools/generate_shop_build_identity.mjs --platform android --profile production\n\n      - name: Check first-sale widget in isolation',
    ),
    gradleWrapper,
  )
  assert.ok(generatedTooEarly.failures.includes('android_production_identity_generated_before_default_profile_tests'))

  const omittedShard = verifyShopNativeCiContract(
    workflow.replace('              test/shop_member_identity_test.dart \\\n', ''),
    gradleWrapper,
  )
  assert.ok(omittedShard.failures.includes('native_test_shard_missing:test/shop_member_identity_test.dart'))

  const omittedMmkShard = verifyShopNativeCiContract(
    workflow.replace('              test/shop_mmk_input_test.dart \\\n', ''),
    gradleWrapper,
  )
  assert.ok(omittedMmkShard.failures.includes('native_test_shard_missing:test/shop_mmk_input_test.dart'))

  const omittedPendingCashShard = verifyShopNativeCiContract(
    workflow.replace('              test/shop_pending_cash_checkout_test.dart \\\n', ''),
    gradleWrapper,
  )
  assert.ok(
    omittedPendingCashShard.failures.includes(
      'native_test_shard_missing:test/shop_pending_cash_checkout_test.dart',
    ),
  )

  const omittedSqliteFullShard = verifyShopNativeCiContract(
    workflow.replace('              test/shop_sqlite_full_recovery_test.dart \\\n', ''),
    gradleWrapper,
  )
  assert.ok(
    omittedSqliteFullShard.failures.includes(
      'native_test_shard_missing:test/shop_sqlite_full_recovery_test.dart',
    ),
  )

  const duplicatedMmkShard = verifyShopNativeCiContract(
    workflow.replace(
      '            test/shop_mmk_input_test.dart \\',
      '            test/shop_mmk_input_test.dart \\\n            test/shop_mmk_input_test.dart \\',
    ),
    gradleWrapper,
  )
  assert.ok(duplicatedMmkShard.failures.includes('native_test_shard_duplicate:test/shop_mmk_input_test.dart'))

  const duplicatedMmkFormatGate = verifyShopNativeCiContract(
    workflow.replace(
      'dart format lib/camera_barcode_scanner.dart',
      'dart format test/shop_mmk_input_test.dart lib/camera_barcode_scanner.dart',
    ),
    gradleWrapper,
  )
  assert.ok(duplicatedMmkFormatGate.failures.includes('qa_dart_format_gate_duplicate:test/shop_mmk_input_test.dart'))

  const missingInventoryGate = verifyShopNativeCiContract(
    workflow.replace('diff -u /tmp/shop-test-files.expected /tmp/shop-test-files.actual', 'true'),
    gradleWrapper,
  )
  assert.ok(missingInventoryGate.failures.includes('native_test_inventory_equality_gate_missing'))

  const missingWorkerInventory = verifyShopNativeCiContract(
    workflow.replace('          test/shop_process_interrupt_worker_test.dart\n', ''),
    gradleWrapper,
    actualTestPaths,
  )
  assert.ok(
    missingWorkerInventory.failures.includes('native_test_inventory_does_not_match_filesystem'),
  )

  const swappedInventory = verifyShopNativeCiContract(
    workflow.replace(
      '          test/widget_checkout_second_test.dart\n          test/widget_checkout_test.dart\n',
      '          test/widget_checkout_test.dart\n          test/widget_checkout_second_test.dart\n',
    ),
    gradleWrapper,
    actualTestPaths,
  )
  assert.ok(swappedInventory.failures.includes('native_test_inventory_does_not_match_filesystem'))

  const duplicateInventory = verifyShopNativeCiContract(
    workflow.replace(
      '          test/widget_checkout_second_test.dart\n',
      '          test/widget_checkout_second_test.dart\n          test/widget_checkout_second_test.dart\n',
    ),
    gradleWrapper,
    actualTestPaths,
  )
  assert.ok(duplicateInventory.failures.includes('native_test_inventory_does_not_match_filesystem'))

  const extraInventory = verifyShopNativeCiContract(
    workflow.replace(
      '          test/widget_checkout_second_test.dart\n',
      '          test/unreviewed_extra_test.dart\n          test/widget_checkout_second_test.dart\n',
    ),
    gradleWrapper,
    actualTestPaths,
  )
  assert.ok(extraInventory.failures.includes('native_test_inventory_does_not_match_filesystem'))

  const missingSuccessorShard = verifyShopNativeCiContract(
    workflow.replace(
      '              test/shop_connected_trusted_time_client_store_test.dart \\\n',
      '',
    ),
    gradleWrapper,
    actualTestPaths,
  )
  assert.ok(
    missingSuccessorShard.failures.includes(
      'native_test_shard_assignment_missing:test/shop_connected_trusted_time_client_store_test.dart',
    ),
  )

  const duplicateSuccessorShard = verifyShopNativeCiContract(
    workflow.replace(
      '              test/shop_connected_trusted_time_client_store_test.dart \\\n',
      '              test/shop_connected_trusted_time_client_store_test.dart \\\n              test/shop_connected_trusted_time_client_store_test.dart \\\n',
    ),
    gradleWrapper,
    actualTestPaths,
  )
  assert.ok(
    duplicateSuccessorShard.failures.includes(
      'native_test_shard_assignment_duplicate:test/shop_connected_trusted_time_client_store_test.dart',
    ),
  )

  const missingProcessHarness = verifyShopNativeCiContract(
    workflow.replace(
      'FLUTTER_BIN="$flutter_bin" timeout --signal=TERM --kill-after=10s 300s python3 scripts/test_shop_process_interruption.py',
      'true',
    ),
    gradleWrapper,
  )
  assert.ok(
    missingProcessHarness.failures.includes('native_process_interruption_harness_not_bounded_or_missing'),
  )
  const missingCloudFeedHarness = verifyShopNativeCiContract(
    workflow.replace(
      'FLUTTER_BIN="$flutter_bin" timeout --signal=TERM --kill-after=10s 360s python3 scripts/test_cloud_feed_process_interruption.py',
      'true',
    ),
    gradleWrapper,
  )
  assert.ok(
    missingCloudFeedHarness.failures.includes('native_cloud_feed_interruption_harness_not_bounded_or_missing'),
  )
})

test('default-profile test shards run serially with fail-closed shard and total budgets', () => {
  const shortJob = verifyShopNativeCiContract(
    workflow.replace('timeout-minutes: 120', 'timeout-minutes: 60'),
    gradleWrapper,
  )
  assert.ok(shortJob.failures.includes('native_android_job_timeout_not_120_minutes'))

  const widened = verifyShopNativeCiContract(
    workflow.replace(
      'SHOP_FLUTTER_TEST_SHARD_BUDGET_SECONDS: "600"',
      'SHOP_FLUTTER_TEST_SHARD_BUDGET_SECONDS: "660"',
    ),
    gradleWrapper,
  )
  assert.ok(
    widened.failures.includes(
      'native_test_shard_budget_not_bounded_to_600_seconds',
    ),
  )

  const widenedTotal = verifyShopNativeCiContract(
    workflow.replace(
      'SHOP_FLUTTER_TEST_TOTAL_BUDGET_SECONDS: "5400"',
      'SHOP_FLUTTER_TEST_TOTAL_BUDGET_SECONDS: "5399"',
    ),
    gradleWrapper,
  )
  assert.ok(
    widenedTotal.failures.includes(
      'native_test_total_budget_not_bounded_to_5400_seconds',
    ),
  )

  const missingStart = verifyShopNativeCiContract(
    workflow.replace(
      'behavior_core_started_at="$(date +%s)"',
      'true',
    ),
    gradleWrapper,
  )
  assert.ok(
    missingStart.failures.includes('native_behavior_core_shard_start_missing'),
  )

  const missingConnectedStart = verifyShopNativeCiContract(
    workflow.replace('connected_started_at="$(date +%s)"', 'true'),
    gradleWrapper,
  )
  assert.ok(missingConnectedStart.failures.includes('native_connected_shard_start_missing'))

  const missingOverallStart = verifyShopNativeCiContract(
    workflow.replace('overall_started_at="$(date +%s)"', 'true'),
    gradleWrapper,
  )
  assert.ok(missingOverallStart.failures.includes('native_test_total_budget_start_missing'))

  const missingRemainingBudget = verifyShopNativeCiContract(
    workflow.replace(
      'remaining="$(( SHOP_FLUTTER_TEST_TOTAL_BUDGET_SECONDS - elapsed ))"',
      'remaining="$SHOP_FLUTTER_TEST_SHARD_BUDGET_SECONDS"',
    ),
    gradleWrapper,
  )
  assert.ok(
    missingRemainingBudget.failures.includes('native_test_remaining_total_budget_guard_missing'),
  )

  for (const [before, after, reason] of [
    ['behavior_shell_budget="$(calculate_shard_budget 900)" || exit "$?"',
      'behavior_shell_budget="$(calculate_shard_budget 901)" || exit "$?"',
      'native_behavior_shell_remaining_total_budget_not_applied'],
    ['behavior_shell_budget="$(calculate_shard_budget 900)" || exit "$?"',
      'behavior_shell_budget="$(calculate_shard_budget 600)" || exit "$?"',
      'native_behavior_shell_remaining_total_budget_not_applied'],
    ['behavior_checkout_budget="$(calculate_shard_budget 900)" || exit "$?"',
      'behavior_checkout_budget="$(calculate_shard_budget 901)" || exit "$?"',
      'native_behavior_checkout_remaining_total_budget_not_applied'],
    ['behavior_checkout_budget="$(calculate_shard_budget 900)" || exit "$?"',
      'behavior_checkout_budget="$(calculate_shard_budget 600)" || exit "$?"',
      'native_behavior_checkout_remaining_total_budget_not_applied'],
    ['persistence_backup_budget="$(calculate_shard_budget 900)" || exit "$?"',
      'persistence_backup_budget="$(calculate_shard_budget 901)" || exit "$?"',
      'native_test_shard_budget_assignments_invalid'],
    ['persistence_backup_budget="$(calculate_shard_budget 900)" || exit "$?"',
      'persistence_backup_budget="$(calculate_shard_budget 600)" || exit "$?"',
      'native_test_shard_budget_assignments_invalid'],
    ['behavior_shell_budget="$(calculate_shard_budget 900)" || exit "$?"',
      'behavior_shell_budget="$(calculate_shard_budget 900)" || exit "$?"\n          behavior_shell_budget=901',
      'native_test_shard_budget_assignments_invalid'],
  ]) {
    const result = verifyShopNativeCiContract(workflow.replace(before, after), gradleWrapper)
    assert.ok(result.failures.includes(reason), `${before} -> ${after}`)
    assert.ok(result.failures.includes('native_test_shard_budget_assignments_invalid'))
  }

  const widenedDefault = verifyShopNativeCiContract(
    workflow.replace(
      'local elapsed remaining shard_limit="${1:-$SHOP_FLUTTER_TEST_SHARD_BUDGET_SECONDS}"',
      'local elapsed remaining shard_limit="${1:-900}"',
    ),
    gradleWrapper,
  )
  assert.ok(widenedDefault.failures.includes('native_test_remaining_total_budget_guard_missing'))

  const overriddenLimit = verifyShopNativeCiContract(
    workflow.replace(
      'local elapsed remaining shard_limit="${1:-$SHOP_FLUTTER_TEST_SHARD_BUDGET_SECONDS}"',
      'local elapsed remaining shard_limit="${1:-$SHOP_FLUTTER_TEST_SHARD_BUDGET_SECONDS}"\n            shard_limit=901',
    ),
    gradleWrapper,
  )
  assert.ok(overriddenLimit.failures.includes('native_test_remaining_total_budget_guard_missing'))

  const missingClamp = verifyShopNativeCiContract(
    workflow.replace('if [ "$remaining" -lt "$shard_limit" ]; then',
      'if [ "$remaining" -lt "900" ]; then'),
    gradleWrapper,
  )
  assert.ok(missingClamp.failures.includes('native_test_remaining_total_budget_guard_missing'))

  const unappliedRemainingBudget = verifyShopNativeCiContract(
    workflow.replace(
      'behavior_checkout_budget="$(calculate_shard_budget 900)" || exit "$?"',
      'behavior_checkout_budget="$SHOP_FLUTTER_TEST_SHARD_BUDGET_SECONDS"',
    ),
    gradleWrapper,
  )
  assert.ok(
    unappliedRemainingBudget.failures.includes(
      'native_behavior_checkout_remaining_total_budget_not_applied',
    ),
  )

  const wrongShellInventory = verifyShopNativeCiContract(
    workflow.replace(
      '              test/widget_shell_test.dart',
      '              test/widget_checkout_test.dart',
    ),
    gradleWrapper,
  )
  assert.ok(
    wrongShellInventory.failures.includes('native_behavior_shell_shard_inventory_or_order_wrong'),
  )

  const incompleteBehaviorCore = verifyShopNativeCiContract(
    workflow.replace('              test/shop_stock_activity_test.dart\n', ''),
    gradleWrapper,
  )
  assert.ok(
    incompleteBehaviorCore.failures.includes(
      'native_behavior_core_shard_inventory_or_order_wrong',
    ),
  )

  const missingFoundation = verifyShopNativeCiContract(
    workflow.replace('              test/shop_foundation_test.dart \\\n', ''),
    gradleWrapper,
  )
  assert.ok(missingFoundation.failures.includes('native_behavior_foundation_shard_inventory_or_order_wrong'))

  const missingCheckoutSecond = verifyShopNativeCiContract(
    workflow.replace('              test/widget_checkout_second_test.dart \\\n', ''),
    gradleWrapper,
  )
  assert.ok(missingCheckoutSecond.failures.includes('native_behavior_checkout_second_shard_inventory_or_order_wrong'))

  const unboundedCheckoutSecond = verifyShopNativeCiContract(
    workflow.replace(
      'TMPDIR="$behavior_checkout_second_tmp" timeout --signal=TERM --kill-after=10s "${behavior_checkout_second_budget}s" flutter test --no-pub --concurrency=1',
      'TMPDIR="$behavior_checkout_second_tmp" flutter test --concurrency=2',
    ),
    gradleWrapper,
  )
  assert.ok(unboundedCheckoutSecond.failures.includes('native_behavior_checkout_second_shard_not_bounded_or_sequential'))

  const unboundedPersistenceA = verifyShopNativeCiContract(
    workflow.replace(
      'TMPDIR="$persistence_a_tmp" timeout --signal=TERM --kill-after=10s "${persistence_a_budget}s" flutter test --no-pub --concurrency=1',
      'TMPDIR="$behavior_tmp" flutter test --concurrency=2',
    ),
    gradleWrapper,
  )
  assert.ok(
    unboundedPersistenceA.failures.includes(
      'native_persistence_a_shard_not_bounded_or_sequential',
    ),
  )

  const unboundedPersistenceB = verifyShopNativeCiContract(
    workflow.replace(
      'TMPDIR="$persistence_b_tmp" timeout --signal=TERM --kill-after=10s "${persistence_b_budget}s" flutter test --no-pub --concurrency=1',
      'TMPDIR="$behavior_tmp" flutter test --concurrency=2',
    ),
    gradleWrapper,
  )
  assert.ok(
    unboundedPersistenceB.failures.includes(
      'native_persistence_b_shard_not_bounded_or_sequential',
    ),
  )

  const unboundedConnected = verifyShopNativeCiContract(
    workflow.replace(
      'TMPDIR="$connected_tmp" timeout --signal=TERM --kill-after=10s "${connected_budget}s" flutter test --no-pub --concurrency=1',
      'TMPDIR="$behavior_tmp" flutter test --concurrency=2',
    ),
    gradleWrapper,
  )
  assert.ok(
    unboundedConnected.failures.includes(
      'native_connected_shard_not_bounded_or_sequential',
    ),
  )

  const unboundedConnectedB = verifyShopNativeCiContract(
    workflow.replace(
      'TMPDIR="$connected_b_tmp" timeout --signal=TERM --kill-after=10s "${connected_b_budget}s" flutter test --no-pub --concurrency=1',
      'TMPDIR="$connected_b_tmp" flutter test --concurrency=2',
    ),
    gradleWrapper,
  )
  assert.ok(
    unboundedConnectedB.failures.includes(
      'native_connected_b_shard_not_bounded_or_sequential',
    ),
  )

  const missingConnectedBPath = verifyShopNativeCiContract(
    workflow.replace('              test/shop_site_coordinator_test.dart\n', ''),
    gradleWrapper,
  )
  assert.ok(
    missingConnectedBPath.failures.includes(
      'native_connected_b_shard_inventory_or_order_wrong',
    ),
  )

  const unboundedBehaviorCore = verifyShopNativeCiContract(
    workflow.replace(
      'TMPDIR="$behavior_core_tmp" timeout --signal=TERM --kill-after=10s "${behavior_core_budget}s" flutter test --no-pub --concurrency=1',
      'TMPDIR="$behavior_core_tmp" flutter test --concurrency=2',
    ),
    gradleWrapper,
  )
  assert.ok(
    unboundedBehaviorCore.failures.includes(
      'native_behavior_core_shard_not_bounded_or_sequential',
    ),
  )

  for (const [shard, failure] of [
    ['behavior_core', 'native_behavior_core_shard_not_bounded_or_sequential'],
    ['behavior_shell', 'native_behavior_shell_shard_not_bounded_or_sequential'],
    ['behavior_checkout', 'native_behavior_checkout_shard_not_bounded_or_sequential'],
    ['persistence_backup', 'native_persistence_backup_shard_not_bounded_or_sequential'],
    ['persistence_a', 'native_persistence_a_shard_not_bounded_or_sequential'],
    ['persistence_b', 'native_persistence_b_shard_not_bounded_or_sequential'],
    ['persistence_c', 'native_persistence_c_shard_not_bounded_or_sequential'],
    ['visual', 'native_visual_shard_not_bounded_or_sequential'],
    ['connected', 'native_connected_shard_not_bounded_or_sequential'],
  ]) {
    const missingNoPub = verifyShopNativeCiContract(
      workflow.replace(
        `TMPDIR="$${shard}_tmp" timeout --signal=TERM --kill-after=10s "\${${shard}_budget}s" flutter test --no-pub --concurrency=1`,
        `TMPDIR="$${shard}_tmp" timeout --signal=TERM --kill-after=10s "\${${shard}_budget}s" flutter test --concurrency=1`,
      ),
      gradleWrapper,
    )
    assert.ok(missingNoPub.failures.includes(failure), `${shard} must require --no-pub`)

    const missingPerTestTimeout = verifyShopNativeCiContract(
      workflow.replace(
        `TMPDIR="$${shard}_tmp" timeout --signal=TERM --kill-after=10s "\${${shard}_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m`,
        `TMPDIR="$${shard}_tmp" timeout --signal=TERM --kill-after=10s "\${${shard}_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded`,
      ),
      gradleWrapper,
    )
    assert.ok(
      missingPerTestTimeout.failures.includes(failure),
      `${shard} must retain the per-test timeout`,
    )
  }

  const missingElapsedGuard = verifyShopNativeCiContract(
    workflow.replace(
      'if [ "$behavior_core_elapsed" -ge "$behavior_core_budget" ]; then',
      'if false; then',
    ),
    gradleWrapper,
  )
  assert.ok(
    missingElapsedGuard.failures.includes(
      'native_behavior_core_shard_elapsed_guard_missing',
    ),
  )

  const missingConnectedElapsed = verifyShopNativeCiContract(
    workflow.replace(
      'connected_elapsed="$(( $(date +%s) - connected_started_at ))"',
      'connected_elapsed=0',
    ),
    gradleWrapper,
  )
  assert.ok(
    missingConnectedElapsed.failures.includes('native_connected_shard_elapsed_capture_missing'),
  )

  const missingConnectedGuard = verifyShopNativeCiContract(
    workflow.replace(
      'if [ "$connected_elapsed" -ge "$connected_budget" ]; then',
      'if false; then',
    ),
    gradleWrapper,
  )
  assert.ok(
    missingConnectedGuard.failures.includes('native_connected_shard_elapsed_guard_missing'),
  )

  const revertedElapsedBoundary = verifyShopNativeCiContract(
    workflow.replace(
      'if [ "$behavior_core_elapsed" -ge "$behavior_core_budget" ]; then',
      'if [ "$behavior_core_elapsed" -gt "$behavior_core_budget" ]; then',
    ),
    gradleWrapper,
  )
  assert.ok(
    revertedElapsedBoundary.failures.includes(
      'native_behavior_core_shard_elapsed_guard_missing',
    ),
  )

  const missingTimeoutStatus = verifyShopNativeCiContract(
    workflow.replace(
      'if [ "$behavior_core_status" -eq 124 ]; then',
      'if false; then',
    ),
    gradleWrapper,
  )
  assert.ok(
    missingTimeoutStatus.failures.includes(
      'native_behavior_core_timeout_status_not_classified',
    ),
  )

  const missingNonzeroStatus = verifyShopNativeCiContract(
    workflow.replace(
      'if [ "$behavior_core_status" -ne 0 ]; then',
      'if false; then',
    ),
    gradleWrapper,
  )
  assert.ok(
    missingNonzeroStatus.failures.includes(
      'native_behavior_core_nonzero_status_not_classified',
    ),
  )

  const wrongStatusOrder = verifyShopNativeCiContract(
    workflow.replace(
      `if [ "$behavior_core_status" -eq 124 ]; then
            echo "shop_flutter_test_behavior_core_budget_exhausted" >&2
            exit 124
          fi
          if [ "$behavior_core_status" -ne 0 ]; then
            echo "shop_flutter_test_behavior_core_failed_status:$behavior_core_status" >&2
            exit "$behavior_core_status"
          fi`,
      `if [ "$behavior_core_status" -ne 0 ]; then
            echo "shop_flutter_test_behavior_core_failed_status:$behavior_core_status" >&2
            exit "$behavior_core_status"
          fi
          if [ "$behavior_core_status" -eq 124 ]; then
            echo "shop_flutter_test_behavior_core_budget_exhausted" >&2
            exit 124
          fi`,
    ),
    gradleWrapper,
  )
  assert.ok(
    wrongStatusOrder.failures.includes(
      'native_behavior_core_nonzero_status_checked_before_timeout_status',
    ),
  )

  for (const [token, failure] of [
    ['shop_flutter_test_behavior_core_budget_exhausted', 'native_behavior_core_shard_budget_exhaustion_not_fail_closed'],
    ['shop_flutter_test_behavior_shell_budget_exhausted', 'native_behavior_shell_shard_budget_exhaustion_not_fail_closed'],
    ['shop_flutter_test_behavior_checkout_budget_exhausted', 'native_behavior_checkout_shard_budget_exhaustion_not_fail_closed'],
    ['shop_flutter_test_persistence_backup_budget_exhausted', 'native_persistence_backup_shard_budget_exhaustion_not_fail_closed'],
    ['shop_flutter_test_persistence_a_budget_exhausted', 'native_persistence_a_shard_budget_exhaustion_not_fail_closed'],
    ['shop_flutter_test_persistence_b_budget_exhausted', 'native_persistence_b_shard_budget_exhaustion_not_fail_closed'],
    ['shop_flutter_test_persistence_c_budget_exhausted', 'native_persistence_c_shard_budget_exhaustion_not_fail_closed'],
    ['shop_flutter_test_visual_budget_exhausted', 'native_visual_shard_budget_exhaustion_not_fail_closed'],
    ['shop_flutter_test_connected_budget_exhausted', 'native_connected_shard_budget_exhaustion_not_fail_closed'],
    ['shop_flutter_test_connected_b_budget_exhausted', 'native_connected_b_shard_budget_exhaustion_not_fail_closed'],
    ['shop_flutter_test_total_budget_exhausted', 'native_test_total_budget_exhaustion_not_fail_closed'],
  ]) {
    const missingExhaustion = verifyShopNativeCiContract(
      workflow.replaceAll(token, 'budget_exhaustion_removed'),
      gradleWrapper,
    )
    assert.ok(missingExhaustion.failures.includes(failure), `${token} must fail closed`)
  }

  const missingTotalElapsed = verifyShopNativeCiContract(
    workflow.replace(
      'overall_elapsed="$(( $(date +%s) - overall_started_at ))"',
      'overall_elapsed=0',
    ),
    gradleWrapper,
  )
  assert.ok(
    missingTotalElapsed.failures.includes('native_test_total_budget_elapsed_capture_missing'),
  )

  const missingTotalGuard = verifyShopNativeCiContract(
    workflow.replace(
      'if [ "$overall_elapsed" -ge "$SHOP_FLUTTER_TEST_TOTAL_BUDGET_SECONDS" ]; then',
      'if false; then',
    ),
    gradleWrapper,
  )
  assert.ok(missingTotalGuard.failures.includes('native_test_total_budget_elapsed_guard_missing'))

  const sharedTemp = verifyShopNativeCiContract(
    workflow.replace(
      'persistence_a_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-persistence-a.XXXXXX")"',
      'persistence_a_tmp="$behavior_core_tmp"',
    ),
    gradleWrapper,
  )
  assert.ok(
    sharedTemp.failures.includes('native_persistence_a_shard_temp_isolation_missing'),
  )

  const incompleteCleanup = verifyShopNativeCiContract(
    workflow.replace(
      'rm -rf -- "$behavior_core_tmp" "$behavior_foundation_tmp" "$behavior_shell_tmp" "$behavior_checkout_tmp" "$behavior_checkout_second_tmp" "$persistence_backup_tmp" "$persistence_a_tmp" "$persistence_b_tmp" "$persistence_c_tmp" "$visual_tmp" "$connected_tmp"',
      'rm -rf -- "$behavior_core_tmp"',
    ),
    gradleWrapper,
  )
  assert.ok(incompleteCleanup.failures.includes('native_test_shard_cleanup_incomplete'))

  const missingPersistenceC = verifyShopNativeCiContract(
    workflow.replace('              test/shop_qa_metrics_evidence_test.dart \\\n', ''),
    gradleWrapper,
  )
  assert.ok(
    missingPersistenceC.failures.includes('native_persistence_c_shard_inventory_or_order_wrong'),
  )

  const missingVisualTest = verifyShopNativeCiContract(
    workflow.replace('              test/visual_capture_test.dart \\\n', ''),
    gradleWrapper,
  )
  assert.ok(
    missingVisualTest.failures.includes('native_visual_shard_inventory_or_order_wrong'),
  )

  const backgroundBehaviorCore = verifyShopNativeCiContract(
    workflow.replace(
      '          )\n          behavior_core_status="$?"',
      '          ) &\n          behavior_core_status="$?"',
    ),
    gradleWrapper,
  )
  assert.ok(backgroundBehaviorCore.failures.includes('native_test_shards_not_strictly_serial'))

  const startsPersistenceBackupEarly = verifyShopNativeCiContract(
    workflow.replace(
      'persistence_backup_started_at="$(date +%s)"',
      'behavior_checkout_second_started_at="$(date +%s)"',
    ),
    gradleWrapper,
  )
  assert.ok(
    startsPersistenceBackupEarly.failures.includes(
      'native_persistence_backup_shard_started_before_behavior_checkout_second_passed',
    ),
  )

  const missingPersistenceAStatus = verifyShopNativeCiContract(
    workflow.replace('persistence_a_status="$?"', 'true'),
    gradleWrapper,
  )
  assert.ok(
    missingPersistenceAStatus.failures.includes(
      'native_persistence_a_shard_status_capture_missing',
    ),
  )

  const ignoredPersistenceB = verifyShopNativeCiContract(
    workflow.replace('test "$persistence_b_status" -eq 0', 'true'),
    gradleWrapper,
  )
  assert.ok(
    ignoredPersistenceB.failures.includes('native_persistence_b_shard_status_not_fail_closed'),
  )

  const missingConnectedTest = verifyShopNativeCiContract(
    workflow.replace('              test/shop_connected_site_contracts_test.dart \\\n', ''),
    gradleWrapper,
  )
  assert.ok(
    missingConnectedTest.failures.includes(
      'native_test_shard_missing:test/shop_connected_site_contracts_test.dart',
    ),
  )
})

test('Gradle wrapper uses the checksum-pinned 9.3.1 bin distribution', () => {
  const mutableArchive = verifyShopNativeCiContract(
    workflow,
    gradleWrapper.replace('gradle-9.3.1-bin.zip', 'gradle-9.3.1-all.zip'),
  )
  assert.ok(mutableArchive.failures.includes('gradle_distribution_not_pinned_to_expected_bin_archive'))

  const wrongChecksum = verifyShopNativeCiContract(
    workflow,
    gradleWrapper.replace(
      'b266d5ff6b90eada6dc3b20cb090e3731302e553a27c5d3e4df1f0d76beaff06',
      '0'.repeat(64),
    ),
  )
  assert.ok(wrongChecksum.failures.includes('gradle_distribution_sha256_missing_or_wrong'))
})

test('missing or unverified Android checksum fails closed', () => {
  const missing = verifyShopNativeCiContract(
    workflow.replace('sha256sum app-production-debug.apk > app-production-debug.apk.sha256', 'true'),
  )
  assert.ok(missing.failures.includes('android_inner_checksum_not_recorded'))

  const unchecked = verifyShopNativeCiContract(
    workflow.replace('sha256sum --check app-production-debug.apk.sha256', 'true'),
  )
  assert.ok(unchecked.failures.includes('android_inner_checksum_not_verified'))

  const binaryMissing = verifyShopNativeCiContract(
    workflow.replace(/^\s+mobile\/shop_pos\/build\/app\/outputs\/flutter-apk\/app-production-debug\.apk\s*$/m, ''),
  )
  assert.ok(binaryMissing.failures.includes('android_binary_not_retained'))
})

test('missing Windows checksum or truthful artifact labels fails closed', () => {
  const noChecksum = verifyShopNativeCiContract(
    workflow.replace('Get-FileHash -Algorithm SHA256 -LiteralPath $packagePath', 'Write-Output $packagePath'),
  )
  assert.ok(noChecksum.failures.includes('windows_inner_checksum_not_recorded'))

  const unchecked = verifyShopNativeCiContract(
    workflow.replace("if ($recordedChecksum -cne $expectedChecksum)", 'if ($false)'),
  )
  assert.ok(unchecked.failures.includes('windows_inner_checksum_not_verified'))

  const binaryMissing = verifyShopNativeCiContract(
    workflow.replace(/^\s+mobile\/shop_pos\/build\/supermega-shop-windows-unsigned\.zip\s*$/m, ''),
  )
  assert.ok(binaryMissing.failures.includes('windows_binary_not_retained'))

  const mislabeled = verifyShopNativeCiContract(
    workflow.replace('supermega-shop-windows-unsigned-${{ github.sha }}', 'supermega-shop-windows-release-${{ github.sha }}'),
  )
  assert.ok(mislabeled.failures.includes('windows_artifact_not_explicitly_unsigned'))
})

test('no-codesign iOS output cannot be retained as an installable artifact', () => {
  const withUpload = workflow.replace(
    '\n  windows:',
    '\n      - uses: actions/upload-artifact@synthetic\n        with:\n          path: mobile/shop_pos/build/ios\n\n  windows:',
  )
  const result = verifyShopNativeCiContract(withUpload)
  assert.ok(result.failures.includes('unsigned_ios_build_must_not_be_retained_as_installable'))
})

test('native artifact retention policy is exact and storage bounded', () => {
  const swapped = workflow
    .replace(
      /(name: supermega-shop-android-production-debug-\$\{\{ github\.sha \}\}[\s\S]*?retention-days:) 3/,
      '$1 1',
    )
    .replace(
      /(name: synthetic-qa-promotion-ineligible-\$\{\{ github\.sha \}\}-sha-256-android[\s\S]*?retention-days:) 1/,
      '$1 3',
    )
  for (const mutation of [
    workflow.replace('retention-days: 14', 'retention-days: 3'),
    workflow.replace('retention-days: 3', 'retention-days: 2'),
    workflow.replace('retention-days: 1', 'retention-days: 2'),
  ]) {
    const result = verifyShopNativeCiContract(mutation)
    assert.ok(result.failures.includes('native_artifact_retention_policy_invalid'))
  }
  const swappedResult = verifyShopNativeCiContract(swapped)
  assert.ok(swappedResult.failures.includes(
    'native_artifact_retention_binding_invalid:supermega-shop-android-production-debug-${{ github.sha }}',
  ))
  assert.ok(swappedResult.failures.includes(
    'native_artifact_retention_binding_invalid:synthetic-qa-promotion-ineligible-${{ github.sha }}-sha-256-android',
  ))
  assert.ok(!swappedResult.failures.includes('native_artifact_retention_policy_invalid'))
})

test('Android release packaging stays fail-closed and unretained', () => {
  const missingGate = verifyShopNativeCiContract(
    workflow.replace('name: Reject unsigned Android release packaging', 'name: Build Android release APK'),
  )
  assert.ok(missingGate.failures.includes('android_release_negative_gate_missing'))

  const noCleanup = verifyShopNativeCiContract(
    workflow.replace("trap 'result=$?; cleanup_release_outputs || result=1; trap - EXIT; exit \"$result\"' EXIT", 'true'),
  )
  assert.ok(noCleanup.failures.includes('android_release_artifact_cleanup_not_always_run'))

  const inheritedCredential = verifyShopNativeCiContract(
    workflow.replace('unset ORG_GRADLE_PROJECT_SHOP_ANDROID_KEY_ALIAS', 'true'),
  )
  assert.ok(inheritedCredential.failures.includes('android_release_ci_may_inherit_signing_credentials:SHOP_ANDROID_KEY_ALIAS'))

  const retainedRelease = verifyShopNativeCiContract(
    workflow.replace(
      'name: Retain Android debug APK for device QA',
      'uses: actions/upload-artifact@synthetic\n        with:\n          path: |\n            mobile/shop_pos/build/app/outputs/flutter-apk/app-release.apk\n\n      - name: Retain Android debug APK for device QA',
    ),
  )
  assert.ok(retainedRelease.failures.includes('unauthorized_android_release_artifact_retained'))
})

test('Android jobs use exact dependency-only Gradle caches before locked resolution', () => {
  assert.deepEqual(verifyShopNativeCiContract(workflow, gradleWrapper, actualTestPaths).failures, [])
  const mutations = [
    workflow.replace('actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9', 'actions/cache@v6'),
    workflow.replace('            ~/.gradle/caches/modules-2/files-2.1', '            ~/.gradle/caches'),
    workflow.replace("          key: shop-gradle-${{ runner.os }}-${{ runner.arch }}-${{ hashFiles(", "          key: shop-gradle-${{ runner.os }}-${{ hashFiles("),
    workflow.replace(/      - name: Cache Gradle dependencies[\s\S]*?\n\n(?=      - name: Resolve locked dependencies)/, ''),
  ]
  for (const mutation of mutations) {
    const failures = verifyShopNativeCiContract(mutation, gradleWrapper, actualTestPaths).failures
    assert.ok(failures.includes('android_gradle_dependency_cache_invalid') || failures.includes('android_qa_gradle_dependency_cache_invalid'))
  }
})

test('three-template formatting and new shard admission fail closed', () => {
  assert.deepEqual(verifyShopNativeCiContract(workflow, gradleWrapper, actualTestPaths).failures, [])
  const missingFormat = verifyShopNativeCiContract(
    workflow.replace('            lib/shop_service_cash_store.dart', '            lib/shop_service_cash_store_omitted.dart'),
    gradleWrapper,
    actualTestPaths,
  )
  assert.ok(missingFormat.failures.includes('three_template_format_gate_missing:lib/shop_service_cash_store.dart'))

  const mutatingFormat = verifyShopNativeCiContract(
    workflow.replace('      - name: Check three-template Dart formatting\n        run: |\n          dart format --output=none --set-exit-if-changed',
      '      - name: Check three-template Dart formatting\n        run: |\n          dart format'),
    gradleWrapper,
    actualTestPaths,
  )
  assert.ok(mutatingFormat.failures.includes('three_template_format_gate_not_fail_closed'))

  const missingServiceShard = verifyShopNativeCiContract(
    workflow.replace('              test/shop_service_cash_store_test.dart', '              test/shop_service_cash_store_omitted_test.dart'),
    gradleWrapper,
    actualTestPaths,
  )
  assert.ok(missingServiceShard.failures.includes('native_test_shard_assignment_missing:test/shop_service_cash_store_test.dart'))
})
