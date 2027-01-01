import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';

void main() {
  const service = ServiceOffering(
    id: 'massage',
    name: 'Massage',
    durationMinutes: 60,
    priceMmk: 25000,
  );
  const staff = ServiceStaff(
    id: 'staff-1',
    name: 'Fictional staff',
    serviceIds: {'massage'},
  );
  const room = ServiceRoom(id: 'room-1', name: 'Room 1');
  final start = DateTime.parse('2026-12-19T02:30:00Z');

  ServiceBooking booking({
    String id = 'booking-1',
    DateTime? at,
    List<ServiceBooking> existing = const [],
    ServiceStaff assigned = staff,
    ServiceRoom? assignedRoom = room,
  }) => bookService(
    id: id,
    service: service,
    staff: assigned,
    room: assignedRoom,
    startsAtUtc: at ?? start,
    existing: existing,
  );

  test('snapshots service, worker, room and UTC interval', () {
    final b = booking();
    expect(b.serviceId, 'massage');
    expect(b.staffId, 'staff-1');
    expect(b.roomId, 'room-1');
    expect(b.endsAtUtc, start.add(const Duration(hours: 1)));
    expect(b.priceMmk, 25000);
    expect(b.status, ServiceBookingStatus.booked);
  });

  test('rejects ineligible staff and overlapping staff or room', () {
    const other = ServiceStaff(id: 'staff-2', name: 'Other', serviceIds: {});
    expect(() => booking(assigned: other), throwsStateError);
    final first = booking();
    expect(() => booking(id: 'booking-2', existing: [first]), throwsStateError);
    const qualified = ServiceStaff(
      id: 'staff-2',
      name: 'Other',
      serviceIds: {'massage'},
    );
    expect(
      () => booking(id: 'booking-2', existing: [first], assigned: qualified),
      throwsStateError,
    );
    expect(
      booking(id: 'booking-2', at: first.endsAtUtc, existing: [first]).status,
      ServiceBookingStatus.booked,
    );
  });

  test('check-in and completion require the exact booking and saved sale', () {
    final first = booking();
    const wrong = ServiceReceiptBinding(
      bookingId: 'booking-2',
      serviceId: 'massage',
      saleId: 'sale-1',
      totalMmk: 25000,
    );
    expect(() => completeServiceBooking(first, wrong), throwsStateError);
    final checkedIn = checkInServiceBooking(first);
    expect(() => completeServiceBooking(checkedIn, wrong), throwsStateError);
    const right = ServiceReceiptBinding(
      bookingId: 'booking-1',
      serviceId: 'massage',
      saleId: 'sale-1',
      totalMmk: 25000,
    );
    final completed = completeServiceBooking(checkedIn, right);
    expect(completed.saleId, 'sale-1');
    expect(completed.status, ServiceBookingStatus.completed);
    expect(completeServiceBooking(completed, right).saleId, 'sale-1');
    const anotherSale = ServiceReceiptBinding(
      bookingId: 'booking-1',
      serviceId: 'massage',
      saleId: 'sale-2',
      totalMmk: 25000,
    );
    expect(
      () => completeServiceBooking(completed, anotherSale),
      throwsStateError,
    );
  });

  test('rejects invalid identifiers and non-UTC instants', () {
    expect(() => booking(id: '  '), throwsArgumentError);
    expect(() => booking(at: DateTime(2026, 12, 19, 9)), throwsArgumentError);
  });

  test('cancelled bookings free resources but cannot be completed', () {
    final cancelled = cancelServiceBooking(booking());
    expect(cancelled.status, ServiceBookingStatus.cancelled);
    expect(() => checkInServiceBooking(cancelled), throwsStateError);
    expect(booking(id: 'booking-2', existing: [cancelled]).staffId, staff.id);
    expect(() => booking(existing: [cancelled]), throwsStateError);
  });

  test(
    'a matching name or sale amount cannot substitute for service identity',
    () {
      final checkedIn = checkInServiceBooking(booking(assignedRoom: null));
      const wrongService = ServiceReceiptBinding(
        bookingId: 'booking-1',
        serviceId: 'other-service',
        saleId: 'sale-1',
        totalMmk: 25000,
      );
      const wrongAmount = ServiceReceiptBinding(
        bookingId: 'booking-1',
        serviceId: 'massage',
        saleId: 'sale-1',
        totalMmk: 24999,
      );
      expect(
        () => completeServiceBooking(checkedIn, wrongService),
        throwsStateError,
      );
      expect(
        () => completeServiceBooking(checkedIn, wrongAmount),
        throwsStateError,
      );
    },
  );
}
