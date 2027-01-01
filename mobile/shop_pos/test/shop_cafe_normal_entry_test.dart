// Private QA only. Exercises the ordinary Shop shell with fictional data.
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supermega_shop/main.dart';
import 'package:supermega_shop/shop_cafe_order_store.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_runtime_scope.dart';

void main() {
  for (final size in [const Size(1200, 800), const Size(820, 480)]) {
    testWidgets('normal shell basic café sale at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = ShopDatabase(NativeDatabase.memory());
      final store = ShopCafeOrderStore(db);
      Future<void> tapKey(String key) async {
        final target = find.byKey(ValueKey(key));
        expect(target, findsOneWidget, reason: key);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      try {
        await db.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 3,
        );
        await tester.pumpWidget(
          ShopApp(
            database: db,
            authClient: null,
            apiBaseUrl: 'https://example.invalid',
            initialMyanmar: false,
            testOnlyAllowMissingRuntimeScope: true,
            scopedPreferences: ShopScopedPreferences(
              prefs,
              ShopPreferenceKeys.production,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sell'));
        await tester.pumpAndSettle();
        if (find
            .byKey(const ValueKey('shop-cafe-orders'))
            .evaluate()
            .isNotEmpty) {
          await tapKey('shop-cafe-orders');
        } else {
          await tapKey('shop-product-actions');
          await tester.tap(find.text('Cafe orders'));
          await tester.pumpAndSettle();
        }
        await tapKey('cafe-new-order');
        await tapKey('cafe-product:tea');
        expect(
          find.byKey(const ValueKey('cafe-kitchen-entitlement-unavailable')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const ValueKey('cafe-table-label')),
          'T-04',
        );
        await tapKey('cafe-modifier:no-sugar@1');
        await tapKey('cafe-add-line-confirm');
        final order = (await store.readActive()).single;
        expect(order.ticket.lines.single.modifiers.single.id, 'no-sugar');
        expect(order.kitchenDispatchLines, isEmpty);
        expect(
          order.localPreparationStatusByLine[order.ticket.lines.single.id],
          'pending_local',
        );
        expect(
          find.byKey(
            ValueKey(
              'cafe-local-preparation-advance:'
              '${order.ticket.lines.single.id}',
            ),
          ),
          findsOneWidget,
        );
        await tapKey('cafe-complete:${order.ticket.id}');
        await tester.enterText(
          find.byKey(const ValueKey('cafe-cash-given')),
          '3000',
        );
        await tapKey('cafe-complete-cash-confirm');
        final receipt = (await db.readRecentSales()).single;
        expect(receipt.totalMmk, 2500);
        await tapKey('cafe-completion-view-receipt');
        expect(
          find.byKey(const ValueKey('cafe-saved-receipt')),
          findsOneWidget,
        );
        expect(find.text(receipt.id), findsOneWidget);
        await tapKey('cafe-saved-receipt-done');
        final preparationKey =
            'cafe-local-preparation-advance:${order.ticket.lines.single.id}';
        await tapKey(preparationKey);
        expect(
          (await store.read(order.ticket.id))!
              .localPreparationStatusByLine[order.ticket.lines.single.id],
          'preparing_local',
        );
        await tapKey(preparationKey);
        expect(
          (await store.read(order.ticket.id))!
              .localPreparationStatusByLine[order.ticket.lines.single.id],
          'ready_local',
        );
        await tapKey(preparationKey);
        expect(
          (await store.read(order.ticket.id))!
              .localPreparationStatusByLine[order.ticket.lines.single.id],
          'served_local',
        );
        expect(await store.readPreparationQueue(), isEmpty);
        expect((await db.readActiveProducts()).single.onHand, 2);
        expect(await db.countSales(), 1);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await db.close();
      }
    });
  }
}
