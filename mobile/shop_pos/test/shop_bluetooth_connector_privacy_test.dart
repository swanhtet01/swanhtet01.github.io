import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unified_esc_pos_printer/unified_esc_pos_printer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Bluetooth connection error does not reveal the device address',
    () async {
      const address = 'AA:BB:CC:DD:EE:41';
      const channel = MethodChannel(
        'com.elriztechnology.unified_esc_pos_printer/methods',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'requestPermissions':
            return true;
          case 'btConnect':
            throw PlatformException(
              code: 'CONNECTION_FAILED',
              message: 'Could not connect to $address',
              details: address,
            );
          case 'btDisconnect':
            return null;
          default:
            throw StateError('Unexpected Bluetooth method: ${call.method}');
        }
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });

      const device = BluetoothPrinterDevice(
        name: 'Counter printer',
        address: address,
      );
      expect(device.toString(), isNot(contains(address)));

      final connector = BluetoothConnector();
      try {
        await expectLater(
          connector.connect(device),
          throwsA(
            isA<PrinterConnectionException>().having(
              (error) => error.toString(),
              'safe error',
              allOf(contains('connection failed'), isNot(contains(address))),
            ),
          ),
        );
      } finally {
        await connector.dispose();
      }
    },
  );

  test('native connection timeout stays distinct and redacted', () async {
    const address = 'AA:BB:CC:DD:EE:42';
    const channel = MethodChannel(
      'com.elriztechnology.unified_esc_pos_printer/methods',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'requestPermissions':
          return true;
        case 'btConnect':
          throw PlatformException(
            code: 'CONNECTION_TIMEOUT',
            message: 'Timed out connecting to $address',
            details: address,
          );
        case 'btDisconnect':
          return null;
        default:
          throw StateError('Unexpected Bluetooth method: ${call.method}');
      }
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    final connector = BluetoothConnector();
    try {
      await expectLater(
        connector.connect(
          const BluetoothPrinterDevice(
            name: 'Counter printer',
            address: address,
          ),
        ),
        throwsA(
          isA<PrinterConnectionException>().having(
            (error) => error.toString(),
            'timeout without address',
            allOf(contains('timed out'), isNot(contains(address))),
          ),
        ),
      );
    } finally {
      await connector.dispose();
    }
  });

  test('permission contention completes and resets connector state', () async {
    const channel = MethodChannel(
      'com.elriztechnology.unified_esc_pos_printer/methods',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'requestPermissions') {
        throw PlatformException(
          code: 'PERMISSION_REQUEST_IN_PROGRESS',
          message: 'Another Bluetooth prompt is active',
        );
      }
      throw StateError('Unexpected Bluetooth method: ${call.method}');
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    final connector = BluetoothConnector();
    try {
      await expectLater(
        connector.connect(
          const BluetoothPrinterDevice(
            name: 'Counter printer',
            address: 'AA:BB:CC:DD:EE:43',
          ),
        ),
        throwsA(isA<PrinterPermissionException>()),
      );
      expect(connector.state, PrinterConnectionState.disconnected);
    } finally {
      await connector.dispose();
    }
  });
}
