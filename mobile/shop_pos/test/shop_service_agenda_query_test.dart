import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';
import 'package:supermega_shop/shop_service_booking_store.dart';
import 'package:supermega_shop/shop_service_cash_store.dart';

class _ReceiptQueryCounter extends QueryInterceptor {
  int receiptQueries = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (statement.contains('FROM shop_service_cash_receipts_v44 r')) {
      receiptQueries++;
    }
    return super.runSelect(executor, statement, args);
  }
}

void main() {
  test('busy Service day loads receipt evidence in one batch', () async {
    final counter = _ReceiptQueryCounter();
    final db = ShopDatabase(NativeDatabase.memory().interceptWith(counter));
    final store = ShopServiceBookingStore(db);
    const service = ServiceOffering(
      id: 's',
      name: 'Haircut',
      durationMinutes: 1,
      priceMmk: 2500,
    );
    const staff = ServiceStaff(id: 'w', name: 'Worker', serviceIds: {'s'});
    final start = DateTime.utc(2026, 12, 23, 2);
    try {
      for (var i = 0; i < 40; i++) {
        await store.create(
          bookService(
            id: 'b$i',
            service: service,
            staff: staff,
            room: null,
            startsAtUtc: start.add(Duration(minutes: i * 2)),
            existing: const [],
          ),
        );
      }
      await store.checkIn('b0');
      await ShopServiceCashStore(db).completeCash(
        bookingId: 'b0',
        operationId: 'sale-0',
        cashTenderedMmk: 3000,
      );
      await store.cancel('b1');
      counter.receiptQueries = 0;
      final day = await store.forDay(DateTime.utc(2026, 12, 23));
      expect(day, hasLength(40));
      expect(day.first.status, ServiceBookingStatus.completed);
      expect(day.first.saleId, 'sale-0');
      expect(day[1].status, ServiceBookingStatus.cancelled);
      expect(day.last.status, ServiceBookingStatus.booked);
      expect(counter.receiptQueries, lessThanOrEqualTo(1));
    } finally {
      await db.close();
    }
  });
}
