#!/usr/bin/env python3
"""Tests for the bounded Local Pilot merger-report diagnostic."""

import io
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

import diagnose_shop_android_manifest_merger_permission as diagnostic


def report(*origin_lines):
    return (
        "manifest\n"
        "uses-permission#android.permission.READ_EXTERNAL_STORAGE\n"
        + "".join(f"ADDED from {line}\n" for line in origin_lines)
        + "uses-permission#android.permission.INTERNET\n"
        + "ADDED from /private/next/AndroidManifest.xml\n"
    )


class ManifestMergerDiagnosticTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = Path(self.directory.name)

    def tearDown(self):
        self.directory.cleanup()

    def candidate(self, token):
        name = dict(diagnostic._CANDIDATES)[token]
        return self.root / name

    def test_agp_base_name_report_is_parsed_with_bounded_metadata(self):
        self.candidate("agp_base_name").write_text(
            report(
                "/private/.pub-cache/hosted/pub.dev/file_saver-0.7.0/"
                "android/src/main/AndroidManifest.xml:4",
                "/private/repository/mobile/shop_pos/android/app/src/main/"
                "AndroidManifest.xml:8",
            ),
            encoding="utf-8",
        )
        self.assertEqual(
            diagnostic.diagnose(self.root),
            diagnostic._PREFIX
            + ":state=found;candidate=agp_base_name;regular=yes;size=small;action=added;implied_reason=none;"
            + "known=project:main,pub:file_saver;unknown_count=0;"
            + "wrong_variant_count=0",
        )

    def test_explicit_implied_and_removal_actions_are_categorical(self):
        candidate = self.candidate("agp_base_name")
        explicit = report(
            "/private/repository/mobile/shop_pos/android/app/src/main/"
            "AndroidManifest.xml:8"
        )
        candidate.write_text(explicit, encoding="utf-8")
        value = diagnostic.diagnose(self.root)
        self.assertIn(";action=added;implied_reason=none;", value)

        secret = "private.package.identity"
        implied = (
            "manifest\n"
            "uses-permission#android.permission.READ_EXTERNAL_STORAGE\n"
            "IMPLIED from /private/repository/mobile/shop_pos/android/app/src/"
            "localPilotDebug/AndroidManifest.xml:2 "
            f"reason: {secret} requested WRITE_EXTERNAL_STORAGE\n"
            "uses-permission#android.permission.INTERNET\n"
        )
        candidate.write_text(implied, encoding="utf-8")
        value = diagnostic.diagnose(self.root)
        self.assertIn(
            ";action=implied;"
            "implied_reason=requested_write_external_storage;",
            value,
        )
        self.assertNotIn(secret, value)

        removed = (
            "manifest\n"
            "uses-permission#android.permission.READ_EXTERNAL_STORAGE\n"
            "REMOVED from /private/repository/mobile/shop_pos/android/app/src/"
            "localPilotDebug/AndroidManifest.xml:2\n"
            "uses-permission#android.permission.INTERNET\n"
        )
        candidate.write_text(removed, encoding="utf-8")
        value = diagnostic.diagnose(self.root)
        self.assertIn(";action=removed;implied_reason=none;", value)
        self.assertNotIn("/private/repository", value)

    def test_implied_reason_target_sdk_categories_do_not_expose_subject(self):
        candidate = self.candidate("agp_base_name")
        for threshold, category in [
            (4, "target_sdk_below_4"),
            (16, "target_sdk_below_16"),
        ]:
            secret = f"private.subject.{threshold}"
            source = (
                "manifest\n"
                "uses-permission#android.permission.READ_EXTERNAL_STORAGE\n"
                "IMPLIED from /private/unknown/AndroidManifest.xml:2 "
                f"reason: {secret} has a targetSdkVersion < {threshold}\n"
                "uses-permission#android.permission.INTERNET\n"
            )
            candidate.write_text(source, encoding="utf-8")
            value = diagnostic.diagnose(self.root)
            self.assertIn(
                f";action=implied;implied_reason={category};",
                value,
            )
            self.assertNotIn(secret, value)
            self.assertNotIn("/private/unknown", value)

    def test_missing_report_is_distinct_from_rejected_report(self):
        self.assertEqual(
            diagnostic.diagnose(self.root),
            diagnostic._PREFIX
            + ":state=missing;candidate=none;regular=none;size=none;action=none;implied_reason=none;"
            + "known=none;unknown_count=0;wrong_variant_count=0",
        )

    def test_oversize_report_emits_only_a_size_bucket(self):
        self.candidate("agp_base_name").write_bytes(
            b"x" * (diagnostic._MAX_REPORT_BYTES + 1)
        )
        self.assertEqual(
            diagnostic.diagnose(self.root),
            diagnostic._PREFIX
            + ":state=oversize;candidate=agp_base_name;regular=yes;"
            + "size=oversize;action=none;implied_reason=none;known=none;unknown_count=0;"
            + "wrong_variant_count=0",
        )

    def test_multiple_fixed_candidates_fail_closed(self):
        for token, _ in diagnostic._CANDIDATES:
            self.candidate(token).write_text(
                report("/private/one/AndroidManifest.xml:1"),
                encoding="utf-8",
            )
        self.assertEqual(
            diagnostic.diagnose(self.root),
            diagnostic._PREFIX
            + ":state=multiple;candidate=multiple;regular=mixed;size=mixed;action=none;implied_reason=none;"
            + "known=none;unknown_count=0;wrong_variant_count=0",
        )

    def test_directory_entry_limit_stops_at_the_first_excess_entry(self):
        for index in range(diagnostic._MAX_DIRECTORY_ENTRIES + 1):
            (self.root / f"unrelated-{index}").write_text(
                "not a report",
                encoding="utf-8",
            )
        self.assertEqual(
            diagnostic.diagnose(self.root),
            diagnostic._PREFIX
            + ":state=invalid;candidate=none;regular=none;size=none;action=none;implied_reason=none;"
            + "known=none;unknown_count=0;wrong_variant_count=0",
        )

    def test_wrong_variant_is_counted_but_never_parsed(self):
        secret = "private-production-origin"
        wrong = self.root / "manifest-merger-production-debug-report.txt"
        wrong.write_text(
            report(f"/private/{secret}/AndroidManifest.xml:2"),
            encoding="utf-8",
        )
        value = diagnostic.diagnose(self.root)
        self.assertEqual(
            value,
            diagnostic._PREFIX
            + ":state=wrong_variant;candidate=none;regular=none;size=none;action=none;implied_reason=none;"
            + "known=none;unknown_count=0;wrong_variant_count=1",
        )
        self.assertNotIn(secret, value)
        self.assertNotIn(str(wrong), value)

    def test_unknown_origin_and_cli_arguments_never_disclose_names_or_paths(self):
        secret = "private_secret_plugin"
        candidate = self.candidate("combined_variant")
        candidate.write_text(
            report(f"/private/{secret}/android/src/main/AndroidManifest.xml:7"),
            encoding="utf-8",
        )
        value = diagnostic.diagnose(self.root)
        self.assertIn(":state=found;", value)
        self.assertIn(";candidate=combined_variant;", value)
        self.assertIn(";action=added;implied_reason=none;", value)
        self.assertIn(";known=none;unknown_count=1;", value)
        self.assertNotIn(secret, value)
        self.assertNotIn(str(candidate), value)

        output = io.StringIO()
        with redirect_stdout(output):
            self.assertEqual(diagnostic.main(["--reports-dir"]), 0)
        self.assertEqual(
            output.getvalue(),
            diagnostic._PREFIX
            + ":state=unavailable;candidate=none;regular=none;size=none;action=none;implied_reason=none;"
            + "known=none;unknown_count=0;wrong_variant_count=0\n",
        )
        self.assertNotIn(str(self.root), output.getvalue())


if __name__ == "__main__":
    unittest.main()
