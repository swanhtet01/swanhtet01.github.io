import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';
import 'package:supermega_shop/shop_service_booking_snapshot.dart';

void main() {
  const service = ServiceOffering(
    id: 's1',
    name: 'Consultation',
    durationMinutes: 30,
    priceMmk: 2500,
  );
  const staff = ServiceStaff(id: 'w1', name: 'Staff A', serviceIds: {'s1'});
  const room = ServiceRoom(id: 'r1', name: 'Room A');
  final start = DateTime.parse('2026-12-19T02:30:00Z');
  ServiceBooking booking() => bookService(
    id: 'b1',
    service: service,
    staff: staff,
    room: room,
    startsAtUtc: start,
    existing: const [],
  );
  const receipt = ServiceReceiptBinding(
    bookingId: 'b1',
    serviceId: 's1',
    saleId: 'sale-1',
    totalMmk: 2500,
  );

  test('round trips checked-in booking snapshots and resource names', () {
    final encoded = encodeServiceBookingSnapshot([
      checkInServiceBooking(booking()),
    ]);
    final restored = decodeServiceBookingSnapshot(encoded).single;
    expect(restored.id, 'b1');
    expect(restored.staffName, 'Staff A');
    expect(restored.roomName, 'Room A');
    expect(restored.startsAtUtc, start);
    expect(restored.status, ServiceBookingStatus.checkedIn);
    expect(encodeServiceBookingSnapshot([restored]), encoded);
  });

  test('completed booking requires a separately verified saved receipt', () {
    final completed = completeServiceBooking(
      checkInServiceBooking(booking()),
      receipt,
    );
    final encoded = encodeServiceBookingSnapshot([completed]);
    expect(() => decodeServiceBookingSnapshot(encoded), throwsStateError);
    final restored = decodeServiceBookingSnapshot(
      encoded,
      verifiedReceipts: const {'b1': receipt},
    ).single;
    expect(restored.status, ServiceBookingStatus.completed);
    expect(restored.saleId, 'sale-1');
    expect(
      () => decodeServiceBookingSnapshot(
        encoded,
        verifiedReceipts: const {
          'b1': ServiceReceiptBinding(
            bookingId: 'b1',
            serviceId: 's1',
            saleId: 'wrong',
            totalMmk: 2500,
          ),
        },
      ),
      throwsStateError,
    );
  });

  test(
    'rejects malformed, duplicate, overlapping and noncanonical snapshots',
    () {
      final encoded = encodeServiceBookingSnapshot([booking()]);
      final data = jsonDecode(encoded) as Map<String, dynamic>;
      final rows = data['bookings'] as List<dynamic>;
      rows.add(Map<String, dynamic>.from(rows.first as Map));
      expect(
        () => decodeServiceBookingSnapshot(jsonEncode(data)),
        throwsA(anything),
      );
      (rows.last as Map)['id'] = 'b2';
      expect(
        () => decodeServiceBookingSnapshot(jsonEncode(data)),
        throwsStateError,
      );
      rows.removeLast();
      (rows.first as Map)['startsAtUtc'] = '2026-12-19T02:30:00+00:00';
      expect(
        () => decodeServiceBookingSnapshot(jsonEncode(data)),
        throwsFormatException,
      );
      expect(() => decodeServiceBookingSnapshot('{'), throwsFormatException);
    },
  );

  test('cancelled appointments do not reserve resources', () {
    final cancelled = cancelServiceBooking(booking());
    final second = bookService(
      id: 'b2',
      service: service,
      staff: staff,
      room: room,
      startsAtUtc: start,
      existing: [cancelled],
    );
    final restored = decodeServiceBookingSnapshot(
      encodeServiceBookingSnapshot([cancelled, second]),
    );
    expect(restored.map((b) => b.status), [
      ServiceBookingStatus.cancelled,
      ServiceBookingStatus.booked,
    ]);
  });

  test('one saved sale cannot complete two different bookings', () {
    final first = completeServiceBooking(
      checkInServiceBooking(booking()),
      receipt,
    );
    final second = bookService(
      id: 'b2',
      service: service,
      staff: staff,
      room: room,
      startsAtUtc: start.add(const Duration(hours: 1)),
      existing: [first],
    );
    const secondReceipt = ServiceReceiptBinding(
      bookingId: 'b2',
      serviceId: 's1',
      saleId: 'sale-1',
      totalMmk: 2500,
    );
    final encoded = encodeServiceBookingSnapshot([
      first,
      completeServiceBooking(checkInServiceBooking(second), secondReceipt),
    ]);
    expect(
      () => decodeServiceBookingSnapshot(
        encoded,
        verifiedReceipts: const {'b1': receipt, 'b2': secondReceipt},
      ),
      throwsStateError,
    );
  });
}
