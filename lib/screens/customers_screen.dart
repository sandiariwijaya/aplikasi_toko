import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../db/database.dart';
import '../models.dart';
import '../services/export.dart';
import '../utils/format.dart';
import '../utils/notify.dart';
import '../widgets/common.dart';
import '../widgets/details.dart';
import 'balances_screen.dart';
import 'purchase_screen.dart' show ProductPicker;

/// Daftar pelanggan + diskon & harga khusus
class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  List<Customer> _list = [];
  Map<int, int> _debt = {};
  String _q = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await Repo.customers(_q);
    final b = await Repo.balances('piutang');
    final d = <int, int>{};
    for (final x in b) {
      if (x.partyId != null) d[x.partyId!] = (d[x.partyId!] ?? 0) + x.remaining;
    }
    if (!mounted) return;
    setState(() {
      _list = l;
      _debt = d;
      _loading = false;
    });
  }

  Future<void> _export(bool pdf) async {
    final app = context.read<AppState>();
    await TableExport.run(app,
        title: 'Daftar Pelanggan',
        headers: ['No', 'Nama', 'Telepon', 'Alamat', 'Diskon %', 'Harga Khusus', 'Sisa Piutang'],
        rows: [
          for (var i = 0; i < _list.length; i++)
            [i + 1, _list[i].name, _list[i].phone, _list[i].address, _list[i].discountPct, _list[i].priceCount, _debt[_list[i].id] ?? 0]
        ],
        numeric: {0, 4, 5, 6},
        flex: [0.6, 2.4, 1.6, 3, 1, 1.2, 1.6],
        pdf: pdf);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final canEdit = app.can('perm_customers');
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text('Pelanggan (${_list.length})'),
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
      ),
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(
              onPressed: () async {
                final r = await editCustomer(context);
                if (r != null) _load();
              },
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Pelanggan'),
            )
          : null,
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
          child: TextField(
            onChanged: (v) {
              _q = v;
              _load();
            },
            decoration: const InputDecoration(hintText: 'Cari nama / telepon', prefixIcon: Icon(Icons.search_rounded), isDense: true),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _list.isEmpty
                  ? const EmptyState(icon: Icons.people_outline_rounded, title: 'Belum ada pelanggan', subtitle: 'Tambah pelanggan untuk harga khusus, diskon & piutang')
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 90),
                      itemCount: _list.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 6),
                      itemBuilder: (_, i) {
                        final c = _list[i];
                        final debt = _debt[c.id] ?? 0;
                        return SoftCard(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          onTap: () async {
                            await Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerDetail(customerId: c.id!)));
                            _load();
                          },
                          child: Row(children: [
                            ProductAvatar(c.name, size: 40),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700, height: 1.2)),
                                Text(
                                  [
                                    if (c.phone.isNotEmpty) c.phone,
                                    if (c.discountPct > 0) 'diskon ${fq(c.discountPct)}%',
                                    if (c.priceCount > 0) '${c.priceCount} harga khusus',
                                  ].join(' • '),
                                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, height: 1.2),
                                ),
                              ]),
                            ),
                            if (debt > 0) Pill('Piutang ${rp(debt)}', color: Colors.deepOrange),
                          ]),
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}

/// Form tambah / ubah pelanggan
Future<Customer?> editCustomer(BuildContext context, [Customer? c]) async {
  final name = TextEditingController(text: c?.name ?? '');
  final phone = TextEditingController(text: c?.phone ?? '');
  final addr = TextEditingController(text: c?.address ?? '');
  final disc = TextEditingController(text: c == null || c.discountPct == 0 ? '' : qtyText(c.discountPct));
  final note = TextEditingController(text: c?.note ?? '');
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(c == null ? 'Pelanggan Baru' : 'Ubah Pelanggan', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          TextField(controller: name, autofocus: c == null, textCapitalization: TextCapitalization.words, decoration: inputDeco('Nama pelanggan *', icon: Icons.person_rounded)),
          const SizedBox(height: 8),
          TextField(controller: phone, keyboardType: TextInputType.phone, decoration: inputDeco('No. HP / WA', icon: Icons.phone_rounded)),
          const SizedBox(height: 8),
          TextField(controller: addr, maxLines: 2, decoration: inputDeco('Alamat (untuk pengiriman)', icon: Icons.place_rounded)),
          const SizedBox(height: 8),
          TextField(
            controller: disc,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: qtyFormatters,
            decoration: inputDeco('Diskon otomatis (%)', icon: Icons.discount_rounded, suffix: '%'),
          ),
          const SizedBox(height: 8),
          TextField(controller: note, decoration: inputDeco('Catatan', icon: Icons.notes_rounded)),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: () => Navigator.pop(ctx, true), icon: const Icon(Icons.save_rounded), label: const Text('SIMPAN')),
        ]),
      ),
    ),
  );
  Customer? res;
  if (ok == true) {
    if (name.text.trim().isEmpty) {
      Notify.warning('Nama pelanggan wajib diisi');
    } else {
      var pct = parseQty(disc.text);
      if (pct < 0) pct = 0;
      if (pct > 100) pct = 100;
      final x = Customer(id: c?.id, name: name.text, phone: phone.text, address: addr.text, discountPct: pct, note: note.text);
      await Repo.saveCustomer(x);
      await Activity.log('pelanggan', c == null ? 'Tambah pelanggan' : 'Ubah pelanggan', '${x.name.trim()}${pct > 0 ? ' • diskon ${fq(pct)}%' : ''}');
      res = x;
    }
  }
  disposeLater(name);
  disposeLater(phone);
  disposeLater(addr);
  disposeLater(disc);
  disposeLater(note);
  return res;
}

/// Pilih pelanggan (dipakai di kasir). Hasil: Customer, atau Customer(id: -1) untuk "tanpa pelanggan".
Future<Customer?> pickCustomer(BuildContext context) {
  return showModalBottomSheet<Customer>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => const _CustomerPicker(),
  );
}

class _CustomerPicker extends StatefulWidget {
  const _CustomerPicker();

  @override
  State<_CustomerPicker> createState() => _CustomerPickerState();
}

class _CustomerPickerState extends State<_CustomerPicker> {
  List<Customer>? _list;
  String _q = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await Repo.customers(_q);
    if (mounted) setState(() => _list = l);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final cs = Theme.of(context).colorScheme;
    final l = _list;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: Row(children: [
            Expanded(
              child: TextField(
                onChanged: (v) {
                  _q = v;
                  _load();
                },
                decoration: const InputDecoration(hintText: 'Cari pelanggan', prefixIcon: Icon(Icons.search_rounded), isDense: true),
              ),
            ),
            if (app.can('perm_customers')) ...[
              const SizedBox(width: 6),
              IconButton.filledTonal(
                tooltip: 'Pelanggan baru',
                onPressed: () async {
                  final c = await editCustomer(context);
                  if (c != null && context.mounted) Navigator.pop(context, c);
                },
                icon: const Icon(Icons.person_add_alt_1_rounded),
              ),
            ],
          ]),
        ),
        ListTile(
          leading: const Icon(Icons.person_off_outlined),
          title: const Text('Tanpa pelanggan (umum)'),
          onTap: () => Navigator.pop(context, Customer(id: -1, name: '')),
        ),
        const Divider(height: 1),
        Expanded(
          child: l == null
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  itemCount: l.length,
                  itemBuilder: (_, i) {
                    final c = l[i];
                    return ListTile(
                      leading: ProductAvatar(c.name, size: 34),
                      title: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(
                        [
                          if (c.phone.isNotEmpty) c.phone,
                          if (c.discountPct > 0) 'diskon ${fq(c.discountPct)}%',
                          if (c.priceCount > 0) '${c.priceCount} harga khusus',
                        ].join(' • '),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                      onTap: () => Navigator.pop(context, c),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

/// Detail pelanggan: data, harga khusus, piutang
class CustomerDetail extends StatefulWidget {
  final int customerId;
  const CustomerDetail({super.key, required this.customerId});

  @override
  State<CustomerDetail> createState() => _CustomerDetailState();
}

class _CustomerDetailState extends State<CustomerDetail> {
  Customer? _c;
  List<(Product, int)> _prices = [];
  List<Balance> _debts = [];
  List<Sale> _sales = [];
  List<(String, double, int)> _top = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await Repo.customerById(widget.customerId);
    final pr = await Repo.customerPrices(widget.customerId);
    final d = await Repo.balances('piutang', partyId: widget.customerId);
    final sl = await Repo4.customerSales(widget.customerId);
    final top = await Repo4.customerTopItems(widget.customerId);
    if (!mounted) return;
    setState(() {
      _sales = sl;
      _top = top;
      _c = c;
      _prices = pr;
      _debts = d;
    });
  }

  Future<void> _addPrice([Product? p0, int? current]) async {
    var p = p0;
    p ??= await showModalBottomSheet<Product>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => const ProductPicker(),
    );
    if (p == null || p.id == null || !mounted) return;
    final prod = p;
    final c = TextEditingController(text: current == null ? '' : nf(current));
    final r = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(prod.name),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Harga normal: ${rp(prod.sellPrice)}'),
          const SizedBox(height: 10),
          MoneyField(controller: c, label: 'Harga khusus untuk ${_c?.name ?? ''}', autofocus: true),
        ]),
        actions: [
          if (current != null) TextButton(onPressed: () => Navigator.pop(ctx, 0), child: const Text('Hapus', style: TextStyle(color: Colors.red))),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseNum(c.text)), child: const Text('Simpan')),
        ],
      ),
    );
    disposeLater(c);
    if (r == null) return;
    await Repo.setCustomerPrice(widget.customerId, prod.id!, r);
    await Activity.log('harga', r <= 0 ? 'Hapus harga khusus' : 'Atur harga khusus', '${_c?.name}: ${prod.name}${r > 0 ? ' = ${rp(r)}' : ''}');
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = _c;
    final cs = Theme.of(context).colorScheme;
    final canEdit = app.can('perm_customers');
    final totalDebt = _debts.fold<int>(0, (a, b) => a + b.remaining);
    return Scaffold(
      appBar: AppBar(
        title: Text(c?.name ?? 'Pelanggan'),
        actions: [
          if (canEdit && c != null)
            IconButton(
              tooltip: 'Ubah',
              onPressed: () async {
                await editCustomer(context, c);
                _load();
              },
              icon: const Icon(Icons.edit_rounded),
            ),
          if (app.isOwner && c != null)
            IconButton(
              tooltip: 'Hapus',
              onPressed: () async {
                if (totalDebt > 0) {
                  Notify.warning('Pelanggan masih punya piutang');
                  return;
                }
                final ok = await confirmDialog(context, title: 'Hapus pelanggan?', message: c.name, danger: true, okText: 'Hapus');
                if (!ok) return;
                await Repo.deleteCustomer(c.id!);
                await Activity.log('pelanggan', 'Hapus pelanggan', c.name);
                if (context.mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.delete_outline_rounded),
            ),
        ],
      ),
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(onPressed: () => _addPrice(), icon: const Icon(Icons.sell_rounded), label: const Text('Harga Khusus'))
          : null,
      body: c == null
          ? const Center(child: CircularProgressIndicator())
          : MaxWidth(
              child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 90), children: [
                SoftCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (c.phone.isNotEmpty) Text('HP/WA: ${c.phone}'),
                    if (c.address.isNotEmpty) Text('Alamat: ${c.address}'),
                    Text('Diskon otomatis: ${c.discountPct > 0 ? '${fq(c.discountPct)}%' : '-'}'),
                    if (c.note.isNotEmpty) Text('Catatan: ${c.note}', style: TextStyle(color: cs.onSurfaceVariant)),
                  ]),
                ),
                SectionTitle('PIUTANG (${rp(totalDebt)})'),
                if (_debts.isEmpty)
                  const Padding(padding: EdgeInsets.all(8), child: Text('Tidak ada piutang'))
                else
                  for (final b in _debts)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: SoftCard(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        onTap: () async {
                          await showBalanceDetail(context, b);
                          _load();
                        },
                        child: Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(b.refNo, style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text('${fmtDateShort(b.date)} • total ${rp(b.total)}${b.dueDate.isEmpty ? '' : ' • jatuh tempo ${fmtDateShort(parseDb(b.dueDate))}'}',
                                  style: TextStyle(fontSize: 12, color: b.isOverdue ? Colors.red : cs.onSurfaceVariant)),
                            ]),
                          ),
                          Text(rp(b.remaining), style: const TextStyle(fontWeight: FontWeight.w800, color: Colors.deepOrange)),
                        ]),
                      ),
                    ),
                SectionTitle('RIWAYAT BELANJA (${_sales.length} nota • ${rp(_sales.fold<int>(0, (a, s) => a + s.total))})'),
                if (_sales.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Belum ada transaksi atas nama pelanggan ini.')),
                if (_sales.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      'Terakhir belanja ${fmtDate(_sales.first.createdAt)} • rata-rata ${rp((_sales.fold<int>(0, (a, s) => a + s.total) / _sales.length).round())} per nota',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                if (_top.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Wrap(spacing: 6, runSpacing: 4, children: [
                      for (final t in _top.take(6)) Pill('${t.$1} ×${fq(t.$2)}', color: Theme.of(context).colorScheme.primary),
                    ]),
                  ),
                for (final s in _sales.take(30))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.receipt_long_outlined),
                    title: Text('${s.invoiceNo} • ${rp(s.total)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${fmtDateShort(s.createdAt)} ${fmtTime(s.createdAt)} • ${s.method}${s.isCredit ? ' • ${s.payLabel}' : ''}'),
                    onTap: () => showSaleDetail(context, s.id, onChanged: _load),
                  ),
                if (_sales.length > 30) Text('... dan ${_sales.length - 30} nota lainnya', style: const TextStyle(fontSize: 12)),
                SectionTitle('HARGA KHUSUS (${_prices.length})'),
                if (_prices.isEmpty)
                  const Padding(padding: EdgeInsets.all(8), child: Text('Belum ada harga khusus. Harga normal yang dipakai.')),
                for (final e in _prices)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: SoftCard(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      onTap: canEdit ? () => _addPrice(e.$1, e.$2) : null,
                      child: Row(children: [
                        ProductAvatar(e.$1.name, size: 36, photo: e.$1.photo),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(e.$1.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text('Normal ${rp(e.$1.sellPrice)}',
                                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, decoration: TextDecoration.lineThrough)),
                          ]),
                        ),
                        Text(rp(e.$2), style: TextStyle(fontWeight: FontWeight.w900, color: cs.primary)),
                      ]),
                    ),
                  ),
              ]),
            ),
    );
  }
}
