import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config.dart';
import 'native.dart';

class InfoLisensi {
  final String kode;
  final String nama;
  final String tanggal;
  const InfoLisensi(this.kode, this.nama, this.tanggal);
}

class AktivasiGagal implements Exception {
  final String pesan;
  AktivasiGagal(this.pesan);
  @override
  String toString() => pesan;
}

/// Aktivasi sekali online (versi sederhana):
/// aplikasi mengirim kode + ID perangkat ke api.php, server mengecek kode di database,
/// jika "ok" aplikasi menyimpan status aktif di HP. Sesudahnya tidak perlu online lagi.
/// Status disimpan dengan checksum sederhana agar tidak mudah diubah manual.
/// Disimpan di file terpisah (tidak ikut backup database).
class Activation {
  static Map<String, dynamic>? _data;

  /// URL bawaan dari config.dart (kosong jika masih contoh).
  static String get urlBawaan => kAktivasiUrl.contains('DOMAIN-ANDA') ? '' : kAktivasiUrl;

  static Future<File> _file() async {
    final d = await getApplicationSupportDirectory();
    return File(p.join(d.path, 'aktivasi.json'));
  }

  static Future<Map<String, dynamic>> _load() async {
    if (_data != null) return _data!;
    try {
      final f = await _file();
      if (await f.exists()) {
        _data = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        return _data!;
      }
    } catch (_) {}
    _data = <String, dynamic>{};
    return _data!;
  }

  static Future<void> _save() async {
    final f = await _file();
    await f.writeAsString(jsonEncode(_data ?? {}), flush: true);
  }

  /// URL terakhir yang dipakai / diketik, atau URL bawaan.
  static Future<String> urlTersimpan() async {
    final m = await _load();
    final u = (m['url'] ?? '').toString();
    return u.isEmpty ? urlBawaan : u;
  }

  /// Rapikan URL ketikan: tambah https:// dan /api.php bila perlu.
  static String rapikanUrl(String u) {
    var s = u.trim();
    if (s.isEmpty) return s;
    if (!s.startsWith('http://') && !s.startsWith('https://')) s = 'https://$s';
    if (s.toLowerCase().endsWith('/api')) s = '$s.php';
    if (!s.toLowerCase().endsWith('.php')) {
      s = s.endsWith('/') ? '${s}api.php' : '$s/api.php';
    }
    return s;
  }

  /// ID unik perangkat. Memakai ID Android (tetap sama walau aplikasi diinstal ulang,
  /// jadi install ulang di HP yang sama tidak menghabiskan kuota kode).
  static Future<String> deviceId() async {
    final m = await _load();
    var id = (m['device_id'] ?? '').toString();
    if (id.length >= 8) return id;
    final android = (await NativeX.deviceId()).replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    if (android.length >= 8) {
      id = 'TOKO-${android.toUpperCase()}';
    } else {
      final r = Random.secure();
      String hex(int n) => List.generate(n, (_) => r.nextInt(16).toRadixString(16)).join();
      id = 'TOKO-${hex(8)}-${hex(8)}-${hex(8)}'.toUpperCase();
    }
    m['device_id'] = id;
    await _save();
    return id;
  }

  /// Checksum lokal sederhana (bukan pengaman kuat).
  static String _cek(String data) => sha256.convert(utf8.encode('aplikasitoko-lokal-2026|$data')).toString();

  static InfoLisensi? _urai(String payload, String id) {
    final b = payload.split('|');
    // TOKO|v1|KODE|DEVICE|NAMA|TANGGAL
    if (b.length < 6 || b[0] != 'TOKO' || b[1] != 'v1') return null;
    if (b[3] != id) return null; // data aktivasi milik HP lain
    return InfoLisensi(b[2], b[4], b[5]);
  }

  /// Dipanggil saat aplikasi dibuka (offline). null = belum / tidak aktif.
  static Future<InfoLisensi?> cek() async {
    if (!kWajibAktivasi) return const InfoLisensi('-', 'Tanpa aktivasi', '-');
    final m = await _load();
    final payload = m['payload']?.toString();
    final sig = m['sig']?.toString();
    if (payload == null || sig == null) return null;
    final id = await deviceId();
    final info = _urai(payload, id);
    if (info == null || sig != _cek(payload)) return null;
    return info;
  }

  static Future<bool> isActive() async => (await cek()) != null;

  /// Hash password aktivasi tetap (sha256 dari 'aplikasitoko-aktivasi|<password>').
  static const String _passHash = 'ad50d676e45cd920f73575c8a37b8d245a84f534ea7bcb2fe3e3f837a45610f5';

  static bool passwordBenar(String pass) => sha256.convert(utf8.encode('aplikasitoko-aktivasi|${pass.trim()}')).toString() == _passHash;

  /// Aktivasi offline dengan password tetap. Melempar [AktivasiGagal] bila salah.
  static Future<InfoLisensi> aktifkan(String pass) async {
    if (!passwordBenar(pass)) throw AktivasiGagal('Password aktivasi salah.');
    final id = await deviceId();
    final now = DateTime.now();
    final tgl = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final payload = 'TOKO|v1|PASSWORD|$id|Aktivasi offline|$tgl';
    final m = await _load();
    m['url'] = '';
    m['payload'] = payload;
    m['sig'] = _cek(payload);
    await _save();
    return _urai(payload, id)!;
  }

  /// Hash password akun aktivasi: sha256('aplikasitoko-akun|<username kecil>|<password>')
  static String hashAkun(String user, String pass) =>
      sha256.convert(utf8.encode('aplikasitoko-akun|${user.trim().toLowerCase()}|$pass')).toString();

  /// Aktivasi seperti login (sekali saja):
  /// 1. Password tetap admin (offline, username bebas), atau
  /// 2. Username + password yang terdaftar di file daftar akun (kAkunUrl, mis. GitHub Gist).
  ///    File diambil sekali lewat internet; pengecekan password dilakukan di HP.
  ///    GitHub tidak memakai proteksi bot seperti Imunify360, jadi tidak terblokir.
  static Future<InfoLisensi> masuk(String username, String password) async {
    final user = username.trim();
    if (user.isEmpty || password.isEmpty) throw AktivasiGagal('Isi username dan password.');
    if (passwordBenar(password)) return _simpan(user.toUpperCase(), 'Aktivasi admin');
    if (kAkunUrl.trim().isEmpty) throw AktivasiGagal('Username atau password salah.');

    String isi;
    try {
      final uri = Uri.parse(kAkunUrl.trim()).replace(queryParameters: {'t': '${DateTime.now().millisecondsSinceEpoch}'});
      final r = await http.get(uri, headers: {'User-Agent': 'AplikasiToko/1.0', 'Cache-Control': 'no-cache'}).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw AktivasiGagal('Daftar akun tidak bisa dibuka (kode ${r.statusCode}).');
      isi = utf8.decode(r.bodyBytes, allowMalformed: true);
    } on AktivasiGagal {
      rethrow;
    } on SocketException {
      throw AktivasiGagal('Tidak ada koneksi internet. Aktivasi pertama butuh internet sebentar.');
    } catch (_) {
      throw AktivasiGagal('Gagal memeriksa akun. Periksa internet lalu coba lagi.');
    }

    final h = hashAkun(user, password);
    for (final raw in const LineSplitter().convert(isi)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      // username | hash | nama toko | aktif (opsional: tulis "nonaktif" untuk memblokir)
      final b = line.split('|').map((e) => e.trim()).toList();
      if (b.length < 2 || b[0].toLowerCase() != user.toLowerCase()) continue;
      if (b[1].toLowerCase() != h) throw AktivasiGagal('Username atau password salah.');
      if (b.length > 3 && b[3].toLowerCase().startsWith('non')) throw AktivasiGagal('Akun ini sudah dinonaktifkan. Hubungi admin.');
      return _simpan(user.toUpperCase(), b.length > 2 && b[2].isNotEmpty ? b[2] : user);
    }
    throw AktivasiGagal('Username atau password salah.');
  }

  static Future<InfoLisensi> _simpan(String kode, String nama) async {
    final id = await deviceId();
    final now = DateTime.now();
    final tgl = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final payload = 'TOKO|v1|${kode.replaceAll('|', ' ')}|$id|${nama.replaceAll('|', ' ')}|$tgl';
    final m = await _load();
    m['url'] = '';
    m['payload'] = payload;
    m['sig'] = _cek(payload);
    await _save();
    return _urai(payload, id)!;
  }

  /// Info untuk halaman Tentang
  static Future<Map<String, String>> info() async {
    final l = await cek();
    return {
      'code': l?.kode ?? '',
      'customer': l?.nama ?? '',
      'date': l?.tanggal ?? '',
      'device': await deviceId(),
      'url': await urlTersimpan(),
    };
  }
}
