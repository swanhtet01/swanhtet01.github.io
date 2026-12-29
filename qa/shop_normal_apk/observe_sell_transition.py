#!/usr/bin/env python3
"""Observe one bounded, sanitized installed-QA Sell transition."""

import argparse
import json
import os
import queue
import re
import selectors
import signal
import subprocess
import sys
import threading
import time
import xml.etree.ElementTree as ET
from pathlib import Path

SCHEMA = "supermega.shop_normal_apk_sell_transition.v2"
APP_ID = "dev.supermega.supermega_shop.qa"
_TERMINATE_REQUESTED = threading.Event()


def request_termination(_signum, _frame):
    _TERMINATE_REQUESTED.set()


def stop_child(process):
    if process is None or process.poll() is not None:
        return
    process.terminate()
    try:
        process.wait(timeout=3)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait(timeout=3)


MARKER = "SUPERMEGA_SHOP_STARTUP_STAGE_V1:start_confirmed:"
SELL_LABEL = "Sell\nTab 2 of 5"
MAX_XML_BYTES = 1024 * 1024
DEVICE_XML_PATH = "/sdcard/shop-sell-transition.xml"
ACCEPTANCE_LIMIT_MS = 60_000
DIAGNOSTIC_LIMIT_MS = 75_000
ARM_LIMIT_MS = 120_000


def marker_elapsed_ms(line):
    if not line.startswith(MARKER):
        return None
    elapsed = line[len(MARKER) :]
    if not re.fullmatch(r"0|[1-9][0-9]{0,5}", elapsed):
        return None
    ms = int(elapsed)
    return ms if ms <= ARM_LIMIT_MS else None


def witness_ms(confirmation_us, witness_us):
    if witness_us < confirmation_us:
        raise ValueError("clock_invalid")
    return (witness_us - confirmation_us + 999) // 1000


def binding_ok(value):
    return (
        type(value) is dict
        and value.get("schema") == "supermega.shop_normal_apk_binding.v1"
        and value.get("status") == "PASS"
        and value.get("applicationId") == APP_ID
        and value.get("internalOnly") is True
        and value.get("promotionEligible") is False
        and value.get("merchantQa") is False
        and isinstance(value.get("runId"), str)
        and re.fullmatch(r"[1-9][0-9]{0,18}", value["runId"]) is not None
        and isinstance(value.get("sourceSha"), str)
        and re.fullmatch(r"[0-9a-f]{40}", value["sourceSha"]) is not None
        and all(
            isinstance(value.get(key), str)
            and re.fullmatch(r"[0-9a-f]{64}", value[key]) is not None
            for key in ("apkSha256", "signerCertificateSha256")
        )
    )


def classify_hierarchy(raw):
    if not isinstance(raw, (bytes, bytearray)) or not raw or len(raw) > MAX_XML_BYTES:
        return "invalid", 0, 0
    try:
        source = bytes(raw).decode("utf-8", errors="strict")
        start = source.find("<?xml")
        if start < 0:
            start = source.find("<hierarchy")
        if start < 0:
            return "invalid", 0, 0
        end = source.find("</hierarchy>", start)
        if end < 0:
            return "invalid", 0, 0
        end += len("</hierarchy>")
        root = ET.fromstring(source[start:end])
    except (UnicodeError, ET.ParseError):
        return "invalid", 0, 0
    if root.tag != "hierarchy":
        return "invalid", 0, 0
    nodes = tuple(root.iter("node"))
    if not any(node.get("package") == APP_ID for node in nodes):
        return "foreign_hierarchy", 0, 0
    exact = 0
    unavailable = 0
    for node in nodes:
        label = node.get("content-desc", "")
        if label == SELL_LABEL:
            if (
                node.get("package") == APP_ID
                and node.get("enabled") == "true"
                and node.get("clickable") == "true"
            ):
                exact += 1
            else:
                unavailable += 1
        elif label.startswith("Sell") or label.startswith("ရောင်းရန်"):
            unavailable += 1
    if exact == 1:
        return "exact_enabled_clickable", exact, unavailable
    if exact > 1:
        return "ambiguous", exact, unavailable
    if unavailable:
        return "wrong_or_unavailable", 0, unavailable
    return "not_present", 0, 0


def classify_result(state, elapsed_ms):
    if state == "exact_enabled_clickable":
        return "within_limit" if elapsed_ms <= ACCEPTANCE_LIMIT_MS else "late_transition"
    if state in {"wrong_or_unavailable", "ambiguous"}:
        return state
    if state == "not_present":
        return "missing_transition"
    return "observer_failure"


def classify_deadline(report):
    if report["sampleCount"] == 0:
        return "observer_failure"
    return classify_result(report["lastMatchState"], DIAGNOSTIC_LIMIT_MS)


def base_report(binding):
    return {
        "schema": SCHEMA,
        "status": "FAIL",
        "classification": "observer_failure",
        "sourceRunId": binding["runId"],
        "sourceSha": binding["sourceSha"],
        "apkSha256": binding["apkSha256"],
        "signerCertificateSha256": binding["signerCertificateSha256"],
        "applicationId": APP_ID,
        "acceptanceLimitMs": ACCEPTANCE_LIMIT_MS,
        "diagnosticLimitMs": DIAGNOSTIC_LIMIT_MS,
        "confirmationObserved": False,
        "firstEnabledSellElapsedMs": None,
        "lastMatchState": "no_valid_sample",
        "lastTransportState": "not_started",
        "captureAttemptCount": 0,
        "sampleCount": 0,
        "exactMatchCount": 0,
        "wrongOrUnavailableCount": 0,
        "foregroundProbeFailureCount": 0,
        "foregroundMismatchCount": 0,
        "pidProbeFailureCount": 0,
        "dumpCommandFailureCount": 0,
        "streamCommandFailureCount": 0,
        "cleanupFailureCount": 0,
        "emptyXmlCount": 0,
        "invalidXmlCount": 0,
        "foreignHierarchyCount": 0,
        "rawUiRetained": False,
        "promotionEligible": False,
    }


def write_report(path, report):
    target = Path(path)
    target.write_text(
        json.dumps(report, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )


def run_bounded(command, timeout, max_bytes=MAX_XML_BYTES):
    if (
        not isinstance(command, (list, tuple))
        or not command
        or not isinstance(timeout, (int, float))
        or timeout <= 0
        or not isinstance(max_bytes, int)
        or max_bytes < 1
        or max_bytes > MAX_XML_BYTES
    ):
        return "command_failure", b""
    process = None
    selector = selectors.DefaultSelector()
    stdout = bytearray()
    stderr_bytes = 0
    status = "ok"
    deadline = time.monotonic() + timeout
    try:
        process = subprocess.Popen(
            command,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        assert process.stdout is not None and process.stderr is not None
        selector.register(process.stdout, selectors.EVENT_READ, "stdout")
        selector.register(process.stderr, selectors.EVENT_READ, "stderr")
        while selector.get_map():
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                status = "command_failure"
                break
            events = selector.select(min(remaining, 0.25))
            for key, _ in events:
                current_size = (
                    len(stdout) if key.data == "stdout" else stderr_bytes
                )
                remaining_capacity = max_bytes + 1 - current_size
                if remaining_capacity <= 0:
                    status = "oversize"
                    break
                try:
                    chunk = os.read(
                        key.fileobj.fileno(),
                        min(65536, remaining_capacity),
                    )
                except OSError:
                    status = "command_failure"
                    break
                if not chunk:
                    selector.unregister(key.fileobj)
                    continue
                if key.data == "stdout":
                    stdout.extend(chunk)
                    if len(stdout) > max_bytes:
                        status = "oversize"
                        break
                else:
                    stderr_bytes += len(chunk)
                    if stderr_bytes > max_bytes:
                        status = "oversize"
                        break
            if status != "ok":
                break
        if status == "ok":
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                status = "command_failure"
            else:
                try:
                    process.wait(timeout=remaining)
                except subprocess.TimeoutExpired:
                    status = "command_failure"
        if status == "ok" and process.returncode != 0:
            status = "command_failure"
    except (OSError, ValueError):
        status = "command_failure"
    finally:
        selector.close()
        if process is not None:
            if status != "ok":
                stop_child(process)
            for pipe in (process.stdout, process.stderr):
                if pipe is not None:
                    pipe.close()
    if status != "ok":
        return status, b""
    return "ok", bytes(stdout)


def foreground_status(run=run_bounded):
    status, raw = run(
        ["adb", "shell", "dumpsys", "window", "windows"],
        5,
        262_144,
    )
    if status != "ok":
        return "foreground_probe_failure"
    try:
        source = raw.decode("utf-8", errors="strict")
    except UnicodeError:
        return "foreground_probe_failure"
    component = re.compile(
        r"(?<![A-Za-z0-9._])" + re.escape(APP_ID) + r"/"
    )
    focused = any(
        ("mCurrentFocus=" in line or "mFocusedApp=" in line)
        and component.search(line) is not None
        for line in source.splitlines()
    )
    if not focused:
        return "foreground_mismatch"
    status, raw = run(["adb", "shell", "pidof", APP_ID], 5, 128)
    if status != "ok":
        return "pid_probe_failure"
    try:
        pids = raw.decode("ascii", errors="strict").strip().split()
    except UnicodeError:
        return "pid_probe_failure"
    if not pids or any(re.fullmatch(r"[1-9][0-9]{0,9}", pid) is None for pid in pids):
        return "pid_probe_failure"
    return "ok"


def cleanup_device_xml(run=run_bounded):
    status, _ = run(
        ["adb", "shell", "rm", "-f", DEVICE_XML_PATH],
        5,
        4096,
    )
    return status == "ok"


def capture_hierarchy(run=run_bounded):
    initial_cleanup_ok = cleanup_device_xml(run)
    state = "cleanup_failure"
    raw = None
    probe_state = "not_run"
    try:
        if not initial_cleanup_ok:
            return state, raw, probe_state
        # dumpsys/pidof are diagnostic counters only. The current hierarchy and
        # exact node package remain the acceptance authority.
        probe_state = foreground_status(run)
        status, _ = run(
            [
                "adb",
                "shell",
                "uiautomator",
                "dump",
                "--compressed",
                DEVICE_XML_PATH,
            ],
            10,
            4096,
        )
        if status != "ok":
            state = "dump_command_failure"
        else:
            status, raw = run(
                ["adb", "exec-out", "cat", DEVICE_XML_PATH],
                5,
                MAX_XML_BYTES,
            )
            if status != "ok":
                state = "stream_command_failure"
                raw = None
            elif not raw:
                state = "empty_xml"
                raw = None
            else:
                state = "captured"
    finally:
        if not cleanup_device_xml(run):
            return "cleanup_failure", None, probe_state
    return state, raw, probe_state


def context_ok(binding, env):
    return (
        env.get("GITHUB_HEAD_REF") == "codex/postgres17-provenance-integration-20261031"
        and binding["sourceSha"] == env.get("SHOP_SOURCE_SHA")
        and binding["runId"] == env.get("GITHUB_RUN_ID")
        and binding.get("sourceTree") == env.get("SHOP_SOURCE_TREE")
        and bool(re.fullmatch("[0-9a-f]{40}", binding.get("sourceTree") or ""))
    )


def current_pid():
    state, raw = run_bounded(["adb", "shell", "pidof", APP_ID], 3, 128)
    if state == "ok" and re.fullmatch(rb"[1-9][0-9]{0,8}", raw.strip()):
        return raw.strip().decode("ascii")
    return None


def confirmation_error(message):
    if message == "closed":
        return "stream_closed"
    if message is None:
        return "confirmation_timeout"
    if current_pid() != message[2]:
        return "pid_mismatch"
    return None


def log_reader(process, messages, challenge):
    confirmed = False
    frame_tick = None
    frame_invalid = False
    armed = False
    try:
        while raw := process.stdout.readline(512):
            if not raw.endswith(b"\n"):
                while raw and not raw.endswith(b"\n"):
                    raw = process.stdout.readline(512)
                continue
            match = re.fullmatch(
                rb" *([0-9]{1,12})\.([0-9]{6}) +([1-9][0-9]{0,8}) +[0-9]+ +I +(ShopArm|flutter) *: ([ -~]+)\r?\n", raw)
            if not match:
                continue
            sec, frac, pid, tag, payload = (x.decode("ascii") for x in match.groups())
            tick = int(sec) * 1000000 + int(frac)
            if not armed and tag == "ShopArm" and payload == challenge:
                armed = True
                arm_tick = tick
                messages.put("armed")
            elif armed and tag == "flutter" and marker_elapsed_ms(payload) is not None:
                if confirmed or tick < arm_tick:
                    messages.put("invalid")
                    return
                confirmed = True
                start_tick, start_pid = tick, pid
                messages.put(("confirmed", tick, pid))
            elif confirmed and tag == "flutter" and payload.startswith("SUPERMEGA_SHOP_SELL_FRAME"):
                if (pid != start_pid or payload != "SUPERMEGA_SHOP_SELL_FRAME_V1"
                        or frame_tick is not None or tick < start_tick
                        or tick - start_tick > DIAGNOSTIC_LIMIT_MS * 1000):
                    frame_invalid = True
                else:
                    frame_tick = tick
            elif confirmed and tag == "ShopArm" and payload == challenge + "_end":
                # Same device monotonic log clock. A Flutter frame is diagnostic
                # only and never replaces the independent enabled hierarchy.
                if not frame_invalid and frame_tick is not None and start_tick <= frame_tick <= tick:
                    messages.put(("end", tick, witness_ms(start_tick, frame_tick)))
                else:
                    messages.put(("end", tick))
                return
    finally:
        messages.put("closed")


def observe(binding, output):
    report = base_report(binding)
    messages = queue.Queue()
    process = None
    try:
        challenge = os.urandom(16).hex()
        process = subprocess.Popen(
            ["adb", "logcat", "-v", "threadtime", "-v", "monotonic", "-v", "usec", "ShopArm:I", "flutter:I", "*:S"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
        )
        thread = threading.Thread(
            target=log_reader,
            args=(process, messages, challenge),
            daemon=True,
        )
        thread.start()
        status, _ = run_bounded(["adb", "shell", "log", "-p", "i", "-t", "ShopArm", challenge], 2, 128)
        try:
            ack = messages.get(timeout=2)
        except queue.Empty:
            ack = None
        if status != "ok" or ack != "armed" or process.poll() is not None:
            report["classification"] = "stream_closed" if ack == "closed" else "arm_failed"
            write_report(output, report)
            return 1
        with Path("exact/sell-observer.ready").open("x", encoding="ascii") as ready:
            ready.write("READY\n")
        arm_deadline = time.monotonic() + ARM_LIMIT_MS / 1000
        message = None
        while time.monotonic() < arm_deadline:
            if _TERMINATE_REQUESTED.is_set():
                report["classification"] = "terminated"
                write_report(output, report)
                return 1
            try:
                message = messages.get(timeout=0.5)
            except queue.Empty:
                continue
            break
        error = confirmation_error(message)
        if error:
            report["classification"] = error
            write_report(output, report)
            return 1
        _, confirmation_us, pid = message
        report["confirmationObserved"] = True
        deadline = time.monotonic() + DIAGNOSTIC_LIMIT_MS / 1000
        while time.monotonic() <= deadline:
            if _TERMINATE_REQUESTED.is_set():
                report["classification"] = "terminated"
                write_report(output, report)
                return 1
            capture_state, raw, probe_state = capture_hierarchy()
            if current_pid() != pid:
                report["classification"] = "pid_changed"
                write_report(output, report)
                return 1
            report["captureAttemptCount"] += 1
            report["lastTransportState"] = capture_state
            probe_counter = {
                "foreground_probe_failure": "foregroundProbeFailureCount",
                "foreground_mismatch": "foregroundMismatchCount",
                "pid_probe_failure": "pidProbeFailureCount",
            }.get(probe_state)
            if probe_counter is not None:
                report[probe_counter] += 1
            if capture_state != "captured":
                counter = {
                    "dump_command_failure": "dumpCommandFailureCount",
                    "stream_command_failure": "streamCommandFailureCount",
                    "cleanup_failure": "cleanupFailureCount",
                    "empty_xml": "emptyXmlCount",
                }.get(capture_state)
                if counter is not None:
                    report[counter] += 1
                if capture_state == "cleanup_failure":
                    report["classification"] = "observer_failure"
                    write_report(output, report)
                    return 1
                time.sleep(0.5)
                continue
            state, exact, unavailable = classify_hierarchy(raw)
            if state == "invalid":
                report["invalidXmlCount"] += 1
                time.sleep(0.5)
                continue
            if state == "foreign_hierarchy":
                report["foreignHierarchyCount"] += 1
                time.sleep(0.5)
                continue
            report["sampleCount"] += 1
            report["lastMatchState"] = state
            report["exactMatchCount"] += exact
            report["wrongOrUnavailableCount"] += unavailable
            if state == "exact_enabled_clickable":
                # Bound the sample from above on the device's log clock.
                status, _ = run_bounded(["adb", "shell", "log", "-p", "i", "-t",
                                         "ShopArm", challenge + "_end"], 2, 128)
                try:
                    end = messages.get(timeout=2)
                except queue.Empty:
                    end = None
                if (status != "ok" or not isinstance(end, tuple) or end[0] != "end"
                        or end[1] < confirmation_us or current_pid() != pid):
                    report["classification"] = "stream_closed" if end == "closed" else "witness_unbound"
                    write_report(output, report)
                    return 1
                if len(end) == 3:
                    report["sellFlutterFrameLogElapsedMs"] = end[2]
                elapsed_ms = witness_ms(confirmation_us, end[1])
                classification = classify_result(state, elapsed_ms)
                report["classification"] = classification
                report["firstEnabledSellElapsedMs"] = elapsed_ms
                report["status"] = (
                    "PASS" if classification == "within_limit" else "FAIL"
                )
                write_report(output, report)
                return 0 if report["status"] == "PASS" else 1
            if state == "ambiguous":
                report["classification"] = state
                write_report(output, report)
                return 1
            time.sleep(0.5)
        report["classification"] = classify_deadline(report)
        write_report(output, report)
        return 1
    finally:
        stop_child(process)


class _FakeChild:
    def __init__(self, *, timeout_once=False):
        self.running = True
        self.timeout_once = timeout_once
        self.terminated = False
        self.killed = False
        self.waits = 0

    def poll(self):
        return None if self.running else 0

    def terminate(self):
        self.terminated = True

    def kill(self):
        self.killed = True
        self.running = False

    def wait(self, timeout):
        self.waits += 1
        if self.timeout_once and self.waits == 1:
            raise subprocess.TimeoutExpired("adb logcat", timeout)
        self.running = False
        return 0


def self_test():
    _TERMINATE_REQUESTED.clear()
    request_termination(signal.SIGTERM, None)
    signal_requested = _TERMINATE_REQUESTED.is_set()
    _TERMINATE_REQUESTED.clear()
    child = _FakeChild()
    stop_child(child)
    clean_stop = child.terminated and not child.killed and child.waits == 1
    stubborn = _FakeChild(timeout_once=True)
    stop_child(stubborn)
    forced_stop = stubborn.terminated and stubborn.killed and stubborn.waits == 2

    exact = b"""<?xml version="1.0"?><hierarchy>
      <node package="dev.supermega.supermega_shop.qa"
        content-desc="Sell&#10;Tab 2 of 5" enabled="true" clickable="true"/>
    </hierarchy>"""
    disabled = b"""<hierarchy>
      <node package="dev.supermega.supermega_shop.qa"
        content-desc="Sell&#10;Tab 2 of 5" enabled="false" clickable="true"/>
    </hierarchy>"""
    wrong = b"""<hierarchy>
      <node package="dev.supermega.supermega_shop.qa"
        content-desc="Sell&#10;Tab 3 of 5" enabled="true" clickable="true"/>
    </hierarchy>"""
    missing = b"""<hierarchy><node package="dev.supermega.supermega_shop.qa"
      content-desc="Today" enabled="true" clickable="true"/></hierarchy>"""
    foreign = b"""<hierarchy><node package="android"
      content-desc="Sell&#10;Tab 2 of 5" enabled="true" clickable="true"/>
    </hierarchy>"""

    class FakeRun:
        def __init__(self, *, fail=None, xml=exact):
            self.fail = fail
            self.xml = xml
            self.commands = []

        def __call__(self, command, _timeout, _max_bytes=MAX_XML_BYTES):
            self.commands.append(tuple(command))
            if command[1:4] == ["shell", "rm", "-f"]:
                return (
                    ("command_failure", b"")
                    if self.fail == "cleanup"
                    else ("ok", b"")
                )
            if command[1:5] == ["shell", "dumpsys", "window", "windows"]:
                if self.fail == "foreground":
                    return "command_failure", b""
                package = (
                    b"evildev.supermega.supermega_shop.qa/MainActivity"
                    if self.fail == "prefixed"
                    else b"dev.supermega.supermega_shop.qa/MainActivity"
                )
                return (
                    "ok",
                    b"mCurrentFocus=Window{1 u0 " + package + b"}\n",
                )
            if command[1:3] == ["shell", "pidof"]:
                return (
                    ("command_failure", b"")
                    if self.fail == "pid"
                    else ("ok", b"123\n")
                )
            if command[1:4] == ["shell", "uiautomator", "dump"]:
                return (
                    ("command_failure", b"")
                    if self.fail == "dump"
                    else ("ok", b"UI hierarchy dumped")
                )
            if command[1:3] == ["exec-out", "cat"]:
                if self.fail == "stream":
                    return "command_failure", b""
                if self.fail == "empty":
                    return "ok", b""
                return "ok", self.xml
            return "command_failure", b""

    bounded_status, bounded_output = run_bounded(
        [sys.executable, "-c", "print('bounded')"],
        5,
        1024,
    )
    oversize_status, oversize_output = run_bounded(
        [
            sys.executable,
            "-c",
            "import sys; sys.stdout.buffer.write(b'x' * 8192)",
        ],
        5,
        1024,
    )
    stderr_oversize_status, stderr_oversize_output = run_bounded(
        [
            sys.executable,
            "-c",
            "import sys; sys.stderr.buffer.write(b'x' * 8192)",
        ],
        5,
        1024,
    )
    success_run = FakeRun()
    capture_state, captured, success_probe = capture_hierarchy(success_run)
    cleanup_calls = [
        command
        for command in success_run.commands
        if command[1:4] == ("shell", "rm", "-f")
    ]
    dump_failure_run = FakeRun(fail="dump")
    dump_state, _, dump_probe = capture_hierarchy(dump_failure_run)
    dump_cleanup_calls = [
        command
        for command in dump_failure_run.commands
        if command[1:4] == ("shell", "rm", "-f")
    ]
    empty_run = FakeRun(fail="empty")
    empty_state, _, empty_probe = capture_hierarchy(empty_run)
    foreground_run = FakeRun(fail="foreground")
    foreground_state, foreground_xml, foreground_probe = capture_hierarchy(foreground_run)
    prefixed_run = FakeRun(fail="prefixed")
    prefixed_state, prefixed_xml, prefixed_probe = capture_hierarchy(prefixed_run)
    binding = {
        "schema": "supermega.shop_normal_apk_binding.v1",
        "status": "PASS",
        "applicationId": APP_ID,
        "internalOnly": True,
        "promotionEligible": False,
        "merchantQa": False,
        "runId": "1",
        "sourceSha": "a" * 40,
        "apkSha256": "b" * 64,
        "signerCertificateSha256": "c" * 64,
    }
    no_sample = base_report(binding)
    valid_missing = base_report(binding)
    valid_missing["sampleCount"] = 1
    valid_missing["lastMatchState"] = "not_present"
    return all((
        signal_requested,
        clean_stop,
        forced_stop,
        classify_hierarchy(exact) == ("exact_enabled_clickable", 1, 0),
        classify_hierarchy(disabled) == ("wrong_or_unavailable", 0, 1),
        classify_hierarchy(wrong) == ("wrong_or_unavailable", 0, 1),
        classify_hierarchy(missing) == ("not_present", 0, 0),
        classify_hierarchy(foreign) == ("foreign_hierarchy", 0, 0),
        classify_hierarchy(b"not xml") == ("invalid", 0, 0),
        classify_result("exact_enabled_clickable", 60_000) == "within_limit",
        classify_result("exact_enabled_clickable", 60_001) == "late_transition",
        classify_deadline(no_sample) == "observer_failure",
        classify_deadline(valid_missing) == "missing_transition",
        capture_state == "captured"
        and captured == exact
        and success_probe == "ok",
        len(cleanup_calls) == 2,
        dump_state == "dump_command_failure" and dump_probe == "ok",
        len(dump_cleanup_calls) == 2,
        empty_state == "empty_xml" and empty_probe == "ok",
        foreground_state == "captured"
        and foreground_xml == exact
        and foreground_probe == "foreground_probe_failure",
        prefixed_state == "captured"
        and prefixed_xml == exact
        and prefixed_probe == "foreground_mismatch",
        bounded_status == "ok" and bounded_output == b"bounded\n",
        oversize_status == "oversize" and oversize_output == b"",
        stderr_oversize_status == "oversize"
        and stderr_oversize_output == b"",
    ))


def main():
    _TERMINATE_REQUESTED.clear()
    signal.signal(signal.SIGTERM, request_termination)
    signal.signal(signal.SIGINT, request_termination)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binding")
    parser.add_argument("--output")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        passed = self_test()
        print(json.dumps({"selfTest": "PASS" if passed else "FAIL"}))
        return 0 if passed else 1
    if not args.binding or not args.output:
        parser.error("--binding and --output are required")
    with open(args.binding, "r", encoding="utf-8") as source:
        binding = json.load(source)
    if not binding_ok(binding) or not context_ok(binding, os.environ):
        raise ValueError("binding_invalid")
    return observe(binding, args.output)


if __name__ == "__main__":
    raise SystemExit(main())
