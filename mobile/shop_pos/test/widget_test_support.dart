import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supermega_shop/camera_barcode_scanner.dart';
import 'package:supermega_shop/connected_orders_screen.dart';
import 'package:supermega_shop/main.dart';
import 'package:supermega_shop/menu_import_screen.dart';
import 'package:supermega_shop/printer_setup_screen.dart';
import 'package:supermega_shop/printer_services.dart';
import 'package:supermega_shop/recent_sales_screen.dart';
import 'package:supermega_shop/shop_cafe_order_contract.dart';
import 'package:supermega_shop/shop_cafe_order_store.dart';
import 'package:supermega_shop/shop_copy.dart';
import 'package:supermega_shop/shop_cash_shift_screen.dart';
import 'package:supermega_shop/shop_correction_authorization_service.dart';
import 'package:supermega_shop/shop_database.dart';
import 'package:supermega_shop/shop_models.dart';
import 'package:supermega_shop/shop_runtime_profile.dart';
import 'package:supermega_shop/shop_runtime_scope.dart';
import 'package:supermega_shop/shop_staff_authorization.dart';
import 'package:supermega_shop/shop_today_screen.dart';
import 'package:supermega_shop/stock_screen.dart';
import 'package:supermega_shop/wallet_setup_screen.dart';
import 'package:unified_esc_pos_printer/unified_esc_pos_printer.dart';

import 'managed_staff_test_support.dart';

const _widgetCorrectionKeyId = 'shop-test-2026';
const _widgetCorrectionPublicKey =
    'A6EHv_POEL4dcN0Y50vAmWfk1jCbpQ1fHdyGZBJVMbg';
final _widgetCorrectionReceiptVerifier = ShopCorrectionReceiptVerifier({
  _widgetCorrectionKeyId: _widgetCorrectionPublicKey,
});

Future<List<FlutterErrorDetails>> _captureFlutterErrors(
  Future<void> Function() action,
) async {
  final previousOnError = FlutterError.onError;
  if (previousOnError == null) {
    throw StateError(
      'Flutter test error handler missing before layout capture',
    );
  }
  final reportedErrors = <FlutterErrorDetails>[];
  FlutterError.onError = (details) {
    reportedErrors.add(details);
    previousOnError(details);
  };
  try {
    await action();
  } finally {
    FlutterError.onError = previousOnError;
  }
  return reportedErrors;
}

String _boundedRenderOrigin(List<FlutterErrorDetails> reportedErrors) {
  final lines = reportedErrors
      .where(
        (details) =>
            details.exception.toString().contains('RenderFlex overflowed'),
      )
      .expand((details) {
        final lines = details.toString().split('\n');
        final heading = lines.indexWhere(
          (line) => line.contains('The relevant error-causing widget'),
        );
        return <String>[
          for (var index = 0; index < lines.length; index++)
            if ((heading >= 0 && index == heading + 1) ||
                lines[index].contains('creator:') ||
                lines[index].contains('The relevant error-causing widget') ||
                lines[index].contains('The specific RenderFlex') ||
                lines[index].contains('constraints:') ||
                lines[index].contains('size:'))
              lines[index],
        ];
      })
      .take(8)
      .map((line) => line.length > 500 ? line.substring(0, 500) : line)
      .join(' | ');
  return lines.isEmpty ? 'unavailable' : lines;
}

Finder _merchantQrSemantics(String provider) => find.byWidgetPredicate(
  (widget) =>
      widget is Semantics &&
      widget.properties.label == '$provider merchant QR' &&
      widget.properties.image == true,
  description: '$provider merchant QR semantic image',
);

void _usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _completeWidgetCashSale(
  WidgetTester tester, {
  required String productId,
  required bool myanmar,
}) async {
  await tester.tap(find.byKey(ValueKey('shop-catalog-row:$productId')));
  await tester.pumpAndSettle();
  await tester.tap(
    find.textContaining(myanmar ? 'အရောင်းစစ်ရန်' : 'Review sale'),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(myanmar ? 'ငွေသား' : 'Cash sale'));
  await tester.pumpAndSettle();
  if (find
      .text(myanmar ? 'ငွေသားရပြီလား။' : 'Cash received?')
      .evaluate()
      .isEmpty) {
    await tester.tap(find.text(myanmar ? 'ငွေသား' : 'Cash sale'));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text(myanmar ? 'အတည်ပြုရန်' : 'Complete sale'));
  await tester.pumpAndSettle();
}

Future<ShopRuntimeScope> _widgetProductionRuntimeScope(Directory root) {
  final configuration = ShopRuntimeConfiguration.resolve(
    runtimeProfile: 'production',
    qaProfile: '',
    buildIdentityProfile: 'production',
    buildIdentityQaProfile: '',
    platformIdentity: 'production-current',
  );
  return ShopRuntimeScope.resolve(
    ShopRuntimeProfile.production,
    configuration: configuration,
    documentsProvider: () async => root,
    temporaryProvider: () async => root,
    preferencesProvider: SharedPreferences.getInstance,
  );
}

Future<int> _settleStock(WidgetTester tester) => tester.pumpAndSettle(
  const Duration(milliseconds: 100),
  EnginePhase.sendSemanticsUpdate,
  const Duration(seconds: 5),
);

class _RecoverableStockDatabase extends ShopDatabase {
  _RecoverableStockDatabase() : super(NativeDatabase.memory());

  final firstProductStream = StreamController<List<ShopProduct>>.broadcast();
  int watchActiveProductsCalls = 0;

  @override
  Stream<List<ShopProduct>> watchActiveProducts() {
    watchActiveProductsCalls += 1;
    if (watchActiveProductsCalls == 1) return firstProductStream.stream;
    return super.watchActiveProducts();
  }
}

class _FailingScannerDraftDatabase extends ShopDatabase {
  _FailingScannerDraftDatabase() : super(NativeDatabase.memory());

  bool failNextDraftSave = true;
  int draftSaveAttempts = 0;

  @override
  Future<void> saveCounterSaleDraft({
    required String operationId,
    required Map<String, int> quantities,
  }) async {
    draftSaveAttempts += 1;
    if (failNextDraftSave) {
      failNextDraftSave = false;
      throw StateError('synthetic scanner draft persistence failure');
    }
    await super.saveCounterSaleDraft(
      operationId: operationId,
      quantities: quantities,
    );
  }
}

class _DelayedScannerDraftDatabase extends ShopDatabase {
  _DelayedScannerDraftDatabase() : super(NativeDatabase.memory());

  final draftSaveStarted = Completer<void>();
  final allowDraftSave = Completer<void>();

  @override
  Future<void> saveCounterSaleDraft({
    required String operationId,
    required Map<String, int> quantities,
  }) async {
    if (!draftSaveStarted.isCompleted) draftSaveStarted.complete();
    await allowDraftSave.future;
    await super.saveCounterSaleDraft(
      operationId: operationId,
      quantities: quantities,
    );
  }
}

class _MutablePrinterRange {
  var value = (ip: '192.168.20.10', mask: '255.255.255.248');

  Future<({String ip, String mask})> read() async => value;
}

class _PrinterSetupDiscoveryFake extends PrinterDiscoveryService {
  _PrinterSetupDiscoveryFake(this.range)
    : super(
        rangeProvider: range.read,
        probe: (host, port) async => host == '192.168.20.9',
        testOnlyAllowMissingRuntimeScope: true,
      );

  final _MutablePrinterRange range;
  int testReceiptsSent = 0;

  @override
  Future<void> sendTestReceipt(
    NetworkPrinterCandidate printer, {
    ReceiptPaperWidth paperWidth = ReceiptPaperWidth.mm80,
  }) async {
    testReceiptsSent += 1;
  }
}

class _RetainedReceiptScreensHarness extends StatefulWidget {
  const _RetainedReceiptScreensHarness({
    required this.database,
    required this.runtimeScope,
    required this.settings,
    required this.sender,
    required this.myanmar,
    this.staffContext = const ShopStaffCommandContext.unavailable(),
    super.key,
  });

  final ShopDatabase database;
  final ShopRuntimeScope runtimeScope;
  final ReceiptPrinterSettings settings;
  final ReceiptPrintSender sender;
  final bool myanmar;
  final ShopStaffCommandContext staffContext;

  @override
  State<_RetainedReceiptScreensHarness> createState() =>
      _RetainedReceiptScreensHarnessState();
}

class _RetainedReceiptScreensHarnessState
    extends State<_RetainedReceiptScreensHarness> {
  late final SavedReceiptPrintCoordinator _coordinator =
      SavedReceiptPrintCoordinator(widget.database);
  var _screen = 0;
  var _salesRefresh = 0;
  var _savedReceiptRequest = 0;
  ShopSaleReceipt? _savedReceipt;

  void showCounter() => setState(() => _screen = 0);

  void showSales([ShopSaleReceipt? receipt]) {
    setState(() {
      _screen = 1;
      _salesRefresh += 1;
      if (receipt != null) {
        _savedReceipt = receipt;
        _savedReceiptRequest += 1;
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: IndexedStack(
      index: _screen,
      children: [
        ShopHome(
          database: widget.database,
          authClient: null,
          apiBaseUrl: 'https://example.invalid',
          myanmar: widget.myanmar,
          onLanguageChanged: (_) {},
          onSales: showSales,
          onSavedReceipt: showSales,
          runtimeCapabilities: widget.runtimeScope.capabilities,
          runtimeScope: widget.runtimeScope,
          receiptPrinterSettings: widget.settings,
          receiptPrintSender: widget.sender,
          savedReceiptPrintCoordinator: _coordinator,
          embeddedTaskShell: true,
          staffContext: widget.staffContext,
        ),
        RecentSalesScreen(
          database: widget.database,
          myanmar: widget.myanmar,
          runtimeScope: widget.runtimeScope,
          reprintService: ReceiptReprintService(
            settings: widget.settings,
            send: widget.sender,
            runtimeScope: widget.runtimeScope,
          ),
          savedReceiptPrintCoordinator: _coordinator,
          refreshToken: _salesRefresh,
          savedReceiptToOpen: _savedReceipt,
          savedReceiptRequest: _savedReceiptRequest,
          embeddedTaskShell: true,
        ),
      ],
    ),
  );
}

enum WidgetTestPartition { shellAndRecovery, checkoutFirst, checkoutSecond }

void registerWidgetTests(WidgetTestPartition partition) {
  if (partition == WidgetTestPartition.shellAndRecovery) {
    testWidgets(
      'task rail keeps every destination reachable at the cash-dialog height',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(190, 92);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;

        for (final myanmar in [false, true]) {
          var selectedIndex = -1;
          await tester.pumpWidget(
            MaterialApp(
              home: SizedBox(
                width: 190,
                height: 92,
                child: ShopTaskRail(
                  myanmar: myanmar,
                  extended: true,
                  selectedIndex: 1,
                  onDestinationSelected: (index) => selectedIndex = index,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          final navigation = find.byType(NavigationRail);
          expect(navigation, findsOneWidget);
          expect(tester.widget<NavigationRail>(navigation).scrollable, isTrue);
          final settings = find.text(myanmar ? 'ဆက်တင်များ' : 'Settings');
          await tester.scrollUntilVisible(
            settings,
            72,
            scrollable: find.descendant(
              of: navigation,
              matching: find.byType(Scrollable),
            ),
          );
          expect(settings.hitTestable(), findsOneWidget);
          await tester.tap(settings);
          await tester.pump();
          expect(selectedIndex, 4);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets('managed staff context reaches stock and shift commands', (
      tester,
    ) async {
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'staff-tea',
          name: 'Tea',
          priceMmk: 1000,
          openingStock: 5,
        );
        await database.attachAuthenticatedManagedWorkspace(
          const ShopAuthenticatedWorkspaceSelection(
            workspaceId: 'workspace-staff-ui',
            actorId: 'owner-staff-ui',
          ),
        );
        final staffContext = ShopStaffCommandContext.active(
          actorId: 'owner-staff-ui',
          authorizer: await managedOwnerTestAuthorizer(database),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: StockScreen(
              database: database,
              myanmar: false,
              staffContext: staffContext,
            ),
          ),
        );
        await _settleStock(tester);
        await tester.tap(find.byKey(const ValueKey('stock-update-staff-tea')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('stock-change-quantity')),
          '2',
        );
        await tester.tap(find.text('Save stock'));
        await tester.pumpAndSettle();
        expect((await database.readActiveProducts()).single.onHand, 7);

        await tester.pumpWidget(
          MaterialApp(
            home: ShopCashShiftScreen(
              database: database,
              myanmar: false,
              testOnlyAllowMissingRuntimeScope: true,
              staffContext: staffContext,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'Owner');
        await tester.enterText(
          find.byKey(const ValueKey('shop-shift-opening-cash')),
          '10000',
        );
        await tester.tap(find.text('Start shift'));
        await tester.pumpAndSettle();
        expect(await database.readOpenCashShift(), isNotNull);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await database.close();
      }
    });

    testWidgets(
      'Stock retry resubscribes without losing search or changing data',
      (tester) async {
        _usePhoneViewport(tester);
        final database = _RecoverableStockDatabase();
        try {
          await database.addProduct(
            id: 'rice-retry',
            name: 'Rice',
            priceMmk: 12000,
            openingStock: 8,
          );
          await database.addProduct(
            id: 'tea-retry',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 4,
          );
          await tester.pumpWidget(
            MaterialApp(home: StockScreen(database: database, myanmar: false)),
          );
          await tester.pump();
          database.firstProductStream.add(await database.readActiveProducts());
          await _settleStock(tester);
          await tester.enterText(
            find.byKey(const ValueKey('stock-search')),
            'Rice',
          );
          await tester.pump();
          expect(find.text('Rice'), findsNWidgets(2));
          expect(find.text('Tea'), findsNothing);

          final productsBefore = await database.readActiveProducts();
          final movementsBefore = await database.countStockMovements();
          final outboxBefore = await database.countOutboxOperations();
          database.firstProductStream.addError(
            StateError('synthetic stream loss'),
          );
          await tester.pump();
          expect(find.text('Could not load stock. Try again.'), findsOneWidget);

          await tester.tap(find.byKey(const ValueKey('stock-retry-products')));
          await _settleStock(tester);
          expect(database.watchActiveProductsCalls, 2);
          expect(
            tester
                .widget<TextField>(find.byKey(const ValueKey('stock-search')))
                .controller!
                .text,
            'Rice',
          );
          expect(find.text('Rice'), findsNWidgets(2));
          expect(find.text('Tea'), findsNothing);
          expect(await database.readActiveProducts(), productsBefore);
          expect(await database.countStockMovements(), movementsBefore);
          expect(await database.countOutboxOperations(), outboxBefore);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.firstProductStream.close();
          await database.close();
        }
      },
    );

    testWidgets('Stock retry is localized in Myanmar', (tester) async {
      _usePhoneViewport(tester);
      final database = _RecoverableStockDatabase();
      try {
        await tester.pumpWidget(
          MaterialApp(home: StockScreen(database: database, myanmar: true)),
        );
        await tester.pump();
        database.firstProductStream.addError(
          StateError('synthetic stream loss'),
        );
        await tester.pump();
        expect(
          find.text('လက်ကျန်စာရင်း မဖွင့်နိုင်ပါ။ ထပ်ကြိုးစားပါ။'),
          findsOneWidget,
        );
        expect(find.text('လက်ကျန်ပြန်ဖွင့်ရန်'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('stock-retry-products')));
        await _settleStock(tester);
        expect(database.watchActiveProductsCalls, 2);
        expect(find.text('ကုန်ပစ္စည်း မရှိသေးပါ'), findsOneWidget);
        expect(await database.countStockMovements(), 0);
        expect(await database.countOutboxOperations(), 0);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.firstProductStream.close();
        await database.close();
      }
    });

    test(
      'ShopHome injected callbacks require an explicit missing-scope seam',
      () {
        final database = ShopDatabase(NativeDatabase.memory());
        addTearDown(database.close);

        expect(
          () => ShopHome(
            database: database,
            authClient: null,
            apiBaseUrl: 'https://example.invalid',
            myanmar: false,
            onLanguageChanged: (_) {},
            runtimeCapabilities: ShopRuntimeCapabilities.production,
            cameraViewBuilder: (_, _, _) => const SizedBox(),
            receiptPrintSender: (_, _, _) async {},
          ),
          throwsStateError,
        );
      },
    );

    testWidgets('an injected camera view cannot bypass a missing scope', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: CameraBarcodeScanner(
            myanmar: false,
            cameraViewBuilder: (_, _, _) => const SizedBox(),
          ),
        ),
      );

      expect(tester.takeException(), isA<StateError>());
    });

    test('every routed capability screen rejects a missing runtime scope', () {
      final database = ShopDatabase(NativeDatabase.memory());
      addTearDown(database.close);

      final constructors = <Widget Function()>[
        () => ShopApp(
          database: database,
          authClient: null,
          apiBaseUrl: 'https://example.invalid',
          initialMyanmar: false,
        ),
        () => ShopSettingsScreen(
          database: database,
          myanmar: false,
          onLanguageChanged: (_) {},
        ),
        () => ConnectedOrdersScreen(
          myanmar: false,
          authClient: null,
          apiBaseUrl: 'https://example.invalid',
        ),
        () => MenuImportScreen(
          database: database,
          authClient: null,
          apiBaseUrl: 'https://example.invalid',
          myanmar: false,
        ),
        () => PrinterSetupScreen(myanmar: false),
        () => RecentSalesScreen(database: database, myanmar: false),
      ];

      for (final construct in constructors) {
        expect(construct, throwsStateError);
      }
    });

    for (final myanmar in [false, true]) {
      testWidgets(
        'cashier holds and reopens a local sale in ${myanmar ? 'MY' : 'EN'}',
        (tester) async {
          _usePhoneViewport(tester);
          final database = ShopDatabase(NativeDatabase.memory());
          try {
            await database.addProduct(
              id: 'tea',
              name: 'Tea',
              priceMmk: 2500,
              openingStock: 3,
            );
            await tester.pumpWidget(
              MaterialApp(
                home: ShopHome(
                  testOnlyAllowMissingRuntimeScope: true,
                  database: database,
                  authClient: null,
                  apiBaseUrl: 'https://example.invalid',
                  myanmar: myanmar,
                  onLanguageChanged: (_) {},
                ),
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const ValueKey('shop-catalog-row:tea')),
            );
            await tester.pumpAndSettle();
            final original = await database.readCounterSaleDraft();
            expect(original?.quantities, {'tea': 1});
            await tester.tap(
              find.textContaining(myanmar ? 'အရောင်းစစ်ရန်' : 'Review sale'),
            );
            await tester.pumpAndSettle();
            expect(
              find.text(myanmar ? 'အရောင်း ခဏသိမ်း' : 'Hold sale'),
              findsOneWidget,
            );
            await tester.ensureVisible(
              find.byKey(const ValueKey('shop-hold-sale')),
            );
            await tester.tap(find.byKey(const ValueKey('shop-hold-sale')));
            await tester.pumpAndSettle();
            await tester.enterText(
              find.byKey(const ValueKey('shop-held-sale-name')),
              'Customer A',
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const ValueKey('shop-held-sale-confirm')),
            );
            await tester.pumpAndSettle();
            expect(await database.readCounterSaleDraft(), isNull);
            expect(
              (await database.readHeldSaleTickets()).single.draft.operationId,
              original!.operationId,
            );
            expect((await database.readActiveProducts()).single.onHand, 3);
            expect(await database.countSales(), 0);

            await tester.tap(
              find.byKey(const ValueKey('shop-held-sales-open')),
            );
            await tester.pumpAndSettle();
            expect(find.textContaining('Customer A'), findsOneWidget);
            final ticket = (await database.readHeldSaleTickets()).single;
            expect(
              (tester
                          .widget<ListTile>(
                            find.byKey(
                              ValueKey('shop-held-reopen:${ticket.id}'),
                            ),
                          )
                          .subtitle!
                      as Text)
                  .data,
              contains(shopMmk(2500, myanmar: myanmar)),
            );
            await tester.tap(
              find.byKey(ValueKey('shop-held-reopen:${ticket.id}')),
            );
            await tester.pumpAndSettle();
            expect(
              (await database.readCounterSaleDraft())?.operationId,
              original.operationId,
            );
            expect(await database.readHeldSaleTickets(), isEmpty);
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            await database.close();
          }
        },
      );
    }

    for (final myanmar in [false, true]) {
      testWidgets(
        'category navigation preserves the ${myanmar ? 'MY' : 'EN'} sale and combines with search',
        (tester) async {
          _usePhoneViewport(tester);
          final database = ShopDatabase(NativeDatabase.memory());
          try {
            await database.addProduct(
              id: 'tea',
              name: 'Tea',
              category: 'Drink',
              priceMmk: 2500,
              openingStock: 4,
            );
            await database.addProduct(
              id: 'juice',
              name: 'Juice',
              category: 'Drink',
              priceMmk: 3000,
              openingStock: 3,
            );
            await database.addProduct(
              id: 'rice',
              name: 'Rice',
              category: 'Food',
              barcode: '0098765432105',
              priceMmk: 12000,
              openingStock: 5,
            );
            await database.addProduct(
              id: 'other',
              name: 'Other',
              category: myanmar ? 'အားလုံး' : 'All',
              priceMmk: 500,
              openingStock: 2,
            );
            await tester.pumpWidget(
              ShopApp(
                testOnlyAllowMissingRuntimeScope: true,
                initialCounter: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://app.supermega.dev',
                initialMyanmar: myanmar,
              ),
            );
            await tester.pumpAndSettle();

            expect(
              find.byKey(const ValueKey('shop-category-filters')),
              findsOneWidget,
            );
            final categoryScroller = find.descendant(
              of: find.byKey(const ValueKey('shop-category-filters')),
              matching: find.byType(Scrollable),
            );
            expect(find.text(myanmar ? 'အားလုံး' : 'All'), findsOneWidget);
            expect(
              tester
                  .getSize(
                    find.byKey(const ValueKey('shop-category-filter:all')),
                  )
                  .height,
              greaterThanOrEqualTo(48),
            );
            final namedAllKey = ValueKey(
              'shop-category-filter:value:${myanmar ? 'အားလုံး' : 'all'}',
            );
            await tester.scrollUntilVisible(
              find.byKey(namedAllKey),
              120,
              scrollable: categoryScroller,
            );
            await tester.pump();
            expect(
              find.text(myanmar ? 'အားလုံး · အမျိုးအစား' : 'All · category'),
              findsOneWidget,
            );
            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('shop-category-filter:value:drink')),
              -120,
              scrollable: categoryScroller,
            );
            await tester.pump();
            expect(find.text('Drink'), findsOneWidget);
            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('shop-category-filter:value:food')),
              120,
              scrollable: categoryScroller,
            );
            await tester.pump();
            expect(find.text('Food'), findsOneWidget);

            await tester.tap(
              find.byKey(const ValueKey('shop-catalog-row:tea')),
            );
            await tester.pumpAndSettle();
            expect((await database.readCounterSaleDraft())?.quantities, const {
              'tea': 1,
            });

            await tester.tap(
              find.byKey(const ValueKey('shop-category-filter:value:food')),
            );
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-catalog-row:rice')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('shop-catalog-row:tea')),
              findsNothing,
            );
            expect(
              find.byKey(const ValueKey('shop-catalog-row:juice')),
              findsNothing,
            );
            expect((await database.readCounterSaleDraft())?.quantities, const {
              'tea': 1,
            });
            expect(await database.countSales(), 0);
            expect(
              (await database.readActiveProducts())
                  .map((product) => product.onHand)
                  .toList(),
              unorderedEquals([4, 3, 5, 2]),
            );

            final search = find.byKey(const ValueKey('shop-sale-search-field'));
            await tester.enterText(search, 'rice');
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-catalog-row:rice')),
              findsOneWidget,
            );

            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('shop-category-filter:value:drink')),
              -120,
              scrollable: categoryScroller,
            );
            await tester.tap(
              find.byKey(const ValueKey('shop-category-filter:value:drink')),
            );
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-catalog-row:rice')),
              findsNothing,
            );
            expect(
              find.byKey(const ValueKey('shop-catalog-row:tea')),
              findsNothing,
            );
            expect(
              find.text(
                myanmar
                    ? 'ကိုက်ညီသောပစ္စည်းကို လက်ရှိစစ်ထုတ်မှုက ဖျောက်ထားပါသည်။'
                    : 'A matching product is hidden by the current filter.',
              ),
              findsOneWidget,
            );
            expect(
              find.text(
                myanmar ? 'ကိုက်ညီသောပစ္စည်း မတွေ့ပါ' : 'No matching products',
              ),
              findsNothing,
            );
            expect(
              find.byKey(const ValueKey('shop-add-search-result')),
              findsNothing,
            );
            final showAll = find.byKey(
              const ValueKey('shop-show-all-search-matches'),
            );
            expect(showAll, findsOneWidget);
            expect(tester.getSize(showAll).height, greaterThanOrEqualTo(48));
            await tester.tap(showAll);
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-catalog-row:rice')),
              findsOneWidget,
            );

            await tester.tap(
              find.byKey(const ValueKey('shop-category-filter:value:drink')),
            );
            await tester.enterText(search, '0098765432105');
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-add-search-result')),
              findsNothing,
            );
            expect(
              find.byKey(const ValueKey('shop-show-all-search-matches')),
              findsOneWidget,
            );
            expect(
              find.text(
                myanmar ? 'ကိုက်ညီသောပစ္စည်း မတွေ့ပါ' : 'No matching products',
              ),
              findsNothing,
            );
            await tester.tap(
              find.byKey(const ValueKey('shop-show-all-search-matches')),
            );
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-catalog-row:rice')),
              findsOneWidget,
            );

            await tester.tap(
              find.byKey(const ValueKey('shop-category-filter:value:drink')),
            );

            await tester.enterText(search, '');
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-catalog-row:tea')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('shop-catalog-row:juice')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('shop-catalog-row:rice')),
              findsNothing,
            );

            await tester.drag(
              find.byKey(const ValueKey('shop-category-filters')),
              const Offset(1000, 0),
            );
            await tester.pump();
            await tester.tap(
              find.byKey(const ValueKey('shop-category-filter:all')),
            );
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-catalog-row:tea')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('shop-catalog-row:juice')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('shop-catalog-row:rice')),
              findsOneWidget,
            );
            expect((await database.readCounterSaleDraft())?.quantities, const {
              'tea': 1,
            });
            expect(await database.countSales(), 0);
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            await database.close();
          }
        },
      );
    }

    for (final myanmar in [false, true]) {
      testWidgets(
        'catalog favorites persist and filter the ${myanmar ? 'MY' : 'EN'} counter without changing stock',
        (tester) async {
          _usePhoneViewport(tester);
          SharedPreferences.setMockInitialValues({});
          final preferences = await SharedPreferences.getInstance();
          final scopedPreferences = ShopScopedPreferences(
            preferences,
            ShopPreferenceKeys.production,
          );
          final database = ShopDatabase(NativeDatabase.memory());
          try {
            await database.addProduct(
              id: 'tea',
              name: 'Tea',
              category: 'Drink',
              barcode: '0012345678905',
              priceMmk: 2500,
              openingStock: 4,
            );
            await database.addProduct(
              id: 'rice',
              name: 'Rice',
              category: 'Food',
              priceMmk: 12000,
              openingStock: 5,
            );
            Future<void> pumpCounter() => tester.pumpWidget(
              ShopApp(
                testOnlyAllowMissingRuntimeScope: true,
                initialCounter: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://app.supermega.dev',
                initialMyanmar: myanmar,
                scopedPreferences: scopedPreferences,
              ),
            );

            await pumpCounter();
            await tester.pumpAndSettle();
            final favorite = find.byKey(
              const ValueKey('shop-catalog-favorite:tea'),
            );
            expect(favorite, findsOneWidget);
            expect(
              tester.getSize(favorite).shortestSide,
              greaterThanOrEqualTo(48),
            );
            await tester.tap(favorite);
            await tester.pumpAndSettle();
            expect(
              preferences.getStringList(
                ShopPreferenceKeys.production.favoriteProductIds,
              ),
              const ['tea'],
            );

            final filter = find.byKey(
              const ValueKey('shop-category-filter:favorites'),
            );
            expect(filter, findsOneWidget);
            expect(
              find.text(myanmar ? 'အကြိုက်ဆုံး' : 'Favorites'),
              findsOneWidget,
            );
            await tester.tap(filter);
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-catalog-row:tea')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('shop-catalog-row:rice')),
              findsNothing,
            );
            final search = find.byKey(const ValueKey('shop-sale-search-field'));
            await tester.enterText(search, 'rice');
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-add-search-result')),
              findsNothing,
            );
            expect(
              find.byKey(const ValueKey('shop-show-all-search-matches')),
              findsOneWidget,
            );
            await tester.tap(
              find.byKey(const ValueKey('shop-show-all-search-matches')),
            );
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-catalog-row:rice')),
              findsOneWidget,
            );

            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
            await pumpCounter();
            await tester.pumpAndSettle();
            await tester.tap(filter);
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-catalog-row:tea')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('shop-catalog-row:rice')),
              findsNothing,
            );
            expect(await database.countSales(), 0);
            expect(
              (await database.readActiveProducts()).map(
                (product) => (product.id, product.onHand),
              ),
              unorderedEquals([('tea', 4), ('rice', 5)]),
            );
            expect(await database.readCounterSaleDraft(), isNull);
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            await database.close();
          }
        },
      );
    }

    for (final myanmar in [false, true]) {
      testWidgets(
        'tablet quick picks add a pinned product through the guarded sale path in ${myanmar ? 'MY' : 'EN'}',
        (tester) async {
          tester.view.physicalSize = const Size(820, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          SharedPreferences.setMockInitialValues({});
          final preferences = await SharedPreferences.getInstance();
          final scopedPreferences = ShopScopedPreferences(
            preferences,
            ShopPreferenceKeys.production,
          );
          final database = ShopDatabase(NativeDatabase.memory());
          try {
            await database.addProduct(
              id: 'tea',
              name: 'Tea',
              category: 'Drink',
              priceMmk: 2500,
              openingStock: 4,
            );
            await database.addProduct(
              id: 'rice',
              name: 'Rice',
              category: 'Food',
              priceMmk: 12000,
              openingStock: 5,
            );
            await tester.pumpWidget(
              ShopApp(
                testOnlyAllowMissingRuntimeScope: true,
                initialCounter: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://app.supermega.dev',
                initialMyanmar: myanmar,
                scopedPreferences: scopedPreferences,
              ),
            );
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('shop-quick-picks')),
              findsNothing,
            );
            await tester.tap(
              find.byKey(const ValueKey('shop-catalog-favorite:tea')),
            );
            await tester.pumpAndSettle();
            expect(
              find.text(myanmar ? 'အမြန်ရွေးရန်' : 'Quick picks'),
              findsOneWidget,
            );
            final quickPick = find.byKey(const ValueKey('shop-quick-pick:tea'));
            expect(quickPick, findsOneWidget);
            expect(
              find.byKey(const ValueKey('shop-catalog-row:tea')),
              findsNothing,
            );
            expect(tester.getSize(quickPick).height, greaterThanOrEqualTo(48));
            expect(tester.takeException(), isNull);
            await tester.tap(quickPick);
            await tester.pumpAndSettle();
            expect((await database.readCounterSaleDraft())?.quantities, const {
              'tea': 1,
            });
            expect(await database.countSales(), 0);
            expect(
              (await database.readActiveProducts())
                  .singleWhere((product) => product.id == 'tea')
                  .onHand,
              4,
            );

            final search = find.byKey(const ValueKey('shop-sale-search-field'));
            await tester.enterText(search, 'rice');
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-quick-picks')),
              findsNothing,
            );
            await tester.enterText(search, '');
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-quick-picks')),
              findsOneWidget,
            );
            await tester.tap(
              find.byKey(const ValueKey('shop-quick-pick-unfavorite:tea')),
            );
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('shop-quick-picks')),
              findsNothing,
            );
            expect(
              find.byKey(const ValueKey('shop-catalog-row:tea')),
              findsOneWidget,
            );
            expect((await database.readCounterSaleDraft())?.quantities, const {
              'tea': 1,
            });
            await tester.tap(
              find.byKey(const ValueKey('shop-catalog-favorite:tea')),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const ValueKey('shop-category-filter:favorites')),
            );
            await tester.pump();
            expect(
              find.byKey(const ValueKey('shop-quick-picks')),
              findsNothing,
            );
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            await database.close();
          }
        },
      );
    }

    testWidgets('catalog favorite write failure reverts without mutation', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final scopedPreferences = ShopScopedPreferences(
        preferences,
        ShopPreferenceKeys.production,
        stringListWriter: (key, value) async {
          // Legacy SharedPreferences mutates its cache before the platform
          // write result arrives. Reproduce that exact false-result shape.
          await preferences.setStringList(key, value);
          return false;
        },
      );
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          category: 'Drink',
          priceMmk: 2500,
          openingStock: 4,
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
            scopedPreferences: scopedPreferences,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('shop-catalog-favorite:tea')),
        );
        await tester.pumpAndSettle();

        expect(
          preferences.getStringList(
            ShopPreferenceKeys.production.favoriteProductIds,
          ),
          isEmpty,
        );
        expect(
          find.byKey(const ValueKey('shop-category-filter:favorites')),
          findsNothing,
        );
        expect(
          find.text('Could not save favorites on this device. Try again.'),
          findsOneWidget,
        );
        expect(await database.countSales(), 0);
        expect((await database.readActiveProducts()).single.onHand, 4);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
            scopedPreferences: scopedPreferences,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('shop-category-filter:favorites')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('shop-catalog-row:tea')),
          findsOneWidget,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets(
      'empty favorites view retains an All escape after deactivation',
      (tester) async {
        _usePhoneViewport(tester);
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            category: '',
            priceMmk: 2500,
            openingStock: 4,
          );
          await database.addProduct(
            id: 'rice',
            name: 'Rice',
            category: '',
            priceMmk: 12000,
            openingStock: 5,
          );
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: false,
              scopedPreferences: ShopScopedPreferences(
                preferences,
                ShopPreferenceKeys.production,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('shop-catalog-favorite:tea')),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('shop-category-filter:favorites')),
          );
          await tester.pump();
          expect(
            find.byKey(const ValueKey('shop-catalog-row:rice')),
            findsNothing,
          );

          await (database.update(database.shopProducts)
                ..where((row) => row.id.equals('tea')))
              .write(const ShopProductsCompanion(archived: Value(true)));
          await tester.pumpAndSettle();
          final all = find.byKey(const ValueKey('shop-category-filter:all'));
          expect(all, findsOneWidget);
          expect(
            find.byKey(const ValueKey('shop-catalog-row:rice')),
            findsNothing,
          );
          await tester.tap(all);
          await tester.pump();
          expect(
            find.byKey(const ValueKey('shop-catalog-row:rice')),
            findsOneWidget,
          );
          expect(await database.countSales(), 0);
          expect((await database.readActiveProducts()).single.onHand, 5);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets('held-sale picker fits a 320px phone at enlarged text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 3,
        );
        await database.saveCounterSaleDraft(
          operationId: 'held-compact',
          quantities: const {'tea': 1},
        );
        await database.holdCounterSaleDraft(
          id: 'compact-ticket',
          name: 'Customer May',
          operationId: 'held-compact',
        );
        await tester.pumpWidget(
          MaterialApp(
            home: ShopHome(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://example.invalid',
              myanmar: true,
              onLanguageChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('shop-held-sales-open')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('shop-held-reopen:compact-ticket')),
          findsOneWidget,
        );
        final resumeLabel = find.byKey(
          const ValueKey('shop-held-resume-label:compact-ticket'),
        );
        expect(resumeLabel, findsOneWidget);
        expect(find.textContaining('ပြန်ဖွင့်'), findsOneWidget);
        expect(
          tester
              .getSize(
                find.byKey(const ValueKey('shop-held-reopen:compact-ticket')),
              )
              .height,
          greaterThanOrEqualTo(48),
        );
        expect(tester.takeException(), isNull);
        await tester.tap(
          find.byKey(const ValueKey('shop-held-reopen:compact-ticket')),
        );
        await tester.pumpAndSettle();
        expect(
          (await database.readCounterSaleDraft())?.operationId,
          'held-compact',
        );
        expect(await database.readHeldSaleTickets(), isEmpty);
        await tester.ensureVisible(find.textContaining('အရောင်းစစ်ရန်'));
        await tester.tap(find.textContaining('အရောင်းစစ်ရန်'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('shop-hold-sale')),
        );
        expect(find.text('အရောင်း ခဏသိမ်း'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('reopened held sale waits when another sale used its stock', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 4,
        );
        await database.saveCounterSaleDraft(
          operationId: 'held-stock-a',
          quantities: const {'tea': 3},
        );
        await database.holdCounterSaleDraft(
          id: 'held-stock-ticket',
          name: 'Customer A',
          operationId: 'held-stock-a',
        );
        await database.recordSale(
          operationId: 'other-customer',
          paymentMethod: 'cash',
          lines: const [ShopSaleLineInput(productId: 'tea', quantity: 2)],
        );
        await tester.pumpWidget(
          MaterialApp(
            home: ShopHome(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://example.invalid',
              myanmar: false,
              onLanguageChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('shop-held-sales-open')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('shop-held-reopen:held-stock-ticket')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Review sale'));
        await tester.pumpAndSettle();
        expect(find.text('Only 2 available'), findsOneWidget);
        expect(
          find.text(
            'Stock changed. Match this sale to available quantities before payment.',
          ),
          findsOneWidget,
        );
        final matchStock = find.byKey(
          const ValueKey('shop-match-available-stock'),
        );
        expect(matchStock, findsOneWidget);
        final primaryFocus = FocusManager.instance.primaryFocus;
        expect(primaryFocus?.context, isNotNull);
        expect(
          find.ancestor(
            of: find.byElementPredicate(
              (element) => element == primaryFocus!.context,
            ),
            matching: matchStock,
          ),
          findsOneWidget,
        );
        expect(
          find.text('Sale restored. Review changed items before checkout.'),
          findsNothing,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.ancestor(
                  of: find.text('Cash sale'),
                  matching: find.byType(FilledButton),
                ),
              )
              .onPressed,
          isNull,
        );
        expect(await database.countSales(), 1);
        await tester.tap(find.text('Match available stock'));
        await tester.pumpAndSettle();
        expect((await database.readCounterSaleDraft())?.quantities, {'tea': 2});
        expect(
          tester
              .widget<FilledButton>(
                find.ancestor(
                  of: find.text('Cash sale'),
                  matching: find.byType(FilledButton),
                ),
              )
              .onPressed,
          isNotNull,
        );
        expect(await database.countSales(), 1);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets(
      'reopened held sale identifies an archived item before removal',
      (tester) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'tea-archived',
            name: 'Tea special',
            priceMmk: 2500,
            openingStock: 2,
          );
          await database.saveCounterSaleDraft(
            operationId: 'held-archived',
            quantities: const {'tea-archived': 2},
          );
          await database.holdCounterSaleDraft(
            id: 'held-archived-ticket',
            name: 'Customer May',
            operationId: 'held-archived',
          );
          final salesBefore = await database.countSales();
          final stockBefore = await database.countStockMovements();
          final outboxBefore = await database.countOutboxOperations();
          await database.customUpdate(
            'UPDATE shop_products SET archived = 1 WHERE id = ?',
            variables: [const Variable<String>('tea-archived')],
            updates: {database.shopProducts},
          );

          await tester.pumpWidget(
            MaterialApp(
              home: ShopHome(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://example.invalid',
                myanmar: false,
                onLanguageChanged: (_) {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('shop-held-sales-open')));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('shop-held-reopen:held-archived-ticket')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Review sale'));
          await tester.pumpAndSettle();

          final unavailableLine = find.byKey(
            const ValueKey('shop-cart-unavailable-line:tea-archived'),
          );
          expect(unavailableLine, findsOneWidget);
          expect(
            find.descendant(
              of: unavailableLine,
              matching: find.text('Tea special'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: unavailableLine,
              matching: find.text('5,000 MMK'),
            ),
            findsOneWidget,
          );
          expect(find.text('No longer in active stock'), findsOneWidget);
          expect(find.text('Remove unavailable items'), findsOneWidget);
          expect(
            tester
                .widget<FilledButton>(
                  find.widgetWithText(FilledButton, 'Cash sale'),
                )
                .onPressed,
            isNull,
          );
          expect(await database.countSales(), salesBefore);
          expect(await database.countStockMovements(), stockBefore);
          expect(await database.countOutboxOperations(), outboxBefore);

          await tester.tap(
            find.byKey(const ValueKey('shop-match-available-stock')),
          );
          await tester.pumpAndSettle();
          expect(await database.readCounterSaleDraft(), isNull);
          expect(await database.countSales(), salesBefore);
          expect(await database.countStockMovements(), stockBefore);
          expect(await database.countOutboxOperations(), outboxBefore);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets('Windows scanner focus returns after switching tasks', (
      tester,
    ) async {
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          barcode: '111111',
          priceMmk: 2500,
          openingStock: 3,
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();

        Future<void> visit(String label) async {
          await tester.tap(
            find.descendant(
              of: find.byType(NavigationRail),
              matching: find.text(label),
            ),
          );
          await tester.pumpAndSettle();
        }

        await visit('Sell');
        expect(find.byKey(const ValueKey('shop-camera-scan')), findsNothing);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        await visit('Sales');
        await visit('Sell');
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        await visit('Settings');
        expect(find.byType(ShopSettingsScreen), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        tester.testTextInput.enterText('111111');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect((await database.readCounterSaleDraft())?.quantities, {'tea': 1});
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = previousPlatform;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets(
      'camera frames add one known barcode to the offline sale draft',
      (tester) async {
        _usePhoneViewport(tester);
        final previousPlatform = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            barcode: '0012345678905',
            priceMmk: 2500,
            openingStock: 3,
          );
          await tester.pumpWidget(
            MaterialApp(
              home: ShopHome(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://example.invalid',
                myanmar: false,
                onLanguageChanged: (_) {},
                runtimeCapabilities: ShopRuntimeCapabilities.production,
                cameraViewBuilder: (context, onScanned, onError) => Center(
                  child: FilledButton(
                    key: const ValueKey('fake-camera-detect'),
                    onPressed: () {
                      onScanned('0012345678905');
                      onScanned('0012345678905');
                    },
                    child: const Text('Detect'),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('shop-camera-scan')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('fake-camera-detect')));
          await tester.pumpAndSettle();
          expect((await database.readCounterSaleDraft())?.quantities, {
            'tea': 1,
          });
          expect(await database.countSales(), 0);
          expect(tester.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = previousPlatform;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets(
      'completed camera save does not erase newer cashier search text',
      (tester) async {
        _usePhoneViewport(tester);
        final previousPlatform = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final database = _DelayedScannerDraftDatabase();
        try {
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            barcode: '0012345678905',
            priceMmk: 2500,
            openingStock: 3,
          );
          await tester.pumpWidget(
            MaterialApp(
              home: ShopHome(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://example.invalid',
                myanmar: false,
                onLanguageChanged: (_) {},
                runtimeCapabilities: ShopRuntimeCapabilities.production,
                cameraViewBuilder: (context, onScanned, onError) => Center(
                  child: FilledButton(
                    key: const ValueKey('fake-delayed-camera-detect'),
                    onPressed: () => onScanned('0012345678905'),
                    child: const Text('Detect'),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('shop-camera-scan')));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('fake-delayed-camera-detect')),
          );
          await tester.pumpAndSettle();
          await database.draftSaveStarted.future;

          final search = find.byKey(const ValueKey('shop-sale-search-field'));
          await tester.enterText(search, 'new cashier search');
          await tester.pump();
          expect(
            tester.widget<TextField>(search).controller!.text,
            'new cashier search',
          );

          database.allowDraftSave.complete();
          await tester.pumpAndSettle();

          expect((await database.readCounterSaleDraft())?.quantities, {
            'tea': 1,
          });
          expect(
            tester.widget<TextField>(search).controller!.text,
            'new cashier search',
          );
          expect(await database.countSales(), 0);
          expect((await database.readActiveProducts()).single.onHand, 3);
          expect(tester.takeException(), isNull);
        } finally {
          if (!database.allowDraftSave.isCompleted) {
            database.allowDraftSave.complete();
          }
          debugDefaultTargetPlatformOverride = previousPlatform;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets('unknown camera barcode opens Add product with its code', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: ShopHome(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://example.invalid',
              myanmar: false,
              onLanguageChanged: (_) {},
              runtimeCapabilities: ShopRuntimeCapabilities.production,
              cameraViewBuilder: (context, onScanned, onError) => Center(
                child: FilledButton(
                  key: const ValueKey('fake-camera-detect'),
                  onPressed: () => onScanned('SKU-NEW-1'),
                  child: const Text('Detect'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('shop-camera-scan')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('fake-camera-detect')));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const ValueKey('shop-product-barcode')),
              )
              .controller!
              .text,
          'SKU-NEW-1',
        );
        expect(await database.readCounterSaleDraft(), isNull);
        expect(await database.countSales(), 0);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(await database.readCounterSaleDraft(), isNull);
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = previousPlatform;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('camera member card scan stays out of product creation', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        final memberToken = _widgetMemberToken(0);
        await tester.pumpWidget(
          MaterialApp(
            home: ShopHome(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://example.invalid',
              myanmar: false,
              onLanguageChanged: (_) {},
              runtimeCapabilities: ShopRuntimeCapabilities.production,
              cameraViewBuilder: (context, onScanned, onError) => Center(
                child: FilledButton(
                  key: const ValueKey('fake-camera-member-detect'),
                  onPressed: () => onScanned(memberToken),
                  child: const Text('Detect member'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('shop-camera-scan')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('fake-camera-member-detect')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.text('Use Add member in checkout for member cards.'),
          findsOneWidget,
        );
        expect(await database.readActiveProducts(), isEmpty);
        expect(await database.readCounterSaleDraft(), isNull);
        expect(await database.countSales(), 0);
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = previousPlatform;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets(
      'cancel and camera denial return to Sell without a sale write',
      (tester) async {
        _usePhoneViewport(tester);
        final previousPlatform = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final database = ShopDatabase(NativeDatabase.memory());
        ValueChanged<String>? emitScan;
        try {
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            barcode: '0012345678905',
            priceMmk: 2500,
            openingStock: 3,
          );
          final stockBefore = await database.countStockMovements();
          final outboxBefore = await database.countOutboxOperations();
          await tester.pumpWidget(
            MaterialApp(
              home: ShopHome(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://example.invalid',
                myanmar: false,
                onLanguageChanged: (_) {},
                runtimeCapabilities: ShopRuntimeCapabilities.production,
                cameraViewBuilder: (context, onScanned, onError) {
                  emitScan = onScanned;
                  return Center(
                    child: FilledButton(
                      key: const ValueKey('fake-camera-deny'),
                      onPressed: () =>
                          onError(MobileScannerErrorCode.permissionDenied),
                      child: const Text('Deny camera'),
                    ),
                  );
                },
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('shop-camera-scan')));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Cancel scan'));
          emitScan!('0012345678905');
          await tester.pumpAndSettle();
          expect(find.text('Products'), findsOneWidget);
          expect(await database.readCounterSaleDraft(), isNull);
          expect(await database.countSales(), 0);
          expect(await database.countStockMovements(), stockBefore);
          expect(await database.countOutboxOperations(), outboxBefore);

          await tester.tap(find.byKey(const ValueKey('shop-camera-scan')));
          await tester.pumpAndSettle();
          await tester.binding.handlePopRoute();
          emitScan!('0012345678905');
          await tester.pumpAndSettle();
          expect(find.text('Products'), findsOneWidget);
          expect(await database.readCounterSaleDraft(), isNull);
          expect(await database.countSales(), 0);
          expect(await database.countStockMovements(), stockBefore);
          expect(await database.countOutboxOperations(), outboxBefore);

          await tester.tap(find.byKey(const ValueKey('shop-camera-scan')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('fake-camera-deny')));
          await tester.pumpAndSettle();
          expect(
            find.text('Camera access was denied. No item was added.'),
            findsOneWidget,
          );
          await tester.tap(find.text('Return to Sell'));
          await tester.pumpAndSettle();
          expect(find.text('Products'), findsOneWidget);
          expect(await database.readCounterSaleDraft(), isNull);
          expect(await database.countSales(), 0);
          expect(tester.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = previousPlatform;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets(
      'task shell preserves sale and selected navigation at each size',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.view.devicePixelRatio = 1;
        const english = ['Today', 'Sell', 'Sales', 'Stock'];
        const burmese = ['ယနေ့', 'ရောင်းရန်', 'အရောင်း', 'လက်ကျန်'];
        for (final width in [320.0, 820.0, 1200.0]) {
          for (final myanmar in [false, true]) {
            tester.view.physicalSize = Size(width, 900);
            tester.platformDispatcher.textScaleFactorTestValue = width == 320
                ? 1.3
                : 1.0;
            final labels = myanmar ? burmese : english;
            final database = ShopDatabase(NativeDatabase.memory());
            try {
              await database.addProduct(
                id: 'tea',
                name: 'Tea',
                barcode: '111111',
                priceMmk: 2500,
                openingStock: 3,
              );
              await tester.pumpWidget(
                ShopApp(
                  testOnlyAllowMissingRuntimeScope: true,
                  database: database,
                  authClient: null,
                  apiBaseUrl: 'https://app.supermega.dev',
                  initialMyanmar: myanmar,
                ),
              );
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);

              Future<void> select(int index) async {
                final navigation = width >= 1100
                    ? find.byType(NavigationRail)
                    : find.byType(NavigationBar);
                expect(navigation, findsOneWidget);
                final destination = index == 2
                    ? find.bySemanticsIdentifier('shop.open-recent-sales')
                    : find.descendant(
                        of: navigation,
                        matching: find.text(labels[index]),
                      );
                expect(destination, findsOneWidget);
                await tester.tap(destination);
                await tester.pumpAndSettle();
                if (width >= 1100) {
                  expect(
                    tester.widget<NavigationRail>(navigation).selectedIndex,
                    index,
                  );
                } else {
                  expect(
                    tester.widget<NavigationBar>(navigation).selectedIndex,
                    index,
                  );
                }
                if (index == 1) {
                  expect(
                    find.text(myanmar ? 'ကုန်ပစ္စည်းများ' : 'Products'),
                    findsOneWidget,
                  );
                } else {
                  expect(
                    find.descendant(
                      of: find.byType(ShopTaskPageHeader),
                      matching: find.text(labels[index]),
                    ),
                    findsOneWidget,
                  );
                }
                expect(tester.takeException(), isNull);
              }

              await select(1);
              await tester.enterText(find.byType(TextField).first, '111111');
              await tester.testTextInput.receiveAction(TextInputAction.done);
              await tester.pumpAndSettle();
              expect((await database.readCounterSaleDraft())?.quantities, {
                'tea': 1,
              });
              await select(3);
              expect(
                find.byKey(const ValueKey('stock-search')),
                findsOneWidget,
              );
              await select(2);
              expect(find.byType(RecentSalesScreen), findsOneWidget);
              await select(0);
              await select(1);
              expect((await database.readCounterSaleDraft())?.quantities, {
                'tea': 1,
              });
              expect(await database.countSales(), 0);
              if (width >= 1100) {
                await tester.tap(
                  find.descendant(
                    of: find.byType(NavigationRail),
                    matching: find.text(myanmar ? 'ဆက်တင်များ' : 'Settings'),
                  ),
                );
                await tester.pumpAndSettle();
                expect(find.byType(ShopSettingsScreen), findsOneWidget);
                Navigator.of(tester.element(find.byType(ShopSettingsScreen)))
                    .pop();
                await tester.pumpAndSettle();
                expect(
                  tester
                      .widget<NavigationRail>(find.byType(NavigationRail))
                      .selectedIndex,
                  1,
                );
                expect(tester.takeException(), isNull);
              }
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pump(const Duration(milliseconds: 1));
              await database.close();
            }
          }
        }
      },
    );

    testWidgets(
      'Stock adds a product without switching tasks or making a sale',
      (tester) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: false,
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(
              of: find.byType(NavigationBar),
              matching: find.text('Stock'),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('No products yet'), findsOneWidget);
          await tester.tap(find.byKey(const ValueKey('stock-add-product')));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('shop-product-name')),
            'Tea 500 g',
          );
          expect(
            find.byKey(const ValueKey('shop-product-barcode')),
            findsNothing,
          );
          await tester.tap(
            find.byKey(const ValueKey('shop-product-add-barcode')),
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('shop-product-barcode')),
            '1234567890123',
          );
          await tester.enterText(
            find.byKey(const ValueKey('shop-product-price')),
            '3,500',
          );
          await tester.enterText(
            find.byKey(const ValueKey('shop-product-stock')),
            '8',
          );
          await tester.tap(find.text('Save product'));
          await tester.pumpAndSettle();
          expect(find.text('Enter a whole MMK amount.'), findsOneWidget);
          expect(await database.readActiveProducts(), isEmpty);
          expect(
            tester
                .widget<EditableText>(
                  find.descendant(
                    of: find.byKey(const ValueKey('shop-product-price')),
                    matching: find.byType(EditableText),
                  ),
                )
                .controller
                .text,
            '3,500',
          );
          await tester.enterText(
            find.byKey(const ValueKey('shop-product-price')),
            '3500',
          );
          await tester.tap(find.text('Save product'));
          await tester.pumpAndSettle();
          expect(find.text('Tea 500 g'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('stock-add-product')),
            findsOneWidget,
          );
          expect((await database.readActiveProducts()).single.onHand, 8);
          expect(await database.countSales(), 0);
          await tester.tap(
            find.descendant(
              of: find.byType(NavigationBar),
              matching: find.text('Sell'),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Tea 500 g'), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets('Today stays readable and opens Counter in both languages', (
      tester,
    ) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1;
      for (final width in [320.0, 360.0, 390.0, 820.0, 1200.0]) {
        for (final myanmar in [false, true]) {
          tester.view.physicalSize = Size(width, 800);
          tester.platformDispatcher.textScaleFactorTestValue = width == 320
              ? 1.5
              : width == 360
              ? 1.3
              : 1.0;
          final database = ShopDatabase(NativeDatabase.memory());
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: myanmar,
            ),
          );
          await tester.pumpAndSettle();

          expect(
            tester
                .widget<MaterialApp>(find.byType(MaterialApp))
                .theme
                ?.textTheme
                .bodyMedium
                ?.fontFamily,
            myanmar ? 'NotoSansMyanmarUI' : 'Inter',
          );
          final theme = tester
              .widget<MaterialApp>(find.byType(MaterialApp))
              .theme!;
          expect(
            theme.appBarTheme.titleTextStyle?.fontFamilyFallback,
            contains('NotoSansMyanmar'),
          );
          expect(
            theme
                .navigationRailTheme
                .selectedLabelTextStyle
                ?.fontFamilyFallback,
            contains('NotoSansMyanmar'),
          );
          expect(find.text(myanmar ? 'ယနေ့' : 'Today'), findsWidgets);
          expect(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.text('Shop'),
            ),
            findsOneWidget,
          );
          expect(find.text('SuperMega Shop'), findsNothing);
          expect(find.text('SuperMega ဆိုင်'), findsNothing);
          expect(find.text(myanmar ? 'ရောင်းရန်' : 'Sell'), findsOneWidget);
          if (width >= 1100) {
            expect(
              find.text(myanmar ? 'ဆက်တင်များ' : 'Settings'),
              findsOneWidget,
            );
          } else {
            expect(
              find.byTooltip(myanmar ? 'ဆက်တင်များ' : 'Settings'),
              findsOneWidget,
            );
          }
          expect(
            find.text(
              myanmar ? 'ပထမကုန်ပစ္စည်းကို ထည့်ပါ' : 'Add your first product',
            ),
            findsOneWidget,
          );
          expect(
            find.text(myanmar ? 'ယနေ့အသားတင်ရောင်းအား' : 'Net sales today'),
            findsNothing,
          );
          expect(tester.takeException(), isNull);

          await tester.ensureVisible(
            find.text(
              myanmar ? 'ပထမကုန်ပစ္စည်းကို ထည့်ပါ' : 'Add your first product',
            ),
          );
          await tester.tap(
            find.text(
              myanmar ? 'ပထမကုန်ပစ္စည်းကို ထည့်ပါ' : 'Add your first product',
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.text(myanmar ? 'ကုန်ပစ္စည်းများ' : 'Products'),
            findsOneWidget,
          );
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      }
    });

    testWidgets('Today and Sell keep an unfinished basket and refresh sales', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          barcode: '111111',
          priceMmk: 2500,
          openingStock: 3,
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sell'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '111111');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Review sale · 1 · 2,500 MMK'),
          findsOneWidget,
        );

        await tester.tap(find.text('Today'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Review sale'), findsNothing);
        await tester.tap(find.text('Sell'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Review sale · 1 · 2,500 MMK'),
          findsOneWidget,
        );

        await database.recordCashSale(
          operationId: 'outside-counter-sale',
          lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
        );
        await tester.tap(find.text('Today'));
        await tester.pumpAndSettle();
        expect(find.text('2,500 MMK'), findsWidgets);
        expect(find.text('Sales recorded'), findsOneWidget);
        await tester.tap(find.text('Sell'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Review sale · 1 · 2,500 MMK'),
          findsOneWidget,
        );
        expect(await database.countSales(), 1);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('compact Today shows one low-stock action and recent sales', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'high',
          name: 'High stock',
          priceMmk: 2500,
          openingStock: 20,
        );
        await database.addProduct(
          id: 'low',
          name: 'Low stock',
          priceMmk: 1200,
          openingStock: 2,
        );
        await database.recordCashSale(
          operationId: 'recent-sale',
          lines: const [ShopSaleLineInput(productId: 'high', quantity: 1)],
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Recent sales'), findsOneWidget);
        expect(find.text('Check stock'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Check stock')).dy,
          lessThan(tester.getTopLeft(find.text('Recent sales')).dy),
        );
        expect(
          tester.getTopLeft(find.text('Net sales today')).dy,
          lessThan(tester.getTopLeft(find.text('Recent sales')).dy),
        );
        expect(find.text('Stock to check'), findsNothing);
        await tester.ensureVisible(find.text('Check stock'));
        await tester.tap(find.text('Check stock'));
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.text('Low stock')).dy,
          lessThan(tester.getTopLeft(find.text('High stock')).dy),
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    for (final width in [320.0, 390.0]) {
      for (final myanmar in [false, true]) {
        testWidgets(
          '${width.toInt()}px ${myanmar ? 'Burmese' : 'English'} Today puts totals and stock action above navigation',
          (tester) async {
            tester.view.physicalSize = Size(width, 800);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            final database = ShopDatabase(NativeDatabase.memory());
            try {
              await database.addProduct(
                id: 'tea',
                name: 'Tea',
                priceMmk: 2500,
                openingStock: 2,
              );
              await database.recordCashSale(
                operationId: 'compact-today-sale',
                lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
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

              final navigationTop = tester
                  .getTopLeft(find.byType(NavigationBar))
                  .dy;
              for (final label in [
                myanmar ? 'ယနေ့အသားတင်ရောင်းအား' : 'Net sales today',
                myanmar ? 'မှတ်တမ်းတင်ထားသောအရောင်း' : 'Sales recorded',
                myanmar ? 'လက်ကျန်နည်း' : 'Low stock',
                myanmar ? 'လက်ကျန်စစ်ရန်' : 'Check stock',
              ]) {
                expect(find.text(label), findsOneWidget);
                expect(
                  tester.getBottomRight(find.text(label)).dy,
                  lessThan(navigationTop),
                );
              }
              final stockAction = find.byTooltip(
                myanmar ? 'လက်ကျန်ဖွင့်ရန်' : 'Open stock',
              );
              expect(
                tester.getSize(stockAction).height,
                greaterThanOrEqualTo(44),
              );
              expect(
                find.text(myanmar ? 'အရောင်းအသစ်' : 'New sale'),
                findsOneWidget,
              );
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

    testWidgets('320px Burmese Today keeps a large sale readable', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final database = ShopDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await database.addProduct(
        id: 'mama',
        name: 'MAMA ကြက်သား အမြန်ခေါက်ဆွဲ',
        priceMmk: 12450000,
        openingStock: 8,
      );
      await database.recordCashSale(
        operationId: 'today-narrow-burmese-sale',
        lines: const [ShopSaleLineInput(productId: 'mama', quantity: 1)],
      );
      await tester.pumpWidget(
        ShopApp(
          testOnlyAllowMissingRuntimeScope: true,
          database: database,
          authClient: null,
          apiBaseUrl: 'https://example.invalid',
          initialMyanmar: true,
        ),
      );
      await tester.pumpAndSettle();

      final salesTotal = find.textContaining('၁၂,၄၅၀,၀၀၀').first;
      expect(
        tester.getBottomRight(salesTotal).dy,
        lessThan(tester.getTopLeft(find.byType(NavigationBar)).dy),
      );
      final latestItem = find.textContaining('MAMA ကြက်သား');
      expect(latestItem, findsOneWidget);
      expect(
        tester.getTopLeft(salesTotal).dy,
        lessThan(tester.getTopLeft(latestItem).dy),
      );
      await tester.ensureVisible(latestItem);
      await tester.pumpAndSettle();
      expect(find.byTooltip('အရောင်းကြည့်ရန်'), findsOneWidget);
      expect(find.textContaining('၁၂,၄၅၀,၀၀၀'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Today follows each product alert rather than a fixed five', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'custom',
          name: 'Custom alert',
          priceMmk: 1000,
          openingStock: 8,
        );
        await database.addProduct(
          id: 'disabled',
          name: 'Alert off',
          priceMmk: 1000,
          openingStock: 2,
        );
        await database.setReorderLevel(
          productId: 'custom',
          expectedReorderLevel: 5,
          reorderLevel: 10,
        );
        await database.setReorderLevel(
          productId: 'disabled',
          expectedReorderLevel: 5,
          reorderLevel: null,
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Check stock'), findsOneWidget);
        expect(find.textContaining('Custom alert · 8'), findsOneWidget);
        expect(find.textContaining('Alert off · 2'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('stock alert setting works in English and Burmese', (
      tester,
    ) async {
      for (final myanmar in [false, true]) {
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'rice',
            name: 'Rice',
            priceMmk: 12000,
            openingStock: 8,
          );
          await tester.pumpWidget(
            MaterialApp(
              home: StockScreen(database: database, myanmar: myanmar),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('stock-update-rice')));
          await tester.pumpAndSettle();
          expect(
            find.text(myanmar ? '၅ ခုနှင့်အောက်' : 'At 5 units or less'),
            findsOneWidget,
          );
          await tester.tap(find.byKey(const ValueKey('stock-alert-edit')));
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(
            find.text(
              myanmar ? 'ပိတ်ရန် ဗလာထားပါ။' : 'Leave empty to turn off.',
            ),
            findsOneWidget,
          );
          await tester.enterText(
            find.byKey(const ValueKey('reorder-level-input')),
            myanmar ? '၁၀' : '10',
          );
          await tester.tap(
            find.text(myanmar ? 'လက်ကျန်သိမ်းရန်' : 'Save stock'),
          );
          await tester.pumpAndSettle();
          expect(
            find.text(
              myanmar
                  ? 'သတိပေးချက်ပြောင်းလဲမှုကို အရင်သိမ်းပါ။'
                  : 'Save the alert change first.',
            ),
            findsOneWidget,
          );
          expect((await database.readActiveProducts()).single.reorderLevel, 5);
          await tester.tap(
            find.text(myanmar ? 'သတိပေးချက်သိမ်းရန်' : 'Save alert'),
          );
          await tester.pumpAndSettle();
          expect((await database.readActiveProducts()).single.reorderLevel, 10);
          expect((await database.readActiveProducts()).single.onHand, 8);
          expect(await database.countStockMovements(), 1);
          await tester.tap(find.byKey(const ValueKey('stock-alert-edit')));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('reorder-level-input')),
            '',
          );
          await tester.tap(
            find.text(myanmar ? 'သတိပေးချက်သိမ်းရန်' : 'Save alert'),
          );
          await tester.pumpAndSettle();
          expect(
            (await database.readActiveProducts()).single.reorderLevel,
            isNull,
          );
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      }
    });

    testWidgets('stock counts use Burmese digits on tablet', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(820, 800);
      final database = ShopDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await database.addProduct(
        id: 'rice',
        name: 'Rice',
        priceMmk: 12000,
        openingStock: 8,
      );
      await database.addProduct(
        id: 'tea',
        name: 'Tea',
        priceMmk: 2500,
        openingStock: 4,
      );
      await tester.pumpWidget(
        MaterialApp(home: StockScreen(database: database, myanmar: true)),
      );
      await tester.pumpAndSettle();
      expect(find.text('ကုန်ပစ္စည်း ၂ မျိုး'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('stock-search')),
        'Rice',
      );
      await tester.pumpAndSettle();
      expect(find.text('ကိုက်ညီမှု ၁ ခု'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });

    testWidgets(
      'Stock shows only active low-stock thresholds on phone and tablet',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        for (final (width, myanmar) in [(320.0, true), (820.0, false)]) {
          tester.view.physicalSize = Size(width, 900);
          final database = ShopDatabase(NativeDatabase.memory());
          try {
            await database.addProduct(
              id: 'low',
              name: 'Low item',
              priceMmk: 3000,
              openingStock: 3,
            );
            await database.addProduct(
              id: 'healthy',
              name: 'Healthy item',
              priceMmk: 4000,
              openingStock: 8,
            );
            await tester.pumpWidget(
              MaterialApp(
                home: StockScreen(database: database, myanmar: myanmar),
              ),
            );
            await tester.pumpAndSettle();
            expect(
              find.text(myanmar ? 'ပြန်မှာရန်: ၅ ခု' : 'Reorder at 5'),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            await database.close();
          }
        }
      },
    );

    testWidgets('Stock puts a reorder item before a lower healthy count', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'healthy',
          name: 'Healthy item',
          priceMmk: 3000,
          openingStock: 2,
        );
        await database.addProduct(
          id: 'needs-order',
          name: 'Needs order',
          priceMmk: 3000,
          openingStock: 20,
        );
        await database.addProduct(
          id: 'out',
          name: 'Out of stock',
          priceMmk: 3000,
          openingStock: 0,
        );
        await database.setReorderLevel(
          productId: 'healthy',
          expectedReorderLevel: 5,
          reorderLevel: null,
        );
        await database.setReorderLevel(
          productId: 'needs-order',
          expectedReorderLevel: 5,
          reorderLevel: 30,
        );
        await database.setReorderLevel(
          productId: 'out',
          expectedReorderLevel: 5,
          reorderLevel: null,
        );
        await tester.pumpWidget(
          MaterialApp(home: StockScreen(database: database, myanmar: false)),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('stock-row-out'))).dy,
          lessThan(
            tester
                .getTopLeft(find.byKey(const ValueKey('stock-row-needs-order')))
                .dy,
          ),
        );
        expect(
          tester
              .getTopLeft(find.byKey(const ValueKey('stock-row-needs-order')))
              .dy,
          lessThan(
            tester
                .getTopLeft(find.byKey(const ValueKey('stock-row-healthy')))
                .dy,
          ),
        );
        expect(find.text('20 in stock'), findsOneWidget);
        expect(find.text('0 in stock'), findsOneWidget);
        expect(find.text('Reorder at 30'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('unfinished sale opens from Today after app restart', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          barcode: '111111',
          priceMmk: 2500,
          openingStock: 3,
        );
        await database.saveCounterSaleDraft(
          operationId: 'counter-before-restart',
          quantities: const {'tea': 2},
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        expect((await database.readCounterSaleDraft())?.quantities, {'tea': 2});
        expect((await database.readActiveProducts()).single.onHand, 3);
        expect(await database.countSales(), 0);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Continue sale'), findsOneWidget);
        expect(find.text('New sale'), findsNothing);
        expect(find.text('Unfinished sale'), findsNothing);
        await tester.tap(find.text('Continue sale'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Review sale · 2 · 5,000 MMK'),
          findsOneWidget,
        );
        expect(
          find.text('Unfinished sale restored on this device.'),
          findsNothing,
        );
        await tester.tap(find.textContaining('Review sale · 2 · 5,000 MMK'));
        await tester.pumpAndSettle();
        final restoredNotice = find.text(
          'Unfinished sale restored on this device.',
        );
        expect(restoredNotice, findsOneWidget);
        Navigator.of(tester.element(restoredNotice)).pop();
        await tester.pumpAndSettle();
        expect(restoredNotice, findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('Burmese tablet Today continues one saved sale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(820, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'water',
          name: 'ရေသန့်',
          priceMmk: 1500,
          openingStock: 5,
        );
        await database.saveCounterSaleDraft(
          operationId: 'burmese-saved-sale',
          quantities: const {'water': 2},
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://example.invalid',
            initialMyanmar: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('အရောင်းဆက်ရန်'), findsOneWidget);
        expect(find.text('အရောင်းအသစ်'), findsNothing);
        expect(find.text('မပြီးသေးသော အရောင်း'), findsNothing);
        await tester.tap(find.text('အရောင်းဆက်ရန်'));
        await tester.pumpAndSettle();
        // A tablet resumes into the visible two-pane basket, while phones use
        // the bottom Review sale action to open the same sale.
        expect(find.byKey(const ValueKey('shop-split-basket')), findsOneWidget);
        expect(find.text('လက်ရှိအရောင်း'), findsOneWidget);
        expect(find.textContaining('၃,၀၀၀'), findsWidgets);
        expect(find.text('ငွေသား'), findsOneWidget);
        expect((await database.readCounterSaleDraft())?.quantities, {
          'water': 2,
        });
        expect(await database.countSales(), 0);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('mixed saved basket blocks payment until item removed', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 3,
        );
        await database.addProduct(
          id: 'water',
          name: 'Water',
          priceMmk: 1200,
          openingStock: 4,
        );
        await database.saveCounterSaleDraft(
          operationId: 'mixed-before-restart',
          quantities: const {'tea': 1, 'water': 1},
        );
        await database.customUpdate(
          'UPDATE shop_products SET archived = 1 WHERE id = ?',
          variables: [const Variable<String>('water')],
          updates: {database.shopProducts},
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Continue sale'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Review sale · 2 · Check items'),
          findsOneWidget,
        );
        await tester.tap(find.textContaining('Review sale · 2 · Check items'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'An item is no longer available. Remove unavailable items and match the remaining quantities before payment.',
          ),
          findsOneWidget,
        );
        expect(find.text('Check items'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.ancestor(
                  of: find.text('Cash sale'),
                  matching: find.byType(FilledButton),
                ),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<OutlinedButton>(
                find.ancestor(
                  of: find.text('Mobile money'),
                  matching: find.byType(OutlinedButton),
                ),
              )
              .onPressed,
          isNull,
        );
        expect(await database.countSales(), 0);
        expect(find.text('Water'), findsOneWidget);
        expect(find.text('No longer in active stock'), findsOneWidget);
        await tester.tap(find.text('Remove unavailable items'));
        await tester.pumpAndSettle();
        expect((await database.readCounterSaleDraft())?.quantities, {'tea': 1});
        expect(
          find.text(
            'Stock changed. Match this sale to available quantities before payment.',
          ),
          findsNothing,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.ancestor(
                  of: find.text('Cash sale'),
                  matching: find.byType(FilledButton),
                ),
              )
              .onPressed,
          isNotNull,
        );
        expect(await database.countSales(), 0);
        expect((await database.readActiveProducts()).single.onHand, 3);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('Today counts only completed local sales and actual stock', (
      tester,
    ) async {
      final database = ShopDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await database.addProduct(
        id: 'tea',
        name: 'Tea',
        priceMmk: 2500,
        openingStock: 6,
      );
      await database.addProduct(
        id: 'water',
        name: 'Water',
        priceMmk: 1200,
        openingStock: 20,
      );
      await database.recordCashSale(
        operationId: 'today-cash-sale',
        lines: const [ShopSaleLineInput(productId: 'water', quantity: 1)],
      );
      await database.createWalletCheckoutIntent(
        operationId: 'today-pending-wallet',
        merchant: MerchantWalletSetup(
          provider: 'KBZPay',
          merchantPhone: '09123456789',
          officialQrPayload: _testStaticMmqr(),
          issuerConfirmed: true,
        ),
        lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
      );
      await tester.pumpWidget(
        ShopApp(
          testOnlyAllowMissingRuntimeScope: true,
          database: database,
          authClient: null,
          apiBaseUrl: 'https://app.supermega.dev',
          initialMyanmar: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Net sales today'), findsOneWidget);
      expect(find.text('Payment breakdown'), findsOneWidget);
      expect(find.text('Net after reversals'), findsOneWidget);
      expect(find.text('1,200 MMK'), findsNWidgets(3));
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('shop-tender-net:cash')))
            .data,
        '1,200 MMK',
      );
      expect(
        find.byKey(const ValueKey('shop-tender-net:kbzpay')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('shop-tender-net:wavepay')),
        findsNothing,
      );
      expect(find.text('Sales recorded'), findsOneWidget);
      expect(find.text('Low-stock products'), findsNothing);
      expect(find.text('Stock to check'), findsNothing);
      expect(find.text('Mobile payment to review'), findsOneWidget);
      expect(find.text('Check stock'), findsNothing);
      expect(find.textContaining('vs. yesterday'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Myanmar Today reconciles every committed payment method', (
      tester,
    ) async {
      final database = ShopDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      for (final product in const [
        (id: 'water', name: 'Water', priceMmk: 1200),
        (id: 'tea', name: 'Tea', priceMmk: 2500),
        (id: 'rice', name: 'Rice', priceMmk: 800),
      ]) {
        await database.addProduct(
          id: product.id,
          name: product.name,
          priceMmk: product.priceMmk,
          openingStock: 1,
        );
      }
      await database.recordCashSale(
        operationId: 'today-cash-breakdown',
        lines: const [ShopSaleLineInput(productId: 'water', quantity: 1)],
      );
      for (final wallet in const [
        (productId: 'tea', provider: 'KBZPay', method: 'kbzpay'),
        (productId: 'rice', provider: 'WavePay', method: 'wavepay'),
      ]) {
        final operationId = 'today-${wallet.method}-breakdown';
        final lines = [
          ShopSaleLineInput(productId: wallet.productId, quantity: 1),
        ];
        await database.createWalletCheckoutIntent(
          operationId: operationId,
          merchant: MerchantWalletSetup(
            provider: wallet.provider,
            merchantPhone: null,
            officialQrPayload: _testStaticMmqr(),
            issuerConfirmed: true,
          ),
          lines: lines,
        );
        await database.recordSale(
          operationId: operationId,
          lines: lines,
          paymentMethod: wallet.method,
          walletCheckoutOperationId: operationId,
        );
      }

      await tester.pumpWidget(
        ShopApp(
          testOnlyAllowMissingRuntimeScope: true,
          database: database,
          authClient: null,
          apiBaseUrl: 'https://app.supermega.dev',
          initialMyanmar: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ငွေပေးချေမှု အမျိုးအစား'), findsOneWidget);
      expect(find.text('ပြန်လှန်မှုများ နုတ်ပြီး'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('shop-tender-net:cash')))
            .data,
        '၁,၂၀၀ ကျပ်',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('shop-tender-net:kbzpay')))
            .data,
        '၂,၅၀၀ ကျပ်',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('shop-tender-net:wavepay')))
            .data,
        '၈၀၀ ကျပ်',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('tablet Today keeps sales metrics in one row', (tester) async {
      tester.view.physicalSize = const Size(820, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'water',
          name: 'Water',
          priceMmk: 1200,
          openingStock: 20,
        );
        await database.recordCashSale(
          operationId: 'tablet-today-sale',
          lines: const [ShopSaleLineInput(productId: 'water', quantity: 1)],
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        final salesY = tester.getTopLeft(find.text('Net sales today')).dy;
        final completedY = tester.getTopLeft(find.text('Sales recorded')).dy;
        expect((salesY - completedY).abs(), lessThan(4));
        expect(tester.getTopLeft(find.text('New sale')).dx, greaterThan(500));
        expect(find.text('Check stock'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('tablet Today aligns a configured stock alert with sales', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(820, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'water',
          name: 'Water',
          priceMmk: 1200,
          openingStock: 7,
        );
        await database.setReorderLevel(
          productId: 'water',
          expectedReorderLevel: 5,
          reorderLevel: 10,
        );
        await database.recordCashSale(
          operationId: 'tablet-stock-alert-sale',
          lines: const [ShopSaleLineInput(productId: 'water', quantity: 1)],
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        final salesY = tester.getTopLeft(find.text('Net sales today')).dy;
        final completedY = tester.getTopLeft(find.text('Sales recorded')).dy;
        final stockY = tester.getTopLeft(find.text('Low-stock products')).dy;
        expect((salesY - completedY).abs(), lessThan(4));
        expect((salesY - stockY).abs(), lessThan(4));
        expect(find.text('Check stock'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: true,
          ),
        );
        await tester.pumpAndSettle();
        double cardBottom(String label) {
          final metricCard = find.ancestor(
            of: find.text(label),
            matching: find.byType(Card),
          );
          return tester.getBottomLeft(metricCard).dy;
        }

        final burmeseSalesBottom = cardBottom('ယနေ့အသားတင်ရောင်းအား');
        expect(
          (burmeseSalesBottom - cardBottom('မှတ်တမ်းတင်ထားသောအရောင်း')).abs(),
          lessThan(4),
        );
        expect(
          (burmeseSalesBottom - cardBottom('လက်ကျန်နည်းသော ကုန်ပစ္စည်းများ'))
              .abs(),
          lessThan(4),
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('Burmese Today and Counter show the same kyat amount', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final database = ShopDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await database.addProduct(
        id: 'tea',
        name: 'Tea',
        priceMmk: 2500,
        openingStock: 3,
      );
      await database.recordCashSale(
        operationId: 'burmese-today-sale',
        lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
      );
      await tester.pumpWidget(
        ShopApp(
          testOnlyAllowMissingRuntimeScope: true,
          database: database,
          authClient: null,
          apiBaseUrl: 'https://app.supermega.dev',
          initialMyanmar: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('၂,၅၀၀ ကျပ်'), findsWidgets);
      expect(find.text('အရောင်းအသစ်'), findsOneWidget);
      await tester.tap(find.text('အရောင်းအသစ်'));
      await tester.pumpAndSettle();
      expect(find.text('၂,၅၀၀ ကျပ်'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });

    testWidgets('receipt list leads with items and filters offline', (
      tester,
    ) async {
      final database = ShopDatabase(NativeDatabase.memory());
      await database.addProduct(
        id: 'tea',
        name: 'Tea',
        priceMmk: 2500,
        openingStock: 1,
      );
      await database.addProduct(
        id: 'rice',
        name: 'Rice',
        priceMmk: 5000,
        openingStock: 1,
      );
      await database.addProduct(
        id: 'water',
        name: 'Water',
        priceMmk: 1000,
        openingStock: 1,
      );
      await database.recordCashSale(
        operationId: 'tea-sale',
        lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
      );
      await database.recordCashSale(
        operationId: 'rice-sale',
        lines: const [ShopSaleLineInput(productId: 'rice', quantity: 1)],
      );
      const walletLines = [ShopSaleLineInput(productId: 'water', quantity: 1)];
      await database.createWalletCheckoutIntent(
        operationId: 'water-kbzpay-sale',
        merchant: MerchantWalletSetup(
          provider: 'KBZPay',
          merchantPhone: null,
          officialQrPayload: _testStaticMmqr(),
          issuerConfirmed: true,
        ),
        lines: walletLines,
      );
      await database.recordSale(
        operationId: 'water-kbzpay-sale',
        lines: walletLines,
        paymentMethod: 'kbzpay',
        walletCheckoutOperationId: 'water-kbzpay-sale',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: RecentSalesScreen(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            myanmar: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Tea'), findsOneWidget);
      expect(find.text('Rice'), findsOneWidget);
      expect(find.text('Water'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('shop-sale-history-filter:kbzpay')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Water'), findsOneWidget);
      expect(find.text('Tea'), findsNothing);
      expect(find.text('Rice'), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('shop-sale-history-filter:cash')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Tea'), findsOneWidget);
      expect(find.text('Rice'), findsOneWidget);
      expect(find.text('Water'), findsNothing);

      await tester.enterText(find.byType(TextField), 'TEA');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Tea'), findsOneWidget);
      expect(find.text('Rice'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await database.close();
    });

    testWidgets(
      'same-prefix receipt IDs stay distinct and open the exact sale',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final database = ShopDatabase(NativeDatabase.memory());
        const firstId = '12345678-1111-4111-8111-111111111111';
        const secondId = '12345678-2222-4222-8222-222222222222';
        try {
          await database.addProduct(
            id: 'same-prefix-tea',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 2,
          );
          await database.addProduct(
            id: 'same-prefix-rice',
            name: 'Rice',
            priceMmk: 5000,
            openingStock: 2,
          );
          await database.recordCashSale(
            operationId: firstId,
            lines: const [
              ShopSaleLineInput(productId: 'same-prefix-tea', quantity: 1),
            ],
          );
          await database.recordCashSale(
            operationId: secondId,
            lines: const [
              ShopSaleLineInput(productId: 'same-prefix-rice', quantity: 1),
            ],
          );
          final salesBefore = await database.countSales();
          final movementsBefore = await database.countStockMovements();
          final outboxBefore = await database.countOutboxOperations();

          for (final myanmar in [false, true]) {
            await tester.pumpWidget(
              MaterialApp(
                home: RecentSalesScreen(
                  testOnlyAllowMissingRuntimeScope: true,
                  database: database,
                  myanmar: myanmar,
                ),
              ),
            );
            await tester.pumpAndSettle();
            final receipt = myanmar ? 'ပြေစာ' : 'Receipt';
            final close = myanmar ? 'ပိတ်ရန်' : 'Close';
            final firstLabel = '$receipt #$firstId';
            final secondLabel = '$receipt #$secondId';
            expect(find.text(firstLabel), findsOneWidget);
            expect(find.text(secondLabel), findsOneWidget);
            expect(find.text('$receipt #12345678'), findsNothing);
            expect(tester.takeException(), isNull);

            for (final entry in [
              (id: firstId, label: firstLabel, product: 'Tea'),
              (id: secondId, label: secondLabel, product: 'Rice'),
            ]) {
              await tester.tap(
                find.byKey(ValueKey('shop-sale-reference:${entry.id}')),
              );
              await tester.pumpAndSettle();
              final dialog = find.byType(AlertDialog);
              expect(dialog, findsOneWidget);
              expect(
                find.descendant(of: dialog, matching: find.text(entry.label)),
                findsOneWidget,
              );
              expect(
                find.descendant(
                  of: dialog,
                  matching: find.byWidgetPredicate(
                    (widget) =>
                        widget is SelectableText && widget.data == entry.id,
                    description: 'full receipt ID ${entry.id}',
                  ),
                ),
                findsOneWidget,
              );
              expect(
                find.descendant(
                  of: dialog,
                  matching: find.textContaining(entry.product),
                ),
                findsOneWidget,
              );
              await tester.tap(
                find.descendant(of: dialog, matching: find.text(close)),
              );
              await tester.pumpAndSettle();
            }
          }

          expect(await database.countSales(), salesBefore);
          expect(await database.countStockMovements(), movementsBefore);
          expect(await database.countOutboxOperations(), outboxBefore);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets('Burmese receipt filters identify tender and reversals', (
      tester,
    ) async {
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: RecentSalesScreen(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              myanmar: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('အားလုံး'), findsOneWidget);
        expect(find.text('ငွေသား'), findsOneWidget);
        expect(find.text('KBZPay'), findsOneWidget);
        expect(find.text('WavePay'), findsOneWidget);
        expect(find.text('ပြန်လှန်ပြီး'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await database.close();
      }
    });

    testWidgets('sale correction action stays default-dark without authority', (
      tester,
    ) async {
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'dark-tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 1,
        );
        await database.recordCashSale(
          operationId: 'dark-sale',
          lines: const [ShopSaleLineInput(productId: 'dark-tea', quantity: 1)],
        );
        await tester.pumpWidget(
          MaterialApp(
            home: RecentSalesScreen(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              myanmar: false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('2,500 MMK'));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('shop-sale-correct')), findsNothing);
        expect(find.text('Reprint receipt'), findsOneWidget);

        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        await _attachWidgetWorkspace(database);
        final unavailableAuthorizer = _WidgetCorrectionAuthorizer(
          available: false,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: RecentSalesScreen(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              myanmar: false,
              correctionAuthorizer: unavailableAuthorizer,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('2,500 MMK'));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('shop-sale-correct')), findsNothing);
        expect(unavailableAuthorizer.lastWorkspaceId, 'workspace-widget-test');
        expect(unavailableAuthorizer.lastRequiredActorId, 'owner-widget-test');
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await database.close();
      }
    });

    for (final myanmar in const [false, true]) {
      testWidgets(
        'authorized ${myanmar ? 'Burmese' : 'English'} correction opens and cancels without mutation',
        (tester) async {
          if (myanmar) {
            tester.view.physicalSize = const Size(320, 900);
            tester.view.devicePixelRatio = 1;
            tester.platformDispatcher.textScaleFactorTestValue = 1.5;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
          }
          final database = ShopDatabase(NativeDatabase.memory());
          final authorizer = _WidgetCorrectionAuthorizer(available: true);
          try {
            await _attachWidgetWorkspace(database);
            await database.addProduct(
              id: 'cancel-tea-$myanmar',
              name: 'Tea',
              priceMmk: 2500,
              openingStock: 1,
            );
            final sale = await database.recordManagedTestCashSale(
              operationId: 'cancel-sale-$myanmar',
              lines: [
                ShopSaleLineInput(
                  productId: 'cancel-tea-$myanmar',
                  quantity: 1,
                ),
              ],
            );
            await tester.pumpWidget(
              MaterialApp(
                theme: ThemeData(
                  fontFamily: myanmar ? 'NotoSansMyanmarUI' : 'Inter',
                  fontFamilyFallback: myanmar
                      ? const ['NotoSansMyanmar', 'Inter']
                      : const ['NotoSansMyanmarUI', 'NotoSansMyanmar'],
                ),
                home: RecentSalesScreen(
                  testOnlyAllowMissingRuntimeScope: true,
                  database: database,
                  myanmar: myanmar,
                  correctionAuthorizer: authorizer,
                ),
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.text(myanmar ? '၂,၅၀၀ ကျပ်' : '2,500 MMK'));
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(const ValueKey('shop-sale-correct')));
            await tester.pumpAndSettle();

            expect(
              find.text(myanmar ? 'အရောင်းပြင်ဆင်ရန်' : 'Correct sale'),
              findsOneWidget,
            );
            expect(
              find.textContaining(
                myanmar
                    ? 'မူလအရောင်းနှင့် စျေးနှုန်းများ'
                    : 'original sale and prices remain',
              ),
              findsOneWidget,
            );
            await tester.tap(
              find.byKey(const ValueKey('shop-correction-cancel')),
            );
            await tester.pumpAndSettle();

            expect(await database.readSaleReversalForSale(sale.id), isNull);
            expect(authorizer.authorizeCalls, 0);
            expect(authorizer.lastWorkspaceId, 'workspace-widget-test');
            expect(authorizer.lastRequiredActorId, 'owner-widget-test');
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await database.close();
          }
        },
      );
    }

    testWidgets(
      'authorized cash correction records once and reloads the sale',
      (tester) async {
        final database = ShopDatabase.withCorrectionReceiptVerifier(
          executor: NativeDatabase.memory(),
          correctionReceiptVerifier: _widgetCorrectionReceiptVerifier,
          testOnlyAllowUnconsumedAuthorization: true,
        );
        final authorizer = _WidgetCorrectionAuthorizer(
          available: true,
          authorize:
              ({
                required authorizationRequestId,
                required workspaceId,
                required capability,
                required commandDigest,
                required requestFingerprint,
              }) async => ShopCorrectionAuthorizationResult(
                authorization: await _widgetCorrectionAuthorization(
                  commandDigest,
                  capability: capability,
                  receiptId: 'widget-correction-flow-receipt',
                ),
                idempotentReplay: false,
                externalWritesPerformed: true,
              ),
        );
        try {
          await _attachWidgetWorkspace(database);
          await database.addProduct(
            id: 'correct-tea',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 2,
          );
          await database.openManagedTestCashShift(
            operationId: 'correct-shift',
            operatorLabel: 'Owner',
            openingFloatMmk: 5000,
          );
          final sale = await database.recordManagedTestCashSale(
            operationId: 'correct-sale',
            lines: const [
              ShopSaleLineInput(productId: 'correct-tea', quantity: 1),
            ],
          );
          final outboxCountBeforeCorrection = await database
              .countOutboxOperations();
          await tester.pumpWidget(
            MaterialApp(
              home: RecentSalesScreen(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                myanmar: false,
                correctionAuthorizer: authorizer,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('2,500 MMK'));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('shop-sale-correct')));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('shop-correction-reason')),
            'Customer returned the full sale',
          );
          await tester.tap(
            find.byKey(const ValueKey('shop-correction-restock-all')),
          );
          final cashReturn = find.byKey(
            const ValueKey('shop-correction-cash-return'),
          );
          await tester.ensureVisible(cashReturn);
          await tester.tap(cashReturn);
          final review = find.byKey(const ValueKey('shop-correction-review'));
          await tester.ensureVisible(review);
          await tester.tap(review);
          await tester.pumpAndSettle();
          final authorize = find.byKey(
            const ValueKey('shop-correction-authorize'),
          );
          await tester.ensureVisible(authorize);
          await tester.tap(authorize);
          await tester.tap(authorize);
          await tester.pumpAndSettle();

          expect(authorizer.authorizeCalls, 1);
          expect(await database.readSaleReversalForSale(sale.id), isNotNull);
          expect((await database.readActiveProducts()).single.onHand, 2);
          expect(
            await database.countOutboxOperations(),
            outboxCountBeforeCorrection + 1,
          );
          expect(
            find.text(
              'Sale corrected. The original sale remains in the audit record.',
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await database.close();
        }
      },
    );

    testWidgets('denied owner authorization leaves the sale unchanged', (
      tester,
    ) async {
      final database = ShopDatabase(NativeDatabase.memory());
      final authorizer = _WidgetCorrectionAuthorizer(
        available: true,
        authorize:
            ({
              required authorizationRequestId,
              required workspaceId,
              required capability,
              required commandDigest,
              required requestFingerprint,
            }) async => throw const ShopCorrectionAuthorizationException(
              'owner_authorization_required',
            ),
      );
      try {
        await _attachWidgetWorkspace(database);
        await database.addProduct(
          id: 'denied-tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 2,
        );
        await database.openManagedTestCashShift(
          operationId: 'denied-shift',
          operatorLabel: 'Owner',
          openingFloatMmk: 5000,
        );
        final sale = await database.recordManagedTestCashSale(
          operationId: 'denied-sale',
          lines: const [
            ShopSaleLineInput(productId: 'denied-tea', quantity: 1),
          ],
        );
        final outboxCountBeforeCorrection = await database
            .countOutboxOperations();
        await tester.pumpWidget(
          MaterialApp(
            home: RecentSalesScreen(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              myanmar: false,
              correctionAuthorizer: authorizer,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('2,500 MMK'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('shop-sale-correct')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('shop-correction-reason')),
          'Owner review is required',
        );
        final noRestock = find.byKey(
          const ValueKey('shop-correction-restock-none'),
        );
        await tester.ensureVisible(noRestock);
        await tester.tap(noRestock);
        final cashReturn = find.byKey(
          const ValueKey('shop-correction-cash-return'),
        );
        await tester.ensureVisible(cashReturn);
        await tester.tap(cashReturn);
        final review = find.byKey(const ValueKey('shop-correction-review'));
        await tester.ensureVisible(review);
        await tester.tap(review);
        await tester.pumpAndSettle();
        final authorize = find.byKey(
          const ValueKey('shop-correction-authorize'),
        );
        await tester.ensureVisible(authorize);
        await tester.tap(authorize);
        await tester.pumpAndSettle();

        expect(
          find.text(
            'This correction requires authorization from the workspace owner.',
          ),
          findsOneWidget,
        );
        expect(await database.readSaleReversalForSale(sale.id), isNull);
        expect((await database.readActiveProducts()).single.onHand, 1);
        expect(
          await database.countOutboxOperations(),
          outboxCountBeforeCorrection,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await database.close();
      }
    });

    testWidgets(
      'large Burmese sale total fits enlarged phone and tablet views',
      (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'expensive',
            name: 'High value item',
            priceMmk: 1000000000,
            openingStock: 1,
          );
          await database.recordCashSale(
            operationId: 'large-burmese-sale',
            lines: const [
              ShopSaleLineInput(productId: 'expensive', quantity: 1),
            ],
          );
          for (final width in [320.0, 820.0]) {
            tester.view.physicalSize = Size(width, 900);
            await tester.pumpWidget(
              MaterialApp(
                home: RecentSalesScreen(
                  testOnlyAllowMissingRuntimeScope: true,
                  database: database,
                  myanmar: true,
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.text('၁,၀၀၀,၀၀၀,၀၀၀ ကျပ်'), findsOneWidget);
            expect(tester.takeException(), isNull);
          }
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets(
      'recent sales dates stay in Burmese when the host uses English',
      (tester) async {
        final database = ShopDatabase(NativeDatabase.memory());
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 1,
        );
        await database.addProduct(
          id: 'coffee',
          name: 'Coffee',
          priceMmk: 3000,
          openingStock: 1,
        );
        await database.recordCashSale(
          operationId: 'burmese-date',
          lines: const [
            ShopSaleLineInput(productId: 'tea', quantity: 1),
            ShopSaleLineInput(productId: 'coffee', quantity: 1),
          ],
        );
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            home: RecentSalesScreen(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              myanmar: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining(' +၁'), findsOneWidget);
        expect(
          find.textContaining(
            RegExp(r'[၀-၉]{2}/[၀-၉]{2}/[၀-၉]{4} [၀-၉]{2}:[၀-၉]{2}'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('AM'), findsNothing);
        expect(find.textContaining('PM'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        await database.close();
      },
    );

    testWidgets(
      'reversal activity and original sale keep distinct audit timestamps',
      (tester) async {
        _usePhoneViewport(tester);
        final soldAt = DateTime(2026, 10, 20, 9, 15).millisecondsSinceEpoch;
        final reversedAt = DateTime(
          2026,
          10,
          22,
          17,
          40,
        ).millisecondsSinceEpoch;
        final database = _RecentSalesFixtureDatabase([
          ShopSaleReceipt(
            id: 'timestamp-sale',
            operationId: 'timestamp-sale-operation',
            totalMmk: 2500,
            createdAtMillis: soldAt,
            paymentMethod: 'cash',
            lines: const [
              ShopSaleReceiptLine(
                id: 'timestamp-sale-line',
                productId: 'timestamp-tea',
                productName: 'Tea',
                unitPriceMmk: 2500,
                quantity: 1,
                lineTotalMmk: 2500,
              ),
            ],
            reversal: ShopSaleReversal(
              id: 'timestamp-reversal',
              operationId: 'timestamp-reversal-operation',
              saleId: 'timestamp-sale',
              originalTotalMmk: 2500,
              originalPaymentMethod: 'cash',
              originalCreatedAtMillis: soldAt,
              restockItems: false,
              reason: 'Audit timestamp fixture',
              paymentResolution: 'cash_returned_now',
              cashDrawerDeltaMmk: -2500,
              authorizedActorId: 'owner-timestamp-fixture',
              authorizedActorLabel: 'Timestamp fixture owner',
              authorizationReceiptId: 'timestamp-fixture-receipt',
              authorizationProofKind:
                  shopCorrectionAuthorizationProofKindSignedV2,
              createdAtMillis: reversedAt,
              lines: const [],
            ),
          ),
        ]);
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: RecentSalesScreen(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                myanmar: false,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final screenContext = tester.element(find.byType(RecentSalesScreen));
          final localizations = MaterialLocalizations.of(screenContext);
          String compactTimestamp(int millis) {
            final date = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
            return '${localizations.formatShortDate(date)} '
                '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
          }

          String fullTimestamp(int millis) {
            final date = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
            return '${localizations.formatMediumDate(date)} '
                '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
          }

          final reversedLabel = 'Reversed ${compactTimestamp(reversedAt)}';
          final soldLabel = 'Sold ${compactTimestamp(soldAt)}';
          expect(find.text(reversedLabel), findsOneWidget);
          expect(find.text(soldLabel), findsOneWidget);
          final colors = Theme.of(screenContext).colorScheme;
          expect(
            tester.widget<Text>(find.text(reversedLabel)).style?.color,
            colors.error,
          );
          expect(
            tester.widget<Text>(find.text(reversedLabel)).style?.fontWeight,
            FontWeight.w700,
          );
          expect(
            tester.widget<Text>(find.text(soldLabel)).style?.color,
            colors.onSurfaceVariant,
          );

          await tester.tap(find.text('2,500 MMK'));
          await tester.pumpAndSettle();
          expect(
            find.text('Original sale: ${fullTimestamp(soldAt)}'),
            findsOneWidget,
          );
          expect(
            find.text('Reversed: ${fullTimestamp(reversedAt)}'),
            findsOneWidget,
          );

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await tester.pumpWidget(
            MaterialApp(
              home: RecentSalesScreen(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                myanmar: true,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text(shopMmk(2500, myanmar: true)));
          await tester.pumpAndSettle();
          Finder myanmarTextStartingWith(String prefix) =>
              find.byWidgetPredicate(
                (widget) =>
                    widget is Text &&
                    (widget.data?.startsWith(prefix) ?? false),
                description: 'Myanmar text starting with "$prefix"',
              );
          expect(myanmarTextStartingWith('မူလရောင်းချိန်: '), findsOneWidget);
          expect(myanmarTextStartingWith('ရောင်းချိန်: '), findsNothing);
          expect(myanmarTextStartingWith('ပြန်လှန်ချိန်: '), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    for (final myanmar in const [false, true]) {
      testWidgets('migrated correction evidence is explicitly unverified in '
          '${myanmar ? 'Burmese' : 'English'}', (tester) async {
        _usePhoneViewport(tester);
        final recordedAt = DateTime(
          2026,
          10,
          22,
          17,
          40,
        ).millisecondsSinceEpoch;
        final database = _RecentSalesFixtureDatabase([
          ShopSaleReceipt(
            id: 'legacy-proof-sale',
            operationId: 'legacy-proof-sale-operation',
            totalMmk: 2500,
            createdAtMillis: recordedAt - 1000,
            paymentMethod: 'kbzpay',
            lines: const [
              ShopSaleReceiptLine(
                id: 'legacy-proof-sale-line',
                productId: 'legacy-proof-tea',
                productName: 'Tea',
                unitPriceMmk: 2500,
                quantity: 1,
                lineTotalMmk: 2500,
              ),
            ],
            reversal: ShopSaleReversal(
              id: 'legacy-proof-reversal',
              operationId: 'legacy-proof-reversal-operation',
              saleId: 'legacy-proof-sale',
              originalTotalMmk: 2500,
              originalPaymentMethod: 'kbzpay',
              originalCreatedAtMillis: recordedAt - 1000,
              restockItems: false,
              reason: 'Migrated audit fixture',
              paymentResolution: 'external_pending',
              cashDrawerDeltaMmk: 0,
              authorizedActorId: 'owner-legacy-fixture',
              authorizedActorLabel: 'Legacy fixture owner',
              authorizationReceiptId: 'legacy-fixture-receipt',
              authorizationProofKind:
                  shopCorrectionAuthorizationProofKindLegacyV1,
              createdAtMillis: recordedAt,
              walletReconciliationOutcome: 'money_returned',
              walletEvidenceReference: 'Legacy provider reference',
              walletReconciledActorLabel: 'Legacy fixture owner',
              walletReconciledAtMillis: recordedAt + 1000,
              walletReconciliationProofKind:
                  shopCorrectionAuthorizationProofKindLegacyV1,
              lines: const [],
            ),
          ),
        ]);
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: RecentSalesScreen(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                myanmar: myanmar,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text(myanmar ? '၂,၅၀၀ ကျပ်' : '2,500 MMK'));
          await tester.pumpAndSettle();

          expect(
            find.text(
              myanmar
                  ? 'ပြင်ဆင်မှုခွင့်ပြုချက်: မှတ်တမ်းဟောင်းမှ ပြောင်းရွှေ့ထားပြီး ဆာဗာခွင့်ပြုချက်ကို အတည်မပြုထားပါ။'
                  : 'Correction authorization: Migrated record — server authorization unverified.',
            ),
            findsOneWidget,
          );
          expect(
            find.text(
              myanmar
                  ? 'Wallet စာရင်းညှိခြင်း ခွင့်ပြုချက်: မှတ်တမ်းဟောင်းမှ ပြောင်းရွှေ့ထားပြီး ဆာဗာခွင့်ပြုချက်ကို အတည်မပြုထားပါ။'
                  : 'Wallet reconciliation authorization: Migrated record — server authorization unverified.',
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

    testWidgets(
      'production-null test seam shows printer without creating transport',
      (tester) async {
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://example.invalid',
              initialMyanmar: false,
              runtimeCapabilities: ShopRuntimeCapabilities.production,
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find
                .descendant(
                  of: find.byType(AppBar),
                  matching: find.byIcon(Icons.settings_outlined),
                )
                .first,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Receipt printer'));
          await tester.pumpAndSettle();
          expect(find.text('Find printers'), findsOneWidget);
          await tester.tap(find.text('Find printers'));
          await tester.pumpAndSettle();
          expect(
            find.text('Printer access is unavailable in this preview.'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await database.close();
        }
      },
    );

    testWidgets('synthetic QA hides external printer settings', (tester) async {
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: '',
            initialMyanmar: false,
            runtimeCapabilities: ShopRuntimeCapabilities.syntheticQa,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Synthetic QA data · not a customer store'),
          findsOneWidget,
        );
        await tester.tap(
          find
              .descendant(
                of: find.byType(AppBar),
                matching: find.byIcon(Icons.settings_outlined),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Receipt printer'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await database.close();
      }
    });

    for (final configuration in const [
      (width: 820.0, height: 1000.0, viewport: 'tablet'),
      (width: 1269.0, height: 716.0, viewport: 'Windows'),
    ]) {
      for (final myanmar in <bool>[false, true]) {
        testWidgets('synthetic QA banner stays compact at the bottom on '
            '${configuration.viewport} (${myanmar ? 'MY' : 'EN'}, enlarged)', (
          tester,
        ) async {
          tester.view.physicalSize = Size(
            configuration.width,
            configuration.height,
          );
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.5;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final semantics = tester.ensureSemantics();
          final database = ShopDatabase(NativeDatabase.memory());
          final visibleText = myanmar
              ? 'စမ်းသပ်ဒေတာသာ · ဖောက်သည်ဆိုင် မဟုတ်ပါ'
              : 'Synthetic QA data · not a customer store';
          final semanticsLabel = myanmar
              ? 'စမ်းသပ်ဒေတာသာ ဖြစ်သည်။ ဖောက်သည်ဆိုင် မဟုတ်ပါ။'
              : 'Synthetic QA data. Not a customer store.';
          try {
            await tester.pumpWidget(
              ShopApp(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                authClient: null,
                apiBaseUrl: '',
                initialMyanmar: myanmar,
                runtimeCapabilities: ShopRuntimeCapabilities.syntheticQa,
              ),
            );
            await tester.pumpAndSettle();

            final banner = find.byKey(
              const ValueKey('shop-synthetic-qa-banner'),
            );
            expect(banner, findsOneWidget);
            expect(find.text(visibleText), findsOneWidget);
            expect(find.bySemanticsLabel(semanticsLabel), findsOneWidget);
            final bannerRect = tester.getRect(banner);
            final textRect = tester.getRect(find.text(visibleText));
            final contentRect = tester.getRect(find.byType(Navigator).first);
            expect(bannerRect.width, closeTo(configuration.width, 0.01));
            expect(bannerRect.height, inInclusiveRange(24, 48));
            expect(bannerRect.bottom, closeTo(configuration.height, 0.01));
            expect(contentRect.bottom, lessThanOrEqualTo(bannerRect.top));
            expect(textRect.left, greaterThanOrEqualTo(bannerRect.left));
            expect(textRect.top, greaterThanOrEqualTo(bannerRect.top));
            expect(textRect.right, lessThanOrEqualTo(bannerRect.right));
            expect(textRect.bottom, lessThanOrEqualTo(bannerRect.bottom));
            expect(
              MediaQuery.textScalerOf(tester.element(find.text(visibleText)))
                  .scale(14),
              closeTo(21, 0.01),
            );
            final bannerText = tester.widget<Text>(find.text(visibleText));
            expect(
              bannerText.style?.fontFamily,
              myanmar ? 'NotoSansMyanmarUI' : 'Inter',
            );
            expect(
              bannerText.style?.fontFamilyFallback,
              myanmar
                  ? const ['NotoSansMyanmar', 'Inter']
                  : const ['NotoSansMyanmarUI', 'NotoSansMyanmar'],
            );
            expect(bannerText.style?.fontSize, myanmar ? 13 : 12);
            expect(bannerText.style?.height, myanmar ? 1.35 : 1.25);
            expect(bannerText.style?.fontWeight, FontWeight.w700);
            expect(bannerText.style?.decoration, TextDecoration.none);
            expect(
              bannerText.style?.color,
              Theme.of(tester.element(banner)).colorScheme.onSurface,
            );
            expect(tester.takeException(), isNull);

            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
            await tester.pumpWidget(
              ShopApp(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://example.invalid',
                initialMyanmar: myanmar,
                runtimeCapabilities: ShopRuntimeCapabilities.production,
              ),
            );
            await tester.pumpAndSettle();
            expect(banner, findsNothing);
            expect(find.text(visibleText), findsNothing);
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            semantics.dispose();
            await database.close();
          }
        });
      }
    }

    for (final width in <double>[390, 1200]) {
      for (final myanmar in <bool>[false, true]) {
        for (final reversed in <bool>[false, true]) {
          testWidgets(
            'Today gross detail is useful at $width (Myanmar $myanmar, reversed $reversed)',
            (tester) async {
              tester.view.physicalSize = Size(width, 840);
              tester.view.devicePixelRatio = 1;
              addTearDown(tester.view.resetPhysicalSize);
              addTearDown(tester.view.resetDevicePixelRatio);
              SharedPreferences.setMockInitialValues({});
              final database = ShopDatabase.withCorrectionReceiptVerifier(
                executor: NativeDatabase.memory(),
                correctionReceiptVerifier: _widgetCorrectionReceiptVerifier,
                testOnlyAllowUnconsumedAuthorization: true,
              );
              try {
                await _attachWidgetWorkspace(database);
                await database.addProduct(
                  id: 'summary-tea',
                  name: 'Tea',
                  priceMmk: 2500,
                  openingStock: 2,
                );
                await database.openManagedTestCashShift(
                  operationId: 'summary-shift',
                  operatorLabel: 'May',
                  openingFloatMmk: 5000,
                );
                final sale = await database.recordManagedTestCashSale(
                  operationId: 'summary-sale',
                  lines: const [
                    ShopSaleLineInput(productId: 'summary-tea', quantity: 1),
                  ],
                );
                if (reversed) {
                  final command = await database.previewFullSaleReversal(
                    operationId: 'summary-correction',
                    saleId: sale.id,
                    restockItems: true,
                    reason: 'Customer returned the full sale',
                    confirmCashReturned: true,
                  );
                  await database.recordAuthorizedFullSaleReversal(
                    command: command,
                    authorization: await _widgetCorrectionAuthorization(
                      command.commandDigest,
                      capability: 'shop.sale.reverse',
                      receiptId: 'summary-correction-receipt',
                    ),
                  );
                }
                await tester.pumpWidget(
                  ShopApp(
                    testOnlyAllowMissingRuntimeScope: true,
                    database: database,
                    authClient: null,
                    apiBaseUrl: '',
                    initialMyanmar: myanmar,
                  ),
                );
                await tester.pumpAndSettle(
                  const Duration(milliseconds: 100),
                  EnginePhase.sendSemanticsUpdate,
                  const Duration(seconds: 20),
                );
                expect(
                  find.text(
                    myanmar ? 'ယနေ့အသားတင်ရောင်းအား' : 'Net sales today',
                  ),
                  findsOneWidget,
                );
                expect(
                  find.textContaining(
                    myanmar ? 'စုစုပေါင်းမှတ်တမ်း:' : 'Gross recorded:',
                  ),
                  reversed ? findsOneWidget : findsNothing,
                );
                final netCard = find.ancestor(
                  of: find.text(
                    myanmar ? 'ယနေ့အသားတင်ရောင်းအား' : 'Net sales today',
                  ),
                  matching: find.byType(Card),
                );
                expect(netCard, findsOneWidget);
                expect(
                  find.descendant(
                    of: netCard,
                    matching: find.text(
                      shopMmk(reversed ? 0 : 2500, myanmar: myanmar),
                    ),
                  ),
                  findsOneWidget,
                );
                expect(tester.takeException(), isNull);
              } finally {
                await tester.pumpWidget(const SizedBox.shrink());
                await database.close();
              }
            },
          );
        }
      }
    }

    testWidgets(
      'cash reversal reports net and audit detail without ordinary reprint',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final database = ShopDatabase.withCorrectionReceiptVerifier(
          executor: NativeDatabase.memory(),
          correctionReceiptVerifier: _widgetCorrectionReceiptVerifier,
          testOnlyAllowUnconsumedAuthorization: true,
        );
        try {
          await _attachWidgetWorkspace(database);
          await database.addProduct(
            id: 'reversed-tea',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 2,
          );
          await database.openManagedTestCashShift(
            operationId: 'reversed-shift',
            operatorLabel: 'May',
            openingFloatMmk: 5000,
          );
          final sale = await database.recordManagedTestCashSale(
            operationId: 'reversed-sale',
            lines: const [
              ShopSaleLineInput(productId: 'reversed-tea', quantity: 1),
            ],
          );
          final command = await database.previewFullSaleReversal(
            operationId: 'reversed-sale-correction',
            saleId: sale.id,
            restockItems: true,
            reason: 'Customer returned the full sale',
            confirmCashReturned: true,
          );
          await database.recordAuthorizedFullSaleReversal(
            command: command,
            authorization: await _widgetCorrectionAuthorization(
              command.commandDigest,
              capability: 'shop.sale.reverse',
              receiptId: 'widget-cash-reversal-receipt',
            ),
          );

          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: false,
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Net sales today'), findsOneWidget);
          expect(find.text('Gross recorded: 2,500 MMK'), findsOneWidget);
          expect(find.text('Reversals today'), findsOneWidget);
          expect(find.text('1 · 2,500 MMK'), findsOneWidget);

          await tester.pumpWidget(
            MaterialApp(
              home: RecentSalesScreen(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                myanmar: false,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('2,500 MMK'));
          await tester.pumpAndSettle();
          expect(
            find.text('Reversed — original sale retained'),
            findsOneWidget,
          );
          expect(
            find.text('Reason: Customer returned the full sale'),
            findsOneWidget,
          );
          expect(
            find.text('Recorded actor: Widget test owner'),
            findsOneWidget,
          );
          expect(
            find.text('All original quantities were returned to stock.'),
            findsOneWidget,
          );
          expect(find.text('Reprint receipt'), findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets(
      'wallet reversal never presents local pending as money returned',
      (tester) async {
        final database = ShopDatabase.withCorrectionReceiptVerifier(
          executor: NativeDatabase.memory(),
          correctionReceiptVerifier: _widgetCorrectionReceiptVerifier,
          testOnlyAllowUnconsumedAuthorization: true,
        );
        try {
          await _attachWidgetWorkspace(database);
          await database.addProduct(
            id: 'wallet-reversed-water',
            name: 'Water',
            priceMmk: 1000,
            openingStock: 2,
          );
          const lines = [
            ShopSaleLineInput(productId: 'wallet-reversed-water', quantity: 1),
          ];
          await database.createWalletCheckoutIntent(
            operationId: 'widget-wallet-sale',
            merchant: MerchantWalletSetup(
              provider: 'KBZPay',
              merchantPhone: null,
              officialQrPayload: _testStaticMmqr(),
              issuerConfirmed: true,
            ),
            lines: lines,
          );
          final sale = await database.recordManagedTestSale(
            operationId: 'widget-wallet-sale',
            lines: lines,
            paymentMethod: 'kbzpay',
            walletCheckoutOperationId: 'widget-wallet-sale',
          );
          final command = await database.previewFullSaleReversal(
            operationId: 'widget-wallet-reversal',
            saleId: sale.id,
            restockItems: false,
            reason: 'Duplicate local record',
            confirmCashReturned: false,
          );
          await database.recordAuthorizedFullSaleReversal(
            command: command,
            authorization: await _widgetCorrectionAuthorization(
              command.commandDigest,
              capability: 'shop.sale.reverse',
              receiptId: 'widget-wallet-reversal-receipt',
            ),
          );

          await tester.pumpWidget(
            MaterialApp(
              home: RecentSalesScreen(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                myanmar: false,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('1,000 MMK'));
          await tester.pumpAndSettle();
          expect(
            find.text(
              'Wallet reconciliation pending. No outgoing money return has been verified.',
            ),
            findsOneWidget,
          );
          expect(find.textContaining('Money returned was'), findsNothing);
          expect(find.text('Reprint receipt'), findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    for (final outcome in const ['money_returned', 'payment_not_received']) {
      testWidgets('confirmed wallet $outcome shows its evidence-backed outcome', (
        tester,
      ) async {
        final database = ShopDatabase.withCorrectionReceiptVerifier(
          executor: NativeDatabase.memory(),
          correctionReceiptVerifier: _widgetCorrectionReceiptVerifier,
          testOnlyAllowUnconsumedAuthorization: true,
        );
        try {
          await _attachWidgetWorkspace(database);
          final operationPrefix = 'widget-wallet-$outcome';
          final productId = '$operationPrefix-water';
          await database.addProduct(
            id: productId,
            name: 'Water',
            priceMmk: 1000,
            openingStock: 2,
          );
          final lines = [ShopSaleLineInput(productId: productId, quantity: 1)];
          await database.createWalletCheckoutIntent(
            operationId: '$operationPrefix-sale',
            merchant: MerchantWalletSetup(
              provider: 'KBZPay',
              merchantPhone: null,
              officialQrPayload: _testStaticMmqr(),
              issuerConfirmed: true,
            ),
            lines: lines,
          );
          final sale = await database.recordManagedTestSale(
            operationId: '$operationPrefix-sale',
            lines: lines,
            paymentMethod: 'kbzpay',
            walletCheckoutOperationId: '$operationPrefix-sale',
          );
          final reversalCommand = await database.previewFullSaleReversal(
            operationId: '$operationPrefix-reversal',
            saleId: sale.id,
            restockItems: false,
            reason: 'Correct the full wallet sale',
            confirmCashReturned: false,
          );
          final reversal = await database.recordAuthorizedFullSaleReversal(
            command: reversalCommand,
            authorization: await _widgetCorrectionAuthorization(
              reversalCommand.commandDigest,
              capability: 'shop.sale.reverse',
              receiptId: '$operationPrefix-reversal-receipt',
            ),
          );
          final evidenceReference = 'Provider case $outcome';
          final reconciliationCommand = await database
              .previewWalletReconciliation(
                operationId: '$operationPrefix-reconciliation',
                reversalId: reversal.id,
                outcome: outcome,
                evidenceReference: evidenceReference,
              );
          final reconciled = await database
              .recordAuthorizedWalletReconciliation(
                command: reconciliationCommand,
                authorization: await _widgetCorrectionAuthorization(
                  reconciliationCommand.commandDigest,
                  capability: 'shop.sale.reconcile_wallet',
                  receiptId: '$operationPrefix-reconciliation-receipt',
                ),
              );

          await tester.pumpWidget(
            MaterialApp(
              home: RecentSalesScreen(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                myanmar: false,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('1,000 MMK'));
          await tester.pumpAndSettle();

          final moneyReturnedCopy =
              'Money returned was separately confirmed with provider evidence.';
          final paymentNotReceivedCopy =
              'The original wallet payment was separately confirmed not received; no money return was recorded.';
          final expectedCopy = outcome == 'money_returned'
              ? moneyReturnedCopy
              : paymentNotReceivedCopy;
          final unexpectedCopy = outcome == 'money_returned'
              ? paymentNotReceivedCopy
              : moneyReturnedCopy;
          expect(find.text(expectedCopy), findsOneWidget);
          expect(find.text(unexpectedCopy), findsNothing);
          expect(
            find.text('Evidence reference: $evidenceReference'),
            findsOneWidget,
          );
          expect(
            find.text('Recorded actor: Widget test owner'),
            findsOneWidget,
          );

          final screenContext = tester.element(find.byType(RecentSalesScreen));
          final localizations = MaterialLocalizations.of(screenContext);
          final reconciledAt = DateTime.fromMillisecondsSinceEpoch(
            reconciled.walletReconciledAtMillis!,
          ).toLocal();
          final reconciledTimestamp =
              '${localizations.formatMediumDate(reconciledAt)} '
              '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(reconciledAt))}';
          expect(
            find.text('Reconciled: $reconciledTimestamp · Widget test owner'),
            findsOneWidget,
          );
          expect(
            find.textContaining('Wallet reconciliation pending.'),
            findsNothing,
          );
          expect(find.text('Reprint receipt'), findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      });
    }

    testWidgets('saved sale reprints without recording another sale', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        shopReceiptPrinterHostKey: '192.168.20.9',
      });
      const range = (ip: '192.168.20.10', mask: '255.255.255.248');
      final settings = ReceiptPrinterSettings(
        testOnlyAllowMissingRuntimeScope: true,
        rangeProvider: () async => range,
        session: VerifiedPrinterSession(),
      );
      final candidate = (await PrinterDiscoveryService(
        rangeProvider: () async => range,
        probe: (host, port) async => host == '192.168.20.9',
        testOnlyAllowMissingRuntimeScope: true,
      ).scan()).printers.single;
      await settings.saveAfterTest(candidate);

      final database = ShopDatabase(NativeDatabase.memory());
      await database.addProduct(
        id: 'tea',
        name: 'Tea',
        priceMmk: 2500,
        openingStock: 2,
      );
      await database.recordCashSale(
        operationId: 'saved-sale',
        lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
      );
      final stockMovements = await database.countStockMovements();
      final outboxOperations = await database.countOutboxOperations();
      final sent = <ShopSaleReceipt>[];
      await tester.pumpWidget(
        MaterialApp(
          home: RecentSalesScreen(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            myanmar: false,
            reprintService: ReceiptReprintService(
              settings: settings,
              send: (host, receipt, myanmar) async {
                expect(host, '192.168.20.9');
                expect(myanmar, isFalse);
                sent.add(receipt);
              },
              testOnlyAllowMissingRuntimeScope: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('2,500 MMK'));
      await tester.pumpAndSettle();
      expect(find.text('Reprint receipt'), findsOneWidget);
      final reprintAction = tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Reprint receipt'),
          )
          .onPressed!;
      reprintAction();
      reprintAction();
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('shop-saved-receipt-reprint-confirm'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Receipt saved-sale'), findsOneWidget);
      expect(sent, isEmpty);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(sent, isEmpty);

      await tester.tap(find.text('2,500 MMK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reprint receipt'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(sent, isEmpty);

      await tester.tap(find.text('2,500 MMK'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.bySemanticsIdentifier('shop.saved-receipt.reprint'),
      );
      await tester.pumpAndSettle();
      expect(sent, isEmpty);
      await tester.tap(
        find.byKey(const ValueKey('shop-saved-receipt-reprint-confirm')),
      );
      await tester.pumpAndSettle();

      expect(sent, hasLength(1));
      expect(sent.single.id, 'saved-sale');
      expect(sent.single.lines.single.productName, 'Tea');
      expect(await database.countSales(), 1);
      expect((await database.readActiveProducts()).single.onHand, 1);
      expect(await database.countStockMovements(), stockMovements);
      expect(await database.countOutboxOperations(), outboxOperations);
      expect(find.text('Receipt sent to printer.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await database.close();
    });

    testWidgets(
      'retained Counter requires fresh confirmation after Sales establishes printer trust',
      (tester) async {
        _usePhoneViewport(tester);
        SharedPreferences.setMockInitialValues({
          shopReceiptPrinterHostKey: '192.168.20.9',
        });
        final root = Directory.systemTemp;
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          final runtimeScope = await _widgetProductionRuntimeScope(root);
          const range = (ip: '192.168.20.10', mask: '255.255.255.248');
          final coordinator = ReceiptPrinterSettingsCoordinator.forTesting();
          final settings = ReceiptPrinterSettings(
            runtimeScope: runtimeScope,
            rangeProvider: () async => range,
            session: VerifiedPrinterSession(),
            testOnlyAllowMissingRuntimeScope: true,
            testOnlyCoordinator: coordinator,
          );
          await database.addProduct(
            id: 'tea-retained-trust',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 2,
          );
          final sends = <String>[];
          final harnessKey = GlobalKey<_RetainedReceiptScreensHarnessState>();
          await tester.pumpWidget(
            MaterialApp(
              home: _RetainedReceiptScreensHarness(
                key: harnessKey,
                database: database,
                runtimeScope: runtimeScope,
                settings: settings,
                myanmar: false,
                sender: (host, receipt, myanmar) async {
                  expect(host, '192.168.20.9');
                  expect(myanmar, isFalse);
                  sends.add(receipt.id);
                },
              ),
            ),
          );
          await tester.pumpAndSettle();
          await _completeWidgetCashSale(
            tester,
            productId: 'tea-retained-trust',
            myanmar: false,
          );
          expect(find.text('Test printer'), findsOneWidget);
          expect(sends, isEmpty);
          final sale = (await database.readRecentSales()).single;
          final movements = await database.countStockMovements();
          final outbox = await database.countOutboxOperations();

          final candidate = (await PrinterDiscoveryService(
            runtimeScope: runtimeScope,
            rangeProvider: () async => range,
            probe: (host, port) async => host == '192.168.20.9',
          ).scan()).printers.single;
          await settings.saveAfterTest(candidate);

          harnessKey.currentState!.showSales();
          await tester.pumpAndSettle();
          await tester.tap(find.text('2,500 MMK'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Reprint receipt'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('shop-saved-receipt-reprint-confirm')),
          );
          await tester.pumpAndSettle();
          expect(sends, [sale.id]);

          harnessKey.currentState!.showCounter();
          await tester.pumpAndSettle();
          await tester.tap(find.text('Test printer'));
          await tester.pumpAndSettle();
          expect(find.byType(PrinterSetupScreen), findsOneWidget);
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('shop-reprint-paper-checked-confirm')),
            findsOneWidget,
          );
          expect(sends, [sale.id]);
          await tester.tap(
            find.byKey(const ValueKey('shop-reprint-paper-checked-confirm')),
          );
          await tester.pumpAndSettle();
          expect(sends, [sale.id, sale.id]);
          expect(await database.countSales(), 1);
          expect((await database.readActiveProducts()).single.onHand, 1);
          expect(await database.countStockMovements(), movements);
          expect(await database.countOutboxOperations(), outbox);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets('retained Counter and Sales serialize the same saved receipt', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      SharedPreferences.setMockInitialValues({});
      final root = Directory.systemTemp;
      final database = ShopDatabase(NativeDatabase.memory());
      final heldSend = Completer<void>();
      try {
        final runtimeScope = await _widgetProductionRuntimeScope(root);
        const range = (ip: '192.168.20.10', mask: '255.255.255.248');
        final settings = ReceiptPrinterSettings(
          runtimeScope: runtimeScope,
          rangeProvider: () async => range,
          session: VerifiedPrinterSession(),
        );
        final candidate = (await PrinterDiscoveryService(
          runtimeScope: runtimeScope,
          rangeProvider: () async => range,
          probe: (host, port) async => host == '192.168.20.9',
        ).scan()).printers.single;
        await settings.saveAfterTest(candidate);
        await database.addProduct(
          id: 'tea-retained-overlap',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 2,
        );
        final sends = <String>[];
        final harnessKey = GlobalKey<_RetainedReceiptScreensHarnessState>();
        await tester.pumpWidget(
          MaterialApp(
            home: _RetainedReceiptScreensHarness(
              key: harnessKey,
              database: database,
              runtimeScope: runtimeScope,
              settings: settings,
              myanmar: false,
              sender: (host, receipt, myanmar) async {
                sends.add(receipt.id);
                if (sends.length == 2) await heldSend.future;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _completeWidgetCashSale(
          tester,
          productId: 'tea-retained-overlap',
          myanmar: false,
        );
        expect(sends, hasLength(1));
        final saleId = sends.single;
        final movements = await database.countStockMovements();
        final outbox = await database.countOutboxOperations();

        harnessKey.currentState!.showSales();
        await tester.pumpAndSettle();
        await tester.tap(find.text('2,500 MMK'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Reprint receipt'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('shop-saved-receipt-reprint-confirm')),
        );
        for (var attempt = 0; attempt < 20 && sends.length < 2; attempt++) {
          await tester.pump(const Duration(milliseconds: 10));
        }
        expect(sends, [saleId, saleId]);

        harnessKey.currentState!.showCounter();
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('shop-sale-completion-reprint')),
        );
        await tester.pump();
        expect(sends, [saleId, saleId]);
        expect(
          find.byKey(const ValueKey('shop-reprint-paper-checked-confirm')),
          findsNothing,
        );
        expect(
          find.text('This receipt is already being sent.'),
          findsOneWidget,
        );

        heldSend.complete();
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('shop-sale-completion-reprint')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('shop-reprint-paper-checked-confirm')),
          findsOneWidget,
        );
        expect(sends, [saleId, saleId]);
        await tester.tap(
          find.byKey(const ValueKey('shop-reprint-paper-checked-confirm')),
        );
        await tester.pumpAndSettle();
        expect(sends, [saleId, saleId, saleId]);
        expect(await database.countSales(), 1);
        expect((await database.readActiveProducts()).single.onHand, 1);
        expect(await database.countStockMovements(), movements);
        expect(await database.countOutboxOperations(), outbox);
        expect(tester.takeException(), isNull);
      } finally {
        if (!heldSend.isCompleted) heldSend.complete();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets(
      'stale retained receipt cannot print after a persisted reversal in Myanmar',
      (tester) async {
        _usePhoneViewport(tester);
        SharedPreferences.setMockInitialValues({});
        final root = Directory.systemTemp;
        final database = ShopDatabase.withCorrectionReceiptVerifier(
          executor: NativeDatabase.memory(),
          correctionReceiptVerifier: _widgetCorrectionReceiptVerifier,
          testOnlyAllowUnconsumedAuthorization: true,
        );
        final heldReprint = Completer<void>();
        try {
          await _attachWidgetWorkspace(database);
          await database.openManagedTestCashShift(
            operationId: 'receipt-reversal-shift',
            operatorLabel: 'May',
            openingFloatMmk: 5000,
          );
          final staffContext = ShopStaffCommandContext.active(
            actorId: 'owner-widget-test',
            authorizer: await managedOwnerTestAuthorizer(database),
          );
          final runtimeScope = await _widgetProductionRuntimeScope(root);
          const range = (ip: '192.168.20.10', mask: '255.255.255.248');
          final settings = ReceiptPrinterSettings(
            runtimeScope: runtimeScope,
            rangeProvider: () async => range,
            session: VerifiedPrinterSession(),
          );
          final candidate = (await PrinterDiscoveryService(
            runtimeScope: runtimeScope,
            rangeProvider: () async => range,
            probe: (host, port) async => host == '192.168.20.9',
          ).scan()).printers.single;
          await settings.saveAfterTest(candidate);
          await database.addProduct(
            id: 'tea-retained-reversal',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 2,
          );
          final sends = <String>[];
          final harnessKey = GlobalKey<_RetainedReceiptScreensHarnessState>();
          await tester.pumpWidget(
            MaterialApp(
              home: _RetainedReceiptScreensHarness(
                key: harnessKey,
                database: database,
                runtimeScope: runtimeScope,
                settings: settings,
                myanmar: true,
                staffContext: staffContext,
                sender: (host, receipt, myanmar) async {
                  expect(myanmar, isTrue);
                  sends.add(receipt.id);
                  if (sends.length == 2) await heldReprint.future;
                },
              ),
            ),
          );
          await tester.pumpAndSettle();
          await _completeWidgetCashSale(
            tester,
            productId: 'tea-retained-reversal',
            myanmar: true,
          );
          expect(sends, hasLength(1));
          final staleReceipt = (await database.readRecentSales()).single;
          final command = await database.previewFullSaleReversal(
            operationId: 'receipt-reversal-operation',
            saleId: staleReceipt.id,
            restockItems: false,
            reason: 'Synthetic retained receipt reversal',
            confirmCashReturned: true,
          );
          final authorization = await _widgetCorrectionAuthorization(
            command.commandDigest,
            capability: 'shop.sale.reverse',
            receiptId: 'receipt-reversal-authorization',
          );

          harnessKey.currentState!.showSales(staleReceipt);
          await tester.pumpAndSettle();
          await tester.tap(find.text('ပြေစာပြန်ပုံနှိပ်ရန်'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('shop-saved-receipt-reprint-confirm')),
          );
          for (var attempt = 0; attempt < 20 && sends.length < 2; attempt++) {
            await tester.pump(const Duration(milliseconds: 10));
          }
          expect(sends, [staleReceipt.id, staleReceipt.id]);

          var reversalCompleted = false;
          final reversal = database
              .recordAuthorizedFullSaleReversal(
                command: command,
                authorization: authorization,
              )
              .then((value) {
                reversalCompleted = true;
                return value;
              });
          await tester.pump(const Duration(milliseconds: 50));
          expect(reversalCompleted, isFalse);
          expect(
            await database.readSaleReversalForSale(staleReceipt.id),
            isNull,
          );
          heldReprint.complete();
          await reversal;
          await tester.pumpAndSettle();
          expect(reversalCompleted, isTrue);
          final movements = await database.countStockMovements();
          final outbox = await database.countOutboxOperations();

          harnessKey.currentState!.showSales(staleReceipt);
          await tester.pumpAndSettle();
          expect(find.textContaining('ပြန်လှန်ပြီး'), findsWidgets);
          expect(
            find.bySemanticsIdentifier('shop.saved-receipt.reprint'),
            findsNothing,
          );
          await tester.tap(find.text('ပိတ်ရန်'));
          await tester.pumpAndSettle();

          harnessKey.currentState!.showCounter();
          await tester.pumpAndSettle();
          final reprint = find.byKey(
            const ValueKey('shop-sale-completion-reprint'),
          );
          final completionScrollable = find.descendant(
            of: find.byKey(const ValueKey('shop-sale-completion-scroll')),
            matching: find.byType(Scrollable),
          );
          expect(completionScrollable, findsOneWidget);
          await tester.scrollUntilVisible(
            reprint,
            80,
            scrollable: completionScrollable,
          );
          await tester.pumpAndSettle();
          expect(reprint.hitTestable(), findsOneWidget);
          await tester.tap(reprint);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('shop-reprint-paper-checked-confirm')),
          );
          await tester.pumpAndSettle();
          expect(sends, [staleReceipt.id, staleReceipt.id]);
          expect(
            find.text(
              'ဤအရောင်းကို ပြင်ဆင်ပြီးဖြစ်သည်။ မူလပြေစာကို မပို့ခဲ့ပါ။',
            ),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('shop-sale-completion-reprint')),
            findsNothing,
          );
          expect(await database.countSales(), 1);
          expect((await database.readActiveProducts()).single.onHand, 1);
          expect(await database.countStockMovements(), movements);
          expect(await database.countOutboxOperations(), outbox);
          expect(tester.takeException(), isNull);
        } finally {
          if (!heldReprint.isCompleted) heldReprint.complete();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    for (final myanmar in <bool>[false, true]) {
      testWidgets(
        'saved receipt warning stays reachable in short enlarged ${myanmar ? 'MY' : 'EN'}',
        (tester) async {
          tester.view.physicalSize = const Size(390, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          SharedPreferences.setMockInitialValues({});
          const range = (ip: '192.168.20.10', mask: '255.255.255.248');
          final settings = ReceiptPrinterSettings(
            testOnlyAllowMissingRuntimeScope: true,
            rangeProvider: () async => range,
            session: VerifiedPrinterSession(),
          );
          final candidate = (await PrinterDiscoveryService(
            testOnlyAllowMissingRuntimeScope: true,
            rangeProvider: () async => range,
            probe: (host, port) async => host == '192.168.20.9',
          ).scan()).printers.single;
          await settings.saveAfterTest(candidate);
          final database = ShopDatabase(NativeDatabase.memory());
          try {
            await database.addProduct(
              id: 'tea-short-warning',
              name: 'Tea',
              priceMmk: 2500,
              openingStock: 2,
            );
            final movementsBefore = await database.countStockMovements();
            final outboxBefore = await database.countOutboxOperations();
            var sends = 0;
            await tester.pumpWidget(
              MaterialApp(
                theme: ThemeData(
                  filledButtonTheme: FilledButtonThemeData(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                  ),
                  textButtonTheme: TextButtonThemeData(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                  ),
                ),
                home: ShopHome(
                  testOnlyAllowMissingRuntimeScope: true,
                  database: database,
                  authClient: null,
                  apiBaseUrl: 'https://example.invalid',
                  myanmar: myanmar,
                  onLanguageChanged: (_) {},
                  runtimeCapabilities: ShopRuntimeCapabilities.production,
                  receiptPrinterSettings: settings,
                  receiptPrintSender: (host, receipt, language) async {
                    sends += 1;
                    throw const SocketException(
                      'synthetic ambiguous receipt delivery',
                    );
                  },
                ),
              ),
            );
            await tester.pumpAndSettle();
            await _completeWidgetCashSale(
              tester,
              productId: 'tea-short-warning',
              myanmar: myanmar,
            );
            expect(sends, 1);
            final movements = await database.countStockMovements();
            final outbox = await database.countOutboxOperations();
            final errors = await _captureFlutterErrors(() async {
              tester.view.physicalSize = const Size(800, 390);
              tester.platformDispatcher.textScaleFactorTestValue = 1.5;
              await tester.pump();
              final reprint = find.byKey(
                const ValueKey('shop-sale-completion-reprint'),
              );
              await tester.scrollUntilVisible(
                reprint,
                80,
                scrollable: find.descendant(
                  of: find.byKey(const ValueKey('shop-sale-completion-scroll')),
                  matching: find.byType(Scrollable),
                ),
              );
              await tester.tap(reprint);
              await tester.pumpAndSettle();
            });
            expect(_boundedRenderOrigin(errors), 'unavailable');
            final dialog = tester.getRect(find.byType(AlertDialog));
            final confirm = tester.getRect(
              find.byKey(const ValueKey('shop-reprint-paper-checked-confirm')),
            );
            final backFinder = find.widgetWithText(
              TextButton,
              myanmar ? 'ပြန်သွားရန်' : 'Back',
            );
            final back = tester.getRect(backFinder);
            expect(confirm.height, greaterThanOrEqualTo(48));
            expect(back.height, greaterThanOrEqualTo(48));
            expect(dialog.contains(confirm.topLeft), isTrue);
            expect(dialog.contains(confirm.bottomRight), isTrue);
            expect(dialog.contains(back.topLeft), isTrue);
            expect(dialog.contains(back.bottomRight), isTrue);
            expect(confirm.overlaps(back), isFalse);
            expect(backFinder.hitTestable(), findsOneWidget);
            expect(sends, 1);
            await tester.tap(backFinder);
            await tester.pumpAndSettle();
            expect(sends, 1);

            final reprint = find.byKey(
              const ValueKey('shop-sale-completion-reprint'),
            );
            await tester.scrollUntilVisible(
              reprint,
              80,
              scrollable: find.descendant(
                of: find.byKey(const ValueKey('shop-sale-completion-scroll')),
                matching: find.byType(Scrollable),
              ),
            );
            await tester.tap(reprint);
            await tester.pumpAndSettle();
            final confirmFinder = find.byKey(
              const ValueKey('shop-reprint-paper-checked-confirm'),
            );
            expect(confirmFinder.hitTestable(), findsOneWidget);
            await tester.tap(confirmFinder);
            await tester.pumpAndSettle();
            expect(sends, 2);
            expect(await database.countSales(), 1);
            expect((await database.readActiveProducts()).single.onHand, 1);
            expect(await database.countStockMovements(), movementsBefore + 1);
            expect(await database.countStockMovements(), movements);
            expect(await database.countOutboxOperations(), outboxBefore + 1);
            expect(await database.countOutboxOperations(), outbox);
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            await database.close();
          }
        },
      );
    }

    testWidgets('printer width retest disables stale Use action', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final range = _MutablePrinterRange();
      final discovery = _PrinterSetupDiscoveryFake(range);
      final resetEntered = Completer<void>();
      final releaseReset = Completer<void>();
      final coordinator = ReceiptPrinterSettingsCoordinator.forTesting();
      var holdReset = false;
      final settings = ReceiptPrinterSettings(
        preferences: () async {
          if (holdReset) {
            holdReset = false;
            resetEntered.complete();
            await releaseReset.future;
          }
          return preferences;
        },
        rangeProvider: range.read,
        session: VerifiedPrinterSession(),
        testOnlyAllowMissingRuntimeScope: true,
        testOnlyCoordinator: coordinator,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PrinterSetupScreen(
            myanmar: false,
            testOnlyDiscoveryService: discovery,
            testOnlyPrinterSettings: settings,
            testOnlyAllowMissingRuntimeScope: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find printers'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test'));
      await tester.pumpAndSettle();
      final use = find.widgetWithText(FilledButton, 'Use for receipts');
      expect(use, findsOneWidget);
      expect(tester.widget<FilledButton>(use).onPressed, isNotNull);
      holdReset = true;
      await tester.tap(find.text('58 mm'));
      try {
        await tester.pump();
        expect(resetEntered.isCompleted, isTrue);
        expect(tester.widget<FilledButton>(use).onPressed, isNull);
      } finally {
        releaseReset.complete();
      }
      await tester.pumpAndSettle();
      expect(use, findsNothing);
      expect(await settings.readTrustedPrinter(), isNull);
      expect(tester.takeException(), isNull);
    });

    test(
      'printer fixture coordinators isolate blocked settings mutations',
      () async {
        const confirmedIdentity = 'AA:BB:CC:DD:EE:24|mm80';
        SharedPreferences.setMockInitialValues({
          shopReceiptBluetoothConfirmedKey: confirmedIdentity,
        });
        final preferences = await SharedPreferences.getInstance();
        final blockedPreferenceRead = Completer<void>();
        final releaseBlockedPreferenceRead = Completer<void>();
        final blockedCoordinator =
            ReceiptPrinterSettingsCoordinator.forTesting();
        final independentCoordinator =
            ReceiptPrinterSettingsCoordinator.forTesting();
        const range = (ip: '192.168.20.10', mask: '255.255.255.248');
        final blockedSettings = ReceiptPrinterSettings(
          preferences: () async {
            blockedPreferenceRead.complete();
            await releaseBlockedPreferenceRead.future;
            return preferences;
          },
          rangeProvider: () async => range,
          session: VerifiedPrinterSession(),
          testOnlyAllowMissingRuntimeScope: true,
          testOnlyCoordinator: blockedCoordinator,
        );
        final independentSettings = ReceiptPrinterSettings(
          preferences: () async => preferences,
          rangeProvider: () async => range,
          session: VerifiedPrinterSession(),
          testOnlyAllowMissingRuntimeScope: true,
          testOnlyCoordinator: independentCoordinator,
        );
        var blockedMutationCompleted = false;
        final blockedMutation = blockedSettings.requireRetest().then((_) {
          blockedMutationCompleted = true;
        });
        try {
          await blockedPreferenceRead.future;
          await independentSettings.requireRetest();
          expect(blockedMutationCompleted, isFalse);
          expect(
            await preferences.setString(
              shopReceiptBluetoothConfirmedKey,
              confirmedIdentity,
            ),
            isTrue,
          );
        } finally {
          if (!releaseBlockedPreferenceRead.isCompleted) {
            releaseBlockedPreferenceRead.complete();
          }
        }
        await blockedMutation;
        expect(blockedMutationCompleted, isTrue);
      },
    );

    testWidgets(
      'printer Wi-Fi change discards stale test before setup can be saved',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final range = _MutablePrinterRange();
        final discovery = _PrinterSetupDiscoveryFake(range);
        final settings = ReceiptPrinterSettings(
          rangeProvider: range.read,
          session: VerifiedPrinterSession(),
          testOnlyAllowMissingRuntimeScope: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: PrinterSetupScreen(
              myanmar: false,
              testOnlyDiscoveryService: discovery,
              testOnlyPrinterSettings: settings,
              testOnlyAllowMissingRuntimeScope: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Find printers'));
        await tester.pumpAndSettle();
        expect(find.text('Test'), findsOneWidget);

        await tester.tap(find.text('Test'));
        await tester.pumpAndSettle();
        expect(discovery.testReceiptsSent, 1);
        expect(find.text('Use for receipts'), findsOneWidget);

        range.value = (ip: '192.168.21.10', mask: '255.255.255.248');
        await tester.tap(find.text('Use for receipts'));
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Wi-Fi changed after the test. Find and test the printer again.',
          ),
          findsOneWidget,
        );
        expect(find.text('Use for receipts'), findsNothing);
        expect(find.text('Test'), findsOneWidget);
        expect(await settings.readHost(), isNull);

        range.value = (ip: '192.168.20.10', mask: '255.255.255.248');
        expect(await settings.readHost(), isNull);
        expect(discovery.testReceiptsSent, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Burmese paired-printer labels number identical rendered names within their group',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final bluetooth = BluetoothPrinterDiscoveryService(
          pairedDeviceProvider: () async => [
            const BluetoothPrinterDevice(
              name: 'Alpha printer',
              address: 'AA:BB:CC:DD:EE:30',
            ),
            const BluetoothPrinterDevice(
              name: 'AA:BB:CC:DD:EE:31',
              address: 'AA:BB:CC:DD:EE:31',
            ),
            const BluetoothPrinterDevice(
              name: 'တွဲထားသော ပရင်တာ',
              address: 'AA:BB:CC:DD:EE:32',
            ),
          ],
          sendTicket: (_, _) async => fail('listing must not print'),
          testOnlyAllowMissingRuntimeScope: true,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: PrinterSetupScreen(
              myanmar: true,
              testOnlyBluetoothService: bluetooth,
              testOnlyPrinterSettings: ReceiptPrinterSettings(
                rangeProvider: () async =>
                    (ip: '192.168.20.10', mask: '255.255.255.248'),
                session: VerifiedPrinterSession(),
                testOnlyAllowMissingRuntimeScope: true,
              ),
              testOnlyAllowMissingRuntimeScope: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final scan = find.byKey(const ValueKey('shop-bluetooth-printer-scan'));
        await tester.ensureVisible(scan);
        await tester.tap(scan);
        await tester.pumpAndSettle();
        expect(find.text('Alpha printer'), findsOneWidget);
        expect(find.text('တွဲထားသော ပရင်တာ · ၁'), findsOneWidget);
        expect(find.text('တွဲထားသော ပရင်တာ · ၂'), findsOneWidget);
        expect(find.textContaining('AA:BB:CC:DD:EE:'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Bluetooth setup scans only on tap and saves the exact paired address',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        var pairedReads = 0;
        var testSends = 0;
        String? testedAddress;
        final bluetooth = BluetoothPrinterDiscoveryService(
          pairedDeviceProvider: () async {
            pairedReads++;
            return [
              BluetoothPrinterDevice(
                name: 'Counter printer',
                address: 'AA:BB:CC:DD:EE:31',
              ),
              BluetoothPrinterDevice(
                name: 'Counter printer',
                address: 'AA:BB:CC:DD:EE:32',
              ),
            ];
          },
          sendTicket: (device, ticket) async {
            testSends++;
            testedAddress = device.address;
            expect(ticket.bytes, isNotEmpty);
          },
          testOnlyAllowMissingRuntimeScope: true,
        );
        final settings = ReceiptPrinterSettings(
          rangeProvider: () async =>
              (ip: '192.168.20.10', mask: '255.255.255.248'),
          session: VerifiedPrinterSession(),
          pairedDeviceProvider: () async => [
            const BluetoothPrinterDevice(
              name: 'Counter printer',
              address: 'AA:BB:CC:DD:EE:32',
            ),
          ],
          testOnlyAllowMissingRuntimeScope: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: PrinterSetupScreen(
              myanmar: false,
              testOnlyBluetoothService: bluetooth,
              testOnlyPrinterSettings: settings,
              testOnlyAllowMissingRuntimeScope: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(pairedReads, 0);
        expect(testSends, 0);

        final scan = find.byKey(const ValueKey('shop-bluetooth-printer-scan'));
        await tester.ensureVisible(scan);
        await tester.tap(scan);
        await tester.pumpAndSettle();
        expect(pairedReads, 1);
        expect(find.text('Counter printer · 1'), findsOneWidget);
        expect(find.text('Counter printer · 2'), findsOneWidget);
        expect(find.textContaining('AA:BB:CC:DD:EE:'), findsNothing);

        final selected = find.byKey(const ValueKey('shop-bluetooth-printer:1'));
        final testButton = find.descendant(
          of: selected,
          matching: find.text('Test once'),
        );
        await tester.scrollUntilVisible(
          testButton,
          160,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await tester.tap(testButton);
          final deadline = DateTime.now().add(const Duration(seconds: 5));
          while (testSends == 0 && DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(pairedReads, 2);
        expect(testSends, 1);
        expect(testedAddress, 'AA:BB:CC:DD:EE:32');
        expect(find.text('Did the test ticket print?'), findsOneWidget);
        expect(find.textContaining('AA:BB:CC:DD:EE:'), findsNothing);
        expect(await settings.readSavedPrinter(), isNull);
        await tester.runAsync(() async {
          await tester.tap(
            find.byKey(const ValueKey('shop-bluetooth-paper-confirmed')),
          );
          final deadline = DateTime.now().add(const Duration(seconds: 5));
          while (await settings.readSavedPrinter() == null &&
              DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pumpAndSettle();
        final trusted = await settings.readTrustedPrinter();
        expect(trusted, isA<BluetoothClassicReceiptPrinterTarget>());
        expect(
          (trusted! as BluetoothClassicReceiptPrinterTarget).address,
          'AA:BB:CC:DD:EE:32',
        );

        final narrowPaper = find.text('58 mm');
        await tester.ensureVisible(narrowPaper);
        await tester.tap(narrowPaper);
        await tester.pumpAndSettle();
        expect(await settings.readTrustedPrinter(), isNull);
        final originalPaper = find.text('80 mm');
        await tester.ensureVisible(originalPaper);
        await tester.tap(originalPaper);
        await tester.pumpAndSettle();
        expect(await settings.readTrustedPrinter(), isNull);
        expect(testSends, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Bluetooth unpaired recheck sends nothing and shows precise EN and MY guidance',
      (tester) async {
        const fixtures = [
          (
            myanmar: false,
            message: 'Printer is no longer paired. No test ticket was sent. Pair it in Android Settings, then scan again.',
          ),
          (
            myanmar: true,
            message: 'ပရင်တာကို ဘလူးတုသ်ဖြင့် တွဲထားခြင်း မရှိတော့ပါ။ စမ်းသပ်စာရွက် မပို့ရသေးပါ။ Android ဆက်တင်တွင် ပြန်တွဲပြီး ထပ်ရှာပါ။',
          ),
        ];

        for (final fixture in fixtures) {
          SharedPreferences.setMockInitialValues({});
          var pairedReads = 0;
          var testSends = 0;
          final bluetooth = BluetoothPrinterDiscoveryService(
            pairedDeviceProvider: () async {
              pairedReads++;
              if (pairedReads != 1) return <BluetoothPrinterDevice>[];
              return [
                BluetoothPrinterDevice(
                  name: 'Counter printer',
                  address: 'AA:BB:CC:DD:EE:33',
                ),
              ];
            },
            sendTicket: (_, _) async {
              testSends++;
            },
            testOnlyAllowMissingRuntimeScope: true,
          );
          final settings = ReceiptPrinterSettings(
            rangeProvider: () async =>
                (ip: '192.168.20.10', mask: '255.255.255.248'),
            session: VerifiedPrinterSession(),
            testOnlyAllowMissingRuntimeScope: true,
          );

          await tester.pumpWidget(
            MaterialApp(
              home: PrinterSetupScreen(
                myanmar: fixture.myanmar,
                testOnlyBluetoothService: bluetooth,
                testOnlyPrinterSettings: settings,
                testOnlyAllowMissingRuntimeScope: true,
              ),
            ),
          );
          await tester.pumpAndSettle();
          final scan = find.byKey(
            const ValueKey('shop-bluetooth-printer-scan'),
          );
          await tester.ensureVisible(scan);
          await tester.tap(scan);
          await tester.pumpAndSettle();

          final selected = find.byKey(
            const ValueKey('shop-bluetooth-printer:0'),
          );
          final testButton = find.descendant(
            of: selected,
            matching: find.byType(FilledButton),
          );
          await tester.ensureVisible(testButton);
          await tester.tap(testButton);
          await tester.pumpAndSettle();

          expect(pairedReads, 2);
          expect(testSends, 0);
          expect(find.text(fixture.message), findsOneWidget);
          expect(
            find.textContaining('Test delivery is uncertain'),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('shop-bluetooth-paper-confirmed')),
            findsNothing,
          );
          expect(selected, findsNothing);
          expect(await settings.readSavedPrinter(), isNull);
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      'Bluetooth permission denial saves nothing and never enables use',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        var pairedReads = 0;
        final bluetooth = BluetoothPrinterDiscoveryService(
          pairedDeviceProvider: () async {
            pairedReads++;
            throw const PrinterPermissionException('denied by fixture');
          },
          sendTicket: (_, _) async {
            fail('permission denial must not send a ticket');
          },
          testOnlyAllowMissingRuntimeScope: true,
        );
        final settings = ReceiptPrinterSettings(
          rangeProvider: () async =>
              (ip: '192.168.20.10', mask: '255.255.255.248'),
          session: VerifiedPrinterSession(),
          testOnlyAllowMissingRuntimeScope: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: PrinterSetupScreen(
              myanmar: false,
              testOnlyBluetoothService: bluetooth,
              testOnlyPrinterSettings: settings,
              testOnlyAllowMissingRuntimeScope: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(pairedReads, 0);
        final scan = find.byKey(const ValueKey('shop-bluetooth-printer-scan'));
        await tester.ensureVisible(scan);
        await tester.tap(scan);
        await tester.pumpAndSettle();

        expect(pairedReads, 1);
        expect(
          find.text(
            'Bluetooth permission was denied. Allow Nearby devices in Android Settings, then scan again.',
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('shop-bluetooth-paper-confirmed')),
          findsNothing,
        );
        expect(await settings.readSavedPrinter(), isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'ambiguous printer delivery never retries or mutates sale until operator retry',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        _usePhoneViewport(tester);
        final runtimeScope = await _widgetProductionRuntimeScope(
          Directory.systemTemp,
        );
        const range = (ip: '192.168.20.10', mask: '255.255.255.248');
        final settings = ReceiptPrinterSettings(
          runtimeScope: runtimeScope,
          rangeProvider: () async => range,
          session: VerifiedPrinterSession(),
        );
        final candidate = (await PrinterDiscoveryService(
          runtimeScope: runtimeScope,
          rangeProvider: () async => range,
          probe: (host, port) async => host == '192.168.20.9',
        ).scan()).printers.single;
        await settings.saveAfterTest(candidate);

        final database = ShopDatabase(NativeDatabase.memory());
        final thirdSendRelease = Completer<void>();
        final fourthSendRelease = Completer<void>();
        final sentReceiptIds = <String>[];
        final harnessKey = GlobalKey<_RetainedReceiptScreensHarnessState>();
        final reprintControl = find.byKey(
          const ValueKey('shop-sale-completion-reprint'),
        );

        Future<void> sendReceipt(
          String host,
          ShopSaleReceipt receipt,
          bool myanmar,
        ) async {
          expect(host, '192.168.20.9');
          sentReceiptIds.add(receipt.id);
          if (sentReceiptIds.length <= 2) {
            throw SocketException('connection closed after an ambiguous write');
          }
          if (sentReceiptIds.length == 3) {
            await thirdSendRelease.future;
          }
          if (sentReceiptIds.length == 4) {
            await fourthSendRelease.future;
          }
        }

        Future<void> openReprintConfirmation() async {
          final printStatus = find.byKey(
            const ValueKey('shop-sale-completion-print-status'),
          );
          final completionScrollable = find.descendant(
            of: find.byKey(const ValueKey('shop-sale-completion-scroll')),
            matching: find.byType(Scrollable),
          );
          expect(printStatus, findsOneWidget);
          expect(reprintControl, findsOneWidget);
          expect(completionScrollable, findsOneWidget);
          expect(
            tester.getRect(printStatus).bottom,
            lessThanOrEqualTo(tester.getRect(reprintControl).top),
          );
          await tester.scrollUntilVisible(
            reprintControl,
            80,
            scrollable: completionScrollable,
          );
          await tester.pumpAndSettle();
          expect(reprintControl.hitTestable(), findsOneWidget);
          expect(
            tester.getSize(reprintControl).shortestSide,
            greaterThanOrEqualTo(48),
          );
          await tester.tap(reprintControl);
          await tester.pumpAndSettle();
        }

        try {
          await database.addProduct(
            id: 'tea-ambiguous-print',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 3,
          );
          final stockMovementsBefore = await database.countStockMovements();
          final outboxBefore = await database.countOutboxOperations();
          await tester.pumpWidget(
            MaterialApp(
              home: _RetainedReceiptScreensHarness(
                key: harnessKey,
                database: database,
                runtimeScope: runtimeScope,
                settings: settings,
                sender: sendReceipt,
                myanmar: false,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('shop-catalog-row:tea-ambiguous-print')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Review sale'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Cash sale'));
          await tester.pumpAndSettle();
          if (find.text('Cash received?').evaluate().isEmpty) {
            await tester.tap(find.text('Cash sale'));
            await tester.pumpAndSettle();
          }
          await tester.tap(find.text('Complete sale'));
          await tester.pumpAndSettle();

          expect(sentReceiptIds, hasLength(1));
          expect(find.textContaining('printing unconfirmed'), findsOneWidget);
          expect(
            find.textContaining('receipt may have printed'),
            findsOneWidget,
          );
          expect(
            find.textContaining('check paper before retry'),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('shop-sale-completion-sale-status')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('shop-sale-completion-payment-status')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('shop-sale-completion-print-status')),
            findsOneWidget,
          );
          final completionSemantics = tester
              .getSemantics(
                find.byKey(
                  ValueKey('shop-sale-completion:${sentReceiptIds.single}'),
                ),
              )
              .getSemanticsData();
          expect(completionSemantics.flagsCollection.isLiveRegion, isTrue);
          ScaffoldMessenger.of(tester.element(find.byType(ShopHome)))
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(content: Text('Unrelated cashier message')),
            );
          await tester.pump();
          expect(find.text('Unrelated cashier message'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('shop-sale-completion-print-status')),
            findsOneWidget,
          );
          tester.view.physicalSize = const Size(820, 900);
          await tester.pump();
          expect(find.text('Print saved receipt'), findsOneWidget);
          expect(
            find.textContaining('receipt may have printed'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          tester.view.physicalSize = const Size(390, 800);
          await tester.pump();
          expect(await database.countSales(), 1);
          expect((await database.readActiveProducts()).single.onHand, 2);
          expect(
            await database.countStockMovements(),
            stockMovementsBefore + 1,
          );
          expect(await database.countOutboxOperations(), outboxBefore + 1);

          expect(find.text('Print saved receipt'), findsOneWidget);
          await openReprintConfirmation();
          expect(find.text('Check the paper before resending'), findsOneWidget);
          expect(sentReceiptIds, hasLength(1));
          await tester.tap(find.text('Back'));
          await tester.pumpAndSettle();
          expect(sentReceiptIds, hasLength(1));

          await openReprintConfirmation();
          await tester.tapAt(const Offset(4, 4));
          await tester.pumpAndSettle();
          expect(sentReceiptIds, hasLength(1));

          await openReprintConfirmation();
          expect(sentReceiptIds, hasLength(1));
          await tester.tap(
            find.byKey(const ValueKey('shop-reprint-paper-checked-confirm')),
          );
          await tester.pumpAndSettle();
          expect(sentReceiptIds, hasLength(2));
          expect(sentReceiptIds.toSet(), hasLength(1));
          expect(find.text('Print saved receipt'), findsOneWidget);
          expect(
            find.textContaining('receipt may have printed'),
            findsOneWidget,
          );
          expect(await database.countSales(), 1);
          expect((await database.readActiveProducts()).single.onHand, 2);
          expect(
            await database.countStockMovements(),
            stockMovementsBefore + 1,
          );
          expect(await database.countOutboxOperations(), outboxBefore + 1);

          await openReprintConfirmation();
          expect(sentReceiptIds, hasLength(2));
          await tester.tap(
            find.byKey(const ValueKey('shop-reprint-paper-checked-confirm')),
          );
          for (
            var attempt = 0;
            attempt < 20 && sentReceiptIds.length < 3;
            attempt++
          ) {
            await tester.pump(const Duration(milliseconds: 10));
          }
          expect(sentReceiptIds, hasLength(3));
          expect(
            tester
                .widget<FilledButton>(
                  find.byKey(const ValueKey('shop-sale-completion-reprint')),
                )
                .onPressed,
            isNull,
          );
          await tester.tap(
            find.byKey(const ValueKey('shop-sale-completion-reprint')),
            warnIfMissed: false,
          );
          await tester.pump();
          expect(sentReceiptIds, hasLength(3));
          expect(await database.countSales(), 1);
          expect((await database.readActiveProducts()).single.onHand, 2);
          expect(
            await database.countStockMovements(),
            stockMovementsBefore + 1,
          );
          expect(await database.countOutboxOperations(), outboxBefore + 1);

          final firstReceiptId = sentReceiptIds.first;
          expect(sentReceiptIds.toSet(), {firstReceiptId});
          final productFinder = find.byKey(
            const ValueKey('shop-catalog-row:tea-ambiguous-print'),
          );
          expect(productFinder, findsNothing);
          expect(
            tester
                .widget<FilledButton>(
                  find.byKey(const ValueKey('shop-sale-completion-new-sale')),
                )
                .onPressed,
            isNotNull,
          );
          await tester.tap(
            find.byKey(const ValueKey('shop-sale-completion-new-sale')),
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(productFinder);
          await tester.tap(productFinder);
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Review sale'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Cash sale'));
          await tester.pumpAndSettle();
          if (find.text('Cash received?').evaluate().isEmpty) {
            await tester.tap(find.text('Cash sale'));
            await tester.pumpAndSettle();
          }
          await tester.tap(find.text('Complete sale'));
          await tester.pumpAndSettle();

          expect(sentReceiptIds, hasLength(3));
          expect(sentReceiptIds.toSet(), {firstReceiptId});
          final persistedSales = await database.readRecentSales();
          expect(persistedSales, hasLength(2));
          final secondReceipt = persistedSales.singleWhere(
            (sale) => sale.id != firstReceiptId,
          );
          final secondReceiptId = secondReceipt.id;
          expect(secondReceiptId, isNot(firstReceiptId));
          thirdSendRelease.complete();
          await tester.pumpAndSettle();
          expect(find.text('Receipt sent to printer.'), findsNothing);
          expect(sentReceiptIds.sublist(0, 3), [
            firstReceiptId,
            firstReceiptId,
            firstReceiptId,
          ]);
          expect(await database.countSales(), 2);
          expect((await database.readActiveProducts()).single.onHand, 1);
          expect(
            await database.countStockMovements(),
            stockMovementsBefore + 2,
          );
          expect(await database.countOutboxOperations(), outboxBefore + 2);
          expect(
            find.byKey(ValueKey('shop-sale-completion:$firstReceiptId')),
            findsNothing,
          );
          expect(
            find.byKey(ValueKey('shop-sale-completion:$secondReceiptId')),
            findsOneWidget,
          );
          expect(
            find.textContaining('printer busy with another receipt'),
            findsOneWidget,
          );
          expect(reprintControl, findsNothing);
          await tester.tap(
            find.byKey(const ValueKey('shop-sale-completion-view')),
          );
          await tester.pumpAndSettle();

          Future<void> openSavedReceiptReprintConfirmation() async {
            if (find.text('Reprint receipt').evaluate().isEmpty) {
              harnessKey.currentState!.showSales(secondReceipt);
              await tester.pumpAndSettle();
            }
            expect(find.text('Reprint receipt'), findsOneWidget);
            await tester.tap(find.text('Reprint receipt'));
            await tester.pumpAndSettle();
            expect(find.text('Check paper before reprinting'), findsOneWidget);
          }

          await openSavedReceiptReprintConfirmation();
          expect(find.text('Check paper before reprinting'), findsOneWidget);
          expect(sentReceiptIds, hasLength(3));
          await tester.tap(find.text('Back'));
          await tester.pumpAndSettle();
          expect(sentReceiptIds, hasLength(3));

          await openSavedReceiptReprintConfirmation();
          await tester.tapAt(const Offset(4, 4));
          await tester.pumpAndSettle();
          expect(sentReceiptIds, hasLength(3));

          await openSavedReceiptReprintConfirmation();
          expect(sentReceiptIds, hasLength(3));
          await tester.tap(
            find.byKey(const ValueKey('shop-saved-receipt-reprint-confirm')),
          );
          for (
            var attempt = 0;
            attempt < 20 && sentReceiptIds.length < 4;
            attempt++
          ) {
            await tester.pump(const Duration(milliseconds: 10));
          }
          expect(sentReceiptIds, hasLength(4));
          expect(sentReceiptIds.sublist(3), [secondReceiptId]);
          harnessKey.currentState!.showSales(secondReceipt);
          await tester.pumpAndSettle();
          final savedReprintAction = find.widgetWithText(
            FilledButton,
            'Reprint receipt',
          );
          expect(savedReprintAction, findsOneWidget);
          expect(
            tester.widget<FilledButton>(savedReprintAction).onPressed,
            isNull,
          );
          await tester.tap(savedReprintAction, warnIfMissed: false);
          await tester.pump();
          expect(sentReceiptIds, hasLength(4));
          fourthSendRelease.complete();
          await tester.pumpAndSettle();
          expect(find.text('Receipt sent to printer.'), findsOneWidget);
          await tester.tap(find.widgetWithText(TextButton, 'Close'));
          await tester.pumpAndSettle();
          await openSavedReceiptReprintConfirmation();
          expect(find.text('Check paper before reprinting'), findsOneWidget);
          expect(sentReceiptIds, hasLength(4));
          await tester.tap(find.text('Back'));
          await tester.pumpAndSettle();
          expect(sentReceiptIds, hasLength(4));
          expect(await database.countSales(), 2);
          expect((await database.readActiveProducts()).single.onHand, 1);
          expect(
            await database.countStockMovements(),
            stockMovementsBefore + 2,
          );
          expect(await database.countOutboxOperations(), outboxBefore + 2);

          sentReceiptIds.clear();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.pumpWidget(
            MaterialApp(
              home: ShopHome(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://example.invalid',
                myanmar: true,
                onLanguageChanged: (_) {},
                runtimeCapabilities: ShopRuntimeCapabilities.production,
                receiptPrinterSettings: settings,
                receiptPrintSender: (host, receipt, myanmar) async {
                  expect(host, '192.168.20.9');
                  expect(myanmar, isTrue);
                  sentReceiptIds.add(receipt.id);
                  if (sentReceiptIds.length <= 2) {
                    throw SocketException(
                      'connection closed after an ambiguous write',
                    );
                  }
                },
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('shop-catalog-row:tea-ambiguous-print')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('အရောင်းစစ်ရန်'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('ငွေသား'));
          await tester.pumpAndSettle();
          if (find.text('ငွေသားရပြီလား။').evaluate().isEmpty) {
            await tester.tap(find.text('ငွေသား'));
            await tester.pumpAndSettle();
          }
          await tester.tap(find.text('အတည်ပြုရန်'));
          await tester.pumpAndSettle();

          expect(sentReceiptIds, hasLength(1));
          expect(find.text('ပြေစာထပ်ပုံနှိပ်'), findsOneWidget);
          expect(find.textContaining('ပုံနှိပ်မှု မသေချာပါ'), findsOneWidget);
          expect(
            find.textContaining('ပုံနှိပ်ပြီး ဖြစ်နိုင်သည်'),
            findsOneWidget,
          );
          expect(find.textContaining('စာရွက်ကို စစ်ပါ'), findsOneWidget);
          await tester.ensureVisible(
            find.byKey(const ValueKey('shop-sale-completion-reprint')),
          );
          await tester.tap(
            find.byKey(const ValueKey('shop-sale-completion-reprint')),
          );
          await tester.pumpAndSettle();
          expect(
            find.text('ပြေစာကို ထပ်မပို့မီ စာရွက်ကို စစ်ပါ'),
            findsOneWidget,
          );
          expect(sentReceiptIds, hasLength(1));
          await tester.tap(
            find.byKey(const ValueKey('shop-reprint-paper-checked-confirm')),
          );
          await tester.pumpAndSettle();
          expect(sentReceiptIds, hasLength(2));
          expect(sentReceiptIds.toSet(), hasLength(1));
          tester.view.physicalSize = const Size(820, 900);
          await tester.pump();
          expect(find.text('ပြေစာထပ်ပုံနှိပ်'), findsOneWidget);
          expect(
            find.textContaining('ပုံနှိပ်ပြီး ဖြစ်နိုင်သည်'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          expect(await database.countSales(), 3);
          expect((await database.readActiveProducts()).single.onHand, 0);
          expect(
            await database.countStockMovements(),
            stockMovementsBefore + 3,
          );
          expect(await database.countOutboxOperations(), outboxBefore + 3);

          await tester.ensureVisible(
            find.byKey(const ValueKey('shop-sale-completion-reprint')),
          );
          await tester.tap(
            find.byKey(const ValueKey('shop-sale-completion-reprint')),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('shop-reprint-paper-checked-confirm')),
          );
          await tester.pumpAndSettle();
          expect(sentReceiptIds, hasLength(3));
          expect(sentReceiptIds.toSet(), hasLength(1));
          await tester.ensureVisible(
            find.byKey(const ValueKey('shop-sale-completion-reprint')),
          );
          await tester.tap(
            find.byKey(const ValueKey('shop-sale-completion-reprint')),
          );
          await tester.pumpAndSettle();
          expect(
            find.text('ပြေစာကို ထပ်မပို့မီ စာရွက်ကို စစ်ပါ'),
            findsOneWidget,
          );
          expect(sentReceiptIds, hasLength(3));
          await tester.tap(find.text('ပြန်သွားရန်'));
          await tester.pumpAndSettle();
          expect(sentReceiptIds, hasLength(3));
          expect(await database.countSales(), 3);
          expect((await database.readActiveProducts()).single.onHand, 0);
          expect(
            await database.countStockMovements(),
            stockMovementsBefore + 3,
          );
          expect(await database.countOutboxOperations(), outboxBefore + 3);
        } finally {
          if (!thirdSendRelease.isCompleted) thirdSendRelease.complete();
          if (!fourthSendRelease.isCompleted) fourthSendRelease.complete();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets('printer retest action opens one setup flow on rapid taps', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        shopReceiptPrinterHostKey: '192.168.20.9',
      });
      _usePhoneViewport(tester);
      final configuration = ShopRuntimeConfiguration.resolve(
        runtimeProfile: 'production',
        qaProfile: '',
        buildIdentityProfile: 'production',
        buildIdentityQaProfile: '',
        platformIdentity: 'production-current',
      );
      final runtimeScope = await ShopRuntimeScope.resolve(
        ShopRuntimeProfile.production,
        configuration: configuration,
        documentsProvider: () async => Directory.systemTemp,
        temporaryProvider: () async => Directory.systemTemp,
        preferencesProvider: SharedPreferences.getInstance,
      );
      final settings = ReceiptPrinterSettings(
        runtimeScope: runtimeScope,
        rangeProvider: () async =>
            (ip: '192.168.20.10', mask: '255.255.255.248'),
        session: VerifiedPrinterSession(),
      );
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea-printer-retest-tap',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 2,
        );
        final stockMovementsBefore = await database.countStockMovements();
        final outboxBefore = await database.countOutboxOperations();
        var sends = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: ShopHome(
              database: database,
              authClient: null,
              apiBaseUrl: 'https://example.invalid',
              myanmar: false,
              onLanguageChanged: (_) {},
              runtimeCapabilities: runtimeScope.capabilities,
              runtimeScope: runtimeScope,
              receiptPrinterSettings: settings,
              receiptPrintSender: (host, receipt, myanmar) async {
                sends++;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('shop-catalog-row:tea-printer-retest-tap')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Review sale'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cash sale'));
        await tester.pumpAndSettle();
        if (find.text('Cash received?').evaluate().isEmpty) {
          await tester.tap(find.text('Cash sale'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Complete sale'));
        await tester.pumpAndSettle();

        expect(find.text('Test printer'), findsOneWidget);
        expect(sends, 0);
        final reprint = find.byKey(
          const ValueKey('shop-sale-completion-reprint'),
        );
        final action = tester.widget<FilledButton>(reprint).onPressed!;
        action();
        action();
        await tester.pumpAndSettle();
        expect(
          find.byType(PrinterSetupScreen, skipOffstage: false),
          findsOneWidget,
        );
        expect(find.text('Receipt printer'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(
                  const ValueKey('shop-sale-completion-reprint'),
                  skipOffstage: false,
                ),
              )
              .onPressed,
          isNull,
        );
        expect(sends, 0);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Test printer'), findsOneWidget);
        expect(sends, 0);
        expect(await database.countSales(), 1);
        expect((await database.readActiveProducts()).single.onHand, 1);
        expect(await database.countStockMovements(), stockMovementsBefore + 1);
        expect(await database.countOutboxOperations(), outboxBefore + 1);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('ambiguous reprint tells cashier to check paper first', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        shopReceiptPrinterHostKey: '192.168.20.9',
      });
      const range = (ip: '192.168.20.10', mask: '255.255.255.248');
      final settings = ReceiptPrinterSettings(
        testOnlyAllowMissingRuntimeScope: true,
        rangeProvider: () async => range,
        session: VerifiedPrinterSession(),
      );
      final candidate = (await PrinterDiscoveryService(
        rangeProvider: () async => range,
        probe: (host, port) async => host == '192.168.20.9',
        testOnlyAllowMissingRuntimeScope: true,
      ).scan()).printers.single;
      await settings.saveAfterTest(candidate);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea-reprint-ambiguous',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 2,
        );
        await database.recordCashSale(
          operationId: 'sale-reprint-ambiguous',
          lines: const [
            ShopSaleLineInput(productId: 'tea-reprint-ambiguous', quantity: 1),
          ],
        );
        final stockMovements = await database.countStockMovements();
        final outboxOperations = await database.countOutboxOperations();
        final sentReceiptIds = <String>[];
        final reprintService = ReceiptReprintService(
          settings: settings,
          send: (host, receipt, myanmar) async {
            sentReceiptIds.add(receipt.id);
            throw const SocketException(
              'connection closed after an ambiguous write',
            );
          },
          testOnlyAllowMissingRuntimeScope: true,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: RecentSalesScreen(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              myanmar: false,
              reprintService: reprintService,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('2,500 MMK'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Reprint receipt'));
        await tester.pumpAndSettle();
        expect(find.text('Check paper before reprinting'), findsOneWidget);
        expect(
          find.textContaining('Receipt sale-reprint-ambiguous'),
          findsOneWidget,
        );
        expect(sentReceiptIds, isEmpty);
        await tester.tap(
          find.byKey(const ValueKey('shop-saved-receipt-reprint-confirm')),
        );
        await tester.pumpAndSettle();
        expect(sentReceiptIds, ['sale-reprint-ambiguous']);
        expect(find.textContaining('Printing is unconfirmed'), findsOneWidget);
        expect(find.textContaining('may have printed'), findsOneWidget);
        expect(find.textContaining('Check the paper'), findsOneWidget);
        expect(await database.countSales(), 1);
        expect((await database.readActiveProducts()).single.onHand, 1);
        expect(await database.countStockMovements(), stockMovements);
        expect(await database.countOutboxOperations(), outboxOperations);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.pumpWidget(
          MaterialApp(
            home: RecentSalesScreen(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              myanmar: true,
              reprintService: reprintService,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tea').first);
        await tester.pumpAndSettle();
        expect(find.text('ပြေစာပြန်ပုံနှိပ်ရန်'), findsOneWidget);
        await tester.tap(find.text('ပြေစာပြန်ပုံနှိပ်ရန်'));
        await tester.pumpAndSettle();
        expect(
          find.text('ပြေစာကို ထပ်မပုံနှိပ်မီ စာရွက်ကို စစ်ပါ'),
          findsOneWidget,
        );
        expect(
          find.textContaining('ပြေစာ sale-reprint-ambiguous'),
          findsOneWidget,
        );
        expect(sentReceiptIds, ['sale-reprint-ambiguous']);
        await tester.tap(
          find.byKey(const ValueKey('shop-saved-receipt-reprint-confirm')),
        );
        await tester.pumpAndSettle();
        expect(sentReceiptIds, [
          'sale-reprint-ambiguous',
          'sale-reprint-ambiguous',
        ]);
        expect(find.textContaining('ပုံနှိပ်မှု မသေချာပါ'), findsOneWidget);
        expect(
          find.textContaining('ပုံနှိပ်ပြီး ဖြစ်နိုင်သည်'),
          findsOneWidget,
        );
        expect(find.textContaining('စာရွက်ကို စစ်ပါ'), findsOneWidget);
        expect(await database.countSales(), 1);
        expect((await database.readActiveProducts()).single.onHand, 1);
        expect(await database.countStockMovements(), stockMovements);
        expect(await database.countOutboxOperations(), outboxOperations);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets(
      'cash change settles without a printer status when unconfigured',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        _usePhoneViewport(tester);
        final settings = ReceiptPrinterSettings(
          testOnlyAllowMissingRuntimeScope: true,
          rangeProvider: () async =>
              (ip: '192.168.20.10', mask: '255.255.255.248'),
          session: VerifiedPrinterSession(),
        );
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'tea-no-printer',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 2,
          );
          await tester.pumpWidget(
            MaterialApp(
              home: ShopHome(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://example.invalid',
                myanmar: false,
                onLanguageChanged: (_) {},
                runtimeCapabilities: ShopRuntimeCapabilities.production,
                receiptPrinterSettings: settings,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('shop-catalog-row:tea-no-printer')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Review sale'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Cash sale'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('shop-cash-given')),
            '3000',
          );
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();

          expect(find.textContaining('checking printer'), findsNothing);
          expect(find.textContaining('not sent to a printer'), findsOneWidget);
          expect(await database.countSales(), 1);
          expect((await database.readActiveProducts()).single.onHand, 1);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    for (final (width, myanmar, scale) in [
      (320.0, false, 1.5),
      (390.0, false, 1.0),
      (320.0, true, 1.5),
      (390.0, true, 1.0),
    ]) {
      testWidgets(
        'cash change and printer progress stay visible at ${width.toInt()}px ${myanmar ? 'MY' : 'EN'}',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          const range = (ip: '192.168.20.10', mask: '255.255.255.248');
          final settings = ReceiptPrinterSettings(
            testOnlyAllowMissingRuntimeScope: true,
            rangeProvider: () async => range,
            session: VerifiedPrinterSession(),
          );
          final candidate = (await PrinterDiscoveryService(
            rangeProvider: () async => range,
            probe: (host, port) async => host == '192.168.20.9',
            testOnlyAllowMissingRuntimeScope: true,
          ).scan()).printers.single;
          await settings.saveAfterTest(candidate);
          final printerReply = Completer<void>();
          var sendStarted = false;
          var sendCount = 0;
          final database = ShopDatabase(NativeDatabase.memory());
          final printCoordinator = SavedReceiptPrintCoordinator(database);
          try {
            await database.addProduct(
              id: 'rice-slow-print',
              name: 'Rice',
              priceMmk: 13500,
              openingStock: 2,
            );
            await tester.pumpWidget(
              MaterialApp(
                home: ShopHome(
                  testOnlyAllowMissingRuntimeScope: true,
                  database: database,
                  authClient: null,
                  apiBaseUrl: 'https://example.invalid',
                  myanmar: myanmar,
                  onLanguageChanged: (_) {},
                  runtimeCapabilities: ShopRuntimeCapabilities.production,
                  receiptPrinterSettings: settings,
                  savedReceiptPrintCoordinator: printCoordinator,
                  receiptPrintSender: (host, receipt, language) async {
                    expect(language, myanmar);
                    sendStarted = true;
                    sendCount++;
                    await printerReply.future;
                  },
                ),
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const ValueKey('shop-catalog-row:rice-slow-print')),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.textContaining(myanmar ? 'အရောင်းစစ်ရန်' : 'Review sale'),
            );
            await tester.pumpAndSettle();
            final cash = find.text(myanmar ? 'ငွေသား' : 'Cash sale');
            await tester.ensureVisible(cash);
            await tester.pumpAndSettle();
            await tester.tap(cash);
            await tester.pumpAndSettle();
            await tester.enterText(
              find.byKey(const ValueKey('shop-cash-given')),
              myanmar ? '၂၀၀၀၀' : '20000',
            );
            await tester.testTextInput.receiveAction(TextInputAction.done);
            for (var attempt = 0; attempt < 20 && !sendStarted; attempt++) {
              await tester.pump(const Duration(milliseconds: 10));
            }
            expect(sendStarted, isTrue);
            await tester.pump(const Duration(milliseconds: 500));

            void expectOnCompletion(String key) {
              final target = find.byKey(ValueKey(key));
              expect(target, findsOneWidget, reason: key);
              final viewport = tester.getRect(
                find.byKey(const ValueKey('shop-sale-completion-scroll')),
              );
              expect(viewport.top, lessThanOrEqualTo(120), reason: key);
              final bounds = tester.getRect(target);
              expect(
                bounds.top,
                greaterThanOrEqualTo(viewport.top),
                reason: key,
              );
              expect(
                bounds.bottom,
                lessThanOrEqualTo(viewport.bottom),
                reason: key,
              );
            }

            expect(
              find.byKey(const ValueKey('shop-sale-search-field')),
              findsNothing,
            );
            for (final key in [
              'shop-sale-completion-sale-status',
              'shop-sale-completion-payment-status',
              'shop-sale-completion-change',
              'shop-sale-completion-print-status',
              'shop-sale-completion-new-sale',
              'shop-sale-completion-view',
            ]) {
              expectOnCompletion(key);
            }
            final printStatus = find.byKey(
              const ValueKey('shop-sale-completion-print-status'),
            );
            expect(
              tester.widget<Text>(printStatus).data,
              myanmar
                  ? 'ပုံနှိပ်မှု: ပရင်တာကို စစ်နေသည်'
                  : 'Print: Checking printer',
            );
            expect(find.byType(SnackBar), findsNothing);
            expect(
              tester
                  .widget<FilledButton>(
                    find.byKey(const ValueKey('shop-sale-completion-new-sale')),
                  )
                  .onPressed,
              isNotNull,
            );
            expect(
              tester
                  .widget<FilledButton>(
                    find.byKey(const ValueKey('shop-sale-completion-view')),
                  )
                  .onPressed,
              isNotNull,
            );
            expect(
              tester
                  .widget<IconButton>(
                    find.ancestor(
                      of: find.byTooltip(myanmar ? 'ပိတ်ရန်' : 'Dismiss'),
                      matching: find.byType(IconButton),
                    ),
                  )
                  .onPressed,
              isNotNull,
            );
            expect(await database.readCounterSaleDraft(), isNull);
            expect(await database.countSales(), 1);
            expect((await database.readActiveProducts()).single.onHand, 1);
            expect(
              (await database.readRecentSales()).single.cashChangeMmk,
              6500,
            );

            if (width == 320 && !myanmar) {
              final nextSale = find.byKey(
                const ValueKey('shop-sale-completion-new-sale'),
              );
              await tester.tap(nextSale);
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('shop-pending-print-leave-dialog')),
                findsOneWidget,
              );
              await tester.tap(find.text('Stay'));
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('shop-sale-completion-scroll')),
                findsOneWidget,
              );
              await tester.tap(nextSale);
              await tester.pumpAndSettle();
              await tester.tap(
                find.byKey(const ValueKey('shop-pending-print-leave-confirm')),
              );
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('shop-sale-completion-scroll')),
                findsNothing,
              );
              expect(
                find.byKey(const ValueKey('shop-sale-search-field')),
                findsOneWidget,
              );
              await tester.tap(
                find.byKey(const ValueKey('shop-catalog-row:rice-slow-print')),
              );
              await tester.pumpAndSettle();
              await tester.tap(find.textContaining('Review sale'));
              await tester.pumpAndSettle();
              final nextCash = find.text('Cash sale');
              await tester.ensureVisible(nextCash);
              await tester.tap(nextCash);
              await tester.pumpAndSettle();
              await tester.enterText(
                find.byKey(const ValueKey('shop-cash-given')),
                '20000',
              );
              await tester.testTextInput.receiveAction(TextInputAction.done);
              await tester.pumpAndSettle();
              expect(
                find.textContaining('printer busy with another receipt'),
                findsOneWidget,
              );
              expect(
                sendCount,
                1,
                reason: 'the second receipt must not dispatch',
              );
              expect(await database.countSales(), 2);
              expect((await database.readActiveProducts()).single.onHand, 0);
              printerReply.complete();
              await tester.pumpAndSettle();
              expect(
                find.textContaining('printer busy with another receipt'),
                findsOneWidget,
              );
              expect(sendCount, 1);
              expect(await database.countSales(), 2);
              expect((await database.readActiveProducts()).single.onHand, 0);
              final secondReceipt = (await database.readRecentSales()).first;
              final cancelledReprint = await printCoordinator.printSavedReceipt(
                receiptId: secondReceipt.id,
                purpose: SavedReceiptPrintPurpose.reprint,
                resolveTrustedSender: () async => (_) async {
                  sendCount++;
                },
                confirmPaper: () async => false,
              );
              expect(cancelledReprint, SavedReceiptPrintResult.cancelled);
              expect(sendCount, 1, reason: 'no reprint without paper check');
              return;
            }
            if (width == 390 && !myanmar) {
              await tester.pump(const Duration(seconds: 21));
              await tester.pumpAndSettle();
              expect(
                tester.widget<Text>(printStatus).data,
                contains('printing unconfirmed'),
              );
              expect(sendCount, 1);
              expect(await database.countSales(), 1);
              expect((await database.readActiveProducts()).single.onHand, 1);
              printerReply.complete();
              await tester.pumpAndSettle();
              expect(
                tester.widget<Text>(printStatus).data,
                contains('printing unconfirmed'),
              );
              expect(sendCount, 1);
              await tester.tap(
                find.byKey(const ValueKey('shop-sale-completion-new-sale')),
              );
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('shop-sale-search-field')),
                findsOneWidget,
              );
              expect(await database.countSales(), 1);
              expect((await database.readActiveProducts()).single.onHand, 1);
              return;
            }
            if (width == 320 && myanmar) {
              await tester.tap(find.byTooltip('ပိတ်ရန်'));
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('shop-pending-print-leave-dialog')),
                findsOneWidget,
              );
              expect(
                find
                    .byKey(const ValueKey('shop-pending-print-leave-confirm'))
                    .hitTestable(),
                findsOneWidget,
              );
              await tester.tap(find.text('စောင့်မည်'));
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('shop-sale-completion-scroll')),
                findsOneWidget,
              );
            }

            ScaffoldMessenger.of(tester.element(find.byType(ShopHome)))
              ..hideCurrentSnackBar()
              ..showSnackBar(
                const SnackBar(content: Text('Stock adjustment saved')),
              );
            await tester.pumpAndSettle();
            expect(find.text('Stock adjustment saved'), findsOneWidget);

            printerReply.complete();
            await tester.pumpAndSettle();
            expectOnCompletion('shop-sale-completion-change');
            expectOnCompletion('shop-sale-completion-print-status');
            expect(
              tester.widget<Text>(printStatus).data,
              contains(myanmar ? 'ပရင်တာသို့ ပို့ပြီး' : 'receipt sent'),
            );
            expect(find.text('Stock adjustment saved'), findsOneWidget);
            expect(await database.countSales(), 1);
            expect((await database.readActiveProducts()).single.onHand, 1);
            if (width == 390 && myanmar) {
              await tester.tap(find.byTooltip('ပိတ်ရန်'));
            } else {
              await tester.tap(
                find.byKey(const ValueKey('shop-sale-completion-new-sale')),
              );
            }
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('shop-sale-completion-scroll')),
              findsNothing,
            );
            expect(
              find.byKey(const ValueKey('shop-sale-search-field')),
              findsOneWidget,
            );
            expect(await database.countSales(), 1);
          } finally {
            if (!printerReply.isCompleted) printerReply.complete();
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            await database.close();
          }
        },
      );
    }

    testWidgets(
      'saved printer does not reprint after restart without a retest',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          shopReceiptPrinterHostKey: '192.168.20.9',
        });
        final database = ShopDatabase(NativeDatabase.memory());
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 2,
        );
        await database.recordCashSale(
          operationId: 'saved-sale-after-restart',
          lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
        );
        final stockMovements = await database.countStockMovements();
        final outboxOperations = await database.countOutboxOperations();
        var sends = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: RecentSalesScreen(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              myanmar: false,
              reprintService: ReceiptReprintService(
                settings: ReceiptPrinterSettings(
                  testOnlyAllowMissingRuntimeScope: true,
                  rangeProvider: () async =>
                      (ip: '192.168.20.10', mask: '255.255.255.248'),
                  session: VerifiedPrinterSession(),
                ),
                send: (host, receipt, myanmar) async {
                  sends++;
                },
                testOnlyAllowMissingRuntimeScope: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('2,500 MMK'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Reprint receipt'));
        await tester.pumpAndSettle();

        expect(find.text('Find printers'), findsOneWidget);
        expect(sends, 0);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(sends, 0);
        expect(await database.countSales(), 1);
        expect((await database.readActiveProducts()).single.onHand, 1);
        expect(await database.countStockMovements(), stockMovements);
        expect(await database.countOutboxOperations(), outboxOperations);
        expect(
          find.text('Test and confirm a printer before reprinting this sale.'),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox());
        await database.close();
      },
    );

    testWidgets('restored Android menu photo waits for fresh cloud consent', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final photoPath = [
        Directory.systemTemp.path,
        'shop-menu-recovery-missing-${DateTime.now().microsecondsSinceEpoch}.jpg',
      ].join(Platform.pathSeparator);
      final photo = XFile(photoPath);
      final database = ShopDatabase(NativeDatabase.memory());

      await tester.pumpWidget(
        MaterialApp(
          home: ShopHome(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            myanmar: false,
            onLanguageChanged: (_) {},
            runtimeCapabilities: ShopRuntimeCapabilities.production,
            recoverMenuPhoto: () async => photo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Menu photo ready to review'), findsOneWidget);
      expect(
        find.text('The camera closed while Shop restarted. Nothing was sent.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Review photo'));
      await tester.pumpAndSettle();
      expect(find.text('Photo ready'), findsOneWidget);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      expect(find.text('Review suggestions'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Menu photo ready to review'), findsNothing);
      await database.close();
    });

    testWidgets('menu-photo consent reads in one language on a small phone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final myanmar in [false, true]) {
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: MenuImportScreen(
                testOnlyAllowMissingRuntimeScope: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://example.invalid',
                myanmar: myanmar,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.textContaining(
              myanmar
                  ? 'အက်ပ်ဒေတာဘေ့စ်တွင် မသိမ်းပါ'
                  : 'not kept in the app database',
            ),
            findsOneWidget,
          );
          expect(
            find.textContaining(
              myanmar
                  ? 'အွန်လိုင်း ဉာဏ်ရည်တုစနစ်သို့ ပေးပို့ရန်'
                  : 'send this photo to cloud AI',
            ),
            findsOneWidget,
          );
          if (myanmar) {
            expect(find.textContaining('Cloud'), findsNothing);
            expect(find.textContaining('App database'), findsNothing);
          }
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await database.close();
        }
      }
    });

    testWidgets('catalog shows a real photo without empty media placeholders', (
      tester,
    ) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 800);
      SharedPreferences.setMockInitialValues({});
      final database = ShopDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await database.addProduct(
        id: 'tea',
        name: 'Tea',
        priceMmk: 2000,
        openingStock: 5,
      );
      await database.addProduct(
        id: 'water',
        name: 'Water',
        priceMmk: 1000,
        openingStock: 5,
      );
      await database.saveProductThumbnail(
        'tea',
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJ'
          'AAAADUlEQVR4nGPQyNjxHwAETAJIB09U9wAAAABJRU5ErkJggg==',
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ShopHome(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            myanmar: false,
            onLanguageChanged: (_) {},
            runtimeCapabilities: ShopRuntimeCapabilities.production,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('shop-product-photo:tea')),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );
      final teaMedia = find.byKey(const ValueKey('shop-product-media:tea'));
      expect(tester.getSize(teaMedia).width, tester.getSize(teaMedia).height);
      expect(
        tester
            .widget<Image>(
              find.descendant(of: teaMedia, matching: find.byType(Image)),
            )
            .fit,
        BoxFit.contain,
      );
      expect(
        find.byKey(const ValueKey('shop-product-photo:water')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('shop-product-media:water')),
        findsNothing,
      );
      for (final width in [390.0, 820.0]) {
        tester.view.physicalSize = Size(width, 800);
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.text('Tea')).dx,
          greaterThan(tester.getTopLeft(find.text('Water')).dx),
        );
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.byKey(const ValueKey('shop-product-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit product photos'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('shop-photo-manage:tea')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('shop-photo-manage:tea')));
      await tester.pumpAndSettle();
      expect(find.text('Choose photo'), findsOneWidget);
      Navigator.of(tester.element(find.text('Choose photo'))).pop();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });

    testWidgets('Burmese narrow catalog only reserves media when needed', (
      tester,
    ) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 800);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      SharedPreferences.setMockInitialValues({});
      final database = ShopDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await database.addProduct(
        id: 'rice',
        name: 'ရက် ၉၀ ဆန်အိတ် ၁၀ ကီလိုဂရမ်',
        priceMmk: 24900,
        openingStock: 3,
      );
      await database.addProduct(
        id: 'water',
        name: 'ALPINE သောက်ရေသန့် ၁ လီတာ',
        priceMmk: 1500,
        openingStock: 8,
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
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              widget.decoration?.hintText == 'ရှာ / စကင်ဖတ်',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shop-product-media:rice')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('shop-product-media:water')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
      await database.saveProductThumbnail(
        'rice',
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJ'
          'AAAADUlEQVR4nGPQyNjxHwAETAJIB09U9wAAAABJRU5ErkJggg==',
        ),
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
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('shop-product-photo:rice')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shop-product-media:water')),
        findsNothing,
      );
      expect(
        tester.getTopLeft(find.text('ရက် ၉၀ ဆန်အိတ် ၁၀ ကီလိုဂရမ်')).dx,
        greaterThan(
          tester.getTopLeft(find.text('ALPINE သောက်ရေသန့် ၁ လီတာ')).dx,
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });
  }

  if (partition == WidgetTestPartition.checkoutFirst) {
    testWidgets('managed staff context reaches the real counter sale', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      SharedPreferences.setMockInitialValues({});
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'managed-counter-tea',
          name: 'Managed counter tea',
          priceMmk: 2500,
          openingStock: 2,
        );
        await database.attachAuthenticatedManagedWorkspace(
          const ShopAuthenticatedWorkspaceSelection(
            workspaceId: 'workspace-managed-counter-ui',
            actorId: 'owner-managed-counter-ui',
          ),
        );
        final staffContext = ShopStaffCommandContext.active(
          actorId: 'owner-managed-counter-ui',
          authorizer: await managedOwnerTestAuthorizer(database),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: ShopHome(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://example.invalid',
              myanmar: false,
              onLanguageChanged: (_) {},
              staffContext: staffContext,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Add to sale'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Review sale'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byKey(const ValueKey('shop-cart-sheet')), findsOneWidget);

        await tester.ensureVisible(find.text('Cash sale'));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.text('Cash sale'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('Cash received?'), findsOneWidget);
        await tester.tap(find.text('Complete sale'));
        await tester.pumpAndSettle();

        expect(await database.countSales(), 1);
        expect((await database.readActiveProducts()).single.onHand, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('lost product picker result is saved as a photo, never a menu', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'shop_pending_picker_intent': 'product:tea',
      });
      final image = XFile.fromData(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJ'
          'AAAADUlEQVR4nGPQyNjxHwAETAJIB09U9wAAAABJRU5ErkJggg==',
        ),
        mimeType: 'image/png',
        name: 'merchant-photo.png',
      );
      final database = ShopDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await database.addProduct(
        id: 'tea',
        name: 'Tea',
        priceMmk: 2000,
        openingStock: 5,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ShopHome(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            myanmar: false,
            onLanguageChanged: (_) {},
            runtimeCapabilities: ShopRuntimeCapabilities.production,
            recoverMenuPhoto: () async => image,
          ),
        ),
      );
      // Pump recovery before querying Drift. Its async write must finish before
      // a concurrent read, and image decoding also needs real async time.
      var photoSaved = false;
      for (var attempt = 0; attempt < 100; attempt++) {
        await tester.pump(const Duration(milliseconds: 50));
        final messageVisible = find
            .text('Product photo saved on this device.')
            .evaluate()
            .isNotEmpty;
        if (messageVisible) {
          photoSaved = true;
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      expect(photoSaved, isTrue);
      final persisted = await tester.runAsync(() async {
        final lookup = database.readProductThumbnail('tea');
        return lookup.timeout(const Duration(seconds: 1));
      });
      expect(persisted, isNotNull);
      expect(find.text('Menu photo ready to review'), findsNothing);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString('shop_pending_picker_intent'), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });

    for (final myanmar in [false, true]) {
      testWidgets(
        'empty ${myanmar ? 'MY' : 'EN'} catalog scans a first product without a sale',
        (tester) async {
          _usePhoneViewport(tester);
          final database = ShopDatabase(NativeDatabase.memory());
          addTearDown(database.close);
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: myanmar,
            ),
          );
          await tester.pumpAndSettle();

          final search = find.byKey(const ValueKey('shop-sale-search-field'));
          expect(
            tester.widget<TextField>(search).decoration?.hintText,
            myanmar ? 'ဘားကုဒ် ဖတ်ပါ' : 'Scan a barcode',
          );
          await tester.enterText(search, '0012345678905');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(
            tester
                .widget<TextFormField>(
                  find.byKey(const ValueKey('shop-product-barcode')),
                )
                .controller!
                .text,
            '0012345678905',
          );
          await tester.tap(find.text(myanmar ? 'မလုပ်တော့ပါ' : 'Cancel'));
          await tester.pumpAndSettle();
          expect(await database.readActiveProducts(), isEmpty);
          expect(await database.readCounterSaleDraft(), isNull);

          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
          await tester.enterText(
            find.byKey(const ValueKey('shop-product-name')),
            'Rice',
          );
          await tester.enterText(
            find.byKey(const ValueKey('shop-product-price')),
            '12000',
          );
          await tester.enterText(
            find.byKey(const ValueKey('shop-product-stock')),
            '3',
          );
          await tester.tap(find.text(myanmar ? 'သိမ်းရန်' : 'Save product'));
          await tester.pumpAndSettle();
          final products = await database.readActiveProducts();
          expect(products, hasLength(1));
          expect(products.single.barcode, '0012345678905');
          expect(await database.readCounterSaleDraft(), isNull);

          await tester.enterText(search, '0012345678905');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          expect((await database.readCounterSaleDraft())?.quantities, {
            products.single.id: 1,
          });
          expect(await database.countSales(), 0);
          expect((await database.readActiveProducts()).single.onHand, 3);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
        },
      );
    }

    for (final myanmar in [false, true]) {
      testWidgets(
        'sale completion makes the next sale explicit in ${myanmar ? 'MY' : 'EN'} at enlarged tablet text',
        (tester) async {
          tester.view.physicalSize = const Size(820, 1000);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.5;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          SharedPreferences.setMockInitialValues({});
          final database = ShopDatabase(NativeDatabase.memory());
          addTearDown(database.close);
          await database.addProduct(
            id: 'tea-next-sale-$myanmar',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 3,
          );
          final movementsBefore = await database.countStockMovements();
          final outboxBefore = await database.countOutboxOperations();

          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: myanmar,
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(ValueKey('shop-catalog-row:tea-next-sale-$myanmar')),
          );
          await tester.pumpAndSettle();
          final reviewSale = find.textContaining(
            myanmar ? 'အရောင်းစစ်ရန်' : 'Review sale',
          );
          if (reviewSale.evaluate().isNotEmpty) {
            await tester.tap(reviewSale);
            await tester.pumpAndSettle();
          }
          await tester.tap(find.text(myanmar ? 'ငွေသား' : 'Cash sale'));
          await tester.pumpAndSettle();
          if (find
              .text(myanmar ? 'ငွေသားရပြီလား။' : 'Cash received?')
              .evaluate()
              .isEmpty) {
            await tester.tap(find.text(myanmar ? 'ငွေသား' : 'Cash sale'));
            await tester.pumpAndSettle();
          }
          await tester.tap(find.text(myanmar ? 'အတည်ပြုရန်' : 'Complete sale'));
          await tester.pumpAndSettle();

          final receipt = (await database.readRecentSales()).single;
          expect(receipt.totalMmk, 2500);
          expect(await database.countSales(), 1);
          expect((await database.readActiveProducts()).single.onHand, 2);
          expect(await database.countStockMovements(), movementsBefore + 1);
          expect(await database.countOutboxOperations(), outboxBefore + 1);

          final completion = find.byKey(
            ValueKey('shop-sale-completion:${receipt.id}'),
          );
          final receiptAction = find.byKey(
            const ValueKey('shop-sale-completion-view'),
          );
          final newSaleAction = find.byKey(
            const ValueKey('shop-sale-completion-new-sale'),
          );
          final saleStatus = find.byKey(
            const ValueKey('shop-sale-completion-sale-status'),
          );
          final printStatus = find.byKey(
            const ValueKey('shop-sale-completion-print-status'),
          );
          expect(completion, findsOneWidget);
          expect(receiptAction, findsOneWidget);
          expect(newSaleAction, findsOneWidget);
          expect(receiptAction.hitTestable(), findsOneWidget);
          expect(newSaleAction.hitTestable(), findsOneWidget);
          expect(saleStatus.hitTestable(), findsOneWidget);
          expect(printStatus, findsOneWidget);
          expect(
            tester.getSize(receiptAction).shortestSide,
            greaterThanOrEqualTo(48),
          );
          expect(
            tester.getSize(newSaleAction).shortestSide,
            greaterThanOrEqualTo(48),
          );
          expect(
            tester.getRect(saleStatus).bottom,
            lessThanOrEqualTo(tester.getRect(newSaleAction).top),
          );
          final completionViewport = tester.getRect(
            find.byKey(const ValueKey('shop-sale-completion-scroll')),
          );
          for (final action in [receiptAction, newSaleAction]) {
            final actionBounds = tester.getRect(action);
            expect(
              actionBounds.left,
              greaterThanOrEqualTo(completionViewport.left),
            );
            expect(
              actionBounds.right,
              lessThanOrEqualTo(completionViewport.right),
            );
            expect(
              actionBounds.bottom,
              lessThanOrEqualTo(completionViewport.bottom),
            );
          }

          await tester.tap(receiptAction);
          await tester.pumpAndSettle();
          expect(
            find.bySemanticsIdentifier('shop.saved-receipt'),
            findsOneWidget,
          );
          expect(find.text(receipt.id), findsOneWidget);
          expect(find.text('Tea × ${myanmar ? '၁' : '1'}'), findsOneWidget);
          expect(find.text(myanmar ? '၂,၅၀၀ ကျပ်' : '2,500 MMK'), findsWidgets);
          await tester.tap(find.text(myanmar ? 'ပိတ်ရန်' : 'Close'));
          await tester.pumpAndSettle();
          expect(await tester.binding.handlePopRoute(), isTrue);
          await tester.pumpAndSettle();
          expect(completion, findsOneWidget);

          final completionScrollable = find.descendant(
            of: find.byKey(const ValueKey('shop-sale-completion-scroll')),
            matching: find.byType(Scrollable),
          );
          expect(completionScrollable, findsOneWidget);
          await tester.scrollUntilVisible(
            printStatus,
            80,
            scrollable: completionScrollable,
          );
          await tester.pumpAndSettle();
          expect(printStatus.hitTestable(), findsOneWidget);
          await tester.ensureVisible(newSaleAction);
          await tester.pumpAndSettle();
          expect(newSaleAction.hitTestable(), findsOneWidget);
          await tester.tap(newSaleAction);
          await tester.tap(newSaleAction, warnIfMissed: false);
          await tester.pumpAndSettle();
          expect(completion, findsNothing);
          final search = find.byKey(const ValueKey('shop-sale-search-field'));
          expect(search, findsOneWidget);
          expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
          expect(await database.countSales(), 1);
          expect((await database.readActiveProducts()).single.onHand, 2);
          expect(await database.countStockMovements(), movementsBefore + 1);
          expect(await database.countOutboxOperations(), outboxBefore + 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
        },
      );
    }

    testWidgets('empty catalog can make a durable cash sale', (tester) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await tester.pumpWidget(
        ShopApp(
          testOnlyAllowMissingRuntimeScope: true,
          initialCounter: true,
          database: database,
          authClient: null,
          apiBaseUrl: 'https://app.supermega.dev',
          initialMyanmar: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Products'), findsOneWidget);
      expect(find.text('Your catalog is empty'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).decoration?.hintText,
        'Scan a barcode',
      );
      expect(find.text('MAMA Chicken Instant Noodles'), findsNothing);

      await tester.ensureVisible(find.text('Add first product'));
      await tester.tap(find.text('Add first product'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('shop-product-name')),
        'Tea',
      );
      expect(find.byKey(const ValueKey('shop-product-barcode')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('shop-product-add-barcode')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('shop-product-barcode')),
        '0012345678905',
      );
      await tester.enterText(
        find.byKey(const ValueKey('shop-product-price')),
        '2500',
      );
      await tester.tap(find.text('Save product'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a whole stock count.'), findsOneWidget);
      expect(await database.readActiveProducts(), isEmpty);
      await tester.enterText(
        find.byKey(const ValueKey('shop-product-stock')),
        '2',
      );
      await tester.tap(find.text('Save product'));
      await tester.pumpAndSettle();

      expect(find.text('Tea'), findsOneWidget);
      final createdProduct = (await database.readActiveProducts()).single;
      expect(createdProduct.barcode, '0012345678905');
      await tester.tap(find.byTooltip('Add to sale'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Review sale'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cash sale'));
      await tester.pumpAndSettle();

      expect(find.text('Cash received?'), findsOneWidget);
      expect(find.text('Complete sale'), findsOneWidget);
      expect(await database.countSales(), 0);
      expect((await database.readActiveProducts()).single.onHand, 2);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(await database.countSales(), 0);
      await tester.tap(find.text('Cash sale'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Complete sale'));
      await tester.pumpAndSettle();

      expect(await database.countSales(), 1);
      expect((await database.readActiveProducts()).single.onHand, 1);
      expect(find.textContaining('not sent to a printer'), findsOneWidget);
      expect(
        find.bySemanticsIdentifier('shop.sale-completion'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsIdentifier('shop.sale-completion.view-receipt'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shop-sale-completion-view')),
        findsOneWidget,
      );
      final savedReceipt = (await database.readRecentSales()).single;
      final newerReceipt = await database.recordCashSale(
        operationId: 'newer-same-total-receipt',
        lines: [ShopSaleLineInput(productId: createdProduct.id, quantity: 1)],
      );
      expect(newerReceipt.totalMmk, savedReceipt.totalMmk);
      await tester.tap(
        find.bySemanticsIdentifier('shop.sale-completion.view-receipt'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Recent sales'), findsOneWidget);
      expect(find.text('Saved digital receipt'), findsOneWidget);
      expect(find.bySemanticsIdentifier('shop.saved-receipt'), findsOneWidget);
      expect(find.text(savedReceipt.id), findsOneWidget);
      expect(find.text(newerReceipt.id), findsNothing);
      expect(
        find.bySemanticsIdentifier('shop.saved-receipt.reprint'),
        findsOneWidget,
      );
      expect(find.text('Tea × 1'), findsOneWidget);
      expect(await database.countSales(), 2);
      expect((await database.readActiveProducts()).single.onHand, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });

    testWidgets('task shell opens the exact saved receipt on repeat visits', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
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
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sell'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('shop-catalog-row:tea')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cash sale'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Complete sale'));
        await tester.pumpAndSettle();

        final savedReceipt = (await database.readRecentSales()).single;
        final newerReceipt = await database.recordCashSale(
          operationId: 'newer-task-shell-receipt',
          lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
        );
        expect(newerReceipt.totalMmk, savedReceipt.totalMmk);
        await tester.tap(
          find.byKey(const ValueKey('shop-sale-completion-view')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Saved digital receipt'), findsOneWidget);
        expect(find.text(savedReceipt.id), findsOneWidget);
        expect(find.text(newerReceipt.id), findsNothing);

        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sell'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('shop-sale-completion-view')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Saved digital receipt'), findsOneWidget);
        expect(find.text(savedReceipt.id), findsOneWidget);
        expect(await database.countSales(), 2);
        expect((await database.readActiveProducts()).single.onHand, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    for (final configuration in const [
      (myanmar: false, textScale: 1.0),
      (myanmar: false, textScale: 1.5),
      (myanmar: true, textScale: 1.0),
      (myanmar: true, textScale: 1.5),
    ]) {
      final myanmar = configuration.myanmar;
      final textScale = configuration.textScale;
      testWidgets(
        'saved digital receipt survives a database reopen in ${myanmar ? 'MY' : 'EN'} at ${textScale}x without financial duplication',
        (tester) async {
          _usePhoneViewport(tester);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          tester.platformDispatcher.textScaleFactorTestValue = textScale;
          SharedPreferences.setMockInitialValues({});
          final setup = await tester.runAsync(() async {
            final directory = await Directory.systemTemp.createTemp(
              'shop-saved-digital-receipt-',
            );
            final databaseFile = File(
              '${directory.path}${Platform.pathSeparator}shop.sqlite',
            );
            final firstOpen = ShopDatabase(NativeDatabase(databaseFile));
            late ShopSaleReceipt receipt;
            try {
              await firstOpen.addProduct(
                id: 'tea-saved-digital-$myanmar',
                name: 'Tea',
                priceMmk: 2950,
                openingStock: 7,
              );
              receipt = await firstOpen.recordCashSale(
                operationId: 'sale-saved-digital-$myanmar',
                lines: [
                  ShopSaleLineInput(
                    productId: 'tea-saved-digital-$myanmar',
                    quantity: 2,
                  ),
                ],
                cashTenderedMmk: 6000,
              );
            } finally {
              await firstOpen.close();
            }
            return (
              directory: directory,
              database: ShopDatabase(NativeDatabase(databaseFile)),
              receipt: receipt,
            );
          });
          expect(setup, isNotNull);
          final directory = setup!.directory;
          final database = setup.database;
          final receipt = setup.receipt;
          try {
            const range = (ip: '192.168.20.10', mask: '255.255.255.248');
            final settings = ReceiptPrinterSettings(
              testOnlyAllowMissingRuntimeScope: true,
              rangeProvider: () async => range,
              session: VerifiedPrinterSession(),
            );
            final candidate = (await PrinterDiscoveryService(
              rangeProvider: () async => range,
              probe: (host, port) async => host == '192.168.20.9',
              testOnlyAllowMissingRuntimeScope: true,
            ).scan()).printers.single;
            final sentReceiptIds = <String>[];
            final reprintService = ReceiptReprintService(
              settings: settings,
              send: (host, persisted, useMyanmar) async {
                sentReceiptIds.add(persisted.id);
                throw const SocketException(
                  'connection closed after an ambiguous write',
                );
              },
              testOnlyAllowMissingRuntimeScope: true,
            );
            final baseline = await tester.runAsync(() async {
              return (
                sales: await database.countSales(),
                movements: await database.countStockMovements(),
                outbox: await database.countOutboxOperations(),
                stock: (await database.readActiveProducts()).single.onHand,
              );
            });
            expect(baseline, isNotNull);
            expect(baseline!.sales, 1);
            expect(baseline.stock, 5);

            await tester.pumpWidget(
              MaterialApp(
                home: RecentSalesScreen(
                  testOnlyAllowMissingRuntimeScope: true,
                  database: database,
                  myanmar: myanmar,
                  reprintService: reprintService,
                  savedReceiptToOpen: receipt,
                  savedReceiptRequest: 1,
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(
              find.text(
                myanmar
                    ? 'သိမ်းထားသော ဒစ်ဂျစ်တယ်ပြေစာ'
                    : 'Saved digital receipt',
              ),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('shop-saved-digital-receipt-copy')),
              findsNothing,
            );
            Finder textStartingWith(String prefix) => find.byWidgetPredicate(
              (widget) =>
                  widget is Text && (widget.data?.startsWith(prefix) ?? false),
              description: 'text starting with "$prefix"',
            );
            expect(
              textStartingWith(myanmar ? 'ရောင်းချိန်: ' : 'Sold: '),
              findsOneWidget,
            );
            expect(
              textStartingWith(
                myanmar ? 'မူလရောင်းချိန်: ' : 'Original sale: ',
              ),
              findsNothing,
            );
            expect(find.text(receipt.id), findsOneWidget);
            expect(
              find.text('Tea × ${shopNumber(2, myanmar: myanmar)}'),
              findsOneWidget,
            );
            final unitPrice = find.text(
              '${myanmar ? 'တစ်ခုဈေး' : 'Unit price'}: '
              '${shopMmk(2950, myanmar: myanmar)}',
            );
            final lineTotal = find.text(
              '${myanmar ? 'ပစ္စည်းစုစုပေါင်း' : 'Line total'}: '
              '${shopMmk(5900, myanmar: myanmar)}',
            );
            expect(unitPrice, findsOneWidget);
            expect(lineTotal, findsOneWidget);
            final dialogBounds = tester.getRect(find.byType(AlertDialog));
            final receiptScrollView = find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(SingleChildScrollView),
            );
            final receiptScrollable = find
                .descendant(
                  of: find.byType(AlertDialog),
                  matching: find.byType(Scrollable),
                )
                .first;
            for (final fact in [unitPrice, lineTotal]) {
              await tester.scrollUntilVisible(
                fact,
                80,
                scrollable: receiptScrollable,
              );
              await tester.pump();
              final bounds = tester.getRect(fact);
              final receiptViewport = tester.getRect(receiptScrollView);
              expect(bounds.width, greaterThan(0));
              expect(bounds.height, greaterThan(0));
              expect(bounds.left, greaterThanOrEqualTo(dialogBounds.left));
              expect(bounds.right, lessThanOrEqualTo(dialogBounds.right));
              expect(bounds.top, greaterThanOrEqualTo(receiptViewport.top));
              expect(bounds.bottom, lessThanOrEqualTo(receiptViewport.bottom));
            }
            expect(
              find.descendant(
                of: find.byType(AlertDialog),
                matching: find.text(shopMmk(5900, myanmar: myanmar)),
              ),
              findsOneWidget,
            );
            expect(
              find.text(
                '${myanmar ? 'ငွေပေးချေမှု' : 'Payment'}: '
                '${myanmar ? 'ငွေသား' : 'Cash'}',
              ),
              findsOneWidget,
            );
            expect(
              find.text(
                '${myanmar ? 'ပေးငွေ' : 'Cash received'}: '
                '${shopMmk(6000, myanmar: myanmar)}',
              ),
              findsOneWidget,
            );
            expect(
              find.text(
                '${myanmar ? 'ပြန်အမ်းငွေ' : 'Change'}: '
                '${shopMmk(100, myanmar: myanmar)}',
              ),
              findsOneWidget,
            );
            expect(sentReceiptIds, isEmpty);
            expect(await settings.readTrustedPrinter(), isNull);

            await settings.saveAfterTest(candidate);

            await tester.tap(
              find.text(myanmar ? 'ပြေစာပြန်ပုံနှိပ်ရန်' : 'Reprint receipt'),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const ValueKey('shop-saved-receipt-reprint-confirm')),
            );
            await tester.pumpAndSettle();
            expect(sentReceiptIds, [receipt.id]);
            final afterFailure = await tester.runAsync(() async {
              return (
                sales: await database.countSales(),
                movements: await database.countStockMovements(),
                outbox: await database.countOutboxOperations(),
                stock: (await database.readActiveProducts()).single.onHand,
                persisted: await database.readSavedSaleReceipt(receipt.id),
              );
            });
            expect(afterFailure, isNotNull);
            expect(afterFailure!.sales, baseline.sales);
            expect(afterFailure.movements, baseline.movements);
            expect(afterFailure.outbox, baseline.outbox);
            expect(afterFailure.stock, baseline.stock);
            expect(afterFailure.persisted?.id, receipt.id);
            expect(afterFailure.persisted?.lines.single.productName, 'Tea');
            expect(afterFailure.persisted?.lines.single.quantity, 2);
            expect(afterFailure.persisted?.lines.single.unitPriceMmk, 2950);
            expect(afterFailure.persisted?.lines.single.lineTotalMmk, 5900);
            expect(afterFailure.persisted?.totalMmk, 5900);
            expect(afterFailure.persisted?.cashTenderedMmk, 6000);
            expect(afterFailure.persisted?.cashChangeMmk, 100);
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            await tester.runAsync(() async {
              await database.close();
              await directory.delete(recursive: true);
            });
          }
        },
      );
    }

    testWidgets('desktop first use shows one focused setup workspace', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Your catalog is empty'), findsOneWidget);
        expect(find.text('Add first product'), findsOneWidget);
        expect(find.text('Import menu photo'), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byType(TextField)).decoration?.hintText,
          'Scan a barcode',
        );
        expect(find.text('Current sale'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('one-item phone basket does not fill the screen', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      await database.addProduct(
        id: 'tea',
        name: 'Tea',
        priceMmk: 2500,
        openingStock: 2,
      );
      try {
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Add to sale'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Review sale'));
        await tester.pumpAndSettle();

        expect(find.text('Current sale'), findsOneWidget);
        expect(find.text('Cash sale'), findsOneWidget);
        expect(
          tester.getSize(find.byKey(const ValueKey('shop-cart-sheet'))).height,
          lessThan(550),
        );
        expect(tester.getBottomLeft(find.text('Cash sale')).dy, lessThan(800));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('tablet landscape keeps the basket beside the catalog', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(820, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      await database.addProduct(
        id: 'tea',
        name: 'Tea',
        priceMmk: 2500,
        openingStock: 2,
      );
      try {
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Tea'), findsOneWidget);
        expect(find.text('Current sale'), findsOneWidget);
        expect(find.text('Search name, barcode or SKU'), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.byTooltip('Add to sale')).height,
          greaterThanOrEqualTo(56),
        );
        await tester.tap(find.byTooltip('Add to sale'));
        await tester.pumpAndSettle();
        expect(find.text('Current sale'), findsOneWidget);
        expect(find.text('Cash sale'), findsOneWidget);
        expect(find.textContaining('Review sale'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('portrait tablet keeps basket beside catalog', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      for (final width in [768.0, 800.0, 820.0, 1024.0]) {
        for (final myanmar in [false, true]) {
          tester.view.physicalSize = Size(width, 800);
          final database = ShopDatabase(NativeDatabase.memory());
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 2,
          );
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: myanmar,
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text(myanmar ? 'ရောင်းရန်' : 'Sell'));
          await tester.pumpAndSettle();
          if (width <= 820) {
            final search = tester.widget<TextField>(
              find.byKey(const ValueKey('shop-sale-search-field')),
            );
            expect(
              search.decoration?.hintText,
              myanmar ? 'ရှာ / စကင်ဖတ်' : 'Search name, barcode or SKU',
            );
            final catalog = find.byKey(const ValueKey('shop-split-catalog'));
            final basket = find.byKey(const ValueKey('shop-split-basket'));
            expect(catalog, findsOneWidget);
            expect(basket, findsOneWidget);
            expect(tester.getSize(catalog).height, lessThan(500));
          }
          await tester.tap(
            find.byTooltip(myanmar ? 'အရောင်းထဲထည့်ရန်' : 'Add to sale'),
          );
          await tester.pumpAndSettle();
          if (width <= 820) {
            final catalog = find.byKey(const ValueKey('shop-split-catalog'));
            final basket = find.byKey(const ValueKey('shop-split-basket'));
            expect(basket, findsOneWidget);
            final catalogRect = tester.getRect(catalog);
            final basketRect = tester.getRect(basket);
            // Tablet navigation stays below the counter, leaving two
            // touch-safe panes beside the active basket.
            expect(catalogRect.width, greaterThanOrEqualTo(320));
            expect(basketRect.width, greaterThanOrEqualTo(300));
            expect(catalogRect.right, lessThan(basketRect.left));
            if (myanmar) {
              final title = find.text('လက်ရှိအရောင်း');
              final hold = find.byKey(const ValueKey('shop-hold-sale'));
              expect(title, findsOneWidget);
              expect(hold, findsOneWidget);
              expect(tester.getSize(title).height, lessThan(42));
              expect(tester.widget<TextButton>(hold).onPressed, isNotNull);
              expect(
                tester.getRect(title).overlaps(tester.getRect(hold)),
                isFalse,
              );
            }
          }
          if (width <= 820) {
            expect(
              find.textContaining(myanmar ? 'အရောင်းစစ်ရန်' : 'Review sale'),
              findsNothing,
            );
          }
          expect(find.text(myanmar ? 'ငွေသား' : 'Cash sale'), findsOneWidget);
          await tester.tap(
            find.byTooltip(myanmar ? 'တစ်ခုထပ်ထည့်ရန်' : 'Add one'),
          );
          await tester.pumpAndSettle();
          final lineTotal = tester.widget<Text>(
            find.byKey(const ValueKey('shop-cart-line-total:tea')),
          );
          expect(lineTotal.data, myanmar ? '၅,၀၀၀ ကျပ်' : '5,000 MMK');
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      }
    });

    testWidgets(
      'held-sale desktop catalog keeps its product controls visible',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.view.physicalSize = const Size(1269, 716);
        tester.view.devicePixelRatio = 1;
        for (final myanmar in [false, true]) {
          for (final textScale in [1.0, 1.4]) {
            tester.platformDispatcher.textScaleFactorTestValue = textScale;
            final database = ShopDatabase(NativeDatabase.memory());
            try {
              await database.addProduct(
                id: 'tea',
                name: 'Tea',
                category: 'Drinks',
                priceMmk: 2500,
                openingStock: 3,
              );
              await database.saveCounterSaleDraft(
                operationId: 'held-catalog',
                quantities: const {'tea': 1},
              );
              await database.holdCounterSaleDraft(
                id: 'held-catalog-ticket',
                name: 'Customer May',
                operationId: 'held-catalog',
              );
              await tester.pumpWidget(
                ShopApp(
                  testOnlyAllowMissingRuntimeScope: true,
                  database: database,
                  authClient: null,
                  apiBaseUrl: 'https://app.supermega.dev',
                  initialMyanmar: myanmar,
                ),
              );
              await tester.pumpAndSettle();
              await tester.tap(find.text(myanmar ? 'ရောင်းရန်' : 'Sell'));
              await tester.pumpAndSettle();

              final catalog = find.byKey(const ValueKey('shop-split-catalog'));
              final row = find.byKey(const ValueKey('shop-catalog-row:tea'));
              final add = find.byKey(const ValueKey('shop-add-affordance:tea'));
              final price = find.text(myanmar ? '၂,၅၀၀ ကျပ်' : '2,500 MMK');
              final stock = find.text(myanmar ? '၃ ကျန်' : '3 left');
              expect(catalog, findsOneWidget);
              expect(
                find.byKey(const ValueKey('shop-held-sales-open')),
                findsOneWidget,
              );
              expect(
                find.byKey(const ValueKey('shop-category-filters')),
                findsOneWidget,
              );
              expect(row, findsOneWidget);
              expect(price, findsOneWidget);
              expect(stock, findsOneWidget);
              final catalogRect = tester.getRect(catalog);
              final rowRect = tester.getRect(row);
              expect(rowRect.top, greaterThan(catalogRect.top));
              expect(
                rowRect.bottom,
                lessThanOrEqualTo(catalogRect.bottom - 16),
              );
              expect(
                tester.getRect(add).bottom,
                lessThanOrEqualTo(catalogRect.bottom - 16),
              );
              expect(tester.getRect(price).overlaps(rowRect), isTrue);
              expect(tester.getRect(stock).overlaps(rowRect), isTrue);
              expect(
                tester.takeException(),
                isNull,
                reason:
                    'Catalog before adding item: MY=$myanmar scale=$textScale',
              );
              final reportedErrors = await _captureFlutterErrors(() async {
                await tester.tap(row);
                await tester.pumpAndSettle();
              });
              final summary = find.byKey(
                const ValueKey('shop-checkout-summary'),
              );
              final total = find.descendant(
                of: summary,
                matching: find.text(myanmar ? '၂,၅၀၀ ကျပ်' : '2,500 MMK'),
              );
              final member = find.byKey(
                const ValueKey('shop-select-member-card'),
              );
              expect(summary, findsOneWidget);
              expect(total, findsOneWidget);
              expect(tester.getSize(member).width, greaterThanOrEqualTo(48));
              final actions = find.byKey(const ValueKey('shop-cart-actions'));
              expect(actions, findsOneWidget);
              final actionBounds = tester.getRect(actions);
              final basketBounds = tester.getRect(
                find.byKey(const ValueKey('shop-split-basket')),
              );
              expect(
                actionBounds.left,
                greaterThanOrEqualTo(basketBounds.left),
              );
              expect(actionBounds.right, lessThanOrEqualTo(basketBounds.right));
              for (final key in ['shop-hold-sale', 'shop-clear-sale']) {
                final action = find.byKey(ValueKey(key));
                expect(action, findsOneWidget);
                final bounds = tester.getRect(action);
                expect(bounds.height, greaterThanOrEqualTo(48));
                expect(bounds.left, greaterThanOrEqualTo(actionBounds.left));
                expect(bounds.right, lessThanOrEqualTo(actionBounds.right));
                expect(bounds.top, greaterThanOrEqualTo(actionBounds.top));
                expect(bounds.bottom, lessThanOrEqualTo(actionBounds.bottom));
              }
              expect(
                tester.getRect(total).right,
                lessThanOrEqualTo(tester.getRect(summary).right),
              );
              expect((await database.readCounterSaleDraft())?.quantities, {
                'tea': 1,
              });
              expect(
                tester.takeException(),
                isNull,
                reason:
                    'Basket after adding item: MY=$myanmar scale=$textScale; '
                    'renderOrigin=${_boundedRenderOrigin(reportedErrors)}',
              );
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pump(const Duration(milliseconds: 1));
              await database.close();
            }
          }
        }
      },
    );

    testWidgets('tablet Sell hint stays visible with enlarged text', (
      tester,
    ) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.physicalSize = const Size(820, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      for (final myanmar in [false, true]) {
        final database = ShopDatabase(NativeDatabase.memory());
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 2,
        );
        try {
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: myanmar,
            ),
          );
          await tester.pumpAndSettle();
          final search = tester.widget<TextField>(
            find.byKey(const ValueKey('shop-sale-search-field')),
          );
          expect(
            search.decoration?.hintText,
            myanmar ? 'ရှာ / စကင်ဖတ်' : 'Search or scan',
          );
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      }
    });

    testWidgets(
      'catalog rows and photo controls stay touch-sized at app widths',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (final width in [320.0, 360.0, 390.0, 820.0, 1200.0]) {
          for (final myanmar in [false, true]) {
            tester.view.physicalSize = Size(width, 800);
            tester.platformDispatcher.textScaleFactorTestValue = width == 320
                ? 1.5
                : width == 360
                ? 1.3
                : 1.0;
            final database = ShopDatabase(NativeDatabase.memory());
            await database.addProduct(
              id: 'rice',
              name: myanmar
                  ? 'ဆန်အိတ် အရည်အသွေးကောင်း ၁၀ ကီလိုဂရမ်'
                  : 'Premium rice 10 kg bag',
              priceMmk: 24900,
              openingStock: 3,
            );
            await tester.pumpWidget(
              ShopApp(
                testOnlyAllowMissingRuntimeScope: true,
                initialCounter: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://app.supermega.dev',
                initialMyanmar: myanmar,
              ),
            );
            await tester.pumpAndSettle();

            if (width <= 390) {
              final newProductLabel = myanmar
                  ? 'ကုန်ပစ္စည်းအသစ်'
                  : 'New product';
              final newProduct = find.byKey(
                const ValueKey('shop-new-product-phone'),
              );
              expect(find.text(newProductLabel), findsOneWidget);
              expect(newProduct, findsOneWidget);
              expect(
                tester.getSize(newProduct).height,
                greaterThanOrEqualTo(48),
              );
              await tester.tap(newProduct);
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('shop-product-name')),
                findsOneWidget,
              );
              Navigator.of(
                tester.element(find.byKey(const ValueKey('shop-product-name'))),
              ).pop();
              await tester.pumpAndSettle();
            }

            final addLabel = myanmar ? 'အရောင်းထဲထည့်ရန်' : 'Add to sale';
            final row = find.byKey(const ValueKey('shop-catalog-row:rice'));
            expect(row, findsOneWidget);
            expect(find.byTooltip(addLabel), findsOneWidget);
            expect(tester.getSize(row).height, greaterThanOrEqualTo(56));
            if (width == 820) {
              expect(
                find.byKey(const ValueKey('shop-split-basket')),
                findsOneWidget,
              );
            } else if (width == 1200) {
              expect(
                find.byKey(const ValueKey('shop-split-basket')),
                findsOneWidget,
              );
            }
            if (width == 320) {
              expect(
                tester
                    .widget<Text>(
                      find.descendant(
                        of: row,
                        matching: find.text(
                          myanmar
                              ? 'ဆန်အိတ် အရည်အသွေးကောင်း ၁၀ ကီလိုဂရမ်'
                              : 'Premium rice 10 kg bag',
                        ),
                      ),
                    )
                    .maxLines,
                2,
              );
              final addAffordance = find.byKey(
                const ValueKey('shop-add-affordance:rice'),
              );
              expect(
                find.descendant(
                  of: addAffordance,
                  matching: find.text(myanmar ? 'ထည့်' : 'Add'),
                ),
                findsOneWidget,
              );
              expect(
                tester.getSize(addAffordance).height,
                greaterThanOrEqualTo(44),
              );
            }
            expect(
              find.byKey(const ValueKey('shop-product-photo:rice')),
              findsNothing,
            );
            expect(
              find.byKey(const ValueKey('shop-product-media:rice')),
              findsNothing,
            );
            expect(
              find.text(myanmar ? '၂၄,၉၀၀ ကျပ်' : '24,900 MMK'),
              findsOneWidget,
            );
            if (width <= 390) {
              final name = find.descendant(
                of: row,
                matching: find.text(
                  myanmar
                      ? 'ဆန်အိတ် အရည်အသွေးကောင်း ၁၀ ကီလိုဂရမ်'
                      : 'Premium rice 10 kg bag',
                ),
              );
              final price = find.descendant(
                of: row,
                matching: find.text(myanmar ? '၂၄,၉၀၀ ကျပ်' : '24,900 MMK'),
              );
              final stock = find.descendant(
                of: row,
                matching: find.text(myanmar ? '၃ ကျန်' : '3 left'),
              );
              expect(tester.getTopLeft(price).dx, tester.getTopLeft(name).dx);
              if (width == 390) {
                expect(tester.getTopLeft(stock).dx, tester.getTopLeft(name).dx);
              } else {
                expect(
                  tester.getTopLeft(stock).dx,
                  tester
                      .getTopLeft(
                        find.byKey(const ValueKey('shop-add-affordance:rice')),
                      )
                      .dx,
                );
              }
              expect(
                tester
                    .getTopLeft(
                      find.byKey(const ValueKey('shop-add-affordance:rice')),
                    )
                    .dx,
                greaterThan(tester.getTopRight(name).dx),
              );
            }
            expect(tester.takeException(), isNull);

            // The labeled target and the rest of the row both add the product.
            await tester.tap(
              width == 320
                  ? find.byKey(const ValueKey('shop-add-affordance:rice'))
                  : row,
            );
            await tester.pumpAndSettle();
            expect(find.text('Choose photo'), findsNothing);
            if (width == 820) {
              expect(
                find.byKey(const ValueKey('shop-split-basket')),
                findsOneWidget,
              );
            }
            expect(
              width >= 820
                  ? find.text(myanmar ? 'ငွေသား' : 'Cash sale')
                  : find.textContaining(
                      myanmar ? 'အရောင်းစစ်ရန်' : 'Review sale',
                    ),
              findsOneWidget,
            );
            if (width >= 820) {
              await tester.tap(
                find.byTooltip(myanmar ? 'တစ်ခုထပ်ထည့်ရန်' : 'Add one'),
              );
              await tester.pumpAndSettle();
              expect(
                tester
                    .widget<Text>(
                      find.byKey(const ValueKey('shop-cart-line-total:rice')),
                    )
                    .data,
                myanmar ? '၄၉,၈၀၀ ကျပ်' : '49,800 MMK',
              );
            }
            expect(tester.takeException(), isNull);

            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            await database.close();
          }
        }
      },
    );

    testWidgets('320px Burmese Sell shows three rows and scrolls to a fourth', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        for (final (id, name, price) in [
          ('water', 'ALPINE သောက်ရေသန့်', 5700),
          ('soap', 'BAYDAR အဝတ်လျှော်ဆပ်ပြာ', 5900),
          ('rice', 'KAUNG ရန်ကုန် ဆန်', 12450),
          ('noodles', 'MAMA ကြက်သား အမြန်ခေါက်ဆွဲ', 2950),
        ]) {
          await database.addProduct(
            id: id,
            name: name,
            priceMmk: price,
            openingStock: 20,
          );
        }
        await database.saveProductThumbnail(
          'water',
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJ'
            'AAAADUlEQVR4nGPQyNjxHwAETAJIB09U9wAAAABJRU5ErkJggg==',
          ),
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://example.invalid',
            initialMyanmar: true,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text('ရောင်းရန်'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('ကုန်ပစ္စည်းများ'), findsOneWidget);
        expect(
          tester.getSize(find.byType(TextField).first).height,
          greaterThanOrEqualTo(44),
        );
        expect(
          find.descendant(
            of: find.byType(ShopTaskPageHeader),
            matching: find.text('ရောင်းရန်'),
          ),
          findsNothing,
        );
        final thirdRow = find.byKey(const ValueKey('shop-catalog-row:rice'));
        final fourthRow = find.byKey(
          const ValueKey('shop-catalog-row:noodles'),
        );
        expect(
          find.byKey(const ValueKey('shop-product-photo:water')),
          findsOneWidget,
        );
        expect(thirdRow, findsOneWidget);
        final navigationTop = tester.getTopLeft(find.byType(NavigationBar)).dy;
        expect(tester.getBottomLeft(thirdRow).dy, lessThan(navigationTop));
        await tester.scrollUntilVisible(
          fourthRow,
          120,
          scrollable: find
              .ancestor(of: thirdRow, matching: find.byType(Scrollable))
              .first,
        );
        await tester.pumpAndSettle();
        expect(fourthRow, findsOneWidget);
        expect(tester.getBottomLeft(fourthRow).dy, lessThan(navigationTop + 1));
        expect(tester.getSize(thirdRow).height, greaterThanOrEqualTo(44));
        expect(
          tester
              .getSize(find.byKey(const ValueKey('shop-add-affordance:rice')))
              .height,
          greaterThanOrEqualTo(44),
        );
        expect(
          find.descendant(of: fourthRow, matching: find.text('ထည့်')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: thirdRow,
                  matching: find.text('KAUNG ရန်ကုန် ဆန်'),
                ),
              )
              .semanticsLabel,
          'KAUNG ရန်ကုန် ဆန်',
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('Burmese cash review stays uncommitted until confirmed', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      await database.addProduct(
        id: 'tea',
        name: 'လက်ဖက်ရည်',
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
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('အရောင်းထဲထည့်ရန်'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('အရောင်းစစ်ရန်'));
      await tester.pumpAndSettle();
      expect(find.text('၂,၅၀၀ ကျပ် × ၁'), findsOneWidget);
      expect(find.text('၁'), findsOneWidget);
      expect(find.text('မိုဘိုင်းငွေပေးချေမှု'), findsOneWidget);
      await tester.tap(find.text('ငွေသား'));
      await tester.pumpAndSettle();
      expect(find.text('ငွေသားရပြီလား။'), findsOneWidget);
      expect(await database.countSales(), 0);
      await tester.tap(find.text('ပြန်သွားရန်'));
      await tester.pumpAndSettle();
      expect(await database.countSales(), 0);
      await database.close();
    });

    testWidgets('compact Burmese checkout keeps both payment actions visible', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      await database.addProduct(
        id: 'tea',
        name: 'လက်ဖက်ရည်',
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
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'initial compact catalog');
      await tester.tap(find.byTooltip('အရောင်းထဲထည့်ရန်'));
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: 'compact catalog with basket',
      );
      await tester.tap(find.textContaining('အရောင်းစစ်ရန်'));
      await tester.pumpAndSettle();
      expect(find.text('ငွေသား'), findsOneWidget);
      expect(find.text('မိုဘိုင်းငွေပေးချေမှု'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await database.close();
    });

    testWidgets('cart sheet refreshes a changed product price before cash', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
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
          initialMyanmar: false,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add to sale'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Review sale'));
      await tester.pumpAndSettle();
      expect(find.text('2,500 MMK'), findsWidgets);
      await database.customUpdate(
        'UPDATE shop_products SET price_mmk = 3000 WHERE id = ?',
        variables: [const Variable<String>('tea')],
        updates: {database.shopProducts},
      );
      await tester.pumpAndSettle();
      expect(find.text('3,000 MMK'), findsWidgets);
      await tester.tap(find.text('Cash sale'));
      await tester.pumpAndSettle();
      expect(find.text('Cash received?'), findsNothing);
      expect(await database.countSales(), 0);
      await tester.tap(find.text('Cash sale'));
      await tester.pumpAndSettle();
      expect(find.text('Cash received?'), findsOneWidget);
      expect(find.text('3,000 MMK'), findsWidgets);
      await tester.tap(find.text('Complete sale'));
      await tester.pumpAndSettle();
      expect(await database.countSales(), 1);
      expect((await database.readActiveProducts()).single.onHand, 1);
      await database.close();
    });

    testWidgets('reopened held sale reviews a renamed and repriced item', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 2,
        );
        await database.saveCounterSaleDraft(
          operationId: 'held-rename',
          quantities: const {'tea': 1},
        );
        await database.holdCounterSaleDraft(
          id: 'held-rename-ticket',
          name: 'Customer May',
          operationId: 'held-rename',
        );
        final stockMovementsBefore = await database.countStockMovements();
        final heldBefore = (await database.readHeldSaleTickets()).single.draft;
        expect(heldBefore.productNames, {'tea': 'Tea'});
        expect(heldBefore.unitPricesMmk, {'tea': 2500});
        await database.updateProductDetails(
          operationId: 'rename-held-tea',
          productId: 'tea',
          expectedName: 'Tea',
          expectedCategory: '',
          expectedPriceMmk: 2500,
          expectedBarcode: null,
          name: 'Tea large',
          category: '',
          priceMmk: 3000,
          barcode: null,
        );
        final heldAfterEdit =
            (await database.readHeldSaleTickets()).single.draft;
        expect(heldAfterEdit.productNames, {'tea': 'Tea'});
        expect(heldAfterEdit.unitPricesMmk, {'tea': 2500});
        expect((await database.readActiveProducts()).single.onHand, 2);
        expect(await database.countStockMovements(), stockMovementsBefore);
        await tester.pumpWidget(
          MaterialApp(
            home: ShopHome(
              testOnlyAllowMissingRuntimeScope: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://example.invalid',
              myanmar: false,
              onLanguageChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('shop-held-sales-open')));
        await tester.pumpAndSettle();
        expect(
          (tester
                      .widget<ListTile>(
                        find.byKey(
                          const ValueKey('shop-held-reopen:held-rename-ticket'),
                        ),
                      )
                      .subtitle!
                  as Text)
              .data,
          contains('2,500 MMK'),
        );
        await tester.tap(
          find.byKey(const ValueKey('shop-held-reopen:held-rename-ticket')),
        );
        await tester.pumpAndSettle();
        expect((await database.readCounterSaleDraft())?.productNames, {
          'tea': 'Tea',
        });
        expect((await database.readCounterSaleDraft())?.unitPricesMmk, {
          'tea': 2500,
        });
        await tester.tap(find.textContaining('Review sale'));
        await tester.pumpAndSettle();
        expect(find.text('Tea large'), findsWidgets);
        expect(find.text('3,000 MMK'), findsWidgets);
        expect(
          find.text('Sale restored. Review changed items before checkout.'),
          findsOneWidget,
        );
        await tester.ensureVisible(find.text('Cash sale'));
        await tester.pumpAndSettle();
        expect(find.text('Cash sale').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Cash sale'));
        await tester.pumpAndSettle();
        expect(find.text('Cash received?'), findsNothing);
        expect(await database.countSales(), 0);
        expect((await database.readCounterSaleDraft())?.productNames, {
          'tea': 'Tea large',
        });
        expect((await database.readCounterSaleDraft())?.unitPricesMmk, {
          'tea': 3000,
        });
        expect((await database.readActiveProducts()).single.onHand, 2);
        expect(await database.countStockMovements(), stockMovementsBefore);
        await tester.ensureVisible(find.text('Cash sale'));
        await tester.pumpAndSettle();
        expect(find.text('Cash sale').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Cash sale'));
        await tester.pumpAndSettle();
        expect(find.text('Cash received?'), findsOneWidget);
        await tester.tap(find.text('Complete sale'));
        await tester.pumpAndSettle();
        final sale = await database.select(database.shopSaleLines).getSingle();
        expect(sale.productName, 'Tea large');
        expect(sale.unitPriceMmk, 3000);
        expect(await database.countSales(), 1);
        expect((await database.readActiveProducts()).single.onHand, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    test(
      'cash commit rejects offsetting line-price changes at the same total',
      () async {
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'a',
            name: 'A',
            priceMmk: 2000,
            openingStock: 2,
          );
          await database.addProduct(
            id: 'b',
            name: 'B',
            priceMmk: 3000,
            openingStock: 2,
          );
          await database.updateProductDetails(
            operationId: 'edit-a-price',
            productId: 'a',
            expectedName: 'A',
            expectedCategory: '',
            expectedPriceMmk: 2000,
            expectedBarcode: null,
            name: 'A',
            category: '',
            priceMmk: 2500,
            barcode: null,
          );
          await database.updateProductDetails(
            operationId: 'edit-b-price',
            productId: 'b',
            expectedName: 'B',
            expectedCategory: '',
            expectedPriceMmk: 3000,
            expectedBarcode: null,
            name: 'B',
            category: '',
            priceMmk: 2500,
            barcode: null,
          );
          final salesBefore = await database.countSales();
          final stockBefore = await database.countStockMovements();
          await expectLater(
            database.recordSale(
              operationId: 'offset-price-sale',
              paymentMethod: 'cash',
              lines: const [
                ShopSaleLineInput(productId: 'a', quantity: 1),
                ShopSaleLineInput(productId: 'b', quantity: 1),
              ],
              expectedTotalMmk: 5000,
              expectedUnitPricesMmk: const {'a': 2000, 'b': 3000},
            ),
            throwsStateError,
          );
          expect(await database.countSales(), salesBefore);
          expect(await database.countStockMovements(), stockBefore);
          expect(
            (await database.readActiveProducts()).every((p) => p.onHand == 2),
            isTrue,
          );
        } finally {
          await database.close();
        }
      },
    );

    testWidgets('rapid cash taps open one confirmation and record one sale', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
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
          initialMyanmar: false,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add to sale'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Review sale'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cash sale'));
      await tester.tap(find.text('Cash sale'));
      await tester.pumpAndSettle();
      expect(find.text('Cash received?'), findsOneWidget);
      await tester.tap(find.text('Complete sale'));
      await tester.pumpAndSettle();
      expect(await database.countSales(), 1);
      expect((await database.readActiveProducts()).single.onHand, 1);
      expect(find.text('Cash received?'), findsNothing);
      await database.close();
    });

    for (final myanmar in [false, true]) {
      testWidgets(
        'pending cafe stock reservation blocks counter cash in ${myanmar ? 'Myanmar' : 'English'}',
        (tester) async {
          _usePhoneViewport(tester);
          final database = ShopDatabase(NativeDatabase.memory());
          try {
            await database.addProduct(
              id: 'reserved-tea',
              name: 'Reserved tea',
              priceMmk: 2500,
              openingStock: 1,
            );
            final cafeStore = ShopCafeOrderStore(database);
            final reservedOrder = await cafeStore.applyCommand(
              CafeOrderCommand(
                id: 'reserve-cafe-command',
                ticketId: 'reserve-cafe-ticket',
                expectedVersion: 0,
                lines: [
                  CafeOrderLine.local(
                    id: 'reserve-cafe-line',
                    productId: 'reserved-tea',
                    quantity: 1,
                    baseUnitPriceMmk: 2500,
                    remark: '',
                    modifiers: const [],
                  ),
                ],
              ),
              const {},
            );
            await database.beginPendingCashCheckout(
              operationId: 'reserved-cafe-screen-sale',
              checkoutKind: 'cafe',
              subjectId: reservedOrder.ticket.id,
            );
            final movementsBefore = await database.countStockMovements();
            final outboxBefore = await database.countOutboxOperations();

            await tester.pumpWidget(
              ShopApp(
                testOnlyAllowMissingRuntimeScope: true,
                initialCounter: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://app.supermega.dev',
                initialMyanmar: myanmar,
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.byTooltip(myanmar ? 'အရောင်းထဲထည့်ရန်' : 'Add to sale'),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.textContaining(myanmar ? 'အရောင်းစစ်ရန်' : 'Review sale'),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.text(myanmar ? 'ငွေသား' : 'Cash sale'));
            await tester.pumpAndSettle();
            await tester.tap(
              find.text(myanmar ? 'အတည်ပြုရန်' : 'Complete sale'),
            );
            await tester.pumpAndSettle();

            expect(
              find.text(
                myanmar
                    ? 'ဤအရောင်းအတွက် Reserved tea ၀ ခုသာ ရနိုင်ပြီး ၁ ခုလိုပါသည်။ အရောင်းစာရင်းကို ပြန်စစ်ပါ။'
                    : 'Reserved tea has 0 available for this sale, but it needs 1. Review the basket.',
              ),
              findsOneWidget,
            );
            expect(await database.countSales(), 0);
            expect((await database.readActiveProducts()).single.onHand, 1);
            expect(await database.countStockMovements(), movementsBefore);
            expect(await database.countOutboxOperations(), outboxBefore);
            expect(
              await database.readPendingCashCheckout(
                checkoutKind: 'cafe',
                subjectId: reservedOrder.ticket.id,
              ),
              isNotNull,
            );
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            await database.close();
          }
        },
      );
    }

    testWidgets('clearing an unfinished sale requires confirmation', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea-clear',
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
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Add to sale'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Review sale'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Add one'));
        await tester.tap(find.byKey(const ValueKey('shop-clear-sale')));
        await tester.pumpAndSettle();
        expect(find.text('Clear current sale?'), findsOneWidget);
        expect(find.textContaining('2 items will be removed'), findsOneWidget);
        final addOneButton = find.ancestor(
          of: find.byTooltip('Add one'),
          matching: find.byType(IconButton),
        );
        expect(tester.widget<IconButton>(addOneButton).onPressed, isNull);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Cash sale'),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, 'Mobile money'),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<TextButton>(find.byKey(const ValueKey('shop-hold-sale')))
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('shop-select-member-card')),
              )
              .onPressed,
          isNull,
        );
        expect(
          find.textContaining('Saved sales and stock will not change.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Keep sale'));
        await tester.pumpAndSettle();
        expect((await database.readCounterSaleDraft())?.quantities, {
          'tea-clear': 2,
        });
        expect(await database.countSales(), 0);
        expect((await database.readActiveProducts()).single.onHand, 2);

        await tester.tap(find.byKey(const ValueKey('shop-clear-sale')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('shop-clear-sale-confirm')));
        await tester.pumpAndSettle();
        expect(await database.readCounterSaleDraft(), isNull);
        expect(await database.countSales(), 0);
        expect((await database.readActiveProducts()).single.onHand, 2);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets(
      'clear failure keeps the unfinished basket and creates no sale effects',
      (tester) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'tea-clear-failure',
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
              initialMyanmar: false,
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Add to sale'));
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Review sale'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Add one'));
          await tester.pumpAndSettle();

          final draftBefore = await database.readCounterSaleDraft();
          final stockBefore =
              (await database.readActiveProducts()).single.onHand;
          final salesBefore = await database.countSales();
          final stockEffectsBefore = await database.countStockMovements();
          final outboxBefore = await database.countOutboxOperations();
          await database.customStatement('''
CREATE TRIGGER synthetic_counter_draft_delete_failure
BEFORE DELETE ON shop_counter_drafts
BEGIN
  SELECT RAISE(ABORT, 'synthetic clear failure');
END
''');
          try {
            await tester.tap(find.byKey(const ValueKey('shop-clear-sale')));
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const ValueKey('shop-clear-sale-confirm')),
            );
            await tester.pumpAndSettle();

            expect(
              find.text(
                'Could not clear this sale. The basket is unchanged; try again.',
              ),
              findsOneWidget,
            );
            expect(
              (await database.readCounterSaleDraft())?.operationId,
              draftBefore?.operationId,
            );
            expect((await database.readCounterSaleDraft())?.quantities, {
              'tea-clear-failure': 2,
            });
            expect(await database.countSales(), salesBefore);
            expect(await database.countStockMovements(), stockEffectsBefore);
            expect(await database.countOutboxOperations(), outboxBefore);
            expect(
              (await database.readActiveProducts()).single.onHand,
              stockBefore,
            );
            expect(find.textContaining('5,000 MMK'), findsWidgets);
          } finally {
            await database.customStatement(
              'DROP TRIGGER synthetic_counter_draft_delete_failure',
            );
          }
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets(
      'cash tender shows change and a short payment cannot record a sale',
      (tester) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        await database.addProduct(
          id: 'rice',
          name: 'Rice',
          priceMmk: 13500,
          openingStock: 2,
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Add to sale'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Review sale'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cash sale'));
        await tester.pumpAndSettle();

        expect(await database.countSales(), 0);
        expect(
          tester
              .widget<EditableText>(
                find.descendant(
                  of: find.byKey(const ValueKey('shop-cash-given')),
                  matching: find.byType(EditableText),
                ),
              )
              .focusNode
              .hasFocus,
          isTrue,
        );
        await tester.enterText(
          find.byKey(const ValueKey('shop-cash-given')),
          '20000',
        );
        await tester.pumpAndSettle();
        expect(find.text('Change'), findsOneWidget);
        expect(find.text('6,500 MMK'), findsOneWidget);
        expect(await database.countSales(), 0);

        await tester.enterText(
          find.byKey(const ValueKey('shop-cash-given')),
          '12000',
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Cash given is less than the amount due.'),
          findsOneWidget,
        );
        final confirm = find.ancestor(
          of: find.text('Complete sale'),
          matching: find.byType(FilledButton),
        );
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        expect(await database.countSales(), 0);
        expect((await database.readActiveProducts()).single.onHand, 2);

        await tester.enterText(
          find.byKey(const ValueKey('shop-cash-given')),
          '20000',
        );
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        final savedChange = find.byKey(
          const ValueKey('shop-sale-completion-change'),
        );
        expect(savedChange, findsOneWidget);
        expect(tester.widget<Text>(savedChange).data, 'Change: 6,500 MMK');
        expect(savedChange.hitTestable(), findsOneWidget);
        expect(await database.countSales(), 1);
        expect((await database.readActiveProducts()).single.onHand, 1);
        await database.close();
      },
    );

    testWidgets(
      'cash tender rejects pasted separators and enforces whole-MMK boundaries',
      (tester) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        await database.addProduct(
          id: 'rice-cash-boundary',
          name: 'Rice',
          priceMmk: 13500,
          openingStock: 2,
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Add to sale'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Review sale'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cash sale'));
        await tester.pumpAndSettle();

        final field = find.byKey(const ValueKey('shop-cash-given'));
        final confirm = find.ancestor(
          of: find.text('Complete sale'),
          matching: find.byType(FilledButton),
        );
        String enteredText() => tester
            .widget<EditableText>(
              find.descendant(of: field, matching: find.byType(EditableText)),
            )
            .controller
            .text;

        for (final pasted in ['20.000', '20,000', '20,000.50']) {
          await tester.enterText(field, pasted);
          await tester.pumpAndSettle();
          expect(enteredText(), pasted);
          expect(find.text('Enter a valid amount.'), findsOneWidget);
          expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
          expect(await database.countSales(), 0);
        }

        await tester.enterText(field, '၀');
        await tester.pumpAndSettle();
        expect(
          find.text('Cash given is less than the amount due.'),
          findsOneWidget,
        );
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

        await tester.enterText(field, '200000000000000');
        await tester.pumpAndSettle();
        expect(find.text('199,999,999,986,500 MMK'), findsOneWidget);
        expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);

        await tester.enterText(field, '200000000000001');
        await tester.pumpAndSettle();
        expect(find.text('Enter a valid amount.'), findsOneWidget);
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

        await tester.enterText(field, '13500');
        await tester.pumpAndSettle();
        expect(find.text('0 MMK'), findsOneWidget);
        await tester.tap(find.text('Complete sale'));
        await tester.pumpAndSettle();
        expect(await database.countSales(), 1);
        expect((await database.readActiveProducts()).single.onHand, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      },
    );

    for (final myanmar in [false, true]) {
      testWidgets(
        'dedicated member card selection links one cash sale in ${myanmar ? 'MY' : 'EN'}',
        (tester) async {
          _usePhoneViewport(tester);
          final database = ShopDatabase(NativeDatabase.memory());
          const memberId = 'mem_11111111111111111111111111111111';
          final memberToken = _widgetMemberToken(1);
          await _seedWidgetMember(
            database,
            memberId: memberId,
            displayCode: '00001234',
            token: memberToken,
          );
          await database.addProduct(
            id: 'rice-member',
            name: 'Rice',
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
              initialMyanmar: myanmar,
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byTooltip(myanmar ? 'အရောင်းထဲထည့်ရန်' : 'Add to sale'),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.textContaining(myanmar ? 'အရောင်းစစ်ရန်' : 'Review sale'),
          );
          await tester.pumpAndSettle();

          final selector = find.byKey(
            const ValueKey('shop-select-member-card'),
          );
          await tester.ensureVisible(selector);
          await tester.tap(selector);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('shop-member-card-input')),
            _widgetMemberToken(9),
          );
          await tester.tap(
            find.byKey(const ValueKey('shop-member-card-apply')),
          );
          await tester.pumpAndSettle();
          expect(
            find.text(
              myanmar
                  ? 'ဤအသင်းဝင်ကတ်ကို မသိပါ၊ အစားထိုးထားပါသည် သို့မဟုတ် ပိတ်ထားပါသည်။'
                  : 'This member card is unknown, replaced or revoked.',
            ),
            findsOneWidget,
          );
          expect(await database.countSales(), 0);

          await tester.enterText(
            find.byKey(const ValueKey('shop-member-card-input')),
            memberToken,
          );
          await tester.tap(
            find.byKey(const ValueKey('shop-member-card-apply')),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('shop-selected-member-card')),
            findsOneWidget,
          );
          expect(find.text('00001234'), findsOneWidget);

          await tester.tap(find.text(myanmar ? 'ငွေသား' : 'Cash sale'));
          await tester.pumpAndSettle();
          await tester.tap(find.text(myanmar ? 'အတည်ပြုရန်' : 'Complete sale'));
          await tester.pumpAndSettle();
          final sale = (await database.readRecentSales()).single;
          expect(sale.member?.memberId, memberId);
          expect(await database.countSales(), 1);
          expect((await database.readActiveProducts()).single.onHand, 1);
          await database.close();
        },
      );
    }

    testWidgets(
      'member selection is cleared when a sale is held before the next walk-in checkout',
      (tester) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        final memberToken = _widgetMemberToken(21);
        try {
          await _seedWidgetMember(
            database,
            memberId: 'mem_21212121212121212121212121212121',
            displayCode: '00000021',
            token: memberToken,
          );
          await database.addProduct(
            id: 'held-member-rice',
            name: 'Rice',
            priceMmk: 1000,
            openingStock: 3,
          );
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: false,
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Add to sale'));
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Review sale'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('shop-select-member-card')),
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('shop-member-card-input')),
            memberToken,
          );
          await tester.tap(
            find.byKey(const ValueKey('shop-member-card-apply')),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('shop-selected-member-card')),
            findsOneWidget,
          );
          await tester.ensureVisible(
            find.byKey(const ValueKey('shop-hold-sale')),
          );
          await tester.tap(find.byKey(const ValueKey('shop-hold-sale')));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('shop-held-sale-name')),
            'Member A',
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('shop-held-sale-confirm')),
          );
          await tester.pumpAndSettle();
          if (find
              .byKey(const ValueKey('shop-hold-sale'))
              .evaluate()
              .isNotEmpty) {
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
          }
          await tester.ensureVisible(
            find.byKey(const ValueKey('shop-held-sales-open')),
          );
          await tester.tap(find.byKey(const ValueKey('shop-held-sales-open')));
          await tester.pumpAndSettle();
          final heldId = (await database.readHeldSaleTickets()).single.id;
          await tester.tap(find.byKey(ValueKey('shop-held-reopen:$heldId')));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.textContaining('Review sale'));
          await tester.tap(find.textContaining('Review sale'));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('shop-selected-member-card')),
            findsNothing,
          );
          expect(find.text('Cash sale').hitTestable(), findsOneWidget);
          await tester.tap(find.text('Cash sale'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Complete sale'));
          await tester.pumpAndSettle();
          final sale = (await database.readRecentSales()).single;
          expect(sale.member, isNull);
          expect(await database.readHeldSaleTickets(), isEmpty);
          expect((await database.readActiveProducts()).single.onHand, 2);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets('cancelling a member wallet intent restores a walk-in basket', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      final memberToken = _widgetMemberToken(24);
      try {
        await _seedWidgetMember(
          database,
          memberId: 'mem_24242424242424242424242424242424',
          displayCode: '00000024',
          token: memberToken,
        );
        await database.addProduct(
          id: 'wallet-member-tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 2,
        );
        await database.saveWalletSetup(
          MerchantWalletSetup(
            provider: 'KBZPay',
            merchantPhone: null,
            officialQrPayload: _testStaticMmqr(),
            issuerConfirmed: true,
          ),
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Add to sale'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Review sale'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('shop-select-member-card')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('shop-member-card-input')),
          memberToken,
        );
        await tester.tap(find.byKey(const ValueKey('shop-member-card-apply')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Mobile money'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mobile money'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('shop-pending-wallet-member')),
          findsWidgets,
        );
        expect(
          (await database.readPendingWalletCheckout())?.member?.displayCode,
          '00000024',
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('I checked: no payment arrived').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel checkout'));
        await tester.pumpAndSettle();
        expect(await database.readPendingWalletCheckout(), isNull);
        expect(
          find.byKey(const ValueKey('shop-selected-member-card')),
          findsNothing,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Review sale'));
        await tester.pumpAndSettle();
        expect(find.text('Cash sale').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Cash sale'));
        await tester.pumpAndSettle();
        if (find.text('Complete sale').evaluate().isEmpty) {
          expect(find.textContaining('An item changed'), findsOneWidget);
          expect(find.text('Cash sale').hitTestable(), findsOneWidget);
          await tester.tap(find.text('Cash sale'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Complete sale'));
        await tester.pumpAndSettle();
        final sale = (await database.readRecentSales()).single;
        expect(sale.member, isNull);
        expect(await database.countSales(), 1);
        expect((await database.readActiveProducts()).single.onHand, 1);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    for (final myanmar in [false, true]) {
      testWidgets(
        'member selector fits 320px at 1.5x and accepts a Tab scan in ${myanmar ? 'MY' : 'EN'}',
        (tester) async {
          tester.view.physicalSize = const Size(320, 900);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 1.5;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final database = ShopDatabase(NativeDatabase.memory());
          final token = _widgetMemberToken(myanmar ? 23 : 22);
          try {
            await _seedWidgetMember(
              database,
              memberId: myanmar
                  ? 'mem_23232323232323232323232323232323'
                  : 'mem_22222222222222222222222222222222',
              displayCode: myanmar ? '00000023' : '00000022',
              token: token,
            );
            await database.addProduct(
              id: 'compact-member-rice',
              name: 'Rice',
              priceMmk: 1000,
              openingStock: 2,
            );
            await tester.pumpWidget(
              ShopApp(
                testOnlyAllowMissingRuntimeScope: true,
                initialCounter: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://app.supermega.dev',
                initialMyanmar: myanmar,
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.byTooltip(myanmar ? 'အရောင်းထဲထည့်ရန်' : 'Add to sale'),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.textContaining(myanmar ? 'အရောင်းစစ်ရန်' : 'Review sale'),
            );
            await tester.pumpAndSettle();
            final selector = find.byKey(
              const ValueKey('shop-select-member-card'),
            );
            await tester.ensureVisible(selector);
            expect(tester.getSize(selector).height, greaterThanOrEqualTo(48));
            await tester.tap(selector);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await tester.enterText(
              find.byKey(const ValueKey('shop-member-card-input')),
              token,
            );
            await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
            await tester.pumpAndSettle();
            final layoutError = tester.takeException();
            expect(layoutError, isNull);
            expect(
              find.byKey(const ValueKey('shop-selected-member-card')),
              findsOneWidget,
            );
            final cash = find.widgetWithText(
              FilledButton,
              myanmar ? 'ငွေသား' : 'Cash sale',
            );
            final wallet = find.widgetWithText(
              OutlinedButton,
              myanmar ? 'မိုဘိုင်းငွေပေးချေမှု' : 'Mobile money',
            );
            await tester.ensureVisible(wallet);
            expect(tester.getSize(cash).height, greaterThanOrEqualTo(48));
            expect(tester.getSize(wallet).height, greaterThanOrEqualTo(48));
            await tester.tap(
              find.byTooltip(myanmar ? 'အသင်းဝင်ဖယ်ရန်' : 'Remove member'),
            );
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('shop-selected-member-card')),
              findsNothing,
            );
            expect(await database.countSales(), 0);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            await database.close();
          }
        },
      );
    }

    testWidgets('member-card token in product search cannot become a product', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'member-namespace-control',
          name: 'Control',
          priceMmk: 100,
          openingStock: 1,
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('shop-sale-search-field')),
          _widgetMemberToken(24),
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect((await database.readActiveProducts()).length, 1);
        expect(await database.readCounterSaleDraft(), isNull);
        expect(await database.countSales(), 0);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('legacy non-token SMC1 product code remains sellable', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'legacy-prefix-product',
          name: 'Legacy prefix product',
          priceMmk: 700,
          openingStock: 2,
        );
        await database.customStatement(
          "UPDATE shop_products SET barcode = 'SMC1.LEGACY-PRODUCT' "
          "WHERE id = 'legacy-prefix-product'",
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('shop-sale-search-field')),
          'SMC1.LEGACY-PRODUCT',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.textContaining('Review sale'), findsOneWidget);
        expect((await database.readCounterSaleDraft())?.quantities, const {
          'legacy-prefix-product': 1,
        });
        expect(await database.countSales(), 0);
        expect((await database.readActiveProducts()).single.onHand, 2);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets(
      'legacy SMC1 catalog collision disables member-card selection',
      (tester) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'legacy-member-prefix',
            name: 'Legacy member prefix',
            priceMmk: 700,
            openingStock: 2,
          );
          await database.customStatement(
            "UPDATE shop_products SET sku = 'SMC1.LEGACY-MERCHANT-SKU' "
            "WHERE id = 'legacy-member-prefix'",
          );
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: false,
            ),
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('shop-sale-search-field')),
            'SMC1.LEGACY-MERCHANT-SKU',
          );
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Review sale'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('shop-select-member-card')),
          );
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          expect(
            find.textContaining('Member cards are unavailable'),
            findsOneWidget,
          );
          expect(await database.countSales(), 0);
          expect((await database.readActiveProducts()).single.onHand, 2);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets(
      'Burmese cash confirmation labels the optional tender and change',
      (tester) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        await database.addProduct(
          id: 'rice',
          name: 'Rice',
          priceMmk: 13500,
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
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('အရောင်းထဲထည့်ရန်'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('အရောင်းစစ်ရန်'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('ငွေသား'));
        await tester.pumpAndSettle();
        expect(find.text('ပေးငွေ'), findsOneWidget);
        expect(find.text('မထည့်လည်းရ'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('shop-cash-given')),
          '၂၀၀၀၀',
        );
        await tester.pumpAndSettle();
        expect(find.text('ပြန်အမ်းငွေ'), findsOneWidget);
        expect(find.text('၆,၅၀၀ ကျပ်'), findsOneWidget);
        expect(await database.countSales(), 0);
        await database.close();
      },
    );

    testWidgets('unknown barcode creates a product that the next scan adds', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      await database.addProduct(
        id: 'tea',
        name: 'Tea',
        barcode: '9999999999999',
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
          initialMyanmar: false,
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '0012345678905');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect((await database.readActiveProducts()).length, 1);
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('shop-product-barcode')),
            )
            .controller!
            .text,
        '0012345678905',
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect((await database.readActiveProducts()).length, 1);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '0012345678905',
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('shop-product-name')),
        'Rice',
      );
      await tester.enterText(
        find.byKey(const ValueKey('shop-product-price')),
        '12000',
      );
      await tester.enterText(
        find.byKey(const ValueKey('shop-product-stock')),
        '3',
      );
      await tester.tap(find.text('Save product'));
      await tester.pumpAndSettle();

      expect(
        (await database.readActiveProducts())
            .singleWhere((item) => item.name == 'Rice')
            .barcode,
        '0012345678905',
      );
      expect(find.text('Rice'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue,
      );
      await tester.enterText(find.byType(TextField), '0012345678905');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.textContaining('Review sale'), findsOneWidget);
      await database.close();
    });

    testWidgets('ambiguous barcode never adds an arbitrary product', (
      tester,
    ) async {
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          barcode: '0012345678905',
          priceMmk: 2500,
          openingStock: 2,
        );
        await database.addProduct(
          id: 'rice',
          name: 'Rice',
          barcode: '0001234567890',
          priceMmk: 12000,
          openingStock: 2,
        );
        // Simulate a legacy/corrupt catalog; new product writes reject duplicates.
        await database.customUpdate(
          'UPDATE shop_products SET barcode = ? WHERE id = ?',
          variables: [
            const Variable<String>('0012345678905'),
            const Variable<String>('rice'),
          ],
          updates: {database.shopProducts},
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '0012345678905');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.textContaining('Review sale'), findsNothing);
        expect(
          find.textContaining('More than one product uses this barcode'),
          findsOneWidget,
        );
        expect(await database.countSales(), 0);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets(
      'Myanmar digit code entry adds only the exact stored barcode item',
      (tester) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'label',
            name: '0012345678905 display card',
            priceMmk: 1000,
            openingStock: 2,
          );
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            barcode: '0012345678905',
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
          await tester.pumpAndSettle();
          final search = find.byKey(const ValueKey('shop-sale-search-field'));

          await tester.enterText(search, '၀၀၁၂၃၄၅၆၇၈၉၀၅');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();

          expect((await database.readCounterSaleDraft())?.quantities, {
            'tea': 1,
          });
          expect(tester.widget<TextField>(search).controller!.text, isEmpty);
          expect(await database.countSales(), 0);
          expect((await database.readActiveProducts()).first.onHand, 2);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets(
      'codes differing only by Myanmar digits stay ambiguous and unsold',
      (tester) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            barcode: '0012345678905',
            priceMmk: 2500,
            openingStock: 2,
          );
          await database.addProduct(
            id: 'rice',
            name: 'Rice',
            barcode: '၀၀၁၂၃၄၅၆၇၈၉၀၅',
            priceMmk: 5000,
            openingStock: 2,
          );
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: false,
            ),
          );
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const ValueKey('shop-sale-search-field')),
            '0012345678905',
          );
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();

          expect(
            find.textContaining('More than one product uses this barcode'),
            findsOneWidget,
          );
          expect(await database.readCounterSaleDraft(), isNull);
          expect(await database.countSales(), 0);
          expect(
            {
              for (final item in await database.readActiveProducts())
                item.id: item.onHand,
            },
            {'tea': 2, 'rice': 2},
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets(
      'scanner resolves one exact code and keeps active search ready',
      (tester) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            sku: 'SKU-1',
            barcode: '111111',
            priceMmk: 2500,
            openingStock: 2,
          );
          await database.addProduct(
            id: 'rice',
            name: 'Rice',
            sku: 'RICE-2',
            barcode: 'SKU-1',
            priceMmk: 5000,
            openingStock: 2,
          );
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: false,
            ),
          );
          await tester.pumpAndSettle();
          final search = find.byType(TextField);

          await tester.enterText(search, 'SKU-1');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          expect(
            find.textContaining('More than one product uses this barcode'),
            findsOneWidget,
          );
          expect(find.textContaining('Review sale'), findsNothing);

          await tester.enterText(search, 'NO-MATCH');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          expect(
            find.textContaining('No exact barcode or SKU match'),
            findsOneWidget,
          );
          expect(find.textContaining('Review sale'), findsNothing);

          await tester.enterText(search, '111111');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          expect(find.textContaining('Review sale · 1'), findsOneWidget);
          expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);

          await tester.enterText(search, 'RICE-2');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
          expect(find.textContaining('Review sale · 2'), findsOneWidget);
          expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
          expect(await database.countSales(), 0);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets(
      'failed scanner draft save keeps the code available for one safe retry',
      (tester) async {
        _usePhoneViewport(tester);
        final database = _FailingScannerDraftDatabase();
        try {
          await database.addProduct(
            id: 'tea-scanner-retry',
            name: 'Tea',
            barcode: '0012345678905',
            priceMmk: 2500,
            openingStock: 2,
          );
          final stockMovementsBefore = await database.countStockMovements();
          final outboxBefore = await database.countOutboxOperations();
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: false,
            ),
          );
          await tester.pumpAndSettle();
          final search = find.byKey(const ValueKey('shop-sale-search-field'));

          await tester.enterText(search, '0012345678905');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();

          expect(database.draftSaveAttempts, 1);
          expect(
            tester.widget<TextField>(search).controller!.text,
            '0012345678905',
          );
          expect(
            find.textContaining('Could not save this basket change'),
            findsOneWidget,
          );
          expect(await database.readCounterSaleDraft(), isNull);
          expect(await database.countSales(), 0);
          expect((await database.readActiveProducts()).single.onHand, 2);
          expect(await database.countStockMovements(), stockMovementsBefore);
          expect(await database.countOutboxOperations(), outboxBefore);

          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();

          expect(database.draftSaveAttempts, 2);
          expect((await database.readCounterSaleDraft())?.quantities, {
            'tea-scanner-retry': 1,
          });
          expect(tester.widget<TextField>(search).controller!.text, isEmpty);
          expect(await database.countSales(), 0);
          expect((await database.readActiveProducts()).single.onHand, 2);
          expect(await database.countStockMovements(), stockMovementsBefore);
          expect(await database.countOutboxOperations(), outboxBefore);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    testWidgets(
      'scan field keeps leading zeros and handles submitted CR LF Tab and repeats',
      (tester) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'tea-wedge',
            name: 'Tea',
            barcode: '0012345678905',
            priceMmk: 2500,
            openingStock: 3,
          );
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: false,
            ),
          );
          await tester.pumpAndSettle();
          final search = find.byKey(const ValueKey('shop-sale-search-field'));
          await tester.tap(search);

          // A submitted CR/LF string is normalized as one scan. This simulates
          // the field value, not physical HID delivery, and preserves zeros.
          await tester.enterText(search, '0012345678905\r\n');
          await tester.testTextInput.receiveAction(TextInputAction.done);

          // A consecutive, separately triggered Tab scan is intentional quantity
          // two. Both durable draft writes must remain serialized.
          await tester.enterText(search, '0012345678905');
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          expect(find.textContaining('Review sale · 2'), findsOneWidget);
          expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
          expect(await database.countSales(), 0);
          expect((await database.readActiveProducts()).single.onHand, 3);

          // Empty Tab remains normal keyboard traversal; manual search can be
          // focused again and never commits a sale or changes stock.
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
          expect(FocusManager.instance.primaryFocus, isNotNull);
          expect(
            FocusManager.instance.primaryFocus,
            isNot(same(tester.widget<TextField>(search).focusNode)),
          );
          await tester.tap(search);
          await tester.enterText(search, 'Tea');
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(tester.widget<TextField>(search).controller!.text, 'Tea');
          expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);

          // An unknown numeric scan candidate stays available for manual lookup
          // and consumes its configured Tab terminator without changing stock.
          await tester.tap(search);
          await tester.enterText(search, '0099999999999');
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          expect(
            tester.widget<TextField>(search).controller!.text,
            '0099999999999',
          );
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(
            tester
                .widget<TextFormField>(
                  find.byKey(const ValueKey('shop-product-barcode')),
                )
                .controller!
                .text,
            '0099999999999',
          );
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          await tester.tap(search);
          expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
          expect(await database.countSales(), 0);
          expect((await database.readActiveProducts()).single.onHand, 3);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      },
    );

    // This regression loads real bundled fonts; keep it last in checkoutFirst
    // because font families remain registered for this test isolate.
    testWidgets(
      'tablet first sale survives portrait to landscape in EN and MY',
      (tester) async {
        final previousPlatform = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(
          () => debugDefaultTargetPlatformOverride = previousPlatform,
        );
        // Use the bundled text faces from visual_capture_test.dart. FontLoader
        // registration is isolate-wide, so keep this regression last in
        // checkoutFirst to leave preceding widget tests on their normal fonts.
        final fontsLoaded = await tester.runAsync<String>(() async {
          final inter = FontLoader('Inter')
            ..addFont(rootBundle.load('assets/fonts/Inter/Inter-Variable.ttf'));
          final myanmarFont = FontLoader('NotoSansMyanmar')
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
          await Future.wait<void>([
            inter.load(),
            myanmarFont.load(),
            myanmarUi.load(),
          ]);
          return 'bundled-fonts-loaded';
        });
        expect(tester.takeException(), isNull);
        expect(fontsLoaded, 'bundled-fonts-loaded');
        const settleStep = Duration(milliseconds: 100);
        const settleLimit = Duration(seconds: 5);
        for (final myanmar in [false, true]) {
          final locale = myanmar ? 'MY' : 'EN';
          tester.view.physicalSize = const Size(1600, 2560);
          tester.view.devicePixelRatio = 2;
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          final database = ShopDatabase(NativeDatabase.memory());
          final semantics = tester.ensureSemantics();

          Future<void> checkStage(
            String stage,
            Future<void> Function() action,
          ) async {
            Object? actionFailure;
            StackTrace? actionStack;
            final reportedErrors = await _captureFlutterErrors(() async {
              try {
                await action();
              } catch (error, stackTrace) {
                actionFailure = error;
                actionStack = stackTrace;
              }
            });
            final renderOrigin = _boundedRenderOrigin(reportedErrors);
            final flexErrors = reportedErrors.where(
              (details) => details.exception.toString().contains(
                'RenderFlex overflowed',
              ),
            );
            expect(
              flexErrors,
              isEmpty,
              reason: 'stage=$stage locale=$locale; renderOrigin=$renderOrigin',
            );
            expect(
              tester.takeException(),
              isNull,
              reason: 'stage=$stage locale=$locale; renderOrigin=$renderOrigin',
            );
            if (actionFailure != null) {
              debugPrintSynchronously(
                'Tablet regression action failed: stage=$stage locale=$locale; '
                'renderOrigin=$renderOrigin',
              );
              Error.throwWithStackTrace(actionFailure!, actionStack!);
            }
          }

          Future<void> settle() async {
            await tester.pumpAndSettle(
              settleStep,
              EnginePhase.sendSemanticsUpdate,
              settleLimit,
            );
          }

          void expectAppViewport(Size expected) {
            final appContext = tester.element(
              find.byKey(const ValueKey('shop-split-catalog')),
            );
            expect(MediaQuery.sizeOf(appContext), expected);
            expect(
              MediaQuery.textScalerOf(appContext).scale(14),
              closeTo(18.2, 0.01),
            );
          }

          BuildContext appScaffoldContext() {
            final completion = find.byKey(
              const ValueKey('shop-sale-completion-scroll'),
            );
            final appScaffold = find.ancestor(
              of: completion.evaluate().isEmpty
                  ? find.byKey(const ValueKey('shop-split-catalog'))
                  : completion,
              matching: find.byType(Scaffold),
            );
            expect(appScaffold, findsOneWidget);
            return tester.element(appScaffold);
          }

          void expectOuterScaffoldInsets(double physicalBottom) {
            expect(tester.view.viewInsets.bottom, physicalBottom);
            expect(
              MediaQuery.viewInsetsOf(appScaffoldContext()).bottom,
              closeTo(physicalBottom / tester.view.devicePixelRatio, 0.01),
            );
          }

          void expectControlAboveSimulatedKeyboard(Finder control) {
            final devicePixelRatio = tester.view.devicePixelRatio;
            final logicalWidth =
                tester.view.physicalSize.width / devicePixelRatio;
            final logicalHeight =
                tester.view.physicalSize.height / devicePixelRatio;
            final logicalInset =
                tester.view.viewInsets.bottom / devicePixelRatio;
            final keyboardTop = logicalHeight - logicalInset;
            final rect = tester.getRect(control);
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(logicalWidth));
            expect(rect.top, greaterThanOrEqualTo(0));
            expect(rect.bottom, lessThanOrEqualTo(keyboardTop));
          }

          try {
            await checkStage('portrait startup', () async {
              await tester.pumpWidget(
                ShopApp(
                  testOnlyAllowMissingRuntimeScope: true,
                  initialCounter: true,
                  database: database,
                  authClient: null,
                  apiBaseUrl: 'https://app.supermega.dev',
                  initialMyanmar: myanmar,
                ),
              );
              await settle();
            });
            expectAppViewport(const Size(800, 1280));

            final addFirstProduct = find.text(
              myanmar ? 'ပထမကုန်ပစ္စည်းထည့်ရန်' : 'Add first product',
            );
            await checkStage('open first-product form', () async {
              await tester.ensureVisible(addFirstProduct);
              await tester.tap(addFirstProduct);
              await settle();
            });
            await tester.enterText(
              find.byKey(const ValueKey('shop-product-name')),
              'Tea',
            );
            await tester.enterText(
              find.byKey(const ValueKey('shop-product-price')),
              '2500',
            );
            await tester.enterText(
              find.byKey(const ValueKey('shop-product-stock')),
              '3',
            );
            await checkStage('save first product', () async {
              await tester.tap(
                find.text(myanmar ? 'သိမ်းရန်' : 'Save product'),
              );
              await settle();
            });

            final product = (await database.readActiveProducts()).single;
            expect(product.name, 'Tea');
            expect(product.priceMmk, 2500);
            expect(product.onHand, 3);
            expect(await database.countSales(), 0);

            await checkStage('add Tea to basket in portrait', () async {
              final addToSale = find.byTooltip(
                myanmar ? 'အရောင်းထဲထည့်ရန်' : 'Add to sale',
              );
              await tester.ensureVisible(addToSale);
              await tester.tap(addToSale);
              await settle();
            });
            expect((await database.readCounterSaleDraft())?.quantities, {
              product.id: 1,
            });
            expect(await database.countSales(), 0);
            expect((await database.readActiveProducts()).single.onHand, 3);
            final stockMovementsBeforeSale = await database
                .countStockMovements();
            final outboxBeforeSale = await database.countOutboxOperations();

            tester.view.physicalSize = const Size(2560, 1600);
            await checkStage('landscape basket', settle);
            expectAppViewport(const Size(1280, 800));
            final basket = find.byKey(const ValueKey('shop-split-basket'));
            expect(basket, findsOneWidget);
            expect(
              find.descendant(of: basket, matching: find.text('Tea')),
              findsOneWidget,
            );
            expect(
              find.text(myanmar ? 'လက်ရှိအရောင်း' : 'Current sale'),
              findsOneWidget,
            );
            final money = myanmar ? '၂,၅၀၀ ကျပ်' : '2,500 MMK';
            expect(
              find.descendant(
                of: find.byKey(const ValueKey('shop-checkout-summary')),
                matching: find.text(money),
              ),
              findsOneWidget,
            );
            final cashLabel = myanmar ? 'ငွေသား' : 'Cash sale';
            final cashControl = find.widgetWithText(FilledButton, cashLabel);
            expect(cashControl.hitTestable(), findsOneWidget);
            expect(
              tester.getSize(cashControl).shortestSide,
              greaterThanOrEqualTo(48),
            );
            expect(await database.countSales(), 0);
            expect((await database.readActiveProducts()).single.onHand, 3);

            await checkStage('open cash confirmation', () async {
              await tester.tap(cashControl);
              await settle();
            });
            expect(
              find.text(myanmar ? 'ငွေသားရပြီလား။' : 'Cash received?'),
              findsOneWidget,
            );
            final completeLabel = myanmar ? 'အတည်ပြုရန်' : 'Complete sale';
            final confirmControl = find.widgetWithText(
              FilledButton,
              completeLabel,
            );
            expect(confirmControl.hitTestable(), findsOneWidget);
            expect(
              tester.getSize(confirmControl).shortestSide,
              greaterThanOrEqualTo(48),
            );
            expect(await database.countSales(), 0);
            expect((await database.readActiveProducts()).single.onHand, 3);

            final receiptAction = find.byKey(
              const ValueKey('shop-sale-completion-view'),
            );
            late final String savedReceiptId;
            final originalViewInsets = tester.view.viewInsets;
            try {
              // TestFlutterView.viewInsets is physical pixels: at DPR 2, 840
              // pixels represent a 420 logical-pixel IME layout inset. This
              // simulates geometry only; it does not show or test an OS IME.
              tester.view.viewInsets = const FakeViewPadding(bottom: 840);
              await checkStage('simulated IME cash dialog', settle);
              expect(
                find.text(myanmar ? 'ငွေသားရပြီလား။' : 'Cash received?'),
                findsOneWidget,
              );
              expectOuterScaffoldInsets(840);
              final cashGiven = find.byKey(const ValueKey('shop-cash-given'));
              await checkStage(
                'enter exact cash under simulated IME',
                () async {
                  await tester.enterText(cashGiven, '2500');
                  await settle();
                },
              );
              final cashChange = find.byKey(const ValueKey('shop-cash-change'));
              expect(cashChange, findsOneWidget);
              expect(
                tester.widget<Text>(cashChange).data,
                myanmar ? '၀ ကျပ်' : '0 MMK',
              );
              expect(await database.countSales(), 0);
              expect((await database.readActiveProducts()).single.onHand, 3);
              expect(
                await database.countStockMovements(),
                stockMovementsBeforeSale,
              );
              expect(await database.countOutboxOperations(), outboxBeforeSale);
              await checkStage('reveal exact-cash confirmation', () async {
                await tester.ensureVisible(confirmControl);
                await settle();
              });
              expectControlAboveSimulatedKeyboard(confirmControl);
              expect(confirmControl.hitTestable(), findsOneWidget);
              expect(
                tester.getSize(confirmControl).shortestSide,
                greaterThanOrEqualTo(48),
              );

              await checkStage(
                'complete one cash sale under simulated IME inset',
                () async {
                  await tester.tap(confirmControl);
                  await settle();
                },
              );
              expect(await database.countSales(), 1);
              expect((await database.readActiveProducts()).single.onHand, 2);
              expect(
                await database.countStockMovements(),
                stockMovementsBeforeSale + 1,
              );
              expect(
                await database.countOutboxOperations(),
                outboxBeforeSale + 1,
              );
              final receipts = await database.readRecentSales();
              expect(receipts, hasLength(1));
              final receipt = receipts.single;
              savedReceiptId = receipt.id;
              expect(receipt.totalMmk, 2500);
              expect(receipt.cashTenderedMmk, 2500);
              expect(receipt.cashChangeMmk, 0);
              expect(receipt.lines, hasLength(1));
              expect(receipt.lines.single.productId, product.id);
              expect(receipt.lines.single.quantity, 1);
              expect(receipt.lines.single.productName, 'Tea');
              expect(receipt.lines.single.unitPriceMmk, 2500);
              expect(receipt.lines.single.lineTotalMmk, 2500);
              final saleEffects = await (database.select(
                database.shopStockMovements,
              )..where((movement) => movement.saleId.equals(receipt.id))).get();
              expect(saleEffects, hasLength(1));
              expect(saleEffects.single.quantityDelta, -1);
              expect(saleEffects.single.productId, product.id);
              await checkStage('simulated IME sale completion', settle);
              expectOuterScaffoldInsets(840);
              final completionScroll = find.byKey(
                const ValueKey('shop-sale-completion-scroll'),
              );
              expect(completionScroll, findsOneWidget);
              final completionScrollable = find.descendant(
                of: completionScroll,
                matching: find.byType(Scrollable),
              );
              expect(completionScrollable, findsOneWidget);
              final completionPosition = tester
                  .state<ScrollableState>(completionScrollable)
                  .position;
              expect(
                completionPosition.pixels,
                closeTo(completionPosition.minScrollExtent, 0.01),
              );
              final saleStatus = find.byKey(
                const ValueKey('shop-sale-completion-sale-status'),
              );
              expect(saleStatus, findsOneWidget);
              final completionViewport = tester.getRect(completionScroll);
              final receiptActionRect = tester.getRect(receiptAction);
              expect(
                receiptActionRect.top,
                greaterThanOrEqualTo(completionViewport.top - 0.01),
              );
              expect(
                receiptActionRect.bottom,
                lessThanOrEqualTo(completionViewport.bottom + 0.01),
              );
              expect(
                receiptActionRect.top,
                greaterThanOrEqualTo(tester.getRect(saleStatus).bottom - 0.01),
              );
              expectControlAboveSimulatedKeyboard(receiptAction);
              expect(find.byType(SnackBar), findsNothing);
              expect(receiptAction.hitTestable(), findsOneWidget);
              expect(
                tester.getSize(receiptAction).shortestSide,
                greaterThanOrEqualTo(48),
              );
              expect(
                find.byKey(const ValueKey('shop-split-catalog')),
                findsNothing,
              );
              expect(
                find.byKey(const ValueKey('shop-split-basket')),
                findsNothing,
              );
              expect(await database.countSales(), 1);
              expect((await database.readActiveProducts()).single.onHand, 2);
              expect(
                await database.countStockMovements(),
                stockMovementsBeforeSale + 1,
              );
              expect(
                await database.countOutboxOperations(),
                outboxBeforeSale + 1,
              );
              expect(
                (await database.readRecentSales()).single.id,
                savedReceiptId,
              );
              expect(
                find.textContaining(
                  myanmar ? 'ပရင်တာသို့ မပို့ရသေးပါ' : 'not sent to a printer',
                ),
                findsOneWidget,
              );
            } finally {
              tester.view.viewInsets = originalViewInsets;
            }
            await checkStage('restore simulated IME insets', settle);
            expectOuterScaffoldInsets(originalViewInsets.bottom);

            await checkStage('open saved receipt', () async {
              await tester.tap(receiptAction);
              await settle();
            });
            final savedReceiptTitle = find.bySemanticsIdentifier(
              'shop.saved-receipt',
            );
            expect(savedReceiptTitle, findsOneWidget);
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
                matching: find.text(myanmar ? 'Tea × ၁' : 'Tea × 1'),
              ),
              findsOneWidget,
            );
            final totalRow = find.ancestor(
              of: find.descendant(
                of: receiptDialog,
                matching: find.text(myanmar ? 'စုစုပေါင်း' : 'Total'),
              ),
              matching: find.byType(Row),
            );
            expect(totalRow, findsOneWidget);
            expect(
              find.descendant(of: totalRow, matching: find.text(money)),
              findsOneWidget,
            );
            expect(await database.countSales(), 1);
            expect((await database.readActiveProducts()).single.onHand, 2);
          } finally {
            try {
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pump(const Duration(milliseconds: 1));
            } finally {
              try {
                await database.close();
              } finally {
                semantics.dispose();
              }
            }
          }
        }
        debugDefaultTargetPlatformOverride = previousPlatform;
      },
    );
  }

  if (partition == WidgetTestPartition.checkoutSecond) {
    testWidgets('cashier can receive and count stock outside the sale screen', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(820, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      await database.addProduct(
        id: 'rice',
        name: 'Rice',
        priceMmk: 12000,
        openingStock: 2,
      );
      await tester.pumpWidget(
        ShopApp(
          testOnlyAllowMissingRuntimeScope: true,
          initialCounter: true,
          database: database,
          authClient: null,
          apiBaseUrl: 'https://app.supermega.dev',
          initialMyanmar: false,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stock'));
      await tester.pumpAndSettle();
      expect(find.text('2 in stock'), findsOneWidget);
      expect(find.text('Reference rice'), findsNothing);
      expect(find.text('Adjust stock'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('stock-update-rice')));
      await tester.pumpAndSettle();
      expect(find.text('Receive'), findsOneWidget);
      expect(find.text('Count'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect((await database.readActiveProducts()).single.onHand, 2);

      await tester.tap(find.byKey(const ValueKey('stock-update-rice')));
      await tester.pumpAndSettle();
      expect(find.text('Reference rice'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('stock-change-quantity')),
        '4',
      );
      await tester.tap(find.text('Save stock'));
      await tester.pumpAndSettle();
      expect(find.text('6 in stock'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('stock-update-rice')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Count'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('stock-change-quantity')),
        '3',
      );
      await tester.tap(find.text('Save stock'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save count'));
      await tester.pumpAndSettle();
      expect(find.text('3 in stock'), findsOneWidget);
      expect((await database.readActiveProducts()).single.onHand, 3);
      await database.close();
    });

    test('editing a catalog item preserves stock and prior receipts', () async {
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'apple',
          name: 'Red apple',
          category: 'Fruit',
          priceMmk: 2800,
          openingStock: 3,
          barcode: '111111',
        );
        await database.addProduct(
          id: 'banana',
          name: 'Banana',
          priceMmk: 2500,
          openingStock: 3,
          barcode: '222222',
        );
        final receipt = await database.recordCashSale(
          operationId: 'sold-before-edit',
          lines: const [ShopSaleLineInput(productId: 'apple', quantity: 1)],
        );
        final movementCount = await database.countStockMovements();
        final outboxCount = await database.countOutboxOperations();
        Future<void> edit({
          required String operationId,
          required String expectedName,
          required String expectedCategory,
          required int expectedPrice,
          required String? expectedBarcode,
          required String name,
          required String category,
          required int price,
          required String? barcode,
        }) => database.updateProductDetails(
          operationId: operationId,
          productId: 'apple',
          expectedName: expectedName,
          expectedCategory: expectedCategory,
          expectedPriceMmk: expectedPrice,
          expectedBarcode: expectedBarcode,
          name: name,
          category: category,
          priceMmk: price,
          barcode: barcode,
        );
        await edit(
          operationId: 'edit-apple',
          expectedName: 'Red apple',
          expectedCategory: 'Fruit',
          expectedPrice: 2800,
          expectedBarcode: '111111',
          name: 'Apple 1 pc',
          category: 'Fresh fruit',
          price: 3200,
          barcode: '333333',
        );
        final apple = (await database.readActiveProducts()).singleWhere(
          (product) => product.id == 'apple',
        );
        expect(apple.name, 'Apple 1 pc');
        expect(apple.category, 'Fresh fruit');
        expect(apple.priceMmk, 3200);
        expect(apple.barcode, '333333');
        expect(apple.onHand, 2);
        expect(await database.countStockMovements(), movementCount);
        expect(await database.countOutboxOperations(), outboxCount + 1);
        expect(receipt.lines.single.productName, 'Red apple');
        expect(receipt.lines.single.unitPriceMmk, 2800);
        await edit(
          operationId: 'edit-apple',
          expectedName: 'Red apple',
          expectedCategory: 'Fruit',
          expectedPrice: 2800,
          expectedBarcode: '111111',
          name: 'Apple 1 pc',
          category: 'Fresh fruit',
          price: 3200,
          barcode: '333333',
        );
        expect(await database.countOutboxOperations(), outboxCount + 1);
        await expectLater(
          edit(
            operationId: 'duplicate-barcode',
            expectedName: 'Apple 1 pc',
            expectedCategory: 'Fresh fruit',
            expectedPrice: 3200,
            expectedBarcode: '333333',
            name: 'Apple 1 pc',
            category: 'Fresh fruit',
            price: 3500,
            barcode: '222222',
          ),
          throwsStateError,
        );
        await expectLater(
          edit(
            operationId: 'stale-edit',
            expectedName: 'Red apple',
            expectedCategory: 'Fruit',
            expectedPrice: 2800,
            expectedBarcode: '111111',
            name: 'Stale apple',
            category: 'Stale fruit',
            price: 2900,
            barcode: '444444',
          ),
          throwsStateError,
        );
        expect(
          (await database.readActiveProducts())
              .singleWhere((product) => product.id == 'apple')
              .priceMmk,
          3200,
        );
        expect(await database.countOutboxOperations(), outboxCount + 1);
      } finally {
        await database.close();
      }
    });

    test(
      'catalog category updates version events and replay legacy v1 safely',
      () async {
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            category: 'Drinks',
            priceMmk: 2500,
            openingStock: 2,
          );
          await database.customUpdate(
            'UPDATE shop_products SET name = ?, price_mmk = ? WHERE id = ?',
            variables: const [
              Variable<String>('Tea large'),
              Variable<int>(3000),
              Variable<String>('tea'),
            ],
          );
          await database.customInsert(
            'INSERT INTO shop_sync_outbox '
            '(operation_id, event_type, payload_json, created_at_millis) '
            'VALUES (?, ?, ?, ?)',
            variables: [
              const Variable<String>('legacy-v1-edit'),
              const Variable<String>('catalog.product.updated.v1'),
              Variable<String>(
                jsonEncode({
                  'productId': 'tea',
                  'name': 'Tea large',
                  'priceMmk': 3000,
                  'barcode': null,
                  'previousName': 'Tea',
                  'previousPriceMmk': 2500,
                  'previousBarcode': null,
                }),
              ),
              const Variable<int>(1),
            ],
          );
          await database.updateProductDetails(
            operationId: 'legacy-v1-edit',
            productId: 'tea',
            expectedName: 'Tea',
            expectedCategory: 'Drinks',
            expectedPriceMmk: 2500,
            expectedBarcode: null,
            name: 'Tea large',
            category: 'Drinks',
            priceMmk: 3000,
            barcode: null,
          );
          await expectLater(
            database.updateProductDetails(
              operationId: 'legacy-v1-edit',
              productId: 'tea',
              expectedName: 'Wrong prior name',
              expectedCategory: 'Drinks',
              expectedPriceMmk: 2500,
              expectedBarcode: null,
              name: 'Tea large',
              category: 'Drinks',
              priceMmk: 3000,
              barcode: null,
            ),
            throwsStateError,
          );
          await expectLater(
            database.updateProductDetails(
              operationId: 'legacy-v1-edit',
              productId: 'tea',
              expectedName: 'Tea',
              expectedCategory: 'Drinks',
              expectedPriceMmk: 2500,
              expectedBarcode: null,
              name: 'Tea large',
              category: 'Hot drinks',
              priceMmk: 3000,
              barcode: null,
            ),
            throwsStateError,
          );
          await database.updateProductDetails(
            operationId: 'category-v2-edit',
            productId: 'tea',
            expectedName: 'Tea large',
            expectedCategory: 'Drinks',
            expectedPriceMmk: 3000,
            expectedBarcode: null,
            name: 'Tea large',
            category: 'Hot drinks',
            priceMmk: 3000,
            barcode: null,
          );
          final event = await database
              .customSelect(
                'SELECT event_type, payload_json FROM shop_sync_outbox '
                'WHERE operation_id = ?',
                variables: [const Variable<String>('category-v2-edit')],
              )
              .getSingle();
          expect(
            event.read<String>('event_type'),
            'catalog.product.updated.v2',
          );
          expect(
            jsonDecode(event.read<String>('payload_json')),
            containsPair('category', 'Hot drinks'),
          );
          await database.updateProductDetails(
            operationId: 'category-v2-edit',
            productId: 'tea',
            expectedName: 'Tea large',
            expectedCategory: 'Drinks',
            expectedPriceMmk: 3000,
            expectedBarcode: null,
            name: 'Tea large',
            category: 'Hot drinks',
            priceMmk: 3000,
            barcode: null,
          );
          await expectLater(
            database.updateProductDetails(
              operationId: 'category-v2-edit',
              productId: 'tea',
              expectedName: 'Tea large',
              expectedCategory: 'Wrong prior category',
              expectedPriceMmk: 3000,
              expectedBarcode: null,
              name: 'Tea large',
              category: 'Hot drinks',
              priceMmk: 3000,
              barcode: null,
            ),
            throwsStateError,
          );
        } finally {
          await database.close();
        }
      },
    );

    test(
      'cash commit rejects an unreviewed rename at the same price',
      () async {
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 2,
          );
          await database.updateProductDetails(
            operationId: 'rename-for-cash',
            productId: 'tea',
            expectedName: 'Tea',
            expectedCategory: '',
            expectedPriceMmk: 2500,
            expectedBarcode: null,
            name: 'Tea large',
            category: '',
            priceMmk: 2500,
            barcode: null,
          );
          final stockMovements = await database.countStockMovements();
          await expectLater(
            database.recordSale(
              operationId: 'cash-before-rename-review',
              paymentMethod: 'cash',
              lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
              expectedTotalMmk: 2500,
              expectedUnitPricesMmk: const {'tea': 2500},
              expectedProductNames: const {'tea': 'Tea'},
            ),
            throwsStateError,
          );
          expect(await database.countSales(), 0);
          expect(await database.countStockMovements(), stockMovements);
          expect((await database.readActiveProducts()).single.onHand, 2);
        } finally {
          await database.close();
        }
      },
    );

    test(
      'pending wallet intent keeps its product snapshot after catalog edit',
      () async {
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'tea',
            name: 'Tea',
            priceMmk: 2500,
            openingStock: 2,
          );
          await database.createWalletCheckoutIntent(
            operationId: 'wallet-before-edit',
            merchant: MerchantWalletSetup(
              provider: 'KBZPay',
              merchantPhone: '09123456789',
              officialQrPayload: _testStaticMmqr(),
              issuerConfirmed: true,
            ),
            lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
          );
          await database.updateProductDetails(
            operationId: 'edit-after-wallet',
            productId: 'tea',
            expectedName: 'Tea',
            expectedCategory: '',
            expectedPriceMmk: 2500,
            expectedBarcode: null,
            name: 'Tea large',
            category: '',
            priceMmk: 3000,
            barcode: null,
          );
          final intent = (await database.readPendingWalletCheckout())!;
          expect(intent.totalMmk, 2500);
          expect(intent.lines.single.productName, 'Tea');
          expect(intent.lines.single.unitPriceMmk, 2500);
          final receipt = await database.recordSale(
            operationId: intent.operationId,
            paymentMethod: 'kbzpay',
            walletCheckoutOperationId: intent.operationId,
            lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
          );
          expect(receipt.totalMmk, 2500);
          expect(receipt.lines.single.productName, 'Tea');
          expect(receipt.lines.single.unitPriceMmk, 2500);
          expect((await database.readActiveProducts()).single.onHand, 1);
        } finally {
          await database.close();
        }
      },
    );

    for (final myanmar in [false, true]) {
      testWidgets('Stock edits a product in ${myanmar ? 'MY' : 'EN'}', (
        tester,
      ) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          await database.addProduct(
            id: 'apple',
            name: 'Red apple',
            category: 'Fruit',
            priceMmk: 2800,
            openingStock: 7,
            barcode: '111111',
          );
          await database.saveProductThumbnail(
            'apple',
            File('test/assets/grocery_photos/apple.png').readAsBytesSync(),
          );
          await tester.pumpWidget(
            MaterialApp(
              home: StockScreen(database: database, myanmar: myanmar),
            ),
          );
          await _settleStock(tester);
          expect(
            find.byKey(const ValueKey('stock-photo-apple')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('stock-more-apple')),
            findsOneWidget,
          );
          await tester.tap(find.byKey(const ValueKey('stock-more-apple')));
          await _settleStock(tester);
          await tester.tap(find.byKey(const ValueKey('stock-edit-apple')));
          await _settleStock(tester);
          expect(find.byKey(const ValueKey('stock-edit-name')), findsOneWidget);
          await tester.tap(find.text(myanmar ? 'မလုပ်တော့ပါ' : 'Cancel'));
          await _settleStock(tester);
          expect((await database.readActiveProducts()).single.priceMmk, 2800);
          await tester.tap(find.byKey(const ValueKey('stock-more-apple')));
          await _settleStock(tester);
          await tester.tap(find.byKey(const ValueKey('stock-edit-apple')));
          await _settleStock(tester);
          await tester.enterText(
            find.byKey(const ValueKey('stock-edit-name')),
            'Apple 1 pc',
          );
          await tester.enterText(
            find.byKey(const ValueKey('stock-edit-category')),
            myanmar ? 'သစ်သီး' : 'Fresh fruit',
          );
          await tester.enterText(
            find.byKey(const ValueKey('stock-edit-price')),
            '3.200',
          );
          await tester.enterText(
            find.byKey(const ValueKey('stock-edit-barcode')),
            '333333',
          );
          await tester.tap(find.byKey(const ValueKey('stock-edit-save')));
          await _settleStock(tester);
          expect(
            find.text(
              myanmar
                  ? 'ကျပ်ဈေးနှုန်းကို ဂဏန်းအပြည့်ထည့်ပါ။'
                  : 'Enter a whole MMK amount.',
            ),
            findsOneWidget,
          );
          expect((await database.readActiveProducts()).single.priceMmk, 2800);
          expect(
            tester
                .widget<EditableText>(
                  find.descendant(
                    of: find.byKey(const ValueKey('stock-edit-price')),
                    matching: find.byType(EditableText),
                  ),
                )
                .controller
                .text,
            '3.200',
          );
          await tester.enterText(
            find.byKey(const ValueKey('stock-edit-price')),
            myanmar ? '၃၂၀၀' : '3200',
          );
          await tester.tap(find.byKey(const ValueKey('stock-edit-save')));
          await _settleStock(tester);
          final apple = (await database.readActiveProducts()).single;
          expect(apple.name, 'Apple 1 pc');
          expect(apple.category, myanmar ? 'သစ်သီး' : 'Fresh fruit');
          expect(apple.priceMmk, 3200);
          expect(apple.barcode, '333333');
          expect(apple.onHand, 7);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      });
    }

    testWidgets(
      'cash shift rejects pasted separators without changing shift state',
      (tester) async {
        _usePhoneViewport(tester);
        tester.view.physicalSize = const Size(390, 1000);
        final database = ShopDatabase(NativeDatabase.memory());
        await tester.pumpWidget(
          MaterialApp(
            home: ShopCashShiftScreen(
              database: database,
              myanmar: false,
              testOnlyAllowMissingRuntimeScope: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'May');
        final opening = find.byKey(const ValueKey('shop-shift-opening-cash'));
        await tester.enterText(opening, '10.000');
        await tester.tap(find.text('Start shift'));
        await tester.pumpAndSettle();
        expect(await database.readOpenCashShift(), isNull);
        expect(find.textContaining('valid opening cash'), findsOneWidget);
        expect(
          tester
              .widget<EditableText>(
                find.descendant(
                  of: opening,
                  matching: find.byType(EditableText),
                ),
              )
              .controller
              .text,
          '10.000',
        );

        await tester.enterText(opening, '$shopMaximumMmk');
        await tester.tap(find.text('Start shift'));
        await tester.pumpAndSettle();
        expect(
          (await database.readOpenCashShift())?.openingFloatMmk,
          shopMaximumMmk,
        );

        final counted = find.byKey(const ValueKey('shop-shift-counted-cash'));
        final closeShift = find.text('Close shift');
        await tester.enterText(counted, '200.000');
        await tester.tap(closeShift);
        await tester.pumpAndSettle();
        expect((await database.readOpenCashShift())?.state, 'open');
        expect(find.textContaining('cash you counted'), findsOneWidget);
        expect(
          tester
              .widget<EditableText>(
                find.descendant(
                  of: counted,
                  matching: find.byType(EditableText),
                ),
              )
              .controller
              .text,
          '200.000',
        );

        await tester.enterText(counted, '$shopMaximumMmk');
        await tester.tap(closeShift);
        await tester.pumpAndSettle();
        expect(await database.readOpenCashShift(), isNull);
        expect((await database.readLatestCashShift())?.state, 'closed');
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      },
    );

    testWidgets('Stock refreshes a photo when returning from Sell', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase(NativeDatabase.memory());
      final firstPhoto = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJ'
        'AAAADUlEQVR4nGPQyNjxHwAETAJIB09U9wAAAABJRU5ErkJggg==',
      );
      final nextPhoto = File('test/assets/grocery_photos/apple.png')
          .readAsBytesSync();
      try {
        await database.addProduct(
          id: 'apple',
          name: 'Apple',
          priceMmk: 2800,
          openingStock: 7,
        );
        await database.saveProductThumbnail('apple', firstPhoto);
        Widget screen({required bool active}) => MaterialApp(
          home: StockScreen(database: database, myanmar: false, active: active),
        );
        await tester.pumpWidget(screen(active: true));
        await _settleStock(tester);
        Image photo() => tester.widget<Image>(
          find.byKey(const ValueKey('stock-photo-apple')),
        );
        expect((photo().image as MemoryImage).bytes, orderedEquals(firstPhoto));

        await tester.pumpWidget(screen(active: false));
        await database.saveProductThumbnail('apple', nextPhoto);
        await tester.pumpWidget(screen(active: true));
        await _settleStock(tester);
        expect((photo().image as MemoryImage).bytes, orderedEquals(nextPhoto));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('mounted Stock follows sale and authorized restock once', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final database = ShopDatabase.withCorrectionReceiptVerifier(
        executor: NativeDatabase.memory(),
        correctionReceiptVerifier: _widgetCorrectionReceiptVerifier,
        testOnlyAllowUnconsumedAuthorization: true,
      );
      try {
        await _attachWidgetWorkspace(database);
        await database.addProduct(
          id: 'stock-stream-tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 10,
        );
        await database.openManagedTestCashShift(
          operationId: 'stock-stream-shift',
          operatorLabel: 'May',
          openingFloatMmk: 5000,
        );
        await tester.pumpWidget(
          MaterialApp(home: StockScreen(database: database, myanmar: false)),
        );
        await _settleStock(tester);
        expect(find.text('10 in stock'), findsOneWidget);

        const lines = [
          ShopSaleLineInput(productId: 'stock-stream-tea', quantity: 1),
        ];
        final sale = await database.recordManagedTestCashSale(
          operationId: 'stock-stream-sale',
          lines: lines,
        );
        expect((await database.readActiveProducts()).single.onHand, 9);
        await _settleStock(tester);
        expect(find.text('9 in stock'), findsOneWidget);
        expect(find.text('10 in stock'), findsNothing);
        final saleMovements = await database.countStockMovements();
        final saleOutbox = await database.countOutboxOperations();
        final saleRetry = await database.recordManagedTestCashSale(
          operationId: 'stock-stream-sale',
          lines: lines,
        );
        expect(saleRetry.id, sale.id);
        expect((await database.readActiveProducts()).single.onHand, 9);
        expect(await database.countSales(), 1);
        expect(await database.countStockMovements(), saleMovements);
        expect(await database.countOutboxOperations(), saleOutbox);
        await _settleStock(tester);
        expect(find.text('9 in stock'), findsOneWidget);

        final command = await database.previewFullSaleReversal(
          operationId: 'stock-stream-reversal',
          saleId: sale.id,
          restockItems: true,
          reason: 'Customer returned the full sale',
          confirmCashReturned: true,
        );
        final authorization = await _widgetCorrectionAuthorization(
          command.commandDigest,
          capability: 'shop.sale.reverse',
          receiptId: 'stock-stream-reversal-receipt',
        );
        final reversal = await database.recordAuthorizedFullSaleReversal(
          command: command,
          authorization: authorization,
        );
        expect((await database.readActiveProducts()).single.onHand, 10);
        expect(await database.countStockMovements(), saleMovements + 1);
        expect(await database.countOutboxOperations(), saleOutbox + 1);
        await _settleStock(tester);
        expect(find.text('10 in stock'), findsOneWidget);
        expect(find.text('9 in stock'), findsNothing);

        final reversalRetry = await database.recordAuthorizedFullSaleReversal(
          command: command,
          authorization: authorization,
        );
        expect(reversalRetry.id, reversal.id);
        expect((await database.readActiveProducts()).single.onHand, 10);
        expect(await database.countSales(), 1);
        expect(await database.countStockMovements(), saleMovements + 1);
        expect(await database.countOutboxOperations(), saleOutbox + 1);
        await _settleStock(tester);
        expect(find.text('10 in stock'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('Stock switches mounted catalogs with its database', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final first = ShopDatabase(NativeDatabase.memory());
      final second = ShopDatabase(NativeDatabase.memory());
      try {
        await first.addProduct(
          id: 'apple',
          name: 'Apple',
          priceMmk: 2800,
          openingStock: 7,
        );
        await second.addProduct(
          id: 'orange',
          name: 'Orange',
          priceMmk: 3200,
          openingStock: 4,
        );
        Widget screen(ShopDatabase database) =>
            MaterialApp(home: StockScreen(database: database, myanmar: false));
        await tester.pumpWidget(screen(first));
        await _settleStock(tester);
        expect(find.text('Apple'), findsOneWidget);
        await tester.pumpWidget(screen(second));
        await _settleStock(tester);
        expect(find.text('Orange'), findsOneWidget);
        expect(find.text('Apple'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await first.close();
        await second.close();
      }
    });

    testWidgets('tablet Stock shows a photographed item and its price in MY', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(820, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      try {
        await database.addProduct(
          id: 'apple',
          name: 'ပန်းသီး',
          priceMmk: 2800,
          openingStock: 7,
        );
        await database.saveProductThumbnail(
          'apple',
          File('test/assets/grocery_photos/apple.png').readAsBytesSync(),
        );
        await tester.pumpWidget(
          MaterialApp(home: StockScreen(database: database, myanmar: true)),
        );
        await _settleStock(tester);
        expect(find.byKey(const ValueKey('stock-photo-apple')), findsOneWidget);
        expect(find.textContaining('၂,၈၀၀'), findsWidgets);
        expect(find.byKey(const ValueKey('stock-more-apple')), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      }
    });

    testWidgets('phone stock action opens and cancels', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final database = ShopDatabase(NativeDatabase.memory());
      await database.addProduct(
        id: 'rice-phone',
        name: 'အလွန်ရှည်သော ကုန်ပစ္စည်းအမည် ဆန်အိတ်',
        sku: 'RICE-L',
        priceMmk: 12000,
        openingStock: 2,
      );
      await database.addProduct(
        id: 'rice-phone-small',
        name: 'အလွန်ရှည်သော ကုန်ပစ္စည်းအမည် ဆန်အိတ်',
        sku: 'RICE-S',
        priceMmk: 6000,
        openingStock: 4,
      );
      await database.saveProductThumbnail(
        'rice-phone',
        File('test/assets/grocery_photos/apple.png').readAsBytesSync(),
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
      await _settleStock(tester);
      await tester.tap(find.byTooltip('နောက်ထပ်'));
      await _settleStock(tester);
      await tester.tap(find.text('လက်ကျန်'));
      await _settleStock(tester);
      final search = find.byKey(const ValueKey('stock-search'));
      expect(search, findsOneWidget);
      expect(
        tester.widget<TextField>(search).decoration!.labelText,
        'လက်ကျန်ရှာရန်',
      );
      await tester.enterText(search, 'RICE-S');
      await _settleStock(tester);
      expect(find.byKey(const ValueKey('stock-row-rice-phone')), findsNothing);
      expect(
        find.byKey(const ValueKey('stock-row-rice-phone-small')),
        findsOneWidget,
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _settleStock(tester);
      expect(tester.widget<TextField>(search).controller!.text, 'RICE-S');
      await tester.enterText(search, '');
      await _settleStock(tester);
      expect(
        find.byKey(const ValueKey('stock-more-rice-phone')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('stock-more-rice-phone')));
      await _settleStock(tester);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('stock-edit-rice-phone')),
          matching: find.text('ကုန်ပစ္စည်း ပြင်ရန်'),
        ),
        findsOneWidget,
      );
      await tester.tapAt(const Offset(4, 400));
      await _settleStock(tester);
      expect(
        find.byKey(const ValueKey('stock-row-rice-phone')),
        findsOneWidget,
      );
      final firstRow = find.byKey(const ValueKey('stock-row-rice-phone'));
      final secondRow = find.byKey(
        const ValueKey('stock-row-rice-phone-small'),
      );
      debugPrint(
        'Stock 320 MY x1.3: first=${tester.getTopLeft(firstRow)} '
        'size=${tester.getSize(firstRow)}, '
        'second=${tester.getTopLeft(secondRow)} '
        'size=${tester.getSize(secondRow)}',
      );
      final adjust = find.byKey(const ValueKey('stock-update-rice-phone'));
      expect(adjust, findsOneWidget);
      final stockCount = find.text('၂ ခု လက်ကျန်');
      expect(stockCount, findsOneWidget);
      expect(
        (tester.getCenter(adjust).dy - tester.getCenter(stockCount).dy).abs(),
        lessThan(48),
      );
      expect(
        find.descendant(of: adjust, matching: find.text('ပြင်ရန်')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: adjust,
          matching: find.bySemanticsLabel('လက်ကျန်ပြင်ရန်'),
        ),
        findsOneWidget,
      );
      expect(tester.getSize(adjust).height, greaterThanOrEqualTo(48));
      expect(
        find.byKey(const ValueKey('stock-photo-rice-phone')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(RegExp('၂.*RICE-L')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('၄.*RICE-S')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(adjust);
      await _settleStock(tester);
      expect(find.text('လက်ခံရန်'), findsOneWidget);
      await tester.tap(find.text('မလုပ်တော့ပါ'));
      await _settleStock(tester);
      expect(
        (await database.readActiveProducts())
            .singleWhere((item) => item.id == 'rice-phone')
            .onHand,
        2,
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
      await database.close();
    });

    testWidgets(
      'stock identifies same-name variants and accepts Myanmar digits',
      (tester) async {
        final database = ShopDatabase(NativeDatabase.memory());
        await database.addProduct(
          id: 'rice-small',
          name: 'Rice',
          sku: 'RICE-1',
          barcode: '111111',
          priceMmk: 12000,
          openingStock: 2,
        );
        await database.addProduct(
          id: 'rice-large',
          name: 'Rice',
          sku: 'RICE-2',
          barcode: '222222',
          priceMmk: 18000,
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
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('နောက်ထပ်'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('လက်ကျန်'));
        await tester.pumpAndSettle();
        expect(find.text('လက်ကျန်ပြင်ရန်'), findsNWidgets(2));
        expect(
          find.text('ကုန်ပစ္စည်းကုဒ် RICE-1 · ဘားကုဒ် 111111'),
          findsOneWidget,
        );
        expect(
          find.text('ကုန်ပစ္စည်းကုဒ် RICE-2 · ဘားကုဒ် 222222'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('stock-update-rice-large')));
        await tester.pumpAndSettle();
        expect(
          find.text('ကုန်ပစ္စည်းကုဒ် RICE-2 · ဘားကုဒ် 222222'),
          findsNWidgets(2),
        );
        expect(find.text('လက်ရှိ ၂ ခု လက်ကျန်'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('stock-change-quantity')),
          '၄',
        );
        await tester.tap(find.text('လက်ကျန်သိမ်းရန်'));
        await tester.pumpAndSettle();
        final products = await database.readActiveProducts();
        expect(
          products.singleWhere((item) => item.id == 'rice-small').onHand,
          2,
        );
        expect(
          products.singleWhere((item) => item.id == 'rice-large').onHand,
          6,
        );
        await database.close();
      },
    );

    testWidgets('settings keeps language and merchant wallet setup reachable', (
      tester,
    ) async {
      final database = ShopDatabase(NativeDatabase.memory());
      await tester.pumpWidget(
        ShopApp(
          testOnlyAllowMissingRuntimeScope: true,
          initialCounter: true,
          database: database,
          authClient: null,
          apiBaseUrl: 'https://app.supermega.dev',
          initialMyanmar: false,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpAndSettle();
      expect(find.text('English'), findsOneWidget);
      expect(find.text('မြန်မာ'), findsOneWidget);
      expect(find.text('Mobile money'), findsOneWidget);
      await tester.tap(find.text('မြန်မာ'));
      await tester.pumpAndSettle();
      expect(find.text('ဘာသာစကား'), findsOneWidget);
      await tester.ensureVisible(find.text('မိုဘိုင်းငွေပေးချေမှု'));
      await tester.tap(find.text('မိုဘိုင်းငွေပေးချေမှု'));
      await tester.pumpAndSettle();
      expect(find.text('KBZPay'), findsOneWidget);
      await database.close();
    });

    for (final (width, myanmar) in [
      (320.0, false),
      (390.0, false),
      (320.0, true),
      (390.0, true),
    ]) {
      testWidgets('settings stays readable and tappable at ${width.toInt()}px '
          '${myanmar ? 'MY' : 'EN'}', (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        if (width == 320) {
          tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        }
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final database = ShopDatabase(NativeDatabase.memory());
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://example.invalid',
            initialMyanmar: myanmar,
            runtimeCapabilities: ShopRuntimeCapabilities.production,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: find.byType(AppBar),
                matching: find.byIcon(Icons.settings_outlined),
              )
              .first,
        );
        await tester.pumpAndSettle();
        final titles = myanmar
            ? [
                'ပြေစာပရင်တာ',
                'မိုဘိုင်းငွေပေးချေမှု',
                'ငွေသားတာဝန်ချိန်',
                'အရန်ကူးဖိုင် ထုတ်ရန်',
              ]
            : [
                'Receipt printer',
                'Mobile money',
                'Cash shift',
                'Export backup file',
              ];
        for (final title in titles) {
          final tile = find.ancestor(
            of: find.text(title),
            matching: find.byType(ListTile),
          );
          expect(tile, findsOneWidget);
          final bounds = tester.getRect(tile);
          expect(bounds.height, greaterThanOrEqualTo(48));
          expect(bounds.left, greaterThanOrEqualTo(0));
          expect(bounds.right, lessThanOrEqualTo(width));
        }
        expect(
          tester.getSize(find.byType(SegmentedButton<bool>)).height,
          greaterThanOrEqualTo(48),
        );
        final deviceOnlyNotice = find.text(
          myanmar
              ? 'ဤစက်တွင်သာ သိမ်းသည်။ အွန်လိုင်းအရန်ကူး မရှိပါ။'
              : 'On this device only. No online backup.',
        );
        await tester.scrollUntilVisible(
          deviceOnlyNotice,
          120,
          scrollable: find.descendant(
            of: find.byType(ShopSettingsScreen),
            matching: find.byType(Scrollable),
          ),
          maxScrolls: 12,
        );
        expect(deviceOnlyNotice, findsOneWidget);
        expect(tester.takeException(), isNull);
        await database.close();
      });
    }

    testWidgets(
      'wallet setup shows saved status and opens one editor at a time',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final database = ShopDatabase(NativeDatabase.memory());
        await database.saveWalletSetup(
          MerchantWalletSetup(
            provider: 'KBZPay',
            merchantPhone: '09123456789',
            officialQrPayload: _testStaticMmqr(),
            issuerConfirmed: true,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: WalletSetupScreen(database: database, myanmar: false),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Ready to show QR'), findsOneWidget);
        expect(find.text('No merchant QR saved'), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        expect(find.byType(QrImageView), findsNothing);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Semantics &&
                widget.properties.label == 'KBZPay, Ready to show QR' &&
                widget.properties.button == true &&
                widget.properties.onTap != null,
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('wallet-provider-KBZPay')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('wallet-payload-KBZPay')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('wallet-payload-WavePay')),
          findsNothing,
        );
        expect(_merchantQrSemantics('KBZPay'), findsOneWidget);
        expect(find.textContaining('checksum'), findsNothing);
        final safetyDisclosure = find.text('Why check this QR?');
        await tester.ensureVisible(safetyDisclosure);
        await tester.pumpAndSettle();
        await tester.tap(safetyDisclosure);
        await tester.pumpAndSettle();
        expect(find.textContaining('checksum'), findsOneWidget);

        final waveRow = find.byKey(const ValueKey('wallet-provider-WavePay'));
        await tester.ensureVisible(waveRow);
        await tester.pumpAndSettle();
        await tester.tap(waveRow);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('wallet-payload-KBZPay')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('wallet-payload-WavePay')),
          findsOneWidget,
        );
        expect(find.byType(QrImageView), findsNothing);
        expect(_merchantQrSemantics('KBZPay'), findsNothing);
        await database.close();
      },
    );

    for (final (width, myanmar) in [
      (320.0, false),
      (320.0, true),
      (820.0, false),
      (820.0, true),
    ]) {
      testWidgets(
        'wallet setup fits ${width.toInt()}px ${myanmar ? 'my' : 'en'}',
        (tester) async {
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1;
          if (width == 320) {
            tester.platformDispatcher.textScaleFactorTestValue = 1.5;
          }
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final database = ShopDatabase(NativeDatabase.memory());
          await tester.pumpWidget(
            MaterialApp(
              home: WalletSetupScreen(database: database, myanmar: myanmar),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(TextField), findsNothing);

          await tester.tap(
            find.byKey(const ValueKey('wallet-provider-KBZPay')),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(
            find.byKey(const ValueKey('wallet-payload-KBZPay')),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(
            find.text(
              myanmar ? 'ငွေပေးချေမှုကို သိမ်းရန်' : 'Save payment setup',
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await database.close();
        },
      );
    }

    testWidgets('editing a merchant QR clears its prior issuer confirmation', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final database = ShopDatabase(NativeDatabase.memory());
      final revisedPayload = _testStaticMmqr(merchantName: 'REVISED STORE');
      await database.saveWalletSetup(
        MerchantWalletSetup(
          provider: 'KBZPay',
          merchantPhone: '09123456789',
          officialQrPayload: _testStaticMmqr(),
          issuerConfirmed: true,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: WalletSetupScreen(database: database, myanmar: false),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ready to show QR'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
      await tester.tap(find.byKey(const ValueKey('wallet-provider-KBZPay')));
      await tester.pumpAndSettle();
      final qrWidget = find.byType(QrImageView).first;
      await tester.ensureVisible(qrWidget);
      await tester.pumpAndSettle();
      expect(_merchantQrSemantics('KBZPay'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('wallet-payload-KBZPay')),
        revisedPayload,
      );
      await tester.pumpAndSettle();

      expect(_merchantQrSemantics('KBZPay'), findsNothing);
      expect(find.text('Unsaved changes'), findsOneWidget);
      final payloadConfirmation = tester.widget<CheckboxListTile>(
        find.byType(CheckboxListTile).first,
      );
      expect(payloadConfirmation.value, isFalse);
      final providerRow = find.byKey(const ValueKey('wallet-provider-KBZPay'));
      await tester.ensureVisible(providerRow);
      await tester.pumpAndSettle();
      await tester.tap(providerRow);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('wallet-payload-KBZPay')), findsNothing);
      expect(find.text('Unsaved changes'), findsOneWidget);
      final storedBeforeSave = (await database.readWalletSetups()).single;
      expect(storedBeforeSave.officialQrPayload, _testStaticMmqr());
      expect(storedBeforeSave.issuerConfirmed, isTrue);
      await tester.tap(providerRow);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('wallet-payload-KBZPay')),
            )
            .controller!
            .text,
        revisedPayload,
      );
      expect(_merchantQrSemantics('KBZPay'), findsNothing);
      await tester.ensureVisible(find.text('Save payment setup'));
      await tester.tap(find.text('Save payment setup').first);
      await tester.pumpAndSettle();
      final saved = (await database.readWalletSetups()).single;
      expect(saved.officialQrPayload, revisedPayload);
      expect(saved.issuerConfirmed, isFalse);
      expect(find.text('Saved · confirm merchant QR'), findsOneWidget);

      await tester.ensureVisible(find.byType(CheckboxListTile).first);
      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(QrImageView).first);
      await tester.pumpAndSettle();
      expect(_merchantQrSemantics('KBZPay'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('wallet-phone-KBZPay')),
        '09987654321',
      );
      await tester.pumpAndSettle();
      expect(_merchantQrSemantics('KBZPay'), findsNothing);
      final phoneConfirmation = tester.widget<CheckboxListTile>(
        find.byType(CheckboxListTile).first,
      );
      expect(phoneConfirmation.value, isFalse);
      await tester.ensureVisible(find.text('Save payment setup'));
      await tester.tap(find.text('Save payment setup').first);
      await tester.pumpAndSettle();
      final savedAfterPhoneEdit = (await database.readWalletSetups()).single;
      expect(savedAfterPhoneEdit.merchantPhone, '09987654321');
      expect(savedAfterPhoneEdit.issuerConfirmed, isFalse);
      await database.close();
    });

    testWidgets(
      'merchant QR is described in Burmese when Myanmar is selected',
      (tester) async {
        final database = ShopDatabase(NativeDatabase.memory());
        await database.saveWalletSetup(
          MerchantWalletSetup(
            provider: 'KBZPay',
            merchantPhone: '09123456789',
            officialQrPayload: _testStaticMmqr(),
            issuerConfirmed: true,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: WalletSetupScreen(database: database, myanmar: true),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('ဆိုင်ငွေလက်ခံ QR ထည့်ရန်'), findsOneWidget);
        expect(find.textContaining('payment QR'), findsNothing);
        expect(find.text('QR ပြသရန် အသင့်ဖြစ်ပြီ'), findsOneWidget);
        expect(find.byType(QrImageView), findsNothing);

        await tester.tap(find.byKey(const ValueKey('wallet-provider-KBZPay')));
        await tester.pumpAndSettle();
        expect(find.textContaining('ငွေကိုင်က အတည်ပြုရမည်'), findsOneWidget);
        expect(find.text('ဤ QR ကို ဘာကြောင့် စစ်ဆေးရသနည်း။'), findsOneWidget);
        await tester.ensureVisible(find.byType(QrImageView).first);
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Semantics &&
                widget.properties.label == 'KBZPay ဆိုင်ငွေလက်ခံ QR' &&
                widget.properties.image == true,
          ),
          findsOneWidget,
        );
        expect(_merchantQrSemantics('KBZPay'), findsNothing);
        await database.close();
      },
    );

    testWidgets(
      'wallet QR checkout writes only after the cashier verifies payment',
      (tester) async {
        _usePhoneViewport(tester);
        final database = ShopDatabase(NativeDatabase.memory());
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          barcode: '0012345678905',
          priceMmk: 2500,
          openingStock: 2,
        );
        await database.saveWalletSetup(
          MerchantWalletSetup(
            provider: 'KBZPay',
            merchantPhone: '09123456789',
            officialQrPayload: _testStaticMmqr(),
            issuerConfirmed: true,
          ),
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Add to sale'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Review sale'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mobile money'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byType(QrImageView).first);
        await tester.pumpAndSettle();
        expect(find.text('2,500 MMK'), findsWidgets);
        expect(_merchantQrSemantics('KBZPay'), findsOneWidget);
        final pending = await database.readPendingWalletCheckout();
        expect(pending, isNotNull);
        expect(pending!.totalMmk, 2500);
        expect(pending.merchantPhone, '09123456789');
        expect(pending.merchantQrPayload, _testStaticMmqr());
        expect(await database.countSales(), 0);
        final confirmButton = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Confirm received'),
        );
        expect(confirmButton.onPressed, isNull);

        // Closing the QR does not discard the payment intent. This widget rebuild
        // checks UI recovery only; a separate file-backed test covers disk reopen.
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Resume payment'), findsWidgets);
        expect(find.text('Cash sale'), findsNothing);
        expect(find.text('Mobile money'), findsNothing);
        expect(await database.readPendingWalletCheckout(), isNotNull);
        expect(await database.countSales(), 0);
        expect((await database.readActiveProducts()).single.onHand, 2);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Resume payment'), findsOneWidget);
        final addToSaleRow = find.byKey(const ValueKey('shop-catalog-row:tea'));
        expect(
          find.byTooltip('Finish the pending payment first'),
          findsOneWidget,
        );
        expect(tester.widget<InkWell>(addToSaleRow).onTap, isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Resume payment'));
        await tester.pumpAndSettle();
        expect(_merchantQrSemantics('KBZPay'), findsOneWidget);

        await tester.ensureVisible(
          find.text('I verified this payment in the wallet app.'),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.text('I verified this payment in the wallet app.'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm received'));
        await tester.pumpAndSettle();

        final sale = await database.select(database.shopSales).getSingle();
        expect(sale.paymentMethod, 'kbzpay');
        expect(sale.totalMmk, 2500);
        expect((await database.readActiveProducts()).single.onHand, 1);
        expect(await database.readPendingWalletCheckout(), isNull);
        final intentState = await database
            .customSelect(
              'SELECT state FROM shop_wallet_checkout_intents WHERE operation_id = ?',
              variables: [Variable<String>(sale.operationId)],
            )
            .getSingle();
        expect(intentState.read<String>('state'), 'completed');
        expect(await database.countSales(), 1);
        // Product setup records opening stock; the wallet sale records the
        // second movement when it reduces on-hand quantity.
        expect(await database.countStockMovements(), 2);
        await database.close();
      },
    );

    testWidgets('restarted wallet review shows frozen items on phone and PC', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final width in [320.0, 1200.0]) {
        for (final myanmar in [false, true]) {
          tester.view.physicalSize = Size(width, 800);
          final database = ShopDatabase(NativeDatabase.memory());
          try {
            await database.addProduct(
              id: 'tea',
              name: 'Tea before archive',
              priceMmk: 2500,
              openingStock: 3,
            );
            await database.createWalletCheckoutIntent(
              operationId: 'wallet-restart-$width-$myanmar',
              merchant: MerchantWalletSetup(
                provider: 'KBZPay',
                merchantPhone: '09123456789',
                officialQrPayload: _testStaticMmqr(),
                issuerConfirmed: true,
              ),
              lines: const [ShopSaleLineInput(productId: 'tea', quantity: 2)],
            );
            await database.customUpdate(
              'UPDATE shop_products SET archived = 1 WHERE id = ?',
              variables: [const Variable<String>('tea')],
              updates: {database.shopProducts},
            );
            await tester.pumpWidget(
              ShopApp(
                testOnlyAllowMissingRuntimeScope: true,
                initialCounter: true,
                database: database,
                authClient: null,
                apiBaseUrl: 'https://app.supermega.dev',
                initialMyanmar: myanmar,
              ),
            );
            await tester.pumpAndSettle();
            final savedLine = find.byKey(
              const ValueKey('shop-pending-wallet-line:tea'),
            );
            expect(savedLine, findsOneWidget);
            expect(
              find.descendant(
                of: savedLine,
                matching: find.text('Tea before archive'),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: savedLine,
                matching: find.text(shopMmk(5000, myanmar: myanmar)),
              ),
              findsOneWidget,
            );
            expect(await database.countSales(), 0);

            await tester.tap(
              find.text(shopCopy(myanmar, 'Resume payment', 'ပြန်စစ်ဆေးရန်')),
            );
            await tester.pumpAndSettle();
            final dialogLine = find.descendant(
              of: find.byType(AlertDialog),
              matching: savedLine,
            );
            expect(dialogLine, findsOneWidget);
            expect(
              find.descendant(
                of: dialogLine,
                matching: find.text('Tea before archive'),
              ),
              findsOneWidget,
            );
            final confirmation = tester.widget<FilledButton>(
              find.widgetWithText(
                FilledButton,
                shopCopy(
                  myanmar,
                  'Confirm received',
                  'ငွေလက်ခံပြီးကြောင်း အတည်ပြုရန်',
                ),
              ),
            );
            expect(confirmation.onPressed, isNull);
            expect(await database.countSales(), 0);
            expect(await database.readPendingWalletCheckout(), isNotNull);
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(milliseconds: 1));
            await database.close();
          }
        }
      }
    });

    testWidgets('large pending basket keeps recovery actions reachable', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final width in [320.0, 1200.0]) {
        tester.view.physicalSize = Size(width, 800);
        final count = width == 320 ? 100 : 10;
        final database = ShopDatabase(NativeDatabase.memory());
        try {
          final lines = <ShopSaleLineInput>[];
          for (var index = 0; index < count; index++) {
            final id = 'item-${index.toString().padLeft(3, '0')}';
            await database.addProduct(
              id: id,
              name: 'Product $index',
              priceMmk: 100,
              openingStock: 2,
            );
            lines.add(ShopSaleLineInput(productId: id, quantity: 1));
          }
          await database.createWalletCheckoutIntent(
            operationId: 'large-wallet-$count',
            merchant: MerchantWalletSetup(
              provider: 'KBZPay',
              merchantPhone: null,
              officialQrPayload: _testStaticMmqr(),
              issuerConfirmed: true,
            ),
            lines: lines,
          );
          await tester.pumpWidget(
            ShopApp(
              testOnlyAllowMissingRuntimeScope: true,
              initialCounter: true,
              database: database,
              authClient: null,
              apiBaseUrl: 'https://app.supermega.dev',
              initialMyanmar: false,
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('shop-pending-wallet-line:item-000')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('shop-pending-wallet-line:item-002')),
            findsNothing,
          );
          expect(
            find.text('+${count - 2} more items in payment review'),
            findsOneWidget,
          );
          final resume = find.text('Resume payment');
          expect(resume, findsOneWidget);
          expect(tester.getRect(resume).bottom, lessThan(800));
          await tester.tap(resume);
          await tester.pumpAndSettle();
          final lastId = 'item-${(count - 1).toString().padLeft(3, '0')}';
          final lastLine = find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byKey(ValueKey('shop-pending-wallet-line:$lastId')),
          );
          expect(lastLine, findsOneWidget);
          await tester.ensureVisible(lastLine);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(await database.countSales(), 0);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await database.close();
        }
      }
    });

    testWidgets('older wallet intent without a saved QR needs manual check', (
      tester,
    ) async {
      final database = ShopDatabase(NativeDatabase.memory());
      await database.addProduct(
        id: 'tea',
        name: 'Tea',
        barcode: '0012345678905',
        priceMmk: 2500,
        openingStock: 2,
      );
      await database.createWalletCheckoutIntent(
        operationId: 'legacy-wallet',
        merchant: MerchantWalletSetup(
          provider: 'KBZPay',
          merchantPhone: '09123456789',
          officialQrPayload: _testStaticMmqr(),
          issuerConfirmed: true,
        ),
        lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
      );
      // The v4-to-v5 migration preserves the pending basket but cannot recover
      // the QR the older app showed. Simulate its empty migrated snapshot.
      await database.customUpdate(
        'UPDATE shop_wallet_checkout_intents SET merchant_qr_payload = ? '
        'WHERE operation_id = ?',
        variables: [
          const Variable<String>(''),
          const Variable<String>('legacy-wallet'),
        ],
      );
      await tester.pumpWidget(
        ShopApp(
          testOnlyAllowMissingRuntimeScope: true,
          initialCounter: true,
          database: database,
          authClient: null,
          apiBaseUrl: 'https://app.supermega.dev',
          initialMyanmar: false,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume payment'));
      await tester.pumpAndSettle();

      expect(find.text('Check an earlier wallet payment'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
      expect(await database.countSales(), 0);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Record verified payment'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Keep pending'));
      await tester.pumpAndSettle();
      expect(await database.readPendingWalletCheckout(), isNotNull);

      await tester.tap(find.text('Resume payment'));
      await tester.pumpAndSettle();
      final check = find.text(
        'I verified the matching payment in the wallet app.',
      );
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Record verified payment'));
      await tester.pumpAndSettle();

      expect(await database.countSales(), 1);
      expect((await database.readActiveProducts()).single.onHand, 1);
      expect(await database.readPendingWalletCheckout(), isNull);
      await database.close();
    });

    testWidgets(
      'failed verified wallet save stays pending without another charge',
      (tester) async {
        final database = ShopDatabase(NativeDatabase.memory());
        await database.addProduct(
          id: 'tea',
          name: 'Tea',
          priceMmk: 2500,
          openingStock: 1,
        );
        await database.createWalletCheckoutIntent(
          operationId: 'wallet-stock-recovery',
          merchant: MerchantWalletSetup(
            provider: 'KBZPay',
            merchantPhone: null,
            officialQrPayload: _testStaticMmqr(),
            issuerConfirmed: true,
          ),
          lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
        );
        // Corrupt the quantity outside the normal count path. That path guards
        // pending wallet stock, but restore or damaged data still needs a safe UI.
        await database.customUpdate(
          'UPDATE shop_products SET on_hand = 0 WHERE id = ?',
          variables: [const Variable<String>('tea')],
        );
        await tester.pumpWidget(
          ShopApp(
            testOnlyAllowMissingRuntimeScope: true,
            initialCounter: true,
            database: database,
            authClient: null,
            apiBaseUrl: 'https://app.supermega.dev',
            initialMyanmar: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Resume payment'));
        await tester.pumpAndSettle();
        final verified = find.text(
          'I verified this payment in the wallet app.',
        );
        await tester.ensureVisible(verified);
        await tester.tap(verified);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm received'));
        await tester.pumpAndSettle();

        expect(find.text('Check payment before retrying'), findsOneWidget);
        expect(
          find.textContaining('Do not ask the customer to pay again.'),
          findsOneWidget,
        );
        expect(await database.countSales(), 0);
        expect(await database.readPendingWalletCheckout(), isNotNull);
        await tester.tap(find.text('Keep pending'));
        await tester.pumpAndSettle();
        expect(await database.readPendingWalletCheckout(), isNotNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await database.close();
      },
    );

    group('offline catalog and sale transactions', () {
      late ShopDatabase database;

      setUp(() {
        database = ShopDatabase(NativeDatabase.memory());
      });

      tearDown(() async {
        await database.close();
      });

      Future<void> addProduct({int stock = 4, String id = 'tea'}) {
        return database.addProduct(
          id: id,
          name: 'Tea',
          barcode: '0012345678905',
          priceMmk: 2500,
          openingStock: stock,
        );
      }

      test(
        'pending wallet checkout survives closing and reopening SQLite',
        () async {
          final directory = await Directory.systemTemp.createTemp(
            'shop-wallet-recovery-',
          );
          final databaseFile = File(
            '${directory.path}${Platform.pathSeparator}shop.sqlite',
          );
          try {
            final firstOpen = ShopDatabase(NativeDatabase(databaseFile));
            try {
              await firstOpen.addProduct(
                id: 'tea',
                name: 'Tea',
                barcode: '0012345678905',
                priceMmk: 2500,
                openingStock: 2,
              );
              final created = await firstOpen.createWalletCheckoutIntent(
                operationId: 'wallet-restart',
                merchant: MerchantWalletSetup(
                  provider: 'KBZPay',
                  merchantPhone: '09123456789',
                  officialQrPayload: _testStaticMmqr(),
                  issuerConfirmed: true,
                ),
                lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
              );
              expect(created.state, 'pending');
              expect(await firstOpen.countSales(), 0);
            } finally {
              await firstOpen.close();
            }

            final reopened = ShopDatabase(NativeDatabase(databaseFile));
            try {
              final pending = await reopened.readPendingWalletCheckout();
              expect(pending, isNotNull);
              expect(pending!.operationId, 'wallet-restart');
              expect(pending.totalMmk, 2500);
              expect(pending.merchantPhone, '09123456789');
              expect(pending.merchantQrPayload, _testStaticMmqr());
              expect(pending.lines.single.productName, 'Tea');

              final sale = await reopened.recordSale(
                operationId: pending.operationId,
                paymentMethod: 'kbzpay',
                walletCheckoutOperationId: pending.operationId,
                lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
              );
              expect(sale.totalMmk, 2500);
              expect(await reopened.countSales(), 1);
              expect((await reopened.readActiveProducts()).single.onHand, 1);
              expect(await reopened.readPendingWalletCheckout(), isNull);
            } finally {
              await reopened.close();
            }
          } finally {
            await directory.delete(recursive: true);
          }
        },
      );

      test(
        'a persisted wallet intent blocks a new cash sale during recovery',
        () async {
          await addProduct(stock: 2);
          final pending = await database.createWalletCheckoutIntent(
            operationId: 'wallet-still-open',
            merchant: MerchantWalletSetup(
              provider: 'KBZPay',
              merchantPhone: '09123456789',
              officialQrPayload: _testStaticMmqr(),
              issuerConfirmed: true,
            ),
            lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
          );

          await expectLater(
            database.recordCashSale(
              operationId: 'cash-during-recovery',
              lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
            ),
            throwsA(isA<StateError>()),
          );
          expect(await database.countSales(), 0);
          expect((await database.readActiveProducts()).single.onHand, 2);
          expect(await database.readPendingWalletCheckout(), isNotNull);

          expect(
            await database.cancelWalletCheckoutIntent(pending.operationId),
            isTrue,
          );
          await database.recordCashSale(
            operationId: 'cash-after-reconciliation',
            lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
          );
          expect(await database.countSales(), 1);
          expect((await database.readActiveProducts()).single.onHand, 1);
        },
      );

      test(
        'sale, line snapshots, stock movement and outbox commit together',
        () async {
          await addProduct();
          final receipt = await database.recordCashSale(
            operationId: 'sale-1',
            lines: const [ShopSaleLineInput(productId: 'tea', quantity: 2)],
          );

          expect(receipt.totalMmk, 5000);
          expect((await database.readActiveProducts()).single.onHand, 2);
          expect(await database.countSales(), 1);
          expect(await database.countStockMovements(), 2);
          expect(await database.countOutboxOperations(), 2);
          final saleLines = await database.select(database.shopSaleLines).get();
          expect(saleLines.single.productName, 'Tea');
          expect(saleLines.single.unitPriceMmk, 2500);
          expect(saleLines.single.quantity, 2);
          final saleEvent = await (database.select(
            database.shopSyncOutbox,
          )..where((row) => row.operationId.equals('sale-1'))).getSingle();
          expect(saleEvent.state, 'pending');
          expect(saleEvent.eventType, 'shop.cash_sale.completed.v1');
        },
      );

      test(
        'verified wallet sale records the provider in the local outbox',
        () async {
          await addProduct();
          final intent = await database.createWalletCheckoutIntent(
            operationId: 'wallet-sale',
            merchant: MerchantWalletSetup(
              provider: 'WavePay',
              merchantPhone: '09987654321',
              officialQrPayload: _testStaticMmqr(),
              issuerConfirmed: true,
            ),
            lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
          );
          expect(intent.state, 'pending');
          await database.recordSale(
            operationId: 'wallet-sale',
            paymentMethod: 'wavepay',
            walletCheckoutOperationId: 'wallet-sale',
            lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
          );
          await database.recordSale(
            operationId: 'wallet-sale',
            paymentMethod: 'wavepay',
            walletCheckoutOperationId: 'wallet-sale',
            lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
          );

          final sale = await database.select(database.shopSales).getSingle();
          final event = await (database.select(
            database.shopSyncOutbox,
          )..where((row) => row.operationId.equals('wallet-sale'))).getSingle();
          expect(sale.paymentMethod, 'wavepay');
          expect(event.eventType, 'shop.mobile_money_sale.completed.v1');
          expect(event.payloadJson, contains('"paymentMethod":"wavepay"'));
          expect((await database.readActiveProducts()).single.onHand, 3);
          expect(await database.countSales(), 1);
        },
      );

      test(
        'replaying the same operation does not decrement stock twice',
        () async {
          await addProduct();
          const lines = [ShopSaleLineInput(productId: 'tea', quantity: 2)];
          final first = await database.recordCashSale(
            operationId: 'sale-retry',
            lines: lines,
          );
          final replay = await database.recordCashSale(
            operationId: 'sale-retry',
            lines: lines,
          );

          expect(replay.id, first.id);
          expect(replay.totalMmk, first.totalMmk);
          expect((await database.readActiveProducts()).single.onHand, 2);
          expect(await database.countSales(), 1);
          expect(await database.countStockMovements(), 2);
        },
      );

      test('rejects reusing an operation ID for a different basket', () async {
        await addProduct();
        await database.recordCashSale(
          operationId: 'sale-conflict',
          lines: const [ShopSaleLineInput(productId: 'tea', quantity: 1)],
        );

        await expectLater(
          database.recordCashSale(
            operationId: 'sale-conflict',
            lines: const [ShopSaleLineInput(productId: 'tea', quantity: 2)],
          ),
          throwsA(isA<StateError>()),
        );
        expect((await database.readActiveProducts()).single.onHand, 3);
        expect(await database.countSales(), 1);
      });

      test(
        'insufficient stock rolls back the entire sale transaction',
        () async {
          await addProduct(stock: 1);

          await expectLater(
            database.recordCashSale(
              operationId: 'sale-no-stock',
              lines: const [ShopSaleLineInput(productId: 'tea', quantity: 2)],
            ),
            throwsA(isA<StateError>()),
          );

          expect((await database.readActiveProducts()).single.onHand, 1);
          expect(await database.countSales(), 0);
          expect(await database.countStockMovements(), 1);
          expect(await database.countOutboxOperations(), 1);
        },
      );

      test(
        'barcode stays text and cannot be assigned to two products',
        () async {
          await addProduct();
          expect(
            (await database.readActiveProducts()).single.barcode,
            '0012345678905',
          );

          await expectLater(
            database.addProduct(
              id: 'second',
              name: 'Coffee',
              barcode: '0012345678905',
              priceMmk: 3500,
              openingStock: 2,
            ),
            throwsA(isA<StateError>()),
          );
          expect(await database.readActiveProducts(), hasLength(1));
        },
      );

      test(
        'reviewed menu batch becomes sellable without losing Burmese details',
        () async {
          final count = await database.importReviewedMenuBatch(
            batchId: 'menu-batch-1',
            products: const [
              MenuDraftInput(
                id: 'menu-rice',
                batchId: 'menu-batch-1',
                category: 'ကုန်စုံ',
                name: 'ဆန်',
                description: 'မြန်မာဆန် ၅ ကီလို',
                priceMmk: 8500,
                sku: 'RICE-5KG',
                barcode: '0001234567890',
                openingStock: 3,
              ),
              MenuDraftInput(
                id: 'menu-tea',
                batchId: 'menu-batch-1',
                category: 'အဖျော်ယမကာ',
                name: 'Tea',
                description: '',
                priceMmk: 1200,
                sku: null,
                barcode: null,
                openingStock: 0,
              ),
            ],
          );

          final products = await database.readActiveProducts();
          final rice = products.singleWhere((item) => item.id == 'menu-rice');
          expect(count, 2);
          expect(rice.name, 'ဆန်');
          expect(rice.category, 'ကုန်စုံ');
          expect(rice.description, 'မြန်မာဆန် ၅ ကီလို');
          expect(rice.sku, 'RICE-5KG');
          expect(rice.barcode, '0001234567890');
          expect(rice.priceMmk, 8500);
          expect(rice.onHand, 3);
          expect(await database.countStockMovements(), 1);
          expect(await database.countOutboxOperations(), 1);
        },
      );

      test(
        'menu import rejects unconfirmed price or stock before writing',
        () async {
          await expectLater(
            database.importReviewedMenuBatch(
              batchId: 'menu-incomplete',
              products: const [
                MenuDraftInput(
                  id: 'menu-no-price',
                  batchId: 'menu-incomplete',
                  category: 'Food',
                  name: 'Rice',
                  description: '',
                  priceMmk: null,
                  sku: null,
                  barcode: null,
                  openingStock: 5,
                ),
              ],
            ),
            throwsA(isA<ArgumentError>()),
          );
          expect(await database.readActiveProducts(), isEmpty);
          expect(await database.countStockMovements(), 0);
          expect(await database.countOutboxOperations(), 0);
        },
      );

      test('menu import batch retry is idempotent', () async {
        const items = [
          MenuDraftInput(
            id: 'menu-tea',
            batchId: 'menu-retry',
            category: 'Drink',
            name: 'Tea',
            description: '',
            priceMmk: 1000,
            sku: null,
            barcode: '0010',
            openingStock: 4,
          ),
        ];
        expect(
          await database.importReviewedMenuBatch(
            batchId: 'menu-retry',
            products: items,
          ),
          1,
        );
        expect(
          await database.importReviewedMenuBatch(
            batchId: 'menu-retry',
            products: items,
          ),
          1,
        );
        expect((await database.readActiveProducts()).single.onHand, 4);
        expect(await database.countStockMovements(), 1);
        expect(await database.countOutboxOperations(), 1);
      });

      test('duplicate menu barcodes reject the whole batch', () async {
        await expectLater(
          database.importReviewedMenuBatch(
            batchId: 'menu-duplicate',
            products: const [
              MenuDraftInput(
                id: 'menu-a',
                batchId: 'menu-duplicate',
                category: 'Food',
                name: 'Rice A',
                description: '',
                priceMmk: 1000,
                sku: null,
                barcode: '0001',
                openingStock: 1,
              ),
              MenuDraftInput(
                id: 'menu-b',
                batchId: 'menu-duplicate',
                category: 'Food',
                name: 'Rice B',
                description: '',
                priceMmk: 1200,
                sku: null,
                barcode: '0001',
                openingStock: 1,
              ),
            ],
          ),
          throwsA(isA<ArgumentError>()),
        );
        expect(await database.readActiveProducts(), isEmpty);
        expect(await database.countOutboxOperations(), 0);
      });
    });
  }
}

typedef _WidgetAuthorize = Future<ShopCorrectionAuthorizationResult> Function({
  required String authorizationRequestId,
  required String workspaceId,
  required String capability,
  required String commandDigest,
  required String requestFingerprint,
});

class _WidgetCorrectionAuthorizer implements ShopCorrectionAuthorizer {
  _WidgetCorrectionAuthorizer({
    required this.available,
    _WidgetAuthorize? authorize,
  }) : _authorizeHandler = authorize;

  final bool available;
  final _WidgetAuthorize? _authorizeHandler;
  int authorizeCalls = 0;
  String? lastWorkspaceId;
  String? lastRequiredActorId;

  @override
  Future<bool> canRequestAuthorization({
    required String workspaceId,
    required String requiredActorId,
    required String capability,
  }) async {
    lastWorkspaceId = workspaceId;
    lastRequiredActorId = requiredActorId;
    return available;
  }

  @override
  Future<ShopCorrectionAuthorizationResult> authorize({
    required String authorizationRequestId,
    required String workspaceId,
    required String capability,
    required String commandDigest,
    required String requestFingerprint,
  }) {
    authorizeCalls++;
    final handler = _authorizeHandler;
    if (handler == null) {
      throw StateError('Authorization was not expected in this test.');
    }
    return handler(
      authorizationRequestId: authorizationRequestId,
      workspaceId: workspaceId,
      capability: capability,
      commandDigest: commandDigest,
      requestFingerprint: requestFingerprint,
    );
  }
}

class _RecentSalesFixtureDatabase extends ShopDatabase {
  _RecentSalesFixtureDatabase(this.sales) : super(NativeDatabase.memory());

  final List<ShopSaleReceipt> sales;

  @override
  Future<List<ShopSaleReceipt>> readRecentSales({
    int limit = 30,
    int offset = 0,
    String query = '',
    ShopSaleHistoryFilter filter = ShopSaleHistoryFilter.all,
  }) async {
    final filtered = sales.where((sale) {
      return switch (filter) {
        ShopSaleHistoryFilter.all => true,
        ShopSaleHistoryFilter.cash => sale.paymentMethod == 'cash',
        ShopSaleHistoryFilter.kbzpay => sale.paymentMethod == 'kbzpay',
        ShopSaleHistoryFilter.wavepay => sale.paymentMethod == 'wavepay',
        ShopSaleHistoryFilter.reversed => sale.reversal != null,
      };
    });
    return filtered.skip(offset).take(limit).toList(growable: false);
  }
}

Future<ShopManagedWorkspaceBinding> _attachWidgetWorkspace(
  ShopDatabase database,
) => database.attachAuthenticatedManagedWorkspace(
  const ShopAuthenticatedWorkspaceSelection(
    workspaceId: 'workspace-widget-test',
    actorId: 'owner-widget-test',
  ),
);

Future<ShopCorrectionAuthorization> _widgetCorrectionAuthorization(
  String commandDigest, {
  required String capability,
  required String receiptId,
}) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  final issuedAtMillis = now - 1000;
  final expiresAtMillis =
      issuedAtMillis + const Duration(minutes: 5).inMilliseconds;
  const workspaceId = 'workspace-widget-test';
  const actorId = 'owner-widget-test';
  const actorLabel = 'Widget test owner';
  const actorRole = 'owner';
  const source = 'managed_membership_receipt_v1';
  const finalizationRequestId = '44444444-4444-4444-8444-444444444444';
  final receiptDigest = shopCorrectionAuthorizationReceiptDigest(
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
  final keyPair = await Ed25519().newKeyPairFromSeed(
    List<int>.generate(32, (index) => index),
  );
  final signed = await Ed25519().sign(
    utf8.encode(
      shopCorrectionAuthorizationSignatureMessage(
        keyId: _widgetCorrectionKeyId,
        receiptDigest: receiptDigest,
      ),
    ),
    keyPair: keyPair,
  );
  return ShopCorrectionAuthorization(
    contract: shopCorrectionAuthorizationReceiptContract,
    receiptId: receiptId,
    receiptDigest: receiptDigest,
    workspaceId: workspaceId,
    actorId: actorId,
    actorLabel: actorLabel,
    actorRole: actorRole,
    capability: capability,
    source: source,
    commandDigest: commandDigest,
    finalizationRequestId: finalizationRequestId,
    finalizedAtMillis: issuedAtMillis,
    issuedAtMillis: issuedAtMillis,
    expiresAtMillis: expiresAtMillis,
    keyId: _widgetCorrectionKeyId,
    signature: base64Url.encode(signed.bytes).replaceAll('=', ''),
  );
}

String _widgetMemberToken(int seed) {
  final bytes = List<int>.generate(32, (index) => (seed + index) & 0xff);
  return 'SMC1.${base64Url.encode(bytes).replaceAll('=', '')}';
}

Future<void> _seedWidgetMember(
  ShopDatabase database, {
  required String memberId,
  required String displayCode,
  required String token,
}) async {
  final digest = await Sha256().hash(
    utf8.encode('supermega.shop.member-card.lookup.v1\u0000$token'),
  );
  final tokenDigest = digest.bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  final storeRef = await database.readStoreRef();
  const now = 1_800_000_000_000;
  await database.customInsert(
    'INSERT INTO shop_members '
    '(id, store_ref, display_code, status, created_at_millis, updated_at_millis) '
    'VALUES (?, ?, ?, ?, ?, ?)',
    variables: [
      Variable<String>(memberId),
      Variable<String>(storeRef),
      Variable<String>(displayCode),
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
      Variable<String>(memberId),
      const Variable<String>('active'),
      const Variable<int>(now),
    ],
  );
}

String _testStaticMmqr({String merchantName = 'TEST STORE'}) {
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
    field('59', merchantName),
    field('60', 'Yangon'),
    field('64', language),
    '6304',
  ].join();
  final bytes = utf8.encode(body);
  var crc = 0xffff;
  for (final byte in bytes) {
    crc ^= byte << 8;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc & 0x8000) != 0 ? ((crc << 1) ^ 0x1021) : crc << 1;
      crc &= 0xffff;
    }
  }
  return '$body${crc.toRadixString(16).toUpperCase().padLeft(4, '0')}';
}
