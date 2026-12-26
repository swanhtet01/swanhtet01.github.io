import 'dart:convert';

import 'shop_service_booking_contract.dart';

/// Owner-configured Service catalog. IDs remain stable across name changes.
class ShopServiceCatalog {
  const ShopServiceCatalog({
    this.services = const [],
    this.staff = const [],
    this.rooms = const [],
  });

  final List<ServiceOffering> services;
  final List<ServiceStaff> staff;
  final List<ServiceRoom> rooms;
}

String encodeShopServiceCatalog(ShopServiceCatalog catalog) {
  final json = jsonEncode({
    'schema': 'supermega.service-catalog.v1',
    'services': [
      for (final s in catalog.services)
        {
          'id': s.id,
          'name': s.name,
          'minutes': s.durationMinutes,
          'priceMmk': s.priceMmk,
          'active': s.active,
        },
    ],
    'staff': [
      for (final s in catalog.staff)
        {
          'id': s.id,
          'name': s.name,
          'serviceIds': s.serviceIds.toList()..sort(),
          'active': s.active,
        },
    ],
    'rooms': [
      for (final r in catalog.rooms)
        {'id': r.id, 'name': r.name, 'active': r.active},
    ],
  });
  decodeShopServiceCatalog(json);
  return json;
}

ShopServiceCatalog decodeShopServiceCatalog(String json) {
  Never invalid() => throw const FormatException('Invalid Service catalog.');
  if (utf8.encode(json).length > 1000000) invalid();
  final root = jsonDecode(json);
  if (root is! Map<String, dynamic> ||
      root.length != 4 ||
      root['schema'] != 'supermega.service-catalog.v1') {
    invalid();
  }
  String text(dynamic value) {
    if (value is! String ||
        value.isEmpty ||
        value.length > 160 ||
        value.trim() != value ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
      invalid();
    }
    return value;
  }

  List<Map<String, dynamic>> rows(String key, Set<String> fields) {
    final value = root[key];
    if (value is! List<dynamic> || value.length > 1000) invalid();
    final ids = <String>{};
    return [
      for (final row in value)
        if (row is Map<String, dynamic> &&
            row.length == fields.length &&
            row.keys.every(fields.contains) &&
            ids.add(text(row['id'])))
          row
        else
          invalid(),
    ];
  }

  bool active(Map<String, dynamic> row) {
    final value = row['active'];
    if (value is! bool) invalid();
    return value;
  }

  final services = <ServiceOffering>[];
  for (final row in rows('services', {
    'id',
    'name',
    'minutes',
    'priceMmk',
    'active',
  })) {
    final minutes = row['minutes'], price = row['priceMmk'];
    if (minutes is! int ||
        minutes < 1 ||
        minutes > 1440 ||
        price is! int ||
        price < 0 ||
        price > 2000000000) {
      invalid();
    }
    services.add(
      ServiceOffering(
        id: text(row['id']),
        name: text(row['name']),
        durationMinutes: minutes,
        priceMmk: price,
        active: active(row),
      ),
    );
  }
  final serviceIds = services.map((s) => s.id).toSet();
  final staff = <ServiceStaff>[];
  for (final row in rows('staff', {'id', 'name', 'serviceIds', 'active'})) {
    final ids = row['serviceIds'];
    if (ids is! List<dynamic> || ids.length > 1000) invalid();
    final assignments = ids.map(text).toSet();
    if (assignments.length != ids.length ||
        !serviceIds.containsAll(assignments)) {
      invalid();
    }
    staff.add(
      ServiceStaff(
        id: text(row['id']),
        name: text(row['name']),
        serviceIds: Set.unmodifiable(assignments),
        active: active(row),
      ),
    );
  }
  final rooms = [
    for (final row in rows('rooms', {'id', 'name', 'active'}))
      ServiceRoom(
        id: text(row['id']),
        name: text(row['name']),
        active: active(row),
      ),
  ];
  return ShopServiceCatalog(
    services: List.unmodifiable(services),
    staff: List.unmodifiable(staff),
    rooms: List.unmodifiable(rooms),
  );
}

const shopServiceCatalogTableV43 = 'shop_service_catalog_v43';

bool serviceCatalogStorageRowsValid(Iterable<Map<String, Object?>> rows) {
  try {
    final list = rows.toList();
    if (list.isEmpty) return true;
    if (list.length != 1 ||
        list.single['singleton'] != 1 ||
        list.single['revision'] is! int ||
        (list.single['revision'] as int) < 1 ||
        list.single['snapshot_json'] is! String) {
      return false;
    }
    decodeShopServiceCatalog(list.single['snapshot_json'] as String);
    return true;
  } on Object {
    return false;
  }
}
