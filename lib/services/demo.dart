import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../db/database.dart';
import '../models.dart';
import '../utils/format.dart';

/// =====================================================================
///  VERSI DEMO
///  - tanpa aktivasi
///  - data contoh (60 barang, 60 transaksi penjualan, pembelian, biaya)
///  - teks pita & gambar air (watermark) untuk PDF, Excel dan print resi
/// =====================================================================
class Demo {
  static const teksPita = 'Aplikasi Demo - Warung Aplikasi Madiun - 081330209797';
  static const teksWatermark = 'Aplikasi Demo - Warung Aplikasi Madiun';

  static const userOwner = 'owner';
  static const passOwner = 'owner';
  static const userKasir = 'kasir';
  static const passKasir = 'kasir';

  // ===================================================================
  //  DATA DEMO
  // ===================================================================

  /// Diisi sekali saat aplikasi pertama dibuka (database masih kosong).
  static Future<void> siapkan() async {
    final s = await Repo.loadSettings();
    if (s['demo_terisi'] == '1') return;
    if (await Repo.userCount() > 0) return; // sudah ada data, jangan ditimpa
    await isiData();
  }

  // nama, kategori, satuan, harga beli, harga jual, stok awal
  static const List<(String, String, String, int, int, int)> _barang = [
    ('Indomie Goreng', 'Makanan', 'pcs', 2850, 3500, 120),
    ('Indomie Soto', 'Makanan', 'pcs', 2750, 3300, 100),
    ('Mie Sedaap Goreng', 'Makanan', 'pcs', 2800, 3400, 90),
    ('Sarden Kaleng 155g', 'Makanan', 'pcs', 9500, 12000, 30),
    ('Kornet Sapi 198g', 'Makanan', 'pcs', 19500, 24000, 20),
    ('Roti Tawar', 'Makanan', 'pcs', 13000, 16000, 25),
    ('Kecap Manis 220ml', 'Makanan', 'btl', 8500, 10500, 30),
    ('Saus Sambal 135ml', 'Makanan', 'btl', 6500, 8000, 30),
    ('Air Mineral 600ml', 'Minuman', 'btl', 2300, 3500, 150),
    ('Air Mineral 1500ml', 'Minuman', 'btl', 4200, 6000, 80),
    ('Teh Botol 450ml', 'Minuman', 'btl', 4300, 6000, 60),
    ('Teh Pucuk 350ml', 'Minuman', 'btl', 2900, 4000, 80),
    ('Kopi Sachet Susu', 'Minuman', 'pcs', 1300, 2000, 200),
    ('Kopi Kapal Api 165g', 'Minuman', 'pcs', 12500, 15000, 25),
    ('Susu UHT Coklat 200ml', 'Minuman', 'pcs', 4700, 6000, 60),
    ('Minuman Isotonik 500ml', 'Minuman', 'btl', 6200, 8000, 40),
    ('Minuman Soda 390ml', 'Minuman', 'pcs', 5500, 7000, 40),
    ('Susu Kental Manis', 'Minuman', 'pcs', 11000, 13500, 30),
    ('Chitato 68g', 'Snack', 'pcs', 9200, 11500, 40),
    ('Qtela Singkong 60g', 'Snack', 'pcs', 6500, 8000, 40),
    ('Taro Net 65g', 'Snack', 'pcs', 5800, 7500, 40),
    ('Biskuit Roma Kelapa', 'Snack', 'pcs', 8000, 10000, 35),
    ('Wafer Tango 130g', 'Snack', 'pcs', 7800, 9500, 35),
    ('Coklat Batang 30g', 'Snack', 'pcs', 4500, 6000, 50),
    ('Permen Mint (bks)', 'Snack', 'bks', 7000, 9000, 30),
    ('Kacang Garuda 100g', 'Snack', 'pcs', 8500, 10500, 30),
    ('Beras Premium 5kg', 'Sembako', 'sak', 68000, 76000, 25),
    ('Beras Medium 1kg', 'Sembako', 'kg', 12500, 14000, 60),
    ('Gula Pasir 1kg', 'Sembako', 'kg', 15500, 17500, 50),
    ('Minyak Goreng 1L', 'Sembako', 'btl', 16500, 19000, 50),
    ('Minyak Goreng 2L', 'Sembako', 'pcs', 32000, 36500, 30),
    ('Telur Ayam 1kg', 'Sembako', 'kg', 26000, 29000, 40),
    ('Tepung Terigu 1kg', 'Sembako', 'kg', 11000, 13000, 40),
    ('Garam Dapur 250g', 'Sembako', 'pcs', 2500, 3500, 40),
    ('Teh Celup isi 25', 'Sembako', 'pcs', 5500, 7000, 30),
    ('Sabun Cuci Piring 400ml', 'Kebutuhan Rumah', 'pcs', 8500, 10500, 40),
    ('Deterjen Bubuk 800g', 'Kebutuhan Rumah', 'pcs', 19000, 23000, 30),
    ('Pewangi Pakaian 800ml', 'Kebutuhan Rumah', 'pcs', 11500, 14000, 30),
    ('Tisu Wajah 250 lbr', 'Kebutuhan Rumah', 'pcs', 12000, 15000, 30),
    ('Obat Nyamuk Bakar', 'Kebutuhan Rumah', 'pcs', 4500, 6000, 40),
    ('Pembersih Lantai 800ml', 'Kebutuhan Rumah', 'pcs', 11000, 13500, 25),
    ('Kantong Plastik (pak)', 'Kebutuhan Rumah', 'pak', 9000, 12000, 30),
    ('Baterai AA isi 2', 'Kebutuhan Rumah', 'pcs', 7500, 10000, 30),
    ('Sabun Mandi Batang', 'Perawatan Diri', 'pcs', 3200, 4500, 60),
    ('Sabun Cair 450ml', 'Perawatan Diri', 'pcs', 19500, 24000, 20),
    ('Shampo Sachet', 'Perawatan Diri', 'pcs', 900, 1500, 200),
    ('Shampo Botol 170ml', 'Perawatan Diri', 'btl', 21000, 26000, 20),
    ('Pasta Gigi 190g', 'Perawatan Diri', 'pcs', 11500, 14500, 30),
    ('Sikat Gigi', 'Perawatan Diri', 'pcs', 6000, 8500, 30),
    ('Pembalut Wanita', 'Perawatan Diri', 'pcs', 6500, 8500, 30),
    ('Popok Bayi M isi 10', 'Perawatan Diri', 'pcs', 26000, 31000, 15),
    ('Rokok Filter 12', 'Rokok', 'bks', 23500, 26000, 50),
    ('Rokok Kretek 12', 'Rokok', 'bks', 20000, 22500, 50),
    ('Rokok Mild 16', 'Rokok', 'bks', 29500, 32500, 40),
    ('Korek Api Gas', 'Lainnya', 'pcs', 2000, 3000, 60),
    // stok hampir habis (untuk notifikasi)
    ('Gas Elpiji 3kg (isi)', 'Lainnya', 'tbg', 18000, 22000, 3),
    ('Es Krim Cup', 'Snack', 'pcs', 3500, 5000, 4),
    ('Susu Formula 400g', 'Minuman', 'pcs', 52000, 59000, 2),
    ('Madu Botol 250ml', 'Minuman', 'btl', 32000, 40000, 3),
    ('Lampu LED 9W', 'Kebutuhan Rumah', 'pcs', 15000, 20000, 2),
  ];
  static const int _jumlahHampirHabis = 5;

  static Future<void> isiData() async {
    final db = await Db.instance;
    final now = DateTime.now();
    final hariIni = DateTime(now.year, now.month, now.day);
    final mulai = hariIni.subtract(const Duration(days: 14));
    final rnd = math.Random(19);

    // ---------- toko & akun ----------
    await Repo.saveSettings({
      'store_name': 'Toko Demo Makmur',
      'store_address': 'Jl. Contoh No. 1, Kota Madiun',
      'store_phone': '081330209797',
      'receipt_footer': 'Terima kasih atas kunjungan Anda\nAplikasi Demo - Warung Aplikasi Madiun',
    });
    await Repo.saveUser(name: 'Owner Demo', username: userOwner, pass: passOwner, role: 'owner');
    await Repo.saveUser(name: 'Kasir Demo', username: userKasir, pass: passKasir, role: 'kasir');
    const kasir = 'Kasir Demo', owner = 'Owner Demo';
    Activity.user = owner;

    // ---------- barang ----------
    final produk = <Product>[];
    for (var i = 0; i < _barang.length; i++) {
      final b = _barang[i];
      final hampirHabis = i >= _barang.length - _jumlahHampirHabis;
      final p = Product(
        barcode: await Repo.newBarcode(),
        name: b.$1,
        categoryId: await Repo.categoryId(b.$2),
        category: b.$2,
        unit: b.$3,
        buyPrice: b.$4,
        sellPrice: b.$5,
        stock: b.$6.toDouble(),
        minStock: hampirHabis ? 5 : (b.$6 >= 100 ? 24 : 6),
      );
      await Repo.saveProduct(p, user: owner, note: 'Stok awal (data demo)');
      produk.add(p);
    }
    final awal = dbDateTime(mulai.subtract(const Duration(hours: 4)));
    await db.rawUpdate("UPDATE stock_moves SET created_at=? WHERE type='awal'", [awal]);
    await db.rawUpdate("UPDATE stock_batches SET in_date=? WHERE source='awal'", [awal]);
    await db.rawUpdate('UPDATE products SET created_at=?, updated_at=?', [awal, awal]);
    final laku = produk.sublist(0, produk.length - _jumlahHampirHabis);

    // ---------- pemasok & pelanggan ----------
    final pemasok = <Supplier>[
      Supplier(name: 'CV Sumber Rejeki', phone: '081234500011', address: 'Jl. Pahlawan 10, Madiun'),
      Supplier(name: 'UD Sinar Grosir', phone: '081234500022', address: 'Pasar Besar Madiun'),
      Supplier(name: 'PT Distributor Jaya', phone: '081234500033', address: 'Jl. Raya Caruban'),
    ];
    for (final s in pemasok) {
      await Repo.saveSupplier(s);
    }
    final pelanggan = <Customer>[
      Customer(name: 'Bu Sri (Warung Sri)', phone: '085700001111', address: 'Jl. Melati 3'),
      Customer(name: 'Pak Budi', phone: '085700002222', address: 'Perum Griya Asri B2'),
      Customer(name: 'Mbak Rina', phone: '085700003333'),
    ];
    for (final c in pelanggan) {
      await Repo.saveCustomer(c);
    }

    // ---------- jadwal transaksi (urut waktu) ----------
    final jadwal = <(DateTime, int)>[]; // (waktu, 0=jual / 1..3=beli)
    for (var i = 0; i < 60; i++) {
      final hari = mulai.add(Duration(days: 1 + (i * 14) ~/ 60));
      var t = hari.add(Duration(hours: 7 + rnd.nextInt(14), minutes: rnd.nextInt(60)));
      if (t.isAfter(now)) t = now.subtract(Duration(minutes: 60 - i));
      jadwal.add((t, 0));
    }
    for (final (n, hari) in [(1, 3), (2, 8), (3, 12)]) {
      var t = mulai.add(Duration(days: hari, hours: 9, minutes: 15));
      if (t.isAfter(now)) t = now.subtract(const Duration(hours: 2));
      jadwal.add((t, n));
    }
    jadwal.sort((a, b) => a.$1.compareTo(b.$1));

    final urutHari = <String, int>{};
    var noJual = 0;
    for (final (waktu, jenis) in jadwal) {
      if (jenis == 0) {
        noJual++;
        // 1-4 jenis barang, 1-3 buah
        final pilih = <Product>{};
        final n = 1 + rnd.nextInt(4);
        while (pilih.length < n) {
          pilih.add(laku[rnd.nextInt(laku.length)]);
        }
        final lines = [
          for (final p in pilih) CartLine(p, qty: (1 + rnd.nextInt(3)).toDouble(), price: p.sellPrice),
        ];
        final total = lines.fold<int>(0, (a, l) => a + l.subtotal);
        final r = noJual % 10;
        final metode = r < 6 ? 'Tunai' : (r < 8 ? 'QRIS' : (r == 8 ? 'Transfer' : 'Debit'));
        var bayar = total;
        if (metode == 'Tunai') {
          final pecahan = total > 50000 ? 50000 : (total > 20000 ? 10000 : 5000);
          bayar = ((total + pecahan - 1) ~/ pecahan) * pecahan;
        }
        Customer? plg;
        var status = 'lunas';
        int? dibayar;
        if (noJual % 12 == 5) {
          plg = pelanggan[0]; // kasbon / piutang
          status = 'piutang';
          dibayar = 0;
          bayar = 0;
        } else if (noJual % 7 == 3) {
          plg = pelanggan[1 + noJual % 2];
        }
        final sale = await Repo.createSale(
          lines: lines,
          discount: 0,
          paid: bayar,
          method: status == 'lunas' ? metode : 'Tunai',
          user: noJual % 5 == 0 ? owner : kasir,
          customer: plg?.name ?? '',
          customerId: plg?.id,
          payStatus: status,
          paidAmount: dibayar,
          dueDate: status == 'piutang' ? dbDay(hariIni.add(const Duration(days: 7))) : '',
        );
        await _mundurkan('sales', sale.id!, sale.invoiceNo, 'TK', waktu, urutHari);
      } else {
        final sup = pemasok[jenis - 1];
        final pilih = <Product>{};
        while (pilih.length < 8) {
          pilih.add(laku[rnd.nextInt(laku.length)]);
        }
        final lines = [
          for (final p in pilih) CartLine(p, qty: (12 + rnd.nextInt(3) * 12).toDouble(), price: p.buyPrice),
        ];
        final pb = await Repo.createPurchase(
          lines: lines,
          user: owner,
          supplier: sup,
          refNo: 'FKT-${1000 + jenis * 37}',
          note: 'Data demo',
          payStatus: jenis == 3 ? 'hutang' : 'lunas',
          paidAmount: jenis == 3 ? 0 : null,
          dueDate: jenis == 3 ? dbDay(hariIni.add(const Duration(days: 14))) : '',
        );
        await _mundurkan('purchases', pb.id!, pb.invoiceNo, 'PB', waktu, urutHari);
      }
    }

    // ---------- biaya operasional ----------
    final biaya = [
      (2, 'Listrik', 350000, 'Token listrik'),
      (4, 'Plastik & Kemasan', 85000, 'Kantong plastik'),
      (7, 'Gaji Karyawan', 750000, 'Gaji mingguan kasir'),
      (10, 'Transport', 50000, 'Ambil barang ke grosir'),
      (13, 'Air', 60000, 'Air PDAM'),
    ];
    for (final (h, kat, jml, ket) in biaya) {
      var t = mulai.add(Duration(days: h, hours: 16));
      if (t.isAfter(now)) t = now;
      await Repo.saveExpense(date: t, category: kat, amount: jml, note: ket, user: owner);
    }

    await db.delete('logs');
    Activity.user = '';
    await Repo.saveSettings({'demo_terisi': '1'});
  }

  /// Transaksi dibuat dengan tanggal sekarang, lalu dimundurkan ke [waktu]
  /// (nomor nota ikut menyesuaikan tanggalnya).
  static Future<void> _mundurkan(String tabel, int id, String noLama, String prefix, DateTime waktu, Map<String, int> urut) async {
    final db = await Db.instance;
    final hari = '${waktu.year % 100}${waktu.month.toString().padLeft(2, '0')}${waktu.day.toString().padLeft(2, '0')}';
    final k = '$prefix$hari';
    urut[k] = (urut[k] ?? 0) + 1;
    final noBaru = '$prefix$hari-D${urut[k].toString().padLeft(3, '0')}';
    final t = dbDateTime(waktu);
    await db.rawUpdate('UPDATE $tabel SET created_at=?, invoice_no=? WHERE id=?', [t, noBaru, id]);
    await db.rawUpdate('UPDATE stock_moves SET created_at=?, ref=? WHERE ref=?', [t, noBaru, noLama]);
    await db.rawUpdate('UPDATE stock_batches SET in_date=?, ref=? WHERE ref=?', [t, noBaru, noLama]);
  }

  // ===================================================================
  //  GAMBAR AIR (WATERMARK)
  // ===================================================================
  static img.Image? _wmCache;

  /// Teks miring abu-abu (latar transparan), resolusi tinggi.
  static img.Image _gambar() {
    final c = _wmCache;
    if (c != null) return c;
    final font = img.arial48;
    var lebar = 0;
    for (final ch in teksWatermark.codeUnits) {
      lebar += font.characters[ch]?.xAdvance ?? 26;
    }
    final dasar = img.Image(width: lebar + 24, height: font.lineHeight + 24, numChannels: 4);
    final warna = img.ColorRgba8(100, 100, 100, 255);
    for (var dx = 0; dx < 3; dx++) {
      img.drawString(dasar, teksWatermark, font: font, x: 12 + dx, y: 12, color: warna);
    }
    final miring = img.copyRotate(dasar, angle: -22, interpolation: img.Interpolation.linear);
    _wmCache = miring;
    return miring;
  }

  static Uint8List? _pngCache;

  /// PNG semi transparan untuk Excel.
  static Uint8List pngWatermark() {
    final c = _pngCache;
    if (c != null) return c;
    final im = img.Image.from(_gambar());
    for (final p in im) {
      if (p.a > 0) p.a = (p.a * 0.35).round();
    }
    final hasil = Uint8List.fromList(img.encodePng(im));
    _pngCache = hasil;
    return hasil;
  }

  static int get pngLebar => _gambar().width;
  static int get pngTinggi => _gambar().height;

  /// Perintah ESC/POS (GS v 0) berisi gambar air untuk printer thermal.
  /// Dicetak tipis (titik berselang) agar tetap terbaca seperti cap air.
  static final Map<int, List<int>> _escCache = {};
  static List<int> escPos(int paperDots) {
    final c = _escCache[paperDots];
    if (c != null) return c;
    final src = _gambar();
    final w = paperDots;
    final h = (src.height * w / src.width).round();
    final im = img.copyResize(src, width: w, height: h, interpolation: img.Interpolation.average);
    final bytesPerRow = (w + 7) ~/ 8;
    final out = <int>[0x1B, 0x61, 0x00];
    for (var y0 = 0; y0 < h; y0 += 24) {
      final rows = (h - y0) < 24 ? (h - y0) : 24;
      out.addAll([0x1D, 0x76, 0x30, 0x00, bytesPerRow & 0xFF, (bytesPerRow >> 8) & 0xFF, rows & 0xFF, (rows >> 8) & 0xFF]);
      for (var y = y0; y < y0 + rows; y++) {
        for (var bx = 0; bx < bytesPerRow; bx++) {
          var b = 0;
          for (var k = 0; k < 8; k++) {
            final x = bx * 8 + k;
            if (x >= w) continue;
            final p = im.getPixel(x, y);
            final hitam = p.a > 90 && (x + y).isEven; // pola selang-seling = tampak abu-abu
            if (hitam) b |= 0x80 >> k;
          }
          out.add(b);
        }
      }
    }
    out.add(0x0A);
    _escCache[paperDots] = out;
    return out;
  }

  /// Teks miring untuk PDF (dipakai sebagai lapisan depan halaman).
  static pw.Widget pdfWatermark({double fontSize = 26}) => pw.Center(
        child: pw.Transform.rotate(
          angle: 0.5,
          child: pw.Opacity(
            opacity: 0.16,
            child: pw.Text(teksWatermark,
                style: pw.TextStyle(fontSize: fontSize, fontWeight: pw.FontWeight.bold, color: PdfColors.grey800)),
          ),
        ),
      );

  /// PageTheme halaman PDF dengan gambar air di tengah setiap halaman.
  static pw.PageTheme pageTheme(PdfPageFormat format, pw.EdgeInsets margin) => pw.PageTheme(
        pageFormat: format,
        margin: margin,
        buildForeground: (c) => pw.FullPage(ignoreMargins: true, child: pdfWatermark()),
      );
}
