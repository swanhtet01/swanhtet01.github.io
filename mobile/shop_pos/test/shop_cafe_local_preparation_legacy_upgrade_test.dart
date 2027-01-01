import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supermega_shop/shop_backup.dart';
import 'package:supermega_shop/shop_cafe_local_preparation_schema.dart';
import 'package:supermega_shop/shop_cafe_order_contract.dart';
import 'package:supermega_shop/shop_cafe_order_store.dart';
import 'package:supermega_shop/shop_database.dart';

void main() {
  test(
    'v44 upgrade closes historical paid preparation but retains current work',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'shop-cafe-legacy-completed-',
      );
      final file = File('${root.path}${Platform.pathSeparator}shop.sqlite');
      final archive = File('${root.path}${Platform.pathSeparator}backup.smgb');
      final restoredFile = File(
        '${root.path}${Platform.pathSeparator}restored.sqlite',
      );
      var database = ShopDatabase(NativeDatabase(file));
      var databaseClosed = false;
      try {
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 5,
        );
        var store = ShopCafeOrderStore(database);
        Future<StoredCafeOrder> create(String id) => store.applyCommand(
          CafeOrderCommand(
            id: '$id-create',
            ticketId: id,
            expectedVersion: 0,
            lines: [
              CafeOrderLine.local(
                id: '$id-line',
                productId: 'tea',
                productName: 'Tea',
                quantity: 1,
                baseUnitPriceMmk: 2500,
                remark: '',
                modifiers: const [],
              ),
            ],
          ),
          const {},
        );

        final historicalPaid = await create('historical-paid');
        final historicalReceipt = await store.completeCash(
          orderId: historicalPaid.ticket.id,
          operationId: 'historical-cash',
          expectedTicketVersion: historicalPaid.ticket.version,
          expectedStateRevision: historicalPaid.stateRevision,
        );
        final historicalHeld = await create('historical-held');
        await store.hold(
          orderId: historicalHeld.ticket.id,
          operationId: 'historical-hold',
          expectedStateRevision: historicalHeld.stateRevision,
        );
        final effectsBeforeUpgrade = [
          await database.countSales(),
          await database.countStockMovements(),
          await database.countOutboxOperations(),
        ];
        await database.close();
        databaseClosed = true;

        final legacy = sqlite3.open(file.path);
        try {
          for (final definition
              in shopCafeLocalPreparationDefinitionsV45.entries
                  .toList()
                  .reversed) {
            final type = shopSchemaObjectTypeForDefinition(definition.value);
            legacy.execute(
              'DROP ${type == 'table'
                  ? 'TABLE'
                  : type == 'index'
                  ? 'INDEX'
                  : 'TRIGGER'} IF EXISTS ${definition.key}',
            );
          }
          legacy.execute('PRAGMA user_version = 44');
        } finally {
          legacy.close();
        }

        database = ShopDatabase(NativeDatabase(file));
        databaseClosed = false;
        await database.verifyReadyForUse();
        store = ShopCafeOrderStore(database);
        expect(
          (await database.readSavedSaleReceipt(historicalReceipt.id))!.id,
          historicalReceipt.id,
        );
        expect([
          await database.countSales(),
          await database.countStockMovements(),
          await database.countOutboxOperations(),
        ], effectsBeforeUpgrade);
        expect((await database.readActiveProducts()).single.onHand, 4);
        expect(
          await database
              .customSelect(
                'SELECT order_id FROM '
                '$shopCafeLocalPreparationBaselineTableV45',
              )
              .get()
              .then((rows) => rows.map((row) => row.read<String>('order_id'))),
          ['historical-paid'],
        );
        expect(
          (await store.readPreparationQueue()).map((order) => order.ticket.id),
          ['historical-held'],
        );

        final held = (await store.read('historical-held'))!;
        final heldPreparing = await store.advanceLocalPreparationStatus(
          orderId: held.ticket.id,
          lineId: 'historical-held-line',
          operationId: 'historical-held-preparing',
          expectedTicketVersion: held.ticket.version,
          expectedStatus: 'pending_local',
        );
        expect(
          heldPreparing.localPreparationStatusByLine['historical-held-line'],
          'preparing_local',
        );
        await expectLater(
          store.advanceLocalPreparationStatus(
            orderId: historicalPaid.ticket.id,
            lineId: 'historical-paid-line',
            operationId: 'historical-paid-reopened',
            expectedTicketVersion: historicalPaid.ticket.version,
            expectedStatus: 'pending_local',
          ),
          throwsStateError,
        );

        final current = await create('new-paid');
        final currentReceipt = await store.completeCash(
          orderId: current.ticket.id,
          operationId: 'new-cash',
          expectedTicketVersion: current.ticket.version,
          expectedStateRevision: current.stateRevision,
        );
        expect(
          (await store.readPreparationQueue())
              .map((order) => order.ticket.id)
              .toSet(),
          {'historical-held', 'new-paid'},
        );

        await ShopBackup.exportEncrypted(
          database: database,
          archive: archive,
          password: 'legacy-local-preparation-baseline',
          scratchRoot: root,
        );
        await database.close();
        databaseClosed = true;
        await ShopBackup.restoreIntoEmptyDatabase(
          archive: archive,
          target: restoredFile,
          password: 'legacy-local-preparation-baseline',
        );
        ShopBackup.verifySnapshot(restoredFile);
        final restored = ShopDatabase(NativeDatabase(restoredFile));
        try {
          await restored.verifyReadyForUse();
          final restoredStore = ShopCafeOrderStore(restored);
          expect(
            (await restoredStore.readPreparationQueue())
                .map((order) => order.ticket.id)
                .toSet(),
            {'historical-held', 'new-paid'},
          );
          expect(
            (await restoredStore.read('historical-held'))!
                .localPreparationStatusByLine['historical-held-line'],
            'preparing_local',
          );
          expect(
            (await restored.readSavedSaleReceipt(historicalReceipt.id))!.id,
            historicalReceipt.id,
          );
          expect(
            (await restored.readSavedSaleReceipt(currentReceipt.id))!.id,
            currentReceipt.id,
          );
          expect(await restored.countSales(), 2);
          expect((await restored.readActiveProducts()).single.onHand, 3);
        } finally {
          await restored.close();
        }
      } finally {
        if (!databaseClosed) await database.close();
        await root.delete(recursive: true);
      }
    },
  );
}
