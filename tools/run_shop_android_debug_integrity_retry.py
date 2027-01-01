#!/usr/bin/env python3
"""Build the Android debug APK, retrying one exact sqlite3 asset mismatch.

The sqlite3 package remains responsible for verifying its downloaded binary.
This runner never accepts a different digest or prints downloaded content.
"""

import json
import re
import subprocess
import tempfile


BUILD_COMMAND = ("flutter", "build", "apk", "--debug", "--no-pub", "--flavor", "production")
EXPECTED_SHA256 = "0c2d3bfc8c87abceb21ed72a4bb49964121c5fe1a8ef3848d83ba907d01b6161"
ASSET = "libsqlite3.arm64.android.so"
PACKAGE = "sqlite3-3.5.2"
MAX_LOG_BYTES = 1024 * 1024
BUILD_TIMEOUT_SECONDS = 600
HASH_LINE = re.compile(
    r"Hash of downloaded file (\S+) is ([0-9a-f]{64}), expected ([0-9a-f]{64})\."
)
OTHER_FAILURE = re.compile(
    r"Could not resolve all files for configuration|Could not download|"
    r"No space left on device|AOT compilation failed|Error when reading 'package:|"
    r"Not found: 'package:|SDK location not found|Compilation error|"
    r"Execution failed for task '(?!:app:compileFlutterBuildProductionDebug')"
)


def mismatch_digest(output: bytes, *, truncated: bool = False) -> str | None:
    """Return the single wrong digest eligible for one retry, or refuse."""
    if truncated or len(output) > MAX_LOG_BYTES:
        return None
    text = output.decode("utf-8", "replace")
    signatures = HASH_LINE.findall(text)
    if text.count("Hash of downloaded file") != len(signatures):
        return None
    # Flutter prints this exception once as an unhandled hook error and may
    # repeat that same line in its stderr summary. More repetition is unknown.
    if len(signatures) not in (1, 2) or len(set(signatures)) != 1:
        return None
    if OTHER_FAILURE.search(text):
        return None
    asset, observed, expected = signatures[0]
    if (
        asset != ASSET
        or expected != EXPECTED_SHA256
        or observed == expected
        or PACKAGE not in text
        or "Building assets for package:sqlite3 failed." not in text
        or "Target build_hooks failed" not in text
    ):
        return None
    return observed


def run_build() -> tuple[int, bytes, bool]:
    with tempfile.TemporaryFile() as log:
        try:
            result = subprocess.run(
                BUILD_COMMAND,
                stdout=log,
                stderr=subprocess.STDOUT,
                timeout=BUILD_TIMEOUT_SECONDS,
                check=False,
            )
        except subprocess.TimeoutExpired:
            return 124, b"", True
        except OSError:
            return 125, b"", True
        size = log.tell()
        log.seek(0)
        return result.returncode, log.read(MAX_LOG_BYTES + 1), size > MAX_LOG_BYTES


def execute(build=run_build) -> tuple[int, dict[str, object]]:
    first_status, first_output, first_truncated = build()
    if first_status == 0:
        return 0, {"status": "pass", "attempts": 1, "retryReason": None}
    if first_status < 0:
        return 1, {
            "status": "fail", "attempts": 1, "retryReason": None,
            "firstExitCode": first_status,
        }
    observed = mismatch_digest(first_output, truncated=first_truncated)
    if observed is None:
        return first_status or 1, {
            "status": "fail", "attempts": 1, "retryReason": None,
            "firstExitCode": first_status,
        }
    second_status, _, _ = build()
    return (0 if second_status == 0 else first_status or 1), {
        "status": "pass_after_retry" if second_status == 0 else "fail_after_retry",
        "attempts": 2,
        "retryReason": "sqlite3_3_5_2_arm64_digest_mismatch",
        "observedSha256": observed,
        "expectedSha256": EXPECTED_SHA256,
        "firstExitCode": first_status,
        "secondExitCode": second_status,
    }


def main() -> int:
    status, report = execute()
    print(json.dumps({"schema": "supermega.shop_android_debug_integrity_retry.v1", **report},
                     sort_keys=True, separators=(",", ":")))
    return status


if __name__ == "__main__":
    raise SystemExit(main())
