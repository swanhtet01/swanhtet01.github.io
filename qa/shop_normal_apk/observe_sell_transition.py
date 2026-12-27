#!/usr/bin/env python3
"""Observe one bounded, sanitized installed-QA Sell transition."""

import argparse
import json
import queue
import re
import signal
import subprocess
import threading
import time
import xml.etree.ElementTree as ET
from pathlib import Path

SCHEMA = "supermega.shop_normal_apk_sell_transition.v1"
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


CONFIRM_MARKER = "SUPERMEGA_SHOP_STARTUP_STAGE_V1:start_confirmed:0"
SELL_LABEL = "Sell\nTab 2 of 5"
MAX_XML_BYTES = 1024 * 1024
ACCEPTANCE_LIMIT_MS = 60_000
DIAGNOSTIC_LIMIT_MS = 75_000
ARM_LIMIT_MS = 120_000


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
    exact = 0
    unavailable = 0
    for node in root.iter("node"):
        label = node.get("content-desc", "")
        if label == SELL_LABEL:
            if node.get("enabled") == "true" and node.get("clickable") == "true":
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
    if state in {"wrong_or_unavailable", "ambiguous", "invalid"}:
        return state
    return "missing_transition"


def base_report(binding):
    return {
        "schema": SCHEMA,
        "status": "FAIL",
        "classification": "missing_transition",
        "sourceRunId": binding["runId"],
        "sourceSha": binding["sourceSha"],
        "apkSha256": binding["apkSha256"],
        "signerCertificateSha256": binding["signerCertificateSha256"],
        "applicationId": APP_ID,
        "acceptanceLimitMs": ACCEPTANCE_LIMIT_MS,
        "diagnosticLimitMs": DIAGNOSTIC_LIMIT_MS,
        "confirmationObserved": False,
        "firstEnabledSellElapsedMs": None,
        "lastMatchState": "not_present",
        "sampleCount": 0,
        "exactMatchCount": 0,
        "wrongOrUnavailableCount": 0,
        "rawUiRetained": False,
        "promotionEligible": False,
    }


def write_report(path, report):
    target = Path(path)
    target.write_text(
        json.dumps(report, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )


def run_bounded(command, timeout):
    try:
        result = subprocess.run(
            command,
            capture_output=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    if result.returncode != 0 or len(result.stdout) > MAX_XML_BYTES:
        return None
    return result.stdout


def app_foreground():
    raw = run_bounded(["adb", "shell", "dumpsys", "window", "windows"], 5)
    if raw is None or len(raw) > 262_144:
        return False
    try:
        source = raw.decode("utf-8", errors="strict")
    except UnicodeError:
        return False
    return APP_ID in source and (
        "mCurrentFocus" in source or "mFocusedApp" in source
    )


def capture_hierarchy():
    if not app_foreground():
        return None
    return run_bounded(
        ["adb", "exec-out", "uiautomator", "dump", "/dev/tty"],
        8,
    )


def log_reader(process, messages):
    assert process.stdout is not None
    try:
        for raw in iter(process.stdout.readline, b""):
            try:
                line = raw.decode("utf-8", errors="strict").strip()
            except UnicodeError:
                continue
            if line == CONFIRM_MARKER:
                messages.put("confirmed")
                return
    finally:
        messages.put("closed")


def observe(binding, output):
    report = base_report(binding)
    messages = queue.Queue()
    process = None
    try:
        process = subprocess.Popen(
            ["adb", "logcat", "-v", "raw", "flutter:I", "*:S"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
        )
        thread = threading.Thread(
            target=log_reader,
            args=(process, messages),
            daemon=True,
        )
        thread.start()
        arm_deadline = time.monotonic() + ARM_LIMIT_MS / 1000
        confirmed = False
        while time.monotonic() < arm_deadline:
            if _TERMINATE_REQUESTED.is_set():
                report["classification"] = "terminated"
                write_report(output, report)
                return 1
            try:
                message = messages.get(timeout=0.5)
            except queue.Empty:
                continue
            if message == "confirmed":
                confirmed = True
                break
            if message == "closed":
                break
        if not confirmed:
            report["classification"] = "confirmation_missing"
            write_report(output, report)
            return 1
        report["confirmationObserved"] = True
        confirmed_at = time.monotonic()
        deadline = confirmed_at + DIAGNOSTIC_LIMIT_MS / 1000
        while time.monotonic() <= deadline:
            if _TERMINATE_REQUESTED.is_set():
                report["classification"] = "terminated"
                write_report(output, report)
                return 1
            raw = capture_hierarchy()
            if raw is not None:
                state, exact, unavailable = classify_hierarchy(raw)
                elapsed_ms = int((time.monotonic() - confirmed_at) * 1000)
                report["sampleCount"] += 1
                report["lastMatchState"] = state
                report["exactMatchCount"] += exact
                report["wrongOrUnavailableCount"] += unavailable
                if state == "exact_enabled_clickable":
                    classification = classify_result(state, elapsed_ms)
                    report["classification"] = classification
                    report["firstEnabledSellElapsedMs"] = elapsed_ms
                    report["status"] = (
                        "PASS" if classification == "within_limit" else "FAIL"
                    )
                    write_report(output, report)
                    return 0 if report["status"] == "PASS" else 1
                if state in {"ambiguous", "invalid"}:
                    report["classification"] = state
                    write_report(output, report)
                    return 1
            time.sleep(0.5)
        report["classification"] = classify_result(
            report["lastMatchState"],
            DIAGNOSTIC_LIMIT_MS,
        )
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
      <node content-desc="Sell&#10;Tab 2 of 5" enabled="true" clickable="true"/>
    </hierarchy>"""
    disabled = b"""<hierarchy>
      <node content-desc="Sell&#10;Tab 2 of 5" enabled="false" clickable="true"/>
    </hierarchy>"""
    wrong = b"""<hierarchy>
      <node content-desc="Sell&#10;Tab 3 of 5" enabled="true" clickable="true"/>
    </hierarchy>"""
    missing = b"""<hierarchy><node content-desc="Today" enabled="true"
      clickable="true"/></hierarchy>"""
    return all((
        signal_requested,
        clean_stop,
        forced_stop,
        classify_hierarchy(exact) == ("exact_enabled_clickable", 1, 0),
        classify_hierarchy(disabled) == ("wrong_or_unavailable", 0, 1),
        classify_hierarchy(wrong) == ("wrong_or_unavailable", 0, 1),
        classify_hierarchy(missing) == ("not_present", 0, 0),
        classify_hierarchy(b"not xml") == ("invalid", 0, 0),
        classify_result("exact_enabled_clickable", 60_000) == "within_limit",
        classify_result("exact_enabled_clickable", 60_001) == "late_transition",
        classify_result("not_present", 75_000) == "missing_transition",
        classify_result("wrong_or_unavailable", 75_000)
            == "wrong_or_unavailable",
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
    if not binding_ok(binding):
        raise ValueError("binding_invalid")
    return observe(binding, args.output)


if __name__ == "__main__":
    raise SystemExit(main())
