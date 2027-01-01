#!/usr/bin/env python3
"""Verify the compiled, non-distributable Shop Local Pilot Android manifest."""

import argparse
import os
import stat
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

_MAX_OUTPUT = 4 * 1024 * 1024
_MAX_APK_BYTES = 1024 * 1024 * 1024
_EXPECTED_APPLICATION_ID = "dev.supermega.supermega_shop.localpilot"
_EXPECTED_LABEL = "Shop Local Pilot"
_CAPABILITY_NAME = "dev.supermega.shop.localPilot.capabilityContract"
_CAPABILITY_VALUE = "supermega.shop.android-local-pilot-capabilities.v1"
_CONNECTED_SERVICE = ".ConnectedCoordinatorForegroundService"
_PERMISSION_DIAGNOSTIC_ALLOWLIST = frozenset({
    "android.permission.ACCESS_NETWORK_STATE",
    "android.permission.ACCESS_WIFI_STATE",
    "android.permission.BLUETOOTH",
    "android.permission.BLUETOOTH_CONNECT",
    "android.permission.CAMERA",
    "android.permission.CHANGE_WIFI_STATE",
    "android.permission.FOREGROUND_SERVICE",
    "android.permission.FOREGROUND_SERVICE_CONNECTED_DEVICE",
    "android.permission.INTERNET",
    "android.permission.POST_NOTIFICATIONS",
    "android.permission.READ_EXTERNAL_STORAGE",
    "android.permission.WRITE_EXTERNAL_STORAGE",
    (
        "dev.supermega.supermega_shop.localpilot."
        "DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION"
    ),
})
_ALLOWED_FAILURE_CODES = frozenset({
    "analyzer_failed",
    "analyzer_invalid",
    "analyzer_missing",
    "apk_invalid",
    "apk_missing",
    "application_id_invalid",
    "application_invalid",
    "capability_invalid",
    "connected_service_present",
    "manifest_invalid",
    "metadata_invalid",
    "permission_present",
    "sdk_mismatch",
    "sdk_missing",
})


class ContractError(Exception):
    def __init__(
        self,
        code,
        *,
        permission_names=(),
        unknown_permission_count=0,
    ):
        super().__init__(code)
        self.permission_names = tuple(permission_names)
        self.unknown_permission_count = unknown_permission_count


def _local_name(tag):
    return tag.rsplit("}", 1)[-1]


def _bounded_analyzer_call(analyzer, arguments, runner=subprocess.run):
    try:
        result = runner(
            [str(analyzer), *arguments],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
            timeout=30,
        )
    except (OSError, subprocess.SubprocessError) as error:
        raise ContractError("analyzer_failed") from error

    stdout = result.stdout
    stderr = result.stderr
    if (
        result.returncode != 0
        or not isinstance(stdout, bytes)
        or not isinstance(stderr, bytes)
        or len(stdout) > _MAX_OUTPUT
        or len(stderr) > _MAX_OUTPUT
    ):
        raise ContractError("analyzer_failed")
    return stdout


def _verify_outputs(application_id_output, manifest_output):
    try:
        application_id = application_id_output.decode("utf-8").strip()
    except UnicodeError as error:
        raise ContractError("application_id_invalid") from error
    if application_id != _EXPECTED_APPLICATION_ID:
        raise ContractError("application_id_invalid")

    try:
        root = ET.fromstring(manifest_output)
    except (ET.ParseError, ValueError) as error:
        raise ContractError("manifest_invalid") from error
    if _local_name(root.tag) != "manifest":
        raise ContractError("manifest_invalid")

    applications = [
        child for child in root if _local_name(child.tag) == "application"
    ]
    if len(applications) != 1:
        raise ContractError("application_invalid")
    application = applications[0]

    android = "{http://schemas.android.com/apk/res/android}"
    metadata_items = [
        child
        for child in application
        if _local_name(child.tag) == "meta-data"
    ]
    metadata_names = [
        child.get(android + "name") for child in metadata_items
    ]
    if (
        any(not name for name in metadata_names)
        or len(set(metadata_names)) != len(metadata_names)
    ):
        raise ContractError("metadata_invalid")
    metadata = {
        child.get(android + "name"): child.get(android + "value")
        for child in metadata_items
    }
    if (
        application.get(android + "label") != _EXPECTED_LABEL
        or metadata.get(_CAPABILITY_NAME) != _CAPABILITY_VALUE
    ):
        raise ContractError("capability_invalid")

    permissions = [
        child
        for child in root
        if _local_name(child.tag).startswith("uses-permission")
    ]
    if permissions:
        permission_names = {
            child.get(android + "name")
            for child in permissions
        }
        known = tuple(sorted(
            name
            for name in permission_names
            if name in _PERMISSION_DIAGNOSTIC_ALLOWLIST
        ))
        unknown_count = sum(
            child.get(android + "name")
            not in _PERMISSION_DIAGNOSTIC_ALLOWLIST
            for child in permissions
        )
        raise ContractError(
            "permission_present",
            permission_names=known,
            unknown_permission_count=unknown_count,
        )

    services = [
        child.get(android + "name")
        for child in application
        if _local_name(child.tag) == "service"
    ]
    if any(
        name and name.endswith(_CONNECTED_SERVICE) for name in services
    ):
        raise ContractError("connected_service_present")


def _resolve_analyzer(environment):
    sdk_root = environment.get("ANDROID_SDK_ROOT", "").strip()
    sdk_home = environment.get("ANDROID_HOME", "").strip()
    if not sdk_root and not sdk_home:
        raise ContractError("sdk_missing")

    resolved = [
        Path(value).resolve(strict=True)
        for value in (sdk_root, sdk_home)
        if value
    ]
    if len(resolved) == 2 and resolved[0] != resolved[1]:
        raise ContractError("sdk_mismatch")

    analyzer = (
        resolved[0] / "cmdline-tools" / "latest" / "bin" / "apkanalyzer"
    )
    try:
        info = analyzer.lstat()
    except OSError as error:
        raise ContractError("analyzer_missing") from error
    if (
        analyzer.is_symlink()
        or not stat.S_ISREG(info.st_mode)
        or not os.access(analyzer, os.X_OK)
    ):
        raise ContractError("analyzer_invalid")
    return analyzer


def verify(apk_path, environment=os.environ, runner=subprocess.run):
    apk = Path(apk_path)
    try:
        info = apk.lstat()
    except OSError as error:
        raise ContractError("apk_missing") from error
    if (
        apk.is_symlink()
        or not stat.S_ISREG(info.st_mode)
        or info.st_size < 1
        or info.st_size > _MAX_APK_BYTES
    ):
        raise ContractError("apk_invalid")

    analyzer = _resolve_analyzer(environment)
    application_id = _bounded_analyzer_call(
        analyzer,
        ["manifest", "application-id", str(apk)],
        runner,
    )
    manifest = _bounded_analyzer_call(
        analyzer,
        ["manifest", "print", str(apk)],
        runner,
    )
    _verify_outputs(application_id, manifest)


def _permission_diagnostic_line(error):
    if (
        type(error) is not ContractError
        or error.args != ("permission_present",)
        or type(error.permission_names) is not tuple
        or type(error.unknown_permission_count) is not int
        or error.unknown_permission_count < 0
        or tuple(sorted(set(error.permission_names))) != error.permission_names
        or any(
            name not in _PERMISSION_DIAGNOSTIC_ALLOWLIST
            for name in error.permission_names
        )
    ):
        return None
    names = ",".join(error.permission_names) or "none"
    return (
        "shop_local_pilot_apk_permission_diagnostic:"
        f"known={names};unknown_count={error.unknown_permission_count}"
    )


def _diagnostic_code(error):
    if (
        type(error) is ContractError
        and len(error.args) == 1
        and error.args[0] in _ALLOWED_FAILURE_CODES
    ):
        return error.args[0]
    return "unexpected_failure"


def main(argv):
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--apk", required=True)
    arguments = parser.parse_args(argv)
    try:
        verify(arguments.apk)
    except (ContractError, OSError, ValueError) as error:
        code = _diagnostic_code(error)
        diagnostic = _permission_diagnostic_line(error)
        if diagnostic is not None:
            print(diagnostic, file=sys.stderr)
        raise SystemExit(
            f"shop_local_pilot_apk_contract_invalid:{code}"
        ) from None
    print("shop_local_pilot_apk_contract_pass")


if __name__ == "__main__":
    main(sys.argv[1:])
