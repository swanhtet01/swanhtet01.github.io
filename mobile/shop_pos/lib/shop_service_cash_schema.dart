import 'dart:convert';

import 'shop_service_booking_contract.dart';
import 'shop_service_booking_schema.dart';
import 'shop_service_booking_snapshot.dart';

const shopServiceCashTableV44 = 'shop_service_cash_receipts_v44';
const shopServiceCashEventV44 = 'shop.service_cash_sale.completed.v1';

/// Service receipts carry no product or inventory identity. The shared sale
/// header records money; this immutable row binds it to exactly one booking.
const shopServiceCashDefinitionsV44 = <String, String>{
  shopServiceCashTableV44: '''
CREATE TABLE shop_service_cash_receipts_v44 (
  sale_id TEXT PRIMARY KEY NOT NULL REFERENCES shop_sales(id),
  booking_id TEXT NOT NULL UNIQUE REFERENCES shop_service_bookings_v43(booking_id),
  booking_snapshot_json TEXT NOT NULL CHECK (length(booking_snapshot_json) BETWEEN 1 AND 10000),
  cash_tendered_mmk INTEGER NOT NULL CHECK (cash_tendered_mmk BETWEEN 0 AND 200000000000000),
  created_at_millis INTEGER NOT NULL CHECK (created_at_millis > 0)
)''',
  'shop_service_cash_receipts_v44_no_replace': '''
CREATE TRIGGER shop_service_cash_receipts_v44_no_replace
BEFORE INSERT ON shop_service_cash_receipts_v44
WHEN EXISTS (SELECT 1 FROM shop_service_cash_receipts_v44
 WHERE sale_id = NEW.sale_id OR booking_id = NEW.booking_id)
BEGIN SELECT RAISE(ABORT, 'service_cash_receipt_immutable'); END''',
  'shop_service_cash_receipts_v44_no_update': '''
CREATE TRIGGER shop_service_cash_receipts_v44_no_update
BEFORE UPDATE ON shop_service_cash_receipts_v44
BEGIN SELECT RAISE(ABORT, 'service_cash_receipt_immutable'); END''',
  'shop_service_cash_receipts_v44_no_delete': '''
CREATE TRIGGER shop_service_cash_receipts_v44_no_delete
BEFORE DELETE ON shop_service_cash_receipts_v44
BEGIN SELECT RAISE(ABORT, 'service_cash_receipt_immutable'); END''',
};

String serviceCashFingerprint(
  String saleId,
  String bookingSnapshot,
  int tender,
) => jsonEncode({
  'contract': 'supermega.service.cash.v1',
  'saleId': saleId,
  'bookingSnapshot': bookingSnapshot,
  'cashTenderedMmk': tender,
});

String serviceCashPayload({
  required String saleId,
  required ServiceBooking booking,
  required String bookingSnapshot,
  required int tender,
  required int createdAt,
  String? shiftId,
}) => jsonEncode({
  'saleId': saleId,
  'bookingId': booking.id,
  'serviceId': booking.serviceId,
  'bookingSnapshot': bookingSnapshot,
  'totalMmk': booking.priceMmk,
  'paymentMethod': 'cash',
  'cashTenderedMmk': tender,
  'cashChangeMmk': tender - booking.priceMmk,
  'createdAtMillis': createdAt,
  'shiftId': ?shiftId,
});

/// Shared by live opening and the independent SQLite backup verifier.
const shopServiceCashEvidenceQueryV44 = '''
SELECT b.*, r.booking_id AS receipt_booking_id, r.sale_id AS receipt_sale_id,
 r.booking_snapshot_json AS receipt_snapshot, r.cash_tendered_mmk AS receipt_tender,
 r.created_at_millis AS receipt_created, s.id AS sale_id,
 s.operation_id AS sale_operation, s.request_fingerprint AS sale_fingerprint,
 s.total_mmk AS sale_total, s.payment_method AS sale_payment,
 s.cash_tendered_mmk AS sale_tender, s.created_at_millis AS sale_created,
 o.event_type AS event_type, o.payload_json AS event_payload,
 o.created_at_millis AS event_created, sh.shift_id AS shift_id,
 (SELECT COUNT(*) FROM shop_sale_lines l WHERE l.sale_id = r.sale_id) AS line_count,
 (SELECT COUNT(*) FROM shop_stock_movements m WHERE m.sale_id = r.sale_id) AS movement_count
FROM shop_service_cash_receipts_v44 r
LEFT JOIN shop_service_bookings_v43 b ON b.booking_id = r.booking_id
LEFT JOIN shop_sales s ON s.id = r.sale_id
LEFT JOIN shop_sync_outbox o ON o.operation_id = r.sale_id
LEFT JOIN shop_cash_shift_sales sh ON sh.sale_id = r.sale_id
''';

bool serviceCashEvidenceValid(Map<String, Object?> row) {
  try {
    final booking = readServiceBookingStorageRow(row);
    final saleId = row['receipt_sale_id'];
    final snapshot = row['receipt_snapshot'];
    final tender = row['receipt_tender'];
    final created = row['receipt_created'];
    final shift = row['shift_id'];
    if (booking.status != ServiceBookingStatus.checkedIn ||
        saleId is! String ||
        saleId.isEmpty ||
        saleId.length > 120 ||
        saleId.trim() != saleId ||
        snapshot is! String ||
        snapshot != encodeServiceBookingSnapshot([booking]) ||
        row['receipt_booking_id'] != booking.id ||
        tender is! int ||
        tender < booking.priceMmk ||
        tender > 200000000000000 ||
        created is! int ||
        created <= 0 ||
        (shift != null && (shift is! String || shift.isEmpty)) ||
        row['sale_id'] != saleId ||
        row['sale_operation'] != saleId ||
        row['sale_fingerprint'] !=
            serviceCashFingerprint(saleId, snapshot, tender) ||
        row['sale_total'] != booking.priceMmk ||
        row['sale_payment'] != 'cash' ||
        row['sale_tender'] != tender ||
        row['sale_created'] != created ||
        row['event_type'] != shopServiceCashEventV44 ||
        row['event_created'] != created ||
        row['line_count'] != 0 ||
        row['movement_count'] != 0) {
      return false;
    }
    return row['event_payload'] ==
        serviceCashPayload(
          saleId: saleId,
          booking: booking,
          bookingSnapshot: snapshot,
          tender: tender,
          createdAt: created,
          shiftId: shift as String?,
        );
  } on Object {
    return false;
  }
}
