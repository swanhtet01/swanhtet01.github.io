import 'shop_service_booking_contract.dart';
import 'shop_service_catalog.dart';

enum ServiceStarterPreset { wellness, salon, repair }

class ServiceStarterItem {
  const ServiceStarterItem(this.id, this.en, this.my, this.minutes);
  final String id, en, my;
  final int minutes;
  String name(bool myanmar) => myanmar ? my : en;
}

String serviceStarterTitle(ServiceStarterPreset preset, bool myanmar) =>
    switch (preset) {
      ServiceStarterPreset.wellness =>
        myanmar ? 'ကျန်းမာရေးနှင့် အပန်းဖြေ' : 'Wellness',
      ServiceStarterPreset.salon => myanmar ? 'အလှပြင်ဆိုင်' : 'Salon',
      ServiceStarterPreset.repair => myanmar ? 'ပြုပြင်ရေး' : 'Repair',
    };

List<ServiceStarterItem> serviceStarterItems(ServiceStarterPreset preset) =>
    switch (preset) {
      ServiceStarterPreset.wellness => const [
        ServiceStarterItem('wellness-01', 'Massage', 'နှိပ်နယ်မှု', 60),
        ServiceStarterItem('wellness-02', 'Facial', 'မျက်နှာပြုစုမှု', 45),
        ServiceStarterItem(
          'wellness-03',
          'Foot massage',
          'ခြေထောက်နှိပ်နယ်မှု',
          30,
        ),
      ],
      ServiceStarterPreset.salon => const [
        ServiceStarterItem('salon-01', 'Haircut', 'ဆံပင်ညှပ်', 30),
        ServiceStarterItem('salon-02', 'Hair wash', 'ခေါင်းလျှော်', 20),
        ServiceStarterItem('salon-03', 'Hair styling', 'ဆံပင်အလှပြင်', 45),
      ],
      ServiceStarterPreset.repair => const [
        ServiceStarterItem('repair-01', 'Diagnosis', 'စစ်ဆေးခြင်း', 30),
        ServiceStarterItem(
          'repair-02',
          'Standard repair',
          'ပုံမှန်ပြုပြင်ခြင်း',
          60,
        ),
        ServiceStarterItem('repair-03', 'Maintenance', 'ထိန်းသိမ်းခြင်း', 45),
      ],
    };

String? serviceStarterOptionalName(String? input) {
  if (input == null) return null;
  if (input.length > 160 || RegExp(r'[\x00-\x1f\x7f]').hasMatch(input)) {
    throw ArgumentError('Invalid name');
  }
  final name = input.trim();
  return name.isEmpty ? null : name;
}

ShopServiceCatalog buildServiceStarter(
  ServiceStarterPreset preset,
  List<int> prices,
  bool myanmar, {
  String? staffName,
  String? roomName,
  Set<int>? staffServiceIndexes,
}) {
  final items = serviceStarterItems(preset);
  if (prices.length != items.length ||
      prices.any((p) => p < 1 || p > 2000000000)) {
    throw ArgumentError(
      'A positive whole price is required for every service.',
    );
  }
  final staff = serviceStarterOptionalName(staffName);
  final room = serviceStarterOptionalName(roomName);
  final selected =
      staffServiceIndexes ?? {for (var i = 0; i < items.length; i++) i};
  if (staff != null &&
      (selected.isEmpty || selected.any((i) => i < 0 || i >= items.length))) {
    throw ArgumentError(
      'Select at least one valid service for the staff member.',
    );
  }
  final result = ShopServiceCatalog(
    staff: [
      if (staff != null)
        ServiceStaff(
          id: 'starter-staff-01',
          name: staff,
          serviceIds: {for (final i in selected) items[i].id},
        ),
    ],
    rooms: [if (room != null) ServiceRoom(id: 'starter-room-01', name: room)],
    services: [
      for (var i = 0; i < items.length; i++)
        ServiceOffering(
          id: items[i].id,
          name: items[i].name(myanmar),
          durationMinutes: items[i].minutes,
          priceMmk: prices[i],
        ),
    ],
  );
  decodeShopServiceCatalog(encodeShopServiceCatalog(result));
  return result;
}
