#!/usr/bin/env python3
"""Emit a bounded, sanitized source hint from one Android merger report."""

import os
import re
import stat
import sys
from pathlib import Path

_MAX_REPORT_BYTES = 1024 * 1024
_MAX_REPORT_LINES = 20000
_MAX_LINE_BYTES = 4096
_MAX_SECTION_LINES = 64
_PERMISSION = "android.permission.READ_EXTERNAL_STORAGE"
_NODE = f"uses-permission#{_PERMISSION}"
_PREFIX = "shop_local_pilot_manifest_merger_source_diagnostic"
_PUB_PACKAGES = frozenset({
    "app_links",
    "drift_flutter",
    "file_saver",
    "file_selector_android",
    "flutter_plugin_android_lifecycle",
    "image_picker_android",
    "jni_flutter",
    "libserialport_plus",
    "mobile_scanner",
    "network_info_plus",
    "path_provider_android",
    "shared_preferences_android",
    "sqlcipher_flutter_libs",
    "sqlite3_flutter_libs",
    "unified_esc_pos_printer",
    "url_launcher_android",
})
_PROJECT_ORIGINS = (
    ("/mobile/shop_pos/android/app/src/localPilotDebug/AndroidManifest.xml",
     "project:localPilotDebug"),
    ("/mobile/shop_pos/android/app/src/localPilot/AndroidManifest.xml",
     "project:localPilot"),
    ("/mobile/shop_pos/android/app/src/debug/AndroidManifest.xml",
     "project:debug"),
    ("/mobile/shop_pos/android/app/src/main/AndroidManifest.xml",
     "project:main"),
)
_PUB_MANIFEST = re.compile(
    r"/(?:hosted/)?pub[.]dev/([a-z0-9_]+)-[^/]+/"
    r"android/src/(?:main|debug|profile)/AndroidManifest[.]xml"
)


def _line(state, known=(), unknown_count=0):
    safe = tuple(sorted(set(known)))
    if (
        state not in {
            "found",
            "missing",
            "ambiguous",
            "invalid",
            "unavailable",
            "origin_missing",
        }
        or any(
            token not in {
                *(f"pub:{name}" for name in _PUB_PACKAGES),
                *(token for _, token in _PROJECT_ORIGINS),
                "flutter:sdk",
            }
            for token in safe
        )
        or not isinstance(unknown_count, int)
        or unknown_count < 0
        or unknown_count > _MAX_SECTION_LINES
    ):
        state, safe, unknown_count = "invalid", (), 0
    return (
        f"{_PREFIX}:state={state};"
        f"known={','.join(safe) or 'none'};"
        f"unknown_count={unknown_count}"
    )


def _read_report(path):
    candidate = Path(path)
    descriptor = None
    try:
        info = candidate.lstat()
        if (
            candidate.is_symlink()
            or not stat.S_ISREG(info.st_mode)
            or info.st_size < 1
            or info.st_size > _MAX_REPORT_BYTES
        ):
            raise ValueError("unavailable")
        flags = (
            os.O_RDONLY
            | getattr(os, "O_CLOEXEC", 0)
            | getattr(os, "O_BINARY", 0)
        )
        if hasattr(os, "O_NOFOLLOW"):
            flags |= os.O_NOFOLLOW
        descriptor = os.open(candidate, flags)
        opened = os.fstat(descriptor)
        if (
            not stat.S_ISREG(opened.st_mode)
            or opened.st_size != info.st_size
            or opened.st_size > _MAX_REPORT_BYTES
        ):
            raise ValueError("unavailable")
        chunks = []
        remaining = _MAX_REPORT_BYTES + 1
        while remaining:
            chunk = os.read(descriptor, min(65536, remaining))
            if not chunk:
                break
            chunks.append(chunk)
            remaining -= len(chunk)
        data = b"".join(chunks)
        if len(data) != opened.st_size or len(data) > _MAX_REPORT_BYTES:
            raise ValueError("unavailable")
        return data.decode("utf-8")
    finally:
        if descriptor is not None:
            os.close(descriptor)


def diagnose(path):
    try:
        source = _read_report(path)
    except (OSError, UnicodeError, ValueError):
        return _line("unavailable")
    lines = source.splitlines()
    if (
        not lines
        or len(lines) > _MAX_REPORT_LINES
        or any(len(line.encode("utf-8")) > _MAX_LINE_BYTES for line in lines)
    ):
        return _line("invalid")
    matches = [index for index, line in enumerate(lines) if line.strip() == _NODE]
    if not matches:
        return _line("missing")
    if len(matches) != 1:
        return _line("ambiguous")
    start = matches[0]
    end = len(lines)
    for index in range(start + 1, len(lines)):
        line = lines[index]
        if (
            line
            and not line[0].isspace()
            and ("#" in line or line in {"application", "manifest", "uses-sdk"})
        ):
            end = index
            break
    section = lines[start:end]
    if len(section) > _MAX_SECTION_LINES:
        return _line("invalid")

    known = set()
    unknown = set()
    manifest_lines = 0
    for offset, raw in enumerate(section[1:], start=1):
        normalized = raw.replace("\\", "/")
        if "AndroidManifest.xml" not in normalized:
            continue
        manifest_lines += 1
        matched = False
        for suffix, token in _PROJECT_ORIGINS:
            if suffix in normalized:
                known.add(token)
                matched = True
                break
        if matched:
            continue
        package = _PUB_MANIFEST.search(normalized)
        if package is not None and package.group(1) in _PUB_PACKAGES:
            known.add(f"pub:{package.group(1)}")
            continue
        if "/flutter/packages/flutter_tools/" in normalized:
            known.add("flutter:sdk")
            continue
        unknown.add(offset)
    if manifest_lines == 0:
        return _line("origin_missing")
    return _line("found", known, len(unknown))


def main(argv):
    if len(argv) != 2 or argv[0] != "--report":
        print(_line("unavailable"))
        return 0
    print(diagnose(argv[1]))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
