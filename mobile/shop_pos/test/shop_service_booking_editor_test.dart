import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_service_agenda.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';
import 'package:supermega_shop/shop_service_booking_editor.dart';
import 'package:supermega_shop/shop_service_booking_store.dart';

void main() {
  const massage = ServiceOffering(
    id: 'massage',
    name: 'Massage',
    durationMinutes: 30,
    priceMmk: 2500,
  );
  const facial = ServiceOffering(
    id: 'facial',
    name: 'Facial',
    durationMinutes: 45,
    priceMmk: 4000,
  );
  const a = ServiceStaff(id: 'a', name: 'Staff A', serviceIds: {'massage'});
  const b = ServiceStaff(id: 'b', name: 'Staff B', serviceIds: {'facial'});
  const room = ServiceRoom(id: 'r', name: 'Room A');

  Future<void> openEditor(
    WidgetTester tester, {
    required SaveServiceBooking save,
    List<ServiceBooking> bookings = const [],
    bool myanmar = false,
    ValueChanged<ServiceBookingEditorExit?>? onExit,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 700);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: ShopServiceAgenda(
              bookings: bookings,
              myanmar: myanmar,
              nowUtc: DateTime.utc(2026, 12, 19, 2, 30),
              onCheckIn: (_) {},
              onCharge: (_) {},
              onViewSale: (_) {},
              onCancel: (_) {},
              onNewBooking: (selectedDay) {
                showShopServiceBookingEditor(
                  context: context,
                  myanmar: myanmar,
                  day: selectedDay,
                  services: const [massage, facial],
                  staff: const [a, b],
                  rooms: const [room],
                  bookings: bookings,
                  newBookingId: () => 'booking-1',
                  onSave: save,
                ).then((result) => onExit?.call(result));
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(myanmar ? 'ချိန်းဆိုမှုအသစ်' : 'New booking'));
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, Key key, String label) async {
    final field = find.byKey(key);
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String label) async {
    final button = find.text(label);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'agenda creates with eligible staff and retries the same booking after an unconfirmed save',
    (tester) async {
      final attempts = <ServiceBooking>[];
      await openEditor(
        tester,
        save: (booking) async {
          attempts.add(booking);
          if (attempts.length == 1) throw StateError('unconfirmed');
        },
      );
      await choose(
        tester,
        const ValueKey('service-booking-service'),
        'Massage',
      );
      final staff = find.byKey(const ValueKey('service-booking-staff-massage'));
      await tester.ensureVisible(staff);
      await tester.tap(staff);
      await tester.pumpAndSettle();
      expect(find.text('Staff B'), findsNothing);
      await tester.tap(find.text('Staff A').last);
      await tester.pumpAndSettle();
      await choose(tester, const ValueKey('service-booking-room'), 'Room A');
      await press(tester, 'Save booking');
      expect(find.textContaining('Save not confirmed'), findsOneWidget);
      await press(tester, 'Retry same booking');
      expect(attempts, hasLength(2));
      expect(identical(attempts[0], attempts[1]), isTrue);
      expect(attempts.first.id, 'booking-1');
      expect(attempts.first.staffId, 'a');
      expect(attempts.first.roomId, 'r');
      expect(attempts.first.startsAtUtc, DateTime.utc(2026, 12, 19, 2, 30));
      expect(attempts.first.priceMmk, 2500);
      expect(find.byType(ShopServiceBookingEditor), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unconfirmed close returns only a review target', (tester) async {
    ServiceBookingEditorExit? exit;
    ServiceBooking? attempted;
    await openEditor(
      tester,
      onExit: (result) => exit = result,
      save: (booking) async {
        attempted = booking;
        throw StateError('unconfirmed');
      },
    );
    await choose(tester, const ValueKey('service-booking-service'), 'Massage');
    await choose(
      tester,
      const ValueKey('service-booking-staff-massage'),
      'Staff A',
    );
    await press(tester, 'Save booking');
    expect(find.textContaining('Save not confirmed'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ShopServiceBookingEditor), findsOneWidget);
    await press(tester, 'Close and review');
    expect(exit, isNotNull);
    expect(exit!.confirmed, isFalse);
    expect(identical(exit!.booking, attempted), isTrue);
    expect(find.byType(ShopServiceBookingEditor), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('conflicting resource cannot be submitted', (tester) async {
    final existing = bookService(
      id: 'existing',
      service: massage,
      staff: a,
      room: room,
      startsAtUtc: DateTime.utc(2026, 12, 19, 2, 30),
      existing: const [],
    );
    var saves = 0;
    await openEditor(
      tester,
      bookings: [existing],
      save: (_) async {
        saves++;
      },
    );
    await choose(tester, const ValueKey('service-booking-service'), 'Massage');
    await choose(
      tester,
      const ValueKey('service-booking-staff-massage'),
      'Staff A',
    );
    await press(tester, 'Save booking');
    expect(saves, 0);
    expect(find.textContaining('may be unavailable'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a rejected slot remains editable and can be saved at another time',
    (tester) async {
      final db = ShopDatabase(NativeDatabase.memory());
      final store = ShopServiceBookingStore(db);
      try {
        await store.create(
          bookService(
            id: 'existing',
            service: massage,
            staff: a,
            room: null,
            startsAtUtc: DateTime.utc(2026, 12, 19, 2, 30),
            existing: const [],
          ),
        );
        await openEditor(
          tester,
          save: (booking) async {
            await store.create(booking);
          },
        );
        await choose(
          tester,
          const ValueKey('service-booking-service'),
          'Massage',
        );
        await choose(
          tester,
          const ValueKey('service-booking-staff-massage'),
          'Staff A',
        );
        await press(tester, 'Save booking');
        expect(
          find.textContaining('That time is no longer available'),
          findsOneWidget,
        );
        expect(find.text('Retry same booking'), findsNothing);
        await press(tester, '09:00');
        await tester.tap(find.byIcon(Icons.keyboard_outlined));
        await tester.pumpAndSettle();
        final hour = find
            .descendant(
              of: find.byType(TimePickerDialog),
              matching: find.byType(TextField),
            )
            .first;
        await tester.enterText(hour, '10');
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK').last);
        await tester.pumpAndSettle();
        await press(tester, 'Save booking');
        expect(find.byType(ShopServiceBookingEditor), findsNothing);
        final saved = (await store.read('booking-1'))!;
        expect(saved.startsAtUtc, DateTime.utc(2026, 12, 19, 3, 30));
        expect(saved.staffId, a.id);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await db.close();
      }
    },
  );

  testWidgets('Myanmar entry and labels remain usable on a narrow screen', (
    tester,
  ) async {
    await openEditor(tester, myanmar: true, save: (_) async {});
    expect(
      find.descendant(
        of: find.byType(ShopServiceBookingEditor),
        matching: find.text('ရန်ကုန်အချိန်'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(ShopServiceBookingEditor),
        matching: find.text('၂၀၂၆-၁၂-၁၉'),
      ),
      findsOneWidget,
    );
    await press(tester, 'ပယ်ဖျက်ရန်');
    expect(find.byType(ShopServiceBookingEditor), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
