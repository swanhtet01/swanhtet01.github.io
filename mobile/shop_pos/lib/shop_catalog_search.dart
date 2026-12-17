import 'shop_database.dart';

/// Let a Myanmar number keyboard find the same catalog code as a scanner.
/// Keep punctuation, Latin text and leading zeros unchanged.
String normalizeShopCodeDigits(String value) {
  List<int>? normalized;
  for (var index = 0; index < value.length; index += 1) {
    final code = value.codeUnitAt(index);
    int? offset;
    if (code >= 0x1040 && code <= 0x1049) {
      offset = code - 0x1040;
    } else if (code >= 0x1090 && code <= 0x1099) {
      offset = code - 0x1090;
    }
    if (offset != null) {
      final codeUnits = normalized ??= value.codeUnits.toList();
      codeUnits[index] = 0x30 + offset;
    }
  }
  if (normalized == null) return value;
  return String.fromCharCodes(normalized);
}

/// Reuses normalized catalog fields while the active product snapshot is
/// unchanged. Drift emits a new immutable list when catalog data changes, so a
/// new snapshot rebuilds the index and a cashier's successive keystrokes do
/// not lowercase every product again.
class ShopCatalogSearchIndex {
  List<ShopProduct>? _source;
  List<_ShopCatalogSearchEntry> _entries = const [];

  int get indexedProductCount => _entries.length;

  Iterable<ShopProduct> search(List<ShopProduct> products, String query) sync* {
    final normalizedQuery = normalizeShopCodeDigits(query.trim().toLowerCase());
    if (normalizedQuery.isEmpty) {
      yield* products;
      return;
    }
    if (!identical(_source, products)) {
      _source = products;
      _entries = [
        for (final product in products)
          _ShopCatalogSearchEntry(
            product,
            normalizeShopCodeDigits(product.name.toLowerCase()),
            product.barcode == null
                ? null
                : normalizeShopCodeDigits(product.barcode!.toLowerCase()),
            product.sku == null
                ? null
                : normalizeShopCodeDigits(product.sku!.toLowerCase()),
          ),
      ];
    }
    final exactCodes = <ShopProduct>[];
    final otherMatches = <ShopProduct>[];
    for (final entry in _entries) {
      if (entry.barcode == normalizedQuery || entry.sku == normalizedQuery) {
        exactCodes.add(entry.product);
      } else if (entry.name.contains(normalizedQuery) ||
          (entry.barcode?.contains(normalizedQuery) ?? false) ||
          (entry.sku?.contains(normalizedQuery) ?? false)) {
        otherMatches.add(entry.product);
      }
    }
    yield* exactCodes;
    yield* otherMatches;
  }
}

class _ShopCatalogSearchEntry {
  const _ShopCatalogSearchEntry(
    this.product,
    this.name,
    this.barcode,
    this.sku,
  );

  final ShopProduct product;
  final String name;
  final String? barcode;
  final String? sku;
}
