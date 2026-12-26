#!/usr/bin/env python3
"""Emit bounded, sanitized metadata and source hints for one Local Pilot merger report."""

import os
import re
import stat
import sys
from pathlib import Path

_MAX_REPORT_BYTES = 8 * 1024 * 1024
_SMALL_REPORT_BYTES = 1024 * 1024
_MAX_REPORT_LINES = 100000
_MAX_LINE_BYTES = 4096
_MAX_SECTION_LINES = 128
_MAX_DIRECTORY_ENTRIES = 256
_MAX_WRONG_VARIANTS = 64
_PERMISSION = "android.permission.READ_EXTERNAL_STORAGE"
_NODE = f"uses-permission#{_PERMISSION}"
_PREFIX = "shop_local_pilot_manifest_merger_source_diagnostic"
_CANDIDATES = (
    (
        "agp_base_name",
        "manifest-merger-localPilot-debug-report.txt",
    ),
    (
        "combined_variant",
        "manifest-merger-localPilotDebug-report.txt",
    ),
)
_REPORT_NAME = re.compile(r"^manifest-merger-[A-Za-z0-9_-]+-report[.]txt$")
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


def _line(
    state,
    *,
    candidate="none",
    regular="none",
    size="none",
    known=(),
    unknown_count=0,
    wrong_variant_count=0,
):
    safe = tuple(sorted(set(known)))
    allowed_states = {
        "found",
        "missing",
        "wrong_variant",
        "multiple",
        "nonregular",
        "empty",
        "oversize",
        "permission_missing",
        "ambiguous",
        "invalid",
        "unavailable",
        "origin_missing",
    }
    allowed_candidates = {
        *(token for token, _ in _CANDIDATES),
        "none",
        "multiple",
    }
    allowed_known = {
        *(f"pub:{name}" for name in _PUB_PACKAGES),
        *(token for _, token in _PROJECT_ORIGINS),
        "flutter:sdk",
    }
    if (
        state not in allowed_states
        or candidate not in allowed_candidates
        or regular not in {"yes", "no", "none", "mixed"}
        or size not in {"empty", "small", "bounded", "oversize", "none", "mixed"}
        or any(token not in allowed_known for token in safe)
        or not isinstance(unknown_count, int)
        or unknown_count < 0
        or unknown_count > _MAX_SECTION_LINES
        or not isinstance(wrong_variant_count, int)
        or wrong_variant_count < 0
        or wrong_variant_count > _MAX_WRONG_VARIANTS
    ):
        state = "invalid"
        candidate = "none"
        regular = "none"
        size = "none"
        safe = ()
        unknown_count = 0
        wrong_variant_count = 0
    return (
        f"{_PREFIX}:state={state};"
        f"candidate={candidate};"
        f"regular={regular};"
        f"size={size};"
        f"known={','.join(safe) or 'none'};"
        f"unknown_count={unknown_count};"
        f"wrong_variant_count={wrong_variant_count}"
    )


def _size_bucket(size):
    if size == 0:
        return "empty"
    if size <= _SMALL_REPORT_BYTES:
        return "small"
    if size <= _MAX_REPORT_BYTES:
        return "bounded"
    return "oversize"


def _read_report(candidate, expected):
    descriptor = None
    try:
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
            or opened.st_size != expected.st_size
            or opened.st_size < 1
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


def _parse(source):
    lines = source.splitlines()
    if (
        not lines
        or len(lines) > _MAX_REPORT_LINES
        or any(len(line.encode("utf-8")) > _MAX_LINE_BYTES for line in lines)
    ):
        return "invalid", (), 0
    matches = [index for index, line in enumerate(lines) if line.strip() == _NODE]
    if not matches:
        return "permission_missing", (), 0
    if len(matches) != 1:
        return "ambiguous", (), 0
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
        return "invalid", (), 0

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
        return "origin_missing", (), 0
    return "found", known, len(unknown)


def diagnose(directory):
    root = Path(directory)
    try:
        root_info = root.lstat()
        if root.is_symlink() or not stat.S_ISDIR(root_info.st_mode):
            return _line("unavailable")
        names = set()
        entry_count = 0
        with os.scandir(root) as entries:
            for entry in entries:
                entry_count += 1
                if entry_count > _MAX_DIRECTORY_ENTRIES:
                    return _line("invalid")
                names.add(entry.name)
    except OSError:
        return _line("unavailable")
    candidate_names = {name for _, name in _CANDIDATES}
    wrong_variants = {
        name
        for name in names
        if _REPORT_NAME.fullmatch(name) and name not in candidate_names
    }
    if len(wrong_variants) > _MAX_WRONG_VARIANTS:
        return _line("invalid")
    wrong_count = len(wrong_variants)
    existing = [
        (token, root / name)
        for token, name in _CANDIDATES
        if name in names
    ]
    if not existing:
        return _line(
            "wrong_variant" if wrong_count else "missing",
            wrong_variant_count=wrong_count,
        )
    if len(existing) != 1:
        return _line(
            "multiple",
            candidate="multiple",
            regular="mixed",
            size="mixed",
            wrong_variant_count=wrong_count,
        )

    token, candidate = existing[0]
    try:
        info = candidate.lstat()
    except OSError:
        return _line(
            "unavailable",
            candidate=token,
            wrong_variant_count=wrong_count,
        )
    if candidate.is_symlink() or not stat.S_ISREG(info.st_mode):
        return _line(
            "nonregular",
            candidate=token,
            regular="no",
            wrong_variant_count=wrong_count,
        )
    size = _size_bucket(info.st_size)
    if size == "empty":
        return _line(
            "empty",
            candidate=token,
            regular="yes",
            size=size,
            wrong_variant_count=wrong_count,
        )
    if size == "oversize":
        return _line(
            "oversize",
            candidate=token,
            regular="yes",
            size=size,
            wrong_variant_count=wrong_count,
        )
    try:
        source = _read_report(candidate, info)
    except (OSError, UnicodeError, ValueError):
        return _line(
            "unavailable",
            candidate=token,
            regular="yes",
            size=size,
            wrong_variant_count=wrong_count,
        )
    state, known, unknown_count = _parse(source)
    return _line(
        state,
        candidate=token,
        regular="yes",
        size=size,
        known=known,
        unknown_count=unknown_count,
        wrong_variant_count=wrong_count,
    )


def main(argv):
    if len(argv) != 2 or argv[0] != "--reports-dir":
        print(_line("unavailable"))
        return 0
    print(diagnose(argv[1]))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
