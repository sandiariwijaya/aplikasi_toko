import 'package:flutter/material.dart';

import '../models.dart';
import '../screens/purchase_screen.dart' show ProductPicker;

/// Pilih satu barang (cari nama / barcode)
Future<Product?> pickProduct(BuildContext context) => showModalBottomSheet<Product>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => const ProductPicker(),
    );

/// Pilih tanggal, hasil yyyy-MM-dd ('' bila batal)
Future<String?> pickDay(BuildContext context, String current) async {
  final d = await showDatePicker(
    context: context,
    initialDate: DateTime.tryParse(current) ?? DateTime.now(),
    firstDate: DateTime(2020),
    lastDate: DateTime(2100),
  );
  if (d == null) return null;
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
