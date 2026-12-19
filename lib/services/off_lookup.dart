import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Hasil pencarian barcode di database terbuka Open Food Facts (dan saudaranya)
class OffProduct {
  final String code;
  final String name; // nama produk (tanpa merek)
  final String brand;
  final String quantity; // mis. "85 g"
  final String imageUrl;
  final String category;
  final String source; // Open Food Facts / Open Beauty Facts / Open Products Facts
  OffProduct(this.code, this.name, this.brand, this.quantity, this.imageUrl, this.category, this.source);

  /// Nama siap pakai: "MEREK Nama Produk 85 g"
  String get fullName {
    var n = name.trim();
    final b = brand.split(',').first.trim();
    if (b.isNotEmpty && !n.toLowerCase().contains(b.toLowerCase())) n = '$b $n';
    final q = quantity.trim();
    if (q.isNotEmpty && !n.toLowerCase().contains(q.toLowerCase().replaceAll(' ', ''))) n = '$n $q';
    return n.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}

/// Cari nama & foto barang dari barcode lewat API publik (gratis, tanpa kunci API):
/// https://world.openfoodfacts.org/api/v2/product/{barcode}.json
/// Bila tidak ada di Open Food Facts, dicoba Open Beauty Facts (kosmetik) dan Open Products Facts (barang umum).
class OffLookup {
  static const _ua = 'AplikasiToko/1.0 (Android POS; offline kasir)';
  static const _hosts = [
    ('world.openfoodfacts.org', 'Open Food Facts'),
    ('world.openbeautyfacts.org', 'Open Beauty Facts'),
    ('world.openproductsfacts.org', 'Open Products Facts'),
  ];

  static bool validCode(String code) => RegExp(r'^\d{8,14}$').hasMatch(code.trim());

  static Future<OffProduct?> lookup(String code, {Duration timeout = const Duration(seconds: 12)}) async {
    final c = code.trim();
    if (!validCode(c)) return null;
    for (final h in _hosts) {
      try {
        final uri = Uri.https(h.$1, '/api/v2/product/$c.json', {
          'fields': 'code,product_name,product_name_id,product_name_en,generic_name,brands,quantity,image_front_small_url,image_front_url,categories',
          'lc': 'id',
        });
        final r = await http.get(uri, headers: {'User-Agent': _ua, 'Accept': 'application/json'}).timeout(timeout);
        if (r.statusCode != 200) continue;
        final j = jsonDecode(utf8.decode(r.bodyBytes, allowMalformed: true));
        if (j is! Map || j['status'] != 1 || j['product'] is! Map) continue;
        final p = j['product'] as Map;
        String f(String k) => (p[k] ?? '').toString().trim();
        var name = f('product_name_id');
        if (name.isEmpty) name = f('product_name');
        if (name.isEmpty) name = f('product_name_en');
        if (name.isEmpty) name = f('generic_name');
        final brand = f('brands');
        if (name.isEmpty && brand.isEmpty) continue;
        final img = f('image_front_url').isNotEmpty ? f('image_front_url') : f('image_front_small_url');
        final cat = f('categories').split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
        return OffProduct(c, name.isEmpty ? brand : name, brand, f('quantity'), img, cat.isEmpty ? '' : cat.last, h.$2);
      } catch (_) {
        // coba sumber berikutnya
      }
    }
    return null;
  }

  static Future<Uint8List?> downloadImage(String url) async {
    if (url.isEmpty) return null;
    try {
      final r = await http.get(Uri.parse(url), headers: {'User-Agent': _ua}).timeout(const Duration(seconds: 20));
      if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) return r.bodyBytes;
    } catch (_) {}
    return null;
  }
}
