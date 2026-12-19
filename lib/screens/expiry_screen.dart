import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../db/database.dart';
import '../models.dart';
import '../services/export.dart';
import '../services/stock_alert.dart';
import '../utils/format.dart';
import '../utils/notify.dart';
import '../widgets/common.dart';

/// Barang mendekati / sudah kadaluwarsa (per batch kedatangan)
class ExpiryScreen extends StatefulWidget {
  const ExpiryScreen({super.key});

  @override
  State<ExpiryScreen> createState() => _ExpiryScreenState();
}

class _ExpiryScreenState extends State<ExpiryScreen> {
  List<ExpiryRow> _list = [];
  String _filter = 'all'; // all | expired | week
  bool _loading = true;
  String _q = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final days = context.read<AppState>().i('expiry_days', 30);
    final l = await Repo.expiring(days: days);
    if (!mounted) return;
    setState(() {
      _list = l;
      _loading = false;
    });
  }

  List<ExpiryRow> get _shown {
    final t = _q.toLowerCase().trim();
    return _list.where((e) {
      if (_filter == 'expired' && !e.isExpired) return false;
      if (_filter == 'week' && ((e.daysLeft ?? 99) > 7 || e.isExpired)) return false;
      if (t.isNotEmpty && !e.name.toLowerCase().contains(t) && !e.barcode.contains(t)) return false;
      return true;
    }).toList();
  }

  Future<void> _setDays() async {
    final app = context.read<AppState>();
    final c = TextEditingController(text: app.get('expiry_days'));
    final r = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Peringatan kadaluwarsa'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: inputDeco('Tampilkan barang yang kadaluwarsa dalam', suffix: 'hari'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseNum(c.text)), child: const Text('Simpan')),
        ],
      ),
    );
    disposeLater(c);
    if (r == null || r <= 0) return;
    await app.set('expiry_days', '$r');
    await Activity.log('pengaturan', 'Ubah H- peringatan kadaluwarsa', '$r hari');
    _load();
  }

  Future<void> _action(ExpiryRow e) async {
    final app = context.read<AppState>();
    final r = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text('${e.name}\n${fq(e.qty)} ${e.unit} • kadaluwarsa ${fmtDate(parseDb(e.expiry))}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          ListTile(leading: const Icon(Icons.event_rounded), title: const Text('Ubah tanggal kadaluwarsa'), onTap: () => Navigator.pop(ctx, 'date')),
          if (app.can('perm_stock'))
            ListTile(
              leading: const Icon(Icons.delete_sweep_rounded, color: Colors.red),
              title: const Text('Buang / musnahkan stok ini'),
              subtitle: const Text('Stok berkurang & tercatat di riwayat stok'),
              onTap: () => Navigator.pop(ctx, 'discard'),
            ),
        ]),
      ),
    );
    if (!mounted) return;
    if (r == 'date') {
      final d = await showDatePicker(
          context: context, initialDate: DateTime.tryParse(e.expiry) ?? DateTime.now(), firstDate: DateTime(2020), lastDate: DateTime(2100));
      if (d == null) return;
      await Repo.setBatchExpiry(e.batchId, e.productId, dbDay(d));
      await Activity.log('stok', 'Ubah tanggal kadaluwarsa', '${e.name}: ${e.expiry} -> ${dbDay(d)}');
      _load();
    } else if (r == 'discard') {
      final ok = await confirmDialog(context,
          title: 'Buang stok kadaluwarsa?',
          message: '${fq(e.qty)} ${e.unit} ${e.name} (nilai modal ${rp((e.qty * e.buyPrice).round())}) dikeluarkan dari stok.',
          danger: true,
          okText: 'Buang');
      if (!ok) return;
      await Repo.discardBatch(e, app.userName, 'Kadaluwarsa ${e.expiry}');
      await Activity.log('stok', 'Buang stok kadaluwarsa', '${e.name}: ${fq(e.qty)} ${e.unit} (exp ${e.expiry})');
      final p = await Repo.productById(e.productId);
      if (p != null) await StockAlert.afterChange(app, [p]);
      app.dataChanged();
      Notify.success('Stok dibuang');
      _load();
    }
  }

  Future<void> _export(bool pdf) async {
    final app = context.read<AppState>();
    final l = _shown;
    await TableExport.run(app,
        title: 'Laporan Kadaluwarsa',
        subtitle: 'Kadaluwarsa s/d ${app.i('expiry_days', 30)} hari ke depan • ${fmtDate(DateTime.now())}',
        headers: ['Barang', 'Barcode', 'Kadaluwarsa', 'Sisa Hari', 'Qty', 'Satuan', 'Nilai Modal', 'Masuk'],
        rows: [
          for (final e in l)
            [e.name, e.barcode, fmtDateShort(parseDb(e.expiry)), e.daysLeft ?? 0, e.qty, e.unit, (e.qty * e.buyPrice).round(), fmtDateShort(e.inDate)]
        ],
        numeric: {3, 4, 6},
        flex: [3.5, 2, 1.4, 1, 1, 1, 1.5, 1.3],
        summary: [
          ('Sudah kadaluwarsa', nf(l.where((e) => e.isExpired).length)),
          ('Nilai modal', rp(l.fold<int>(0, (a, e) => a + (e.qty * e.buyPrice).round()))),
        ],
        pdf: pdf);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final l = _shown;
    final expired = _list.where((e) => e.isExpired).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kadaluwarsa'),
        actions: [
          IconButton(tooltip: 'Atur H-', onPressed: _setDays, icon: const Icon(Icons.tune_rounded)),
          PopupMenuButton<String>(
            icon: const Icon(Icons.ios_share_rounded),
            onSelected: (v) => _export(v == 'pdf'),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'pdf', child: ListTile(leading: Icon(Icons.picture_as_pdf_rounded), title: Text('Ekspor PDF'))),
              PopupMenuItem(value: 'xls', child: ListTile(leading: Icon(Icons.grid_on_rounded), title: Text('Ekspor Excel'))),
            ],
          ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: TextField(
            onChanged: (v) => setState(() => _q = v),
            decoration: const InputDecoration(hintText: 'Cari barang', prefixIcon: Icon(Icons.search_rounded), isDense: true),
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), children: [
            for (final f in [
              ('all', 'Semua (≤ ${app.i('expiry_days', 30)} hari)'),
              ('expired', 'Sudah kadaluwarsa ($expired)'),
              ('week', '≤ 7 hari'),
            ])
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(label: Text(f.$2), selected: _filter == f.$1, onSelected: (_) => setState(() => _filter = f.$1)),
              ),
          ]),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : l.isEmpty
                  ? const EmptyState(
                      icon: Icons.verified_rounded,
                      title: 'Tidak ada barang mendekati kadaluwarsa',
                      subtitle: 'Isi tanggal kadaluwarsa saat menambah barang atau input pembelian')
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                      itemCount: l.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 6),
                      itemBuilder: (_, i) {
                        final e = l[i];
                        final d = e.daysLeft ?? 0;
                        final color = d < 0 ? Colors.red : (d <= 7 ? Colors.orange.shade800 : Colors.amber.shade800);
                        return SoftCard(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          onTap: () => _action(e),
                          child: Row(children: [
                            Container(
                              width: 58,
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
                              child: Column(children: [
                                FittedBox(child: Text(d < 0 ? '${-d}' : '$d', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: color))),
                                Text(d < 0 ? 'hari lewat' : 'hari lagi', style: TextStyle(fontSize: 9.5, color: color)),
                              ]),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(e.name, style: const TextStyle(fontWeight: FontWeight.w700, height: 1.2)),
                                Text('Exp ${fmtDate(parseDb(e.expiry))} • masuk ${fmtDateShort(e.inDate)}',
                                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, height: 1.2)),
                              ]),
                            ),
                            Text('${fq(e.qty)} ${e.unit}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          ]),
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}
