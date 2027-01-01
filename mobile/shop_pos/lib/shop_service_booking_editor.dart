import 'package:flutter/material.dart';

import 'shop_copy.dart';
import 'shop_service_booking_contract.dart';

/// Saves must be idempotent by booking ID and revalidate resource availability
/// in the owner's transaction. An unconfirmed retry uses the same payload.
typedef SaveServiceBooking = Future<void> Function(ServiceBooking booking);

/// An unconfirmed exit identifies the day to reload, never a saved booking.
class ServiceBookingEditorExit {
  const ServiceBookingEditorExit(this.booking, {required this.confirmed});
  final ServiceBooking booking;
  final bool confirmed;
}

Future<ServiceBookingEditorExit?> showShopServiceBookingEditor({
  required BuildContext context,
  required bool myanmar,
  required DateTime day,
  required List<ServiceOffering> services,
  required List<ServiceStaff> staff,
  required List<ServiceRoom> rooms,
  required List<ServiceBooking> bookings,
  required String Function() newBookingId,
  required SaveServiceBooking onSave,
}) => showDialog<ServiceBookingEditorExit>(
  context: context,
  barrierDismissible: false,
  builder: (_) => ShopServiceBookingEditor(
    myanmar: myanmar,
    day: day,
    services: services,
    staff: staff,
    rooms: rooms,
    bookings: bookings,
    newBookingId: newBookingId,
    onSave: onSave,
  ),
);

class ShopServiceBookingEditor extends StatefulWidget {
  const ShopServiceBookingEditor({
    required this.myanmar,
    required this.day,
    required this.services,
    required this.staff,
    required this.rooms,
    required this.bookings,
    required this.newBookingId,
    required this.onSave,
    super.key,
  });

  final bool myanmar;

  /// Yangon calendar date, represented by its year, month and day.
  final DateTime day;
  final List<ServiceOffering> services;
  final List<ServiceStaff> staff;
  final List<ServiceRoom> rooms;
  final List<ServiceBooking> bookings;
  final String Function() newBookingId;
  final SaveServiceBooking onSave;

  @override
  State<ShopServiceBookingEditor> createState() =>
      _ShopServiceBookingEditorState();
}

class _ShopServiceBookingEditorState extends State<ShopServiceBookingEditor> {
  late DateTime day = DateTime.utc(
    widget.day.year,
    widget.day.month,
    widget.day.day,
  );
  TimeOfDay time = const TimeOfDay(hour: 9, minute: 0);
  String? serviceId, staffId, roomId, label;
  String? error;
  ServiceBooking? submitted;
  bool saving = false;
  bool catalogChanged = false;

  String copy(String en, String my) => shopCopy(widget.myanmar, en, my);
  String digits(String value) => widget.myanmar
      ? value.replaceAllMapped(
          RegExp(r'[0-9]'),
          (m) => String.fromCharCode(0x1040 + int.parse(m[0]!)),
        )
      : value;
  String get dateLabel => digits(
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}',
  );
  String get timeLabel => digits(
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
  );

  bool get validCatalog {
    bool unique(Iterable<String> ids) {
      final seen = <String>{};
      return ids.every(
        (id) => id.trim().isNotEmpty && id.trim() == id && seen.add(id),
      );
    }

    return unique(widget.services.map((s) => s.id)) &&
        unique(widget.staff.map((s) => s.id)) &&
        unique(widget.rooms.map((s) => s.id));
  }

  Future<void> pickDate() async {
    final chosen = await showDatePicker(
      context: context,
      initialDate: DateTime(day.year, day.month, day.day),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
    );
    if (chosen != null && mounted) {
      setState(() => day = DateTime.utc(chosen.year, chosen.month, chosen.day));
    }
  }

  Future<void> pickTime() async {
    final chosen = await showTimePicker(context: context, initialTime: time);
    if (chosen != null && mounted) setState(() => time = chosen);
  }

  Future<void> save() async {
    if (saving || catalogChanged) return;
    if (submitted == null) {
      if (!validCatalog || serviceId == null || staffId == null) {
        setState(
          () => error = copy(
            'Choose a service and eligible staff member.',
            'ဝန်ဆောင်မှုနှင့် သင့်လျော်သော ဝန်ထမ်းကို ရွေးပါ။',
          ),
        );
        return;
      }
      try {
        final service = widget.services.singleWhere((s) => s.id == serviceId);
        final worker = widget.staff.singleWhere((s) => s.id == staffId);
        final room = roomId == null
            ? null
            : widget.rooms.singleWhere((r) => r.id == roomId);
        // Interpret the selected wall time in Yangon, regardless of device zone.
        final start = DateTime.utc(
          day.year,
          day.month,
          day.day,
          time.hour,
          time.minute,
        ).subtract(const Duration(hours: 6, minutes: 30));
        submitted = bookService(
          id: widget.newBookingId(),
          label: label?.trim().isEmpty == true ? null : label?.trim(),
          service: service,
          staff: worker,
          room: room,
          startsAtUtc: start,
          existing: widget.bookings,
        );
      } on Object {
        setState(
          () => error = copy(
            'This staff member or room may be unavailable. Check the time and assignment.',
            'ဝန်ထမ်း သို့မဟုတ် အခန်း မအားနိုင်ပါ။ အချိန်နှင့် တာဝန်ကို ပြန်စစ်ပါ။',
          ),
        );
        return;
      }
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.onSave(submitted!);
      if (mounted) {
        Navigator.of(context)
            .pop(ServiceBookingEditorExit(submitted!, confirmed: true));
      }
    } on ServiceBookingCatalogChanged {
      if (mounted) {
        setState(() {
          submitted = null;
          saving = false;
          catalogChanged = true;
          error = copy(
            'Service settings changed. Close this dialog, return to the previous screen, then reopen the schedule.',
            'ဝန်ဆောင်မှု ဆက်တင်များ ပြောင်းသွားပါပြီ။ ဤဝင်းဒိုးကို ပိတ်၍ ယခင်စာမျက်နှာသို့ ပြန်ပြီး ချိန်းဆိုမှုဇယားကို ပြန်ဖွင့်ပါ။',
          );
        });
      }
    } on ServiceBookingSlotUnavailable {
      if (mounted) {
        setState(() {
          submitted = null;
          saving = false;
          error = copy(
            'That time is no longer available. Choose another time or resource.',
            'ထိုအချိန်ကို မရနိုင်တော့ပါ။ အခြားအချိန် သို့မဟုတ် အရင်းအမြစ်ကို ရွေးပါ။',
          );
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          saving = false;
          error = copy(
            'Save not confirmed. Retry this booking or close and review the agenda.',
            'သိမ်းဆည်းမှု မအတည်ပြုနိုင်ပါ။ ဤချိန်းဆိုမှုကို ထပ်စမ်းပါ သို့မဟုတ် ပိတ်ပြီး စာရင်းကို စစ်ပါ။',
          );
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!validCatalog && submitted == null) {
      return AlertDialog(
        title: Text(copy('New booking', 'ချိန်းဆိုမှုအသစ်')),
        content: Text(
          copy(
            'Service settings are unavailable. Check your service catalog.',
            'ဝန်ဆောင်မှု ဆက်တင်များကို မရနိုင်ပါ။ စာရင်းကို စစ်ပါ။',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(copy('Close', 'ပိတ်ရန်')),
          ),
        ],
      );
    }
    final services = widget.services.where((s) => s.active).toList();
    final workers = widget.staff
        .where((s) => s.active && s.serviceIds.contains(serviceId))
        .toList();
    final rooms = widget.rooms.where((r) => r.active).toList();
    final editable =
        submitted == null && !saving && !catalogChanged && validCatalog;
    return PopScope(
      canPop: !saving && submitted == null,
      child: AlertDialog(
        title: Text(copy('New booking', 'ချိန်းဆိုမှုအသစ်')),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!validCatalog || services.isEmpty)
                  Text(
                    copy(
                      'Service settings are unavailable. Check your service catalog.',
                      'ဝန်ဆောင်မှု ဆက်တင်များကို မရနိုင်ပါ။ စာရင်းကို စစ်ပါ။',
                    ),
                  ),
                TextFormField(
                  key: const ValueKey('service-booking-label'),
                  initialValue: label,
                  enabled: editable,
                  maxLength: 48,
                  decoration: InputDecoration(
                    labelText: copy(
                      'Booking label (optional)',
                      'ချိန်းဆိုမှုအမည် (မလိုအပ်လျှင် ချန်ထားနိုင်သည်)',
                    ),
                    helperText: copy(
                      'Use a short reference.',
                      'အတိုချုံး မှတ်သားရန် ထည့်ပါ။',
                    ),
                  ),
                  onChanged: (value) => label = value,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const ValueKey('service-booking-service'),
                  initialValue: serviceId,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: copy('Service', 'ဝန်ဆောင်မှု'),
                  ),
                  items: [
                    for (final s in services)
                      DropdownMenuItem(
                        value: s.id,
                        child: Text(s.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: !editable
                      ? null
                      : (value) => setState(() {
                          serviceId = value;
                          staffId = null;
                          error = null;
                        }),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey('service-booking-staff-$serviceId'),
                  initialValue: staffId,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: copy('Eligible staff', 'သင့်လျော်သော ဝန်ထမ်း'),
                  ),
                  items: [
                    for (final s in workers)
                      DropdownMenuItem(
                        value: s.id,
                        child: Text(s.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: !editable || serviceId == null
                      ? null
                      : (value) => setState(() {
                          staffId = value;
                          error = null;
                        }),
                ),
                if (serviceId != null && workers.isEmpty)
                  Text(
                    copy(
                      'No eligible staff for this service.',
                      'ဤဝန်ဆောင်မှုအတွက် သင့်လျော်သော ဝန်ထမ်းမရှိပါ။',
                    ),
                  ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const ValueKey('service-booking-room'),
                  initialValue: roomId ?? '',
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: copy('Room (optional)', 'အခန်း (မဖြစ်မနေ မလို)'),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: '',
                      child: Text(copy('No room', 'အခန်းမရွေးပါ')),
                    ),
                    for (final r in rooms)
                      DropdownMenuItem(
                        value: r.id,
                        child: Text(r.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: !editable
                      ? null
                      : (value) => setState(() {
                          roomId = value == '' ? null : value;
                          error = null;
                        }),
                ),
                const SizedBox(height: 12),
                Text(copy('Yangon time', 'ရန်ကုန်အချိန်')),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: editable ? pickDate : null,
                      icon: const Icon(Icons.calendar_today_outlined),
                      label: Text(dateLabel),
                    ),
                    OutlinedButton.icon(
                      onPressed: editable ? pickTime : null,
                      icon: const Icon(Icons.schedule),
                      label: Text(timeLabel),
                    ),
                  ],
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving
                ? null
                : () => Navigator.of(context).pop(
                    submitted == null
                        ? null
                        : ServiceBookingEditorExit(
                            submitted!,
                            confirmed: false,
                          ),
                  ),
            child: Text(
              catalogChanged
                  ? copy('Close', 'ပိတ်ရန်')
                  : submitted == null
                  ? copy('Cancel', 'ပယ်ဖျက်ရန်')
                  : copy('Close and review', 'ပိတ်ပြီး စစ်ဆေးရန်'),
            ),
          ),
          FilledButton(
            onPressed: saving || !validCatalog || catalogChanged ? null : save,
            child: Text(
              saving
                  ? copy('Saving…', 'သိမ်းနေသည်…')
                  : submitted == null
                  ? copy('Save booking', 'ချိန်းဆိုမှု သိမ်းရန်')
                  : copy('Retry same booking', 'ဤချိန်းဆိုမှု ထပ်စမ်းရန်'),
            ),
          ),
        ],
      ),
    );
  }
}
