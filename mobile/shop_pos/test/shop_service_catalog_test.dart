import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';
import 'package:supermega_shop/shop_service_booking_store.dart';
import 'package:supermega_shop/shop_service_catalog.dart';
import 'package:supermega_shop/shop_service_catalog_screen.dart';

void main() {
  const catalog = ShopServiceCatalog(
    services: [
      ServiceOffering(
        id: 's',
        name: 'Haircut',
        durationMinutes: 30,
        priceMmk: 5000,
      ),
    ],
    staff: [
      ServiceStaff(id: 'w', name: 'Aye', serviceIds: {'s'}),
    ],
    rooms: [ServiceRoom(id: 'r', name: 'Room 1')],
  );

  test(
    'catalog round trip retains eligibility and rejects unknown assignments',
    () {
      final decoded = decodeShopServiceCatalog(
        encodeShopServiceCatalog(catalog),
      );
      expect(decoded.services.single.priceMmk, 5000);
      expect(decoded.staff.single.serviceIds, {'s'});
      expect(decoded.rooms.single.id, 'r');
      expect(
        () => encodeShopServiceCatalog(
          const ShopServiceCatalog(
            staff: [
              ServiceStaff(id: 'w', name: 'Aye', serviceIds: {'missing'}),
            ],
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => encodeShopServiceCatalog(
          const ShopServiceCatalog(
            services: [
              ServiceOffering(
                id: 's',
                name: 'A',
                durationMinutes: 30,
                priceMmk: 1,
              ),
              ServiceOffering(
                id: 's',
                name: 'B',
                durationMinutes: 30,
                priceMmk: 2,
              ),
            ],
          ),
        ),
        throwsFormatException,
      );
    },
  );

  test('catalog persists and rejects stale owner edits', () async {
    final db = ShopDatabase(NativeDatabase.memory());
    try {
      final store = ShopServiceBookingStore(db);
      expect((await store.readCatalog()).revision, 0);
      expect(
        (await store.saveCatalog(catalog, expectedRevision: 0)).revision,
        1,
      );
      await expectLater(
        store.saveCatalog(catalog, expectedRevision: 0),
        throwsStateError,
      );
      final loaded = await store.readCatalog();
      expect(loaded.catalog.staff.single.serviceIds, {'s'});
      expect(loaded.revision, 1);
      final booking = bookService(
        id: 'booking',
        service: catalog.services.single,
        staff: catalog.staff.single,
        room: catalog.rooms.single,
        startsAtUtc: DateTime.utc(2026, 12, 19, 3),
        existing: const [],
      );
      await expectLater(
        store.create(booking, catalogRevision: 2),
        throwsStateError,
      );
      expect((await store.create(booking, catalogRevision: 1)).id, 'booking');
      expect(
        (await store.saveCatalog(loaded.catalog, expectedRevision: 1)).revision,
        2,
      );
    } finally {
      await db.close();
    }
  });

  for (final myanmar in [false, true]) {
    testWidgets(
      'stale booking reloads the schedule catalog after returning MY=$myanmar',
      (tester) async {
        final db = ShopDatabase(NativeDatabase.memory());
        final store = ShopServiceBookingStore(db);
        try {
          await store.saveCatalog(catalog, expectedRevision: 0);
          await tester.pumpWidget(
            MaterialApp(
              home: ShopServiceCatalogScreen(store: store, myanmar: myanmar),
            ),
          );
          await tester.pumpAndSettle();

          Future<void> tapText(String text) async {
            await tester.ensureVisible(find.text(text));
            await tester.tap(find.text(text));
            await tester.pumpAndSettle();
          }

          Future<void> choose(Key key, String label) async {
            await tester.ensureVisible(find.byKey(key));
            await tester.tap(find.byKey(key));
            await tester.pumpAndSettle();
            await tester.tap(find.text(label).last);
            await tester.pumpAndSettle();
          }

          final schedule = myanmar
              ? 'ချိန်းဆိုမှုဇယား ဖွင့်ရန်'
              : 'Open schedule';
          final booking = myanmar ? 'ချိန်းဆိုမှုအသစ်' : 'New booking';
          final save = myanmar ? 'ချိန်းဆိုမှု သိမ်းရန်' : 'Save booking';
          await tapText(schedule);
          await tapText(booking);
          await choose(const ValueKey('service-booking-service'), 'Haircut');
          await choose(const ValueKey('service-booking-staff-s'), 'Aye');

          const updated = ShopServiceCatalog(
            services: [
              ServiceOffering(
                id: 's',
                name: 'Updated haircut',
                durationMinutes: 30,
                priceMmk: 6000,
              ),
            ],
            staff: [
              ServiceStaff(id: 'w', name: 'Aye', serviceIds: {'s'}),
            ],
            rooms: [ServiceRoom(id: 'r', name: 'Room 1')],
          );
          await store.saveCatalog(updated, expectedRevision: 1);
          await tapText(save);
          expect(
            find.text(
              myanmar
                  ? 'ဝန်ဆောင်မှု ဆက်တင်များ ပြောင်းသွားပါပြီ။ ဤဝင်းဒိုးကို ပိတ်၍ ယခင်စာမျက်နှာသို့ ပြန်ပြီး ချိန်းဆိုမှုဇယားကို ပြန်ဖွင့်ပါ။'
                  : 'Service settings changed. Close this dialog, return to the previous screen, then reopen the schedule.',
            ),
            findsOneWidget,
          );
          expect(
            tester
                .widget<FilledButton>(find.widgetWithText(FilledButton, save))
                .onPressed,
            isNull,
          );
          await tapText(myanmar ? 'ပိတ်ရန်' : 'Close');
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          await tapText(schedule);
          await tapText(booking);
          await choose(
            const ValueKey('service-booking-service'),
            'Updated haircut',
          );
          await choose(const ValueKey('service-booking-staff-s'), 'Aye');
          await tapText(save);
          final today = DateTime.now().toUtc().add(
            const Duration(hours: 6, minutes: 30),
          );
          final saved = await store.forDay(today);
          expect(saved, hasLength(1));
          expect(saved.single.serviceName, 'Updated haircut');
          expect(saved.single.priceMmk, 6000);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await db.close();
        }
      },
    );
  }

  for (final myanmar in [false, true]) {
    testWidgets(
      'schedule stays closed without an active eligible worker MY=$myanmar',
      (tester) async {
        final db = ShopDatabase(NativeDatabase.memory());
        final store = ShopServiceBookingStore(db);
        try {
          const mismatchedCatalog = ShopServiceCatalog(
            services: [
              ServiceOffering(
                id: 'active-service',
                name: 'Haircut',
                durationMinutes: 30,
                priceMmk: 5000,
              ),
              ServiceOffering(
                id: 'inactive-service',
                name: 'Coloring',
                durationMinutes: 60,
                priceMmk: 12000,
                active: false,
              ),
            ],
            staff: [
              ServiceStaff(
                id: 'w',
                name: 'Aye',
                serviceIds: {'inactive-service'},
              ),
            ],
          );
          await store.saveCatalog(mismatchedCatalog, expectedRevision: 0);
          await tester.pumpWidget(
            MaterialApp(
              home: ShopServiceCatalogScreen(store: store, myanmar: myanmar),
            ),
          );
          await tester.pumpAndSettle();

          final scheduleLabel = myanmar
              ? 'ချိန်းဆိုမှုဇယား ဖွင့်ရန်'
              : 'Open schedule';
          final scheduleButton = find.ancestor(
            of: find.text(scheduleLabel),
            matching: find.byType(FilledButton),
          );
          expect(scheduleButton, findsOneWidget);
          expect(tester.widget<FilledButton>(scheduleButton).onPressed, isNull);
          expect(
            find.text(
              myanmar
                  ? 'အချိန်ဇယား ဖွင့်ရန် ဖွင့်ထားသော ဝန်ဆောင်မှုတစ်ခုကို တက်ကြွသော ဝန်ထမ်းတစ်ဦးနှင့် ချိတ်ဆက်ပါ။'
                  : 'Activate a service and assign an active staff member to it before opening the schedule.',
            ),
            findsOneWidget,
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await db.close();
        }
      },
    );

    testWidgets(
      'owner configures staff eligibility and opens schedule MY=$myanmar',
      (tester) async {
        final db = ShopDatabase(NativeDatabase.memory());
        final store = ShopServiceBookingStore(db);
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: ShopServiceCatalogScreen(store: store, myanmar: myanmar),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.text(myanmar ? 'ဝန်ဆောင်မှုထည့်ရန်' : 'Add service'),
          );
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextField).at(0), 'Haircut');
          await tester.enterText(
            find.byType(TextField).at(1),
            myanmar ? '၄၅' : '45',
          );
          await tester.enterText(
            find.byType(TextField).at(2),
            myanmar ? '၅၀၀၀' : '5000',
          );
          await tester.tap(find.text(myanmar ? 'သိမ်းရန်' : 'Save'));
          await tester.pumpAndSettle();
          await tester.tap(find.text(myanmar ? 'ဝန်ထမ်းထည့်ရန်' : 'Add staff'));
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextField).first, 'Aye');
          await tester.tap(find.text('Haircut').last);
          await tester.tap(find.text(myanmar ? 'သိမ်းရန်' : 'Save'));
          await tester.pumpAndSettle();
          final saved = await store.readCatalog();
          expect(saved.catalog.services.single.priceMmk, 5000);
          expect(saved.catalog.services.single.durationMinutes, 45);
          expect(saved.catalog.staff.single.serviceIds, {
            saved.catalog.services.single.id,
          });
          final scheduleButton = find.ancestor(
            of: find.text(
              myanmar ? 'ချိန်းဆိုမှုဇယား ဖွင့်ရန်' : 'Open schedule',
            ),
            matching: find.byType(FilledButton),
          );
          expect(
            tester.widget<FilledButton>(scheduleButton).onPressed,
            isNotNull,
          );
          expect(
            find.text(
              myanmar
                  ? 'အချိန်ဇယား ဖွင့်ရန် ဖွင့်ထားသော ဝန်ဆောင်မှုတစ်ခုကို တက်ကြွသော ဝန်ထမ်းတစ်ဦးနှင့် ချိတ်ဆက်ပါ။'
                  : 'Activate a service and assign an active staff member to it before opening the schedule.',
            ),
            findsNothing,
          );
          await tester.tap(
            find.text(myanmar ? 'ချိန်းဆိုမှုဇယား ဖွင့်ရန်' : 'Open schedule'),
          );
          await tester.pumpAndSettle();
          expect(
            find.text(myanmar ? 'ချိန်းဆိုမှုအသစ်' : 'New booking'),
            findsOneWidget,
          );
          await tester.tap(
            find.text(myanmar ? 'ချိန်းဆိုမှုအသစ်' : 'New booking'),
          );
          await tester.pumpAndSettle();
          Future<void> choose(Key key, String label) async {
            await tester.ensureVisible(find.byKey(key));
            await tester.tap(find.byKey(key));
            await tester.pumpAndSettle();
            await tester.tap(find.text(label).last);
            await tester.pumpAndSettle();
          }

          final serviceId = saved.catalog.services.single.id;
          await choose(const ValueKey('service-booking-service'), 'Haircut');
          await choose(ValueKey('service-booking-staff-$serviceId'), 'Aye');
          final saveLabel = myanmar ? 'ချိန်းဆိုမှု သိမ်းရန်' : 'Save booking';
          await tester.ensureVisible(find.text(saveLabel));
          await tester.tap(find.text(saveLabel));
          await tester.pumpAndSettle();
          expect(find.text('Haircut'), findsOneWidget);
          final checkIn = myanmar ? 'ရောက်ရှိကြောင်း မှတ်ရန်' : 'Check in';
          await tester.tap(find.text(checkIn));
          await tester.pumpAndSettle();
          final now = DateTime.now().toUtc().add(
            const Duration(hours: 6, minutes: 30),
          );
          final bookings = await store.forDay(now);
          expect(bookings.single.status, ServiceBookingStatus.checkedIn);
          expect(bookings.single.serviceId, serviceId);
          expect(bookings.single.staffId, saved.catalog.staff.single.id);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await db.close();
        }
      },
    );
  }
}
