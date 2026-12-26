import importlib.util
import pathlib
import unittest


PATH = pathlib.Path(__file__).with_name("run_shop_android_debug_integrity_retry.py")
SPEC = importlib.util.spec_from_file_location("integrity_retry", PATH)
RETRY = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RETRY)


def failure(observed="a" * 64, expected=RETRY.EXPECTED_SHA256, asset=RETRY.ASSET):
    return (
        f"(cd /home/runner/.pub-cache/hosted/pub.dev/{RETRY.PACKAGE}/; dart hook.dill)\n"
        f"Bad state: Hash of downloaded file {asset} is {observed}, expected {expected}.\n"
        "Building assets for package:sqlite3 failed.\n"
        "Target build_hooks failed: Error: Building native assets failed.\n"
    ).encode()


class IntegrityRetryTests(unittest.TestCase):
    def run_attempts(self, attempts):
        called = []

        def build():
            called.append(True)
            return attempts[len(called) - 1]

        status, report = RETRY.execute(build)
        return status, report, len(called)

    def test_exact_mismatch_retries_once_and_can_pass(self):
        status, report, calls = self.run_attempts([(1, failure(), False), (0, b"", False)])
        self.assertEqual((status, calls, report["attempts"]), (0, 2, 2))
        self.assertEqual(report["status"], "pass_after_retry")

    def test_identical_duplicate_diagnostic_is_one_signature(self):
        self.assertEqual(RETRY.mismatch_digest(failure() + failure()), "a" * 64)

    def test_three_identical_diagnostics_refuse_retry(self):
        self.assertIsNone(RETRY.mismatch_digest(failure() * 3))

    def test_partially_parsed_duplicate_refuses_retry(self):
        self.assertIsNone(RETRY.mismatch_digest(
            failure() + b"Hash of downloaded file libsqlite3.arm64.android.so is malformed\n"
        ))

    def test_second_failure_preserves_first_failure(self):
        status, report, calls = self.run_attempts([(7, failure(), False), (9, b"other", False)])
        self.assertEqual((status, calls, report["status"]), (7, 2, "fail_after_retry"))

    def test_second_mismatch_never_triggers_third_attempt(self):
        status, report, calls = self.run_attempts([(7, failure(), False), (1, failure(), False)])
        self.assertEqual((status, calls, report["attempts"]), (7, 2, 2))

    def test_success_never_retries(self):
        status, report, calls = self.run_attempts([(0, failure(), False)])
        self.assertEqual((status, calls, report["attempts"]), (0, 1, 1))

    def test_wrong_expected_digest_refuses_retry(self):
        self.assertIsNone(RETRY.mismatch_digest(failure(expected="b" * 64)))

    def test_malformed_observed_digest_refuses_retry(self):
        self.assertIsNone(RETRY.mismatch_digest(failure(observed="not-a-sha")))

    def test_other_asset_refuses_retry(self):
        self.assertIsNone(RETRY.mismatch_digest(failure(asset="libsqlite3.x64.linux.so")))

    def test_other_package_refuses_retry(self):
        self.assertIsNone(RETRY.mismatch_digest(failure().replace(b"sqlite3-3.5.2", b"sqlite3-3.5.1")))

    def test_unrelated_failure_refuses_retry(self):
        status, report, calls = self.run_attempts([(1, b"Gradle build failed", False)])
        self.assertEqual((status, calls, report["attempts"]), (1, 1, 1))

    def test_independent_failure_alongside_mismatch_refuses_retry(self):
        self.assertIsNone(RETRY.mismatch_digest(failure() + b"No space left on device\n"))

    def test_signal_exit_refuses_retry(self):
        status, report, calls = self.run_attempts([(-9, failure(), False)])
        self.assertEqual((status, calls, report["attempts"]), (1, 1, 1))

    def test_distinct_signatures_refuse_retry(self):
        self.assertIsNone(RETRY.mismatch_digest(failure("a" * 64) + failure("b" * 64)))

    def test_truncated_log_refuses_retry(self):
        self.assertIsNone(RETRY.mismatch_digest(failure(), truncated=True))

    def test_build_command_is_unchanged(self):
        self.assertEqual(RETRY.BUILD_COMMAND, (
            "flutter", "build", "apk", "--debug", "--no-pub", "--flavor", "production"
        ))


if __name__ == "__main__":
    unittest.main()
