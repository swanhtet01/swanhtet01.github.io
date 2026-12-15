#!/usr/bin/env python3
"""Retry only the observed Maven throttle in the synthetic Android QA build."""

import os
import re
import subprocess
import sys


BUILD = (
    "flutter", "build", "apk", "--debug", "--no-pub", "--flavor", "qa",
    "--dart-define=SHOP_RUNTIME_PROFILE=synthetic_qa_v1",
    "--dart-define=SHOP_QA_PROFILE_ID=synthetic-qa-v1",
)
MAX_CLASSIFIER_BYTES = 2_000_000
MAVEN_429 = (
    b"Could not GET 'https://repo.maven.apache.org/maven2/org/jetbrains/"
    b"kotlin/kotlin-gradle-plugins-bom/2.2.20/"
    b"kotlin-gradle-plugins-bom-2.2.20.pom'. Received status code 429 "
    b"from server: Too Many Requests"
)
CLASSPATH_FAILURE = b"Could not resolve all artifacts for configuration 'classpath'."
FAILURE_HEADER = b"FAILURE: Build failed with an exception."
FATAL_MARKERS = (
    b"Execution failed for task ", b"Compilation failed", b"Error: ",
    b"error: ", b"SigningConfig", b"Keystore", b"keystore",
)
KOTLIN_COMPILER_ERROR = re.compile(rb"(?m)^[ \t]*e: ")
FATAL_DIAGNOSTIC = re.compile(rb"(?i)\b(?:could not find\b|error[ \t]*:)")
HTTP_STATUS = re.compile(
    rb"(?i)(?:\bHTTP(?:/[0-9.]+)?[ \t]+|\bstatus(?:[ \t]+code)?[ \t]*[:=]?[ \t]*)"
    rb"([1-5][0-9]{2})\b"
)


def is_exact_maven_429(log, overflow=False):
    """Fail closed on other causes, partial output, or a mixed Gradle failure."""
    if overflow or not log or len(log) > MAX_CLASSIFIER_BYTES:
        return False
    if (b"BUILD FAILED" not in log or
            any(marker in log for marker in FATAL_MARKERS) or
            KOTLIN_COMPILER_ERROR.search(log) or
            FATAL_DIAGNOSTIC.search(log)):
        return False
    statuses = HTTP_STATUS.findall(log)
    if not statuses or any(status != b"429" for status in statuses):
        return False
    failures = log.split(FAILURE_HEADER)
    if len(failures) < 2:
        return False
    for failure in failures[1:]:
        cause = failure.partition(b"* Try:")[0]
        if CLASSPATH_FAILURE not in cause or MAVEN_429 not in cause:
            return False
    return True


def run_once():
    """Stream the same build output as before; retain only bounded classifier bytes."""
    process = subprocess.Popen(BUILD, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, bufsize=0)
    retained = bytearray()
    overflow = False
    try:
        while True:
            chunk = os.read(process.stdout.fileno(), 8192)
            if not chunk:
                break
            sys.stdout.buffer.write(chunk)
            sys.stdout.buffer.flush()
            if len(retained) + len(chunk) <= MAX_CLASSIFIER_BYTES:
                retained.extend(chunk)
            else:
                overflow = True
        return process.wait(), bytes(retained), overflow
    finally:
        process.stdout.close()


def run_with_retries(run, sleep):
    for attempt in range(3):
        status, log, overflow = run()
        if status == 0:
            return 0
        if status != 1 or attempt == 2 or not is_exact_maven_429(log, overflow):
            return status
        delay = (30, 60)[attempt]
        print(f"Exact Maven 429; one bounded retry after {delay}s", flush=True)
        sleep(delay)
    raise AssertionError("unreachable")


def self_test():
    global BUILD
    allowed = (FAILURE_HEADER + b"\n* What went wrong:\n" +
               CLASSPATH_FAILURE + b"\n" + MAVEN_429 + b"\n" +
               b"* Try:\nBUILD FAILED in 27s\n")
    assert is_exact_maven_429(allowed)
    assert is_exact_maven_429(allowed + allowed)
    mixed_http = allowed.replace(
        b"* Try:",
        b"Could not GET 'https://repo.maven.apache.org/maven2/other.pom'. "
        b"Received status code 404 from server: Not Found\n* Try:",
    )
    assert not is_exact_maven_429(mixed_http)
    assert not is_exact_maven_429(
        allowed.replace(b"* Try:", b"HTTP/1.1 503 Service Unavailable\n* Try:"))
    assert not is_exact_maven_429(
        allowed.replace(b"* Try:",
                        b"> Could not find org.example:missing:1.0\n* Try:"))
    assert not is_exact_maven_429(allowed + b"\nERROR: signing failed\n")
    for bad in (
        b"", allowed.replace(b"429", b"404"),
        allowed.replace(b"2.2.20", b"2.2.19"),
        allowed + b"\nError: Dart compilation failed\n",
        allowed + b"\ne: file:///source/app.kt: unresolved reference\n",
        allowed + b"\nExecution failed for task ':app:validateSigningQaDebug'.\n",
        allowed + FAILURE_HEADER + b"\n* What went wrong:\nCompilation failed\n",
    ):
        assert not is_exact_maven_429(bad)
    assert not is_exact_maven_429(allowed, overflow=True)
    assert not is_exact_maven_429(allowed + b"x" * MAX_CLASSIFIER_BYTES)

    def exercise(results):
        calls = iter(results)
        delays = []
        return run_with_retries(lambda: next(calls), delays.append), delays

    assert exercise([(0, b"built", False)]) == (0, [])
    assert exercise([(1, allowed, False), (0, b"built", False)]) == (0, [30])
    assert exercise([(1, allowed, False)] * 3) == (1, [30, 60])
    assert exercise([(7, allowed, False)]) == (7, [])
    assert exercise([(9, b"compiler error", False)]) == (9, [])
    assert exercise([(8, allowed, True)]) == (8, [])
    saved_build = BUILD
    try:
        BUILD = (sys.executable, "-c",
                 "import sys; print('synthetic non-throttle'); sys.exit(9)")
        status, log, overflow = run_once()
        assert (status, log.strip(), overflow) == (
            9, b"synthetic non-throttle", False)
        assert run_with_retries(lambda: (status, log, overflow),
                                lambda _: None) == 9
    finally:
        BUILD = saved_build
    print("android_qa_429_classifier_and_retry_PASS")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    elif sys.argv[1:] == ["--build"]:
        import time
        sys.exit(run_with_retries(run_once, time.sleep))
    else:
        raise SystemExit("usage: retry_shop_android_qa_build.py --self-test|--build")
