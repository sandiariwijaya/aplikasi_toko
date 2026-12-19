import 'package:flutter/services.dart' show rootBundle;

/// Database nama barang + barcode bawaan (dari KiranaMart, tanpa harga).
/// Dipakai offline: saat barcode baru di-scan, nama barang terisi otomatis.
class LocalBarcodeDb {
  static const String asset = 'assets/db/barcode_kiranamart.tsv';
  static Map<String, String>? _data;

  static Future<Map<String, String>> _load() async {
    final cached = _data;
    if (cached != null) return cached;
    final map = <String, String>{};
    try {
      final txt = await rootBundle.loadString(asset);
      for (final line in txt.split('\n')) {
        final i = line.indexOf('\t');
        if (i <= 0) continue;
        final code = line.substring(0, i).trim();
        final name = line.substring(i + 1).trim();
        if (code.isNotEmpty && name.isNotEmpty) map[code] = name;
      }
    } catch (_) {}
    _data = map;
    return map;
  }

  /// Nama barang untuk barcode ini, atau null bila tidak ada.
  static Future<String?> lookup(String code) async {
    final c = code.trim();
    if (c.isEmpty) return null;
    final m = await _load();
    final direct = m[c];
    if (direct != null) return direct;
    // EAN-13 berawalan 0 = UPC-A 12 digit (dan sebaliknya)
    if (c.length == 13 && c.startsWith('0')) return m[c.substring(1)];
    if (c.length == 12) return m['0$c'];
    return null;
  }

  static Future<int> count() async => (await _load()).length;
}
