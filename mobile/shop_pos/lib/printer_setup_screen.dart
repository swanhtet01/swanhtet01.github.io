import 'dart:io';

import 'package:flutter/material.dart';
import 'package:unified_esc_pos_printer/unified_esc_pos_printer.dart';

import 'printer_services.dart';
import 'shop_copy.dart';
import 'shop_runtime_scope.dart';

class PrinterSetupScreen extends StatefulWidget {
  PrinterSetupScreen({
    required this.myanmar,
    ShopRuntimeScope? runtimeScope,
    PrinterDiscoveryService? testOnlyDiscoveryService,
    BluetoothPrinterDiscoveryService? testOnlyBluetoothService,
    ReceiptPrinterSettings? testOnlyPrinterSettings,
    this.testOnlyAllowMissingRuntimeScope = false,
    super.key,
  }) : testOnlyDiscoveryService = _requirePrinterSetupTestDependency(
         testOnlyDiscoveryService,
         testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
       ),
       testOnlyPrinterSettings = _requirePrinterSetupTestDependency(
         testOnlyPrinterSettings,
         testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
       ),
       testOnlyBluetoothService = _requirePrinterSetupTestDependency(
         testOnlyBluetoothService,
         testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
       ),
       runtimeScope = requireShopRuntimeScopeOrTestSeam(
         runtimeScope,
         testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
       );
  final bool myanmar;
  final ShopRuntimeScope? runtimeScope;
  final PrinterDiscoveryService? testOnlyDiscoveryService;
  final BluetoothPrinterDiscoveryService? testOnlyBluetoothService;
  final ReceiptPrinterSettings? testOnlyPrinterSettings;
  final bool testOnlyAllowMissingRuntimeScope;

  @override
  State<PrinterSetupScreen> createState() => _PrinterSetupScreenState();
}

class _PrinterSetupScreenState extends State<PrinterSetupScreen> {
  late final PrinterDiscoveryService? _service =
      widget.testOnlyDiscoveryService ??
      (widget.runtimeScope == null
          ? null
          : _openPrinterDiscovery(widget.runtimeScope!));
  late final ReceiptPrinterSettings? _settings =
      widget.testOnlyPrinterSettings ??
      (widget.runtimeScope == null
          ? null
          : ReceiptPrinterSettings(runtimeScope: widget.runtimeScope));
  late final BluetoothPrinterDiscoveryService? _bluetoothService =
      widget.testOnlyBluetoothService ??
      (widget.runtimeScope?.capabilities.androidBluetoothPrinter == true &&
              Platform.isAndroid
          ? BluetoothPrinterDiscoveryService(runtimeScope: widget.runtimeScope)
          : null);
  bool _loadingSettings = true;
  bool _busy = false;
  bool _bluetoothOperation = false;
  bool _cancelled = false;
  String? _message;
  String? _testedHost;
  ReceiptPaperWidth? _testedWidth;
  ReceiptPaperWidth _paperWidth = ReceiptPaperWidth.mm80;
  String? _savedHost;
  String? _previousHost;
  String? _savedBluetoothAddress;
  String? _previousBluetoothAddress;
  String? _previousBluetoothName;
  List<NetworkPrinterCandidate> _printers = [];
  List<BluetoothPrinterCandidate> _bluetoothPrinters = [];
  String? _scannedIp;
  String? _scannedMask;

  String _bluetoothName(String? name) =>
      name == null || name == shopUnnamedBluetoothPrinterName
      ? shopCopy(widget.myanmar, 'Paired printer', 'တွဲထားသော ပရင်တာ')
      : name;

  String _bluetoothListName(BluetoothPrinterCandidate printer, int index) {
    final name = _bluetoothName(printer.displayName);
    final sameNameCount = _bluetoothPrinters
        .where((candidate) => _bluetoothName(candidate.displayName) == name)
        .length;
    final groupOrdinal = _bluetoothPrinters
        .take(index + 1)
        .where((candidate) => _bluetoothName(candidate.displayName) == name)
        .length;
    return sameNameCount > 1
        ? '$name · ${shopNumber(groupOrdinal, myanmar: widget.myanmar)}'
        : name;
  }

  @override
  void initState() {
    super.initState();
    _loadSavedPrinter();
  }

  Future<void> _loadSavedPrinter() async {
    final settings = _settings;
    if (settings == null) {
      if (mounted) setState(() => _loadingSettings = false);
      return;
    }
    try {
      final previous = await settings.readSavedHost();
      final previousBluetooth = await settings.readSavedBluetoothPrinter();
      final active = await settings.readTrustedPrinter();
      final paperWidth = await settings.readPaperWidth();
      if (mounted) {
        setState(() {
          _previousHost = previous;
          _savedHost = switch (active) {
            NetworkReceiptPrinterTarget(:final host) => host,
            _ => null,
          };
          _previousBluetoothAddress = previousBluetooth?.address;
          _previousBluetoothName = previousBluetooth?.displayName;
          _savedBluetoothAddress = switch (active) {
            BluetoothClassicReceiptPrinterTarget(:final address) => address,
            _ => null,
          };
          _paperWidth = paperWidth;
        });
      }
    } catch (_) {
      // Printer discovery remains available if the local preference is unreadable.
    } finally {
      if (mounted) setState(() => _loadingSettings = false);
    }
  }

  Future<void> _findPrinters() async {
    if (_busy || _loadingSettings) return;
    final service = _service;
    if (service == null) {
      setState(
        () => _message = shopCopy(
          widget.myanmar,
          'Printer access is unavailable in this preview.',
          'ဤစမ်းသပ်မြင်ကွင်းတွင် ပရင်တာ အသုံးပြု၍မရပါ။',
        ),
      );
      return;
    }
    setState(() {
      _busy = true;
      _bluetoothOperation = false;
      _cancelled = false;
      _message = null;
      _testedHost = null;
      _testedWidth = null;
      _printers = [];
    });
    try {
      final active = await _settings!.readHost();
      final result = await service.scan(cancelled: () => _cancelled);
      if (!mounted) return;
      setState(() {
        _savedHost = active;
        _scannedIp = result.localIp;
        _scannedMask = result.subnetMask;
        _printers = result.printers;
        _message = result.cancelled
            ? shopCopy(
                widget.myanmar,
                'Search cancelled.',
                'ရှာဖွေမှုကို ရပ်လိုက်ပါပြီ။',
              )
            : result.printers.isEmpty
            ? shopCopy(
                widget.myanmar,
                'No printer found. Check that it is on and connected to the same Wi-Fi, then try again.',
                'ပရင်တာမတွေ့ပါ။ ဖွင့်ထားပြီး ဤစက်နှင့် Wi-Fi တစ်ခုတည်းတွင် ချိတ်ထားကြောင်း စစ်ပြီး ထပ်ရှာပါ။',
              )
            : shopCopy(
                widget.myanmar,
                'Found ${result.printers.length}. Send a test receipt and check that paper comes out.',
                '${shopNumber(result.printers.length, myanmar: true)} ခု တွေ့ပါသည်။ စမ်းသပ်ပြေစာပို့ပြီး စက္ကူထွက်လာကြောင်း စစ်ပါ။',
              );
      });
    } on PrinterNetworkChanged {
      if (mounted) {
        setState(
          () => _message = shopCopy(
            widget.myanmar,
            'Wi-Fi changed during the search. Start again on the printer network.',
            'ရှာဖွေနေစဉ် Wi-Fi ပြောင်းသွားသည်။ ပရင်တာနှင့် Wi-Fi တစ်ခုတည်းတွင် ထပ်ရှာပါ။',
          ),
        );
      }
    } on FormatException {
      if (mounted) {
        setState(
          () => _message = shopCopy(
            widget.myanmar,
            'Connect to a private Wi-Fi network, then try again.',
            'သီးသန့် Wi-Fi သို့ ချိတ်ဆက်ပြီး ထပ်ကြိုးစားပါ။',
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = shopCopy(
            widget.myanmar,
            'Could not search this Wi-Fi. Check access and try again.',
            'ဤ Wi-Fi တွင် ရှာမရပါ။ ချိတ်ဆက်မှုကို စစ်ဆေးပြီး ထပ်ကြိုးစားပါ။',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _findBluetoothPrinters() async {
    if (_busy || _loadingSettings) return;
    final service = _bluetoothService;
    if (service == null) return;
    setState(() {
      _busy = true;
      _bluetoothOperation = true;
      _message = null;
      _testedHost = null;
      _bluetoothPrinters = [];
    });
    try {
      final active = await _settings!.readTrustedPrinter();
      final paired = await service.scanPaired();
      if (!mounted) return;
      setState(() {
        _savedBluetoothAddress = switch (active) {
          BluetoothClassicReceiptPrinterTarget(:final address) => address,
          _ => null,
        };
        _savedHost = switch (active) {
          NetworkReceiptPrinterTarget(:final host) => host,
          _ => null,
        };
        _bluetoothPrinters = paired;
        _message = paired.isEmpty
            ? shopCopy(
                widget.myanmar,
                'No paired printer found. Pair it in Android Settings, return to Shop, then scan again.',
                'တွဲထားသော ပရင်တာ မတွေ့ပါ။ Android ဆက်တင်တွင် တွဲပြီး Shop သို့ ပြန်လာကာ ထပ်ရှာပါ။',
              )
            : shopCopy(
                widget.myanmar,
                'Found ${paired.length} paired printer(s). Send one test ticket and check the paper.',
                'တွဲထားသော ပရင်တာ ${shopNumber(paired.length, myanmar: true)} လုံး တွေ့ပါသည်။ စမ်းသပ်စာရွက် တစ်ရွက် ပို့ပြီး စာရွက်ကို စစ်ပါ။',
              );
      });
    } on PrinterPermissionException {
      if (mounted) {
        setState(
          () => _message = shopCopy(
            widget.myanmar,
            'Bluetooth permission was denied. Allow Nearby devices in Android Settings, then scan again.',
            'ဘလူးတုသ် ခွင့်ပြုချက် မရပါ။ Android ဆက်တင်တွင် အနီးရှိ စက်များ ခွင့်ပြုပြီး ထပ်ရှာပါ။',
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = shopCopy(
            widget.myanmar,
            'Could not read paired printers. Check Android Bluetooth Settings and try again.',
            'တွဲထားသော ပရင်တာများကို မဖတ်နိုင်ပါ။ Android ဘလူးတုသ် ဆက်တင်ကို စစ်ပြီး ထပ်ကြိုးစားပါ။',
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _bluetoothOperation = false;
        });
      }
    }
  }

  Future<void> _testAndUseBluetoothPrinter(
    BluetoothPrinterCandidate printer,
  ) async {
    if (_busy || _loadingSettings) return;
    final service = _bluetoothService;
    final settings = _settings;
    if (service == null || settings == null) return;
    final paperWidth = _paperWidth;
    setState(() {
      _busy = true;
      _bluetoothOperation = true;
      _message = null;
    });
    try {
      final result = await service.testAndAuthorizeForReceipts(
        printer,
        paperWidth: paperWidth,
        settings: settings,
        confirmPaperOutput: _confirmBluetoothPaperOutput,
      );
      if (mounted) {
        setState(() {
          _bluetoothPrinters = [];
          if (result == BluetoothPrinterActivationResult.saved) {
            _savedHost = null;
            _savedBluetoothAddress = printer.address;
            _previousBluetoothAddress = printer.address;
            _previousBluetoothName = printer.displayName;
          }
          _message = shopCopy(
            widget.myanmar,
            result == BluetoothPrinterActivationResult.saved
                ? 'Bluetooth printer ready. Shop will check pairing before the next receipt.'
                : 'Printer not saved. Scan and test it again.',
            result == BluetoothPrinterActivationResult.saved
                ? 'ဘလူးတုသ် ပရင်တာ အသင့်ဖြစ်ပါပြီ။ နောက်ပြေစာမပို့မီ တွဲထားမှုကို Shop က စစ်ပါမည်။'
                : 'ပရင်တာကို မသိမ်းပါ။ စာရွက်ကို စစ်ပြီး ပြန်ရှာကာ ထပ်စမ်းပါ။',
          );
        });
      }
    } on PrinterSetupChanged {
      if (mounted) {
        setState(() {
          _bluetoothPrinters = [];
          _message = shopCopy(
            widget.myanmar,
            'Printer settings changed during the test. No printer was saved. Check the paper, then scan and test again.',
            'စမ်းသပ်နေစဉ် ပရင်တာဆက်တင် ပြောင်းလဲသွားသည်။ ပရင်တာကို မသိမ်းထားပါ။ စာရွက်ကို စစ်ပြီး ပြန်ရှာကာ ထပ်စမ်းပါ။',
          );
        });
      }
    } on BluetoothPrinterNoLongerPaired {
      if (mounted) {
        setState(() {
          _bluetoothPrinters = [];
          _message = shopCopy(
            widget.myanmar,
            'Printer is no longer paired. No test ticket was sent. Pair it in Android Settings, then scan again.',
            'ပရင်တာကို ဘလူးတုသ်ဖြင့် တွဲထားခြင်း မရှိတော့ပါ။ စမ်းသပ်စာရွက် မပို့ရသေးပါ။ Android ဆက်တင်တွင် ပြန်တွဲပြီး ထပ်ရှာပါ။',
          );
        });
      }
    } on PrinterPermissionException {
      if (mounted) {
        setState(() {
          _bluetoothPrinters = [];
          _message = shopCopy(
            widget.myanmar,
            'Bluetooth permission was denied. No printer was saved.',
            'ဘလူးတုသ် ခွင့်ပြုချက် မရပါ။ ပရင်တာကို မသိမ်းထားပါ။',
          );
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _bluetoothPrinters = [];
          _message = shopCopy(
            widget.myanmar,
            'Test delivery is uncertain. Check the paper. Pair or reconnect in Android Settings, then scan before another test.',
            'စမ်းသပ်စာရွက် ပို့မှု မသေချာပါ။ စာရွက်ကို စစ်ပါ။ Android ဆက်တင်တွင် ပြန်တွဲ သို့မဟုတ် ပြန်ချိတ်ပြီး နောက်ထပ် မစမ်းမီ ထပ်ရှာပါ။',
          );
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _bluetoothOperation = false;
        });
      }
    }
  }

  Future<bool> _confirmBluetoothPaperOutput() async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: Text(
              shopCopy(
                widget.myanmar,
                'Did the test ticket print?',
                'စမ်းသပ်စာရွက် ထွက်လာပါသလား။',
              ),
            ),
            content: Text(
              shopCopy(
                widget.myanmar,
                'Confirm only if you saw paper from the selected paired printer.',
                'ရွေးထားသော တွဲချိတ်ပြီး ပရင်တာမှ စာရွက်ထွက်သည်ကို မြင်မှသာ အတည်ပြုပါ။',
              ),
            ),
            actions: [
              TextButton(
                key: const ValueKey('shop-bluetooth-paper-not-printed'),
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(shopCopy(widget.myanmar, 'Not printed', 'မထွက်ပါ')),
              ),
              FilledButton(
                key: const ValueKey('shop-bluetooth-paper-confirmed'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(
                  shopCopy(
                    widget.myanmar,
                    'I saw the test paper - use for receipts',
                    'စမ်းသပ်စာရွက် မြင်ပြီးပါပြီ - ဘောင်ချာများအတွက် သုံးမည်',
                  ),
                ),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _sendTest(NetworkPrinterCandidate printer) async {
    if (_busy || _loadingSettings) return;
    final service = _service;
    if (service == null) return;
    final paperWidth = _paperWidth;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await service.sendTestReceipt(printer, paperWidth: paperWidth);
      if (mounted) {
        setState(() {
          _testedHost = printer.host;
          _testedWidth = paperWidth;
          _message = shopCopy(
            widget.myanmar,
            'Test sent to ${printer.host}. Check the paper, then choose Use for receipts.',
            '${printer.host} သို့ စမ်းသပ်ချက်ပို့ပြီးပါပြီ။ စက္ကူထွက်လာကြောင်း စစ်ပြီး ပြေစာအတွက်အသုံးပြုရန် ရွေးပါ။',
          );
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = shopCopy(
            widget.myanmar,
            'Could not send the test. Check the printer and try again.',
            'စမ်းသပ်ပြေစာ မပို့နိုင်ပါ။ ပရင်တာစစ်ပြီး ထပ်ကြိုးစားပါ။',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _useForReceipts(NetworkPrinterCandidate printer) async {
    if (_busy ||
        _loadingSettings ||
        _testedHost != printer.host ||
        _testedWidth != _paperWidth) {
      return;
    }
    final service = _service;
    final settings = _settings;
    if (service == null || settings == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final range = await service.currentWifiRange();
      if (!Ipv4Subnet.fromAddress(
        range.ip,
        range.mask,
      ).hosts.contains(printer.host)) {
        throw const PrinterNetworkChanged();
      }
      await settings.saveAfterTest(printer, paperWidth: _paperWidth);
      if (mounted) {
        setState(() {
          _savedHost = printer.host;
          _savedBluetoothAddress = null;
          _previousHost = printer.host;
          _message = shopCopy(
            widget.myanmar,
            'Printer ready for this session. Re-test it after reopening Shop before sending customer receipts.',
            'ဤအကြိမ်အတွက် ပရင်တာအသင့်ဖြစ်ပါပြီ။ Shop ကို ပြန်ဖွင့်ပြီးနောက် ဖောက်သည်ပြေစာမပို့မီ ပြန်စမ်းသပ်ပါ။',
          );
        });
      }
    } on PrinterNetworkChanged {
      try {
        await settings.requireRetest();
      } catch (_) {
        // The in-memory deny state is already set; keep the setup failure visible.
      }
      if (mounted) {
        setState(() {
          _testedHost = null;
          _testedWidth = null;
          _savedHost = null;
          _message = shopCopy(
            widget.myanmar,
            'Wi-Fi changed after the test. Find and test the printer again.',
            'စမ်းသပ်ပြီးနောက် Wi-Fi ပြောင်းသွားသည်။ ပရင်တာကို ထပ်ရှာပြီး စမ်းသပ်ပါ။',
          );
        });
      }
    } catch (_) {
      try {
        await settings.requireRetest();
      } catch (_) {
        // The in-memory deny state is already set; keep the setup failure visible.
      }
      if (mounted) {
        setState(() {
          _testedHost = null;
          _testedWidth = null;
          _savedHost = null;
          _message = shopCopy(
            widget.myanmar,
            'Printer setup could not be saved. Test the printer again.',
            'ပရင်တာဆက်တင်ကို သိမ်းမရပါ။ ပရင်တာကို ထပ်စမ်းပါ။',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final myanmar = widget.myanmar;
    return Scaffold(
      appBar: AppBar(
        title: Text(shopCopy(myanmar, 'Receipt printer', 'ပြေစာပရင်တာ')),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    shopCopy(myanmar, 'Connect a printer', 'ပရင်တာချိတ်ဆက်ရန်'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    shopCopy(
                      myanmar,
                      'Turn on the printer and connect it to the same Wi-Fi as this device.',
                      'ပရင်တာကို ဖွင့်ပြီး ဤစက်နှင့် Wi-Fi တစ်ခုတည်းတွင် ချိတ်ဆက်ပါ။',
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    shopCopy(myanmar, 'Receipt paper', 'ပြေစာစက္ကူအကျယ်'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<ReceiptPaperWidth>(
                    segments: const [
                      ButtonSegment(
                        value: ReceiptPaperWidth.mm58,
                        label: Text('58 mm'),
                      ),
                      ButtonSegment(
                        value: ReceiptPaperWidth.mm80,
                        label: Text('80 mm'),
                      ),
                    ],
                    selected: {_paperWidth},
                    onSelectionChanged:
                        _settings == null || _busy || _loadingSettings
                        ? null
                        : (selected) async {
                            if (_busy ||
                                _loadingSettings ||
                                selected.first == _paperWidth) {
                              return;
                            }
                            setState(() => _busy = true);
                            try {
                              await _settings.requireRetest();
                              if (!mounted) return;
                              setState(() {
                                _paperWidth = selected.first;
                                _testedHost = null;
                                _testedWidth = null;
                                _savedHost = null;
                                _savedBluetoothAddress = null;
                                _message = shopCopy(
                                  myanmar,
                                  'Paper width changed. Test the printer again before printing a sale.',
                                  'စက္ကူအကျယ်ပြောင်းပြီးပါပြီ။ အရောင်းပြေစာမထုတ်မီ ပရင်တာကို ပြန်စမ်းပါ။',
                                );
                              });
                            } catch (_) {
                              if (mounted) {
                                setState(() {
                                  _testedHost = null;
                                  _testedWidth = null;
                                  _savedHost = null;
                                  _savedBluetoothAddress = null;
                                  _message = shopCopy(
                                    myanmar,
                                    'Could not change paper width. Check printer settings and try again.',
                                    'စက္ကူအကျယ် ပြောင်းမရပါ။ ပရင်တာဆက်တင်ကို စစ်ပြီး ထပ်ကြိုးစားပါ။',
                                  );
                                });
                              }
                              return;
                            } finally {
                              if (mounted) setState(() => _busy = false);
                            }
                          },
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: _busy || _loadingSettings ? null : _findPrinters,
                    icon: const Icon(Icons.wifi_find),
                    label: Text(
                      shopCopy(myanmar, 'Find printers', 'ပရင်တာရှာရန်'),
                    ),
                  ),
                  if (_previousHost != null && _savedHost == null) ...[
                    const SizedBox(height: 8),
                    Text(
                      shopCopy(
                        myanmar,
                        'The saved printer needs a new test.',
                        'သိမ်းထားသောပရင်တာကို ပြန်စမ်းသပ်ရန် လိုသည်။',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  if (_busy && !_bluetoothOperation) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () => setState(() => _cancelled = true),
                        child: Text(
                          shopCopy(myanmar, 'Cancel search', 'ရှာဖွေမှုရပ်ရန်'),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(_message!),
              ),
            ),
          ],
          if (_printers.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              shopCopy(myanmar, 'Printers found', 'တွေ့ရှိသောပရင်တာများ'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            for (final printer in _printers)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: const Icon(Icons.print_outlined),
                  title: Text(printer.label),
                  subtitle: Text(
                    shopCopy(
                      myanmar,
                      _savedHost == printer.host
                          ? 'Ready for receipts'
                          : 'Test before using',
                      _savedHost == printer.host
                          ? 'ပြေစာအတွက် အသင့်ဖြစ်သည်'
                          : 'မသုံးမီ စမ်းသပ်ပါ',
                    ),
                  ),
                  trailing: FilledButton(
                    onPressed: _busy
                        ? null
                        : _savedHost == printer.host
                        ? null
                        : _testedHost == printer.host
                        ? () => _useForReceipts(printer)
                        : () => _sendTest(printer),
                    child: Text(
                      shopCopy(
                        myanmar,
                        _savedHost == printer.host
                            ? 'In use'
                            : _testedHost == printer.host
                            ? 'Use for receipts'
                            : 'Test',
                        _savedHost == printer.host
                            ? 'အသုံးပြုနေသည်'
                            : _testedHost == printer.host
                            ? 'ပြေစာတွင် သုံးရန်'
                            : 'စမ်းသပ်ရန်',
                      ),
                    ),
                  ),
                ),
              ),
          ],
          if (_bluetoothService != null) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      shopCopy(
                        myanmar,
                        'Bluetooth printer (Android)',
                        'ဘလူးတုသ် ပရင်တာ (Android)',
                      ),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      shopCopy(
                        myanmar,
                        'Pair the printer in Android Settings first. Return to Shop, then scan paired printers. Shop never pairs a device automatically.',
                        'ပရင်တာကို Android ဆက်တင်တွင် ဦးစွာ တွဲပါ။ Shop သို့ ပြန်လာပြီး တွဲထားသော ပရင်တာများကို ရှာပါ။ Shop က စက်ကို အလိုအလျောက် မတွဲပါ။',
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      key: const ValueKey('shop-bluetooth-printer-scan'),
                      onPressed: _busy || _loadingSettings
                          ? null
                          : _findBluetoothPrinters,
                      icon: const Icon(Icons.bluetooth_searching),
                      label: Text(
                        shopCopy(
                          myanmar,
                          'Scan paired printers',
                          'တွဲထားသော ပရင်တာများ ရှာရန်',
                        ),
                      ),
                    ),
                    if (_previousBluetoothAddress != null &&
                        _savedBluetoothAddress == null) ...[
                      const SizedBox(height: 8),
                      Text(
                        shopCopy(
                          myanmar,
                          'Previous Bluetooth printer: ${_bluetoothName(_previousBluetoothName)}. Test it again.',
                          'ယခင် ဘလူးတုသ် ပရင်တာ: ${_bluetoothName(_previousBluetoothName)}။ ပြန်စမ်းပါ။',
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    if (_busy && _bluetoothOperation) ...[
                      const SizedBox(height: 12),
                      const LinearProgressIndicator(),
                    ],
                    if (_bluetoothPrinters.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      for (final (index, printer) in _bluetoothPrinters.indexed)
                        ListTile(
                          key: ValueKey('shop-bluetooth-printer:$index'),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.bluetooth),
                          title: Text(_bluetoothListName(printer, index)),
                          subtitle: Text(
                            shopCopy(
                              myanmar,
                              _savedBluetoothAddress == printer.address
                                  ? 'Ready for receipts'
                                  : 'Paired in Android; test before using',
                              _savedBluetoothAddress == printer.address
                                  ? 'ငွေတောင်းခံလွှာအတွက် အဆင်သင့်'
                                  : 'Android တွင် တွဲထားသည်၊ မသုံးမီ စမ်းပါ',
                            ),
                          ),
                          trailing: FilledButton(
                            onPressed: _busy
                                ? null
                                : _savedBluetoothAddress == printer.address
                                ? null
                                : () => _testAndUseBluetoothPrinter(printer),
                            child: Text(
                              shopCopy(
                                myanmar,
                                _savedBluetoothAddress == printer.address
                                    ? 'In use'
                                    : 'Test once',
                                _savedBluetoothAddress == printer.address
                                    ? 'အသုံးပြုနေသည်'
                                    : 'တစ်ကြိမ် စမ်းရန်',
                              ),
                            ),
                          ),
                        ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      shopCopy(
                        myanmar,
                        'Use the test ticket to identify the printer. A successful send alone does not prove paper printed.',
                        'စမ်းသပ်စာရွက်ဖြင့် ပရင်တာကို ခွဲခြားပါ။ ပို့မှုအောင်မြင်ရုံဖြင့် စာရွက်ထွက်သည်ဟု မဆိုနိုင်ပါ။',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Card(
            child: ExpansionTile(
              title: Text(
                shopCopy(myanmar, 'Connection help', 'ချိတ်ဆက်မှုအကူအညီ'),
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                Text(
                  shopCopy(
                    myanmar,
                    'Search runs only when you tap Find printers. It checks ESC/POS port 9100 on this private Wi-Fi. A connection does not prove that paper printed.',
                    'ပရင်တာရှာရန်ကို နှိပ်မှသာ ဤသီးသန့် Wi-Fi ရှိ ESC/POS port 9100 ကို ရှာမည်။ ချိတ်ဆက်မှုရှိခြင်းက စက္ကူထွက်လာကြောင်း မသေချာပါ။',
                  ),
                ),
                if (_previousHost != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    shopCopy(
                      myanmar,
                      'Previous printer: $_previousHost',
                      'ယခင်ပရင်တာ: $_previousHost',
                    ),
                  ),
                ],
                if (_scannedIp != null && _scannedMask != null) ...[
                  const SizedBox(height: 8),
                  Text('Wi-Fi: ${_scannedIp!} / ${_scannedMask!}'),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

T? _requirePrinterSetupTestDependency<T>(
  T? dependency, {
  required bool testOnlyAllowMissingRuntimeScope,
}) {
  if (dependency != null && !testOnlyAllowMissingRuntimeScope) {
    throw StateError('printer_setup_test_dependency_requires_test_seam');
  }
  return dependency;
}

PrinterDiscoveryService _openPrinterDiscovery(ShopRuntimeScope runtimeScope) {
  if (!runtimeScope.capabilities.networkPrinter) {
    throw StateError('shop_network_printer_unavailable');
  }
  return PrinterDiscoveryService(runtimeScope: runtimeScope);
}
