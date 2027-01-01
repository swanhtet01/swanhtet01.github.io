import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'printer_services.dart';
import 'recent_sales_screen.dart';
import 'shop_copy.dart';
import 'shop_runtime_scope.dart';
import 'shop_service_agenda.dart';
import 'shop_service_booking_contract.dart';
import 'shop_service_booking_editor.dart';
import 'shop_service_booking_store.dart';
import 'shop_service_cash_store.dart';
import 'shop_database.dart';

/// Local Service workspace. The host supplies its configured catalog and the
/// exact-booking checkout/receipt handlers. No payment is inferred here.
int? _parseCashTender(String value) {
  final input = value.trim();
  if (!RegExp(r'^(?:[0-9၀-၉]+|[0-9၀-၉]{1,3}(?:,[0-9၀-၉]{3})+)$')
      .hasMatch(input)) {
    return null;
  }
  return parseShopMmkInput(input.replaceAll(',', ''), maximum: 200000000000000);
}

/// Routes saved Service receipts through the same verified printer session and
/// serialization lock as retail receipts.
class ShopServiceReceiptAccess {
  const ShopServiceReceiptAccess({
    required this.coordinator,
    required this.runtimeScope,
    required this.testOnlyAllowMissingRuntimeScope,
  });

  final SavedReceiptPrintCoordinator coordinator;
  final ShopRuntimeScope? runtimeScope;
  final bool testOnlyAllowMissingRuntimeScope;

  Future<void> open(
    BuildContext context,
    ShopDatabase database,
    ShopSaleReceipt receipt, {
    required bool myanmar,
  }) async {
    if (!coordinator.isBoundTo(database) || !receipt.isService) {
      throw StateError('Service receipt printer context mismatch.');
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RecentSalesScreen(
          database: database,
          myanmar: myanmar,
          savedReceiptPrintCoordinator: coordinator,
          runtimeScope: runtimeScope,
          testOnlyAllowMissingRuntimeScope: testOnlyAllowMissingRuntimeScope,
          savedReceiptToOpen: receipt,
          savedReceiptRequest: 1,
        ),
      ),
    );
  }
}

class ShopServiceWorkspace extends StatefulWidget {
  const ShopServiceWorkspace({
    required this.store,
    required this.services,
    required this.staff,
    required this.rooms,
    required this.myanmar,
    this.catalogRevision,
    this.receiptAccess,
    this.onCharge,
    this.onViewSale,
    this.nowUtc,
    super.key,
  });

  final ShopServiceBookingStore store;
  final List<ServiceOffering> services;
  final List<ServiceStaff> staff;
  final List<ServiceRoom> rooms;
  final bool myanmar;
  final int? catalogRevision;
  final ShopServiceReceiptAccess? receiptAccess;
  final DateTime? nowUtc;
  final Future<void> Function(ServiceBooking)? onCharge, onViewSale;

  @override
  State<ShopServiceWorkspace> createState() => _ShopServiceWorkspaceState();
}

class _ShopServiceWorkspaceState extends State<ShopServiceWorkspace> {
  late DateTime day = _yangonDay(widget.nowUtc ?? DateTime.now().toUtc());
  List<ServiceBooking> bookings = const [];
  String? busy, error;
  bool loading = true;
  bool loadFailed = false;
  int request = 0;

  static DateTime _yangonDay(DateTime utc) {
    final local = utc.toUtc().add(const Duration(hours: 6, minutes: 30));
    return DateTime.utc(local.year, local.month, local.day);
  }

  String copy(String en, String my) => shopCopy(widget.myanmar, en, my);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final current = ++request;
    try {
      final result = await widget.store.forDay(day);
      if (!mounted || current != request) return;
      setState(() {
        bookings = result;
        loading = false;
        loadFailed = false;
        error = null;
      });
    } on Object {
      if (!mounted || current != request) return;
      setState(() {
        bookings = const [];
        loading = false;
        loadFailed = true;
        error = copy(
          'Bookings could not be loaded.',
          'ချိန်းဆိုမှုများကို မဖွင့်နိုင်ပါ။',
        );
      });
    }
  }

  void _changeDay(DateTime next) {
    setState(() {
      day = next;
      bookings = const [];
      loading = true;
      error = null;
    });
    _load();
  }

  Future<void> _action(
    ServiceBooking booking,
    Future<void> Function(ServiceBooking) action,
  ) async {
    if (busy != null) return;
    setState(() => busy = booking.id);
    try {
      final current = await widget.store.read(booking.id);
      if (current == null) throw StateError('Booking missing.');
      await action(current);
      if (mounted) await _load();
    } on ServiceBookingMoveConflict {
      if (mounted) {
        setState(
          () => error = copy(
            'Time unavailable or booking changed. Refresh and choose another time.',
            'အချိန်မရနိုင်ပါ သို့မဟုတ် ချိန်းဆိုမှု ပြောင်းသွားပါသည်။ ပြန်ဖွင့်ပြီး အချိန်အသစ် ရွေးပါ။',
          ),
        );
      }
    } on Object {
      if (mounted) {
        setState(
          () => error = copy(
            'Action could not be confirmed. Refresh before retrying.',
            'လုပ်ဆောင်မှုကို အတည်မပြုနိုင်ပါ။ ထပ်မလုပ်မီ ပြန်ဖွင့်ပါ။',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  Future<void> _showReceipt(
    ServiceBooking booking,
    ShopSaleReceipt receipt,
  ) async {
    if (!mounted) return;
    final openOptions = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(copy('Saved receipt', 'သိမ်းထားသော ပြေစာ')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                booking.serviceName,
                style: Theme.of(dialogContext).textTheme.titleLarge,
              ),
              if (booking.label != null) Text(booking.label!),
              Text('${copy('Staff', 'ဝန်ထမ်း')}: ${booking.staffName}'),
              if (booking.roomName != null)
                Text('${copy('Room', 'အခန်း')}: ${booking.roomName!}'),
              Text('${copy('Booking', 'ချိန်းဆိုမှု')}: ${booking.id}'),
              const Divider(),
              Text('${copy('Receipt ID', 'ပြေစာ ID')}: ${receipt.id}'),
              Text(
                '${copy('Total', 'စုစုပေါင်း')}: ${shopMmk(receipt.totalMmk, myanmar: widget.myanmar)}',
              ),
              if (receipt.cashTenderedMmk != null) ...[
                Text(
                  '${copy('Cash received', 'လက်ခံငွေ')}: ${shopMmk(receipt.cashTenderedMmk!, myanmar: widget.myanmar)}',
                ),
                Text(
                  '${copy('Change', 'ပြန်အမ်းငွေ')}: ${shopMmk(receipt.cashChangeMmk!, myanmar: widget.myanmar)}',
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (widget.receiptAccess != null)
            TextButton(
              key: const ValueKey('shop-service-receipt-options'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(copy('Receipt options', 'ပြေစာ ရွေးချယ်မှုများ')),
            ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(copy('Close', 'ပိတ်ရန်')),
          ),
        ],
      ),
    );
    final access = widget.receiptAccess;
    if (openOptions == true && mounted && access != null) {
      await access.open(
        context,
        widget.store.database,
        receipt,
        myanmar: widget.myanmar,
      );
    }
  }

  Future<void> _chargeCash(ServiceBooking booking) async {
    int? amount = booking.priceMmk;
    final tender = await showDialog<int>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) {
          final valid = amount != null && amount! >= booking.priceMmk;
          return AlertDialog(
            title: Text(copy('Receive cash', 'ငွေသားလက်ခံရန်')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    booking.serviceName,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (booking.label != null) Text(booking.label!),
                  Text('${copy('Staff', 'ဝန်ထမ်း')}: ${booking.staffName}'),
                  if (booking.roomName != null)
                    Text('${copy('Room', 'အခန်း')}: ${booking.roomName!}'),
                  Text('${copy('Booking', 'ချိန်းဆိုမှု')}: ${booking.id}'),
                  Text(
                    '${copy('Total', 'စုစုပေါင်း')}: ${shopMmk(booking.priceMmk, myanmar: widget.myanmar)}',
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    initialValue: booking.priceMmk.toString(),
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: copy('Cash received', 'လက်ခံငွေ'),
                    ),
                    onChanged: (value) => update(() {
                      amount = _parseCashTender(value);
                    }),
                  ),
                  const SizedBox(height: 8),
                  if (valid)
                    Text(
                      '${copy('Change', 'ပြန်အမ်းငွေ')}: ${shopMmk(amount! - booking.priceMmk, myanmar: widget.myanmar)}',
                    )
                  else
                    Text(
                      copy(
                        'Enter at least the total.',
                        'စုစုပေါင်းထက် မနည်းသောငွေကို ထည့်ပါ။',
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(copy('Cancel', 'ပယ်ဖျက်ရန်')),
              ),
              FilledButton(
                onPressed: valid
                    ? () => Navigator.of(dialogContext).pop(amount)
                    : null,
                child: Text(
                  copy('Confirm cash received', 'လက်ခံငွေ အတည်ပြုရန်'),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (tender == null || !mounted) return;
    final receipt = await ShopServiceCashStore(widget.store.database)
        .completeCash(
          bookingId: booking.id,
          operationId: const Uuid().v4(),
          cashTenderedMmk: tender,
        );
    if (mounted) await _showReceipt(booking, receipt);
  }

  Future<void> _viewCashReceipt(ServiceBooking booking) async {
    final id = booking.saleId;
    if (id == null) throw StateError('Saved receipt unavailable.');
    final receipt = await widget.store.database.readSavedSaleReceipt(id);
    if (receipt == null) throw StateError('Saved receipt unavailable.');
    if (mounted) await _showReceipt(booking, receipt);
  }

  Future<void> _newBooking(DateTime selectedDay) async {
    if (busy != null) return;
    final result = await showShopServiceBookingEditor(
      context: context,
      myanmar: widget.myanmar,
      day: selectedDay,
      services: widget.services,
      staff: widget.staff,
      rooms: widget.rooms,
      bookings: bookings,
      newBookingId: () => const Uuid().v4(),
      onSave: (booking) async {
        await widget.store.create(
          booking,
          catalogRevision: widget.catalogRevision,
        );
      },
    );
    if (!mounted || result == null) return;
    // An unconfirmed exit is only a navigation hint. Reload the
    // selected day from storage before showing any booking as saved.
    final bookingDay = _yangonDay(result.booking.startsAtUtc);
    if (bookingDay != day) {
      setState(() {
        day = bookingDay;
        bookings = const [];
        loading = true;
        error = null;
      });
    }
    await _load();
  }

  Future<void> _reschedule(ServiceBooking booking) async {
    final wall = booking.startsAtUtc.add(const Duration(hours: 6, minutes: 30));
    if (wall.year < 2000 || wall.year > 2100) {
      throw ServiceBookingMoveConflict(
        'Booking date is outside the supported range.',
      );
    }
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime(wall.year, wall.month, wall.day),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
      helpText: copy('Choose a Yangon date', 'ရန်ကုန်ရက်စွဲ ရွေးပါ'),
    );
    if (!mounted || date == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: wall.hour, minute: wall.minute),
      helpText: copy('Choose a Yangon time', 'ရန်ကုန်အချိန် ရွေးပါ'),
    );
    if (!mounted || time == null) return;
    final selected = DateTime.utc(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    final start = selected.subtract(const Duration(hours: 6, minutes: 30));
    if (start == booking.startsAtUtc) return;
    final rawLabel =
        '${selected.year.toString().padLeft(4, '0')}-'
        '${selected.month.toString().padLeft(2, '0')}-${selected.day.toString().padLeft(2, '0')} '
        '${selected.hour.toString().padLeft(2, '0')}:${selected.minute.toString().padLeft(2, '0')}';
    final label = widget.myanmar
        ? rawLabel.replaceAllMapped(
            RegExp(r'[0-9]'),
            (m) => String.fromCharCode(0x1040 + int.parse(m[0]!)),
          )
        : rawLabel;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(copy('Reschedule booking?', 'ချိန်းဆိုချိန် ပြောင်းမလား။')),
        content: Text(
          '${booking.label ?? booking.serviceName}\n'
          '${booking.staffName}${booking.roomName == null ? '' : ' · ${booking.roomName}'}\n'
          '$label · ${copy('Yangon', 'ရန်ကုန်')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(copy('Cancel', 'မလုပ်တော့ပါ')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(copy('Reschedule', 'အချိန်ပြောင်းရန်')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.store.reschedule(expected: booking, startsAtUtc: start);
      if (!mounted) return;
      setState(() => day = _yangonDay(start));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            copy('Booking rescheduled.', 'ချိန်းဆိုချိန် ပြောင်းပြီးပါပြီ။'),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(copy('Service bookings', 'ဝန်ဆောင်မှုချိန်းဆိုမှုများ')),
    ),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            if (error != null)
              Row(
                children: [
                  Expanded(child: Text(error!)),
                  TextButton(
                    onPressed: () {
                      setState(() => loading = true);
                      _load();
                    },
                    child: Text(copy('Refresh', 'ပြန်ဖွင့်ရန်')),
                  ),
                ],
              ),
            if (loading)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (loadFailed)
              const Spacer()
            else
              Expanded(
                child: ShopServiceAgenda(
                  key: const ValueKey('service-agenda'),
                  myanmar: widget.myanmar,
                  nowUtc: widget.nowUtc,
                  initialDay: day,
                  bookings: bookings,
                  busyBookingId: busy,
                  onDayChanged: _changeDay,
                  onNewBooking: _newBooking,
                  onCheckIn: (b) => _action(b, (current) async {
                    await widget.store.checkIn(current.id);
                  }),
                  onCancel: (b) => _action(b, (current) async {
                    await widget.store.cancel(current.id);
                  }),
                  onUndoCheckIn: (b) => _action(b, (current) async {
                    await widget.store.undoCheckIn(current.id);
                  }),
                  onReschedule: (b) =>
                      _action(b, (current) => _reschedule(current)),
                  onCharge: (b) => _action(b, (current) async {
                    if (current.status != ServiceBookingStatus.checkedIn) {
                      throw StateError('Booking is not checked in.');
                    }
                    await (widget.onCharge ?? _chargeCash)(current);
                  }),
                  onViewSale: (b) => _action(b, (current) async {
                    if (current.status != ServiceBookingStatus.completed ||
                        current.saleId == null) {
                      throw StateError('Saved sale is unavailable.');
                    }
                    await (widget.onViewSale ?? _viewCashReceipt)(current);
                  }),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
