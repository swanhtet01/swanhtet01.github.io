import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supermega_shop/shop_cafe_local_preparation_schema.dart';
import 'package:supermega_shop/shop_cafe_order_contract.dart';
import 'package:supermega_shop/shop_cafe_order_store.dart';
import 'package:supermega_shop/shop_database.dart';

void main() {
  test('fresh verification detects a changed same-name trigger', () async {
    final database = ShopDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    await database.verifyReadyForUse();

    const name = 'shop_cafe_local_preparation_baselines_v45_no_update';
    final original = shopCafeLocalPreparationDefinitionsV45[name]!;
    final changed = original.replaceFirst(
      'cafe_local_preparation_baseline_immutable',
      'CAFE_LOCAL_PREPARATION_BASELINE_IMMUTABLE',
    );
    expect(changed, isNot(original));
    await database.customStatement('DROP TRIGGER $name');
    await database.customStatement(changed);
    await expectLater(database.verifyReadyForUse(), throwsStateError);

    await database.customStatement('DROP TRIGGER $name');
    await database.customStatement(original);
    await database.verifyReadyForUse();
  });

  test('schema normalization respects token boundaries and quotes', () {
    expect(
      canonicalShopSchemaSql("CREATE TABLE IF NOT EXISTS T (x DEFAULT 'A B')"),
      "create table t (x default 'A B')",
    );
    expect(canonicalShopSchemaSql('XIF NOT EXISTS'), 'xif not exists');
    expect(canonicalShopSchemaSql('IF NOT EXISTS_X'), 'if not exists_x');
  });

  test('populated v44 upgrade preserves cafe order and stock', () async {
    final root = await Directory.systemTemp.createTemp(
      'shop-cafe-local-preparation-v44-',
    );
    final file = File('${root.path}${Platform.pathSeparator}shop.sqlite');
    try {
      var database = ShopDatabase(NativeDatabase(file));
      try {
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 3,
        );
        await ShopCafeOrderStore(database).applyCommand(
          CafeOrderCommand(
            id: 'create-order',
            ticketId: 'order-1',
            expectedVersion: 0,
            lines: [
              CafeOrderLine.local(
                id: 'tea-line',
                productId: 'tea',
                productName: 'Tea',
                quantity: 1,
                baseUnitPriceMmk: 2500,
                remark: '',
                modifiers: const [],
              ),
            ],
          ),
          const {},
        );
      } finally {
        await database.close();
      }

      final legacy = sqlite3.open(file.path);
      try {
        for (final definition
            in shopCafeLocalPreparationDefinitionsV45.entries
                .toList()
                .reversed) {
          final type = shopSchemaObjectTypeForDefinition(definition.value);
          legacy.execute(
            'DROP ${type == 'table'
                ? 'TABLE'
                : type == 'index'
                ? 'INDEX'
                : 'TRIGGER'} IF EXISTS ${definition.key}',
          );
        }
        legacy.execute('PRAGMA user_version = 44');
      } finally {
        legacy.close();
      }

      database = ShopDatabase(NativeDatabase(file));
      try {
        await database.verifyReadyForUse();
        expect(database.schemaVersion, 45);
        final order = await ShopCafeOrderStore(database).read('order-1');
        expect(order, isNotNull);
        expect(order!.ticket.lines.single.productId, 'tea');
        expect((await database.readActiveProducts()).single.onHand, 3);
        final eventCount = await database
            .customSelect(
              'SELECT COUNT(*) AS count FROM '
              '$shopCafeLocalPreparationTableV45',
            )
            .getSingle();
        expect(eventCount.read<int>('count'), 0);
      } finally {
        await database.close();
      }
    } finally {
      await root.delete(recursive: true);
    }
  });

  test('fresh v45 database survives reopen', () async {
    final root = await Directory.systemTemp.createTemp(
      'shop-cafe-local-preparation-fresh-',
    );
    final file = File('${root.path}${Platform.pathSeparator}shop.sqlite');
    try {
      var database = ShopDatabase(NativeDatabase(file));
      try {
        await database.addProduct(
          id: 'coffee',
          name: 'Coffee',
          priceMmk: 3000,
          openingStock: 4,
        );
        await database.verifyReadyForUse();
      } finally {
        await database.close();
      }

      database = ShopDatabase(NativeDatabase(file));
      try {
        await database.verifyReadyForUse();
        expect(database.schemaVersion, 45);
        final product = (await database.readActiveProducts()).single;
        expect(product.id, 'coffee');
        expect(product.onHand, 4);
      } finally {
        await database.close();
      }
    } finally {
      await root.delete(recursive: true);
    }
  });

  test('foreign reserved v45 object fails closed without overwrite', () async {
    final root = await Directory.systemTemp.createTemp(
      'shop-cafe-local-preparation-foreign-',
    );
    final file = File('${root.path}${Platform.pathSeparator}shop.sqlite');
    try {
      final initial = ShopDatabase(NativeDatabase(file));
      try {
        await initial.verifyReadyForUse();
      } finally {
        await initial.close();
      }

      var raw = sqlite3.open(file.path);
      try {
        for (final definition
            in shopCafeLocalPreparationDefinitionsV45.entries
                .toList()
                .reversed) {
          final type = shopSchemaObjectTypeForDefinition(definition.value);
          raw.execute(
            'DROP ${type == 'table'
                ? 'TABLE'
                : type == 'index'
                ? 'INDEX'
                : 'TRIGGER'} IF EXISTS ${definition.key}',
          );
        }
        raw.execute(
          'CREATE TABLE $shopCafeLocalPreparationTableV45 '
          '(foreign_marker TEXT NOT NULL)',
        );
        raw.execute('PRAGMA user_version = 44');
      } finally {
        raw.close();
      }

      final rejected = ShopDatabase(NativeDatabase(file));
      try {
        await expectLater(rejected.verifyReadyForUse(), throwsA(anything));
      } finally {
        await rejected.close();
      }

      raw = sqlite3.open(file.path);
      try {
        final columns = raw.select(
          'PRAGMA table_info($shopCafeLocalPreparationTableV45)',
        );
        expect(columns.map((row) => row['name']).toList(), ['foreign_marker']);
        expect(raw.userVersion, 44);
      } finally {
        raw.close();
      }
    } finally {
      await root.delete(recursive: true);
    }
  });
}
