import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supermega_shop/main.dart';
import 'package:supermega_shop/shop_cash_shift_screen.dart';
import 'package:supermega_shop/shop_database.dart';

import 'managed_staff_test_support.dart';

void main() {
  for (final width in [320.0, 390.0, 820.0, 1200.0]) {
    for (final myanmar in [false, true]) {
      testWidgets(
        'Today cash shift at ${width.toInt()}px ${myanmar ? 'MY' : 'EN'}',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = width == 320
              ? 1.5
              : 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final database = ShopDatabase(NativeDatabase.memory());
          try {
            await tester.pumpWidget(
              ShopApp(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://example.invalid',
                initialMyanmar: myanmar,
              ),
            );
            await tester.pumpAndSettle();
            expect(
              find.textContaining(
                myanmar
                    ? 'ငွေသားတာဝန်ချိန် မဖွင့်ထား'
                    : 'No cash shift is open',
              ),
              findsOneWidget,
            );
            final shiftAction = find.byTooltip(
              myanmar ? 'ငွေသားတာဝန်ချိန် စီမံရန်' : 'Manage cash shift',
            );
            expect(shiftAction, findsOneWidget);
            expect(
              tester.getSize(shiftAction).height,
              greaterThanOrEqualTo(44),
            );
            expect(tester.takeException(), isNull);
            if (width == 390) {
              await tester.tap(shiftAction);
              await tester.pumpAndSettle();
              expect(find.byType(ShopCashShiftScreen), findsOneWidget);
              expect(tester.takeException(), isNull);
            }
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            await database.close();
          }
        },
      );
    }
  }

  for (final myanmar in [false, true]) {
    testWidgets('Today reads an open shift in ${myanmar ? 'MY' : 'EN'}', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.attachAuthenticatedManagedWorkspace(
          const ShopAuthenticatedWorkspaceSelection(
            workspaceId: 'today-shift-widget',
            actorId: 'today-shift-owner',
          ),
        );
        await database.openManagedTestCashShift(
          operationId: 'today-open-shift',
          operatorLabel: 'May',
          openingFloatMmk: 5000,
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://example.invalid',
            initialMyanmar: myanmar,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            myanmar ? 'ငွေသားတာဝန်ချိန် ဖွင့်ထား' : 'Cash shift is open',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });
  }
}
