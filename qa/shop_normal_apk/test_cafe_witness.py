import json
import unittest
from unittest.mock import patch

import cafe_witness as w
import observe_sell_transition as obs


def sample(label="Tea", enabled="true"):
    return (f'<hierarchy><node package="{w.APP_ID}" text="Choose product"/>'
            f'<node package="{w.APP_ID}" content-desc="{label}" enabled="{enabled}" '
            'clickable="true" resource-id="PRIVATE"/></hierarchy>').encode()


class CafeWitness(unittest.TestCase):
    binding = dict(schema="supermega.shop_normal_apk_binding.v1", status="PASS",
                   applicationId=w.APP_ID, internalOnly=True, merchantQa=False,
                   promotionEligible=False, runId="123", sourceSha="a"*40,
                   sourceTree="b"*40, apkSha256="c"*64, signerCertificateSha256="d"*64)
    env = dict(GITHUB_HEAD_REF="codex/postgres17-provenance-integration-20261031",
               GITHUB_RUN_ID="123", SHOP_SOURCE_SHA="a"*40, SHOP_SOURCE_TREE="b"*40)

    def test_labels(self):
        self.assertEqual(w.classify(sample())["exactLabel"], 1)
        self.assertEqual(w.classify(sample(enabled="false"))["disabled"], 1)
        self.assertEqual(w.classify(sample("Coffee"))["enabledClickable"], 0)
        self.assertEqual(w.classify(sample().replace(w.APP_ID.encode(), b"other")),
                         {"state": "foreign"})

    def test_invalid(self):
        for raw in (b"<", b"<!DOCTYPE node>", b"x"*(w.MAX_XML_BYTES+1)):
            self.assertEqual(w.classify(raw), {"state": "invalid"})

    def test_bound_redaction(self):
        with patch.object(w, "current_pid", return_value="6789"), patch.object(
                w, "capture_hierarchy", return_value=("captured", sample("Tea&#10;PRIVATE"), "ok")):
            result = w.witness(self.binding, self.env)
        self.assertEqual((result["picker"], result["mergedLabel"], result["exactLabel"],
                          result["enabledClickable"]), (1, 1, 0, 1))
        self.assertNotIn("PRIVATE", json.dumps(result))
        self.assertNotIn("6789", json.dumps(result))
        self.assertFalse(result["promotionEligible"])

    def test_stale(self):
        with patch.object(w, "capture_hierarchy") as capture:
            with self.assertRaises(ValueError):
                w.witness(self.binding, dict(self.env, GITHUB_RUN_ID="124"))
            capture.assert_not_called()

    def test_process_change(self):
        with patch.object(w, "current_pid", side_effect=["1", "2"]), patch.object(
                w, "capture_hierarchy", return_value=("captured", sample(), "ok")):
            self.assertEqual(w.witness(self.binding, self.env)["state"], "unavailable")

    def test_cleanup(self):
        calls = []
        def run(cmd, *_):
            calls.append(cmd[2])
            if cmd[2] == "cat":
                return "ok", sample()
            if cmd[2] == "rm" and len(calls) > 1:
                return "command_failure", b""
            return "ok", b""
        with patch.object(obs, "foreground_status", return_value="ok"):
            self.assertEqual(obs.capture_hierarchy(run), ("cleanup_failure", None, "ok"))
        self.assertEqual(calls, ["rm", "uiautomator", "cat", "rm"])

    def mismatch(self, raw, state="captured", after="17"):
        with patch.object(w, "current_pid", side_effect=["17", after]), patch.object(
                w, "capture_hierarchy", return_value=(state, raw, "foreground_mismatch")):
            return w.witness(self.binding, self.env)

    def test_mismatch_counts(self):
        result = self.mismatch(sample("Tea&#10;PRIVATE"))
        self.assertEqual(result["state"], "observed")
        self.assertEqual(result["foregroundProbe"], "foreground_mismatch")
        self.assertEqual((result["picker"], result["mergedLabel"], result["exactLabel"],
                          result["enabledClickable"]), (1, 1, 0, 1))
        self.assertNotIn("PRIVATE", json.dumps(result))
        self.assertFalse(result["promotionEligible"])

    def test_mismatch_refusals(self):
        for result, expected in (
            (self.mismatch(sample(), after="18"), "unavailable"),
            (self.mismatch(sample(), after=None), "unavailable"),
            (self.mismatch(sample(), state="cleanup_failure"), "cleanup_failure"),
            (self.mismatch(sample().replace(w.APP_ID.encode(), b"other")), "foreign"),
            (self.mismatch(b"<!DOCTYPE x>"+sample()), "invalid"),
            (self.mismatch(b"<broken"), "invalid"),
        ):
            with self.subTest(expected=expected):
                self.assertEqual(result["state"], expected)
                self.assertNotIn("picker", result)
                self.assertNotIn("PRIVATE", json.dumps(result))

    def test_post_add_signals_are_independent_and_redacted(self):
        def report(*labels):
            nodes = ''.join(f'<node package="{w.APP_ID}" content-desc="{s}" '
                            'enabled="true" clickable="true"/>' for s in labels)
            return self.mismatch(f'<hierarchy>{nodes}</hierarchy>'.encode())
        card = report('Order 1234abcd', 'Table: T-04', 'Take cash')
        self.assertEqual((card['orderHeading'], card['tableExact'], card['tableMerged'],
                          card['cashEnabled'], card['editorAction']), (1, 1, 0, 1, 0))
        self.assertNotIn('1234abcd', json.dumps(card))
        merged = report('Order 1234abcd&#10;Open&#10;Table: T-04&#10;PRIVATE')
        self.assertEqual((merged['tableMerged'], merged['tableExact']), (1, 0))
        self.assertNotIn('PRIVATE', json.dumps(merged))
        error = report('Add line', 'Review the order details and try again.')
        self.assertEqual((error['editorAction'], error['knownError']), (1, 1))
        wrong = report('Table: T-040', 'Example: T-04', 'Area: Hall · Table: T-04')
        self.assertEqual((wrong['tableExact'], wrong['tableMerged']), (0, 0))
        self.assertEqual(self.mismatch(sample('Take cash', 'false'))['cashEnabled'], 0)
