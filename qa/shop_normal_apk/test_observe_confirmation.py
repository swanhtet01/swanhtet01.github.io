"""Focused tests for the ordinary installed-QA startup confirmation."""

import queue
import io
import os
import json
import subprocess
import tempfile
from unittest.mock import patch
import unittest
from pathlib import Path

import observe_sell_transition as observer

classify_result = observer.classify_result
log_reader = observer.log_reader


class FakeLogProcess:
    def __init__(self, raw):
        self.stdout = io.BytesIO(raw)


def messages_for(raw):
    messages = queue.Queue()
    stream = b"  70.000000 77 77 I ShopArm : fresh\n  140.000000 42 42 I flutter : " + raw
    log_reader(FakeLogProcess(stream), messages, "fresh")
    assert messages.get_nowait() == "armed"
    return list(messages.queue)


class ConfirmationMarkerTests(unittest.TestCase):
    def test_runner_waits_for_live_observer_before_tapping(self):
        root = Path(__file__).resolve().parent
        runner = (root / "run_flow.sh").read_text(encoding="utf-8")
        source = (root / "observe_sell_transition.py").read_text(encoding="utf-8")
        ready = 'Path("exact/sell-observer.ready").open("x"'
        self.assertIn("test ! -e exact/sell-observer.ready", runner)
        self.assertLess(source.index("thread.start()"), source.index(ready))
        self.assertLess(
            runner.index("grep -Fxq READY exact/sell-observer.ready"),
            runner.index("exact/sell-transition-probe.yaml; then"),
        )

    def test_measured_elapsed_confirmation_is_accepted(self):
        for elapsed in (0, 7, 52, 120000):
            with self.subTest(elapsed=elapsed):
                raw = (
                    f"SUPERMEGA_SHOP_STARTUP_STAGE_V1:start_confirmed:{elapsed}\n"
                    .encode("ascii")
                )
                self.assertEqual(messages_for(raw), [("confirmed", 140000000, "42"), "closed"])

    def test_device_clock_includes_delivery_excludes_arming(self):
        raw = (observer.MARKER + "7\n").encode()
        _, tick, _ = messages_for(raw)[0]
        self.assertEqual(observer.witness_ms(tick,200000000),60000)
        self.assertEqual(observer.witness_ms(tick,200000001),60001)
        self.assertEqual(observer.witness_ms(tick,200001000),60001)
        with self.assertRaises(ValueError):
            observer.witness_ms(tick,tick-1)

    def test_malformed_or_wrong_stage_does_not_confirm(self):
        for suffix in (
            "0007",
            "-1",
            "120001",
            "52extra",
            "",
        ):
            with self.subTest(suffix=suffix):
                raw = (
                    f"SUPERMEGA_SHOP_STARTUP_STAGE_V1:start_confirmed:{suffix}\n"
                    .encode("ascii")
                )
                self.assertEqual(messages_for(raw), ["closed"])
        self.assertEqual(
            messages_for(
                b"SUPERMEGA_SHOP_STARTUP_STAGE_V1:database_reserved:52\n"
            ),
            ["closed"],
        )


    def test_closed_timeout_and_pid(self):
        for msg, reason in [("closed","stream_closed"), (None,"confirmation_timeout"),
                            (("confirmed",7,"41"),"pid_mismatch")]:
            with patch.object(observer, "current_pid", return_value="42"):
                self.assertEqual(observer.confirmation_error(msg), reason)

    def test_binding_context(self):
        env = dict(GITHUB_RUN_ID="9", SHOP_SOURCE_SHA="a"*40, SHOP_SOURCE_TREE="b"*40,
                   GITHUB_HEAD_REF="codex/postgres17-provenance-integration-20261031")
        b = dict(runId="9", sourceSha="a"*40, sourceTree="b"*40)
        self.assertTrue(observer.context_ok(b,env))
        for key in env:
            self.assertFalse(observer.context_ok(b,{**env,key:"wrong"}))

    def test_strict_limit_and_sampling(self):
        for ms, result in [(60000,"within_limit"),(60001,"late_transition")]:
            self.assertEqual(classify_result("exact_enabled_clickable",ms),result)
        self.assertEqual(observer.classify_deadline({"sampleCount":0}),"observer_failure")
        self.assertEqual(classify_result("ambiguous",1),"ambiguous")

    def test_stale_and_oversize(self):
        q=queue.Queue()
        line=b"  140.000000 42 42 I flutter : "+observer.MARKER.encode()+b"1\n"
        raw=line+b"  70.000000 77 77 I ShopArm : fresh\n"+b"x"*4096+line
        log_reader(FakeLogProcess(raw),q,"fresh")
        self.assertEqual(list(q.queue),["armed","closed"])


    def test_same_pid_frame_is_optional_and_never_substitutes_for_sell(self):
        marker = b"101.000001 42 42 I flutter : " + observer.MARKER.encode() + b"0\n"
        frame = b"159.100001 42 42 I flutter : SUPERMEGA_SHOP_SELL_FRAME_V1\n"
        for data, expected in [(frame, 58100), (b"", None), (frame * 2, None),
                               (frame.replace(b"42", b"43"), None),
                               (frame.replace(b"159", b"100"), None),
                               (frame.replace(b"159", b"163"), None),
                               (frame.replace(b"V1", b"V1 private"), None)]:
            q = queue.Queue()
            raw = (b"1.000000 7 7 I ShopArm : fresh\n" + marker + data +
                   b"162.300001 7 7 I ShopArm : fresh_end\n")
            log_reader(FakeLogProcess(raw), q, "fresh")
            end = list(q.queue)[2]
            self.assertEqual(end, ("end", 162300001, expected) if expected is not None
                             else ("end", 162300001))
            self.assertEqual(classify_result("exact_enabled_clickable",
                             observer.witness_ms(101000001, end[1])), "late_transition")

    def test_real_reader_end_and_duplicate(self):
        for duplicate in (False, True):
            q = queue.Queue()
            marker = b"101.000001 42 42 I flutter : " + observer.MARKER.encode() + b"52\n"
            raw = (b"1.000000 7 7 I ShopArm : unique\n" + marker +
                   (marker if duplicate else b"") + b"161.000001 7 7 I ShopArm : unique_end\n")
            log_reader(FakeLogProcess(raw),q,"unique")
            self.assertEqual(list(q.queue),["armed",("confirmed",101000001,"42"),
                "invalid" if duplicate else ("end",161000001),"closed"])

    def test_failure_trap_preserves_status_and_redacts(self):
        root = Path(__file__).resolve().parent
        runner = (root / "run_flow.sh").read_text()
        prefix = runner.split("export MAESTRO_CLI_NO_ANALYTICS",1)[0]
        binding = dict(schema="supermega.shop_normal_apk_binding.v1",status="PASS",
            applicationId=observer.APP_ID,internalOnly=True,promotionEligible=False,
            merchantQa=False,runId="9",sourceSha="a"*40,apkSha256="b"*64,
            signerCertificateSha256="c"*64)
        with tempfile.TemporaryDirectory() as tmp:
            exact = Path(tmp)/"exact"
            exact.mkdir()
            (exact/"same-run-binding.json").write_text(json.dumps(binding))
            (exact/"startup_stage_parser.py").symlink_to(root/"parse_startup_stages.py")
            adb = Path(tmp)/"adb"
            adb.write_text("""#!/bin/bash
case "$1" in
    shell) echo 42 ;;
    logcat) echo synthetic-private; echo SUPERMEGA_SHOP_STARTUP_STAGE_V1:start_confirmed:7 ;;
    *) exit 1 ;;
esac
""")
            adb.chmod(0o700)
            result = subprocess.run(["bash","-c",prefix+"exit 37"],cwd=tmp,
                                    env={**os.environ,"PATH":tmp+":"+os.environ["PATH"]},
                                    capture_output=True)
            self.assertEqual(result.returncode,37)
            report = (exact/"failure-stage.json").read_text()
            self.assertEqual(json.loads(report)["lastStage"],"start_confirmed",json.loads(report)["reason"])
            self.assertNotIn("synthetic-private",report)
            self.assertEqual(result.stdout+result.stderr,b"")


if __name__ == "__main__":
    unittest.main()
