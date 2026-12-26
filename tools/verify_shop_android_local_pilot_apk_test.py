#!/usr/bin/env python3
"""Synthetic, no-SDK tests for the Local Pilot APK admission parser."""

import io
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
    _permission_diagnostic_line,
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

    def test_permission_diagnostic_is_sorted_and_redacts_unknown_names(self):
        source = manifest(
            before_app=(
                '<uses-permission android:name="android.permission.INTERNET" />'
                '<uses-permission '
                'android:name="android.permission.READ_EXTERNAL_STORAGE" />'
                '<uses-permission android:name="private.permission.SECRET" />'
                '<uses-permission-sdk-23 />'
            )
        )
        with self.assertRaises(ContractError) as context:
            _verify_outputs(APPLICATION_ID, source)
        error = context.exception
        self.assertEqual(
            error.permission_names,
            (
                "android.permission.INTERNET",
                "android.permission.READ_EXTERNAL_STORAGE",
            ),
        )
        self.assertEqual(error.unknown_permission_count, 2)
        diagnostic = _permission_diagnostic_line(error)
        self.assertEqual(
            diagnostic,
            "shop_local_pilot_apk_permission_diagnostic:"
            "known=android.permission.INTERNET,"
            "android.permission.READ_EXTERNAL_STORAGE;unknown_count=2",
        )
        self.assertNotIn("private.permission.SECRET", diagnostic)

    def test_duplicate_known_permission_elements_are_each_rejected(self):
        source = manifest(
            before_app=(
                '<uses-permission android:name="android.permission.INTERNET" />'
                '<uses-permission-sdk-m '
                'android:name="android.permission.INTERNET" />'
            )
        )
        with self.assertRaises(ContractError) as context:
            _verify_outputs(APPLICATION_ID, source)
        self.assertEqual(
            context.exception.permission_names,
            ("android.permission.INTERNET",),
        )
        self.assertEqual(context.exception.unknown_permission_count, 0)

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
                self.assertIsNone(_permission_diagnostic_line(error))
        forged = (
            ContractError(
                "permission_present",
                permission_names=("private.permission.SECRET",),
            ),
            ContractError(
                "permission_present",
                permission_names=(
                    "android.permission.WRITE_EXTERNAL_STORAGE",
                    "android.permission.INTERNET",
                ),
            ),
            ContractError(
                "permission_present",
                unknown_permission_count=-1,
            ),
        )
        for error in forged:
            with self.subTest(permission_names=error.permission_names):
                self.assertIsNone(_permission_diagnostic_line(error))

    def test_cli_emits_only_allowlisted_clause_code(self):
        error = ContractError(
            "permission_present",
            permission_names=(
                "android.permission.INTERNET",
                "android.permission.WRITE_EXTERNAL_STORAGE",
            ),
            unknown_permission_count=1,
        )
        with mock.patch.object(verifier, "verify", side_effect=error):
            with mock.patch("sys.stderr", new_callable=io.StringIO) as stderr:
                with self.assertRaises(SystemExit) as context:
                    verifier.main(["--apk", "synthetic.apk"])
        self.assertEqual(
            str(context.exception),
            "shop_local_pilot_apk_contract_invalid:permission_present",
        )
        self.assertEqual(
            stderr.getvalue(),
            "shop_local_pilot_apk_permission_diagnostic:"
            "known=android.permission.INTERNET,"
            "android.permission.WRITE_EXTERNAL_STORAGE;unknown_count=1\n",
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
LOCAL_PILOT_MANIFEST = (
    ROOT / "mobile/shop_pos/android/app/src/localPilot/AndroidManifest.xml"
)
LOCAL_PILOT_DEBUG_MANIFEST = (
    ROOT / "mobile/shop_pos/android/app/src/localPilotDebug/AndroidManifest.xml"
)
VARIANT_MANIFESTS = (LOCAL_PILOT_MANIFEST, LOCAL_PILOT_DEBUG_MANIFEST)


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
                remove_all = [
                    child
                    for child in permission_nodes
                    if child.get(TOOLS + "node") == "removeAll"
                ]
                self.assertEqual(len(remove_all), len(PERMISSION_TAGS))
                self.assertEqual(
                    {child.tag.rsplit("}", 1)[-1] for child in remove_all},
                    PERMISSION_TAGS,
                )
                self.assertTrue(
                    all(child.get(ANDROID + "name") is None
                        for child in remove_all)
                )
                self.assertNotIn(
                    "android.permission.READ_CALENDAR",
                    source,
                )

    def test_combined_variant_removes_legacy_write_and_implied_read(self):
        legacy_storage = {
            "android.permission.READ_EXTERNAL_STORAGE",
            "android.permission.WRITE_EXTERNAL_STORAGE",
        }
        flavor_source = LOCAL_PILOT_MANIFEST.read_text(encoding="utf-8")
        root = ET.parse(LOCAL_PILOT_DEBUG_MANIFEST).getroot()
        permission_nodes = [
            child
            for child in root
            if child.tag.rsplit("}", 1)[-1] in PERMISSION_TAGS
        ]
        named = [
            child
            for child in permission_nodes
            if child.get(ANDROID + "name") is not None
        ]
        self.assertEqual(len(named), len(legacy_storage))
        self.assertEqual(
            {child.get(ANDROID + "name") for child in named},
            legacy_storage,
        )
        self.assertTrue(
            all(
                child.tag.rsplit("}", 1)[-1] == "uses-permission"
                and child.get(TOOLS + "node") == "remove"
                and child.get(ANDROID + "maxSdkVersion") is None
                for child in named
            )
        )
        self.assertTrue(
            all(permission not in flavor_source
                for permission in legacy_storage)
        )


if __name__ == "__main__":
    unittest.main()
