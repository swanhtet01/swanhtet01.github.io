import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';
import 'package:supermega_shop/shop_service_booking_store.dart';
import 'package:supermega_shop/shop_service_workspace.dart';

void main() {
  for (final myanmar in [false, true]) {
    testWidgets('new booking opens its selected Yangon day MY=$myanmar', (
      tester,
    ) async {
      const service = ServiceOffering(
        id: 'massage',
        name: 'Massage',
        durationMinutes: 30,
        priceMmk: 2500,
      );
      const staff = ServiceStaff(
        id: 'a',
        name: 'Staff A',
        serviceIds: {'massage'},
      );
      final db = ShopDatabase(NativeDatabase.memory());
      final store = ShopServiceBookingStore(db);
      addTearDown(db.close);
      await tester.runAsync(() => store.forDay(DateTime.utc(2026, 12, 19)));
      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(
        MaterialApp(
          home: ShopServiceWorkspace(
            store: store,
            services: const [service],
            staff: const [staff],
            rooms: const [],
            myanmar: myanmar,
            nowUtc: DateTime.utc(2026, 12, 19, 2, 30),
          ),
        ),
      );
      await settle();
      await tester.tap(find.text(myanmar ? 'ချိန်းဆိုမှုအသစ်' : 'New booking'));
      await tester.pumpAndSettle();
      Future<void> choose(Key key, String label) async {
        await tester.ensureVisible(find.byKey(key));
        await tester.tap(find.byKey(key));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      await choose(const ValueKey('service-booking-service'), 'Massage');
      await choose(const ValueKey('service-booking-staff-massage'), 'Staff A');
      final dateButton = find.byIcon(Icons.calendar_today_outlined);
      await tester.ensureVisible(dateButton);
      await tester.tap(dateButton);
      await tester.pumpAndSettle();
      final dates = MaterialLocalizations.of(
        tester.element(find.byType(DatePickerDialog)),
      );
      await tester.tap(find.text(dates.formatDecimal(20)).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(dates.okButtonLabel).last);
      await tester.pumpAndSettle();
      final save = find.text(
        myanmar ? 'ချိန်းဆိုမှု သိမ်းရန်' : 'Save booking',
      );
      await tester.ensureVisible(save);
      await tester.tap(save);
      await settle();
      expect(find.text('Massage'), findsOneWidget);
      final saved = await tester.runAsync(
        () => store.forDay(DateTime.utc(2026, 12, 20)),
      );
      expect(saved!.single.staffId, 'a');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('new booking is persisted before check-in from the workspace', (
    tester,
  ) async {
    const service = ServiceOffering(
      id: 'massage',
      name: 'Massage',
      durationMinutes: 30,
      priceMmk: 2500,
    );
    const staff = ServiceStaff(
      id: 'a',
      name: 'Staff A',
      serviceIds: {'massage'},
    );
    final db = ShopDatabase(NativeDatabase.memory());
    final store = ShopServiceBookingStore(db);
    addTearDown(db.close);
    await tester.runAsync(() => store.forDay(DateTime.utc(2026, 12, 19)));
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: ShopServiceWorkspace(
          store: store,
          services: const [service],
          staff: const [staff],
          rooms: const [],
          myanmar: false,
          nowUtc: DateTime.utc(2026, 12, 19, 2, 30),
          onCharge: (_) async {},
          onViewSale: (_) async {},
        ),
      ),
    );
    await settle();
    await tester.tap(find.text('New booking'));
    await tester.pumpAndSettle();
    Future<void> choose(Key key, String label) async {
      await tester.ensureVisible(find.byKey(key));
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await choose(const ValueKey('service-booking-service'), 'Massage');
    await choose(const ValueKey('service-booking-staff-massage'), 'Staff A');
    await tester.ensureVisible(find.text('Save booking'));
    await tester.tap(find.text('Save booking'));
    await settle();
    expect(find.text('Massage'), findsOneWidget);
    await tester.tap(find.text('Check in'));
    await settle();
    expect(find.text('Checked in'), findsOneWidget);
    final saved = await tester.runAsync(
      () => store.forDay(DateTime.utc(2026, 12, 19)),
    );
    expect(saved!.single.status, ServiceBookingStatus.checkedIn);
    expect(saved.single.staffId, 'a');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'agenda reads persisted bookings and charges the exact checked-in ID',
    (tester) async {
      const service = ServiceOffering(
        id: 'massage',
        name: 'Massage',
        durationMinutes: 30,
        priceMmk: 2500,
      );
      const staff = ServiceStaff(
        id: 'a',
        name: 'Staff A',
        serviceIds: {'massage'},
      );
      final start = DateTime.utc(2026, 12, 19, 2, 30);
      final db = ShopDatabase(NativeDatabase.memory());
      final store = ShopServiceBookingStore(db);
      addTearDown(db.close);
      await tester.runAsync(() async {
        for (final id in ['first', 'second']) {
          final booking = bookService(
            id: id,
            service: service,
            staff: staff,
            room: null,
            startsAtUtc: id == 'first'
                ? start
                : start.add(const Duration(minutes: 30)),
            existing: const [],
          );
          await store.create(booking);
          await store.checkIn(id);
        }
      });
      final charged = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ShopServiceWorkspace(
            store: store,
            services: const [service],
            staff: const [staff],
            rooms: const [],
            myanmar: false,
            nowUtc: start,
            onCharge: (booking) async => charged.add(booking.id),
            onViewSale: (_) async {},
          ),
        ),
      );
      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();
      }

      await settle();
      expect(find.text('Booking: first'), findsOneWidget);
      expect(find.text('Booking: second'), findsOneWidget);
      await tester.tap(find.text('Charge').last);
      await settle();
      expect(charged, ['second']);
      await tester.tap(find.byTooltip('Next day'));
      await settle();
      expect(find.text('No bookings for this day'), findsOneWidget);
      await tester.tap(find.byTooltip('Previous day'));
      await settle();
      expect(find.text('Booking: second'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'operator cash flow saves and reopens only the selected lookalike booking',
    (tester) async {
      const service = ServiceOffering(
        id: 'massage',
        name: 'Massage',
        durationMinutes: 30,
        priceMmk: 2500,
      );
      const staff = ServiceStaff(
        id: 'a',
        name: 'Staff A',
        serviceIds: {'massage'},
      );
      final start = DateTime.utc(2026, 12, 19, 2, 30);
      final db = ShopDatabase(NativeDatabase.memory());
      final store = ShopServiceBookingStore(db);
      addTearDown(db.close);
      await tester.runAsync(() async {
        for (final id in ['first', 'second']) {
          await store.create(
            bookService(
              id: id,
              label: 'Same customer',
              service: service,
              staff: staff,
              room: null,
              startsAtUtc: id == 'first'
                  ? start
                  : start.add(const Duration(hours: 1)),
              existing: const [],
            ),
          );
          await store.checkIn(id);
        }
      });

      await tester.pumpWidget(
        MaterialApp(
          home: ShopServiceWorkspace(
            store: store,
            services: const [service],
            staff: const [staff],
            rooms: const [],
            myanmar: false,
            nowUtc: start,
          ),
        ),
      );
      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();
      }

      await settle();
      expect(find.text('Booking: first'), findsOneWidget);
      expect(find.text('Booking: second'), findsOneWidget);
      Finder secondCard() => find
          .ancestor(
            of: find.text('Booking: second'),
            matching: find.byType(Card),
          )
          .first;
      await tester.ensureVisible(find.text('Booking: second'));
      final charge = find.descendant(
        of: secondCard(),
        matching: find.text('Charge'),
      );
      await tester.ensureVisible(charge);
      await tester.tap(charge);
      await settle();
      expect(find.text('Receive cash'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).last, '3000');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm cash received'));
      await settle();

      final second = await tester.runAsync(() => store.read('second'));
      final first = await tester.runAsync(() => store.read('first'));
      expect(second!.status, ServiceBookingStatus.completed);
      expect(second.saleId, isNotNull);
      expect(first!.status, ServiceBookingStatus.checkedIn);
      expect(first.saleId, isNull);
      final saved = await tester.runAsync(
        () => db.readSavedSaleReceipt(second.saleId!),
      );
      expect(saved!.id, second.saleId);
      expect(saved.serviceBooking?.id, 'second');
      expect(saved.totalMmk, 2500);
      expect(saved.cashTenderedMmk, 3000);
      expect(saved.cashChangeMmk, 500);
      expect(await tester.runAsync(db.countSales), 1);

      Finder receiptDialog() => find.ancestor(
        of: find.text('Saved receipt'),
        matching: find.byType(AlertDialog),
      );
      expect(
        find.descendant(
          of: receiptDialog(),
          matching: find.text('Booking: second'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: receiptDialog(),
          matching: find.text('Receipt ID: ${second.saleId}'),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: receiptDialog(), matching: find.text('Close')),
      );
      await settle();
      final viewSale = find.descendant(
        of: secondCard(),
        matching: find.text('View sale'),
      );
      await tester.ensureVisible(viewSale);
      await tester.tap(viewSale);
      await settle();
      expect(
        find.descendant(
          of: receiptDialog(),
          matching: find.text('Receipt ID: ${second.saleId}'),
        ),
        findsOneWidget,
      );
      expect(await tester.runAsync(db.countSales), 1);
      expect(tester.takeException(), isNull);
    },
  );
}
