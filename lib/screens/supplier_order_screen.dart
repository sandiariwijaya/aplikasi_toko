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
import '../widgets/pickers.dart';

/// Cetak / bagikan Purchase Order ke supplier
List<PItem> supplierOrderReceipt(AppState app, SupplierOrder o) {
  final f = TextFmt(Receipts.chars(app));
  const a = TextFmt.ascii;
  final out = Receipts.header(app);
  out.add(PText(f.sep()));
  out.add(PText(f.center('PURCHASE ORDER'), bold: true));
  out.add(PText(f.kv('No', o.no)));
  out.add(PText(f.kv('Tgl', fmtDateShort(o.createdAt))));
  out.add(PText(f.kv('Kpd', a(o.supplierName.isEmpty ? '-' : o.supplierName))));
  if (o.expectedAt.isNotEmpty) out.add(PText(f.kv('Kirim', o.expectedAt)));
  out.add(PText(f.sep()));
  for (final it in o.items) {
    for (final l in f.wrap(a(it.name))) {
      out.add(PText(l));
    }
    out.add(PText(f.lr('  ${fq(it.qty)} ${a(it.unit)} x ${nf(it.price)}', nf(it.subtotal))));
  }
  out.add(PText(f.sep()));
  out.add(PText(f.lr('TOTAL', nf(o.total)), bold: true));
  if (o.note.trim().isNotEmpty) {
    for (final l in f.wrap('Catatan: ${a(o.note.trim())}')) {
      out.add(PText(l));
    }
  }
  return out;
}

class SupplierOrderScreen extends StatefulWidget {
  const SupplierOrderScreen({super.key});

  @override
  State<SupplierOrderScreen> createState() => _SupplierOrderScreenState();
}

class _SupplierOrderScreenState extends State<SupplierOrderScreen> {
  String _status = 'aktif';
  String _q = '';
  List<SupplierOrder> _list = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await Repo4.supplierOrders(status: _status == 'semua' ? '' : _status, q: _q);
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
      appBar: AppBar(title: const Text('Purchase Order Supplier')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => const SupplierOrderForm()));
          _load();
        },
        icon: const Icon(Icons.add_rounded),
        label: const Text('PO baru'),
      ),
      body: MaxWidth(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              decoration: inputDeco('Cari no PO / supplier', icon: Icons.search_rounded),
              onChanged: (v) {
                _q = v;
                _load();
              },
            ),
          ),
          SizedBox(
            height: 42,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              for (final e in const [('aktif', 'Belum diterima'), ('diterima', 'Diterima'), ('batal', 'Batal'), ('semua', 'Semua')])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(e.$2),
                    selected: _status == e.$1,
                    onSelected: (_) {
                      setState(() => _status = e.$1);
                      _load();
                    },
                  ),
                ),
            ]),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _list.isEmpty
                    ? const EmptyState(icon: Icons.assignment_outlined, title: 'Belum ada purchase order')
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 90),
                        itemCount: _list.length,
                        itemBuilder: (_, i) {
                          final o = _list[i];
                          return Card(
                            margin: const EdgeInsets.only(bottom: 6),
                            child: ListTile(
                              title: Text('${o.supplierName.isEmpty ? 'Tanpa supplier' : o.supplierName} • ${rp(o.total)}',
                                  style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text('${o.no} • ${fmtDateShort(o.createdAt)}${o.expectedAt.isEmpty ? '' : ' • kirim ${o.expectedAt}'}'),
                              trailing: Pill(o.statusLabel,
                                  color: switch (o.status) { 'diterima' => Colors.green, 'sebagian' => Colors.teal, 'batal' => Colors.grey, _ => Colors.orange }),
                              onTap: () async {
                                await Navigator.push(context, MaterialPageRoute(builder: (_) => SupplierOrderDetail(id: o.id!)));
                                _load();
                              },
                            ),
                          );
                        },
                      ),
          ),
        ]),
      ),
    );
  }
}

// ======================================================================= FORM
class SupplierOrderForm extends StatefulWidget {
  final SupplierOrder? order;
  const SupplierOrderForm({super.key, this.order});

  @override
  State<SupplierOrderForm> createState() => _SupplierOrderFormState();
}

class _SupplierOrderFormState extends State<SupplierOrderForm> {
  late SupplierOrder _o;
  List<Supplier> _suppliers = [];
  final _note = TextEditingController();

  @override
  void initState() {
    super.initState();
    final w = widget.order;
    _o = w ?? SupplierOrder(createdAt: DateTime.now());
    if (w != null) _o.items = List.of(w.items);
    _note.text = _o.note;
    Repo.suppliers().then((s) {
      if (mounted) setState(() => _suppliers = s);
    });
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _editItem([DocLine? l]) async {
    DocLine? line = l;
    if (line == null) {
      final p = await pickProduct(context);
      if (p == null || !mounted) return;
      line = DocLine(productId: p.id!, name: p.name, unit: p.unit, qty: 1, price: p.buyPrice);
    }
    final q = TextEditingController(text: qtyText(line.qty));
    final pr = TextEditingController(text: line.price == 0 ? '' : nf(line.price));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(line!.name),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: q,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: qtyFormatters,
            decoration: inputDeco('Jumlah dipesan', suffix: line.unit),
          ),
          const SizedBox(height: 8),
          MoneyField(controller: pr, label: 'Harga beli per ${line.unit}', icon: Icons.sell_outlined),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('OK')),
        ],
      ),
    );
    if (ok == true && parseQty(q.text) > 0) {
      setState(() {
        line!.qty = parseQty(q.text);
        line.price = parseNum(pr.text);
        if (!_o.items.contains(line)) _o.items.add(line);
      });
    }
    disposeLater(q);
    disposeLater(pr);
  }

  /// Isi otomatis barang yang stoknya di bawah minimum (dari supplier ini bila ada)
  Future<void> _fillLow() async {
    final low = await Repo.lowStock();
    if (!mounted) return;
    var n = 0;
    setState(() {
      for (final p in low) {
        if (_o.items.any((l) => l.productId == p.id)) continue;
        final need = (p.minStock * 2 - p.stock).ceilToDouble();
        _o.items.add(DocLine(productId: p.id!, name: p.name, unit: p.unit, qty: need <= 0 ? 1 : need, price: p.buyPrice));
        n++;
      }
    });
    Notify.info(n == 0 ? 'Tidak ada barang di bawah stok minimum' : '$n barang stok menipis ditambahkan');
  }

  Future<void> _save() async {
    if (_o.items.isEmpty) {
      Notify.warning('Tambahkan barang');
      return;
    }
    final app = context.read<AppState>();
    _o
      ..note = _note.text
      ..userName = app.userName;
    final saved = await Repo4.saveSupplierOrder(_o);
    await Activity.log('pembelian', widget.order == null ? 'PO supplier baru' : 'Ubah PO supplier', '${saved.no} • ${saved.supplierName} • ${rp(saved.total)}');
    if (!mounted) return;
    Notify.success('PO ${saved.no} disimpan');
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final total = _o.items.fold<int>(0, (a, l) => a + l.subtotal);
    return Scaffold(
      appBar: AppBar(title: Text(widget.order == null ? 'PO baru' : 'Ubah ${widget.order!.no}')),
      body: MaxWidth(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          DropdownButtonFormField<int?>(
            value: _suppliers.any((s) => s.id == _o.supplierId) ? _o.supplierId : null,
            isExpanded: true,
            decoration: inputDeco('Supplier', icon: Icons.local_shipping_outlined),
            items: [for (final s in _suppliers) DropdownMenuItem<int?>(value: s.id, child: Text(s.name))],
            onChanged: (v) => setState(() {
              _o.supplierId = v;
              _o.supplierName = _suppliers.firstWhere((s) => s.id == v).name;
            }),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_rounded),
            title: const Text('Perkiraan barang datang'),
            subtitle: Text(_o.expectedAt.isEmpty ? '-' : _o.expectedAt),
            onTap: () async {
              final d = await pickDay(context, _o.expectedAt);
              if (d != null) setState(() => _o.expectedAt = d);
            },
          ),
          const SectionTitle('BARANG DIPESAN'),
          for (final l in _o.items)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${fq(l.qty)} ${l.unit} x ${rp(l.price)} = ${rp(l.subtotal)}'),
              onTap: () => _editItem(l),
              trailing: IconButton(onPressed: () => setState(() => _o.items.remove(l)), icon: const Icon(Icons.close_rounded)),
            ),
          Wrap(spacing: 8, children: [
            TextButton.icon(onPressed: () => _editItem(), icon: const Icon(Icons.add_rounded), label: const Text('Tambah barang')),
            TextButton.icon(onPressed: _fillLow, icon: const Icon(Icons.auto_fix_high_rounded), label: const Text('Isi dari stok menipis')),
          ]),
          Text('Total ${rp(total)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          const SizedBox(height: 12),
          TextField(controller: _note, maxLines: 2, decoration: inputDeco('Catatan untuk supplier', icon: Icons.notes_rounded)),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save_rounded), label: const Text('SIMPAN PO')),
        ]),
      ),
    );
  }
}

// ======================================================================= DETAIL / TERIMA
class SupplierOrderDetail extends StatefulWidget {
  final int id;
  const SupplierOrderDetail({super.key, required this.id});

  @override
  State<SupplierOrderDetail> createState() => _SupplierOrderDetailState();
}

class _SupplierOrderDetailState extends State<SupplierOrderDetail> {
  SupplierOrder? _o;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final o = await Repo4.supplierOrderById(widget.id);
    if (mounted) setState(() => _o = o);
  }

  Future<void> _receive() async {
    final o = _o!;
    final app = context.read<AppState>();
    final qty = {for (final l in o.items) l.id!: TextEditingController(text: l.remaining > 0 ? qtyText(l.remaining) : '0')};
    final price = {for (final l in o.items) l.id!: TextEditingController(text: nf(l.price))};
    final exp = <int, String>{};
    var pay = 'lunas';
    final ref = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              const Text('Terima barang', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const Text('Isi jumlah yang benar-benar datang. Sisanya tetap tercatat di PO.', style: TextStyle(fontSize: 12)),
              const SizedBox(height: 8),
              for (final l in o.items.where((l) => l.remaining > 0))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${l.name} (sisa ${fq(l.remaining)} ${l.unit})', style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Row(children: [
                      Expanded(
                        child: TextField(
                          controller: qty[l.id],
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          inputFormatters: qtyFormatters,
                          decoration: inputDeco('Diterima', suffix: l.unit),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: MoneyField(controller: price[l.id]!, label: 'Harga beli', icon: Icons.sell_outlined)),
                      IconButton(
                        tooltip: 'Kadaluwarsa',
                        onPressed: () async {
                          final d = await pickDay(ctx, exp[l.id] ?? '');
                          if (d != null) setS(() => exp[l.id!] = d);
                        },
                        icon: Icon(Icons.event_busy_rounded, color: (exp[l.id] ?? '').isEmpty ? null : Colors.orange),
                      ),
                    ]),
                  ]),
                ),
              TextField(controller: ref, decoration: inputDeco('No. faktur supplier (opsional)', icon: Icons.receipt_outlined)),
              const SizedBox(height: 10),
              SegmentedButton<String>(
                segments: const [ButtonSegment(value: 'lunas', label: Text('Lunas')), ButtonSegment(value: 'hutang', label: Text('Hutang'))],
                selected: {pay},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setS(() => pay = v.first),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(onPressed: () => Navigator.pop(ctx, true), icon: const Icon(Icons.inventory_rounded), label: const Text('TERIMA & MASUKKAN STOK')),
            ]),
          ),
        ),
      ),
    );
    if (ok != true) {
      for (final c in [...qty.values, ...price.values, ref]) {
        disposeLater(c);
      }
      return;
    }
    final recv = <int, (double, int, String)>{};
    for (final l in o.items) {
      final q = parseQty(qty[l.id]!.text);
      if (q > 0) recv[l.id!] = (q, parseNum(price[l.id]!.text), exp[l.id] ?? '');
    }
    final refNo = ref.text;
    for (final c in [...qty.values, ...price.values, ref]) {
      disposeLater(c);
    }
    if (recv.isEmpty) {
      Notify.warning('Tidak ada jumlah yang diterima');
      return;
    }
    Supplier? sup;
    if (o.supplierId != null) {
      final all = await Repo.suppliers();
      for (final s in all) {
        if (s.id == o.supplierId) sup = s;
      }
    }
    try {
      final pb = await Repo4.receiveSupplierOrder(o, recv,
          user: app.userName, supplier: sup, refNo: refNo, payStatus: pay, paidAmount: pay == 'lunas' ? null : 0,
          dueDate: pay == 'lunas' ? '' : dbDay(DateTime.now().add(const Duration(days: 30))));
      if (pb != null) {
        await Activity.log('pembelian', 'Terima barang PO', '${o.no} → ${pb.invoiceNo} • ${rp(pb.total)}');
        Notify.success('Barang diterima • nota ${pb.invoiceNo}');
      }
      _load();
    } catch (e) {
      Notify.error('Gagal: $e');
    }
  }

  Future<void> _share(bool pdf) async {
    final o = _o!;
    await TableExport.run(context.read<AppState>(),
        title: 'Purchase Order ${o.no}',
        subtitle: 'Kepada: ${o.supplierName.isEmpty ? '-' : o.supplierName} • ${fmtDate(o.createdAt)}${o.expectedAt.isEmpty ? '' : ' • dikirim ${o.expectedAt}'}',
        headers: ['No', 'Barang', 'Jumlah', 'Satuan', 'Harga', 'Subtotal'],
        rows: [
          for (var i = 0; i < o.items.length; i++) [i + 1, o.items[i].name, o.items[i].qty, o.items[i].unit, o.items[i].price, o.items[i].subtotal],
        ],
        numeric: {0, 2, 4, 5},
        flex: [0.5, 4, 1, 1, 1.4, 1.5],
        summary: [('Total', rp(o.total)), if (o.note.isNotEmpty) ('Catatan', o.note)],
        pdf: pdf,
        fileBase: 'PO_${o.no}');
  }

  @override
  Widget build(BuildContext context) {
    final o = _o;
    final app = context.watch<AppState>();
    if (o == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final open = o.status == 'open' || o.status == 'sebagian';
    return Scaffold(
      appBar: AppBar(title: Text(o.no), actions: [
        IconButton(tooltip: 'PDF', onPressed: () => _share(true), icon: const Icon(Icons.picture_as_pdf_rounded)),
        IconButton(tooltip: 'Cetak', onPressed: () => PrinterService.printItems(app, supplierOrderReceipt(app, o)), icon: const Icon(Icons.print_rounded)),
        if (o.status == 'open')
          IconButton(
            tooltip: 'Ubah',
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => SupplierOrderForm(order: o)));
              _load();
            },
            icon: const Icon(Icons.edit_rounded),
          ),
      ]),
      body: MaxWidth(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          SoftCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(o.supplierName.isEmpty ? 'Tanpa supplier' : o.supplierName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              Text('Dibuat ${fmtDate(o.createdAt)} oleh ${o.userName}'),
              if (o.expectedAt.isNotEmpty) Text('Perkiraan datang ${o.expectedAt}'),
              const SizedBox(height: 6),
              Pill(o.statusLabel, color: Theme.of(context).colorScheme.primary),
            ]),
          ),
          const SectionTitle('BARANG'),
          for (final l in o.items)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(l.name),
              subtitle: Text('Pesan ${fq(l.qty)} • diterima ${fq(l.received)} ${l.unit} • ${rp(l.price)}'),
              trailing: Icon(l.received >= l.qty ? Icons.check_circle_rounded : Icons.timelapse_rounded,
                  color: l.received >= l.qty ? Colors.green : Colors.orange),
            ),
          const Divider(),
          Text('Total PO ${rp(o.total)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          if (o.note.isNotEmpty) Text('Catatan: ${o.note}'),
          const SizedBox(height: 16),
          if (open && app.can('perm_purchase'))
            FilledButton.icon(onPressed: _receive, icon: const Icon(Icons.move_to_inbox_rounded), label: const Text('TERIMA BARANG')),
          if (open)
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              onPressed: () async {
                final ok = await confirmDialog(context, title: 'Batalkan PO?', message: o.no, danger: true, okText: 'Batalkan');
                if (!ok) return;
                await Repo4.setSupplierOrderStatus(o.id!, 'batal');
                _load();
              },
              icon: const Icon(Icons.cancel_outlined),
              label: const Text('Batalkan PO'),
            ),
        ]),
      ),
    );
  }
}
