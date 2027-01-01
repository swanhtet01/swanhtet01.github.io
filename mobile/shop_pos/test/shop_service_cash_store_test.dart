import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supermega_shop/shop_backup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';
import 'package:supermega_shop/shop_service_booking_store.dart';
import 'package:supermega_shop/shop_service_cash_store.dart';

import 'managed_staff_test_support.dart';

void main() {
  const service = ServiceOffering(
    id: 'massage',
    name: 'Massage',
    durationMinutes: 30,
    priceMmk: 2500,
  );
  const staff = ServiceStaff(id: 'a', name: 'Aye', serviceIds: {'massage'});
  const room = ServiceRoom(id: 'r', name: 'Room 1');
  final start = DateTime.utc(2026, 12, 19, 3);
  ServiceBooking booking(String id, DateTime at) => bookService(
    id: id,
    service: service,
    staff: staff,
    room: room,
    startsAtUtc: at,
    existing: const [],
  );

  test('cash binds one checked-in booking to one non-stock receipt', () async {
    final db = ShopDatabase(NativeDatabase.memory());
    try {
      final bookings = ShopServiceBookingStore(db);
      final cash = ShopServiceCashStore(db);
      await bookings.create(booking('first', start));
      await bookings.create(
        booking('second', start.add(const Duration(hours: 1))),
      );
      await bookings.checkIn('first');
      await bookings.checkIn('second');
      await expectLater(
        cash.completeCash(
          bookingId: 'first',
          operationId: 'sale-1',
          cashTenderedMmk: 2499,
        ),
        throwsStateError,
      );
      final receipt = await cash.completeCash(
        bookingId: 'first',
        operationId: 'sale-1',
        cashTenderedMmk: 3000,
      );
      expect(receipt.id, 'sale-1');
      expect(receipt.totalMmk, 2500);
      expect(receipt.cashChangeMmk, 500);
      expect(receipt.isService, isTrue);
      await expectLater(
        db.customStatement(
          "INSERT OR REPLACE INTO shop_service_cash_receipts_v44 "
          "SELECT * FROM shop_service_cash_receipts_v44 WHERE sale_id = 'sale-1'",
        ),
        throwsA(anything),
      );
      expect(receipt.lines.single.productId, isNull);
      expect(receipt.lines.single.productName, 'Massage');
      expect((await bookings.read('first'))!.saleId, 'sale-1');
      expect(
        (await bookings.read('first'))!.status,
        ServiceBookingStatus.completed,
      );
      expect(
        (await bookings.read('second'))!.status,
        ServiceBookingStatus.checkedIn,
      );
      expect(
        (await cash.completeCash(
          bookingId: 'first',
          operationId: 'sale-1',
          cashTenderedMmk: 3000,
        )).id,
        'sale-1',
      );
      await expectLater(
        cash.completeCash(
          bookingId: 'second',
          operationId: 'sale-1',
          cashTenderedMmk: 3000,
        ),
        throwsStateError,
      );
      await expectLater(
        cash.completeCash(
          bookingId: 'first',
          operationId: 'sale-1',
          cashTenderedMmk: 4000,
        ),
        throwsStateError,
      );
      await expectLater(
        cash.completeCash(
          bookingId: 'first',
          operationId: 'sale-2',
          cashTenderedMmk: 3000,
        ),
        throwsStateError,
      );
      expect(await db.countSales(), 1);
      expect(await db.readActiveProducts(), isEmpty);
      expect(
        (await db.readSavedSaleReceipt('sale-1'))!.lines.single.productName,
        'Massage',
      );
      final stock = await db
          .customSelect('SELECT COUNT(*) AS n FROM shop_stock_movements')
          .getSingle();
      expect(stock.read<int>('n'), 0);
      await db.verifyReadyForUse();
    } finally {
      await db.close();
    }
  });

  test(
    'v43 upgrade preserves checked-in booking and can collect cash',
    () async {
      final root = await Directory.systemTemp.createTemp('shop-service-v43-');
      final file = File('${root.path}${Platform.pathSeparator}shop.sqlite');
      try {
        var db = ShopDatabase(NativeDatabase(file));
        try {
          final bookings = ShopServiceBookingStore(db);
          await bookings.create(booking('first', start));
          await bookings.checkIn('first');
        } finally {
          await db.close();
        }
        final raw = sqlite3.open(file.path);
        try {
          raw.execute(
            'DROP TABLE IF EXISTS shop_cafe_local_preparation_baselines_v45',
          );
          raw.execute(
            'DROP TABLE IF EXISTS shop_cafe_local_preparation_events_v45',
          );
          raw.execute('DROP TABLE shop_service_cash_receipts_v44');
          raw.execute('PRAGMA user_version = 43');
        } finally {
          raw.close();
        }
        ShopBackup.verifySnapshot(file, expectedSchemaVersion: 43);
        db = ShopDatabase(NativeDatabase(file));
        try {
          await db.verifyReadyForUse();
          final bookings = ShopServiceBookingStore(db);
          expect(
            (await bookings.read('first'))!.status,
            ServiceBookingStatus.checkedIn,
          );
          final receipt = await ShopServiceCashStore(db).completeCash(
            bookingId: 'first',
            operationId: 'sale-1',
            cashTenderedMmk: 2500,
          );
          expect(receipt.isService, isTrue);
          expect((await bookings.read('first'))!.saleId, receipt.id);
        } finally {
          await db.close();
        }
      } finally {
        await root.delete(recursive: true);
      }
    },
  );

  test('failed outbox rolls back cash and leaves booking checked in', () async {
    final db = ShopDatabase(NativeDatabase.memory());
    try {
      final bookings = ShopServiceBookingStore(db);
      await bookings.create(booking('first', start));
      await bookings.checkIn('first');
      await db.customStatement(
        "CREATE TRIGGER fail_service_outbox BEFORE INSERT ON shop_sync_outbox BEGIN SELECT RAISE(ABORT, 'test'); END",
      );
      await expectLater(
        ShopServiceCashStore(db).completeCash(
          bookingId: 'first',
          operationId: 'sale-1',
          cashTenderedMmk: 2500,
        ),
        throwsA(anything),
      );
      expect(await db.countSales(), 0);
      expect(
        (await bookings.read('first'))!.status,
        ServiceBookingStatus.checkedIn,
      );
    } finally {
      await db.close();
    }
  });

  test(
    'cash receipt survives restart and encrypted restore; tampering fails',
    () async {
      final root = await Directory.systemTemp.createTemp('shop-service-cash-');
      try {
        final file = File('${root.path}${Platform.pathSeparator}shop.sqlite');
        var db = ShopDatabase(NativeDatabase(file));
        try {
          final bookings = ShopServiceBookingStore(db);
          await bookings.create(booking('first', start));
          await bookings.checkIn('first');
          await ShopServiceCashStore(db).completeCash(
            bookingId: 'first',
            operationId: 'sale-1',
            cashTenderedMmk: 3000,
          );
        } finally {
          await db.close();
        }
        db = ShopDatabase(NativeDatabase(file));
        try {
          await db.verifyReadyForUse();
          expect(
            (await ShopServiceBookingStore(db).read('first'))!.saleId,
            'sale-1',
          );
          expect((await db.readSavedSaleReceipt('sale-1'))!.cashChangeMmk, 500);
          final archive = File(
            '${root.path}${Platform.pathSeparator}backup.smgb',
          );
          final restored = File(
            '${root.path}${Platform.pathSeparator}restored.sqlite',
          );
          const password = 'fictional-service-cash-restore';
          await ShopBackup.exportEncrypted(
            database: db,
            archive: archive,
            password: password,
            scratchRoot: root,
          );
          await ShopBackup.restoreIntoEmptyDatabase(
            archive: archive,
            target: restored,
            password: password,
          );
          ShopBackup.verifySnapshot(restored);
          final recovered = ShopDatabase(NativeDatabase(restored));
          try {
            expect(
              (await ShopServiceBookingStore(recovered).read('first'))!.saleId,
              'sale-1',
            );
            expect(
              (await recovered.readSavedSaleReceipt('sale-1'))!
                  .lines
                  .single
                  .productName,
              'Massage',
            );
          } finally {
            await recovered.close();
          }
          final raw = sqlite3.open(restored.path);
          try {
            raw.execute(
              "UPDATE shop_sync_outbox SET payload_json = '{}' WHERE operation_id = 'sale-1'",
            );
          } finally {
            raw.close();
          }
          expect(
            () => ShopBackup.verifySnapshot(restored),
            throwsFormatException,
          );
        } finally {
          await db.close();
        }
      } finally {
        if (root.parent.path != Directory.systemTemp.path ||
            !root.uri.pathSegments
                .where((s) => s.isNotEmpty)
                .last
                .startsWith('shop-service-cash-')) {
          throw StateError('Unexpected temporary directory.');
        }
        await root.delete(recursive: true);
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'connected scope alone denies local Service cash without effects',
    () async {
      final db = ShopDatabase(NativeDatabase.memory());
      try {
        final bookings = ShopServiceBookingStore(db);
        await bookings.create(booking('connected-blocked', start));
        await bookings.checkIn('connected-blocked');
        final shift = await db.openManagedTestCashShift(
          operationId: 'connected-blocked-shift-open',
          operatorLabel: 'Fictional operator',
          openingFloatMmk: 10000,
        );
        final reviewBefore = await db.readCashShiftReview(shift.id);
        expect(reviewBefore.saleCount, 0);
        expect(reviewBefore.cashSalesTotalMmk, 0);
        final outboxBefore = await db
            .customSelect('SELECT COUNT(*) AS n FROM shop_sync_outbox')
            .getSingle();

        await db.customStatement(
          'INSERT INTO shop_connected_scope_binding '
          '(singleton, tenant_id, site_id, enrollment_evidence_digest, '
          'bound_at_millis) VALUES (1, ?, ?, ?, ?)',
          ['tenant-qa', 'site-qa', 'a' * 64, 1797649200000],
        );
        expect(await db.readManagedWorkspaceBinding(), isNull);
        await expectLater(bookings.read('connected-blocked'), throwsStateError);
        await expectLater(
          ShopServiceCashStore(db).completeCash(
            bookingId: 'connected-blocked',
            operationId: 'connected-blocked-sale',
            cashTenderedMmk: 3000,
          ),
          throwsStateError,
        );

        expect(await db.countSales(), 0);
        final receipts = await db
            .customSelect(
              'SELECT COUNT(*) AS n FROM shop_service_cash_receipts_v44',
            )
            .getSingle();
        expect(receipts.read<int>('n'), 0);
        final outbox = await db
            .customSelect('SELECT COUNT(*) AS n FROM shop_sync_outbox')
            .getSingle();
        expect(outbox.read<int>('n'), outboxBefore.read<int>('n'));
        final stored = await db
            .customSelect(
              'SELECT status FROM shop_service_bookings_v43 '
              'WHERE booking_id = ?',
              variables: [const Variable<String>('connected-blocked')],
            )
            .getSingle();
        expect(
          stored.read<String>('status'),
          ServiceBookingStatus.checkedIn.name,
        );
        final reviewAfter = await db.readCashShiftReview(shift.id);
        expect(reviewAfter.saleCount, reviewBefore.saleCount);
        expect(reviewAfter.cashSalesTotalMmk, reviewBefore.cashSalesTotalMmk);
        expect((await db.readOpenCashShift())!.id, shift.id);
      } finally {
        await db.close();
      }
    },
  );
}
