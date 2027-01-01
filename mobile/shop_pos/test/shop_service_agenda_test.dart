import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_service_agenda.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';

void main() {
  const service = ServiceOffering(
    id: 's',
    name: 'Consultation',
    durationMinutes: 30,
    priceMmk: 2500,
  );
  const staff = ServiceStaff(id: 'w', name: 'Staff A', serviceIds: {'s'});
  const room = ServiceRoom(id: 'r', name: 'Room A');
  final start = DateTime.parse('2026-12-19T02:30:00Z');

  List<ServiceBooking> bookings(int count) {
    final result = <ServiceBooking>[];
    for (var i = 0; i < count; i++) {
      result.add(
        bookService(
          id: 'booking-$i',
          service: service,
          staff: staff,
          room: room,
          startsAtUtc: start.add(Duration(minutes: 30 * i)),
          existing: result,
        ),
      );
    }
    return result;
  }

  Future<void> showAgenda(
    WidgetTester tester, {
    required List<ServiceBooking> rows,
    required ValueChanged<ServiceBooking> action,
    bool myanmar = false,
    double width = 820,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 480);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: Scaffold(
          body: ShopServiceAgenda(
            bookings: rows,
            myanmar: myanmar,
            nowUtc: start,
            onCheckIn: action,
            onCharge: action,
            onViewSale: action,
            onCancel: action,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'overnight booking shows its original date and remains actionable',
    (tester) async {
      final row = bookService(
        id: 'overnight',
        service: service,
        staff: staff,
        room: null,
        startsAtUtc: DateTime.utc(2026, 12, 18, 17, 15),
        existing: const [],
      );
      ServiceBooking? selected;
      await showAgenda(tester, rows: [row], action: (b) => selected = b);
      expect(
        find.text('2026-12-18 · 23:45–00:15 · 2026-12-19'),
        findsOneWidget,
      );
      await tester.tap(find.text('Check in'));
      expect(selected?.id, 'overnight');
    },
  );

  testWidgets('busy day keeps the last booking and exact action reachable', (
    tester,
  ) async {
    final rows = bookings(13);
    rows[12] = checkInServiceBooking(rows[12]);
    ServiceBooking? selected;
    await showAgenda(tester, rows: rows, action: (b) => selected = b);
    await tester.scrollUntilVisible(
      find.text('Booking: booking-12'),
      350,
      scrollable: find.byType(Scrollable),
    );
    expect(find.text('Staff: Staff A'), findsWidgets);
    expect(find.text('Room: Room A'), findsWidgets);
    await tester.tap(find.text('Charge'));
    expect(selected?.id, 'booking-12');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Burmese date and Yangon time cross the UTC date boundary', (
    tester,
  ) async {
    final row = bookService(
      id: 'night',
      service: service,
      staff: staff,
      room: null,
      startsAtUtc: DateTime.parse('2026-12-18T23:00:00Z'),
      existing: const [],
    );
    await showAgenda(
      tester,
      rows: [row],
      action: (_) {},
      myanmar: true,
      width: 320,
    );
    expect(find.text('၂၀၂၆-၁၂-၁၉'), findsOneWidget);
    expect(find.text('၀၅:၃၀–၀၆:၀၀'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel requires confirmation and preserves the exact booking', (
    tester,
  ) async {
    final rows = bookings(1);
    ServiceBooking? selected;
    await showAgenda(tester, rows: rows, action: (b) => selected = b);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    await tester.tap(find.text('Cancel booking'));
    await tester.pumpAndSettle();
    expect(selected?.id, rows.single.id);
  });
}
