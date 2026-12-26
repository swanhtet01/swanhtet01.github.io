import 'shop_service_booking_contract.dart';
import 'shop_service_booking_snapshot.dart';
import 'shop_service_catalog.dart';

const shopServiceBookingTableV43 = 'shop_service_bookings_v43';

/// The same definitions are checked during live opening and backup validation.
const shopServiceBookingDefinitionsV43 = <String, String>{
  shopServiceCatalogTableV43: '''
CREATE TABLE shop_service_catalog_v43 (
  singleton INTEGER PRIMARY KEY NOT NULL CHECK (singleton = 1),
  revision INTEGER NOT NULL CHECK (revision >= 1),
  snapshot_json TEXT NOT NULL CHECK (length(snapshot_json) BETWEEN 1 AND 1000000)
)''',
  shopServiceBookingTableV43: '''
CREATE TABLE shop_service_bookings_v43 (
  booking_id TEXT PRIMARY KEY NOT NULL CHECK (length(booking_id) BETWEEN 1 AND 160),
  starts_at_ms INTEGER NOT NULL,
  ends_at_ms INTEGER NOT NULL CHECK (ends_at_ms > starts_at_ms),
  staff_id TEXT NOT NULL CHECK (length(staff_id) BETWEEN 1 AND 160),
  room_id TEXT CHECK (room_id IS NULL OR length(room_id) BETWEEN 1 AND 160),
  status TEXT NOT NULL CHECK (status IN ('booked', 'checkedIn', 'cancelled')),
  snapshot_json TEXT NOT NULL CHECK (length(snapshot_json) BETWEEN 1 AND 10000)
)''',
  'shop_service_bookings_v43_staff_time': '''
CREATE INDEX shop_service_bookings_v43_staff_time
ON shop_service_bookings_v43 (staff_id, starts_at_ms, ends_at_ms)''',
  'shop_service_bookings_v43_room_time': '''
CREATE INDEX shop_service_bookings_v43_room_time
ON shop_service_bookings_v43 (room_id, starts_at_ms, ends_at_ms)''',
};

ServiceBooking readServiceBookingStorageRow(Map<String, Object?> row) {
  final json = row['snapshot_json'];
  if (json is! String || json.length > 10000) {
    throw const FormatException('Invalid stored service booking.');
  }
  final bookings = decodeServiceBookingSnapshot(json);
  if (bookings.length != 1) {
    throw const FormatException('Invalid booking count.');
  }
  final b = bookings.single;
  if (b.status == ServiceBookingStatus.completed ||
      b.id != row['booking_id'] ||
      b.staffId != row['staff_id'] ||
      b.roomId != row['room_id'] ||
      b.status.name != row['status'] ||
      b.startsAtUtc.millisecondsSinceEpoch != row['starts_at_ms'] ||
      b.endsAtUtc.millisecondsSinceEpoch != row['ends_at_ms'] ||
      b.startsAtUtc.microsecondsSinceEpoch % 1000 != 0 ||
      b.endsAtUtc.microsecondsSinceEpoch % 1000 != 0 ||
      encodeServiceBookingSnapshot([b]) != json) {
    throw const FormatException('Stored booking identity does not match.');
  }
  return b;
}

/// Reject overlapping active assignments even if the indexed columns were
/// altered outside the command boundary.
bool serviceBookingStorageRowsValid(Iterable<Map<String, Object?>> rows) {
  try {
    final bookings = rows.map(readServiceBookingStorageRow).toList()
      ..sort((a, b) => a.startsAtUtc.compareTo(b.startsAtUtc));
    final ids = <String>{};
    final staffEnds = <String, DateTime>{};
    final roomEnds = <String, DateTime>{};
    for (final booking in bookings) {
      if (!ids.add(booking.id)) return false;
      if (booking.status == ServiceBookingStatus.cancelled) continue;
      final staffEnd = staffEnds[booking.staffId];
      final roomEnd = booking.roomId == null ? null : roomEnds[booking.roomId];
      if ((staffEnd != null && booking.startsAtUtc.isBefore(staffEnd)) ||
          (roomEnd != null && booking.startsAtUtc.isBefore(roomEnd))) {
        return false;
      }
      staffEnds[booking.staffId] = booking.endsAtUtc;
      if (booking.roomId != null) roomEnds[booking.roomId!] = booking.endsAtUtc;
    }
    return true;
  } on Object {
    return false;
  }
}
