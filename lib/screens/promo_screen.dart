import 'package:flutter/material.dart';

import '../db/database.dart';
import '../models.dart';
import '../utils/format.dart';
import '../utils/notify.dart';
import '../widgets/common.dart';
import '../widgets/pickers.dart';

/// Daftar promo: Tebus Murah, Beli X Gratis Y (4 tipe). Harga bertingkat diatur per barang.
class PromoScreen extends StatefulWidget {
  const PromoScreen({super.key});

  @override
  State<PromoScreen> createState() => _PromoScreenState();
}

class _PromoScreenState extends State<PromoScreen> {
  List<Promo> _list = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await Repo4.promos();
    if (mounted) {
      setState(() {
        _list = l;
        _loading = false;
      });
    }
  }

  String _desc(Promo p) {
    final a = p.productName.isEmpty ? '?' : p.productName;
    switch (p.type) {
      case 'tebus':
        return 'Belanja min. ${rp(p.minTotal)} → $a jadi ${rp(p.value)} (maks ${fq(p.getQty)})';
      case 'bxgy_same':
        return 'Beli ${fq(p.buyQty)} $a gratis ${fq(p.getQty)}';
      case 'bxgy_other':
        return 'Beli ${fq(p.buyQty)} $a gratis ${fq(p.getQty)} ${p.getProductName.isEmpty ? '?' : p.getProductName}';
      case 'bxgy_cat':
        return 'Beli ${fq(p.buyQty)} barang ${p.categoryName.isEmpty ? '?' : p.categoryName} (campur) gratis ${fq(p.getQty)} termurah';
      case 'bxgy_pct':
        return 'Beli ${fq(p.buyQty)} $a, ${fq(p.getQty)} berikutnya diskon ${p.value}%';
    }
    return p.typeLabel;
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Scaffold(
      appBar: AppBar(title: const Text('Promo')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => const PromoForm()));
          _load();
        },
        icon: const Icon(Icons.add_rounded),
        label: const Text('Promo baru'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : MaxWidth(
              child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 90), children: [
                SoftCard(
                  child: Text(
                    'Promo berjalan otomatis di kasir saat syaratnya terpenuhi. Barang gratis tetap harus discan / dimasukkan ke keranjang. '
                    'Harga bertingkat per jumlah (grosir) diatur di form barang › Harga grosir / bertingkat.',
                    style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(height: 8),
                if (_list.isEmpty) const SizedBox(height: 300, child: EmptyState(icon: Icons.local_offer_outlined, title: 'Belum ada promo')),
                for (final p in _list)
                  Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      leading: Icon(p.type == 'tebus' ? Icons.shopping_basket_rounded : Icons.card_giftcard_rounded,
                          color: p.runningOn(now) ? Colors.deepPurple : Colors.grey),
                      title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('${_desc(p)}\n${p.dateFrom.isEmpty && p.dateTo.isEmpty ? 'Tanpa batas waktu' : '${p.dateFrom.isEmpty ? '...' : p.dateFrom} s/d ${p.dateTo.isEmpty ? '...' : p.dateTo}'}'),
                      isThreeLine: true,
                      trailing: Switch(
                        value: p.active,
                        onChanged: (v) async {
                          p.active = v;
                          await Repo4.savePromo(p);
                          _load();
                        },
                      ),
                      onTap: () async {
                        await Navigator.push(context, MaterialPageRoute(builder: (_) => PromoForm(promo: p)));
                        _load();
                      },
                    ),
                  ),
              ]),
            ),
    );
  }
}

class PromoForm extends StatefulWidget {
  final Promo? promo;
  const PromoForm({super.key, this.promo});

  @override
  State<PromoForm> createState() => _PromoFormState();
}

class _PromoFormState extends State<PromoForm> {
  late Promo _p;
  final _name = TextEditingController();
  final _min = TextEditingController();
  final _buy = TextEditingController();
  final _get = TextEditingController();
  final _value = TextEditingController();
  List<Category> _cats = [];

  @override
  void initState() {
    super.initState();
    final w = widget.promo;
    _p = w == null
        ? Promo(name: '', type: 'bxgy_same', buyQty: 2, getQty: 1)
        : (Promo.fromMap({...w.toMap(), 'id': w.id})
          ..productName = w.productName
          ..getProductName = w.getProductName
          ..categoryName = w.categoryName);
    _name.text = _p.name;
    _min.text = _p.minTotal == 0 ? '' : nf(_p.minTotal);
    _buy.text = qtyText(_p.buyQty);
    _get.text = qtyText(_p.getQty);
    _value.text = _p.value == 0 ? '' : (_p.type == 'bxgy_pct' ? '${_p.value}' : nf(_p.value));
    Repo.categories().then((c) {
      if (mounted) setState(() => _cats = c);
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _min, _buy, _get, _value]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    _p.name = _name.text.trim();
    _p.minTotal = parseNum(_min.text);
    _p.buyQty = parseQty(_buy.text);
    _p.getQty = parseQty(_get.text);
    _p.value = _p.type == 'bxgy_pct' ? (int.tryParse(_value.text.trim()) ?? 0).clamp(0, 100).toInt() : parseNum(_value.text);
    if (_p.name.isEmpty) {
      Notify.warning('Isi nama promo');
      return;
    }
    final needA = _p.type != 'bxgy_cat';
    if (needA && _p.productId == null) {
      Notify.warning('Pilih barang promo');
      return;
    }
    if (_p.type == 'bxgy_other' && _p.getProductId == null) {
      Notify.warning('Pilih barang gratis');
      return;
    }
    if (_p.type == 'bxgy_cat' && _p.categoryId == null) {
      Notify.warning('Pilih kategori');
      return;
    }
    if (_p.type == 'tebus' && _p.minTotal <= 0) {
      Notify.warning('Isi minimal belanja');
      return;
    }
    if (_p.type != 'tebus' && (_p.buyQty <= 0 || _p.getQty <= 0)) {
      Notify.warning('Isi jumlah beli & gratis');
      return;
    }
    if (_p.type == 'bxgy_pct' && _p.value <= 0) {
      Notify.warning('Isi persen diskon');
      return;
    }
    await Repo4.savePromo(_p);
    await Activity.log('pengaturan', widget.promo == null ? 'Tambah promo' : 'Ubah promo', '${_p.name} • ${_p.typeLabel}');
    if (!mounted) return;
    Notify.success('Promo disimpan');
    Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(context, title: 'Hapus promo?', message: _p.name, danger: true, okText: 'Hapus');
    if (!ok || _p.id == null) return;
    await Repo4.deletePromo(_p.id!);
    if (mounted) Navigator.pop(context, true);
  }

  Widget _productTile(String label, String name, VoidCallback onTap) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.inventory_2_outlined),
        title: Text(label),
        subtitle: Text(name.isEmpty ? 'Belum dipilih' : name, style: const TextStyle(fontWeight: FontWeight.w700)),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) {
    final t = _p.type;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.promo == null ? 'Promo baru' : 'Ubah promo'),
        actions: [if (widget.promo != null) IconButton(onPressed: _delete, icon: const Icon(Icons.delete_outline_rounded))],
      ),
      body: MaxWidth(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(controller: _name, decoration: inputDeco('Nama promo (tampil di struk)', icon: Icons.local_offer_outlined)),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: t,
            isExpanded: true,
            decoration: inputDeco('Jenis promo', icon: Icons.category_outlined),
            items: [for (final e in Promo.typeLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _p.type = v ?? 'bxgy_same'),
          ),
          const SizedBox(height: 8),
          if (t != 'bxgy_cat')
            _productTile(t == 'tebus' ? 'Barang tebus murah' : 'Barang yang dibeli', _p.productName, () async {
              final p = await pickProduct(context);
              if (p != null) {
                setState(() {
                  _p.productId = p.id;
                  _p.productName = p.name;
                });
              }
            }),
          if (t == 'bxgy_other')
            _productTile('Barang gratis', _p.getProductName, () async {
              final p = await pickProduct(context);
              if (p != null) {
                setState(() {
                  _p.getProductId = p.id;
                  _p.getProductName = p.name;
                });
              }
            }),
          if (t == 'bxgy_cat')
            DropdownButtonFormField<int?>(
              value: _cats.any((c) => c.id == _p.categoryId) ? _p.categoryId : null,
              isExpanded: true,
              decoration: inputDeco('Kategori', icon: Icons.category_rounded),
              items: [for (final c in _cats) DropdownMenuItem<int?>(value: c.id, child: Text(c.name))],
              onChanged: (v) => setState(() => _p.categoryId = v),
            ),
          const SizedBox(height: 12),
          if (t == 'tebus') ...[
            MoneyField(controller: _min, label: 'Minimal belanja (barang lain)', icon: Icons.shopping_cart_checkout_rounded),
            const SizedBox(height: 12),
            MoneyField(controller: _value, label: 'Harga tebus per satuan', icon: Icons.sell_outlined),
            const SizedBox(height: 12),
            TextField(
              controller: _get,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: qtyFormatters,
              decoration: inputDeco('Maksimal jumlah yang boleh ditebus', icon: Icons.numbers_rounded),
            ),
          ] else ...[
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _buy,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: qtyFormatters,
                  decoration: inputDeco('Beli (X)', icon: Icons.shopping_bag_outlined),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _get,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: qtyFormatters,
                  decoration: inputDeco(t == 'bxgy_pct' ? 'Diskon untuk (Y)' : 'Gratis (Y)', icon: Icons.card_giftcard_rounded),
                ),
              ),
            ]),
            if (t == 'bxgy_pct') ...[
              const SizedBox(height: 12),
              TextField(
                controller: _value,
                keyboardType: TextInputType.number,
                decoration: inputDeco('Diskon (%) untuk barang ke-Y', icon: Icons.percent_rounded, suffix: '%'),
              ),
            ],
          ],
          const SectionTitle('MASA BERLAKU (OPSIONAL)'),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  final d = await pickDay(context, _p.dateFrom);
                  if (d != null) setState(() => _p.dateFrom = d);
                },
                icon: const Icon(Icons.event_rounded),
                label: Text(_p.dateFrom.isEmpty ? 'Mulai' : _p.dateFrom),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  final d = await pickDay(context, _p.dateTo);
                  if (d != null) setState(() => _p.dateTo = d);
                },
                icon: const Icon(Icons.event_busy_rounded),
                label: Text(_p.dateTo.isEmpty ? 'Selesai' : _p.dateTo),
              ),
            ),
            IconButton(
              tooltip: 'Tanpa batas',
              onPressed: () => setState(() {
                _p.dateFrom = '';
                _p.dateTo = '';
              }),
              icon: const Icon(Icons.all_inclusive_rounded),
            ),
          ]),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Promo aktif'),
            value: _p.active,
            onChanged: (v) => setState(() => _p.active = v),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save_rounded), label: const Text('SIMPAN PROMO')),
        ]),
      ),
    );
  }
}
