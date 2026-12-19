import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../db/database.dart';
import '../models.dart';
import '../services/printer.dart';
import '../utils/format.dart';
import '../utils/notify.dart';
import '../widgets/common.dart';
import '../widgets/details.dart';
import '../widgets/pickers.dart';
import 'customers_screen.dart';

/// Nota pre-order untuk printer thermal
List<PItem> preorderReceipt(AppState app, PreOrder p) {
  final f = TextFmt(Receipts.chars(app));
  const a = TextFmt.ascii;
  final out = Receipts.header(app);
  out.add(PText(f.sep()));
  out.add(PText(f.center('NOTA PRE-ORDER'), bold: true));
  out.add(PText(f.kv('No', p.no)));
  out.add(PText(f.kv('Tgl', '${fmtDateShort(p.createdAt)} ${fmtTime(p.createdAt)}')));
  out.add(PText(f.kv('Plgn', a(p.customer.isEmpty ? '-' : p.customer))));
  if (p.phone.isNotEmpty) out.add(PText(f.kv('Telp', a(p.phone))));
  out.add(PText(f.kv('Ambil', p.pickupAt.isEmpty ? '-' : p.pickupAt), bold: true));
  out.add(PText(f.sep()));
  for (final it in p.items) {
    for (final l in f.wrap(a(it.name))) {
      out.add(PText(l));
    }
    out.add(PText(f.lr('  ${fq(it.qty)} x ${nf(it.price)}', nf(it.subtotal))));
  }
  out.add(PText(f.sep()));
  out.add(PText(f.lr('TOTAL', nf(p.total)), bold: true));
  out.add(PText(f.lr('DP / dibayar', nf(p.dp))));
  out.add(PText(f.lr(p.remaining > 0 ? 'SISA BAYAR' : 'LUNAS', nf(p.remaining)), bold: true, big: true));
  out.add(PText(f.kv('Status', a(p.statusLabel))));
  if (p.note.trim().isNotEmpty) {
    for (final l in f.wrap('Catatan: ${a(p.note.trim())}')) {
      out.add(PText(l));
    }
  }
  out.add(PText(f.sep()));
  out.add(PText(f.center('Bawa nota ini saat mengambil')));
  out.add(PBarcode(p.no));
  return out;
}

class PreOrderScreen extends StatefulWidget {
  const PreOrderScreen({super.key});

  @override
  State<PreOrderScreen> createState() => _PreOrderScreenState();
}

class _PreOrderScreenState extends State<PreOrderScreen> {
  String _status = 'aktif';
  String _q = '';
  List<PreOrder> _list = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await Repo4.preorders(status: _status == 'semua' ? '' : _status, q: _q);
    if (mounted) {
      setState(() {
        _list = l;
        _loading = false;
      });
    }
  }

  Color _color(String s) => switch (s) { 'siap' => Colors.teal, 'selesai' => Colors.green, 'batal' => Colors.grey, _ => Colors.orange };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Pre-Order')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => const PreOrderForm()));
          _load();
        },
        icon: const Icon(Icons.add_rounded),
        label: const Text('Pesanan baru'),
      ),
      body: MaxWidth(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              decoration: inputDeco('Cari no / nama / telepon', icon: Icons.search_rounded),
              onChanged: (v) {
                _q = v;
                _load();
              },
            ),
          ),
          SizedBox(
            height: 42,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              for (final e in const [('aktif', 'Belum diambil'), ('selesai', 'Selesai'), ('batal', 'Batal'), ('semua', 'Semua')])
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
                    ? const EmptyState(icon: Icons.event_note_outlined, title: 'Belum ada pre-order')
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 90),
                        itemCount: _list.length,
                        itemBuilder: (_, i) {
                          final p = _list[i];
                          final isLate = (p.status == 'open' || p.status == 'siap') && p.pickupAt.isNotEmpty && p.pickupAt.compareTo(dbDateTime(DateTime.now())) < 0;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 6),
                            child: ListTile(
                              title: Text('${p.customer.isEmpty ? '-' : p.customer} • ${rp(p.total)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text('${p.no} • ambil ${p.pickupAt.isEmpty ? '-' : p.pickupAt}${isLate ? ' (LEWAT)' : ''}\n'
                                  'DP ${rp(p.dp)} • sisa ${rp(p.remaining)}'),
                              isThreeLine: true,
                              trailing: Pill(p.statusLabel, color: isLate ? Colors.red : _color(p.status)),
                              onTap: () async {
                                await Navigator.push(context, MaterialPageRoute(builder: (_) => PreOrderDetail(id: p.id!)));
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
class PreOrderForm extends StatefulWidget {
  final PreOrder? order;
  const PreOrderForm({super.key, this.order});

  @override
  State<PreOrderForm> createState() => _PreOrderFormState();
}

class _PreOrderFormState extends State<PreOrderForm> {
  late PreOrder _p;
  final _customer = TextEditingController();
  final _phone = TextEditingController();
  final _note = TextEditingController();
  final _dp = TextEditingController();
  DateTime _pickup = DateTime.now().add(const Duration(days: 1));

  @override
  void initState() {
    super.initState();
    final o = widget.order;
    _p = o ?? PreOrder(createdAt: DateTime.now());
    if (o != null) {
      _p.items = List.of(o.items);
      _pickup = DateTime.tryParse(o.pickupAt.replaceFirst(' ', 'T')) ?? _pickup;
    }
    _customer.text = _p.customer;
    _phone.text = _p.phone;
    _note.text = _p.note;
    _dp.text = _p.dp == 0 ? '' : nf(_p.dp);
  }

  @override
  void dispose() {
    for (final c in [_customer, _phone, _note, _dp]) {
      c.dispose();
    }
    super.dispose();
  }

  int get _total => _p.items.fold<int>(0, (a, l) => a + l.subtotal);

  Future<void> _addItem([DocLine? l]) async {
    DocLine? line = l;
    if (line == null) {
      final p = await pickProduct(context);
      if (p == null || !mounted) return;
      line = DocLine(productId: p.id!, name: p.name, unit: p.unit, qty: 1, price: p.sellPrice);
    }
    final q = TextEditingController(text: qtyText(line.qty));
    final pr = TextEditingController(text: nf(line.price));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(line!.name),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: q,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: qtyFormatters,
            decoration: inputDeco('Jumlah', suffix: line.unit),
          ),
          const SizedBox(height: 8),
          MoneyField(controller: pr, label: 'Harga', icon: Icons.sell_outlined),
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
        if (!_p.items.contains(line)) _p.items.add(line);
      });
    }
    disposeLater(q);
    disposeLater(pr);
  }

  Future<void> _save() async {
    if (_p.items.isEmpty) {
      Notify.warning('Tambahkan barang pesanan');
      return;
    }
    if (_customer.text.trim().isEmpty) {
      Notify.warning('Isi nama pemesan');
      return;
    }
    final app = context.read<AppState>();
    _p
      ..customer = _customer.text.trim()
      ..phone = _phone.text.trim()
      ..note = _note.text.trim()
      ..pickupAt = '${dbDay(_pickup)} ${_pickup.hour.toString().padLeft(2, '0')}:${_pickup.minute.toString().padLeft(2, '0')}'
      ..userName = app.userName;
    if (widget.order == null) _p.dp = parseNum(_dp.text);
    final saved = await Repo4.savePreOrder(_p);
    await Activity.log('penjualan', widget.order == null ? 'Pre-order baru' : 'Ubah pre-order', '${saved.no} • ${saved.customer} • ${rp(saved.total)} • DP ${rp(saved.dp)}');
    if (!mounted) return;
    Notify.success('Pre-order ${saved.no} disimpan');
    if (widget.order == null && PrinterService.configured(app)) {
      final pr = await confirmDialog(context, title: 'Cetak nota pre-order?', message: 'Nota diberikan ke pemesan sebagai bukti DP.', okText: 'Cetak');
      if (pr) await PrinterService.printItems(app, preorderReceipt(app, (await Repo4.preorderById(saved.id!))!));
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.order == null ? 'Pre-order baru' : 'Ubah ${widget.order!.no}')),
      body: MaxWidth(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Row(children: [
            Expanded(child: TextField(controller: _customer, decoration: inputDeco('Nama pemesan *', icon: Icons.person_outline_rounded))),
            IconButton.filledTonal(
              tooltip: 'Pilih pelanggan',
              onPressed: () async {
                final c = await pickCustomer(context);
                if (c == null || (c.id ?? -1) < 0) return;
                setState(() {
                  _p.customerId = c.id;
                  _customer.text = c.name;
                  if (_phone.text.isEmpty) _phone.text = c.phone;
                });
              },
              icon: const Icon(Icons.person_search_rounded),
            ),
          ]),
          const SizedBox(height: 10),
          TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: inputDeco('No. HP', icon: Icons.phone_outlined)),
          const SizedBox(height: 10),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_available_rounded),
            title: const Text('Jadwal ambil'),
            subtitle: Text('${fmtDate(_pickup)} • ${fmtTime(_pickup)}', style: const TextStyle(fontWeight: FontWeight.w700)),
            trailing: const Icon(Icons.edit_calendar_rounded),
            onTap: () async {
              final d = await showDatePicker(context: context, initialDate: _pickup, firstDate: DateTime(2020), lastDate: DateTime(2100));
              if (d == null || !mounted) return;
              final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_pickup));
              setState(() => _pickup = DateTime(d.year, d.month, d.day, t?.hour ?? 9, t?.minute ?? 0));
            },
          ),
          const SectionTitle('BARANG PESANAN'),
          for (final l in _p.items)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${fq(l.qty)} ${l.unit} x ${rp(l.price)} = ${rp(l.subtotal)}'),
              onTap: () => _addItem(l),
              trailing: IconButton(onPressed: () => setState(() => _p.items.remove(l)), icon: const Icon(Icons.close_rounded)),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: () => _addItem(), icon: const Icon(Icons.add_rounded), label: const Text('Tambah barang')),
          ),
          Text('Total ${rp(_total)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          const SizedBox(height: 12),
          if (widget.order == null) MoneyField(controller: _dp, label: 'DP / uang muka (kosong = belum bayar)', icon: Icons.savings_outlined),
          const SizedBox(height: 10),
          TextField(controller: _note, maxLines: 2, decoration: inputDeco('Catatan pesanan', icon: Icons.notes_rounded)),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save_rounded), label: const Text('SIMPAN PRE-ORDER')),
        ]),
      ),
    );
  }
}

// ======================================================================= DETAIL
class PreOrderDetail extends StatefulWidget {
  final int id;
  const PreOrderDetail({super.key, required this.id});

  @override
  State<PreOrderDetail> createState() => _PreOrderDetailState();
}

class _PreOrderDetailState extends State<PreOrderDetail> {
  PreOrder? _p;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await Repo4.preorderById(widget.id);
    if (mounted) setState(() => _p = p);
  }

  Future<void> _addDp() async {
    final p = _p!;
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Terima pembayaran / DP'),
        content: MoneyField(controller: c, label: 'Jumlah (sisa ${rp(p.remaining)})', icon: Icons.payments_outlined),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Simpan')),
        ],
      ),
    );
    final v = parseNum(c.text);
    disposeLater(c);
    if (ok != true || v <= 0) return;
    await Repo4.addPreOrderDp(p.id!, v > p.remaining ? p.remaining : v);
    await Activity.log('penjualan', 'DP pre-order', '${p.no} • ${rp(v)}');
    _load();
  }

  Future<void> _complete() async {
    final p = _p!;
    final app = context.read<AppState>();
    final methods = app.payMethods;
    var method = methods.first;
    final c = TextEditingController(text: p.remaining > 0 ? nf(p.remaining) : '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Pesanan diambil'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Total ${rp(p.total)} • DP ${rp(p.dp)} • sisa ${rp(p.remaining)}'),
            const SizedBox(height: 10),
            Wrap(spacing: 6, children: [
              for (final m in methods) ChoiceChip(label: Text(m), selected: method == m, onSelected: (_) => setS(() => method = m)),
            ]),
            const SizedBox(height: 10),
            MoneyField(controller: c, label: 'Dibayar sekarang', icon: Icons.payments_outlined),
            const SizedBox(height: 6),
            const Text('Stok barang akan berkurang dan transaksi masuk ke laporan penjualan.', style: TextStyle(fontSize: 12)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Selesaikan')),
          ],
        ),
      ),
    );
    final pay = parseNum(c.text);
    disposeLater(c);
    if (ok != true) return;
    try {
      final sale = await Repo4.completePreOrder(p,
          payNow: pay, method: method, user: app.userName, prefix: app.get('invoice_prefix').isEmpty ? 'TK' : app.get('invoice_prefix'));
      await Activity.log('penjualan', 'Pre-order diambil', '${p.no} → ${sale.invoiceNo} • ${rp(sale.total)}');
      if (!mounted) return;
      Notify.success('Pre-order selesai • nota ${sale.invoiceNo}');
      if (PrinterService.configured(app)) await PrinterService.printSale(app, sale);
      _load();
    } catch (e) {
      Notify.error('Gagal: $e');
    }
  }

  Future<void> _setStatus(String s) async {
    final p = _p!;
    if (s == 'batal') {
      final ok = await confirmDialog(context, title: 'Batalkan pre-order?', message: 'DP ${rp(p.dp)} dikembalikan manual ke pemesan.', danger: true, okText: 'Batalkan');
      if (!ok) return;
    }
    await Repo4.setPreOrderStatus(p.id!, s);
    await Activity.log('penjualan', 'Status pre-order', '${p.no} → ${PreOrder.statusLabels[s]}');
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final app = context.watch<AppState>();
    if (p == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final open = p.status == 'open' || p.status == 'siap';
    return Scaffold(
      appBar: AppBar(title: Text(p.no), actions: [
        IconButton(
          tooltip: 'Cetak nota',
          onPressed: () => PrinterService.printItems(app, preorderReceipt(app, p)),
          icon: const Icon(Icons.print_rounded),
        ),
        if (open)
          IconButton(
            tooltip: 'Ubah',
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => PreOrderForm(order: p)));
              _load();
            },
            icon: const Icon(Icons.edit_rounded),
          ),
      ]),
      body: MaxWidth(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          SoftCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.customer, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              if (p.phone.isNotEmpty) Text(p.phone),
              const SizedBox(height: 6),
              Text('Ambil: ${p.pickupAt.isEmpty ? '-' : p.pickupAt}', style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('Dibuat ${fmtDateShort(p.createdAt)} ${fmtTime(p.createdAt)} oleh ${p.userName}'),
              const SizedBox(height: 6),
              Pill(p.statusLabel, color: Theme.of(context).colorScheme.primary),
            ]),
          ),
          const SectionTitle('BARANG'),
          for (final l in p.items)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(l.name),
              subtitle: Text('${fq(l.qty)} ${l.unit} x ${rp(l.price)}'),
              trailing: Text(rp(l.subtotal), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          const Divider(),
          Row(children: [const Expanded(child: Text('Total')), Text(rp(p.total), style: const TextStyle(fontWeight: FontWeight.w800))]),
          Row(children: [const Expanded(child: Text('DP / dibayar')), Text(rp(p.dp))]),
          Row(children: [
            const Expanded(child: Text('Sisa', style: TextStyle(fontWeight: FontWeight.w800))),
            Text(rp(p.remaining), style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: p.remaining > 0 ? Colors.deepOrange : Colors.green)),
          ]),
          if (p.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Catatan: ${p.note}')),
          const SizedBox(height: 16),
          if (open) ...[
            FilledButton.icon(onPressed: _complete, icon: const Icon(Icons.shopping_bag_rounded), label: const Text('PESANAN DIAMBIL (SELESAIKAN)')),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: p.remaining > 0 ? _addDp : null, icon: const Icon(Icons.savings_outlined), label: const Text('Terima DP'))),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: p.status == 'siap' ? null : () => _setStatus('siap'),
                  icon: const Icon(Icons.done_all_rounded),
                  label: const Text('Tandai siap'),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              onPressed: () => _setStatus('batal'),
              icon: const Icon(Icons.cancel_outlined),
              label: const Text('Batalkan pre-order'),
            ),
          ],
          if (p.saleId != null)
            OutlinedButton.icon(
              onPressed: () => showSaleDetail(context, p.saleId!),
              icon: const Icon(Icons.receipt_long_rounded),
              label: const Text('Lihat nota penjualan'),
            ),
        ]),
      ),
    );
  }
}
