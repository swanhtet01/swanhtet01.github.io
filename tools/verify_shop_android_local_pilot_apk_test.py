#!/usr/bin/env python3
"""Synthetic, no-SDK tests for the Local Pilot APK admission parser."""

import subprocess
import unittest
from pathlib import Path
from types import SimpleNamespace

from verify_shop_android_local_pilot_apk import (
    ContractError,
    _MAX_OUTPUT,
    _bounded_analyzer_call,
    _verify_outputs,
)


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


if __name__ == "__main__":
    unittest.main()
