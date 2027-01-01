"""Offline contract tests; SDK output is simulated, never signing evidence."""
import copy
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
import zipfile

from verify_shop_android_release_artifact import Refusal, verify, read_binding, run_inspector


def sha(data):
    return hashlib.sha256(data).hexdigest()


class AdmissionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="signing-fixture.", dir=Path(__file__).resolve().parents[2])
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.repo = self.root / "source"
        (self.repo / "mobile/shop_pos").mkdir(parents=True)
        (self.repo / "mobile/shop_pos/fixture.txt").write_text("fictional source\n")
        self.git("init", "-q")
        self.git("add", ".")
        self.git("-c", "user.name=Synthetic", "-c", "user.email=fixture@example.invalid",
                 "commit", "-qm", "fictional input")
        self.apk = self.root / "fixture.apk"
        with zipfile.ZipFile(self.apk, "w") as z:
            for name in ("AndroidManifest.xml", "classes.dex",
                         "lib/arm64-v8a/libflutter.so", "lib/arm64-v8a/libapp.so"):
                z.writestr(name, b"synthetic, not executable")
        self.tools = {}
        for name in ("java", "apksignerJar", "aapt2"):
            p = self.root / name
            p.write_bytes(("inert " + name).encode())
            self.tools[name] = p
        self.binding = {
            "schema": "supermega.shop.android-artifact-binding.v1",
            "profile": "production", "buildType": "release",
            "sourceSha": self.git("rev-parse", "HEAD"),
            "sourceTree": self.git("rev-parse", "HEAD^{tree}"),
            "nativeTree": self.git("rev-parse", "HEAD:mobile/shop_pos"),
            "apkSha256": sha(self.apk.read_bytes()), "apkBytes": self.apk.stat().st_size,
            "applicationId": "dev.supermega.signingfixture", "versionCode": 42,
            "versionName": "1.2.0", "abis": ["arm64-v8a"],
            "certificateSha256": "a" * 64,
            "tools": {k: sha(p.read_bytes()) for k, p in self.tools.items()},
        }
        self.signer = ("Verifies\nVerified using v2 scheme (APK Signature Scheme v2): true\n"
                       "Number of signers: 1\nSigner #1 certificate DN: CN=Fictional QA Only\n"
                       "Signer #1 certificate SHA-256 digest: " + "a" * 64 + "\n")
        self.badging = ("package: name='dev.supermega.signingfixture' versionCode='42' "
                        "versionName='1.2.0' platformBuildVersionName='16'\n"
                        "native-code: 'arm64-v8a'\n")
        self.xmltree = "E: manifest (line=1)\n  E: application (line=2)\n"
        self.calls = []

    def git(self, *args):
        return subprocess.check_output(["git", "-C", str(self.repo), *args],
                                       stderr=subprocess.PIPE, text=True).strip()

    def inspect(self, command):
        self.calls.append(command)
        if "verify" in command:
            return self.signer
        return self.badging if "badging" in command else self.xmltree

    def check(self, binding=None, inspect=None, trusted_hash=None):
        raw = json.dumps(binding or self.binding, sort_keys=True).encode()
        p = self.root / "binding.json"
        p.write_bytes(raw)
        return verify(self.apk, self.repo, p, trusted_hash or sha(raw), self.tools,
                      self.root, inspect=inspect or self.inspect)

    def test_exact_binding_checks_actual_file_source_and_inspector_invocations(self):
        result = self.check()
        self.assertEqual(result["status"], "verified-identity-only")
        self.assertEqual(result["apkSha256"], self.binding["apkSha256"])
        self.assertFalse(result["releaseArtifactAuthorized"])
        self.assertFalse(result["promotionEligible"])
        self.assertEqual(len(self.calls), 3)
        self.assertIn("--print-certs", self.calls[0])
        self.assertEqual(self.calls[1][1:3], ["dump", "badging"])
        self.assertEqual(self.calls[2][1:3], ["dump", "xmltree"])

    def test_binding_digest_is_external_and_must_match(self):
        with self.assertRaisesRegex(Refusal, "binding_digest_mismatch"):
            self.check(trusted_hash="b" * 64)
        self.assertFalse(self.calls)

    def test_source_identity_mutations_refused(self):
        for key in ("sourceSha", "sourceTree", "nativeTree"):
            b = copy.deepcopy(self.binding)
            b[key] = "b" * 40
            with self.subTest(key=key), self.assertRaisesRegex(Refusal, "source_mismatch"):
                self.check(b)

    def test_dirty_and_untracked_source_refused(self):
        p = self.repo / "mobile/shop_pos/fixture.txt"
        p.write_text("changed")
        with self.assertRaisesRegex(Refusal, "source_dirty"):
            self.check()
        p.write_text("fictional source\n")
        (self.repo / "untracked").write_text("changed")
        with self.assertRaisesRegex(Refusal, "source_dirty"):
            self.check()

    def test_artifact_replacement_before_and_during_inspection_refused(self):
        original = self.apk.read_bytes()
        self.apk.write_bytes(original + b"replacement")
        with self.assertRaisesRegex(Refusal, "apk_mismatch"):
            self.check()
        self.apk.write_bytes(original)
        def replacing(command):
            self.apk.write_bytes(original + b"replacement")
            return self.inspect(command)
        with self.assertRaisesRegex(Refusal, "apk_mismatch"):
            self.check(inspect=replacing)

    def test_tool_replacement_refused(self):
        self.tools["apksignerJar"].write_bytes(b"different")
        with self.assertRaisesRegex(Refusal, "tool_mismatch"):
            self.check()
        self.assertFalse(self.calls)

    def test_tool_replaced_during_read_refused(self):
        def replacing(command):
            self.tools["java"].write_bytes(b"different")
            return self.inspect(command)
        with self.assertRaisesRegex(Refusal, "tool_mismatch"):
            self.check(inspect=replacing)

    def test_relative_inspector_path_cannot_resolve_from_path(self):
        self.tools["java"] = Path("java")
        with self.assertRaisesRegex(Refusal, "tool_path_invalid"):
            self.check()

    def test_symlink_apk_refused(self):
        target = self.root / "target.apk"
        self.apk.rename(target)
        self.apk.symlink_to(target)
        with self.assertRaisesRegex(Refusal, "file_invalid"):
            self.check()

    def test_hidden_source_changes_refused(self):
        self.git("update-index", "--skip-worktree", "mobile/shop_pos/fixture.txt")
        (self.repo / "mobile/shop_pos/fixture.txt").write_text("changed")
        with self.assertRaisesRegex(Refusal, "source_index_flags"):
            self.check()

    def test_duplicate_binding_keys_refused(self):
        raw = b'{"schema":"one","schema":"two"}'
        p = self.root / "duplicate.json"
        p.write_bytes(raw)
        with self.assertRaisesRegex(Refusal, "binding_invalid"):
            read_binding(p, sha(raw))

    def test_real_failed_process_diagnostic_is_bounded(self):
        import sys
        with self.assertRaisesRegex(Refusal, "^inspector_failed$"):
            run_inspector([sys.executable, "-c", "import sys; print('fictional-private-output'); sys.exit(1)"],
                          scratch=self.root)

    def test_source_changed_by_inspector_refused_at_final_check(self):
        def changing(command):
            (self.repo / "mobile/shop_pos/fixture.txt").write_text("changed")
            return self.inspect(command)
        with self.assertRaisesRegex(Refusal, "source_dirty"):
            self.check(inspect=changing)

    def test_explicit_false_manifest_attributes_accepted(self):
        self.xmltree += ('    A: android:debuggable(0x0101000f)=false\n'
                         '    A: android:testOnly(0x01010272)=(type 0x12)0x0\n')
        self.assertEqual(self.check()["status"], "verified-identity-only")

    def test_unicode_source_paths_do_not_break_source_observation(self):
        (self.repo / "mobile/shop_pos/မြန်မာ.txt").write_text("fictional")
        self.git("add", ".")
        self.git("-c", "user.name=Synthetic", "-c", "user.email=fixture@example.invalid",
                 "commit", "-qm", "unicode fixture")
        self.binding.update(sourceSha=self.git("rev-parse", "HEAD"),
                            sourceTree=self.git("rev-parse", "HEAD^{tree}"),
                            nativeTree=self.git("rev-parse", "HEAD:mobile/shop_pos"))
        self.assertEqual(self.check()["status"], "verified-identity-only")

    def test_cli_rejects_untrusted_binding_without_inspector_execution(self):
        import sys
        p = self.root / "untrusted.json"
        p.write_text(json.dumps(self.binding))
        command = [sys.executable, str(Path(__file__).with_name("verify_shop_android_release_artifact.py")),
                   "--apk", str(self.apk), "--source-root", str(self.repo),
                   "--binding", str(p), "--binding-sha256", "b" * 64,
                   "--java", str(self.tools["java"]), "--apksigner-jar", str(self.tools["apksignerJar"]),
                   "--aapt2", str(self.tools["aapt2"]), "--scratch", str(self.root)]
        r = subprocess.run(command, capture_output=True, text=True, timeout=15)
        self.assertEqual(r.returncode, 1)
        self.assertEqual(json.loads(r.stdout), {"status": "refused", "error": "binding_digest_mismatch",
                                             "releaseArtifactAuthorized": False})
        self.assertEqual(r.stderr, "")

    def test_unsigned_apk_tool_failure_refused_without_raw_output(self):
        def unsigned(command):
            raise Refusal("inspector_failed")
        with self.assertRaisesRegex(Refusal, "^inspector_failed$"):
            self.check(inspect=unsigned)

    def test_debug_testonly_and_qa_artifacts_refused(self):
        for flag in ("debuggable", "testOnly"):
            for value in ("true", "(type 0x12)0xffffffff", "@0x7f010001"):
                self.xmltree = ("E: manifest (line=1)\n  E: application (line=2)\n"
                    f"    A: android:{flag}(0x0101000f)={value}\n")
                with self.subTest(flag=flag, value=value), self.assertRaises(Refusal):
                    self.check()
        self.xmltree = "E: manifest (line=1)\n  E: application (line=2)\n"
        self.badging += "application-debuggable\n"
        with self.assertRaises(Refusal):
            self.check()

    def test_debug_certificate_rejected_even_if_digest_matches(self):
        self.signer = self.signer.replace("Fictional QA Only", "Android Debug")
        with self.assertRaisesRegex(Refusal, "debug_certificate"):
            self.check()

    def test_signer_missing_wrong_multiple_or_v1_only_refused(self):
        original = self.signer
        for changed in (original.replace("a" * 64, "b" * 64), "DOES NOT VERIFY\n",
                        original.replace("Number of signers: 1", "Number of signers: 2"),
                        original.replace("v2): true", "v2): false"),
                        original + "Signer #2 certificate SHA-256 digest: " + "c" * 64 + "\n"):
            self.signer = changed
            with self.subTest(changed=changed[:30]), self.assertRaises(Refusal):
                self.check()

    def test_package_version_and_abi_mismatch_refused(self):
        original = self.badging
        for old, new in (("signingfixture", "signingfixture.qa"), ("'42'", "'43'"),
                         ("'1.2.0'", "'1.2.1'"), ("arm64-v8a", "x86_64")):
            self.badging = original.replace(old, new)
            with self.subTest(old=old), self.assertRaises(Refusal):
                self.check()

    def test_qa_default_and_malformed_binding_refused(self):
        for key, value in (("profile", "synthetic_qa_v1"), ("buildType", "debug"),
                           ("applicationId", "dev.supermega.supermega_shop"),
                           ("applicationId", "dev.supermega.shop.qa"),
                           ("applicationId", "dev.supermega.shop.localpilot"),
                           ("versionCode", True), ("versionName", ""),
                           ("abis", ["arm64-v8a", "arm64-v8a"]),
                           ("certificateSha256", "unknown"), ("approved", True)):
            b = copy.deepcopy(self.binding)
            b[key] = value
            with self.subTest(key=key, value=value), self.assertRaises(Refusal):
                self.check(b)

    def test_duplicate_zip_members_refused(self):
        import warnings
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            with zipfile.ZipFile(self.apk, "a") as z:
                z.writestr("classes.dex", b"duplicate")
        self.binding.update(apkSha256=sha(self.apk.read_bytes()), apkBytes=self.apk.stat().st_size)
        with self.assertRaisesRegex(Refusal, "apk_inventory_invalid"):
            self.check()


if __name__ == "__main__":
    unittest.main()
