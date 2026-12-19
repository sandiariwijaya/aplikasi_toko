import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../db/database.dart';
import '../models.dart';
import '../services/local_barcode_db.dart';
import '../services/off_lookup.dart';
import '../services/photo.dart';
import '../services/stock_alert.dart';
import '../utils/format.dart';
import '../utils/notify.dart';
import '../widgets/common.dart';
import '../widgets/scanner.dart';

/// Ubah cepat harga jual & stok (dipakai di halaman penjualan, barang, stok)
Future<bool> quickEditProduct(BuildContext context, Product p, {String from = 'halaman penjualan'}) async {
  final app = context.read<AppState>();
  final canPrice = app.can('perm_edit_price') || app.can('perm_products');
  final canStock = app.can('perm_edit_stock') || app.can('perm_stock');
  if (!canPrice && !canStock) {
    Notify.warning('Anda tidak punya akses mengubah harga/stok');
    return false;
  }
  final price = TextEditingController(text: nf(p.sellPrice));
  final stock = TextEditingController(text: qtyText(p.stock));
  final note = TextEditingController();
  final r = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(ctx).viewInsets.bottom + 20),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            ProductAvatar(p.name, photo: p.photo),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                Text('${p.barcode.isEmpty ? 'Tanpa barcode' : p.barcode} • ${p.unit}', style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
                if (app.can('perm_buy_price')) Text('Harga beli: ${rp(p.buyPrice)}', style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
              ]),
            ),
          ]),
          const SizedBox(height: 18),
          MoneyField(controller: price, label: 'Harga jual', icon: Icons.sell_outlined, enabled: canPrice),
          const SizedBox(height: 12),
          TextField(
            controller: stock,
            enabled: canStock,
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            inputFormatters: qtyFormatters,
            decoration: inputDeco('Stok sekarang (hasil hitung fisik)', icon: Icons.inventory_outlined, suffix: p.unit),
          ),
          const SizedBox(height: 12),
          TextField(controller: note, enabled: canStock, decoration: inputDeco('Alasan ubah stok (opsional)', icon: Icons.notes_rounded)),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.save_rounded),
            label: const Padding(padding: EdgeInsets.all(12), child: Text('SIMPAN')),
          ),
        ]),
      ),
    ),
  );
  var changed = false;
  if (r == true && p.id != null) {
    final newPrice = parseNum(price.text);
    final newStock = parseQty(stock.text);
    if (canPrice && newPrice != p.sellPrice && newPrice > 0) {
      await Repo.setSellPrice(p.id!, newPrice);
      await Activity.log('harga', 'Ubah harga jual', '${p.name}: ${rp(p.sellPrice)} -> ${rp(newPrice)} (dari $from)');
      p.sellPrice = newPrice;
      changed = true;
    }
    if (canStock && newStock != p.stock) {
      final diff = await Repo.setStock(p.id!, newStock,
          user: app.userName, type: 'koreksi', note: note.text.trim().isEmpty ? 'Ubah dari $from' : note.text.trim());
      await Activity.log('stok', 'Ubah stok', '${p.name}: ${fq(p.stock)} -> ${fq(newStock)} (${diff >= 0 ? '+' : ''}${fq(diff)}) dari $from');
      p.stock = newStock;
      changed = true;
      await StockAlert.afterChange(app, [p]);
    }
    if (changed) Notify.success('Data ${p.name} diperbarui');
  }
  disposeLater(price);
  disposeLater(stock);
  disposeLater(note);
  return changed;
}

/// Form tambah / ubah barang
class ProductForm extends StatefulWidget {
  final Product? product;
  final String initialBarcode;
  final String initialName;
  final Product? parent; // buat varian baru dari barang induk ini
  const ProductForm({super.key, this.product, this.initialBarcode = '', this.initialName = '', this.parent});

  @override
  State<ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<ProductForm> {
  late final Product _p;
  final _barcode = TextEditingController();
  final _name = TextEditingController();
  final _unit = TextEditingController();
  final _buy = TextEditingController();
  final _sell = TextEditingController();
  final _stock = TextEditingController();
  final _min = TextEditingController();
  List<Category> _cats = [];
  int? _catId;
  bool _active = true;
  bool _saving = false;
  String _expiryIn = '';
  List<ExpiryRow> _batches = [];
  List<ProductUnit> _units = [];
  List<PriceTier> _tiers = [];
  List<Product> _variants = [];
  List<Supplier> _suppliers = [];
  int? _consign;
  final _variant = TextEditingController();
  bool _offBusy = false;
  String _offInfo = '';

  bool get _isNew => widget.product == null;
  bool get _isVariant => _p.parentId != null;
  String get _parentName {
    final pn = widget.parent?.name ?? '';
    if (pn.isNotEmpty) return pn;
    final n = _p.name;
    final i = n.lastIndexOf(' (');
    return i > 0 ? n.substring(0, i) : n;
  }

  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    _p = widget.product?.copy() ?? Product(name: '', minStock: app.d('default_min_stock', 5));
    _barcode.text = _isNew ? widget.initialBarcode : _p.barcode;
    _name.text = _isNew ? widget.initialName : _p.name;
    _unit.text = _p.unit;
    _buy.text = _p.buyPrice == 0 ? '' : nf(_p.buyPrice);
    _sell.text = _p.sellPrice == 0 ? '' : nf(_p.sellPrice);
    _stock.text = qtyText(_p.stock);
    _min.text = qtyText(_p.minStock);
    _catId = _p.categoryId;
    _active = _p.active;
    _consign = _p.consignId;
    final par = widget.parent;
    if (_isNew && par != null) {
      // varian baru: salin data dari barang induk
      _p.parentId = par.id;
      _name.text = par.name;
      _unit.text = par.unit;
      _buy.text = par.buyPrice == 0 ? '' : nf(par.buyPrice);
      _sell.text = par.sellPrice == 0 ? '' : nf(par.sellPrice);
      _catId = par.categoryId;
      _consign = par.consignId;
      _p.photo = par.photo;
    }
    _variant.text = _p.variant;
    _loadCats();
    _loadExtra();
    if (!_isNew && _p.id != null) _loadBatches();
    if (_isNew && widget.initialBarcode.isNotEmpty && widget.initialName.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _offLookup(auto: true));
    }
  }

  Future<void> _loadExtra() async {
    final sup = await Repo.suppliers();
    List<ProductUnit> u = [];
    List<PriceTier> t = [];
    List<Product> v = [];
    if (!_isNew && _p.id != null) {
      u = await Repo4.units(_p.id!);
      t = await Repo4.tiers(_p.id!);
      if (!_isVariant) v = await Repo4.variants(_p.id!);
    }
    if (!mounted) return;
    setState(() {
      _suppliers = sup;
      _units = u;
      _tiers = t;
      _variants = v;
    });
  }

  /// Cari nama & foto barang dari barcode di Open Food Facts
  Future<void> _offLookup({bool auto = false}) async {
    final code = _barcode.text.trim();
    // 1. Database bawaan KiranaMart (offline, tanpa harga)
    final local = await LocalBarcodeDb.lookup(code);
    if (!mounted) return;
    if (local != null) {
      setState(() {
        if (_name.text.trim().isEmpty || !auto) _name.text = local.toUpperCase();
        _offInfo = 'Nama ditemukan di database barang bawaan';
      });
      // foto tetap dicari di Open Food Facts bila diaktifkan
      if (_p.photo.isEmpty && OffLookup.validCode(code) && context.read<AppState>().get('off_lookup') != '0') {
        final r = await OffLookup.lookup(code);
        if (r != null && r.imageUrl.isNotEmpty) {
          final b = await OffLookup.downloadImage(r.imageUrl);
          if (b != null) {
            try {
              _p.photo = await PhotoService.saveBytes(b);
              if (mounted) setState(() => _offInfo = 'Nama dari database bawaan + foto dari ${r.source}');
            } catch (_) {}
          }
        }
      }
      return;
    }
    if (auto && context.read<AppState>().get('off_lookup') == '0') return;
    if (!OffLookup.validCode(code)) {
      if (!auto) Notify.warning('Isi barcode 8–14 digit (EAN/UPC) dulu');
      return;
    }
    setState(() {
      _offBusy = true;
      _offInfo = 'Mencari $code di Open Food Facts...';
    });
    final r = await OffLookup.lookup(code);
    if (!mounted) return;
    if (r == null) {
      setState(() {
        _offBusy = false;
        _offInfo = auto ? '' : 'Barcode $code belum ada di database bawaan & Open Food Facts. Isi nama manual.';
      });
      return;
    }
    var photoMsg = '';
    if (_p.photo.isEmpty && r.imageUrl.isNotEmpty) {
      final b = await OffLookup.downloadImage(r.imageUrl);
      if (b != null) {
        try {
          _p.photo = await PhotoService.saveBytes(b);
          photoMsg = ' + foto';
        } catch (_) {}
      }
    }
    if (!mounted) return;
    setState(() {
      _offBusy = false;
      if (_name.text.trim().isEmpty || !auto) _name.text = r.fullName.toUpperCase();
      _offInfo = 'Ditemukan di ${r.source}$photoMsg${r.category.isEmpty ? '' : ' • kategori: ${r.category}'}';
    });
  }

  Future<void> _editUnit([ProductUnit? u]) async {
    final name = TextEditingController(text: u?.name ?? '');
    final factor = TextEditingController(text: u == null ? '' : qtyText(u.factor));
    final price = TextEditingController(text: u == null || u.price == 0 ? '' : nf(u.price));
    final code = TextEditingController(text: u?.barcode ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(u == null ? 'Tambah satuan' : 'Ubah satuan'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: inputDeco('Nama satuan (mis. lusin, karton, kg)', icon: Icons.straighten_rounded)),
            const SizedBox(height: 8),
            TextField(
              controller: factor,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: qtyFormatters,
              decoration: inputDeco('Isi (dalam ${_unit.text.isEmpty ? 'pcs' : _unit.text})', icon: Icons.numbers_rounded),
            ),
            const SizedBox(height: 8),
            MoneyField(controller: price, label: 'Harga jual satuan ini (kosong = otomatis)', icon: Icons.sell_outlined),
            const SizedBox(height: 8),
            TextField(
              controller: code,
              decoration: inputDeco('Barcode kemasan (opsional)', icon: Icons.qr_code_rounded).copyWith(
                suffixIcon: IconButton(
                  onPressed: () async {
                    final c = await ScannerPage.scanOnce(ctx);
                    if (c != null) code.text = c;
                  },
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                ),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('OK')),
        ],
      ),
    );
    if (ok == true && name.text.trim().isNotEmpty && parseQty(factor.text) > 0) {
      final nu = ProductUnit(name: name.text.trim(), factor: parseQty(factor.text), price: parseNum(price.text), barcode: code.text.trim());
      setState(() {
        if (u == null) {
          _units.add(nu);
        } else {
          _units[_units.indexOf(u)] = nu;
        }
        _units.sort((a, b) => a.factor.compareTo(b.factor));
      });
    }
    disposeLater(name);
    disposeLater(factor);
    disposeLater(price);
    disposeLater(code);
  }

  Future<void> _editTier([PriceTier? t]) async {
    final minQ = TextEditingController(text: t == null ? '' : qtyText(t.minQty));
    final price = TextEditingController(text: t == null ? '' : nf(t.price));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Harga grosir / bertingkat'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: minQ,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: qtyFormatters,
            decoration: inputDeco('Beli minimal (${_unit.text.isEmpty ? 'pcs' : _unit.text})', icon: Icons.stacked_bar_chart_rounded),
          ),
          const SizedBox(height: 8),
          MoneyField(controller: price, label: 'Harga per ${_unit.text.isEmpty ? 'pcs' : _unit.text}', icon: Icons.sell_outlined),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('OK')),
        ],
      ),
    );
    if (ok == true && parseQty(minQ.text) > 0 && parseNum(price.text) > 0) {
      final nt = PriceTier(minQty: parseQty(minQ.text), price: parseNum(price.text));
      setState(() {
        if (t == null) {
          _tiers.add(nt);
        } else {
          _tiers[_tiers.indexOf(t)] = nt;
        }
        _tiers.sort((a, b) => a.minQty.compareTo(b.minQty));
      });
    }
    disposeLater(minQ);
    disposeLater(price);
  }

  Future<void> _showPriceHistory() async {
    if (_p.id == null) return;
    final h = await Repo4.priceHistory(_p.id!);
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.75),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
            Text('Riwayat harga beli • ${_p.name}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            if (h.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Belum ada pembelian untuk barang ini', textAlign: TextAlign.center)),
            for (var i = 0; i < h.length; i++)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('${rp(h[i].price)} / ${_p.unit}', style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text('${fmtDateShort(h[i].date)} • ${h[i].supplier.isEmpty ? 'tanpa supplier' : h[i].supplier} • ${fq(h[i].qty)} ${_p.unit} • ${h[i].no}'),
                trailing: i + 1 < h.length && h[i + 1].price != h[i].price
                    ? Icon(h[i].price > h[i + 1].price ? Icons.trending_up_rounded : Icons.trending_down_rounded,
                        color: h[i].price > h[i + 1].price ? Colors.red : Colors.green)
                    : null,
              ),
          ]),
        ),
      ),
    );
  }

  Future<void> _loadBatches() async {
    final b = await Repo.batchesOf(_p.id!);
    if (mounted) setState(() => _batches = b);
  }

  Future<void> _pickPhoto() async {
    try {
      final path = await PhotoService.pick(context);
      if (path == null) return;
      setState(() => _p.photo = path);
    } catch (e) {
      Notify.error('Gagal mengambil foto: $e');
    }
  }

  Future<void> _pickExpiry() async {
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_expiryIn) ?? DateTime.now().add(const Duration(days: 180)),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (d != null) setState(() => _expiryIn = dbDay(d));
  }

  Future<void> _loadCats() async {
    final c = await Repo.categories();
    if (mounted) setState(() => _cats = c);
  }

  @override
  void dispose() {
    for (final c in [_barcode, _name, _unit, _buy, _sell, _stock, _min, _variant]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _scan() async {
    final code = await ScannerPage.scanOnce(context);
    if (code != null) setState(() => _barcode.text = code);
  }

  Future<void> _autoCode() async {
    final c = await Repo.newBarcode();
    setState(() => _barcode.text = c);
  }

  Future<void> _addCat() async {
    final n = await inputDialog(context, title: 'Kategori baru', label: 'Nama kategori');
    if (n == null || n.trim().isEmpty) return;
    final id = await Repo.categoryId(n);
    await _loadCats();
    setState(() => _catId = id);
  }

  Future<void> _save() async {
    if (_saving) return;
    final app = context.read<AppState>();
    if (_name.text.trim().isEmpty) {
      Notify.warning('Nama barang wajib diisi');
      return;
    }
    final code = _barcode.text.trim();
    if (code.isNotEmpty && await Repo.barcodeUsed(code, _p.id)) {
      Notify.error('Barcode $code sudah dipakai barang lain');
      return;
    }
    if (_isVariant && _variant.text.trim().isEmpty) {
      Notify.warning('Isi nama varian (mis. Merah / L)');
      return;
    }
    for (final u in _units) {
      if (u.barcode.isNotEmpty && (u.barcode == code || await Repo4.unitBarcodeUsed(u.barcode, _p.id ?? -1))) {
        Notify.error('Barcode satuan ${u.name} (${u.barcode}) sudah dipakai');
        return;
      }
    }
    final sell = parseNum(_sell.text);
    final buy = parseNum(_buy.text);
    if (sell <= 0) {
      Notify.warning('Harga jual wajib diisi');
      return;
    }
    if (buy > sell) {
      final ok = await confirmDialog(context, title: 'Harga jual lebih kecil', message: 'Harga jual di bawah harga beli (rugi). Tetap simpan?');
      if (!ok) return;
    }
    setState(() => _saving = true);
    final old = widget.product;
    _p
      ..barcode = code
      ..name = _name.text.trim()
      ..categoryId = _catId
      ..unit = _unit.text.trim().isEmpty ? 'pcs' : _unit.text.trim()
      ..buyPrice = app.can('perm_buy_price') ? buy : _p.buyPrice
      ..sellPrice = sell
      ..minStock = parseQty(_min.text)
      ..active = _active
      ..consignId = _consign
      ..variant = _isVariant ? _variant.text.trim() : '';
    if (_isVariant) _p.name = '$_parentName (${_variant.text.trim()})';
    if (_isNew || app.can('perm_stock')) _p.stock = parseQty(_stock.text);
    _p.expiryIn = _expiryIn;
    await Repo.saveProduct(_p, user: app.userName);
    if (_p.id != null) {
      await Repo4.saveUnits(_p.id!, _units);
      await Repo4.saveTiers(_p.id!, _tiers);
    }
    if (_isNew) {
      await Activity.log('barang', 'Tambah barang', '${_p.name} • ${rp(_p.sellPrice)} • stok ${fq(_p.stock)}');
    } else if (old != null) {
      final ch = <String>[];
      if (old.name != _p.name) ch.add('nama "${old.name}" -> "${_p.name}"');
      if (old.barcode != _p.barcode) ch.add('barcode ${old.barcode} -> ${_p.barcode}');
      if (old.sellPrice != _p.sellPrice) ch.add('harga jual ${rp(old.sellPrice)} -> ${rp(_p.sellPrice)}');
      if (old.buyPrice != _p.buyPrice) ch.add('harga beli ${rp(old.buyPrice)} -> ${rp(_p.buyPrice)}');
      if (old.stock != _p.stock) ch.add('stok ${fq(old.stock)} -> ${fq(_p.stock)}');
      if (old.minStock != _p.minStock) ch.add('stok min ${fq(old.minStock)} -> ${fq(_p.minStock)}');
      if (old.active != _p.active) ch.add(_p.active ? 'diaktifkan' : 'dinonaktifkan');
      await Activity.log('barang', 'Ubah barang', '${_p.name}: ${ch.isEmpty ? 'tanpa perubahan' : ch.join(', ')}');
    }
    final full = await Repo.productById(_p.id!);
    if (full != null) await StockAlert.afterChange(app, [full]);
    if (!mounted) return;
    Notify.success('Barang disimpan');
    Navigator.pop(context, full ?? _p);
  }

  Future<void> _delete() async {
    final app = context.read<AppState>();
    final used = await Repo.productUsed(_p.id!);
    if (!mounted) return;
    if (used) {
      final ok = await confirmDialog(context,
          title: 'Nonaktifkan barang?',
          message: 'Barang ini sudah ada di transaksi sehingga tidak bisa dihapus. Nonaktifkan agar tidak muncul di penjualan?',
          okText: 'Nonaktifkan',
          danger: true);
      if (!ok) return;
      await Repo.setActive(_p.id!, false);
      await Activity.log('barang', 'Nonaktifkan barang', _p.name);
    } else {
      final ok = await confirmDialog(context, title: 'Hapus barang?', message: 'Hapus "${_p.name}" secara permanen?', okText: 'Hapus', danger: true);
      if (!ok) return;
      await Repo.deleteProduct(_p.id!);
      await Activity.log('barang', 'Hapus barang', '${_p.name} (${_p.barcode})');
    }
    await app.refreshLowStock();
    if (!mounted) return;
    Notify.success('Selesai');
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final showBuy = app.can('perm_buy_price');
    final buy = parseNum(_buy.text), sell = parseNum(_sell.text);
    final margin = sell - buy;
    final stockEditable = _isNew || app.can('perm_stock');
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? 'Tambah Barang' : 'Ubah Barang'),
        actions: [
          if (!_isNew && app.isOwner) IconButton(tooltip: 'Hapus', onPressed: _delete, icon: const Icon(Icons.delete_outline_rounded)),
        ],
      ),
      body: MaxWidth(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Center(
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: _pickPhoto,
                child: Stack(clipBehavior: Clip.none, children: [
                  ProductAvatar(_name.text.isEmpty ? '?' : _name.text, size: 96, photo: _p.photo),
                  Positioned(
                    right: -6,
                    bottom: -6,
                    child: CircleAvatar(radius: 16, child: Icon(_p.photo.isEmpty ? Icons.add_a_photo_rounded : Icons.edit_rounded, size: 16)),
                  ),
                ]),
              ),
            ),
            if (_p.photo.isNotEmpty)
              Center(child: TextButton(onPressed: () => setState(() => _p.photo = ''), child: const Text('Hapus foto'))),
            const SizedBox(height: 12),
            TextField(
              controller: _barcode,
              decoration: inputDeco('Barcode', icon: Icons.qr_code_rounded).copyWith(
                suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(tooltip: 'Scan', onPressed: _scan, icon: const Icon(Icons.qr_code_scanner_rounded)),
                  IconButton(
                    tooltip: 'Cari nama di Open Food Facts',
                    onPressed: _offBusy ? null : () => _offLookup(),
                    icon: _offBusy
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.travel_explore_rounded),
                  ),
                  IconButton(tooltip: 'Buat otomatis', onPressed: _autoCode, icon: const Icon(Icons.auto_awesome_rounded)),
                ]),
                helperText: _offInfo.isNotEmpty ? _offInfo : 'Tekan 🌐 untuk cari nama (database bawaan / Open Food Facts), ✨ untuk barcode otomatis',
                helperMaxLines: 2,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              enabled: !_isVariant,
              textCapitalization: TextCapitalization.words,
              decoration: inputDeco(_isVariant ? 'Barang induk' : 'Nama barang *', icon: Icons.label_outline_rounded),
            ),
            if (_isVariant) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _variant,
                textCapitalization: TextCapitalization.words,
                decoration: inputDeco('Varian * (mis. Merah / L, 500 ml)', icon: Icons.style_rounded),
              ),
            ],
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: DropdownButtonFormField<int?>(
                  value: _cats.any((c) => c.id == _catId) ? _catId : null,
                  isExpanded: true,
                  decoration: inputDeco('Kategori', icon: Icons.category_outlined),
                  items: [
                    const DropdownMenuItem<int?>(value: null, child: Text('- Tanpa kategori -')),
                    for (final c in _cats) DropdownMenuItem<int?>(value: c.id, child: Text(c.name)),
                  ],
                  onChanged: (v) => setState(() => _catId = v),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(tooltip: 'Kategori baru', onPressed: _addCat, icon: const Icon(Icons.add_rounded)),
            ]),
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [
              SizedBox(
                width: 140,
                child: TextField(controller: _unit, decoration: inputDeco('Satuan', icon: Icons.straighten_rounded)),
              ),
              for (final u in ['pcs', 'bks', 'btl', 'kg', 'dus', 'renteng', 'liter', 'sak'])
                ActionChip(label: Text(u), onPressed: () => setState(() => _unit.text = u)),
            ]),
            const SectionTitle('HARGA'),
            if (showBuy) ...[
              MoneyField(controller: _buy, label: 'Harga beli / modal', icon: Icons.shopping_bag_outlined, onChanged: (_) => setState(() {})),
              const SizedBox(height: 12),
            ],
            MoneyField(controller: _sell, label: 'Harga jual *', icon: Icons.sell_outlined, onChanged: (_) => setState(() {})),
            if (showBuy && buy > 0 && sell > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8, left: 4),
                child: Text(
                  'Untung ${rp(margin)} per ${_unit.text.isEmpty ? 'pcs' : _unit.text} (${(margin * 100 / buy).toStringAsFixed(1)}%)',
                  style: TextStyle(color: margin >= 0 ? Colors.green.shade700 : Colors.red, fontWeight: FontWeight.w600),
                ),
              ),
            const SectionTitle('STOK'),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _stock,
                  enabled: stockEditable,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  inputFormatters: qtyFormatters,
                  decoration: inputDeco(_isNew ? 'Stok awal' : 'Stok', icon: Icons.inventory_outlined),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _min,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: qtyFormatters,
                  decoration: inputDeco('Stok minimum', icon: Icons.notifications_active_outlined),
                ),
              ),
            ]),
            const Padding(
              padding: EdgeInsets.only(top: 6, left: 4),
              child: Text('Notifikasi muncul bila stok sama atau di bawah stok minimum. Isi 0 untuk mematikan.', style: TextStyle(fontSize: 12)),
            ),
            if (stockEditable)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Icons.event_busy_rounded),
                title: Text(_isNew ? 'Kadaluwarsa stok awal (opsional)' : 'Kadaluwarsa untuk tambahan stok (opsional)'),
                subtitle: Text(_expiryIn.isEmpty ? 'Tidak ada' : fmtDate(parseDb(_expiryIn))),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (_expiryIn.isNotEmpty) IconButton(onPressed: () => setState(() => _expiryIn = ''), icon: const Icon(Icons.clear_rounded)),
                  const Icon(Icons.edit_calendar_rounded),
                ]),
                onTap: _pickExpiry,
              ),
            if (_batches.isNotEmpty) ...[
              const SectionTitle('BATCH STOK (FIFO)'),
              for (final b in _batches)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(Icons.layers_rounded, color: b.isExpired ? Colors.red : (b.expiry.isNotEmpty && (b.daysLeft ?? 9999) <= app.i('expiry_days', 30) ? Colors.orange : null)),
                  title: Text('Sisa ${fq(b.qty)} ${_p.unit} • masuk ${fmtDateShort(b.inDate)}'),
                  subtitle: Text(b.expiry.isEmpty
                      ? 'Tanpa tanggal kadaluwarsa'
                      : b.isExpired
                          ? 'KADALUWARSA ${fmtDate(parseDb(b.expiry))}'
                          : 'Kadaluwarsa ${fmtDate(parseDb(b.expiry))} (${b.daysLeft} hari lagi)'),
                ),
            ],
            const SectionTitle('SATUAN LAIN (MULTI-SATUAN)'),
            for (final u in _units)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.inventory_2_outlined),
                title: Text('1 ${u.name} = ${fq(u.factor)} ${_unit.text.isEmpty ? 'pcs' : _unit.text}'),
                subtitle: Text('${u.price > 0 ? rp(u.price) : 'harga otomatis'}${u.barcode.isEmpty ? '' : ' • ${u.barcode}'}'),
                onTap: () => _editUnit(u),
                trailing: IconButton(onPressed: () => setState(() => _units.remove(u)), icon: const Icon(Icons.close_rounded)),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(onPressed: () => _editUnit(), icon: const Icon(Icons.add_rounded), label: const Text('Tambah satuan (lusin, karton, kg...)')),
            ),
            const SectionTitle('HARGA GROSIR / BERTINGKAT'),
            for (final t in _tiers)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.stacked_bar_chart_rounded),
                title: Text('Beli ≥ ${fq(t.minQty)} ${_unit.text.isEmpty ? 'pcs' : _unit.text}  →  ${rp(t.price)} / ${_unit.text.isEmpty ? 'pcs' : _unit.text}'),
                onTap: () => _editTier(t),
                trailing: IconButton(onPressed: () => setState(() => _tiers.remove(t)), icon: const Icon(Icons.close_rounded)),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(onPressed: () => _editTier(), icon: const Icon(Icons.add_rounded), label: const Text('Tambah harga bertingkat')),
            ),
            if (!_isNew && !_isVariant) ...[
              const SectionTitle('VARIAN (UKURAN, WARNA, DLL)'),
              for (final v in _variants)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: ProductAvatar(v.name, size: 34, photo: v.photo),
                  title: Text(v.variant.isEmpty ? v.name : v.variant),
                  subtitle: Text('${rp(v.sellPrice)} • stok ${fq(v.stock)}${v.barcode.isEmpty ? '' : ' • ${v.barcode}'}'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => ProductForm(product: v)));
                    _loadExtra();
                  },
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => ProductForm(parent: _p)));
                    _loadExtra();
                  },
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Tambah varian'),
                ),
              ),
            ],
            const SectionTitle('KONSINYASI (TITIP JUAL)'),
            DropdownButtonFormField<int?>(
              value: _suppliers.any((x) => x.id == _consign) ? _consign : null,
              isExpanded: true,
              decoration: inputDeco('Pemilik barang', icon: Icons.handshake_outlined),
              items: [
                const DropdownMenuItem<int?>(value: null, child: Text('Barang milik toko sendiri')),
                for (final x in _suppliers) DropdownMenuItem<int?>(value: x.id, child: Text('Titipan ${x.name}')),
              ],
              onChanged: (v) => setState(() => _consign = v),
            ),
            if (_consign != null)
              const Padding(
                padding: EdgeInsets.only(top: 4, left: 4),
                child: Text('Harga beli = harga setor ke penitip. Terima titipan & setoran di menu Konsinyasi.', style: TextStyle(fontSize: 12)),
              ),
            if (!_isNew)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(onPressed: _showPriceHistory, icon: const Icon(Icons.history_rounded), label: const Text('Riwayat harga beli')),
              ),
            if (!_isNew) ...[
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Barang aktif'),
                subtitle: const Text('Barang nonaktif tidak muncul di penjualan'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
            ],
            const SizedBox(height: 20),
            SizedBox(
              height: 52,
              child: FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: const Icon(Icons.save_rounded),
                label: const Text('SIMPAN BARANG', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
