import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_cafe_local_preparation_schema.dart';
import 'package:supermega_shop/shop_cafe_order_contract.dart';
import 'package:supermega_shop/shop_cafe_order_screen.dart';
import 'package:supermega_shop/shop_cafe_order_store.dart';
import 'package:supermega_shop/shop_database.dart';

CafeOrderLine localLine(String id, String productId, String name) =>
    CafeOrderLine.local(
      id: id,
      productId: productId,
      productName: name,
      quantity: 1,
      baseUnitPriceMmk: 2500,
      remark: '',
      modifiers: const [],
    );

Future<StoredCafeOrder> createTwoLineOrder(ShopCafeOrderStore store) =>
    store.applyCommand(
      CafeOrderCommand(
        id: 'create',
        ticketId: 'order',
        expectedVersion: 0,
        serviceContext: const CafeServiceContext(
          areaLabel: 'Hall',
          tableLabel: 'T-04',
        ),
        lines: [
          localLine('tea-line', 'tea', 'Tea'),
          localLine('coffee-line', 'coffee', 'Coffee'),
        ],
      ),
      const {},
    );

Future<int> countRows(ShopDatabase database, String table) async =>
    (await database
            .customSelect('SELECT COUNT(*) AS count FROM $table')
            .getSingle())
        .read<int>('count');

void main() {
  test(
    'started local line is immutable, table move and exact replay remain valid',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'shop-cafe-local-preparation-store-',
      );
      final file = File('${root.path}${Platform.pathSeparator}shop.sqlite');
      try {
        var database = ShopDatabase(NativeDatabase(file));
        var store = ShopCafeOrderStore(database);
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 5,
        );
        await database.addProduct(
          id: 'coffee',
          name: 'Coffee',
          priceMmk: 2500,
          openingStock: 5,
        );
        final original = await createTwoLineOrder(store);
        final outboxBefore = await countRows(database, 'shop_sync_outbox');
        final preparing = await store.advanceLocalPreparationStatus(
          orderId: original.ticket.id,
          lineId: 'tea-line',
          operationId: 'prepare-tea',
          expectedTicketVersion: original.ticket.version,
          expectedStatus: 'pending_local',
        );
        expect(
          preparing.localPreparationStatusByLine['tea-line'],
          'preparing_local',
        );
        expect(await countRows(database, 'shop_sync_outbox'), outboxBefore);
        expect(await database.countSales(), 0);
        expect(
          {for (final p in await database.readActiveProducts()) p.id: p.onHand},
          {'tea': 5, 'coffee': 5},
        );

        final beforeRefusal = jsonEncode(
          (await store.read('order'))!.ticket.toJson(),
        );
        await expectLater(
          store.applyCommand(
            CafeOrderCommand(
              id: 'remove-started',
              ticketId: 'order',
              expectedVersion: original.ticket.version,
              lines: [original.ticket.lines[1]],
              serviceContext: original.ticket.serviceContext,
            ),
            const {},
          ),
          throwsA(isA<ShopCafeStartedKitchenLineException>()),
        );
        await expectLater(
          store.applyCommand(
            CafeOrderCommand(
              id: 'replace-started',
              ticketId: 'order',
              expectedVersion: original.ticket.version,
              lines: [
                original.ticket.lines[0].copyWithQuantity(2),
                original.ticket.lines[1],
              ],
              serviceContext: original.ticket.serviceContext,
            ),
            const {},
          ),
          throwsA(isA<ShopCafeStartedKitchenLineException>()),
        );
        expect(
          jsonEncode((await store.read('order'))!.ticket.toJson()),
          beforeRefusal,
        );
        expect(await countRows(database, shopCafeLocalPreparationTableV45), 1);

        final moved = await store.applyCommand(
          CafeOrderCommand(
            id: 'move-table',
            ticketId: 'order',
            expectedVersion: original.ticket.version,
            lines: original.ticket.lines,
            serviceContext: const CafeServiceContext(
              areaLabel: 'Hall',
              tableLabel: 'T-09',
            ),
          ),
          const {},
        );
        expect(moved.ticket.serviceContext!.tableLabel, 'T-09');
        expect(
          moved.localPreparationStatusByLine['tea-line'],
          'preparing_local',
        );
        final replay = await store.advanceLocalPreparationStatus(
          orderId: 'order',
          lineId: 'tea-line',
          operationId: 'prepare-tea',
          expectedTicketVersion: original.ticket.version,
          expectedStatus: 'pending_local',
        );
        expect(replay.ticket.version, moved.ticket.version);
        expect(await countRows(database, shopCafeLocalPreparationTableV45), 1);
        await expectLater(
          store.advanceLocalPreparationStatus(
            orderId: 'order',
            lineId: 'tea-line',
            operationId: 'prepare-tea',
            expectedTicketVersion: moved.ticket.version,
            expectedStatus: 'preparing_local',
          ),
          throwsStateError,
        );

        final receipt = await store.completeCash(
          orderId: 'order',
          operationId: 'sale',
          expectedTicketVersion: moved.ticket.version,
          expectedStateRevision: moved.stateRevision,
        );
        await database.close();
        database = ShopDatabase(NativeDatabase(file));
        store = ShopCafeOrderStore(database);
        await database.verifyReadyForUse();
        final reopened = (await store.read('order'))!;
        expect(
          reopened.localPreparationStatusByLine['tea-line'],
          'preparing_local',
        );
        final presentation = await store.readSavedReceiptPresentation(
          receipt.id,
          myanmar: false,
        );
        expect(presentation!.verifiedCafeBinding, isTrue);
        expect(presentation.receipt.id, receipt.id);
        expect(await database.countSales(), 1);
        await database.close();
      } finally {
        await root.delete(recursive: true);
      }
    },
  );

  testWidgets(
    'connected scope rejects before mutation and hides local action',
    (tester) async {
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 5,
        );
        await database.addProduct(
          id: 'coffee',
          name: 'Coffee',
          priceMmk: 2500,
          openingStock: 5,
        );
        final store = ShopCafeOrderStore(database);
        final order = await createTwoLineOrder(store);
        await database.customInsert(
          'INSERT INTO shop_connected_scope_binding '
          '(singleton, tenant_id, site_id, enrollment_evidence_digest, '
          'bound_at_millis) VALUES (1, ?, ?, ?, ?)',
          variables: [
            const Variable<String>('tenant'),
            const Variable<String>('site'),
            Variable<String>(List.filled(64, '0').join()),
            const Variable<int>(1000),
          ],
        );
        final eventCount = await countRows(
          database,
          shopCafeLocalPreparationTableV45,
        );
        final outboxCount = await countRows(database, 'shop_sync_outbox');
        await expectLater(
          store.advanceLocalPreparationStatus(
            orderId: order.ticket.id,
            lineId: 'tea-line',
            operationId: 'blocked',
            expectedTicketVersion: order.ticket.version,
            expectedStatus: 'pending_local',
          ),
          throwsStateError,
        );
        expect(
          await countRows(database, shopCafeLocalPreparationTableV45),
          eventCount,
        );
        expect(await countRows(database, 'shop_sync_outbox'), outboxCount);
        expect(await database.countSales(), 0);
        expect(
          (await store.read('order'))!.localPreparationStatusByLine['tea-line'],
          'pending_local',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: ShopCafeOrderScreen(database: database, myanmar: false),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('cafe-local-preparation-advance:tea-line')),
          findsNothing,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await database.close();
      }
    },
  );

  test(
    'projection rejects a preparation event whose current line is missing',
    () async {
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 5,
        );
        await database.addProduct(
          id: 'coffee',
          name: 'Coffee',
          priceMmk: 2500,
          openingStock: 5,
        );
        final store = ShopCafeOrderStore(database);
        await createTwoLineOrder(store);
        final foreignTicket = applyCafeOrderCommand(
          null,
          CafeOrderCommand(
            id: 'foreign-create',
            ticketId: 'order',
            expectedVersion: 0,
            lines: [localLine('missing-line', 'tea', 'Tea')],
          ),
          const {},
        );
        final event = CafeLocalPreparationEvent(
          operationId: 'foreign-event',
          orderId: 'order',
          lineId: 'missing-line',
          ticket: foreignTicket,
          sequence: 1,
          fromState: 'pending_local',
          toState: 'preparing_local',
          createdAtMillis: 1000,
        );
        await database.customStatement(
          'DROP TRIGGER '
          'shop_cafe_local_preparation_events_v45_insert_guard',
        );
        await database.customInsert(
          'INSERT INTO $shopCafeLocalPreparationTableV45 '
          '(operation_id, order_id, line_id, ticket_version, '
          'ticket_fingerprint, ticket_json, sequence, from_state, to_state, '
          'created_at_millis) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          variables: [
            Variable<String>(event.operationId),
            Variable<String>(event.orderId),
            Variable<String>(event.lineId),
            Variable<int>(event.ticketVersion),
            Variable<String>(event.ticketFingerprint),
            Variable<String>(event.ticketJson),
            Variable<int>(event.sequence),
            Variable<String>(event.fromState),
            Variable<String>(event.toState),
            Variable<int>(event.createdAtMillis),
          ],
        );
        await expectLater(store.read('order'), throwsStateError);
      } finally {
        await database.close();
      }
    },
  );
}
