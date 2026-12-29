"""Admit a normal-launcher synthetic Shop QA APK on the guarded public runner."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
import zipfile

SOURCE_SHA = os.environ.get("SHOP_SOURCE_SHA", "")
SOURCE_TREE = os.environ.get("SHOP_SOURCE_TREE", "")
SOURCE_PARENT = "4947b70e818ad2bd591f7ba92b15a244d9880547"
SOURCE_PARENT_TREE = "eeee2d9eda05317c9b59bfa65bb32f33fb3148e7"
SOURCE_GRANDPARENT = "77f68c7b28d87595ab4b09c1519a0c47d56c9751"
RETIRED_SOURCE_PARENT = "5991bf06ae06632ab6376b5d961493bf2de26a06"
RETIRED_SOURCE_GRANDPARENT = "ee6c9124e7bebbb8093031c5ecfb69d293762c94"
NATIVE_TREE = "a12e7cb54170091efabd957dc5ad8b91efbd6015"
RETIRED_NATIVE_TREE = "a69ac9d0655955ca7d1c404211dcb9309ebc6dba"
EXPECTED_CHANGED_PATHS = (
    ".github/workflows/shop-normal-apk-qa.yml",
    "qa/shop_normal_apk/observe_sell_transition.py",
    "qa/shop_normal_apk/run_flow.sh",
    "qa/shop_normal_apk/test_observe_confirmation.py",
    "qa/shop_normal_apk/verify_apk.py",
    "tools/run_shop_first_sale_integration.py",
)
EXPECTED_CHANGED_STATUSES = ("M", "M", "M", "A", "M", "M")
APP_ID = "dev.supermega.supermega_shop.qa"
RESOURCE_PACKAGES = {APP_ID, "dev.supermega.supermega_shop"}
ANDROID = "{http://schemas.android.com/apk/res/android}"
DOMAINS = {"root", "file", "database", "sharedpref", "external",
           "device_root", "device_file", "device_database", "device_sharedpref"}
META = {
    "dev.supermega.shop.qa.capabilityContract": "supermega.shop.android-qa-capabilities.v1",
    "dev.supermega.shop.qa.evidenceContract": "supermega.shop.synthetic-qa-evidence.v1",
    "dev.supermega.shop.qa.scopedEncryptedRestore": "true",
    "dev.supermega.shop.qa.scopedSyntheticExport": "true",
    "dev.supermega.shop.qa.generalExternalFileAccess": "false",
}


class Refusal(Exception):
    pass


def require(ok, reason):
    if not ok:
        raise Refusal(reason)


def admit_source_delta(names, statuses, entries):
    """Only the reviewed observer correction may differ."""
    require(tuple(names) == EXPECTED_CHANGED_PATHS,
            "normal_apk_changed_paths_invalid")
    require(tuple(statuses) == tuple(
                status + "\t" + name
                for status, name in zip(
                    EXPECTED_CHANGED_STATUSES, EXPECTED_CHANGED_PATHS,
                    strict=True,
                )),
            "normal_apk_changed_status_invalid")
    require(tuple(entries) == tuple("100644 blob\t" + name
                                    for name in EXPECTED_CHANGED_PATHS),
            "normal_apk_changed_mode_invalid")



# Hash ordered paths and content. Mask only the two digest declarations
# to avoid self-reference. Raw file digests belong in the detached receipt.
COMPOSITION_SHA256 = "d7f98731378dae7ffecc311653099cb13a1886e4e52874c6860b51b9ec12ef47"

def composition_digest(root, names):
    digest = hashlib.sha256()
    for name in names:
        path = root / name
        if path.is_symlink() or not path.is_file():
            return None
        data = path.read_bytes()
        if name in ("qa/shop_normal_apk/verify_apk.py",
                    "tools/run_shop_first_sale_integration.py"):
            pin = ('COMPOSITION_SHA256 = "' + COMPOSITION_SHA256 + '"').encode()
            if data.count(pin) != 1:
                return None
            data = data.replace(pin, b"COMPOSITION_SHA256")
        digest.update(name.encode() + b"\0" + hashlib.sha256(data).digest())
    return digest.hexdigest()

def matches_sync(event, parent, head):
    return (isinstance(event, dict) and event.get("action") == "synchronize"
            and event.get("before") == parent and event.get("after") == head)

def check_source_delta(root):
    require(root.is_dir() and not root.is_symlink(), "normal_apk_source_root_invalid")

    require(git_head := os.environ.get("SHOP_SOURCE_SHA"), "normal_apk_head_missing")
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_bytes())
    require(matches_sync(event, SOURCE_PARENT, git_head), "normal_apk_event_invalid")

    def git(*args):
        try:
            result = subprocess.run(
                ["git", "-C", str(root), *args], capture_output=True,
                text=True, encoding="utf-8", errors="strict", timeout=10)
        except (OSError, subprocess.TimeoutExpired, UnicodeError):
            raise Refusal("normal_apk_git_probe_failed") from None
        require(result.returncode == 0 and len(result.stdout) <= 16384
                and len(result.stderr) <= 4096, "normal_apk_git_probe_failed")
        return result.stdout

    require(git("show", "-s", "--format=%P", "HEAD").strip() == SOURCE_PARENT
            and git("show", "-s", "--format=%P", "HEAD^").strip() == SOURCE_GRANDPARENT,
            "normal_apk_ancestry_invalid")
    require(git("rev-parse", "HEAD^^{tree}").strip() == SOURCE_PARENT_TREE
            and git("rev-parse", "HEAD:mobile/shop_pos").strip() == NATIVE_TREE
            and git("rev-parse", "HEAD^:mobile/shop_pos").strip() == NATIVE_TREE,
            "normal_apk_tree_invalid")
    require(git("rev-parse", "HEAD").strip() == git_head, "normal_apk_head_invalid")
    require(composition_digest(root, EXPECTED_CHANGED_PATHS) == COMPOSITION_SHA256,
            "normal_apk_composition_invalid")
    names = git("diff", "--name-only", "--no-renames", "HEAD^", "HEAD").splitlines()
    statuses = git("diff", "--name-status", "--no-renames", "HEAD^", "HEAD").splitlines()
    entries = []
    for name in EXPECTED_CHANGED_PATHS:
        raw = git("ls-tree", "HEAD", "--", name).rstrip("\n")
        match = re.fullmatch(r"(\d{6}) (blob|tree|commit) [0-9a-f]{40}\t(.+)", raw)
        require(match is not None, "normal_apk_changed_mode_invalid")
        entries.append(match.group(1) + " " + match.group(2) + "\t" + match.group(3))
    admit_source_delta(names, statuses, entries)



_LAUNCHER_ANR_TITLE = "^Pixel Launcher isn't responding$"
_LAUNCHER_CLOSE_ID = "^android:id/aerr_close$"
_LAUNCHER_WAIT_ID = "^android:id/aerr_wait$"
_LAUNCHER_ANR_CLOSE_BLOCK = """# A cold AVD may surface a Pixel Launcher ANR over Shop. Close only that
# host launcher once so Android can restart it, then fail if the dialog remains
# or returns. Never accept a Shop tap made while the dialog covers the app.
- runFlow:
    when:
      visible: "^Pixel Launcher isn't responding$"
    commands:
      - assertVisible:
          id: '^android:id/aerr_close$'
          enabled: true
      - tapOn:
          id: '^android:id/aerr_close$'
          enabled: true
      - assertNotVisible: "^Pixel Launcher isn't responding$"
      - assertNotVisible:
          id: '^android:id/aerr_close$'"""


def verify_launcher_anr_flow(source):
    require(isinstance(source, str) and 0 < len(source) <= 16384,
            "launcher_anr_flow_invalid")
    require(not re.search(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]", source),
            "launcher_anr_flow_invalid")
    require(source.count(_LAUNCHER_ANR_CLOSE_BLOCK) == 1
            and source.count(_LAUNCHER_CLOSE_ID) == 3
            and _LAUNCHER_WAIT_ID not in source,
            "launcher_anr_flow_invalid")
    close_at = source.index(_LAUNCHER_ANR_CLOSE_BLOCK)
    setup_at = source.find("id: shop.setup.start-new", close_at)
    require(0 <= source.find("- launchApp:\n    clearState: true") < close_at
            and setup_at > close_at,
            "launcher_anr_flow_invalid")
    require(source.count("shop.checkout.cash.confirm") == 2
            and source.count("id: shop.sale-completion") == 4
            and source.count("id: shop.saved-receipt") == 2,
            "launcher_anr_flow_invalid")

_MAESTRO_URL = (
    "https://github.com/mobile-dev-inc/Maestro/releases/download/"
    "cli-2.13.0/maestro.zip"
)
_MAESTRO_SHA256 = (
    "ccc536679ed35e3a84b7e9e5c364f2371204c291fb331fec8c00e3e496dda5ff"
)
_MAESTRO_ACQUISITION_BLOCK = """maestro_url='https://github.com/mobile-dev-inc/Maestro/releases/download/cli-2.13.0/maestro.zip'
maestro_sha256='ccc536679ed35e3a84b7e9e5c364f2371204c291fb331fec8c00e3e496dda5ff'
maestro_zip="$RUNNER_TEMP/maestro.zip"
maestro_fetch_ok=false
for attempt in 1 2 3; do
  rm -f -- "$maestro_zip"
  if curl --fail --location --silent --show-error \\
    --proto '=https' --proto-redir '=https' \\
    --connect-timeout 20 --max-time 90 \\
    "$maestro_url" --output "$maestro_zip"; then
    maestro_fetch_ok=true
    break
  fi
  test "$attempt" -lt 3 || break
  sleep "$((attempt * 2))"
done
test "$maestro_fetch_ok" = true
printf '%s  %s\\n' "$maestro_sha256" "$maestro_zip" | sha256sum -c -"""


def verify_maestro_acquisition_flow(source):
    require(isinstance(source, str) and 0 < len(source) <= 32768,
            "maestro_acquisition_flow_invalid")
    require(not re.search(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]", source),
            "maestro_acquisition_flow_invalid")
    require(source.count(_MAESTRO_ACQUISITION_BLOCK) == 1
            and source.count(_MAESTRO_URL) == 1
            and source.count(_MAESTRO_SHA256) == 1
            and "get.maestro.mobile.dev" not in source
            and "--insecure" not in source,
            "maestro_acquisition_flow_invalid")
    acquire_at = source.index(_MAESTRO_ACQUISITION_BLOCK)
    extract_at = source.find(
        'mkdir -p "$RUNNER_TEMP/maestro-cli"', acquire_at,
    )
    require(extract_at > acquire_at
            and source.find("unzip -q", extract_at) > extract_at,
            "maestro_acquisition_flow_invalid")


_SELL_DIAGNOSTIC_BLOCK = r'''test ! -e exact/sell-observer.ready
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
test "$sell_observer_status" -eq 0 || exit "$sell_observer_status"'''
_SELL_CONFIRM_TAP = """- tapOn:
    id: shop.setup.start-new.confirm"""
_SELL_LABEL = r"(?s)^Sell\s+Tab 2 of 5$"


def verify_sell_transition_diagnostic(runner, original, probe, continuation):
    require(
        isinstance(runner, str) and 0 < len(runner) <= 32768
        and isinstance(original, str) and 0 < len(original) <= 16384
        and isinstance(probe, str) and 0 < len(probe) <= 16384
        and isinstance(continuation, str) and 0 < len(continuation) <= 16384,
        "sell_transition_diagnostic_invalid",
    )
    require(
        runner.count(_SELL_DIAGNOSTIC_BLOCK) == 1
        and hashlib.sha256(runner.encode()).hexdigest() == "ccafafe2a6750503b0c0df68b5437515a6128a9d3c3162698160da91689219dd"
        and runner.count("python3 exact/observe_sell_transition.py") == 1
        and runner.count("exact/sell-transition-probe.yaml") == 1
        and runner.count("test \"$sell_observer_status\" -eq 0") == 1
        and runner.index(_SELL_DIAGNOSTIC_BLOCK)
            < runner.index("maestro/bin/maestro\" test exact/flow.yaml"),
        "sell_transition_diagnostic_invalid",
    )
    split_marker = (
        "# Wait for the enabled navigation destination exposed by Android semantics.\n"
    )
    require(
        original.count(split_marker) == 1 and original.count("---\n") == 1,
        "sell_transition_split_invalid",
    )
    prefix, suffix = original.split(split_marker, 1)
    header = original.split("---\n", 1)[0] + "---\n"
    require(
        probe == prefix
        and continuation == header + split_marker + suffix,
        "sell_transition_split_invalid",
    )
    require(
        probe.count(_SELL_CONFIRM_TAP) == 1
        and "shop.setup.start-new" in probe
        and _SELL_LABEL not in probe
        and "shop.product." not in probe
        and "shop.checkout." not in probe
        and "shop.sale-completion" not in probe
        and "timeout: 60000" not in probe
        and continuation.count(_SELL_LABEL) == 2
        and continuation.count("timeout: 60000") == 2,
        "sell_transition_probe_invalid",
    )


_SELL_SIGNAL_INSTALL = (
    "signal.signal(signal.SIGTERM, request_termination)\n"
    "    signal.signal(signal.SIGINT, request_termination)"
)
_SELL_CHILD_CLEANUP = """def stop_child(process):
    if process is None or process.poll() is not None:
        return
    process.terminate()
    try:
        process.wait(timeout=3)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait(timeout=3)"""


_SELL_DEVICE_PATH = (
    'DEVICE_XML_PATH = "/sdcard/shop-sell-transition.xml"'
)
_SELL_FOREGROUND_BOUNDARY = 'r"(?<![A-Za-z0-9._])"'
_SELL_PREFIXED_FIXTURE = 'prefixed_probe == "foreground_mismatch"'
_SELL_PROBE_NONBLOCKING = "probe_state = foreground_status(run)"
_SELL_CAPTURE_WITH_PROBE = (
    "capture_state, raw, probe_state = capture_hierarchy()"
)
_SELL_FOREGROUND_CAPTURE_FIXTURE = 'foreground_state == "captured"'
_SELL_PREFIXED_CAPTURE_FIXTURE = 'prefixed_state == "captured"'
_SELL_BOUNDED_SELECTOR = "selector = selectors.DefaultSelector()"
_SELL_CAPPED_READ = "min(65536, remaining_capacity)"
_SELL_OVERSIZE_FIXTURE = (
    'oversize_status == "oversize" and oversize_output == b""'
)
_SELL_STDERR_OVERSIZE_FIXTURE = (
    'stderr_oversize_status == "oversize"'
)
_SELL_DEVICE_DUMP = """                "uiautomator",
                "dump",
                "--compressed",
                DEVICE_XML_PATH,"""
_SELL_DEVICE_STREAM = (
    '["adb", "exec-out", "cat", DEVICE_XML_PATH]'
)
_SELL_DEVICE_CLEANUP = (
    '["adb", "shell", "rm", "-f", DEVICE_XML_PATH]'
)
_SELL_ZERO_SAMPLE_FAILURE = (
    '    if report["sampleCount"] == 0:\n'
    '        return "observer_failure"'
)


def verify_sell_observer_source(source):
    required_counters = (
        "captureAttemptCount",
        "foregroundProbeFailureCount",
        "foregroundMismatchCount",
        "pidProbeFailureCount",
        "dumpCommandFailureCount",
        "streamCommandFailureCount",
        "cleanupFailureCount",
        "emptyXmlCount",
        "invalidXmlCount",
        "foreignHierarchyCount",
    )
    require(
        isinstance(source, str) and len(source.encode()) == 27678
        and hashlib.sha256(source.encode()).hexdigest() == "55e202c536e358f9c1919cad5ecbb17defce82e6fd9d5bcee1d2607a833d4785"
        and source.count(_SELL_SIGNAL_INSTALL) == 1
        and source.count(_SELL_CHILD_CLEANUP) == 1
        and source.count("finally:\n        stop_child(process)") == 1
        and source.count("_TERMINATE_REQUESTED.is_set()") >= 2
        and source.count("request_termination(signal.SIGTERM, None)") == 1
        and source.count(_SELL_DEVICE_PATH) == 1
        and source.count(_SELL_DEVICE_DUMP) == 1
        and source.count(_SELL_DEVICE_STREAM) == 1
        and source.count(_SELL_DEVICE_CLEANUP) == 1
        and source.count(_SELL_FOREGROUND_BOUNDARY) == 1
        and source.count(_SELL_PREFIXED_FIXTURE) == 1
        and source.count(_SELL_PROBE_NONBLOCKING) == 1
        and source.count(_SELL_CAPTURE_WITH_PROBE) == 1
        and source.count(_SELL_FOREGROUND_CAPTURE_FIXTURE) == 1
        and source.count(_SELL_PREFIXED_CAPTURE_FIXTURE) == 1
        and source.count(_SELL_BOUNDED_SELECTOR) == 1
        and source.count(_SELL_CAPPED_READ) == 1
        and source.count(_SELL_OVERSIZE_FIXTURE) == 1
        and source.count(_SELL_STDERR_OVERSIZE_FIXTURE) == 1
        and source.count(_SELL_ZERO_SAMPLE_FAILURE) == 1
        and source.count("classify_deadline(no_sample) == \"observer_failure\"") == 1
        and source.count('Path("exact/sell-observer.ready").open("x", encoding="ascii")') == 1
        and source.count('ready.write("READY\\n")') == 1
        and source.index("thread.start()")
            < source.index('Path("exact/sell-observer.ready").open("x"')
        and source.count('node.get("package") == APP_ID') >= 2
        and source.count('"rawUiRetained": False') == 1
        and all(source.count(counter) >= 2 for counter in required_counters)
        and "/dev/tty" not in source
        and "adb pull" not in source
        and "capture_output=True" not in source
        and "subprocess.run(" not in source
        and "communicate(" not in source
        and 'if foreground != "ok"' not in source
        and "print(raw" not in source,
        "sell_transition_observer_transport_invalid",
    )


_SELL_CONTINUATION_COPY = (
    "cp qa/shop_normal_apk/first_sales_continuation.yaml exact/flow.yaml"
)
_SELL_PROBE_COPY = (
    "cp qa/shop_normal_apk/sell_transition_probe.yaml "
    "exact/sell-transition-probe.yaml"
)
_SELL_OBSERVER_COPY = (
    "cp qa/shop_normal_apk/observe_sell_transition.py "
    "exact/observe_sell_transition.py"
)


def verify_sell_transition_workflow(source):
    require(
        isinstance(source, str) and 0 < len(source) <= 32768
        and source.count(_SELL_CONTINUATION_COPY) == 1
        and source.count(_SELL_PROBE_COPY) == 1
        and source.count(_SELL_OBSERVER_COPY) == 1
        and source.count("python3 -B qa/shop_normal_apk/test_observe_confirmation.py") == 1
        and source.count("exact/sell-transition.json") == 1
        and source.count("exact/failure-stage.json") == 1
        and "failure-screen.png" not in source and "failure-ui.xml" not in source
        and "cp qa/shop_normal_apk/first_sales.yaml exact/flow.yaml" not in source,
        "sell_transition_workflow_invalid",
    )


_GRADLE_CACHE_ACTION = (
    "actions/cache/restore@"
    "55cc8345863c7cc4c66a329aec7e433d2d1c52a9"
)
_GRADLE_CACHE_PATH = "~/.gradle/caches/modules-2/files-2.1"
_GRADLE_CACHE_KEY = (
    "shop-gradle-${{ runner.os }}-${{ runner.arch }}-"
    "${{ hashFiles('mobile/shop_pos/android/**/*.gradle.kts', "
    "'mobile/shop_pos/android/gradle.properties', "
    "'mobile/shop_pos/android/gradle/wrapper/gradle-wrapper.properties') }}"
)
_GRADLE_CACHE_RESTORE_BLOCK = f"""      - name: Restore exact Gradle dependency cache
        id: gradle_modules_cache
        uses: {_GRADLE_CACHE_ACTION} # v6.1.0
        with:
          path: {_GRADLE_CACHE_PATH}
          key: {_GRADLE_CACHE_KEY}
          fail-on-cache-miss: true"""
_GRADLE_CACHE_HIT_BLOCK = """      - name: Require exact Gradle dependency cache hit
        env:
          SHOP_GRADLE_CACHE_HIT: ${{ steps.gradle_modules_cache.outputs.cache-hit }}
        run: test "$SHOP_GRADLE_CACHE_HIT" = 'true'"""
_WORKFLOW_BEFORE_GUARD = (
    "github.event.before == "
    "'4947b70e818ad2bd591f7ba92b15a244d9880547'"
)
_WORKFLOW_PARENT_GUARD = (
    "SHOP_SOURCE_PARENT_SHA: "
    "'4947b70e818ad2bd591f7ba92b15a244d9880547'"
)
_WORKFLOW_GRANDPARENT_GUARD = (
    "SHOP_SOURCE_GRANDPARENT_SHA: "
    "'77f68c7b28d87595ab4b09c1519a0c47d56c9751'"
)


def verify_gradle_cache_restore(source):
    require(isinstance(source, str) and 0 < len(source) <= 32768,
            "gradle_cache_restore_invalid")
    require(not re.search(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]", source),
            "gradle_cache_restore_invalid")
    required_once = (
        _GRADLE_CACHE_RESTORE_BLOCK,
        _GRADLE_CACHE_HIT_BLOCK,
        _GRADLE_CACHE_ACTION,
        _GRADLE_CACHE_PATH,
        _GRADLE_CACHE_KEY,
        _WORKFLOW_BEFORE_GUARD,
        _WORKFLOW_PARENT_GUARD,
        _WORKFLOW_GRANDPARENT_GUARD,
    )
    require(all(source.count(token) == 1 for token in required_once)
            and "actions/cache@" not in source
            and "actions/cache/save@" not in source
            and "restore-keys:" not in source
            and "lookup-only:" not in source,
            "gradle_cache_restore_invalid")
    flutter_at = source.index("      - name: Set up pinned Flutter SDK")
    restore_at = source.index(_GRADLE_CACHE_RESTORE_BLOCK)
    hit_at = source.index(_GRADLE_CACHE_HIT_BLOCK)
    build_at = source.index(
        "      - name: Build ordinary synthetic QA launcher APK",
    )
    require(flutter_at < restore_at < hit_at < build_at,
            "gradle_cache_restore_invalid")


def expect_refusal(reason, callback):
    try:
        callback()
    except Refusal as error:
        require(str(error) == reason, "self_test_reason_invalid")
        return
    raise Refusal("self_test_refusal_missing")


def self_test():
    names = EXPECTED_CHANGED_PATHS
    statuses = tuple(
        status + "\t" + name
        for status, name in zip(
            EXPECTED_CHANGED_STATUSES, names, strict=True,
        )
    )
    entries = tuple("100644 blob\t" + name for name in names)
    admit_source_delta(names, statuses, entries)
    workflow_path = (
        Path(__file__).parents[2]
        / ".github"
        / "workflows"
        / "shop-normal-apk-qa.yml"
    )
    workflow = workflow_path.read_text(encoding="utf-8")
    verify_gradle_cache_restore(workflow)
    verify_sell_transition_workflow(workflow)
    flow_path = Path(__file__).with_name("first_sales.yaml")
    flow = flow_path.read_text(encoding="utf-8")
    verify_launcher_anr_flow(flow)
    runner_path = Path(__file__).with_name("run_flow.sh")
    runner = runner_path.read_text(encoding="utf-8")
    verify_maestro_acquisition_flow(runner)
    probe_path = Path(__file__).with_name("sell_transition_probe.yaml")
    probe = probe_path.read_text(encoding="utf-8")
    continuation_path = Path(__file__).with_name("first_sales_continuation.yaml")
    continuation = continuation_path.read_text(encoding="utf-8")
    observer_path = Path(__file__).with_name("observe_sell_transition.py")
    observer_source = observer_path.read_text(encoding="utf-8")
    verify_sell_observer_source(observer_source)
    for before, after in (
        (
            "signal.signal(signal.SIGTERM, request_termination)",
            "signal.signal(signal.SIGTERM, signal.SIG_DFL)",
        ),
        (
            _SELL_DEVICE_PATH,
            'DEVICE_XML_PATH = "/dev/tty"',
        ),
        (
            _SELL_DEVICE_STREAM,
            '["adb", "exec-out", "uiautomator", "dump", "/dev/tty"]',
        ),
        (
            _SELL_FOREGROUND_BOUNDARY,
            'r""',
        ),
        (
            _SELL_PREFIXED_FIXTURE,
            'prefixed_probe == "ok"',
        ),
        (
            _SELL_PROBE_NONBLOCKING,
            'if foreground_status(run) != "ok": return "foreground_mismatch", None, "foreground_mismatch"',
        ),
        (
            _SELL_CAPTURE_WITH_PROBE,
            "capture_state, raw = capture_hierarchy()",
        ),
        (
            _SELL_FOREGROUND_CAPTURE_FIXTURE,
            'foreground_state == "foreground_probe_failure"',
        ),
        (
            _SELL_PREFIXED_CAPTURE_FIXTURE,
            'prefixed_state == "foreground_mismatch"',
        ),
        (
            _SELL_BOUNDED_SELECTOR,
            'selector = None',
        ),
        (
            _SELL_CAPPED_READ,
            '65536',
        ),
        (
            _SELL_OVERSIZE_FIXTURE,
            'oversize_status == "ok" and oversize_output != b""',
        ),
        (
            _SELL_STDERR_OVERSIZE_FIXTURE,
            'stderr_oversize_status == "ok"',
        ),
        (
            _SELL_ZERO_SAMPLE_FAILURE,
            _SELL_ZERO_SAMPLE_FAILURE.replace(
                'return "observer_failure"',
                'return "missing_transition"',
            ),
        ),
    ):
        expect_refusal(
            "sell_transition_observer_transport_invalid",
            lambda before=before, after=after: verify_sell_observer_source(
                observer_source.replace(before, after, 1),
            ),
        )
    verify_sell_transition_diagnostic(runner, flow, probe, continuation)
    expect_refusal(
        "sell_transition_workflow_invalid",
        lambda: verify_sell_transition_workflow(
            workflow.replace(
                _SELL_CONTINUATION_COPY,
                "cp qa/shop_normal_apk/first_sales.yaml exact/flow.yaml",
                1,
            ),
        ),
    )
    expect_refusal(
        "sell_transition_workflow_invalid",
        lambda: verify_sell_transition_workflow(
            workflow.replace(
                "python3 -B qa/shop_normal_apk/test_observe_confirmation.py",
                "true",
                1,
            ),
        ),
    )
    for before, after, reason in (
        ("grep -Fxq READY exact/sell-observer.ready",
         "true",
         "sell_transition_diagnostic_invalid"),
        ("test \"$sell_observer_status\" -eq 0",
         "test \"$sell_observer_status\" -ne 0",
         "sell_transition_diagnostic_invalid"),
        ("--binding exact/same-run-binding.json",
         "--binding exact/other-binding.json",
         "sell_transition_diagnostic_invalid"),
        ("exact/sell-transition-probe.yaml",
         "exact/other-probe.yaml",
         "sell_transition_diagnostic_invalid"),
        (_SELL_CONFIRM_TAP,
         _SELL_CONFIRM_TAP + "\n- extendedWaitUntil:\n"
         "    visible: '(?s)^Sell\\s+Tab 2 of 5$'\n"
         "    timeout: 60000",
         "sell_transition_split_invalid"),
    ):
        expect_refusal(
            reason,
            lambda before=before, after=after:
                verify_sell_transition_diagnostic(
                    runner.replace(before, after, 1),
                    flow,
                    probe.replace(before, after, 1),
                    continuation,
                ),
        )
    for before, after in (
        (_MAESTRO_URL, "https://get.maestro.mobile.dev"),
        (_MAESTRO_SHA256, "0" * 64),
        ("for attempt in 1 2 3; do", "for attempt in 1 2 4; do"),
        ("--connect-timeout 20", "--connect-timeout 0"),
        ('test "$maestro_fetch_ok" = true',
         'test "$maestro_fetch_ok" != false'),
    ):
        expect_refusal(
            "maestro_acquisition_flow_invalid",
            lambda before=before, after=after:
                verify_maestro_acquisition_flow(
                    runner.replace(before, after, 1),
                ),
        )
    for before, after in (
        (_GRADLE_CACHE_ACTION,
         "actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9"),
        ("55cc8345863c7cc4c66a329aec7e433d2d1c52a9", "0" * 40),
        (_GRADLE_CACHE_KEY, _GRADLE_CACHE_KEY.replace("shop-gradle-", "wrong-")),
        (_GRADLE_CACHE_PATH, "~/.gradle/caches"),
        (_GRADLE_CACHE_HIT_BLOCK, ""),
        ("fail-on-cache-miss: true", "fail-on-cache-miss: false"),
        (_WORKFLOW_BEFORE_GUARD,
         _WORKFLOW_BEFORE_GUARD.replace(SOURCE_PARENT, RETIRED_SOURCE_PARENT)),
        (_WORKFLOW_PARENT_GUARD,
         _WORKFLOW_PARENT_GUARD.replace(
             SOURCE_PARENT, RETIRED_SOURCE_PARENT,
         )),
        (_WORKFLOW_GRANDPARENT_GUARD,
         _WORKFLOW_GRANDPARENT_GUARD.replace(
             SOURCE_GRANDPARENT, RETIRED_SOURCE_GRANDPARENT,
         )),
    ):
        expect_refusal(
            "gradle_cache_restore_invalid",
            lambda before=before, after=after:
                verify_gradle_cache_restore(
                    workflow.replace(before, after, 1),
                ),
        )
    expect_refusal(
        "gradle_cache_restore_invalid",
        lambda: verify_gradle_cache_restore(
            workflow.replace(
                "          fail-on-cache-miss: true",
                "          fail-on-cache-miss: true\n"
                "          restore-keys: shop-gradle-",
                1,
            ),
        ),
    )

    expect_refusal(
        "launcher_anr_flow_invalid",
        lambda: verify_launcher_anr_flow(
            flow.replace("aerr_close", "aerr_wait")))
    expect_refusal(
        "launcher_anr_flow_invalid",
        lambda: verify_launcher_anr_flow(
            flow.replace(_LAUNCHER_ANR_CLOSE_BLOCK, "")))
    expect_refusal(
        "launcher_anr_flow_invalid",
        lambda: verify_launcher_anr_flow(
            flow.replace(
                _LAUNCHER_ANR_CLOSE_BLOCK,
                _LAUNCHER_ANR_CLOSE_BLOCK + "\n" + _LAUNCHER_ANR_CLOSE_BLOCK,
            )))
    expect_refusal(
        "launcher_anr_flow_invalid",
        lambda: verify_launcher_anr_flow(
            flow.replace("shop.checkout.cash.confirm", "shop.checkout.skip", 1)))
    expect_refusal(
        "normal_apk_changed_paths_invalid",
        lambda: admit_source_delta(
            (names[1], names[0], *names[2:]), statuses, entries))
    expect_refusal(
        "normal_apk_changed_paths_invalid",
        lambda: admit_source_delta(
            names[:4] + names[5:], statuses, entries))
    expect_refusal(
        "normal_apk_changed_status_invalid",
        lambda: admit_source_delta(
            names, statuses[:3] + ("M\t" + names[3],) + statuses[4:], entries))
    expect_refusal(
        "normal_apk_changed_mode_invalid",
        lambda: admit_source_delta(
            names, statuses,
            entries[:1] + ("100755 blob\t" + names[1],) + entries[2:]))

    env = {
        "GITHUB_REPOSITORY": "swanhtet01/swanhtet01.github.io",
        "SHOP_REPOSITORY_ID": "1034056731",
        "SHOP_REPOSITORY_PRIVATE": "false",
        "GITHUB_REF": "refs/pull/752/merge",
        "GITHUB_EVENT_NAME": "pull_request",
        "SHOP_ACTOR_ID": "98728123",
        "SHOP_SENDER_ID": "98728123",
        "SHOP_SENDER_TYPE": "User",
        "SHOP_OPT_IN": "true",
        "GITHUB_RUN_ATTEMPT": "1",
        "RUNNER_OS": "Linux",
        "RUNNER_ARCH": "X64",
        "SHOP_SOURCE_SHA": "1" * 40,
        "SHOP_WORKFLOW_SHA": "2" * 40,
        "SHOP_SOURCE_PARENT_SHA": SOURCE_PARENT,
        "SHOP_SOURCE_GRANDPARENT_SHA": SOURCE_GRANDPARENT,
        "GITHUB_RUN_ID": "1",
    }
    report = {
        "schema": "supermega.shop_normal_apk_build.v1",
        "workflowSha": env["SHOP_WORKFLOW_SHA"],
        "sourceCommitSha": env["SHOP_SOURCE_SHA"],
        "runId": env["GITHUB_RUN_ID"],
        "runAttempt": 1,
        "sourceTree": SOURCE_TREE,
        "nativeTree": NATIVE_TREE,
        "apkSha256": "3" * 64,
        "flutterToolchain": {
            "frameworkVersion": "3.47.8",
            "frameworkRevision": "4" * 40,
            "dartSdkVersion": "3.13.7",
        },
        "internalOnly": True,
        "promotionEligible": False,
        "installedQa": False,
    }
    check_context(env, report)
    expect_refusal(
        "workflow_identity_invalid",
        lambda: check_context(dict(env, SHOP_SOURCE_PARENT_SHA="5" * 40), report))
    expect_refusal(
        "workflow_identity_invalid",
        lambda: check_context(
            dict(env, SHOP_SOURCE_PARENT_SHA=RETIRED_SOURCE_PARENT),
            report,
        ))
    expect_refusal(
        "workflow_identity_invalid",
        lambda: check_context(
            dict(env, SHOP_SOURCE_GRANDPARENT_SHA="6" * 40),
            report,
        ))
    expect_refusal(
        "workflow_identity_invalid",
        lambda: check_context(
            dict(
                env,
                SHOP_SOURCE_GRANDPARENT_SHA=RETIRED_SOURCE_GRANDPARENT,
            ),
            report,
        ))
    expect_refusal(
        "producer_context_invalid",
        lambda: check_context(env, dict(report, nativeTree="6" * 40)))
    expect_refusal(
        "producer_context_invalid",
        lambda: check_context(
            env,
            dict(report, nativeTree=RETIRED_NATIVE_TREE),
        ))


def sha256(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def file_ok(path, limit):
    require(path.is_file() and not path.is_symlink(), "file_missing_or_link")
    require(0 < path.stat().st_size <= limit, "file_size_invalid")


def check_context(env, report):
    expected = {
        "GITHUB_REPOSITORY": "swanhtet01/swanhtet01.github.io",
        "SHOP_REPOSITORY_ID": "1034056731",
        "SHOP_REPOSITORY_PRIVATE": "false",
        "GITHUB_REF": "refs/pull/752/merge",
        "GITHUB_EVENT_NAME": "pull_request",
        "SHOP_ACTOR_ID": "98728123",
        "SHOP_SENDER_ID": "98728123",
        "SHOP_SENDER_TYPE": "User",
        "SHOP_OPT_IN": "true",
        "GITHUB_RUN_ATTEMPT": "1",
        "RUNNER_OS": "Linux",
        "RUNNER_ARCH": "X64",
    }
    require(all(env.get(k) == v for k, v in expected.items()), "context_invalid")
    source = env.get("SHOP_SOURCE_SHA", "")
    workflow = env.get("SHOP_WORKFLOW_SHA", "")
    run_id = env.get("GITHUB_RUN_ID", "")
    require(bool(re.fullmatch(r"[0-9a-f]{40}", source))
            and bool(re.fullmatch(r"[0-9a-f]{40}", workflow))
            and bool(re.fullmatch(r"[0-9a-f]{40}", SOURCE_TREE))
            and env.get("SHOP_SOURCE_PARENT_SHA") == SOURCE_PARENT
            and env.get("SHOP_SOURCE_GRANDPARENT_SHA") == SOURCE_GRANDPARENT,
            "workflow_identity_invalid")
    require(bool(re.fullmatch(r"[1-9][0-9]{0,18}", run_id)), "run_identity_invalid")
    require(type(report) is dict and set(report) == {
        "schema", "workflowSha", "sourceCommitSha", "runId", "runAttempt",
        "sourceTree", "nativeTree", "apkSha256",
        "flutterToolchain", "internalOnly", "promotionEligible", "installedQa",
    }, "producer_context_shape_invalid")
    require(report["schema"] == "supermega.shop_normal_apk_build.v1"
            and report["workflowSha"] == workflow
            and report["sourceCommitSha"] == source
            and report["runId"] == run_id
            and type(report["runAttempt"]) is int and report["runAttempt"] == 1
            and report["sourceTree"] == SOURCE_TREE
            and report["nativeTree"] == NATIVE_TREE
            and report["internalOnly"] is True
            and report["promotionEligible"] is False
            and report["installedQa"] is False, "producer_context_invalid")
    require(isinstance(report["apkSha256"], str)
            and bool(re.fullmatch(r"[0-9a-f]{64}", report["apkSha256"])),
            "producer_digest_invalid")
    flutter = report["flutterToolchain"]
    require(type(flutter) is dict and flutter.get("frameworkVersion") == "3.47.8"
            and isinstance(flutter.get("frameworkRevision"), str)
            and bool(re.fullmatch(r"[0-9a-f]{40}", flutter["frameworkRevision"].lower()))
            and isinstance(flutter.get("dartSdkVersion"), str)
            and bool(flutter["dartSdkVersion"].strip()), "producer_flutter_invalid")
    return {"sourceCommitSha": source, "workflowSha": workflow, "runId": run_id,
            "flutterRevisionReported": flutter["frameworkRevision"].lower()}


def inspect_archive(path):
    try:
        with zipfile.ZipFile(path) as archive:
            entries = archive.infolist()
            names = [entry.filename for entry in entries]
            require(0 < len(entries) <= 100000 and len(names) == len(set(names)),
                    "apk_archive_inventory_invalid")
            require("AndroidManifest.xml" in names
                    and any(re.fullmatch(r"classes[0-9]*\.dex", n) for n in names),
                    "apk_archive_required_entries_missing")
            total = 0
            for entry in entries:
                name = entry.filename
                require(name and not name.startswith("/") and "\\" not in name
                        and not any(part in {"", ".", ".."} for part in name.rstrip("/").split("/")),
                        "apk_archive_path_invalid")
                total += entry.file_size
                require(total <= 900 * 1024 * 1024
                        and entry.file_size <= max(1024 * 1024, entry.compress_size * 1000),
                        "apk_archive_expansion_invalid")
    except (OSError, zipfile.BadZipFile, ValueError):
        raise Refusal("apk_archive_invalid") from None


def run(binary, args):
    require(binary.is_file() and not binary.is_symlink() and os.access(binary, os.X_OK),
            "android_tool_unavailable")
    try:
        result = subprocess.run([str(binary), *args], capture_output=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        raise Refusal("android_tool_failed") from None
    require(result.returncode == 0 and 0 < len(result.stdout) <= 16 * 1024 * 1024,
            "android_tool_failed")
    try:
        return result.stdout.decode("utf-8")
    except UnicodeDecodeError:
        raise Refusal("android_tool_output_invalid") from None


def parse_xml(text, reason):
    require(0 < len(text) <= 2 * 1024 * 1024, reason)
    try:
        return ET.fromstring(text)
    except ET.ParseError:
        raise Refusal(reason) from None


def check_identity(manifest, file_list, package, min_sdk, target_sdk, version_code, version_name):
    root = parse_xml(manifest, "manifest_invalid")
    apps = root.findall("application")
    require(root.tag == "manifest" and root.get("package") == APP_ID
            and package.strip() == APP_ID and len(apps) == 1, "package_invalid")
    app = apps[0]
    items = app.findall("meta-data")
    metadata = {item.get(ANDROID + "name"): item.get(ANDROID + "value") for item in items}
    require(app.get(ANDROID + "label") == "Shop QA"
            and len(metadata) == len(items)
            and all(metadata.get(k) == v for k, v in META.items()),
            "qa_capability_invalid")
    libs = [line.strip().lstrip("/") for line in file_list.splitlines()
            if line.strip().lstrip("/").startswith("lib/")
            and not line.strip().endswith("/")]
    matches = [re.fullmatch(r"lib/([^/]+)/[^/]+\.so", line) for line in libs]
    require(bool(libs) and all(matches), "abi_inventory_invalid")
    abis = sorted({match.group(1) for match in matches})
    require("arm64-v8a" in abis
            and set(abis) <= {"arm64-v8a", "armeabi-v7a", "x86_64"},
            "abi_inventory_invalid")
    compile_sdk = root.get("platformBuildVersionCode", "")
    require(all(re.fullmatch(r"[0-9]{1,3}", item.strip()) for item in
                (compile_sdk, min_sdk, target_sdk, version_code))
            and bool(version_name.strip()) and len(version_name.strip()) <= 80,
            "sdk_or_version_invalid")
    minimum, target, compiled = int(min_sdk), int(target_sdk), int(compile_sdk)
    require(21 <= minimum <= target <= compiled <= 100, "sdk_or_version_invalid")
    return {"applicationId": APP_ID, "applicationLabel": "Shop QA", "abis": abis,
            "minSdk": minimum, "targetSdk": target, "compileSdk": compiled,
            "versionCode": int(version_code), "versionName": version_name.strip()}


def excludes(root):
    children = list(root)
    return (len(children) == len(DOMAINS)
            and all(child.tag == "exclude" and not list(child)
                    and set(child.attrib) == {"domain", "path"}
                    and child.get("path") == "." for child in children)
            and {child.get("domain") for child in children} == DOMAINS)


def compiled_backup_refs(tree, table):
    seen = {}
    current_element = None
    element_indent = -1
    applications = 0
    for line in tree.splitlines():
        element = re.fullmatch(r"( *)E: ([A-Za-z_][A-Za-z0-9_.:-]*) \(line=[0-9]+\)\s*", line)
        if element:
            current_element = element.group(2)
            element_indent = len(element.group(1))
            applications += current_element == "application"
            continue
        if not any(name in line for name in ("allowBackup", "fullBackupContent", "dataExtractionRules")):
            continue
        attr = re.fullmatch(
            r"( *)A: http://schemas\.android\.com/apk/res/android:"
            r"(allowBackup|fullBackupContent|dataExtractionRules)"
            r"\(0x[0-9a-fA-F]{8}\)=(false|@(?:ref/)?0x[0-9a-fA-F]{8})"
            r'(?: \(Raw: "[^"]*"\))?\s*', line)
        require(attr is not None and current_element == "application"
                and len(attr.group(1)) > element_indent
                and attr.group(2) not in seen, "compiled_manifest_reference_invalid")
        seen[attr.group(2)] = attr.group(3).lower()
    require(applications == 1 and set(seen) == {
        "allowBackup", "fullBackupContent", "dataExtractionRules"
    } and seen["allowBackup"] == "false", "compiled_manifest_reference_invalid")
    ids = {}
    values = {}
    package = None
    selected_package = None
    active = None
    for line in table.splitlines():
        p = re.fullmatch(r"\s*Package name=([A-Za-z_][A-Za-z0-9_.]*) id=(?:0x)?[0-9a-fA-F]+\s*", line)
        if p:
            package = p.group(1)
            active = None
            continue
        require("Package name=" not in line, "backup_resource_package_invalid")
        resource = re.fullmatch(
            r"\s*resource 0x([0-9a-fA-F]{8}) xml/"
            r"(shop_backup_rules|shop_data_extraction_rules)"
            r"(?: (?:PUBLIC|_PRIVATE_))?\s*", line)
        require(resource is not None
                or not line.lstrip().startswith("resource ")
                or not any("xml/" + name in line for name in
                           ("shop_backup_rules", "shop_data_extraction_rules")),
                "backup_resource_malformed")
        if resource:
            name = resource.group(2)
            require(package in RESOURCE_PACKAGES
                    and (selected_package is None or package == selected_package)
                    and name not in ids
                    and resource.group(1).lower() not in ids.values(),
                    "backup_resource_ambiguous")
            selected_package = package
            ids[name] = resource.group(1).lower()
            values[name] = 0
            active = name
            continue
        if line.lstrip().startswith(("resource ", "type ")):
            active = None
            continue
        if active is not None and line.lstrip().startswith("("):
            match = re.fullmatch(
                r"\s+\(\) \(file\) (res/xml/[A-Za-z0-9_]+\.xml) type=XML"
                r"(?: src=[^\r\n]+)?\s*", line)
            require(match is not None
                    and match.group(1) == f"res/xml/{active}.xml"
                    and values[active] == 0, "backup_resource_file_invalid")
            values[active] = 1
    require(set(ids) == {"shop_backup_rules", "shop_data_extraction_rules"}
            and all(values[name] == 1 for name in ids), "backup_resource_missing")
    require(seen["fullBackupContent"] in {
        f"@0x{ids['shop_backup_rules']}", f"@ref/0x{ids['shop_backup_rules']}"
    } and seen["dataExtractionRules"] in {
        f"@0x{ids['shop_data_extraction_rules']}",
        f"@ref/0x{ids['shop_data_extraction_rules']}"
    }, "compiled_manifest_reference_invalid")
    return ids, selected_package


def check_backup(manifest, legacy_text, modern_text, xmltree, table):
    app = parse_xml(manifest, "backup_manifest_invalid").find("application")
    require(app is not None and app.get(ANDROID + "allowBackup") == "false",
            "backup_flag_invalid")
    ids, package = compiled_backup_refs(xmltree, table)
    for field, name in (("fullBackupContent", "shop_backup_rules"),
                        ("dataExtractionRules", "shop_data_extraction_rules")):
        value = app.get(ANDROID + field)
        require(value in {f"@xml/{name}", f"@{package}:xml/{name}",
                          f"@0x{ids[name]}", f"@ref/0x{ids[name]}"},
                "backup_reference_invalid")
    legacy = parse_xml(legacy_text, "backup_legacy_invalid")
    require(legacy.tag == "full-backup-content" and not legacy.attrib
            and excludes(legacy), "backup_legacy_invalid")
    modern = parse_xml(modern_text, "backup_modern_invalid")
    modes = list(modern)
    require(modern.tag == "data-extraction-rules" and not modern.attrib
            and len(modes) == 2
            and {mode.tag for mode in modes} == {"cloud-backup", "device-transfer"}
            and all(not mode.attrib and excludes(mode) for mode in modes),
            "backup_modern_invalid")


def check_signer(text):
    matches = re.findall(r"^Signer #(\d+) certificate SHA-256 digest: ([0-9a-fA-F]{64})$",
                         text, re.MULTILINE)
    subjects = re.findall(r"^Signer #(\d+) certificate DN: ([^\r\n]{1,512})$",
                          text, re.MULTILINE)
    require(len(matches) == 1 and matches[0][0] == "1"
            and len(subjects) == 1 and subjects[0][0] == "1"
            and re.search(r"(?:^|,\s*)CN=Android Debug(?:,|$)", subjects[0][1]) is not None,
            "debug_signer_invalid")
    return matches[0][1].lower()


def verify(apk, build_context, sdk_root, output, env):
    require(apk.name == "app-qa-debug.apk", "apk_name_invalid")
    file_ok(apk, 250 * 1024 * 1024)
    file_ok(build_context, 1024 * 1024)
    require(not output.exists() and not output.is_symlink(), "output_exists")
    try:
        report = json.loads(build_context.read_text(encoding="utf-8"))
    except (ValueError, UnicodeDecodeError):
        raise Refusal("producer_context_invalid") from None
    binding = check_context(env, report)
    apk_digest = sha256(apk)
    require(apk_digest == report["apkSha256"], "apk_digest_mismatch")
    inspect_archive(apk)
    sdk = sdk_root.resolve(strict=True)
    analyzer = sdk / "cmdline-tools/latest/bin/apkanalyzer"
    aapt2 = sdk / "build-tools/36.0.0/aapt2"
    apksigner = sdk / "build-tools/36.0.0/apksigner"
    signer_jar = sdk / "build-tools/36.0.0/lib/apksigner.jar"
    props = sdk / "build-tools/36.0.0/source.properties"
    for tool in (analyzer, aapt2, apksigner, signer_jar, props):
        file_ok(tool, 100 * 1024 * 1024)
    manifest = run(analyzer, ["manifest", "print", str(apk)])
    identity = check_identity(
        manifest, run(analyzer, ["files", "list", str(apk)]),
        run(analyzer, ["manifest", "application-id", str(apk)]),
        run(analyzer, ["manifest", "min-sdk", str(apk)]),
        run(analyzer, ["manifest", "target-sdk", str(apk)]),
        run(analyzer, ["manifest", "version-code", str(apk)]),
        run(analyzer, ["manifest", "version-name", str(apk)]))
    check_backup(
        manifest,
        run(analyzer, ["resources", "xml", "--file", "/res/xml/shop_backup_rules.xml", str(apk)]),
        run(analyzer, ["resources", "xml", "--file", "/res/xml/shop_data_extraction_rules.xml", str(apk)]),
        run(aapt2, ["dump", "xmltree", str(apk), "--file", "AndroidManifest.xml"]),
        run(aapt2, ["dump", "resources", str(apk)]))
    cert = check_signer(run(apksigner, ["verify", "--verbose", "--print-certs", str(apk)]))
    receipt = {
        "schema": "supermega.shop_normal_apk_admission.v1",
        "status": "PASS",
        "sourceBinding": "fixed_workflow_pin_and_producer_report",
        "sourceSha": SOURCE_SHA, "sourceTree": SOURCE_TREE, "nativeTree": NATIVE_TREE,
        **binding,
        "apkSha256": apk_digest, "apkBytes": apk.stat().st_size,
        "buildContextSha256": sha256(build_context), "identity": identity,
        "compiledBackupPolicyChecked": True,
        "signing": {"classification": "android_debug", "certificateSha256": cert,
                    "productionSigned": False, "signatureVerified": True},
        "androidTools": {"apkanalyzerSha256": sha256(analyzer), "aapt2Sha256": sha256(aapt2),
                         "apksignerSha256": sha256(apksigner),
                         "apksignerJarSha256": sha256(signer_jar),
                         "buildToolsPropertiesSha256": sha256(props)},
        "internalOnly": True, "promotionEligible": False, "installedQa": False,
        "offlineQa": False, "hardwareQa": False, "merchantQa": False,
    }
    with output.open("x", encoding="utf-8") as stream:
        json.dump(receipt, stream, sort_keys=True, separators=(",", ":"))
        stream.write("\n")
    return receipt


def main():
    if sys.argv[1:] == ["--self-test"]:
        self_test()
        print("shop_normal_apk_self_test:PASS")
        return 0
    parser = argparse.ArgumentParser()
    parser.add_argument("--apk", required=True, type=Path)
    parser.add_argument("--build-context", required=True, type=Path)
    parser.add_argument("--sdk-root", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    try:
        result = verify(args.apk, args.build_context, args.sdk_root, args.output, os.environ)
    except (Refusal, OSError) as error:
        print(error if isinstance(error, Refusal) else "admission_io_failed", file=sys.stderr)
        return 1
    print(f"shop_normal_apk_admitted:{result['apkSha256']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
