import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supermega_shop/shop_backup.dart';
import 'package:supermega_shop/shop_backup_export_screen.dart';
import 'package:supermega_shop/shop_cafe_order_contract.dart';
import 'package:supermega_shop/shop_cafe_order_store.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_models.dart';
import 'package:supermega_shop/shop_qa_evidence_store.dart';
import 'package:supermega_shop/shop_runtime_profile.dart';
import 'package:supermega_shop/shop_runtime_scope.dart';
import 'package:supermega_shop/shop_startup.dart';

import 'managed_staff_test_support.dart';

const _password = 'correct horse battery staple';
const _pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
final _thumbnail = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJ'
  'AAAADUlEQVR4nGPQyNjxHwAETAJIB09U9wAAAABJRU5ErkJggg==',
);

ShopRuntimeConfiguration _syntheticQaConfiguration() =>
    ShopRuntimeConfiguration.resolve(
      runtimeProfile: ShopRuntimeConfiguration.qaRuntimeToken,
      qaProfile: ShopRuntimeConfiguration.qaProfileId,
      buildIdentityProfile: ShopRuntimeConfiguration.qaRuntimeToken,
      buildIdentityQaProfile: ShopRuntimeConfiguration.qaProfileId,
      platformIdentity: 'dev.supermega.supermega_shop.qa',
    );

Future<ShopRuntimeScope> _syntheticQaScope(
  Directory support,
  Directory temporary,
) {
  SharedPreferences.setMockInitialValues({});
  return ShopRuntimeScope.resolve(
    ShopRuntimeProfile.syntheticQa,
    configuration: _syntheticQaConfiguration(),
    supportProvider: () async => support,
    temporaryProvider: () async => temporary,
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  _OpenedDatabaseVerifier? databaseVerifier,
}) async {
  for (var attempt = 0; attempt < 200; attempt++) {
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
    if (await databaseVerifier?.service(tester) ?? false) continue;
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    });
  }
  await tester.pump();
  if (finder.evaluate().isNotEmpty) return;
  if (await databaseVerifier?.service(tester) ?? false) {
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
  }
  throw TestFailure('The expected Shop state did not appear: $finder');
}

class _DatabaseCloseRequest {
  const _DatabaseCloseRequest(this.database, this.completion);

  final ShopDatabase database;
  final Completer<void> completion;
}

class _DatabaseCloseRecorder {
  _DatabaseCloseRequest? _pending;
  bool _completed = false;

  bool get started => _pending != null || _completed;

  Future<void> call(ShopDatabase database) {
    if (_pending != null || _completed) {
      throw StateError('A Shop database close is already recorded.');
    }
    debugPrint('[shop-startup-test] database close requested');
    final completion = Completer<void>();
    _pending = _DatabaseCloseRequest(database, completion);
    return completion.future;
  }

  Future<void> service(WidgetTester tester) async {
    if (_completed) return;
    final request = _pending;
    if (request == null) {
      throw StateError('The Shop database close did not start.');
    }
    _pending = null;

    Object? closeFailure;
    StackTrace? closeFailureStack;
    debugPrint('[shop-startup-test] database close started');
    await tester.runAsync(() async {
      try {
        await request.database.close();
      } catch (error, stackTrace) {
        closeFailure = error;
        closeFailureStack = stackTrace;
      }
    });

    _completed = true;
    request.completion.complete();
    await tester.pump();
    final error = closeFailure;
    if (error != null) {
      Error.throwWithStackTrace(error, closeFailureStack!);
    }
    debugPrint('[shop-startup-test] database close completed');
  }
}

Future<void> _disposeOpenedStartup(
  WidgetTester tester,
  _DatabaseCloseRecorder closeRecorder, {
  required bool closeExpected,
}) async {
  debugPrint('[shop-startup-test] disposal requested');
  await tester.pumpWidget(const SizedBox.shrink());
  if (!closeExpected && !closeRecorder.started) {
    debugPrint('[shop-startup-test] disposal had no opened database to close');
    return;
  }
  await closeRecorder.service(tester);
  debugPrint('[shop-startup-test] disposal completed');
}

Future<void> _verifyStartupDatabase(File file) async {
  ShopBackup.verifySnapshot(file, allowRuntimeUnboundCorrectionHistory: true);
}

ShopDatabase _openStartupDatabase(Directory documents) =>
    ShopDatabase(NativeDatabase(ShopDatabase.privateDatabaseFile(documents)));

class _OpenedDatabaseVerification {
  const _OpenedDatabaseVerification(this.database, this.completion);

  final ShopDatabase database;
  final Completer<void> completion;
}

class _OpenedDatabaseVerifier {
  _OpenedDatabaseVerification? _pending;
  bool _serviced = false;

  bool get wasServiced => _serviced;

  Future<void> call(ShopDatabase database) {
    if (_pending != null) {
      throw StateError('A Shop database verification is already pending.');
    }
    debugPrint('[shop-startup-test] eager verification requested');
    final completion = Completer<void>();
    _pending = _OpenedDatabaseVerification(database, completion);
    return completion.future;
  }

  Future<bool> service(WidgetTester tester) async {
    final request = _pending;
    if (request == null) return false;
    _pending = null;
    _serviced = true;

    Object? verificationFailure;
    StackTrace? verificationFailureStack;
    debugPrint('[shop-startup-test] verifier service started');
    await tester.runAsync(() async {
      try {
        await request.database.verifyReadyForUse();
      } catch (error, stackTrace) {
        verificationFailure = error;
        verificationFailureStack = stackTrace;
      }
    });

    final error = verificationFailure;
    if (error == null) {
      debugPrint('[shop-startup-test] verifier service accepted database');
      request.completion.complete();
    } else {
      debugPrint('[shop-startup-test] verifier service rejected database');
      request.completion.completeError(error, verificationFailureStack!);
    }
    debugPrint('[shop-startup-test] verifier service completed');
    return true;
  }
}

void main() {
  late Directory directory;
  late ShopDatabase database;
  late File archive;
  late ShopRuntimeScope syntheticQaScope;

  setUpAll(() async {
    _backupCorrectionKeyPair = await Ed25519().newKeyPairFromSeed(
      List<int>.generate(32, (index) => index + 1),
    );
    final publicKey = await _backupCorrectionKeyPair.extractPublicKey();
    _backupCorrectionVerifier = ShopCorrectionReceiptVerifier({
      _backupCorrectionKeyId: _base64UrlNoPadding(publicKey.bytes),
    });
    directory = await Directory.systemTemp.createTemp('shop-backup-test-');
    syntheticQaScope = await _syntheticQaScope(
      await directory.createTemp('qa-support-'),
      await directory.createTemp('qa-temp-'),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, (call) async {
          if (call.method == 'getTemporaryDirectory' ||
              call.method == 'getApplicationDocumentsDirectory') {
            return directory.path;
          }
          throw MissingPluginException();
        });
    database = ShopDatabase(NativeDatabase.memory());
    await database.addProduct(
      id: 'rice',
      name: 'KAUNG 90 Days Rice',
      priceMmk: 12000,
      openingStock: 5,
    );
    await database.saveProductThumbnail('rice', _thumbnail);
    await database.recordCashSale(
      operationId: 'backup-sale-1',
      lines: const [ShopSaleLineInput(productId: 'rice', quantity: 2)],
    );
    await database.createWalletCheckoutIntent(
      operationId: 'backup-wallet-1',
      merchant: MerchantWalletSetup(
        provider: 'KBZPay',
        merchantPhone: '09123456789',
        officialQrPayload: _syntheticStaticMmqr(),
        issuerConfirmed: true,
      ),
      lines: const [ShopSaleLineInput(productId: 'rice', quantity: 1)],
    );
    archive = File('${directory.path}${Platform.pathSeparator}shop.smbak');
    await ShopBackup.exportEncrypted(
      database: database,
      archive: archive,
      password: _password,
      scratchRoot: directory,
    );
  });

  test(
    'missing scope cannot reach external backup picker or exporter',
    () async {
      var pickerCalled = false;
      await expectLater(
        pickShopBackupForRuntime(
          runtimeScope: null,
          pickBackup: () async {
            pickerCalled = true;
            return null;
          },
        ),
        throwsStateError,
      );
      expect(pickerCalled, isFalse);

      var saverCalled = false;
      await expectLater(
        ShopBackupExporter.export(
          database: database,
          password: _password,
          saveArchive: (archive, name) async {
            saverCalled = true;
            return null;
          },
        ),
        throwsStateError,
      );
      expect(saverCalled, isFalse);
    },
  );

  tearDownAll(() async {
    await database.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, null);
    await directory.delete(recursive: true);
  });

  test(
    'authentic v16 snapshot gains empty correction lineage without replay',
    () async {
      final snapshot = File('${directory.path}/legacy-v16.sqlite');
      await database.exportVerifiedLocalSnapshot(snapshot);
      final raw = sqlite3.open(snapshot.path);
      late final int salesBefore;
      late final int stockBefore;
      late final int outboxBefore;
      try {
        salesBefore =
            raw.select('SELECT count(*) AS c FROM shop_sales').single['c']
                as int;
        stockBefore =
            raw
                    .select('SELECT count(*) AS c FROM shop_stock_movements')
                    .single['c']
                as int;
        outboxBefore =
            raw.select('SELECT count(*) AS c FROM shop_sync_outbox').single['c']
                as int;
        _removeV17CorrectionConsumptionObjects(raw);
        raw.execute('PRAGMA user_version = 16');
      } finally {
        raw.close();
      }
      ShopBackup.verifySnapshot(snapshot, expectedSchemaVersion: 16);

      final upgraded = ShopDatabase(NativeDatabase(snapshot));
      try {
        await upgraded.verifyReadyForUse();
        expect(upgraded.schemaVersion, ShopBackup.supportedSchemaVersion);
        expect(await upgraded.countSales(), salesBefore);
        expect(await upgraded.countStockMovements(), stockBefore);
        expect(await upgraded.countOutboxOperations(), outboxBefore);
        expect(await upgraded.readCorrectionLineageState(), isNull);
        expect(
          await upgraded
              .customSelect('SELECT 1 FROM shop_correction_consumption_intents')
              .get(),
          isEmpty,
        );
        expect(
          await upgraded
              .customSelect('SELECT 1 FROM shop_correction_consumptions')
              .get(),
          isEmpty,
        );
      } finally {
        await upgraded.close();
      }
      ShopBackup.verifySnapshot(
        snapshot,
        expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
      );
    },
  );

  test('encrypted backup preserves cafe product name snapshots after catalog changes', () async {
    final root = await Directory.systemTemp.createTemp(
      'shop-cafe-name-backup-',
    );
    final source = File('${root.path}/source.sqlite');
    final restored = File('${root.path}/restored.sqlite');
    final cafeArchive = File('${root.path}/cafe.smbak');
    var cafeDatabase = ShopDatabase(NativeDatabase(source));
    try {
      await cafeDatabase.addProduct(
        id: 'tea',
        name: 'Tea',
        priceMmk: 2500,
        openingStock: 4,
      );
      await ShopCafeOrderStore(cafeDatabase).applyCommand(
        CafeOrderCommand(
          id: 'tea-create',
          ticketId: 'tea-order',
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
      await cafeDatabase.updateProductDetails(
        operationId: 'rename-tea',
        productId: 'tea',
        expectedName: 'Tea',
        expectedCategory: '',
        expectedPriceMmk: 2500,
        expectedBarcode: null,
        name: 'Coffee',
        category: '',
        priceMmk: 2500,
        barcode: null,
      );
      await ShopBackup.exportEncrypted(
        database: cafeDatabase,
        archive: cafeArchive,
        password: _password,
        scratchRoot: root,
      );
      await cafeDatabase.close();

      await ShopBackup.restoreIntoEmptyDatabase(
        archive: cafeArchive,
        target: restored,
        password: _password,
      );
      ShopBackup.verifySnapshot(restored);
      cafeDatabase = ShopDatabase(NativeDatabase(restored));
      final order = await ShopCafeOrderStore(cafeDatabase).read('tea-order');
      expect(order?.ticket.lines.single.productName, 'Tea');
      final receipt = await ShopCafeOrderStore(cafeDatabase).completeCash(
        orderId: 'tea-order',
        operationId: 'tea-sale',
        expectedTicketVersion: 1,
        expectedStateRevision: 0,
      );
      expect(receipt.lines.single.productName, 'Tea');
      expect((await cafeDatabase.readActiveProducts()).single.name, 'Coffee');
    } finally {
      await cafeDatabase.close();
      await root.delete(recursive: true);
    }
  });

  test(
    'archive is encrypted and restores all local state into a new target',
    () async {
      final bytes = await archive.readAsBytes();
      expect(bytes.sublist(0, 4), ascii.encode('SMBK'));
      expect(bytes[5], ShopBackup.supportedSchemaVersion);
      expect(
        bytes.sublist(0, 16),
        isNot(ascii.encode('SQLite format 3\u0000')),
      );
      expect(
        utf8.decode(bytes, allowMalformed: true),
        isNot(contains('KAUNG')),
      );

      final target = File(
        '${directory.path}${Platform.pathSeparator}restored.sqlite',
      );
      await ShopBackup.restoreIntoEmptyDatabase(
        archive: archive,
        target: target,
        password: _password,
      );
      ShopBackup.verifySnapshot(target);
      await _expectNoScratch(directory);
      final reopened = ShopDatabase(NativeDatabase(target));
      try {
        expect(await reopened.readManagedWorkspaceBinding(), isNull);
        expect((await reopened.readActiveProducts()).single.onHand, 3);
        expect(await reopened.readProductThumbnail('rice'), _thumbnail);
        expect(await reopened.countSales(), 1);
        expect(await reopened.countStockMovements(), 2);
        expect(await reopened.countOutboxOperations(), 2);
        final intents = await reopened
            .customSelect(
              'SELECT operation_id FROM shop_wallet_checkout_intents',
            )
            .get();
        expect(intents.single.read<String>('operation_id'), 'backup-wallet-1');
      } finally {
        await reopened.close();
      }
    },
  );

  test('Local Pilot backup is authenticated and cross-edition restore fails closed', () async {
    final localArchive = File(
      '${directory.path}${Platform.pathSeparator}local-pilot.smbak',
    );
    await ShopBackup.exportEncrypted(
      database: database,
      archive: localArchive,
      password: _password,
      scratchRoot: directory,
      edition: ShopBackupEdition.localPilot,
    );
    final localBytes = await localArchive.readAsBytes();
    expect(localBytes.sublist(0, 4), ascii.encode('SMLP'));

    final localTarget = File(
      '${directory.path}${Platform.pathSeparator}local-pilot.sqlite',
    );
    await ShopBackup.restoreIntoEmptyDatabase(
      archive: localArchive,
      target: localTarget,
      password: _password,
      edition: ShopBackupEdition.localPilot,
    );
    final reopened = ShopDatabase(NativeDatabase(localTarget));
    try {
      expect(await reopened.countSales(), 1);
      expect((await reopened.readActiveProducts()).single.onHand, 3);
      expect(await reopened.countOutboxOperations(), 2);
    } finally {
      await reopened.close();
    }

    for (final mismatch in [
      (
        archive: archive,
        targetName: 'production-into-local.sqlite',
        edition: ShopBackupEdition.localPilot,
      ),
      (
        archive: localArchive,
        targetName: 'local-into-production.sqlite',
        edition: ShopBackupEdition.production,
      ),
    ]) {
      final target = File(
        '${directory.path}${Platform.pathSeparator}${mismatch.targetName}',
      );
      await expectLater(
        ShopBackup.restoreIntoEmptyDatabase(
          archive: mismatch.archive,
          target: target,
          password: _password,
          edition: mismatch.edition,
        ),
        throwsFormatException,
      );
      expect(await target.exists(), isFalse);
      for (final suffix in const ['', '-journal', '-wal', '-shm']) {
        expect(await File('${target.path}$suffix').exists(), isFalse);
      }
      expect(await ShopBackup.restoreMarkerFor(target).exists(), isFalse);
    }

    final wrongPasswordTarget = File(
      '${directory.path}${Platform.pathSeparator}'
      'local-wrong-password.sqlite',
    );
    await expectLater(
      ShopBackup.restoreIntoEmptyDatabase(
        archive: localArchive,
        target: wrongPasswordTarget,
        password: 'a different long password',
        edition: ShopBackupEdition.localPilot,
      ),
      throwsFormatException,
    );
    expect(await wrongPasswordTarget.exists(), isFalse);

    final tamperedBytes = Uint8List.fromList(localBytes);
    tamperedBytes[3] ^= 1;
    final tamperedArchive = File(
      '${directory.path}${Platform.pathSeparator}'
      'local-tampered-header.smbak',
    );
    await tamperedArchive.writeAsBytes(tamperedBytes);
    final tamperedTarget = File(
      '${directory.path}${Platform.pathSeparator}'
      'local-tampered-header.sqlite',
    );
    await expectLater(
      ShopBackup.restoreIntoEmptyDatabase(
        archive: tamperedArchive,
        target: tamperedTarget,
        password: _password,
        edition: ShopBackupEdition.localPilot,
      ),
      throwsFormatException,
    );
    expect(await tamperedTarget.exists(), isFalse);
    expect(await ShopBackup.restoreMarkerFor(tamperedTarget).exists(), isFalse);

    final interruptedTarget = File(
      '${directory.path}${Platform.pathSeparator}'
      'local-interrupted.sqlite',
    );
    await expectLater(
      ShopBackup.restoreIntoEmptyDatabase(
        archive: localArchive,
        target: interruptedTarget,
        password: _password,
        edition: ShopBackupEdition.localPilot,
        beforePublishForTest: () async =>
            throw StateError('stop before publication'),
      ),
      throwsStateError,
    );
    expect(await interruptedTarget.exists(), isFalse);
    expect(
      await ShopBackup.restoreMarkerFor(interruptedTarget).exists(),
      isFalse,
    );
    await _expectNoScratch(directory);
  });

  test('encrypted backup preserves stock receive and count audit with exact replay', () async {
    final source = ShopDatabase(NativeDatabase.memory());
    try {
      await source.addProduct(
        id: 'stock-backup-rice',
        name: 'Stock backup rice',
        priceMmk: 12000,
        openingStock: 5,
      );
      expect(
        await source.changeStock(
          operationId: 'stock-backup-receive',
          productId: 'stock-backup-rice',
          kind: 'receive',
          quantity: 3,
          expectedOnHand: 5,
        ),
        8,
      );
      expect(
        await source.changeStock(
          operationId: 'stock-backup-count',
          productId: 'stock-backup-rice',
          kind: 'count',
          quantity: 6,
          expectedOnHand: 8,
        ),
        6,
      );

      final stockArchive = File('${directory.path}/stock-audit.smbak');
      await ShopBackup.exportEncrypted(
        database: source,
        archive: stockArchive,
        password: _password,
        scratchRoot: directory,
      );
      final target = File('${directory.path}/stock-audit.sqlite');
      await ShopBackup.restoreIntoEmptyDatabase(
        archive: stockArchive,
        target: target,
        password: _password,
      );
      ShopBackup.verifySnapshot(target);
      final restored = ShopDatabase(NativeDatabase(target));
      try {
        expect((await restored.readActiveProducts()).single.onHand, 6);
        final movements = await restored
            .customSelect(
              'SELECT quantity_delta, reason FROM shop_stock_movements '
              'WHERE product_id = ?',
              variables: const [Variable<String>('stock-backup-rice')],
            )
            .get();
        expect(
          movements
              .map(
                (row) => (
                  delta: row.read<int>('quantity_delta'),
                  reason: row.read<String>('reason'),
                ),
              )
              .toSet(),
          {
            (delta: 5, reason: 'opening_stock'),
            (delta: 3, reason: 'stock_received'),
            (delta: -2, reason: 'stock_counted'),
          },
        );
        final stockOutbox = await restored
            .customSelect(
              "SELECT operation_id, payload_json FROM shop_sync_outbox "
              "WHERE event_type = 'shop.stock_changed.v1' "
              'ORDER BY operation_id',
            )
            .get();
        expect(
          stockOutbox.map((row) => row.read<String>('operation_id')).toList(),
          ['stock-backup-count', 'stock-backup-receive'],
        );
        final payloads = {
          for (final row in stockOutbox)
            row.read<String>('operation_id'): jsonDecode(
              row.read<String>('payload_json'),
            ) as Map<String, dynamic>,
        };
        expect(payloads['stock-backup-receive'], containsPair('delta', 3));
        expect(
          payloads['stock-backup-receive'],
          containsPair('resultingOnHand', 8),
        );
        expect(payloads['stock-backup-count'], containsPair('delta', -2));
        expect(
          payloads['stock-backup-count'],
          containsPair('resultingOnHand', 6),
        );

        final movementsBefore = await restored.countStockMovements();
        final outboxBefore = await restored.countOutboxOperations();
        expect(
          await restored.changeStock(
            operationId: 'stock-backup-receive',
            productId: 'stock-backup-rice',
            kind: 'receive',
            quantity: 3,
            expectedOnHand: 5,
          ),
          8,
        );
        expect(
          await restored.changeStock(
            operationId: 'stock-backup-count',
            productId: 'stock-backup-rice',
            kind: 'count',
            quantity: 6,
            expectedOnHand: 8,
          ),
          6,
        );
        expect((await restored.readActiveProducts()).single.onHand, 6);
        expect(await restored.countStockMovements(), movementsBefore);
        expect(await restored.countOutboxOperations(), outboxBefore);
      } finally {
        await restored.close();
      }
    } finally {
      await source.close();
    }
  });

  test('encrypted backup preserves a pending wallet reversal and exact retry state', () async {
    final source = ShopDatabase.withCorrectionReceiptVerifier(
      executor: NativeDatabase.memory(),
      correctionReceiptVerifier: _backupCorrectionVerifier,
      testOnlyAllowUnconsumedAuthorization: true,
    );
    try {
      await source.addProduct(
        id: 'backup-reversal-product',
        name: 'Tea',
        priceMmk: 1500,
        openingStock: 3,
      );
      const lines = [
        ShopSaleLineInput(productId: 'backup-reversal-product', quantity: 2),
      ];
      await source.createWalletCheckoutIntent(
        operationId: 'backup-reversal-sale',
        merchant: MerchantWalletSetup(
          provider: 'KBZPay',
          merchantPhone: null,
          officialQrPayload: _syntheticStaticMmqr(),
          issuerConfirmed: true,
        ),
        lines: lines,
      );
      final sale = await source.recordSale(
        operationId: 'backup-reversal-sale',
        lines: lines,
        paymentMethod: 'kbzpay',
        walletCheckoutOperationId: 'backup-reversal-sale',
      );
      final command = await source.previewFullSaleReversal(
        operationId: 'backup-pending-reversal',
        saleId: sale.id,
        restockItems: true,
        reason: 'Full sale returned',
        confirmCashReturned: false,
      );
      final authorization = await _backupAuthorization(
        command.commandDigest,
        capability: 'shop.sale.reverse',
        receiptId: 'backup-reversal-receipt',
      );
      final sourceBinding = await _attachBackupWorkspace(source);
      await source.recordAuthorizedFullSaleReversal(
        command: command,
        authorization: authorization,
      );
      final reversalArchive = File('${directory.path}/wallet-reversal.smbak');
      await ShopBackup.exportEncrypted(
        database: source,
        archive: reversalArchive,
        password: _password,
        scratchRoot: directory,
      );
      final target = File('${directory.path}/wallet-reversal.sqlite');
      await ShopBackup.restoreIntoEmptyDatabase(
        archive: reversalArchive,
        target: target,
        password: _password,
        correctionReceiptVerifier: _backupCorrectionVerifier,
      );
      final restored = ShopDatabase.withCorrectionReceiptVerifier(
        executor: NativeDatabase(target),
        correctionReceiptVerifier: _backupCorrectionVerifier,
        testOnlyAllowUnconsumedAuthorization: true,
      );
      try {
        final restoredBinding = await restored.readManagedWorkspaceBinding();
        expect(restoredBinding?.workspaceId, sourceBinding.workspaceId);
        expect(restoredBinding?.attachedActorId, sourceBinding.attachedActorId);
        expect(
          restoredBinding?.discoveryContract,
          sourceBinding.discoveryContract,
        );
        expect(
          restoredBinding?.attachedAtMillis,
          sourceBinding.attachedAtMillis,
        );
        final recent = (await restored.readRecentSales()).single;
        expect(recent.reversal?.walletReconciliationPending, isTrue);
        expect(recent.reversal?.restockItems, isTrue);
        expect((await restored.readActiveProducts()).single.onHand, 3);
        await restored.recordAuthorizedFullSaleReversal(
          command: command,
          authorization: authorization,
        );
        expect((await restored.readActiveProducts()).single.onHand, 3);
        final reconciliation = await restored.previewWalletReconciliation(
          operationId: 'backup-wallet-confirmation',
          reversalId: command.operationId,
          outcome: 'money_returned',
          evidenceReference: 'Provider history receipt 99',
        );
        final confirmed = await restored.recordAuthorizedWalletReconciliation(
          command: reconciliation,
          authorization: await _backupAuthorization(
            reconciliation.commandDigest,
            capability: 'shop.sale.reconcile_wallet',
            receiptId: 'backup-confirmation-receipt',
          ),
        );
        expect(confirmed.walletReconciliationOutcome, 'money_returned');
        expect((await restored.readActiveProducts()).single.onHand, 3);
      } finally {
        await restored.close();
      }
    } finally {
      await source.close();
    }
  });

  test(
    'encrypted backup restores a cash reversal and closed-shift audit',
    () async {
      final source = await _closedCashReversalDatabase();
      try {
        final cashArchive = File('${directory.path}/cash-reversal-close.smbak');
        await ShopBackup.exportEncrypted(
          database: source,
          archive: cashArchive,
          password: _password,
          scratchRoot: directory,
        );
        final target = File('${directory.path}/cash-reversal-close.sqlite');
        await ShopBackup.restoreIntoEmptyDatabase(
          archive: cashArchive,
          target: target,
          password: _password,
          correctionReceiptVerifier: _backupCorrectionVerifier,
        );
        final restored = ShopDatabase.withCorrectionReceiptVerifier(
          executor: NativeDatabase(target),
          correctionReceiptVerifier: _backupCorrectionVerifier,
          testOnlyAllowUnconsumedAuthorization: true,
        );
        try {
          final shift = await restored.readLatestCashShift();
          expect(shift?.state, 'closed');
          expect(shift?.cashSalesTotalMmk, 3000);
          expect(shift?.cashReversalCount, 1);
          expect(shift?.cashReversalTotalMmk, 3000);
          expect(shift?.cashDrawerOutflowMmk, 3000);
          expect(shift?.expectedCashMmk, 5000);
          expect(shift?.differenceMmk, 0);
          final receipt = (await restored.readRecentSales()).single;
          expect(receipt.reversal?.cashDrawerDeltaMmk, -3000);
          expect(receipt.reversal?.restockItems, isTrue);
          expect((await restored.readActiveProducts()).single.onHand, 3);
          expect(await restored.countOutboxOperations(), 5);
        } finally {
          await restored.close();
        }
      } finally {
        await source.close();
      }
    },
  );

  test('v14 direct open and restore reject workspace binding and trigger tampering', () async {
    final base = File('${directory.path}/workspace-binding-base.sqlite');
    await _writeWalletReversalSnapshot(base);
    ShopBackup.verifySnapshot(
      base,
      expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
    );
    final cases = <({String name, void Function(Database) mutate})>[
      (
        name: 'binding-deleted',
        mutate: (connection) {
          connection.execute(
            'DROP TRIGGER shop_managed_workspace_binding_no_delete',
          );
          connection.execute('DELETE FROM shop_managed_workspace_binding');
          connection.execute(
            shopImmutableTriggerV11Sql(
              table: 'shop_managed_workspace_binding',
              operation: 'delete',
              message: 'Managed Shop workspace binding is immutable',
            ),
          );
        },
      ),
      (
        name: 'binding-deleted-with-forged-legacy-provenance',
        mutate: (connection) {
          connection.execute(
            'DROP TRIGGER shop_managed_workspace_binding_no_delete',
          );
          connection.execute('DELETE FROM shop_managed_workspace_binding');
          connection.execute(
            shopImmutableTriggerV11Sql(
              table: 'shop_managed_workspace_binding',
              operation: 'delete',
              message: 'Managed Shop workspace binding is immutable',
            ),
          );
          connection.execute(
            'INSERT INTO shop_v13_migration_provenance '
            "(singleton, reason) VALUES (1, 'legacy_unbound_correction_history')",
          );
        },
      ),
      (
        name: 'workspace-mismatch',
        mutate: (connection) {
          connection.execute(
            'DROP TRIGGER shop_managed_workspace_binding_no_update',
          );
          connection.execute(
            "UPDATE shop_managed_workspace_binding SET workspace_id = 'workspace-other'",
          );
          connection.execute(
            shopImmutableTriggerV11Sql(
              table: 'shop_managed_workspace_binding',
              operation: 'update',
              message: 'Managed Shop workspace binding is immutable',
            ),
          );
        },
      ),
      (
        name: 'malformed-actor',
        mutate: (connection) {
          connection.execute(
            'DROP TRIGGER shop_managed_workspace_binding_no_update',
          );
          connection.execute('PRAGMA ignore_check_constraints = ON');
          connection.execute(
            "UPDATE shop_managed_workspace_binding SET attached_actor_id = 'bad actor'",
          );
          connection.execute('PRAGMA ignore_check_constraints = OFF');
          connection.execute(
            shopImmutableTriggerV11Sql(
              table: 'shop_managed_workspace_binding',
              operation: 'update',
              message: 'Managed Shop workspace binding is immutable',
            ),
          );
        },
      ),
      (
        name: 'no-op-workspace-guard',
        mutate: (connection) {
          connection.execute(
            'DROP TRIGGER shop_sale_reversals_require_workspace_binding',
          );
          connection.execute('''
              CREATE TRIGGER shop_sale_reversals_require_workspace_binding
              BEFORE INSERT ON shop_sale_reversals BEGIN SELECT 1; END
            ''');
        },
      ),
    ];
    for (final testCase in cases) {
      final corrupt = File('${directory.path}/binding-${testCase.name}.sqlite');
      await corrupt.writeAsBytes(await base.readAsBytes());
      final connection = sqlite3.open(corrupt.path);
      try {
        testCase.mutate(connection);
      } finally {
        connection.close();
      }
      expect(
        () => ShopBackup.verifySnapshot(
          corrupt,
          expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
          allowRuntimeUnboundCorrectionHistory: true,
        ),
        throwsFormatException,
      );
      final opened = ShopDatabase.withCorrectionReceiptVerifier(
        executor: NativeDatabase(corrupt),
        correctionReceiptVerifier: _backupCorrectionVerifier,
        testOnlyAllowUnconsumedAuthorization: true,
      );
      try {
        await expectLater(
          opened.verifyReadyForUse(),
          throwsA(isA<StateError>()),
        );
      } finally {
        await opened.close();
      }
      await _expectAuthenticatedRestoreRejected(
        directory: directory,
        snapshot: corrupt,
        stem: 'binding-${testCase.name}',
        schemaVersion: ShopBackup.supportedSchemaVersion,
      );
    }
  });

  test(
    'backup verification and direct open reject base schema drift',
    () async {
      final base = File('${directory.path}/base-schema-contract.sqlite');
      await database.exportVerifiedLocalSnapshot(base);
      ShopBackup.verifySnapshot(
        base,
        expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
      );
      final cases = <({String name, void Function(Database) mutate})>[
        (
          name: 'missing-critical-index',
          mutate: (connection) =>
              connection.execute('DROP INDEX shop_cash_shifts_one_open'),
        ),
        (
          name: 'wrong-critical-index-target',
          mutate: (connection) {
            connection.execute('DROP INDEX shop_cash_shift_sales_shift_id');
            connection.execute(
              'CREATE INDEX shop_cash_shift_sales_shift_id ON shop_sales(id)',
            );
          },
        ),
        (
          name: 'extra-index',
          mutate: (connection) => connection.execute(
            'CREATE INDEX unexpected_shop_index ON shop_sales(id)',
          ),
        ),
        (
          name: 'extra-table',
          mutate: (connection) =>
              connection.execute('CREATE TABLE unexpected_shop_table (id) '),
        ),
        (
          name: 'extra-column',
          mutate: (connection) => connection.execute(
            'ALTER TABLE shop_products ADD COLUMN unexpected_value TEXT',
          ),
        ),
      ];
      for (final testCase in cases) {
        final corrupt = File(
          '${directory.path}/base-schema-${testCase.name}.sqlite',
        );
        await corrupt.writeAsBytes(await base.readAsBytes());
        final raw = sqlite3.open(corrupt.path);
        try {
          testCase.mutate(raw);
        } finally {
          raw.close();
        }
        expect(
          () => ShopBackup.verifySnapshot(
            corrupt,
            expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
          ),
          throwsFormatException,
        );
        final opened = ShopDatabase(NativeDatabase(corrupt));
        try {
          await expectLater(opened.countSales(), throwsA(isA<StateError>()));
        } finally {
          await opened.close();
        }
      }
    },
  );

  test(
    'v16 finalization proof tampering and orphan proofs fail open and restore',
    () async {
      final base = File('${directory.path}/proof-ledger-base.sqlite');
      await _writeWalletReversalSnapshot(base);
      ShopBackup.verifySnapshot(
        base,
        expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
      );
      final cases = <({String name, void Function(Database) mutate})>[
        (
          name: 'signature',
          mutate: (connection) => _mutateImmutableProofRow(
            connection,
            mutate: () => connection.execute(
              'UPDATE shop_correction_authorization_proofs SET signature = ?',
              [List<String>.filled(86, 'A').join()],
            ),
          ),
        ),
        (
          name: 'key-id',
          mutate: (connection) => _mutateImmutableProofRow(
            connection,
            mutate: () => connection.execute(
              "UPDATE shop_correction_authorization_proofs SET key_id = 'unknown-test-key'",
            ),
          ),
        ),
        (
          name: 'command',
          mutate: (connection) => _mutateImmutableProofRow(
            connection,
            mutate: () => connection.execute(
              'UPDATE shop_correction_authorization_proofs '
              'SET command_digest = ?',
              [List<String>.filled(64, '0').join()],
            ),
          ),
        ),
        (
          name: 'finalization-request',
          mutate: (connection) => _mutateImmutableProofRow(
            connection,
            mutate: () => connection.execute(
              'UPDATE shop_correction_authorization_proofs '
              "SET finalization_request_id = '55555555-5555-4555-8555-555555555555'",
            ),
          ),
        ),
        (
          name: 'finalized-at',
          mutate: (connection) => _mutateImmutableProofRow(
            connection,
            mutate: () => connection.execute(
              'UPDATE shop_correction_authorization_proofs '
              'SET issued_at_millis = issued_at_millis + 1, '
              'finalized_at_millis = finalized_at_millis + 1, '
              'verified_at_millis = verified_at_millis + 1, '
              'expires_at_millis = expires_at_millis + 1',
            ),
          ),
        ),
        (name: 'missing', mutate: _deleteImmutableProofRows),
        (name: 'orphan', mutate: _insertOrphanLegacyProof),
      ];
      for (final testCase in cases) {
        final corrupt = File(
          '${directory.path}/proof-ledger-${testCase.name}.sqlite',
        );
        await corrupt.writeAsBytes(await base.readAsBytes());
        final connection = sqlite3.open(corrupt.path);
        try {
          testCase.mutate(connection);
        } finally {
          connection.close();
        }

        final opened = ShopDatabase.withCorrectionReceiptVerifier(
          executor: NativeDatabase(corrupt),
          correctionReceiptVerifier: _backupCorrectionVerifier,
          testOnlyAllowUnconsumedAuthorization: true,
        );
        try {
          await expectLater(
            opened.verifyReadyForUse(),
            throwsA(isA<StateError>()),
          );
        } finally {
          await opened.close();
        }
        await _expectV14ProofRestoreRejected(
          directory: directory,
          snapshot: corrupt,
          stem: 'proof-ledger-${testCase.name}',
        );
      }
    },
  );

  test(
    'authenticated v14 restore rejects reversal digest and event corruption',
    () async {
      final base = File('${directory.path}/verifier-wallet-base.sqlite');
      await _writeWalletReversalSnapshot(base);
      ShopBackup.verifySnapshot(
        base,
        expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
      );
      final cases = <({String name, void Function(Database) mutate})>[
        (
          name: 'sale-snapshot-digest',
          mutate: (connection) => _mutateImmutableAuditRow(
            connection,
            table: 'shop_sale_reversals',
            mutate: () => connection.execute(
              'UPDATE shop_sale_reversals SET sale_snapshot_digest = ?',
              [List<String>.filled(64, '0').join()],
            ),
          ),
        ),
        (
          name: 'reversal-request',
          mutate: (connection) => _mutateImmutableAuditRow(
            connection,
            table: 'shop_sale_reversals',
            mutate: () => connection.execute(
              'UPDATE shop_sale_reversals SET request_fingerprint = ?',
              ['{}'],
            ),
          ),
        ),
        (
          name: 'reversal-command-digest',
          mutate: (connection) => _mutateImmutableAuditRow(
            connection,
            table: 'shop_sale_reversals',
            mutate: () => connection.execute(
              'UPDATE shop_sale_reversals '
              'SET authorization_command_digest = ?',
              [List<String>.filled(64, 'c').join()],
            ),
          ),
        ),
        (
          name: 'reversal-receipt-digest',
          mutate: (connection) => _mutateImmutableAuditRow(
            connection,
            table: 'shop_sale_reversals',
            mutate: () => connection.execute(
              'UPDATE shop_sale_reversals '
              'SET authorization_receipt_digest = ?',
              [List<String>.filled(64, '0').join()],
            ),
          ),
        ),
        (
          name: 'wallet-money-returned',
          mutate: (connection) {
            final row = connection.select(
              'SELECT payload_json FROM shop_sync_outbox '
              'WHERE operation_id = ?',
              ['verifier-wallet-reversal'],
            ).single;
            final payload = Map<String, dynamic>.from(
              jsonDecode(row['payload_json'] as String) as Map,
            );
            payload['moneyReturned'] = true;
            payload['externalReconciliationState'] = 'confirmed';
            connection.execute(
              'UPDATE shop_sync_outbox SET payload_json = ? '
              'WHERE operation_id = ?',
              [jsonEncode(payload), 'verifier-wallet-reversal'],
            );
          },
        ),
        (
          name: 'reversal-event-line',
          mutate: (connection) {
            final row = connection.select(
              'SELECT payload_json FROM shop_sync_outbox '
              'WHERE operation_id = ?',
              ['verifier-wallet-reversal'],
            ).single;
            final payload = Map<String, dynamic>.from(
              jsonDecode(row['payload_json'] as String) as Map,
            );
            final lines = List<dynamic>.from(payload['lines'] as List);
            final line = Map<String, dynamic>.from(lines.single as Map);
            line['quantity'] = (line['quantity'] as int) + 1;
            payload['lines'] = [line];
            connection.execute(
              'UPDATE shop_sync_outbox SET payload_json = ? '
              'WHERE operation_id = ?',
              [jsonEncode(payload), 'verifier-wallet-reversal'],
            );
          },
        ),
        (
          name: 'orphan-reversal-restock',
          mutate: (connection) => connection.execute(
            'INSERT INTO shop_stock_movements '
            '(id, sale_id, product_id, quantity_delta, reason, '
            'created_at_millis) VALUES (?, ?, ?, ?, ?, ?)',
            [
              'orphan-reversal-restock',
              'verifier-wallet-sale',
              'verifier-wallet-product',
              2,
              'sale_reversal_restock',
              DateTime.now().millisecondsSinceEpoch,
            ],
          ),
        ),
      ];
      for (final testCase in cases) {
        final corrupt = File(
          '${directory.path}/verifier-${testCase.name}.sqlite',
        );
        await corrupt.writeAsBytes(await base.readAsBytes());
        final connection = sqlite3.open(corrupt.path);
        try {
          testCase.mutate(connection);
        } finally {
          connection.close();
        }
        await _expectAuthenticatedRestoreRejected(
          directory: directory,
          snapshot: corrupt,
          stem: 'verifier-${testCase.name}',
          schemaVersion: ShopBackup.supportedSchemaVersion,
        );
      }
    },
  );

  test('authenticated v14 restore rejects reconciliation command and event corruption', () async {
    final base = File('${directory.path}/verifier-reconciled-base.sqlite');
    await _writeWalletReversalSnapshot(base, reconciled: true);
    ShopBackup.verifySnapshot(
      base,
      expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
    );
    final cases = <({String name, void Function(Database) mutate})>[
      (
        name: 'reconciliation-request',
        mutate: (connection) => _mutateImmutableAuditRow(
          connection,
          table: 'shop_wallet_reversal_reconciliations',
          mutate: () => connection.execute(
            'UPDATE shop_wallet_reversal_reconciliations '
            'SET request_fingerprint = ?',
            ['{}'],
          ),
        ),
      ),
      (
        name: 'reconciliation-command-digest',
        mutate: (connection) => _mutateImmutableAuditRow(
          connection,
          table: 'shop_wallet_reversal_reconciliations',
          mutate: () => connection.execute(
            'UPDATE shop_wallet_reversal_reconciliations '
            'SET authorization_command_digest = ?',
            [List<String>.filled(64, 'd').join()],
          ),
        ),
      ),
      (
        name: 'reconciliation-legacy-unbound-request',
        mutate: (connection) {
          final row = connection
              .select('SELECT * FROM shop_wallet_reversal_reconciliations')
              .single;
          final legacyFingerprint = jsonEncode(<String, Object>{
            'operationId': row['operation_id'] as String,
            'reversalId': row['reversal_id'] as String,
            'outcome': row['outcome'] as String,
            'evidenceReference': row['evidence_reference'] as String,
          });
          final commandDigest = crypto.sha256
              .convert(utf8.encode(legacyFingerprint))
              .toString();
          final receiptDigest =
              shopHistoricalCorrectionAuthorizationReceiptDigestV2(
                source: row['authorization_source'] as String,
                receiptId: row['authorization_receipt_id'] as String,
                workspaceId: row['authorization_workspace_id'] as String,
                actorId: row['authorized_actor_id'] as String,
                actorLabel: row['authorized_actor_label'] as String,
                actorRole: row['authorized_actor_role'] as String,
                capability: row['authorization_capability'] as String,
                commandDigest: commandDigest,
                issuedAtMillis: row['authorization_issued_at_millis'] as int,
                expiresAtMillis: row['authorization_expires_at_millis'] as int,
              );
          _mutateImmutableAuditRow(
            connection,
            table: 'shop_wallet_reversal_reconciliations',
            mutate: () => connection.execute(
              'UPDATE shop_wallet_reversal_reconciliations '
              'SET request_fingerprint = ?, '
              'authorization_command_digest = ?, '
              'authorization_receipt_digest = ?',
              [legacyFingerprint, commandDigest, receiptDigest],
            ),
          );
        },
      ),
      (
        name: 'reconciliation-receipt-metadata',
        mutate: (connection) => _mutateImmutableAuditRow(
          connection,
          table: 'shop_wallet_reversal_reconciliations',
          mutate: () => connection.execute(
            'UPDATE shop_wallet_reversal_reconciliations '
            'SET authorized_actor_label = ?',
            ['Tampered owner'],
          ),
        ),
      ),
      (
        name: 'reconciliation-money-returned',
        mutate: (connection) {
          final row = connection.select(
            'SELECT payload_json FROM shop_sync_outbox '
            'WHERE operation_id = ?',
            ['verifier-wallet-reconciliation'],
          ).single;
          final payload = Map<String, dynamic>.from(
            jsonDecode(row['payload_json'] as String) as Map,
          );
          payload['moneyReturned'] = false;
          connection.execute(
            'UPDATE shop_sync_outbox SET payload_json = ? '
            'WHERE operation_id = ?',
            [jsonEncode(payload), 'verifier-wallet-reconciliation'],
          );
        },
      ),
    ];
    for (final testCase in cases) {
      final corrupt = File(
        '${directory.path}/verifier-${testCase.name}.sqlite',
      );
      await corrupt.writeAsBytes(await base.readAsBytes());
      final connection = sqlite3.open(corrupt.path);
      try {
        testCase.mutate(connection);
      } finally {
        connection.close();
      }
      await _expectAuthenticatedRestoreRejected(
        directory: directory,
        snapshot: corrupt,
        stem: 'verifier-${testCase.name}',
        schemaVersion: ShopBackup.supportedSchemaVersion,
      );
    }
  });

  test('authenticated v14 restore rejects cash-close snapshot and event corruption', () async {
    final source = await _closedCashReversalDatabase();
    final base = File('${directory.path}/verifier-cash-base.sqlite');
    try {
      await source.exportVerifiedLocalSnapshot(base);
    } finally {
      await source.close();
    }
    ShopBackup.verifySnapshot(
      base,
      expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
    );
    final cases = <({String name, void Function(Database) mutate})>[
      (
        name: 'cash-close-reversal-total',
        mutate: (connection) => connection.execute(
          'UPDATE shop_cash_shifts '
          'SET cash_reversal_total_mmk = cash_reversal_total_mmk + 1',
        ),
      ),
      (
        name: 'cash-close-expected',
        mutate: (connection) => connection.execute(
          'UPDATE shop_cash_shifts '
          'SET expected_cash_mmk = expected_cash_mmk + 1',
        ),
      ),
      (
        name: 'cash-close-event',
        mutate: (connection) {
          final row = connection.select(
            'SELECT payload_json FROM shop_sync_outbox '
            'WHERE operation_id = ?',
            ['verifier-cash-close'],
          ).single;
          final payload = Map<String, dynamic>.from(
            jsonDecode(row['payload_json'] as String) as Map,
          );
          payload['cashDrawerOutflowMmk'] = 0;
          connection.execute(
            'UPDATE shop_sync_outbox SET payload_json = ? '
            'WHERE operation_id = ?',
            [jsonEncode(payload), 'verifier-cash-close'],
          );
        },
      ),
    ];
    for (final testCase in cases) {
      final corrupt = File(
        '${directory.path}/verifier-${testCase.name}.sqlite',
      );
      await corrupt.writeAsBytes(await base.readAsBytes());
      final connection = sqlite3.open(corrupt.path);
      try {
        testCase.mutate(connection);
      } finally {
        connection.close();
      }
      await _expectAuthenticatedRestoreRejected(
        directory: directory,
        snapshot: corrupt,
        stem: 'verifier-${testCase.name}',
        schemaVersion: ShopBackup.supportedSchemaVersion,
      );
    }
  });

  test(
    'encrypted export keeps an unfinished sale without recording it',
    () async {
      final source = ShopDatabase(NativeDatabase.memory());
      try {
        await source.addProduct(
          id: 'water',
          name: 'Water',
          priceMmk: 1200,
          openingStock: 5,
        );
        await source.saveCounterSaleDraft(
          operationId: 'unfinished-backup-1',
          quantities: const {'water': 2},
        );
        final draftArchive = File('${directory.path}/unfinished.smbak');
        await ShopBackup.exportEncrypted(
          database: source,
          archive: draftArchive,
          password: _password,
          scratchRoot: directory,
        );
        final target = File('${directory.path}/unfinished-restored.sqlite');
        await ShopBackup.restoreIntoEmptyDatabase(
          archive: draftArchive,
          target: target,
          password: _password,
        );
        final restored = ShopDatabase(NativeDatabase(target));
        try {
          final draft = await restored.readCounterSaleDraft();
          expect(draft?.operationId, 'unfinished-backup-1');
          expect(draft?.quantities, {'water': 2});
          expect((await restored.readActiveProducts()).single.onHand, 5);
          expect(await restored.countSales(), 0);
        } finally {
          await restored.close();
        }
      } finally {
        await source.close();
      }
    },
  );

  test(
    'restored pending wallet blocks other sales and completes only once',
    () async {
      final target = File('${directory.path}/wallet-restored.sqlite');
      await ShopBackup.restoreIntoEmptyDatabase(
        archive: archive,
        target: target,
        password: _password,
      );
      final restored = ShopDatabase(NativeDatabase(target));
      try {
        final pending = await restored.readPendingWalletCheckout();
        expect(pending?.operationId, 'backup-wallet-1');
        expect(pending?.paymentMethod, 'kbzpay');
        expect(pending?.totalMmk, 12000);
        expect(pending?.lines.single.productId, 'rice');
        expect(pending?.lines.single.quantity, 1);

        await expectLater(
          restored.recordCashSale(
            operationId: 'sale-during-restored-wallet',
            lines: const [ShopSaleLineInput(productId: 'rice', quantity: 1)],
          ),
          throwsStateError,
        );
        expect(await restored.countSales(), 1);
        expect((await restored.readActiveProducts()).single.onHand, 3);

        final first = await restored.recordSale(
          operationId: 'backup-wallet-1',
          lines: const [ShopSaleLineInput(productId: 'rice', quantity: 1)],
          paymentMethod: 'kbzpay',
          walletCheckoutOperationId: 'backup-wallet-1',
        );
        final retry = await restored.recordSale(
          operationId: 'backup-wallet-1',
          lines: const [ShopSaleLineInput(productId: 'rice', quantity: 1)],
          paymentMethod: 'kbzpay',
          walletCheckoutOperationId: 'backup-wallet-1',
        );
        expect(retry.id, first.id);
        expect(await restored.countSales(), 2);
        expect((await restored.readActiveProducts()).single.onHand, 2);
        expect(await restored.readPendingWalletCheckout(), isNull);
      } finally {
        await restored.close();
      }
    },
  );

  test(
    'encrypted backup restores a named held basket without stock or payment',
    () async {
      final source = ShopDatabase(NativeDatabase.memory());
      try {
        await source.addProduct(
          id: 'water',
          name: 'Water',
          priceMmk: 1200,
          openingStock: 5,
        );
        await source.saveCounterSaleDraft(
          operationId: 'held-backup-op',
          quantities: const {'water': 2},
        );
        await source.holdCounterSaleDraft(
          id: 'held-backup-id',
          name: 'Customer May',
          operationId: 'held-backup-op',
        );
        final heldArchive = File('${directory.path}/held.smbak');
        await ShopBackup.exportEncrypted(
          database: source,
          archive: heldArchive,
          password: _password,
          scratchRoot: directory,
        );
        final target = File('${directory.path}/held-restored.sqlite');
        await ShopBackup.restoreIntoEmptyDatabase(
          archive: heldArchive,
          target: target,
          password: _password,
        );
        final restored = ShopDatabase(NativeDatabase(target));
        try {
          final ticket = (await restored.readHeldSaleTickets()).single;
          expect(ticket.name, 'Customer May');
          expect(ticket.draft.quantities, {'water': 2});
          expect(await restored.readCounterSaleDraft(), isNull);
          expect((await restored.readActiveProducts()).single.onHand, 5);
          expect(await restored.countSales(), 0);
          expect(
            (await restored.reopenHeldSaleTicket(ticket.id)).operationId,
            'held-backup-op',
          );
        } finally {
          await restored.close();
        }
      } finally {
        await source.close();
      }
    },
  );

  test('merchant export hands only the encrypted archive to Save As', () async {
    File? handedArchive;
    String? suggestedName;
    final result = await ShopBackupExporter.export(
      database: database,
      password: _password,
      allowTestFileAccessWithoutScope: true,
      scratchRoot: directory,
      encryptedRoot: directory,
      now: DateTime(2026, 10, 22, 14, 5, 9),
      saveArchive: (encrypted, name) async {
        handedArchive = encrypted;
        suggestedName = name;
        final bytes = await encrypted.readAsBytes();
        expect(bytes.sublist(0, 4), ascii.encode('SMBK'));
        expect(
          utf8.decode(bytes, allowMalformed: true),
          isNot(contains('KAUNG')),
        );
        return 'chosen-document';
      },
    );
    expect(result, ShopBackupExportResult.saved);
    expect(suggestedName, 'SuperMega-Shop-20261022-140509');
    expect(await handedArchive!.exists(), isFalse);
    await _expectNoScratch(directory);
  });

  test('cancelling Save As removes the temporary encrypted archive', () async {
    File? handedArchive;
    final result = await ShopBackupExporter.export(
      database: database,
      password: _password,
      allowTestFileAccessWithoutScope: true,
      scratchRoot: directory,
      encryptedRoot: directory,
      saveArchive: (encrypted, _) async {
        handedArchive = encrypted;
        return null;
      },
    );
    expect(result, ShopBackupExportResult.cancelled);
    expect(await handedArchive!.exists(), isFalse);
    await _expectNoScratch(directory);
  });

  test('Save As failure preserves records and clears staging', () async {
    File? handedArchive;
    await expectLater(
      ShopBackupExporter.export(
        database: database,
        password: _password,
        allowTestFileAccessWithoutScope: true,
        scratchRoot: directory,
        encryptedRoot: directory,
        saveArchive: (encrypted, _) async {
          handedArchive = encrypted;
          throw StateError('simulated picker failure');
        },
      ),
      throwsStateError,
    );
    expect(await handedArchive!.exists(), isFalse);
    expect(await database.countSales(), 1);
    await _expectNoScratch(directory);
  });

  test('synthetic QA exporter rejects before path lookup or Save As', () async {
    var saverCalled = false;

    await expectLater(
      ShopBackupExporter.export(
        database: database,
        password: _password,
        runtimeScope: syntheticQaScope,
        saveArchive: (_, _) async {
          saverCalled = true;
          return 'must-not-save';
        },
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'shop_external_file_access_unavailable',
        ),
      ),
    );

    expect(saverCalled, isFalse);
    expect(
      await syntheticQaScope.temporaryRoot
          .list(recursive: true)
          .where((entry) => entry.path.contains('supermega-shop-export-'))
          .toList(),
      isEmpty,
    );
  });

  testWidgets('synthetic QA export screen saves only app-private evidence', (
    tester,
  ) async {
    var exportCalled = false;
    var saveAsCalled = false;
    final evidenceRoot = syntheticQaScope.syntheticEvidenceRoot!;
    Future<List<File>> evidenceFiles() async => evidenceRoot
        .list(followLinks: false)
        .where((entry) => entry is File && entry.path.endsWith('.smqa'))
        .cast<File>()
        .toList();
    // Directory and SQLite/crypto work needs the real async zone. Awaiting
    // Directory.list in the widget test's fake async zone can deadlock before
    // the export screen is even built.
    final before = await tester.runAsync(evidenceFiles);
    expect(before, isNotNull);
    final baseline = before!;
    final supportedHost = Platform.isAndroid || Platform.isWindows;

    if (!supportedHost) {
      await tester.pumpWidget(
        MaterialApp(
          home: ShopBackupExportScreen(
            database: database,
            myanmar: false,
            runtimeScope: syntheticQaScope,
          ),
        ),
      );
      await tester.enterText(find.byType(TextField).at(0), _password);
      await tester.enterText(find.byType(TextField).at(1), _password);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save synthetic QA evidence'),
            )
            .onPressed,
        isNull,
      );
    }

    await tester.pumpWidget(
      MaterialApp(
        home: ShopBackupExportScreen(
          database: database,
          myanmar: false,
          runtimeScope: syntheticQaScope,
          qaEvidenceStore: supportedHost
              ? null
              : ShopQaEvidenceStore.forTest(syntheticQaScope),
          saveArchive: (_, _) async {
            saveAsCalled = true;
            return 'must-not-save';
          },
          exportAction: (_) async {
            exportCalled = true;
            return ShopBackupExportResult.saved;
          },
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).at(0), _password);
    await tester.enterText(find.byType(TextField).at(1), _password);

    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pump();
    final listScroll = find.byType(Scrollable).first;
    final saveFinder = find.widgetWithText(
      FilledButton,
      'Save synthetic QA evidence',
    );
    await tester.scrollUntilVisible(saveFinder, 160, scrollable: listScroll);
    final saveButton = tester.widget<FilledButton>(saveFinder);
    expect(saveButton.onPressed, isNotNull);
    tester.state<ScrollableState>(listScroll).position.jumpTo(0);
    await tester.pump();
    expect(tester.state<ScrollableState>(listScroll).position.pixels, 0);
    // Await the real UI handler through file publication and cleanup. A new
    // filename alone does not mean that export has completed successfully.
    final exportFromButton = saveButton.onPressed! as Future<void> Function();
    await tester.runAsync(
      () => exportFromButton().timeout(const Duration(seconds: 60)),
    );
    await tester.pumpAndSettle();
    final successMessage = find.textContaining(
      'Synthetic QA recovery evidence saved',
    );
    expect(successMessage, findsOneWidget);
    final viewport = tester.getRect(find.byType(ListView).first);
    final message = tester.getRect(successMessage);
    expect(message.top, greaterThanOrEqualTo(viewport.top));
    expect(message.bottom, lessThanOrEqualTo(viewport.bottom));
    expect(exportCalled, isFalse);
    expect(saveAsCalled, isFalse);
    final after = await tester.runAsync(evidenceFiles);
    expect(after, isNotNull);
    expect(after, hasLength(baseline.length + 1));
    final newFiles = after!.where(
      (file) => !baseline.any((old) => old.path == file.path),
    );
    expect(newFiles, hasLength(1));
    final evidence = newFiles.single;
    expect(evidence.parent.absolute.path, evidenceRoot.absolute.path);
    final evidenceBytes = await tester.runAsync(evidence.readAsBytes);
    expect(evidenceBytes, isNotNull);
    expect(evidenceBytes!.sublist(0, 4), ascii.encode('SMQA'));
    final removed = await tester.runAsync(() async {
      await evidence.delete();
      return !await evidence.exists();
    });
    expect(removed, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'synthetic QA startup rejects before invoking the external picker',
    () async {
      var pickerCalled = false;

      await expectLater(
        pickShopBackupForRuntime(
          runtimeScope: syntheticQaScope,
          pickBackup: () async {
            pickerCalled = true;
            return XFile(archive.path);
          },
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'shop_external_file_access_unavailable',
          ),
        ),
      );

      expect(pickerCalled, isFalse);
    },
  );

  testWidgets('export screen validates the password before opening Save As', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    var pickerOpened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: ShopBackupExportScreen(
          database: database,
          myanmar: false,
          allowTestFileAccessWithoutScope: true,
          scratchRoot: directory,
          encryptedRoot: directory,
          saveArchive: (_, _) async {
            pickerOpened = true;
            return null;
          },
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('Choose where to save'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(find.text('Choose where to save'));
    await tester.pumpAndSettle();
    final warning = find.text('Use a password of at least 12 characters.');
    expect(warning, findsOneWidget);
    expect(tester.getRect(warning).bottom, lessThanOrEqualTo(600));
    expect(pickerOpened, isFalse);
  });

  testWidgets('export copy points to the real empty-device restore path', (
    tester,
  ) async {
    for (final myanmar in [false, true]) {
      tester.view.physicalSize = myanmar
          ? const Size(768, 1024)
          : const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          home: ShopBackupExportScreen(
            database: database,
            myanmar: myanmar,
            allowTestFileAccessWithoutScope: true,
            exportAction: (_) async => ShopBackupExportResult.cancelled,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final headings = myanmar
          ? const [
              'သိမ်းဆည်းမည့်အရာ',
              'လုံခြုံစွာ သိမ်းပါ',
              'ပြန်လည်ရယူနိုင်သည့် အခြေအနေ',
            ]
          : const ['What is saved', 'Keep it safe', 'Restore boundary'];
      for (final heading in headings) {
        expect(find.text(heading), findsOneWidget);
        expect(
          find.ancestor(
            of: find.text(heading),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.header == true,
            ),
          ),
          findsOneWidget,
        );
      }
      expect(
        find.text(
          myanmar
              ? 'ရောင်းအား၊ ပစ္စည်းပုံနှင့် ငွေပေးချေမှုဆက်တင်များ ပါဝင်သည်။'
              : 'Includes sales, photos and payment settings.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          myanmar
              ? 'ဖိုင်နှင့် စကားဝှက်ကို လုံခြုံစွာ သိမ်းပါ။ အွန်လိုင်းအရန်ကူး မရနိုင်သေးပါ။'
              : 'Keep the file and password safe. Online backup is not available.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          myanmar
              ? 'ဤစက်တွင် ဒေသတွင်း Shop မရှိသေးချိန် စတင်မျက်နှာပြင်မှ ဤကုဒ်ဝှက်ထားသည့်ဖိုင်ကို ပြန်လည်ရယူပါ။'
              : 'Restore this encrypted file from the start screen when this device has no local Shop yet.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('in-app restore'), findsNothing);
      expect(find.textContaining('အက်ပ်အတွင်း ပြန်လည်ရယူခြင်း'), findsNothing);
      expect(find.bySemanticsIdentifier('shop.backup.password'), findsOne);
      expect(
        find.bySemanticsIdentifier('shop.backup.password-confirm'),
        findsOne,
      );
      expect(find.bySemanticsIdentifier('shop.backup.export'), findsOne);
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('cancelled export never reports that a backup was saved', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ShopBackupExportScreen(
          database: database,
          myanmar: false,
          allowTestFileAccessWithoutScope: true,
          exportAction: (_) async => ShopBackupExportResult.cancelled,
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).at(0), _password);
    await tester.enterText(find.byType(TextField).at(1), _password);
    await tester.ensureVisible(find.text('Choose where to save'));
    await tester.pump();
    await tester.tap(find.text('Choose where to save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Save cancelled.'), findsOneWidget);
    expect(find.textContaining('Backup file saved.'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.liveRegion == true,
      ),
      findsOneWidget,
    );
  });

  testWidgets('saved and failed export outcomes remain live regions', (
    tester,
  ) async {
    for (final outcome in ['saved', 'failed']) {
      await tester.pumpWidget(
        MaterialApp(
          home: ShopBackupExportScreen(
            database: database,
            myanmar: false,
            allowTestFileAccessWithoutScope: true,
            exportAction: (_) async {
              if (outcome == 'failed') throw StateError('test failure');
              return ShopBackupExportResult.saved;
            },
          ),
        ),
      );
      await tester.enterText(find.byType(TextField).at(0), _password);
      await tester.enterText(find.byType(TextField).at(1), _password);
      await tester.ensureVisible(find.text('Choose where to save'));
      await tester.pump();
      await tester.tap(find.text('Choose where to save'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          outcome == 'saved'
              ? 'Backup file saved.'
              : 'Could not finish the export.',
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && widget.properties.liveRegion == true,
        ),
        findsOneWidget,
      );
    }
  });

  test('wrong password never creates a target', () async {
    final target = File(
      '${directory.path}${Platform.pathSeparator}wrong.sqlite',
    );
    await expectLater(
      ShopBackup.restoreIntoEmptyDatabase(
        archive: archive,
        target: target,
        password: 'a different long password',
      ),
      throwsFormatException,
    );
    expect(await target.exists(), isFalse);
  });

  test(
    'restore stages isolate observation and preserve failure cleanup',
    () async {
      final wrongTarget = File('${directory.path}/stage-wrong.sqlite');
      final wrongStages = <String>[];
      await expectLater(
        ShopBackup.restoreIntoEmptyDatabase(
          archive: archive,
          target: wrongTarget,
          password: 'a different long password',
          onStage: wrongStages.add,
        ),
        throwsFormatException,
      );
      expect(wrongStages, [
        'restore_archive_read_started',
        'restore_archive_read_complete',
      ]);
      expect(await wrongTarget.exists(), isFalse);

      final stoppedTarget = File('${directory.path}/stage-stopped.sqlite');
      final stoppedStages = <String>[];
      await expectLater(
        ShopBackup.restoreIntoEmptyDatabase(
          archive: archive,
          target: stoppedTarget,
          password: _password,
          onStage: stoppedStages.add,
          beforePublishForTest: () async =>
              throw StateError('stop before link'),
        ),
        throwsStateError,
      );
      expect(stoppedStages.last, 'restore_migration_verified');
      expect(await stoppedTarget.exists(), isFalse);
      expect(
        await ShopBackup.restoreMarkerFor(stoppedTarget).exists(),
        isFalse,
      );

      final restoredTarget = File('${directory.path}/stage-restored.sqlite');
      final observed = <String>[];
      await ShopBackup.restoreIntoEmptyDatabase(
        archive: archive,
        target: restoredTarget,
        password: _password,
        onStage: (stage) {
          observed.add(stage);
          throw StateError('observer failure must be ignored');
        },
      );
      expect(observed, [
        'restore_archive_read_started',
        'restore_archive_read_complete',
        'restore_decryption_complete',
        'restore_snapshot_verified',
        'restore_migration_verified',
        'restore_publication_started',
        'restore_file_published',
        'restore_publication_verified',
      ]);
      expect(await restoredTarget.exists(), isTrue);
      expect(
        await ShopBackup.restoreMarkerFor(restoredTarget).exists(),
        isFalse,
      );
    },
  );

  test(
    'merchant photos stay out of sync events and reject oversized input',
    () async {
      expect(await database.countOutboxOperations(), 2);
      await expectLater(
        database.saveProductThumbnail('rice', Uint8List(193 * 1024)),
        throwsArgumentError,
      );
      final brokenPng = Uint8List.fromList(_thumbnail);
      brokenPng[50] ^= 1;
      await expectLater(
        database.saveProductThumbnail('rice', brokenPng),
        throwsArgumentError,
      );
      expect(await database.readProductThumbnail('rice'), _thumbnail);
      expect(await database.countOutboxOperations(), 2);
    },
  );

  test('signed v2 audit proof migrates to v16 as historical-only', () async {
    final old = File('${directory.path}/shop-v14-signed-v2.sqlite');
    await _writeWalletReversalSnapshot(old);
    final raw = sqlite3.open(old.path);
    try {
      final reversal = raw.select('SELECT * FROM shop_sale_reversals').single;
      final receiptDigest =
          shopHistoricalCorrectionAuthorizationReceiptDigestV2(
            source: reversal['authorization_source'] as String,
            receiptId: reversal['authorization_receipt_id'] as String,
            workspaceId: reversal['authorization_workspace_id'] as String,
            actorId: reversal['authorized_actor_id'] as String,
            actorLabel: reversal['authorized_actor_label'] as String,
            actorRole: reversal['authorized_actor_role'] as String,
            capability: reversal['authorization_capability'] as String,
            commandDigest: reversal['authorization_command_digest'] as String,
            issuedAtMillis: reversal['authorization_issued_at_millis'] as int,
            expiresAtMillis: reversal['authorization_expires_at_millis'] as int,
          );
      final signature = await Ed25519().sign(
        utf8.encode(
          shopCorrectionAuthorizationSignatureMessage(
            keyId: _backupCorrectionKeyId,
            receiptDigest: receiptDigest,
          ),
        ),
        keyPair: _backupCorrectionKeyPair,
      );
      raw.execute('DROP TRIGGER shop_sale_reversals_no_update');
      raw.execute(
        'UPDATE shop_sale_reversals SET authorization_receipt_digest = ?',
        [receiptDigest],
      );
      raw.execute(
        shopImmutableTriggerV11Sql(
          table: 'shop_sale_reversals',
          operation: 'update',
          message: 'Shop reversal audit records are immutable',
        ),
      );
      for (final name in const [
        'shop_correction_authorization_proofs_no_update',
        'shop_correction_authorization_proofs_no_delete',
        'shop_sale_reversals_require_signed_proof',
        'shop_wallet_reconciliations_require_signed_proof',
      ]) {
        raw.execute('DROP TRIGGER $name');
      }
      raw.execute('DROP TABLE shop_correction_authorization_proofs');
      for (final definition
          in shopAuthorizationProofSchemaDefinitionsV14().values) {
        raw.execute(definition);
      }
      raw.execute(
        'INSERT INTO shop_correction_authorization_proofs '
        '(receipt_id, proof_kind, local_operation_id, receipt_digest, key_id, '
        'signature, workspace_id, actor_id, actor_label, actor_role, capability, '
        'source, command_digest, issued_at_millis, expires_at_millis, '
        'verified_at_millis) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          reversal['authorization_receipt_id'],
          shopCorrectionAuthorizationProofKindSignedV2,
          reversal['operation_id'],
          receiptDigest,
          _backupCorrectionKeyId,
          _base64UrlNoPadding(signature.bytes),
          reversal['authorization_workspace_id'],
          reversal['authorized_actor_id'],
          reversal['authorized_actor_label'],
          reversal['authorized_actor_role'],
          reversal['authorization_capability'],
          reversal['authorization_source'],
          reversal['authorization_command_digest'],
          reversal['authorization_issued_at_millis'],
          reversal['authorization_expires_at_millis'],
          reversal['authorization_verified_at_millis'],
        ],
      );
      _removeV16MemberObjectsForLegacyFixture(raw);
      raw.execute('PRAGMA user_version = 14');
    } finally {
      raw.close();
    }
    ShopBackup.verifySnapshot(old, expectedSchemaVersion: 14);

    final migrated = ShopDatabase.withCorrectionReceiptVerifier(
      executor: NativeDatabase(old),
      correctionReceiptVerifier: _backupCorrectionVerifier,
      testOnlyAllowUnconsumedAuthorization: true,
    );
    try {
      await migrated.verifyReadyForUse();
      expect(
        (await migrated.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        ShopBackup.supportedSchemaVersion,
      );
      final columns = await migrated
          .customSelect(
            'PRAGMA table_info(shop_correction_authorization_proofs)',
          )
          .get();
      expect(
        columns.map((row) => row.read<String>('name')),
        containsAll(['finalization_request_id', 'finalized_at_millis']),
      );
      final proof = await migrated
          .customSelect('SELECT * FROM shop_correction_authorization_proofs')
          .getSingle();
      final reversal = await migrated
          .customSelect('SELECT * FROM shop_sale_reversals')
          .getSingle();
      expect(
        proof.read<String>('proof_kind'),
        shopCorrectionAuthorizationProofKindSignedV2,
      );
      expect(
        proof.read<String>('receipt_digest'),
        reversal.read<String>('authorization_receipt_digest'),
      );
      expect(
        proof.read<String>('local_operation_id'),
        reversal.read<String>('operation_id'),
      );
      expect(proof.readNullable<String>('finalization_request_id'), isNull);
      expect(proof.readNullable<int>('finalized_at_millis'), isNull);

      final managedOwner = await managedOwnerTestAuthorizer(migrated);
      await migrated.openCashShift(
        operationId: 'v2-history-shift-open',
        operatorLabel: 'Owner',
        openingFloatMmk: 10000,
        staffActorId:
            (await migrated.readManagedWorkspaceBinding())!.attachedActorId,
        staffAuthorizer: managedOwner,
      );
      await migrated.addProduct(
        id: 'v2-history-new-product',
        name: 'New Tea',
        priceMmk: 1000,
        openingStock: 2,
      );
      final sale = await migrated.recordCashSale(
        operationId: 'v2-history-new-sale',
        lines: const [
          ShopSaleLineInput(productId: 'v2-history-new-product', quantity: 1),
        ],
        staffActorId:
            (await migrated.readManagedWorkspaceBinding())!.attachedActorId,
        staffAuthorizer: managedOwner,
      );
      final command = await migrated.previewFullSaleReversal(
        operationId: 'v2-history-new-reversal',
        saleId: sale.id,
        restockItems: true,
        reason: 'Customer returned the complete sale',
        confirmCashReturned: true,
      );
      await expectLater(
        migrated.recordAuthorizedFullSaleReversal(
          command: command,
          authorization: await _backupAuthorization(
            command.commandDigest,
            capability: 'shop.sale.reverse',
            receiptId: 'v2-history-new-receipt',
            historicalV2: true,
          ),
        ),
        throwsA(isA<StateError>()),
      );
      expect(await migrated.readSaleReversalForSale(sale.id), isNull);
    } finally {
      await migrated.close();
    }
  });

  test('v6 archive migrates to v16 before its catalog is published', () async {
    final legacy = File('${directory.path}/legacy-v6.sqlite');
    await database.exportVerifiedLocalSnapshot(legacy);
    final connection = sqlite3.open(legacy.path);
    try {
      _removeV11ObjectsForLegacyFixture(connection);
      connection.execute('ALTER TABLE shop_products DROP COLUMN reorder_level');
      connection.execute('DROP TABLE shop_product_images');
      connection.execute('DROP TABLE shop_counter_drafts');
      connection.execute('DROP TABLE shop_held_sales');
      connection.execute('PRAGMA user_version = 6');
    } finally {
      connection.close();
    }
    ShopBackup.verifySnapshot(legacy, expectedSchemaVersion: 6);
    final legacyArchive = File('${directory.path}/legacy-v6.smbak');
    await _writeAuthenticatedArchive(
      legacyArchive,
      await legacy.readAsBytes(),
      schemaVersion: 6,
    );
    final mismatchedArchive = File('${directory.path}/mismatched-v7.smbak');
    await _writeAuthenticatedArchive(
      mismatchedArchive,
      await legacy.readAsBytes(),
      schemaVersion: 7,
    );
    final mismatchedTarget = File('${directory.path}/mismatched-v7.sqlite');
    await expectLater(
      ShopBackup.restoreIntoEmptyDatabase(
        archive: mismatchedArchive,
        target: mismatchedTarget,
        password: _password,
      ),
      throwsFormatException,
    );
    expect(await mismatchedTarget.exists(), isFalse);
    final target = File('${directory.path}/legacy-v6-restored.sqlite');
    await ShopBackup.restoreIntoEmptyDatabase(
      archive: legacyArchive,
      target: target,
      password: _password,
    );
    ShopBackup.verifySnapshot(
      target,
      expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
    );
    final migrated = ShopDatabase(NativeDatabase(target));
    try {
      expect(
        (await migrated.readActiveProducts()).single.name,
        'KAUNG 90 Days Rice',
      );
      expect((await migrated.readActiveProducts()).single.reorderLevel, 5);
      expect(await migrated.readProductThumbnail('rice'), isNull);
      expect(
        (await migrated.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        ShopBackup.supportedSchemaVersion,
      );
    } finally {
      await migrated.close();
    }
  });

  test('v7 snapshot opens with a new empty counter draft table', () async {
    final old = File('${directory.path}/legacy-v7.sqlite');
    await database.exportVerifiedLocalSnapshot(old);
    final connection = sqlite3.open(old.path);
    try {
      _removeV11ObjectsForLegacyFixture(connection);
      connection.execute('ALTER TABLE shop_products DROP COLUMN reorder_level');
      connection.execute('DROP TABLE shop_counter_drafts');
      connection.execute('DROP TABLE shop_held_sales');
      connection.execute('PRAGMA user_version = 7');
    } finally {
      connection.close();
    }
    ShopBackup.verifySnapshot(old, expectedSchemaVersion: 7);
    final upgraded = ShopDatabase(NativeDatabase(old));
    try {
      expect(await upgraded.readCounterSaleDraft(), isNull);
      expect(
        (await upgraded.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        ShopBackup.supportedSchemaVersion,
      );
    } finally {
      await upgraded.close();
    }
  });

  test('v10 snapshot gains empty immutable reversal audit tables', () async {
    final old = File('${directory.path}/legacy-v10.sqlite');
    await database.exportVerifiedLocalSnapshot(old);
    final connection = sqlite3.open(old.path);
    try {
      _removeV11ObjectsForLegacyFixture(connection);
      connection.execute('PRAGMA user_version = 10');
      connection.execute('CREATE TABLE shop_sale_reversals (fake TEXT)');
      expect(
        () => ShopBackup.verifySnapshot(old, expectedSchemaVersion: 10),
        throwsFormatException,
      );
      connection.execute('DROP TABLE shop_sale_reversals');
      connection.execute('''
        CREATE TRIGGER shop_sales_no_update
        BEFORE UPDATE ON shop_sales BEGIN SELECT 1; END
      ''');
      expect(
        () => ShopBackup.verifySnapshot(old, expectedSchemaVersion: 10),
        throwsFormatException,
      );
      connection.execute('DROP TRIGGER shop_sales_no_update');
    } finally {
      connection.close();
    }
    ShopBackup.verifySnapshot(old, expectedSchemaVersion: 10);
    final upgraded = ShopDatabase(NativeDatabase(old));
    try {
      expect(await upgraded.readSaleReversalForSale('backup-sale-1'), isNull);
      expect(await upgraded.countSales(), 1);
      expect(
        (await upgraded.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        ShopBackup.supportedSchemaVersion,
      );
    } finally {
      await upgraded.close();
    }
    ShopBackup.verifySnapshot(
      old,
      expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
    );
  });

  test(
    'authenticated v11 correction backup migrates unbound and fails closed',
    () async {
      final legacy = File('${directory.path}/legacy-v11-correction.sqlite');
      await _writeWalletReversalSnapshot(legacy);
      final connection = sqlite3.open(legacy.path);
      try {
        _removeV12ObjectsForLegacyFixture(connection);
        connection.execute('PRAGMA user_version = 11');
      } finally {
        connection.close();
      }
      ShopBackup.verifySnapshot(legacy, expectedSchemaVersion: 11);

      final legacyArchive = File(
        '${directory.path}/legacy-v11-correction.smbak',
      );
      await _writeAuthenticatedArchive(
        legacyArchive,
        await legacy.readAsBytes(),
        schemaVersion: 11,
      );
      final target = File(
        '${directory.path}/legacy-v11-correction-restored.sqlite',
      );
      await ShopBackup.restoreIntoEmptyDatabase(
        archive: legacyArchive,
        target: target,
        password: _password,
      );
      final raw = sqlite3.open(target.path, mode: OpenMode.readOnly);
      try {
        expect(
          raw.select('PRAGMA user_version').single['user_version'],
          ShopBackup.supportedSchemaVersion,
        );
      } finally {
        raw.close();
      }

      final migrated = ShopDatabase.withCorrectionReceiptVerifier(
        executor: NativeDatabase(target),
        correctionReceiptVerifier: _backupCorrectionVerifier,
        testOnlyAllowUnconsumedAuthorization: true,
      );
      try {
        expect(await migrated.readManagedWorkspaceBinding(), isNull);
        expect(
          (await migrated.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          ShopBackup.supportedSchemaVersion,
        );
        final recent = (await migrated.readRecentSales()).single;
        expect(recent.reversal?.id, 'verifier-wallet-reversal');
        expect(recent.reversal?.walletReconciliationPending, isTrue);
        final command = await migrated.previewWalletReconciliation(
          operationId: 'legacy-v11-wallet-confirmation',
          reversalId: 'verifier-wallet-reversal',
          outcome: 'payment_not_received',
          evidenceReference: 'Legacy provider history reference',
        );
        final authorization = await _backupAuthorization(
          command.commandDigest,
          capability: 'shop.sale.reconcile_wallet',
          receiptId: 'legacy-v11-confirmation-receipt',
        );
        final unboundSnapshot = File(
          '${directory.path}/legacy-v11-migrated-unbound.sqlite',
        );
        await migrated.exportVerifiedLocalSnapshot(unboundSnapshot);
        expect(
          () => ShopBackup.verifySnapshot(
            unboundSnapshot,
            expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
          ),
          throwsFormatException,
        );
        ShopBackup.verifySnapshot(
          unboundSnapshot,
          expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
          allowRuntimeUnboundCorrectionHistory: true,
        );
        final outboxBefore = await migrated.countOutboxOperations();
        await expectLater(
          migrated.recordAuthorizedWalletReconciliation(
            command: command,
            authorization: authorization,
          ),
          throwsA(isA<StateError>()),
        );
        expect(await migrated.countOutboxOperations(), outboxBefore);
        await expectLater(
          migrated.attachAuthenticatedManagedWorkspace(
            const ShopAuthenticatedWorkspaceSelection(
              workspaceId: 'workspace-other',
              actorId: 'owner-other',
            ),
          ),
          throwsA(isA<StateError>()),
        );
        await _attachBackupWorkspace(migrated);
        final confirmed = await migrated.recordAuthorizedWalletReconciliation(
          command: command,
          authorization: authorization,
        );
        expect(confirmed.walletReconciliationOutcome, 'payment_not_received');
        expect(await migrated.countOutboxOperations(), outboxBefore + 1);
        final attachedSnapshot = File(
          '${directory.path}/legacy-v11-migrated-attached.sqlite',
        );
        await migrated.exportVerifiedLocalSnapshot(attachedSnapshot);
        ShopBackup.verifySnapshot(
          attachedSnapshot,
          expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
        );
      } finally {
        await migrated.close();
      }
    },
  );

  test(
    'authentic four-key v11 wallet reconciliation upgrades and exports',
    () async {
      final legacy = File(
        '${directory.path}/legacy-v11-four-key-direct.sqlite',
      );
      await _writeLegacyV11FourKeyWalletReconciliationSnapshot(legacy);

      final migrated = ShopDatabase.withCorrectionReceiptVerifier(
        executor: NativeDatabase(legacy),
        correctionReceiptVerifier: _backupCorrectionVerifier,
        testOnlyAllowUnconsumedAuthorization: true,
      );
      try {
        final recent = (await migrated.readRecentSales()).single;
        expect(recent.reversal?.walletReconciliationOutcome, 'money_returned');
        await _expectLegacyV11WalletReconciliationProof(migrated);
        await _attachBackupWorkspace(migrated);
        final salesBefore = await migrated.countSales();
        final stockBefore = (await migrated.readActiveProducts()).single.onHand;
        final outboxBefore = await migrated.countOutboxOperations();
        final archive = File(
          '${directory.path}/legacy-v11-four-key-direct.smbak',
        );

        await ShopBackup.exportEncrypted(
          database: migrated,
          archive: archive,
          password: _password,
          scratchRoot: directory,
        );

        expect(await archive.exists(), isTrue);
        expect(await migrated.countSales(), salesBefore);
        expect(
          (await migrated.readActiveProducts()).single.onHand,
          stockBefore,
        );
        expect(await migrated.countOutboxOperations(), outboxBefore);
      } finally {
        await migrated.close();
      }
    },
  );

  test(
    'authentic encrypted four-key v11 wallet archive restores once',
    () async {
      final legacy = File(
        '${directory.path}/legacy-v11-four-key-archive.sqlite',
      );
      await _writeLegacyV11FourKeyWalletReconciliationSnapshot(legacy);
      final archive = File(
        '${directory.path}/legacy-v11-four-key-archive.smbak',
      );
      await _writeAuthenticatedArchive(
        archive,
        await legacy.readAsBytes(),
        schemaVersion: 11,
      );
      final target = File(
        '${directory.path}/legacy-v11-four-key-restored.sqlite',
      );

      await ShopBackup.restoreIntoEmptyDatabase(
        archive: archive,
        target: target,
        password: _password,
        correctionReceiptVerifier: _backupCorrectionVerifier,
      );

      final restored = ShopDatabase.withCorrectionReceiptVerifier(
        executor: NativeDatabase(target),
        correctionReceiptVerifier: _backupCorrectionVerifier,
        testOnlyAllowUnconsumedAuthorization: true,
      );
      try {
        final recent = (await restored.readRecentSales()).single;
        expect(recent.reversal?.walletReconciliationOutcome, 'money_returned');
        await _expectLegacyV11WalletReconciliationProof(restored);
        expect(await restored.countSales(), 1);
        expect((await restored.readActiveProducts()).single.onHand, 3);
        expect(await restored.countOutboxOperations(), 4);
      } finally {
        await restored.close();
      }
    },
  );

  test('signed v2 four-key wallet reconciliation still fails closed', () async {
    final snapshot = File(
      '${directory.path}/signed-v2-four-key-reconciliation.sqlite',
    );
    await _writeWalletReversalSnapshot(snapshot, reconciled: true);
    await _rewriteWalletReconciliationAsSignedV2FourKey(snapshot);
    final connection = sqlite3.open(snapshot.path, mode: OpenMode.readOnly);
    try {
      final reconciliation = connection
          .select('SELECT * FROM shop_wallet_reversal_reconciliations')
          .single;
      final proof = connection.select(
        'SELECT * FROM shop_correction_authorization_proofs '
        'WHERE capability = ?',
        ['shop.sale.reconcile_wallet'],
      ).single;
      expect(proof['proof_kind'], 'signed_v2');
      expect(
        proof['command_digest'],
        reconciliation['authorization_command_digest'],
      );
      expect(
        proof['receipt_digest'],
        reconciliation['authorization_receipt_digest'],
      );
      expect(
        await _backupCorrectionVerifier.verify(
          ShopCorrectionAuthorization(
            receiptId: proof['receipt_id'] as String,
            receiptDigest: proof['receipt_digest'] as String,
            workspaceId: proof['workspace_id'] as String,
            actorId: proof['actor_id'] as String,
            actorLabel: proof['actor_label'] as String,
            actorRole: proof['actor_role'] as String,
            capability: proof['capability'] as String,
            source: proof['source'] as String,
            commandDigest: proof['command_digest'] as String,
            issuedAtMillis: proof['issued_at_millis'] as int,
            expiresAtMillis: proof['expires_at_millis'] as int,
            keyId: proof['key_id'] as String,
            signature: proof['signature'] as String,
          ),
        ),
        isTrue,
      );
    } finally {
      connection.close();
    }

    expect(
      () => ShopBackup.verifySnapshot(
        snapshot,
        expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
      ),
      throwsFormatException,
    );
  });

  test(
    'authenticated profile-v11 backup migrates to v14 without rewriting data',
    () async {
      final legacy = File('${directory.path}/legacy-v11-profile.sqlite');
      await database.exportVerifiedLocalSnapshot(legacy);
      final connection = sqlite3.open(legacy.path);
      try {
        connection.execute(
          'INSERT INTO shop_business_profile '
          '(singleton_key, schema_id, template_id, template_version, '
          'updated_at_millis) VALUES (1, ?, ?, 1, ?)',
          [
            'supermega.shop.business_profile.v1',
            'cafe-takeaway',
            1729555200000,
          ],
        );
        _removeWorkspaceObjectsKeepingProfile(connection);
        _removeCorrectionObjectsKeepingProfile(connection);
        connection.execute('PRAGMA user_version = 11');
      } finally {
        connection.close();
      }
      ShopBackup.verifySnapshot(legacy, expectedSchemaVersion: 11);

      final archive = File('${directory.path}/legacy-v11-profile.smbak');
      await _writeAuthenticatedArchive(
        archive,
        await legacy.readAsBytes(),
        schemaVersion: 11,
      );
      final target = File(
        '${directory.path}/legacy-v11-profile-restored.sqlite',
      );
      await ShopBackup.restoreIntoEmptyDatabase(
        archive: archive,
        target: target,
        password: _password,
      );
      final migrated = ShopDatabase(NativeDatabase(target));
      try {
        expect(
          (await migrated.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          ShopBackup.supportedSchemaVersion,
        );
        final profile = await migrated
            .customSelect(
              'SELECT schema_id, template_id, template_version, updated_at_millis '
              'FROM shop_business_profile',
            )
            .getSingle();
        expect(
          profile.read<String>('schema_id'),
          'supermega.shop.business_profile.v1',
        );
        expect(profile.read<String>('template_id'), 'cafe-takeaway');
        expect(profile.read<int>('template_version'), 1);
        expect(profile.read<int>('updated_at_millis'), 1729555200000);
        expect(await migrated.readManagedWorkspaceBinding(), isNull);
        expect(await migrated.countSales(), 1);
        expect(
          await migrated
              .customSelect('SELECT 1 FROM shop_sale_reversals')
              .get(),
          isEmpty,
        );
      } finally {
        await migrated.close();
      }
      ShopBackup.verifySnapshot(
        target,
        expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
      );
    },
  );

  test(
    'v13 correction history migrates as explicit unverified legacy proof',
    () async {
      final legacy = File('${directory.path}/legacy-correction-v13.sqlite');
      await _writeWalletReversalSnapshot(legacy, reconciled: true);
      final raw = sqlite3.open(legacy.path);
      try {
        _removeV14AuthorizationProofsForLegacyFixture(raw);
        raw.execute('PRAGMA user_version = 13');
      } finally {
        raw.close();
      }
      ShopBackup.verifySnapshot(legacy, expectedSchemaVersion: 13);

      final migrated = ShopDatabase(NativeDatabase(legacy));
      try {
        await migrated.verifyReadyForUse();
        expect(
          (await migrated.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          ShopBackup.supportedSchemaVersion,
        );
        final proofs = await migrated
            .customSelect(
              'SELECT proof_kind, key_id, signature, capability '
              'FROM shop_correction_authorization_proofs ORDER BY capability',
            )
            .get();
        expect(proofs, hasLength(2));
        expect(
          proofs.map((proof) => proof.read<String>('proof_kind')),
          everyElement(shopCorrectionAuthorizationProofKindLegacyV1),
        );
        expect(
          proofs.map((proof) => proof.readNullable<String>('key_id')),
          everyElement(isNull),
        );
        expect(
          proofs.map((proof) => proof.readNullable<String>('signature')),
          everyElement(isNull),
        );
        expect(
          proofs.map((proof) => proof.read<String>('capability')).toSet(),
          {'shop.sale.reverse', 'shop.sale.reconcile_wallet'},
        );
        final reversal = (await migrated.readRecentSales()).single.reversal!;
        expect(
          reversal.authorizationProofKind,
          shopCorrectionAuthorizationProofKindLegacyV1,
        );
        expect(
          reversal.walletReconciliationProofKind,
          shopCorrectionAuthorizationProofKindLegacyV1,
        );
      } finally {
        await migrated.close();
      }
      ShopBackup.verifySnapshot(
        legacy,
        expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
      );
    },
  );

  test(
    'malformed v13 authorization evidence rolls back migration and restore',
    () async {
      final legacy = File(
        '${directory.path}/malformed-v13-authorization.sqlite',
      );
      await _writeWalletReversalSnapshot(legacy);
      final raw = sqlite3.open(legacy.path);
      try {
        _removeV14AuthorizationProofsForLegacyFixture(raw);
        final reversal = raw
            .select('SELECT * FROM shop_sale_reversals LIMIT 1')
            .single;
        const malformedActorLabel = ' Backup test owner ';
        final legacyDigest = shopLegacyCorrectionAuthorizationReceiptDigestV1(
          source: reversal['authorization_source'] as String,
          receiptId: reversal['authorization_receipt_id'] as String,
          workspaceId: reversal['authorization_workspace_id'] as String,
          actorId: reversal['authorized_actor_id'] as String,
          actorLabel: malformedActorLabel,
          actorRole: reversal['authorized_actor_role'] as String,
          capability: reversal['authorization_capability'] as String,
          commandDigest: reversal['authorization_command_digest'] as String,
          issuedAtMillis: reversal['authorization_issued_at_millis'] as int,
          expiresAtMillis: reversal['authorization_expires_at_millis'] as int,
        );
        _mutateImmutableAuditRow(
          raw,
          table: 'shop_sale_reversals',
          mutate: () => raw.execute(
            'UPDATE shop_sale_reversals SET authorized_actor_label = ?, '
            'authorization_receipt_digest = ?',
            [malformedActorLabel, legacyDigest],
          ),
        );
        raw.execute('PRAGMA user_version = 13');
      } finally {
        raw.close();
      }

      ShopBackup.verifySnapshot(legacy, expectedSchemaVersion: 13);
      for (var attempt = 0; attempt < 2; attempt++) {
        final reopened = ShopDatabase.withCorrectionReceiptVerifier(
          executor: NativeDatabase(legacy),
          correctionReceiptVerifier: _backupCorrectionVerifier,
          testOnlyAllowUnconsumedAuthorization: true,
        );
        try {
          await expectLater(
            reopened.verifyReadyForUse(),
            throwsA(isA<StateError>()),
          );
        } finally {
          await reopened.close();
        }
        final unchanged = sqlite3.open(legacy.path);
        try {
          expect(unchanged.userVersion, 13);
          expect(
            unchanged.select(
              "SELECT 1 FROM sqlite_master WHERE type = 'table' "
              "AND name = 'shop_correction_authorization_proofs'",
            ),
            isEmpty,
          );
          expect(
            unchanged
                .select(
                  'SELECT authorized_actor_label FROM shop_sale_reversals',
                )
                .single['authorized_actor_label'],
            ' Backup test owner ',
          );
        } finally {
          unchanged.close();
        }
      }

      final archive = File(
        '${directory.path}/malformed-v13-authorization.smbak',
      );
      await _writeAuthenticatedArchive(
        archive,
        await legacy.readAsBytes(),
        schemaVersion: 13,
      );
      final target = File(
        '${directory.path}/malformed-v13-authorization-restored.sqlite',
      );
      await expectLater(
        ShopBackup.restoreIntoEmptyDatabase(
          archive: archive,
          target: target,
          password: _password,
          correctionReceiptVerifier: _backupCorrectionVerifier,
        ),
        throwsA(anyOf(isA<FormatException>(), isA<StateError>())),
      );
      expect(await target.exists(), isFalse);
      await _expectNoScratch(directory);
    },
  );

  test(
    'v14 detects deletion of legacy unbound correction provenance',
    () async {
      final legacy = File('${directory.path}/legacy-v11-provenance.sqlite');
      await _writeWalletReversalSnapshot(legacy);
      final source = sqlite3.open(legacy.path);
      try {
        _removeV12ObjectsForLegacyFixture(source);
        source.execute('PRAGMA user_version = 11');
      } finally {
        source.close();
      }

      final migrated = ShopDatabase(NativeDatabase(legacy));
      try {
        expect((await migrated.readRecentSales()).single.reversal, isNotNull);
        final marker = await migrated
            .customSelect('SELECT reason FROM shop_v13_migration_provenance')
            .getSingle();
        expect(
          marker.read<String>('reason'),
          'legacy_unbound_correction_history',
        );
      } finally {
        await migrated.close();
      }
      ShopBackup.verifySnapshot(
        legacy,
        expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
        allowRuntimeUnboundCorrectionHistory: true,
      );

      final tamper = sqlite3.open(legacy.path);
      try {
        tamper.execute('DELETE FROM shop_v13_migration_provenance');
      } finally {
        tamper.close();
      }
      expect(
        () => ShopBackup.verifySnapshot(
          legacy,
          expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
          allowRuntimeUnboundCorrectionHistory: true,
        ),
        throwsFormatException,
      );
      final reopened = ShopDatabase(NativeDatabase(legacy));
      try {
        await expectLater(reopened.countSales(), throwsA(isA<StateError>()));
      } finally {
        await reopened.close();
      }
    },
  );

  test('exact profile-workspace collision v12 repairs to v14 with an empty binding', () async {
    final collision = File('${directory.path}/profile-collision-v12.sqlite');
    await database.exportVerifiedLocalSnapshot(collision);
    final connection = sqlite3.open(collision.path);
    try {
      connection.execute(
        'INSERT INTO shop_business_profile '
        '(singleton_key, schema_id, template_id, template_version, '
        'updated_at_millis) VALUES (1, ?, ?, 1, ?)',
        [
          'supermega.shop.business_profile.v1',
          'beauty-household',
          1729555200001,
        ],
      );
      _removeCorrectionObjectsForCollisionFixture(connection);
      connection.execute('PRAGMA user_version = 12');
    } finally {
      connection.close();
    }
    ShopBackup.verifySnapshot(collision, expectedSchemaVersion: 12);

    final archive = File('${directory.path}/profile-collision-v12.smbak');
    await _writeAuthenticatedArchive(
      archive,
      await collision.readAsBytes(),
      schemaVersion: 12,
    );
    final target = File(
      '${directory.path}/profile-collision-v12-restored.sqlite',
    );
    await ShopBackup.restoreIntoEmptyDatabase(
      archive: archive,
      target: target,
      password: _password,
    );
    final migrated = ShopDatabase(NativeDatabase(target));
    try {
      expect(
        (await migrated.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        ShopBackup.supportedSchemaVersion,
      );
      expect(
        (await migrated
                .customSelect('SELECT template_id FROM shop_business_profile')
                .getSingle())
            .read<String>('template_id'),
        'beauty-household',
      );
      expect(await migrated.readManagedWorkspaceBinding(), isNull);
      expect(
        await migrated.customSelect('SELECT 1 FROM shop_sale_reversals').get(),
        isEmpty,
      );
    } finally {
      await migrated.close();
    }
    ShopBackup.verifySnapshot(
      target,
      expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
    );
  });

  test(
    'exact correction-workspace v12 preserves binding and reversal at v14',
    () async {
      final legacy = File('${directory.path}/legacy-correction-v12.sqlite');
      await _writeWalletReversalSnapshot(legacy);
      final connection = sqlite3.open(legacy.path);
      try {
        _removeV14AuthorizationProofsForLegacyFixture(connection);
        connection.execute('DROP TABLE shop_business_profile');
        connection.execute('DROP TABLE shop_v13_migration_provenance');
        connection.execute('PRAGMA user_version = 12');
      } finally {
        connection.close();
      }
      ShopBackup.verifySnapshot(legacy, expectedSchemaVersion: 12);
      final migrated = ShopDatabase(NativeDatabase(legacy));
      try {
        expect(
          (await migrated.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          ShopBackup.supportedSchemaVersion,
        );
        expect(
          (await migrated.readManagedWorkspaceBinding())?.workspaceId,
          'workspace-backup-test',
        );
        final recent = (await migrated.readRecentSales()).single;
        expect(recent.reversal?.id, 'verifier-wallet-reversal');
        expect(recent.reversal?.walletReconciliationPending, isTrue);
        expect(
          await migrated
              .customSelect('SELECT 1 FROM shop_business_profile')
              .get(),
          isEmpty,
        );
      } finally {
        await migrated.close();
      }
      ShopBackup.verifySnapshot(
        legacy,
        expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
      );
    },
  );

  test(
    'runtime preflight accepts only the exact unbound correction-v12 shape',
    () async {
      final legacy = File('${directory.path}/unbound-correction-v12.sqlite');
      await _writeWalletReversalSnapshot(legacy);
      final connection = sqlite3.open(legacy.path);
      try {
        _removeV14AuthorizationProofsForLegacyFixture(connection);
        connection.execute('DROP TABLE shop_business_profile');
        connection.execute('DROP TABLE shop_v13_migration_provenance');
        connection.execute(
          'DROP TRIGGER shop_managed_workspace_binding_no_delete',
        );
        connection.execute('DELETE FROM shop_managed_workspace_binding');
        connection.execute(
          shopImmutableTriggerV11Sql(
            table: 'shop_managed_workspace_binding',
            operation: 'delete',
            message: 'Managed Shop workspace binding is immutable',
          ),
        );
        connection.execute('PRAGMA user_version = 12');
      } finally {
        connection.close();
      }

      expect(
        () => ShopBackup.verifySnapshot(legacy, expectedSchemaVersion: 12),
        throwsFormatException,
      );
      ShopBackup.verifySnapshot(
        legacy,
        expectedSchemaVersion: 12,
        allowRuntimeUnboundCorrectionHistory: true,
      );
    },
  );

  test('both schema-11 meanings fail closed before mutation', () async {
    final mixed = File('${directory.path}/mixed-v11.sqlite');
    await database.exportVerifiedLocalSnapshot(mixed);
    final connection = sqlite3.open(mixed.path);
    try {
      _removeWorkspaceObjectsKeepingProfile(connection);
      connection.execute('PRAGMA user_version = 11');
    } finally {
      connection.close();
    }
    expect(
      () => ShopBackup.verifySnapshot(mixed, expectedSchemaVersion: 11),
      throwsFormatException,
    );
    final upgrading = ShopDatabase(NativeDatabase(mixed));
    try {
      await expectLater(upgrading.countSales(), throwsA(isA<StateError>()));
    } finally {
      await upgrading.close();
    }
    final after = sqlite3.open(mixed.path, mode: OpenMode.readOnly);
    try {
      expect(after.select('PRAGMA user_version').single['user_version'], 11);
      final names = after
          .select("SELECT name FROM sqlite_master WHERE type = 'table'")
          .map((row) => row['name'])
          .toSet();
      expect(names, contains('shop_business_profile'));
      expect(names, contains('shop_sale_reversals'));
      expect(names, isNot(contains('shop_managed_workspace_binding')));
    } finally {
      after.close();
    }
  });

  test(
    'authenticated v10 restores reject case-insensitive reserved v11 names',
    () async {
      final cases = <({String name, void Function(Database) mutate})>[
        (
          name: 'table',
          mutate: (connection) => connection.execute(
            'CREATE TABLE SHOP_SALE_REVERSALS (fake TEXT)',
          ),
        ),
        (
          name: 'trigger',
          mutate: (connection) => connection.execute('''
            CREATE TRIGGER SHOP_SALES_NO_UPDATE
            BEFORE UPDATE ON shop_sales BEGIN SELECT 1; END
          '''),
        ),
        (
          name: 'view',
          mutate: (connection) => connection.execute(
            'CREATE VIEW Shop_Sale_Reversals AS SELECT id FROM shop_sales',
          ),
        ),
        (
          name: 'index',
          mutate: (connection) => connection.execute(
            'CREATE INDEX Shop_Sales_No_Update ON shop_sales(id)',
          ),
        ),
        (
          name: 'shift-column',
          mutate: (connection) => connection.execute(
            'ALTER TABLE shop_cash_shifts '
            'ADD COLUMN CASH_REVERSAL_COUNT INTEGER',
          ),
        ),
      ];

      for (final testCase in cases) {
        final legacy = File(
          '${directory.path}/legacy-reserved-${testCase.name}.sqlite',
        );
        await database.exportVerifiedLocalSnapshot(legacy);
        final connection = sqlite3.open(legacy.path);
        try {
          _removeV11ObjectsForLegacyFixture(connection);
          connection.execute('PRAGMA user_version = 10');
          testCase.mutate(connection);
        } finally {
          connection.close();
        }
        await _expectAuthenticatedRestoreRejected(
          directory: directory,
          snapshot: legacy,
          stem: 'legacy-reserved-${testCase.name}',
          schemaVersion: 10,
        );
      }
    },
  );

  test(
    'direct v10 migration rejects a mixed-case reserved v11 table',
    () async {
      final legacy = File('${directory.path}/legacy-direct-mixed-case.sqlite');
      await database.exportVerifiedLocalSnapshot(legacy);
      final connection = sqlite3.open(legacy.path);
      try {
        _removeV11ObjectsForLegacyFixture(connection);
        connection.execute('PRAGMA user_version = 10');
        connection.execute('CREATE TABLE SHOP_SALE_REVERSALS (fake TEXT)');
      } finally {
        connection.close();
      }
      final upgrading = ShopDatabase(NativeDatabase(legacy));
      try {
        await expectLater(upgrading.countSales(), throwsA(isA<StateError>()));
      } finally {
        await upgrading.close();
      }
    },
  );

  test('direct v10 migration rejects a missing critical base index', () async {
    final legacy = File('${directory.path}/legacy-v10-missing-index.sqlite');
    await database.exportVerifiedLocalSnapshot(legacy);
    final connection = sqlite3.open(legacy.path);
    try {
      _removeV11ObjectsForLegacyFixture(connection);
      connection.execute('DROP INDEX shop_cash_shifts_one_open');
      connection.execute('PRAGMA user_version = 10');
    } finally {
      connection.close();
    }
    final upgrading = ShopDatabase(NativeDatabase(legacy));
    try {
      await expectLater(upgrading.countSales(), throwsA(isA<StateError>()));
    } finally {
      await upgrading.close();
    }
    final after = sqlite3.open(legacy.path, mode: OpenMode.readOnly);
    try {
      expect(after.select('PRAGMA user_version').single['user_version'], 10);
      expect(
        after.select(
          "SELECT 1 FROM sqlite_master WHERE name = 'shop_sale_reversals'",
        ),
        isEmpty,
      );
    } finally {
      after.close();
    }
  });

  test(
    'v11 verification and migration reject a reserved v12 binding table',
    () async {
      final legacy = File('${directory.path}/legacy-v11-reserved-v12.sqlite');
      await database.exportVerifiedLocalSnapshot(legacy);
      final connection = sqlite3.open(legacy.path);
      try {
        _removeV12ObjectsForLegacyFixture(connection);
        connection.execute('PRAGMA user_version = 11');
        connection.execute(
          'CREATE TABLE SHOP_MANAGED_WORKSPACE_BINDING (fake TEXT)',
        );
      } finally {
        connection.close();
      }
      expect(
        () => ShopBackup.verifySnapshot(legacy, expectedSchemaVersion: 11),
        throwsFormatException,
      );
      final upgrading = ShopDatabase(NativeDatabase(legacy));
      try {
        await expectLater(upgrading.countSales(), throwsA(isA<StateError>()));
      } finally {
        await upgrading.close();
      }
    },
  );

  test(
    'v9 database gains an empty held-sale table without stock writes',
    () async {
      final old = File('${directory.path}/legacy-v9.sqlite');
      await database.exportVerifiedLocalSnapshot(old);
      final connection = sqlite3.open(old.path);
      try {
        _removeV11ObjectsForLegacyFixture(connection);
        connection.execute('DROP TABLE shop_held_sales');
        connection.execute('PRAGMA user_version = 9');
      } finally {
        connection.close();
      }
      ShopBackup.verifySnapshot(old, expectedSchemaVersion: 9);
      final upgraded = ShopDatabase(NativeDatabase(old));
      try {
        expect(await upgraded.readHeldSaleTickets(), isEmpty);
        expect((await upgraded.readActiveProducts()).single.onHand, 3);
        expect(await upgraded.countSales(), 1);
        expect(
          (await upgraded.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          ShopBackup.supportedSchemaVersion,
        );
      } finally {
        await upgraded.close();
      }
      ShopBackup.verifySnapshot(
        old,
        expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
      );
    },
  );

  test(
    'v8 catalog gains the documented alert default without stock writes',
    () async {
      final old = File('${directory.path}/legacy-v8.sqlite');
      await database.exportVerifiedLocalSnapshot(old);
      final connection = sqlite3.open(old.path);
      try {
        _removeV11ObjectsForLegacyFixture(connection);
        connection.execute(
          'ALTER TABLE shop_products DROP COLUMN reorder_level',
        );
        connection.execute('PRAGMA user_version = 8');
        connection.execute('DROP TABLE shop_held_sales');
      } finally {
        connection.close();
      }
      ShopBackup.verifySnapshot(old, expectedSchemaVersion: 8);
      final migrated = ShopDatabase(NativeDatabase(old));
      try {
        expect((await migrated.readActiveProducts()).single.reorderLevel, 5);
        expect(await migrated.countStockMovements(), 2);
        expect(await migrated.countOutboxOperations(), 2);
        expect(
          (await migrated.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          ShopBackup.supportedSchemaVersion,
        );
      } finally {
        await migrated.close();
      }
      ShopBackup.verifySnapshot(
        old,
        expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
      );
    },
  );

  test('v14 backup preserves custom and disabled low-stock alerts', () async {
    final source = ShopDatabase(NativeDatabase.memory());
    try {
      await source.addProduct(
        id: 'custom',
        name: 'Rice',
        priceMmk: 12000,
        openingStock: 8,
      );
      await source.addProduct(
        id: 'off',
        name: 'Water',
        priceMmk: 1000,
        openingStock: 2,
      );
      await source.setReorderLevel(
        productId: 'custom',
        expectedReorderLevel: 5,
        reorderLevel: 12,
      );
      await source.setReorderLevel(
        productId: 'off',
        expectedReorderLevel: 5,
        reorderLevel: null,
      );
      final export = File('${directory.path}/alerts.smbak');
      await ShopBackup.exportEncrypted(
        database: source,
        archive: export,
        password: _password,
        scratchRoot: directory,
      );
      final restored = File('${directory.path}/alerts-restored.sqlite');
      await ShopBackup.restoreIntoEmptyDatabase(
        archive: export,
        target: restored,
        password: _password,
      );
      ShopBackup.verifySnapshot(
        restored,
        expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
      );
      final reopened = ShopDatabase(NativeDatabase(restored));
      try {
        final products = {
          for (final item in await reopened.readActiveProducts()) item.id: item,
        };
        expect(products['custom']?.reorderLevel, 12);
        expect(products['off']?.reorderLevel, isNull);
        expect(products['custom']?.onHand, 8);
        expect(products['off']?.onHand, 2);
      } finally {
        await reopened.close();
      }
    } finally {
      await source.close();
    }
  });

  test('v14 snapshot rejects a same-name no-op audit trigger', () async {
    final corrupt = File('${directory.path}/noop-audit-trigger.sqlite');
    await database.exportVerifiedLocalSnapshot(corrupt);
    final connection = sqlite3.open(corrupt.path);
    try {
      connection.execute('DROP TRIGGER shop_sale_reversals_no_update');
      connection.execute('''
        CREATE TRIGGER shop_sale_reversals_no_update
        BEFORE UPDATE ON shop_sale_reversals BEGIN SELECT 1; END
      ''');
    } finally {
      connection.close();
    }
    expect(
      () => ShopBackup.verifySnapshot(
        corrupt,
        expectedSchemaVersion: ShopBackup.supportedSchemaVersion,
      ),
      throwsFormatException,
    );
  });

  test(
    'authenticated v14 restore rejects an extra executable trigger',
    () async {
      final corrupt = File('${directory.path}/extra-audit-trigger.sqlite');
      await database.exportVerifiedLocalSnapshot(corrupt);
      final connection = sqlite3.open(corrupt.path);
      try {
        connection.execute('''
        CREATE TRIGGER unexpected_product_insert
        AFTER INSERT ON shop_products BEGIN SELECT 1; END
      ''');
      } finally {
        connection.close();
      }
      await _expectAuthenticatedRestoreRejected(
        directory: directory,
        snapshot: corrupt,
        stem: 'extra-audit-trigger',
        schemaVersion: ShopBackup.supportedSchemaVersion,
      );
    },
  );

  test(
    'authenticated v14 restore preserves quoted CHECK literal case',
    () async {
      final corrupt = File('${directory.path}/changed-check-literal.sqlite');
      await database.exportVerifiedLocalSnapshot(corrupt);
      final connection = sqlite3.open(corrupt.path);
      try {
        connection.execute('PRAGMA writable_schema = ON');
        connection.execute(
          "UPDATE sqlite_master SET sql = replace(sql, ?, ?) "
          "WHERE type = 'table' AND name = 'shop_sale_reversals'",
          ["'wavepay'", "'WAVEPAY'"],
        );
        expect(
          connection
              .select(
                "SELECT sql FROM sqlite_master "
                "WHERE type = 'table' AND name = 'shop_sale_reversals'",
              )
              .single['sql'],
          contains("'WAVEPAY'"),
        );
        connection.execute('PRAGMA writable_schema = OFF');
      } finally {
        connection.close();
      }
      await _expectAuthenticatedRestoreRejected(
        directory: directory,
        snapshot: corrupt,
        stem: 'changed-check-literal',
        schemaVersion: ShopBackup.supportedSchemaVersion,
      );
    },
  );

  test(
    'authenticated v14 restore rejects changed audit column types',
    () async {
      final corrupt = File('${directory.path}/changed-audit-column.sqlite');
      await database.exportVerifiedLocalSnapshot(corrupt);
      final connection = sqlite3.open(corrupt.path);
      try {
        connection.execute('PRAGMA writable_schema = ON');
        connection.execute(
          "UPDATE sqlite_master SET sql = replace(sql, ?, ?) "
          "WHERE type = 'table' AND name = 'shop_cash_shifts'",
          ['cash_reversal_count INTEGER', 'cash_reversal_count TEXT'],
        );
        connection.execute('PRAGMA writable_schema = OFF');
      } finally {
        connection.close();
      }
      await _expectAuthenticatedRestoreRejected(
        directory: directory,
        snapshot: corrupt,
        stem: 'changed-audit-column',
        schemaVersion: ShopBackup.supportedSchemaVersion,
      );
    },
  );

  test('v14 snapshots reject missing or invalid alert settings', () async {
    final missing = File('${directory.path}/missing-reorder.sqlite');
    await database.exportVerifiedLocalSnapshot(missing);
    final missingConnection = sqlite3.open(missing.path);
    try {
      missingConnection.execute(
        'ALTER TABLE shop_products DROP COLUMN reorder_level',
      );
    } finally {
      missingConnection.close();
    }
    expect(() => ShopBackup.verifySnapshot(missing), throwsFormatException);

    final invalid = File('${directory.path}/invalid-reorder.sqlite');
    await database.exportVerifiedLocalSnapshot(invalid);
    final invalidConnection = sqlite3.open(invalid.path);
    try {
      invalidConnection.execute('PRAGMA ignore_check_constraints = ON');
      invalidConnection.execute('UPDATE shop_products SET reorder_level = -1');
      invalidConnection.execute('PRAGMA ignore_check_constraints = OFF');
    } finally {
      invalidConnection.close();
    }
    expect(() => ShopBackup.verifySnapshot(invalid), throwsFormatException);
  });

  test(
    'v22 snapshot rejects invalid or mismatched cash tender evidence',
    () async {
      final root = await Directory.systemTemp.createTemp('shop-v22-tender-');
      final sourceFile = File('${root.path}/source.sqlite');
      final base = File('${root.path}/base.sqlite');
      final source = ShopDatabase(NativeDatabase(sourceFile));
      try {
        await source.addProduct(
          id: 'tender-product',
          name: 'Tender product',
          priceMmk: 4000,
          openingStock: 3,
        );
        await source.recordCashSale(
          operationId: 'tender-sale',
          lines: const [
            ShopSaleLineInput(productId: 'tender-product', quantity: 1),
          ],
          cashTenderedMmk: 5000,
        );
        await source.exportVerifiedLocalSnapshot(base);
        ShopBackup.verifySnapshot(base);

        for (final mutation in [
          'below-total',
          'wallet-tender',
          'outbox-mismatch',
        ]) {
          final corrupt = await base.copy('${root.path}/$mutation.sqlite');
          final connection = sqlite3.open(corrupt.path);
          try {
            connection.execute('PRAGMA ignore_check_constraints = ON');
            connection.execute('DROP TRIGGER shop_sales_no_update');
            if (mutation == 'below-total') {
              connection.execute(
                'UPDATE shop_sales SET cash_tendered_mmk = total_mmk - 1',
              );
            } else if (mutation == 'wallet-tender') {
              connection.execute(
                "UPDATE shop_sales SET payment_method = 'kbzpay'",
              );
            } else {
              final row = connection
                  .select(
                    "SELECT payload_json FROM shop_sync_outbox WHERE operation_id = 'tender-sale'",
                  )
                  .single;
              final payload = jsonDecode(
                row['payload_json'] as String,
              ) as Map<String, dynamic>;
              payload['cashTenderedMmk'] = 6000;
              payload['cashChangeMmk'] = 2000;
              connection.execute(
                "UPDATE shop_sync_outbox SET payload_json = ? WHERE operation_id = 'tender-sale'",
                [jsonEncode(payload)],
              );
            }
            connection.execute(
              shopImmutableTriggerV11Sql(
                table: 'shop_sales',
                operation: 'update',
                message: 'Completed Shop sales are immutable',
              ),
            );
            connection.execute('PRAGMA ignore_check_constraints = OFF');
          } finally {
            connection.close();
          }
          expect(
            () => ShopBackup.verifySnapshot(corrupt),
            throwsFormatException,
            reason: mutation,
          );
        }
      } finally {
        await source.close();
        await root.delete(recursive: true);
      }
    },
  );

  test('v8 snapshot rejects a malformed image blob', () async {
    final corrupt = File('${directory.path}/malformed-photo.sqlite');
    await database.exportVerifiedLocalSnapshot(corrupt);
    final connection = sqlite3.open(corrupt.path);
    try {
      connection.execute('UPDATE shop_product_images SET image_png = ?', [
        Uint8List.fromList([1, 2, 3]),
      ]);
    } finally {
      connection.close();
    }
    expect(() => ShopBackup.verifySnapshot(corrupt), throwsFormatException);
  });

  test('v8 snapshot rejects a malformed unfinished sale', () async {
    final corrupt = File('${directory.path}/malformed-draft.sqlite');
    await database.exportVerifiedLocalSnapshot(corrupt);
    final connection = sqlite3.open(corrupt.path);
    try {
      connection.execute(
        'INSERT INTO shop_counter_drafts '
        '(slot, operation_id, basket_json, updated_at_millis) '
        'VALUES (1, ?, ?, 1)',
        ['bad-draft', '[{"productId":"rice","quantity":0}]'],
      );
    } finally {
      connection.close();
    }
    expect(() => ShopBackup.verifySnapshot(corrupt), throwsFormatException);
  });

  test('v14 snapshot rejects a malformed pending wallet basket', () async {
    final corrupt = File('${directory.path}/malformed-wallet.sqlite');
    await database.exportVerifiedLocalSnapshot(corrupt);
    final connection = sqlite3.open(corrupt.path);
    try {
      connection.execute(
        "UPDATE shop_wallet_checkout_intents SET basket_json = '[]' "
        "WHERE state = 'pending'",
      );
    } finally {
      connection.close();
    }
    expect(() => ShopBackup.verifySnapshot(corrupt), throwsFormatException);
  });

  test(
    'changed ciphertext and truncated archive never create a target',
    () async {
      final original = await archive.readAsBytes();
      final tampered = Uint8List.fromList(original);
      tampered[50] ^= 1;
      final tamperedArchive = File('${directory.path}/tampered.smbak');
      await tamperedArchive.writeAsBytes(tampered);
      final truncatedArchive = File('${directory.path}/truncated.smbak');
      await truncatedArchive.writeAsBytes(
        original.sublist(0, original.length - 7),
      );

      for (final candidate in [tamperedArchive, truncatedArchive]) {
        final target = File('${candidate.path}.sqlite');
        await expectLater(
          ShopBackup.restoreIntoEmptyDatabase(
            archive: candidate,
            target: target,
            password: _password,
          ),
          throwsFormatException,
        );
        expect(await target.exists(), isFalse);
      }
    },
  );

  test('an existing database cannot be overwritten', () async {
    final target = File('${directory.path}/active.sqlite');
    await target.writeAsString('active records');
    await expectLater(
      ShopBackup.restoreIntoEmptyDatabase(
        archive: archive,
        target: target,
        password: _password,
      ),
      throwsStateError,
    );
    expect(await target.readAsString(), 'active records');
  });

  test('existing SQLite sidecars are never removed', () async {
    final target = File('${directory.path}/sidecar.sqlite');
    final sidecar = File('${target.path}-wal');
    await sidecar.writeAsString('another database owns this');
    await expectLater(
      ShopBackup.restoreIntoEmptyDatabase(
        archive: archive,
        target: target,
        password: _password,
      ),
      throwsStateError,
    );
    expect(await target.exists(), isFalse);
    expect(await sidecar.readAsString(), 'another database owns this');
  });

  test(
    'an existing rollback journal blocks restore and is never removed',
    () async {
      final target = File('${directory.path}/rollback.sqlite');
      final journal = File('${target.path}-journal');
      await journal.writeAsString('another database owns this');
      await expectLater(
        ShopBackup.restoreIntoEmptyDatabase(
          archive: archive,
          target: target,
          password: _password,
        ),
        throwsStateError,
      );
      expect(await target.exists(), isFalse);
      expect(await journal.readAsString(), 'another database owns this');
    },
  );

  test('late database and WAL creator wins without being replaced', () async {
    final target = File('${directory.path}/late.sqlite');
    final wal = File('${target.path}-wal');
    final observed = <String>[];
    await expectLater(
      ShopBackup.restoreIntoEmptyDatabase(
        archive: archive,
        target: target,
        password: _password,
        onStage: observed.add,
        beforePublishForTest: () async {
          await target.writeAsString('another Shop instance');
          await wal.writeAsString('its WAL');
        },
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(observed.last, 'restore_publication_started');
    expect(await target.readAsString(), 'another Shop instance');
    expect(await wal.readAsString(), 'its WAL');
    expect(await ShopBackup.restoreMarkerFor(target).exists(), isTrue);
    await _expectNoScratch(directory);
  });

  for (final suffix in const ['-journal', '-wal', '-shm']) {
    for (final timing in const ['before', 'after']) {
      test(
        'late $suffix creator $timing publication leaves recovery marker',
        () async {
          final target = File(
            '${directory.path}/late-sidecar-$timing-'
            '${suffix.substring(1)}.sqlite',
          );
          final sidecar = File('${target.path}$suffix');
          final observed = <String>[];
          Future<void> createSidecar() async {
            await sidecar.writeAsString('other writer');
          }

          await expectLater(
            ShopBackup.restoreIntoEmptyDatabase(
              archive: archive,
              target: target,
              password: _password,
              onStage: observed.add,
              beforePublishForTest: timing == 'before' ? createSidecar : null,
              afterPublishForTest: timing == 'after' ? createSidecar : null,
            ),
            throwsStateError,
          );
          expect(observed.last, 'restore_file_published');
          expect(await sidecar.readAsString(), 'other writer');
          expect(await target.exists(), isTrue);
          expect(await ShopBackup.restoreMarkerFor(target).exists(), isTrue);
          await _expectNoScratch(directory);
        },
      );
    }
  }

  test('valid SQLite changed after publication stays blocked', () async {
    final target = File('${directory.path}/changed-after-link.sqlite');
    await expectLater(
      ShopBackup.restoreIntoEmptyDatabase(
        archive: archive,
        target: target,
        password: _password,
        afterPublishForTest: () async {
          final connection = sqlite3.open(target.path);
          try {
            connection.execute(
              'UPDATE shop_products SET price_mmk = price_mmk + 1 '
              'WHERE id = ?',
              ['rice'],
            );
          } finally {
            connection.close();
          }
        },
      ),
      throwsStateError,
    );
    expect(await target.exists(), isTrue);
    expect(await ShopBackup.restoreMarkerFor(target).exists(), isTrue);
    await _expectNoScratch(directory);
  });

  test('startup clears only an unpublished restore marker', () async {
    final target = File('${directory.path}/unpublished.sqlite');
    final marker = ShopBackup.restoreMarkerFor(target);
    final staging = await directory.createTemp('.supermega-shop-restore-');
    await File('${staging.path}/shop.sqlite').writeAsString('plaintext');
    await marker.writeAsString('preparing-v1\n');
    await ShopBackup.cleanupInterruptedStaging(
      directory,
      restoreTarget: target,
    );
    expect(await staging.exists(), isFalse);
    expect(await marker.exists(), isFalse);
    expect(await target.exists(), isFalse);
  });

  test(
    'startup keeps an uncertain committing marker even without DB',
    () async {
      final target = File('${directory.path}/uncertain.sqlite');
      final marker = ShopBackup.restoreMarkerFor(target);
      await marker.writeAsString('committing-v1\n');
      await ShopBackup.cleanupInterruptedStaging(
        directory,
        restoreTarget: target,
      );
      expect(await marker.exists(), isTrue);
      expect(
        await ShopBackup.inspectStore(target),
        ShopStorePresence.interrupted,
      );
    },
  );

  test('startup retains a published restore marker', () async {
    final target = File('${directory.path}/marked.sqlite');
    await ShopBackup.restoreIntoEmptyDatabase(
      archive: archive,
      target: target,
      password: _password,
    );
    final original = await target.readAsBytes();
    final marker = ShopBackup.restoreMarkerFor(target);
    await marker.writeAsString('interrupted after commit');
    await ShopBackup.cleanupInterruptedStaging(
      directory,
      restoreTarget: target,
    );
    expect(await marker.exists(), isTrue);
    expect(await target.readAsBytes(), original);
  });

  test(
    'new Shop reservation prevents a later restore from replacing it',
    () async {
      final target = File('${directory.path}/new-shop.sqlite');
      expect(await ShopBackup.inspectStore(target), ShopStorePresence.empty);
      await ShopBackup.reserveNewStore(target);
      expect(await ShopBackup.inspectStore(target), ShopStorePresence.existing);
      await expectLater(
        ShopBackup.restoreIntoEmptyDatabase(
          archive: archive,
          target: target,
          password: _password,
        ),
        throwsStateError,
      );
      expect(await target.length(), 0);
    },
  );

  test(
    'restore after empty inspection prevents a stale new-Shop choice',
    () async {
      final target = File('${directory.path}/restore-wins.sqlite');
      expect(await ShopBackup.inspectStore(target), ShopStorePresence.empty);
      await ShopBackup.restoreIntoEmptyDatabase(
        archive: archive,
        target: target,
        password: _password,
      );
      final bytes = await target.readAsBytes();
      await expectLater(ShopBackup.reserveNewStore(target), throwsStateError);
      expect(await target.readAsBytes(), bytes);
    },
  );

  test('startup cleanup leaves a fully published database intact', () async {
    final target = File('${directory.path}/published.sqlite');
    await ShopBackup.restoreIntoEmptyDatabase(
      archive: archive,
      target: target,
      password: _password,
    );
    final before = await target.readAsBytes();
    final interrupted = await directory.createTemp('.supermega-shop-restore-');
    await target.copy('${interrupted.path}/shop.sqlite');
    await ShopBackup.cleanupInterruptedStaging(directory);
    expect(await interrupted.exists(), isFalse);
    expect(await target.readAsBytes(), before);
    ShopBackup.verifySnapshot(target);
  });

  test('Drift opens the restored private database after install', () async {
    final documents = await Directory.systemTemp.createTemp('shop-drift-');
    ShopDatabase? reopened;
    try {
      await ShopBackup.restoreIntoEmptyDatabase(
        archive: archive,
        target: ShopDatabase.privateDatabaseFile(documents),
        password: _password,
      );
      reopened = ShopDatabase.inPrivateDocuments(documents);
      expect((await reopened.readActiveProducts()).single.onHand, 3);
      expect(await reopened.countSales(), 1);
    } finally {
      await reopened?.close();
      await documents.delete(recursive: true);
    }
  });

  testWidgets('fresh install restores before Shop opens', (tester) async {
    final documents = Directory.systemTemp.createTempSync('shop-first-run-');
    final closeRecorder = _DatabaseCloseRecorder();
    final databaseVerifier = _OpenedDatabaseVerifier();
    try {
      await tester.pumpWidget(
        ShopStartup(
          documents: documents,
          importScratchRoot: documents,
          initialMyanmar: false,
          allowTestFileAccessWithoutScope: true,
          pickBackup: () async => XFile(archive.path),
          buildShop: (_, _) =>
              const MaterialApp(home: Scaffold(body: Text('Opened Shop'))),
          closeDatabase: closeRecorder.call,
          verifyDatabaseFile: _verifyStartupDatabase,
          databaseFactory: _openStartupDatabase,
          verifyOpenedDatabase: databaseVerifier.call,
        ),
      );
      await _pumpUntil(tester, find.text('Start new Shop'));
      expect(find.text('Start new Shop'), findsOneWidget);
      expect(tester.widget<Text>(find.text('Start Shop')).style?.fontSize, 30);
      final startButton = find.widgetWithText(FilledButton, 'Start new Shop');
      expect(tester.getSize(startButton).height, greaterThanOrEqualTo(48));
      expect(ShopDatabase.privateDatabaseFile(documents).existsSync(), isFalse);
      await tester.tap(find.bySemanticsIdentifier('shop.setup.restore.choose'));
      await _pumpUntil(tester, find.text('Restore and open Shop'));
      expect(ShopDatabase.privateDatabaseFile(documents).existsSync(), isFalse);
      await tester.enterText(
        find.bySemanticsIdentifier('shop.setup.restore.password'),
        _password,
      );
      await tester.tap(
        find.bySemanticsIdentifier('shop.setup.restore.confirm'),
      );
      await _pumpUntil(
        tester,
        find.text('Opened Shop'),
        databaseVerifier: databaseVerifier,
      );
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Opened Shop'), findsOneWidget);
      final restoredFile = ShopDatabase.privateDatabaseFile(documents);
      expect(restoredFile.existsSync(), isTrue);
      ShopBackup.verifySnapshot(restoredFile);
      final restored = sqlite3.open(restoredFile.path, mode: OpenMode.readOnly);
      try {
        final products = restored.select(
          'SELECT on_hand FROM shop_products WHERE id = ?',
          ['rice'],
        );
        final sales = restored.select('SELECT COUNT(*) AS n FROM shop_sales');
        expect(products.single['on_hand'], 3);
        expect(sales.single['n'], 1);
      } finally {
        restored.close();
      }
    } finally {
      await _disposeOpenedStartup(
        tester,
        closeRecorder,
        closeExpected: databaseVerifier.wasServiced,
      );
      documents.deleteSync(recursive: true);
    }
  });

  testWidgets(
    'empty Myanmar startup exposes the restore path named by export',
    (tester) async {
      final documents = Directory.systemTemp.createTempSync(
        'shop-myanmar-restore-path-',
      );
      final closeRecorder = _DatabaseCloseRecorder();
      final databaseVerifier = _OpenedDatabaseVerifier();
      try {
        await tester.pumpWidget(
          ShopStartup(
            documents: documents,
            importScratchRoot: documents,
            initialMyanmar: true,
            allowTestFileAccessWithoutScope: true,
            buildShop: (_, _) =>
                const MaterialApp(home: Scaffold(body: Text('Opened Shop'))),
            closeDatabase: closeRecorder.call,
            databaseFactory: _openStartupDatabase,
            verifyOpenedDatabase: databaseVerifier.call,
          ),
        );
        await _pumpUntil(tester, find.text('Shop အသစ် စတင်ရန်'));
        expect(find.text('အရန်ကူးဖိုင် ပြန်ယူရန်'), findsOneWidget);
        expect(find.bySemanticsIdentifier('shop.setup.start-new'), findsOne);
        expect(
          find.bySemanticsIdentifier('shop.setup.restore.choose'),
          findsOne,
        );
        expect(find.text('ပြန်ယူပြီး Shop ဖွင့်ရန်'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeOpenedStartup(
          tester,
          closeRecorder,
          closeExpected: databaseVerifier.wasServiced,
        );
        documents.deleteSync(recursive: true);
      }
    },
  );

  testWidgets('Start new reserves the exact Drift database path', (
    tester,
  ) async {
    final documents = Directory.systemTemp.createTempSync('shop-new-');
    ShopDatabase? opened;
    final closeRecorder = _DatabaseCloseRecorder();
    final databaseVerifier = _OpenedDatabaseVerifier();
    final startupStages = <(String, Duration)>[];
    try {
      await tester.pumpWidget(
        ShopStartup(
          documents: documents,
          importScratchRoot: documents,
          initialMyanmar: false,
          buildShop: (database, _) {
            opened = database;
            return const MaterialApp(home: Scaffold(body: Text('Opened Shop')));
          },
          closeDatabase: closeRecorder.call,
          databaseFactory: _openStartupDatabase,
          verifyOpenedDatabase: databaseVerifier.call,
          startupStageObserver: (stage, elapsed) =>
              startupStages.add((stage, elapsed)),
        ),
      );
      await _pumpUntil(tester, find.text('Start new Shop'));
      expect(
        find.text(
          'Records stay on this device. Restore a backup before starting if you need earlier records.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.bySemanticsIdentifier('shop.setup.start-new'));
      await tester.pumpAndSettle();
      expect(find.text('Start a new Shop?'), findsOneWidget);
      expect(ShopDatabase.privateDatabaseFile(documents).existsSync(), isFalse);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(ShopDatabase.privateDatabaseFile(documents).existsSync(), isFalse);
      await tester.tap(find.bySemanticsIdentifier('shop.setup.start-new'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('shop.setup.start-new.confirm'),
      );
      await _pumpUntil(
        tester,
        find.text('Opened Shop'),
        databaseVerifier: databaseVerifier,
      );
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Opened Shop'), findsOneWidget);
      expect(ShopDatabase.privateDatabaseFile(documents).existsSync(), isTrue);
      expect(opened, isNotNull);
      expect(
        startupStages.map((entry) => entry.$1),
        orderedEquals(const [
          'start_confirmed',
          'database_reservation_started',
          'database_reserved',
          'database_preparation_started',
          'database_file_check_complete',
          'database_object_created',
          'database_ready',
          'managed_workspace_checked',
          'shop_widget_built',
          'shop_transition_scheduled',
        ]),
      );
      for (var index = 1; index < startupStages.length; index++) {
        expect(
          startupStages[index].$2,
          greaterThanOrEqualTo(startupStages[index - 1].$2),
        );
      }
    } finally {
      await _disposeOpenedStartup(
        tester,
        closeRecorder,
        closeExpected: databaseVerifier.wasServiced,
      );
      documents.deleteSync(recursive: true);
    }
  });

  testWidgets(
    'startup observer failure cannot block or close accepted database',
    (tester) async {
      final documents = Directory.systemTemp.createTempSync(
        'shop-startup-observer-failure-',
      );
      final closeRecorder = _DatabaseCloseRecorder();
      final databaseVerifier = _OpenedDatabaseVerifier();
      var observerCalls = 0;
      try {
        await tester.pumpWidget(
          ShopStartup(
            documents: documents,
            importScratchRoot: documents,
            initialMyanmar: false,
            buildShop: (_, _) =>
                const MaterialApp(home: Scaffold(body: Text('Opened Shop'))),
            closeDatabase: closeRecorder.call,
            databaseFactory: _openStartupDatabase,
            verifyOpenedDatabase: databaseVerifier.call,
            startupStageObserver: (_, _) {
              observerCalls++;
              throw StateError('synthetic observer failure');
            },
          ),
        );
        await _pumpUntil(tester, find.text('Start new Shop'));
        await tester.tap(find.bySemanticsIdentifier('shop.setup.start-new'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.bySemanticsIdentifier('shop.setup.start-new.confirm'),
        );
        await _pumpUntil(
          tester,
          find.text('Opened Shop'),
          databaseVerifier: databaseVerifier,
        );
        await tester.pump(const Duration(milliseconds: 1));

        expect(find.text('Opened Shop'), findsOneWidget);
        expect(observerCalls, greaterThan(0));
        expect(closeRecorder.started, isFalse);
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeOpenedStartup(
          tester,
          closeRecorder,
          closeExpected: databaseVerifier.wasServiced,
        );
        documents.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'Start new preserves a store file that appears during confirmation',
    (tester) async {
      final documents = Directory.systemTemp.createTempSync(
        'shop-new-restore-collision-',
      );
      final closeRecorder = _DatabaseCloseRecorder();
      final databaseVerifier = _OpenedDatabaseVerifier();
      var buildCalls = 0;
      try {
        await tester.pumpWidget(
          ShopStartup(
            documents: documents,
            importScratchRoot: documents,
            initialMyanmar: false,
            buildShop: (_, _) {
              buildCalls++;
              return const MaterialApp(
                home: Scaffold(body: Text('Opened Shop')),
              );
            },
            closeDatabase: closeRecorder.call,
            databaseFactory: _openStartupDatabase,
            verifyOpenedDatabase: databaseVerifier.call,
          ),
        );
        await _pumpUntil(tester, find.text('Start new Shop'));
        await tester.tap(find.text('Start new Shop'));
        await tester.pumpAndSettle();
        expect(find.text('Start a new Shop?'), findsOneWidget);

        final target = ShopDatabase.privateDatabaseFile(documents);
        target.writeAsBytesSync(<int>[83, 104, 111, 112, 32, 114, 101, 99]);
        final exactBytes = target.readAsBytesSync();

        await tester.tap(find.byKey(const ValueKey('shop-start-new-confirm')));
        await _pumpUntil(tester, find.textContaining('cannot safely open'));

        expect(buildCalls, 0);
        expect(find.text('Opened Shop'), findsNothing);
        expect(find.textContaining('cannot safely open'), findsOneWidget);
        expect(target.readAsBytesSync(), exactBytes);
      } finally {
        await _disposeOpenedStartup(
          tester,
          closeRecorder,
          closeExpected: databaseVerifier.wasServiced,
        );
        documents.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'builder failure closes the verified database and blocks access',
    (tester) async {
      final documents = Directory.systemTemp.createTempSync(
        'shop-builder-failure-',
      );
      final closeRecorder = _DatabaseCloseRecorder();
      final databaseVerifier = _OpenedDatabaseVerifier();
      var buildCalls = 0;
      try {
        await tester.pumpWidget(
          ShopStartup(
            documents: documents,
            importScratchRoot: documents,
            initialMyanmar: false,
            buildShop: (_, _) {
              buildCalls++;
              throw StateError('synthetic builder failure');
            },
            closeDatabase: closeRecorder.call,
            databaseFactory: _openStartupDatabase,
            verifyOpenedDatabase: databaseVerifier.call,
          ),
        );
        await _pumpUntil(tester, find.text('Start new Shop'));
        await tester.tap(find.text('Start new Shop'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('shop-start-new-confirm')));
        await _pumpUntil(
          tester,
          find.textContaining('cannot safely open'),
          databaseVerifier: databaseVerifier,
        );
        await closeRecorder.service(tester);
        await tester.pumpAndSettle();

        expect(buildCalls, 1);
        expect(find.text('Start new Shop'), findsNothing);
        expect(find.text('Restore backup'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeOpenedStartup(
          tester,
          closeRecorder,
          closeExpected: databaseVerifier.wasServiced,
        );
        documents.deleteSync(recursive: true);
      }
    },
  );

  testWidgets('wrong password keeps restore choice and local data empty', (
    tester,
  ) async {
    final documents = Directory.systemTemp.createTempSync('shop-wrong-pass-');
    final closeRecorder = _DatabaseCloseRecorder();
    final databaseVerifier = _OpenedDatabaseVerifier();
    try {
      await tester.pumpWidget(
        ShopStartup(
          documents: documents,
          importScratchRoot: documents,
          initialMyanmar: false,
          allowTestFileAccessWithoutScope: true,
          pickBackup: () async => XFile(archive.path),
          buildShop: (_, _) =>
              const MaterialApp(home: Scaffold(body: Text('Opened Shop'))),
          closeDatabase: closeRecorder.call,
          verifyDatabaseFile: _verifyStartupDatabase,
          databaseFactory: _openStartupDatabase,
          verifyOpenedDatabase: databaseVerifier.call,
        ),
      );
      await _pumpUntil(tester, find.text('Start new Shop'));
      await tester.tap(find.text('Restore backup'));
      await _pumpUntil(tester, find.text('Restore and open Shop'));
      await tester.enterText(find.byType(TextField), 'a wrong long password');
      await tester.tap(find.text('Restore and open Shop'));
      await _pumpUntil(tester, find.textContaining('Could not restore'));
      expect(find.textContaining('Could not restore'), findsOneWidget);
      expect(find.text('Restore and open Shop'), findsOneWidget);
      expect(ShopDatabase.privateDatabaseFile(documents).existsSync(), isFalse);
      await tester.enterText(find.byType(TextField), _password);
      await tester.tap(find.text('Restore and open Shop'));
      await _pumpUntil(
        tester,
        find.text('Opened Shop'),
        databaseVerifier: databaseVerifier,
      );
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Opened Shop'), findsOneWidget);
    } finally {
      await _disposeOpenedStartup(
        tester,
        closeRecorder,
        closeExpected: databaseVerifier.wasServiced,
      );
      documents.deleteSync(recursive: true);
    }
  });

  testWidgets('cancelled restore cannot create a Shop database', (
    tester,
  ) async {
    final documents = Directory.systemTemp.createTempSync('shop-cancel-');
    try {
      await tester.pumpWidget(
        ShopStartup(
          documents: documents,
          importScratchRoot: documents,
          initialMyanmar: true,
          allowTestFileAccessWithoutScope: true,
          pickBackup: () async => null,
          buildShop: (_, _) => const SizedBox.shrink(),
        ),
      );
      await _pumpUntil(tester, find.text('Shop အသစ် စတင်ရန်'));
      await tester.tap(find.text('အရန်ကူးဖိုင် ပြန်ယူရန်'));
      await tester.pump();
      expect(find.text('Shop အသစ် စတင်ရန်'), findsOneWidget);
      expect(ShopDatabase.privateDatabaseFile(documents).existsSync(), isFalse);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      documents.deleteSync(recursive: true);
    }
  });

  testWidgets('existing Shop opens without offering restore', (tester) async {
    final documents = Directory.systemTemp.createTempSync('shop-existing-');
    ShopDatabase? opened;
    final closeRecorder = _DatabaseCloseRecorder();
    final databaseVerifier = _OpenedDatabaseVerifier();
    try {
      await tester.runAsync(
        () => ShopBackup.restoreIntoEmptyDatabase(
          archive: archive,
          target: ShopDatabase.privateDatabaseFile(documents),
          password: _password,
        ),
      );
      await tester.pumpWidget(
        ShopStartup(
          documents: documents,
          importScratchRoot: documents,
          initialMyanmar: false,
          buildShop: (database, _) {
            opened = database;
            return const MaterialApp(home: Scaffold(body: Text('Opened Shop')));
          },
          closeDatabase: closeRecorder.call,
          databaseFactory: _openStartupDatabase,
          verifyOpenedDatabase: databaseVerifier.call,
        ),
      );
      await _pumpUntil(
        tester,
        find.text('Opened Shop'),
        databaseVerifier: databaseVerifier,
      );
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Opened Shop'), findsOneWidget);
      expect(find.text('Restore backup'), findsNothing);
      expect(opened, isNotNull);
      ShopBackup.verifySnapshot(ShopDatabase.privateDatabaseFile(documents));
    } finally {
      await _disposeOpenedStartup(
        tester,
        closeRecorder,
        closeExpected: databaseVerifier.wasServiced,
      );
      documents.deleteSync(recursive: true);
    }
  });

  testWidgets(
    'managed existing Shop stays blocked before the application is built',
    (tester) async {
      final documents = Directory.systemTemp.createTempSync(
        'shop-managed-existing-',
      );
      final closeRecorder = _DatabaseCloseRecorder();
      final databaseVerifier = _OpenedDatabaseVerifier();
      var buildCalls = 0;
      try {
        await tester.runAsync(() async {
          final target = ShopDatabase.privateDatabaseFile(documents);
          await ShopBackup.restoreIntoEmptyDatabase(
            archive: archive,
            target: target,
            password: _password,
          );
          final managed = ShopDatabase.inPrivateDocuments(documents);
          try {
            await managed.attachAuthenticatedManagedWorkspace(
              const ShopAuthenticatedWorkspaceSelection(
                workspaceId: 'workspace-managed-startup',
                actorId: 'owner-managed-startup',
              ),
            );
          } finally {
            await managed.close();
          }
        });

        await tester.pumpWidget(
          ShopStartup(
            documents: documents,
            importScratchRoot: documents,
            initialMyanmar: false,
            buildShop: (_, _) {
              buildCalls++;
              return const MaterialApp(
                home: Scaffold(body: Text('Opened managed Shop')),
              );
            },
            closeDatabase: closeRecorder.call,
            verifyDatabaseFile: _verifyStartupDatabase,
            databaseFactory: _openStartupDatabase,
            verifyOpenedDatabase: databaseVerifier.call,
          ),
        );
        await _pumpUntil(
          tester,
          find.textContaining('cannot safely open'),
          databaseVerifier: databaseVerifier,
        );
        await closeRecorder.service(tester);
        await tester.pumpAndSettle();

        expect(buildCalls, 0);
        expect(find.text('Opened managed Shop'), findsNothing);
        expect(find.textContaining('cannot safely open'), findsOneWidget);

        final preserved = sqlite3.open(
          ShopDatabase.privateDatabaseFile(documents).path,
          mode: OpenMode.readOnly,
        );
        try {
          final binding = preserved
              .select(
                'SELECT workspace_id, attached_actor_id '
                'FROM shop_managed_workspace_binding WHERE singleton = 1',
              )
              .single;
          expect(binding['workspace_id'], 'workspace-managed-startup');
          expect(binding['attached_actor_id'], 'owner-managed-startup');
        } finally {
          preserved.close();
        }
      } finally {
        await _disposeOpenedStartup(
          tester,
          closeRecorder,
          closeExpected: databaseVerifier.wasServiced,
        );
        documents.deleteSync(recursive: true);
      }
    },
  );

  test(
    'existing v5 store passes runtime preflight and migrates before opening',
    () async {
      final documents = Directory.systemTemp.createTempSync(
        'shop-existing-v5-',
      );
      try {
        final target = ShopDatabase.privateDatabaseFile(documents);
        final fixture = ShopDatabase(NativeDatabase(target));
        await fixture.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 4,
        );
        await fixture.recordCashSale(
          operationId: 'v5-sale',
          lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
        );
        await fixture.close();

        final raw = sqlite3.open(target.path);
        try {
          _downgradeCurrentStoreToV5(raw);
        } finally {
          raw.close();
        }
        expect(() => ShopBackup.verifySnapshot(target), throwsFormatException);
        ShopBackup.verifyRuntimeStore(target);

        final malformed = File('${documents.path}/malformed-v5.sqlite');
        await target.copy(malformed.path);
        final malformedConnection = sqlite3.open(malformed.path);
        try {
          malformedConnection.execute(
            'ALTER TABLE shop_products '
            'RENAME COLUMN price_mmk TO legacy_price_mmk',
          );
        } finally {
          malformedConnection.close();
        }
        final malformedBytes = await malformed.readAsBytes();
        expect(
          () => ShopBackup.verifyRuntimeStore(malformed),
          throwsFormatException,
        );
        expect(await malformed.readAsBytes(), malformedBytes);

        final opened = ShopDatabase(NativeDatabase(target));
        try {
          await opened.verifyReadyForUse();
          expect(await opened.countSales(), 1);
          expect((await opened.readActiveProducts()).single.onHand, 3);
        } finally {
          await opened.close();
        }
        final migrated = sqlite3.open(target.path, mode: OpenMode.readOnly);
        try {
          expect(migrated.userVersion, ShopBackup.supportedSchemaVersion);
        } finally {
          migrated.close();
        }
      } finally {
        documents.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'startup recovers a validated hot rollback journal before verification',
    (tester) async {
      final documents = Directory.systemTemp.createTempSync(
        'shop-existing-hot-journal-',
      );
      final closeRecorder = _DatabaseCloseRecorder();
      final databaseVerifier = _OpenedDatabaseVerifier();
      try {
        final target = ShopDatabase.privateDatabaseFile(documents);
        final fixture = ShopDatabase(NativeDatabase(target));
        await fixture.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 4,
        );
        await fixture.close();
        final bulk = sqlite3.open(target.path);
        try {
          bulk.execute('BEGIN IMMEDIATE');
          final insert = bulk.prepare(
            'INSERT INTO shop_products '
            '(id, name, category, description, sku, barcode, price_mmk, '
            'on_hand, updated_at_millis, archived, reorder_level) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          );
          try {
            final padding = List.filled(2000, 'x').join();
            for (var index = 0; index < 100; index++) {
              insert.execute([
                'bulk-$index',
                'Bulk $index',
                '',
                padding,
                '',
                '',
                1,
                1,
                index + 1,
                0,
                null,
              ]);
            }
          } finally {
            insert.close();
          }
          bulk.execute('COMMIT');
        } finally {
          bulk.close();
        }
        await tester.runAsync(() => _leaveHotRollbackJournal(target));
        final journal = File('${target.path}-journal');
        expect(journal.existsSync(), isTrue);
        expect(journal.lengthSync(), greaterThan(512));
        expect(
          await tester.runAsync(() => ShopBackup.prepareRuntimeStore(target)),
          ShopStorePresence.existing,
        );
        expect(journal.existsSync(), isFalse);
        await tester.runAsync(() => _leaveHotRollbackJournal(target));
        expect(journal.existsSync(), isTrue);

        await tester.pumpWidget(
          ShopStartup(
            documents: documents,
            importScratchRoot: documents,
            initialMyanmar: false,
            buildShop: (_, _) {
              return const MaterialApp(
                home: Scaffold(body: Text('Opened recovered Shop')),
              );
            },
            closeDatabase: closeRecorder.call,
            verifyDatabaseFile: (file) async =>
                ShopBackup.verifyRuntimeStore(file),
            databaseFactory: _openStartupDatabase,
            verifyOpenedDatabase: databaseVerifier.call,
          ),
        );
        await _pumpUntil(
          tester,
          find.text('Opened recovered Shop'),
          databaseVerifier: databaseVerifier,
        );
        expect(journal.existsSync(), isFalse);
        final recovered = sqlite3.open(target.path, mode: OpenMode.readOnly);
        try {
          expect(
            recovered.select('SELECT on_hand FROM shop_products WHERE id = ?', [
              'tea',
            ]).single['on_hand'],
            4,
          );
        } finally {
          recovered.close();
        }
      } finally {
        await _disposeOpenedStartup(
          tester,
          closeRecorder,
          closeExpected: databaseVerifier.wasServiced,
        );
        documents.deleteSync(recursive: true);
      }
    },
  );

  test(
    'runtime preparation accepts an abrupt-exit cold rollback journal',
    () async {
      final documents = await Directory.systemTemp.createTemp(
        'shop-existing-cold-journal-',
      );
      try {
        final target = ShopDatabase.privateDatabaseFile(documents);
        final fixture = ShopDatabase(NativeDatabase(target));
        await fixture.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 4,
        );
        await fixture.close();
        final committedBytes = await target.readAsBytes();

        // Invoke the fixture directly with the package configuration that the
        // Flutter test runner has already prepared. `dart run` executes native
        // asset hooks in the package-wide `.dart_tool/hooks_runner` directory;
        // parallel Flutter workers use that same mutable directory and can
        // make this child fail before it reaches the intentional exit(19).
        final childEnvironment = <String, String>{};
        var dartSdkDirectory = File(Platform.resolvedExecutable).parent;
        File? dartExecutable;
        while (dartSdkDirectory.parent.path != dartSdkDirectory.path) {
          final candidate = File(
            '${dartSdkDirectory.path}${Platform.pathSeparator}dart-sdk'
            '${Platform.pathSeparator}bin${Platform.pathSeparator}'
            '${Platform.isWindows ? 'dart.exe' : 'dart'}',
          );
          if (await candidate.exists()) {
            dartExecutable = candidate;
            break;
          }
          dartSdkDirectory = dartSdkDirectory.parent;
        }
        expect(
          dartExecutable,
          isNotNull,
          reason: 'Flutter test did not expose its pinned Dart SDK executable.',
        );
        final fixtureArguments = <String>[
          '--packages=${File('.dart_tool/package_config.json').absolute.path}',
          File('test/fixtures/leave_cold_rollback_journal.dart').absolute.path,
          target.path,
        ];
        if (Platform.isLinux) {
          final sqliteAsset = File('build/native_assets/linux/libsqlite3.so')
              .absolute;
          expect(
            await sqliteAsset.exists(),
            isTrue,
            reason: 'Flutter did not prepare the SQLite native test asset.',
          );
          final inheritedPreload = Platform.environment['LD_PRELOAD'];
          childEnvironment['LD_PRELOAD'] = [
            sqliteAsset.path,
            if (inheritedPreload != null && inheritedPreload.isNotEmpty)
              inheritedPreload,
          ].join(':');
        }
        if (Platform.isWindows) {
          final sqliteAsset = File('build/native_assets/windows/sqlite3.dll')
              .absolute;
          expect(
            await FileSystemEntity.type(sqliteAsset.path, followLinks: false),
            FileSystemEntityType.file,
            reason:
                'Flutter did not prepare the exact Windows SQLite native test '
                'asset as a regular file.',
          );
          expect(
            sqliteAsset.uri.pathSegments.last.toLowerCase(),
            'sqlite3.dll',
            reason: 'The Windows cold-journal fixture must use sqlite3.dll.',
          );
          fixtureArguments.add(sqliteAsset.path);
        }
        final abruptExit = await Process.run(
          dartExecutable!.path,
          fixtureArguments,
          workingDirectory: documents.path,
          environment: childEnvironment,
        );
        expect(
          abruptExit.exitCode,
          19,
          reason:
              'Cold-journal fixture failed before its intentional exit.\n'
              'stdout: ${abruptExit.stdout}\n'
              'stderr: ${abruptExit.stderr}',
        );
        final journal = File('${target.path}-journal');
        expect(await journal.exists(), isTrue);
        final journalBytes = await journal.readAsBytes();
        expect(journalBytes.length, greaterThan(512));
        expect(journalBytes.take(8), everyElement(0));
        expect(await target.readAsBytes(), committedBytes);

        expect(
          await ShopBackup.prepareRuntimeStore(target),
          ShopStorePresence.existing,
        );
        expect(await journal.exists(), isTrue);
        ShopBackup.verifyRuntimeStore(target);
        final reopened = sqlite3.open(target.path, mode: OpenMode.readOnly);
        try {
          expect(
            reopened.select('SELECT on_hand FROM shop_products WHERE id = ?', [
              'tea',
            ]).single['on_hand'],
            4,
          );
          expect(
            reopened.select('PRAGMA integrity_check').single.values.single,
            'ok',
          );
        } finally {
          reopened.close();
        }

        final forgedJournal = Uint8List.fromList(journalBytes);
        final forgedData = ByteData.sublistView(forgedJournal);
        final nonce = forgedData.getUint32(12, Endian.big);
        final sectorSize = forgedData.getUint32(20, Endian.big);
        final pageSize = forgedData.getUint32(24, Endian.big);
        final pageOffset = sectorSize + 4;
        forgedJournal[pageOffset + pageSize - 200] ^= 1;
        var forgedChecksum = nonce;
        for (var index = pageSize - 200; index > 0; index -= 200) {
          forgedChecksum =
              (forgedChecksum + forgedJournal[pageOffset + index]) & 0xffffffff;
        }
        forgedData.setUint32(pageOffset + pageSize, forgedChecksum, Endian.big);
        await journal.writeAsBytes(forgedJournal, flush: true);
        final committedAfterVerification = await target.readAsBytes();
        expect(
          await ShopBackup.prepareRuntimeStore(target),
          ShopStorePresence.unsafe,
        );
        expect(await target.readAsBytes(), committedAfterVerification);
        expect(await journal.readAsBytes(), forgedJournal);

        final corruptJournal = Uint8List.fromList(journalBytes);
        corruptJournal[corruptJournal.length - 1] ^= 1;
        await journal.writeAsBytes(corruptJournal, flush: true);
        expect(
          await ShopBackup.prepareRuntimeStore(target),
          ShopStorePresence.unsafe,
        );
        expect(await target.readAsBytes(), committedAfterVerification);
        expect(await journal.readAsBytes(), corruptJournal);
      } finally {
        await documents.delete(recursive: true);
      }
    },
  );

  test(
    'runtime preparation preserves unknown journal and WAL states',
    () async {
      final documents = await Directory.systemTemp.createTemp(
        'shop-unsafe-runtime-sidecars-',
      );
      try {
        final target = ShopDatabase.privateDatabaseFile(documents);
        final fixture = ShopDatabase(NativeDatabase(target));
        await fixture.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 4,
        );
        await fixture.close();

        final journal = File('${target.path}-journal');
        await journal.writeAsString('not a SQLite rollback journal');
        final targetBytes = await target.readAsBytes();
        final journalBytes = await journal.readAsBytes();
        expect(
          await ShopBackup.prepareRuntimeStore(target),
          ShopStorePresence.unsafe,
        );
        expect(await target.readAsBytes(), targetBytes);
        expect(await journal.readAsBytes(), journalBytes);

        await journal.delete();
        final wal = File('${target.path}-wal');
        await wal.writeAsString('unresolved WAL');
        expect(
          await ShopBackup.prepareRuntimeStore(target),
          ShopStorePresence.unsafe,
        );
        expect(await target.readAsBytes(), targetBytes);
        expect(await wal.readAsString(), 'unresolved WAL');

        await wal.delete();
        final shm = File('${target.path}-shm');
        await shm.writeAsString('unresolved shared memory');
        expect(
          await ShopBackup.prepareRuntimeStore(target),
          ShopStorePresence.unsafe,
        );
        expect(await target.readAsBytes(), targetBytes);
        expect(await shm.readAsString(), 'unresolved shared memory');

        await shm.delete();
        if (!Platform.isWindows) {
          final linkedJournal = File('${documents.path}/linked-journal');
          await linkedJournal.writeAsString('preserve linked journal');
          final journalLink = Link('${target.path}-journal');
          await journalLink.create(linkedJournal.path);
          expect(
            await ShopBackup.prepareRuntimeStore(target),
            ShopStorePresence.unsafe,
          );
          expect(await linkedJournal.readAsString(), 'preserve linked journal');
          expect(
            await FileSystemEntity.type(journalLink.path, followLinks: false),
            FileSystemEntityType.link,
          );
        }
      } finally {
        await documents.delete(recursive: true);
      }
    },
  );

  testWidgets(
    'semantically invalid existing Shop never reaches the application',
    (tester) async {
      final documents = Directory.systemTemp.createTempSync(
        'shop-invalid-existing-',
      );
      var buildCalls = 0;
      try {
        final target = ShopDatabase.privateDatabaseFile(documents);
        await tester.runAsync(
          () => ShopBackup.restoreIntoEmptyDatabase(
            archive: archive,
            target: target,
            password: _password,
          ),
        );
        final connection = sqlite3.open(target.path);
        late int originalVersion;
        try {
          originalVersion = connection.userVersion;
          connection.execute('PRAGMA ignore_check_constraints = ON');
          connection.execute('UPDATE shop_products SET reorder_level = -1');
          connection.execute('PRAGMA ignore_check_constraints = OFF');
        } finally {
          connection.close();
        }

        await tester.pumpWidget(
          ShopStartup(
            documents: documents,
            importScratchRoot: documents,
            initialMyanmar: false,
            buildShop: (_, _) {
              buildCalls++;
              return const MaterialApp(
                home: Scaffold(body: Text('Opened unsafe Shop')),
              );
            },
          ),
        );
        await _pumpUntil(tester, find.textContaining('cannot safely open'));

        expect(buildCalls, 0);
        expect(find.text('Opened unsafe Shop'), findsNothing);
        expect(find.text('Start new Shop'), findsNothing);
        expect(find.text('Restore backup'), findsNothing);
        expect(target.existsSync(), isTrue);
        final preserved = sqlite3.open(target.path, mode: OpenMode.readOnly);
        try {
          expect(preserved.userVersion, originalVersion);
          expect(
            preserved.select(
              'SELECT reorder_level FROM shop_products WHERE id = ?',
              ['rice'],
            ).single['reorder_level'],
            -1,
          );
        } finally {
          preserved.close();
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        documents.deleteSync(recursive: true);
      }
    },
  );

  testWidgets('orphaned WAL blocks first-run actions without deletion', (
    tester,
  ) async {
    final documents = Directory.systemTemp.createTempSync('shop-orphan-wal-');
    try {
      final target = ShopDatabase.privateDatabaseFile(documents);
      final sidecar = File('${target.path}-wal');
      sidecar.writeAsStringSync('preserve this file');
      await tester.pumpWidget(
        ShopStartup(
          documents: documents,
          importScratchRoot: documents,
          initialMyanmar: false,
          buildShop: (_, _) => const SizedBox.shrink(),
        ),
      );
      await _pumpUntil(tester, find.textContaining('cannot safely open'));
      expect(find.textContaining('cannot safely open'), findsOneWidget);
      expect(find.text('Start new Shop'), findsNothing);
      expect(find.text('Restore backup'), findsNothing);
      expect(sidecar.readAsStringSync(), 'preserve this file');
      expect(target.existsSync(), isFalse);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      documents.deleteSync(recursive: true);
    }
  });

  testWidgets(
    'orphaned rollback journal blocks first-run actions without deletion',
    (tester) async {
      final documents = Directory.systemTemp.createTempSync(
        'shop-orphan-journal-',
      );
      try {
        final target = ShopDatabase.privateDatabaseFile(documents);
        final sidecar = File('${target.path}-journal');
        sidecar.writeAsStringSync('preserve this file');
        await tester.pumpWidget(
          ShopStartup(
            documents: documents,
            importScratchRoot: documents,
            initialMyanmar: false,
            buildShop: (_, _) => const SizedBox.shrink(),
          ),
        );
        await _pumpUntil(tester, find.textContaining('cannot safely open'));
        expect(find.textContaining('cannot safely open'), findsOneWidget);
        expect(find.text('Start new Shop'), findsNothing);
        expect(find.text('Restore backup'), findsNothing);
        expect(sidecar.readAsStringSync(), 'preserve this file');
        expect(target.existsSync(), isFalse);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        documents.deleteSync(recursive: true);
      }
    },
  );

  testWidgets('published recovery marker blocks opening an existing Shop', (
    tester,
  ) async {
    final documents = Directory.systemTemp.createTempSync('shop-marked-');
    var opened = false;
    try {
      final target = ShopDatabase.privateDatabaseFile(documents);
      await tester.runAsync(
        () => ShopBackup.restoreIntoEmptyDatabase(
          archive: archive,
          target: target,
          password: _password,
        ),
      );
      ShopBackup.restoreMarkerFor(target).writeAsStringSync('interrupted');
      await tester.pumpWidget(
        ShopStartup(
          documents: documents,
          importScratchRoot: documents,
          initialMyanmar: false,
          buildShop: (_, _) {
            opened = true;
            return const SizedBox.shrink();
          },
        ),
      );
      await _pumpUntil(tester, find.textContaining('restore was interrupted'));
      expect(opened, isFalse);
      expect(find.textContaining('restore was interrupted'), findsOneWidget);
      expect(find.text('Start new Shop'), findsNothing);
      expect(find.text('Restore backup'), findsNothing);
      expect(target.existsSync(), isTrue);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      documents.deleteSync(recursive: true);
    }
  });

  test('concurrent cleanup fails fast and releases its lock', () async {
    final lock = File('${directory.path}/.supermega-shop-backup.lock');
    expect(await lock.exists(), isTrue);
    final first = ShopBackup.cleanupInterruptedStaging(directory);
    await expectLater(
      ShopBackup.cleanupInterruptedStaging(directory),
      throwsStateError,
    );
    await first;
    await ShopBackup.cleanupInterruptedStaging(directory);
    expect(await lock.exists(), isTrue);
  });

  test('stale legacy restore lock does not block a new restore', () async {
    final target = File('${directory.path}/busy.sqlite');
    final oldLock = File('${target.path}.restore.lock');
    await oldLock.writeAsString('interrupted old restore');
    await ShopBackup.restoreIntoEmptyDatabase(
      archive: archive,
      target: target,
      password: _password,
    );
    ShopBackup.verifySnapshot(target);
    expect(await oldLock.readAsString(), 'interrupted old restore');
    await _expectNoScratch(directory);
  });

  test('startup cleanup removes only recognized plaintext staging', () async {
    final staleExport = await directory.createTemp('supermega-shop-backup-');
    final staleRestore = await directory.createTemp('.supermega-shop-restore-');
    final unrelated = await directory.createTemp('merchant-data-');
    final exportPlaintext = File('${staleExport.path}/shop.sqlite');
    final restorePlaintext = File('${staleRestore.path}/shop.sqlite');
    final unrelatedFile = File('${unrelated.path}/keep.txt');
    await exportPlaintext.writeAsString('private export');
    await restorePlaintext.writeAsString('private restore');
    await unrelatedFile.writeAsString('keep');

    await ShopBackup.cleanupInterruptedStaging(directory);

    expect(await staleExport.exists(), isFalse);
    expect(await staleRestore.exists(), isFalse);
    expect(await unrelatedFile.readAsString(), 'keep');
    expect(await archive.exists(), isTrue);
    await _expectNoScratch(directory);
  });

  test('cleanup refuses a staging symlink and preserves its target', () async {
    final outside = await directory.createTemp('merchant-data-');
    final keep = File('${outside.path}/keep.txt');
    await keep.writeAsString('never delete');
    final stagingLink = Link('${directory.path}/supermega-shop-backup-link');
    try {
      await stagingLink.create(outside.path);
    } on FileSystemException {
      // Creating symlinks requires a privilege on some Windows test runners.
      return;
    }
    try {
      await expectLater(
        ShopBackup.cleanupInterruptedStaging(directory),
        throwsStateError,
      );
      expect(await keep.readAsString(), 'never delete');
    } finally {
      await stagingLink.delete();
    }
    await ShopBackup.cleanupInterruptedStaging(directory);
  });

  test(
    'authenticated older schema and corrupt SQLite both fail closed',
    () async {
      final old = File('${directory.path}/old.sqlite');
      final oldDatabase = sqlite3.open(old.path);
      try {
        oldDatabase.execute('CREATE TABLE old_shop (id INTEGER PRIMARY KEY)');
        oldDatabase.execute('PRAGMA user_version = 1');
      } finally {
        oldDatabase.close();
      }
      final oldArchive = File('${directory.path}/old.smbak');
      await _writeAuthenticatedArchive(oldArchive, await old.readAsBytes());
      final oldTarget = File('${directory.path}/old-restored.sqlite');
      await expectLater(
        ShopBackup.restoreIntoEmptyDatabase(
          archive: oldArchive,
          target: oldTarget,
          password: _password,
        ),
        throwsFormatException,
      );
      expect(await oldTarget.exists(), isFalse);
      await _expectNoScratch(directory);

      final corrupt = Uint8List(512);
      corrupt.setRange(0, 16, ascii.encode('SQLite format 3\u0000'));
      final corruptArchive = File('${directory.path}/corrupt.smbak');
      await _writeAuthenticatedArchive(corruptArchive, corrupt);
      final corruptTarget = File('${directory.path}/corrupt-restored.sqlite');
      await expectLater(
        ShopBackup.restoreIntoEmptyDatabase(
          archive: corruptArchive,
          target: corruptTarget,
          password: _password,
        ),
        throwsA(isA<Exception>()),
      );
      expect(await corruptTarget.exists(), isFalse);
      await _expectNoScratch(directory);
    },
  );

  test(
    'authenticated incomplete Shop schema fails before publication',
    () async {
      final incomplete = File('${directory.path}/incomplete-schema.sqlite');
      await database.exportVerifiedLocalSnapshot(incomplete);
      final connection = sqlite3.open(incomplete.path);
      try {
        connection.execute(
          'ALTER TABLE shop_wallet_checkout_intents '
          'RENAME COLUMN request_fingerprint TO legacy_fingerprint',
        );
      } finally {
        connection.close();
      }
      final incompleteArchive = File(
        '${directory.path}/incomplete-schema.smbak',
      );
      await _writeAuthenticatedArchive(
        incompleteArchive,
        await incomplete.readAsBytes(),
      );
      final target = File(
        '${directory.path}/incomplete-schema-restored.sqlite',
      );
      await expectLater(
        ShopBackup.restoreIntoEmptyDatabase(
          archive: incompleteArchive,
          target: target,
          password: _password,
        ),
        throwsFormatException,
      );
      expect(await target.exists(), isFalse);
      await _expectNoScratch(directory);
    },
  );
}

Future<void> _expectNoScratch(Directory parent) async {
  final entries = await parent.list(followLinks: false).toList();
  expect(
    entries.where((entry) {
      final name = entry.path.split(Platform.pathSeparator).last;
      return name.startsWith('.supermega-shop-restore-') ||
          name.startsWith('supermega-shop-backup-');
    }),
    isEmpty,
  );
}

Future<void> _leaveHotRollbackJournal(File target) async {
  final journal = File('${target.path}-journal');
  final database = sqlite3.open(target.path, mode: OpenMode.readWrite);
  late Uint8List journalBytes;
  try {
    database.execute('PRAGMA journal_mode = DELETE');
    database.execute('PRAGMA synchronous = FULL');
    database.execute('BEGIN IMMEDIATE');
    database.execute(
      "UPDATE shop_products SET description = description || 'changed'",
    );
    database.execute("UPDATE shop_products SET on_hand = 0 WHERE id = 'tea'");
    journalBytes = await journal.readAsBytes();
    database.execute('ROLLBACK');
  } finally {
    database.close();
  }

  // SQLite wrote complete rollback records for a real transaction. It only
  // finalizes the header as commit begins, so finalize the captured bytes to
  // model the exact cross-platform crash point after header sync and before
  // journal deletion. The database itself remains at its pre-transaction state.
  const hotHeader = <int>[0xd9, 0xd5, 0x05, 0xf9, 0x20, 0xa1, 0x63, 0xd7];
  if (journalBytes.length < 512) {
    throw StateError('Interrupted SQLite journal is incomplete.');
  }
  final data = ByteData.sublistView(journalBytes);
  final sectorSize = data.getUint32(20, Endian.big);
  final pageSize = data.getUint32(24, Endian.big);
  if (sectorSize < 28 || pageSize == 0 || journalBytes.length <= sectorSize) {
    throw StateError('Interrupted SQLite journal header is incomplete.');
  }
  final recordCount = (journalBytes.length - sectorSize) ~/ (pageSize + 4);
  if (recordCount == 0) {
    throw StateError('Interrupted SQLite journal has no rollback records.');
  }
  journalBytes.setRange(0, hotHeader.length, hotHeader);
  ByteData.sublistView(journalBytes).setUint32(8, recordCount, Endian.big);
  await journal.writeAsBytes(journalBytes, flush: true);
}

void _removeV11ObjectsForLegacyFixture(Database connection) {
  _removeV12ObjectsForLegacyFixture(connection);
  _removeCorrectionObjectsKeepingProfile(connection);
}

void _downgradeCurrentStoreToV5(Database connection) {
  _removeV11ObjectsForLegacyFixture(connection);
  connection.execute('DROP INDEX shop_held_sales_updated');
  connection.execute('DROP TABLE shop_held_sales');
  connection.execute('ALTER TABLE shop_products DROP COLUMN reorder_level');
  connection.execute('DROP TABLE shop_counter_drafts');
  connection.execute('DROP TABLE shop_product_images');
  connection.execute('DROP INDEX shop_cash_shift_sales_shift_id');
  connection.execute('DROP TABLE shop_cash_shift_sales');
  connection.execute('DROP INDEX shop_cash_shifts_one_open');
  connection.execute('DROP TABLE shop_cash_shifts');
  connection.userVersion = 5;
}

void _removeCorrectionObjectsKeepingProfile(Database connection) {
  // Remove the v11 cash columns while the v12 binding guard's referenced
  // correction tables still exist. The historical collision legitimately
  // leaves that guard pointing at tables absent from its final schema, and
  // SQLite reparses all triggers during ALTER TABLE.
  for (final column in const [
    'cash_reversal_count',
    'cash_reversal_total_mmk',
    'cash_drawer_outflow_mmk',
    'review_cash_reversal_count',
    'review_cash_drawer_outflow_mmk',
  ]) {
    connection.execute('ALTER TABLE shop_cash_shifts DROP COLUMN $column');
  }
  connection.execute('DROP TABLE shop_wallet_reversal_reconciliations');
  connection.execute('DROP TABLE shop_sale_reversal_lines');
  connection.execute('DROP TABLE shop_sale_reversals');
  for (final table in const [
    'shop_sales',
    'shop_sale_lines',
    'shop_stock_movements',
  ]) {
    connection.execute('DROP TRIGGER ${table}_no_update');
    connection.execute('DROP TRIGGER ${table}_no_delete');
  }
}

void _removeV12ObjectsForLegacyFixture(Database connection) {
  _removeWorkspaceObjectsKeepingProfile(connection);
  connection.execute('DROP TABLE shop_business_profile');
}

void _removeWorkspaceObjectsKeepingProfile(Database connection) {
  _removeV14AuthorizationProofsForLegacyFixture(connection);
  for (final trigger in const [
    'shop_wallet_reversal_reconciliations_require_workspace_binding',
    'shop_sale_reversals_require_workspace_binding',
    'shop_managed_workspace_binding_insert_guard',
    'shop_managed_workspace_binding_no_update',
    'shop_managed_workspace_binding_no_delete',
  ]) {
    connection.execute('DROP TRIGGER $trigger');
  }
  connection.execute('DROP TABLE shop_managed_workspace_binding');
  connection.execute('DROP TABLE shop_v13_migration_provenance');
}

void _removeV14AuthorizationProofsForLegacyFixture(Database connection) {
  _removeV16MemberObjectsForLegacyFixture(connection);
  for (final table in const [
    'shop_sale_reversals',
    'shop_wallet_reversal_reconciliations',
  ]) {
    final rows = connection.select('SELECT * FROM $table');
    if (rows.isEmpty) continue;
    connection.execute('DROP TRIGGER ${table}_no_update');
    for (final row in rows) {
      final receiptId = row['authorization_receipt_id'] as String;
      final digest = shopLegacyCorrectionAuthorizationReceiptDigestV1(
        source: row['authorization_source'] as String,
        receiptId: receiptId,
        workspaceId: row['authorization_workspace_id'] as String,
        actorId: row['authorized_actor_id'] as String,
        actorLabel: row['authorized_actor_label'] as String,
        actorRole: row['authorized_actor_role'] as String,
        capability: row['authorization_capability'] as String,
        commandDigest: row['authorization_command_digest'] as String,
        issuedAtMillis: row['authorization_issued_at_millis'] as int,
        expiresAtMillis: row['authorization_expires_at_millis'] as int,
      );
      connection.execute(
        'UPDATE $table SET authorization_receipt_digest = ? '
        'WHERE authorization_receipt_id = ?',
        [digest, receiptId],
      );
    }
    connection.execute(
      shopImmutableTriggerV11Sql(
        table: table,
        operation: 'update',
        message: 'Shop reversal audit records are immutable',
      ),
    );
  }
  for (final trigger in const [
    'shop_wallet_reconciliations_require_signed_proof',
    'shop_sale_reversals_require_signed_proof',
    'shop_correction_authorization_proofs_no_update',
    'shop_correction_authorization_proofs_no_delete',
  ]) {
    connection.execute('DROP TRIGGER $trigger');
  }
  connection.execute('DROP TABLE shop_correction_authorization_proofs');
}

void _removeV17CorrectionConsumptionObjects(Database connection) {
  connection.execute(
    'DROP TABLE IF EXISTS shop_cafe_local_preparation_baselines_v45',
  );
  connection.execute(
    'DROP TABLE IF EXISTS shop_cafe_local_preparation_events_v45',
  );
  connection.execute('DROP TABLE IF EXISTS shop_service_cash_receipts_v44');
  connection.execute('DROP TABLE IF EXISTS shop_service_bookings_v43');
  connection.execute('DROP TABLE IF EXISTS shop_service_catalog_v43');
  for (final definitions in [
    shopConnectedDeviceProfileSchemaDefinitionsV42(),
    shopConnectedCloudFeedSchemaDefinitionsV41(),
    shopConnectedCloudFeedSchemaDefinitionsV40(),
    shopConnectedTrustedTimeClientSchemaDefinitionsV39(),
    shopConnectedTrustedTimeIssuerSchemaDefinitionsV38(),
  ]) {
    for (final definition in definitions.entries.toList().reversed) {
      final type = shopSchemaObjectTypeForDefinition(definition.value);
      connection.execute(
        'DROP ${type == 'table'
            ? 'TABLE'
            : type == 'index'
            ? 'INDEX'
            : 'TRIGGER'} IF EXISTS ${definition.key}',
      );
    }
  }
  for (final definition
      in shopConnectedTrustedTimeSchemaDefinitionsV37().entries
          .toList()
          .reversed) {
    final type = shopSchemaObjectTypeForDefinition(definition.value);
    connection.execute(
      'DROP ${type == 'table'
          ? 'TABLE'
          : type == 'index'
          ? 'INDEX'
          : 'TRIGGER'} IF EXISTS ${definition.key}',
    );
  }
  for (final definition
      in shopConnectedAuthorityCheckpointSchemaDefinitionsV36().entries
          .toList()
          .reversed) {
    final type = shopSchemaObjectTypeForDefinition(definition.value);
    connection.execute(
      'DROP ${type == 'table'
          ? 'TABLE'
          : type == 'index'
          ? 'INDEX'
          : 'TRIGGER'} IF EXISTS ${definition.key}',
    );
  }
  for (final definition
      in shopConnectedCloudProofSchemaDefinitionsV35().entries
          .toList()
          .reversed) {
    final type = shopSchemaObjectTypeForDefinition(definition.value);
    connection.execute(
      'DROP ${type == 'table'
          ? 'TABLE'
          : type == 'index'
          ? 'INDEX'
          : 'TRIGGER'} IF EXISTS ${definition.key}',
    );
  }
  for (final definition
      in shopConnectedReplicaSchemaDefinitionsV33().entries.toList().reversed) {
    final type = shopSchemaObjectTypeForDefinition(definition.value);
    connection.execute(
      'DROP ${type == 'table'
          ? 'TABLE'
          : type == 'index'
          ? 'INDEX'
          : 'TRIGGER'} IF EXISTS ${definition.key}',
    );
  }
  for (final definition
      in shopConnectedReplicaSchemaDefinitionsV32().entries.toList().reversed) {
    final type = shopSchemaObjectTypeForDefinition(definition.value);
    connection.execute(
      'DROP ${type == 'table'
          ? 'TABLE'
          : type == 'index'
          ? 'INDEX'
          : 'TRIGGER'} IF EXISTS ${definition.key}',
    );
  }
  for (final definition
      in shopConnectedReservationSessionSchemaDefinitionsV31().entries
          .toList()
          .reversed) {
    final type = shopSchemaObjectTypeForDefinition(definition.value);
    connection.execute(
      'DROP ${type == 'table'
          ? 'TABLE'
          : type == 'index'
          ? 'INDEX'
          : 'TRIGGER'} IF EXISTS ${definition.key}',
    );
  }
  for (final definition
      in shopConnectedAuthorityPayloadSchemaDefinitionsV30().entries
          .toList()
          .reversed) {
    final type = shopSchemaObjectTypeForDefinition(definition.value);
    connection.execute(
      'DROP ${type == 'table'
          ? 'TABLE'
          : type == 'index'
          ? 'INDEX'
          : 'TRIGGER'} IF EXISTS ${definition.key}',
    );
  }
  for (final definition
      in shopConnectedEnvelopeSchemaDefinitionsV29().entries
          .toList()
          .reversed) {
    final type = shopSchemaObjectTypeForDefinition(definition.value);
    connection.execute(
      'DROP ${type == 'table'
          ? 'TABLE'
          : type == 'index'
          ? 'INDEX'
          : 'TRIGGER'} IF EXISTS ${definition.key}',
    );
  }
  for (final definition
      in shopConnectedSiteSchemaDefinitionsV28().entries.toList().reversed) {
    final type = shopSchemaObjectTypeForDefinition(definition.value);
    connection.execute(
      'DROP ${type == 'table'
          ? 'TABLE'
          : type == 'index'
          ? 'INDEX'
          : 'TRIGGER'} IF EXISTS ${definition.key}',
    );
  }
  connection.execute('ALTER TABLE shop_sales DROP COLUMN cash_tendered_mmk');
  _removeV18CashMovementObjects(connection);
  for (final trigger in const [
    'shop_sale_reversals_require_consumption',
    'shop_wallet_reconciliations_require_consumption',
    'shop_correction_lineage_state_guard_update',
    'shop_correction_lineage_state_no_delete',
    'shop_correction_consumption_intents_no_update',
    'shop_correction_consumption_intents_no_delete',
    'shop_correction_consumptions_no_update',
    'shop_correction_consumptions_no_delete',
  ]) {
    connection.execute('DROP TRIGGER IF EXISTS $trigger');
  }
  for (final table in const [
    'shop_correction_consumptions',
    'shop_correction_consumption_intents',
    'shop_correction_lineage_state',
  ]) {
    connection.execute('DROP TABLE IF EXISTS $table');
  }
}

void _removeV18CashMovementObjects(Database connection) {
  _removeV19CafeOrderObjects(connection);
  for (final trigger in const [
    'shop_cash_movements_require_open_shift',
    'shop_cash_movements_no_update',
    'shop_cash_movements_no_delete',
  ]) {
    connection.execute('DROP TRIGGER IF EXISTS $trigger');
  }
  connection.execute('DROP INDEX IF EXISTS shop_cash_movements_shift_id');
  connection.execute('DROP TABLE IF EXISTS shop_cash_movements');
  for (final column in const [
    'review_cash_out_total_mmk',
    'review_cash_in_total_mmk',
    'review_cash_movement_count',
    'cash_out_total_mmk',
    'cash_in_total_mmk',
    'cash_movement_count',
  ]) {
    connection.execute('ALTER TABLE shop_cash_shifts DROP COLUMN $column');
  }
}

void _removeV19CafeOrderObjects(Database connection) {
  for (final definition
      in shopPendingCashCheckoutSchemaDefinitionsV21().entries
          .toList()
          .reversed) {
    final type = shopSchemaObjectTypeForDefinition(definition.value);
    connection.execute(
      'DROP ${type == 'table'
          ? 'TABLE'
          : type == 'index'
          ? 'INDEX'
          : 'TRIGGER'} IF EXISTS ${definition.key}',
    );
  }
  for (final definition
      in shopCafeCancellationSchemaDefinitionsV20().entries.toList().reversed) {
    final type = shopSchemaObjectTypeForDefinition(definition.value);
    connection.execute(
      'DROP ${type == 'table'
          ? 'TABLE'
          : type == 'index'
          ? 'INDEX'
          : 'TRIGGER'} IF EXISTS ${definition.key}',
    );
  }
  for (final definition
      in shopCafeOrderSchemaDefinitionsV19().entries.toList().reversed) {
    final type = shopSchemaObjectTypeForDefinition(definition.value);
    connection.execute(
      'DROP ${type == 'table'
          ? 'TABLE'
          : type == 'index'
          ? 'INDEX'
          : 'TRIGGER'} IF EXISTS ${definition.key}',
    );
  }
}

void _removeV16MemberObjectsForLegacyFixture(Database connection) {
  _removeV17CorrectionConsumptionObjects(connection);
  for (final table in const [
    'shop_wallet_checkout_member_links',
    'shop_sale_member_links',
    'shop_member_cards',
    'shop_members',
    'shop_store_identity',
  ]) {
    connection.execute('DROP TABLE IF EXISTS $table');
  }
}

void _removeCorrectionObjectsForCollisionFixture(Database connection) {
  _removeV14AuthorizationProofsForLegacyFixture(connection);
  for (final trigger in const [
    'shop_wallet_reversal_reconciliations_require_workspace_binding',
    'shop_sale_reversals_require_workspace_binding',
  ]) {
    connection.execute('DROP TRIGGER $trigger');
  }
  connection.execute('DROP TABLE shop_v13_migration_provenance');
  _removeCorrectionObjectsKeepingProfile(connection);
}

Future<ShopManagedWorkspaceBinding> _attachBackupWorkspace(
  ShopDatabase database,
) => database.attachAuthenticatedManagedWorkspace(
  const ShopAuthenticatedWorkspaceSelection(
    workspaceId: 'workspace-backup-test',
    actorId: 'owner-backup-test',
  ),
);

const _backupCorrectionKeyId = 'backup-test-ed25519-v1';
late SimpleKeyPair _backupCorrectionKeyPair;
late ShopCorrectionReceiptVerifier _backupCorrectionVerifier;

String _base64UrlNoPadding(List<int> value) =>
    base64Url.encode(value).replaceAll('=', '');

Future<ShopCorrectionAuthorization> _backupAuthorization(
  String commandDigest, {
  required String capability,
  required String receiptId,
  bool historicalV2 = false,
}) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  final issuedAtMillis = now - 1000;
  final expiresAtMillis =
      issuedAtMillis + const Duration(minutes: 5).inMilliseconds;
  const workspaceId = 'workspace-backup-test';
  const actorId = 'owner-backup-test';
  const actorLabel = 'Backup test owner';
  const actorRole = 'owner';
  const source = 'managed_membership_receipt_v1';
  const finalizationRequestId = '33333333-3333-4333-8333-333333333333';
  final receiptDigest = historicalV2
      ? shopHistoricalCorrectionAuthorizationReceiptDigestV2(
          source: source,
          receiptId: receiptId,
          workspaceId: workspaceId,
          actorId: actorId,
          actorLabel: actorLabel,
          actorRole: actorRole,
          capability: capability,
          commandDigest: commandDigest,
          issuedAtMillis: issuedAtMillis,
          expiresAtMillis: expiresAtMillis,
        )
      : shopCorrectionAuthorizationReceiptDigest(
          source: source,
          receiptId: receiptId,
          workspaceId: workspaceId,
          actorId: actorId,
          actorLabel: actorLabel,
          actorRole: actorRole,
          capability: capability,
          commandDigest: commandDigest,
          finalizationRequestId: finalizationRequestId,
          finalizedAtMillis: issuedAtMillis,
          issuedAtMillis: issuedAtMillis,
          expiresAtMillis: expiresAtMillis,
        );
  final signed = await Ed25519().sign(
    utf8.encode(
      shopCorrectionAuthorizationSignatureMessage(
        keyId: _backupCorrectionKeyId,
        receiptDigest: receiptDigest,
      ),
    ),
    keyPair: _backupCorrectionKeyPair,
  );
  return ShopCorrectionAuthorization(
    contract: historicalV2
        ? shopHistoricalCorrectionAuthorizationReceiptContractV2
        : shopCorrectionAuthorizationReceiptContract,
    receiptId: receiptId,
    receiptDigest: receiptDigest,
    workspaceId: workspaceId,
    actorId: actorId,
    actorLabel: actorLabel,
    actorRole: actorRole,
    capability: capability,
    source: source,
    commandDigest: commandDigest,
    finalizationRequestId: historicalV2 ? null : finalizationRequestId,
    finalizedAtMillis: historicalV2 ? null : issuedAtMillis,
    issuedAtMillis: issuedAtMillis,
    expiresAtMillis: expiresAtMillis,
    keyId: _backupCorrectionKeyId,
    signature: _base64UrlNoPadding(signed.bytes),
  );
}

Future<void> _writeWalletReversalSnapshot(
  File target, {
  bool reconciled = false,
}) async {
  final source = ShopDatabase.withCorrectionReceiptVerifier(
    executor: NativeDatabase.memory(),
    correctionReceiptVerifier: _backupCorrectionVerifier,
    testOnlyAllowUnconsumedAuthorization: true,
  );
  try {
    await source.addProduct(
      id: 'verifier-wallet-product',
      name: 'Verifier Tea',
      priceMmk: 1500,
      openingStock: 3,
    );
    const lines = [
      ShopSaleLineInput(productId: 'verifier-wallet-product', quantity: 2),
    ];
    await source.createWalletCheckoutIntent(
      operationId: 'verifier-wallet-sale',
      merchant: MerchantWalletSetup(
        provider: 'KBZPay',
        merchantPhone: null,
        officialQrPayload: _syntheticStaticMmqr(),
        issuerConfirmed: true,
      ),
      lines: lines,
    );
    final sale = await source.recordSale(
      operationId: 'verifier-wallet-sale',
      lines: lines,
      paymentMethod: 'kbzpay',
      walletCheckoutOperationId: 'verifier-wallet-sale',
    );
    final reversal = await source.previewFullSaleReversal(
      operationId: 'verifier-wallet-reversal',
      saleId: sale.id,
      restockItems: true,
      reason: 'Verifier full wallet return',
      confirmCashReturned: false,
    );
    await _attachBackupWorkspace(source);
    await source.recordAuthorizedFullSaleReversal(
      command: reversal,
      authorization: await _backupAuthorization(
        reversal.commandDigest,
        capability: 'shop.sale.reverse',
        receiptId: 'verifier-wallet-reversal-receipt',
      ),
    );
    if (reconciled) {
      final reconciliation = await source.previewWalletReconciliation(
        operationId: 'verifier-wallet-reconciliation',
        reversalId: reversal.operationId,
        outcome: 'money_returned',
        evidenceReference: 'Provider reference verifier-1',
      );
      await source.recordAuthorizedWalletReconciliation(
        command: reconciliation,
        authorization: await _backupAuthorization(
          reconciliation.commandDigest,
          capability: 'shop.sale.reconcile_wallet',
          receiptId: 'verifier-wallet-reconciliation-receipt',
        ),
      );
    }
    await source.exportVerifiedLocalSnapshot(target);
  } finally {
    await source.close();
  }
}

Future<void> _writeLegacyV11FourKeyWalletReconciliationSnapshot(
  File target,
) async {
  await _writeWalletReversalSnapshot(target, reconciled: true);
  final connection = sqlite3.open(target.path);
  try {
    _removeV12ObjectsForLegacyFixture(connection);
    connection.execute(
      'DROP TRIGGER shop_wallet_reversal_reconciliations_no_update',
    );
    final row = connection
        .select('SELECT * FROM shop_wallet_reversal_reconciliations')
        .single;
    final fingerprint = jsonEncode(<String, Object>{
      'operationId': row['operation_id'] as String,
      'reversalId': row['reversal_id'] as String,
      'outcome': row['outcome'] as String,
      'evidenceReference': row['evidence_reference'] as String,
    });
    final commandDigest = crypto.sha256
        .convert(utf8.encode(fingerprint))
        .toString();
    final receiptDigest = shopLegacyCorrectionAuthorizationReceiptDigestV1(
      source: row['authorization_source'] as String,
      receiptId: row['authorization_receipt_id'] as String,
      workspaceId: row['authorization_workspace_id'] as String,
      actorId: row['authorized_actor_id'] as String,
      actorLabel: row['authorized_actor_label'] as String,
      actorRole: row['authorized_actor_role'] as String,
      capability: row['authorization_capability'] as String,
      commandDigest: commandDigest,
      issuedAtMillis: row['authorization_issued_at_millis'] as int,
      expiresAtMillis: row['authorization_expires_at_millis'] as int,
    );
    connection.execute(
      'UPDATE shop_wallet_reversal_reconciliations '
      'SET request_fingerprint = ?, authorization_command_digest = ?, '
      'authorization_receipt_digest = ?',
      [fingerprint, commandDigest, receiptDigest],
    );
    connection.execute(
      shopImmutableTriggerV11Sql(
        table: 'shop_wallet_reversal_reconciliations',
        operation: 'update',
        message: 'Shop reversal audit records are immutable',
      ),
    );
    connection.execute('PRAGMA user_version = 11');
  } finally {
    connection.close();
  }
}

Future<void> _expectLegacyV11WalletReconciliationProof(
  ShopDatabase database,
) async {
  final reconciliation = await database
      .customSelect(
        'SELECT request_fingerprint, authorization_command_digest '
        'FROM shop_wallet_reversal_reconciliations',
      )
      .getSingle();
  final fingerprint = reconciliation.read<String>('request_fingerprint');
  final decoded = jsonDecode(fingerprint) as Map<String, dynamic>;
  expect(
    decoded.keys,
    orderedEquals(const [
      'operationId',
      'reversalId',
      'outcome',
      'evidenceReference',
    ]),
  );
  expect(
    reconciliation.read<String>('authorization_command_digest'),
    crypto.sha256.convert(utf8.encode(fingerprint)).toString(),
  );
  final proof = await database
      .customSelect(
        'SELECT proof_kind, command_digest '
        'FROM shop_correction_authorization_proofs '
        'WHERE capability = ?',
        variables: [const Variable<String>('shop.sale.reconcile_wallet')],
      )
      .getSingle();
  expect(proof.read<String>('proof_kind'), 'legacy_unverified_v1');
  expect(
    proof.read<String>('command_digest'),
    reconciliation.read<String>('authorization_command_digest'),
  );
}

Future<void> _rewriteWalletReconciliationAsSignedV2FourKey(File target) async {
  final connection = sqlite3.open(target.path);
  try {
    final row = connection
        .select('SELECT * FROM shop_wallet_reversal_reconciliations')
        .single;
    final fingerprint = jsonEncode(<String, Object>{
      'operationId': row['operation_id'] as String,
      'reversalId': row['reversal_id'] as String,
      'outcome': row['outcome'] as String,
      'evidenceReference': row['evidence_reference'] as String,
    });
    final commandDigest = crypto.sha256
        .convert(utf8.encode(fingerprint))
        .toString();
    final receiptDigest = shopHistoricalCorrectionAuthorizationReceiptDigestV2(
      source: row['authorization_source'] as String,
      receiptId: row['authorization_receipt_id'] as String,
      workspaceId: row['authorization_workspace_id'] as String,
      actorId: row['authorized_actor_id'] as String,
      actorLabel: row['authorized_actor_label'] as String,
      actorRole: row['authorized_actor_role'] as String,
      capability: row['authorization_capability'] as String,
      commandDigest: commandDigest,
      issuedAtMillis: row['authorization_issued_at_millis'] as int,
      expiresAtMillis: row['authorization_expires_at_millis'] as int,
    );
    final signature = await Ed25519().sign(
      utf8.encode(
        shopCorrectionAuthorizationSignatureMessage(
          keyId: _backupCorrectionKeyId,
          receiptDigest: receiptDigest,
        ),
      ),
      keyPair: _backupCorrectionKeyPair,
    );
    _mutateImmutableAuditRow(
      connection,
      table: 'shop_wallet_reversal_reconciliations',
      mutate: () => connection.execute(
        'UPDATE shop_wallet_reversal_reconciliations '
        'SET request_fingerprint = ?, authorization_command_digest = ?, '
        'authorization_receipt_digest = ?',
        [fingerprint, commandDigest, receiptDigest],
      ),
    );
    _mutateImmutableProofRow(
      connection,
      mutate: () => connection.execute(
        'UPDATE shop_correction_authorization_proofs '
        "SET proof_kind = 'signed_v2', command_digest = ?, "
        'receipt_digest = ?, signature = ?, finalization_request_id = NULL, '
        'finalized_at_millis = NULL '
        'WHERE capability = ?',
        [
          commandDigest,
          receiptDigest,
          _base64UrlNoPadding(signature.bytes),
          'shop.sale.reconcile_wallet',
        ],
      ),
    );
  } finally {
    connection.close();
  }
}

Future<ShopDatabase> _closedCashReversalDatabase() async {
  final source = ShopDatabase.withCorrectionReceiptVerifier(
    executor: NativeDatabase.memory(),
    correctionReceiptVerifier: _backupCorrectionVerifier,
    testOnlyAllowUnconsumedAuthorization: true,
  );
  try {
    await source.addProduct(
      id: 'verifier-cash-product',
      name: 'Verifier Rice',
      priceMmk: 1500,
      openingStock: 3,
    );
    final shift = await source.openCashShift(
      operationId: 'verifier-cash-open',
      operatorLabel: 'Backup verifier',
      openingFloatMmk: 5000,
    );
    final sale = await source.recordCashSale(
      operationId: 'verifier-cash-sale',
      lines: const [
        ShopSaleLineInput(productId: 'verifier-cash-product', quantity: 2),
      ],
    );
    final reversal = await source.previewFullSaleReversal(
      operationId: 'verifier-cash-reversal',
      saleId: sale.id,
      restockItems: true,
      reason: 'Verifier full cash return',
      confirmCashReturned: true,
    );
    final binding = await _attachBackupWorkspace(source);
    final managedOwner = await managedOwnerTestAuthorizer(source);
    await source.recordAuthorizedFullSaleReversal(
      command: reversal,
      authorization: await _backupAuthorization(
        reversal.commandDigest,
        capability: 'shop.sale.reverse',
        receiptId: 'verifier-cash-reversal-receipt',
      ),
    );
    final review = await source.readCashShiftReview(shift.id);
    await source.closeCashShift(
      shiftId: shift.id,
      operationId: 'verifier-cash-close',
      seenSaleCount: review.saleCount,
      seenCashTotalMmk: review.cashSalesTotalMmk,
      seenCashReversalCount: review.cashReversalCount,
      seenCashDrawerOutflowMmk: review.cashDrawerOutflowMmk,
      countedCashMmk: review.expectedCashMmk,
      staffActorId: binding.attachedActorId,
      staffAuthorizer: managedOwner,
    );
    return source;
  } catch (_) {
    await source.close();
    rethrow;
  }
}

void _mutateImmutableAuditRow(
  Database connection, {
  required String table,
  required void Function() mutate,
}) {
  connection.execute('DROP TRIGGER ${table}_no_update');
  mutate();
  connection.execute(
    shopImmutableTriggerV11Sql(
      table: table,
      operation: 'update',
      message: 'Shop reversal audit records are immutable',
    ),
  );
}

void _mutateImmutableProofRow(
  Database connection, {
  required void Function() mutate,
}) {
  connection.execute(
    'DROP TRIGGER shop_correction_authorization_proofs_no_update',
  );
  mutate();
  connection.execute(
    shopImmutableTriggerV11Sql(
      table: 'shop_correction_authorization_proofs',
      operation: 'update',
      message: 'Shop correction authorization proofs are immutable',
    ),
  );
}

void _deleteImmutableProofRows(Database connection) {
  connection.execute(
    'DROP TRIGGER shop_correction_authorization_proofs_no_delete',
  );
  connection.execute('DELETE FROM shop_correction_authorization_proofs');
  connection.execute(
    shopImmutableTriggerV11Sql(
      table: 'shop_correction_authorization_proofs',
      operation: 'delete',
      message: 'Shop correction authorization proofs are immutable',
    ),
  );
}

void _insertOrphanLegacyProof(Database connection) {
  const receiptId = 'orphan-legacy-proof';
  const operationId = 'orphan-legacy-operation';
  const workspaceId = 'workspace-backup-test';
  const actorId = 'owner-backup-test';
  const actorLabel = 'Backup test owner';
  const actorRole = 'owner';
  const capability = 'shop.sale.reverse';
  const source = 'managed_membership_receipt_v1';
  const commandDigest =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  const issuedAtMillis = 1729555200000;
  const expiresAtMillis = 1729555500000;
  final receiptDigest = shopLegacyCorrectionAuthorizationReceiptDigestV1(
    source: source,
    receiptId: receiptId,
    workspaceId: workspaceId,
    actorId: actorId,
    actorLabel: actorLabel,
    actorRole: actorRole,
    capability: capability,
    commandDigest: commandDigest,
    issuedAtMillis: issuedAtMillis,
    expiresAtMillis: expiresAtMillis,
  );
  connection.execute(
    'INSERT INTO shop_correction_authorization_proofs '
    '(receipt_id, proof_kind, local_operation_id, receipt_digest, key_id, '
    'signature, workspace_id, actor_id, actor_label, actor_role, capability, '
    'source, command_digest, issued_at_millis, expires_at_millis, '
    'verified_at_millis) VALUES (?, ?, ?, ?, NULL, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      receiptId,
      shopCorrectionAuthorizationProofKindLegacyV1,
      operationId,
      receiptDigest,
      workspaceId,
      actorId,
      actorLabel,
      actorRole,
      capability,
      source,
      commandDigest,
      issuedAtMillis,
      expiresAtMillis,
      issuedAtMillis,
    ],
  );
}

Future<void> _expectV14ProofRestoreRejected({
  required Directory directory,
  required File snapshot,
  required String stem,
}) async {
  final archive = File('${directory.path}/$stem.smbak');
  await _writeAuthenticatedArchive(
    archive,
    await snapshot.readAsBytes(),
    schemaVersion: ShopBackup.supportedSchemaVersion,
  );
  final target = File('${directory.path}/$stem-restored.sqlite');
  await expectLater(
    ShopBackup.restoreIntoEmptyDatabase(
      archive: archive,
      target: target,
      password: _password,
      correctionReceiptVerifier: _backupCorrectionVerifier,
    ),
    throwsA(anyOf(isA<FormatException>(), isA<StateError>())),
  );
  expect(await target.exists(), isFalse);
  await _expectNoScratch(directory);
}

Future<void> _expectAuthenticatedRestoreRejected({
  required Directory directory,
  required File snapshot,
  required String stem,
  required int schemaVersion,
}) async {
  final archive = File('${directory.path}/$stem.smbak');
  await _writeAuthenticatedArchive(
    archive,
    await snapshot.readAsBytes(),
    schemaVersion: schemaVersion,
  );
  final target = File('${directory.path}/$stem-restored.sqlite');
  await expectLater(
    ShopBackup.restoreIntoEmptyDatabase(
      archive: archive,
      target: target,
      password: _password,
      correctionReceiptVerifier: _backupCorrectionVerifier,
    ),
    throwsFormatException,
  );
  expect(await target.exists(), isFalse);
  await _expectNoScratch(directory);
}

// A second encoder proves the restore path checks the decrypted database, not
// only its valid AES-GCM authentication tag.
Future<void> _writeAuthenticatedArchive(
  File target,
  List<int> cleartext, {
  int schemaVersion = ShopBackup.supportedSchemaVersion,
}) async {
  final salt = List<int>.generate(16, (index) => index + 10);
  final nonce = List<int>.generate(12, (index) => index + 30);
  final header = [
    ...ascii.encode('SMBK'),
    ShopBackup.formatVersion,
    schemaVersion,
    ...salt,
    ...nonce,
  ];
  final key = await Argon2id(
    memory: 19 * 1024,
    parallelism: 1,
    iterations: 2,
    hashLength: 32,
  ).deriveKeyFromPassword(password: _password, nonce: salt);
  final box = await AesGcm.with256bits().encrypt(
    cleartext,
    secretKey: key,
    nonce: nonce,
    aad: header,
  );
  await target.writeAsBytes([...header, ...box.cipherText, ...box.mac.bytes]);
}

String _syntheticStaticMmqr() {
  String field(String id, String value) =>
      '$id${utf8.encode(value).length.toString().padLeft(2, '0')}$value';

  final merchant = [
    field('00', 'MM.COM.MMQR'),
    field('01', '999999999999999'),
    field('02', '000000'),
  ].join();
  final language = [field('00', 'my'), field('01', 'ဆိုင်')].join();
  final body = [
    field('00', '01'),
    field('01', '11'),
    field('26', merchant),
    field('52', '5411'),
    field('53', '104'),
    field('58', 'MM'),
    field('59', 'TEST STORE'),
    field('60', 'Yangon'),
    field('64', language),
    '6304',
  ].join();
  var crc = 0xffff;
  for (final byte in utf8.encode(body)) {
    crc ^= byte << 8;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc & 0x8000) != 0 ? ((crc << 1) ^ 0x1021) : crc << 1;
      crc &= 0xffff;
    }
  }
  return '$body${crc.toRadixString(16).toUpperCase().padLeft(4, '0')}';
}
