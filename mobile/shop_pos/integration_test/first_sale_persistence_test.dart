import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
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
const _restartCompletionPrefix = 'SUPERMEGA_FIRST_SALE_RESTART_V1:';
const _restartStagePrefix = 'SUPERMEGA_FIRST_SALE_RESTART_STAGE_V1:';
const _restartCheckpointSchema =
    'supermega.shop.first-sale-restart-checkpoint.v1';
const _restartCompletionSchema = 'supermega.shop.first-sale-os-restart.v1';
const _restartDriverReportScenario = 'first_sale_restart_verification';
const _restartCheckpointFileName = '.first-sale-os-restart-v1.json';
const _tabletRenderFlexNodeLimit = 16;
const _tabletRenderFlexAncestorLimit = 8;
const _tabletRenderFlexRecordLimit = 2048;
const _tabletRenderFlexDimensionLimit = 32768.0;

const _restartPayloadKeys = <String>{
  'locale',
  'profileId',
  'phaseOnePid',
  'nonce',
  'receiptId',
  'operationId',
  'productId',
  'stockMovementId',
  'outboxEventType',
  'outboxState',
  'schemaVersion',
  'storeIdentitySha256',
  'snapshotSha256',
  'saleCount',
  'receiptCount',
  'stockMovementCount',
  'outboxCount',
  'stockBefore',
  'stockAfter',
  'stockQuantityDelta',
  'paymentMethod',
  'totalMmk',
  'cashTenderedMmk',
  'cashChangeMmk',
};

class _RestartCheckpoint {
  const _RestartCheckpoint({required this.payload, required this.sha256});

  final Map<String, Object?> payload;
  final String sha256;
}

class _RestartDatabaseState {
  const _RestartDatabaseState({required this.snapshot, required this.receipt});

  final ShopQaMetricsSnapshot snapshot;
  final ShopSaleReceipt receipt;
}

String _sha256Text(String value) =>
    crypto.sha256.convert(utf8.encode(value)).toString();

File _restartCheckpointFile(Directory documentsRoot) => File(
  '${documentsRoot.path}${Platform.pathSeparator}$_restartCheckpointFileName',
);

bool _boundedIdentity(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= 160 &&
    RegExp(r'^[A-Za-z0-9._:-]+$').hasMatch(value);

Future<_RestartCheckpoint?> _readRestartCheckpoint(
  Directory documentsRoot,
) async {
  final file = _restartCheckpointFile(documentsRoot);
  final type = await FileSystemEntity.type(file.path, followLinks: false);
  if (type == FileSystemEntityType.notFound) return null;
  if (type != FileSystemEntityType.file) {
    throw StateError('restart_checkpoint_type_invalid');
  }
  final bytes = await file.readAsBytes();
  if (bytes.isEmpty || bytes.length > 8192) {
    throw StateError('restart_checkpoint_size_invalid');
  }
  final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: false));
  if (decoded is! Map<String, dynamic> ||
      decoded.keys.toSet().difference(const {
        'schema',
        'payload',
        'payloadSha256',
      }).isNotEmpty ||
      decoded.length != 3 ||
      decoded['schema'] != _restartCheckpointSchema ||
      decoded['payload'] is! Map<String, dynamic> ||
      decoded['payloadSha256'] is! String) {
    throw StateError('restart_checkpoint_shape_invalid');
  }
  final payload = Map<String, Object?>.from(
    decoded['payload'] as Map<String, dynamic>,
  );
  if (payload.length != _restartPayloadKeys.length ||
      !payload.keys.toSet().containsAll(_restartPayloadKeys) ||
      !const {'en', 'my'}.contains(payload['locale']) ||
      payload['profileId'] != _tabletProfileId ||
      payload['phaseOnePid'] is! int ||
      (payload['phaseOnePid']! as int) <= 0 ||
      payload['nonce'] is! String ||
      !RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(payload['nonce']! as String) ||
      !_boundedIdentity(payload['receiptId']) ||
      !_boundedIdentity(payload['operationId']) ||
      !_boundedIdentity(payload['productId']) ||
      !_boundedIdentity(payload['stockMovementId']) ||
      payload['outboxEventType'] != 'shop.cash_sale.completed.v1' ||
      payload['outboxState'] != 'pending' ||
      payload['schemaVersion'] is! int ||
      (payload['schemaVersion']! as int) <= 0 ||
      payload['storeIdentitySha256'] is! String ||
      !RegExp(r'^[0-9a-f]{64}$')
          .hasMatch(payload['storeIdentitySha256']! as String) ||
      payload['snapshotSha256'] is! String ||
      !RegExp(r'^[0-9a-f]{64}$')
          .hasMatch(payload['snapshotSha256']! as String) ||
      payload['saleCount'] != 1 ||
      payload['receiptCount'] != 1 ||
      payload['stockMovementCount'] != 2 ||
      payload['outboxCount'] != 2 ||
      payload['stockBefore'] != 3 ||
      payload['stockAfter'] != 2 ||
      payload['stockQuantityDelta'] != -1 ||
      payload['paymentMethod'] != 'cash' ||
      payload['totalMmk'] != 2500 ||
      payload['cashTenderedMmk'] != 2500 ||
      payload['cashChangeMmk'] != 0) {
    throw StateError('restart_checkpoint_values_invalid');
  }
  final canonicalPayload = jsonEncode(payload);
  final digest = decoded['payloadSha256']! as String;
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(digest) ||
      _sha256Text(canonicalPayload) != digest) {
    throw StateError('restart_checkpoint_digest_invalid');
  }
  return _RestartCheckpoint(payload: payload, sha256: digest);
}

Future<String> _writeRestartCheckpoint(
  Directory documentsRoot,
  Map<String, Object?> payload,
) async {
  if (payload.length != _restartPayloadKeys.length ||
      !payload.keys.toSet().containsAll(_restartPayloadKeys)) {
    throw StateError('restart_checkpoint_payload_invalid');
  }
  final file = _restartCheckpointFile(documentsRoot);
  final temporary = File('${file.path}.tmp');
  if (await file.exists() || await temporary.exists()) {
    throw StateError('restart_checkpoint_exists');
  }
  final canonicalPayload = jsonEncode(payload);
  final digest = _sha256Text(canonicalPayload);
  final encoded = jsonEncode(<String, Object>{
    'schema': _restartCheckpointSchema,
    'payload': payload,
    'payloadSha256': digest,
  });
  final bytes = utf8.encode(encoded);
  if (bytes.isEmpty || bytes.length > 8192) {
    throw StateError('restart_checkpoint_size_invalid');
  }
  await temporary.create(exclusive: true);
  await temporary.writeAsBytes(bytes, flush: true);
  final temporaryType = await FileSystemEntity.type(
    temporary.path,
    followLinks: false,
  );
  if (temporaryType != FileSystemEntityType.file) {
    throw StateError('restart_checkpoint_temporary_invalid');
  }
  await temporary.rename(file.path);
  final readback = await _readRestartCheckpoint(documentsRoot);
  if (readback == null || readback.sha256 != digest) {
    throw StateError('restart_checkpoint_readback_invalid');
  }
  return digest;
}

String _restartNonce() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  return base64UrlEncode(bytes).replaceAll('=', '');
}

Future<_RestartDatabaseState> _readRestartDatabaseState(
  Directory documentsRoot,
  _RestartCheckpoint checkpoint,
) async {
  final payload = checkpoint.payload;
  final database = ShopDatabase.inPrivateDocuments(documentsRoot);
  try {
    await database.verifyReadyForUse();
    expect(await database.countSales(), 1);
    expect(await database.countStockMovements(), payload['stockMovementCount']);
    expect(await database.countOutboxOperations(), payload['outboxCount']);
    final receipts = await database.readRecentSales();
    expect(receipts, hasLength(1));
    final receipt = receipts.single;
    expect(receipt.id, payload['receiptId']);
    expect(receipt.operationId, payload['operationId']);
    expect(receipt.paymentMethod, 'cash');
    expect(receipt.totalMmk, 2500);
    expect(receipt.cashTenderedMmk, 2500);
    expect(receipt.cashChangeMmk, 0);
    expect(receipt.lines, hasLength(1));
    final line = receipt.lines.single;
    expect(line.productId, payload['productId']);
    expect(line.productName, 'Tea');
    expect(line.unitPriceMmk, 2500);
    expect(line.quantity, 1);
    expect(line.lineTotalMmk, 2500);

    final movements = await (database.select(
      database.shopStockMovements,
    )..where((movement) => movement.saleId.equals(receipt.id))).get();
    expect(movements, hasLength(1));
    expect(movements.single.id, payload['stockMovementId']);
    expect(movements.single.productId, payload['productId']);
    expect(movements.single.quantityDelta, -1);
    final openingMovements =
        (await database.select(database.shopStockMovements).get())
            .where((movement) => movement.saleId == null)
            .toList();
    expect(openingMovements, hasLength(1));
    expect(
      openingMovements.single.id,
      'catalog.product.created:${payload['productId']}:opening',
    );
    expect(openingMovements.single.productId, payload['productId']);
    expect(openingMovements.single.quantityDelta, 3);
    expect(openingMovements.single.reason, 'opening_stock');
    final outbox = await (database.select(
      database.shopSyncOutbox,
    )..where((event) => event.operationId.equals(receipt.operationId))).get();
    expect(outbox, hasLength(1));
    expect(outbox.single.eventType, payload['outboxEventType']);
    expect(outbox.single.state, payload['outboxState']);
    final catalogEvents = (await database.select(database.shopSyncOutbox).get())
        .where((event) => event.operationId != receipt.operationId)
        .toList();
    expect(catalogEvents, hasLength(1));
    expect(
      catalogEvents.single.operationId,
      'catalog.product.created:${payload['productId']}',
    );
    expect(catalogEvents.single.eventType, 'catalog.product.created.v1');
    expect(catalogEvents.single.state, 'pending');
    final products = await database.readActiveProducts();
    expect(products, hasLength(1));
    expect(products.single.id, payload['productId']);
    expect(products.single.name, 'Tea');
    expect(products.single.onHand, 2);
    expect(await database.readCounterSaleDraft(), isNull);

    final snapshot = await database.readQaMetricsSnapshot();
    expect(snapshot.schemaVersion, payload['schemaVersion']);
    expect(snapshot.storeIdentitySha256, payload['storeIdentitySha256']);
    expect(snapshot.snapshotSha256, payload['snapshotSha256']);
    expect(snapshot.sales, 1);
    expect(snapshot.receipts, 1);
    expect(snapshot.stockMovements, payload['stockMovementCount']);
    expect(snapshot.outbox, payload['outboxCount']);
    expect(snapshot.onHand, 2);
    return _RestartDatabaseState(snapshot: snapshot, receipt: receipt);
  } finally {
    await database.close();
  }
}

Future<void> _runRestartVerification(
  WidgetTester tester,
  ShopRuntimeScope scope,
  _RestartCheckpoint checkpoint,
) async {
  final payload = checkpoint.payload;
  expect(payload['locale'], _locale);
  expect(payload['profileId'], _tabletProfileId);
  expect(pid, isNot(payload['phaseOnePid']));
  final beforeUi = await _readRestartDatabaseState(
    scope.documentsRoot,
    checkpoint,
  );
  debugPrint('${_restartStagePrefix}database_verified');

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
    await tester.pump();
  }

  final myanmar = _locale == 'my';
  await shop.main();
  debugPrint('${_restartStagePrefix}app_started');
  await tapOnce(find.text(shopCopy(myanmar, 'Sell', 'ရောင်းရန်')));
  debugPrint('${_restartStagePrefix}sell_tapped');
  final more = find.byKey(const ValueKey('shop-open-more'));
  final wideSales = find.widgetWithText(
    TextButton,
    shopCopy(myanmar, 'Sales', 'အရောင်းများ'),
  );
  final workspaceSales = find.bySemanticsIdentifier('shop.open-recent-sales');
  int salesEntryCount() =>
      more.evaluate().length +
      wideSales.evaluate().length +
      workspaceSales.evaluate().length;
  final salesWait = Stopwatch()..start();
  while (salesEntryCount() != 1 &&
      salesWait.elapsed < const Duration(seconds: 20)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(salesEntryCount(), 1);
  if (workspaceSales.evaluate().length == 1) {
    await tapOnce(workspaceSales);
  } else if (more.evaluate().length == 1) {
    await tapOnce(more);
    await tapOnce(find.bySemanticsIdentifier('shop.open-recent-sales'));
  } else {
    await tapOnce(wideSales);
  }
  final retainedSale = find.bySemanticsIdentifier('shop.recent-sale.0');
  await waitFor(retainedSale);
  debugPrint('${_restartStagePrefix}sales_opened');
  await tapOnce(retainedSale);
  await waitFor(find.bySemanticsIdentifier('shop.saved-receipt'));
  debugPrint('${_restartStagePrefix}receipt_opened');
  expect(
    find.byWidgetPredicate(
      (widget) =>
          widget is SelectableText && widget.data == payload['receiptId'],
    ),
    findsOneWidget,
  );
  expect(find.text('Tea × ${shopNumber(1, myanmar: myanmar)}'), findsOneWidget);
  expect(find.text(shopMmk(2500, myanmar: myanmar)), findsWidgets);
  expect(tester.takeException(), isNull);
  debugPrint('${_restartStagePrefix}receipt_checked');

  final afterUi = await _readRestartDatabaseState(
    scope.documentsRoot,
    checkpoint,
  );
  expect(afterUi.receipt.id, beforeUi.receipt.id);
  expect(afterUi.receipt.operationId, beforeUi.receipt.operationId);
  expect(afterUi.snapshot.schemaVersion, beforeUi.snapshot.schemaVersion);
  expect(
    afterUi.snapshot.storeIdentitySha256,
    beforeUi.snapshot.storeIdentitySha256,
  );
  expect(afterUi.snapshot.snapshotSha256, beforeUi.snapshot.snapshotSha256);
  expect(afterUi.snapshot.counts, beforeUi.snapshot.counts);
  debugPrint('${_restartStagePrefix}database_rechecked');

  final checkpointFile = _restartCheckpointFile(scope.documentsRoot);
  await checkpointFile.delete();
  expect(await checkpointFile.exists(), isFalse);
  expect(await File('${checkpointFile.path}.tmp').exists(), isFalse);
  debugPrint('${_restartStagePrefix}complete');
  debugPrint(
    '$_restartCompletionPrefix${jsonEncode(<String, Object>{'schema': _restartCompletionSchema, 'locale': _locale, 'checkpointSha256': checkpoint.sha256, 'processChanged': true, 'saleCount': 1, 'receiptCount': 1, 'stockMovementCount': payload['stockMovementCount']! as int, 'outboxCount': payload['outboxCount']! as int, 'stockAfter': 2, 'savedReceiptUiBoundToPersistedSale': true})}',
  );
}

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
  // This runs before testWidgets registers its callback. The runner clears
  // logcat before the OS restart and accepts this marker only from the new PID.
  debugPrint('${_restartStagePrefix}target_main_entered');

  testWidgets('synthetic QA first product and cash sale persist ($_locale)', (
    tester,
  ) async {
    debugPrint('${_restartStagePrefix}test_entry');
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

      Future<void> waitForShopAfterNewStore() async {
        final sell = find.text(shopCopy(myanmar, 'Sell', 'ရောင်းရန်'));
        final waiting = Stopwatch()..start();
        // Creating and verifying a fresh store can take longer on a cold AVD.
        // Keep every other control's 20-second wait unchanged.
        while (waiting.elapsed < const Duration(seconds: 50)) {
          final matches = sell.evaluate().length;
          if (matches > 1) fail('shop_setup_sell_ambiguous');
          if (matches == 1 && sell.hitTestable().evaluate().length == 1) {
            return;
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
        final startupBusy =
            find.byType(LinearProgressIndicator).evaluate().isNotEmpty ||
            find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
        fail(
          startupBusy
              ? 'shop_setup_to_sell_busy_timeout'
              : 'shop_setup_to_sell_unavailable_timeout',
        );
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
            'stockMovements': await database.countStockMovements(),
            'outbox': await database.countOutboxOperations(),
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
              observed['stockMovements'] == baseline['stockMovements'] &&
              observed['outbox'] == baseline['outbox'] &&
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

      final restartCheckpoint = await _readRestartCheckpoint(
        scope.documentsRoot,
      );
      if (restartCheckpoint != null) {
        debugPrint('${_restartStagePrefix}checkpoint_found');
        await _runRestartVerification(tester, scope, restartCheckpoint);
        binding.reportData = <String, dynamic>{
          'scenario': _restartDriverReportScenario,
          'locale': _locale,
          'restartCheckpointSha256': restartCheckpoint.sha256,
          'restartAssertionsCompleted': true,
          'osProcessRestartProven': false,
          'merchantAcceptance': 'NOT_RUN',
          'promotionEligible': false,
        };
        return;
      }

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
      await waitForShopAfterNewStore();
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
      late final int preSaleStockMovementCount;
      late final int preSaleOutboxCount;
      final beforeSale = ShopDatabase.inPrivateDocuments(scope.documentsRoot);
      try {
        await beforeSale.verifyReadyForUse();
        expect(await beforeSale.countSales(), 0);
        final products = await beforeSale.readActiveProducts();
        expect(products, hasLength(1));
        expect(products.single.name, 'Tea');
        expect(products.single.onHand, 3);
        productId = products.single.id;
        preSaleStockMovementCount = await beforeSale.countStockMovements();
        preSaleOutboxCount = await beforeSale.countOutboxOperations();
        expect(preSaleStockMovementCount, 1);
        expect(preSaleOutboxCount, 1);
        final openingMovements = await beforeSale
            .select(beforeSale.shopStockMovements)
            .get();
        expect(openingMovements, hasLength(1));
        expect(openingMovements.single.saleId, isNull);
        expect(
          openingMovements.single.id,
          'catalog.product.created:$productId:opening',
        );
        expect(openingMovements.single.productId, productId);
        expect(openingMovements.single.quantityDelta, 3);
        expect(openingMovements.single.reason, 'opening_stock');
        final catalogEvents = await beforeSale
            .select(beforeSale.shopSyncOutbox)
            .get();
        expect(catalogEvents, hasLength(1));
        expect(
          catalogEvents.single.operationId,
          'catalog.product.created:$productId',
        );
        expect(catalogEvents.single.eventType, 'catalog.product.created.v1');
        expect(catalogEvents.single.state, 'pending');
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
      expect(beforeRotation['stockMovements'], preSaleStockMovementCount);
      expect(beforeRotation['outbox'], preSaleOutboxCount);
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
      expect(afterRotation['stockMovements'], beforeRotation['stockMovements']);
      expect(afterRotation['outbox'], beforeRotation['outbox']);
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
      late final String savedOperationId;
      late final String savedStockMovementId;
      late final String savedOutboxEventType;
      late final String savedOutboxState;
      late final ShopQaMetricsSnapshot phaseOneSnapshot;
      final reopened = ShopDatabase.inPrivateDocuments(scope.documentsRoot);
      try {
        await reopened.verifyReadyForUse();
        expect(await reopened.countSales(), 1);
        expect(
          await reopened.countStockMovements(),
          preSaleStockMovementCount + 1,
        );
        expect(await reopened.countOutboxOperations(), preSaleOutboxCount + 1);
        final receipts = await reopened.readRecentSales();
        expect(receipts, hasLength(1));
        final receipt = receipts.single;
        savedReceiptId = receipt.id;
        savedOperationId = receipt.operationId;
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
        savedStockMovementId = saleEffects.single.id;
        expect(saleEffects.single.productId, productId);
        expect(saleEffects.single.quantityDelta, -1);
        final outbox =
            await (reopened.select(reopened.shopSyncOutbox)..where(
                  (event) => event.operationId.equals(receipt.operationId),
                ))
                .get();
        expect(outbox, hasLength(1));
        savedOutboxEventType = outbox.single.eventType;
        savedOutboxState = outbox.single.state;
        expect(savedOutboxEventType, 'shop.cash_sale.completed.v1');
        expect(savedOutboxState, 'pending');
        final products = await reopened.readActiveProducts();
        expect(products, hasLength(1));
        expect(products.single.onHand, 2);
        expect(await reopened.readCounterSaleDraft(), isNull);
        phaseOneSnapshot = await reopened.readQaMetricsSnapshot();
        expect(phaseOneSnapshot.sales, 1);
        expect(phaseOneSnapshot.receipts, 1);
        expect(phaseOneSnapshot.stockMovements, preSaleStockMovementCount + 1);
        expect(phaseOneSnapshot.outbox, preSaleOutboxCount + 1);
        expect(phaseOneSnapshot.onHand, 2);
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
      final checkpointReadback = ShopDatabase.inPrivateDocuments(
        scope.documentsRoot,
      );
      try {
        await checkpointReadback.verifyReadyForUse();
        final snapshot = await checkpointReadback.readQaMetricsSnapshot();
        expect(snapshot.schemaVersion, phaseOneSnapshot.schemaVersion);
        expect(
          snapshot.storeIdentitySha256,
          phaseOneSnapshot.storeIdentitySha256,
        );
        expect(snapshot.snapshotSha256, phaseOneSnapshot.snapshotSha256);
        expect(snapshot.counts, phaseOneSnapshot.counts);
      } finally {
        await checkpointReadback.close();
      }
      final restartCheckpointSha256 = await _writeRestartCheckpoint(
        scope.documentsRoot,
        <String, Object?>{
          'locale': _locale,
          'profileId': _tabletProfileId,
          'phaseOnePid': pid,
          'nonce': _restartNonce(),
          'receiptId': savedReceiptId,
          'operationId': savedOperationId,
          'productId': productId,
          'stockMovementId': savedStockMovementId,
          'outboxEventType': savedOutboxEventType,
          'outboxState': savedOutboxState,
          'schemaVersion': phaseOneSnapshot.schemaVersion,
          'storeIdentitySha256': phaseOneSnapshot.storeIdentitySha256,
          'snapshotSha256': phaseOneSnapshot.snapshotSha256,
          'saleCount': 1,
          'receiptCount': 1,
          'stockMovementCount': phaseOneSnapshot.stockMovements,
          'outboxCount': phaseOneSnapshot.outbox,
          'stockBefore': 3,
          'stockAfter': 2,
          'stockQuantityDelta': -1,
          'paymentMethod': 'cash',
          'totalMmk': 2500,
          'cashTenderedMmk': 2500,
          'cashChangeMmk': 0,
        },
      );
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
        'restartCheckpointSha256': restartCheckpointSha256,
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
