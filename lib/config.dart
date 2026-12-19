// =====================================================================
//  PENGATURAN APLIKASI & AKTIVASI (versi sederhana, tanpa tanda tangan digital)
// =====================================================================

/// Alamat file DAFTAR AKUN aktivasi (teks biasa), sebaiknya GitHub Gist "raw", contoh:
/// 'https://gist.githubusercontent.com/USERNAME/ID_GIST/raw/akun_toko.txt'
/// Isi tiap baris:  username|hash|Nama Toko|aktif   (buat baris dengan tool/buat_akun.html)
/// Kosong = hanya password tetap admin yang bisa dipakai.
const String kAkunUrl = 'https://gist.githubusercontent.com/sandiariwijaya/c40e98191caa12b888f89d6a9fb48e38/raw/akun_toko.txt';

/// Lama: alamat server PHP (tidak dipakai lagi oleh halaman aktivasi).
const String kAktivasiUrl = '';

/// false = aplikasi tidak meminta kode aktivasi (mis. untuk uji coba).
const bool kWajibAktivasi = false; // VERSI DEMO: tanpa aktivasi

/// Nomor WhatsApp / kontak admin yang ditampilkan di halaman aktivasi (boleh kosong).
const String kKontakAdmin = '';

class AppConfig {
  static const String appName = 'Aplikasi Toko Demo';

  /// Nama folder di penyimpanan HP (Download/<folder>)
  static const String folder = 'AplikasiTokoDemo';
}
