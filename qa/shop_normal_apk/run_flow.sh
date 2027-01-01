#!/usr/bin/env bash
set -euo pipefail
capture_failure_stage() {
  local pid
  pid="$(timeout 5 adb shell pidof dev.supermega.supermega_shop.qa 2>/dev/null | tr -d '\r')" || pid=""
  if [[ "$pid" =~ ^[1-9][0-9]{0,8}$ ]]; then
    if ! timeout 10 adb logcat -d --pid="$pid" -v raw -t 256 flutter:I '*:S' 2>/dev/null |
      timeout 10 python3 exact/startup_stage_parser.py \
        --binding exact/same-run-binding.json --pid "$pid" > exact/failure-stage.json; then
      python3 exact/startup_stage_parser.py --binding exact/same-run-binding.json \
        --pid "$pid" --reason capture_failed < /dev/null > exact/failure-stage.json
    fi
  else
    python3 exact/startup_stage_parser.py --binding exact/same-run-binding.json \
      --pid 0 --reason pid_missing < /dev/null > exact/failure-stage.json
  fi
}
on_exit() {
  local rc=$?
  trap - EXIT
  if ((rc != 0)); then
    set +e
    capture_failure_stage 2>/dev/null
    if ! test -s exact/failure-stage.json; then
      printf '%s\n' '{"status":"INCOMPLETE","reason":"capture_failed","sellWitness":"NOT_VERIFIED","promotionEligible":false}' > exact/failure-stage.json
    fi
  fi
  exit "$rc"
}
trap on_exit EXIT
export MAESTRO_CLI_NO_ANALYTICS=true
export MAESTRO_DISABLE_UPDATE_CHECK=true

test "$(cat "$RUNNER_TEMP/shop-avd-capacity-ok")" = capacity-preflight-v1
test "$(adb devices | awk '$2 == "device" {n++} END {print n+0}')" = 1
test "$(adb shell getprop ro.product.cpu.abi | tr -d '\r')" = x86_64
expected_apk="$(python3 - <<'PY'
import json
import os
from pathlib import Path

record = json.loads(Path('exact/same-run-binding.json').read_text(encoding='utf-8'))
assert record['schema'] == 'supermega.shop_normal_apk_binding.v1'
assert record['status'] == 'PASS'
assert record['sourceSha'] == os.environ['SHOP_SOURCE_SHA']
assert record['runId'] == os.environ['GITHUB_RUN_ID']
assert record['applicationId'] == 'dev.supermega.supermega_shop.qa'
assert record['internalOnly'] is True
assert record['promotionEligible'] is False
assert record['merchantQa'] is False
print(record['apkSha256'])
PY
)"
[[ "$expected_apk" =~ ^[0-9a-f]{64}$ ]]
test "$(sha256sum exact/app-qa-debug.apk | cut -d' ' -f1)" = "$expected_apk"
adb install exact/app-qa-debug.apk
adb shell pm path dev.supermega.supermega_shop.qa | grep -q '^package:'
adb shell svc wifi disable
adb shell svc data disable
shop_route_snapshot() {
  if ! shop_default_route4="$(adb shell ip -4 route show default | tr -d '\r')"; then
    printf 'IPv4 route probe failed\n' >&2
    exit 1
  fi
  if ! shop_default_route6="$(adb shell ip -6 route show default | tr -d '\r')"; then
    printf 'IPv6 route probe failed\n' >&2
    exit 1
  fi
}
for attempt in 1 2 3 4 5 6 7 8 9 10; do
  shop_route_snapshot
  if test -z "$shop_default_route4" && test -z "$shop_default_route6"; then break; fi
  sleep 1
done
shop_route_snapshot
test -z "$shop_default_route4"
test -z "$shop_default_route6"
maestro_url='https://github.com/mobile-dev-inc/Maestro/releases/download/cli-2.13.0/maestro.zip'
maestro_sha256='ccc536679ed35e3a84b7e9e5c364f2371204c291fb331fec8c00e3e496dda5ff'
maestro_zip="$RUNNER_TEMP/maestro.zip"
maestro_fetch_ok=false
for attempt in 1 2 3; do
  rm -f -- "$maestro_zip"
  if curl --fail --location --silent --show-error \
    --proto '=https' --proto-redir '=https' \
    --connect-timeout 20 --max-time 90 \
    "$maestro_url" --output "$maestro_zip"; then
    maestro_fetch_ok=true
    break
  fi
  test "$attempt" -lt 3 || break
  sleep "$((attempt * 2))"
done
test "$maestro_fetch_ok" = true
printf '%s  %s\n' "$maestro_sha256" "$maestro_zip" | sha256sum -c -
mkdir -p "$RUNNER_TEMP/maestro-cli"
unzip -q "$RUNNER_TEMP/maestro.zip" -d "$RUNNER_TEMP/maestro-cli"

# Diagnose the first-open transition without changing the 60-second acceptance
# limit. The observer retains only a bounded categorical JSON receipt.
timeout 10 adb logcat -c >/dev/null
test ! -e exact/sell-observer.ready
test ! -L exact/sell-observer.ready
python3 exact/observe_sell_transition.py \
  --binding exact/same-run-binding.json \
  --output exact/sell-transition.json &
sell_observer_pid=$!
stop_sell_observer() {
  if kill -0 "$sell_observer_pid" 2>/dev/null; then
    kill "$sell_observer_pid" 2>/dev/null || :
  fi
  wait "$sell_observer_pid" 2>/dev/null || :
}
for attempt in {1..50}; do
  if grep -Fxq READY exact/sell-observer.ready 2>/dev/null; then
    break
  fi
  if ! kill -0 "$sell_observer_pid" 2>/dev/null; then
    break
  fi
  sleep 0.1
done
if ! grep -Fxq READY exact/sell-observer.ready; then
  stop_sell_observer
  exit 1
fi
kill -0 "$sell_observer_pid" || exit 1
if timeout 120 "$RUNNER_TEMP/maestro-cli/maestro/bin/maestro" test \
  exact/sell-transition-probe.yaml; then
  :
else
  probe_status=$?
  stop_sell_observer
  exit "$probe_status"
fi
set +e
wait "$sell_observer_pid"
sell_observer_status=$?
set -e
test -s exact/sell-transition.json
test "$sell_observer_status" -eq 0 || exit "$sell_observer_status"

# The unchanged sale journey runs only after an enabled, clickable Sell witness
# was observed within its original 60-second acceptance limit.
# Bind failure diagnostics to only this fresh AVD attempt. Never retain raw logcat.
timeout 10 adb logcat -c >/dev/null
if ! timeout 600 "$RUNNER_TEMP/maestro-cli/maestro/bin/maestro" test exact/flow.yaml; then
  exit 1
fi
shop_require_offline() {
  test "$(adb shell settings get global airplane_mode_on | tr -d '\r')" = 1
  shop_route_snapshot
  test -z "$shop_default_route4"
  test -z "$shop_default_route6"
}
shop_require_offline

# The first flow ends with one fictional Burmese cash sale on a fresh profile.
# The helper stops that exact process, reads only redacted local SQLite state,
# and keeps raw database copies inside a disposable temporary directory.
timeout 90 python3 exact/state_probe.py snapshot \
  --output exact/first-sale-state.json
restore_password="$(python3 -c 'import secrets; print(secrets.token_hex(16))')"
if ! timeout 300 "$RUNNER_TEMP/maestro-cli/maestro/bin/maestro" test \
  -e PHASE=reopen -e "RESTORE_PASSWORD=$restore_password" exact/recovery.yaml; then
  exit 1
fi
shop_require_offline
timeout 90 python3 exact/state_probe.py snapshot \
  --output exact/reopened-state.json \
  --compare exact/first-sale-state.json

# Move only the encrypted synthetic QA envelope to a cleared, app-private
# profile on this same ephemeral emulator. The app's real restore UI consumes
# it; no database file is injected into the target.
timeout 120 python3 exact/state_probe.py stage-restore \
  --output exact/restore-stage.json
if ! timeout 300 "$RUNNER_TEMP/maestro-cli/maestro/bin/maestro" test \
  -e PHASE=restore -e "RESTORE_PASSWORD=$restore_password" exact/recovery.yaml; then
  exit 1
fi
shop_require_offline
timeout 90 python3 exact/state_probe.py snapshot \
  --output exact/restored-state.json \
  --compare-state exact/first-sale-state.json
# Continue from the restored fictional Shop state through the real Service UI.
# No database row is inserted by the harness; the probe only observes the
# stopped app-private store after the operator journey.
if ! timeout 360 "$RUNNER_TEMP/maestro-cli/maestro/bin/maestro" test \
  -e PHASE=service exact/service-flow.yaml; then
  exit 1
fi
shop_require_offline
timeout 90 python3 exact/state_probe.py service-snapshot \
  --output exact/service-state.json
if ! timeout 300 "$RUNNER_TEMP/maestro-cli/maestro/bin/maestro" test \
  -e PHASE=service-reopen exact/service-flow.yaml; then
  exit 1
fi
shop_require_offline
timeout 90 python3 exact/state_probe.py service-snapshot \
  --output exact/service-reopened-state.json \
  --compare exact/service-state.json
# Continue on the same restored, fictional store. A Café order is entered by
# the operator, paid once, then its exact saved receipt and stock are checked
# after a different Android process starts. The probe never inserts a sale.
if ! timeout 360 "$RUNNER_TEMP/maestro-cli/maestro/bin/maestro" test \
  -e PHASE=cafe exact/cafe-flow.yaml; then
  # Keep the failure verdict even if diagnostics fail. No retry or UI action.
  timeout -k 3 50 python3 -B exact/cafe_witness.py >/dev/null 2>&1 || :
  exit 1
fi
shop_require_offline
timeout 90 python3 exact/state_probe.py cafe-snapshot \
  --before exact/service-reopened-state.json \
  --output exact/cafe-state.json
if ! timeout 300 "$RUNNER_TEMP/maestro-cli/maestro/bin/maestro" test \
  -e PHASE=cafe-reopen exact/cafe-flow.yaml; then
  exit 1
fi
shop_require_offline
timeout 90 python3 exact/state_probe.py cafe-snapshot \
  --before exact/service-reopened-state.json \
  --output exact/cafe-reopened-state.json \
  --compare exact/cafe-state.json
python3 - <<'PY'
import json
from pathlib import Path

binding = json.loads(Path('exact/same-run-binding.json').read_text(encoding='utf-8'))
first = json.loads(Path('exact/first-sale-state.json').read_text(encoding='utf-8'))
reopened = json.loads(Path('exact/reopened-state.json').read_text(encoding='utf-8'))
restored = json.loads(Path('exact/restored-state.json').read_text(encoding='utf-8'))
service = json.loads(Path('exact/service-state.json').read_text(encoding='utf-8'))
service_reopened = json.loads(
    Path('exact/service-reopened-state.json').read_text(encoding='utf-8')
)
cafe = json.loads(Path('exact/cafe-state.json').read_text(encoding='utf-8'))
cafe_reopened = json.loads(
    Path('exact/cafe-reopened-state.json').read_text(encoding='utf-8')
)
stage = json.loads(Path('exact/restore-stage.json').read_text(encoding='utf-8'))
assert all(item['status'] == 'PASS' for item in (
    first, reopened, restored, service, service_reopened,
    cafe, cafe_reopened, stage,
))
assert first['stateSha256'] == reopened['stateSha256'] == restored['stateSha256']
assert first['pid'] != reopened['pid']
assert service['stateSha256'] == service_reopened['stateSha256']
assert service['pid'] != service_reopened['pid']
assert cafe['stateSha256'] == cafe_reopened['stateSha256']
assert cafe['pid'] != cafe_reopened['pid']
record = {
    'schema': 'supermega.shop_normal_apk_journey_stage.v1',
    'status': 'PASS_PRE_CLEANUP',
    'sourceRunId': binding['runId'],
    'sourceSha': binding['sourceSha'],
    'sourceTree': binding['sourceTree'],
    'nativeTree': binding['nativeTree'],
    'apkSha256': binding['apkSha256'],
    'signerCertificateSha256': binding['signerCertificateSha256'],
    'test': 'offline_shop_restore_service_and_cafe_cash_receipt_restart',
    'platform': 'android_api_34_x86_64_medium_tablet',
    'internalOnly': True,
    'promotionEligible': False,
    'merchantQa': False,
    'stockDbVerification': 'PASS',
    'osProcessRestart': 'PASS',
    'clearedProfileRestore': 'PASS',
    'serviceReceiptBinding': 'PASS',
    'serviceProcessRestart': 'PASS',
    'serviceStateSha256': service['stateSha256'],
    'cafeReceiptBinding': 'PASS',
    'cafeProcessRestart': 'PASS',
    'cafeStateSha256': cafe['stateSha256'],
    'separateDeviceRestore': 'NOT_RUN',
    'restoreScope': 'same_ephemeral_emulator_cleared_app_profile',
    'stateSha256': first['stateSha256'],
    'encryptedRecoveryEvidenceSha256': stage['envelopeSha256'],
    'physicalPrinterScanner': 'NOT_RUN',
    'kvmAclRestored': False,
    'avdDirectoryCleanup': 'NOT_RUN',
}
Path('exact/journey-stage.json').write_text(
    json.dumps(record, sort_keys=True) + '\n',
    encoding='utf-8',
)
PY
