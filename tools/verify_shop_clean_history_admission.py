#!/usr/bin/env python3
"""Fail-closed source admission for the private clean-history Shop candidate.

Stage A proves source custody only.  It cannot authorize an instrumented run or
become a successful release gate.  A later, separately reviewed successor must
pin the PR number and this Stage-A commit/tree before any bounded profile can be
enabled.
"""

from __future__ import annotations

import argparse
import copy
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys


CONTRACT = "supermega.shop-clean-history-admission.v1"
MANIFEST_CONTRACT = "supermega.shop-clean-history-seed-manifest.v1"
REPOSITORY = "swanhtet01/swanhtet01.github.io"
REPOSITORY_ID = "1034056731"
OWNER_ACTOR_ID = "98728123"
BASE_REF = "codex/shop-main-integration-20261022"
BASE_SHA = "4977d4caafa6921e83c97c950a154d3bd8aaf584"
BASE_TREE = "287f074dc7f7ef93052c3ca220fbb8a5c8912736"
SEED_SHA = "86596e50a12b1cf847301269131bdfcdf5a3fb00"
SEED_TREE = "f088e9fdb893d3eef2303204c6fa624957b2ebe2"
HISTORICAL_PEM_COMMIT = "4ede156089c3f7017e2c3881fa3efc976d3535ce"
HEAD_REF = "codex/shop-clean-history-admission-20261205"
HEAD_FULL_REF = f"refs/heads/{HEAD_REF}"
LEGACY_PR_NUMBER = "752"
RAW_DIFF_SHA256 = "580242d2a358b4c960088392ecb49c38bf1f4e96bb559e2d428b9e84bd170730"
NAME_STATUS_SHA256 = "3faa1d403909c4b06597b18657ceb3a6c9919b0f9c2ab4f78b90739b05f50a43"
MANIFEST_PATH = Path("hq/research/shop-clean-history-base-to-seed-manifest.json")
MANIFEST_SHA256 = "e60853ddfd6648a9e6de7a1b6eeb6c6b18fd5680fc9e8d9fc4a2dc0d6f9d7622"
LEGACY_WORKFLOW = Path(".github/workflows/shop-first-sale-integration.yml")
LEGACY_WORKFLOW_SHA256 = "846ccad591680440204282d5eb3909addbef0ccdb9c43b2918acf9163e35604a"
LEGACY_RUNNER = Path("tools/run_shop_first_sale_integration.py")
LEGACY_RUNNER_SHA256 = "62c48fdead80adb927a314e61cb3fa7070450b1bbe83ad8eb59133cc818f7b6a"
STAGE_A_PATHS = {
    ".github/workflows/shop-clean-history-admission.yml",
    "hq/research/shop-clean-history-base-to-seed-manifest.json",
    "tools/verify_shop_clean_history_admission.py",
}
ZERO_OID = "0" * 40
SHA40 = re.compile(r"[0-9a-f]{40}")
SHA64 = re.compile(r"[0-9a-f]{64}")
MODE = re.compile(r"[0-7]{6}")
RAW_HEADER = re.compile(
    rb":([0-7]{6}) ([0-7]{6}) ([0-9a-f]{40}) ([0-9a-f]{40}) ([AMD])"
)


class Refuse(RuntimeError):
    pass


def need(condition: bool, reason: str) -> None:
    if not condition:
        raise Refuse(reason)


def sha256_bytes(value: bytes) -> str:
    return hashlib.sha256(value).hexdigest()


def file_sha256(path: Path) -> str:
    need(path.is_file() and not path.is_symlink(), "source_file_invalid")
    return sha256_bytes(path.read_bytes())


def git_bytes(root: Path, *args: str, accepted: tuple[int, ...] = (0,)) -> tuple[int, bytes]:
    completed = subprocess.run(
        ["git", *args],
        cwd=root,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=8,
        check=False,
        env={**os.environ, "GIT_CONFIG_NOSYSTEM": "1"},
    )
    need(len(completed.stdout) <= 4 * 1024 * 1024, "git_stdout_limit")
    need(len(completed.stderr) <= 256 * 1024, "git_stderr_limit")
    need(completed.returncode in accepted, "git_command_failed")
    return completed.returncode, completed.stdout


def git_text(root: Path, *args: str) -> str:
    return git_bytes(root, *args)[1].decode("ascii").strip()


def raw_diff(root: Path, base: str, head: str) -> bytes:
    return git_bytes(
        root,
        "diff-tree",
        "-r",
        "--no-commit-id",
        "--raw",
        "-z",
        "--no-renames",
        base,
        head,
    )[1]


def name_status_diff(root: Path, base: str, head: str) -> bytes:
    return git_bytes(
        root,
        "diff-tree",
        "-r",
        "--no-commit-id",
        "--name-status",
        "-z",
        "--no-renames",
        base,
        head,
    )[1]


def valid_path(value: object) -> bool:
    if not isinstance(value, str) or not value or "\x00" in value or "\\" in value:
        return False
    try:
        encoded = value.encode("utf-8")
    except UnicodeEncodeError:
        return False
    path = PurePosixPath(value)
    return (
        not path.is_absolute()
        and value == path.as_posix()
        and all(part not in ("", ".", "..") for part in path.parts)
        and len(encoded) <= 4096
    )


def parse_raw_diff(value: bytes) -> list[dict[str, str]]:
    parts = value.split(b"\x00")
    need(parts and parts[-1] == b"", "raw_diff_termination_invalid")
    parts.pop()
    need(len(parts) % 2 == 0, "raw_diff_shape_invalid")
    entries: list[dict[str, str]] = []
    for index in range(0, len(parts), 2):
        match = RAW_HEADER.fullmatch(parts[index])
        need(match is not None, "raw_diff_header_invalid")
        try:
            path = parts[index + 1].decode("utf-8")
        except UnicodeDecodeError as error:
            raise Refuse("raw_diff_path_invalid") from error
        need(valid_path(path), "raw_diff_path_invalid")
        old_mode, new_mode, old_blob, new_blob, status = (
            part.decode("ascii") for part in match.groups()
        )
        entries.append(
            {
                "newBlob": new_blob,
                "newMode": new_mode,
                "oldBlob": old_blob,
                "oldMode": old_mode,
                "path": path,
                "status": status,
            }
        )
    return entries


def canonical_json(value: object) -> bytes:
    return (json.dumps(value, ensure_ascii=False, indent=2, sort_keys=True) + "\n").encode("utf-8")


def build_manifest(root: Path) -> dict[str, object]:
    raw = raw_diff(root, BASE_SHA, SEED_SHA)
    name_status = name_status_diff(root, BASE_SHA, SEED_SHA)
    entries = parse_raw_diff(raw)
    counts = {status: sum(entry["status"] == status for entry in entries) for status in "AMD"}
    return {
        "base": {"commit": BASE_SHA, "ref": BASE_REF, "tree": BASE_TREE},
        "contract": MANIFEST_CONTRACT,
        "diff": {
            "added": counts["A"],
            "deleted": counts["D"],
            "modified": counts["M"],
            "nameStatusSha256": sha256_bytes(name_status),
            "ordering": "git-raw-utf8-byte-order",
            "pathCount": len(entries),
            "rawSha256": sha256_bytes(raw),
            "renames": False,
        },
        "entries": entries,
        "repository": {"fullName": REPOSITORY, "id": REPOSITORY_ID},
        "seed": {"commit": SEED_SHA, "parent": BASE_SHA, "tree": SEED_TREE},
    }


def validate_manifest_object(manifest: object, actual_entries: list[dict[str, str]]) -> None:
    need(isinstance(manifest, dict), "manifest_type_invalid")
    need(set(manifest) == {"base", "contract", "diff", "entries", "repository", "seed"},
         "manifest_keys_invalid")
    need(manifest["contract"] == MANIFEST_CONTRACT, "manifest_contract_invalid")
    need(manifest["repository"] == {"fullName": REPOSITORY, "id": REPOSITORY_ID},
         "manifest_repository_invalid")
    need(manifest["base"] == {"commit": BASE_SHA, "ref": BASE_REF, "tree": BASE_TREE},
         "manifest_base_invalid")
    need(manifest["seed"] == {"commit": SEED_SHA, "parent": BASE_SHA, "tree": SEED_TREE},
         "manifest_seed_invalid")
    expected_diff = {
        "added": 197,
        "deleted": 0,
        "modified": 113,
        "nameStatusSha256": NAME_STATUS_SHA256,
        "ordering": "git-raw-utf8-byte-order",
        "pathCount": 310,
        "rawSha256": RAW_DIFF_SHA256,
        "renames": False,
    }
    need(manifest["diff"] == expected_diff, "manifest_diff_invalid")
    entries = manifest["entries"]
    need(isinstance(entries, list) and len(entries) == 310, "manifest_entry_count_invalid")
    expected_keys = {"newBlob", "newMode", "oldBlob", "oldMode", "path", "status"}
    for entry in entries:
        need(isinstance(entry, dict) and set(entry) == expected_keys, "manifest_entry_keys_invalid")
        need(valid_path(entry["path"]), "manifest_path_invalid")
        need(isinstance(entry["status"], str) and entry["status"] in ("A", "M"),
             "manifest_status_invalid")
        need(isinstance(entry["oldMode"], str) and MODE.fullmatch(entry["oldMode"]) is not None,
             "manifest_mode_invalid")
        need(isinstance(entry["newMode"], str) and MODE.fullmatch(entry["newMode"]) is not None,
             "manifest_mode_invalid")
        need(isinstance(entry["oldBlob"], str) and SHA40.fullmatch(entry["oldBlob"]) is not None,
             "manifest_blob_invalid")
        need(isinstance(entry["newBlob"], str) and SHA40.fullmatch(entry["newBlob"]) is not None,
             "manifest_blob_invalid")
        if entry["status"] == "A":
            need(entry["oldMode"] == "000000" and entry["oldBlob"] == ZERO_OID,
                 "manifest_added_entry_invalid")
        else:
            need(entry["oldMode"] != "000000" and entry["oldBlob"] != ZERO_OID,
                 "manifest_modified_entry_invalid")
        need(entry["newMode"] != "000000" and entry["newBlob"] != ZERO_OID,
             "manifest_new_entry_invalid")
    paths = [entry["path"] for entry in entries]
    need(len(set(paths)) == len(paths), "manifest_duplicate_path")
    need(paths == sorted(paths, key=lambda item: item.encode("utf-8")), "manifest_order_invalid")
    need(entries == actual_entries, "manifest_entries_mismatch")


def verify_seed_manifest(root: Path) -> dict[str, object]:
    need(SHA64.fullmatch(MANIFEST_SHA256) is not None, "manifest_binding_pending")
    manifest_file = root / MANIFEST_PATH
    raw_manifest = manifest_file.read_bytes() if manifest_file.is_file() and not manifest_file.is_symlink() else b""
    need(raw_manifest and len(raw_manifest) <= 1024 * 1024, "manifest_file_invalid")
    need(sha256_bytes(raw_manifest) == MANIFEST_SHA256, "manifest_digest_invalid")
    try:
        manifest = json.loads(raw_manifest.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise Refuse("manifest_json_invalid") from error
    need(canonical_json(manifest) == raw_manifest, "manifest_canonical_invalid")

    need(git_text(root, "rev-parse", f"{BASE_SHA}^{{tree}}") == BASE_TREE,
         "base_tree_invalid")
    seed_line = git_text(root, "rev-list", "--parents", "-n", "1", SEED_SHA).split()
    need(seed_line == [SEED_SHA, BASE_SHA], "seed_parent_invalid")
    need(git_text(root, "rev-parse", f"{SEED_SHA}^{{tree}}") == SEED_TREE,
         "seed_tree_invalid")
    raw = raw_diff(root, BASE_SHA, SEED_SHA)
    name_status = name_status_diff(root, BASE_SHA, SEED_SHA)
    need(sha256_bytes(raw) == RAW_DIFF_SHA256, "raw_diff_digest_invalid")
    need(sha256_bytes(name_status) == NAME_STATUS_SHA256, "name_status_digest_invalid")
    entries = parse_raw_diff(raw)
    validate_manifest_object(manifest, entries)
    return manifest


def validate_context(values: dict[str, str]) -> None:
    fixed = {
        "QA_EVENT": "pull_request",
        "QA_ACTION": "opened",
        "QA_REPOSITORY": REPOSITORY,
        "QA_REPOSITORY_ID": REPOSITORY_ID,
        "QA_BASE_REPOSITORY": REPOSITORY,
        "QA_HEAD_REPOSITORY": REPOSITORY,
        "QA_BASE_REPOSITORY_ID": REPOSITORY_ID,
        "QA_HEAD_REPOSITORY_ID": REPOSITORY_ID,
        "QA_BASE_REF": BASE_REF,
        "QA_BASE_SHA": BASE_SHA,
        "QA_HEAD_REF": HEAD_REF,
        "QA_DRAFT": "true",
        "QA_ACTOR_ID": OWNER_ACTOR_ID,
        "QA_SENDER_ID": OWNER_ACTOR_ID,
        "QA_SENDER_TYPE": "User",
        "QA_ATTEMPT": "1",
    }
    need(all(values.get(key) == expected for key, expected in fixed.items()), "context_invalid")
    number = values.get("QA_PR_NUMBER", "")
    need(number.isdigit() and int(number) > 0 and number != LEGACY_PR_NUMBER,
         "pr_identity_pending_invalid")
    need(SHA40.fullmatch(values.get("QA_HEAD_SHA", "")) is not None, "event_head_invalid")


def validate_stage_edge(current_head: str, current_parents: list[str], event_head: str,
                        entries: list[dict[str, str]]) -> None:
    need(SHA40.fullmatch(current_head) is not None and current_head == event_head,
         "stage_head_invalid")
    need(current_parents == [SEED_SHA], "stage_parent_invalid")
    need(len(entries) == len(STAGE_A_PATHS), "stage_path_count_invalid")
    need({entry["path"] for entry in entries} == STAGE_A_PATHS, "stage_paths_invalid")
    need(len({entry["path"] for entry in entries}) == len(entries), "stage_duplicate_path")
    for entry in entries:
        need(
            entry["status"] == "A"
            and entry["oldMode"] == "000000"
            and entry["oldBlob"] == ZERO_OID
            and entry["newMode"] == "100644"
            and entry["newBlob"] != ZERO_OID,
            "stage_entry_invalid",
        )


def verify_stage_a(root: Path) -> dict[str, object]:
    validate_context(dict(os.environ))
    verify_seed_manifest(root)
    head = git_text(root, "rev-parse", "HEAD")
    parent_line = git_text(root, "rev-list", "--parents", "-n", "1", head).split()
    need(parent_line and parent_line[0] == head, "stage_commit_invalid")
    entries = parse_raw_diff(raw_diff(root, SEED_SHA, head))
    validate_stage_edge(head, parent_line[1:], os.environ["QA_HEAD_SHA"], entries)
    need(git_text(root, "rev-list", "--count", f"{BASE_SHA}..{head}") == "2",
         "stage_depth_invalid")
    ancestry_status, _ = git_bytes(
        root, "merge-base", "--is-ancestor", HISTORICAL_PEM_COMMIT, head, accepted=(0, 1)
    )
    need(ancestry_status == 1, "historical_pem_ancestor_invalid")
    need(file_sha256(root / LEGACY_WORKFLOW) == LEGACY_WORKFLOW_SHA256,
         "legacy_workflow_changed")
    need(file_sha256(root / LEGACY_RUNNER) == LEGACY_RUNNER_SHA256,
         "legacy_runner_changed")
    for path in STAGE_A_PATHS:
        full = root / path
        need(full.is_file() and not full.is_symlink(), "stage_source_file_invalid")
        need(git_text(root, "ls-files", "--stage", path).split()[0] == "100644",
             "stage_source_mode_invalid")
    need(git_text(root, "status", "--porcelain", "--untracked-files=all") == "",
         "checkout_dirty")
    return {
        "contract": CONTRACT,
        "promotionEligible": False,
        "sourceCommit": head,
        "sourceParent": SEED_SHA,
        "sourceTree": git_text(root, "rev-parse", "HEAD^{tree}"),
        "stage": "pr_identity_pending",
        "stageBRequired": True,
        "targetBranch": HEAD_FULL_REF,
    }


def expect_refuse(reason: str, function, *args) -> None:
    try:
        function(*args)
    except Refuse as error:
        need(str(error) == reason, "self_test_wrong_refusal")
    else:
        raise Refuse("self_test_missing_refusal")


def run_self_tests(root: Path) -> int:
    manifest = verify_seed_manifest(root)
    actual_entries = parse_raw_diff(raw_diff(root, BASE_SHA, SEED_SHA))
    cases = 1

    mutations: list[tuple[str, str, object]] = []
    altered = copy.deepcopy(manifest); altered["entries"][0]["path"] = ".gitbttributes"
    mutations.append(("manifest_entries_mismatch", "altered path", altered))
    altered = copy.deepcopy(manifest); altered["entries"][0]["newBlob"] = "1" * 40
    mutations.append(("manifest_entries_mismatch", "altered blob", altered))
    altered = copy.deepcopy(manifest); altered["entries"][0]["newMode"] = "100755"
    mutations.append(("manifest_entries_mismatch", "altered mode", altered))
    altered = copy.deepcopy(manifest); altered["entries"][0]["status"] = "M"
    mutations.append(("manifest_modified_entry_invalid", "altered status", altered))
    altered = copy.deepcopy(manifest); altered["entries"] = altered["entries"][:-1]
    mutations.append(("manifest_entry_count_invalid", "truncated entries", altered))
    altered = copy.deepcopy(manifest); altered["entries"][1] = altered["entries"][0]
    mutations.append(("manifest_duplicate_path", "duplicate path", altered))
    altered = copy.deepcopy(manifest); altered["entries"][0], altered["entries"][1] = altered["entries"][1], altered["entries"][0]
    mutations.append(("manifest_order_invalid", "reordered paths", altered))
    altered = copy.deepcopy(manifest); altered["diff"]["pathCount"] = 311
    mutations.append(("manifest_diff_invalid", "summary drift", altered))
    for expected, _name, value in mutations:
        expect_refuse(expected, validate_manifest_object, value, actual_entries)
        cases += 1

    valid_context = {
        "QA_EVENT": "pull_request", "QA_ACTION": "opened", "QA_REPOSITORY": REPOSITORY,
        "QA_REPOSITORY_ID": REPOSITORY_ID, "QA_BASE_REPOSITORY": REPOSITORY,
        "QA_HEAD_REPOSITORY": REPOSITORY, "QA_BASE_REPOSITORY_ID": REPOSITORY_ID,
        "QA_HEAD_REPOSITORY_ID": REPOSITORY_ID, "QA_BASE_REF": BASE_REF,
        "QA_BASE_SHA": BASE_SHA, "QA_HEAD_REF": HEAD_REF, "QA_DRAFT": "true",
        "QA_ACTOR_ID": OWNER_ACTOR_ID, "QA_SENDER_ID": OWNER_ACTOR_ID,
        "QA_SENDER_TYPE": "User", "QA_ATTEMPT": "1", "QA_PR_NUMBER": "900",
        "QA_HEAD_SHA": "a" * 40,
    }
    validate_context(valid_context); cases += 1
    for key, value, reason in (
        ("QA_HEAD_REF", "other", "context_invalid"),
        ("QA_BASE_SHA", "b" * 40, "context_invalid"),
        ("QA_REPOSITORY_ID", "1", "context_invalid"),
        ("QA_ACTOR_ID", "1", "context_invalid"),
        ("QA_ACTION", "synchronize", "context_invalid"),
        ("QA_PR_NUMBER", LEGACY_PR_NUMBER, "pr_identity_pending_invalid"),
    ):
        changed = {**valid_context, key: value}
        expect_refuse(reason, validate_context, changed); cases += 1

    stage_entries = [
        {"path": path, "status": "A", "oldMode": "000000", "newMode": "100644",
         "oldBlob": ZERO_OID, "newBlob": f"{index + 1:040x}"}
        for index, path in enumerate(sorted(STAGE_A_PATHS))
    ]
    validate_stage_edge("a" * 40, [SEED_SHA], "a" * 40, stage_entries); cases += 1
    expect_refuse("stage_parent_invalid", validate_stage_edge,
                  "a" * 40, [BASE_SHA], "a" * 40, stage_entries); cases += 1
    expect_refuse("stage_head_invalid", validate_stage_edge,
                  "a" * 40, [SEED_SHA], "b" * 40, stage_entries); cases += 1
    extra = copy.deepcopy(stage_entries); extra.append({**stage_entries[0], "path": "extra"})
    expect_refuse("stage_path_count_invalid", validate_stage_edge,
                  "a" * 40, [SEED_SHA], "a" * 40, extra); cases += 1
    bad_mode = copy.deepcopy(stage_entries); bad_mode[0]["newMode"] = "100755"
    expect_refuse("stage_entry_invalid", validate_stage_edge,
                  "a" * 40, [SEED_SHA], "a" * 40, bad_mode); cases += 1

    print(json.dumps({"contract": CONTRACT, "cases": cases, "ok": True}, sort_keys=True))
    return cases


def main() -> int:
    parser = argparse.ArgumentParser()
    actions = parser.add_mutually_exclusive_group(required=True)
    actions.add_argument("--render-manifest", action="store_true")
    actions.add_argument("--self-test", action="store_true")
    actions.add_argument("--verify-stage-a", action="store_true")
    arguments = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    try:
        if arguments.render_manifest:
            sys.stdout.buffer.write(canonical_json(build_manifest(root)))
            return 0
        if arguments.self_test:
            run_self_tests(root)
            return 0
        result = verify_stage_a(root)
        print(json.dumps(result, sort_keys=True, separators=(",", ":")))
        return 0
    except (Refuse, OSError, subprocess.SubprocessError) as error:
        reason = str(error) if isinstance(error, Refuse) else "verification_error"
        print(json.dumps({"contract": CONTRACT, "ok": False, "reason": reason}, sort_keys=True))
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
