import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unified_esc_pos_printer/unified_esc_pos_printer.dart';

import 'shop_database.dart';
import 'shop_runtime_scope.dart';

export 'shop_runtime_scope.dart'
    show
        shopReceiptBluetoothAddressKey,
        shopReceiptBluetoothConfirmedKey,
        shopReceiptBluetoothNameKey,
        shopReceiptPaperWidthKey,
        shopReceiptPrinterHostKey,
        shopReceiptPrinterTransportKey;

enum ReceiptPaperWidth {
  mm58(PaperSize.mm58),
  mm80(PaperSize.mm80);

  const ReceiptPaperWidth(this.paperSize);

  final PaperSize paperSize;

  /// Narrow receipt printers are fed for manual tear-off; no cutter assumed.
  bool get sendCutCommand => this == ReceiptPaperWidth.mm80;

  static ReceiptPaperWidth fromSavedValue(String? value) =>
      ReceiptPaperWidth.values.firstWhere(
        (width) => width.name == value,
        orElse: () => ReceiptPaperWidth.mm80,
      );
}

enum ReceiptPrinterTransport { network, bluetoothClassic }

sealed class ReceiptPrinterTarget {
  const ReceiptPrinterTarget({required this.paperWidth});

  final ReceiptPaperWidth paperWidth;
  ReceiptPrinterTransport get transport;
  String get sessionIdentity;
  String get senderIdentity;
}

final class NetworkReceiptPrinterTarget extends ReceiptPrinterTarget {
  const NetworkReceiptPrinterTarget({
    required this.host,
    required super.paperWidth,
  });

  final String host;

  @override
  ReceiptPrinterTransport get transport => ReceiptPrinterTransport.network;

  @override
  String get sessionIdentity => 'network:$host';

  @override
  String get senderIdentity => host;
}

final class BluetoothClassicReceiptPrinterTarget extends ReceiptPrinterTarget {
  const BluetoothClassicReceiptPrinterTarget({
    required this.address,
    required this.displayName,
    required super.paperWidth,
  });

  final String address;
  final String displayName;

  @override
  ReceiptPrinterTransport get transport =>
      ReceiptPrinterTransport.bluetoothClassic;

  @override
  String get sessionIdentity => 'bluetooth-classic:$address';

  @override
  String get senderIdentity => address;
}

class VerifiedPrinterSession {
  ReceiptPrinterTransport? _transport;
  String? _identity;
  ({String ip, String mask})? _range;
  ReceiptPaperWidth? _paperWidth;

  bool permitsNetwork(
    String host,
    ({String ip, String mask}) range,
    ReceiptPaperWidth paperWidth,
  ) =>
      _transport == ReceiptPrinterTransport.network &&
      _identity == host &&
      _range?.ip == range.ip &&
      _range?.mask == range.mask &&
      _paperWidth == paperWidth;

  bool permitsBluetooth(String address, ReceiptPaperWidth paperWidth) =>
      _transport == ReceiptPrinterTransport.bluetoothClassic &&
      _identity == address &&
      _range == null &&
      _paperWidth == paperWidth;

  void trustNetwork(
    String host,
    ({String ip, String mask}) range,
    ReceiptPaperWidth paperWidth,
  ) {
    _transport = ReceiptPrinterTransport.network;
    _identity = host;
    _range = range;
    _paperWidth = paperWidth;
  }

  void trustBluetooth(String address, ReceiptPaperWidth paperWidth) {
    _transport = ReceiptPrinterTransport.bluetoothClassic;
    _identity = address;
    _range = null;
    _paperWidth = paperWidth;
  }

  void clear() {
    _transport = null;
    _identity = null;
    _range = null;
    _paperWidth = null;
  }
}

final _printerSession = VerifiedPrinterSession();
final _defaultPrinterSettingsCoordinator =
    ReceiptPrinterSettingsCoordinator._();

@visibleForTesting
class ReceiptPrinterSettingsCoordinator {
  @visibleForTesting
  ReceiptPrinterSettingsCoordinator.forTesting();

  ReceiptPrinterSettingsCoordinator._();

  int _confirmationRevision = 0;
  bool _bluetoothRetestPending = false;
  Future<void>? _bluetoothSettingsTail;

  Future<T> _withBluetoothSettingsMutation<T>(
    Future<T> Function() action,
  ) async {
    final previous = _bluetoothSettingsTail;
    final completed = Completer<void>();
    final tail = completed.future;
    _bluetoothSettingsTail = tail;
    try {
      if (previous != null) {
        await previous;
      }
      return await action();
    } finally {
      completed.complete();
      if (identical(_bluetoothSettingsTail, tail)) {
        _bluetoothSettingsTail = null;
      }
    }
  }
}

ReceiptPrinterSettingsCoordinator _resolvePrinterSettingsCoordinator({
  required ReceiptPrinterSettingsCoordinator? testOnlyCoordinator,
  required bool testOnlyAllowMissingRuntimeScope,
}) {
  if (testOnlyCoordinator != null && !testOnlyAllowMissingRuntimeScope) {
    throw ArgumentError(
      'A printer settings coordinator override requires the test-only seam.',
    );
  }
  return testOnlyCoordinator ?? _defaultPrinterSettingsCoordinator;
}

class PrinterSetupChanged implements Exception {
  const PrinterSetupChanged();
}

class ReceiptPrinterSettings {
  ReceiptPrinterSettings({
    Future<SharedPreferences> Function()? preferences,
    WifiRangeProvider? rangeProvider,
    VerifiedPrinterSession? session,
    BluetoothPairedDeviceProvider? pairedDeviceProvider,
    ShopRuntimeScope? runtimeScope,
    bool testOnlyAllowMissingRuntimeScope = false,
    @visibleForTesting ReceiptPrinterSettingsCoordinator? testOnlyCoordinator,
  }) : _preferences =
           preferences ??
           (() async => (await openProductionShopPreferences()).instance),
       _coordinator = _resolvePrinterSettingsCoordinator(
         testOnlyCoordinator: testOnlyCoordinator,
         testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
       ),
       _hostKey =
           requireShopRuntimeScopeOrTestSeam(
             runtimeScope,
             testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
           )?.preferences.keys.receiptPrinterHost ??
           shopReceiptPrinterHostKey,
       _paperWidthKey =
           runtimeScope?.preferences.keys.receiptPaperWidth ??
           shopReceiptPaperWidthKey,
       _transportKey =
           runtimeScope?.preferences.keys.receiptPrinterTransport ??
           shopReceiptPrinterTransportKey,
       _bluetoothAddressKey =
           runtimeScope?.preferences.keys.receiptBluetoothAddress ??
           shopReceiptBluetoothAddressKey,
       _bluetoothNameKey =
           runtimeScope?.preferences.keys.receiptBluetoothName ??
           shopReceiptBluetoothNameKey,
       _bluetoothConfirmedKey =
           runtimeScope?.preferences.keys.receiptBluetoothConfirmed ??
           shopReceiptBluetoothConfirmedKey,
       _rangeProvider =
           rangeProvider ??
           _networkRangeProvider(_requireNetworkDetails(runtimeScope)),
       _session = session ?? _printerSession,
       _pairedDeviceProvider =
           _requireBluetoothTestDependency(
             pairedDeviceProvider,
             testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
           ) ??
           (() => _readPairedBluetoothDevices(runtimeScope)),
       _androidBluetoothEnabled = runtimeScope == null
           ? testOnlyAllowMissingRuntimeScope
           : runtimeScope.capabilities.androidBluetoothPrinter &&
                 Platform.isAndroid;

  final Future<SharedPreferences> Function() _preferences;
  final ReceiptPrinterSettingsCoordinator _coordinator;
  final String _hostKey;
  final String _paperWidthKey;
  final String _transportKey;
  final String _bluetoothAddressKey;
  final String _bluetoothNameKey;
  final String _bluetoothConfirmedKey;
  final WifiRangeProvider _rangeProvider;
  final VerifiedPrinterSession _session;
  final BluetoothPairedDeviceProvider _pairedDeviceProvider;
  final bool _androidBluetoothEnabled;
  bool _retestRequired = false;

  Future<String?> readSavedHost() async {
    final host = (await _preferences()).getString(_hostKey);
    if (host == null || !Ipv4Subnet.isPrivateAddress(host)) return null;
    return host;
  }

  Future<ReceiptPaperWidth> readPaperWidth() async =>
      ReceiptPaperWidth.fromSavedValue(
        (await _preferences()).getString(_paperWidthKey),
      );

  Future<void> requireRetest() async {
    _retestRequired = true;
    final revision = ++_coordinator._confirmationRevision;
    _coordinator._bluetoothRetestPending = true;
    _session.clear();
    await _coordinator._withBluetoothSettingsMutation(() async {
      if (!await (await _preferences()).remove(_bluetoothConfirmedKey)) {
        throw StateError('Printer confirmation could not be reset.');
      }
      if (_coordinator._confirmationRevision == revision) {
        _coordinator._bluetoothRetestPending = false;
      }
    });
  }

  Future<ReceiptPrinterTransport?> readSavedTransport() async {
    final saved = (await _preferences()).getString(_transportKey);
    if (saved == null) {
      return await readSavedHost() == null
          ? null
          : ReceiptPrinterTransport.network;
    }
    for (final transport in ReceiptPrinterTransport.values) {
      if (transport.name == saved) return transport;
    }
    return null;
  }

  Future<({String address, String displayName})?>
  readSavedBluetoothPrinter() async {
    final preferences = await _preferences();
    final address = _normalizeBluetoothAddress(
      preferences.getString(_bluetoothAddressKey),
    );
    if (address == null) return null;
    return (
      address: address,
      displayName: _safeBluetoothName(
        preferences.getString(_bluetoothNameKey),
        address,
      ),
    );
  }

  Future<ReceiptPrinterTarget?> readSavedPrinter() async {
    final transport = await readSavedTransport();
    final paperWidth = await readPaperWidth();
    if (transport == ReceiptPrinterTransport.network) {
      final host = await readSavedHost();
      return host == null
          ? null
          : NetworkReceiptPrinterTarget(host: host, paperWidth: paperWidth);
    }
    if (transport == ReceiptPrinterTransport.bluetoothClassic &&
        _androidBluetoothEnabled) {
      final saved = await readSavedBluetoothPrinter();
      return saved == null
          ? null
          : BluetoothClassicReceiptPrinterTarget(
              address: saved.address,
              displayName: saved.displayName,
              paperWidth: paperWidth,
            );
    }
    return null;
  }

  Future<ReceiptPrinterTarget?> readTrustedPrinter() async {
    final confirmationRevision = _coordinator._confirmationRevision;
    final saved = await readSavedPrinter();
    if (saved == null) {
      _session.clear();
      return null;
    }
    switch (saved) {
      case NetworkReceiptPrinterTarget(:final host, :final paperWidth):
        try {
          final range = await _rangeProvider();
          if (_session.permitsNetwork(host, range, paperWidth) &&
              Ipv4Subnet.fromAddress(
                range.ip,
                range.mask,
              ).hosts.contains(host)) {
            return saved;
          }
        } catch (_) {
          // Network range unavailable: a saved IP cannot authorize printing.
        }
        break;
      case BluetoothClassicReceiptPrinterTarget(
        :final address,
        :final paperWidth,
      ):
        if (_retestRequired || _coordinator._bluetoothRetestPending) break;
        final confirmedIdentity = (await _preferences()).getString(
          _bluetoothConfirmedKey,
        );
        if (confirmedIdentity != '$address|${paperWidth.name}') break;
        try {
          final paired = await _pairedDeviceProvider();
          if (!paired.any(
            (device) => _normalizeBluetoothAddress(device.address) == address,
          )) {
            break;
          }
          final latest = await readSavedPrinter();
          final latestConfirmed = (await _preferences()).getString(
            _bluetoothConfirmedKey,
          );
          if (_retestRequired ||
              _coordinator._bluetoothRetestPending ||
              confirmationRevision != _coordinator._confirmationRevision ||
              latest is! BluetoothClassicReceiptPrinterTarget ||
              latest.address != address ||
              latest.paperWidth != paperWidth ||
              latestConfirmed != confirmedIdentity) {
            break;
          }
          _session.trustBluetooth(address, paperWidth);
          return latest;
        } catch (_) {
          // Revoked permission or a failed OS bond read cannot authorize paper.
        }
        break;
    }
    _session.clear();
    return null;
  }

  Future<String?> readHost() async => switch (await readTrustedPrinter()) {
    NetworkReceiptPrinterTarget(:final host) => host,
    _ => null,
  };

  Future<bool> hasSavedPrinter() async => await readSavedPrinter() != null;

  Future<void> _saveConfirmedBluetooth(
    _BluetoothTestedPrinter testedPrinter,
    int expectedRevision,
  ) async {
    await _coordinator._withBluetoothSettingsMutation(() async {
      if (expectedRevision != _coordinator._confirmationRevision ||
          _coordinator._bluetoothRetestPending) {
        throw const PrinterSetupChanged();
      }
      _retestRequired = true;
      final mutationRevision = ++_coordinator._confirmationRevision;
      _session.clear();
      if (!_androidBluetoothEnabled) {
        throw StateError('shop_android_bluetooth_printer_unavailable');
      }
      final address = _normalizeBluetoothAddress(testedPrinter.address);
      if (address == null) {
        throw const FormatException('Choose a paired Bluetooth printer.');
      }
      final displayName = _safeBluetoothName(
        testedPrinter.displayName,
        address,
      );
      final paperWidth = testedPrinter.paperWidth;
      final preferences = await _preferences();
      if (!await preferences.remove(_bluetoothConfirmedKey)) {
        throw StateError('Printer confirmation could not be reset.');
      }
      final savedWidth = await preferences.setString(
        _paperWidthKey,
        paperWidth.name,
      );
      if (!savedWidth) {
        throw StateError('Printer paper size could not be saved.');
      }
      final savedAddress = await preferences.setString(
        _bluetoothAddressKey,
        address,
      );
      if (!savedAddress) {
        throw StateError('Bluetooth printer address could not be saved.');
      }
      final savedName = await preferences.setString(
        _bluetoothNameKey,
        displayName,
      );
      if (!savedName) {
        throw StateError('Bluetooth printer name could not be saved.');
      }
      final savedTransport = await preferences.setString(
        _transportKey,
        ReceiptPrinterTransport.bluetoothClassic.name,
      );
      if (!savedTransport) {
        throw StateError('Printer transport could not be saved.');
      }
      if (mutationRevision != _coordinator._confirmationRevision ||
          _coordinator._bluetoothRetestPending) {
        throw const PrinterSetupChanged();
      }
      if (!await preferences.setString(
        _bluetoothConfirmedKey,
        '$address|${paperWidth.name}',
      )) {
        throw StateError('Printer confirmation could not be saved.');
      }
      if (mutationRevision != _coordinator._confirmationRevision ||
          _coordinator._bluetoothRetestPending) {
        throw const PrinterSetupChanged();
      }
      _coordinator._confirmationRevision++;
      _retestRequired = false;
      _session.trustBluetooth(address, paperWidth);
    });
  }

  Future<void> saveAfterTest(
    NetworkPrinterCandidate candidate, {
    ReceiptPaperWidth paperWidth = ReceiptPaperWidth.mm80,
  }) async {
    if (_coordinator._bluetoothRetestPending) {
      throw const PrinterSetupChanged();
    }
    final expectedRevision = _coordinator._confirmationRevision;
    _retestRequired = true;
    _session.clear();
    await _coordinator._withBluetoothSettingsMutation(() async {
      if (expectedRevision != _coordinator._confirmationRevision ||
          _coordinator._bluetoothRetestPending) {
        throw const PrinterSetupChanged();
      }
      final mutationRevision = ++_coordinator._confirmationRevision;
      if (candidate.port != 9100 ||
          !Ipv4Subnet.isPrivateAddress(candidate.host)) {
        throw const FormatException(
          'Choose a printer discovered on this Wi-Fi.',
        );
      }
      final range = await _rangeProvider();
      if (!Ipv4Subnet.fromAddress(
        range.ip,
        range.mask,
      ).hosts.contains(candidate.host)) {
        throw const PrinterNetworkChanged();
      }
      final preferences = await _preferences();
      if (!await preferences.remove(_bluetoothConfirmedKey)) {
        throw StateError('Printer confirmation could not be reset.');
      }
      final savedWidth = await preferences.setString(
        _paperWidthKey,
        paperWidth.name,
      );
      if (!savedWidth) {
        throw StateError('Printer paper size could not be saved.');
      }
      final saved = await preferences.setString(_hostKey, candidate.host);
      if (!saved) throw StateError('Printer setup could not be saved.');
      final savedTransport = await preferences.setString(
        _transportKey,
        ReceiptPrinterTransport.network.name,
      );
      if (!savedTransport) {
        throw StateError('Printer transport could not be saved.');
      }
      if (mutationRevision != _coordinator._confirmationRevision ||
          _coordinator._bluetoothRetestPending) {
        throw const PrinterSetupChanged();
      }
      _coordinator._confirmationRevision++;
      _retestRequired = false;
      _session.trustNetwork(candidate.host, range, paperWidth);
    });
  }
}

class ShopReceiptPrinter {
  ShopReceiptPrinter({
    WifiRangeProvider? rangeProvider,
    ReceiptPrinterSettings? settings,
    ShopRuntimeScope? runtimeScope,
    bool testOnlyAllowMissingRuntimeScope = false,
  }) : _runtimeScope = requireShopRuntimeScopeOrTestSeam(
         runtimeScope,
         testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
       ),
       _rangeProvider =
           rangeProvider ??
           _networkRangeProvider(_requireNetworkDetails(runtimeScope)),
       _settings =
           settings ?? ReceiptPrinterSettings(runtimeScope: runtimeScope);

  final ShopRuntimeScope? _runtimeScope;
  final WifiRangeProvider _rangeProvider;
  final ReceiptPrinterSettings _settings;

  Future<void> printSale(
    ReceiptPrinterTarget target,
    ShopSaleReceipt receipt, {
    required bool myanmar,
  }) async {
    final trustedPrinter = await _settings.readTrustedPrinter();
    if (trustedPrinter == null ||
        trustedPrinter.sessionIdentity != target.sessionIdentity ||
        trustedPrinter.paperWidth != target.paperWidth) {
      throw const FormatException('Test this printer and paper size first.');
    }
    final PrinterDevice device;
    switch (target) {
      case NetworkReceiptPrinterTarget(:final host):
        if (!Ipv4Subnet.isPrivateAddress(host)) {
          throw const FormatException(
            'Receipt printer must be on private Wi-Fi.',
          );
        }
        final range = await _rangeProvider();
        final subnet = Ipv4Subnet.fromAddress(range.ip, range.mask);
        if (!subnet.hosts.contains(host)) {
          throw const PrinterNetworkChanged();
        }
        device = NetworkPrinterDevice(
          name: 'Shop receipt printer',
          host: host,
          port: 9100,
        );
        break;
      case BluetoothClassicReceiptPrinterTarget(
        :final address,
        :final displayName,
      ):
        _requireAndroidBluetoothPrinter(_runtimeScope);
        device = BluetoothPrinterDevice(name: displayName, address: address);
        break;
    }

    final manager = _requirePrinterTransport(_runtimeScope, device);
    try {
      await manager.connect(device, timeout: const Duration(seconds: 5));
      final ticket = await buildShopReceiptTicket(
        receipt,
        myanmar: myanmar,
        paperWidth: target.paperWidth,
      );
      await manager.printTicket(ticket);
    } finally {
      await manager.dispose();
    }
  }
}

typedef ReceiptPrintSender = Future<void> Function(
  String host,
  ShopSaleReceipt receipt,
  bool myanmar,
);

/// A redacted receipt-capture receipt for the isolated synthetic QA profile.
///
/// It contains only digests and a repeat count. Product, member, payment and
/// receipt values never leave the private application storage through this
/// contract. It is evidence that the same immutable receipt was rendered
/// again, not evidence that paper was printed.
class ShopQaLoopbackReceiptCapture {
  const ShopQaLoopbackReceiptCapture({
    required this.receiptBindingSha256,
    required this.renderedReceiptSha256,
    required this.language,
    required this.captureCount,
  });

  final String receiptBindingSha256;
  final String renderedReceiptSha256;
  final String language;
  final int captureCount;
}

class ShopQaLoopbackReceiptCaptureStore {
  ShopQaLoopbackReceiptCaptureStore._(this._scope);

  static const contract = 'supermega.shop.qa-loopback-receipt.v1';
  static const _maximumReceipts = 16;
  static final Map<String, Future<void>> _captureTails = {};

  final ShopRuntimeScope _scope;

  /// Private Android debug-QA evidence path, readable only through the
  /// existing `run-as dev.supermega.supermega_shop.qa` test boundary:
  /// `files/synthetic-qa-v1/synthetic-evidence/`
  /// `SuperMega-Shop-SYNTHETIC-QA-RECEIPTS-v1.json`.
  File get evidenceFile => File(
    '${_scope.syntheticEvidenceRoot!.path}${Platform.pathSeparator}'
    '$shopQaLoopbackReceiptEvidenceFileName',
  );

  factory ShopQaLoopbackReceiptCaptureStore.forRuntime(ShopRuntimeScope scope) {
    _requireSyntheticLoopbackScope(scope);
    return ShopQaLoopbackReceiptCaptureStore._(scope);
  }

  void requireBoundTo(ShopRuntimeScope scope) {
    if (!identical(scope, _scope) ||
        scope.configuration.profileId != _scope.configuration.profileId ||
        scope.configuration.platformIdentity !=
            _scope.configuration.platformIdentity ||
        scope.syntheticEvidenceRoot?.absolute.path !=
            _scope.syntheticEvidenceRoot?.absolute.path) {
      throw StateError('shop_qa_loopback_receipt_scope_mismatch');
    }
    _requireSyntheticLoopbackScope(scope);
  }

  Future<ShopQaLoopbackReceiptCapture> capture(
    ShopSaleReceipt receipt, {
    required bool myanmar,
  }) async {
    requireBoundTo(_scope);
    final lockKey = evidenceFile.absolute.path;
    final previous = _captureTails[lockKey] ?? Future<void>.value();
    final released = Completer<void>();
    final tail = previous.then((_) => released.future);
    _captureTails[lockKey] = tail;
    await previous;
    try {
      return await _captureExclusive(receipt, myanmar: myanmar);
    } finally {
      released.complete();
      if (identical(_captureTails[lockKey], tail)) {
        _captureTails.remove(lockKey);
      }
    }
  }

  Future<ShopQaLoopbackReceiptCapture> _captureExclusive(
    ShopSaleReceipt receipt, {
    required bool myanmar,
  }) async {
    if (receipt.reversal != null) {
      throw StateError('shop_qa_loopback_reversed_receipt_unavailable');
    }
    final receiptDigest = _receiptBindingDigest(receipt);
    final renderedDigest = crypto.sha256
        .convert(
          utf8.encode(
            jsonEncode(shopReceiptTextLines(receipt, myanmar: myanmar)),
          ),
        )
        .toString();
    final records = await _readRecords();
    final language = myanmar ? 'my' : 'en';
    final existingIndex = records.indexWhere(
      (record) =>
          record.receiptBindingSha256 == receiptDigest &&
          record.language == language,
    );
    final next = ShopQaLoopbackReceiptCapture(
      receiptBindingSha256: receiptDigest,
      renderedReceiptSha256: renderedDigest,
      language: language,
      captureCount: existingIndex < 0
          ? 1
          : records[existingIndex].captureCount + 1,
    );
    if (existingIndex < 0) {
      if (records.length >= _maximumReceipts) {
        throw StateError('shop_qa_loopback_receipt_limit_reached');
      }
      records.add(next);
    } else {
      if (records[existingIndex].renderedReceiptSha256 != renderedDigest) {
        throw StateError('shop_qa_loopback_receipt_render_changed');
      }
      records[existingIndex] = next;
    }
    await _writeRecords(records);
    return next;
  }

  Future<List<ShopQaLoopbackReceiptCapture>> read() async {
    requireBoundTo(_scope);
    return List.unmodifiable(await _readRecords());
  }

  Future<List<ShopQaLoopbackReceiptCapture>> _readRecords() async {
    final file = evidenceFile;
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return [];
    if (type != FileSystemEntityType.file) {
      throw StateError('shop_qa_loopback_receipt_inventory_invalid');
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(await file.readAsString());
    } catch (_) {
      throw StateError('shop_qa_loopback_receipt_inventory_invalid');
    }
    if (decoded is! Map<String, dynamic> ||
        decoded.length != 5 ||
        decoded['contract'] != contract ||
        decoded['profileId'] != _scope.configuration.profileId ||
        decoded['platformIdentity'] != _scope.configuration.platformIdentity ||
        decoded['captures'] is! List<dynamic> ||
        decoded['inventorySha256'] is! String) {
      throw StateError('shop_qa_loopback_receipt_inventory_invalid');
    }
    final captures = decoded['captures'] as List<dynamic>;
    final expectedDigest = _inventoryDigest(captures);
    if (decoded['inventorySha256'] != expectedDigest ||
        captures.length > _maximumReceipts) {
      throw StateError('shop_qa_loopback_receipt_inventory_invalid');
    }
    final records = captures
        .map((record) => _decodeRecord(jsonEncode(record)))
        .toList(growable: true);
    final unique = records
        .map((record) => '${record.receiptBindingSha256}:${record.language}')
        .toSet();
    if (unique.length != records.length) {
      throw StateError('shop_qa_loopback_receipt_inventory_invalid');
    }
    return records;
  }

  Future<void> _writeRecords(List<ShopQaLoopbackReceiptCapture> records) async {
    final captures = records.map(_recordJson).toList(growable: false);
    final encoded = jsonEncode(<String, Object>{
      'contract': contract,
      'profileId': _scope.configuration.profileId,
      'platformIdentity': _scope.configuration.platformIdentity,
      'captures': captures,
      'inventorySha256': _inventoryDigest(captures),
    });
    final file = evidenceFile;
    final temporary = File('${file.path}.tmp');
    for (final candidate in [file, temporary]) {
      final type = await FileSystemEntity.type(
        candidate.path,
        followLinks: false,
      );
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.file) {
        throw StateError('shop_qa_loopback_receipt_inventory_invalid');
      }
    }
    if (await temporary.exists()) await temporary.delete();
    await temporary.writeAsString(encoded, flush: true);
    await temporary.rename(file.path);
  }

  static String _inventoryDigest(List<dynamic> captures) =>
      crypto.sha256.convert(utf8.encode(jsonEncode(captures))).toString();

  static void _requireSyntheticLoopbackScope(ShopRuntimeScope scope) {
    final capabilities = scope.capabilities;
    if (!scope.configuration.isSyntheticQa ||
        !capabilities.syntheticEvidence ||
        !capabilities.loopbackPrinter ||
        capabilities.networkPrinter ||
        capabilities.androidBluetoothPrinter) {
      throw StateError('shop_qa_loopback_receipt_scope_required');
    }
  }

  static String _receiptBindingDigest(ShopSaleReceipt receipt) => crypto.sha256
      .convert(
        utf8.encode(
          jsonEncode(<String, Object?>{
            'contract': contract,
            'id': receipt.id,
            'operationId': receipt.operationId,
            'totalMmk': receipt.totalMmk,
            'createdAtMillis': receipt.createdAtMillis,
            'paymentMethod': receipt.paymentMethod,
            'cashTenderedMmk': receipt.cashTenderedMmk,
            'lines': [
              for (final line in receipt.lines)
                <String, Object?>{
                  'id': line.id,
                  'productId': line.productId,
                  'productName': line.productName,
                  'unitPriceMmk': line.unitPriceMmk,
                  'quantity': line.quantity,
                  'lineTotalMmk': line.lineTotalMmk,
                },
            ],
            'member': switch (receipt.member) {
              null => null,
              final member => <String, Object>{
                'memberId': member.memberId,
                'displayCode': member.displayCode,
                'cardRevision': member.cardRevision,
                'associatedAtMillis': member.associatedAtMillis,
              },
            },
          }),
        ),
      )
      .toString();

  static Map<String, Object> _recordJson(ShopQaLoopbackReceiptCapture record) =>
      <String, Object>{
        'contract': contract,
        'receiptBindingSha256': record.receiptBindingSha256,
        'renderedReceiptSha256': record.renderedReceiptSha256,
        'language': record.language,
        'captureCount': record.captureCount,
      };

  static ShopQaLoopbackReceiptCapture _decodeRecord(String encoded) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(encoded);
    } catch (_) {
      throw StateError('shop_qa_loopback_receipt_record_invalid');
    }
    if (decoded is! Map<String, dynamic> ||
        decoded.keys.toSet().difference(const {
          'contract',
          'receiptBindingSha256',
          'renderedReceiptSha256',
          'language',
          'captureCount',
        }).isNotEmpty ||
        decoded.length != 5 ||
        decoded['contract'] != contract ||
        decoded['receiptBindingSha256'] is! String ||
        decoded['renderedReceiptSha256'] is! String ||
        !const {'en', 'my'}.contains(decoded['language']) ||
        decoded['captureCount'] is! int ||
        !(RegExp(r'^[a-f0-9]{64}$')
            .hasMatch(decoded['receiptBindingSha256'] as String)) ||
        !(RegExp(r'^[a-f0-9]{64}$')
            .hasMatch(decoded['renderedReceiptSha256'] as String)) ||
        (decoded['captureCount'] as int) < 1) {
      throw StateError('shop_qa_loopback_receipt_record_invalid');
    }
    return ShopQaLoopbackReceiptCapture(
      receiptBindingSha256: decoded['receiptBindingSha256'] as String,
      renderedReceiptSha256: decoded['renderedReceiptSha256'] as String,
      language: decoded['language'] as String,
      captureCount: decoded['captureCount'] as int,
    );
  }
}

enum SavedReceiptPrintPurpose { initial, reprint }

enum SavedReceiptPrintResult {
  sent,
  cancelled,
  printerUnavailable,
  printerBusy,
  alreadyInFlight,
  saleUnavailable,
  saleReversed,
  verificationFailed,
  ambiguous,
}

typedef SavedReceiptSender = Future<void> Function(ShopSaleReceipt receipt);

/// Serializes printer use across retained screens and receipt delivery by
/// persisted sale ID.
///
/// A saved-receipt reprint always needs explicit paper confirmation. An
/// initial delivery also needs confirmation if any earlier same-process send
/// reached the dispatch boundary, including an ambiguous attempt.
class SavedReceiptPrintCoordinator {
  SavedReceiptPrintCoordinator(this._database);

  final ShopDatabase _database;
  bool isBoundTo(ShopDatabase database) => identical(_database, database);
  final Set<String> _inFlightReceiptIds = <String>{};
  final Set<String> _dispatchReachedReceiptIds = <String>{};
  bool _printerOperationInFlight = false;

  Future<SavedReceiptPrintResult> printSavedReceipt({
    required String receiptId,
    required SavedReceiptPrintPurpose purpose,
    required Future<SavedReceiptSender?> Function() resolveTrustedSender,
    required Future<bool> Function() confirmPaper,
  }) async {
    final cleanReceiptId = receiptId.trim();
    if (cleanReceiptId.isEmpty) {
      return SavedReceiptPrintResult.saleUnavailable;
    }
    if (_inFlightReceiptIds.contains(cleanReceiptId)) {
      return SavedReceiptPrintResult.alreadyInFlight;
    }
    // A timed-out UI wait does not cancel its underlying sender. Keep other
    // receipts off that printer until the original operation really ends.
    if (_printerOperationInFlight) {
      return SavedReceiptPrintResult.printerBusy;
    }
    _inFlightReceiptIds.add(cleanReceiptId);
    _printerOperationInFlight = true;
    try {
      try {
        var sender = await resolveTrustedSender();
        if (sender == null) {
          return SavedReceiptPrintResult.printerUnavailable;
        }
        final confirmationRequired =
            purpose == SavedReceiptPrintPurpose.reprint ||
            _dispatchReachedReceiptIds.contains(cleanReceiptId);
        if (confirmationRequired && !await confirmPaper()) {
          return SavedReceiptPrintResult.cancelled;
        }

        // Resolve again after the warning: Wi-Fi range, Bluetooth pairing or
        // saved paper confirmation may have changed while paper was checked.
        if (confirmationRequired) {
          sender = await resolveTrustedSender();
          if (sender == null) {
            return SavedReceiptPrintResult.printerUnavailable;
          }
        }
        final trustedSender = sender;
        return await _database.withSaleReceiptOperation(
          cleanReceiptId,
          () async {
            final persisted = await _database.readSavedSaleReceipt(
              cleanReceiptId,
            );
            if (persisted == null) {
              return SavedReceiptPrintResult.saleUnavailable;
            }
            if (persisted.reversal != null) {
              return SavedReceiptPrintResult.saleReversed;
            }
            _dispatchReachedReceiptIds.add(cleanReceiptId);
            try {
              await trustedSender(persisted);
            } catch (_) {
              return SavedReceiptPrintResult.ambiguous;
            }
            return SavedReceiptPrintResult.sent;
          },
        );
      } catch (_) {
        return SavedReceiptPrintResult.verificationFailed;
      }
    } finally {
      _inFlightReceiptIds.remove(cleanReceiptId);
      _printerOperationInFlight = false;
    }
  }
}

/// A saved address alone never authorizes a reprint after Shop restarts.
/// Bluetooth also needs saved paper confirmation and a fresh pairing check;
/// Wi-Fi needs its current-session network and test proof.
class ReceiptReprintService {
  ReceiptReprintService({
    ReceiptPrinterSettings? settings,
    ReceiptPrintSender? send,
    ShopRuntimeScope? runtimeScope,
    bool testOnlyAllowMissingRuntimeScope = false,
    ShopQaLoopbackReceiptCaptureStore? qaLoopbackCaptureStore,
  }) : _settings =
           settings ??
           (runtimeScope?.capabilities.loopbackPrinter == true
               ? null
               : ReceiptPrinterSettings(runtimeScope: runtimeScope)),
       _send = send == null
           ? null
           : ((host, receipt, myanmar) => send(host, receipt, myanmar)),
       _runtimeScope = requireShopRuntimeScopeOrTestSeam(
         runtimeScope,
         testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
       ),
       _qaLoopbackCaptureStore =
           qaLoopbackCaptureStore ??
           (runtimeScope?.capabilities.loopbackPrinter == true
               ? ShopQaLoopbackReceiptCaptureStore.forRuntime(runtimeScope!)
               : null);

  final ShopRuntimeScope? _runtimeScope;
  final ReceiptPrinterSettings? _settings;
  final ReceiptPrintSender? _send;
  final ShopQaLoopbackReceiptCaptureStore? _qaLoopbackCaptureStore;

  Future<SavedReceiptSender?> resolveTrustedSender({
    required bool myanmar,
  }) async {
    final scope = _runtimeScope;
    if (scope?.capabilities.loopbackPrinter == true) {
      final captureStore = _qaLoopbackCaptureStore;
      if (captureStore == null) {
        throw StateError('shop_qa_loopback_receipt_store_unavailable');
      }
      captureStore.requireBoundTo(scope!);
      return (receipt) => captureStore.capture(receipt, myanmar: myanmar);
    }
    if (scope != null && !scope.capabilities.receiptPrinter) {
      throw StateError('shop_receipt_printer_unavailable');
    }
    final target = await _settings!.readTrustedPrinter();
    if (target == null) return null;
    return (receipt) async {
      final send = _send;
      if (send != null) {
        await send(target.senderIdentity, receipt, myanmar);
        return;
      }
      await ShopReceiptPrinter(
        runtimeScope: _runtimeScope,
        settings: _settings,
      ).printSale(target, receipt, myanmar: myanmar);
    };
  }

  /// Returns false when setup/retest is required; it never sends to a saved,
  /// unverified host. In production a true result means the print request was
  /// sent, not that paper output or payment status was confirmed. In the exact
  /// synthetic QA profile it means a redacted loopback capture was persisted;
  /// no physical printer is used.
  Future<bool> printIfTrusted(
    ShopSaleReceipt receipt, {
    required bool myanmar,
  }) async {
    final sender = await resolveTrustedSender(myanmar: myanmar);
    if (sender == null) return false;
    await sender(receipt);
    return true;
  }
}

List<String> shopReceiptTextLines(
  ShopSaleReceipt receipt, {
  required bool myanmar,
}) => [
  'SHOP',
  receipt.isService
      ? (myanmar ? 'ဝန်ဆောင်မှု ပြေစာ' : 'SERVICE RECEIPT')
      : (myanmar ? 'အရောင်းပြေစာ' : 'SALE RECEIPT'),
  '${myanmar ? 'အရောင်းအမှတ်' : 'Sale'} ${receipt.id}',
  _formatReceiptTimestamp(receipt.createdAtMillis),
  if (receipt.serviceBooking case final booking?) ...[
    "${myanmar ? 'ချိန်းဆိုမှု' : 'Booking'}: ${booking.id}",
    if (booking.label != null)
      "${myanmar ? 'အမည်' : 'Reference'}: ${booking.label}",
    "${myanmar ? 'ဝန်ထမ်း' : 'Staff'}: ${booking.staffName}",
    if (booking.roomName != null)
      "${myanmar ? 'အခန်း' : 'Room'}: ${booking.roomName}",
  ],
  '',
  for (final line in receipt.lines) ...[
    '${line.productName} x${line.quantity}',
    '${_formatMmk(line.unitPriceMmk)} MMK x ${line.quantity} = ${_formatMmk(line.lineTotalMmk)} MMK',
  ],
  '',
  '${myanmar ? 'စုစုပေါင်း' : 'TOTAL'}: ${_formatMmk(receipt.totalMmk)} MMK',
  '${myanmar ? 'ငွေပေးချေမှု' : 'Payment'}: ${_receiptPaymentName(receipt.paymentMethod, myanmar: myanmar)}',
  if (receipt.cashTenderedMmk != null)
    '${myanmar ? 'ပေးငွေ' : 'Cash received'}: ${_formatMmk(receipt.cashTenderedMmk!)} MMK',
  if (receipt.cashChangeMmk != null)
    '${myanmar ? 'ပြန်အမ်းငွေ' : 'Change'}: ${_formatMmk(receipt.cashChangeMmk!)} MMK',
];

String _receiptPaymentName(String method, {required bool myanmar}) =>
    switch (method) {
      'cash' => myanmar ? 'ငွေသား' : 'Cash',
      'kbzpay' => 'KBZPay',
      'wavepay' => 'WavePay',
      _ => method,
    };

Future<Ticket> buildShopReceiptTicket(
  ShopSaleReceipt receipt, {
  required bool myanmar,
  required ReceiptPaperWidth paperWidth,
  PaperSize? rasterPaperSize,
}) async {
  final ticket = await Ticket.create(rasterPaperSize ?? paperWidth.paperSize);
  final style = _receiptRasterStyle(myanmar);
  for (final line in shopReceiptTextLines(receipt, myanmar: myanmar)) {
    await ticket.textRaster(line, style: style);
  }
  _finishReceipt(ticket, paperWidth);
  return ticket;
}

TextStyle _receiptRasterStyle(bool myanmar) => TextStyle(
  fontSize: 24,
  fontFamily: myanmar ? 'NotoSansMyanmarUI' : 'Inter',
  fontFamilyFallback: myanmar
      ? const ['NotoSansMyanmar', 'Inter']
      : const ['NotoSansMyanmarUI', 'NotoSansMyanmar'],
);

const shopPrinterTestTextLines = <String>[
  'Shop',
  'Printer test',
  'ပရင်တာ စမ်းသပ်မှု',
];

String _formatMmk(int value) {
  final digits = value.toString();
  final output = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) output.write(',');
    output.write(digits[index]);
  }
  return output.toString();
}

String _formatReceiptTimestamp(int millis) {
  final value = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
  String two(int part) => part.toString().padLeft(2, '0');
  return '${value.year}-${two(value.month)}-${two(value.day)} '
      '${two(value.hour)}:${two(value.minute)}';
}

class Ipv4Subnet {
  const Ipv4Subnet({
    required this.network,
    required this.broadcast,
    required this.prefixLength,
    required this.localAddress,
  });

  final int network;
  final int broadcast;
  final int prefixLength;
  final int localAddress;

  factory Ipv4Subnet.fromAddress(String ip, String mask) {
    final local = _parseIpv4(ip);
    final subnetMask = _parseIpv4(mask);
    if (local == null || subnetMask == null || !_isPrivate(local)) {
      throw const FormatException('Connect to a private Wi-Fi network first.');
    }
    final bits = subnetMask.toRadixString(2).padLeft(32, '0');
    if (!RegExp(r'^1*0*$').hasMatch(bits)) {
      throw const FormatException('This Wi-Fi subnet mask is not supported.');
    }
    final prefix = !bits.contains('0') ? 32 : bits.indexOf('0');
    // Cap a user-initiated scan at 510 hosts; larger ranges need narrower scoping.
    if (prefix < 23 || prefix > 30) {
      throw const FormatException(
        'Printer search is limited to this Wi-Fi network (up to 510 devices).',
      );
    }
    final network = local & subnetMask;
    final broadcast = network | (~subnetMask & 0xffffffff);
    return Ipv4Subnet(
      network: network,
      broadcast: broadcast,
      prefixLength: prefix,
      localAddress: local,
    );
  }

  List<String> get hosts {
    final result = <String>[];
    for (var address = network + 1; address < broadcast; address++) {
      if (address != localAddress) result.add(_formatIpv4(address));
    }
    return result;
  }

  static bool isPrivateAddress(String value) {
    final address = _parseIpv4(value);
    return address != null && _isPrivate(address);
  }
}

class BluetoothPrinterCandidate {
  BluetoothPrinterCandidate._({
    required this.address,
    required this.displayName,
    required this._scanToken,
  });

  final String address;
  final String displayName;
  final Object _scanToken;

  String get label => displayName;
}

final class BluetoothPrinterNoLongerPaired implements Exception {
  const BluetoothPrinterNoLongerPaired();
}

final class _BluetoothTestedPrinter {
  const _BluetoothTestedPrinter({
    required this.address,
    required this.displayName,
    required this.paperWidth,
  });

  final String address;
  final String displayName;
  final ReceiptPaperWidth paperWidth;
}

enum BluetoothPrinterActivationResult { saved, paperNotConfirmed }

typedef BluetoothPairedDeviceProvider =
    Future<List<BluetoothPrinterDevice>> Function();
typedef BluetoothTicketSender = Future<void> Function(
  BluetoothPrinterDevice device,
  Ticket ticket,
);

/// Paired-only Android Bluetooth Classic printer setup.
///
/// Pairing remains an Android Settings action. Shop queries the already-bonded
/// set only after an explicit operator action, and a candidate remains usable
/// only until the next query replaces the scan token.
class BluetoothPrinterDiscoveryService {
  BluetoothPrinterDiscoveryService({
    BluetoothPairedDeviceProvider? pairedDeviceProvider,
    BluetoothTicketSender? sendTicket,
    ShopRuntimeScope? runtimeScope,
    bool testOnlyAllowMissingRuntimeScope = false,
  }) : _runtimeScope = requireShopRuntimeScopeOrTestSeam(
         runtimeScope,
         testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
       ),
       _pairedDeviceProvider =
           _requireBluetoothTestDependency(
             pairedDeviceProvider,
             testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
           ) ??
           (() => _readPairedBluetoothDevices(runtimeScope)),
       _sendTicket =
           _requireBluetoothTestDependency(
             sendTicket,
             testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
           ) ??
           ((device, ticket) =>
               _sendBluetoothTicket(runtimeScope, device, ticket));

  final ShopRuntimeScope? _runtimeScope;
  final BluetoothPairedDeviceProvider _pairedDeviceProvider;
  final BluetoothTicketSender _sendTicket;
  Object? _activeScanToken;
  Set<String> _activeAddresses = const {};

  Future<List<BluetoothPrinterCandidate>> scanPaired() async {
    final scope = _runtimeScope;
    if (scope != null) _requireAndroidBluetoothPrinter(scope);
    _activeScanToken = null;
    _activeAddresses = const {};

    final byAddress = <String, BluetoothPrinterCandidate>{};
    final token = Object();
    for (final device in await _pairedDeviceProvider()) {
      final address = _normalizeBluetoothAddress(device.address);
      if (address == null) continue;
      byAddress.putIfAbsent(
        address,
        () => BluetoothPrinterCandidate._(
          address: address,
          displayName: _safeBluetoothName(device.name, address),
          scanToken: token,
        ),
      );
    }
    final paired = byAddress.values.toList()
      ..sort((left, right) {
        final byName = left.displayName.compareTo(right.displayName);
        return byName == 0 ? left.address.compareTo(right.address) : byName;
      });
    _activeScanToken = token;
    _activeAddresses = paired.map((printer) => printer.address).toSet();
    return List<BluetoothPrinterCandidate>.unmodifiable(paired);
  }

  Future<BluetoothPrinterActivationResult> testAndAuthorizeForReceipts(
    BluetoothPrinterCandidate printer, {
    required ReceiptPrinterSettings settings,
    required Future<bool> Function() confirmPaperOutput,
    ReceiptPaperWidth paperWidth = ReceiptPaperWidth.mm80,
  }) async {
    if (!identical(printer._scanToken, _activeScanToken) ||
        !_activeAddresses.contains(printer.address)) {
      throw const FormatException(
        'Scan paired Bluetooth printers again before testing.',
      );
    }

    // A scan authorizes at most one test attempt. Consume it before the first
    // await so double taps and concurrent callers cannot send twice or replay a
    // successful test to mint trust later.
    _activeScanToken = null;
    _activeAddresses = const {};
    if (settings._coordinator._bluetoothRetestPending) {
      throw const PrinterSetupChanged();
    }
    final confirmationRevision = settings._coordinator._confirmationRevision;

    BluetoothPrinterDevice? pairedDevice;
    for (final device in await _pairedDeviceProvider()) {
      if (_normalizeBluetoothAddress(device.address) == printer.address) {
        pairedDevice = BluetoothPrinterDevice(
          name: _safeBluetoothName(device.name, printer.address),
          address: printer.address,
        );
        break;
      }
    }
    final currentPairedDevice = pairedDevice;
    if (currentPairedDevice == null) {
      throw const BluetoothPrinterNoLongerPaired();
    }

    final testedPrinter = _BluetoothTestedPrinter(
      address: printer.address,
      displayName: currentPairedDevice.name,
      paperWidth: paperWidth,
    );
    final ticket = await Ticket.create(paperWidth.paperSize);
    for (final line in shopPrinterTestTextLines) {
      await ticket.textRaster(line, style: _receiptRasterStyle(true));
    }
    _finishReceipt(ticket, paperWidth);
    await _sendTicket(currentPairedDevice, ticket);

    if (!await confirmPaperOutput()) {
      return BluetoothPrinterActivationResult.paperNotConfirmed;
    }
    await settings._saveConfirmedBluetooth(testedPrinter, confirmationRevision);
    return BluetoothPrinterActivationResult.saved;
  }
}

class NetworkPrinterCandidate {
  NetworkPrinterCandidate._({
    required this.host,
    required this.port,
    required this._scanToken,
  });

  final String host;
  final int port;
  final Object _scanToken;
  String get label => 'Network printer at $host';
}

typedef PrinterPortProbe = Future<bool> Function(String host, int port);
typedef WifiRangeProvider = Future<({String ip, String mask})> Function();

class PrinterScanResult {
  const PrinterScanResult({
    required this.localIp,
    required this.subnetMask,
    required this.printers,
    required this.cancelled,
  });

  final String localIp;
  final String subnetMask;
  final List<NetworkPrinterCandidate> printers;
  final bool cancelled;
}

class PrinterNetworkChanged implements Exception {
  const PrinterNetworkChanged();
}

class PrinterDiscoveryService {
  PrinterDiscoveryService({
    NetworkInfo? networkInfo,
    PrinterPortProbe? probe,
    WifiRangeProvider? rangeProvider,
    ShopRuntimeScope? runtimeScope,
    bool testOnlyAllowMissingRuntimeScope = false,
  }) : _runtimeScope = requireShopRuntimeScopeOrTestSeam(
         runtimeScope,
         testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
       ),
       _rangeProvider =
           rangeProvider ??
           _networkRangeProvider(
             networkInfo ?? _requireNetworkDetails(runtimeScope),
           ),
       _probe = probe ?? ((host, port) => _tcpProbe(runtimeScope, host, port));

  final ShopRuntimeScope? _runtimeScope;
  final WifiRangeProvider _rangeProvider;
  final PrinterPortProbe _probe;
  Object? _activeScanToken;
  ({String ip, String mask})? _activeScanRange;
  Set<String> _activePrinterHosts = const {};

  Future<({String ip, String mask})> currentWifiRange() async {
    final range = await _rangeProvider();
    Ipv4Subnet.fromAddress(range.ip, range.mask);
    return range;
  }

  Future<PrinterScanResult> scan({
    bool Function()? cancelled,
    int port = 9100,
    int maxConcurrent = 24,
  }) async {
    if (port != 9100 || maxConcurrent < 1 || maxConcurrent > 32) {
      throw ArgumentError('Only bounded ESC/POS port 9100 scans are allowed.');
    }
    _activeScanToken = null;
    _activeScanRange = null;
    _activePrinterHosts = const {};
    final range = await currentWifiRange();
    final hosts = Ipv4Subnet.fromAddress(range.ip, range.mask).hosts;
    final found = <NetworkPrinterCandidate>[];
    final scanToken = Object();
    for (var start = 0; start < hosts.length; start += maxConcurrent) {
      if (cancelled?.call() ?? false) break;
      await _ensureSameWifiRange(range);
      final end = start + maxConcurrent < hosts.length
          ? start + maxConcurrent
          : hosts.length;
      final batch = hosts.sublist(start, end);
      final probes = await Future.wait(
        batch.map((host) async {
          if (cancelled?.call() ?? false) return null;
          try {
            return await _probe(
              host,
              port,
            ).timeout(const Duration(milliseconds: 450));
          } catch (_) {
            return false;
          }
        }),
      );
      for (var index = 0; index < probes.length; index++) {
        if (probes[index] == true) {
          found.add(
            NetworkPrinterCandidate._(
              host: batch[index],
              port: port,
              scanToken: scanToken,
            ),
          );
        }
      }
      await _ensureSameWifiRange(range);
    }
    _activeScanToken = scanToken;
    _activeScanRange = range;
    _activePrinterHosts = found.map((printer) => printer.host).toSet();
    return PrinterScanResult(
      localIp: range.ip,
      subnetMask: range.mask,
      printers: List.unmodifiable(found),
      cancelled: cancelled?.call() ?? false,
    );
  }

  Future<void> sendTestReceipt(
    NetworkPrinterCandidate printer, {
    ReceiptPaperWidth paperWidth = ReceiptPaperWidth.mm80,
  }) async {
    if (!Ipv4Subnet.isPrivateAddress(printer.host) || printer.port != 9100) {
      throw const FormatException('Select a printer found on this Wi-Fi.');
    }
    if (!identical(printer._scanToken, _activeScanToken) ||
        !_activePrinterHosts.contains(printer.host)) {
      throw const FormatException(
        'Scan again and select a discovered printer.',
      );
    }
    final range = await currentWifiRange();
    final scannedRange = _activeScanRange;
    if (scannedRange == null ||
        range.ip != scannedRange.ip ||
        range.mask != scannedRange.mask) {
      throw const PrinterNetworkChanged();
    }
    final currentHosts = Ipv4Subnet.fromAddress(range.ip, range.mask).hosts;
    if (!currentHosts.contains(printer.host)) {
      throw const FormatException(
        'Printer is no longer on the current Wi-Fi network.',
      );
    }
    final manager = _requirePrinterTransport(_runtimeScope);
    try {
      await manager.connect(
        NetworkPrinterDevice(
          name: 'Shop printer test',
          host: printer.host,
          port: printer.port,
        ),
        timeout: const Duration(seconds: 5),
      );
      final ticket = await Ticket.create(paperWidth.paperSize);
      for (final line in shopPrinterTestTextLines) {
        await ticket.textRaster(line, style: _receiptRasterStyle(true));
      }
      _finishReceipt(ticket, paperWidth);
      await manager.printTicket(ticket);
      await manager.disconnect();
    } finally {
      await manager.dispose();
    }
  }

  Future<void> _ensureSameWifiRange(({String ip, String mask}) expected) async {
    final current = await currentWifiRange();
    if (current.ip != expected.ip || current.mask != expected.mask) {
      throw const PrinterNetworkChanged();
    }
  }
}

void _finishReceipt(Ticket ticket, ReceiptPaperWidth paperWidth) {
  ticket.separator();
  if (paperWidth.sendCutCommand) {
    ticket.cut();
  } else {
    ticket.feed(3);
  }
}

WifiRangeProvider _networkRangeProvider(NetworkInfo networkInfo) {
  return () async {
    final ip = await networkInfo.getWifiIP();
    final mask = await networkInfo.getWifiSubmask();
    if (ip == null || mask == null) {
      throw const FormatException(
        'Wi-Fi details are unavailable. Connect to the same Wi-Fi as the printer.',
      );
    }
    return (ip: ip, mask: mask);
  };
}

NetworkInfo _requireNetworkDetails(ShopRuntimeScope? runtimeScope) {
  final scope = runtimeScope;
  if (scope == null) throw StateError('shop_runtime_scope_required');
  if (!scope.capabilities.networkPrinter) {
    throw StateError('shop_network_printer_unavailable');
  }
  return NetworkInfo();
}

T? _requireBluetoothTestDependency<T>(
  T? dependency, {
  required bool testOnlyAllowMissingRuntimeScope,
}) {
  if (dependency != null && !testOnlyAllowMissingRuntimeScope) {
    throw StateError('bluetooth_printer_test_dependency_requires_test_seam');
  }
  return dependency;
}

Future<List<BluetoothPrinterDevice>> _readPairedBluetoothDevices(
  ShopRuntimeScope? runtimeScope,
) async {
  _requireAndroidBluetoothPrinter(runtimeScope);
  final connector = BluetoothConnector();
  try {
    return await connector.pairedDevices();
  } finally {
    await connector.dispose();
  }
}

Future<void> _sendBluetoothTicket(
  ShopRuntimeScope? runtimeScope,
  BluetoothPrinterDevice device,
  Ticket ticket,
) async {
  _requireAndroidBluetoothPrinter(runtimeScope);
  final manager = _requirePrinterTransport(runtimeScope, device);
  try {
    await manager.connect(device, timeout: const Duration(seconds: 5));
    await manager.printTicket(ticket);
    await manager.disconnect();
  } finally {
    await manager.dispose();
  }
}

void _requireAndroidBluetoothPrinter(ShopRuntimeScope? runtimeScope) {
  final scope = runtimeScope;
  if (scope == null) throw StateError('shop_runtime_scope_required');
  if (!scope.capabilities.androidBluetoothPrinter || !Platform.isAndroid) {
    throw StateError('shop_android_bluetooth_printer_unavailable');
  }
}

PrinterManager _requirePrinterTransport(
  ShopRuntimeScope? runtimeScope, [
  PrinterDevice? device,
]) {
  final scope = runtimeScope;
  if (scope == null) throw StateError('shop_runtime_scope_required');
  if (device is BluetoothPrinterDevice) {
    _requireAndroidBluetoothPrinter(scope);
  } else {
    if (device != null && device is! NetworkPrinterDevice) {
      throw StateError('shop_printer_transport_unavailable');
    }
    if (!scope.capabilities.networkPrinter) {
      throw StateError('shop_network_printer_unavailable');
    }
  }
  return PrinterManager();
}

String? _normalizeBluetoothAddress(String? value) {
  final clean = value?.trim().toUpperCase();
  if (clean == null ||
      !RegExp(r'^(?:[0-9A-F]{2}:){5}[0-9A-F]{2}$').hasMatch(clean)) {
    return null;
  }
  return clean;
}

const shopUnnamedBluetoothPrinterName = 'Paired printer';

String _safeBluetoothName(String? value, String address) {
  final clean = value
      ?.replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');
  if (clean == null ||
      clean.isEmpty ||
      clean.length > 80 ||
      clean.toUpperCase().contains(address) ||
      RegExp(r'(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}').hasMatch(clean)) {
    return shopUnnamedBluetoothPrinterName;
  }
  return clean;
}

Future<bool> _tcpProbe(
  ShopRuntimeScope? runtimeScope,
  String host,
  int port,
) async {
  final scope = runtimeScope;
  if (scope == null) throw StateError('shop_runtime_scope_required');
  if (!scope.capabilities.networkPrinter) {
    throw StateError('shop_network_printer_unavailable');
  }
  Socket? socket;
  try {
    socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(milliseconds: 450),
    );
    return true;
  } on SocketException {
    return false;
  } on TimeoutException {
    return false;
  } finally {
    socket?.destroy();
  }
}

int? _parseIpv4(String value) {
  final parts = value.split('.');
  if (parts.length != 4) return null;
  var result = 0;
  for (final part in parts) {
    final octet = int.tryParse(part);
    if (octet == null || octet < 0 || octet > 255) return null;
    result = (result << 8) | octet;
  }
  return result;
}

String _formatIpv4(int value) {
  return [
    (value >> 24) & 0xff,
    (value >> 16) & 0xff,
    (value >> 8) & 0xff,
    value & 0xff,
  ].join('.');
}

bool _isPrivate(int value) {
  final first = (value >> 24) & 0xff;
  final second = (value >> 16) & 0xff;
  return first == 10 ||
      (first == 172 && second >= 16 && second <= 31) ||
      (first == 192 && second == 168);
}
