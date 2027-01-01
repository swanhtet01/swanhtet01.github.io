import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/printer_services.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';
import 'package:supermega_shop/shop_service_booking_editor.dart';
import 'package:supermega_shop/shop_service_booking_store.dart';
import 'package:supermega_shop/shop_service_workspace.dart';
import 'package:supermega_shop/shop_service_catalog.dart';
import 'package:supermega_shop/shop_today_screen.dart';

Future<void> _unused(BuildContext context) async {}

void main() {
  const service = ServiceOffering(
    id: 's',
    name: 'Massage',
    durationMinutes: 30,
    priceMmk: 2500,
  );
  const staff = ServiceStaff(id: 'a', name: 'Aye', serviceIds: {'s'});
  const room = ServiceRoom(id: 'r', name: 'Room 1');
  final yangonNow = DateTime.now().toUtc().add(
    const Duration(hours: 6, minutes: 30),
  );
  final now = DateTime.utc(yangonNow.year, yangonNow.month, yangonNow.day, 3);
  for (final myanmar in [false, true]) {
    testWidgets('charge and reopen the exact Service receipt MY=$myanmar', (
      tester,
    ) async {
      final db = ShopDatabase(NativeDatabase.memory());
      final store = ShopServiceBookingStore(db);
      try {
        await store.saveCatalog(
          const ShopServiceCatalog(
            services: [service],
            staff: [staff],
            rooms: [room],
          ),
          expectedRevision: 0,
        );
        for (var i = 0; i < 2; i++) {
          final id = 'booking-$i';
          await store.create(
            bookService(
              id: id,
              label: 'Visit ${i + 1}',
              service: service,
              staff: staff,
              room: room,
              startsAtUtc: now.add(Duration(hours: i)),
              existing: const [],
            ),
          );
          await store.checkIn(id);
        }
        await expectLater(
          store.create(
            bookService(
              id: 'booking-1',
              label: 'Different visit',
              service: service,
              staff: staff,
              room: room,
              startsAtUtc: now.add(const Duration(hours: 1)),
              existing: const [],
            ),
          ),
          throwsStateError,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: ShopTodayScreen(
              database: db,
              receiptAccess: ShopServiceReceiptAccess(
                coordinator: SavedReceiptPrintCoordinator(db),
                runtimeScope: null,
                testOnlyAllowMissingRuntimeScope: true,
              ),
              myanmar: myanmar,
              hasCounterDraft: false,
              onNewSale: _unused,
              onAddFirstProduct: _unused,
              onSales: _unused,
              onStock: _unused,
              onCashShift: _unused,
              onSettings: _unused,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final schedule = find.byKey(
          const ValueKey('shop-today-service-schedule'),
        );
        expect(schedule, findsOneWidget);
        await tester.ensureVisible(schedule);
        await tester.tap(schedule);
        await tester.pumpAndSettle();
        final charge = find.text(myanmar ? 'ငွေရှင်းရန်' : 'Charge');
        expect(charge, findsNWidgets(2));
        final chargeButton = find
            .ancestor(of: charge.last, matching: find.byType(FilledButton))
            .first;
        await tester.ensureVisible(chargeButton);
        await tester.pumpAndSettle();
        await tester.tap(chargeButton);
        await tester.pumpAndSettle();
        expect(
          find.text('${myanmar ? 'ချိန်းဆိုမှု' : 'Booking'}: booking-1'),
          findsWidgets,
        );
        await tester.enterText(
          find.byType(TextField),
          myanmar ? '၃,၀၀၀' : '3000',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(myanmar ? 'လက်ခံငွေ အတည်ပြုရန်' : 'Confirm cash received'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Visit 2'), findsWidgets);
        expect(
          find.text(myanmar ? 'သိမ်းထားသော ပြေစာ' : 'Saved receipt'),
          findsOneWidget,
        );
        final saved = (await store.read('booking-1'))!;
        expect(saved.status, ServiceBookingStatus.completed);
        expect(saved.label, 'Visit 2');
        expect(
          (await store.read('booking-0'))!.status,
          ServiceBookingStatus.checkedIn,
        );
        expect(
          (await db.readSavedSaleReceipt(saved.saleId!))!.cashChangeMmk,
          500,
        );
        await tester.tap(find.text(myanmar ? 'ပိတ်ရန်' : 'Close'));
        await tester.pumpAndSettle();
        final view = find.text(myanmar ? 'အရောင်းကြည့်ရန်' : 'View sale');
        expect(view, findsOneWidget);
        await tester.ensureVisible(view);
        await tester.tap(view);
        await tester.pumpAndSettle();
        expect(find.text('Visit 2'), findsWidgets);
        expect(
          find.text('${myanmar ? 'ပြေစာ ID' : 'Receipt ID'}: ${saved.saleId!}'),
          findsOneWidget,
        );
        final receipt = (await db.readSavedSaleReceipt(saved.saleId!))!;
        final printed = shopReceiptTextLines(receipt, myanmar: myanmar);
        expect(
          printed,
          contains("${myanmar ? 'ချိန်းဆိုမှု' : 'Booking'}: booking-1"),
        );
        expect(printed, contains("${myanmar ? 'ဝန်ထမ်း' : 'Staff'}: Aye"));
        expect(printed, contains("${myanmar ? 'အမည်' : 'Reference'}: Visit 2"));
        expect(printed, contains("${myanmar ? 'အခန်း' : 'Room'}: Room 1"));
        await tester.tap(
          find.byKey(const ValueKey('shop-service-receipt-options')),
        );
        await tester.pumpAndSettle();
        expect(
          find.bySemanticsIdentifier('shop.saved-receipt.reprint'),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (w) => w is SelectableText && w.data == saved.saleId,
          ),
          findsWidgets,
        );
        expect(
          (await db.readRecentSales(query: 'Massage')).single.id,
          saved.saleId,
        );
        expect(await db.readRecentSales(query: 'Unknown service'), isEmpty);
        expect(
          find.text("${myanmar ? 'ဝန်ထမ်း' : 'Staff'}: Aye"),
          findsOneWidget,
        );
        expect(
          find.text("${myanmar ? 'ချိန်းဆိုမှု' : 'Booking'}: booking-1"),
          findsWidgets,
        );
        expect(await db.countSales(), 1);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await db.close();
      }
    });
  }

  for (final myanmar in [false, true]) {
    testWidgets('booking label is entered and retained on retry MY=$myanmar', (
      tester,
    ) async {
      final attempts = <ServiceBooking>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showShopServiceBookingEditor(
                  context: context,
                  myanmar: myanmar,
                  day: DateTime.utc(2026, 12, 19),
                  services: const [service],
                  staff: const [staff],
                  rooms: const [room],
                  bookings: const [],
                  newBookingId: () => 'label-test',
                  onSave: (booking) async {
                    attempts.add(booking);
                    if (attempts.length == 1) throw StateError('unconfirmed');
                  },
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final label = find.byKey(const ValueKey('service-booking-label'));
      await tester.ensureVisible(label);
      await tester.enterText(label, '  Visit 2  ');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      Future<void> choose(Key key, String text) async {
        final field = find.byKey(key);
        await tester.ensureVisible(field);
        await tester.tap(field);
        await tester.pumpAndSettle();
        await tester.tap(find.text(text).last);
        await tester.pumpAndSettle();
      }

      await choose(const ValueKey('service-booking-service'), 'Massage');
      await choose(const ValueKey('service-booking-staff-s'), 'Aye');
      final save = find.text(
        myanmar ? 'ချိန်းဆိုမှု သိမ်းရန်' : 'Save booking',
      );
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final retry = find.text(
        myanmar ? 'ဤချိန်းဆိုမှု ထပ်စမ်းရန်' : 'Retry same booking',
      );
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(attempts, hasLength(2));
      expect(identical(attempts.first, attempts.last), isTrue);
      expect(attempts.first.label, 'Visit 2');
    });
  }
}
