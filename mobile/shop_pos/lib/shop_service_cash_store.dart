import 'package:drift/drift.dart';

import 'shop_database.dart';
import 'shop_service_booking_contract.dart';
import 'shop_service_booking_snapshot.dart';
import 'shop_service_booking_store.dart';
import 'shop_service_cash_schema.dart';

/// Local-only cash command. One transaction records the shared money header,
/// immutable booking receipt, shift association and outbox. No stock is moved.
class ShopServiceCashStore {
  const ShopServiceCashStore(this.database);
  final ShopDatabase database;

  Future<void> _requireLocalAuthority() async {
    final connectedScope = await database
        .customSelect(
          'SELECT 1 FROM shop_connected_scope_binding '
          'WHERE singleton = 1',
        )
        .getSingleOrNull();
    if (await database.readManagedWorkspaceBinding() != null ||
        connectedScope != null) {
      throw StateError(
        'Managed or connected Service checkout authorization is unavailable.',
      );
    }
  }

  Future<ShopSaleReceipt> completeCash({
    required String bookingId,
    required String operationId,
    required int cashTenderedMmk,
  }) {
    if (bookingId.isEmpty ||
        bookingId.trim() != bookingId ||
        operationId.isEmpty ||
        operationId.trim() != operationId ||
        operationId.length > 120 ||
        cashTenderedMmk < 0 ||
        cashTenderedMmk > 200000000000000) {
      throw ArgumentError('Invalid Service cash command.');
    }
    return database.transaction(() async {
      await _requireLocalAuthority();
      final bookings = ShopServiceBookingStore(database);
      final booking = await bookings.read(bookingId);
      if (booking == null) throw StateError('Booking not found.');
      final existing = await database
          .customSelect(
            '$shopServiceCashEvidenceQueryV44 WHERE r.sale_id = ?',
            variables: [Variable<String>(operationId)],
          )
          .getSingleOrNull();
      if (existing != null) {
        final row = existing.data;
        if (!serviceCashEvidenceValid(row) ||
            row['receipt_booking_id'] != bookingId ||
            row['receipt_tender'] != cashTenderedMmk) {
          throw StateError(
            'The Service cash operation was reused differently.',
          );
        }
        final receipt = await database.readSavedSaleReceipt(operationId);
        if (receipt == null) {
          throw StateError('Saved Service receipt unavailable.');
        }
        return receipt;
      }
      if (booking.status != ServiceBookingStatus.checkedIn ||
          booking.saleId != null) {
        throw StateError('Only an unpaid checked-in booking can be charged.');
      }
      if (cashTenderedMmk < booking.priceMmk) {
        throw StateError('Cash received is less than the Service total.');
      }
      final collision = await database
          .customSelect(
            'SELECT 1 FROM shop_sales WHERE id = ? OR operation_id = ? '
            'UNION ALL SELECT 1 FROM shop_sync_outbox WHERE operation_id = ? LIMIT 1',
            variables: [
              for (var i = 0; i < 3; i++) Variable<String>(operationId),
            ],
          )
          .getSingleOrNull();
      if (collision != null) {
        throw StateError('Sale operation ID is already in use.');
      }
      final pending = await database
          .customSelect(
            "SELECT 1 FROM shop_wallet_checkout_intents WHERE state = 'pending' "
            'UNION ALL SELECT 1 FROM shop_pending_cash_checkouts LIMIT 1',
          )
          .getSingleOrNull();
      if (pending != null) {
        throw StateError('Resolve the pending checkout first.');
      }
      final shift = await database.readOpenCashShift();
      if (shift != null) {
        final review = await database.readCashShiftReview(shift.id);
        final gross =
            shift.openingFloatMmk +
            review.cashSalesTotalMmk +
            review.cashInTotalMmk;
        if (booking.priceMmk > 200000000000000 - gross) {
          throw StateError('Close this cash shift before another sale.');
        }
      }
      final snapshot = encodeServiceBookingSnapshot([booking]);
      final fingerprint = serviceCashFingerprint(
        operationId,
        snapshot,
        cashTenderedMmk,
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      await database.customStatement(
        'INSERT INTO shop_sales (id, operation_id, request_fingerprint, total_mmk, '
        'payment_method, cash_tendered_mmk, created_at_millis) VALUES (?, ?, ?, ?, ?, ?, ?)',
        [
          operationId,
          operationId,
          fingerprint,
          booking.priceMmk,
          'cash',
          cashTenderedMmk,
          now,
        ],
      );
      await database.customStatement(
        'INSERT INTO $shopServiceCashTableV44 '
        '(sale_id, booking_id, booking_snapshot_json, cash_tendered_mmk, created_at_millis) '
        'VALUES (?, ?, ?, ?, ?)',
        [operationId, booking.id, snapshot, cashTenderedMmk, now],
      );
      if (shift != null) {
        await database.customStatement(
          'INSERT INTO shop_cash_shift_sales (sale_id, shift_id) VALUES (?, ?)',
          [operationId, shift.id],
        );
      }
      await database.customStatement(
        'INSERT INTO shop_sync_outbox '
        '(operation_id, event_type, payload_json, state, created_at_millis) VALUES (?, ?, ?, ?, ?)',
        [
          operationId,
          shopServiceCashEventV44,
          serviceCashPayload(
            saleId: operationId,
            booking: booking,
            bookingSnapshot: snapshot,
            tender: cashTenderedMmk,
            createdAt: now,
            shiftId: shift?.id,
          ),
          'pending',
          now,
        ],
      );
      final evidence = await database
          .customSelect(
            '$shopServiceCashEvidenceQueryV44 WHERE r.sale_id = ?',
            variables: [Variable<String>(operationId)],
          )
          .getSingleOrNull();
      if (evidence == null || !serviceCashEvidenceValid(evidence.data)) {
        throw StateError('Service receipt could not be verified.');
      }
      final receipt = await database.readSavedSaleReceipt(operationId);
      if (receipt == null) {
        throw StateError('Service receipt could not be read.');
      }
      return receipt;
    });
  }
}
