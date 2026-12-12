import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' as foundation;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' as rendering;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' as widgets;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:supermega_shop/main.dart' as shop;
import 'package:supermega_shop/shop_copy.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_runtime_profile.dart';
import 'package:supermega_shop/shop_runtime_scope.dart';

const _tabletProfileId = String.fromEnvironment('SHOP_AVD_PROFILE_ID');

const _locale = String.fromEnvironment(
  'SHOP_FIRST_SALE_LOCALE',
  defaultValue: 'en',
);

const _tabletRenderFlexPrefix = 'SUPERMEGA_TABLET_RENDER_FLEX_V1:';
const _cashPathObservationPrefix = 'SUPERMEGA_CASH_PATH_OBSERVATION_V1:';
const _tabletRenderFlexNodeLimit = 16;
const _tabletRenderFlexAncestorLimit = 8;
const _tabletRenderFlexRecordLimit = 2048;
const _tabletRenderFlexDimensionLimit = 32768.0;

Map<String, Object?> _tabletRenderFlexStatus(String status) =>
    <String, Object?>{'status': status};

int? _boundedMilliDp(double value) {
  if (!value.isFinite || value < 0 || value > _tabletRenderFlexDimensionLimit) {
    return null;
  }
  return (value * 1000).round();
}

Map<String, Object>? _boundedMaximum(double value) {
  if (value == double.infinity) {
    return <String, Object>{'kind': 'unbounded'};
  }
  final milliDp = _boundedMilliDp(value);
  if (milliDp == null) {
    return null;
  }
  return <String, Object>{'kind': 'finite', 'milliDp': milliDp};
}

String _renderAlias(rendering.RenderObject value) {
  if (value is rendering.RenderFlex) return 'flex';
  if (value is rendering.RenderPadding) return 'padding';
  if (value is rendering.RenderConstrainedBox) return 'constrainedBox';
  if (value is rendering.RenderPositionedBox) return 'positionedBox';
  if (value is rendering.RenderDecoratedBox) return 'decoratedBox';
  if (value is rendering.RenderWrap) return 'wrap';
  if (value is rendering.RenderStack) return 'stack';
  if (value is rendering.RenderBox) return 'box';
  return 'renderObject';
}

String? _widgetAlias(rendering.RenderObject renderObject) {
  final creator = renderObject.debugCreator;
  if (creator is! widgets.DebugCreator) return null;
  if (!identical(creator.element.renderObject, renderObject)) {
    throw StateError('debug_creator_identity_invalid');
  }
  final widget = creator.element.widget;
  if (widget is widgets.Row) return 'row';
  if (widget is widgets.Column) return 'column';
  if (widget is widgets.Flex) return 'flex';
  if (widget is widgets.Padding) return 'padding';
  if (widget is widgets.SizedBox) return 'sizedBox';
  if (widget is widgets.ConstrainedBox) return 'constrainedBox';
  if (widget is widgets.DecoratedBox) return 'decoratedBox';
  if (widget is widgets.Center) return 'center';
  if (widget is widgets.Align) return 'align';
  if (widget is widgets.Wrap) return 'wrap';
  if (widget is widgets.Stack) return 'stack';
  if (widget is widgets.ListView) return 'listView';
  if (widget is widgets.SingleChildScrollView) return 'singleChildScrollView';
  if (widget is widgets.Semantics) return 'semantics';
  if (widget is widgets.SafeArea) return 'safeArea';
  return null;
}

@foundation.visibleForTesting
Map<String, Object?> collectTabletRenderFlexDiagnosticForTesting(
  foundation.FlutterErrorDetails details,
) {
  final collector = details.informationCollector;
  if (collector == null) {
    return _tabletRenderFlexStatus('collector_unavailable');
  }
  rendering.RenderFlex? renderFlex;
  var nodeCount = 0;
  try {
    final nodes = collector();
    for (final node in nodes) {
      nodeCount += 1;
      if (nodeCount > _tabletRenderFlexNodeLimit) {
        return _tabletRenderFlexStatus('node_limit');
      }
      final value = node.value;
      if (value is rendering.RenderFlex) {
        if (renderFlex != null) {
          return _tabletRenderFlexStatus('render_flex_ambiguous');
        }
        renderFlex = value;
      }
    }
  } catch (_) {
    return _tabletRenderFlexStatus('collector_error');
  }
  if (renderFlex == null) {
    return _tabletRenderFlexStatus('render_flex_missing');
  }

  try {
    if (!renderFlex.hasSize) {
      return _tabletRenderFlexStatus('geometry_invalid');
    }
    final constraints = renderFlex.constraints;
    final size = renderFlex.size;
    final minWidth = _boundedMilliDp(constraints.minWidth);
    final minHeight = _boundedMilliDp(constraints.minHeight);
    final maxWidth = _boundedMaximum(constraints.maxWidth);
    final maxHeight = _boundedMaximum(constraints.maxHeight);
    final width = _boundedMilliDp(size.width);
    final height = _boundedMilliDp(size.height);
    if (!constraints.isNormalized ||
        minWidth == null ||
        minHeight == null ||
        maxWidth == null ||
        maxHeight == null ||
        width == null ||
        height == null ||
        !constraints.isSatisfiedBy(size)) {
      return _tabletRenderFlexStatus('geometry_invalid');
    }

    final seen = HashSet<rendering.RenderObject>.identity()..add(renderFlex);
    final ancestors = <Map<String, Object>>[];
    var ancestor = renderFlex.parent;
    while (ancestor != null &&
        ancestors.length < _tabletRenderFlexAncestorLimit) {
      if (!seen.add(ancestor)) {
        return _tabletRenderFlexStatus('ancestry_invalid');
      }
      final entry = <String, Object>{'render': _renderAlias(ancestor)};
      final widgetAlias = _widgetAlias(ancestor);
      if (widgetAlias != null) entry['widget'] = widgetAlias;
      ancestors.add(entry);
      ancestor = ancestor.parent;
    }
    if (ancestor != null && seen.contains(ancestor)) {
      return _tabletRenderFlexStatus('ancestry_invalid');
    }

    final result = <String, Object?>{
      'status': 'captured',
      'axis': renderFlex.direction == Axis.horizontal
          ? 'horizontal'
          : 'vertical',
      'constraints': <String, Object>{
        'minWidthMilliDp': minWidth,
        'maxWidth': maxWidth,
        'minHeightMilliDp': minHeight,
        'maxHeight': maxHeight,
      },
      'size': <String, Object>{'widthMilliDp': width, 'heightMilliDp': height},
      'ancestors': ancestors,
      'ancestorsTruncated': ancestor != null,
    };
    final widgetAlias = _widgetAlias(renderFlex);
    if (widgetAlias != null) result['widget'] = widgetAlias;
    final encoded = utf8.encode(jsonEncode(result));
    if (encoded.length > _tabletRenderFlexRecordLimit ||
        encoded.any((value) => value > 0x7f)) {
      return _tabletRenderFlexStatus('geometry_invalid');
    }
    return result;
  } catch (_) {
    return _tabletRenderFlexStatus('ancestry_invalid');
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('synthetic QA first product and cash sale persist ($_locale)', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final originalFlutterErrorHandler = foundation.FlutterError.onError;
    if (originalFlutterErrorHandler == null) {
      semantics.dispose();
      throw StateError('flutter_error_handler_unavailable');
    }
    var cashRenderFlexArmed = false;
    var cashRenderFlexAttempted = false;
    var cashRenderFlexEmitted = false;
    Map<String, Object?>? cashRenderFlexRecord;
    void emitCashRenderFlexRecord() {
      if (cashRenderFlexEmitted) return;
      final record = cashRenderFlexRecord;
      if (record == null) return;
      cashRenderFlexEmitted = true;
      debugPrint('$_tabletRenderFlexPrefix${jsonEncode(record)}');
    }

    late final foundation.FlutterExceptionHandler cashFlutterErrorHandler;
    cashFlutterErrorHandler = (details) {
      try {
        if (cashRenderFlexArmed &&
            details.library == 'rendering library' &&
            details.exception is foundation.FlutterError) {
          if (cashRenderFlexAttempted) {
            cashRenderFlexRecord = _tabletRenderFlexStatus('record_ambiguous');
          } else {
            cashRenderFlexAttempted = true;
            cashRenderFlexRecord = collectTabletRenderFlexDiagnosticForTesting(
              details,
            );
          }
        }
      } catch (_) {
        cashRenderFlexRecord = _tabletRenderFlexStatus('collector_error');
      } finally {
        originalFlutterErrorHandler(details);
      }
    };
    foundation.FlutterError.onError = cashFlutterErrorHandler;
    try {
      final myanmar = _locale == 'my';
      var explicitTapCalls = 0;
      var textEntryCalls = 0;
      void expectNoFlutterException(String stage) {
        expect(
          const <String>{
            'setup_portrait',
            'catalog_ready',
            'portrait_basket',
            'basket_landscape',
            'cash_dialog',
            'sale_completion',
            'saved_receipt',
          }.contains(stage),
          isTrue,
        );
        final error = tester.takeException();
        if (error != null) {
          // Fixed type labels only. Never serialize the exception or its stack.
          final category = error is foundation.FlutterError
              ? 'flutter_error'
              : error is MissingPluginException
              ? 'missing_plugin'
              : error is PlatformException
              ? 'platform_exception'
              : error is StateError
              ? 'state_error'
              : error is ArgumentError
              ? 'argument_error'
              : error is TypeError
              ? 'type_error'
              : error is AssertionError
              ? 'assertion_error'
              : 'unknown';
          debugPrint(
            'SUPERMEGA_TABLET_EXCEPTION_V1:'
            '${jsonEncode(<String, String>{'stage': stage, 'category': category})}',
          );
        }
        expect(
          error,
          isNull,
          reason: 'Unexpected Flutter exception at $stage.',
        );
      }

      Future<void> waitFor(Finder finder) async {
        final waiting = Stopwatch()..start();
        while (finder.evaluate().length != 1 &&
            waiting.elapsed < const Duration(seconds: 20)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(finder, findsOneWidget);
      }

      Future<void> tapOnce(Finder finder) async {
        await waitFor(finder);
        await tester.ensureVisible(finder);
        await tester.pump();
        final target = finder.hitTestable();
        await waitFor(target);
        await tester.tap(target);
        explicitTapCalls += 1;
        await tester.pump();
      }

      Future<void> tapId(String id) => tapOnce(find.bySemanticsIdentifier(id));

      Map<String, Object> viewportSnapshot(
        Finder anchor, {
        bool rawViewInsets = false,
      }) {
        final context = tester.element(anchor);
        final media = MediaQuery.of(context);
        final view = View.of(context);
        // Dialog removes viewInsets for descendants. OS IME evidence must use
        // raw view metrics, converted from physical pixels to logical pixels.
        final insets = rawViewInsets
            ? EdgeInsets.fromViewPadding(view.viewInsets, view.devicePixelRatio)
            : media.viewInsets;
        return <String, Object>{
          'physicalWidth': view.physicalSize.width.round(),
          'physicalHeight': view.physicalSize.height.round(),
          'logicalWidth': media.size.width,
          'logicalHeight': media.size.height,
          'devicePixelRatio': media.devicePixelRatio,
          'paddingLeft': media.padding.left,
          'paddingTop': media.padding.top,
          'paddingRight': media.padding.right,
          'paddingBottom': media.padding.bottom,
          'viewPaddingLeft': media.viewPadding.left,
          'viewPaddingTop': media.viewPadding.top,
          'viewPaddingRight': media.viewPadding.right,
          'viewPaddingBottom': media.viewPadding.bottom,
          'viewInsetsLeft': insets.left,
          'viewInsetsTop': insets.top,
          'viewInsetsRight': insets.right,
          'viewInsetsBottom': insets.bottom,
          'textScaleAt14': media.textScaler.scale(14),
        };
      }

      Future<Map<String, Object>> waitForOrientation(
        Finder anchor, {
        required bool landscape,
        bool reportSetupViewport = false,
      }) async {
        final waiting = Stopwatch()..start();
        var snapshot = viewportSnapshot(anchor);
        // Orientation may be reported before the app window finishes resizing.
        // Keep the existing tablet thresholds inside the bounded wait as well.
        bool matches(Map<String, Object> value) {
          final width = value['logicalWidth']! as num;
          final height = value['logicalHeight']! as num;
          return width.isFinite &&
              height.isFinite &&
              (landscape
                  ? width > height && width >= 700 && height >= 600
                  : height > width && width >= 600 && height >= 700);
        }

        while (!matches(snapshot) &&
            waiting.elapsed < const Duration(seconds: 20)) {
          await tester.pump(const Duration(milliseconds: 100));
          snapshot = viewportSnapshot(anchor);
        }
        if (reportSetupViewport) {
          debugPrint(
            'SUPERMEGA_TABLET_VIEWPORT_V1:'
            '${jsonEncode(<String, Object>{
              'stage': 'setup_portrait',
              for (final key in const <String>['physicalWidth', 'physicalHeight', 'logicalWidth', 'logicalHeight', 'devicePixelRatio', 'textScaleAt14']) key: snapshot[key]!,
            })}',
          );
        }
        expect(
          matches(snapshot),
          isTrue,
          reason:
              'Requested orientation did not reach a tablet-sized app view.',
        );
        return snapshot;
      }

      double expect48DpTarget(Finder finder) {
        final target = finder.hitTestable();
        expect(target, findsOneWidget);
        final size = tester.getSize(target);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
        return size.width < size.height ? size.width : size.height;
      }

      Future<Map<String, int>> readPreSaleState(
        String productId,
        Directory documentsRoot,
      ) async {
        final database = ShopDatabase.inPrivateDocuments(documentsRoot);
        try {
          await database.verifyReadyForUse();
          final product = (await database.readActiveProducts()).singleWhere(
            (row) => row.id == productId,
          );
          return <String, int>{
            'sales': await database.countSales(),
            'receipts': (await database.readRecentSales()).length,
            'stock': product.onHand,
          };
        } finally {
          await database.close();
        }
      }

      String cashImeStatus() =>
          tester.view.viewInsets.bottom > 0 ? 'observed' : 'expired';

      String cashDialogStatus() =>
          find.byType(AlertDialog).evaluate().isEmpty ? 'absent' : 'present';

      String cashBusinessEffect(
        Map<String, int> observed,
        Map<String, int> baseline,
      ) =>
          observed['sales'] == baseline['sales'] &&
              observed['receipts'] == baseline['receipts'] &&
              observed['stock'] == baseline['stock']
          ? 'unchanged'
          : 'changed';

      Future<String> waitForBasketLayout() async {
        final splitBasket = find.byKey(const ValueKey('shop-split-basket'));
        final reviewAction = find.bySemanticsIdentifier('shop.cart.review');
        final waiting = Stopwatch()..start();
        var splitCount = splitBasket.evaluate().length;
        var reviewCount = reviewAction.evaluate().length;
        while (splitCount + reviewCount != 1 &&
            waiting.elapsed < const Duration(seconds: 20)) {
          await tester.pump(const Duration(milliseconds: 100));
          splitCount = splitBasket.evaluate().length;
          reviewCount = reviewAction.evaluate().length;
        }
        expect(splitCount + reviewCount, 1);
        return splitCount == 1 ? 'split' : 'compact';
      }

      Future<Map<String, Object?>> inspectBasket(String layout) async {
        final splitBasket = find.byKey(const ValueKey('shop-split-basket'));
        final compactSheet = find.byKey(const ValueKey('shop-cart-sheet'));
        late final Finder basketRoot;
        double? reviewTargetMinDp;
        if (layout == 'split') {
          basketRoot = splitBasket;
          await waitFor(basketRoot);
          expect(compactSheet, findsNothing);
          expect(find.bySemanticsIdentifier('shop.cart.review'), findsNothing);
        } else {
          expect(layout, 'compact');
          basketRoot = compactSheet;
          if (compactSheet.evaluate().isEmpty) {
            final reviewAction = find.bySemanticsIdentifier('shop.cart.review');
            await waitFor(reviewAction);
            await tester.ensureVisible(reviewAction);
            await waitFor(reviewAction.hitTestable());
            reviewTargetMinDp = expect48DpTarget(reviewAction);
            await tapOnce(reviewAction);
          }
          await waitFor(basketRoot);
        }

        final productName = find.descendant(
          of: basketRoot,
          matching: find.text('Tea'),
        );
        await waitFor(productName);
        expect(productName, findsOneWidget);
        final quantityAndPrice = find.descendant(
          of: basketRoot,
          matching: find.text(
            '${shopMmk(2500, myanmar: myanmar)} × ${shopNumber(1, myanmar: myanmar)}',
          ),
        );
        await waitFor(quantityAndPrice);
        expect(quantityAndPrice, findsOneWidget);
        final summary = find.descendant(
          of: basketRoot,
          matching: find.byKey(const ValueKey('shop-checkout-summary')),
        );
        expect(summary, findsOneWidget);
        final total = find.descendant(
          of: summary,
          matching: find.text(shopMmk(2500, myanmar: myanmar)),
        );
        await waitFor(total);
        expect(total, findsOneWidget);

        final cashAction = find.descendant(
          of: basketRoot,
          matching: find.bySemanticsIdentifier('shop.checkout.cash'),
        );
        await waitFor(cashAction);
        await tester.ensureVisible(cashAction);
        await waitFor(cashAction.hitTestable());
        final cashTargetMinDp = expect48DpTarget(cashAction);
        return <String, Object?>{
          'layout': layout,
          'contents': <String, Object>{
            'productName': 'Tea',
            'quantity': 1,
            'totalMmk': 2500,
          },
          'reviewTargetMinDp': reviewTargetMinDp,
          'cashTargetMinDp': cashTargetMinDp,
        };
      }

      Future<void> enterById(String id, String value) async {
        final wrapper = find.bySemanticsIdentifier(id);
        await waitFor(wrapper);
        final editable = find.descendant(
          of: wrapper,
          matching: find.byType(EditableText),
        );
        expect(editable, findsOneWidget);
        await tester.ensureVisible(editable);
        await tester.enterText(editable, value);
        textEntryCalls += 1;
        await tester.pump();
      }

      expect(Platform.isAndroid, isTrue);
      expect(_tabletProfileId, 'medium_tablet');
      expect(const {'en', 'my'}, contains(_locale));

      final scope = await resolveShopRuntimeScopeForStartup();
      expect(scope.configuration.profile, ShopRuntimeProfile.syntheticQa);
      expect(
        scope.configuration.profileId,
        ShopRuntimeConfiguration.qaProfileId,
      );
      expect(
        scope.configuration.platformIdentity,
        'dev.supermega.supermega_shop.qa',
      );
      expect(scope.capabilities.managedAuth, isFalse);
      expect(scope.capabilities.connectedOrders, isFalse);
      expect(scope.capabilities.connectedSite, isFalse);
      expect(scope.capabilities.networkPrinter, isFalse);
      expect(scope.capabilities.externalFileSaving, isFalse);
      expect(
        const bool.fromEnvironment('SHOP_CONNECTED_ORDERS_ENABLED'),
        isFalse,
      );
      expect(const String.fromEnvironment('SUPABASE_URL'), isEmpty);
      expect(const String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'), isEmpty);
      expect(const String.fromEnvironment('SHOP_API_BASE_URL'), isEmpty);

      expect(
        await ShopDatabase.privateDatabaseFile(scope.documentsRoot).exists(),
        isFalse,
        reason: 'This regression requires a fresh QA data target; never reset an existing store.',
      );

      await scope.preferences.instance.setBool(
        scope.preferences.keys.localeMyanmar,
        myanmar,
      );

      final launchTimer = Stopwatch()..start();
      await shop.main();
      final startNew = find.bySemanticsIdentifier('shop.setup.start-new');
      await waitFor(startNew);
      // Defer to the disposable tablet's real display rotation. The host accepts
      // only these two fixed phase markers; measured view assertions stay below.
      await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[]);
      debugPrint('SUPERMEGA_TABLET_ROTATE_V1:setup_portrait');
      final portraitViewport = await waitForOrientation(
        startNew,
        landscape: false,
        reportSetupViewport: true,
      );
      expect(
        (portraitViewport['logicalHeight']! as num) >= 700 &&
            (portraitViewport['logicalWidth']! as num) >= 600,
        isTrue,
        reason: 'The measured portrait viewport must be tablet-sized.',
      );
      expect(
        (portraitViewport['textScaleAt14']! as num) >= 16,
        isTrue,
        reason: 'The isolated tablet must retain the enlarged-text setting.',
      );
      expectNoFlutterException('setup_portrait');
      debugPrint('SUPERMEGA_FIRST_SALE_STAGE_V1:portrait_ready');
      await tapId('shop.setup.start-new');
      debugPrint('SUPERMEGA_FIRST_SALE_STAGE_V1:setup_start_tapped');
      await tapId('shop.setup.start-new.confirm');
      debugPrint('SUPERMEGA_FIRST_SALE_STAGE_V1:setup_confirm_tapped');
      await tapOnce(find.text(shopCopy(myanmar, 'Sell', 'ရောင်းရန်')));
      debugPrint('SUPERMEGA_FIRST_SALE_STAGE_V1:sell_tapped');
      await tapId('shop.product.empty.add');
      debugPrint('SUPERMEGA_FIRST_SALE_STAGE_V1:product_add_tapped');
      await enterById('shop.product.name', 'Tea');
      await enterById('shop.product.price', '2500');
      await enterById('shop.product.stock', '3');
      await tapId('shop.product.save');
      debugPrint('SUPERMEGA_FIRST_SALE_STAGE_V1:product_save_tapped');
      await waitFor(
        find.byWidgetPredicate((widget) {
          final key = widget.key;
          return key is ValueKey<String> &&
              key.value.startsWith('shop-catalog-row:');
        }),
      );
      debugPrint('SUPERMEGA_FIRST_SALE_STAGE_V1:catalog_visible');

      expectNoFlutterException('catalog_ready');

      // Read the real UI-created row; never seed or write through this handle.
      late final String productId;
      final beforeSale = ShopDatabase.inPrivateDocuments(scope.documentsRoot);
      try {
        await beforeSale.verifyReadyForUse();
        expect(await beforeSale.countSales(), 0);
        final products = await beforeSale.readActiveProducts();
        expect(products, hasLength(1));
        expect(products.single.name, 'Tea');
        expect(products.single.onHand, 3);
        productId = products.single.id;
      } finally {
        await beforeSale.close();
      }
      debugPrint('SUPERMEGA_FIRST_SALE_STAGE_V1:product_persisted');

      final productRow = find.byKey(ValueKey('shop-catalog-row:$productId'));
      await tapOnce(productRow);
      debugPrint('SUPERMEGA_FIRST_SALE_STAGE_V1:product_selected');
      final portraitBasketViewport = await waitForOrientation(
        productRow,
        landscape: false,
      );
      expect(
        (portraitBasketViewport['logicalHeight']! as num) >= 700 &&
            (portraitBasketViewport['logicalWidth']! as num) >= 600,
        isTrue,
        reason: 'The measured portrait catalog viewport must be tablet-sized.',
      );
      expect(
        (portraitBasketViewport['textScaleAt14']! as num) >= 16,
        isTrue,
        reason: 'The portrait catalog view must retain enlarged text.',
      );
      final basketLayoutBeforeRotation = await waitForBasketLayout();
      final basketBeforeRotation = await inspectBasket(
        basketLayoutBeforeRotation,
      );
      final beforeRotation = await readPreSaleState(
        productId,
        scope.documentsRoot,
      );
      expect(beforeRotation['sales'], 0);
      expect(beforeRotation['receipts'], 0);
      expect(beforeRotation['stock'], 3);

      expectNoFlutterException('portrait_basket');
      debugPrint('SUPERMEGA_FIRST_SALE_STAGE_V1:portrait_basket_verified');

      // Close only the review sheet before rotating a compact layout. The
      // split-basket and compact-review paths are both inspected independently.
      if (basketLayoutBeforeRotation == 'compact') {
        expect(find.byKey(const ValueKey('shop-cart-sheet')), findsOneWidget);
        expect(await binding.handlePopRoute(), isTrue);
        await tester.pumpAndSettle(
          const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 20),
        );
        expect(find.byKey(const ValueKey('shop-cart-sheet')), findsNothing);
      }

      debugPrint('SUPERMEGA_TABLET_ROTATE_V1:basket_landscape');
      final landscapeViewport = await waitForOrientation(
        productRow,
        landscape: true,
      );
      debugPrint(
        'SUPERMEGA_TABLET_LANDSCAPE_VIEWPORT_V1:'
        '${jsonEncode(<String, Object>{
          'stage': 'basket_landscape',
          for (final key in const <String>['physicalWidth', 'physicalHeight', 'logicalWidth', 'logicalHeight', 'devicePixelRatio', 'textScaleAt14']) key: landscapeViewport[key]!,
        })}',
      );
      final basketLayoutAfterRotation = await waitForBasketLayout();
      final basketAfterRotation = await inspectBasket(
        basketLayoutAfterRotation,
      );
      final afterRotation = await readPreSaleState(
        productId,
        scope.documentsRoot,
      );
      expect(afterRotation['sales'], beforeRotation['sales']);
      expect(afterRotation['receipts'], beforeRotation['receipts']);
      expect(afterRotation['stock'], beforeRotation['stock']);
      expect(afterRotation['sales'], 0);
      expect(afterRotation['receipts'], 0);
      expect(afterRotation['stock'], 3);
      expect(
        basketAfterRotation['contents'],
        basketBeforeRotation['contents'],
        reason:
            'The visible basket must retain Tea, quantity 1, total 2,500 MMK.',
      );
      expectNoFlutterException('basket_landscape');
      expect(
        (landscapeViewport['logicalWidth']! as num) >= 700 &&
            (landscapeViewport['logicalHeight']! as num) >= 600,
        isTrue,
        reason: 'The measured landscape viewport must be tablet-sized.',
      );
      expect(
        (landscapeViewport['textScaleAt14']! as num) >= 16,
        isTrue,
        reason: 'The measured landscape view must retain enlarged text.',
      );

      final reviewTargetMinDpBeforeRotation =
          basketBeforeRotation['reviewTargetMinDp'] as double?;
      final reviewTargetMinDpAfterRotation =
          basketAfterRotation['reviewTargetMinDp'] as double?;
      final cashTargetMinDpBeforeRotation =
          basketBeforeRotation['cashTargetMinDp']! as double;
      final cashTargetMinDpAfterRotation =
          basketAfterRotation['cashTargetMinDp']! as double;
      final cashSale = find.descendant(
        of: basketLayoutAfterRotation == 'split'
            ? find.byKey(const ValueKey('shop-split-basket'))
            : find.byKey(const ValueKey('shop-cart-sheet')),
        matching: find.bySemanticsIdentifier('shop.checkout.cash'),
      );
      cashRenderFlexArmed = true;
      await tapOnce(cashSale);
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 20),
      );
      final cashReceived = find.text(
        shopCopy(myanmar, 'Cash received?', 'ငွေသားရပြီလား။'),
      );
      await waitFor(cashReceived);
      final cashInput = find.byKey(const ValueKey('shop-cash-given'));
      final confirm = find.bySemanticsIdentifier('shop.checkout.cash.confirm');
      await waitFor(confirm);
      await tester.ensureVisible(cashInput);
      await tester.tap(cashInput);
      explicitTapCalls += 1;
      await tester.pump();
      final imeWait = Stopwatch()..start();
      var imeViewport = viewportSnapshot(cashInput, rawViewInsets: true);
      while ((imeViewport['viewInsetsBottom']! as num) <= 0 &&
          imeWait.elapsed < const Duration(seconds: 20)) {
        await tester.pump(const Duration(milliseconds: 100));
        imeViewport = viewportSnapshot(cashInput, rawViewInsets: true);
      }
      final imeBeforeEntry = cashImeStatus();
      final dialogBeforeEntry = cashDialogStatus();
      await tester.enterText(cashInput, '2500');
      textEntryCalls += 1;
      final imeAfterEntry = cashImeStatus();
      final dialogAfterEntry = cashDialogStatus();
      final settleDeadline = tester.binding.clock.fromNowBy(
        const Duration(seconds: 20),
      );
      var settleStatus = 'completed';
      Object? settleError;
      StackTrace? settleStack;
      try {
        await tester.pumpAndSettle(
          const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 20),
        );
      } catch (error, stack) {
        settleStatus = tester.binding.clock.now().isAfter(settleDeadline)
            ? 'timed_out'
            : 'failed';
        settleError = error;
        settleStack = stack;
      }
      try {
        final imeAfterSettle = cashImeStatus();
        final dialogAfterSettle = cashDialogStatus();
        final afterCashSettle = await readPreSaleState(
          productId,
          scope.documentsRoot,
        );
        final cashPathObservation = <String, String>{
          'imeBeforeEntry': imeBeforeEntry,
          'dialogBeforeEntry': dialogBeforeEntry,
          'imeAfterEntry': imeAfterEntry,
          'dialogAfterEntry': dialogAfterEntry,
          'settle': settleStatus,
          'imeAfterSettle': imeAfterSettle,
          'dialogAfterSettle': dialogAfterSettle,
          'businessEffect': cashBusinessEffect(afterCashSettle, afterRotation),
        };
        debugPrint(
          '$_cashPathObservationPrefix${jsonEncode(cashPathObservation)}',
        );
      } catch (_) {
        if (settleError != null) {
          Error.throwWithStackTrace(settleError, settleStack!);
        }
        rethrow;
      }
      if (settleError != null) {
        Error.throwWithStackTrace(settleError, settleStack!);
      }
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text(shopCopy(myanmar, 'Complete sale', 'အတည်ပြုရန်')),
        findsOneWidget,
      );
      await tester.ensureVisible(confirm);
      await waitFor(confirm.hitTestable());
      final confirmTargetMinDp = expect48DpTarget(confirm);
      imeViewport = viewportSnapshot(cashInput, rawViewInsets: true);
      final imeStatus = (imeViewport['viewInsetsBottom']! as num) > 0
          ? 'observed'
          : 'NOT_RUN';
      if (imeStatus == 'observed') {
        final keyboardTop =
            (imeViewport['logicalHeight']! as num) -
            (imeViewport['viewInsetsBottom']! as num);
        final confirmRect = tester.getRect(confirm);
        expect(confirmRect.top, greaterThanOrEqualTo(0));
        expect(
          confirmRect.bottom,
          lessThanOrEqualTo(keyboardTop),
          reason:
              'Cash confirmation must remain above the observed OS keyboard.',
        );
      }
      cashRenderFlexArmed = false;
      emitCashRenderFlexRecord();
      expectNoFlutterException('cash_dialog');
      await tapOnce(confirm);
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 20),
      );
      await waitFor(find.bySemanticsIdentifier('shop.sale-completion'));
      final firstSaleUiMilliseconds = launchTimer.elapsedMilliseconds;
      expectNoFlutterException('sale_completion');

      // A new Drift connection reopens the same app-private database after the
      // UI commit and verifies the durable receipt and its single stock effect.
      late final String savedReceiptId;
      final reopened = ShopDatabase.inPrivateDocuments(scope.documentsRoot);
      try {
        await reopened.verifyReadyForUse();
        expect(await reopened.countSales(), 1);
        final receipts = await reopened.readRecentSales();
        expect(receipts, hasLength(1));
        final receipt = receipts.single;
        savedReceiptId = receipt.id;
        expect(
          find.byKey(ValueKey('shop-sale-completion:$savedReceiptId')),
          findsOneWidget,
        );
        expect(receipt.paymentMethod, 'cash');
        expect(receipt.totalMmk, 2500);
        expect(receipt.cashTenderedMmk, 2500);
        expect(receipt.cashChangeMmk, 0);
        expect(receipt.lines, hasLength(1));
        final line = receipt.lines.single;
        expect(line.productId, productId);
        expect(line.productName, 'Tea');
        expect(line.unitPriceMmk, 2500);
        expect(line.quantity, 1);
        expect(line.lineTotalMmk, 2500);

        final saleEffects = await (reopened.select(
          reopened.shopStockMovements,
        )..where((movement) => movement.saleId.equals(receipt.id))).get();
        expect(saleEffects, hasLength(1));
        expect(saleEffects.single.quantityDelta, -1);
        final products = await reopened.readActiveProducts();
        expect(products, hasLength(1));
        expect(products.single.onHand, 2);
        expect(await reopened.readCounterSaleDraft(), isNull);
      } finally {
        await reopened.close();
      }
      final finalDatabaseAssertionsMilliseconds =
          launchTimer.elapsedMilliseconds;
      final savedReceiptButton = find.bySemanticsIdentifier(
        'shop.sale-completion.view-receipt',
      );
      await waitFor(savedReceiptButton);
      await tester.ensureVisible(savedReceiptButton);
      await waitFor(savedReceiptButton.hitTestable());
      final receiptTargetMinDp = expect48DpTarget(savedReceiptButton);
      await tapOnce(savedReceiptButton);
      final savedReceiptTitle = find.bySemanticsIdentifier(
        'shop.saved-receipt',
      );
      await waitFor(savedReceiptTitle);
      final receiptDialog = find.ancestor(
        of: savedReceiptTitle,
        matching: find.byType(AlertDialog),
      );
      expect(receiptDialog, findsOneWidget);
      expect(
        find.descendant(
          of: receiptDialog,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is SelectableText && widget.data == savedReceiptId,
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: receiptDialog,
          matching: find.text('Tea × ${shopNumber(1, myanmar: myanmar)}'),
        ),
        findsOneWidget,
      );
      final totalRow = find.ancestor(
        of: find.descendant(
          of: receiptDialog,
          matching: find.text(shopCopy(myanmar, 'Total', 'စုစုပေါင်း')),
        ),
        matching: find.byType(Row),
      );
      expect(totalRow, findsOneWidget);
      expect(
        find.descendant(
          of: totalRow,
          matching: find.text(shopMmk(2500, myanmar: myanmar)),
        ),
        findsOneWidget,
      );
      expectNoFlutterException('saved_receipt');
      launchTimer.stop();
      binding.reportData = <String, dynamic>{
        'scenario': 'first_product_and_cash_sale',
        'locale': _locale,
        'productSeeded': false,
        'explicitTestTapCalls': explicitTapCalls,
        'textEntryCalls': textEntryCalls,
        'appMainToSaleCompletionMilliseconds': firstSaleUiMilliseconds,
        'appMainToFinalDatabaseAssertionsMilliseconds':
            finalDatabaseAssertionsMilliseconds,
        'appMainToSavedReceiptAssertionsMilliseconds':
            launchTimer.elapsedMilliseconds,
        'savedReceiptUiBoundToPersistedSale': true,
        'newConnectionSameOsProcess': true,
        'osProcessRestartProven': false,
        'merchantAcceptance': 'NOT_RUN',
        'promotionEligible': false,
        'tabletEvidence': <String, Object?>{
          'profileId': _tabletProfileId,
          'portrait': portraitBasketViewport,
          'landscape': landscapeViewport,
          'basketPreservedOnRotation': true,
          'basketLayoutBeforeRotation': basketLayoutBeforeRotation,
          'basketLayoutAfterRotation': basketLayoutAfterRotation,
          'crossLayoutTransferObserved':
              basketLayoutBeforeRotation != basketLayoutAfterRotation,
          'basketContentsBeforeRotation': basketBeforeRotation['contents']!,
          'basketContentsAfterRotation': basketAfterRotation['contents']!,
          'salesBeforeRotation': beforeRotation['sales']!,
          'salesAfterRotation': afterRotation['sales']!,
          'receiptsBeforeRotation': beforeRotation['receipts']!,
          'receiptsAfterRotation': afterRotation['receipts']!,
          'stockBeforeRotation': beforeRotation['stock']!,
          'stockAfterRotation': afterRotation['stock']!,
          'reviewTargetMinDpBeforeRotation': reviewTargetMinDpBeforeRotation,
          'reviewTargetMinDpAfterRotation': reviewTargetMinDpAfterRotation,
          'cashTargetMinDpBeforeRotation': cashTargetMinDpBeforeRotation,
          'cashTargetMinDpAfterRotation': cashTargetMinDpAfterRotation,
          'confirmTargetMinDp': confirmTargetMinDp,
          'receiptTargetMinDp': receiptTargetMinDp,
          'imeStatus': imeStatus,
          'imeViewInsetsBottom': imeViewport['viewInsetsBottom']!,
          'dialogReachable': true,
          'primaryCtaReachable': true,
        },
      };
    } finally {
      cashRenderFlexArmed = false;
      foundation.FlutterError.onError = originalFlutterErrorHandler;
      emitCashRenderFlexRecord();
      semantics.dispose();
    }
  });
}
