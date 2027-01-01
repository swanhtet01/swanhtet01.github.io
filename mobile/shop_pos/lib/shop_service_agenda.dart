import 'package:flutter/material.dart';

import 'shop_copy.dart';
import 'shop_service_booking_contract.dart';

// Myanmar has a fixed UTC+06:30 offset. Keep stored instants in UTC.
DateTime _yangon(DateTime utc) =>
    utc.toUtc().add(const Duration(hours: 6, minutes: 30));
DateTime _day(DateTime wall) => DateTime.utc(wall.year, wall.month, wall.day);

/// Controlled agenda. The owner persists each action before supplying new state.
/// It never infers payment or changes a booking from a display-only gesture.
class ShopServiceAgenda extends StatefulWidget {
  const ShopServiceAgenda({
    required this.bookings,
    required this.myanmar,
    required this.onCheckIn,
    required this.onCharge,
    required this.onViewSale,
    required this.onCancel,
    this.onUndoCheckIn,
    this.onReschedule,
    this.nowUtc,
    this.initialDay,
    this.busyBookingId,
    this.onNewBooking,
    this.onDayChanged,
    super.key,
  });

  final List<ServiceBooking> bookings;
  final bool myanmar;
  final DateTime? nowUtc;
  final DateTime? initialDay;
  final String? busyBookingId;
  final ValueChanged<DateTime>? onNewBooking;
  final ValueChanged<DateTime>? onDayChanged;
  final ValueChanged<ServiceBooking> onCheckIn, onCancel;
  final ValueChanged<ServiceBooking>? onUndoCheckIn;
  final ValueChanged<ServiceBooking>? onReschedule;
  final ValueChanged<ServiceBooking>? onCharge, onViewSale;

  @override
  State<ShopServiceAgenda> createState() => _ShopServiceAgendaState();
}

class _ShopServiceAgendaState extends State<ShopServiceAgenda> {
  late DateTime selectedDay =
      widget.initialDay ?? _day(_yangon(widget.nowUtc ?? DateTime.now()));

  @override
  void didUpdateWidget(covariant ShopServiceAgenda oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialDay != null &&
        widget.initialDay != oldWidget.initialDay) {
      selectedDay = widget.initialDay!;
    }
  }

  String copy(String en, String my) => shopCopy(widget.myanmar, en, my);
  String number(int n, [int width = 1]) {
    final digits = n.toString().padLeft(width, '0');
    return widget.myanmar
        ? String.fromCharCodes(digits.codeUnits.map((c) => c - 0x30 + 0x1040))
        : digits;
  }

  String date(DateTime day) =>
      '${number(day.year, 4)}-${number(day.month, 2)}-${number(day.day, 2)}';
  String time(DateTime utc) {
    final local = _yangon(utc);
    return '${number(local.hour, 2)}:${number(local.minute, 2)}';
  }

  void changeDay(int offset) {
    final next = selectedDay.add(Duration(days: offset));
    setState(() => selectedDay = next);
    widget.onDayChanged?.call(next);
  }

  Future<void> cancel(ServiceBooking booking) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(copy('Cancel booking?', 'ချိန်းဆိုမှုကို ပယ်ဖျက်မလား။')),
        content: Text('${booking.serviceName} · ${booking.id}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(copy('Keep booking', 'ချိန်းဆိုမှုကို ထားမည်')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(copy('Cancel booking', 'ပယ်ဖျက်မည်')),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true && widget.busyBookingId == null) {
      widget.onCancel(booking);
    }
  }

  Future<void> undoCheckIn(ServiceBooking booking) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          copy('Undo check-in?', 'ရောက်ရှိမှု မှတ်တမ်းကို ပြန်ပြင်မလား။'),
        ),
        content: Text(
          copy(
            'Return this unpaid booking to Booked so it can be moved or cancelled.',
            'ငွေမရှင်းရသေးသော ချိန်းဆိုမှုကို ပြန်ရွှေ့ရန် သို့မဟုတ် ပယ်ဖျက်ရန် မူလအဆင့်သို့ ပြန်ထားပါမည်။',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(copy('Keep checked in', 'ရောက်ရှိပြီးအဖြစ် ထားမည်')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(copy('Undo check-in', 'ရောက်ရှိမှုကို ပြန်ပြင်ရန်')),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true && widget.busyBookingId == null) {
      widget.onUndoCheckIn?.call(booking);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bookings =
        widget.bookings
            .where(
              (b) =>
                  _yangon(b.startsAtUtc)
                      .isBefore(selectedDay.add(const Duration(days: 1))) &&
                  _yangon(b.endsAtUtc).isAfter(selectedDay),
            )
            .toList()
          ..sort((a, b) {
            final byTime = a.startsAtUtc.compareTo(b.startsAtUtc);
            return byTime != 0 ? byTime : a.id.compareTo(b.id);
          });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: copy('Previous day', 'ယခင်နေ့'),
              onPressed: () => changeDay(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                date(selectedDay),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              tooltip: copy('Next day', 'နောက်နေ့'),
              onPressed: () => changeDay(1),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        Text(
          copy('Yangon time', 'ရန်ကုန်အချိန်'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (widget.onNewBooking != null)
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: widget.busyBookingId == null
                  ? () => widget.onNewBooking!(selectedDay)
                  : null,
              icon: const Icon(Icons.add),
              label: Text(copy('New booking', 'ချိန်းဆိုမှုအသစ်')),
            ),
          ),
        const SizedBox(height: 12),
        Expanded(
          child: bookings.isEmpty
              ? Center(
                  child: Text(
                    copy(
                      'No bookings for this day',
                      'ဤနေ့အတွက် ချိန်းဆိုမှုမရှိပါ',
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: bookings.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) =>
                      _bookingCard(bookings[index]),
                ),
        ),
      ],
    );
  }

  Widget _bookingCard(ServiceBooking b) {
    final (status, action, callback) = switch (b.status) {
      ServiceBookingStatus.booked => (
        copy('Booked', 'ချိန်းထားသည်'),
        copy('Check in', 'ရောက်ရှိကြောင်း မှတ်ရန်'),
        widget.onCheckIn,
      ),
      ServiceBookingStatus.checkedIn => (
        copy('Checked in', 'ရောက်ရှိပြီ'),
        copy('Charge', 'ငွေရှင်းရန်'),
        widget.onCharge,
      ),
      ServiceBookingStatus.completed => (
        copy('Completed', 'ပြီးစီးပြီ'),
        copy('View sale', 'အရောင်းကြည့်ရန်'),
        widget.onViewSale,
      ),
      ServiceBookingStatus.cancelled => (
        copy('Cancelled', 'ပယ်ဖျက်ပြီ'),
        '',
        null,
      ),
    };
    final enabled = widget.busyBookingId == null;
    final startDay = _day(_yangon(b.startsAtUtc));
    final startDate = startDay == selectedDay ? '' : '${date(startDay)} · ';
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(
                  '$startDate${time(b.startsAtUtc)}–${time(b.endsAtUtc)}${_day(_yangon(b.startsAtUtc)) == _day(_yangon(b.endsAtUtc)) ? '' : ' · ${date(_day(_yangon(b.endsAtUtc)))}'}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(status, style: Theme.of(context).textTheme.labelLarge),
              ],
            ),
            const SizedBox(height: 6),
            Text(b.serviceName, style: Theme.of(context).textTheme.titleLarge),
            if (b.label != null) Text(b.label!),
            Text('${copy('Staff', 'ဝန်ထမ်း')}: ${b.staffName}'),
            if (b.roomName != null)
              Text('${copy('Room', 'အခန်း')}: ${b.roomName}'),
            Text(
              '${copy('Booking', 'ချိန်းဆိုမှု')}: ${b.id}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (b.status == ServiceBookingStatus.checkedIn &&
                    callback == null)
                  Text(copy('Checkout unavailable', 'ငွေရှင်းရန် မရနိုင်ပါ')),
                if (callback != null)
                  FilledButton(
                    onPressed: enabled ? () => callback(b) : null,
                    child: Text(action),
                  ),
                if (b.status == ServiceBookingStatus.checkedIn &&
                    widget.onUndoCheckIn != null)
                  TextButton(
                    onPressed: enabled ? () => undoCheckIn(b) : null,
                    child: Text(
                      copy('Undo check-in', 'ရောက်ရှိမှုကို ပြန်ပြင်ရန်'),
                    ),
                  ),
                if (b.status == ServiceBookingStatus.booked)
                  if (widget.onReschedule != null)
                    TextButton(
                      onPressed: enabled ? () => widget.onReschedule!(b) : null,
                      child: Text(copy('Reschedule', 'အချိန်ပြောင်းရန်')),
                    ),
                if (b.status == ServiceBookingStatus.booked)
                  TextButton(
                    onPressed: enabled ? () => cancel(b) : null,
                    child: Text(copy('Cancel', 'ပယ်ဖျက်ရန်')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
