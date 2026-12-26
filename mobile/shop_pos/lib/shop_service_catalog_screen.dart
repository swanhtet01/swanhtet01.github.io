import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'shop_copy.dart';
import 'shop_service_booking_contract.dart';
import 'shop_service_booking_store.dart';
import 'shop_service_catalog.dart';
import 'shop_service_starter.dart';
import 'shop_service_workspace.dart';

/// Local owner setup. Saves use the revision read by this screen.
class ShopServiceCatalogScreen extends StatefulWidget {
  const ShopServiceCatalogScreen({
    required this.store,
    required this.myanmar,
    this.receiptAccess,
    super.key,
  });
  final ShopServiceBookingStore store;
  final bool myanmar;
  final ShopServiceReceiptAccess? receiptAccess;

  @override
  State<ShopServiceCatalogScreen> createState() =>
      _ShopServiceCatalogScreenState();
}

class _ShopServiceCatalogScreenState extends State<ShopServiceCatalogScreen> {
  StoredServiceCatalog? saved;
  bool busy = true;
  String? error;
  String copy(String en, String my) => shopCopy(widget.myanmar, en, my);

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final result = await widget.store.readCatalog();
      if (mounted) {
        setState(() {
          saved = result;
          busy = false;
          error = null;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          saved = null;
          busy = false;
          error = copy(
            'Service setup is unavailable on this workspace.',
            'ဤလုပ်ငန်းနေရာတွင် ဝန်ဆောင်မှုသတ်မှတ်၍ မရပါ။',
          );
        });
      }
    }
  }

  Future<void> save(ShopServiceCatalog next) async {
    final revision = saved?.revision;
    if (revision == null || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.store.saveCatalog(
        next,
        expectedRevision: revision,
      );
      if (mounted) {
        setState(() {
          saved = result;
          busy = false;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          busy = false;
          error = copy(
            'Could not save. Refresh before trying again.',
            'မသိမ်းနိုင်ပါ။ ထပ်မလုပ်မီ ပြန်ဖွင့်ပါ။',
          );
        });
      }
    }
  }

  Future<void> edit(String kind, [Object? original]) async {
    final catalog = saved!.catalog;
    final result = await showDialog<Object>(
      context: context,
      builder: (_) => _CatalogDetailsDialog(
        kind: kind,
        original: original,
        services: catalog.services,
        myanmar: widget.myanmar,
      ),
    );
    if (!mounted || result == null) return;
    await save(
      ShopServiceCatalog(
        services: result is ServiceOffering
            ? [...catalog.services.where((s) => s.id != result.id), result]
            : catalog.services,
        staff: result is ServiceStaff
            ? [...catalog.staff.where((s) => s.id != result.id), result]
            : catalog.staff,
        rooms: result is ServiceRoom
            ? [...catalog.rooms.where((r) => r.id != result.id), result]
            : catalog.rooms,
      ),
    );
  }

  Future<void> openStarter() async {
    final initial = saved;
    if (busy ||
        initial == null ||
        initial.catalog.services.isNotEmpty ||
        initial.catalog.staff.isNotEmpty ||
        initial.catalog.rooms.isNotEmpty) {
      return;
    }
    final result = await showDialog<ShopServiceCatalog>(
      context: context,
      builder: (_) => _ServiceStarterDialog(myanmar: widget.myanmar),
    );
    if (!mounted || result == null) return;
    if (saved?.revision != initial.revision) {
      setState(
        () => error = copy(
          'Setup changed. Refresh before saving.',
          'သတ်မှတ်ချက် ပြောင်းလဲသွားသည်။ မသိမ်းမီ ပြန်ဖွင့်ပါ။',
        ),
      );
      return;
    }
    await save(result);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = saved?.catalog;
    final canOpenSchedule =
        catalog != null &&
        catalog.services.any(
          (service) =>
              service.active &&
              catalog.staff.any(
                (staff) =>
                    staff.active && staff.serviceIds.contains(service.id),
              ),
        );
    return Scaffold(
      appBar: AppBar(
        title: Text(copy('Service setup', 'ဝန်ဆောင်မှု သတ်မှတ်ရန်')),
      ),
      body: busy
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (error != null) ...[
                  Text(error!),
                  TextButton(
                    onPressed: () {
                      setState(() => busy = true);
                      load();
                    },
                    child: Text(copy('Refresh', 'ပြန်ဖွင့်ရန်')),
                  ),
                ],
                if (catalog != null) ...[
                  if (catalog.services.isEmpty &&
                      catalog.staff.isEmpty &&
                      catalog.rooms.isEmpty) ...[
                    OutlinedButton.icon(
                      onPressed: openStarter,
                      icon: const Icon(Icons.playlist_add_outlined),
                      label: Text(
                        copy('Start from a preset', 'နမူနာဖြင့် စတင်ရန်'),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  FilledButton.icon(
                    onPressed: canOpenSchedule
                        ? () async {
                            await Navigator.of(context).push<void>(
                              MaterialPageRoute<void>(
                                builder: (_) => ShopServiceWorkspace(
                                  store: widget.store,
                                  receiptAccess: widget.receiptAccess,
                                  myanmar: widget.myanmar,
                                  catalogRevision: saved!.revision,
                                  services: catalog.services,
                                  staff: catalog.staff,
                                  rooms: catalog.rooms,
                                ),
                              ),
                            );
                            if (!mounted) return;
                            setState(() => busy = true);
                            await load();
                          }
                        : null,
                    icon: const Icon(Icons.calendar_today_outlined),
                    label: Text(
                      copy('Open schedule', 'ချိန်းဆိုမှုဇယား ဖွင့်ရန်'),
                    ),
                  ),
                  if (!canOpenSchedule) ...[
                    const SizedBox(height: 8),
                    Text(
                      copy(
                        'Activate a service and assign an active staff member to it before opening the schedule.',
                        'အချိန်ဇယား ဖွင့်ရန် ဖွင့်ထားသော ဝန်ဆောင်မှုတစ်ခုကို တက်ကြွသော ဝန်ထမ်းတစ်ဦးနှင့် ချိတ်ဆက်ပါ။',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 16),
                  heading(
                    copy('Services', 'ဝန်ဆောင်မှုများ'),
                    'service',
                    copy('Add service', 'ဝန်ဆောင်မှုထည့်ရန်'),
                  ),
                  for (final s in catalog.services)
                    ListTile(
                      title: Text(s.name),
                      subtitle: Text(
                        '${shopNumber(s.durationMinutes, myanmar: widget.myanmar)} · ${shopMmk(s.priceMmk, myanmar: widget.myanmar)}${s.active ? '' : ' · ${copy('Inactive', 'ပိတ်ထားသည်')}'}',
                      ),
                      onTap: () => edit('service', s),
                    ),
                  const Divider(),
                  heading(
                    copy('Staff', 'ဝန်ထမ်းများ'),
                    'staff',
                    copy('Add staff', 'ဝန်ထမ်းထည့်ရန်'),
                  ),
                  for (final s in catalog.staff)
                    ListTile(
                      title: Text(s.name),
                      subtitle: Text(
                        s.serviceIds
                            .map(
                              (id) => catalog.services
                                  .firstWhere((v) => v.id == id)
                                  .name,
                            )
                            .join(', '),
                      ),
                      onTap: () => edit('staff', s),
                    ),
                  const Divider(),
                  heading(
                    copy('Rooms', 'အခန်းများ'),
                    'room',
                    copy('Add room', 'အခန်းထည့်ရန်'),
                  ),
                  for (final r in catalog.rooms)
                    ListTile(title: Text(r.name), onTap: () => edit('room', r)),
                ],
              ],
            ),
    );
  }

  Widget heading(String title, String kind, String label) => Row(
    children: [
      Expanded(
        child: Text(title, style: Theme.of(context).textTheme.titleLarge),
      ),
      TextButton.icon(
        onPressed: () => edit(kind),
        icon: const Icon(Icons.add),
        label: Text(label),
      ),
    ],
  );
}

class _CatalogDetailsDialog extends StatefulWidget {
  const _CatalogDetailsDialog({
    required this.kind,
    required this.services,
    required this.myanmar,
    this.original,
  });
  final String kind;
  final List<ServiceOffering> services;
  final bool myanmar;
  final Object? original;
  @override
  State<_CatalogDetailsDialog> createState() => _CatalogDetailsDialogState();
}

class _CatalogDetailsDialogState extends State<_CatalogDetailsDialog> {
  late final String id = switch (widget.original) {
    ServiceOffering s => s.id,
    ServiceStaff s => s.id,
    ServiceRoom r => r.id,
    _ => const Uuid().v4(),
  };
  late final name = TextEditingController(
    text: switch (widget.original) {
      ServiceOffering s => s.name,
      ServiceStaff s => s.name,
      ServiceRoom r => r.name,
      _ => '',
    },
  );
  String inputNumber(int value) =>
      shopNumber(value, myanmar: widget.myanmar).replaceAll(',', '');
  late final minutes = TextEditingController(
    text: inputNumber(
      widget.original is ServiceOffering
          ? (widget.original as ServiceOffering).durationMinutes
          : 30,
    ),
  );
  late final price = TextEditingController(
    text: widget.original is ServiceOffering
        ? inputNumber((widget.original as ServiceOffering).priceMmk)
        : '',
  );
  late final Set<String> ids = widget.original is ServiceStaff
      ? Set.of((widget.original as ServiceStaff).serviceIds)
      : {};
  late bool active = switch (widget.original) {
    ServiceOffering s => s.active,
    ServiceStaff s => s.active,
    ServiceRoom r => r.active,
    _ => true,
  };
  String? error;
  String copy(String en, String my) => shopCopy(widget.myanmar, en, my);

  @override
  void dispose() {
    name.dispose();
    minutes.dispose();
    price.dispose();
    super.dispose();
  }

  void submit() {
    final n = name.text.trim();
    final m = parseShopMmkInput(minutes.text, maximum: 1440),
        p = parseShopMmkInput(price.text, maximum: 2000000000);
    if (n.isEmpty ||
        n.length > 160 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(n) ||
        (widget.kind == 'service' &&
            (m == null ||
                m < 1 ||
                m > 1440 ||
                p == null ||
                p < 0 ||
                p > 2000000000))) {
      setState(
        () => error = copy(
          'Enter a valid name, duration and price.',
          'မှန်ကန်သော အမည်၊ ကြာချိန်နှင့် ဈေးနှုန်းကို ထည့်ပါ။',
        ),
      );
      return;
    }
    final Object result = switch (widget.kind) {
      'service' => ServiceOffering(
        id: id,
        name: n,
        durationMinutes: m!,
        priceMmk: p!,
        active: active,
      ),
      'staff' => ServiceStaff(
        id: id,
        name: n,
        serviceIds: Set.of(ids),
        active: active,
      ),
      _ => ServiceRoom(id: id, name: n, active: active),
    };
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(copy('Details', 'အသေးစိတ်')),
    content: SizedBox(
      width: 360,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: InputDecoration(labelText: copy('Name', 'အမည်')),
            ),
            if (widget.kind == 'service') ...[
              TextField(
                controller: minutes,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: copy('Duration (minutes)', 'ကြာချိန် (မိနစ်)'),
                ),
              ),
              TextField(
                controller: price,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: copy('Price (MMK)', 'ဈေးနှုန်း (ကျပ်)'),
                ),
              ),
            ],
            if (widget.kind == 'staff') ...[
              Text(
                copy(
                  'Services this staff member can perform',
                  'လုပ်ဆောင်နိုင်သော ဝန်ဆောင်မှုများ',
                ),
              ),
              for (final s in widget.services)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.name),
                  value: ids.contains(s.id),
                  onChanged: (v) => setState(() {
                    if (v == true) {
                      ids.add(s.id);
                    } else {
                      ids.remove(s.id);
                    }
                  }),
                ),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(copy('Active', 'အသုံးပြုနေသည်')),
              value: active,
              onChanged: (v) => setState(() => active = v),
            ),
            if (error != null) Text(error!),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(copy('Cancel', 'မလုပ်တော့ပါ')),
      ),
      FilledButton(onPressed: submit, child: Text(copy('Save', 'သိမ်းရန်'))),
    ],
  );
}

class _ServiceStarterDialog extends StatefulWidget {
  const _ServiceStarterDialog({required this.myanmar});
  final bool myanmar;
  @override
  State<_ServiceStarterDialog> createState() => _ServiceStarterDialogState();
}

class _ServiceStarterDialogState extends State<_ServiceStarterDialog> {
  final form = GlobalKey<FormState>();
  var preset = ServiceStarterPreset.wellness;
  var prices = <String>[];
  var staffName = '', roomName = '';
  var eligible = <int>{0, 1, 2};
  var showStaffError = false;
  String copy(String en, String my) => shopCopy(widget.myanmar, en, my);

  @override
  Widget build(BuildContext context) {
    final items = serviceStarterItems(preset);
    if (prices.length != items.length) prices = List.filled(items.length, '');
    return AlertDialog(
      title: Text(copy('Service starter', 'ဝန်ဆောင်မှု နမူနာ')),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                copy(
                  'Choose a preset and enter your prices. Staff and rooms are optional.',
                  'နမူနာရွေးပြီး ဈေးနှုန်းများ ထည့်ပါ။ ဝန်ထမ်းနှင့် အခန်းကို လိုအပ်ပါက ထည့်နိုင်ပါသည်။',
                ),
              ),
              DropdownButton<ServiceStarterPreset>(
                isExpanded: true,
                value: preset,
                items: [
                  for (final p in ServiceStarterPreset.values)
                    DropdownMenuItem(
                      value: p,
                      child: Text(serviceStarterTitle(p, widget.myanmar)),
                    ),
                ],
                onChanged: (p) {
                  if (p != null && p != preset) {
                    setState(() {
                      preset = p;
                      prices = [];
                      eligible = {
                        for (var i = 0; i < serviceStarterItems(p).length; i++)
                          i,
                      };
                      showStaffError = false;
                    });
                  }
                },
              ),
              for (var i = 0; i < items.length; i++)
                TextFormField(
                  key: ValueKey('$preset-$i'),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText:
                        "${items[i].name(widget.myanmar)} · "
                        "${shopNumber(items[i].minutes, myanmar: widget.myanmar)}"
                        "${copy(' min · MMK', ' မိနစ် · ကျပ်')}",
                  ),
                  onChanged: (v) => prices[i] = v,
                  validator: (v) {
                    final n = parseShopMmkInput(v, maximum: 2000000000);
                    return n == null || n < 1 || n > 2000000000
                        ? copy(
                            'Enter a positive whole price.',
                            'အပေါင်းကိန်း ဈေးနှုန်းထည့်ပါ။',
                          )
                        : null;
                  },
                ),
              TextFormField(
                key: const ValueKey('starter-staff-name'),
                decoration: InputDecoration(
                  labelText: copy(
                    'Staff name (optional)',
                    'ဝန်ထမ်းအမည် (မဖြည့်လည်းရ)',
                  ),
                ),
                onChanged: (v) => setState(() {
                  staffName = v;
                  showStaffError = false;
                }),
                validator: (v) {
                  try {
                    serviceStarterOptionalName(v);
                    return null;
                  } on ArgumentError {
                    return copy(
                      'Enter a valid name.',
                      'အမည်မှန်ကန်စွာ ထည့်ပါ။',
                    );
                  }
                },
              ),
              if (staffName.trim().isNotEmpty) ...[
                Text(
                  copy(
                    'Services this staff member can perform',
                    'ဤဝန်ထမ်း လုပ်ဆောင်နိုင်သော ဝန်ဆောင်မှုများ',
                  ),
                ),
                for (var i = 0; i < items.length; i++)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(items[i].name(widget.myanmar)),
                    value: eligible.contains(i),
                    onChanged: (v) => setState(() {
                      if (v == true) {
                        eligible.add(i);
                      } else {
                        eligible.remove(i);
                      }
                      showStaffError = false;
                    }),
                  ),
                if (showStaffError)
                  Text(
                    copy(
                      'Select at least one service.',
                      'ဝန်ဆောင်မှု အနည်းဆုံးတစ်ခု ရွေးပါ။',
                    ),
                  ),
              ],
              TextFormField(
                key: const ValueKey('starter-room-name'),
                decoration: InputDecoration(
                  labelText: copy(
                    'Room or seat (optional)',
                    'အခန်း သို့မဟုတ် ထိုင်ခုံ (မဖြည့်လည်းရ)',
                  ),
                ),
                onChanged: (v) => roomName = v,
                validator: (v) {
                  try {
                    serviceStarterOptionalName(v);
                    return null;
                  } on ArgumentError {
                    return copy(
                      'Enter a valid name.',
                      'အမည်မှန်ကန်စွာ ထည့်ပါ။',
                    );
                  }
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(copy('Cancel', 'ပယ်ဖျက်ရန်')),
        ),
        FilledButton(
          onPressed: () {
            if (!(form.currentState?.validate() ?? false)) return;
            if (staffName.trim().isNotEmpty && eligible.isEmpty) {
              setState(() => showStaffError = true);
              return;
            }
            final values = prices
                .map((p) => parseShopMmkInput(p, maximum: 2000000000)!)
                .toList();
            Navigator.of(context).pop(
              buildServiceStarter(
                preset,
                values,
                widget.myanmar,
                staffName: staffName,
                roomName: roomName,
                staffServiceIndexes: eligible,
              ),
            );
          },
          child: Text(copy('Save services', 'ဝန်ဆောင်မှုများ သိမ်းရန်')),
        ),
      ],
    );
  }
}
