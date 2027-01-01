"""Reduce same-PID Flutter startup logs to fixed, non-sensitive QA stages."""

import argparse
import io
import json
import re
import sys

SCHEMA = "supermega.shop_normal_apk_startup_diagnostic.v1"
PREFIX = "SUPERMEGA_SHOP_STARTUP_STAGE_V1:"
MAX_INPUT_BYTES = 32_768
MAX_ELAPSED_MS = 300_000
STAGES = (
    "start_confirmed",
    "database_reservation_started",
    "database_reserved",
    "database_preparation_started",
    "database_file_check_complete",
    "database_object_created",
    "database_ready",
    "managed_workspace_checked",
    "shop_widget_built",
    "shop_transition_scheduled",
)
MARKER = re.compile(r"^SUPERMEGA_SHOP_STARTUP_STAGE_V1:([a-z_]+):([0-9]{1,6})$")


def binding_ok(binding):
    return (
        type(binding) is dict
        and binding.get("schema") == "supermega.shop_normal_apk_binding.v1"
        and binding.get("status") == "PASS"
        and binding.get("applicationId") == "dev.supermega.supermega_shop.qa"
        and binding.get("internalOnly") is True
        and binding.get("promotionEligible") is False
        and binding.get("merchantQa") is False
        and isinstance(binding.get("runId"), str)
        and re.fullmatch(r"[1-9][0-9]{0,18}", binding["runId"]) is not None
        and isinstance(binding.get("sourceSha"), str)
        and re.fullmatch(r"[0-9a-f]{40}", binding["sourceSha"]) is not None
        and all(
            isinstance(binding.get(key), str)
            and re.fullmatch(r"[0-9a-f]{64}", binding[key]) is not None
            for key in ("apkSha256", "signerCertificateSha256")
        )
    )


def read_bounded_log(stream):
    raw = stream.read(MAX_INPUT_BYTES + 1)
    # Drain, without retaining, so logcat can finish and pipefail does not
    # misclassify an oversized capture as an adb transport failure.
    if len(raw) > MAX_INPUT_BYTES:
        while stream.read(8192):
            pass
    return raw


def reduce_log(raw, binding, pid, reason=None):
    """Never return a raw log line, app record, device path, or unknown marker."""
    result = {
        "schema": SCHEMA,
        "status": "INCOMPLETE",
        "reason": reason or "stage_missing",
        "sourceRunId": binding["runId"],
        "sourceSha": binding["sourceSha"],
        "apkSha256": binding["apkSha256"],
        "signerCertificateSha256": binding["signerCertificateSha256"],
        "pid": pid,
        "attemptCount": 0,
        "stageCount": 0,
        "lastStage": None,
        "lastElapsedMs": None,
        "sellWitness": "NOT_VERIFIED",
        "rawLogRetained": False,
        "promotionEligible": False,
    }
    if reason:
        return result
    if pid <= 0:
        result["reason"] = "pid_missing"
        return result
    if len(raw) > MAX_INPUT_BYTES:
        result["reason"] = "capture_oversize"
        return result
    try:
        lines = raw.decode("utf-8", errors="strict").splitlines()
    except UnicodeError:
        result["reason"] = "capture_invalid_encoding"
        return result

    # Cumulative app clock, latest attempt only. Never a Sell visibility witness.
    elapsed_by_stage = {}
    last_index = -1
    last_elapsed = -1
    for line in lines:
        line = line.strip()
        if not line.startswith(PREFIX):
            continue
        match = MARKER.fullmatch(line)
        if match is None or match.group(1) not in STAGES:
            result["reason"] = "marker_invalid"
            return result
        stage = match.group(1)
        elapsed = int(match.group(2))
        index = STAGES.index(stage)
        if elapsed > MAX_ELAPSED_MS:
            result["reason"] = "elapsed_invalid"
            return result
        if index == 0:
            elapsed_by_stage.clear()
            result["attemptCount"] += 1
            result["stageCount"] = 0
            last_index = -1
            last_elapsed = -1
        if result["attemptCount"] == 0 or index <= last_index or elapsed < last_elapsed:
            result["reason"] = "stage_order_invalid"
            return result
        elapsed_by_stage[stage] = elapsed
        result["stageCount"] += 1
        result["lastStage"] = stage
        result["lastElapsedMs"] = elapsed
        last_index = index
        last_elapsed = elapsed
    if result["stageCount"]:
        result["stageElapsedMs"] = elapsed_by_stage
        result["status"] = "STAGES_OBSERVED"
        result["reason"] = None
    return result


def self_test():
    binding = {
        "schema": "supermega.shop_normal_apk_binding.v1",
        "status": "PASS",
        "runId": "123",
        "sourceSha": "a" * 40,
        "apkSha256": "b" * 64,
        "signerCertificateSha256": "c" * 64,
        "applicationId": "dev.supermega.supermega_shop.qa",
        "internalOnly": True,
        "promotionEligible": False,
        "merchantQa": False,
    }
    good = (PREFIX + "start_confirmed:0\n" + PREFIX + "database_reserved:12\n").encode()
    observed = reduce_log(good, binding, 42)
    complete = "".join(f"{PREFIX}{name}:{i * 50}\n" for i, name in enumerate(STAGES)).encode()
    timeline = reduce_log(complete, binding, 42)
    restarted = reduce_log(complete + good, binding, 42)
    invalid = reduce_log(complete + PREFIX.encode() + b"unknown:1", binding, 42)
    oversized = io.BytesIO(b"x" * (MAX_INPUT_BYTES + 8192))
    captured = read_bounded_log(oversized)
    return all(
        (
            observed["status"] == "STAGES_OBSERVED",
            timeline.get("stageElapsedMs") == dict(zip(STAGES, range(0, 500, 50))),
            timeline["sellWitness"] == "NOT_VERIFIED",
            restarted.get("stageElapsedMs") == {"start_confirmed": 0, "database_reserved": 12},
            invalid["status"] == "INCOMPLETE" and not invalid.get("stageElapsedMs"),
            binding_ok(binding),
            not binding_ok({**binding, "merchantQa": True}),
            observed["lastStage"] == "database_reserved",
            observed["sellWitness"] == "NOT_VERIFIED",
            observed["rawLogRetained"] is False,
            len(captured) == MAX_INPUT_BYTES + 1,
            oversized.tell() == MAX_INPUT_BYTES + 8192,
            reduce_log(good, binding, 0)["reason"] == "pid_missing",
            reduce_log(good + b"x" * MAX_INPUT_BYTES, binding, 42)["reason"]
            == "capture_oversize",
            reduce_log(b"\xff", binding, 42)["reason"] == "capture_invalid_encoding",
            reduce_log(PREFIX.encode() + b"unknown:1", binding, 42)["reason"]
            == "marker_invalid",
            reduce_log(good + PREFIX.encode() + b"database_reserved:13", binding, 42)[
                "reason"
            ]
            == "stage_order_invalid",
            reduce_log(good + PREFIX.encode() + b"start_confirmed:0", binding, 42)[
                "attemptCount"
            ]
            == 2,
            "sensitive-value" not in json.dumps(
                reduce_log(b"sensitive-value\n" + good, binding, 42)
            ),
        )
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binding")
    parser.add_argument("--pid", type=int, default=0)
    parser.add_argument("--reason", choices=("pid_missing", "capture_failed"))
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        passed = self_test()
        print(json.dumps({"selfTest": "PASS" if passed else "FAIL"}))
        return 0 if passed else 1
    if not args.binding:
        parser.error("--binding is required")
    with open(args.binding, "r", encoding="utf-8") as source:
        binding = json.load(source)
    if not binding_ok(binding):
        raise ValueError("binding_invalid")
    result = reduce_log(read_bounded_log(sys.stdin.buffer), binding, args.pid, args.reason)
    print(json.dumps(result, sort_keys=True, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
