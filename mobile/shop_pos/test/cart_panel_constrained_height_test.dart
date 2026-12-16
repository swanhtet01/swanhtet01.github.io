import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/main.dart';
import 'package:supermega_shop/shop_copy.dart';
import 'package:supermega_shop/shop_database.dart';

Future<List<FlutterErrorDetails>> _captureFlutterErrors(
  Future<void> Function() action,
) async {
  final previous = FlutterError.onError;
  if (previous == null) {
    throw StateError('Flutter test error handler missing');
  }
  final errors = <FlutterErrorDetails>[];
  FlutterError.onError = (details) {
    errors.add(details);
    previous(details);
  };
  try {
    await action();
  } finally {
    FlutterError.onError = previous;
  }
  return errors;
}

Future<void> _loadBundledShopFonts(WidgetTester tester) async {
  final loaded = await tester.runAsync<String>(() async {
    final inter = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter/Inter-Variable.ttf'));
    final myanmar = FontLoader('NotoSansMyanmar')
      ..addFont(
        rootBundle.load(
          'assets/fonts/NotoSansMyanmar/NotoSansMyanmar-Variable.ttf',
        ),
      );
    final myanmarUi = FontLoader('NotoSansMyanmarUI')
      ..addFont(
        rootBundle.load(
          'assets/fonts/NotoSansMyanmarUI/NotoSansMyanmarUI-Regular.ttf',
        ),
      )
      ..addFont(
        rootBundle.load(
          'assets/fonts/NotoSansMyanmarUI/NotoSansMyanmarUI-SemiBold.ttf',
        ),
      )
      ..addFont(
        rootBundle.load(
          'assets/fonts/NotoSansMyanmarUI/NotoSansMyanmarUI-Bold.ttf',
        ),
      );
    await Future.wait<void>([inter.load(), myanmar.load(), myanmarUi.load()]);
    return 'bundled-fonts-loaded';
  });
  expect(tester.takeException(), isNull);
  expect(loaded, 'bundled-fonts-loaded');
}

Future<String> _seedMemberCard(ShopDatabase database) async {
  final token =
      'SMC1.${base64Url.encode(List<int>.generate(32, (index) => index + 1)).replaceAll('=', '')}';
  final digest = await Sha256().hash(
    utf8.encode('supermega.shop.member-card.lookup.v1\u0000$token'),
  );
  final tokenDigest = digest.bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  final storeRef = await database.readStoreRef();
  const memberId = 'mem_11111111111111111111111111111111';
  const now = 1_800_000_000_000;
  await database.customInsert(
    'INSERT INTO shop_members '
    '(id, store_ref, display_code, status, created_at_millis, updated_at_millis) '
    'VALUES (?, ?, ?, ?, ?, ?)',
    variables: [
      const Variable<String>(memberId),
      Variable<String>(storeRef),
      const Variable<String>('00001234'),
      const Variable<String>('active'),
      const Variable<int>(now),
      const Variable<int>(now),
    ],
  );
  await database.customInsert(
    'INSERT INTO shop_member_cards '
    '(token_digest, member_id, revision, state, issued_at_millis, retired_at_millis) '
    'VALUES (?, ?, 1, ?, ?, NULL)',
    variables: [
      Variable<String>(tokenDigest),
      const Variable<String>(memberId),
      const Variable<String>('active'),
      const Variable<int>(now),
    ],
  );
  return token;
}

void main() {
  testWidgets('landscape split basket scrolls under 420dp simulated IME', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(2560, 1600);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _loadBundledShopFonts(tester);

    const settleStep = Duration(milliseconds: 100);
    const settleLimit = Duration(seconds: 5);
    Future<void> settle() => tester.pumpAndSettle(
      settleStep,
      EnginePhase.sendSemanticsUpdate,
      settleLimit,
    );

    final database = ShopDatabase(NativeDatabase.memory());
    final originalInsets = tester.view.viewInsets;
    try {
      await database.addProduct(
        id: 'tea',
        name: 'Tea',
        priceMmk: 2500,
        openingStock: 2,
      );
      await tester.pumpWidget(
        ShopApp(
          testOnlyAllowMissingRuntimeScope: true,
          initialCounter: true,
          database: database,
          authClient: null,
          apiBaseUrl: 'https://app.supermega.dev',
          initialMyanmar: true,
        ),
      );
      await settle();
      final addTea = find.byKey(const ValueKey('shop-add-affordance:tea'));
      await tester.ensureVisible(addTea);
      await settle();
      expect(addTea.hitTestable(), findsOneWidget);
      await tester.tap(addTea);
      await settle();

      final basket = find.byKey(const ValueKey('shop-split-basket'));
      expect(basket, findsOneWidget);
      expect(
        find.descendant(
          of: basket,
          matching: find.byKey(const ValueKey('shop-cart-constrained-scroll')),
        ),
        findsNothing,
        reason: 'The full-height tablet basket must keep its normal layout.',
      );
      final cash = find.widgetWithText(FilledButton, 'ငွေသား');
      expect(cash.hitTestable(), findsOneWidget);
      expect(tester.getSize(cash).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(cash);
      await settle();
      expect(find.text('ငွေသားရပြီလား။'), findsOneWidget);
      expect(tester.takeException(), isNull);

      tester.view.viewInsets = const FakeViewPadding(bottom: 840);
      await settle();
      final cashInput = find.byKey(const ValueKey('shop-cash-given'));
      EditableText cashEditable() => tester.widget<EditableText>(
        find.descendant(of: cashInput, matching: find.byType(EditableText)),
      );
      await tester.enterText(cashInput, '2000');
      await settle();
      expect(cashEditable().focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(
        find.text('ပေးထားသော ငွေသားမှာ ကျသင့်ငွေထက် နည်းပါသည်။'),
        findsOneWidget,
      );
      final cashField = tester.widget<TextField>(cashInput);
      cashField.onChanged!('2500');
      cashField.onChanged!('2000');
      await settle();
      expect(cashEditable().focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'အတည်ပြုရန်'),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(cashInput, '2500');
      await settle();
      expect(find.byKey(const ValueKey('shop-cash-change')), findsOneWidget);

      final observedBoundaryErrors = await _captureFlutterErrors(() async {
        // Reproduce the exact 382.5dp outer basket height observed on the
        // installed MY-first tablet run. The panel's 18dp top and bottom
        // padding leave only 346.5dp for its content at this boundary.
        tester.view.viewInsets = const FakeViewPadding(bottom: 643);
        await settle();
      });
      expect(tester.getSize(basket).height, closeTo(382.5, 0.01));
      expect(
        observedBoundaryErrors.where(
          (details) =>
              details.exception.toString().contains('RenderFlex overflowed'),
        ),
        isEmpty,
      );
      final observedBoundaryScroll = find.descendant(
        of: basket,
        matching: find.byKey(const ValueKey('shop-cart-constrained-scroll')),
      );
      expect(observedBoundaryScroll, findsOneWidget);
      final observedBoundaryConfirm = find.widgetWithText(
        FilledButton,
        'အတည်ပြုရန်',
      );
      expect(observedBoundaryConfirm.hitTestable(), findsOneWidget);
      expect(
        tester.getSize(observedBoundaryConfirm).shortestSide,
        greaterThanOrEqualTo(48),
      );
      expect(await database.countSales(), 0);
      expect((await database.readActiveProducts()).single.onHand, 2);

      final reported = await _captureFlutterErrors(() async {
        // TestFlutterView uses physical pixels. Reproduce the brief 18dp
        // dialog constraint observed while the Android IME resized the
        // 800dp landscape viewport, then settle at the measured 420dp inset.
        tester.view.viewInsets = const FakeViewPadding(bottom: 1468);
        await tester.pump(const Duration(milliseconds: 100));
        final appScaffold = find.ancestor(
          of: find.byKey(const ValueKey('shop-split-catalog')),
          matching: find.byType(Scaffold),
        );
        expect(appScaffold, findsOneWidget);
        final mediaQuery = MediaQuery.of(tester.element(appScaffold));
        expect(mediaQuery.viewInsets.bottom, closeTo(734, 0.01));
        expect(
          mediaQuery.size.height - mediaQuery.viewInsets.bottom - 48,
          closeTo(18, 0.01),
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 840);
        await settle();
      });
      expect(
        reported.where(
          (details) =>
              details.exception.toString().contains('RenderFlex overflowed'),
        ),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(cashEditable().focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isFalse);

      final shortScroll = find.descendant(
        of: basket,
        matching: find.byKey(const ValueKey('shop-cart-constrained-scroll')),
      );
      expect(shortScroll, findsOneWidget);
      expect(tester.getSize(shortScroll).height, greaterThanOrEqualTo(48));
      expect(
        find.descendant(of: shortScroll, matching: find.text('လက်ရှိအရောင်း')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: shortScroll,
          matching: find.byKey(const ValueKey('shop-checkout-summary')),
        ),
        findsOneWidget,
      );
      final confirm = find.widgetWithText(FilledButton, 'အတည်ပြုရန်');
      expect(confirm.hitTestable(), findsOneWidget);
      expect(tester.getSize(confirm).shortestSide, greaterThanOrEqualTo(48));
      expect(tester.view.viewInsets.bottom, 840);
      final appScaffold = find.ancestor(
        of: find.byKey(const ValueKey('shop-split-catalog')),
        matching: find.byType(Scaffold),
      );
      expect(appScaffold, findsOneWidget);
      expect(
        MediaQuery.viewInsetsOf(tester.element(appScaffold)).bottom,
        closeTo(420, 0.01),
      );
      expect(await database.countSales(), 0);
      expect((await database.readActiveProducts()).single.onHand, 2);
    } finally {
      try {
        tester.view.viewInsets = originalInsets;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
      } finally {
        await database.close();
      }
    }
  });

  for (final scenario in [
    (width: 820.0, myanmar: false, count: 3),
    (width: 820.0, myanmar: true, count: 3),
    (width: 1200.0, myanmar: false, count: 3),
    (width: 1200.0, myanmar: true, count: 3),
    (width: 820.0, myanmar: false, count: 1),
  ]) {
    testWidgets(
      'short landscape ${scenario.width.toInt()} ${scenario.myanmar ? 'MY' : 'EN'} keeps tender visible for ${scenario.count} items',
      (tester) async {
        tester.view.physicalSize = Size(scenario.width * 2, 960);
        tester.view.devicePixelRatio = 2;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _loadBundledShopFonts(tester);
        Future<void> settle() => tester.pumpAndSettle(
          const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 5),
        );

        final database = ShopDatabase(NativeDatabase.memory());
        final items = ['tea', 'rice', 'water'].take(scenario.count).toList();
        String nameFor(String id) => scenario.myanmar && id == 'rice'
            ? 'ရှမ်းပြည်နယ် ဆန်မွှေး ၅ ကီလိုဂရမ်'
            : id;
        try {
          for (final id in items) {
            await database.addProduct(
              id: id,
              name: nameFor(id),
              priceMmk: 2500,
              openingStock: 3,
            );
          }
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              initialMyanmar: scenario.myanmar,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
            ),
          );
          await settle();
          final search = find.byKey(const ValueKey('shop-sale-search-field'));
          for (final id in items) {
            await tester.enterText(search, nameFor(id));
            await settle();
            final add = find.byKey(ValueKey('shop-add-affordance:$id'));
            expect(add, findsOneWidget);
            await tester.tap(add);
            await settle();
            await tester.enterText(search, '');
            await settle();
          }

          final basket = find.byKey(const ValueKey('shop-split-basket'));
          expect(basket, findsOneWidget);
          final total = find.descendant(
            of: basket,
            matching: find.text(scenario.myanmar ? 'စုစုပေါင်း' : 'Total'),
          );
          final cash = find.descendant(
            of: basket,
            matching: find.widgetWithText(
              FilledButton,
              scenario.myanmar ? 'ငွေသား' : 'Cash sale',
            ),
          );
          final scroll = find.descendant(
            of: basket,
            matching: find.byKey(
              const ValueKey('shop-cart-constrained-scroll'),
            ),
          );
          expect(scroll, findsOneWidget);
          expect(total.hitTestable(), findsOneWidget);
          expect(cash.hitTestable(), findsOneWidget);
          expect(
            find.descendant(
              of: scroll,
              matching: find.byKey(const ValueKey('shop-checkout-summary')),
            ),
            findsNothing,
          );
          if (scenario.count == 3) {
            final middle = find.byKey(const ValueKey('shop-cart-line:rice'));
            await tester.ensureVisible(middle);
            await settle();
            final name = find.descendant(
              of: middle,
              matching: find.text(nameFor('rice')),
            );
            final lineAmount = find.descendant(
              of: middle,
              matching: find.byKey(const ValueKey('shop-cart-line-total:rice')),
            );
            expect(lineAmount, findsOneWidget);
            expect(
              (tester.getTopLeft(name).dy - tester.getTopLeft(lineAmount).dy)
                  .abs(),
              lessThan(30),
            );
            expect(
              tester.getTopLeft(lineAmount).dx,
              greaterThan(tester.getTopLeft(name).dx),
            );
            final addOne = find.descendant(
              of: middle,
              matching: find.byTooltip(
                scenario.myanmar ? 'တစ်ခုထပ်ထည့်ရန်' : 'Add one',
              ),
            );
            expect(
              tester.getTopLeft(addOne).dy,
              greaterThan(tester.getTopLeft(lineAmount).dy),
            );
            expect(
              tester.getSize(addOne).shortestSide,
              greaterThanOrEqualTo(48),
            );
            await tester.ensureVisible(addOne);
            await settle();
            expect(addOne.hitTestable(), findsOneWidget);
            await tester.tap(addOne);
            await settle();
            expect(
              find.descendant(
                of: middle,
                matching: find.text(shopMmk(5000, myanmar: scenario.myanmar)),
              ),
              findsOneWidget,
            );
            expect(
              find
                  .descendant(
                    of: basket,
                    matching: find.text(
                      shopMmk(10000, myanmar: scenario.myanmar),
                    ),
                  )
                  .hitTestable(),
              findsOneWidget,
            );
            final removeOne = find.descendant(
              of: middle,
              matching: find.byTooltip(
                scenario.myanmar ? 'တစ်ခုလျှော့ရန်' : 'Remove one',
              ),
            );
            await tester.ensureVisible(removeOne);
            await settle();
            expect(removeOne.hitTestable(), findsOneWidget);
            await tester.tap(removeOne);
            await settle();
            await tester.drag(scroll, const Offset(0, -80));
            await settle();
            expect(total.hitTestable(), findsOneWidget);
            expect(cash.hitTestable(), findsOneWidget);
          }
          expect(tester.takeException(), isNull);

          if (scenario.width == 820 &&
              !scenario.myanmar &&
              scenario.count == 3) {
            await tester.tap(cash);
            await settle();
            expect(find.text('Cash received?'), findsOneWidget);
            await tester.enterText(
              find.byKey(const ValueKey('shop-cash-given')),
              '7500',
            );
            await settle();
            await tester.tap(
              find.widgetWithText(FilledButton, 'Complete sale'),
            );
            await settle();
            expect(await database.countSales(), 1);
            expect(
              (await database.readActiveProducts()).map((item) => item.onHand),
              everyElement(2),
            );
            expect(
              find.byKey(const ValueKey('shop-sale-completion-view')),
              findsOneWidget,
            );
          }
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );
  }

  for (final scenario in [
    (height: 380.0, scale: 1.3, myanmar: false, member: false),
    (height: 430.0, scale: 1.3, myanmar: true, member: false),
    (height: 480.0, scale: 2.0, myanmar: true, member: false),
    (height: 480.0, scale: 1.3, myanmar: true, member: true),
  ]) {
    testWidgets(
      'short basket falls back to whole-panel scroll at ${scenario.height.toInt()}dp, ${scenario.scale}x, member=${scenario.member}',
      (tester) async {
        tester.view.physicalSize = Size(1640, scenario.height * 2);
        tester.view.devicePixelRatio = 2;
        tester.platformDispatcher.textScaleFactorTestValue = scenario.scale;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _loadBundledShopFonts(tester);
        Future<void> settle() => tester.pumpAndSettle(
          const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 5),
        );
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          final memberToken = scenario.member
              ? await _seedMemberCard(database)
              : null;
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 3,
          );
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              initialMyanmar: scenario.myanmar,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
            ),
          );
          await settle();
          final add = find.byKey(const ValueKey('shop-add-affordance:tea'));
          await tester.ensureVisible(add);
          await tester.tap(add);
          await settle();
          final basket = find.byKey(const ValueKey('shop-split-basket'));
          final scroll = find.descendant(
            of: basket,
            matching: find.byKey(
              const ValueKey('shop-cart-constrained-scroll'),
            ),
          );
          expect(scroll, findsOneWidget);
          if (scenario.member) {
            final selector = find.byKey(
              const ValueKey('shop-select-member-card'),
            );
            await tester.ensureVisible(selector);
            await tester.tap(selector);
            await settle();
            await tester.enterText(
              find.byKey(const ValueKey('shop-member-card-input')),
              memberToken!,
            );
            await tester.tap(
              find.byKey(const ValueKey('shop-member-card-apply')),
            );
            await settle();
            expect(
              find.byKey(const ValueKey('shop-selected-member-card')),
              findsOneWidget,
            );
          }
          expect(
            find.descendant(
              of: scroll,
              matching: find.byKey(const ValueKey('shop-checkout-summary')),
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          final cash = find.descendant(
            of: basket,
            matching: find.widgetWithText(
              FilledButton,
              scenario.myanmar ? 'ငွေသား' : 'Cash sale',
            ),
          );
          await tester.ensureVisible(cash);
          await settle();
          expect(cash.hitTestable(), findsOneWidget);
          expect(await database.countSales(), 0);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );
  }

  for (final scenario in [
    (width: 390.0, height: 844.0, scale: 1.3, myanmar: false),
    (width: 390.0, height: 844.0, scale: 1.3, myanmar: true),
    (width: 320.0, height: 800.0, scale: 1.5, myanmar: true),
  ]) {
    testWidgets(
      'phone sale sheet closes without clearing a ${scenario.width.toInt()}dp ${scenario.myanmar ? 'MY' : 'EN'} cart',
      (tester) async {
        final myanmar = scenario.myanmar;
        tester.view.physicalSize = Size(
          scenario.width * 2,
          scenario.height * 2,
        );
        tester.view.devicePixelRatio = 2;
        tester.platformDispatcher.textScaleFactorTestValue = scenario.scale;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _loadBundledShopFonts(tester);
        Future<void> settle() => tester.pumpAndSettle(
          const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 5),
        );
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 3,
          );
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              initialMyanmar: myanmar,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
            ),
          );
          await settle();
          await tester.tap(
            find.byKey(const ValueKey('shop-add-affordance:tea')),
          );
          await settle();
          final review = find.textContaining(
            myanmar ? 'အရောင်းစစ်ရန်' : 'Review sale',
          );
          await tester.tap(review);
          await settle();
          expect(find.byKey(const ValueKey('shop-cart-sheet')), findsOneWidget);
          final close = find.byKey(const ValueKey('shop-close-cart-sheet'));
          expect(close.hitTestable(), findsOneWidget);
          expect(tester.getSize(close).shortestSide, greaterThanOrEqualTo(48));
          await tester.tap(close);
          await settle();
          expect(find.byKey(const ValueKey('shop-cart-sheet')), findsNothing);
          expect(review, findsOneWidget);
          expect(await database.countSales(), 0);
          expect((await database.readActiveProducts()).single.onHand, 3);
          await tester.tap(review);
          await settle();
          expect(find.byKey(const ValueKey('shop-cart-sheet')), findsOneWidget);
          expect(find.text('Tea'), findsWidgets);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );
  }
}
