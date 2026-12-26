import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';
import 'package:supermega_shop/shop_service_booking_store.dart';
import 'package:supermega_shop/shop_service_catalog.dart';
import 'package:supermega_shop/shop_service_workspace.dart';

const service = ServiceOffering(
  id: 'massage',
  name: 'Massage',
  durationMinutes: 30,
  priceMmk: 2500,
);
const staff = ServiceStaff(id: 'aye', name: 'Aye', serviceIds: {'massage'});
const room = ServiceRoom(id: 'room', name: 'Room 1');
final start = DateTime.utc(2026, 12, 19, 3);

ServiceBooking fixture(String id, DateTime time) => bookService(
  id: id,
  label: 'Visit $id',
  service: service,
  staff: staff,
  room: room,
  startsAtUtc: time,
  existing: const [],
);

void main() {
  test(
    'managed workspaces cannot use the local rescheduling command',
    () async {
      final db = ShopDatabase(NativeDatabase.memory());
      final store = ShopServiceBookingStore(db);
      try {
        await store.saveCatalog(
          const ShopServiceCatalog(
            services: [service],
            staff: [staff],
            rooms: [room],
          ),
          expectedRevision: 0,
        );
        final booking = await store.create(fixture('managed', start));
        await db.attachAuthenticatedManagedWorkspace(
          const ShopAuthenticatedWorkspaceSelection(
            workspaceId: 'workspace-qa',
            actorId: 'owner-qa',
          ),
        );
        await expectLater(
          store.reschedule(
            expected: booking,
            startsAtUtc: start.add(const Duration(days: 1)),
          ),
          throwsStateError,
        );
        final row = await db
            .customSelect(
              "SELECT starts_at_ms FROM shop_service_bookings_v43 WHERE booking_id = 'managed'",
            )
            .getSingle();
        expect(row.data['starts_at_ms'], start.millisecondsSinceEpoch);
      } finally {
        await db.close();
      }
    },
  );

  test('move preserves identity and rejects conflicts, stale edits and checked-in bookings', () async {
    final db = ShopDatabase(NativeDatabase.memory());
    final store = ShopServiceBookingStore(db);
    try {
      await store.saveCatalog(
        const ShopServiceCatalog(
          services: [service],
          staff: [staff],
          rooms: [room],
        ),
        expectedRevision: 0,
      );
      final first = await store.create(fixture('one', start));
      await store.create(fixture('two', start.add(const Duration(hours: 1))));
      await expectLater(
        store.reschedule(
          expected: first,
          startsAtUtc: start.add(const Duration(minutes: 45)),
        ),
        throwsA(isA<ServiceBookingMoveConflict>()),
      );
      final movedTime = start.add(const Duration(days: 1));
      final moved = await store.reschedule(
        expected: first,
        startsAtUtc: movedTime,
      );
      expect(moved.id, first.id);
      expect(moved.priceMmk, 2500);
      expect(
        moved.endsAtUtc.difference(moved.startsAtUtc),
        const Duration(minutes: 30),
      );
      expect(moved.staffId, staff.id);
      expect(moved.roomId, room.id);
      expect(
        (await store.reschedule(
          expected: first,
          startsAtUtc: movedTime,
        )).startsAtUtc,
        movedTime,
      );
      await expectLater(
        store.reschedule(
          expected: first,
          startsAtUtc: movedTime.add(const Duration(hours: 1)),
        ),
        throwsA(isA<ServiceBookingMoveConflict>()),
      );
      await store.checkIn(first.id);
      await expectLater(
        store.reschedule(expected: moved, startsAtUtc: start),
        throwsA(isA<ServiceBookingMoveConflict>()),
      );
      expect((await store.read(first.id))!.startsAtUtc, movedTime);
      await store.saveCatalog(
        const ShopServiceCatalog(services: [service], staff: [], rooms: [room]),
        expectedRevision: 1,
      );
      await expectLater(
        store.reschedule(
          expected: (await store.read('two'))!,
          startsAtUtc: movedTime,
        ),
        throwsA(isA<ServiceBookingMoveConflict>()),
      );
    } finally {
      await db.close();
    }
  });

  for (final myanmar in [false, true]) {
    testWidgets('agenda reschedules in Yangon time MY=$myanmar', (
      tester,
    ) async {
      final db = ShopDatabase(NativeDatabase.memory());
      final store = ShopServiceBookingStore(db);
      try {
        await store.saveCatalog(
          const ShopServiceCatalog(
            services: [service],
            staff: [staff],
            rooms: [room],
          ),
          expectedRevision: 0,
        );
        await store.create(fixture('one', start));
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(myanmar ? 'my' : 'en'),
            supportedLocales: const [Locale('en'), Locale('my')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: ShopServiceWorkspace(
              store: store,
              services: const [service],
              staff: const [staff],
              rooms: const [room],
              myanmar: myanmar,
              nowUtc: start,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final move = find.text(myanmar ? 'အချိန်ပြောင်းရန်' : 'Reschedule');
        expect(move, findsOneWidget);
        await tester.ensureVisible(move);
        await tester.tap(move);
        await tester.pumpAndSettle();
        final dateCopy = MaterialLocalizations.of(
          tester.element(find.byType(DatePickerDialog)),
        );
        await tester.tap(find.text(dateCopy.formatDecimal(20)).last);
        await tester.pumpAndSettle();
        await tester.tap(find.text(dateCopy.okButtonLabel).last);
        await tester.pumpAndSettle();
        final timeCopy = MaterialLocalizations.of(
          tester.element(find.byType(TimePickerDialog)),
        );
        await tester.tap(find.text(timeCopy.okButtonLabel).last);
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(
            FilledButton,
            myanmar ? 'အချိန်ပြောင်းရန်' : 'Reschedule',
          ),
        );
        await tester.pumpAndSettle();
        final saved = (await store.read('one'))!;
        expect(saved.startsAtUtc, start.add(const Duration(days: 1)));
        expect(saved.status, ServiceBookingStatus.booked);
        expect(find.text('Visit one'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await db.close();
      }
    });
  }

  testWidgets(
    'reschedule picker uses the current booking after a concurrent edit',
    (tester) async {
      final db = ShopDatabase(NativeDatabase.memory());
      final store = ShopServiceBookingStore(db);
      try {
        await store.saveCatalog(
          const ShopServiceCatalog(
            services: [service],
            staff: [staff],
            rooms: [room],
          ),
          expectedRevision: 0,
        );
        final original = await store.create(fixture('one', start));
        await tester.pumpWidget(
          MaterialApp(
            home: ShopServiceWorkspace(
              store: store,
              services: const [service],
              staff: const [staff],
              rooms: const [room],
              myanmar: false,
              nowUtc: start,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final staleCardAction = find.text('Reschedule');
        expect(staleCardAction, findsOneWidget);
        await store.reschedule(
          expected: original,
          startsAtUtc: start.add(const Duration(days: 1)),
        );
        await tester.ensureVisible(staleCardAction);
        await tester.tap(staleCardAction);
        await tester.pumpAndSettle();
        final date = tester
            .widget<DatePickerDialog>(find.byType(DatePickerDialog))
            .initialDate!;
        expect(
          DateTime(date.year, date.month, date.day),
          DateTime(2026, 12, 20),
        );
        final labels = MaterialLocalizations.of(
          tester.element(find.byType(DatePickerDialog)),
        );
        await tester.tap(find.text(labels.cancelButtonLabel).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await db.close();
      }
    },
  );
}
