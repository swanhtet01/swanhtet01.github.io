#!/usr/bin/env python3
"""Read-only, post-build Android identity check; never grants release authority.

The owner-controlled caller supplies the independently reviewed binding digest.
The binding is a same-run build/source/APK attestation, not APK-derived proof of
source provenance. SDK inspectors verify the private snapshot's actual contents.
No signing, keys, installation, network, or JSON-supplied inspector results.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import tempfile
import zipfile

SCHEMA = "supermega.shop.android-artifact-binding.v1"
LIMIT = 250 * 1024 * 1024
OUTPUT_LIMIT = 4 * 1024 * 1024
ABIS = {"arm64-v8a", "armeabi-v7a", "x86_64"}


class Refusal(Exception):
    """Fixed diagnostic only; never include raw tool output or paths."""


def need(ok, code):
    if not ok:
        raise Refusal(code)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def hex_value(value, size):
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{%d}" % size, value) is not None


def file_digest(path, limit=LIMIT):
    path = Path(path)
    try:
        before = path.lstat()
        need(stat.S_ISREG(before.st_mode) and 0 < before.st_size <= limit, "file_invalid")
        h = hashlib.sha256()
        count = 0
        with path.open("rb") as stream:
            opened = os.fstat(stream.fileno())
            need((before.st_dev, before.st_ino) == (opened.st_dev, opened.st_ino), "file_changed")
            for block in iter(lambda: stream.read(1024 * 1024), b""):
                count += len(block)
                need(count <= limit, "file_invalid")
                h.update(block)
        after = path.lstat()
        need((before.st_dev, before.st_ino, before.st_size, before.st_mtime_ns) ==
             (after.st_dev, after.st_ino, after.st_size, after.st_mtime_ns)
             and count == before.st_size, "file_changed")
        return count, h.hexdigest()
    except OSError:
        raise Refusal("file_unavailable") from None


def unique_object(items):
    out = {}
    for key, value in items:
        need(key not in out, "binding_invalid")
        out[key] = value
    return out


def read_binding(path, expected_hash):
    need(hex_value(expected_hash, 64), "binding_digest_invalid")
    file_digest(path, 16384)
    raw = Path(path).read_bytes()
    need(digest(raw) == expected_hash, "binding_digest_mismatch")
    try:
        b = json.loads(raw, object_pairs_hook=unique_object)
    except (ValueError, UnicodeError):
        raise Refusal("binding_invalid") from None
    fields = {"schema", "profile", "buildType", "sourceSha", "sourceTree", "nativeTree",
              "apkSha256", "apkBytes", "applicationId", "versionCode", "versionName",
              "abis", "certificateSha256", "tools"}
    need(type(b) is dict and set(b) == fields, "binding_invalid")
    need(b["schema"] == SCHEMA and b["profile"] == "production"
         and b["buildType"] == "release", "binding_invalid")
    need(all(hex_value(b[k], 40) for k in ("sourceSha", "sourceTree", "nativeTree"))
         and all(hex_value(b[k], 64) for k in ("apkSha256", "certificateSha256")), "binding_invalid")
    need(type(b["apkBytes"]) is int and 0 < b["apkBytes"] <= LIMIT, "binding_invalid")
    package = b["applicationId"]
    need(isinstance(package, str) and re.fullmatch(r"[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*){2,}", package)
         and len(package) <= 150 and package != "dev.supermega.supermega_shop"
         and not any(part in {"qa", "debug", "localpilot"} for part in package.split(".")), "binding_invalid")
    need(type(b["versionCode"]) is int and 1 < b["versionCode"] <= 2100000000
         and isinstance(b["versionName"], str)
         and re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(?:[-+][A-Za-z0-9.-]+)?", b["versionName"])
         and len(b["versionName"]) <= 80, "binding_invalid")
    need(type(b["abis"]) is list and b["abis"] and all(type(v) is str for v in b["abis"])
         and set(b["abis"]) <= ABIS and b["abis"] == sorted(set(b["abis"])), "binding_invalid")
    need(type(b["tools"]) is dict and set(b["tools"]) == {"java", "apksignerJar", "aapt2"}
         and all(hex_value(v, 64) for v in b["tools"].values()), "binding_invalid")
    return b


def check_source(root, binding):
    def git(*args):
        try:
            r = subprocess.run(["git", "--no-optional-locks", "-c", "core.fsmonitor=false",
                                "-C", str(root), *args],
                               capture_output=True, timeout=15, check=False)
            need(r.returncode == 0 and len(r.stdout) <= OUTPUT_LIMIT, "source_unavailable")
            return r.stdout.decode("utf-8").strip()
        except (OSError, subprocess.SubprocessError, UnicodeError):
            raise Refusal("source_unavailable") from None
    flags = git("ls-files", "-v", "-z")
    need(all(row.startswith("H ") for row in flags.split("\0") if row), "source_index_flags")
    need(not git("status", "--porcelain", "--untracked-files=all"), "source_dirty")
    for key, revision in (("sourceSha", "HEAD"), ("sourceTree", "HEAD^{tree}"),
                          ("nativeTree", "HEAD:mobile/shop_pos")):
        need(git("rev-parse", "--verify", revision) == binding[key], "source_mismatch")


def check_archive(apk, expected_abis):
    try:
        with zipfile.ZipFile(apk) as z:
            items = z.infolist()
            names = [item.filename for item in items]
            need(0 < len(names) < 100000 and len(names) == len(set(names)), "apk_inventory_invalid")
            need("AndroidManifest.xml" in names and "classes.dex" in names, "apk_inventory_invalid")
            need(sum(i.file_size for i in items) <= 900 * 1024 * 1024, "apk_inventory_invalid")
            for i in items:
                need(not i.flag_bits & 1 and not i.filename.startswith("/") and "\\" not in i.filename
                     and all(p not in {"", ".", ".."} for p in i.filename.rstrip("/").split("/")),
                     "apk_inventory_invalid")
            libs = [n for n in names if n.startswith("lib/") and not n.endswith("/")]
            parsed = [re.fullmatch(r"lib/([^/]+)/[^/]+\.so", n) for n in libs]
            need(libs and all(parsed), "apk_abi_mismatch")
            abis = sorted({m.group(1) for m in parsed})
            need(abis == expected_abis and all(
                f"lib/{abi}/{name}.so" in names for abi in abis for name in ("libflutter", "libapp")),
                "apk_abi_mismatch")
    except (OSError, zipfile.BadZipFile):
        raise Refusal("apk_inventory_invalid") from None


def check_signer(text, expected):
    need(text.splitlines() and text.splitlines()[0] == "Verifies", "signature_invalid")
    need(re.findall(r"^Number of signers: (\d+)$", text, re.M) == ["1"], "signature_invalid")
    certs = re.findall(r"^Signer #(\d+) certificate SHA-256 digest: ([0-9a-fA-F]{64})$", text, re.M)
    subjects = re.findall(r"^Signer #(\d+) certificate DN: ([^\r\n]{1,512})$", text, re.M)
    need(len(certs) == len(subjects) == 1 and certs[0][0] == subjects[0][0] == "1"
         and certs[0][1].lower() == expected, "signature_identity_mismatch")
    need("android debug" not in subjects[0][1].lower(), "debug_certificate")
    need(re.search(r"^Verified using v[23] scheme \(APK Signature Scheme v[23]\): true$", text, re.M),
         "signature_scheme_invalid")


def check_manifest(badging, tree, binding):
    rows = re.findall(r"^package: name='([^']+)' versionCode='([0-9]+)' versionName='([^']+)'[^\r\n]*$",
                      badging, re.M)
    need(rows == [(binding["applicationId"], str(binding["versionCode"]), binding["versionName"])],
         "apk_identity_mismatch")
    native = re.findall(r"^native-code:((?: '[A-Za-z0-9_-]+')+)\s*$", badging, re.M)
    need(len(native) == 1 and sorted(re.findall(r"'([^']+)'", native[0])) == binding["abis"], "apk_abi_mismatch")
    need("application-debuggable" not in badging and "application-testOnly" not in badging,
         "apk_debug_or_test")
    need(len(re.findall(r"^\s*E: application \(line=\d+\)\s*$", tree, re.M)) == 1, "manifest_invalid")
    need("dev.supermega.shop.qa." not in tree and "dev.supermega.shop.localPilot." not in tree,
         "apk_debug_or_test")
    for flag in ("debuggable", "testOnly"):
        lines = [line for line in tree.splitlines() if flag in line]
        need(len(lines) <= 1, "manifest_invalid")
        for line in lines:
            need(re.fullmatch(r"\s*A: (?:android:|http://schemas.android.com/apk/res/android:)" + flag +
                             r"\(0x[0-9a-fA-F]{8}\)=(?:false|\(type 0x12\)0x0)(?: \(Raw: \"false\"\))?\s*", line),
                 "apk_debug_or_test")


def run_inspector(command, *, scratch):
    # Trusted, digest-pinned SDK/JRE only. No shell and no raw diagnostic output.
    try:
        with tempfile.TemporaryFile(dir=scratch) as out, tempfile.TemporaryFile(dir=scratch) as err:
            r = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=out, stderr=err,
                               timeout=30, check=False,
                               env={k: v for k, v in os.environ.items() if k not in {
                                   "JAVA_TOOL_OPTIONS", "_JAVA_OPTIONS", "JDK_JAVA_OPTIONS", "CLASSPATH"}})
            need(r.returncode == 0 and 0 < out.tell() <= OUTPUT_LIMIT and err.tell() <= OUTPUT_LIMIT,
                 "inspector_failed")
            out.seek(0)
            return out.read().decode("utf-8")
    except (OSError, subprocess.SubprocessError, UnicodeError):
        raise Refusal("inspector_failed") from None


def verify(apk, source_root, binding_path, binding_sha256, tools, scratch, *, inspect=None):
    b = read_binding(binding_path, binding_sha256)
    need(set(tools) == set(b["tools"]), "tool_mismatch")
    need(all(Path(p).is_absolute() for p in tools.values()), "tool_path_invalid")
    check_source(source_root, b)
    def check_inputs():
        need(file_digest(apk) == (b["apkBytes"], b["apkSha256"]), "apk_mismatch")
        for name, path in tools.items():
            need(file_digest(path)[1] == b["tools"][name], "tool_mismatch")
    check_inputs()
    with tempfile.TemporaryDirectory(prefix="shop-signature-readback.", dir=scratch) as directory:
        snapshot = Path(directory) / "artifact.apk"
        with Path(apk).open("rb") as src, snapshot.open("xb") as dst:
            count = 0
            for block in iter(lambda: src.read(1024 * 1024), b""):
                count += len(block)
                need(count <= b["apkBytes"], "apk_mismatch")
                dst.write(block)
        snapshot.chmod(0o400)
        need(file_digest(snapshot) == (b["apkBytes"], b["apkSha256"]), "apk_mismatch")
        check_archive(snapshot, b["abis"])
        commands = [
            [str(tools["java"]), "-jar", str(tools["apksignerJar"]), "verify", "--verbose", "--print-certs", str(snapshot)],
            [str(tools["aapt2"]), "dump", "badging", str(snapshot)],
            [str(tools["aapt2"]), "dump", "xmltree", str(snapshot), "--file", "AndroidManifest.xml"],
        ]
        outputs = []
        for command in commands:
            check_inputs()
            output = inspect(command) if inspect is not None else run_inspector(command, scratch=directory)
            need(type(output) is str and 0 < len(output.encode()) <= OUTPUT_LIMIT, "inspector_failed")
            outputs.append(output)
            check_inputs()
            need(file_digest(snapshot) == (b["apkBytes"], b["apkSha256"]), "apk_mismatch")
        check_signer(outputs[0], b["certificateSha256"])
        check_manifest(outputs[1], outputs[2], b)
    check_source(source_root, b)
    need(file_digest(binding_path, 16384)[1] == binding_sha256, "binding_digest_mismatch")
    return {"schema": "supermega.shop.android-artifact-readback.v1", "status": "verified-identity-only",
            "bindingSha256": binding_sha256,
            **{k: b[k] for k in ("sourceSha", "sourceTree", "nativeTree", "apkSha256", "apkBytes",
                                 "applicationId", "versionCode", "versionName", "abis", "certificateSha256")},
            "inspectorPins": b["tools"], "releaseArtifactAuthorized": False, "promotionEligible": False}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("apk", "source-root", "binding", "binding-sha256", "java", "apksigner-jar", "aapt2", "scratch"):
        p.add_argument("--" + name, required=True)
    args = p.parse_args()
    try:
        result = verify(Path(args.apk), Path(args.source_root), Path(args.binding), args.binding_sha256,
                        {"java": Path(args.java), "apksignerJar": Path(args.apksigner_jar), "aapt2": Path(args.aapt2)},
                        Path(args.scratch))
        print(json.dumps(result, sort_keys=True))
    except (Refusal, OSError, ValueError) as error:
        code = str(error) if isinstance(error, Refusal) else "input_unavailable"
        print(json.dumps({"status": "refused", "error": code, "releaseArtifactAuthorized": False}))
        raise SystemExit(1)


if __name__ == "__main__":
    main()
