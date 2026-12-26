#!/usr/bin/env python3
"""Tests for the sanitized Local Pilot manifest-merger diagnostic."""

import io
import os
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
        self.path = self.root / "report.txt"

    def tearDown(self):
        self.directory.cleanup()

    def write(self, source):
        self.path.write_text(source, encoding="utf-8")
        return self.path

    def test_allowlisted_origins_are_sorted_and_scoped_to_permission(self):
        path = self.write(report(
            "/private/.pub-cache/hosted/pub.dev/file_saver-0.7.0/"
            "android/src/main/AndroidManifest.xml:4",
            "/private/repository/mobile/shop_pos/android/app/src/main/"
            "AndroidManifest.xml:8",
        ))
        self.assertEqual(
            diagnostic.diagnose(path),
            diagnostic._PREFIX
            + ":state=found;known=project:main,pub:file_saver;unknown_count=0",
        )

    def test_unknown_origin_is_counted_without_name_or_path(self):
        secret = "private_secret_plugin"
        path = self.write(report(
            f"/private/{secret}/android/src/main/AndroidManifest.xml:7",
        ))
        value = diagnostic.diagnose(path)
        self.assertEqual(
            value,
            diagnostic._PREFIX
            + ":state=found;known=none;unknown_count=1",
        )
        self.assertNotIn(secret, value)
        self.assertNotIn(str(path), value)

    def test_missing_wrong_and_duplicate_permission_sections_are_bounded(self):
        self.assertIn(
            ":state=missing;",
            diagnostic.diagnose(self.write(
                "uses-permission#android.permission.CAMERA\n"
            )),
        )
        self.assertIn(
            ":state=ambiguous;",
            diagnostic.diagnose(self.write(
                report("/one/AndroidManifest.xml")
                + report("/two/AndroidManifest.xml")
            )),
        )

    def test_malformed_oversize_and_symlink_reports_are_unavailable_or_invalid(self):
        self.path.write_bytes(b"\xff")
        self.assertIn(":state=unavailable;", diagnostic.diagnose(self.path))
        self.path.write_bytes(b"x" * (diagnostic._MAX_REPORT_BYTES + 1))
        self.assertIn(":state=unavailable;", diagnostic.diagnose(self.path))
        target = self.root / "target.txt"
        target.write_text(report("/one/AndroidManifest.xml"), encoding="utf-8")
        link = self.root / "link.txt"
        try:
            link.symlink_to(target)
        except OSError:
            pass
        else:
            self.assertIn(":state=unavailable;", diagnostic.diagnose(link))

    def test_section_without_manifest_origin_fails_to_origin_missing(self):
        self.assertIn(
            ":state=origin_missing;",
            diagnostic.diagnose(self.write(
                "uses-permission#android.permission.READ_EXTERNAL_STORAGE\n"
                "ADDED from unavailable-source\n"
            )),
        )

    def test_cli_never_prints_argument_or_report_content(self):
        secret = "private-secret-report"
        output = io.StringIO()
        with redirect_stdout(output):
            self.assertEqual(diagnostic.main(["--report"]), 0)
        self.assertEqual(
            output.getvalue(),
            diagnostic._PREFIX
            + ":state=unavailable;known=none;unknown_count=0\n",
        )
        self.assertNotIn(secret, output.getvalue())


if __name__ == "__main__":
    unittest.main()
