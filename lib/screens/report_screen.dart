import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../db/database.dart';
import '../models.dart';
import '../services/export.dart';
import '../services/report_more.dart';
import '../services/printer.dart';
import '../utils/format.dart';
import '../widgets/common.dart';
import '../widgets/details.dart';

class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key});

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  DateTime _from = dayStart(DateTime.now());
  DateTime _to = dayStart(DateTime.now());
  ReportData? _d;
  bool _loading = true;
  int _ver = -1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final d = await Repo.report(_from, _to);
    if (!mounted) return;
    setState(() {
      _d = d;
      _loading = false;
    });
  }

  Future<void> _print({bool withList = false, bool profit = false}) async {
    final app = context.read<AppState>();
    final d = _d;
    if (d == null) return;
    List<Sale>? sales;
    if (withList) sales = await Repo.sales(_from, _to);
    final ok = await PrinterService.printItems(app, Receipts.salesReport(app, d, app.userName, sales: sales, withProfit: profit),
        okMsg: 'Laporan dicetak');
    if (ok) await Activity.log('data', 'Cetak laporan penjualan (thermal)', ReportExport.period(_from, _to));
  }

  Future<void> _actions() async {
    final app = context.read<AppState>();
    final owner = app.isOwner;
    final r = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text('Periode: ${ReportExport.period(_from, _to)}', style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
            const _Group('CETAK KE PRINTER THERMAL'),
            _tile(ctx, 'print', Icons.print_rounded, 'Cetak laporan penjualan (ringkas)'),
            _tile(ctx, 'print_list', Icons.receipt_long_rounded, 'Cetak laporan + daftar transaksi'),
            if (owner) _tile(ctx, 'print_profit', Icons.savings_rounded, 'Cetak laporan + laba rugi'),
            const _Group('EKSPOR FILE'),
            _tile(ctx, 'sales_pdf', Icons.picture_as_pdf_rounded, 'Laporan penjualan - PDF', color: Colors.red),
            _tile(ctx, 'sales_xls', Icons.grid_on_rounded, 'Laporan penjualan - Excel', color: Colors.green),
            if (app.can('perm_purchase')) ...[
              _tile(ctx, 'pur_pdf', Icons.picture_as_pdf_outlined, 'Laporan pembelian - PDF', color: Colors.red),
              _tile(ctx, 'pur_xls', Icons.grid_on_outlined, 'Laporan pembelian - Excel', color: Colors.green),
            ],
            _tile(ctx, 'stock_pdf', Icons.inventory_rounded, 'Laporan stok - PDF', color: Colors.red),
            _tile(ctx, 'stock_xls', Icons.inventory_outlined, 'Laporan stok - Excel', color: Colors.green),
            const _Group('LAPORAN LAIN (PDF / EXCEL)'),
            if (owner) _tile2(ctx, 'profit', Icons.savings_outlined, 'Laba per barang'),
            if (app.can('perm_expense')) _tile2(ctx, 'exp', Icons.payments_outlined, 'Pengeluaran'),
            if (app.can('perm_payment') || app.can('perm_credit')) ...[
              _tile2(ctx, 'piutang', Icons.call_received_rounded, 'Piutang pelanggan (belum lunas)'),
              _tile2(ctx, 'cicil', Icons.price_check_rounded, 'Penerimaan cicilan piutang'),
            ],
            if (app.can('perm_payment')) ...[
              _tile2(ctx, 'hutang', Icons.call_made_rounded, 'Hutang supplier (belum lunas)'),
              _tile2(ctx, 'bayarhutang', Icons.outbox_rounded, 'Pembayaran hutang'),
            ],
            if (app.can('perm_return')) _tile2(ctx, 'retur', Icons.assignment_return_outlined, 'Retur penjualan & pembelian'),
            if (app.can('perm_stock')) _tile2(ctx, 'moves', Icons.swap_vert_rounded, 'Riwayat mutasi stok'),
            _tile2(ctx, 'expiry', Icons.event_busy_outlined, 'Barang mendekati kadaluwarsa'),
            if (app.can('perm_customers') || app.isOwner) _tile2(ctx, 'cust', Icons.people_outline_rounded, 'Daftar pelanggan'),
            const SizedBox(height: 10),
          ]),
        ),
      ),
    );
    if (r == null) return;
    switch (r) {
      case 'print':
        await _print();
        break;
      case 'print_list':
        await _print(withList: true);
        break;
      case 'print_profit':
        await _print(profit: true);
        break;
      case 'sales_pdf':
        await ReportExport.sales(app, _from, _to, pdf: true);
        break;
      case 'sales_xls':
        await ReportExport.sales(app, _from, _to, pdf: false);
        break;
      case 'pur_pdf':
        await ReportExport.purchases(app, _from, _to, pdf: true);
        break;
      case 'pur_xls':
        await ReportExport.purchases(app, _from, _to, pdf: false);
        break;
      case 'stock_pdf':
        await ReportExport.stock(app, pdf: true);
        break;
      case 'stock_xls':
        await ReportExport.stock(app, pdf: false);
        break;
      default:
        final pdf = r.endsWith('_pdf');
        final k = r.replaceAll(RegExp(r'_(pdf|xls)$'), '');
        switch (k) {
          case 'profit':
            await ReportMore.profitItems(app, _from, _to, pdf: pdf);
          case 'exp':
            await ReportMore.expenses(app, _from, _to, pdf: pdf);
          case 'piutang':
            await ReportMore.balances(app, 'piutang', pdf: pdf);
          case 'hutang':
            await ReportMore.balances(app, 'hutang', pdf: pdf);
          case 'cicil':
            await ReportMore.payments(app, 'piutang', _from, _to, pdf: pdf);
          case 'bayarhutang':
            await ReportMore.payments(app, 'hutang', _from, _to, pdf: pdf);
          case 'retur':
            await ReportMore.returns(app, _from, _to, pdf: pdf);
          case 'moves':
            await ReportMore.stockMoves(app, _from, _to, pdf: pdf);
          case 'expiry':
            await ReportMore.expiry(app, pdf: pdf);
          case 'cust':
            await ReportMore.customers(app, pdf: pdf);
        }
    }
  }

  Widget _tile(BuildContext ctx, String v, IconData icon, String text, {Color? color}) =>
      ListTile(leading: Icon(icon, color: color), title: Text(text), onTap: () => Navigator.pop(ctx, v));

  /// Satu laporan dengan dua tombol: PDF & Excel
  Widget _tile2(BuildContext ctx, String v, IconData icon, String text) => ListTile(
        leading: Icon(icon),
        title: Text(text),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(tooltip: 'PDF', onPressed: () => Navigator.pop(ctx, '${v}_pdf'), icon: const Icon(Icons.picture_as_pdf_rounded, color: Colors.red)),
          IconButton(tooltip: 'Excel', onPressed: () => Navigator.pop(ctx, '${v}_xls'), icon: const Icon(Icons.grid_on_rounded, color: Colors.green)),
        ]),
        onTap: () => Navigator.pop(ctx, '${v}_pdf'),
      );

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    if (_ver != app.dataVersion) {
      if (_ver != -1) WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
      _ver = app.dataVersion;
    }
    final d = _d;
    final owner = app.isOwner;
    final tablet = app.isTablet(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Laporan'),
        actions: [
          IconButton(tooltip: 'Cetak ke printer', onPressed: () => _print(), icon: const Icon(Icons.print_rounded)),
          IconButton(tooltip: 'Cetak / Ekspor PDF & Excel', onPressed: _actions, icon: const Icon(Icons.ios_share_rounded)),
        ],
      ),
      body: Column(children: [
        const SizedBox(height: 6),
        PeriodPicker(
          from: _from,
          to: _to,
          onChanged: (a, b) {
            _from = a;
            _to = b;
            _load();
          },
        ),
        Expanded(
          child: _loading || d == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
                    StatGrid(
                      columns: tablet ? 4 : 2,
                      children: [
                        StatCard(
                            title: 'Total penjualan',
                            value: rp(d.total),
                            icon: Icons.trending_up_rounded,
                            color: Colors.green,
                            onTap: () => Details.sales(context, _from, _to)),
                        StatCard(
                            title: 'Transaksi',
                            value: nf(d.trxCount),
                            icon: Icons.receipt_rounded,
                            color: Colors.blue,
                            sub: 'Rata² ${rp(d.average)}',
                            onTap: () => Details.sales(context, _from, _to)),
                        StatCard(
                            title: 'Item terjual',
                            value: fq(d.itemsSold),
                            icon: Icons.shopping_basket_rounded,
                            color: Colors.orange,
                            onTap: () => Details.itemsSold(context, _from, _to)),
                        StatCard(
                            title: 'Diskon',
                            value: rp(d.discount),
                            icon: Icons.discount_rounded,
                            color: Colors.pink,
                            onTap: () => Details.sales(context, _from, _to, title: 'Transaksi dengan Diskon', onlyDiscount: true)),
                        if (owner) ...[
                          StatCard(
                              title: 'Modal (HPP)',
                              value: rp(d.hpp - d.returnHpp),
                              icon: Icons.inventory_rounded,
                              color: Colors.brown,
                              onTap: () => Details.profit(context, _from, _to)),
                          StatCard(
                              title: 'Laba kotor',
                              value: rp(d.grossProfit),
                              icon: Icons.savings_rounded,
                              color: Colors.purple,
                              sub: 'Margin ${d.margin.toStringAsFixed(1)}%',
                              onTap: () => Details.profit(context, _from, _to)),
                          StatCard(
                              title: 'Pengeluaran',
                              value: rp(d.expense),
                              icon: Icons.payments_rounded,
                              color: Colors.red,
                              onTap: () => Details.expenses(context, _from, _to)),
                          StatCard(
                              title: d.net >= 0 ? 'Laba bersih' : 'Rugi bersih',
                              value: rp(d.net),
                              icon: Icons.account_balance_wallet_rounded,
                              color: d.net >= 0 ? Colors.teal : Colors.red,
                              onTap: () => Details.profitLoss(context, _from, _to)),
                        ],
                        if (app.can('perm_purchase'))
                          StatCard(
                              title: 'Pembelian barang',
                              value: rp(d.purchase),
                              icon: Icons.local_shipping_rounded,
                              color: Colors.indigo,
                              sub: '${d.purchaseCount} nota',
                              onTap: () => Details.purchases(context, _from, _to)),
                        if (d.returnSales > 0)
                          StatCard(
                              title: 'Retur penjualan',
                              value: '-${rp(d.returnSales)}',
                              icon: Icons.assignment_return_rounded,
                              color: Colors.deepOrange,
                              sub: 'Bersih ${rp(d.netSales)}',
                              onTap: () => Details.returns(context, _from, _to)),
                        if (d.returnPurchase > 0 && app.can('perm_purchase'))
                          StatCard(
                              title: 'Retur ke supplier',
                              value: rp(d.returnPurchase),
                              icon: Icons.keyboard_return_rounded,
                              color: Colors.brown,
                              onTap: () => Details.returns(context, _from, _to, type: 'beli')),
                        if (d.voidCount > 0)
                          StatCard(
                              title: 'Transaksi batal',
                              value: nf(d.voidCount),
                              icon: Icons.block_rounded,
                              color: Colors.grey,
                              onTap: () => Details.sales(context, _from, _to, title: 'Transaksi Dibatalkan', onlyVoid: true)),
                      ],
                    ),
                    if (d.daily.length > 1) ...[
                      const SectionTitle('GRAFIK PENJUALAN HARIAN'),
                      SoftCard(
                        child: MiniBarChart(
                          labels: [for (final e in d.daily) fmtDayShort(e.day)],
                          values: [for (final e in d.daily) e.total],
                        ),
                      ),
                    ],
                    _section('PER METODE BAYAR', d.byMethod, (e) => '${e.count} trx', (e) => rp(e.total),
                        onTap: (e) => Details.sales(context, _from, _to, title: 'Pembayaran ${e.name}', method: e.name)),
                    _section('PER KASIR', d.byCashier, (e) => '${e.count} trx', (e) => rp(e.total),
                        onTap: (e) => Details.sales(context, _from, _to, title: 'Transaksi ${e.name}', user: e.name)),
                    _section('BARANG TERLARIS', d.topItems.take(30).toList(), (e) => 'Terjual ${fq(e.qty)}', (e) => rp(e.total),
                        numbered: true, onTap: (e) => Details.sales(context, _from, _to, title: e.name, item: e.name)),
                    if (owner || app.can('perm_expense'))
                      _section('PENGELUARAN', d.expenseByCat, (e) => '${e.count} kali', (e) => rp(e.total),
                          onTap: (e) => Details.expenses(context, _from, _to)),
                  ]),
                ),
        ),
      ]),
    );
  }

  Widget _section(String title, List<NameTotal> items, String Function(NameTotal) sub, String Function(NameTotal) val,
      {bool numbered = false, void Function(NameTotal)? onTap}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SectionTitle(title),
      SoftCard(
        padding: EdgeInsets.zero,
        child: items.isEmpty
            ? const Padding(padding: EdgeInsets.all(16), child: Text('Tidak ada data'))
            : Column(children: [
                for (var i = 0; i < items.length; i++)
                  ListTile(
                    dense: true,
                    leading: numbered ? CircleAvatar(radius: 14, child: Text('${i + 1}', style: const TextStyle(fontSize: 12))) : null,
                    title: Text(items[i].name.isEmpty ? '-' : items[i].name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(sub(items[i])),
                    trailing: Text(val(items[i]), style: const TextStyle(fontWeight: FontWeight.w800)),
                    visualDensity: VisualDensity.compact,
                    onTap: onTap == null ? null : () => onTap(items[i]),
                  ),
              ]),
      ),
    ]);
  }
}

class _Group extends StatelessWidget {
  final String text;
  const _Group(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 2),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.primary)),
      );
}
