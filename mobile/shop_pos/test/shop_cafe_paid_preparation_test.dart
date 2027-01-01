import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_cafe_kitchen_entitlement.dart';
import 'package:supermega_shop/shop_cafe_order_contract.dart';
import 'package:supermega_shop/shop_cafe_order_screen.dart';
import 'package:supermega_shop/shop_cafe_order_store.dart';
import 'package:supermega_shop/shop_database.dart';

const _noSugar = CafeModifierSnapshot(
  id: 'no-sugar',
  version: 1,
  labelEn: 'No sugar',
  labelMy: 'သကြားမထည့်',
  priceDeltaMmk: 0,
);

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

Future<void> _addTea(ShopDatabase database) => database.addProduct(
  id: 'tea',
  name: 'Tea',
  priceMmk: 2500,
  openingStock: 3,
);

CafeOrderLine _teaLine() => CafeOrderLine.fromJson({
  'id': 'tea-line',
  'productId': 'tea',
  'productName': 'Tea',
  'quantity': 1,
  'baseUnitPriceMmk': 2500,
  'remark': '',
  'modifiers': [_noSugar.toJson()],
  'preparationStation': 'bar',
});

Map<String, Object?> _receiptFacts(CafeSavedReceiptPresentation presentation) =>
    {
      'id': presentation.receipt.id,
      'operationId': presentation.receipt.operationId,
      'createdAtMillis': presentation.receipt.createdAtMillis,
      'paymentMethod': presentation.receipt.paymentMethod,
      'totalMmk': presentation.receipt.totalMmk,
      'cashTenderedMmk': presentation.receipt.cashTenderedMmk,
      'cashChangeMmk': presentation.receipt.cashChangeMmk,
      'lines': [
        for (final line in presentation.lines)
          {
            'id': line.receiptLine.id,
            'productId': line.receiptLine.productId,
            'productName': line.receiptLine.productName,
            'quantity': line.receiptLine.quantity,
            'unitPriceMmk': line.receiptLine.unitPriceMmk,
            'lineTotalMmk': line.receiptLine.lineTotalMmk,
            'presentedProductName': line.productName,
          },
      ],
    };

Future<int> _outboxCount(ShopDatabase database) async {
  final row = await database
      .customSelect('SELECT COUNT(*) AS total FROM shop_sync_outbox')
      .getSingle();
  return row.read<int>('total');
}

void main() {
  test(
    'paid order keeps one receipt and stock effect while preparation advances',
    () async {
      final database = ShopDatabase(NativeDatabase.memory());
      const kitchen = _SyntheticKitchen();
      final store = ShopCafeOrderStore(database, kitchenEntitlement: kitchen);
      try {
        await _addTea(database);
        final movementsBeforeSale = await database.countStockMovements();
        final created = await store.applyCommand(
          CafeOrderCommand(
            id: 'create-paid-preparation-order',
            ticketId: 'paid-preparation-order',
            expectedVersion: 0,
            lines: [_teaLine()],
          ),
          {_noSugar.key: _noSugar},
        );
        final orderId = created.ticket.id;
        final lineId = created.ticket.lines.single.id;
        final dispatchId = created.kitchenDispatchLines.single.ticketId;
        expect(created.kitchenStatusByLine[lineId], 'pending_local');

        final receipt = await store.completeCash(
          orderId: orderId,
          operationId: 'paid-preparation-sale',
          expectedTicketVersion: created.ticket.version,
          expectedStateRevision: created.stateRevision,
          cashTenderedMmk: 3000,
        );
        final paid = (await store.read(orderId))!;
        final savedBefore = (await store.readSavedReceiptPresentation(
          receipt.id,
          myanmar: false,
        ))!;
        final receiptBefore = _receiptFacts(savedBefore);

        expect(paid.state, 'completed');
        expect(paid.completedSaleId, receipt.id);
        expect(paid.ticket.id, orderId);
        expect(paid.ticket.lines.single.id, lineId);
        expect(paid.kitchenDispatchLines.single.ticketId, dispatchId);
        expect(savedBefore.verifiedCafeBinding, isTrue);
        expect(savedBefore.lines.single.productName, 'Tea — No sugar');
        expect(receipt.totalMmk, 2500);
        expect(receipt.cashTenderedMmk, 3000);
        expect(receipt.cashChangeMmk, 500);
        expect(await store.readActive(), isEmpty);
        expect(await database.countSales(), 1);
        expect(await database.countStockMovements(), movementsBeforeSale + 1);
        expect((await database.readActiveProducts()).single.onHand, 2);

        final preparing = await store.advanceKitchenStatus(
          orderId: orderId,
          lineId: lineId,
          operationId: 'paid-preparation-preparing',
          expectedTicketVersion: paid.ticket.version,
          expectedStatus: 'pending_local',
        );
        expect(preparing.kitchenStatusByLine[lineId], 'preparing_local');
        final outboxAfterPreparing = await _outboxCount(database);

        final preparingReplay = await store.advanceKitchenStatus(
          orderId: orderId,
          lineId: lineId,
          operationId: 'paid-preparation-preparing',
          expectedTicketVersion: paid.ticket.version,
          expectedStatus: 'pending_local',
        );
        expect(preparingReplay.kitchenStatusByLine[lineId], 'preparing_local');
        expect(await _outboxCount(database), outboxAfterPreparing);

        final ready = await store.advanceKitchenStatus(
          orderId: orderId,
          lineId: lineId,
          operationId: 'paid-preparation-ready',
          expectedTicketVersion: paid.ticket.version,
          expectedStatus: 'preparing_local',
        );
        expect(ready.kitchenStatusByLine[lineId], 'ready_local');

        final served = await store.advanceKitchenStatus(
          orderId: orderId,
          lineId: lineId,
          operationId: 'paid-preparation-served',
          expectedTicketVersion: paid.ticket.version,
          expectedStatus: 'ready_local',
        );
        expect(served.kitchenStatusByLine[lineId], 'served_local');
        expect(served.state, 'completed');
        expect(served.completedSaleId, receipt.id);
        expect(served.ticket.id, orderId);
        expect(served.ticket.lines.single.id, lineId);
        expect(served.kitchenDispatchLines.single.ticketId, dispatchId);

        final savedAfter = (await store.readSavedReceiptPresentation(
          receipt.id,
          myanmar: false,
        ))!;
        expect(_receiptFacts(savedAfter), receiptBefore);
        expect(await store.readPreparationQueue(), isEmpty);
        expect(await database.countSales(), 1);
        expect(await database.countStockMovements(), movementsBeforeSale + 1);
        expect((await database.readActiveProducts()).single.onHand, 2);
      } finally {
        await database.close();
      }
    },
  );

  testWidgets(
    'paid ticket remains reachable for preparation without sale controls',
    (tester) async {
      tester.view.physicalSize = const Size(820, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      const kitchen = _SyntheticKitchen();
      final store = ShopCafeOrderStore(database, kitchenEntitlement: kitchen);

      Future<void> tap(String key) async {
        final target = find.byKey(ValueKey(key));
        expect(target, findsOneWidget);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      try {
        await _addTea(database);
        await tester.pumpWidget(
          MaterialApp(
            home: ShopCafeOrderScreen(
              database: database,
              myanmar: false,
              kitchenEntitlement: kitchen,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tap('cafe-new-order');
        await tap('cafe-product:tea');
        await tester.tap(
          find.byKey(const ValueKey('cafe-preparation-station')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bar').last);
        await tester.pumpAndSettle();
        await tap('cafe-modifier:no-sugar@1');
        await tap('cafe-add-line-confirm');

        final original = (await store.readActive()).single;
        final orderId = original.ticket.id;
        final lineId = original.ticket.lines.single.id;
        final dispatchId = original.kitchenDispatchLines.single.ticketId;
        final movementsBeforeSale = await database.countStockMovements();

        await tap('cafe-complete:$orderId');
        await tester.enterText(
          find.byKey(const ValueKey('cafe-cash-given')),
          '3000',
        );
        await tap('cafe-complete-cash-confirm');

        final receipt = (await database.readRecentSales()).single;
        final savedBefore = (await store.readSavedReceiptPresentation(
          receipt.id,
          myanmar: false,
        ))!;
        final receiptBefore = _receiptFacts(savedBefore);
        expect(find.text(receipt.id), findsOneWidget);
        await tap('cafe-completion-view-receipt');
        expect(
          find.byKey(const ValueKey('cafe-saved-receipt')),
          findsOneWidget,
        );
        expect(find.text(receipt.id), findsOneWidget);
        expect(find.text('Tea — No sugar × 1'), findsOneWidget);
        await tap('cafe-saved-receipt-done');

        expect(find.byKey(ValueKey('cafe-order:$orderId')), findsOneWidget);
        expect(await store.readActive(), isEmpty);
        expect(find.text('Paid'), findsOneWidget);
        expect(
          find.byKey(ValueKey('cafe-kitchen-advance:$lineId')),
          findsOneWidget,
        );
        expect(find.byKey(ValueKey('cafe-complete:$orderId')), findsNothing);
        expect(find.byKey(ValueKey('cafe-hold-resume:$orderId')), findsNothing);
        expect(find.byKey(ValueKey('cafe-move:$orderId')), findsNothing);
        expect(
          find.byKey(ValueKey('cafe-cancel-order:$orderId')),
          findsNothing,
        );
        expect(find.byKey(ValueKey('cafe-add-line:$orderId')), findsNothing);
        expect(find.byKey(ValueKey('cafe-edit-line:$lineId')), findsNothing);

        final salesBeforeReceiptView = await database.countSales();
        final movementsBeforeReceiptView = await database.countStockMovements();
        await tap('cafe-paid-receipt:$orderId');
        expect(
          find.byKey(const ValueKey('cafe-saved-receipt')),
          findsOneWidget,
        );
        expect(find.text(receipt.id), findsOneWidget);
        expect(find.text('Tea — No sugar × 1'), findsOneWidget);
        await tap('cafe-saved-receipt-done');
        expect(await database.countSales(), salesBeforeReceiptView);
        expect(
          await database.countStockMovements(),
          movementsBeforeReceiptView,
        );

        await tap('cafe-kitchen-advance:$lineId');
        expect(find.textContaining('Preparing locally'), findsOneWidget);
        await tap('cafe-kitchen-advance:$lineId');
        expect(find.textContaining('Ready locally'), findsOneWidget);
        await tap('cafe-kitchen-advance:$lineId');

        expect(find.byKey(ValueKey('cafe-order:$orderId')), findsNothing);
        final served = (await store.read(orderId))!;
        expect(served.state, 'completed');
        expect(served.completedSaleId, receipt.id);
        expect(served.ticket.id, orderId);
        expect(served.ticket.lines.single.id, lineId);
        expect(served.kitchenDispatchLines.single.ticketId, dispatchId);
        expect(served.kitchenStatusByLine[lineId], 'served_local');
        expect(
          _receiptFacts(
            (await store.readSavedReceiptPresentation(
              receipt.id,
              myanmar: false,
            ))!,
          ),
          receiptBefore,
        );
        expect(await store.readPreparationQueue(), isEmpty);
        expect(await database.countSales(), 1);
        expect(await database.countStockMovements(), movementsBeforeSale + 1);
        expect((await database.readActiveProducts()).single.onHand, 2);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await database.close();
      }
    },
  );
}
