import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../db/database.dart';
import '../models.dart';
import '../services/export.dart';
import '../services/printer.dart';
import '../utils/format.dart';
import '../utils/notify.dart';
import '../widgets/common.dart';
import '../widgets/details.dart';

/// Piutang pelanggan & hutang ke supplier
class BalancesScreen extends StatefulWidget {
  final int initialTab;
  const BalancesScreen({super.key, this.initialTab = 0});

  @override
  State<BalancesScreen> createState() => _BalancesScreenState();
}

class _BalancesScreenState extends State<BalancesScreen> with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(length: 2, vsync: this, initialIndex: widget.initialTab);
  List<Balance> _p = [];
  List<Balance> _h = [];
  bool _all = false;
  String _q = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final p = await Repo.balances('piutang', onlyOpen: !_all);
    final h = await Repo.balances('hutang', onlyOpen: !_all);
    if (!mounted) return;
    setState(() {
      _p = p;
      _h = h;
      _loading = false;
    });
  }

  List<Balance> _filter(List<Balance> l) {
    final t = _q.toLowerCase().trim();
    if (t.isEmpty) return l;
    return l.where((b) => b.refNo.toLowerCase().contains(t) || b.party.toLowerCase().contains(t)).toList();
  }

  Future<void> _export(bool pdf) async {
    final app = context.read<AppState>();
    final piutang = _tab.index == 0;
    final l = _filter(piutang ? _p : _h);
    await TableExport.run(app,
        title: piutang ? 'Laporan Piutang' : 'Laporan Hutang',
        subtitle: '${_all ? 'Semua nota' : 'Belum lunas'} per ${fmtDate(DateTime.now())}',
        headers: ['No Nota', 'Tanggal', piutang ? 'Pelanggan' : 'Supplier', 'Jatuh Tempo', 'Total', 'Dibayar', 'Retur', 'Sisa', 'Status'],
        rows: [
          for (final b in l)
            [
              b.refNo,
              fmtDateShort(b.date),
              b.party,
              b.dueDate.isEmpty ? '-' : fmtDateShort(parseDb(b.dueDate)),
              b.total,
              b.paid,
              b.returned,
              b.remaining,
              b.remaining <= 0 ? 'Lunas' : (b.isOverdue ? 'Lewat tempo' : 'Belum lunas'),
            ]
        ],
        numeric: {4, 5, 6, 7},
        flex: [2, 1.3, 2.4, 1.4, 1.5, 1.5, 1.2, 1.5, 1.4],
        summary: [
          ('Jumlah nota', nf(l.length)),
          ('Total sisa', rp(l.fold<int>(0, (a, b) => a + b.remaining))),
          ('Lewat tempo', nf(l.where((b) => b.isOverdue).length)),
        ],
        pdf: pdf);
  }

  Widget _list(List<Balance> l0) {
    final cs = Theme.of(context).colorScheme;
    final l = _filter(l0);
    final total = l.fold<int>(0, (a, b) => a + b.remaining);
    if (l.isEmpty) {
      return EmptyState(
          icon: Icons.verified_rounded, title: _all ? 'Tidak ada data' : 'Semua sudah lunas', subtitle: 'Transaksi dengan bayar sebagian / tempo muncul di sini');
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      itemCount: l.length + 1,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        if (i == 0) {
          return Padding(
            padding: const EdgeInsets.all(4),
            child: Text('${l.length} nota • Sisa ${rp(total)} • ${l.where((b) => b.isOverdue).length} lewat tempo',
                style: const TextStyle(fontWeight: FontWeight.w800)),
          );
        }
        final b = l[i - 1];
        final d = b.daysToDue ?? 0;
        final dueText = b.dueDate.isEmpty
            ? 'Tanpa jatuh tempo'
            : (b.remaining <= 0
                ? 'Lunas'
                : (d < 0 ? 'Lewat ${-d} hari' : (d == 0 ? 'Jatuh tempo HARI INI' : 'Jatuh tempo $d hari lagi')));
        final dueColor = b.remaining <= 0 ? Colors.green : (b.isOverdue ? Colors.red : (b.dueDate.isNotEmpty && d <= 3 ? Colors.orange.shade800 : cs.onSurfaceVariant));
        return SoftCard(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          onTap: () async {
            await showBalanceDetail(context, b);
            _load();
          },
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(b.party.isEmpty ? '(tanpa nama)' : b.party, style: const TextStyle(fontWeight: FontWeight.w800, height: 1.2)),
                Text('${b.refNo} • ${fmtDateShort(b.date)} • total ${rp(b.total)}', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, height: 1.2)),
                Text(dueText, style: TextStyle(fontSize: 12, color: dueColor, fontWeight: FontWeight.w600, height: 1.2)),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(rp(b.remaining), style: TextStyle(fontWeight: FontWeight.w900, color: b.remaining > 0 ? Colors.deepOrange : Colors.green)),
              Text('sisa', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
            ]),
          ]),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tp = _p.fold<int>(0, (a, b) => a + b.remaining);
    final th = _h.fold<int>(0, (a, b) => a + b.remaining);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Piutang & Hutang'),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.ios_share_rounded),
            onSelected: (v) => _export(v == 'pdf'),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'pdf', child: ListTile(leading: Icon(Icons.picture_as_pdf_rounded), title: Text('Ekspor PDF'))),
              PopupMenuItem(value: 'xls', child: ListTile(leading: Icon(Icons.grid_on_rounded), title: Text('Ekspor Excel'))),
            ],
          ),
        ],
        bottom: TabBar(controller: _tab, tabs: [
          Tab(text: 'Piutang ${tp > 0 ? '(${rp(tp)})' : ''}'),
          Tab(text: 'Hutang ${th > 0 ? '(${rp(th)})' : ''}'),
        ]),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(children: [
            Expanded(
              child: TextField(
                onChanged: (v) => setState(() => _q = v),
                decoration: const InputDecoration(hintText: 'Cari nama / no nota', prefixIcon: Icon(Icons.search_rounded), isDense: true),
              ),
            ),
            const SizedBox(width: 6),
            FilterChip(
              label: const Text('Termasuk lunas'),
              selected: _all,
              onSelected: (v) {
                setState(() => _all = v);
                _load();
              },
            ),
          ]),
        ),
        Expanded(
          child: _loading ? const Center(child: CircularProgressIndicator()) : TabBarView(controller: _tab, children: [_list(_p), _list(_h)]),
        ),
      ]),
    );
  }
}

/// Rincian satu piutang/hutang: riwayat bayar, bayar cicilan, atur jatuh tempo
Future<void> showBalanceDetail(BuildContext context, Balance b0) async {
  final app = context.read<AppState>();
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _BalanceSheet(b0: b0, app: app),
  );
}

class _BalanceSheet extends StatefulWidget {
  final Balance b0;
  final AppState app;
  const _BalanceSheet({required this.b0, required this.app});

  @override
  State<_BalanceSheet> createState() => _BalanceSheetState();
}

class _BalanceSheetState extends State<_BalanceSheet> {
  late Balance _b = widget.b0;
  List<Payment> _pays = [];

  bool get _piutang => _b.type == 'piutang';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final b = await Repo.balanceFor(_b.type, _b.refId);
    final p = await Repo.payments(_b.type, refId: _b.refId);
    if (!mounted) return;
    setState(() {
      if (b != null) _b = b;
      _pays = p;
    });
  }

  Future<void> _pay() async {
    final app = widget.app;
    if (!app.can('perm_payment')) {
      Notify.warning('Anda tidak punya akses menerima/membayar cicilan');
      return;
    }
    final amount = TextEditingController(text: nf(_b.remaining));
    final note = TextEditingController();
    var method = 'Tunai';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(_piutang ? 'Terima Pembayaran Piutang' : 'Bayar Hutang'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Sisa ${rp(_b.remaining)}', style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              MoneyField(controller: amount, label: 'Jumlah dibayar', autofocus: true),
              const SizedBox(height: 8),
              Wrap(spacing: 6, children: [
                for (final m in app.payMethods)
                  ChoiceChip(label: Text(m), selected: method == m, onSelected: (_) => setS(() => method = m)),
              ]),
              const SizedBox(height: 8),
              TextField(controller: note, decoration: inputDeco('Catatan (opsional)', icon: Icons.notes_rounded)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Simpan')),
          ],
        ),
      ),
    );
    final v = parseNum(amount.text);
    final nt = note.text;
    disposeLater(amount);
    disposeLater(note);
    if (ok != true) return;
    if (v <= 0) {
      Notify.warning('Isi jumlah pembayaran');
      return;
    }
    if (v > _b.remaining) {
      Notify.warning('Jumlah melebihi sisa ${rp(_b.remaining)}');
      return;
    }
    await Repo.addPayment(type: _b.type, refId: _b.refId, refNo: _b.refNo, party: _b.party, amount: v, method: method, note: nt, user: app.userName);
    await Activity.log(_piutang ? 'penjualan' : 'pembelian', _piutang ? 'Terima pembayaran piutang' : 'Bayar hutang',
        '${_b.refNo} • ${_b.party} • ${rp(v)} • $method');
    app.dataChanged();
    await _load();
    Notify.success(_b.remaining <= 0 ? 'LUNAS' : 'Pembayaran disimpan, sisa ${rp(_b.remaining)}');
    if (!mounted) return;
    if (PrinterService.configured(app) && _pays.isNotEmpty) {
      final print = await confirmDialog(context, title: 'Cetak bukti pembayaran?', message: '${rp(v)} • sisa ${rp(_b.remaining)}', okText: 'Cetak');
      if (print) await PrinterService.printItems(app, Receipts.payment(app, _b, _pays.first));
    }
  }

  Future<void> _due() async {
    final init = DateTime.tryParse(_b.dueDate) ?? DateTime.now().add(const Duration(days: 7));
    final d = await showDatePicker(context: context, initialDate: init, firstDate: DateTime(2020), lastDate: DateTime(2100));
    if (d == null) return;
    await Repo.setDueDate(_b.type, _b.refId, dbDay(d));
    await Activity.log(_piutang ? 'penjualan' : 'pembelian', 'Ubah jatuh tempo', '${_b.refNo} • ${fmtDate(d)}');
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final cs = Theme.of(context).colorScheme;
    final b = _b;
    Widget kv(String k, String v, {bool bold = false, Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: Row(children: [
            Expanded(child: Text(k, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w500))),
            Text(v, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w600, color: color, fontSize: bold ? 17 : 14)),
          ]),
        );
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (ctx, sc) => ListView(controller: sc, padding: const EdgeInsets.fromLTRB(16, 0, 16, 20), children: [
        Text(_piutang ? 'PIUTANG PELANGGAN' : 'HUTANG KE SUPPLIER', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w800, fontSize: 12)),
        Text(b.party.isEmpty ? '(tanpa nama)' : b.party, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
        Text('${b.refNo} • ${fmtDateTime(b.date)}', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
        const Divider(height: 16),
        kv('Total nota', rp(b.total)),
        kv('Sudah dibayar', rp(b.paid)),
        if (b.returned > 0) kv('Potongan retur', rp(b.returned)),
        kv('SISA', rp(b.remaining), bold: true, color: b.remaining > 0 ? Colors.deepOrange : Colors.green),
        kv('Jatuh tempo', b.dueDate.isEmpty ? '-' : fmtDate(parseDb(b.dueDate)), color: b.isOverdue ? Colors.red : null),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (b.remaining > 0)
            FilledButton.icon(
                onPressed: _pay,
                icon: const Icon(Icons.payments_rounded),
                label: Text(_piutang ? 'Terima Pembayaran' : 'Bayar Hutang')),
          OutlinedButton.icon(onPressed: _due, icon: const Icon(Icons.event_rounded), label: const Text('Jatuh Tempo')),
          OutlinedButton.icon(
            onPressed: () async {
              if (_piutang) {
                await showSaleDetail(context, b.refId, onChanged: _load);
              } else {
                final pb = await Repo.purchaseById(b.refId);
                if (pb == null || !context.mounted) return;
                await showDataSheet(context,
                    title: pb.invoiceNo,
                    subtitle: '${pb.supplierName} • ${fmtDateTime(pb.createdAt)}',
                    load: () async => pb.items
                        .map((i) => DataItem(i.name, sub: '${fq(i.qty)} ${i.unit} x ${rp(i.buyPrice)}', trailing: rp(i.subtotal)))
                        .toList(),
                    footer: 'Total ${rp(pb.total)}');
              }
            },
            icon: const Icon(Icons.receipt_long_rounded),
            label: const Text('Lihat Nota'),
          ),
        ]),
        const SectionTitle('RIWAYAT PEMBAYARAN'),
        if (_pays.isEmpty) const Text('Belum ada cicilan'),
        for (final p in _pays)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(p.isVoid ? Icons.block_rounded : Icons.check_circle_rounded, color: p.isVoid ? Colors.red : Colors.green),
            title: Text(rp(p.amount), style: TextStyle(fontWeight: FontWeight.w800, decoration: p.isVoid ? TextDecoration.lineThrough : null)),
            subtitle: Text('${fmtDateTime(p.date)} • ${p.method} • ${p.userName}${p.note.isEmpty ? '' : ' • ${p.note}'}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (!p.isVoid && PrinterService.configured(app))
                IconButton(
                  tooltip: 'Cetak bukti',
                  icon: const Icon(Icons.print_rounded),
                  onPressed: () => PrinterService.printItems(app, Receipts.payment(app, b, p)),
                ),
              if (!p.isVoid && app.isOwner)
                IconButton(
                  tooltip: 'Batalkan pembayaran',
                  icon: const Icon(Icons.undo_rounded),
                  onPressed: () async {
                    final ok = await confirmDialog(context, title: 'Batalkan pembayaran?', message: rp(p.amount), danger: true, okText: 'Batalkan');
                    if (!ok) return;
                    await Repo.voidPayment(p.id, b.type, b.refId);
                    await Activity.log(_piutang ? 'penjualan' : 'pembelian', 'Batalkan pembayaran cicilan', '${b.refNo} • ${rp(p.amount)}');
                    app.dataChanged();
                    _load();
                  },
                ),
            ]),
          ),
      ]),
    );
  }
}
