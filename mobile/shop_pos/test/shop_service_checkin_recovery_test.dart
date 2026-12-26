import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';
import 'package:supermega_shop/shop_service_agenda.dart';
import 'package:supermega_shop/shop_service_booking_store.dart';
import 'package:supermega_shop/shop_service_cash_store.dart';

void main() {
  for (final myanmar in [false, true]) {
    testWidgets('check-in undo requires confirmation (Myanmar: $myanmar)', (
      tester,
    ) async {
      const service = ServiceOffering(
        id: 's',
        name: 'Haircut',
        durationMinutes: 30,
        priceMmk: 2500,
      );
      const staff = ServiceStaff(id: 'w', name: 'Worker', serviceIds: {'s'});
      final booking = checkInServiceBooking(
        bookService(
          id: 'one',
          service: service,
          staff: staff,
          room: null,
          startsAtUtc: DateTime.utc(2026, 12, 23, 2),
          existing: const [],
        ),
      );
      final undone = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ShopServiceAgenda(
              bookings: [booking],
              myanmar: myanmar,
              initialDay: DateTime.utc(2026, 12, 23),
              onCheckIn: (_) {},
              onCancel: (_) {},
              onCharge: (_) {},
              onViewSale: (_) {},
              onUndoCheckIn: (b) => undone.add(b.id),
            ),
          ),
        ),
      );
      final label = myanmar ? 'ရောက်ရှိမှုကို ပြန်ပြင်ရန်' : 'Undo check-in';
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(undone, isEmpty);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(undone, ['one']);
    });
  }
  test(
    'an unpaid check-in can be corrected without changing a saved sale',
    () async {
      final db = ShopDatabase(NativeDatabase.memory());
      final store = ShopServiceBookingStore(db);
      const service = ServiceOffering(
        id: 's',
        name: 'Haircut',
        durationMinutes: 30,
        priceMmk: 2500,
      );
      const staff = ServiceStaff(id: 'w', name: 'Worker', serviceIds: {'s'});
      final start = DateTime.utc(2026, 12, 23, 2);
      try {
        await store.create(
          bookService(
            id: 'one',
            service: service,
            staff: staff,
            room: null,
            startsAtUtc: start,
            existing: const [],
          ),
        );
        await store.checkIn('one');
        final restored = await store.undoCheckIn('one');
        expect(restored.status, ServiceBookingStatus.booked);
        expect(restored.startsAtUtc, start);
        expect(
          (await store.undoCheckIn('one')).status,
          ServiceBookingStatus.booked,
        );
        await store.cancel('one');
        await expectLater(store.undoCheckIn('one'), throwsStateError);
        await store.create(
          bookService(
            id: 'two',
            service: service,
            staff: staff,
            room: null,
            startsAtUtc: start,
            existing: const [],
          ),
        );
        await store.checkIn('two');
        await ShopServiceCashStore(db).completeCash(
          bookingId: 'two',
          operationId: 'sale',
          cashTenderedMmk: 3000,
        );
        await expectLater(store.undoCheckIn('two'), throwsStateError);
        expect((await store.read('two'))!.saleId, 'sale');
        expect((await db.readSavedSaleReceipt('sale'))!.cashChangeMmk, 500);
      } finally {
        await db.close();
      }
    },
  );
}
