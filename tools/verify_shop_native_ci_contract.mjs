import { readFile, readdir } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'

const WORKFLOW_PATH = '.github/workflows/shop-native-ci.yml'
const GRADLE_WRAPPER_PATH = 'mobile/shop_pos/android/gradle/wrapper/gradle-wrapper.properties'
const FLUTTER_VERSION = '3.47.8'
const GRADLE_DISTRIBUTION = 'gradle-9.3.1-bin.zip'
const GRADLE_DISTRIBUTION_SHA256 = 'b266d5ff6b90eada6dc3b20cb090e3731302e553a27c5d3e4df1f0d76beaff06'
const PUBLIC_GALLERY_CAPTURE_PATHS = Object.freeze([
  'mobile/shop_pos/test/goldens/shop_checkout_1200_en.png',
  'mobile/shop_pos/test/goldens/shop_checkout_1200_my.png',
  'mobile/shop_pos/test/goldens/shop_checkout_390_en.png',
  'mobile/shop_pos/test/goldens/shop_checkout_390_my.png',
  'mobile/shop_pos/test/goldens/shop_checkout_820_en.png',
  'mobile/shop_pos/test/goldens/shop_checkout_820_my.png',
  'mobile/shop_pos/test/goldens/shop_sell_390_en.png',
  'mobile/shop_pos/test/goldens/shop_sell_390_my.png',
  'mobile/shop_pos/test/goldens/shop_sell_820_en.png',
  'mobile/shop_pos/test/goldens/shop_sell_820_my.png',
  'mobile/shop_pos/test/goldens/shop_stock_1200_en.png',
  'mobile/shop_pos/test/goldens/shop_stock_390_en.png',
  'mobile/shop_pos/test/goldens/shop_stock_390_my.png',
  'mobile/shop_pos/test/goldens/shop_stock_820_en.png',
  'mobile/shop_pos/test/goldens/shop_stock_820_my.png',
  'mobile/shop_pos/test/goldens/shop_today_1200_en.png',
  'mobile/shop_pos/test/goldens/shop_today_390_en.png',
  'mobile/shop_pos/test/goldens/shop_today_390_my.png',
  'mobile/shop_pos/test/goldens/shop_today_820_en.png',
  'mobile/shop_pos/test/goldens/shop_today_820_my.png',
])
const QA_DART_FORMAT_PATHS = Object.freeze([
  'lib/camera_barcode_scanner.dart',
  'lib/connected_orders_screen.dart',
  'lib/connected_orders_service.dart',
  'lib/main.dart',
  'lib/menu_import_screen.dart',
  'lib/menu_import_service.dart',
  'lib/printer_services.dart',
  'lib/printer_setup_screen.dart',
  'lib/recent_sales_screen.dart',
  'lib/shop_backup.dart',
  'lib/shop_backup_export_screen.dart',
  'lib/shop_build_identity.g.dart',
  'lib/shop_cafe_kitchen_entitlement.dart',
  'lib/shop_cafe_order_contract.dart',
  'lib/shop_cafe_order_screen.dart',
  'lib/shop_cafe_order_store.dart',
  'lib/shop_cash_movement_dialog.dart',
  'lib/shop_cash_shift_screen.dart',
  'lib/shop_catalog_search.dart',
  'lib/shop_connected_onboarding.dart',
  'lib/shop_connected_platform_security.dart',
  'lib/shop_connected_runtime.dart',
  'lib/shop_connected_site_contracts.dart',
  'lib/shop_connected_site_reconciliation.dart',
  'lib/shop_connected_site_replica_store.dart',
  'lib/shop_copy.dart',
  'lib/shop_correction_authorization_service.dart',
  'lib/shop_correction_consumption.dart',
  'lib/shop_correction_receipt.dart',
  'lib/shop_database.dart',
  'lib/shop_offline_staff_lease.dart',
  'lib/shop_qa_evidence_store.dart',
  'lib/shop_runtime_profile.dart',
  'lib/shop_runtime_scope.dart',
  'lib/shop_sale_correction_dialog.dart',
  'lib/shop_site_coordinator.dart',
  'lib/shop_staff_authorization.dart',
  'lib/shop_startup.dart',
  'lib/shop_today_screen.dart',
  'lib/stock_screen.dart',
  'test/cart_panel_constrained_height_test.dart',
  'test/shop_add_product_test.dart',
  'test/shop_backup_test.dart',
  'test/shop_bluetooth_connector_privacy_test.dart',
  'test/shop_cafe_kitchen_entitlement_test.dart',
  'test/shop_cafe_order_contract_test.dart',
  'test/shop_cafe_order_screen_test.dart',
  'test/shop_cafe_order_store_test.dart',
  'test/shop_cafe_table_kitchen_test.dart',
  'test/shop_cash_movement_authorized_flow_test.dart',
  'test/shop_cash_movement_test.dart',
  'test/shop_catalog_search_test.dart',
  'test/shop_connected_application_boundary_test.dart',
  'test/shop_connected_coordinator_host_test.dart',
  'test/shop_connected_onboarding_test.dart',
  'test/shop_connected_platform_security_test.dart',
  'test/shop_connected_runtime_test.dart',
  'test/shop_connected_site_contracts_test.dart',
  'test/shop_connected_site_persistence_test.dart',
  'test/shop_connected_site_reconciliation_test.dart',
  'test/shop_connected_site_replica_store_test.dart',
  'test/shop_core_internal_acceptance_test.dart',
  'test/shop_correction_authorization_service_test.dart',
  'test/shop_foundation_test.dart',
  'test/shop_mmk_input_test.dart',
  'test/shop_offline_staff_lease_test.dart',
  'test/shop_pending_cash_checkout_test.dart',
  'test/shop_process_interrupt_worker_test.dart',
  'test/shop_qa_evidence_store_test.dart',
  'test/shop_responsiveness_test.dart',
  'test/shop_runtime_profile_test.dart',
  'test/shop_runtime_scope_test.dart',
  'test/shop_startup_cleanup_test.dart',
  'test/shop_site_coordinator_test.dart',
  'test/shop_sqlite_full_recovery_test.dart',
  'test/shop_staff_authorization_test.dart',
  'test/visual_capture_test.dart',
  'test/widget_checkout_test.dart',
  'test/widget_checkout_second_test.dart',
  'test/widget_shell_test.dart',
  'test/widget_test_support.dart',
])
const THREE_TEMPLATE_DART_FORMAT_PATHS = Object.freeze([
  'lib/shop_cafe_local_preparation_schema.dart',
  'lib/shop_service_agenda.dart',
  'lib/shop_service_booking_contract.dart',
  'lib/shop_service_booking_editor.dart',
  'lib/shop_service_booking_schema.dart',
  'lib/shop_service_booking_snapshot.dart',
  'lib/shop_service_booking_store.dart',
  'lib/shop_service_cash_schema.dart',
  'lib/shop_service_cash_store.dart',
  'lib/shop_service_catalog.dart',
  'lib/shop_service_catalog_screen.dart',
  'lib/shop_service_starter.dart',
  'lib/shop_service_workspace.dart',
  'test/shop_cafe_cash_dialog_accessibility_test.dart',
  'test/shop_cafe_local_preparation_legacy_upgrade_test.dart',
  'test/shop_cafe_local_preparation_migration_test.dart',
  'test/shop_cafe_local_preparation_schema_test.dart',
  'test/shop_cafe_local_preparation_store_test.dart',
  'test/shop_cafe_normal_entry_test.dart',
  'test/shop_cafe_operator_combined_test.dart',
  'test/shop_cafe_paid_preparation_test.dart',
  'test/shop_cross_template_restore_test.dart',
  'test/shop_first_sale_process_restart_test.dart',
  'test/shop_service_agenda_query_test.dart',
  'test/shop_service_agenda_test.dart',
  'test/shop_service_booking_contract_test.dart',
  'test/shop_service_booking_editor_test.dart',
  'test/shop_service_booking_snapshot_test.dart',
  'test/shop_service_booking_store_test.dart',
  'test/shop_service_cash_store_test.dart',
  'test/shop_service_cash_widget_test.dart',
  'test/shop_service_catalog_test.dart',
  'test/shop_service_checkin_recovery_test.dart',
  'test/shop_service_reschedule_test.dart',
  'test/shop_service_starter_test.dart',
  'test/shop_service_starter_widget_test.dart',
  'test/shop_service_today_entry_test.dart',
  'test/shop_service_workspace_review_test.dart',
  'test/shop_service_workspace_test.dart',
  'test/shop_short_tablet_cart_visibility_test.dart',
])
const CONNECTED_SUCCESSOR_DART_FORMAT_PATHS = Object.freeze([
  'lib/shop_connected_cloud_feed_current_gate.dart',
  'lib/shop_connected_cloud_feed_http.dart',
  'lib/shop_connected_cloud_feed_production_trust.dart',
  'lib/shop_connected_cloud_feed_proof.dart',
  'lib/shop_connected_cloud_feed_read_request.dart',
  'lib/shop_connected_cloud_feed_schema.dart',
  'lib/shop_connected_composition.dart',
  'lib/shop_connected_coordinator_health.dart',
  'lib/shop_connected_site_client_composition.dart',
  'lib/shop_connected_site_cloud_feed_contract.dart',
  'lib/shop_connected_site_device_signer.dart',
  'lib/shop_connected_trusted_time_authority.dart',
  'lib/shop_connected_trusted_time_client_schema.dart',
  'lib/shop_connected_trusted_time_client_store.dart',
  'lib/shop_connected_trusted_time_composition.dart',
  'lib/shop_connected_trusted_time_contract.dart',
  'lib/shop_connected_trusted_time_exchange.dart',
  'lib/shop_connected_trusted_time_head.dart',
  'lib/shop_connected_trusted_time_issuer_store.dart',
  'lib/shop_connected_trusted_time_platform_clock.dart',
  'lib/shop_connected_trusted_time_store.dart',
  'lib/shop_connected_trusted_time_stream.dart',
  'lib/shop_connected_trusted_time_stream_acceptance.dart',
  'lib/shop_connected_trusted_time_verifier.dart',
  'test/historical_shop_fixture_support.dart',
  'test/shop_connected_cloud_feed_current_gate_test.dart',
  'test/shop_connected_cloud_feed_http_test.dart',
  'test/shop_connected_cloud_feed_production_trust_test.dart',
  'test/shop_connected_cloud_feed_proof_test.dart',
  'test/shop_connected_cloud_feed_read_request_test.dart',
  'test/shop_connected_cloud_feed_schema_test.dart',
  'test/shop_connected_composition_test.dart',
  'test/shop_connected_coordinator_health_test.dart',
  'test/shop_connected_site_client_composition_test.dart',
  'test/shop_connected_site_cloud_feed_contract_test.dart',
  'test/shop_connected_site_device_signer_test.dart',
  'test/shop_connected_trusted_time_authority_test.dart',
  'test/shop_connected_trusted_time_client_store_test.dart',
  'test/shop_connected_trusted_time_composition_test.dart',
  'test/shop_connected_trusted_time_contract_test.dart',
  'test/shop_connected_trusted_time_head_test.dart',
  'test/shop_connected_trusted_time_issuer_store_test.dart',
  'test/shop_connected_trusted_time_platform_clock_test.dart',
  'test/shop_connected_trusted_time_store_test.dart',
  'test/shop_connected_trusted_time_stream_acceptance_test.dart',
  'test/shop_connected_trusted_time_stream_test.dart',
  'test/shop_connected_trusted_time_verifier_test.dart',
])

function requireToken(source, token, failure, failures) {
  if (!source.includes(token)) failures.push(failure)
}

function requireOrder(source, before, after, failure, failures) {
  const beforeIndex = source.indexOf(before)
  const afterIndex = source.indexOf(after)
  if (beforeIndex < 0 || afterIndex < 0 || beforeIndex >= afterIndex) failures.push(failure)
}

function requirePattern(source, pattern, failure, failures) {
  if (!pattern.test(source)) failures.push(failure)
}

function workflowJob(source, name) {
  const marker = `\n  ${name}:`
  const start = source.indexOf(marker)
  if (start < 0) return ''
  const remainder = source.slice(start + marker.length)
  const next = remainder.search(/\n  [a-z][a-z0-9-]*:/)
  return next < 0 ? remainder : remainder.slice(0, next)
}

function requireAndroidBackupStep(job, name, command, before, after, failure, failures) {
  const marker = `\n      - name: ${name}\n`
  const occurrences = job.split(marker).length - 1
  const start = job.indexOf(marker)
  const next = start < 0 ? -1 : job.indexOf('\n      - name:', start + marker.length)
  const block = start < 0 ? '' : job.slice(start, next < 0 ? undefined : next)
  const expected = `${marker}        working-directory: \${{ github.workspace }}\n        run: ${command}\n`
  if (occurrences !== 1 || block.trimEnd() !== expected.trimEnd()) {
    failures.push(failure)
    return
  }
  const beforeIndex = job.indexOf(`\n      - name: ${before}\n`)
  const afterIndex = job.indexOf(`\n      - name: ${after}\n`)
  if (beforeIndex < 0 || afterIndex < 0 || beforeIndex >= start || start >= afterIndex) {
    failures.push(`${failure}_order`)
  }
}

function literalBlockValues(source, key) {
  const lines = source.split(/\r?\n/)
  const matches = []
  for (let index = 0; index < lines.length; index += 1) {
    const match = lines[index].match(new RegExp(`^(\\s*)${key}:\\s*\\|\\s*$`))
    if (!match) continue
    const indent = match[1].length
    const values = []
    for (let cursor = index + 1; cursor < lines.length; cursor += 1) {
      const line = lines[cursor]
      if (!line.trim()) continue
      const valueIndent = line.match(/^\s*/)[0].length
      if (valueIndent <= indent) break
      values.push(line.trim())
    }
    matches.push(values)
  }
  return matches
}

function declaredTestInventory(source) {
  const match = source.match(
    /cat > \/tmp\/shop-test-files\.expected <<'EOF'\n([\s\S]*?)\n\s+EOF/,
  )
  if (!match) return []
  return match[1]
    .split(/\r?\n/)
    .map(line => line.trim())
    .filter(line => /^test\/.+_test\.dart$/.test(line))
}

function isolatedShardTestCounts(source) {
  const match = source.match(
    /- name: Run isolated Flutter test shards[\s\S]*?(?=\n      - name:)/,
  )
  if (!match) return new Map()
  const counts = new Map()
  for (const testPath of match[0].match(/test\/[A-Za-z0-9_]+_test\.dart/g) ?? []) {
    counts.set(testPath, (counts.get(testPath) ?? 0) + 1)
  }
  return counts
}

function checkoutSteps(source) {
  const lines = source.split(/\r?\n/)
  const steps = []
  for (let index = 0; index < lines.length; index += 1) {
    if (!lines[index].includes('uses: actions/checkout@')) continue
    const block = [lines[index]]
    for (let next = index + 1; next < lines.length; next += 1) {
      if (/^\s*-\s+name:/.test(lines[next])) break
      block.push(lines[next])
    }
    steps.push(block.join('\n'))
  }
  return steps
}

function namedJob(source, name) {
  const jobs = [...source.matchAll(/^  ([a-z0-9-]+):\s*$/gm)]
  const matches = jobs.filter(match => match[1] === name)
  if (matches.length !== 1) return null
  const start = matches[0].index
  const next = jobs.find(match => match.index > start)
  const end = next?.index ?? source.length
  return { start, end, text: source.slice(start, end) }
}

function namedStep(job, name) {
  const marker = `      - name: ${name}\n`
  const start = job.indexOf(marker)
  if (start < 0 || job.indexOf(marker, start + marker.length) >= 0) return null
  const next = job.indexOf('\n      - name:', start + marker.length)
  return job.slice(start, next < 0 ? job.length : next)
}

function requireGradleDependencyCache(source, jobName, failure, failures) {
  const job = namedJob(source, jobName)
  const step = job === null ? null : namedStep(job.text, 'Cache Gradle dependencies')
  const expected = [
    '      - name: Cache Gradle dependencies',
    '        uses: actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9 # v6.1.0',
    '        with:',
    '          path: |',
    '            ~/.gradle/caches/modules-2/files-2.1',
    "          key: shop-gradle-${{ runner.os }}-${{ runner.arch }}-${{ hashFiles('mobile/shop_pos/android/**/*.gradle.kts', 'mobile/shop_pos/android/gradle.properties', 'mobile/shop_pos/android/gradle/wrapper/gradle-wrapper.properties') }}",
    '',
  ].join('\n')
  const resolveMarker = '      - name: Resolve locked dependencies\n'
  if (job === null || step !== expected || job.text.indexOf(expected) < 0 || job.text.indexOf(resolveMarker) < 0 || job.text.indexOf(expected) >= job.text.indexOf(resolveMarker)) failures.push(failure)
}

function requireNativeDiagnosticPaths(source, failures) {
  const expectedHeader = [
    'name: Shop native POS checks',
    '',
    'on:',
    '  pull_request:',
    '    paths:',
    '      - "mobile/shop_pos/**"',
    '      - ".github/workflows/shop-native-ci.yml"',
    '      - "tools/classify_shop_android_build_output.mjs"',
    '      - "tools/classify_shop_android_build_output.test.mjs"',
    '      - "tools/verify_shop_native_ci_contract.mjs"',
    '      - "tools/verify_shop_native_ci_contract.test.mjs"',
    '      - "tools/verify_shop_android_local_pilot_apk.py"',
    '      - "tools/verify_shop_android_local_pilot_apk_test.py"',
    '  workflow_dispatch:',
    '',
    'permissions:',
  ].join('\n')
  if (!source.startsWith(expectedHeader)) {
    failures.push('native_diagnostic_path_filter_missing')
  }
}

function requireAndroidReleaseDiagnosticStep(source, failures) {
  const job = workflowJob(source, 'android')
  const checkName = 'Verify Android release failure classifier'
  const gateName = 'Reject unsigned Android release packaging'
  const check = namedStep(job, checkName)
  const gate = namedStep(job, gateName)
  const expectedCheck = [
    `      - name: ${checkName}`,
    '        working-directory: ${{ github.workspace }}',
    '        run: node --test tools/classify_shop_android_build_output.test.mjs',
  ].join('\n')
  const invocation = 'printf \'%s\' "$release_output" | node "$GITHUB_WORKSPACE/tools/classify_shop_android_build_output.mjs"'
  const diagnostic = [
    '          if [ "$release_marker" = absent ]; then',
    `            ${invocation}`,
    '          fi',
  ].join('\n')
  const aggregateInvocation = 'printf \'%s\' "$aggregate_output" | node "$GITHUB_WORKSPACE/tools/classify_shop_android_build_output.mjs"'
  const aggregateDiagnostic = [
    '          if [ "$aggregate_marker" = absent ]; then',
    `            ${aggregateInvocation}`,
    '          fi',
  ].join('\n')
  const checkPosition = job.indexOf(`      - name: ${checkName}\n`)
  const gatePosition = job.indexOf(`      - name: ${gateName}\n`)
  const statusPosition = gate?.indexOf('unsigned_release_flutter_status=%s marker=%s release_apk=%s') ?? -1
  const diagnosticPosition = gate?.indexOf(diagnostic) ?? -1
  const refusalPosition = gate?.indexOf('test "$release_status" -ne 0') ?? -1
  const aggregateStatusPosition = gate?.indexOf('unsigned_release_gradle_status=%s marker=%s release_apk=%s') ?? -1
  const aggregateDiagnosticPosition = gate?.indexOf(aggregateDiagnostic) ?? -1
  const aggregateRefusalPosition = gate?.indexOf('test "$aggregate_status" -ne 0') ?? -1
  if (check?.trimEnd() !== expectedCheck
    || !gate?.startsWith(`      - name: ${gateName}\n        run: |\n`)
    || !gate.includes(diagnostic)
    || gate.split(invocation).length - 1 !== 1
    || !gate.includes(aggregateDiagnostic)
    || gate.split(aggregateInvocation).length - 1 !== 1
    || checkPosition < 0 || gatePosition <= checkPosition
    || statusPosition < 0 || diagnosticPosition < statusPosition
    || refusalPosition < 0 || diagnosticPosition > refusalPosition
    || aggregateStatusPosition <= refusalPosition
    || aggregateDiagnosticPosition < aggregateStatusPosition
    || aggregateRefusalPosition < aggregateDiagnosticPosition
    || /^        (?:if|continue-on-error):/m.test(gate)) {
    failures.push('android_release_diagnostic_invocation_missing')
  }
}

function verifiedReadbackJob(source, failures) {
  const job = namedJob(source, 'android-qa-original-zip-readback')
  const producer = namedJob(source, 'android-qa')
  if (!job || !producer) {
    failures.push('android_qa_readback_job_missing_or_duplicate')
    return null
  }
  const header = job.text.slice(0, job.text.indexOf('    steps:\n') + '    steps:\n'.length)
  const expectedHeader = `  android-qa-original-zip-readback:
    name: Read back original Android QA ZIP (integrity only)
    needs: android-qa
    if: >-
      github.event_name == 'pull_request' &&
      github.event.pull_request.number == 752 &&
      github.event.pull_request.head.repo.full_name == github.repository &&
      github.event.pull_request.head.ref == 'codex/postgres17-provenance-integration-20261031'
    runs-on: ubuntu-24.04
    timeout-minutes: 10
    permissions:
      contents: read
    steps:
`
  if (header !== expectedHeader) failures.push('android_qa_readback_job_unrestricted')
  const expectedCheckout = `      - name: Check out exact merge source
        uses: actions/checkout@d23441a48e516b6c34aea4fa41551a30e30af803 # v6
        with:
          ref: \${{ github.sha }}
          persist-credentials: false`
  const checkout = namedStep(job.text, 'Check out exact merge source')
  const checkouts = checkoutSteps(job.text)
  if (checkout?.trimEnd() !== expectedCheckout || checkouts.length !== 1
    || !checkoutDisablesCredentialPersistence(checkouts[0])) {
    failures.push('android_qa_readback_checkout_invalid')
  }
  const producerBinding = `    outputs:
      qa_artifact_id: \${{ steps.qa_upload.outputs.artifact-id }}
      qa_artifact_digest: \${{ steps.qa_upload.outputs.artifact-digest }}`
  const expectedPreflight = `      - name: Require same-run upload identity before download
        env:
          QA_ARTIFACT_ID: \${{ needs.android-qa.outputs.qa_artifact_id }}
          QA_ARTIFACT_DIGEST: \${{ needs.android-qa.outputs.qa_artifact_digest }}
        run: |
          [[ "$QA_ARTIFACT_ID" =~ ^[1-9][0-9]*$ ]]
          [[ "$QA_ARTIFACT_DIGEST" =~ ^[0-9a-f]{64}$ ]]`
  const expectedDownload = `      - name: Download original same-run ZIP bytes
        uses: actions/download-artifact@9000827ccba6bdab643e8b6fd33ac0654aef8333 # v8.0.2
        with:
          artifact-ids: \${{ needs.android-qa.outputs.qa_artifact_id }}
          skip-decompress: true
          digest-mismatch: error
          path: \${{ runner.temp }}/shop-qa-original-zip-readback`
  const expectedVerify = `      - name: Verify ZIP, six members and source identity
        env:
          QA_DOWNLOAD_DIR: \${{ runner.temp }}/shop-qa-original-zip-readback
          QA_ARTIFACT_ID: \${{ needs.android-qa.outputs.qa_artifact_id }}
          QA_ARTIFACT_DIGEST: \${{ needs.android-qa.outputs.qa_artifact_digest }}
          QA_RUN_ID: \${{ github.run_id }}
          QA_MERGE_SHA: \${{ github.sha }}
        run: |
          test "$(git rev-parse HEAD)" = "$QA_MERGE_SHA"
          QA_SOURCE_TREE="$(git rev-parse 'HEAD^{tree}')" \\
          QA_NATIVE_TREE="$(git rev-parse 'HEAD:mobile/shop_pos')" \\
            node tools/verify_shop_android_qa_same_run_readback.mjs`
  const preflight = namedStep(job.text, 'Require same-run upload identity before download')
  const download = namedStep(job.text, 'Download original same-run ZIP bytes')
  const verify = namedStep(job.text, 'Verify ZIP, six members and source identity')
  const expectedJob = `${expectedHeader}${[
    expectedCheckout, expectedPreflight, expectedDownload, expectedVerify,
  ].join('\n\n')}`
  const upload = namedStep(producer.text, 'Upload promotion-ineligible Android QA artifact')
  if (!producer.text.includes(producerBinding)
    || !upload?.startsWith('      - name: Upload promotion-ineligible Android QA artifact\n        id: qa_upload\n        uses: actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9 # v7.0.2\n')
    || preflight?.trimEnd() !== expectedPreflight
    || download?.trimEnd() !== expectedDownload
    || verify?.trimEnd() !== expectedVerify
    || job.text.trimEnd() !== expectedJob) {
    failures.push('android_qa_readback_artifact_binding_invalid')
  }
  return failures.some(failure => failure.startsWith('android_qa_readback_')) ? null : job
}

function checkoutDisablesCredentialPersistence(step) {
  const lines = step.split(/\r?\n/)
  const useIndent = lines[0].match(/^\s*/)?.[0].length ?? -1
  const withLines = lines
    .map((line, index) => ({ line, index }))
    .filter(({ line }) => line.trim() === 'with:' && (line.match(/^\s*/)?.[0].length ?? -1) === useIndent)
  const persistenceLines = lines
    .map((line, index) => ({ line, index }))
    .filter(({ line }) => /^\s*persist-credentials\s*:/.test(line))
  if (withLines.length !== 1 || persistenceLines.length !== 1) return false

  const withIndex = withLines[0].index
  const nextSiblingIndex = lines.findIndex((line, index) => (
    index > withIndex
      && line.trim() !== ''
      && (line.match(/^\s*/)?.[0].length ?? -1) <= useIndent
  ))
  const withEnd = nextSiblingIndex < 0 ? lines.length : nextSiblingIndex
  const persistence = persistenceLines[0]
  return persistence.index > withIndex
    && persistence.index < withEnd
    && (persistence.line.match(/^\s*/)?.[0].length ?? -1) === useIndent + 2
    && persistence.line.trim() === 'persist-credentials: false'
}

export function verifyShopNativeCiContract(source, gradleWrapperSource = '', actualTestPaths = null) {
  source = source.replaceAll('\r\n', '\n')
  const failures = []

  requireNativeDiagnosticPaths(source, failures)
  requireGradleDependencyCache(source, 'android', 'android_gradle_dependency_cache_invalid', failures)
  requireGradleDependencyCache(source, 'android-qa', 'android_qa_gradle_dependency_cache_invalid', failures)
  requireAndroidReleaseDiagnosticStep(source, failures)

  requireAndroidBackupStep(
    workflowJob(source, 'android'),
    'Verify compiled Android production backup policy',
    'python3 tools/verify_shop_android_apk_backup.py --profile production --apk mobile/shop_pos/build/app/outputs/flutter-apk/app-production-debug.apk',
    'Build Android debug APK',
    'Record Android debug APK checksum',
    'android_production_compiled_backup_policy_not_verified',
    failures,
  )
  requireAndroidBackupStep(
    workflowJob(source, 'android-qa'),
    'Verify compiled Android QA backup policy',
    'python3 tools/verify_shop_android_apk_backup.py --profile qa --apk app-qa-debug.apk',
    'Inspect Android QA identity',
    'Verify Android QA debug signature',
    'android_qa_compiled_backup_policy_not_verified',
    failures,
  )

  const flutterVersionPins = source.match(new RegExp(`flutter-version: '${FLUTTER_VERSION.replaceAll('.', '\\.')}'`, 'g')) ?? []
  if (flutterVersionPins.length !== 6) failures.push('flutter_sdk_not_exactly_pinned_for_all_native_jobs')
  if (/^\s*channel:\s*stable\s*$/m.test(source)) failures.push('flutter_sdk_uses_mutable_stable_channel')
  const readbackJob = verifiedReadbackJob(source, failures)
  const checkoutBlocks = checkoutSteps(source)
  const legacyCheckoutBlocks = checkoutSteps(readbackJob
    ? source.slice(0, readbackJob.start) + source.slice(readbackJob.end)
    : source)
  if (legacyCheckoutBlocks.length !== 6) failures.push('native_checkout_step_count_not_exactly_six')
  if (checkoutBlocks.some(block => !checkoutDisablesCredentialPersistence(block))) {
    failures.push('native_checkout_credentials_persisted_or_unspecified')
  }
  const formatLine = source.split(/\r?\n/).filter(line => line.trim().startsWith('dart format ')).join(' ')
  const diffLine = source.split(/\r?\n/).filter(line => line.trim().startsWith('git diff --exit-code -- ')).join(' ')
  for (const path of QA_DART_FORMAT_PATHS) {
    const formatCount = formatLine.split(/\s+/).filter(token => token === path).length
    const diffCount = diffLine.split(/\s+/).filter(token => token === path).length
    if (formatCount === 0 || diffCount === 0) {
      failures.push(`qa_dart_format_gate_missing:${path}`)
    } else if (formatCount !== 1 || diffCount !== 1) {
      failures.push(`qa_dart_format_gate_duplicate:${path}`)
    }
  }
  const templateFormatMatch = source.match(
    /- name: Check three-template Dart formatting[\s\S]*?(?=\n      - name:)/,
  )
  const templateFormatBlock = templateFormatMatch?.[0] ?? ''
  requireToken(
    templateFormatBlock,
    'dart format --output=none --set-exit-if-changed',
    'three_template_format_gate_not_fail_closed',
    failures,
  )
  for (const path of THREE_TEMPLATE_DART_FORMAT_PATHS) {
    const count = templateFormatBlock.split(/\s+/).filter(token => token.replace(/\\$/, '') === path).length
    if (count === 0) failures.push(`three_template_format_gate_missing:${path}`)
    else if (count !== 1) failures.push(`three_template_format_gate_duplicate:${path}`)
  }
  requireOrder(source, 'name: Resolve locked dependencies', 'name: Check three-template Dart formatting', 'three_template_format_before_dependencies', failures)
  requireOrder(source, 'name: Check three-template Dart formatting', 'name: Run isolated Flutter test shards', 'three_template_format_after_shards', failures)
  const successorFormatMatch = source.match(
    /- name: Check connected successor formatting[\s\S]*?(?=\n      - name:)/,
  )
  const successorFormatBlock = successorFormatMatch?.[0] ?? ''
  requireToken(
    successorFormatBlock,
    'dart format --output=none --set-exit-if-changed',
    'connected_successor_format_gate_not_fail_closed',
    failures,
  )
  for (const path of CONNECTED_SUCCESSOR_DART_FORMAT_PATHS) {
    const count = successorFormatBlock.split(/\s+/).filter(token => token.replace(/\\$/, '') === path).length
    if (count === 0) {
      failures.push(`connected_successor_format_gate_missing:${path}`)
    } else if (count !== 1) {
      failures.push(`connected_successor_format_gate_duplicate:${path}`)
    }
  }
  requireToken(
    source,
    'name: Verify pinned native toolchain contract',
    'native_toolchain_contract_not_run_in_ci',
    failures,
  )
  requireToken(
    source,
    'npm run shop:native:ci-contract:verify',
    'native_toolchain_contract_command_missing',
    failures,
  )
  requireOrder(
    source,
    'name: Verify Flutter test shard inventory',
    'name: Run isolated Flutter test shards',
    'native_test_inventory_not_verified_before_shards',
    failures,
  )
  requireOrder(
    source,
    'name: Verify Flutter test shard inventory',
    'name: Build and inspect isolated Android Local Pilot',
    'native_local_pilot_not_after_test_inventory',
    failures,
  )
  requireOrder(
    source,
    'name: Build and inspect isolated Android Local Pilot',
    'name: Run isolated Flutter test shards',
    'native_local_pilot_not_before_flutter_shards',
    failures,
  )
  requireToken(
    source,
    "find test -maxdepth 1 -type f -name '*_test.dart'",
    'native_test_inventory_discovery_missing',
    failures,
  )
  requireToken(
    source,
    'diff -u /tmp/shop-test-files.expected /tmp/shop-test-files.actual',
    'native_test_inventory_equality_gate_missing',
    failures,
  )
  if (actualTestPaths !== null) {
    const declared = declaredTestInventory(source)
    const actual = [...actualTestPaths].sort()
    if (JSON.stringify(declared) !== JSON.stringify(actual)) {
      failures.push('native_test_inventory_does_not_match_filesystem')
    }
    const shardCounts = isolatedShardTestCounts(source)
    const externallyExercised = new Set([
      'test/shop_process_interrupt_worker_test.dart',
      'test/shop_connected_cloud_feed_interrupt_worker_test.dart',
    ])
    for (const testPath of actual) {
      const count = shardCounts.get(testPath) ?? 0
      if (externallyExercised.has(testPath)) {
        if (count !== 0) failures.push(`native_test_shard_assignment_duplicate:${testPath}`)
      } else if (count === 0) {
        failures.push(`native_test_shard_assignment_missing:${testPath}`)
      } else if (count !== 1) {
        failures.push(`native_test_shard_assignment_duplicate:${testPath}`)
      }
    }
  }
  requireToken(
    source,
    'timeout-minutes: 120',
    'native_android_job_timeout_not_120_minutes',
    failures,
  )
  requireToken(
    source,
    'SHOP_FLUTTER_TEST_SHARD_BUDGET_SECONDS: "600"',
    'native_test_shard_budget_not_bounded_to_600_seconds',
    failures,
  )
  requireToken(
    source,
    'SHOP_FLUTTER_TEST_TOTAL_BUDGET_SECONDS: "5400"',
    'native_test_total_budget_not_bounded_to_5400_seconds',
    failures,
  )
  requireToken(
    source,
    'overall_started_at="$(date +%s)"',
    'native_test_total_budget_start_missing',
    failures,
  )
  const budgetFunction = [
    '          calculate_shard_budget() {',
    '            local elapsed remaining shard_limit="${1:-$SHOP_FLUTTER_TEST_SHARD_BUDGET_SECONDS}"',
    '            elapsed="$(( $(date +%s) - overall_started_at ))"',
    '            remaining="$(( SHOP_FLUTTER_TEST_TOTAL_BUDGET_SECONDS - elapsed ))"',
    '            if [ "$remaining" -le 0 ]; then',
    '              echo "shop_flutter_test_total_budget_exhausted" >&2',
    '              return 124',
    '            fi',
    '            if [ "$remaining" -lt "$shard_limit" ]; then',
    '              printf \'%s\\n\' "$remaining"',
    '            else',
    '              printf \'%s\\n\' "$shard_limit"',
    '            fi',
    '          }',
  ].join('\n')
  const budgetStart = source.indexOf('          calculate_shard_budget() {')
  const budgetEnd = source.indexOf('          behavior_core_budget=', budgetStart)
  if (budgetStart < 0 || budgetEnd <= budgetStart
    || source.slice(budgetStart, budgetEnd).trimEnd() !== budgetFunction
    || source.split('calculate_shard_budget() {').length !== 2) {
    failures.push('native_test_remaining_total_budget_guard_missing')
  }
  requireToken(
    source,
    'behavior_core_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-behavior-core.XXXXXX")"',
    'native_behavior_core_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'behavior_foundation_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-behavior-foundation.XXXXXX")"',
    'native_behavior_foundation_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'behavior_shell_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-behavior-shell.XXXXXX")"',
    'native_behavior_shell_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'behavior_checkout_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-behavior-checkout.XXXXXX")"',
    'native_behavior_checkout_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'behavior_checkout_second_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-behavior-checkout-second.XXXXXX")"',
    'native_behavior_checkout_second_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'persistence_backup_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-persistence-backup.XXXXXX")"',
    'native_persistence_backup_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'persistence_a_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-persistence-a.XXXXXX")"',
    'native_persistence_a_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'TMPDIR="$persistence_backup_tmp" timeout --signal=TERM --kill-after=10s "${persistence_backup_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m',
    'native_persistence_backup_shard_not_bounded_or_sequential',
    failures,
  )
  requireToken(
    source,
    'persistence_b_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-persistence-b.XXXXXX")"',
    'native_persistence_b_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'persistence_c_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-persistence-c.XXXXXX")"',
    'native_persistence_c_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'visual_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-visual.XXXXXX")"',
    'native_visual_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'connected_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-connected.XXXXXX")"',
    'native_connected_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'connected_b_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-connected-b.XXXXXX")"',
    'native_connected_b_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'connected_successor_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-connected-successor.XXXXXX")"',
    'native_connected_successor_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'trusted_time_tmp="$(mktemp -d "${RUNNER_TEMP}/shop-trusted-time.XXXXXX")"',
    'native_trusted_time_shard_temp_isolation_missing',
    failures,
  )
  requireToken(
    source,
    'TMPDIR="$behavior_core_tmp" timeout --signal=TERM --kill-after=10s "${behavior_core_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m',
    'native_behavior_core_shard_not_bounded_or_sequential',
    failures,
  )
  requireToken(
    source,
    'TMPDIR="$behavior_foundation_tmp" timeout --signal=TERM --kill-after=10s "${behavior_foundation_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m',
    'native_behavior_foundation_shard_not_bounded_or_sequential',
    failures,
  )
  requireToken(
    source,
    'TMPDIR="$behavior_shell_tmp" timeout --signal=TERM --kill-after=10s "${behavior_shell_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m',
    'native_behavior_shell_shard_not_bounded_or_sequential',
    failures,
  )
  requireToken(
    source,
    'TMPDIR="$behavior_checkout_tmp" timeout --signal=TERM --kill-after=10s "${behavior_checkout_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m',
    'native_behavior_checkout_shard_not_bounded_or_sequential',
    failures,
  )
  requireToken(
    source,
    'TMPDIR="$behavior_checkout_second_tmp" timeout --signal=TERM --kill-after=10s "${behavior_checkout_second_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m',
    'native_behavior_checkout_second_shard_not_bounded_or_sequential',
    failures,
  )
  requireToken(
    source,
    'TMPDIR="$persistence_a_tmp" timeout --signal=TERM --kill-after=10s "${persistence_a_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m',
    'native_persistence_a_shard_not_bounded_or_sequential',
    failures,
  )
  requireToken(
    source,
    'TMPDIR="$persistence_b_tmp" timeout --signal=TERM --kill-after=10s "${persistence_b_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m',
    'native_persistence_b_shard_not_bounded_or_sequential',
    failures,
  )
  requireToken(
    source,
    'TMPDIR="$persistence_c_tmp" timeout --signal=TERM --kill-after=10s "${persistence_c_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m',
    'native_persistence_c_shard_not_bounded_or_sequential',
    failures,
  )
  requireToken(
    source,
    'TMPDIR="$visual_tmp" timeout --signal=TERM --kill-after=10s "${visual_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m',
    'native_visual_shard_not_bounded_or_sequential',
    failures,
  )
  requireToken(
    source,
    'TMPDIR="$connected_tmp" timeout --signal=TERM --kill-after=10s "${connected_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m',
    'native_connected_shard_not_bounded_or_sequential',
    failures,
  )
  requireToken(
    source,
    'TMPDIR="$connected_b_tmp" timeout --signal=TERM --kill-after=10s "${connected_b_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m',
    'native_connected_b_shard_not_bounded_or_sequential',
    failures,
  )
  requireToken(
    source,
    'rm -rf -- "$behavior_core_tmp" "$behavior_foundation_tmp" "$behavior_shell_tmp" "$behavior_checkout_tmp" "$behavior_checkout_second_tmp" "$persistence_backup_tmp" "$persistence_a_tmp" "$persistence_b_tmp" "$persistence_c_tmp" "$visual_tmp" "$connected_tmp" "$connected_b_tmp" "$connected_successor_tmp" "$trusted_time_tmp"',
    'native_test_shard_cleanup_incomplete',
    failures,
  )
  const isolatedShardStart = source.indexOf('name: Run isolated Flutter test shards')
  const isolatedShardEnd = source.indexOf('name: Run real Flutter process-interruption scenarios')
  const isolatedShardBlock = isolatedShardStart >= 0 && isolatedShardEnd > isolatedShardStart
    ? source.slice(isolatedShardStart, isolatedShardEnd)
    : ''
  if (/[ \t]&[ \t]*$/m.test(isolatedShardBlock) || /_pid="\$!"/.test(isolatedShardBlock)) {
    failures.push('native_test_shards_not_strictly_serial')
  }
  const shards = ['behavior_core', 'behavior_foundation', 'behavior_shell', 'behavior_checkout', 'behavior_checkout_second', 'persistence_backup', 'persistence_a', 'persistence_b', 'persistence_c', 'visual', 'connected', 'connected_b', 'connected_successor', 'trusted_time']
  const expectedBudgetAssignments = shards.map(shard => (
    `${shard}_budget="$(calculate_shard_budget${['behavior_shell', 'behavior_checkout', 'persistence_backup'].includes(shard) ? ' 900' : ''})" || exit "$?"`
  ))
  const observedBudgetAssignments = isolatedShardBlock.split(/\r?\n/)
    .map(line => line.trim())
    .filter(line => /^[a-z_]+_budget=/.test(line))
  if (JSON.stringify(observedBudgetAssignments) !== JSON.stringify(expectedBudgetAssignments)) {
    failures.push('native_test_shard_budget_assignments_invalid')
  }
  const shardPaths = (start, end) => {
    const startIndex = isolatedShardBlock.indexOf(start)
    const endIndex = isolatedShardBlock.indexOf(end)
    if (startIndex < 0 || endIndex <= startIndex) return []
    return isolatedShardBlock
      .slice(startIndex, endIndex)
      .split(/\r?\n/)
      .map(line => line.trim().replace(/ \\$/, ''))
      .filter(line => /^test\/.+_test\.dart$/.test(line))
  }
  const expectedBehaviorCorePaths = [
    'test/connected_orders_test.dart',
    'test/shop_add_product_test.dart',
    'test/shop_bluetooth_connector_privacy_test.dart',
    'test/shop_cafe_order_screen_test.dart',
    'test/shop_catalog_search_test.dart',
    'test/shop_correction_authorization_service_test.dart',
    'test/shop_operational_export_saver_test.dart',
    'test/shop_operational_export_test.dart',
    'test/shop_operational_export_widget_test.dart',
    'test/shop_responsiveness_test.dart',
    'test/shop_runtime_profile_test.dart',
    'test/shop_runtime_scope_test.dart',
    'test/shop_startup_cleanup_test.dart',
    'test/shop_stock_activity_test.dart',
  ]
  const expectedBehaviorShellPaths = ['test/widget_shell_test.dart']
  const expectedBehaviorCheckoutPaths = [
    'test/cart_panel_constrained_height_test.dart',
    'test/widget_checkout_test.dart',
    'test/shop_cafe_cash_dialog_accessibility_test.dart',
    'test/shop_short_tablet_cart_visibility_test.dart',
  ]
  const expectedBehaviorCheckoutSecondPaths = [
    'test/widget_checkout_second_test.dart',
    'test/shop_cafe_normal_entry_test.dart',
    'test/shop_cafe_operator_combined_test.dart',
    'test/shop_service_cash_widget_test.dart',
    'test/shop_service_booking_editor_test.dart',
  ]
  const expectedPersistenceBackupPaths = [
    'test/shop_backup_test.dart',
    'test/shop_cross_template_restore_test.dart',
    'test/shop_first_sale_process_restart_test.dart',
  ]
  const expectedPersistenceBPaths = [
    'test/shop_correction_consumption_test.dart',
    'test/shop_member_identity_test.dart',
    'test/shop_mmk_input_test.dart',
    'test/shop_operational_export_database_test.dart',
    'test/shop_pending_cash_checkout_test.dart',
    'test/shop_cafe_local_preparation_legacy_upgrade_test.dart',
    'test/shop_cafe_paid_preparation_test.dart',
    'test/shop_service_booking_contract_test.dart',
    'test/shop_service_booking_snapshot_test.dart',
  ]
  const expectedPersistenceCPaths = [
    'test/shop_qa_evidence_store_test.dart',
    'test/shop_qa_metrics_evidence_test.dart',
    'test/shop_sqlite_full_recovery_test.dart',
    'test/shop_staff_authorization_test.dart',
    'test/shop_service_agenda_query_test.dart',
    'test/shop_service_agenda_test.dart',
    'test/shop_service_booking_store_test.dart',
    'test/shop_service_cash_store_test.dart',
    'test/shop_service_checkin_recovery_test.dart',
    'test/shop_service_reschedule_test.dart',
  ]
  const expectedVisualPaths = [
    'test/visual_capture_test.dart',
    'test/shop_service_starter_widget_test.dart',
    'test/shop_service_today_entry_test.dart',
    'test/shop_service_workspace_review_test.dart',
    'test/shop_service_workspace_test.dart',
  ]
  const expectedConnectedPaths = [
    'test/shop_connected_application_boundary_test.dart',
    'test/shop_connected_coordinator_host_test.dart',
    'test/shop_connected_onboarding_test.dart',
    'test/shop_connected_platform_security_test.dart',
    'test/shop_connected_reservation_session_test.dart',
    'test/shop_connected_runtime_test.dart',
    'test/shop_connected_site_attempt_store_test.dart',
    'test/shop_connected_site_authority_store_test.dart',
    'test/shop_connected_site_client_test.dart',
    'test/shop_connected_site_contracts_test.dart',
    'test/shop_connected_site_database_adapter_test.dart',
  ]
  const expectedConnectedBPaths = [
    'test/shop_connected_site_enrollment_store_test.dart',
    'test/shop_connected_site_persistence_test.dart',
    'test/shop_connected_site_reconciliation_test.dart',
    'test/shop_connected_site_reconciliation_store_test.dart',
    'test/shop_connected_site_replica_store_test.dart',
    'test/shop_connected_stock_reservation_test.dart',
    'test/shop_offline_staff_lease_test.dart',
    'test/shop_site_coordinator_test.dart',
  ]
  const expectedConnectedSuccessorPaths = [
    'test/shop_connected_cloud_feed_current_gate_test.dart',
    'test/shop_connected_cloud_feed_http_test.dart',
    'test/shop_connected_cloud_feed_production_trust_test.dart',
    'test/shop_connected_cloud_feed_proof_test.dart',
    'test/shop_connected_cloud_feed_read_request_test.dart',
    'test/shop_connected_cloud_feed_schema_test.dart',
    'test/shop_connected_composition_test.dart',
    'test/shop_connected_coordinator_health_test.dart',
    'test/shop_connected_site_client_composition_test.dart',
    'test/shop_connected_site_cloud_feed_contract_test.dart',
    'test/shop_connected_site_device_signer_test.dart',
  ]
  const expectedTrustedTimePaths = [
    'test/shop_connected_trusted_time_authority_test.dart',
    'test/shop_connected_trusted_time_client_store_test.dart',
    'test/shop_connected_trusted_time_composition_test.dart',
    'test/shop_connected_trusted_time_contract_test.dart',
    'test/shop_connected_trusted_time_head_test.dart',
    'test/shop_connected_trusted_time_issuer_store_test.dart',
    'test/shop_connected_trusted_time_platform_clock_test.dart',
    'test/shop_connected_trusted_time_store_test.dart',
    'test/shop_connected_trusted_time_stream_acceptance_test.dart',
    'test/shop_connected_trusted_time_stream_test.dart',
    'test/shop_connected_trusted_time_verifier_test.dart',
  ]
  if (JSON.stringify(shardPaths(
    'behavior_core_started_at="$(date +%s)"',
    'behavior_foundation_started_at="$(date +%s)"',
  )) !== JSON.stringify(expectedBehaviorCorePaths)) {
    failures.push('native_behavior_core_shard_inventory_or_order_wrong')
  }
  if (JSON.stringify(shardPaths(
    'behavior_foundation_started_at="$(date +%s)"',
    'behavior_shell_started_at="$(date +%s)"',
  )) !== JSON.stringify([
    'test/shop_today_cash_shift_test.dart',
    'test/shop_foundation_test.dart',
    'test/shop_service_starter_test.dart',
    'test/shop_service_catalog_test.dart',
  ])) {
    failures.push('native_behavior_foundation_shard_inventory_or_order_wrong')
  }
  if (JSON.stringify(shardPaths(
    'behavior_shell_started_at="$(date +%s)"',
    'behavior_checkout_started_at="$(date +%s)"',
  )) !== JSON.stringify(expectedBehaviorShellPaths)) {
    failures.push('native_behavior_shell_shard_inventory_or_order_wrong')
  }
  if (JSON.stringify(shardPaths(
    'behavior_checkout_started_at="$(date +%s)"',
    'behavior_checkout_second_started_at="$(date +%s)"',
  )) !== JSON.stringify(expectedBehaviorCheckoutPaths)) {
    failures.push('native_behavior_checkout_shard_inventory_or_order_wrong')
  }
  if (JSON.stringify(shardPaths(
    'behavior_checkout_second_started_at="$(date +%s)"',
    'persistence_backup_started_at="$(date +%s)"',
  )) !== JSON.stringify(expectedBehaviorCheckoutSecondPaths)) {
    failures.push('native_behavior_checkout_second_shard_inventory_or_order_wrong')
  }
  if (JSON.stringify(shardPaths(
    'persistence_backup_started_at="$(date +%s)"',
    'persistence_a_started_at="$(date +%s)"',
  )) !== JSON.stringify(expectedPersistenceBackupPaths)) {
    failures.push('native_persistence_backup_shard_inventory_or_order_wrong')
  }
  if (JSON.stringify(shardPaths(
    'persistence_b_started_at="$(date +%s)"',
    'persistence_c_started_at="$(date +%s)"',
  )) !== JSON.stringify(expectedPersistenceBPaths)) {
    failures.push('native_persistence_b_shard_inventory_or_order_wrong')
  }
  if (JSON.stringify(shardPaths(
    'persistence_c_started_at="$(date +%s)"',
    'visual_started_at="$(date +%s)"',
  )) !== JSON.stringify(expectedPersistenceCPaths)) {
    failures.push('native_persistence_c_shard_inventory_or_order_wrong')
  }
  if (JSON.stringify(shardPaths(
    'visual_started_at="$(date +%s)"',
    'connected_started_at="$(date +%s)"',
  )) !== JSON.stringify(expectedVisualPaths)) {
    failures.push('native_visual_shard_inventory_or_order_wrong')
  }
  if (JSON.stringify(shardPaths(
    'connected_started_at="$(date +%s)"',
    'connected_b_started_at="$(date +%s)"',
  )) !== JSON.stringify(expectedConnectedPaths)) {
    failures.push('native_connected_shard_inventory_or_order_wrong')
  }
  if (JSON.stringify(shardPaths(
    'connected_b_started_at="$(date +%s)"',
    'connected_successor_started_at="$(date +%s)"',
  )) !== JSON.stringify(expectedConnectedBPaths)) {
    failures.push('native_connected_b_shard_inventory_or_order_wrong')
  }
  if (JSON.stringify(shardPaths(
    'connected_successor_started_at="$(date +%s)"',
    'trusted_time_started_at="$(date +%s)"',
  )) !== JSON.stringify(expectedConnectedSuccessorPaths)) {
    failures.push('native_connected_successor_shard_inventory_or_order_wrong')
  }
  if (JSON.stringify(shardPaths(
    'trusted_time_started_at="$(date +%s)"',
    'overall_elapsed="$(( $(date +%s) - overall_started_at ))"',
  )) !== JSON.stringify(expectedTrustedTimePaths)) {
    failures.push('native_trusted_time_shard_inventory_or_order_wrong')
  }
  for (const shard of shards) {
    const command = `TMPDIR="$${shard}_tmp" timeout --signal=TERM --kill-after=10s "\${${shard}_budget}s" flutter test --no-pub --concurrency=1 --reporter expanded --timeout 2m`
    requireToken(
      source,
      expectedBudgetAssignments[shards.indexOf(shard)],
      `native_${shard}_remaining_total_budget_not_applied`,
      failures,
    )
    requireToken(
      source,
      `${shard}_started_at="$(date +%s)"`,
      `native_${shard}_shard_start_missing`,
      failures,
    )
    requireToken(
      source,
      `${shard}_status="$?"`,
      `native_${shard}_shard_status_capture_missing`,
      failures,
    )
    requireToken(
      source,
      `if [ "$${shard}_status" -eq 124 ]; then`,
      `native_${shard}_timeout_status_not_classified`,
      failures,
    )
    requireToken(
      source,
      `if [ "$${shard}_status" -ne 0 ]; then`,
      `native_${shard}_nonzero_status_not_classified`,
      failures,
    )
    requireToken(
      source,
      `shop_flutter_test_${shard}_failed_status:$${shard}_status`,
      `native_${shard}_nonzero_status_diagnostic_missing`,
      failures,
    )
    requireToken(
      source,
      `test "$${shard}_status" -eq 0`,
      `native_${shard}_shard_status_not_fail_closed`,
      failures,
    )
    requireToken(
      source,
      `${shard}_elapsed="$(( $(date +%s) - ${shard}_started_at ))"`,
      `native_${shard}_shard_elapsed_capture_missing`,
      failures,
    )
    requireToken(
      source,
      `if [ "$${shard}_elapsed" -ge "$${shard}_budget" ]; then`,
      `native_${shard}_shard_elapsed_guard_missing`,
      failures,
    )
    requireToken(
      source,
      `shop_flutter_test_${shard}_budget_exhausted`,
      `native_${shard}_shard_budget_exhaustion_not_fail_closed`,
      failures,
    )
    requireOrder(
      source,
      `${shard}_started_at="$(date +%s)"`,
      command,
      `native_${shard}_shard_command_not_after_start`,
      failures,
    )
    requireOrder(
      source,
      command,
      `${shard}_status="$?"`,
      `native_${shard}_shard_status_captured_before_execution`,
      failures,
    )
    requireOrder(
      source,
      `${shard}_status="$?"`,
      `if [ "$${shard}_status" -eq 124 ]; then`,
      `native_${shard}_timeout_status_checked_before_capture`,
      failures,
    )
    requireOrder(
      source,
      `if [ "$${shard}_status" -eq 124 ]; then`,
      `if [ "$${shard}_status" -ne 0 ]; then`,
      `native_${shard}_nonzero_status_checked_before_timeout_status`,
      failures,
    )
    requireOrder(
      source,
      `if [ "$${shard}_status" -ne 0 ]; then`,
      `${shard}_elapsed="$(( $(date +%s) - ${shard}_started_at ))"`,
      `native_${shard}_elapsed_checked_before_nonzero_status`,
      failures,
    )
    requireOrder(
      source,
      `${shard}_status="$?"`,
      `test "$${shard}_status" -eq 0`,
      `native_${shard}_shard_status_checked_before_capture`,
      failures,
    )
  }
  requireToken(
    source,
    'overall_elapsed="$(( $(date +%s) - overall_started_at ))"',
    'native_test_total_budget_elapsed_capture_missing',
    failures,
  )
  requireToken(
    source,
    'if [ "$overall_elapsed" -ge "$SHOP_FLUTTER_TEST_TOTAL_BUDGET_SECONDS" ]; then',
    'native_test_total_budget_elapsed_guard_missing',
    failures,
  )
  requireToken(
    source,
    'shop_flutter_test_total_budget_exhausted',
    'native_test_total_budget_exhaustion_not_fail_closed',
    failures,
  )
  for (let index = 0; index < shards.length - 1; index += 1) {
    requireOrder(
      source,
      `test "$${shards[index]}_status" -eq 0`,
      `${shards[index + 1]}_started_at="$(date +%s)"`,
      `native_${shards[index + 1]}_shard_started_before_${shards[index]}_passed`,
      failures,
    )
  }
  requireOrder(
    source,
    'test "$trusted_time_status" -eq 0',
    'overall_elapsed="$(( $(date +%s) - overall_started_at ))"',
    'native_test_total_budget_checked_before_all_shards_verified',
    failures,
  )
  requireOrder(
    source,
    'name: Run isolated Flutter test shards',
    'name: Run real Flutter process-interruption scenarios',
    'native_process_interruption_harness_not_run_after_persistence_tests',
    failures,
  )
  requireOrder(
    source,
    'name: Run real Flutter process-interruption scenarios',
    'name: Generate Android production identity',
    'android_production_identity_generated_before_default_profile_tests',
    failures,
  )
  requireToken(
    source,
    'FLUTTER_BIN="$flutter_bin" timeout --signal=TERM --kill-after=10s 300s python3 scripts/test_shop_process_interruption.py',
    'native_process_interruption_harness_not_bounded_or_missing',
    failures,
  )
  requireOrder(
    source,
    'name: Run real Flutter process-interruption scenarios',
    'name: Run authenticated cloud-feed process-interruption scenarios',
    'native_cloud_feed_interruption_not_after_persistence_tests',
    failures,
  )
  requireOrder(
    source,
    'name: Run authenticated cloud-feed process-interruption scenarios',
    'name: Generate Android production identity',
    'native_cloud_feed_interruption_not_before_build',
    failures,
  )
  requireToken(
    source,
    'FLUTTER_BIN="$flutter_bin" timeout --signal=TERM --kill-after=10s 360s python3 scripts/test_cloud_feed_process_interruption.py',
    'native_cloud_feed_interruption_harness_not_bounded_or_missing',
    failures,
  )
  requireToken(
    source,
    'flutter_bin="$(readlink -f "$(command -v flutter)")"',
    'native_process_interruption_flutter_not_pinned_to_ci_toolchain',
    failures,
  )
  requireOrder(
    source,
    'name: Generate Android production identity',
    'name: Reject unsigned Android release packaging',
    'android_production_identity_not_generated_before_packaging',
    failures,
  )
  const shardStart = source.indexOf('name: Run isolated Flutter test shards')
  const shardEnd = source.indexOf('name: Generate Android production identity')
  const testShardLines = shardStart >= 0 && shardEnd > shardStart
    ? source.slice(shardStart, shardEnd).split(/\r?\n/).map(line => line.trim())
    : []
  for (const testPath of declaredTestInventory(source).filter(
    path => path !== 'test/shop_process_interrupt_worker_test.dart'
      && path !== 'test/shop_connected_cloud_feed_interrupt_worker_test.dart',
  )) {
    const count = testShardLines.filter(
      line => line === testPath || line === `${testPath} \\`,
    ).length
    if (count === 0) {
      failures.push(`native_test_shard_missing:${testPath}`)
    } else if (count !== 1) {
      failures.push(`native_test_shard_duplicate:${testPath}`)
    }
  }

  requireToken(
    source,
    'SHOP_VISUAL_CAPTURE: "1"',
    'native_visual_capture_opt_in_missing',
    failures,
  )
  const visualCaptureBlock = source.match(
    /- name: Capture synthetic Flutter screens with bundled fonts[\s\S]*?(?=\n      - name:)/,
  )?.[0] || ''
  requireToken(
    visualCaptureBlock,
    'visual_capture_start budget_seconds=420 per_test_timeout_seconds=60',
    'native_visual_capture_test_not_separately_bounded',
    failures,
  )
  requireToken(
    visualCaptureBlock,
    'timeout --signal=TERM --kill-after=10s 420s flutter test test/visual_capture_test.dart --update-goldens --reporter expanded --timeout 60s',
    'native_visual_capture_test_not_separately_bounded',
    failures,
  )
  requireToken(
    visualCaptureBlock,
    'visual_capture_status=$?',
    'native_visual_capture_status_not_captured',
    failures,
  )
  requireToken(
    visualCaptureBlock,
    'visual_capture_complete status=$visual_capture_status elapsed_seconds=$visual_capture_elapsed',
    'native_visual_capture_diagnostics_missing',
    failures,
  )
  requireToken(
    visualCaptureBlock,
    'if [ "$visual_capture_status" -ne 0 ]; then',
    'native_visual_capture_failure_not_propagated',
    failures,
  )
  requireToken(
    visualCaptureBlock,
    'exit "$visual_capture_status"',
    'native_visual_capture_failure_not_propagated',
    failures,
  )
  const galleryUploadBlock = source.match(
    /- name: Retain Flutter-rendered screens for design review[\s\S]*?retention-days: 14/,
  )?.[0] || ''
  const galleryPathBlocks = literalBlockValues(galleryUploadBlock, 'path')
  const galleryPathKeys = galleryUploadBlock.match(/^\s*path\s*:/gm) || []
  const missingBehaviorKeys = galleryUploadBlock.match(/^\s*if-no-files-found\s*:[^\r\n]*$/gm) || []
  const missingBehaviorValue = missingBehaviorKeys[0]
    ?.replace(/^\s*if-no-files-found\s*:\s*/, '')
    .replace(/\s+#.*$/, '')
    .trim()
  const galleryUploadPaths = galleryPathBlocks[0] || []
  if (galleryPathKeys.length !== 1
    || galleryPathBlocks.length !== 1
    || missingBehaviorKeys.length !== 1
    || missingBehaviorValue !== 'error'
    || galleryUploadPaths.length !== PUBLIC_GALLERY_CAPTURE_PATHS.length
    || galleryUploadPaths.some((path, index) => path !== PUBLIC_GALLERY_CAPTURE_PATHS[index])) {
    failures.push('native_public_gallery_artifact_contract_drift')
  }

  requireToken(
    gradleWrapperSource,
    `distributionUrl=https\\://services.gradle.org/distributions/${GRADLE_DISTRIBUTION}`,
    'gradle_distribution_not_pinned_to_expected_bin_archive',
    failures,
  )
  requireToken(
    gradleWrapperSource,
    `distributionSha256Sum=${GRADLE_DISTRIBUTION_SHA256}`,
    'gradle_distribution_sha256_missing_or_wrong',
    failures,
  )

  for (const [token, failure] of [
    ['name: supermega-shop-android-production-debug-${{ github.sha }}', 'android_artifact_not_explicitly_debug'],
    ['sha256sum app-production-debug.apk > app-production-debug.apk.sha256', 'android_inner_checksum_not_recorded'],
    ['sha256sum --check app-production-debug.apk.sha256', 'android_inner_checksum_not_verified'],
    ['mobile/shop_pos/build/app/outputs/flutter-apk/app-production-debug.apk.sha256', 'android_checksum_not_retained'],
    ['name: Reject unsigned Android release packaging', 'android_release_negative_gate_missing'],
    ["grep -F 'shop_android_release_signing_unavailable'", 'android_release_failure_marker_not_verified'],
    ["./gradlew assembleProductionRelease --console=plain", 'android_aggregate_release_gate_not_tested'],
    ["find build/app/outputs/flutter-apk -maxdepth 1 -name 'app-production-release*.apk'", 'android_release_artifact_absence_not_verified'],
    ["trap 'result=$?; cleanup_release_outputs || result=1; trap - EXIT; exit \"$result\"' EXIT", 'android_release_artifact_cleanup_not_always_run'],
    ['name: supermega-shop-windows-unsigned-${{ github.sha }}', 'windows_artifact_not_explicitly_unsigned'],
    ["Get-FileHash -Algorithm SHA256 -LiteralPath $packagePath", 'windows_inner_checksum_not_recorded'],
    ["if ($recordedChecksum -cne $expectedChecksum)", 'windows_inner_checksum_not_verified'],
    ['supermega-shop-windows-unsigned.zip.sha256', 'windows_checksum_not_retained'],
    ['& .\\windows_overlay\\apply.ps1', 'windows_connected_security_overlay_missing'],
    ['Build iOS app without signing', 'ios_no_codesign_boundary_missing'],
    ['flutter build ios --debug --no-codesign --no-pub', 'ios_no_codesign_command_missing'],
    ['name: synthetic-qa-promotion-ineligible-${{ github.sha }}-sha-256-android', 'android_qa_artifact_not_bound_to_source_or_promotion_state'],
    ['name: synthetic-qa-promotion-ineligible-${{ github.sha }}-sha-256-ios', 'ios_qa_artifact_not_bound_to_source_or_promotion_state'],
    ['name: synthetic-qa-promotion-ineligible-${{ github.sha }}-sha-256-windows', 'windows_qa_artifact_not_bound_to_source_or_promotion_state'],
    ['android_sdk_root="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"', 'android_qa_postbuild_analyzer_not_pinned_to_sdk'],
    ['test "$(readlink -f "$ANDROID_SDK_ROOT")" = "$(readlink -f "$ANDROID_HOME")"', 'android_qa_postbuild_analyzer_not_pinned_to_sdk'],
    ['android_sdk_root="$(readlink -f "$android_sdk_root")"', 'android_qa_postbuild_analyzer_not_pinned_to_sdk'],
    ['analyzer="$android_sdk_root/cmdline-tools/latest/bin/apkanalyzer"', 'android_qa_postbuild_analyzer_not_pinned_to_sdk'],
    ['test -x "$analyzer"', 'android_qa_postbuild_analyzer_not_pinned_to_sdk'],
    ["manifest application-id app-qa-debug.apk)\" = 'dev.supermega.supermega_shop.qa'", 'android_qa_postbuild_identity_not_inspected'],
    ['xml.etree.ElementTree', 'android_qa_postbuild_label_not_structurally_inspected'],
    ['findall("application")', 'android_qa_postbuild_label_not_structurally_inspected'],
    ['apps[0].get(android + "label")', 'android_qa_postbuild_label_not_structurally_inspected'],
    ['raise SystemExit("shop_android_qa_identity_or_capability_mismatch")', 'android_qa_postbuild_label_not_structurally_inspected'],
    ['dev.supermega.shop.qa.capabilityContract', 'android_qa_postbuild_capability_not_structurally_inspected'],
    ['supermega.shop.android-qa-capabilities.v1', 'android_qa_postbuild_capability_not_structurally_inspected'],
    ['dev.supermega.shop.qa.evidenceContract', 'android_qa_postbuild_capability_not_structurally_inspected'],
    ['supermega.shop.synthetic-qa-evidence.v1', 'android_qa_postbuild_capability_not_structurally_inspected'],
    ['dev.supermega.shop.qa.scopedEncryptedRestore', 'android_qa_postbuild_capability_not_structurally_inspected'],
    ['dev.supermega.shop.qa.scopedSyntheticExport', 'android_qa_postbuild_capability_not_structurally_inspected'],
    ['dev.supermega.shop.qa.generalExternalFileAccess', 'android_qa_postbuild_capability_not_structurally_inspected'],
    ['app-qa-debug.apk.identity.json', 'android_qa_canonical_identity_receipt_missing'],
    ['app-qa-debug.apk.signing.json', 'android_qa_canonical_signing_receipt_missing'],
    ['flutter --version --machine > app-qa-debug.apk.toolchain.json', 'android_qa_observed_toolchain_missing'],
    ['apksigner" verify --verbose --print-certs app-qa-debug.apk', 'android_qa_signature_not_verified'],
    ['node tools/write_shop_qa_artifact_manifest.mjs --platform android --artifact app-qa-debug.apk --checksum app-qa-debug.apk.sha256 --toolchain app-qa-debug.apk.toolchain.json --signing app-qa-debug.apk.signing.json --identity app-qa-debug.apk.identity.json --output app-qa-debug.apk.manifest', 'android_qa_canonical_manifest_missing'],
    ['git diff --exit-code', 'android_qa_clean_source_precheck_missing'],
    ['test "$(git rev-parse HEAD)" = "${{ github.sha }}"', 'android_qa_source_head_recheck_missing'],
    ['sha256sum --check "${RUNNER_TEMP}/shop-build-identity.sha256"', 'android_qa_generated_identity_recheck_missing'],
    ['"buildIdentitySha256": os.environ["BUILD_IDENTITY_SHA256"]', 'android_qa_generated_identity_not_bound'],
    ["test -z \"$changed_paths\" || test \"$changed_paths\" = 'mobile/shop_pos/lib/shop_build_identity.g.dart'", 'android_qa_source_drift_recheck_missing'],
    ['test "$untracked_before_manifest" = "$expected_before_manifest"', 'android_qa_untracked_source_drift_recheck_missing'],
    ['test "$untracked_after_manifest" = "$expected_after_manifest"', 'android_qa_untracked_source_drift_recheck_missing'],
    ['re.fullmatch(r"lib/([^/]+)/[^/]+\\.so", line)', 'android_qa_abi_inventory_not_root_anchored'],
    ['apksigner_jar="$android_sdk_root/build-tools/$build_tools_version/lib/apksigner.jar"', 'android_qa_apksigner_jar_not_bound'],
    ['"apksignerJarSha256": os.environ["APKSIGNER_JAR_SHA256"]', 'android_qa_apksigner_jar_not_bound'],
    ["Print :CFBundleIdentifier' \"$info\")\" = 'dev.supermega.supermegaShop.qa'", 'ios_qa_postbuild_identity_not_inspected'],
    ['build/ios/iphoneos/Runner.app "${{ github.workspace }}/Runner.app.zip"', 'ios_qa_runner_bundle_not_staged'],
    ["info='build/ios/iphoneos/Runner.app/Info.plist'", 'ios_qa_runner_bundle_not_inspected'],
    ['codesign -dv --verbose=4', 'ios_qa_signature_not_inspected'],
    ['code object is not signed at all', 'ios_qa_unsigned_result_not_verified'],
    ['flutter --version --machine > Runner.app.zip.toolchain.json', 'ios_qa_observed_toolchain_missing'],
    ['node tools/write_shop_qa_artifact_manifest.mjs --platform ios --artifact Runner.app.zip --checksum Runner.app.zip.sha256 --toolchain Runner.app.zip.toolchain.json --signing Runner.app.zip.signing.json --output Runner.app.zip.manifest', 'ios_qa_canonical_manifest_missing'],
    ["$identity.ProductName -cne 'Shop QA'", 'windows_qa_postbuild_identity_not_inspected'],
    ["Compress-Archive -Path $releaseDirectory -DestinationPath $packagePath", 'windows_qa_full_runtime_not_packaged'],
    ['"$digest  $artifact" | Set-Content -LiteralPath $checksumPath -Encoding ascii -NoNewline', 'windows_qa_canonical_checksum_not_recorded'],
    ["if ($recorded -cne $expected)", 'windows_qa_canonical_checksum_not_verified'],
    ['Get-AuthenticodeSignature -LiteralPath $executable', 'windows_qa_signature_not_inspected'],
    ["$signature.Status -cne 'NotSigned'", 'windows_qa_unsigned_result_not_verified'],
    ['flutter --version --machine | Set-Content -LiteralPath \'supermega-shop-windows-qa.zip.toolchain.json\' -Encoding utf8NoBOM', 'windows_qa_observed_toolchain_missing'],
    ['node tools/write_shop_qa_artifact_manifest.mjs --platform windows --artifact supermega-shop-windows-qa.zip --checksum supermega-shop-windows-qa.zip.sha256 --toolchain supermega-shop-windows-qa.zip.toolchain.json --signing supermega-shop-windows-qa.zip.signing.json --output supermega-shop-windows-qa.zip.manifest', 'windows_qa_canonical_manifest_missing'],
  ]) requireToken(source, token, failure, failures)

  if (source.split('& .\\windows_overlay\\apply.ps1').length - 1 !== 2) {
    failures.push('windows_connected_security_overlay_missing')
  }

  if (source.includes('command -v apkanalyzer')) {
    failures.push('android_qa_analyzer_path_lookup_forbidden')
  }

  for (const property of [
    'SHOP_ANDROID_KEYSTORE_PATH',
    'SHOP_ANDROID_KEY_ALIAS',
    'SHOP_ANDROID_STORE_PASSWORD',
    'SHOP_ANDROID_KEY_PASSWORD',
  ]) {
    requireToken(
      source,
      `unset ORG_GRADLE_PROJECT_${property}`,
      `android_release_ci_may_inherit_signing_credentials:${property}`,
      failures,
    )
    requireToken(
      source,
      `ORG_GRADLE_PROJECT_${property}: ''`,
      `android_qa_ci_may_inherit_signing_credentials:${property}`,
      failures,
    )
  }

  requirePattern(
    source,
    /^\s+mobile\/shop_pos\/build\/app\/outputs\/flutter-apk\/app-production-debug\.apk\s*$/m,
    'android_binary_not_retained',
    failures,
  )
  requirePattern(
    source,
    /^\s+mobile\/shop_pos\/build\/supermega-shop-windows-unsigned\.zip\s*$/m,
    'windows_binary_not_retained',
    failures,
  )

  requireOrder(
    source,
    'sha256sum --check app-production-debug.apk.sha256',
    'name: Retain Android debug APK for device QA',
    'android_checksum_not_verified_before_retention',
    failures,
  )
  requireOrder(
    source,
    'Set-Content -LiteralPath $checksumPath',
    'name: Retain Windows QA package',
    'windows_checksum_not_recorded_before_retention',
    failures,
  )

  const iosStart = source.indexOf('\n  ios:')
  const windowsStart = source.indexOf('\n  windows:')
  if (iosStart < 0 || windowsStart <= iosStart) {
    failures.push('ios_job_boundary_missing')
  } else if (source.slice(iosStart, windowsStart).includes('actions/upload-artifact')) {
    failures.push('unsigned_ios_build_must_not_be_retained_as_installable')
  }
  if (
    /^\s+mobile\/shop_pos\/build\/app\/outputs\/flutter-apk\/app-release\.apk\s*$/m.test(source)
    || /name:\s*supermega-shop-android-release-/.test(source)
  ) {
    failures.push('unauthorized_android_release_artifact_retained')
  }

  const artifactRetention = [
    ['supermega-shop-flutter-renders-${{ github.sha }}', 14],
    ['supermega-shop-android-production-debug-${{ github.sha }}', 3],
    ['supermega-shop-windows-unsigned-${{ github.sha }}', 3],
    ['synthetic-qa-promotion-ineligible-${{ github.sha }}-sha-256-android', 1],
    ['synthetic-qa-promotion-ineligible-${{ github.sha }}-sha-256-ios', 1],
    ['synthetic-qa-promotion-ineligible-${{ github.sha }}-sha-256-windows', 1],
  ]
  for (const [artifactName, retentionDays] of artifactRetention) {
    const marker = `          name: ${artifactName}\n`
    const start = source.indexOf(marker)
    const next = start < 0 ? -1 : source.indexOf('\n      - name:', start + marker.length)
    const block = start < 0 ? '' : source.slice(start, next < 0 ? source.length : next)
    const retentionLines = block.match(/^\s*retention-days:\s*\d+\s*$/gm) ?? []
    if (source.split(marker).length !== 2
      || retentionLines.length !== 1
      || retentionLines[0].trim() !== `retention-days: ${retentionDays}`) {
      failures.push(`native_artifact_retention_binding_invalid:${artifactName}`)
    }
  }

  const retainedArtifactCount = (source.match(/actions\/upload-artifact@/g) ?? []).length
  const galleryRetentionCount = (source.match(/retention-days:\s*14\b/g) ?? []).length
  const candidateRetentionCount = (source.match(/retention-days:\s*3\b/g) ?? []).length
  const transientQaRetentionCount = (source.match(/retention-days:\s*1\b/g) ?? []).length
  if (
    retainedArtifactCount !== 6 ||
    galleryRetentionCount !== 1 ||
    candidateRetentionCount !== 2 ||
    transientQaRetentionCount !== 3
  ) {
    failures.push('native_artifact_retention_policy_invalid')
  }

  return {
    ok: failures.length === 0,
    contract: 'supermega.shop.native-ci-artifact-identity.v1',
    workflow: WORKFLOW_PATH,
    androidArtifactKind: 'debug',
    androidReleaseArtifactRetained: false,
    windowsArtifactKind: 'unsigned',
    iosArtifactRetained: false,
    innerChecksumsRequired: true,
    minimumRetentionDays: 1,
    testableCandidateRetentionDays: 3,
    galleryRetentionDays: 14,
    flutterVersion: FLUTTER_VERSION,
    gradleDistribution: GRADLE_DISTRIBUTION,
    gradleDistributionSha256: GRADLE_DISTRIBUTION_SHA256,
    failures,
  }
}

async function main() {
  const [source, gradleWrapperSource, testEntries] = await Promise.all([
    readFile(WORKFLOW_PATH, 'utf8'),
    readFile(GRADLE_WRAPPER_PATH, 'utf8'),
    readdir('mobile/shop_pos/test', { withFileTypes: true }),
  ])
  const actualTestPaths = testEntries
    .filter(entry => entry.isFile() && entry.name.endsWith('_test.dart'))
    .map(entry => `test/${entry.name}`)
  const result = verifyShopNativeCiContract(source, gradleWrapperSource, actualTestPaths)
  process.stdout.write(`${JSON.stringify(result, null, 2)}\n`)
  if (!result.ok) process.exitCode = 1
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  await main()
}
