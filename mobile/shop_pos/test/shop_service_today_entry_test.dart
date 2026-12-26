import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';
import 'package:supermega_shop/shop_service_booking_store.dart';
import 'package:supermega_shop/shop_service_catalog.dart';
import 'package:supermega_shop/shop_today_screen.dart';

Future<void> _unused(BuildContext context) async {}

void main() {
  for (final myanmar in [false, true]) {
    testWidgets('configured Service schedule opens from Today MY=$myanmar', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = ShopDatabase(NativeDatabase.memory());
      final store = ShopServiceBookingStore(db);
      try {
        await store.saveCatalog(
          const ShopServiceCatalog(
            services: [
              ServiceOffering(
                id: 'haircut',
                name: 'Haircut',
                durationMinutes: 45,
                priceMmk: 5000,
              ),
            ],
            staff: [
              ServiceStaff(id: 'aye', name: 'Aye', serviceIds: {'haircut'}),
            ],
          ),
          expectedRevision: 0,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: ShopTodayScreen(
              database: db,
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
        final shortcut = find.byKey(
          const ValueKey('shop-today-service-schedule'),
        );
        expect(shortcut, findsOneWidget);
        await tester.ensureVisible(shortcut);
        await tester.tap(shortcut);
        await tester.pumpAndSettle();
        expect(
          find.text(myanmar ? 'ချိန်းဆိုမှုအသစ်' : 'New booking'),
          findsOneWidget,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(shortcut, findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await db.close();
      }
    });
  }

  testWidgets('unconfigured retail Today does not show Service schedule', (
    tester,
  ) async {
    final db = ShopDatabase(NativeDatabase.memory());
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: ShopTodayScreen(
            database: db,
            myanmar: false,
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
      expect(
        find.byKey(const ValueKey('shop-today-service-schedule')),
        findsNothing,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await db.close();
    }
  });
}
