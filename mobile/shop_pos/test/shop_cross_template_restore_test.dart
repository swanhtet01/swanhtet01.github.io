import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_backup.dart';
import 'package:supermega_shop/shop_cafe_order_contract.dart';
import 'package:supermega_shop/shop_cafe_order_store.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';
import 'package:supermega_shop/shop_service_booking_store.dart';
import 'package:supermega_shop/shop_service_cash_store.dart';
import 'package:supermega_shop/shop_service_catalog.dart';

void main() {
  test(
    'restored shared ledger preserves all three templates and safe retries',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'shop-three-template-restore-',
      );
      final db = ShopDatabase(NativeDatabase.memory());
      var dbClosed = false;
      try {
        await db.addProduct(
          id: 'retail-tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 3,
        );
        await db.addProduct(
          id: 'cafe-coffee',
          name: 'Coffee',
          priceMmk: 3000,
          openingStock: 4,
        );
        final retail = await db.recordCashSale(
          operationId: 'retail-sale',
          lines: const [
            ShopSaleLineInput(productId: 'retail-tea', quantity: 1),
          ],
        );
        final cafe = ShopCafeOrderStore(db);
        final order = await cafe.applyCommand(
          CafeOrderCommand(
            id: 'cafe-create',
            ticketId: 'cafe-ticket',
            expectedVersion: 0,
            serviceContext: const CafeServiceContext(
              areaLabel: 'Hall',
              tableLabel: 'T-09',
            ),
            lines: [
              CafeOrderLine.local(
                id: 'cafe-line',
                productId: 'cafe-coffee',
                productName: 'Coffee',
                quantity: 1,
                baseUnitPriceMmk: 3000,
                remark: 'no sugar',
                modifiers: const [],
              ),
            ],
          ),
          const {},
        );
        final preparingCafe = await cafe.advanceLocalPreparationStatus(
          orderId: order.ticket.id,
          lineId: 'cafe-line',
          operationId: 'cafe-preparing',
          expectedTicketVersion: order.ticket.version,
          expectedStatus: 'pending_local',
        );
        final cafeReceipt = await cafe.completeCash(
          orderId: order.ticket.id,
          operationId: 'cafe-sale',
          expectedTicketVersion: preparingCafe.ticket.version,
          expectedStateRevision: preparingCafe.stateRevision,
        );
        final readyCafe = await cafe.advanceLocalPreparationStatus(
          orderId: order.ticket.id,
          lineId: 'cafe-line',
          operationId: 'cafe-ready',
          expectedTicketVersion: order.ticket.version,
          expectedStatus: 'preparing_local',
        );
        expect(
          readyCafe.localPreparationStatusByLine['cafe-line'],
          'ready_local',
        );
        const offering = ServiceOffering(
          id: 'massage',
          name: 'Massage',
          durationMinutes: 30,
          priceMmk: 2500,
        );
        const staff = ServiceStaff(
          id: 'aye',
          name: 'Aye',
          serviceIds: {'massage'},
        );
        const room = ServiceRoom(id: 'room', name: 'Room 1');
        final start = DateTime.utc(2026, 12, 19, 3);
        final bookings = ShopServiceBookingStore(db);
        await bookings.saveCatalog(
          const ShopServiceCatalog(
            services: [offering],
            staff: [staff],
            rooms: [room],
          ),
          expectedRevision: 0,
        );
        final booking = await bookings.create(
          bookService(
            id: 'service-booking',
            label: 'Visit A',
            service: offering,
            staff: staff,
            room: room,
            startsAtUtc: start,
            existing: const [],
          ),
        );
        final moved = await bookings.reschedule(
          expected: booking,
          startsAtUtc: start.add(const Duration(days: 1)),
        );
        await bookings.checkIn(moved.id);
        final serviceReceipt = await ShopServiceCashStore(db).completeCash(
          bookingId: moved.id,
          operationId: 'service-sale',
          cashTenderedMmk: 3000,
        );
        expect(await db.countSales(), 3);
        final archive = File(
          '${root.path}${Platform.pathSeparator}backup.smgb',
        );
        final target = File(
          '${root.path}${Platform.pathSeparator}restored.sqlite',
        );
        const password = 'fictional-three-template-restore';
        await ShopBackup.exportEncrypted(
          database: db,
          archive: archive,
          password: password,
          scratchRoot: root,
        );
        await db.close();
        dbClosed = true;
        await ShopBackup.restoreIntoEmptyDatabase(
          archive: archive,
          target: target,
          password: password,
        );
        ShopBackup.verifySnapshot(target);
        final restored = ShopDatabase(NativeDatabase(target));
        try {
          await restored.verifyReadyForUse();
          expect(await restored.countSales(), 3);
          expect(
            (await restored.readSavedSaleReceipt(retail.id))!.totalMmk,
            2500,
          );
          final restoredCafe = ShopCafeOrderStore(restored);
          final savedCafe = (await restoredCafe.readSavedReceiptPresentation(
            cafeReceipt.id,
            myanmar: false,
          ))!;
          expect(savedCafe.verifiedCafeBinding, isTrue);
          final restoredCafeOrder = (await restoredCafe.read(order.ticket.id))!;
          expect(restoredCafeOrder.completedSaleId, cafeReceipt.id);
          expect(
            restoredCafeOrder.localPreparationStatusByLine['cafe-line'],
            'ready_local',
          );
          final readyReplay = await restoredCafe.advanceLocalPreparationStatus(
            orderId: order.ticket.id,
            lineId: 'cafe-line',
            operationId: 'cafe-ready',
            expectedTicketVersion: order.ticket.version,
            expectedStatus: 'preparing_local',
          );
          expect(
            readyReplay.localPreparationStatusByLine['cafe-line'],
            'ready_local',
          );
          final servedCafe = await restoredCafe.advanceLocalPreparationStatus(
            orderId: order.ticket.id,
            lineId: 'cafe-line',
            operationId: 'cafe-served',
            expectedTicketVersion: order.ticket.version,
            expectedStatus: 'ready_local',
          );
          expect(
            servedCafe.localPreparationStatusByLine['cafe-line'],
            'served_local',
          );
          expect(await restoredCafe.readPreparationQueue(), isEmpty);
          final restoredBooking = (await ShopServiceBookingStore(restored)
              .read(moved.id))!;
          expect(restoredBooking.startsAtUtc, moved.startsAtUtc);
          expect(restoredBooking.saleId, serviceReceipt.id);
          expect(
            (await restored.readSavedSaleReceipt(serviceReceipt.id))!
                .cashChangeMmk,
            500,
          );
          final retailReplay = await restored.recordCashSale(
            operationId: 'retail-sale',
            lines: const [
              ShopSaleLineInput(productId: 'retail-tea', quantity: 1),
            ],
          );
          expect(retailReplay.id, retail.id);
          final cafeReplay = await restoredCafe.completeCash(
            orderId: order.ticket.id,
            operationId: 'cafe-sale',
            expectedTicketVersion: order.ticket.version,
            expectedStateRevision: order.stateRevision,
          );
          expect(cafeReplay.id, cafeReceipt.id);
          final replay = await ShopServiceCashStore(restored).completeCash(
            bookingId: moved.id,
            operationId: 'service-sale',
            cashTenderedMmk: 3000,
          );
          expect(replay.id, serviceReceipt.id);
          await expectLater(
            restored.recordCashSale(
              operationId: 'retail-sale',
              lines: const [
                ShopSaleLineInput(productId: 'retail-tea', quantity: 2),
              ],
            ),
            throwsStateError,
          );
          await expectLater(
            restoredCafe.completeCash(
              orderId: order.ticket.id,
              operationId: 'cafe-sale',
              expectedTicketVersion: order.ticket.version + 1,
              expectedStateRevision: order.stateRevision,
            ),
            throwsStateError,
          );
          await expectLater(
            ShopServiceCashStore(restored).completeCash(
              bookingId: moved.id,
              operationId: 'service-sale',
              cashTenderedMmk: 3100,
            ),
            throwsStateError,
          );
          expect(await restored.countSales(), 3);
          final products = {
            for (final p in await restored.readActiveProducts()) p.id: p.onHand,
          };
          expect(products, {'retail-tea': 2, 'cafe-coffee': 3});
        } finally {
          await restored.close();
        }
      } finally {
        if (!dbClosed) await db.close();
        if (root.parent.path == Directory.systemTemp.path &&
            root.uri.pathSegments
                .where((s) => s.isNotEmpty)
                .last
                .startsWith('shop-three-template-restore-')) {
          await root.delete(recursive: true);
        }
      }
    },
  );
}
