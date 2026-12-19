import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Penerima input scanner barcode USB / Bluetooth (mis. iWare X series-101).
/// Scanner seperti ini bekerja sebagai "keyboard": mengetik angka barcode
/// dengan sangat cepat lalu menekan Enter. Kelas ini menangkap ketikan itu
/// di mana pun (tanpa perlu menyentuh kolom pencarian dulu).
///
/// Bila sebuah kolom teks sedang aktif, ketikan dibiarkan masuk ke kolom itu
/// (kolom pencarian di Penjualan sudah memproses Enter sebagai barcode).
class HidScanner {
  static final List<_Handler> _stack = [];
  static final StringBuffer _buf = StringBuffer();
  static DateTime _last = DateTime(2000);
  static bool _installed = false;
  static bool enabled = true;

  /// Kode terakhir (untuk halaman tes scanner)
  static final ValueNotifier<String> lastCode = ValueNotifier('');

  static void _install() {
    if (_installed) return;
    _installed = true;
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  /// Daftarkan penerima. [isActive] dipakai agar hanya halaman yang tampil yang menerima.
  static Object push(void Function(String code) onCode, {bool Function()? isActive}) {
    _install();
    final h = _Handler(onCode, isActive);
    _stack.add(h);
    return h;
  }

  static void pop(Object token) {
    _stack.remove(token);
  }

  static bool _textFieldFocused() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    if (ctx.widget is EditableText) return true;
    var found = false;
    ctx.visitAncestorElements((e) {
      if (e.widget is EditableText) {
        found = true;
        return false;
      }
      return true;
    });
    return found;
  }

  static bool _onKey(KeyEvent e) {
    if (!enabled) return false;
    if (e is! KeyDownEvent) return false;
    final now = DateTime.now();
    // jeda lama = mulai kode baru
    if (now.difference(_last).inMilliseconds > 300) _buf.clear();
    _last = now;
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter || key == LogicalKeyboardKey.tab) {
      final code = _buf.toString().trim();
      _buf.clear();
      if (code.length < 3) return false;
      lastCode.value = code;
      if (_textFieldFocused()) return false;
      for (var i = _stack.length - 1; i >= 0; i--) {
        final h = _stack[i];
        if (h.isActive == null || h.isActive!()) {
          h.onCode(code);
          return true;
        }
      }
      return false;
    }
    final ch = e.character;
    if (ch != null && ch.isNotEmpty && ch.codeUnitAt(0) >= 32) {
      _buf.write(ch);
      // jangan ganggu ketikan biasa di kolom teks
      return false;
    }
    return false;
  }
}

class _Handler {
  final void Function(String code) onCode;
  final bool Function()? isActive;
  _Handler(this.onCode, this.isActive);
}
