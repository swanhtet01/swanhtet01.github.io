import 'dart:convert';

import 'shop_service_booking_contract.dart';

const _schema = 'supermega.service-bookings.v1';
const _fields = {
  'id',
  'serviceId',
  'serviceName',
  'staffId',
  'staffName',
  'roomId',
  'roomName',
  'startsAtUtc',
  'endsAtUtc',
  'priceMmk',
  'status',
  'saleId',
};

/// A versioned snapshot for a transactional store. This is not payment proof.
String encodeServiceBookingSnapshot(List<ServiceBooking> bookings) {
  if (bookings.length > 1000) throw StateError('Too many bookings.');
  final snapshot = jsonEncode({
    'schema': _schema,
    'bookings': [
      for (final b in bookings)
        {
          'id': b.id,
          'label': ?b.label,
          'serviceId': b.serviceId,
          'serviceName': b.serviceName,
          'staffId': b.staffId,
          'staffName': b.staffName,
          'roomId': b.roomId,
          'roomName': b.roomName,
          'startsAtUtc': b.startsAtUtc.toIso8601String(),
          'endsAtUtc': b.endsAtUtc.toIso8601String(),
          'priceMmk': b.priceMmk,
          'status': b.status.name,
          'saleId': b.saleId,
        },
    ],
  });
  if (utf8.encode(snapshot).length > 2000000) {
    throw StateError('Service booking snapshot is too large.');
  }
  return snapshot;
}

/// Completed entries require bindings independently read from saved sales.
/// Never derive [verifiedReceipts] from this snapshot or a customer name.
List<ServiceBooking> decodeServiceBookingSnapshot(
  String snapshot, {
  Map<String, ServiceReceiptBinding> verifiedReceipts = const {},
}) {
  Never invalid() =>
      throw const FormatException('Invalid Service booking snapshot.');
  if (snapshot.length > 2000000 || utf8.encode(snapshot).length > 2000000) {
    invalid();
  }
  final data = jsonDecode(snapshot);
  if (data is! Map<String, dynamic> ||
      data.length != 2 ||
      data['schema'] != _schema ||
      data['bookings'] is! List<dynamic>) {
    invalid();
  }
  final rows = data['bookings'] as List<dynamic>;
  if (rows.length > 1000) invalid();

  String text(dynamic value) {
    if (value is! String ||
        value.isEmpty ||
        value.length > 160 ||
        value.trim() != value ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
      invalid();
    }
    return value;
  }

  DateTime utc(dynamic value) {
    final raw = text(value);
    final date = DateTime.tryParse(raw);
    if (date == null || !date.isUtc || date.toIso8601String() != raw) invalid();
    return date;
  }

  final ids = <String>{};
  final saleIds = <String>{};
  final result = <ServiceBooking>[];
  for (final row in rows) {
    if (row is! Map<String, dynamic> ||
        !((row.length == _fields.length && row.keys.every(_fields.contains)) ||
            (row.length == _fields.length + 1 &&
                row.containsKey('label') &&
                row.keys.every(
                  (key) => key == 'label' || _fields.contains(key),
                )))) {
      invalid();
    }
    final id = text(row['id']);
    if (!ids.add(id)) throw StateError('Duplicate booking ID.');
    final serviceId = text(row['serviceId']);
    final staffId = text(row['staffId']);
    final roomId = row['roomId'] == null ? null : text(row['roomId']);
    final roomName = row['roomName'] == null ? null : text(row['roomName']);
    if ((roomId == null) != (roomName == null)) invalid();
    final start = utc(row['startsAtUtc']);
    final end = utc(row['endsAtUtc']);
    final duration = end.difference(start);
    final price = row['priceMmk'];
    if (duration != Duration(minutes: duration.inMinutes) ||
        duration.inMinutes < 1 ||
        duration.inMinutes > 1440 ||
        price is! int ||
        price < 0 ||
        price > 2000000000) {
      invalid();
    }
    final status = ServiceBookingStatus.values
        .where((v) => v.name == row['status'])
        .firstOrNull;
    if (status == null) invalid();
    final saleId = row['saleId'] == null ? null : text(row['saleId']);
    if ((status == ServiceBookingStatus.completed) != (saleId != null)) {
      invalid();
    }
    if (saleId != null && !saleIds.add(saleId)) {
      throw StateError('A saved sale cannot complete multiple bookings.');
    }

    // Historical snapshots retain the names and assignments at booking time.
    // Cancelled rows do not reserve resources, even if restored after a replacement.
    var booking = bookService(
      id: id,
      label: row.containsKey('label') ? text(row['label']) : null,
      service: ServiceOffering(
        id: serviceId,
        name: text(row['serviceName']),
        durationMinutes: duration.inMinutes,
        priceMmk: price,
      ),
      staff: ServiceStaff(
        id: staffId,
        name: text(row['staffName']),
        serviceIds: {serviceId},
      ),
      room: roomId == null ? null : ServiceRoom(id: roomId, name: roomName!),
      startsAtUtc: start,
      existing: status == ServiceBookingStatus.cancelled ? const [] : result,
    );
    if (status == ServiceBookingStatus.cancelled) {
      booking = cancelServiceBooking(booking);
    } else if (status == ServiceBookingStatus.checkedIn ||
        status == ServiceBookingStatus.completed) {
      booking = checkInServiceBooking(booking);
      if (status == ServiceBookingStatus.completed) {
        final receipt = verifiedReceipts[id];
        if (receipt == null || receipt.saleId != saleId) {
          throw StateError(
            'Completed booking requires its verified saved receipt.',
          );
        }
        booking = completeServiceBooking(booking, receipt);
      }
    }
    result.add(booking);
  }
  return List.unmodifiable(result);
}
