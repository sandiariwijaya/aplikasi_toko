import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../db/database.dart';
import '../models.dart';
import '../services/export.dart';
import '../utils/format.dart';
import '../utils/notify.dart';
import '../widgets/common.dart';
import 'product_form.dart';

/// Konsinyasi (barang titip jual): titipan masuk, terjual vs sisa, setoran rutin, retur ke penitip
class ConsignScreen extends StatefulWidget {
  const ConsignScreen({super.key});

  @override
  State<ConsignScreen> createState() => _ConsignScreenState();
}

class _ConsignScreenState extends State<ConsignScreen> {
  List<(Supplier, int)> _list = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await Repo4.consignors();
    if (mounted) {
      setState(() {
        _list = l;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Konsinyasi (Titip Jual)')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => const ProductForm()));
          _load();
        },
        icon: const Icon(Icons.add_rounded),
        label: const Text('Barang titipan baru'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : MaxWidth(
              child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 90), children: [
                SoftCard(
                  child: Text(
                    'Cara pakai: 1) Daftarkan penitip di menu Supplier. 2) Buat barang, pilih "Titipan <penitip>" di bagian Konsinyasi '
                    'dan isi harga beli = harga setor. 3) Catat titipan masuk di sini. Penjualan tercatat otomatis, lalu lakukan setoran rutin.',
                    style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(height: 8),
                if (_list.isEmpty) const SizedBox(height: 300, child: EmptyState(icon: Icons.handshake_outlined, title: 'Belum ada barang titipan')),
                for (final e in _list)
                  Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.handshake_rounded)),
                      title: Text(e.$1.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('${e.$2} barang titipan${e.$1.phone.isEmpty ? '' : ' • ${e.$1.phone}'}'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () async {
                        await Navigator.push(context, MaterialPageRoute(builder: (_) => ConsignDetail(supplier: e.$1)));
                        _load();
                      },
                    ),
                  ),
              ]),
            ),
    );
  }
}

class ConsignDetail extends StatefulWidget {
  final Supplier supplier;
  const ConsignDetail({super.key, required this.supplier});

  @override
  State<ConsignDetail> createState() => _ConsignDetailState();
}

class _ConsignDetailState extends State<ConsignDetail> {
  List<ConsignRow> _rows = [];
  List<ConsignSettlement> _sets = [];
  String _last = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = widget.supplier.id!;
    final r = await Repo4.consignRows(id);
    final s = await Repo4.settlements(id);
    final l = await Repo4.lastSettlement(id);
    if (mounted) {
      setState(() {
        _rows = r;
        _sets = s;
        _last = l;
        _loading = false;
      });
    }
  }

  int get _due => _rows.fold<int>(0, (a, r) => a + r.dueAmount);
  double get _dueQty => _rows.fold<double>(0, (a, r) => a + r.soldUnsettled);

  Future<void> _move(ConsignRow r, bool incoming) async {
    final app = context.read<AppState>();
    final q = TextEditingController();
    final cost = TextEditingController(text: nf(r.product.buyPrice));
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(incoming ? 'Titipan masuk' : 'Kembalikan ke penitip'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(r.product.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('Stok sekarang ${fq(r.product.stock)} ${r.product.unit}'),
            const SizedBox(height: 10),
            TextField(
              controller: q,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: qtyFormatters,
              decoration: inputDeco('Jumlah', suffix: r.product.unit),
            ),
            if (incoming) ...[
              const SizedBox(height: 8),
              MoneyField(controller: cost, label: 'Harga setor per ${r.product.unit}', icon: Icons.sell_outlined),
            ],
            const SizedBox(height: 8),
            TextField(controller: note, decoration: inputDeco('Catatan', icon: Icons.notes_rounded)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Simpan')),
        ],
      ),
    );
    final qty = parseQty(q.text);
    final c = parseNum(cost.text);
    final n = note.text;
    for (final x in [q, cost, note]) {
      disposeLater(x);
    }
    if (ok != true || qty <= 0) return;
    if (!incoming && qty > r.product.stock) {
      Notify.error('Melebihi stok (${fq(r.product.stock)})');
      return;
    }
    if (incoming) {
      await Repo4.consignIn(r.product, qty, c > 0 ? c : r.product.buyPrice, user: app.userName, note: n);
    } else {
      await Repo4.consignReturn(r.product, qty, user: app.userName, note: n);
    }
    await Activity.log('stok', incoming ? 'Titipan masuk' : 'Retur titipan',
        '${widget.supplier.name} • ${r.product.name} ${incoming ? '+' : '-'}${fq(qty)} ${r.product.unit}');
    _load();
  }

  Future<void> _settle() async {
    final app = context.read<AppState>();
    if (_due <= 0) {
      Notify.info('Belum ada penjualan baru yang perlu disetor');
      return;
    }
    final amt = TextEditingController(text: nf(_due));
    var method = 'Tunai';
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Setor ke penitip'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${widget.supplier.name}\nTerjual ${fq(_dueQty)} item sejak ${_last.isEmpty ? 'awal' : _last.substring(0, 16)}'),
              const SizedBox(height: 8),
              MoneyField(controller: amt, label: 'Jumlah disetor', icon: Icons.payments_outlined),
              const SizedBox(height: 8),
              Wrap(spacing: 6, children: [
                for (final m in const ['Tunai', 'Transfer'])
                  ChoiceChip(label: Text(m), selected: method == m, onSelected: (_) => setS(() => method = m)),
              ]),
              const SizedBox(height: 8),
              TextField(controller: note, decoration: inputDeco('Catatan', icon: Icons.notes_rounded)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Setor')),
          ],
        ),
      ),
    );
    final a = parseNum(amt.text);
    final n = note.text;
    disposeLater(amt);
    disposeLater(note);
    if (ok != true || a <= 0) return;
    await Repo4.consignSettle(widget.supplier.id!, soldQty: _dueQty, amount: a, method: method, note: n, user: app.userName);
    await Activity.log('pembayaran', 'Setoran konsinyasi', '${widget.supplier.name} • ${rp(a)} ($method)');
    Notify.success('Setoran ${rp(a)} dicatat');
    _load();
  }

  Future<void> _export(bool pdf) async {
    await TableExport.run(context.read<AppState>(),
        title: 'Laporan Konsinyasi ${widget.supplier.name}',
        subtitle: 'Per ${fmtDate(DateTime.now())}${_last.isEmpty ? '' : ' • setoran terakhir ${_last.substring(0, 10)}'}',
        headers: ['Barang', 'Masuk', 'Terjual', 'Retur', 'Sisa', 'Harga setor', 'Belum disetor'],
        rows: [
          for (final r in _rows) [r.product.name, r.received, r.sold, r.returned, r.remaining, r.product.buyPrice, r.dueAmount],
        ],
        numeric: {1, 2, 3, 4, 5, 6},
        flex: [3, 0.9, 0.9, 0.9, 0.9, 1.2, 1.4],
        summary: [('Harus disetor', rp(_due))],
        pdf: pdf,
        fileBase: 'Konsinyasi_${widget.supplier.name}');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(widget.supplier.name), actions: [
        IconButton(tooltip: 'PDF', onPressed: () => _export(true), icon: const Icon(Icons.picture_as_pdf_rounded)),
        IconButton(tooltip: 'Excel', onPressed: () => _export(false), icon: const Icon(Icons.grid_on_rounded)),
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : MaxWidth(
              child: ListView(padding: const EdgeInsets.all(12), children: [
                SoftCard(
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Belum disetor'),
                        Text(rp(_due), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: cs.primary)),
                        Text('${fq(_dueQty)} item terjual sejak ${_last.isEmpty ? 'awal' : _last.substring(0, 10)}', style: const TextStyle(fontSize: 12)),
                      ]),
                    ),
                    FilledButton.icon(onPressed: _settle, icon: const Icon(Icons.payments_rounded), label: const Text('Setor')),
                  ]),
                ),
                const SectionTitle('BARANG TITIPAN'),
                for (final r in _rows)
                  Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(r.product.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text('Setor ${rp(r.product.buyPrice)} • jual ${rp(r.product.sellPrice)} / ${r.product.unit}',
                            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                        const SizedBox(height: 4),
                        Wrap(spacing: 6, runSpacing: 4, children: [
                          Pill('Masuk ${fq(r.received)}', color: Colors.blue),
                          Pill('Terjual ${fq(r.sold)}', color: Colors.green),
                          Pill('Retur ${fq(r.returned)}', color: Colors.orange),
                          Pill('Sisa ${fq(r.remaining)}', color: cs.primary),
                          if (r.dueAmount > 0) Pill('Belum disetor ${rp(r.dueAmount)}', color: Colors.red),
                        ]),
                        Row(children: [
                          TextButton.icon(onPressed: () => _move(r, true), icon: const Icon(Icons.add_box_outlined), label: const Text('Titipan masuk')),
                          TextButton.icon(
                            onPressed: r.product.stock > 0 ? () => _move(r, false) : null,
                            icon: const Icon(Icons.assignment_return_outlined),
                            label: const Text('Retur'),
                          ),
                        ]),
                      ]),
                    ),
                  ),
                if (_sets.isNotEmpty) ...[
                  const SectionTitle('RIWAYAT SETORAN'),
                  for (final s in _sets)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.receipt_long_rounded),
                      title: Text(rp(s.amount), style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('${fmtDateShort(s.createdAt)} • ${fq(s.soldQty)} item • ${s.method} • ${s.userName}${s.note.isEmpty ? '' : ' • ${s.note}'}'),
                    ),
                ],
              ]),
            ),
    );
  }
}
