import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_cafe_kitchen_entitlement.dart';
import 'package:supermega_shop/shop_cafe_order_screen.dart';
import 'package:supermega_shop/shop_cafe_order_store.dart';
import 'package:supermega_shop/shop_database.dart';

class _SyntheticKitchen implements ShopCafeKitchenEntitlement {
  const _SyntheticKitchen();
  @override
  bool get allowsKitchenDispatch => true;
  @override
  void requireKitchenDispatch({
    required String orderId,
    required String commandId,
  }) {}
}

void main() {
  testWidgets('no-sugar bar order moves while preparing and settles once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(820, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = ShopDatabase(NativeDatabase.memory());
    const kitchen = _SyntheticKitchen();
    final store = ShopCafeOrderStore(db, kitchenEntitlement: kitchen);
    Future<void> tap(String key) async {
      final target = find.byKey(ValueKey(key));
      expect(target, findsOneWidget);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> open() async {
      await tester.pumpWidget(
        MaterialApp(
          home: ShopCafeOrderScreen(
            database: db,
            myanmar: false,
            kitchenEntitlement: kitchen,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    try {
      await db.addProduct(
        id: 'tea',
        name: 'Tea',
        priceMmk: 2500,
        openingStock: 3,
      );
      await open();
      await tap('cafe-new-order');
      await tap('cafe-product:tea');
      await tester.enterText(
        find.byKey(const ValueKey('cafe-table-label')),
        'T-04',
      );
      await tester.tap(find.byKey(const ValueKey('cafe-preparation-station')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bar').last);
      await tester.pumpAndSettle();
      await tap('cafe-modifier:no-sugar@1');
      await tap('cafe-add-line-confirm');
      final original = (await store.readActive()).single;
      final orderId = original.ticket.id;
      final lineId = original.ticket.lines.single.id;
      final dispatchId = original.kitchenDispatchLines.single.ticketId;
      final movements = await db.countStockMovements();

      await tap('cafe-kitchen-advance:$lineId');
      expect(find.textContaining('Preparing locally'), findsOneWidget);
      await tap('cafe-move:$orderId');
      await tester.enterText(
        find.byKey(const ValueKey('cafe-move-table')),
        'T-09',
      );
      await tester.pumpAndSettle();
      await tap('cafe-move-confirm');
      final moved = (await store.read(orderId))!;
      expect(moved.ticket.serviceContext?.tableLabel, 'T-09');
      expect(moved.ticket.lines.single.id, lineId);
      expect(moved.ticket.lines.single.modifiers.single.id, 'no-sugar');
      expect(moved.kitchenDispatchLines.single.ticketId, dispatchId);
      expect(moved.kitchenStatusByLine[lineId], 'preparing_local');
      expect(await db.countSales(), 0);

      await tap('cafe-kitchen-advance:$lineId');
      expect(find.textContaining('Ready locally'), findsOneWidget);
      await tap('cafe-kitchen-advance:$lineId');
      expect(find.textContaining('Served locally'), findsOneWidget);
      await tap('cafe-complete:$orderId');
      await tester.enterText(
        find.byKey(const ValueKey('cafe-cash-given')),
        '3000',
      );
      await tap('cafe-complete-cash-confirm');
      final receipt = (await db.readRecentSales()).single;
      expect(receipt.totalMmk, 2500);
      await tap('cafe-completion-view-receipt');
      expect(find.byKey(const ValueKey('cafe-saved-receipt')), findsOneWidget);
      expect(find.text(receipt.id), findsOneWidget);
      expect(find.text('Tea — No sugar × 1'), findsOneWidget);
      final saved = (await store.readSavedReceiptPresentation(
        receipt.id,
        myanmar: false,
      ))!;
      expect(saved.verifiedCafeBinding, isTrue);
      expect(saved.lines.single.productName, 'Tea — No sugar');
      expect(await db.countStockMovements(), movements + 1);
      expect((await db.readActiveProducts()).single.onHand, 2);

      await tester.pumpWidget(const SizedBox.shrink());
      await open();
      expect((await store.read(orderId))!.completedSaleId, receipt.id);
      expect(
        (await store.readSavedReceiptPresentation(
          receipt.id,
          myanmar: false,
        ))!.receipt.id,
        receipt.id,
      );
      expect(await db.countSales(), 1);
      expect(await db.countStockMovements(), movements + 1);
      expect((await db.readActiveProducts()).single.onHand, 2);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await db.close();
    }
  });
}
