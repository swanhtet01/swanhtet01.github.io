import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_service_booking_contract.dart';
import 'package:supermega_shop/shop_service_booking_store.dart';
import 'package:supermega_shop/shop_service_workspace.dart';

class _UnconfirmedStore extends ShopServiceBookingStore {
  _UnconfirmedStore(super.database, {required this.persist});
  final bool persist;
  final saved = <ServiceBooking>[];
  final reads = <DateTime>[];
  int attempts = 0;

  @override
  Future<ServiceBooking> create(
    ServiceBooking booking, {
    int? catalogRevision,
  }) async {
    attempts++;
    if (persist) saved.add(booking);
    throw StateError('Simulated lost save reply');
  }

  @override
  Future<List<ServiceBooking>> forDay(DateTime day) async {
    reads.add(day);
    return saved.where((booking) {
      final wall = booking.startsAtUtc.add(
        const Duration(hours: 6, minutes: 30),
      );
      return DateTime.utc(wall.year, wall.month, wall.day) == day;
    }).toList();
  }
}

void main() {
  for (final persist in [false, true]) {
    testWidgets(
      'review reloads selected day after unconfirmed save ($persist)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(820, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final db = ShopDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final store = _UnconfirmedStore(db, persist: persist);
        await tester.pumpWidget(
          MaterialApp(
            home: ShopServiceWorkspace(
              store: store,
              myanmar: false,
              nowUtc: DateTime.utc(2026, 12, 19, 2, 30),
              services: const [
                ServiceOffering(
                  id: 's',
                  name: 'Massage',
                  durationMinutes: 30,
                  priceMmk: 2500,
                ),
              ],
              staff: const [
                ServiceStaff(id: 'w', name: 'Staff A', serviceIds: {'s'}),
              ],
              rooms: const [],
            ),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> press(String text) async {
          final item = find.text(text).last;
          await tester.ensureVisible(item);
          await tester.tap(item);
          await tester.pumpAndSettle();
        }

        Future<void> choose(Key key, String text) async {
          final field = find.byKey(key);
          await tester.ensureVisible(field);
          await tester.tap(field);
          await tester.pumpAndSettle();
          await press(text);
        }

        await press('New booking');
        await choose(const ValueKey('service-booking-service'), 'Massage');
        await choose(
          const ValueKey('service-booking-staff-massage'),
          'Staff A',
        );
        await press('2026-12-19');
        final next = find.descendant(
          of: find.byType(CalendarDatePicker),
          matching: find.text('20'),
        );
        await tester.tap(next);
        await tester.pumpAndSettle();
        await press('OK');
        await press('Save booking');
        expect(find.textContaining('Save not confirmed'), findsOneWidget);
        await press('Close and review');
        expect(store.attempts, 1);
        expect(store.reads.last, DateTime.utc(2026, 12, 20));
        expect(find.text('Massage'), persist ? findsOneWidget : findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
