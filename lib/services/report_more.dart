import '../app_state.dart';
import '../db/database.dart';
import '../models.dart';
import '../utils/format.dart';
import 'export.dart';

/// Laporan tambahan — semuanya bisa diekspor ke PDF & Excel (.xlsx)
class ReportMore {
  static const Map<String, String> moveLabels = {
    'jual': 'Penjualan',
    'beli': 'Pembelian',
    'opname': 'Stok opname',
    'koreksi': 'Koreksi stok',
    'awal': 'Stok awal',
    'batal-jual': 'Batal penjualan',
    'batal-beli': 'Batal pembelian',
    'retur-jual': 'Retur penjualan',
    'retur-beli': 'Retur ke supplier',
    'batal-retur': 'Batal retur',
    'kadaluwarsa': 'Buang kadaluwarsa',
  'titip-masuk': 'Titipan masuk (konsinyasi)',
  'titip-retur': 'Retur ke penitip',
    'import': 'Impor data',
  };

  static Future<void> profitItems(AppState app, DateTime from, DateTime to, {required bool pdf}) async {
    final l = await Repo.itemProfit(from, to);
    final omzet = l.fold<int>(0, (a, e) => a + e.$3);
    final laba = l.fold<int>(0, (a, e) => a + e.$4);
    await TableExport.run(app,
        title: 'Laba per Barang',
        subtitle: ReportExport.period(from, to),
        headers: ['No', 'Barang', 'Terjual', 'Omzet', 'Modal', 'Laba'],
        rows: [
          for (var i = 0; i < l.length; i++) [i + 1, l[i].$1, l[i].$2, l[i].$3, l[i].$3 - l[i].$4, l[i].$4],
        ],
        numeric: {0, 2, 3, 4, 5},
        flex: [0.5, 4, 1, 1.5, 1.5, 1.5],
        summary: [('Omzet', rp(omzet)), ('Laba kotor', rp(laba))],
        pdf: pdf,
        fileBase: 'Laba_per_Barang');
  }

  static Future<void> expenses(AppState app, DateTime from, DateTime to, {required bool pdf}) async {
    final l = await Repo.expenses(from, to);
    final total = l.fold<int>(0, (a, e) => a + e.amount);
    await TableExport.run(app,
        title: 'Laporan Pengeluaran',
        subtitle: ReportExport.period(from, to),
        headers: ['Tanggal', 'Kategori', 'Keterangan', 'Oleh', 'Jumlah'],
        rows: [for (final e in l) [dbDateTime(e.date), e.category, e.note, e.userName, e.amount]],
        numeric: {4},
        flex: [1.5, 1.5, 4, 1.2, 1.5],
        summary: [('Total', rp(total)), ('Jumlah', '${l.length} data')],
        pdf: pdf,
        fileBase: 'Pengeluaran');
  }

  static Future<void> balances(AppState app, String type, {required bool pdf, bool all = false}) async {
    final l = await Repo.balances(type, onlyOpen: !all);
    final p = type == 'piutang';
    await TableExport.run(app,
        title: p ? 'Laporan Piutang Pelanggan' : 'Laporan Hutang Supplier',
        subtitle: 'Per ${fmtDayName(DateTime.now())}${all ? ' (termasuk lunas)' : ''}',
        headers: ['No. Nota', 'Tanggal', p ? 'Pelanggan' : 'Supplier', 'Jatuh Tempo', 'Total', 'Dibayar', 'Retur', 'Sisa'],
        rows: [
          for (final b in l)
            [b.refNo, dbDay(b.date), b.party, b.dueDate.isEmpty ? '-' : b.dueDate, b.total, b.paid, b.returned, b.remaining],
        ],
        numeric: {4, 5, 6, 7},
        flex: [1.6, 1.2, 2.4, 1.2, 1.3, 1.3, 1.1, 1.3],
        summary: [
          ('Total sisa', rp(l.fold<int>(0, (a, b) => a + (b.remaining > 0 ? b.remaining : 0)))),
          ('Lewat jatuh tempo', '${l.where((b) => b.isOverdue).length} nota'),
        ],
        pdf: pdf,
        fileBase: p ? 'Piutang' : 'Hutang');
  }

  static Future<void> payments(AppState app, String type, DateTime from, DateTime to, {required bool pdf}) async {
    final l = (await Repo.payments(type, from: from, to: to)).where((e) => e.status == 0).toList();
    final p = type == 'piutang';
    await TableExport.run(app,
        title: p ? 'Penerimaan Cicilan Piutang' : 'Pembayaran Hutang',
        subtitle: ReportExport.period(from, to),
        headers: ['Waktu', 'No. Nota', p ? 'Pelanggan' : 'Supplier', 'Metode', 'Oleh', 'Keterangan', 'Jumlah'],
        rows: [for (final e in l) [dbDateTime(e.date), e.refNo, e.party, e.method, e.userName, e.note, e.amount]],
        numeric: {6},
        flex: [1.6, 1.5, 2, 1, 1, 2.4, 1.3],
        summary: [('Total', rp(l.fold<int>(0, (a, e) => a + e.amount)))],
        pdf: pdf,
        fileBase: p ? 'Cicilan_Piutang' : 'Bayar_Hutang');
  }

  static Future<void> returns(AppState app, DateTime from, DateTime to, {required bool pdf}) async {
    final l = await Repo.returns(from, to);
    await TableExport.run(app,
        title: 'Laporan Retur',
        subtitle: ReportExport.period(from, to),
        headers: ['No. Retur', 'Waktu', 'Jenis', 'Nota Asal', 'Pihak', 'Penyelesaian', 'Status', 'Total'],
        rows: [
          for (final x in l)
            [
              x.no,
              dbDateTime(x.createdAt),
              x.type == 'jual' ? 'Penjualan' : 'Pembelian',
              x.refNo,
              x.party,
              x.settleLabel,
              x.status == 0 ? 'Aktif' : 'Batal',
              x.total,
            ],
        ],
        numeric: {7},
        flex: [1.5, 1.6, 1.1, 1.5, 1.8, 1.5, 0.9, 1.3],
        summary: [
          ('Retur penjualan', rp(l.where((x) => x.status == 0 && x.type == 'jual').fold<int>(0, (a, x) => a + x.total))),
          ('Retur pembelian', rp(l.where((x) => x.status == 0 && x.type == 'beli').fold<int>(0, (a, x) => a + x.total))),
        ],
        pdf: pdf,
        fileBase: 'Retur');
  }

  static Future<void> stockMoves(AppState app, DateTime from, DateTime to, {required bool pdf}) async {
    final l = await Repo.stockMoves(from: from, to: to, limit: 20000);
    await TableExport.run(app,
        title: 'Riwayat Mutasi Stok',
        subtitle: ReportExport.period(from, to),
        headers: ['Waktu', 'Barang', 'Jenis', 'Jumlah', 'Stok Akhir', 'Ref', 'Oleh', 'Keterangan'],
        rows: [
          for (final m in l) [dbDateTime(m.date), m.productName, moveLabels[m.type] ?? m.type, m.qty, m.stockAfter, m.ref, m.userName, m.note],
        ],
        numeric: {3, 4},
        flex: [1.6, 3, 1.4, 0.9, 0.9, 1.4, 1, 2],
        pdf: pdf,
        fileBase: 'Mutasi_Stok');
  }

  static Future<void> expiry(AppState app, {required bool pdf}) async {
    final days = app.i('expiry_days', 30);
    final l = await Repo.expiring(days: days);
    await TableExport.run(app,
        title: 'Barang Mendekati Kadaluwarsa',
        subtitle: 'Batas H-$days • per ${fmtDayName(DateTime.now())}',
        headers: ['Barang', 'Barcode', 'Kadaluwarsa', 'Sisa Hari', 'Qty', 'Nilai Modal'],
        rows: [
          for (final e in l) [e.name, e.barcode, e.expiry, e.daysLeft ?? 0, e.qty, (e.qty * e.buyPrice).round()],
        ],
        numeric: {3, 4, 5},
        flex: [3, 1.6, 1.3, 0.9, 0.9, 1.3],
        summary: [('Batch', '${l.length}'), ('Sudah lewat', '${l.where((e) => e.isExpired).length}')],
        pdf: pdf,
        fileBase: 'Kadaluwarsa');
  }

  static Future<void> customers(AppState app, {required bool pdf}) async {
    final l = await Repo.customers('');
    final open = await Repo.balances('piutang');
    int owed(Customer c) => open.where((b) => b.partyId == c.id).fold<int>(0, (a, b) => a + b.remaining);
    await TableExport.run(app,
        title: 'Daftar Pelanggan',
        headers: ['Nama', 'Telepon', 'Alamat', 'Diskon %', 'Harga Khusus', 'Sisa Piutang'],
        rows: [for (final c in l) [c.name, c.phone, c.address, c.discountPct, c.priceCount, owed(c)]],
        numeric: {3, 4, 5},
        flex: [2, 1.4, 3, 0.8, 0.9, 1.3],
        pdf: pdf,
        fileBase: 'Pelanggan');
  }
}
