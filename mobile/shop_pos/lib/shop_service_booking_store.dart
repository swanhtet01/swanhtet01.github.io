import 'package:drift/drift.dart';

import 'shop_database.dart';
import 'shop_service_booking_contract.dart';
import 'shop_service_booking_schema.dart';
import 'shop_service_booking_snapshot.dart';
import 'shop_service_catalog.dart';
import 'shop_service_cash_schema.dart';

class StoredServiceCatalog {
  const StoredServiceCatalog(this.catalog, this.revision);
  final ShopServiceCatalog catalog;
  final int revision;
}

/// Local-only booking commands. Managed workspaces require an authenticated
/// staff command boundary before this store can be enabled for them.
/// Completed bookings are intentionally excluded until sale binding is atomic.
class ShopServiceBookingStore {
  const ShopServiceBookingStore(this.database);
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
        'Managed or connected Service booking authorization is unavailable.',
      );
    }
  }

  Future<StoredServiceCatalog> readCatalog() async {
    await _requireLocalAuthority();
    final rows = await database
        .customSelect('SELECT * FROM $shopServiceCatalogTableV43')
        .get();
    if (!serviceCatalogStorageRowsValid(rows.map((row) => row.data))) {
      throw StateError('The Service catalog could not be verified.');
    }
    if (rows.isEmpty) {
      return const StoredServiceCatalog(ShopServiceCatalog(), 0);
    }
    final row = rows.single.data;
    return StoredServiceCatalog(
      decodeShopServiceCatalog(row['snapshot_json'] as String),
      row['revision'] as int,
    );
  }

  /// Compare-and-swap prevents one setup screen overwriting another.
  Future<StoredServiceCatalog> saveCatalog(
    ShopServiceCatalog catalog, {
    required int expectedRevision,
  }) {
    if (expectedRevision < 0) throw ArgumentError.value(expectedRevision);
    final json = encodeShopServiceCatalog(catalog);
    return database.transaction(() async {
      final current = await readCatalog();
      if (current.revision != expectedRevision) {
        throw StateError('The Service catalog changed. Refresh before saving.');
      }
      if (expectedRevision == 0) {
        await database.customStatement(
          'INSERT INTO $shopServiceCatalogTableV43 '
          '(singleton, revision, snapshot_json) VALUES (1, 1, ?)',
          [json],
        );
      } else {
        final changed = await database.customUpdate(
          'UPDATE $shopServiceCatalogTableV43 SET revision = ?, snapshot_json = ? '
          'WHERE singleton = 1 AND revision = ?',
          variables: [
            Variable<int>(expectedRevision + 1),
            Variable<String>(json),
            Variable<int>(expectedRevision),
          ],
        );
        if (changed != 1) throw StateError('The Service catalog changed.');
      }
      return StoredServiceCatalog(
        decodeShopServiceCatalog(json),
        expectedRevision + 1,
      );
    });
  }

  Map<String, Object?> _row(ServiceBooking booking) {
    if (booking.status == ServiceBookingStatus.completed ||
        booking.saleId != null) {
      throw StateError('A saved sale must complete a booking atomically.');
    }
    final row = <String, Object?>{
      'booking_id': booking.id,
      'starts_at_ms': booking.startsAtUtc.millisecondsSinceEpoch,
      'ends_at_ms': booking.endsAtUtc.millisecondsSinceEpoch,
      'staff_id': booking.staffId,
      'room_id': booking.roomId,
      'status': booking.status.name,
      'snapshot_json': encodeServiceBookingSnapshot([booking]),
    };
    readServiceBookingStorageRow(row);
    return row;
  }

  Future<ServiceBooking?> _find(String id) async {
    final rows = await database
        .customSelect(
          'SELECT * FROM $shopServiceBookingTableV43 WHERE booking_id = ?',
          variables: [Variable<String>(id)],
        )
        .get();
    return rows.isEmpty
        ? null
        : _withCashReceipt(readServiceBookingStorageRow(rows.single.data));
  }

  Future<ServiceBooking> _withCashReceipt(ServiceBooking booking) async {
    final evidence = await database
        .customSelect(
          '$shopServiceCashEvidenceQueryV44 WHERE r.booking_id = ?',
          variables: [Variable<String>(booking.id)],
        )
        .getSingleOrNull();
    if (evidence == null) return booking;
    return _applyCashReceipt(booking, evidence.data);
  }

  ServiceBooking _applyCashReceipt(
    ServiceBooking booking,
    Map<String, Object?> evidence,
  ) {
    if (!serviceCashEvidenceValid(evidence)) {
      throw StateError('The saved Service receipt could not be verified.');
    }
    return completeServiceBooking(
      booking,
      ServiceReceiptBinding(
        bookingId: booking.id,
        serviceId: booking.serviceId,
        saleId: evidence['receipt_sale_id'] as String,
        totalMmk: booking.priceMmk,
      ),
    );
  }

  Future<ServiceBooking?> read(String id) async {
    await _requireLocalAuthority();
    return _find(id);
  }

  bool _sameBooking(ServiceBooking a, ServiceBooking b) =>
      a.id == b.id &&
      a.label == b.label &&
      a.serviceId == b.serviceId &&
      a.serviceName == b.serviceName &&
      a.staffId == b.staffId &&
      a.staffName == b.staffName &&
      a.roomId == b.roomId &&
      a.roomName == b.roomName &&
      a.startsAtUtc == b.startsAtUtc &&
      a.endsAtUtc == b.endsAtUtc &&
      a.priceMmk == b.priceMmk;

  /// Replaying the same ID and immutable booking returns the stored state.
  Future<ServiceBooking> create(
    ServiceBooking booking, {
    int? catalogRevision,
  }) {
    if (booking.status != ServiceBookingStatus.booked) {
      throw StateError('Only a new booking can be created.');
    }
    final row = _row(booking);
    return database.transaction(() async {
      await _requireLocalAuthority();
      final existing = await _find(booking.id);
      if (existing != null) {
        if (!_sameBooking(existing, booking)) {
          throw StateError('Booking ID was reused with different details.');
        }
        return existing;
      }
      if (catalogRevision != null) {
        final current = await readCatalog();
        if (current.revision != catalogRevision || catalogRevision < 1) {
          throw ServiceBookingCatalogChanged(
            'The Service catalog changed. Refresh before booking.',
          );
        }
        final service = current.catalog.services
            .where((s) => s.id == booking.serviceId)
            .firstOrNull;
        final staff = current.catalog.staff
            .where((s) => s.id == booking.staffId)
            .firstOrNull;
        final room = booking.roomId == null
            ? null
            : current.catalog.rooms
                  .where((r) => r.id == booking.roomId)
                  .firstOrNull;
        if (service == null ||
            staff == null ||
            (booking.roomId != null && room == null)) {
          throw StateError('The selected Service resources are unavailable.');
        }
        final expected = bookService(
          id: booking.id,
          label: booking.label,
          service: service,
          staff: staff,
          room: room,
          startsAtUtc: booking.startsAtUtc,
          existing: const [],
        );
        if (!_sameBooking(expected, booking)) {
          throw StateError('The selected Service details changed.');
        }
      }
      final conflict = await database
          .customSelect(
            "SELECT booking_id FROM $shopServiceBookingTableV43 "
            "WHERE status IN ('booked', 'checkedIn') "
            'AND starts_at_ms < ? AND ends_at_ms > ? '
            'AND (staff_id = ? OR (room_id IS NOT NULL AND room_id = ?)) LIMIT 1',
            variables: [
              Variable<int>(row['ends_at_ms'] as int),
              Variable<int>(row['starts_at_ms'] as int),
              Variable<String>(booking.staffId),
              Variable<String>(booking.roomId),
            ],
          )
          .get();
      if (conflict.isNotEmpty) {
        throw ServiceBookingSlotUnavailable(
          'Assigned staff or room is already booked.',
        );
      }
      await database.customStatement(
        'INSERT INTO $shopServiceBookingTableV43 '
        '(booking_id, starts_at_ms, ends_at_ms, staff_id, room_id, status, snapshot_json) '
        'VALUES (?, ?, ?, ?, ?, ?, ?)',
        [
          row['booking_id'],
          row['starts_at_ms'],
          row['ends_at_ms'],
          row['staff_id'],
          row['room_id'],
          row['status'],
          row['snapshot_json'],
        ],
      );
      return booking;
    });
  }

  Future<ServiceBooking> checkIn(String id) =>
      _transition(id, ServiceBookingStatus.checkedIn, checkInServiceBooking);

  Future<ServiceBooking> undoCheckIn(String id) =>
      _transition(id, ServiceBookingStatus.booked, undoServiceCheckIn);

  Future<ServiceBooking> cancel(String id) =>
      _transition(id, ServiceBookingStatus.cancelled, cancelServiceBooking);

  /// Move only the exact booking reviewed by the operator. Replaying the same
  /// move is safe; a competing edit or a check-in requires a fresh review.
  Future<ServiceBooking> reschedule({
    required ServiceBooking expected,
    required DateTime startsAtUtc,
  }) => database.transaction(() async {
    await _requireLocalAuthority();
    final next = rescheduleServiceBooking(expected, startsAtUtc);
    final current = await _find(expected.id);
    if (current == null || current.status != ServiceBookingStatus.booked) {
      throw ServiceBookingMoveConflict(
        'Only a booked appointment can be rescheduled.',
      );
    }
    if (_sameBooking(current, next)) return current;
    if (!_sameBooking(current, expected)) {
      throw ServiceBookingMoveConflict(
        'The booking changed. Refresh before rescheduling.',
      );
    }
    final catalog = (await readCatalog()).catalog;
    final service = catalog.services
        .where((s) => s.id == current.serviceId)
        .firstOrNull;
    final staff = catalog.staff
        .where((s) => s.id == current.staffId)
        .firstOrNull;
    final room = current.roomId == null
        ? null
        : catalog.rooms.where((r) => r.id == current.roomId).firstOrNull;
    if (service == null ||
        !service.active ||
        staff == null ||
        !staff.active ||
        !staff.serviceIds.contains(current.serviceId) ||
        (current.roomId != null && (room == null || !room.active))) {
      throw ServiceBookingMoveConflict(
        'Assigned Service resources are unavailable.',
      );
    }
    final row = _row(next);
    final conflict = await database
        .customSelect(
          'SELECT booking_id FROM $shopServiceBookingTableV43 '
          "WHERE booking_id != ? AND status IN ('booked', 'checkedIn') "
          'AND starts_at_ms < ? AND ends_at_ms > ? '
          'AND (staff_id = ? OR (room_id IS NOT NULL AND room_id = ?)) LIMIT 1',
          variables: [
            Variable<String>(expected.id),
            Variable<int>(row['ends_at_ms'] as int),
            Variable<int>(row['starts_at_ms'] as int),
            Variable<String>(expected.staffId),
            Variable<String>(expected.roomId),
          ],
        )
        .get();
    if (conflict.isNotEmpty) {
      throw ServiceBookingMoveConflict(
        'Assigned staff or room is already booked.',
      );
    }
    final changed = await database.customUpdate(
      'UPDATE $shopServiceBookingTableV43 SET starts_at_ms = ?, ends_at_ms = ?, '
      'snapshot_json = ? WHERE booking_id = ? AND status = ? AND snapshot_json = ?',
      variables: [
        Variable<int>(row['starts_at_ms'] as int),
        Variable<int>(row['ends_at_ms'] as int),
        Variable<String>(row['snapshot_json'] as String),
        Variable<String>(expected.id),
        const Variable<String>('booked'),
        Variable<String>(_row(current)['snapshot_json'] as String),
      ],
    );
    final stored = await _find(expected.id);
    if (changed != 1 || stored == null || !_sameBooking(stored, next)) {
      throw StateError('The booking move could not be confirmed.');
    }
    return stored;
  });

  Future<ServiceBooking> _transition(
    String id,
    ServiceBookingStatus target,
    ServiceBooking Function(ServiceBooking) transition,
  ) => database.transaction(() async {
    await _requireLocalAuthority();
    final current = await _find(id);
    if (current == null) throw StateError('Booking not found.');
    if (current.status == target) return current;
    final next = transition(current);
    final row = _row(next);
    await database.customStatement(
      'UPDATE $shopServiceBookingTableV43 SET status = ?, snapshot_json = ? '
      'WHERE booking_id = ? AND status = ?',
      [row['status'], row['snapshot_json'], id, current.status.name],
    );
    final stored = await _find(id);
    if (stored == null ||
        stored.status != target ||
        !_sameBooking(stored, next)) {
      throw StateError('Booking transition was not confirmed.');
    }
    return stored;
  });

  /// The input is a Yangon calendar date, not a UTC instant.
  Future<List<ServiceBooking>> forDay(DateTime day) async {
    final start = DateTime.utc(
      day.year,
      day.month,
      day.day,
    ).subtract(const Duration(hours: 6, minutes: 30));
    final end = start.add(const Duration(days: 1));
    return database.transaction(() async {
      await _requireLocalAuthority();
      final window = [
        Variable<int>(end.millisecondsSinceEpoch),
        Variable<int>(start.millisecondsSinceEpoch),
      ];
      final rows = await database
          .customSelect(
            'SELECT * FROM $shopServiceBookingTableV43 '
            'WHERE starts_at_ms < ? AND ends_at_ms > ? '
            'ORDER BY starts_at_ms, booking_id',
            variables: window,
          )
          .get();
      if (rows.isEmpty) return const <ServiceBooking>[];
      // Fetch evidence for the whole day in one query. Keep both reads in the
      // same snapshot so a concurrent checkout cannot split booking and receipt.
      final receipts = await database
          .customSelect(
            '$shopServiceCashEvidenceQueryV44 WHERE r.booking_id IN '
            '(SELECT booking_id FROM $shopServiceBookingTableV43 '
            'WHERE starts_at_ms < ? AND ends_at_ms > ?)',
            variables: window,
          )
          .get();
      final evidenceByBooking = {
        for (final receipt in receipts)
          receipt.read<String>('receipt_booking_id'): receipt.data,
      };
      return List.unmodifiable([
        for (final row in rows)
          if (evidenceByBooking[row.read<String>('booking_id')]
              case final evidence?)
            _applyCashReceipt(readServiceBookingStorageRow(row.data), evidence)
          else
            readServiceBookingStorageRow(row.data),
      ]);
    });
  }
}
