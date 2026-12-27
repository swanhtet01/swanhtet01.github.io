import 'package:flutter_test/flutter_test.dart';

import 'package:supermega_shop/shop_service_catalog.dart';
import 'package:supermega_shop/shop_service_starter.dart';

void main() {
  for (final preset in ServiceStarterPreset.values) {
    test('$preset creates valid localized services without invented staff', () {
      final en = buildServiceStarter(preset, [1000, 2000, 3000], false);
      final my = buildServiceStarter(preset, [1000, 2000, 3000], true);
      expect(en.services.length, 3);
      expect(en.staff, isEmpty);
      expect(en.rooms, isEmpty);
      expect(en.services.map((s) => s.id), my.services.map((s) => s.id));
      expect(en.services.first.name, isNot(my.services.first.name));
      expect(
        decodeShopServiceCatalog(encodeShopServiceCatalog(en)).services.length,
        3,
      );
    });
  }
  test('optional staff and room keep explicit service eligibility', () {
    final catalog = buildServiceStarter(
      ServiceStarterPreset.salon,
      [1000, 2000, 3000],
      false,
      staffName: ' Aye ',
      roomName: ' Seat 1 ',
      staffServiceIndexes: {0, 2},
    );
    expect(catalog.staff.single.name, 'Aye');
    expect(catalog.staff.single.serviceIds, {
      catalog.services[0].id,
      catalog.services[2].id,
    });
    expect(catalog.rooms.single.name, 'Seat 1');
    expect(
      () => buildServiceStarter(
        ServiceStarterPreset.salon,
        [1, 2, 3],
        false,
        staffName: 'Aye',
        staffServiceIndexes: {},
      ),
      throwsArgumentError,
    );
    expect(
      () => buildServiceStarter(
        ServiceStarterPreset.salon,
        [1, 2, 3],
        false,
        staffName: 'Aye',
        staffServiceIndexes: {3},
      ),
      throwsArgumentError,
    );
    expect(() => serviceStarterOptionalName('bad\nname'), throwsArgumentError);
  });
  test('requires all prices and rejects invalid amounts', () {
    for (final prices in <List<int>>[
      [],
      [1, 2],
      [0, 1, 2],
      [-1, 1, 2],
      [2000000001, 1, 2],
    ]) {
      expect(
        () => buildServiceStarter(ServiceStarterPreset.wellness, prices, false),
        throwsArgumentError,
      );
    }
  });
}
