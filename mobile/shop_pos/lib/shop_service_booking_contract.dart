/// Local Service scheduling contract. A booking is not a payment authority.
/// Persist and bind receipts atomically at the database command boundary.
enum ServiceBookingStatus { booked, checkedIn, completed, cancelled }

class ServiceBookingMoveConflict extends StateError {
  ServiceBookingMoveConflict(super.message);
}

/// The transaction rejected this slot before inserting a booking.
class ServiceBookingSlotUnavailable extends StateError {
  ServiceBookingSlotUnavailable(super.message);
}

/// The catalog revision was rejected before any booking was inserted.
class ServiceBookingCatalogChanged extends StateError {
  ServiceBookingCatalogChanged(super.message);
}

class ServiceOffering {
  const ServiceOffering({
    required this.id,
    required this.name,
    required this.durationMinutes,
    required this.priceMmk,
    this.active = true,
  });

  final String id, name;
  final int durationMinutes, priceMmk;
  final bool active;
}

class ServiceStaff {
  const ServiceStaff({
    required this.id,
    required this.name,
    required this.serviceIds,
    this.active = true,
  });

  final String id, name;
  final Set<String> serviceIds;
  final bool active;
}

class ServiceRoom {
  const ServiceRoom({required this.id, required this.name, this.active = true});

  final String id, name;
  final bool active;
}

class ServiceBooking {
  const ServiceBooking._({
    required this.id,
    this.label,
    required this.serviceId,
    required this.serviceName,
    required this.staffId,
    required this.staffName,
    required this.roomId,
    required this.roomName,
    required this.startsAtUtc,
    required this.endsAtUtc,
    required this.priceMmk,
    required this.status,
    this.saleId,
  });

  final String id, serviceId, serviceName, staffId, staffName;
  final String? roomId, roomName, saleId, label;
  final DateTime startsAtUtc, endsAtUtc;
  final int priceMmk;
  final ServiceBookingStatus status;

  ServiceBooking _withStatus(ServiceBookingStatus status, {String? saleId}) =>
      ServiceBooking._(
        id: id,
        label: label,
        serviceId: serviceId,
        serviceName: serviceName,
        staffId: staffId,
        staffName: staffName,
        roomId: roomId,
        roomName: roomName,
        startsAtUtc: startsAtUtc,
        endsAtUtc: endsAtUtc,
        priceMmk: priceMmk,
        status: status,
        saleId: saleId,
      );
}

/// Evidence supplied by the saved-sale command, never inferred from a name.
class ServiceReceiptBinding {
  const ServiceReceiptBinding({
    required this.bookingId,
    required this.serviceId,
    required this.saleId,
    required this.totalMmk,
  });

  final String bookingId, serviceId, saleId;
  final int totalMmk;
}

void _requireText(String value, String field) {
  if (value.isEmpty ||
      value.length > 160 ||
      value.trim() != value ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
    throw ArgumentError.value(value, field);
  }
}

ServiceBooking bookService({
  required String id,
  String? label,
  required ServiceOffering service,
  required ServiceStaff staff,
  required ServiceRoom? room,
  required DateTime startsAtUtc,
  required List<ServiceBooking> existing,
}) {
  _requireText(id, 'booking id');
  if (label != null) {
    _requireText(label, 'booking label');
    if (label.length > 48) throw ArgumentError.value(label, 'booking label');
  }
  _requireText(service.id, 'service id');
  _requireText(service.name, 'service name');
  _requireText(staff.id, 'staff id');
  _requireText(staff.name, 'staff name');
  if (room != null) {
    _requireText(room.id, 'room id');
    _requireText(room.name, 'room name');
  }
  if (!startsAtUtc.isUtc ||
      service.durationMinutes < 1 ||
      service.durationMinutes > 1440 ||
      service.priceMmk < 0 ||
      service.priceMmk > 2000000000) {
    throw ArgumentError('Invalid service duration, price or UTC start.');
  }
  if (!service.active ||
      !staff.active ||
      !staff.serviceIds.contains(service.id) ||
      (room != null && !room.active)) {
    throw StateError('Service or assigned resource is unavailable.');
  }
  final end = startsAtUtc.add(Duration(minutes: service.durationMinutes));
  for (final other in existing) {
    if (other.id == id) throw StateError('Booking ID already exists.');
    if (other.status == ServiceBookingStatus.cancelled) continue;
    final overlaps =
        startsAtUtc.isBefore(other.endsAtUtc) &&
        other.startsAtUtc.isBefore(end);
    if (overlaps &&
        (other.staffId == staff.id ||
            (room != null && other.roomId == room.id))) {
      throw StateError('Assigned staff or room is already booked.');
    }
  }
  return ServiceBooking._(
    id: id,
    serviceId: service.id,
    label: label,
    serviceName: service.name,
    staffId: staff.id,
    staffName: staff.name,
    roomId: room?.id,
    roomName: room?.name,
    startsAtUtc: startsAtUtc,
    endsAtUtc: end,
    priceMmk: service.priceMmk,
    status: ServiceBookingStatus.booked,
  );
}

ServiceBooking checkInServiceBooking(ServiceBooking booking) {
  if (booking.status != ServiceBookingStatus.booked) {
    throw StateError('Only a booked appointment can check in.');
  }
  return booking._withStatus(ServiceBookingStatus.checkedIn);
}

/// Correct an accidental check-in before payment. A saved sale is immutable.
ServiceBooking undoServiceCheckIn(ServiceBooking booking) {
  if (booking.status != ServiceBookingStatus.checkedIn ||
      booking.saleId != null) {
    throw StateError(
      'Only an unpaid checked-in appointment can be returned to Booked.',
    );
  }
  return booking._withStatus(ServiceBookingStatus.booked);
}

ServiceBooking cancelServiceBooking(ServiceBooking booking) {
  if (booking.status != ServiceBookingStatus.booked) {
    throw StateError('Only a booked appointment can be cancelled.');
  }
  return booking._withStatus(ServiceBookingStatus.cancelled);
}

/// Move an unpaid appointment without changing its identity, quoted price,
/// duration or assigned resources. The store checks resource conflicts atomically.
ServiceBooking rescheduleServiceBooking(
  ServiceBooking booking,
  DateTime start,
) {
  if (booking.status != ServiceBookingStatus.booked || booking.saleId != null) {
    throw StateError('Only a booked appointment can be rescheduled.');
  }
  if (!start.isUtc || start.microsecondsSinceEpoch % 1000 != 0) {
    throw ArgumentError.value(start, 'start');
  }
  final end = start.add(booking.endsAtUtc.difference(booking.startsAtUtc));
  return ServiceBooking._(
    id: booking.id,
    label: booking.label,
    serviceId: booking.serviceId,
    serviceName: booking.serviceName,
    staffId: booking.staffId,
    staffName: booking.staffName,
    roomId: booking.roomId,
    roomName: booking.roomName,
    startsAtUtc: start,
    endsAtUtc: end,
    priceMmk: booking.priceMmk,
    status: booking.status,
  );
}

ServiceBooking completeServiceBooking(
  ServiceBooking booking,
  ServiceReceiptBinding receipt,
) {
  _requireText(receipt.saleId, 'sale id');
  if (receipt.bookingId != booking.id ||
      receipt.serviceId != booking.serviceId ||
      receipt.totalMmk != booking.priceMmk) {
    throw StateError('Saved receipt does not match this booking.');
  }
  if (booking.status == ServiceBookingStatus.completed &&
      booking.saleId == receipt.saleId) {
    return booking;
  }
  if (booking.status != ServiceBookingStatus.checkedIn) {
    throw StateError('Booking is not available for this receipt.');
  }
  return booking._withStatus(
    ServiceBookingStatus.completed,
    saleId: receipt.saleId,
  );
}
