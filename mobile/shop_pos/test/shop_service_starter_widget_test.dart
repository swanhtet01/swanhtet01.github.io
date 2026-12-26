import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_service_booking_store.dart';
import 'package:supermega_shop/shop_service_catalog_screen.dart';

void main() {
  for (final myanmar in [false, true]) {
    testWidgets(
      'starter confirms prices and preserves saved setup MY=$myanmar',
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
          final start = find.text(
            myanmar ? 'နမူနာဖြင့် စတင်ရန်' : 'Start from a preset',
          );
          final save = find.text(
            myanmar ? 'ဝန်ဆောင်မှုများ သိမ်းရန်' : 'Save services',
          );
          await tester.tap(start);
          await tester.pumpAndSettle();
          await tester.tap(save);
          await tester.pumpAndSettle();
          expect((await store.readCatalog()).revision, 0);
          for (var i = 0; i < 3; i++) {
            final field = find.byType(TextFormField).at(i);
            await tester.ensureVisible(field);
            await tester.enterText(field, myanmar ? '၂၅၀၀' : '2500');
          }
          await tester.ensureVisible(save);
          await tester.tap(save);
          await tester.pumpAndSettle();
          final saved = await store.readCatalog();
          expect(saved.revision, 1);
          expect(saved.catalog.services.map((s) => s.priceMmk), [
            2500,
            2500,
            2500,
          ]);
          expect(saved.catalog.staff, isEmpty);
          expect(start, findsNothing);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await db.close();
        }
      },
    );
  }

  for (final myanmar in [false, true]) {
    testWidgets(
      'starter saves explicit staff eligibility and room MY=$myanmar',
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
            find.text(myanmar ? 'နမူနာဖြင့် စတင်ရန်' : 'Start from a preset'),
          );
          await tester.pumpAndSettle();
          for (var i = 0; i < 3; i++) {
            final field = find.byType(TextFormField).at(i);
            await tester.ensureVisible(field);
            await tester.enterText(field, '2500');
          }
          final staff = find.byKey(const ValueKey('starter-staff-name'));
          await tester.ensureVisible(staff);
          await tester.enterText(staff, 'Aye');
          await tester.pumpAndSettle();
          expect(find.byType(CheckboxListTile), findsNWidgets(3));
          final second = find.byType(CheckboxListTile).at(1);
          await tester.ensureVisible(second);
          await tester.tap(second);
          final room = find.byKey(const ValueKey('starter-room-name'));
          await tester.ensureVisible(room);
          await tester.enterText(room, 'Room 1');
          final save = find.text(
            myanmar ? 'ဝန်ဆောင်မှုများ သိမ်းရန်' : 'Save services',
          );
          await tester.ensureVisible(save);
          await tester.tap(save);
          await tester.pumpAndSettle();
          final catalog = (await store.readCatalog()).catalog;
          expect(catalog.staff.single.name, 'Aye');
          expect(catalog.staff.single.serviceIds, {
            catalog.services[0].id,
            catalog.services[2].id,
          });
          expect(catalog.rooms.single.name, 'Room 1');
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await db.close();
        }
      },
    );
  }
}
