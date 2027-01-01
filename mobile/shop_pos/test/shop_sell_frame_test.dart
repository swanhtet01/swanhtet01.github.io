import 'dart:io';

import 'package:supermega_shop/shop_database.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supermega_shop/main.dart';
import 'package:supermega_shop/shop_runtime_profile.dart';
import 'package:supermega_shop/shop_runtime_scope.dart';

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

void main() {
  for (final width in [820.0, 1200.0]) {
    testWidgets('synthetic Today emits one Sell Flutter frame at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final root = await tester.runAsync(
        () => Directory.systemTemp.createTemp('sell-frame-'),
      );
      final scope = (await tester.runAsync(
        () async => _syntheticQaScope(
          await root!.createTemp(),
          await root.createTemp(),
        ),
      ))!;
      final db = ShopDatabase(NativeDatabase.memory());
      final old = debugPrint;
      var seen = 0;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message == 'SUPERMEGA_SHOP_SELL_FRAME_V1') seen++;
      };
      try {
        await tester.pumpWidget(
          ShopApp(
            database: db,
            authClient: null,
            apiBaseUrl: '',
            initialMyanmar: false,
            runtimeCapabilities: scope.capabilities,
            runtimeScope: scope,
            scopedPreferences: scope.preferences,
          ),
        );
        expect(seen, 1);
        await tester.pumpAndSettle();
        expect(find.text('Sell').hitTestable(), findsOneWidget);
        expect(seen, 1);
        await tester.pump(const Duration(milliseconds: 200));
        expect(seen, 1);
      } finally {
        debugPrint = old;
        await tester.pumpWidget(const SizedBox.shrink());
        await db.close();
        await tester.runAsync(() => root!.delete(recursive: true));
      }
    });
  }
}
