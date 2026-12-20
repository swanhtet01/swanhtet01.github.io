"""Read-only money/stock proof and controlled synthetic-QA restore staging.

Runs only against one ephemeral Android 34 emulator and the fixed debug QA
package. It never installs an APK, handles production data, or logs database
rows. The caller drives the Shop UI; this helper observes the stopped store.
"""

import argparse
import hashlib
import hmac
import json
import os
from pathlib import Path
import re
import selectors
import shlex
import sqlite3
import subprocess
import tempfile
import time

PACKAGE = "dev.supermega.supermega_shop.qa"
PROFILE = "synthetic-qa-v1"
DATABASE = f"files/{PROFILE}/supermega_shop.sqlite"
EVIDENCE_DIR = f"files/{PROFILE}/synthetic-evidence"
EVIDENCE_NAME = re.compile(
    r"^SuperMega-Shop-SYNTHETIC-QA-[0-9]{8}-[0-9]{6}-[a-f0-9]{12}\.smqa$"
)
ALLOWED_EVIDENCE_SIDECARS = frozenset({
    "SuperMega-Shop-SYNTHETIC-QA-RECEIPTS-v1.json",
    "SuperMega-Shop-SYNTHETIC-QA-METRICS-v2.json",
})
MAX_DATABASE_BYTES = 64 * 1024 * 1024
MAX_EVIDENCE_BYTES = MAX_DATABASE_BYTES + 4096 + 264
SNAPSHOT_SCHEMA = "supermega.private_shop_installed_state.v1"
STAGE_SCHEMA = "supermega.private_shop_restore_stage.v1"
EVIDENCE_HMAC_KEY = b"SuperMega-Shop-public-synthetic-QA-integrity-v1"
EVIDENCE_HEADER_KEYS = (
    "contract", "formatVersion", "profileId", "platformIdentity",
    "isolationContractVersion", "generatedAtUtc", "evidenceFileName",
    "payloadLength", "payloadSha256", "testIntegrityHmacSha256",
)


class Refusal(Exception):
    """A safety, identity, or evidence check failed."""


def require(condition, reason):
    if not condition:
        raise Refusal(reason)


def digest_bytes(data):
    return hashlib.sha256(data).hexdigest()


def digest_file(path):
    value = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(65536), b""):
            value.update(chunk)
    return value.hexdigest()


def private_write_command(relative):
    require(re.fullmatch(r"[A-Za-z0-9_./-]+", relative) and
            not relative.startswith("/") and ".." not in relative.split("/"),
            "private_path_invalid")
    script = f"umask 077; cat > {shlex.quote(relative)}"
    # adb shell joins command arguments without escaping. Preserve the whole
    # script as the inner sh -c argument so redirection runs under run-as.
    return f"run-as {shlex.quote(PACKAGE)} sh -c {shlex.quote(script)}"


def _run_bounded(command, *, input_bytes=None, timeout=12, max_output=8192):
    try:
        result = subprocess.run(
            command, input=input_bytes, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, timeout=timeout, check=False,
        )
    except subprocess.TimeoutExpired as exc:
        raise Refusal("adb_command_timeout") from exc
    require(len(result.stdout) <= max_output and len(result.stderr) <= max_output,
            "adb_output_oversized")
    return result


class AdbClient:
    def __init__(self, adb):
        self.adb = Path(adb)
        require(self.adb.is_file() and not self.adb.is_symlink(), "adb_binary_unavailable")
        self.serial = None

    def _call(self, *args, timeout=12, input_bytes=None):
        require(self.serial is not None, "emulator_not_admitted")
        return _run_bounded(
            [str(self.adb), "-s", self.serial, *args],
            input_bytes=input_bytes, timeout=timeout,
        )

    def _text(self, *args, timeout=12):
        result = self._call(*args, timeout=timeout)
        require(result.returncode == 0, "adb_command_failed")
        try:
            return result.stdout.decode("utf-8", "strict").strip()
        except UnicodeError as exc:
            raise Refusal("adb_text_invalid") from exc

    def admit_emulator(self):
        listed = _run_bounded([str(self.adb), "devices", "-l"])
        require(listed.returncode == 0, "adb_devices_failed")
        try:
            lines = listed.stdout.decode("ascii", "strict").strip().splitlines()
        except UnicodeError as exc:
            raise Refusal("adb_devices_invalid") from exc
        require(lines and lines[0].strip() == "List of devices attached", "adb_devices_invalid")
        devices = [line.split() for line in lines[1:] if line.strip()]
        require(len(devices) == 1 and len(devices[0]) >= 2 and
                re.fullmatch(r"emulator-[0-9]{4,6}", devices[0][0]) and
                devices[0][1] == "device", "one_ephemeral_emulator_required")
        self.serial = devices[0][0]
        require(self._text("shell", "getprop", "ro.kernel.qemu") == "1" and
                self._text("shell", "getprop", "ro.build.version.sdk") == "34" and
                self._text("shell", "getprop", "ro.product.cpu.abi") == "x86_64",
                "android_34_emulator_required")
        paths = self._text("shell", "pm", "path", PACKAGE).splitlines()
        require(len(paths) == 1 and paths[0].startswith("package:/data/app/") and
                paths[0].endswith("/base.apk"), "qa_package_not_installed")

    def pid(self):
        result = self._call("shell", "pidof", PACKAGE)
        if result.returncode == 1 and not result.stdout.strip():
            return None
        require(result.returncode == 0, "pid_observation_failed")
        try:
            value = result.stdout.decode("ascii", "strict").strip()
        except UnicodeError as exc:
            raise Refusal("pid_observation_invalid") from exc
        require(re.fullmatch(r"[1-9][0-9]*", value), "pid_observation_invalid")
        return int(value)

    def force_stop(self):
        self._text("shell", "am", "force-stop", PACKAGE)
        require(self.pid() is None, "process_still_running")

    def private_kind(self, relative):
        require(re.fullmatch(r"[A-Za-z0-9_./-]+", relative) and
                not relative.startswith("/") and ".." not in relative.split("/"),
                "private_path_invalid")
        script = (
            f"if [ -L '{relative}' ]; then exit 31; "
            f"elif [ -f '{relative}' ]; then printf file; "
            f"elif [ -d '{relative}' ]; then printf dir; "
            f"elif [ ! -e '{relative}' ]; then printf absent; "
            "else exit 32; fi"
        )
        kind = self._text("exec-out", "run-as", PACKAGE, "sh", "-c", script)
        require(kind in {"file", "dir", "absent"}, "private_path_state_invalid")
        return kind

    def list_evidence(self):
        require(self.private_kind(EVIDENCE_DIR) == "dir", "qa_evidence_root_missing")
        raw = self._text("exec-out", "run-as", PACKAGE, "ls", "-1A", EVIDENCE_DIR)
        return [] if not raw else raw.splitlines()

    def read_private_file(self, relative, target, max_bytes):
        require(self.private_kind(relative) == "file", "private_source_missing")
        command = [str(self.adb), "-s", self.serial, "exec-out", "run-as",
                   PACKAGE, "cat", relative]
        process = subprocess.Popen(command, stdout=subprocess.PIPE,
                                   stderr=subprocess.DEVNULL)
        selector = selectors.DefaultSelector()
        selector.register(process.stdout, selectors.EVENT_READ)
        deadline = time.monotonic() + 30
        length = 0
        try:
            with target.open("xb") as saved:
                while True:
                    remaining = deadline - time.monotonic()
                    require(remaining > 0, "private_copy_timeout")
                    require(selector.select(remaining), "private_copy_timeout")
                    chunk = os.read(process.stdout.fileno(), 65536)
                    if not chunk:
                        break
                    length += len(chunk)
                    require(length <= max_bytes, "private_file_oversized")
                    saved.write(chunk)
                saved.flush()
            require(process.wait(timeout=3) == 0 and length > 0,
                    "private_copy_failed")
        finally:
            selector.close()
            if process.poll() is None:
                process.kill()
                process.wait(timeout=3)
            process.stdout.close()
        return length

    def write_private_file(self, relative, payload):
        require(self.private_kind(relative) == "absent", "private_target_exists")
        command = private_write_command(relative)
        result = self._call("shell", "-T", command, timeout=35,
                            input_bytes=payload)
        require(result.returncode == 0 and not result.stdout.strip(),
                "private_write_failed")
        require(self.private_kind(relative) == "file", "private_write_missing")

    def clear_qa_data(self):
        require(self._text("shell", "pm", "clear", PACKAGE) == "Success",
                "qa_clear_failed")

    def start_qa(self):
        text = self._text("shell", "monkey", "-p", PACKAGE, "-c",
                          "android.intent.category.LAUNCHER", "1", timeout=15)
        require("Events injected: 1" in text, "qa_launch_failed")

    def wait_clean_scope(self):
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            try:
                if (self.pid() is not None and
                        self.private_kind(EVIDENCE_DIR) == "dir" and
                        self.private_kind(DATABASE) == "absent" and
                        self.private_kind(DATABASE + "-wal") == "absent" and
                        self.list_evidence() == []):
                    return
            except Refusal:
                pass
            time.sleep(0.5)
        raise Refusal("clean_qa_scope_unproven")

    def require_ephemeral_restore_target(self):
        run_id = os.environ.get("GITHUB_RUN_ID", "")
        require(os.environ.get("GITHUB_ACTIONS") == "true" and
                os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted" and
                os.environ.get("RUNNER_OS") == "Linux" and
                os.environ.get("GITHUB_REPOSITORY") ==
                "swanhtet01/swanhtet01.github.io" and
                os.environ.get("GITHUB_REPOSITORY_ID") == "1034056731" and
                re.fullmatch(r"[1-9][0-9]*", run_id) and
                os.environ.get("GITHUB_RUN_ATTEMPT") == "1" and
                bool(os.environ.get("RUNNER_TEMP")),
                "private_ephemeral_runner_required")
        name = self._text("emu", "avd", "name").splitlines()
        require(name == [f"shop-normal-apk-{run_id}", "OK"],
                "private_ephemeral_avd_mismatch")


def _rows(connection, sql):
    return [dict(row) for row in connection.execute(sql)]


def inspect_database(path):
    require(path.is_file() and not path.is_symlink() and
            0 < path.stat().st_size <= MAX_DATABASE_BYTES, "database_copy_invalid")
    try:
        connection = sqlite3.connect(path.resolve(strict=True).as_uri() + "?mode=ro",
                                     uri=True)
        connection.row_factory = sqlite3.Row
        try:
            connection.execute("PRAGMA query_only=ON")
            require(connection.execute("PRAGMA quick_check(1)").fetchone()[0] == "ok",
                    "database_integrity_failed")
            products = _rows(connection, "SELECT id, name, price_mmk, on_hand "
                             "FROM shop_products ORDER BY id")
            sales = _rows(connection, "SELECT id, operation_id, total_mmk, "
                          "payment_method FROM shop_sales ORDER BY id")
            lines = _rows(connection, "SELECT sale_id, product_id, product_name, "
                          "unit_price_mmk, quantity, line_total_mmk "
                          "FROM shop_sale_lines ORDER BY id")
            movements = _rows(connection, "SELECT sale_id, product_id, "
                              "quantity_delta, reason FROM shop_stock_movements "
                              "ORDER BY id")
            outbox = _rows(connection, "SELECT operation_id, event_type, state, "
                           "payload_json FROM shop_sync_outbox "
                           "ORDER BY operation_id")
        finally:
            connection.close()
    except sqlite3.Error as exc:
        raise Refusal("database_query_failed") from exc

    require(len(products) == 1 and products[0]["name"] == "Tea" and
            products[0]["price_mmk"] == 2500 and products[0]["on_hand"] == 2,
            "product_state_mismatch")
    require(len(sales) == 1 and sales[0]["total_mmk"] == 2500 and
            sales[0]["payment_method"] == "cash", "sale_state_mismatch")
    product = products[0]
    sale = sales[0]
    require(len(lines) == 1 and lines[0]["sale_id"] == sale["id"] and
            lines[0]["product_id"] == product["id"] and
            lines[0]["product_name"] == "Tea" and
            lines[0]["unit_price_mmk"] == 2500 and
            lines[0]["quantity"] == 1 and lines[0]["line_total_mmk"] == 2500,
            "sale_line_mismatch")
    sale_movements = [row for row in movements if row["sale_id"] is not None]
    require(len(sale_movements) == 1 and
            sale_movements[0]["sale_id"] == sale["id"] and
            sale_movements[0]["product_id"] == product["id"] and
            sale_movements[0]["quantity_delta"] == -1 and
            sale_movements[0]["reason"] == "cash_sale", "stock_effect_mismatch")
    sale_outbox = [row for row in outbox if
                   row["event_type"] == "shop.cash_sale.completed.v1"]
    require(len(sale_outbox) == 1 and
            sale_outbox[0]["operation_id"] == sale["operation_id"] and
            sale_outbox[0]["state"] == "pending", "sale_outbox_mismatch")
    try:
        payload = json.loads(sale_outbox[0]["payload_json"])
    except (TypeError, ValueError) as exc:
        raise Refusal("sale_outbox_payload_invalid") from exc
    require(type(payload) is dict and payload.get("saleId") == sale["id"] and
            payload.get("totalMmk") == 2500 and
            payload.get("paymentMethod") == "cash" and
            type(payload.get("lines")) is list and len(payload["lines"]) == 1 and
            payload["lines"][0].get("productId") == product["id"] and
            payload["lines"][0].get("quantity") == 1,
            "sale_outbox_payload_mismatch")
    canonical = json.dumps({"products": products, "sales": sales,
                            "lines": lines, "movements": movements,
                            "outbox": outbox}, sort_keys=True,
                           separators=(",", ":"), ensure_ascii=False).encode()
    return {
        "stateSha256": digest_bytes(canonical),
        "counts": {"products": len(products), "sales": len(sales),
                   "saleLines": len(lines),
                   "saleLinkedStockMovements": len(sale_movements),
                   "pendingCashSaleOutbox": len(sale_outbox)},
    }


def _comparison(path, *, current_pid, state_digest, require_new_pid):
    require(path.is_file() and not path.is_symlink() and
            path.stat().st_size <= 4096, "comparison_missing_or_oversized")
    try:
        old = json.loads(path.read_text(encoding="utf-8"))
    except (UnicodeError, ValueError) as exc:
        raise Refusal("comparison_invalid") from exc
    require(type(old) is dict and old.get("schema") == SNAPSHOT_SCHEMA and
            old.get("status") == "PASS" and
            re.fullmatch(r"[a-f0-9]{64}", str(old.get("stateSha256", ""))) and
            type(old.get("pid")) is int and old["pid"] > 0,
            "comparison_identity_invalid")
    require(old["stateSha256"] == state_digest, "state_changed_after_restart")
    if require_new_pid:
        require(old["pid"] != current_pid, "os_process_not_restarted")


def snapshot(client, *, compare=None, compare_state=None):
    client.admit_emulator()
    pid = client.pid()
    require(pid is not None, "running_qa_process_required")
    client.force_stop()
    with tempfile.TemporaryDirectory(prefix="shop-installed-state-") as directory:
        db = Path(directory) / "supermega_shop.sqlite"
        client.read_private_file(DATABASE, db, MAX_DATABASE_BYTES)
        wal = Path(directory) / "supermega_shop.sqlite-wal"
        if client.private_kind(DATABASE + "-wal") == "file":
            client.read_private_file(DATABASE + "-wal", wal, MAX_DATABASE_BYTES)
        else:
            require(client.private_kind(DATABASE + "-wal") == "absent",
                    "wal_state_invalid")
        state = inspect_database(db)
    if compare is not None:
        _comparison(compare, current_pid=pid, state_digest=state["stateSha256"],
                    require_new_pid=True)
    if compare_state is not None:
        _comparison(compare_state, current_pid=pid,
                    state_digest=state["stateSha256"], require_new_pid=False)
    return {"schema": SNAPSHOT_SCHEMA, "status": "PASS", "pid": pid, **state}


def select_evidence_name(names):
    require(type(names) is list and all(type(n) is str for n in names),
            "evidence_listing_invalid")
    require(all(EVIDENCE_NAME.fullmatch(n) or n in ALLOWED_EVIDENCE_SIDECARS
                for n in names), "evidence_listing_unexpected")
    selected = [name for name in names if EVIDENCE_NAME.fullmatch(name)]
    require(len(selected) == 1, "one_qa_evidence_file_required")
    return selected[0]


def validate_envelope(path, name):
    require(EVIDENCE_NAME.fullmatch(name), "qa_evidence_filename_invalid")
    require(path.is_file() and not path.is_symlink() and
            8 < path.stat().st_size <= MAX_EVIDENCE_BYTES,
            "qa_evidence_size_invalid")
    content = path.read_bytes()
    require(content[:4] == b"SMQA", "qa_evidence_magic_invalid")
    header_size = int.from_bytes(content[4:8], "big")
    require(0 < header_size <= 4096 and 8 + header_size < len(content),
            "qa_evidence_header_invalid")
    try:
        header = json.loads(content[8:8 + header_size].decode("utf-8", "strict"))
    except (UnicodeError, ValueError) as exc:
        raise Refusal("qa_evidence_header_invalid") from exc
    payload = content[8 + header_size:]
    require(type(header) is dict and
            tuple(header) == EVIDENCE_HEADER_KEYS and
            header.get("contract") == "supermega.shop.synthetic-qa-evidence.v1" and
            header.get("formatVersion") == 1 and
            header.get("profileId") == PROFILE and
            type(header.get("platformIdentity")) is str and
            bool(header["platformIdentity"]) and
            header.get("isolationContractVersion") == 1 and
            type(header.get("generatedAtUtc")) is str and
            header["generatedAtUtc"].endswith("Z") and
            header.get("evidenceFileName") == name and
            header.get("payloadLength") == len(payload) and
            header.get("payloadSha256") == digest_bytes(payload) and
            re.fullmatch(r"[a-f0-9]{64}",
                         str(header.get("testIntegrityHmacSha256", ""))) and
            payload.startswith(b"SMBK"), "qa_evidence_payload_invalid")
    unsigned = {key: header[key] for key in EVIDENCE_HEADER_KEYS[:-1]}
    signed = (json.dumps(unsigned, separators=(",", ":"),
                         ensure_ascii=False).encode("utf-8") + b"\x00" + payload)
    require(hmac.compare_digest(
        hmac.new(EVIDENCE_HMAC_KEY, signed, hashlib.sha256).hexdigest(),
        header["testIntegrityHmacSha256"]), "qa_evidence_integrity_invalid")
    return digest_bytes(content), content


def stage_restore(client):
    client.admit_emulator()
    client.require_ephemeral_restore_target()
    client.force_stop()
    name = select_evidence_name(client.list_evidence())
    relative = f"{EVIDENCE_DIR}/{name}"
    with tempfile.TemporaryDirectory(prefix="shop-restore-stage-") as directory:
        original = Path(directory) / "evidence.smqa"
        client.read_private_file(relative, original, MAX_EVIDENCE_BYTES)
        digest, content = validate_envelope(original, name)
        client.clear_qa_data()
        client.start_qa()
        client.wait_clean_scope()
        client.force_stop()
        require(client.private_kind(DATABASE) == "absent" and
                client.private_kind(DATABASE + "-wal") == "absent" and
                client.list_evidence() == [], "clean_target_not_empty")
        client.write_private_file(relative, content)
        readback = Path(directory) / "readback.smqa"
        client.read_private_file(relative, readback, MAX_EVIDENCE_BYTES)
        require(digest_file(readback) == digest, "restaged_evidence_digest_mismatch")
        require(client.private_kind(DATABASE) == "absent", "clean_target_changed")
    return {"schema": STAGE_SCHEMA, "status": "PASS",
            "envelopeSha256": digest, "cleanTarget": True}


def write_report(path, report):
    require(path.parent.is_dir() and not path.parent.is_symlink() and
            not path.exists() and not path.is_symlink(), "output_path_unsafe")
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0)
    handle = os.open(path, flags, 0o600)
    with os.fdopen(handle, "w", encoding="utf-8") as output:
        json.dump(report, output, sort_keys=True, separators=(",", ":"))
        output.write("\n")


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="command", required=True)
    state = commands.add_parser("snapshot")
    state.add_argument("--output", type=Path, required=True)
    compare = state.add_mutually_exclusive_group()
    compare.add_argument("--compare", type=Path)
    compare.add_argument("--compare-state", type=Path)
    restore = commands.add_parser("stage-restore")
    restore.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    sdk_root = os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME")
    try:
        require(sdk_root is not None, "android_sdk_root_missing")
        client = AdbClient(Path(sdk_root) / "platform-tools" / "adb")
        if args.command == "snapshot":
            result = snapshot(client, compare=args.compare,
                              compare_state=args.compare_state)
        else:
            result = stage_restore(client)
        write_report(args.output, result)
    except (Refusal, OSError, sqlite3.Error) as exc:
        parser.exit(1, f"Shop installed QA state refused: {exc}\n")


if __name__ == "__main__":
    main()
