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
import xml.etree.ElementTree as ET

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
SERVICE_SNAPSHOT_SCHEMA = "supermega.private_service_installed_state.v1"
CAFE_SNAPSHOT_SCHEMA = "supermega.private_cafe_installed_state.v1"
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


def _wait_for_process_stop(
    observe_pid,
    *,
    monotonic=time.monotonic,
    sleep=time.sleep,
    timeout_seconds=10,
):
    deadline = monotonic() + timeout_seconds
    while observe_pid() is not None:
        remaining = deadline - monotonic()
        require(remaining > 0, "process_still_running")
        sleep(min(0.25, remaining))


def process_stop_self_test():
    class Clock:
        def __init__(self):
            self.value = 0.0

        def monotonic(self):
            return self.value

        def sleep(self, seconds):
            self.value += seconds

    clock = Clock()
    observations = iter((321, 321, None))
    _wait_for_process_stop(
        lambda: next(observations),
        monotonic=clock.monotonic,
        sleep=clock.sleep,
    )
    require(clock.value == 0.5, "process_stop_retry_invalid")

    clock = Clock()
    try:
        _wait_for_process_stop(
            lambda: 321,
            monotonic=clock.monotonic,
            sleep=clock.sleep,
            timeout_seconds=0.5,
        )
    except Refusal as exc:
        require(str(exc) == "process_still_running",
                "process_stop_refusal_invalid")
    else:
        raise Refusal("process_stop_timeout_accepted")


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
        _wait_for_process_stop(self.pid)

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



def _service_booking(snapshot):
    try:
        value = json.loads(snapshot)
    except (TypeError, ValueError) as exc:
        raise Refusal("service_booking_snapshot_invalid") from exc
    require(type(value) is dict and value.get("schema") ==
            "supermega.service-bookings.v1" and
            type(value.get("bookings")) is list and
            len(value["bookings"]) == 1, "service_booking_snapshot_invalid")
    booking = value["bookings"][0]
    require(type(booking) is dict and
            booking.get("label") == "Fictional Service QA" and
            booking.get("serviceId") == "wellness-01" and
            booking.get("serviceName") == "Massage" and
            booking.get("staffId") == "starter-staff-01" and
            booking.get("staffName") == "Aye" and
            booking.get("roomId") is None and
            booking.get("roomName") is None and
            booking.get("priceMmk") == 2500 and
            booking.get("status") == "checkedIn" and
            booking.get("saleId") is None and
            type(booking.get("id")) is str and
            0 < len(booking["id"]) <= 160 and
            type(booking.get("startsAtUtc")) is str and
            booking["startsAtUtc"].endswith("Z") and
            type(booking.get("endsAtUtc")) is str and
            booking["endsAtUtc"].endswith("Z"),
            "service_booking_snapshot_invalid")
    return booking


def inspect_service_database(path):
    require(path.is_file() and not path.is_symlink() and
            0 < path.stat().st_size <= MAX_DATABASE_BYTES,
            "database_copy_invalid")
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
            sales = _rows(connection, "SELECT id, operation_id, request_fingerprint, "
                          "total_mmk, payment_method, cash_tendered_mmk, "
                          "created_at_millis FROM shop_sales ORDER BY id")
            lines = _rows(connection, "SELECT sale_id, product_id, product_name, "
                          "unit_price_mmk, quantity, line_total_mmk "
                          "FROM shop_sale_lines ORDER BY id")
            movements = _rows(connection, "SELECT sale_id, product_id, "
                              "quantity_delta, reason FROM shop_stock_movements "
                              "ORDER BY id")
            bookings = _rows(connection, "SELECT booking_id, starts_at_ms, "
                             "ends_at_ms, staff_id, room_id, status, snapshot_json "
                             "FROM shop_service_bookings_v43 ORDER BY booking_id")
            receipts = _rows(connection, "SELECT sale_id, booking_id, "
                             "booking_snapshot_json, cash_tendered_mmk, "
                             "created_at_millis FROM shop_service_cash_receipts_v44 "
                             "ORDER BY sale_id")
            outbox = _rows(connection, "SELECT operation_id, event_type, state, "
                           "created_at_millis, payload_json FROM shop_sync_outbox "
                           "ORDER BY operation_id")
        finally:
            connection.close()
    except sqlite3.Error as exc:
        raise Refusal("service_database_query_failed") from exc

    require(len(products) == 1 and products[0]["name"] == "Tea" and
            products[0]["price_mmk"] == 2500 and products[0]["on_hand"] == 2,
            "product_state_mismatch")
    require(len(sales) == 2 and len(bookings) == 1 and len(receipts) == 1,
            "service_evidence_count_invalid")
    receipt = receipts[0]
    service_sales = [row for row in sales if row["id"] == receipt["sale_id"]]
    require(len(service_sales) == 1, "service_sale_missing")
    sale = service_sales[0]
    retail = [row for row in sales if row["id"] != sale["id"]]
    require(len(retail) == 1 and retail[0]["total_mmk"] == 2500 and
            retail[0]["payment_method"] == "cash",
            "retail_sale_changed")
    booking_row = bookings[0]
    booking = _service_booking(booking_row["snapshot_json"])
    require(booking_row["booking_id"] == booking["id"] and
            booking_row["staff_id"] == booking["staffId"] and
            booking_row["room_id"] is None and
            booking_row["status"] == "checkedIn" and
            booking_row["ends_at_ms"] > booking_row["starts_at_ms"] and
            receipt["booking_id"] == booking["id"] and
            receipt["booking_snapshot_json"] == booking_row["snapshot_json"],
            "service_booking_binding_invalid")
    require(sale["operation_id"] == sale["id"] and
            sale["total_mmk"] == 2500 and
            sale["payment_method"] == "cash" and
            sale["cash_tendered_mmk"] == 3000 and
            receipt["cash_tendered_mmk"] == 3000 and
            receipt["created_at_millis"] == sale["created_at_millis"],
            "service_money_invalid")
    expected_fingerprint = json.dumps({
        "contract": "supermega.service.cash.v1",
        "saleId": sale["id"],
        "bookingSnapshot": booking_row["snapshot_json"],
        "cashTenderedMmk": 3000,
    }, separators=(",", ":"))
    require(sale["request_fingerprint"] == expected_fingerprint,
            "service_fingerprint_invalid")
    retail_line = lines[0] if len(lines) == 1 else None
    opening_movements = [
        row for row in movements if row["sale_id"] is None
    ]
    retail_movements = [
        row for row in movements if row["sale_id"] == retail[0]["id"]
    ]
    require(
        retail_line is not None and
        retail_line["sale_id"] == retail[0]["id"] and
        retail_line["product_id"] == products[0]["id"] and
        retail_line["product_name"] == "Tea" and
        retail_line["unit_price_mmk"] == 2500 and
        retail_line["quantity"] == 1 and
        retail_line["line_total_mmk"] == 2500 and
        len(movements) == 2 and
        len(opening_movements) == 1 and
        opening_movements[0]["product_id"] == products[0]["id"] and
        opening_movements[0]["quantity_delta"] == 3 and
        opening_movements[0]["reason"] == "opening_stock" and
        len(retail_movements) == 1 and
        retail_movements[0]["product_id"] == products[0]["id"] and
        retail_movements[0]["quantity_delta"] == -1 and
        retail_movements[0]["reason"] == "cash_sale" and
        not any(row["sale_id"] == sale["id"] for row in lines) and
        not any(row["sale_id"] == sale["id"] for row in movements),
        "service_product_or_stock_effect_invalid",
    )
    service_events = [row for row in outbox if
                      row["event_type"] ==
                      "shop.service_cash_sale.completed.v1"]
    retail_events = [row for row in outbox if
                     row["event_type"] == "shop.cash_sale.completed.v1"]
    require(len(service_events) == 1 and len(retail_events) == 1 and
            service_events[0]["operation_id"] == sale["id"] and
            service_events[0]["state"] == "pending" and
            service_events[0]["created_at_millis"] == sale["created_at_millis"],
            "service_outbox_invalid")
    try:
        payload = json.loads(service_events[0]["payload_json"])
    except (TypeError, ValueError) as exc:
        raise Refusal("service_outbox_payload_invalid") from exc
    require(type(payload) is dict and set(payload) == {
                "saleId", "bookingId", "serviceId", "bookingSnapshot",
                "totalMmk", "paymentMethod", "cashTenderedMmk",
                "cashChangeMmk", "createdAtMillis"} and
            payload["saleId"] == sale["id"] and
            payload["bookingId"] == booking["id"] and
            payload["serviceId"] == "wellness-01" and
            payload["bookingSnapshot"] == booking_row["snapshot_json"] and
            payload["totalMmk"] == 2500 and
            payload["paymentMethod"] == "cash" and
            payload["cashTenderedMmk"] == 3000 and
            payload["cashChangeMmk"] == 500 and
            payload["createdAtMillis"] == sale["created_at_millis"],
            "service_outbox_payload_invalid")
    canonical = json.dumps({
        "products": products, "sales": sales, "lines": lines,
        "movements": movements, "bookings": bookings,
        "receipts": receipts, "outbox": outbox,
    }, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()
    return {
        "stateSha256": digest_bytes(canonical),
        "bookingId": booking["id"],
        "saleId": sale["id"],
        "totalMmk": 2500,
        "cashTenderedMmk": 3000,
        "cashChangeMmk": 500,
        "counts": {
            "products": 1, "sales": 2, "serviceReceipts": 1,
            "retailSaleLines": 1, "openingStockMovements": 1,
            "retailStockMovements": 1, "serviceSaleLines": 0,
            "serviceStockMovements": 0, "pendingServiceOutbox": 1,
        },
    }


def _service_comparison(path, *, current_pid, state_digest):
    require(path.is_file() and not path.is_symlink() and
            path.stat().st_size <= 4096, "service_comparison_invalid")
    try:
        old = json.loads(path.read_text(encoding="utf-8"))
    except (UnicodeError, ValueError) as exc:
        raise Refusal("service_comparison_invalid") from exc
    require(type(old) is dict and
            old.get("schema") == SERVICE_SNAPSHOT_SCHEMA and
            old.get("status") == "PASS" and
            re.fullmatch(r"[a-f0-9]{64}", str(old.get("stateSha256", ""))) and
            type(old.get("pid")) is int and old["pid"] > 0 and
            old["stateSha256"] == state_digest and old["pid"] != current_pid,
            "service_state_or_process_changed")


def service_snapshot(client, *, compare=None):
    client.admit_emulator()
    pid = client.pid()
    require(pid is not None, "running_qa_process_required")
    client.force_stop()
    with tempfile.TemporaryDirectory(prefix="shop-service-installed-state-") as directory:
        db = Path(directory) / "supermega_shop.sqlite"
        client.read_private_file(DATABASE, db, MAX_DATABASE_BYTES)
        wal = Path(directory) / "supermega_shop.sqlite-wal"
        kind = client.private_kind(DATABASE + "-wal")
        if kind == "file":
            client.read_private_file(DATABASE + "-wal", wal, MAX_DATABASE_BYTES)
        else:
            require(kind == "absent", "wal_state_invalid")
        state = inspect_service_database(db)
    if compare is not None:
        _service_comparison(
            compare, current_pid=pid, state_digest=state["stateSha256"],
        )
    return {
        "schema": SERVICE_SNAPSHOT_SCHEMA, "status": "PASS", "pid": pid, **state,
    }


def _read_service_baseline(path):
    require(path.is_file() and not path.is_symlink() and
            0 < path.stat().st_size <= 4096, "cafe_baseline_invalid")
    try:
        baseline = json.loads(path.read_text(encoding="utf-8"))
    except (UnicodeError, ValueError) as exc:
        raise Refusal("cafe_baseline_invalid") from exc
    require(type(baseline) is dict and
            baseline.get("schema") == SERVICE_SNAPSHOT_SCHEMA and
            baseline.get("status") == "PASS" and
            type(baseline.get("saleId")) is str and
            type(baseline.get("bookingId")) is str and
            re.fullmatch(r"[a-f0-9]{64}",
                         str(baseline.get("stateSha256", ""))),
            "cafe_baseline_invalid")
    return baseline


def inspect_cafe_database(path, baseline):
    require(path.is_file() and not path.is_symlink() and
            0 < path.stat().st_size <= MAX_DATABASE_BYTES,
            "database_copy_invalid")
    try:
        connection = sqlite3.connect(path.resolve(strict=True).as_uri() +
                                     "?mode=ro", uri=True)
        connection.row_factory = sqlite3.Row
        try:
            connection.execute("PRAGMA query_only=ON")
            require(connection.execute("PRAGMA quick_check(1)").fetchone()[0]
                    == "ok", "database_integrity_failed")
            products = _rows(connection, "SELECT id, name, price_mmk, on_hand "
                             "FROM shop_products ORDER BY id")
            sales = _rows(connection, "SELECT id, operation_id, "
                          "request_fingerprint, total_mmk, payment_method, "
                          "cash_tendered_mmk FROM shop_sales ORDER BY id")
            lines = _rows(connection, "SELECT id, sale_id, product_id, "
                          "product_name, unit_price_mmk, quantity, line_total_mmk "
                          "FROM shop_sale_lines ORDER BY id")
            movements = _rows(connection, "SELECT sale_id, product_id, "
                              "quantity_delta, reason FROM shop_stock_movements "
                              "ORDER BY id")
            orders = _rows(connection, "SELECT id, state, state_revision, "
                           "ticket_version, ticket_json, total_mmk, "
                           "last_state_operation_id, last_state_fingerprint, "
                           "completed_sale_id FROM shop_cafe_orders ORDER BY id")
            events = _rows(connection, "SELECT operation_id, order_id, "
                           "request_fingerprint, from_state, to_state, sale_id "
                           "FROM shop_cafe_order_state_events ORDER BY operation_id")
            service_receipts = _rows(connection, "SELECT sale_id, booking_id "
                                    "FROM shop_service_cash_receipts_v44")
            outbox = _rows(connection, "SELECT operation_id, event_type, state, "
                           "payload_json FROM shop_sync_outbox ORDER BY operation_id")
        finally:
            connection.close()
    except sqlite3.Error as exc:
        raise Refusal("cafe_database_query_failed") from exc
    require(len(products) == 1 and products[0]["name"] == "Tea" and
            products[0]["price_mmk"] == 2500 and
            products[0]["on_hand"] == 1, "cafe_stock_invalid")
    require(len(sales) == 3 and len(lines) == 2 and
            len(movements) == 3 and len(orders) == 1 and
            len(events) == 1 and len(service_receipts) == 1,
            "cafe_effect_count_invalid")
    require(service_receipts[0]["sale_id"] == baseline["saleId"] and
            service_receipts[0]["booking_id"] == baseline["bookingId"],
            "service_receipt_changed")
    order = orders[0]
    sale_id = order["completed_sale_id"]
    retail = [item for item in sales if item["id"] not in
              {baseline["saleId"], sale_id}]
    service = [item for item in sales if item["id"] == baseline["saleId"]]
    require(len(retail) == 1 and len(service) == 1 and
            all(item["operation_id"] == item["id"] and
                item["total_mmk"] == 2500 and
                item["payment_method"] == "cash"
                for item in (retail[0], service[0])) and
            retail[0]["cash_tendered_mmk"] == 2500 and
            service[0]["cash_tendered_mmk"] == 3000 and
            not any(item["sale_id"] == baseline["saleId"]
                    for item in lines + movements),
            "prior_sale_changed")
    opening = [item for item in movements if item["sale_id"] is None]
    retail_lines = [item for item in lines if
                    item["sale_id"] == retail[0]["id"]]
    retail_moves = [item for item in movements if
                    item["sale_id"] == retail[0]["id"]]
    require(len(opening) == len(retail_lines) == len(retail_moves) == 1 and
            opening[0]["product_id"] == products[0]["id"] and
            opening[0]["quantity_delta"] == 3 and
            opening[0]["reason"] == "opening_stock" and
            retail_lines[0]["product_id"] == products[0]["id"] and
            retail_lines[0]["quantity"] == 1 and
            retail_lines[0]["line_total_mmk"] == 2500 and
            retail_moves[0]["product_id"] == products[0]["id"] and
            retail_moves[0]["quantity_delta"] == -1 and
            retail_moves[0]["reason"] == "cash_sale",
            "prior_stock_changed")
    sale_rows = [item for item in sales if item["id"] == sale_id]
    require(len(sale_rows) == 1 and sale_id != baseline["saleId"] and
            order["state"] == "completed" and
            order["state_revision"] == 1 and
            order["ticket_version"] == 1 and
            order["total_mmk"] == 2500 and
            order["last_state_operation_id"] == sale_id,
            "cafe_sale_binding_invalid")
    sale = sale_rows[0]
    require(sale["operation_id"] == sale_id and
            sale["total_mmk"] == 2500 and
            sale["payment_method"] == "cash" and
            sale["cash_tendered_mmk"] == 3000 and
            sale["request_fingerprint"] ==
            order["last_state_fingerprint"], "cafe_money_invalid")
    event = events[0]
    require(event["operation_id"] == sale_id and
            event["order_id"] == order["id"] and
            event["request_fingerprint"] == sale["request_fingerprint"] and
            event["from_state"] == "open" and
            event["to_state"] == "completed" and
            event["sale_id"] == sale_id, "cafe_state_event_invalid")
    try:
        ticket = json.loads(order["ticket_json"])
    except (TypeError, ValueError) as exc:
        raise Refusal("cafe_ticket_invalid") from exc
    require(type(ticket) is dict and
            ticket.get("contract") ==
            "supermega.shop.cafe-order-source-contract.v1" and
            ticket.get("id") == order["id"] and
            ticket.get("version") == 1 and
            ticket.get("serviceContext") ==
            {"areaLabel": "", "tableLabel": "T-04"} and
            type(ticket.get("lines")) is list and
            len(ticket["lines"]) == 1, "cafe_ticket_invalid")
    line = ticket["lines"][0]
    require(type(line) is dict and
            type(line.get("id")) is str and
            0 < len(line["id"]) <= 160 and
            line.get("productId") == products[0]["id"] and
            line.get("productName") == "Tea" and
            line.get("quantity") == 1 and
            line.get("baseUnitPriceMmk") == 2500 and
            line.get("remark") == "" and
            type(line.get("modifiers")) is list and
            len(line["modifiers"]) == 1 and
            type(line["modifiers"][0]) is dict and
            line["modifiers"][0] == {
                "id": "no-sugar", "version": 1,
                "labelEn": "No sugar", "labelMy": "သကြားမထည့်",
                "priceDeltaMmk": 0,
            },
            "cafe_ticket_line_invalid")
    cafe_lines = [item for item in lines if item["sale_id"] == sale_id]
    cafe_moves = [item for item in movements if item["sale_id"] == sale_id]
    require(len(cafe_lines) == 1 and
            cafe_lines[0]["id"] == f"{sale_id}:{line['id']}" and
            cafe_lines[0]["product_id"] == products[0]["id"] and
            cafe_lines[0]["product_name"] ==
            "Tea — No sugar/သကြားမထည့်" and
            cafe_lines[0]["unit_price_mmk"] == 2500 and
            cafe_lines[0]["quantity"] == 1 and
            cafe_lines[0]["line_total_mmk"] == 2500 and
            len(cafe_moves) == 1 and
            cafe_moves[0]["product_id"] == products[0]["id"] and
            cafe_moves[0]["quantity_delta"] == -1 and
            cafe_moves[0]["reason"] == "cafe_cash_sale",
            "cafe_stock_effect_invalid")
    cafe_events = [item for item in outbox if
                   item["event_type"] == "shop.cafe_cash_sale.completed.v1"]
    require(len(cafe_events) == 1 and
            cafe_events[0]["operation_id"] == sale_id and
            cafe_events[0]["state"] == "pending", "cafe_outbox_invalid")
    try:
        payload = json.loads(cafe_events[0]["payload_json"])
    except (TypeError, ValueError) as exc:
        raise Refusal("cafe_outbox_invalid") from exc
    require(type(payload) is dict and
            payload.get("saleId") == sale_id and
            payload.get("cafeOrderId") == order["id"] and
            payload.get("totalMmk") == 2500 and
            payload.get("paymentMethod") == "cash" and
            payload.get("cashTenderedMmk") == 3000 and
            payload.get("cashChangeMmk") == 500 and
            payload.get("serviceContext") == ticket["serviceContext"] and
            type(payload.get("lines")) is list and
            len(payload["lines"]) == 1 and
            type(payload["lines"][0]) is dict and
            payload["lines"][0].get("productId") == products[0]["id"] and
            payload["lines"][0].get("modifiers") == line["modifiers"],
            "cafe_outbox_invalid")
    canonical = json.dumps({
        "products": products, "sales": sales, "lines": lines,
        "movements": movements, "orders": orders, "events": events,
        "serviceReceipts": service_receipts, "outbox": outbox,
    }, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()
    return {"stateSha256": digest_bytes(canonical), "orderId": order["id"],
            "saleId": sale_id, "totalMmk": 2500, "cashTenderedMmk": 3000,
            "cashChangeMmk": 500, "stockOnHand": 1}


def cafe_snapshot(client, *, before, compare=None):
    baseline = _read_service_baseline(before)
    client.admit_emulator()
    pid = client.pid()
    require(pid is not None, "running_qa_process_required")
    client.force_stop()
    with tempfile.TemporaryDirectory(prefix="shop-cafe-installed-state-") as directory:
        db = Path(directory) / "supermega_shop.sqlite"
        client.read_private_file(DATABASE, db, MAX_DATABASE_BYTES)
        wal = Path(directory) / "supermega_shop.sqlite-wal"
        kind = client.private_kind(DATABASE + "-wal")
        if kind == "file":
            client.read_private_file(DATABASE + "-wal", wal, MAX_DATABASE_BYTES)
        else:
            require(kind == "absent", "wal_state_invalid")
        state = inspect_cafe_database(db, baseline)
    if compare is not None:
        require(compare.is_file() and not compare.is_symlink() and
                0 < compare.stat().st_size <= 4096,
                "cafe_comparison_invalid")
        try:
            old = json.loads(compare.read_text(encoding="utf-8"))
        except (UnicodeError, ValueError) as exc:
            raise Refusal("cafe_comparison_invalid") from exc
        require(type(old) is dict and
                old.get("schema") == CAFE_SNAPSHOT_SCHEMA and
                old.get("status") == "PASS" and
                old.get("stateSha256") == state["stateSha256"] and
                type(old.get("pid")) is int and old["pid"] > 0 and
                old["pid"] != pid,
                "cafe_state_or_process_changed")
    return {"schema": CAFE_SNAPSHOT_SCHEMA, "status": "PASS",
            "pid": pid, **state}


def cafe_self_test(flow_path):
    require(flow_path.is_file() and not flow_path.is_symlink() and
            0 < flow_path.stat().st_size <= 8192, "cafe_flow_invalid")
    source = flow_path.read_text(encoding="utf-8")
    require(source.startswith("appId: dev.supermega.supermega_shop.qa\n")
            and source.count("- runFlow:") == 2
            and source.count("      - launchApp") == 2
            and source.count('true: ' + chr(36) + '{PHASE == "cafe"}') == 1
            and source.count('true: ' + chr(36) +
                             '{PHASE == "cafe-reopen"}') == 1
            and source.count('assertVisible: "Saved digital receipt"') == 2
            and "clearState:" not in source and "openLink:" not in source
            and "runScript:" not in source,
            "cafe_flow_invalid")
    for required in ("Product options", "No sugar", "Table: T-04",
                     "Cash received: 3,000 MMK", "Change: 500 MMK",
                     "View saved receipt", "^Tea — No sugar × 1$"):
        require(source.count(required) >= 2, "cafe_flow_invalid")
    require(source.count('tapOn: "Cash given (optional)"') == 1 and
            "Tea — No sugar/.*" not in source,
            "cafe_flow_invalid")
    cafe_state_self_test()


def cafe_state_self_test():
    baseline = {"saleId": "service-sale", "bookingId": "booking-1"}
    modifier = {"id": "no-sugar", "version": 1, "labelEn": "No sugar",
                "labelMy": "သကြားမထည့်", "priceDeltaMmk": 0}
    context = {"areaLabel": "", "tableLabel": "T-04"}
    ticket = {"contract": "supermega.shop.cafe-order-source-contract.v1",
              "id": "cafe-order", "version": 1, "serviceContext": context,
              "lines": [{"id": "line-1", "productId": "tea",
                         "productName": "Tea", "quantity": 1,
                         "baseUnitPriceMmk": 2500, "remark": "",
                         "modifiers": [modifier]}]}
    payload = {"saleId": "cafe-sale", "cafeOrderId": "cafe-order",
               "totalMmk": 2500, "paymentMethod": "cash",
               "cashTenderedMmk": 3000, "cashChangeMmk": 500,
               "serviceContext": context,
               "lines": [{"productId": "tea", "modifiers": [modifier]}]}

    def fixture(path, mutation=None):
        connection = sqlite3.connect(path)
        connection.executescript("""
        CREATE TABLE shop_products (id TEXT, name TEXT, price_mmk INTEGER,
                                    on_hand INTEGER);
        CREATE TABLE shop_sales (id TEXT, operation_id TEXT,
          request_fingerprint TEXT, total_mmk INTEGER, payment_method TEXT,
          cash_tendered_mmk INTEGER);
        CREATE TABLE shop_sale_lines (id TEXT, sale_id TEXT, product_id TEXT,
          product_name TEXT, unit_price_mmk INTEGER, quantity INTEGER,
          line_total_mmk INTEGER);
        CREATE TABLE shop_stock_movements (id TEXT, sale_id TEXT,
          product_id TEXT, quantity_delta INTEGER, reason TEXT);
        CREATE TABLE shop_cafe_orders (id TEXT, state TEXT,
          state_revision INTEGER, ticket_version INTEGER, ticket_json TEXT,
          total_mmk INTEGER, last_state_operation_id TEXT,
          last_state_fingerprint TEXT, completed_sale_id TEXT);
        CREATE TABLE shop_cafe_order_state_events (operation_id TEXT,
          order_id TEXT, request_fingerprint TEXT, from_state TEXT,
          to_state TEXT, sale_id TEXT);
        CREATE TABLE shop_service_cash_receipts_v44 (sale_id TEXT,
          booking_id TEXT);
        CREATE TABLE shop_sync_outbox (operation_id TEXT, event_type TEXT,
          state TEXT, payload_json TEXT);
        """)
        connection.execute("INSERT INTO shop_products VALUES "
                           "('tea', 'Tea', 2500, 1)")
        connection.executemany("INSERT INTO shop_sales VALUES "
                               "(?, ?, ?, 2500, 'cash', ?)", [
            ("retail-sale", "retail-sale", "retail-fingerprint", 2500),
            ("service-sale", "service-sale", "service-fingerprint", 3000),
            ("cafe-sale", "cafe-sale", "cafe-fingerprint", 3000),
        ])
        connection.executemany("INSERT INTO shop_sale_lines VALUES "
                               "(?, ?, 'tea', ?, 2500, 1, 2500)", [
            ("retail-line", "retail-sale", "Tea"),
            ("cafe-sale:line-1", "cafe-sale",
             "Tea — No sugar/သကြားမထည့်"),
        ])
        connection.executemany("INSERT INTO shop_stock_movements VALUES "
                               "(?, ?, 'tea', ?, ?)", [
            ("opening", None, 3, "opening_stock"),
            ("retail", "retail-sale", -1, "cash_sale"),
            ("cafe", "cafe-sale", -1, "cafe_cash_sale"),
        ])
        connection.execute("INSERT INTO shop_cafe_orders VALUES "
                           "('cafe-order', 'completed', 1, 1, ?, 2500, "
                           "'cafe-sale', 'cafe-fingerprint', 'cafe-sale')",
                           (json.dumps(ticket),))
        connection.execute("INSERT INTO shop_cafe_order_state_events VALUES "
                           "('cafe-sale', 'cafe-order', 'cafe-fingerprint', "
                           "'open', 'completed', 'cafe-sale')")
        connection.execute("INSERT INTO shop_service_cash_receipts_v44 "
                           "VALUES ('service-sale', 'booking-1')")
        connection.execute("INSERT INTO shop_sync_outbox VALUES "
                           "('cafe-sale', 'shop.cafe_cash_sale.completed.v1', "
                           "'pending', ?)", (json.dumps(payload),))
        if mutation == "duplicate_stock":
            connection.execute("INSERT INTO shop_stock_movements VALUES "
                               "('duplicate', 'cafe-sale', 'tea', -1, "
                               "'cafe_cash_sale')")
        elif mutation == "wrong_tender":
            connection.execute("UPDATE shop_sales SET cash_tendered_mmk = "
                               "2999 WHERE id = 'cafe-sale'")
        elif mutation == "wrong_retail_tender":
            connection.execute("UPDATE shop_sales SET cash_tendered_mmk = "
                               "3000 WHERE id = 'retail-sale'")
        elif mutation == "changed_service":
            connection.execute("UPDATE shop_service_cash_receipts_v44 "
                               "SET booking_id = 'other'")
        elif mutation == "changed_retail_stock":
            connection.execute("UPDATE shop_stock_movements "
                               "SET quantity_delta = -2 WHERE id = 'retail'")
        elif mutation == "wrong_receipt_line_name":
            connection.execute("UPDATE shop_sale_lines "
                               "SET product_name = 'Tea — No sugar' "
                               "WHERE sale_id = 'cafe-sale'")
        elif mutation == "wrong_receipt_line_id":
            connection.execute("UPDATE shop_sale_lines "
                               "SET id = 'wrong-line' "
                               "WHERE sale_id = 'cafe-sale'")
        elif mutation == "wrong_modifier":
            changed = dict(payload)
            changed["lines"] = [{"productId": "tea", "modifiers": []}]
            connection.execute("UPDATE shop_sync_outbox SET payload_json = ?",
                               (json.dumps(changed),))
        connection.commit()
        connection.close()

    with tempfile.TemporaryDirectory(prefix="cafe-state-self-test-") as directory:
        valid = Path(directory) / "valid.sqlite"
        fixture(valid)
        require(inspect_cafe_database(valid, baseline)["stockOnHand"] == 1,
                "cafe_state_self_test_invalid")
        for mutation in ("duplicate_stock", "wrong_tender", "wrong_retail_tender",
                         "changed_service", "changed_retail_stock",
                         "wrong_receipt_line_name", "wrong_receipt_line_id",
                         "wrong_modifier"):
            candidate = Path(directory) / f"{mutation}.sqlite"
            fixture(candidate, mutation)
            try:
                inspect_cafe_database(candidate, baseline)
            except Refusal as exc:
                if mutation == "wrong_retail_tender":
                    require(str(exc) == "prior_sale_changed", "wrong_retail_refusal")
                continue
            raise Refusal("cafe_state_negative_accepted")


_SERVICE_CATALOG_PRICE_BLOCK = '''      - tapOn: "Facial · 45 min · MMK"
      - inputText: "3000"'''
_SERVICE_THIRD_PRICE_BLOCK = '''      - tapOn: "Foot massage · 30 min · MMK"
      - inputText: "2000"'''
_SERVICE_STAFF_SELECTOR = r"^Staff name \(optional\)$"
_SERVICE_STAFF_ACCESSIBLE_LABEL = "Staff name (optional)"
_SERVICE_STAFF_ENTRY_BLOCK = f'''      - hideKeyboard
      - scrollUntilVisible:
          element: '{_SERVICE_STAFF_SELECTOR}'
          direction: DOWN
          timeout: 15000
      - tapOn: '{_SERVICE_STAFF_SELECTOR}'
      - inputText: "Aye"
      - hideKeyboard'''
_SERVICE_STAFF_SEMANTICS_XML = """<hierarchy>
  <node text="" content-desc="Staff name (optional)"
        enabled="true" clickable="true" />
</hierarchy>"""
_SERVICE_OPEN_SCHEDULE_SELECTOR = r"^Open schedule$"
_SERVICE_OPEN_SCHEDULE_BLOCK = f"""      - scrollUntilVisible:
          element: '{_SERVICE_OPEN_SCHEDULE_SELECTOR}'
          direction: DOWN
          timeout: 15000
      - tapOn: '{_SERVICE_OPEN_SCHEDULE_SELECTOR}'"""
_SERVICE_SCHEDULE_SELECTOR = r"^Service schedule$"
_SERVICE_BOOKING_LABEL_SELECTOR = r"^Booking label \(optional\)$"
_SERVICE_BOOKING_SERVICE_SELECTOR = r"^Service$"
_SERVICE_BOOKING_STAFF_SELECTOR = r"^Eligible staff$"
_SERVICE_BOOKING_ID_PATTERN = (
    r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-"
    r"[0-9a-f]{4}-[0-9a-f]{12}"
)
_SERVICE_RECEIPT_BOOKING_SELECTOR = (
    rf"^Booking: {_SERVICE_BOOKING_ID_PATTERN}$"
)
_SERVICE_RECEIPT_BOOKING_BLOCK = (
    f"      - assertVisible: '{_SERVICE_RECEIPT_BOOKING_SELECTOR}'"
)
_SERVICE_RECEIPT_SEMANTICS_XML = """<hierarchy>
  <node class="android.view.View" text=""
        content-desc="Booking: 0233b0b5-4398-4645-9df7-e71180d783f5" />
  <node class="android.view.View" text="" content-desc="Total: 2,500 MMK" />
  <node class="android.view.View" text="" content-desc="Cash received: 3,000 MMK" />
  <node class="android.view.View" text="" content-desc="Change: 500 MMK" />
  <node class="android.view.View" text="" content-desc="Receipt ID: sale-qa" />
  <node class="android.view.View" text="" content-desc="Booking: wrong-booking" />
</hierarchy>"""
_SERVICE_BOOKED_CARD_SELECTOR = (
    rf"(?s)^09:00–10:00\s+Booked\s+Massage\s+Fictional Service QA\s+"
    rf"Staff: Aye\s+Booking: {_SERVICE_BOOKING_ID_PATTERN}$"
)
_SERVICE_CHECKED_CARD_SELECTOR = (
    rf"(?s)^09:00–10:00\s+Checked in\s+Massage\s+Fictional Service QA\s+"
    rf"Staff: Aye\s+Booking: {_SERVICE_BOOKING_ID_PATTERN}$"
)
_SERVICE_COMPLETED_CARD_SELECTOR = (
    rf"(?s)^09:00–10:00\s+Completed\s+Massage\s+Fictional Service QA\s+"
    rf"Staff: Aye\s+Booking: {_SERVICE_BOOKING_ID_PATTERN}$"
)
_SERVICE_CHECK_IN_SELECTOR = r"^Check in$"
_SERVICE_CHARGE_SELECTOR = r"^Charge$"
_SERVICE_VIEW_SALE_SELECTOR = r"^View sale$"
_SERVICE_BOOKING_ENTRY_BLOCK = f'''      - tapOn: "New booking"
      - scrollUntilVisible:
          element: '{_SERVICE_BOOKING_LABEL_SELECTOR}'
          direction: DOWN
          timeout: 15000
      - tapOn: '{_SERVICE_BOOKING_LABEL_SELECTOR}'
      - inputText: "Fictional Service QA"
      - hideKeyboard
      - scrollUntilVisible:
          element: '{_SERVICE_BOOKING_SERVICE_SELECTOR}'
          direction: DOWN
          timeout: 15000
      - tapOn: '{_SERVICE_BOOKING_SERVICE_SELECTOR}'
      - tapOn: "Massage"
      - scrollUntilVisible:
          element: '{_SERVICE_BOOKING_STAFF_SELECTOR}'
          direction: DOWN
          timeout: 15000
      - tapOn: '{_SERVICE_BOOKING_STAFF_SELECTOR}'
      - tapOn: "Aye"'''
_SERVICE_BOOKED_ACTION_BLOCK = f"""      - assertVisible: '{_SERVICE_BOOKED_CARD_SELECTOR}'
      - scrollUntilVisible:
          element: '{_SERVICE_CHECK_IN_SELECTOR}'
          direction: DOWN
          timeout: 15000
      - assertVisible: '{_SERVICE_CHECK_IN_SELECTOR}'
      - tapOn: '{_SERVICE_CHECK_IN_SELECTOR}'
      - assertVisible: '{_SERVICE_CHECKED_CARD_SELECTOR}'
      - scrollUntilVisible:
          element: '{_SERVICE_CHARGE_SELECTOR}'
          direction: DOWN
          timeout: 15000
      - assertVisible: '{_SERVICE_CHARGE_SELECTOR}'
      - tapOn: '{_SERVICE_CHARGE_SELECTOR}'"""
_SERVICE_SCHEDULE_REOPEN_BLOCK = f"""      - scrollUntilVisible:
          element: '{_SERVICE_SCHEDULE_SELECTOR}'
          direction: DOWN
          timeout: 15000
      - tapOn: '{_SERVICE_SCHEDULE_SELECTOR}'
      - assertVisible: '{_SERVICE_COMPLETED_CARD_SELECTOR}'"""
_SERVICE_BOOKING_SEMANTICS_XML = """<hierarchy>
  <node text="Open schedule" content-desc=""
        enabled="true" clickable="true" />
  <node text="" content-desc="Service schedule"
        enabled="true" clickable="true" />
  <node text="Booking label (optional)" content-desc=""
        enabled="true" clickable="true" />
  <node text="" content-desc="Service"
        enabled="true" clickable="true" />
  <node text="Eligible staff" content-desc=""
        enabled="true" clickable="true" />
</hierarchy>"""
_SERVICE_CARD_SEMANTICS_XML = """<hierarchy>
  <node class="android.view.View" text=""
        content-desc="09:00–10:00&#10;Booked&#10;Massage&#10;Fictional Service QA&#10;Staff: Aye&#10;Booking: 11111111-1111-4111-8111-111111111111"
        clickable="false" focusable="false" bounds="[32,450][2528,860]">
    <node class="android.widget.Button" text="" content-desc="Check in"
          clickable="true" focusable="true" bounds="[60,736][260,832]" />
    <node class="android.widget.Button" text="" content-desc="Reschedule"
          clickable="true" focusable="true" />
    <node class="android.widget.Button" text="" content-desc="Cancel"
          clickable="true" focusable="true" />
  </node>
  <node class="android.view.View" text=""
        content-desc="09:00–10:00&#10;Checked in&#10;Massage&#10;Fictional Service QA&#10;Staff: Aye&#10;Booking: 11111111-1111-4111-8111-111111111111"
        clickable="false" focusable="false">
    <node class="android.widget.Button" text="" content-desc="Charge"
          clickable="true" focusable="true" />
    <node class="android.widget.Button" text="" content-desc="Undo check-in"
          clickable="true" focusable="true" />
  </node>
  <node class="android.view.View" text=""
        content-desc="09:00–10:00&#10;Completed&#10;Massage&#10;Fictional Service QA&#10;Staff: Aye&#10;Booking: 11111111-1111-4111-8111-111111111111"
        clickable="false" focusable="false">
    <node class="android.widget.Button" text="" content-desc="View sale"
          clickable="true" focusable="true" />
  </node>
  <node class="android.view.View" text=""
        content-desc="09:00–10:00&#10;Booked&#10;Massage&#10;Wrong Service QA&#10;Staff: Aye&#10;Booking: 99999999-9999-4999-8999-999999999999"
        clickable="false" focusable="false">
    <node class="android.widget.Button" text="" content-desc="Check in"
          clickable="true" focusable="true" />
  </node>
</hierarchy>"""
_SERVICE_CASH_TENDER_BLOCK = '''      - tapOn: "Cash received"
      - eraseText
      - inputText: "3000"'''
_SERVICE_TODAY_SELECTOR = "text: '(?s)^Today\\s+Tab 1 of 5$'"
_SERVICE_SETUP_SELECTOR = r"(?s)^Service setup\s+Configure services, staff and rooms\.$"
_SERVICE_SETUP_SCROLL_BLOCK = f"""      - scrollUntilVisible:
          element: '{_SERVICE_SETUP_SELECTOR}'
          direction: DOWN
          timeout: 15000"""
_SERVICE_SETUP_TAP_BLOCK = f"""      - tapOn:
          text: '{_SERVICE_SETUP_SELECTOR}'"""
_SERVICE_SETUP_SEMANTICS_XML = """<hierarchy>
  <node text="" content-desc="Service setup&#10;Configure services, staff and rooms."
        enabled="true" clickable="true" />
</hierarchy>"""
_SERVICE_VIEW_SALE_BLOCK = f"""      - scrollUntilVisible:
          element: '{_SERVICE_VIEW_SALE_SELECTOR}'
          direction: DOWN
          timeout: 15000
      - assertVisible: '{_SERVICE_VIEW_SALE_SELECTOR}'
      - tapOn: '{_SERVICE_VIEW_SALE_SELECTOR}'"""


def verify_service_flow(path):
    require(path.is_file() and not path.is_symlink() and
            0 < path.stat().st_size <= 16384, "service_flow_invalid")
    source = path.read_text(encoding="utf-8")
    require(not re.search(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]", source),
            "service_flow_invalid")
    required = (
        'appId: dev.supermega.supermega_shop.qa',
        'PHASE == "service"', _SERVICE_SETUP_SCROLL_BLOCK,
        _SERVICE_SETUP_TAP_BLOCK, 'Start from a preset',
        _SERVICE_CATALOG_PRICE_BLOCK,
        _SERVICE_THIRD_PRICE_BLOCK, _SERVICE_STAFF_ENTRY_BLOCK, _SERVICE_OPEN_SCHEDULE_BLOCK,
        _SERVICE_BOOKING_ENTRY_BLOCK, _SERVICE_BOOKED_ACTION_BLOCK,
        'Receive cash', _SERVICE_CASH_TENDER_BLOCK,
        'Confirm cash received', 'Saved receipt',
        _SERVICE_RECEIPT_BOOKING_BLOCK,
        'Total: 2,500 MMK', 'Cash received: 3,000 MMK',
        'Change: 500 MMK', 'PHASE == "service-reopen"',
        _SERVICE_SCHEDULE_REOPEN_BLOCK, _SERVICE_VIEW_SALE_BLOCK,
        'Saved receipt', _SERVICE_RECEIPT_BOOKING_BLOCK,
        'Total: 2,500 MMK', 'Cash received: 3,000 MMK',
        'Change: 500 MMK',
    )
    position = -1
    for token in required:
        next_position = source.find(token, position + 1)
        require(next_position > position, "service_flow_sequence_invalid")
        position = next_position
    require(source.count('PHASE == "service"') == 1 and
            source.count('PHASE == "service-reopen"') == 1 and
            source.count(_SERVICE_CATALOG_PRICE_BLOCK) == 1 and
            source.count(_SERVICE_THIRD_PRICE_BLOCK) == 1 and
            source.count(_SERVICE_STAFF_ENTRY_BLOCK) == 1 and
            source.count(_SERVICE_STAFF_SELECTOR) == 2 and
            source.count(_SERVICE_OPEN_SCHEDULE_BLOCK) == 1 and
            source.count(_SERVICE_OPEN_SCHEDULE_SELECTOR) == 2 and
            source.count(_SERVICE_BOOKING_ENTRY_BLOCK) == 1 and
            source.count(_SERVICE_BOOKED_ACTION_BLOCK) == 1 and
            source.count(_SERVICE_SCHEDULE_REOPEN_BLOCK) == 1 and
            source.count(_SERVICE_SCHEDULE_SELECTOR) == 2 and
            source.count(_SERVICE_BOOKED_CARD_SELECTOR) == 1 and
            source.count(_SERVICE_CHECKED_CARD_SELECTOR) == 1 and
            source.count(_SERVICE_COMPLETED_CARD_SELECTOR) == 1 and
            source.count(_SERVICE_CHECK_IN_SELECTOR) == 3 and
            source.count(_SERVICE_CHARGE_SELECTOR) == 3 and
            source.count(_SERVICE_VIEW_SALE_SELECTOR) == 3 and
            source.count(_SERVICE_RECEIPT_BOOKING_BLOCK) == 2 and
            source.count(_SERVICE_RECEIPT_BOOKING_SELECTOR) == 2 and
            'assertVisible: "Booking:"' not in source and
            'assertVisible: "Fictional Service QA"' not in source and
            all(source.count(selector) == 2 for selector in (
                _SERVICE_BOOKING_LABEL_SELECTOR,
                _SERVICE_BOOKING_SERVICE_SELECTOR,
                _SERVICE_BOOKING_STAFF_SELECTOR,
            )) and
            all(retired not in source for retired in (
                "starter-staff-name",
                "shop-today-service-schedule",
                "service-booking-label",
                "service-booking-service",
                "service-booking-staff-wellness-01",
            )) and
            not re.search(r"(?m)^\s*(?:point|x|y):", source) and
            source.count(_SERVICE_CASH_TENDER_BLOCK) == 1 and
            source.count(_SERVICE_VIEW_SALE_BLOCK) == 1 and
            source.count(_SERVICE_TODAY_SELECTOR) == 1 and
            source.count(_SERVICE_SETUP_SELECTOR) == 2 and
            source.count(_SERVICE_SETUP_SCROLL_BLOCK) == 1 and
            source.count(_SERVICE_SETUP_TAP_BLOCK) == 1 and
            not re.search(r'text:\s*"[^"\n]*\\[A-Za-z]', source) and
            source.count('inputText: "3000"') == 2 and
            not re.search(r"(?i)run-as|sqlite|customstatement|pm clear|adb shell",
                          source), "service_flow_scope_invalid")


def _verify_service_receipt_semantics_fixture():
    try:
        root = ET.fromstring(_SERVICE_RECEIPT_SEMANTICS_XML)
    except ET.ParseError:
        raise Refusal("service_receipt_semantics_fixture_invalid") from None
    labels = [
        node.get("content-desc", "") for node in root.iter("node")
        if node.get("content-desc", "")
    ]
    matches = [
        value for value in labels
        if re.fullmatch(_SERVICE_RECEIPT_BOOKING_SELECTOR, value)
    ]
    require(matches == [
        "Booking: 0233b0b5-4398-4645-9df7-e71180d783f5",
    ], "service_receipt_semantics_fixture_invalid")
    require("Booking:" not in labels,
            "service_receipt_semantics_fixture_invalid")
    for malformed in (
        "Booking:",
        "Booking: wrong-booking",
        "Booking: 0233b0b5-4398-4645-9df7-e71180d783f5 extra",
        "Receipt booking: 0233b0b5-4398-4645-9df7-e71180d783f5",
    ):
        require(
            re.fullmatch(_SERVICE_RECEIPT_BOOKING_SELECTOR, malformed) is None,
            "service_receipt_wrong_booking_accepted",
        )


def _verify_service_staff_semantics_fixture():
    try:
        root = ET.fromstring(_SERVICE_STAFF_SEMANTICS_XML)
    except ET.ParseError:
        raise Refusal("service_staff_semantics_fixture_invalid") from None
    labels = [
        value
        for node in root.iter("node")
        for value in (node.get("text", ""), node.get("content-desc", ""))
        if value
    ]
    matches = [
        value for value in labels
        if re.fullmatch(_SERVICE_STAFF_SELECTOR, value)
    ]
    require(matches == [_SERVICE_STAFF_ACCESSIBLE_LABEL],
            "service_staff_semantics_fixture_invalid")
    for malformed in (
        "Staff name optional",
        "Staff name (optional",
        "Other staff name (optional)",
    ):
        require(re.fullmatch(_SERVICE_STAFF_SELECTOR, malformed) is None,
                "service_staff_semantics_fixture_invalid")


def _verify_service_booking_semantics_fixture():
    try:
        root = ET.fromstring(_SERVICE_BOOKING_SEMANTICS_XML)
    except ET.ParseError:
        raise Refusal("service_booking_semantics_fixture_invalid") from None
    labels = [
        value
        for node in root.iter("node")
        for value in (node.get("text", ""), node.get("content-desc", ""))
        if value
    ]
    expected = (
        (_SERVICE_OPEN_SCHEDULE_SELECTOR, "Open schedule"),
        (_SERVICE_SCHEDULE_SELECTOR, "Service schedule"),
        (_SERVICE_BOOKING_LABEL_SELECTOR, "Booking label (optional)"),
        (_SERVICE_BOOKING_SERVICE_SELECTOR, "Service"),
        (_SERVICE_BOOKING_STAFF_SELECTOR, "Eligible staff"),
    )
    for selector, label in expected:
        matches = [value for value in labels if re.fullmatch(selector, value)]
        require(matches == [label],
                "service_booking_semantics_fixture_invalid")
    for selector, malformed in (
        (_SERVICE_OPEN_SCHEDULE_SELECTOR, "Open schedules"),
        (_SERVICE_SCHEDULE_SELECTOR, "Service schedules"),
        (_SERVICE_BOOKING_LABEL_SELECTOR, "Booking label optional"),
        (_SERVICE_BOOKING_SERVICE_SELECTOR, "Services"),
        (_SERVICE_BOOKING_STAFF_SELECTOR, "Ineligible staff"),
    ):
        require(re.fullmatch(selector, malformed) is None,
                "service_booking_semantics_fixture_invalid")


def _verify_service_card_semantics_fixture():
    try:
        root = ET.fromstring(_SERVICE_CARD_SEMANTICS_XML)
    except ET.ParseError:
        raise Refusal("service_card_semantics_fixture_invalid") from None
    cards = [
        node for node in root.iter("node")
        if node.get("class") == "android.view.View"
        and node.get("content-desc", "")
    ]
    buttons = [
        node for node in root.iter("node")
        if node.get("class") == "android.widget.Button"
        and node.get("content-desc", "")
    ]
    require(
        cards[0].get("bounds") == "[32,450][2528,860]"
        and cards[0].get("clickable") == "false"
        and cards[0].get("content-desc") ==
            "09:00–10:00\nBooked\nMassage\nFictional Service QA\n"
            "Staff: Aye\nBooking: 11111111-1111-4111-8111-111111111111",
        "service_card_retained_fixture_invalid",
    )
    expected_cards = (
        (_SERVICE_BOOKED_CARD_SELECTOR, "Booked"),
        (_SERVICE_CHECKED_CARD_SELECTOR, "Checked in"),
        (_SERVICE_COMPLETED_CARD_SELECTOR, "Completed"),
    )
    for selector, status in expected_cards:
        matches = [
            node for node in cards
            if re.fullmatch(selector, node.get("content-desc", ""))
        ]
        require(
            len(matches) == 1
            and matches[0].get("clickable") == "false"
            and status in matches[0].get("content-desc", "")
            and "Fictional Service QA" in matches[0].get("content-desc", "")
            and "Booking: 11111111-1111-4111-8111-111111111111"
                in matches[0].get("content-desc", ""),
            "service_card_semantics_fixture_invalid",
        )
    expected_actions = (
        (_SERVICE_CHECK_IN_SELECTOR, "Check in"),
        (_SERVICE_CHARGE_SELECTOR, "Charge"),
        (_SERVICE_VIEW_SALE_SELECTOR, "View sale"),
    )
    for selector, label in expected_actions:
        matches = [
            node for node in buttons
            if re.fullmatch(selector, node.get("content-desc", ""))
        ]
        require(
            matches
            and all(node.get("clickable") == "true" for node in matches)
            and all(node.get("content-desc") == label for node in matches),
            "service_card_action_fixture_invalid",
        )
    wrong = cards[-1].get("content-desc", "")
    require(
        "Wrong Service QA" in wrong
        and all(
            re.fullmatch(selector, wrong) is None
            for selector, _ in expected_cards
        )
        and all(
            action not in cards[index].get("content-desc", "")
            for index, action in enumerate(("Check in", "Charge", "View sale"))
        ),
        "service_card_wrong_booking_accepted",
    )


def _verify_service_setup_semantics_fixture():
    try:
        root = ET.fromstring(_SERVICE_SETUP_SEMANTICS_XML)
    except ET.ParseError:
        raise Refusal("service_setup_semantics_fixture_invalid") from None
    descriptions = [
        node.get("content-desc", "") for node in root.iter("node")
    ]
    matches = [
        value for value in descriptions
        if re.fullmatch(_SERVICE_SETUP_SELECTOR, value)
    ]
    require(matches == [
        "Service setup\nConfigure services, staff and rooms.",
    ], "service_setup_semantics_fixture_invalid")
    for malformed in (
        "Service setup",
        "Service setup\nConfigure services, staff and rooms",
        "Other setup\nConfigure services, staff and rooms.",
    ):
        require(re.fullmatch(_SERVICE_SETUP_SELECTOR, malformed) is None,
                "service_setup_semantics_fixture_invalid")


def service_self_test(flow):
    _verify_service_booking_semantics_fixture()
    _verify_service_staff_semantics_fixture()
    _verify_service_setup_semantics_fixture()
    _verify_service_card_semantics_fixture()
    _verify_service_receipt_semantics_fixture()
    verify_service_flow(flow)
    source = flow.read_text(encoding="utf-8")
    for before, after in (
        (_SERVICE_STAFF_ENTRY_BLOCK,
         _SERVICE_STAFF_ENTRY_BLOCK.replace(
             '      - hideKeyboard\n', '', 1,
         )),
        (_SERVICE_STAFF_ENTRY_BLOCK,
         _SERVICE_STAFF_ENTRY_BLOCK.replace(
             f"      - tapOn: '{_SERVICE_STAFF_SELECTOR}'",
             '      - tapOn:\n          id: "starter-staff-name"',
         )),
        (_SERVICE_STAFF_ENTRY_BLOCK,
         _SERVICE_STAFF_ENTRY_BLOCK.replace(
             _SERVICE_STAFF_SELECTOR, "Staff name (optional)",
         )),
        (_SERVICE_BOOKING_ENTRY_BLOCK,
         _SERVICE_BOOKING_ENTRY_BLOCK.replace(
             '      - hideKeyboard\n', '', 1,
         )),
        (_SERVICE_OPEN_SCHEDULE_BLOCK,
         _SERVICE_OPEN_SCHEDULE_BLOCK.replace(
             _SERVICE_OPEN_SCHEDULE_SELECTOR,
             "shop-today-service-schedule",
         )),
        (_SERVICE_OPEN_SCHEDULE_BLOCK,
         '''      - back
      - tapOn:
          text: '(?s)^Today\\s+Tab 1 of 5$'
      - scrollUntilVisible:
          element: '^Service schedule$'
          direction: DOWN
          timeout: 15000
      - tapOn: '^Service schedule$' '''),

        (_SERVICE_BOOKING_ENTRY_BLOCK,
         _SERVICE_BOOKING_ENTRY_BLOCK.replace(
             _SERVICE_BOOKING_LABEL_SELECTOR,
             "Booking label (optional)",
         )),
        (_SERVICE_BOOKING_ENTRY_BLOCK,
         _SERVICE_BOOKING_ENTRY_BLOCK.replace(
             _SERVICE_BOOKING_SERVICE_SELECTOR,
             "service-booking-service",
         )),
        (_SERVICE_BOOKING_ENTRY_BLOCK,
         _SERVICE_BOOKING_ENTRY_BLOCK.replace(
             _SERVICE_BOOKING_STAFF_SELECTOR,
             "service-booking-staff-wellness-01",
         )),
        (_SERVICE_SCHEDULE_REOPEN_BLOCK,
         _SERVICE_SCHEDULE_REOPEN_BLOCK.replace(
             _SERVICE_SCHEDULE_SELECTOR,
             "shop-today-service-schedule",
         )),
        (_SERVICE_SETUP_SELECTOR, r"(?s)^Service setup$"),
        (_SERVICE_TODAY_SELECTOR,
         _SERVICE_TODAY_SELECTOR.replace(
             "text: '", 'text: "', 1,
         ).replace("5$'", '5$"', 1)),
        ('      - tapOn: "New booking"',
         '      - tapOn:\n          text: "Invalid\\sselector"\n'
         '      - tapOn: "New booking"'),
        (_SERVICE_BOOKED_ACTION_BLOCK,
         _SERVICE_BOOKED_ACTION_BLOCK.replace(
             "Fictional Service QA", "Wrong Service QA",
         )),
        (_SERVICE_BOOKED_ACTION_BLOCK,
         _SERVICE_BOOKED_ACTION_BLOCK.replace(
             _SERVICE_CHECK_IN_SELECTOR, r"^Check.*$",
         )),
        (_SERVICE_SCHEDULE_REOPEN_BLOCK,
         _SERVICE_SCHEDULE_REOPEN_BLOCK.replace(
             _SERVICE_COMPLETED_CARD_SELECTOR, r"(?s)^.*Completed.*$",
         )),
        (_SERVICE_VIEW_SALE_BLOCK,
         _SERVICE_VIEW_SALE_BLOCK.replace(
             _SERVICE_VIEW_SALE_SELECTOR, r"^View missing$",
         )),
        (_SERVICE_RECEIPT_BOOKING_BLOCK,
         _SERVICE_RECEIPT_BOOKING_BLOCK.replace(
             _SERVICE_RECEIPT_BOOKING_SELECTOR, r"^Booking:.*$",
         )),
        (_SERVICE_RECEIPT_BOOKING_BLOCK,
         _SERVICE_RECEIPT_BOOKING_BLOCK.replace(
             _SERVICE_RECEIPT_BOOKING_SELECTOR, r"^Booking:$",
         )),
        (_SERVICE_CATALOG_PRICE_BLOCK,
         _SERVICE_CATALOG_PRICE_BLOCK.replace('"3000"', '"2999"')),
        (_SERVICE_CASH_TENDER_BLOCK,
         _SERVICE_CASH_TENDER_BLOCK.replace('"3000"', '"2999"')),
        ('appId: dev.supermega.supermega_shop.qa',
         'appId: dev.supermega.supermega_shop'),
        ('Saved receipt', 'run-as Saved receipt'),
    ):
        with tempfile.TemporaryDirectory(prefix="service-flow-negative-") as directory:
            candidate = Path(directory) / "service.yaml"
            candidate.write_text(source.replace(before, after, 1), encoding="utf-8")
            try:
                verify_service_flow(candidate)
            except Refusal:
                continue
            raise Refusal("service_flow_negative_accepted")


    def fixture(path, mutation=None):
        booking_id = "11111111-1111-4111-8111-111111111111"
        sale_id = "22222222-2222-4222-8222-222222222222"
        snapshot = json.dumps({
            "schema": "supermega.service-bookings.v1",
            "bookings": [{
                "id": booking_id, "label": "Fictional Service QA",
                "serviceId": "wellness-01", "serviceName": "Massage",
                "staffId": "starter-staff-01", "staffName": "Aye",
                "roomId": None, "roomName": None,
                "startsAtUtc": "2026-12-27T02:30:00.000Z",
                "endsAtUtc": "2026-12-27T03:30:00.000Z",
                "priceMmk": 2500, "status": "checkedIn", "saleId": None,
            }],
        }, separators=(",", ":"))
        fingerprint = json.dumps({
            "contract": "supermega.service.cash.v1",
            "saleId": sale_id, "bookingSnapshot": snapshot,
            "cashTenderedMmk": 3000,
        }, separators=(",", ":"))
        payload = json.dumps({
            "saleId": sale_id, "bookingId": booking_id,
            "serviceId": "wellness-01", "bookingSnapshot": snapshot,
            "totalMmk": 2500, "paymentMethod": "cash",
            "cashTenderedMmk": 3000, "cashChangeMmk": 500,
            "createdAtMillis": 1798338600000,
        }, separators=(",", ":"))
        connection = sqlite3.connect(path)
        connection.executescript("""
        CREATE TABLE shop_products (
          id TEXT, name TEXT, price_mmk INTEGER, on_hand INTEGER);
        CREATE TABLE shop_sales (
          id TEXT, operation_id TEXT, request_fingerprint TEXT,
          total_mmk INTEGER, payment_method TEXT, cash_tendered_mmk INTEGER,
          created_at_millis INTEGER);
        CREATE TABLE shop_sale_lines (
          id TEXT, sale_id TEXT, product_id TEXT, product_name TEXT,
          unit_price_mmk INTEGER, quantity INTEGER, line_total_mmk INTEGER);
        CREATE TABLE shop_stock_movements (
          id TEXT, sale_id TEXT, product_id TEXT, quantity_delta INTEGER,
          reason TEXT);
        CREATE TABLE shop_service_bookings_v43 (
          booking_id TEXT, starts_at_ms INTEGER, ends_at_ms INTEGER,
          staff_id TEXT, room_id TEXT, status TEXT, snapshot_json TEXT);
        CREATE TABLE shop_service_cash_receipts_v44 (
          sale_id TEXT, booking_id TEXT, booking_snapshot_json TEXT,
          cash_tendered_mmk INTEGER, created_at_millis INTEGER);
        CREATE TABLE shop_sync_outbox (
          operation_id TEXT, event_type TEXT, state TEXT,
          created_at_millis INTEGER, payload_json TEXT);
        """)
        connection.execute(
            "INSERT INTO shop_products VALUES (?, 'Tea', 2500, 2)",
            ("product-tea",),
        )
        connection.execute(
            "INSERT INTO shop_sales VALUES "
            "('retail-sale', 'retail-sale', '{}', 2500, 'cash', 3000, 1798338000000)"
        )
        connection.execute(
            "INSERT INTO shop_sales VALUES (?, ?, ?, 2500, 'cash', 3000, ?)",
            (sale_id, sale_id, fingerprint, 1798338600000),
        )
        connection.execute(
            "INSERT INTO shop_sale_lines VALUES "
            "('retail-line', 'retail-sale', 'product-tea', 'Tea', 2500, 1, 2500)"
        )
        connection.execute(
            "INSERT INTO shop_stock_movements VALUES "
            "('opening-movement', NULL, 'product-tea', 3, 'opening_stock')"
        )
        connection.execute(
            "INSERT INTO shop_stock_movements VALUES "
            "('retail-movement', 'retail-sale', 'product-tea', -1, 'cash_sale')"
        )
        connection.execute(
            "INSERT INTO shop_service_bookings_v43 VALUES (?, ?, ?, ?, NULL, ?, ?)",
            (booking_id, 1798338600000, 1798342200000,
             "starter-staff-01", "checkedIn", snapshot),
        )
        connection.execute(
            "INSERT INTO shop_service_cash_receipts_v44 VALUES (?, ?, ?, 3000, ?)",
            (sale_id, booking_id, snapshot, 1798338600000),
        )
        connection.execute(
            "INSERT INTO shop_sync_outbox VALUES "
            "('retail-sale', 'shop.cash_sale.completed.v1', 'pending', "
            "1798338000000, '{}')"
        )
        connection.execute(
            "INSERT INTO shop_sync_outbox VALUES "
            "(?, 'shop.service_cash_sale.completed.v1', 'pending', ?, ?)",
            (sale_id, 1798338600000, payload),
        )
        if mutation == "missing_receipt":
            connection.execute("DELETE FROM shop_service_cash_receipts_v44")
        elif mutation == "wrong_tender":
            connection.execute(
                "UPDATE shop_service_cash_receipts_v44 "
                "SET cash_tendered_mmk = 2999"
            )
        elif mutation == "product_line":
            connection.execute(
                "INSERT INTO shop_sale_lines VALUES "
                "('bad-line', ?, 'product-tea', 'Tea', 2500, 1, 2500)",
                (sale_id,),
            )
        elif mutation == "stock":
            connection.execute(
                "INSERT INTO shop_stock_movements VALUES "
                "('bad-movement', ?, 'product-tea', -1, 'cash_sale')",
                (sale_id,),
            )
        elif mutation == "wrong_line_product":
            connection.execute(
                "UPDATE shop_sale_lines SET product_id = 'other-product'"
            )
        elif mutation == "wrong_line_sale":
            connection.execute(
                "UPDATE shop_sale_lines SET sale_id = ?",
                (sale_id,),
            )
        elif mutation == "missing_opening":
            connection.execute(
                "DELETE FROM shop_stock_movements WHERE sale_id IS NULL"
            )
        elif mutation == "wrong_opening_product":
            connection.execute(
                "UPDATE shop_stock_movements SET product_id = 'other-product' "
                "WHERE sale_id IS NULL"
            )
        elif mutation == "wrong_opening_delta":
            connection.execute(
                "UPDATE shop_stock_movements SET quantity_delta = 2 "
                "WHERE sale_id IS NULL"
            )
        elif mutation == "wrong_opening_reason":
            connection.execute(
                "UPDATE shop_stock_movements SET reason = 'other' "
                "WHERE sale_id IS NULL"
            )
        elif mutation == "wrong_retail_movement_sale":
            connection.execute(
                "UPDATE shop_stock_movements SET sale_id = ? "
                "WHERE id = 'retail-movement'",
                (sale_id,),
            )
        elif mutation == "wrong_retail_movement_product":
            connection.execute(
                "UPDATE shop_stock_movements SET product_id = 'other-product' "
                "WHERE id = 'retail-movement'"
            )
        elif mutation == "wrong_retail_movement_delta":
            connection.execute(
                "UPDATE shop_stock_movements SET quantity_delta = -2 "
                "WHERE id = 'retail-movement'"
            )
        elif mutation == "wrong_retail_movement_reason":
            connection.execute(
                "UPDATE shop_stock_movements SET reason = 'other' "
                "WHERE id = 'retail-movement'"
            )
        connection.commit()
        connection.close()

    with tempfile.TemporaryDirectory(prefix="service-state-self-test-") as directory:
        valid = Path(directory) / "valid.sqlite"
        fixture(valid)
        evidence = inspect_service_database(valid)
        require(evidence["totalMmk"] == 2500 and
                evidence["cashTenderedMmk"] == 3000 and
                evidence["cashChangeMmk"] == 500 and
                evidence["counts"] == {
                    "products": 1, "sales": 2, "serviceReceipts": 1,
                    "retailSaleLines": 1, "openingStockMovements": 1,
                    "retailStockMovements": 1, "serviceSaleLines": 0,
                    "serviceStockMovements": 0,
                    "pendingServiceOutbox": 1,
                },
                "service_state_self_test_invalid")
        for mutation in (
            "missing_receipt", "wrong_tender", "product_line", "stock",
            "wrong_line_product", "wrong_line_sale", "missing_opening",
            "wrong_opening_product", "wrong_opening_delta",
            "wrong_opening_reason", "wrong_retail_movement_sale",
            "wrong_retail_movement_product", "wrong_retail_movement_delta",
            "wrong_retail_movement_reason",
        ):
            candidate = Path(directory) / f"{mutation}.sqlite"
            fixture(candidate, mutation)
            try:
                inspect_service_database(candidate)
            except Refusal:
                continue
            raise Refusal("service_state_negative_accepted")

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
    service = commands.add_parser("service-snapshot")
    service.add_argument("--output", type=Path, required=True)
    service.add_argument("--compare", type=Path)
    cafe = commands.add_parser("cafe-snapshot")
    cafe.add_argument("--output", type=Path, required=True)
    cafe.add_argument("--before", type=Path, required=True)
    cafe.add_argument("--compare", type=Path)
    service_test = commands.add_parser("service-self-test")
    service_test.add_argument("--flow", type=Path, required=True)
    cafe_test = commands.add_parser("cafe-self-test")
    cafe_test.add_argument("--flow", type=Path, required=True)
    commands.add_parser("process-stop-self-test")
    restore = commands.add_parser("stage-restore")
    restore.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        if args.command == "service-self-test":
            service_self_test(args.flow)
            return
        if args.command == "cafe-self-test":
            cafe_self_test(args.flow)
            return
        if args.command == "process-stop-self-test":
            process_stop_self_test()
            return
        sdk_root = os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME")
        require(sdk_root is not None, "android_sdk_root_missing")
        client = AdbClient(Path(sdk_root) / "platform-tools" / "adb")
        if args.command == "snapshot":
            result = snapshot(client, compare=args.compare,
                              compare_state=args.compare_state)
        elif args.command == "service-snapshot":
            result = service_snapshot(client, compare=args.compare)
        elif args.command == "cafe-snapshot":
            result = cafe_snapshot(client, before=args.before,
                                   compare=args.compare)
        else:
            result = stage_restore(client)
        write_report(args.output, result)
    except (Refusal, OSError, sqlite3.Error) as exc:
        parser.exit(1, f"Shop installed QA state refused: {exc}\n")


if __name__ == "__main__":
    main()
