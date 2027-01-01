import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supermega_shop/main.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_runtime_scope.dart';

void main() {
  final directory = Platform.environment['SHOP_RESTART_QA_DIR'];
  final phase = Platform.environment['SHOP_RESTART_QA_PHASE'];
  final enabled = directory != null && (phase == 'sale' || phase == 'reopen');

  testWidgets('isolated Shop sale survives a new Flutter process', (
    tester,
  ) async {
    final root = Directory(directory!);
    expect(root.existsSync(), isTrue);
    expect(
      root.uri.pathSegments.where((s) => s.isNotEmpty).last,
      startsWith('shop-restart-qa-'),
    );
    final file = File('${root.path}${Platform.pathSeparator}shop.sqlite');
    final marker = File('${root.path}${Platform.pathSeparator}sale.json');
    final result = File('${root.path}${Platform.pathSeparator}reopen.json');
    if (phase == 'sale') {
      expect(file.existsSync(), isFalse);
      expect(marker.existsSync(), isFalse);
    } else {
      expect(file.existsSync(), isTrue);
      expect(marker.existsSync(), isTrue);
      expect(result.existsSync(), isFalse);
    }

    tester.view.physicalSize = const Size(820, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = ShopDatabase(NativeDatabase(file));
    String? receiptId;
    try {
      await db.verifyReadyForUse();
      if (phase == 'sale') {
        await db.addProduct(
          id: 'tea',
          name: 'Tea',
          category: 'Drinks',
          priceMmk: 2500,
          openingStock: 3,
        );
      } else {
        final prior =
            jsonDecode(marker.readAsStringSync()) as Map<String, dynamic>;
        expect(
          prior['pid'],
          isNot(pid),
          reason: 'A new OS process is required',
        );
        receiptId = prior['receiptId'] as String;
        expect(await db.countSales(), 1);
        expect((await db.readActiveProducts()).single.onHand, 2);
      }
      await tester.pumpWidget(
        ShopApp(
          testOnlyAllowMissingRuntimeScope: true,
          initialCounter: false,
          initialMyanmar: false,
          database: db,
          authClient: null,
          apiBaseUrl: 'https://example.invalid',
          scopedPreferences: ShopScopedPreferences(
            prefs,
            ShopPreferenceKeys.production,
          ),
        ),
      );
      await tester.pumpAndSettle();

      if (phase == 'sale') {
        await tester.tap(find.text('Sell'));
        await tester.pumpAndSettle();
        final search = find.byKey(const ValueKey('shop-sale-search-field'));
        await tester.enterText(search, 'Tea');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('shop-catalog-row:tea')));
        await tester.pumpAndSettle();
        await tester.enterText(search, '');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        final cash = find.text('Cash sale');
        expect(cash.hitTestable(), findsOneWidget);
        await tester.tap(cash);
        await tester.pumpAndSettle();
        expect(find.text('Cash received?'), findsOneWidget);
        await tester.tap(find.text('Complete sale'));
        await tester.pumpAndSettle();
        final receipt = (await db.readRecentSales()).single;
        receiptId = receipt.id;
        expect(receipt.totalMmk, 2500);
        expect(
          find.byKey(ValueKey('shop-sale-completion:${receipt.id}')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('shop-sale-completion-view')),
        );
        await tester.pumpAndSettle();
        expect(find.text(receipt.id), findsOneWidget);
      } else {
        await tester.tap(find.text('Sales'));
        await tester.pumpAndSettle();
        final row = find.bySemanticsIdentifier('shop.recent-sale.0');
        expect(row, findsOneWidget);
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(
          find.bySemanticsIdentifier('shop.saved-receipt'),
          findsOneWidget,
        );
        expect(find.text(receiptId!), findsOneWidget);
        expect((await db.readSavedSaleReceipt(receiptId))!.totalMmk, 2500);
      }
      expect(await db.countSales(), 1);
      expect((await db.readActiveProducts()).single.onHand, 2);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
      await db.close();
    }
    final output = phase == 'sale' ? marker : result;
    output.writeAsStringSync(
      jsonEncode({
        'phase': phase,
        'pid': pid,
        'receiptId': receiptId,
        'sales': 1,
        'remainingStock': 2,
        'evidence': 'flutter-widget-process',
      }),
    );
  }, skip: !enabled);
}
