// Tes sederhana versi demo.
// File ini sengaja disediakan agar `flutter create` di GitHub Actions
// tidak membuat tes bawaan (MyApp) yang tidak cocok dengan aplikasi ini.
import 'package:flutter_test/flutter_test.dart';

import 'package:aplikasi_toko/services/demo.dart';

void main() {
  test('Teks pita & gambar air demo tersedia', () {
    expect(Demo.teksPita, 'Aplikasi Demo - Warung Aplikasi Madiun - 081330209797');
    expect(Demo.teksWatermark, 'Aplikasi Demo - Warung Aplikasi Madiun');
  });
}
