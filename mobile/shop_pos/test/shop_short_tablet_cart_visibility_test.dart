// Exact-source Shop operator acceptance. Synthetic in-memory records only.
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supermega_shop/main.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_runtime_scope.dart';
import 'package:supermega_shop/shop_today_screen.dart';

bool inside(Rect inner, Rect outer) =>
    inner.left >= outer.left &&
    inner.right <= outer.right &&
    inner.top >= outer.top &&
    inner.bottom <= outer.bottom;

Future<void> loadShopFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, dynamic>>()) {
    final family = entry['family'] as String;
    if (!{'Inter', 'NotoSansMyanmarUI', 'MaterialIcons'}.contains(family)) {
      continue;
    }
    final loader = FontLoader(family);
    for (final font in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

void main() {
  for (final myanmar in [false, true]) {
    testWidgets('320 first product to receipt at 1.3x MY=$myanmar', (
      tester,
    ) async {
      await tester.runAsync(loadShopFonts);
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: false,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://example.invalid',
            initialMyanmar: myanmar,
            scopedPreferences: ShopScopedPreferences(
              preferences,
              ShopPreferenceKeys.production,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(myanmar ? 'ရောင်းရန်' : 'Sell'));
        await tester.pumpAndSettle();
        final add = find.bySemanticsIdentifier('shop.product.empty.add');
        await tester.ensureVisible(add);
        await tester.pumpAndSettle();
        expect(add.hitTestable(), findsOneWidget);
        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.bySemanticsIdentifier('shop.product.name'),
          'Tea',
        );
        await tester.enterText(
          find.bySemanticsIdentifier('shop.product.category'),
          'Drinks',
        );
        await tester.enterText(
          find.bySemanticsIdentifier('shop.product.price'),
          '2500',
        );
        await tester.enterText(
          find.bySemanticsIdentifier('shop.product.stock'),
          '3',
        );
        final save = find.bySemanticsIdentifier('shop.product.save');
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        final product = (await database.readActiveProducts()).single;
        expect(product.onHand, 3);
        expect(find.byType(SnackBar), findsOneWidget);
        final row = find.bySemanticsIdentifier(
          'shop.catalog.product.${product.id}',
        );
        await tester.ensureVisible(row);
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);
        final review = find.bySemanticsIdentifier('shop.cart.review');
        if (review.evaluate().isNotEmpty) {
          expect(
            find
                .descendant(of: review, matching: find.byType(FilledButton))
                .hitTestable(),
            findsOneWidget,
          );
          await tester.tap(
            find.descendant(of: review, matching: find.byType(FilledButton)),
          );
          await tester.pumpAndSettle();
        }
        final cash = find.bySemanticsIdentifier('shop.checkout.cash');
        await tester.ensureVisible(cash);
        await tester.tap(cash);
        await tester.pumpAndSettle();
        await tester.tap(
          find.bySemanticsIdentifier('shop.checkout.cash.given'),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.bySemanticsIdentifier('shop.checkout.cash.confirm'),
        );
        await tester.pumpAndSettle();
        final receipt = (await database.readRecentSales()).single;
        expect(receipt.totalMmk, 2500);
        expect(await database.countSales(), 1);
        expect((await database.readActiveProducts()).single.onHand, 2);
        expect(
          find.byKey(ValueKey('shop-sale-completion:${receipt.id}')),
          findsOneWidget,
        );
        await tester.tap(
          find.bySemanticsIdentifier('shop.sale-completion.view-receipt'),
        );
        await tester.pumpAndSettle();
        expect(find.text(receipt.id), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });
  }
  for (final (size, scale, myanmar, normalShell) in [
    (const Size(1200, 800), 1.0, false, false),
    (const Size(820, 480), 1.0, false, false),
    (const Size(820, 480), 1.3, false, false),
    (const Size(390, 800), 1.0, false, false),
    (const Size(390, 800), 1.3, false, false),
    (const Size(820, 480), 1.0, true, false),
    (const Size(820, 480), 1.3, true, false),
    (const Size(820, 480), 1.0, false, true),
    (const Size(820, 480), 1.3, false, true),
    (const Size(820, 480), 1.0, true, true),
    (const Size(820, 480), 1.3, true, true),
    (const Size(1200, 480), 1.0, false, true),
    (const Size(1200, 480), 1.3, false, true),
    (const Size(1200, 480), 1.0, true, true),
    (const Size(1200, 480), 1.3, true, true),
    (const Size(320, 800), 1.0, false, true),
    (const Size(320, 800), 1.3, false, true),
    (const Size(320, 800), 1.0, true, true),
    (const Size(320, 800), 1.3, true, true),
    (const Size(390, 800), 1.0, false, true),
    (const Size(1200, 800), 1.0, false, true),
  ]) {
    testWidgets(
      'selected item and cash receipt at $size scale $scale MY=$myanmar normal=$normalShell',
      (tester) async {
        await tester.runAsync(loadShopFonts);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            category: 'Drinks',
            priceMmk: 2500,
            openingStock: 3,
          );
          await database.addProduct(
            id: 'rice',
            name: 'Rice',
            category: 'Groceries',
            priceMmk: 12000,
            openingStock: 5,
          );
          await database.addProduct(
            id: 'water',
            name: 'Drinking water',
            category: 'Drinks',
            priceMmk: 1500,
            openingStock: 12,
          );
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: !normalShell,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://example.invalid',
              initialMyanmar: myanmar,
              scopedPreferences: ShopScopedPreferences(
                preferences,
                ShopPreferenceKeys.production,
              ),
            ),
          );
          await tester.pumpAndSettle();
          if (normalShell) {
            if (size.width < 1100) {
              expect(find.byType(ShopTaskBottomBar), findsOneWidget);
            } else {
              expect(find.byType(ShopTaskRail), findsOneWidget);
            }
            await tester.tap(find.text(myanmar ? 'ရောင်းရန်' : 'Sell'));
            await tester.pumpAndSettle();
          }
          final search = find.byKey(const ValueKey('shop-sale-search-field'));
          await tester.enterText(search, 'Tea');
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('shop-catalog-row:tea')));
          await tester.pumpAndSettle();
          await tester.enterText(search, '');
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          if (size.width >= 800) {
            final line = find.byKey(const ValueKey('shop-cart-line:tea'));
            expect(line, findsOneWidget);
            final scroll = find.byKey(
              const ValueKey('shop-cart-constrained-scroll'),
            );
            final visible = scroll.evaluate().isEmpty
                ? Offset.zero & size
                : tester.getRect(scroll);
            final amount = myanmar ? '၂,၅၀၀ ကျပ်' : '2,500 MMK';
            for (final label in ['Tea', myanmar ? '၁' : '1', amount]) {
              final text = find.descendant(
                of: line,
                matching: find.text(label),
              );
              expect(text, findsOneWidget);
              if (size.width == 820 && normalShell) {
                expect(text.hitTestable(), findsOneWidget, reason: label);
              }
              expect(
                inside(tester.getRect(text), visible),
                isTrue,
                reason:
                    '$label must be visible in the selected line before tender: ${tester.getRect(text)} within $visible',
              );
            }
            final summary = find.byKey(const ValueKey('shop-checkout-summary'));
            expect(summary, findsOneWidget);
            expect(inside(tester.getRect(summary), Offset.zero & size), isTrue);
            final totalLabel = find.descendant(
              of: summary,
              matching: find.text(myanmar ? 'စုစုပေါင်း' : 'Total'),
            );
            final totalAmount = find.descendant(
              of: summary,
              matching: find.text(amount),
            );
            expect(totalLabel, findsOneWidget);
            expect(totalAmount, findsOneWidget);
            if (size.width == 820 && normalShell) {
              expect(totalLabel.hitTestable(), findsOneWidget);
              expect(totalAmount.hitTestable(), findsOneWidget);
            }
            final wallet = find.text(
              myanmar ? 'မိုဘိုင်းငွေပေးချေမှု' : 'Mobile money',
            );
            expect(wallet, findsOneWidget);
            expect(inside(tester.getRect(wallet), Offset.zero & size), isTrue);
          }
          final cashLabel = myanmar ? 'ငွေသား' : 'Cash sale';
          if (size.width == 820) {
            final immediateCash = find.text(cashLabel);
            expect(immediateCash, findsOneWidget);
            expect(
              inside(tester.getRect(immediateCash), Offset.zero & size),
              isTrue,
            );
            expect(immediateCash.hitTestable(), findsOneWidget);
          }
          if (find.text(cashLabel).evaluate().isEmpty) {
            await tester.tap(find.bySemanticsIdentifier('shop.cart.review'));
            await tester.pumpAndSettle();
          }
          final cash = find.text(cashLabel);
          expect(cash, findsOneWidget);
          expect(inside(tester.getRect(cash), Offset.zero & size), isTrue);
          expect(cash.hitTestable(), findsOneWidget);
          await tester.tap(cash);
          await tester.pumpAndSettle();
          expect(
            find.text(myanmar ? 'ငွေသားရပြီလား။' : 'Cash received?'),
            findsOneWidget,
          );
          await tester.tap(find.text(myanmar ? 'အတည်ပြုရန်' : 'Complete sale'));
          await tester.pumpAndSettle();
          final receipt = (await database.readRecentSales()).single;
          expect(receipt.totalMmk, 2500);
          expect(await database.countSales(), 1);
          expect(
            (await database.readActiveProducts())
                .singleWhere((p) => p.id == 'tea')
                .onHand,
            2,
          );
          expect(
            find.byKey(ValueKey('shop-sale-completion:${receipt.id}')),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(const ValueKey('shop-sale-completion-view')),
          );
          await tester.pumpAndSettle();
          expect(find.text(receipt.id), findsOneWidget);
          expect(await database.countSales(), 1);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );
  }
}
