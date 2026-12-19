import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Foto barang: diambil dari kamera / galeri, diperkecil (maks 600px, JPG)
/// lalu disimpan di folder aplikasi (Documents/fotos).
class PhotoService {
  static const int maxSide = 600;

  static Future<Directory> dir() async {
    final d = Directory('${(await getApplicationDocumentsDirectory()).path}/fotos');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// Simpan bytes gambar apa pun sebagai JPG kecil, kembalikan path file
  static Future<String> saveBytes(List<int> bytes, {String prefix = 'produk', int max = maxSide}) async {
    final src = img.decodeImage(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
    if (src == null) throw const FormatException('File bukan gambar');
    var im = img.bakeOrientation(src);
    if (im.width > max || im.height > max) {
      im = im.width >= im.height ? img.copyResize(im, width: max) : img.copyResize(im, height: max);
    }
    final d = await dir();
    final f = File('${d.path}/${prefix}_${DateTime.now().microsecondsSinceEpoch}.jpg');
    await f.writeAsBytes(img.encodeJpg(im, quality: 82), flush: true);
    return f.path;
  }

  static Future<String?> pick(BuildContext context, {int maxSide = PhotoService.maxSide, String prefix = 'produk'}) async {
    final src = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_rounded),
            title: const Text('Ambil dari kamera'),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_rounded),
            title: const Text('Pilih dari galeri'),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (src == null) return null;
    final x = await ImagePicker().pickImage(source: src, maxWidth: 1200, maxHeight: 1200, imageQuality: 90);
    if (x == null) return null;
    return saveBytes(await x.readAsBytes(), prefix: prefix, max: maxSide);
  }

  static Future<void> delete(String path) async {
    if (path.isEmpty) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
