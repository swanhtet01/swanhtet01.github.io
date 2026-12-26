import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supermega_shop/shop_backup.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';
import 'package:supermega_shop/shop_service_booking_store.dart';
import 'package:supermega_shop/shop_service_catalog.dart';

void main() {
  const service = ServiceOffering(
    id: 's',
    name: 'Massage',
    durationMinutes: 30,
    priceMmk: 2500,
  );
  const staff = ServiceStaff(id: 'w', name: 'Staff A', serviceIds: {'s'});
  const room = ServiceRoom(id: 'r', name: 'Room A');
  final day = DateTime.utc(2026, 12, 19);
  final start = DateTime.utc(2026, 12, 19, 2, 30);

  ServiceBooking booking(String id, DateTime at) => bookService(
    id: id,
    service: service,
    staff: staff,
    room: room,
    startsAtUtc: at,
    existing: const [],
  );

  late Directory root;
  late File file;
  ShopDatabase open() => ShopDatabase(NativeDatabase(file));
  setUp(() async {
    root = await Directory.systemTemp.createTemp('shop-service-store-');
    file = File('${root.path}${Platform.pathSeparator}shop.sqlite');
  });
  tearDown(() async {
    if (root.absolute.parent.path != Directory.systemTemp.absolute.path ||
        !root.path
            .split(Platform.pathSeparator)
            .last
            .startsWith('shop-service-store-')) {
      throw StateError('Unexpected temporary directory.');
    }
    await root.delete(recursive: true);
  });

  test('Yangon day includes ongoing overnight bookings and excludes midnight endings', () async {
    final db = ShopDatabase(NativeDatabase.memory());
    final store = ShopServiceBookingStore(db);
    const other = ServiceStaff(id: 'other', name: 'Staff B', serviceIds: {'s'});
    ServiceBooking at(String id, DateTime time, ServiceStaff worker) =>
        bookService(
          id: id,
          service: service,
          staff: worker,
          room: null,
          startsAtUtc: time,
          existing: const [],
        );
    try {
      await store.create(
        at('ends-at-midnight', DateTime.utc(2026, 12, 18, 17), staff),
      );
      await store.create(
        at('overnight', DateTime.utc(2026, 12, 18, 17, 15), other),
      );
      await store.create(
        at('starts-at-midnight', DateTime.utc(2026, 12, 18, 17, 30), staff),
      );
      expect(
        (await store.forDay(DateTime.utc(2026, 12, 19))).map((b) => b.id),
        ['overnight', 'starts-at-midnight'],
      );
      expect(
        (await store.forDay(DateTime.utc(2026, 12, 18))).map((b) => b.id),
        ['ends-at-midnight', 'overnight'],
      );
    } finally {
      await db.close();
    }
  });

  test(
    'commands survive restart and backup; retries and conflicts are safe',
    () async {
      var db = open();
      try {
        var store = ShopServiceBookingStore(db);
        final first = booking('one', start);
        await store.create(first);
        expect((await store.create(first)).id, 'one');
        await expectLater(
          store.create(booking('one', start.add(const Duration(hours: 1)))),
          throwsStateError,
        );
        await expectLater(
          store.create(
            booking('overlap', start.add(const Duration(minutes: 15))),
          ),
          throwsStateError,
        );
        await store.create(
          booking('two', start.add(const Duration(minutes: 30))),
        );
        expect(
          (await store.cancel('two')).status,
          ServiceBookingStatus.cancelled,
        );
        expect(
          (await store.cancel('two')).status,
          ServiceBookingStatus.cancelled,
        );
        await store.create(
          booking('replacement', start.add(const Duration(minutes: 30))),
        );
        expect(
          (await store.checkIn('one')).status,
          ServiceBookingStatus.checkedIn,
        );
        expect(
          (await store.checkIn('one')).status,
          ServiceBookingStatus.checkedIn,
        );
        await expectLater(store.cancel('one'), throwsStateError);
        await db.close();
        db = open();
        store = ShopServiceBookingStore(db);
        final saved = await store.forDay(day);
        expect(saved.map((b) => b.id), ['one', 'replacement', 'two']);
        expect(saved.first.status, ServiceBookingStatus.checkedIn);
        expect(saved.first.staffId, 'w');
        expect(saved.first.roomId, 'r');
        expect(saved.first.priceMmk, 2500);
        await store.saveCatalog(
          const ShopServiceCatalog(
            services: [service],
            staff: [staff],
            rooms: [room],
          ),
          expectedRevision: 0,
        );
        final snapshot = File(
          '${root.path}${Platform.pathSeparator}snapshot.sqlite',
        );
        await db.exportVerifiedLocalSnapshot(snapshot);
        ShopBackup.verifySnapshot(
          snapshot,
          expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
        );
        final archive = File('${root.path}/service.smgb');
        final restored = File('${root.path}/restored.sqlite');
        const password = 'fictional-service-restore-2026';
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
        final recovered = ShopDatabase(NativeDatabase(restored));
        try {
          final catalog = await ShopServiceBookingStore(recovered)
              .readCatalog();
          expect(catalog.catalog.staff.single.serviceIds, {service.id});
          expect(catalog.catalog.services.single.priceMmk, 2500);
          final recoveredBookings = await ShopServiceBookingStore(recovered)
              .forDay(day);
          expect(recoveredBookings.map((b) => b.id), [
            'one',
            'replacement',
            'two',
          ]);
          expect(
            recoveredBookings.first.status,
            ServiceBookingStatus.checkedIn,
          );
        } finally {
          await recovered.close();
        }
      } finally {
        await db.close();
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('catalog-bound create preserves an optional booking label', () async {
    final db = open();
    try {
      final store = ShopServiceBookingStore(db);
      final savedCatalog = await store.saveCatalog(
        const ShopServiceCatalog(
          services: [service],
          staff: [staff],
          rooms: [room],
        ),
        expectedRevision: 0,
      );
      final labelled = bookService(
        id: 'labelled',
        label: 'Studio visit',
        service: service,
        staff: staff,
        room: room,
        startsAtUtc: start,
        existing: const [],
      );

      final created = await store.create(
        labelled,
        catalogRevision: savedCatalog.revision,
      );
      expect(created.label, 'Studio visit');
      expect((await store.create(labelled)).label, 'Studio visit');
      await expectLater(
        store.create(
          bookService(
            id: 'labelled',
            label: 'Different visit',
            service: service,
            staff: staff,
            room: room,
            startsAtUtc: start,
            existing: const [],
          ),
        ),
        throwsStateError,
      );
      await expectLater(
        store.create(
          bookService(
            id: 'stale',
            label: 'Studio visit',
            service: service,
            staff: staff,
            room: room,
            startsAtUtc: start.add(const Duration(hours: 1)),
            existing: const [],
          ),
          catalogRevision: savedCatalog.revision + 1,
        ),
        throwsStateError,
      );
    } finally {
      await db.close();
    }
  });

  test(
    'v42 migration preserves existing Shop records and supports new bookings',
    () async {
      var db = open();
      await db.addProduct(
        id: 'tea',
        name: 'Tea',
        priceMmk: 2500,
        openingStock: 3,
      );
      await db.close();
      final legacy = sqlite3.open(file.path);
      try {
        legacy.execute(
          'DROP TABLE IF EXISTS shop_cafe_local_preparation_baselines_v45',
        );
        legacy.execute(
          'DROP TABLE IF EXISTS shop_cafe_local_preparation_events_v45',
        );
        legacy.execute('DROP TABLE shop_service_cash_receipts_v44');
        legacy.execute('DROP TABLE shop_service_bookings_v43');
        legacy.execute('DROP TABLE shop_service_catalog_v43');
        legacy.execute('PRAGMA user_version = 42');
      } finally {
        legacy.close();
      }
      db = open();
      try {
        await db.verifyReadyForUse();
        final product = await db
            .customSelect(
              "SELECT name, on_hand FROM shop_products WHERE id = 'tea'",
            )
            .getSingle();
        expect(product.data['name'], 'Tea');
        expect(product.data['on_hand'], 3);
        await ShopServiceBookingStore(db).create(booking('migrated', start));
      } finally {
        await db.close();
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'connected scope alone hides local Service reads and denies commands',
    () async {
      final db = ShopDatabase(NativeDatabase.memory());
      try {
        await db.customStatement(
          'INSERT INTO shop_connected_scope_binding '
          '(singleton, tenant_id, site_id, enrollment_evidence_digest, '
          'bound_at_millis) VALUES (1, ?, ?, ?, ?)',
          ['tenant-qa', 'site-qa', 'a' * 64, 1797649200000],
        );
        expect(await db.readManagedWorkspaceBinding(), isNull);
        final store = ShopServiceBookingStore(db);
        await expectLater(store.readCatalog(), throwsStateError);
        await expectLater(store.read('blocked'), throwsStateError);
        await expectLater(store.forDay(day), throwsStateError);
        await expectLater(
          store.create(booking('blocked', start)),
          throwsStateError,
        );
        await expectLater(store.checkIn('blocked'), throwsStateError);
        final rows = await db
            .customSelect('SELECT COUNT(*) AS n FROM shop_service_bookings_v43')
            .getSingle();
        expect(rows.read<int>('n'), 0);
      } finally {
        await db.close();
      }
    },
  );

  test('managed stores fail closed and tampered booking snapshots fail backup validation', () async {
    final db = open();
    try {
      final store = ShopServiceBookingStore(db);
      await store.create(booking('one', start));
      final snapshot = File(
        '${root.path}${Platform.pathSeparator}tampered.sqlite',
      );
      await db.exportVerifiedLocalSnapshot(snapshot);
      final raw = sqlite3.open(snapshot.path);
      try {
        raw.execute(
          "UPDATE shop_service_bookings_v43 SET staff_id = 'other' WHERE booking_id = 'one'",
        );
      } finally {
        raw.close();
      }
      expect(() => ShopBackup.verifySnapshot(snapshot), throwsFormatException);
      await db.attachAuthenticatedManagedWorkspace(
        const ShopAuthenticatedWorkspaceSelection(
          workspaceId: 'workspace-qa',
          actorId: 'owner-qa',
        ),
      );
      await expectLater(store.forDay(day), throwsStateError);
      await expectLater(
        store.create(booking('other', start.add(const Duration(hours: 1)))),
        throwsStateError,
      );
      await expectLater(store.checkIn('one'), throwsStateError);
    } finally {
      await db.close();
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
