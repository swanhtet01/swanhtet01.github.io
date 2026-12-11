import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supermega_shop/main.dart';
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
}
