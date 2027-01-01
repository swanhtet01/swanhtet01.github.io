"""One diagnostic snapshot after failed PHASE=cafe. Never a checkout verdict."""
import json
import os
import re
from pathlib import Path
from xml.etree import ElementTree as ET

from observe_sell_transition import (
    APP_ID, MAX_XML_BYTES, binding_ok, capture_hierarchy, context_ok, current_pid,
)


def classify(raw):
    if not raw or len(raw) > MAX_XML_BYTES or b'<!' in raw or b'\0' in raw:
        return {"state": "invalid"}
    try:
        root = ET.fromstring(raw.decode("utf-8"))
    except (UnicodeError, ET.ParseError, ValueError):
        return {"state": "invalid"}
    if root.tag != "hierarchy" or len(list(root.iter())) > 4097:
        return {"state": "invalid"}
    nodes = [n for n in root.iter("node") if n.get("package") == APP_ID]
    if not nodes:
        return {"state": "foreign"}
    counts = dict(picker=0, exactLabel=0, mergedLabel=0, exactText=0,
                  enabledClickable=0, disabled=0, editorAction=0, orderHeading=0,
                  tableExact=0, tableMerged=0, cashEnabled=0, knownError=0)
    errors = {
        "Review the order details and try again.",
        "The order changed or could not be saved. Refresh and review it.",
        "Cafe orders could not be read. Try again.",
    }
    for node in nodes:
        label, text = node.get("content-desc", ""), node.get("text", "")
        # Per-node hints only. Absence cannot establish dismissal or persistence.
        values = (label, text)
        lines = set(label.splitlines() + text.splitlines())
        counts["editorAction"] += "Add line" in lines
        counts["orderHeading"] += any(re.fullmatch(r"Order [0-9a-f]{8}", line)
                                      for line in lines)
        counts["tableExact"] += "Table: T-04" in values
        counts["tableMerged"] += ("Table: T-04" in lines and "Table: T-04" not in values)
        counts["cashEnabled"] += ("Take cash" in values and node.get("enabled") == "true"
                                  and node.get("clickable") == "true")
        counts["knownError"] += bool(errors & lines)
        counts["picker"] += "Choose product" in (label, text)
        exact = label == "Tea"
        merged = label.startswith("Tea\n")
        counts["exactLabel"] += exact
        counts["mergedLabel"] += merged
        counts["exactText"] += text == "Tea"
        if exact or merged or text == "Tea":
            counts["enabledClickable"] += (
                node.get("enabled") == "true" and node.get("clickable") == "true")
            counts["disabled"] += node.get("enabled") == "false"
    return {"state": "observed", **counts}


def witness(binding, env):
    if not binding_ok(binding) or not context_ok(binding, env):
        raise ValueError("binding")
    report = {k: binding[k] for k in (
        "sourceSha", "sourceTree", "runId", "apkSha256", "signerCertificateSha256")}
    report.update(schema="shop.cafe.failure.v1", phase="cafe", promotionEligible=False,
                  internalOnly=True, state="unavailable")
    before = current_pid()
    if before:
        state, raw, focus = capture_hierarchy()
        # Focus is diagnostic only. Keep the same-process and package checks.
        report["foregroundProbe"] = focus if focus in (
            "ok", "foreground_mismatch", "foreground_probe_failure",
            "pid_probe_failure", "not_run") else "unknown"
        if state == "cleanup_failure":
            report["state"] = "cleanup_failure"
        elif state == "captured" and before == current_pid():
            report.update(classify(raw))
    return report


if __name__ == "__main__":
    bound = json.loads(Path("exact/same-run-binding.json").read_bytes())
    result = witness(bound, os.environ)
    with Path("exact/cafe-failure.json").open("x", encoding="utf-8") as out:
        print(json.dumps(result, sort_keys=True), file=out)
