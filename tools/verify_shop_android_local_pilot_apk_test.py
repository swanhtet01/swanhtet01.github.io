#!/usr/bin/env python3
"""Synthetic, no-SDK tests for the Local Pilot APK admission parser."""

import subprocess
import unittest
from unittest import mock

import verify_shop_android_local_pilot_apk as verifier
from pathlib import Path
from types import SimpleNamespace

from verify_shop_android_local_pilot_apk import (
    ContractError,
    _MAX_OUTPUT,
    _ALLOWED_FAILURE_CODES,
    _bounded_analyzer_call,
    _diagnostic_code,
    _verify_outputs,
)
import xml.etree.ElementTree as ET


APPLICATION_ID = b"dev.supermega.supermega_shop.localpilot\n"
ANDROID_XMLNS = 'xmlns:android="http://schemas.android.com/apk/res/android"'
CAPABILITY = (
    '<meta-data '
    'android:name="dev.supermega.shop.localPilot.capabilityContract" '
    'android:value="supermega.shop.android-local-pilot-capabilities.v1" />'
)


def manifest(*, label="Shop Local Pilot", before_app="", in_app=""):
    return (
        f"<manifest {ANDROID_XMLNS}>"
        f"{before_app}"
        f'<application android:label="{label}">'
        f"{CAPABILITY}{in_app}"
        "</application></manifest>"
    ).encode()


class LocalPilotApkVerifierTests(unittest.TestCase):
    def test_exact_identity_and_empty_permissions_pass(self):
        _verify_outputs(APPLICATION_ID, manifest())

    def test_wrong_application_id_fails(self):
        with self.assertRaises(ContractError):
            _verify_outputs(b"dev.supermega.supermega_shop\n", manifest())

    def test_any_permission_fails(self):
        for tag in ("uses-permission", "uses-permission-sdk-23",
                    "uses-permission-sdk-m"):
            with self.subTest(tag=tag), self.assertRaises(ContractError):
                _verify_outputs(
                    APPLICATION_ID,
                    manifest(
                        before_app=(
                            f'<{tag} android:name="android.permission.'
                            'READ_MEDIA_IMAGES" />'
                        )
                    ),
                )

    def test_duplicate_capability_metadata_fails(self):
        with self.assertRaises(ContractError):
            _verify_outputs(APPLICATION_ID, manifest(in_app=CAPABILITY))

    def test_missing_metadata_name_fails(self):
        with self.assertRaises(ContractError):
            _verify_outputs(
                APPLICATION_ID,
                manifest(in_app='<meta-data android:value="missing" />'),
            )

    def test_connected_coordinator_service_fails(self):
        with self.assertRaises(ContractError):
            _verify_outputs(
                APPLICATION_ID,
                manifest(
                    in_app=(
                        '<service android:name="dev.supermega.'
                        'ConnectedCoordinatorForegroundService" />'
                    )
                ),
            )

    def test_wrong_label_fails(self):
        with self.assertRaises(ContractError):
            _verify_outputs(APPLICATION_ID, manifest(label="Shop"))

    def test_malformed_xml_fails(self):
        with self.assertRaises(ContractError):
            _verify_outputs(APPLICATION_ID, b"<manifest")

    def test_analyzer_failure_and_oversize_output_fail(self):
        bad_results = (
            SimpleNamespace(returncode=1, stdout=b"", stderr=b"failed"),
            SimpleNamespace(
                returncode=0, stdout=b"x" * (_MAX_OUTPUT + 1), stderr=b""
            ),
        )
        for result in bad_results:
            with self.subTest(code=result.returncode), self.assertRaises(
                ContractError
            ):
                _bounded_analyzer_call(
                    Path("fake-analyzer"),
                    ["manifest", "print", "fake.apk"],
                    runner=lambda *args, **kwargs: result,
                )

    def test_analyzer_timeout_fails(self):
        def timeout(*args, **kwargs):
            raise subprocess.TimeoutExpired(["fake-analyzer"], 30)

        with self.assertRaises(ContractError):
            _bounded_analyzer_call(
                Path("fake-analyzer"),
                ["manifest", "print", "fake.apk"],
                runner=timeout,
            )

    def test_failure_diagnostic_is_finite_and_sanitized(self):
        for code in _ALLOWED_FAILURE_CODES:
            with self.subTest(code=code):
                self.assertEqual(_diagnostic_code(ContractError(code)), code)
        for error in (
            ContractError("C:\\Users\\runneradmin\\private.apk"),
            ContractError("android.permission.SECRET"),
            OSError("private path"),
            ValueError("raw manifest"),
        ):
            with self.subTest(error=type(error).__name__):
                self.assertEqual(_diagnostic_code(error), "unexpected_failure")

    def test_cli_emits_only_allowlisted_clause_code(self):
        with mock.patch.object(
            verifier,
            "verify",
            side_effect=ContractError("permission_present"),
        ):
            with self.assertRaises(SystemExit) as context:
                verifier.main(["--apk", "synthetic.apk"])
        self.assertEqual(
            str(context.exception),
            "shop_local_pilot_apk_contract_invalid:permission_present",
        )

        with mock.patch.object(
            verifier,
            "verify",
            side_effect=ContractError("private manifest detail"),
        ):
            with self.assertRaises(SystemExit) as context:
                verifier.main(["--apk", "synthetic.apk"])
        self.assertEqual(
            str(context.exception),
            "shop_local_pilot_apk_contract_invalid:unexpected_failure",
        )


ROOT = Path(__file__).resolve().parents[1]
ANDROID = "{http://schemas.android.com/apk/res/android}"
TOOLS = "{http://schemas.android.com/tools}"
PERMISSION_TAGS = {
    "uses-permission",
    "uses-permission-sdk-23",
    "uses-permission-sdk-m",
}
VARIANT_MANIFESTS = (
    ROOT / "mobile/shop_pos/android/app/src/localPilot/AndroidManifest.xml",
    ROOT / "mobile/shop_pos/android/app/src/localPilotDebug/AndroidManifest.xml",
)


class LocalPilotManifestContractTests(unittest.TestCase):
    def test_each_variant_priority_removes_every_permission_element_type(self):
        for manifest in VARIANT_MANIFESTS:
            with self.subTest(manifest=manifest.relative_to(ROOT)):
                source = manifest.read_text(encoding="utf-8")
                root = ET.parse(manifest).getroot()
                permission_nodes = [
                    child
                    for child in root
                    if child.tag.rsplit("}", 1)[-1] in PERMISSION_TAGS
                ]
                self.assertEqual(
                    {child.tag.rsplit("}", 1)[-1] for child in permission_nodes},
                    PERMISSION_TAGS,
                )
                self.assertTrue(
                    all(child.get(TOOLS + "node") == "removeAll"
                        for child in permission_nodes)
                )
                self.assertTrue(
                    all(child.get(ANDROID + "name") is None
                        for child in permission_nodes)
                )
                for dependency_permission in (
                    "android.permission.WRITE_EXTERNAL_STORAGE",
                    "android.permission.READ_CALENDAR",
                ):
                    self.assertNotIn(dependency_permission, source)


if __name__ == "__main__":
    unittest.main()
