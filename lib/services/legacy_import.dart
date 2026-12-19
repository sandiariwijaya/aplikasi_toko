import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../app_state.dart';
import '../db/database.dart';
import '../utils/format.dart';
import 'backup.dart';
import 'photo.dart';
import 'xlsx.dart';

/// Hasil impor dari aplikasi lama
class LegacyResult {
  final String? error;
  final Map<String, int> counts;
  LegacyResult({this.error, this.counts = const {}});
  bool get ok => error == null;
}

/// Impor backup dari aplikasi lama "Toko Bahan Bangunan / Kasir Lokal"
/// (file Backup_Database_Toko_*.zip berisi *.db + folder fotos/, atau file .db langsung).
/// Data karyawan, absensi, gaji & pinjaman TIDAK diimpor.
class LegacyImport {
  /// true bila file (zip / db) adalah backup aplikasi lama
  static Future<bool> isLegacy(String path) async {
    try {
      final f = File(path);
      final head = await f.openRead(0, 16).fold<List<int>>([], (a, b) => a..addAll(b));
      final h = Uint8List.fromList(head);
      if (ZipReader.isZip(h)) {
        final z = ZipReader.read(await f.readAsBytes(), want: (n) => n.toLowerCase().endsWith('.db'));
        return z.isNotEmpty;
      }
      if (String.fromCharCodes(head.take(15)) != 'SQLite format 3') return false;
      return _checkDb(path);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _checkDb(String path) async {
    Database? d;
    try {
      d = await openDatabase(path, readOnly: true, singleInstance: false);
      final t = await d.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name IN ('stores','products','sales','stock_batches')");
      if (t.length < 4) return false;
      final cols = await d.rawQuery('PRAGMA table_info(products)');
      return cols.any((c) => c['name'] == 'nama') && cols.any((c) => c['name'] == 'harga_jual');
    } catch (_) {
      return false;
    } finally {
      try {
        await d?.close();
      } catch (_) {}
    }
  }

  static int _n(Object? v) => v == null ? 0 : (v is num ? v.round() : (num.tryParse(v.toString()) ?? 0).round());
  static double _d(Object? v) => v == null ? 0 : (v is num ? v.toDouble() : (double.tryParse(v.toString()) ?? 0));
  static String _s(Object? v) => v == null ? '' : v.toString().trim();

  /// '2026-11-18T06:11:49.734' -> '2026-11-18 06:11:49'
  static String _dt(Object? v, [String fallback = '']) {
    var s = _s(v);
    if (s.isEmpty) return fallback.isEmpty ? dbDateTime(DateTime.now()) : fallback;
    s = s.replaceFirst('T', ' ');
    if (s.length >= 19) return s.substring(0, 19);
    if (s.length == 10) return '$s 00:00:00';
    return s;
  }

  /// created_at di aplikasi lama tersimpan dalam UTC -> ubah ke jam lokal
  static String _utc(Object? v) {
    final s = _dt(v);
    final d = DateTime.tryParse('${s.replaceFirst(' ', 'T')}Z');
    return d == null ? s : dbDateTime(d.toLocal());
  }

  static String _day(Object? v) {
    final s = _s(v);
    return s.length >= 10 ? s.substring(0, 10) : s;
  }

  static String _method(String m) => switch (m.toLowerCase()) {
        '' || 'tunai' || 'cash' => 'Tunai',
        'qris' => 'QRIS',
        'transfer' || 'tf' => 'Transfer',
        'debit' => 'Debit',
        _ => m[0].toUpperCase() + m.substring(1),
      };

  static String _baseName(String p) => p.replaceAll('\\', '/').split('/').last;

  /// Jalankan impor. Semua data barang & transaksi saat ini DIGANTI (backup otomatis dibuat dulu).
  static Future<LegacyResult> run(String path, AppState app) async {
    final tmpDir = await getTemporaryDirectory();
    final tmp = File('${tmpDir.path}/legacy_import.db');
    final photos = <String, Uint8List>{};
    try {
      final bytes = await File(path).readAsBytes();
      if (ZipReader.isZip(bytes)) {
        final z = ZipReader.read(bytes, want: (n) {
          final l = n.toLowerCase();
          return l.endsWith('.db') || l.contains('fotos/') || l.contains('foto/');
        });
        final dbName = z.keys.firstWhere((k) => k.toLowerCase().endsWith('.db'), orElse: () => '');
        if (dbName.isEmpty) return LegacyResult(error: 'File .db tidak ditemukan di dalam zip');
        await tmp.writeAsBytes(z[dbName]!, flush: true);
        z.forEach((k, v) {
          if (!k.toLowerCase().endsWith('.db')) photos[_baseName(k)] = v;
        });
      } else {
        await File(path).copy(tmp.path);
      }
    } catch (e) {
      return LegacyResult(error: 'Gagal membaca file: $e');
    }
    if (!await _checkDb(tmp.path)) return LegacyResult(error: 'File bukan backup aplikasi toko lama (tabel tidak cocok)');

    // backup data sekarang dulu
    try {
      await BackupService.run(app);
    } catch (_) {}

    final src = await openDatabase(tmp.path, readOnly: true, singleInstance: false);
    final counts = <String, int>{};
    try {
      Future<List<Map<String, Object?>>> q(String table, {String? order}) async {
        final t = await src.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name=?", [table]);
        if (t.isEmpty) return [];
        return src.query(table, orderBy: order ?? 'id');
      }

      final users = await q('users');
      final userName = <int, String>{for (final u in users) _n(u['id']): _s(u['nama_lengkap']).isEmpty ? _s(u['username']) : _s(u['nama_lengkap'])};
      String who(Object? id) => userName[_n(id)] ?? 'Impor';

      final cats = await q('categories');
      final sups = await q('suppliers');
      final supName = {for (final s in sups) _n(s['id']): _s(s['nama'])};
      final custs = await q('customers');
      final custName = {for (final c in custs) _n(c['id']): _s(c['nama'])};
      final prods = await q('products');
      final prod = {for (final p in prods) _n(p['id']): p};

      // salin foto barang
      final photoPath = <int, String>{};
      if (photos.isNotEmpty) {
        final dir = await PhotoService.dir();
        for (final p in prods) {
          final fp = _s(p['foto_path']);
          if (fp.isEmpty) continue;
          final b = photos[_baseName(fp)];
          if (b == null) continue;
          final f = File('${dir.path}/imp_${_baseName(fp)}');
          await f.writeAsBytes(b, flush: true);
          photoPath[_n(p['id'])] = f.path;
        }
      }

      final sales = await q('sales');
      final saleItems = await q('sale_items');
      final purchases = await q('purchases');
      final purItems = await q('purchase_items');
      final debts = await q('debts');
      final recvs = await q('receivables');
      final pays = await q('payments');
      final sRet = await q('sale_returns');
      final sRetI = await q('sale_return_items');
      final pRet = await q('purchase_returns');
      final pRetI = await q('purchase_return_items');
      final batches = await q('stock_batches');
      final moves = await q('stock_movements', order: 'created_at, id');
      final exps = await q('expenses');
      final cprices = await q('customer_prices');
      final stores = await q('stores');

      final debtByPur = {for (final d in debts) _n(d['purchase_id']): d};
      final debtById = {for (final d in debts) _n(d['id']): d};
      final recvBySale = {for (final r in recvs) _n(r['sale_id']): r};
      final recvById = {for (final r in recvs) _n(r['id']): r};
      final saleNo = {for (final s in sales) _n(s['id']): _s(s['no_transaksi'])};
      final purNo = {for (final p in purchases) _n(p['id']): _s(p['no_transaksi'])};
      final saleCust = {for (final s in sales) _n(s['id']): _n(s['customer_id'])};
      final purSup = {for (final p in purchases) _n(p['id']): _n(p['supplier_id'])};

      // hpp per penjualan (harga beli dari master barang)
      final hpp = <int, int>{};
      for (final it in saleItems) {
        final p = prod[_n(it['product_id'])];
        hpp[_n(it['sale_id'])] = (hpp[_n(it['sale_id'])] ?? 0) + (_d(it['qty']) * _d(p?['harga_beli'])).round();
      }

      final db = await Db.instance;
      await db.transaction((tx) async {
        for (final t in [
          'products',
          'categories',
          'suppliers',
          'sales',
          'sale_items',
          'purchases',
          'purchase_items',
          'stock_moves',
          'expenses',
          'customers',
          'customer_prices',
          'payments',
          'stock_batches',
          'returns',
          'return_items',
        ]) {
          await tx.delete(t);
        }
        final b = tx.batch();

        // pengguna lama ditambahkan (password lama tetap berlaku)
        final existing = (await tx.query('users', columns: ['username'])).map((e) => _s(e['username']).toLowerCase()).toSet();
        var nu = 0;
        for (final u in users) {
          final un = _s(u['username']).toLowerCase();
          if (un.isEmpty || existing.contains(un)) continue;
          final role = _s(u['role']).toLowerCase();
          b.insert('users', {
            'name': userName[_n(u['id'])],
            'username': un,
            'pass': _s(u['password_hash']),
            'salt': _s(u['salt']),
            'role': const ['owner', 'admin', 'kasir', 'gudang'].contains(role) ? role : 'kasir',
            'active': _n(u['aktif']) == 0 ? 0 : 1,
            'created_at': _dt(u['created_at']),
          });
          nu++;
        }
        counts['pengguna'] = nu;

        for (final c in cats) {
          b.insert('categories', {'id': _n(c['id']), 'name': _s(c['nama'])}, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        for (final s in sups) {
          b.insert('suppliers', {'id': _n(s['id']), 'name': _s(s['nama']), 'phone': _s(s['telepon']) == '-' ? '' : _s(s['telepon']), 'address': _s(s['alamat']) == '-' ? '' : _s(s['alamat']), 'note': ''});
        }
        for (final c in custs) {
          b.insert('customers', {
            'id': _n(c['id']),
            'name': _s(c['nama']),
            'phone': _s(c['telepon']),
            'address': _s(c['alamat']),
            'discount_pct': _d(c['diskon_persen']),
            'note': '',
            'created_at': _dt(c['created_at']),
          });
        }
        for (final c in cprices) {
          b.insert('customer_prices', {'customer_id': _n(c['customer_id']), 'product_id': _n(c['product_id']), 'price': _n(c['harga_khusus'])},
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
        for (final p in prods) {
          final id = _n(p['id']);
          b.insert('products', {
            'id': id,
            'barcode': _s(p['kode']),
            'name': _s(p['nama']),
            'category_id': p['category_id'] == null ? null : _n(p['category_id']),
            'unit': _s(p['satuan']).isEmpty ? 'pcs' : _s(p['satuan']),
            'buy_price': _n(p['harga_beli']),
            'sell_price': _n(p['harga_jual']),
            'stock': _d(p['stok']),
            'min_stock': _d(p['stok_minimum']),
            'active': _n(p['aktif']) == 0 ? 0 : 1,
            'photo': photoPath[id] ?? '',
            'expiry': _day(p['tanggal_kadaluwarsa']),
            'created_at': _dt(p['created_at']),
            'updated_at': _dt(p['created_at']),
          });
        }
        counts['barang'] = prods.length;

        // ---- penjualan
        for (final s in sales) {
          final id = _n(s['id']);
          final total = _n(s['total']);
          final st = _s(s['status_bayar']).toLowerCase();
          final r = recvBySale[id];
          String pay = 'lunas';
          int paidAmount = -1;
          var due = '';
          if (r != null || (st.isNotEmpty && st != 'lunas')) {
            final owed = r == null ? total - _n(s['dibayar']) : _n(r['total']);
            paidAmount = (total - owed).clamp(0, total).toInt();
            final lunas = r != null && _s(r['status']) == 'lunas';
            pay = lunas ? 'lunas_cicil' : (paidAmount > 0 ? 'sebagian' : 'piutang');
            due = r == null ? '' : _day(r['jatuh_tempo']);
          }
          final cid = _n(s['customer_id']);
          final cash = _n(s['uang_bayar']);
          final dikirim = _s(s['metode_pengiriman']).toLowerCase() == 'dikirim';
          b.insert('sales', {
            'id': id,
            'invoice_no': _s(s['no_transaksi']),
            'created_at': _dt(s['tanggal'], _utc(s['created_at'])),
            'user_name': who(s['user_id']),
            'customer': cid > 0 ? (custName[cid] ?? '') : '',
            'customer_id': cid > 0 ? cid : null,
            'subtotal': _n(s['subtotal']),
            'discount': _n(s['diskon']),
            'total': total,
            'paid': cash > 0 ? cash : (pay == 'lunas' ? total : (paidAmount < 0 ? 0 : paidAmount)),
            'change_amt': _n(s['kembalian']),
            'method': _method(_s(s['metode_bayar'])),
            'note': _s(s['catatan']),
            'status': 0,
            'void_reason': '',
            'hpp': hpp[id] ?? 0,
            'pay_status': pay,
            'paid_amount': paidAmount,
            'due_date': due,
            'delivery': dikirim ? 'dikirim' : 'diambil',
            'address': _s(s['alamat_pengiriman']),
            'phone': '',
            'shipping': _n(s['ongkos_kirim']),
          });
        }
        counts['penjualan'] = sales.length;
        for (final it in saleItems) {
          final p = prod[_n(it['product_id'])];
          b.insert('sale_items', {
            'sale_id': _n(it['sale_id']),
            'product_id': _n(it['product_id']),
            'name': _s(p?['nama']).isEmpty ? 'Barang #${_n(it['product_id'])}' : _s(p?['nama']),
            'barcode': _s(p?['kode']),
            'unit': _s(p?['satuan']).isEmpty ? 'pcs' : _s(p?['satuan']),
            'qty': _d(it['qty']),
            'buy_price': _n(p?['harga_beli']),
            'price': _n(it['harga_satuan']),
            'discount': 0,
            'subtotal': _n(it['subtotal']),
          });
        }

        // ---- pembelian
        for (final pb in purchases) {
          final id = _n(pb['id']);
          final total = _n(pb['total']);
          final d = debtByPur[id];
          String pay = 'lunas';
          int paidAmount = -1;
          var due = '';
          final st = _s(pb['status_bayar']).toLowerCase();
          if (d != null || (st.isNotEmpty && st != 'lunas')) {
            final owed = d == null ? total - _n(pb['dibayar']) : _n(d['total']);
            paidAmount = (total - owed).clamp(0, total).toInt();
            final lunas = d != null && _s(d['status']) == 'lunas';
            pay = lunas ? 'lunas_cicil' : (paidAmount > 0 ? 'sebagian' : 'hutang');
            due = d == null ? '' : _day(d['jatuh_tempo']);
          }
          final sid = _n(pb['supplier_id']);
          b.insert('purchases', {
            'id': id,
            'invoice_no': _s(pb['no_transaksi']),
            'ref_no': '',
            'created_at': _dt(pb['tanggal'], _utc(pb['created_at'])),
            'user_name': who(pb['user_id']),
            'supplier_id': sid > 0 ? sid : null,
            'supplier_name': supName[sid] ?? '',
            'total': total,
            'note': _s(pb['catatan']),
            'status': 0,
            'void_reason': '',
            'pay_status': pay,
            'paid_amount': paidAmount,
            'due_date': due,
          });
        }
        counts['pembelian'] = purchases.length;
        for (final it in purItems) {
          final p = prod[_n(it['product_id'])];
          b.insert('purchase_items', {
            'purchase_id': _n(it['purchase_id']),
            'product_id': _n(it['product_id']),
            'name': _s(p?['nama']).isEmpty ? 'Barang #${_n(it['product_id'])}' : _s(p?['nama']),
            'unit': _s(p?['satuan']).isEmpty ? 'pcs' : _s(p?['satuan']),
            'qty': _d(it['qty']),
            'buy_price': _n(it['harga_satuan']),
            'subtotal': _n(it['subtotal']),
            'expiry': '',
          });
        }

        // ---- cicilan piutang / hutang
        var np = 0;
        for (final pm in pays) {
          final tipe = _s(pm['tipe']).toLowerCase();
          final hutang = tipe == 'hutang';
          final ref = hutang ? debtById[_n(pm['ref_id'])] : recvById[_n(pm['ref_id'])];
          if (ref == null) continue;
          final refId = hutang ? _n(ref['purchase_id']) : _n(ref['sale_id']);
          b.insert('payments', {
            'type': hutang ? 'hutang' : 'piutang',
            'ref_id': refId,
            'ref_no': hutang ? (purNo[refId] ?? '') : (saleNo[refId] ?? ''),
            'party': hutang ? (supName[purSup[refId] ?? 0] ?? '') : (custName[saleCust[refId] ?? 0] ?? ''),
            'amount': _n(pm['jumlah']),
            'method': 'Tunai',
            'note': _s(pm['catatan']),
            'created_at': _dt(pm['tanggal'], _dt(pm['created_at'])),
            'user_name': who(pm['user_id']),
            'status': 0,
          });
          np++;
        }
        counts['cicilan'] = np;

        // ---- retur
        for (final r in sRet) {
          final sid = _n(r['sale_id']);
          final m = _s(r['metode_pengembalian']).toLowerCase();
          final cid = _n(r['customer_id']) > 0 ? _n(r['customer_id']) : (saleCust[sid] ?? 0);
          b.insert('returns', {
            'id': _n(r['id']),
            'return_no': _s(r['no_retur']),
            'type': 'jual',
            'ref_id': sid > 0 ? sid : null,
            'ref_no': saleNo[sid] ?? '',
            'created_at': _dt(r['tanggal'], _dt(r['created_at'])),
            'user_name': who(r['user_id']),
            'party': custName[cid] ?? '',
            'total': _n(r['total']),
            'settle': m.contains('piutang') || m.contains('potong') ? 'potong' : (m.contains('tukar') || m.contains('ganti') ? 'tukar' : 'uang'),
            'note': _s(r['alasan']),
            'status': 0,
            'void_reason': '',
          });
        }
        for (final it in sRetI) {
          final p = prod[_n(it['product_id'])];
          b.insert('return_items', {
            'return_id': _n(it['sale_return_id']),
            'product_id': _n(it['product_id']),
            'name': _s(p?['nama']),
            'unit': _s(p?['satuan']).isEmpty ? 'pcs' : _s(p?['satuan']),
            'qty': _d(it['qty']),
            'price': _n(it['harga_satuan']),
            'buy_price': _n(p?['harga_beli']),
            'subtotal': _n(it['subtotal']),
            'cond': 'bagus',
          });
        }
        // id retur pembelian digeser agar tidak bentrok dengan retur penjualan
        final shift = sRet.fold<int>(0, (a, r) => _n(r['id']) > a ? _n(r['id']) : a);
        for (final r in pRet) {
          final pid = _n(r['purchase_id']);
          final m = _s(r['metode_pengembalian']).toLowerCase();
          final sid = _n(r['supplier_id']) > 0 ? _n(r['supplier_id']) : (purSup[pid] ?? 0);
          b.insert('returns', {
            'id': shift + _n(r['id']),
            'return_no': _s(r['no_retur']),
            'type': 'beli',
            'ref_id': pid > 0 ? pid : null,
            'ref_no': purNo[pid] ?? '',
            'created_at': _dt(r['tanggal'], _dt(r['created_at'])),
            'user_name': who(r['user_id']),
            'party': supName[sid] ?? '',
            'total': _n(r['total']),
            'settle': m.contains('hutang') || m.contains('potong') ? 'potong' : (m.contains('ganti') || m.contains('tukar') ? 'ganti' : 'uang'),
            'note': _s(r['alasan']),
            'status': 0,
            'void_reason': '',
          });
        }
        for (final it in pRetI) {
          final p = prod[_n(it['product_id'])];
          b.insert('return_items', {
            'return_id': shift + _n(it['purchase_return_id']),
            'product_id': _n(it['product_id']),
            'name': _s(p?['nama']),
            'unit': _s(p?['satuan']).isEmpty ? 'pcs' : _s(p?['satuan']),
            'qty': _d(it['qty']),
            'price': _n(it['harga_satuan']),
            'buy_price': _n(it['harga_satuan']),
            'subtotal': _n(it['subtotal']),
            'cond': 'bagus',
          });
        }
        counts['retur'] = sRet.length + pRet.length;

        // ---- batch stok (kadaluwarsa)
        const srcMap = {'stok_awal': 'awal', 'pembelian': 'beli', 'penyesuaian': 'koreksi', 'retur_penjualan': 'retur-jual'};
        for (final bt in batches) {
          if (prod[_n(bt['product_id'])] == null) continue;
          b.insert('stock_batches', {
            'product_id': _n(bt['product_id']),
            'in_date': _dt(bt['tanggal_masuk'], _dt(bt['created_at'])),
            'expiry': _day(bt['tanggal_kadaluwarsa']),
            'qty_in': _d(bt['qty_awal']),
            'qty_left': _d(bt['qty_sisa']),
            'source': srcMap[_s(bt['sumber'])] ?? _s(bt['sumber']),
            'ref': _s(bt['referensi']),
          });
        }

        // ---- riwayat stok: stok akhir dihitung mundur dari stok sekarang
        final running = <int, double>{for (final p in prods) _n(p['id']): _d(p['stok'])};
        final after = List<double>.filled(moves.length, 0);
        for (var i = moves.length - 1; i >= 0; i--) {
          final m = moves[i];
          final pid = _n(m['product_id']);
          final cur = running[pid] ?? 0;
          after[i] = cur;
          final qty = _d(m['jumlah']) * (_s(m['tipe']) == 'keluar' ? -1 : 1);
          running[pid] = cur - qty;
        }
        for (var i = 0; i < moves.length; i++) {
          final m = moves[i];
          final pid = _n(m['product_id']);
          final out = _s(m['tipe']) == 'keluar';
          final ref = _s(m['referensi']).toLowerCase();
          final type = ref.startsWith('produk')
              ? 'awal'
              : ref.startsWith('pur')
                  ? (out ? 'retur-beli' : 'beli')
                  : ref.startsWith('sal')
                      ? (out ? 'jual' : 'retur-jual')
                      : 'koreksi';
          b.insert('stock_moves', {
            'product_id': pid,
            'product_name': _s(prod[pid]?['nama']),
            'created_at': _utc(m['created_at']),
            'type': type,
            'qty': _d(m['jumlah']) * (out ? -1 : 1),
            'stock_after': after[i],
            'ref': _s(m['referensi']),
            'user_name': who(m['user_id']),
            'note': _s(m['keterangan']),
          });
        }
        counts['riwayat stok'] = moves.length;

        for (final e in exps) {
          b.insert('expenses', {
            'created_at': _dt(e['tanggal'], _dt(e['created_at'])),
            'category': _s(e['kategori']).isEmpty ? 'Lainnya' : _s(e['kategori']),
            'amount': _n(e['jumlah']),
            'note': _s(e['keterangan']),
            'user_name': who(e['user_id']),
          });
        }
        counts['pengeluaran'] = exps.length;
        await b.commit(noResult: true);

        // samakan batch dengan stok & isi kadaluwarsa terdekat
        for (final p in prods) {
          await Repo.syncBatches(tx, _n(p['id']), source: 'import', ref: 'impor');
        }
      });

      // pengaturan toko
      if (stores.isNotEmpty) {
        final st = stores.first;
        int? color(String hex) {
          final h = hex.replaceAll('#', '').trim();
          if (h.length != 6) return null;
          final v = int.tryParse(h, radix: 16);
          return v == null ? null : 0xFF000000 | v;
        }

        final kv = <String, String>{};
        if (_s(st['nama_toko']).isNotEmpty) kv['store_name'] = _s(st['nama_toko']);
        if (_s(st['alamat']).isNotEmpty) kv['store_address'] = _s(st['alamat']);
        if (_s(st['telepon']).isNotEmpty) kv['store_phone'] = _s(st['telepon']);
        if (_s(st['footer_struk']).isNotEmpty) kv['receipt_footer'] = _s(st['footer_struk']);
        final pc = color(_s(st['warna_primer'])), ac = color(_s(st['warna_aksen']));
        if (pc != null) kv['ui_custom_color'] = '$pc';
        if (ac != null) kv['ui_accent'] = '$ac';
        final font = _s(st['font_family']).replaceAll(' ', '');
        if (const ['Poppins', 'Lato', 'Ubuntu', 'FiraSans'].contains(font)) kv['ui_font'] = font;
        final r = _n(st['pembulatan_diskon']);
        if (const [0, 25, 50, 100].contains(r)) kv['disc_round'] = '$r';
        final h = _n(st['notif_h_kadaluwarsa']);
        if (h > 0) kv['expiry_days'] = '$h';
        if (kv.isNotEmpty) await Repo.saveSettings(kv);
      }
      counts['foto'] = photoPath.length;
      return LegacyResult(counts: counts);
    } catch (e) {
      return LegacyResult(error: 'Impor gagal: $e');
    } finally {
      try {
        await src.close();
      } catch (_) {}
    }
  }
}
