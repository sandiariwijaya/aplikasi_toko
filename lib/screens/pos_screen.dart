import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../db/database.dart';
import '../models.dart';
import '../services/export.dart';
import '../services/hid_scanner.dart';
import '../services/printer.dart';
import '../services/stock_alert.dart';
import '../utils/format.dart';
import '../utils/notify.dart';
import '../widgets/common.dart';
import '../widgets/scanner.dart';
import 'customers_screen.dart';
import 'product_form.dart';
import 'purchase_screen.dart';

/// Keranjang yang disimpan sementara (pelanggan belum selesai belanja)
class HeldCart {
  final String name;
  final DateTime at;
  final List<CartLine> lines;
  final int discount;
  HeldCart(this.name, this.at, this.lines, this.discount);
  int get total => lines.fold<int>(0, (a, l) => a + l.subtotal) - discount;
}

class PosScreen extends StatefulWidget {
  const PosScreen({super.key});

  static final List<HeldCart> held = [];

  /// Potongan dari retur "tukar barang" (dipakai di transaksi berikutnya)
  static int returCredit = 0;
  static String returCreditNo = '';

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  final List<CartLine> _cart = [];
  int _discount = 0;
  Customer? _customer;
  Map<int, int> _cprices = {};
  Object? _scanToken;
  List<Product> _all = [];
  List<Category> _cats = [];
  int? _cat;
  String _q = '';
  bool _loading = true;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  int _ver = -1;
  // ---- mode scan ala minimarket
  final _scan = TextEditingController();
  final _scanFocus = FocusNode();
  bool _scanKeyboard = false; // keyboard layar untuk ketik manual
  double _nextQty = 1; // pengali jumlah untuk scan berikutnya (tombol Qty / 3*kode)
  bool _priceCheck = false; // mode cek harga (tidak masuk keranjang)
  CartLine? _last; // barang terakhir yang discan
  String _scanMsg = '';
  bool _scanErr = false;
  String _lookup = ''; // pencarian nama di mode scan
  Map<int, List<Product>> _children = {}; // varian per barang induk
  List<Promo> _promos = [];

  @override
  void initState() {
    super.initState();
    _load();
    _scanToken = HidScanner.push((code) => _byCode(code), isActive: () => mounted && (ModalRoute.of(context)?.isCurrent ?? false));
  }

  @override
  void dispose() {
    if (_scanToken != null) HidScanner.pop(_scanToken!);
    _search.dispose();
    _searchFocus.dispose();
    _scan.dispose();
    _scanFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final p = await Repo.products();
    final c = await Repo.categories();
    await Repo4.loadExtras(p);
    final pr = await Repo4.promos(onlyActive: true);
    if (!mounted) return;
    final ch = <int, List<Product>>{};
    for (final x in p) {
      if (x.parentId != null) ch.putIfAbsent(x.parentId!, () => []).add(x);
    }
    setState(() {
      _children = ch;
      _promos = pr;
      _all = p;
      _cats = c.where((e) => e.count > 0).toList();
      _loading = false;
    });
  }

  List<Product> get _filtered {
    final t = _q.trim().toLowerCase();
    final words = t.isEmpty ? <String>[] : t.split(RegExp(r'\s+'));
    return _all.where((p) {
      if (_cat != null && p.categoryId != _cat) return false;
      if (words.isEmpty) return p.parentId == null;
      final n = p.name.toLowerCase();
      return words.every((w) => n.contains(w) || p.barcode.contains(w));
    }).toList();
  }

  int get _subtotal => _cart.fold<int>(0, (a, l) => a + l.subtotal);
  int get _credit => PosScreen.returCredit;
  /// Diskon otomatis pelanggan (persen), dibulatkan sesuai pengaturan
  int get _custDisc {
    final c = _customer;
    if (c == null || c.discountPct <= 0) return 0;
    return context.read<AppState>().roundDiscount(_subtotal * c.discountPct / 100);
  }

  /// Dasar pengenaan pajak (setelah semua diskon)
  int get _taxBase {
    final t = _subtotal - _discount - _custDisc - _credit;
    return t < 0 ? 0 : t;
  }

  /// Pajak otomatis (Pengaturan > Profil Toko > Pajak)
  int get _tax {
    final app = context.read<AppState>();
    if (!app.b('tax_on')) return 0;
    final pct = double.tryParse(app.get('tax_pct').replaceAll(',', '.')) ?? 0;
    if (pct <= 0) return 0;
    return (_taxBase * pct / 100).round();
  }

  int get _total => _taxBase + _tax;

  // ---------------------------------------------------------------- HARGA & PROMO
  /// Harga per satuan untuk baris (harga bertingkat / satuan / harga khusus)
  void _reprice(CartLine l) {
    if (l.specialPrice || l.manualPrice) return;
    final p = l.product;
    if (l.isBaseUnit) {
      l.price = p.priceForQty(l.qty);
    } else {
      ProductUnit? u;
      for (final x in p.units) {
        if (x.name == l.unitName) u = x;
      }
      l.price = (u != null && u.price > 0) ? u.price : (p.priceForQty(l.baseQty) * l.factor).round();
    }
  }

  void _addPromo(CartLine l, int amount, String label) {
    if (amount <= 0) return;
    l.promoDisc += amount;
    l.promoLabel = l.promoLabel.isEmpty ? label : '${l.promoLabel}, $label';
  }

  /// Hitung ulang promo otomatis (Tebus Murah, Beli X Gratis Y)
  void _applyPromos() {
    for (final l in _cart) {
      l.promoDisc = 0;
      l.promoLabel = '';
    }
    if (_promos.isEmpty || _cart.isEmpty) return;
    final now = DateTime.now();
    double unitPrice(CartLine l) => l.factor <= 0 ? l.price.toDouble() : l.price / l.factor; // per satuan dasar
    // bagikan potongan ke baris-baris (maks qty dasar `qty`) dengan harga per satuan * fraksi
    void give(List<CartLine> lines, double qty, double Function(CartLine) perUnit, String label) {
      var left = qty;
      for (final l in lines) {
        if (left <= 0) break;
        final take = l.baseQty < left ? l.baseQty : left;
        _addPromo(l, (perUnit(l) * take).round(), label);
        left -= take;
      }
    }

    for (final pr in _promos) {
      if (!pr.runningOn(now)) continue;
      final a = _cart.where((l) => l.product.id == pr.productId).toList();
      final qa = a.fold<double>(0, (s, l) => s + l.baseQty);
      switch (pr.type) {
        case 'tebus': {
          final others = _cart.where((l) => l.product.id != pr.productId).fold<int>(0, (s, l) => s + l.subtotal);
          if (a.isEmpty || others < pr.minTotal) break;
          give(a, pr.getQty <= 0 ? qa : pr.getQty, (l) {
            final d = unitPrice(l) - pr.value;
            return d < 0 ? 0.0 : d;
          }, pr.name);
        }
        case 'bxgy_same': {
          final g = pr.buyQty + pr.getQty;
          if (a.isEmpty || g <= 0) break;
          final free = (qa / g).floor() * pr.getQty;
          if (free > 0) give(a, free, unitPrice, pr.name);
        }
        case 'bxgy_other': {
          if (a.isEmpty || pr.buyQty <= 0) break;
          final b = _cart.where((l) => l.product.id == pr.getProductId).toList();
          final qb = b.fold<double>(0, (s, l) => s + l.baseQty);
          var free = (qa / pr.buyQty).floor() * pr.getQty;
          if (free > qb) free = qb;
          if (free > 0) give(b, free, unitPrice, pr.name);
        }
        case 'bxgy_cat': {
          final c = _cart.where((l) => l.product.categoryId != null && l.product.categoryId == pr.categoryId).toList();
          final qc = c.fold<double>(0, (s, l) => s + l.baseQty);
          final g = pr.buyQty + pr.getQty;
          if (c.isEmpty || g <= 0) break;
          final free = (qc / g).floor() * pr.getQty;
          if (free <= 0) break;
          c.sort((x, y) => unitPrice(x).compareTo(unitPrice(y))); // termurah gratis
          give(c, free.toDouble(), unitPrice, pr.name);
        }
        case 'bxgy_pct': {
          final g = pr.buyQty + pr.getQty;
          if (a.isEmpty || g <= 0) break;
          final n = (qa / g).floor() * pr.getQty;
          if (n > 0) give(a, n.toDouble(), (l) => unitPrice(l) * pr.value / 100, pr.name);
        }
      }
    }
  }

  Future<void> _chooseVariant(Product parent, double qty) async {
    final list = _children[parent.id] ?? [];
    final v = await showModalBottomSheet<Product>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: ListView(shrinkWrap: true, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Pilih varian ${parent.name}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
            for (final c in list)
              ListTile(
                enabled: c.active,
                leading: ProductAvatar(c.name, size: 36, photo: c.photo),
                title: Text(c.variant.isEmpty ? c.name : c.variant),
                subtitle: Text('Stok ${fq(c.stock)} ${c.unit}${c.barcode.isEmpty ? '' : ' • ${c.barcode}'}'),
                trailing: Text(rp(_priceFor(c)), style: const TextStyle(fontWeight: FontWeight.w800)),
                onTap: () => Navigator.pop(ctx, c),
              ),
          ]),
        ),
      ),
    );
    if (v != null && mounted) _add(v, qty: qty);
  }

  int _priceFor(Product p) {
    final sp = p.id == null ? null : _cprices[p.id!];
    return (sp != null && sp > 0) ? sp : p.sellPrice;
  }

  int _unitPriceFor(Product p, ProductUnit u) {
    final sp = p.id == null ? null : _cprices[p.id!];
    if (sp != null && sp > 0) return (sp * u.factor).round();
    return u.price > 0 ? u.price : (p.priceForQty(u.factor) * u.factor).round();
  }

  Future<void> _chooseCustomer() async {
    final c = await pickCustomer(context);
    if (c == null || !mounted) return;
    if (c.id == null || c.id! < 0) {
      setState(() {
        _customer = null;
        _cprices = {};
        for (final l in _cart) {
          if (l.specialPrice) {
            l.price = l.product.sellPrice;
            l.specialPrice = false;
          }
        }
      });
      return;
    }
    final m = await Repo.customerPriceMap(c.id!);
    if (!mounted) return;
    setState(() {
      _customer = c;
      _cprices = m;
      for (final l in _cart) {
        final sp = l.product.id == null ? null : m[l.product.id!];
        if (sp != null && sp > 0) {
          l.price = sp;
          l.specialPrice = true;
        } else if (l.specialPrice) {
          l.price = l.product.sellPrice;
          l.specialPrice = false;
        }
      }
    });
    if (m.isNotEmpty || c.discountPct > 0) {
      Notify.info('${c.name}: ${m.isNotEmpty ? '${m.length} harga khusus' : ''}${m.isNotEmpty && c.discountPct > 0 ? ' & ' : ''}${c.discountPct > 0 ? 'diskon ${fq(c.discountPct)}%' : ''}');
    }
  }
  double get _items => _cart.fold<double>(0, (a, l) => a + l.qty);

  double _inCart(Product p) => _cart.where((l) => l.product.id == p.id).fold<double>(0, (a, l) => a + l.baseQty);

  bool _add(Product p, {double qty = 1, ProductUnit? unit}) {
    final app = context.read<AppState>();
    if (unit == null && (_children[p.id]?.isNotEmpty ?? false)) {
      _chooseVariant(p, qty);
      return false;
    }
    final f = unit?.factor ?? 1;
    final want = _inCart(p) + qty * f;
    if (want > p.stock) {
      if (!app.b('allow_minus_stock')) {
        Notify.error(p.stock <= 0 ? '${p.name} stoknya habis' : 'Stok ${p.name} tinggal ${fq(p.stock)}');
        return false;
      }
      Notify.warning(p.stock <= 0 ? '${p.name}: stok di sistem habis' : '${p.name}: stok di sistem tinggal ${fq(p.stock)}');
    }
    if (p.sellPrice <= 0) Notify.warning('${p.name} belum ada harga jual');
    final uname = unit?.name ?? '';
    setState(() {
      final idx = _cart.indexWhere((l) => l.product.id == p.id && l.unitName == uname);
      if (idx >= 0) {
        _cart[idx].qty += qty;
        final l = _cart.removeAt(idx);
        _reprice(l);
        _cart.insert(0, l);
      } else if (unit != null) {
        final special = p.id != null && (_cprices[p.id!] ?? 0) > 0;
        _cart.insert(0, CartLine(p, qty: qty, price: _unitPriceFor(p, unit), unitName: unit.name, factor: unit.factor, specialPrice: special));
      } else {
        final price = _priceFor(p);
        final l = CartLine(p, qty: qty, price: price, specialPrice: price != p.sellPrice);
        _reprice(l);
        _cart.insert(0, l);
      }
    });
    if (app.b('ui_sound')) {
      HapticFeedback.lightImpact();
      SystemSound.play(SystemSoundType.click);
    }
    return true;
  }

  /// Cari via barcode (scanner kamera / scanner USB-Bluetooth yang mengetik + Enter)
  /// Cari barang dari barcode, termasuk variasi EAN/UPC (nol di depan)
  Future<Product?> _findCode(String code) async {
    final variants = <String>{code};
    if (code.startsWith('0') && code.length > 1) variants.add(code.substring(1));
    if (code.length == 12 && RegExp(r'^\d+$').hasMatch(code)) variants.add('0$code');
    for (final v in variants) {
      for (final x in _all) {
        if (x.barcode.isNotEmpty && x.barcode == v && x.active) return x;
      }
    }
    for (final v in variants) {
      final p = await Repo.productByBarcode(v);
      if (p != null) return p;
    }
    return null;
  }

  Future<String?> _byCode(String raw, {double qty = 1}) async {
    final code = raw.trim();
    if (code.isEmpty) return null;
    Product? p = await _findCode(code);
    if (p == null) {
      final pu = await Repo4.unitByBarcode(code);
      if (pu != null && mounted) {
        Product prod = pu.$1;
        for (final x in _all) {
          if (x.id == prod.id) prod = x;
        }
        final ok = _add(prod, qty: qty, unit: pu.$2);
        if (ok) {
          _last = _cart.first;
          _scanMsg = '';
          _scanErr = false;
        }
        return ok ? '${prod.name} • ${pu.$2.name}' : null;
      }
      Notify.error('Barcode $code tidak terdaftar');
      if (!mounted) return 'Tidak terdaftar: $code';
      final app = context.read<AppState>();
      if (app.can('perm_products')) {
        final add = await confirmDialog(context, title: 'Barang belum terdaftar', message: 'Barcode $code belum ada. Tambah sebagai barang baru?', okText: 'Tambah');
        if (add && mounted) {
          final r = await Navigator.push(context, MaterialPageRoute(builder: (_) => ProductForm(initialBarcode: code)));
          if (r is Product) {
            await _load();
            _add(r);
            return '${r.name} ditambahkan';
          }
        }
      }
      return 'Tidak terdaftar: $code';
    }
    if (!p.active) {
      Notify.warning('${p.name} nonaktif');
      return '${p.name} nonaktif';
    }
    final ok = _add(p, qty: qty);
    if (ok) {
      _last = _cart.firstWhere((l) => l.product.id == p!.id, orElse: () => _cart.first);
      _scanMsg = '';
      _scanErr = false;
    }
    return ok ? '${p.name} • ${rp(_priceFor(p))} (x${fq(_inCart(p))})' : null;
  }

  // ---------------------------------------------------------------- MODE SCAN
  void _focusScan() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scanMode && (ModalRoute.of(context)?.isCurrent ?? false)) _scanFocus.requestFocus();
    });
  }

  bool get _scanMode => context.read<AppState>().get('pos_scan_mode') == '1';

  void _beepError() {
    HapticFeedback.heavyImpact();
    SystemSound.play(SystemSoundType.alert);
  }

  /// Enter di kolom scan. Format: "kode", "3*kode", "0,5*kode", "3*" (pengali untuk scan berikutnya), atau nama barang.
  Future<void> _onScanSubmit(String v) async {
    var t = v.trim();
    _scan.clear();
    if (t.isEmpty) {
      _focusScan();
      return;
    }
    var qty = _nextQty;
    final m = RegExp(r'^(\d+(?:[.,]\d+)?)\s*[*xX]\s*(.*)$').firstMatch(t);
    if (m != null) {
      qty = double.tryParse(m.group(1)!.replaceAll(',', '.')) ?? 1;
      t = m.group(2)!.trim();
      if (t.isEmpty) {
        setState(() {
          _nextQty = qty <= 0 ? 1 : qty;
          _scanMsg = 'Jumlah berikutnya: x${fq(_nextQty)}';
          _scanErr = false;
        });
        _focusScan();
        return;
      }
    }
    if (qty <= 0) qty = 1;
    final p = await _findCode(t);
    if (!mounted) return;
    if (p == null) {
      // bukan barcode terdaftar -> cari nama
      final words = t.toLowerCase().split(RegExp(r'\s+'));
      final found = _all.where((x) => x.active && words.every((w) => x.name.toLowerCase().contains(w))).toList();
      if (found.length == 1 && !RegExp(r'^\d+$').hasMatch(t)) {
        await _scanAdd(found.first, qty);
      } else if (found.isNotEmpty && !RegExp(r'^\d{6,}$').hasMatch(t)) {
        setState(() {
          _lookup = t;
          _scanMsg = '${found.length} barang cocok dengan "$t" — pilih di bawah';
          _scanErr = false;
        });
      } else {
        _beepError();
        setState(() {
          _scanMsg = 'Barcode $t tidak terdaftar';
          _scanErr = true;
        });
        final app = context.read<AppState>();
        if (app.can('perm_products') && RegExp(r'^[0-9A-Za-z\-]{4,}$').hasMatch(t)) {
          final add = await confirmDialog(context, title: 'Barang belum terdaftar', message: 'Barcode $t belum ada. Tambah sebagai barang baru?', okText: 'Tambah');
          if (add && mounted) {
            final r = await Navigator.push(context, MaterialPageRoute(builder: (_) => ProductForm(initialBarcode: t)));
            if (r is Product) {
              await _load();
              await _scanAdd(r, qty);
            }
          }
        }
      }
      _focusScan();
      return;
    }
    await _scanAdd(p, qty);
    _focusScan();
  }

  Future<void> _scanAdd(Product p, double qty) async {
    if (!p.active) {
      _beepError();
      setState(() {
        _scanMsg = '${p.name} nonaktif';
        _scanErr = true;
      });
      return;
    }
    if (_priceCheck) {
      setState(() {
        _last = CartLine(p, qty: 1, price: _priceFor(p));
        _scanMsg = 'CEK HARGA — tidak masuk keranjang • stok ${fq(p.stock)} ${p.unit}';
        _scanErr = false;
      });
      SystemSound.play(SystemSoundType.click);
      return;
    }
    final ok = _add(p, qty: qty);
    setState(() {
      _lookup = '';
      _nextQty = 1;
      if (ok) {
        _last = _cart.firstWhere((l) => l.product.id == p.id, orElse: () => _cart.first);
        _scanMsg = '';
        _scanErr = false;
      } else {
        _scanMsg = 'Tidak bisa menambah ${p.name}';
        _scanErr = true;
      }
    });
    if (!ok) _beepError();
  }

  Future<void> _askQty() async {
    final q = await qtyDialog(context, title: 'Jumlah untuk scan berikutnya', initial: _nextQty, unit: '');
    if (q != null && q > 0) setState(() => _nextQty = q);
    _focusScan();
  }

  void _voidLast() {
    if (_cart.isEmpty) return;
    final l = _cart.first;
    setState(() {
      if (l.qty > 1) {
        l.qty -= 1;
      } else {
        _cart.removeAt(0);
      }
      _last = _cart.isEmpty ? null : _cart.first;
      _scanMsg = 'Dibatalkan 1 ${l.product.unit} ${l.product.name}';
      _scanErr = false;
    });
    _focusScan();
  }

  Widget _scanArea(AppState app, bool tablet) {
    final cs = Theme.of(context).colorScheme;
    final last = _last;
    final lookList = _lookup.isEmpty
        ? <Product>[]
        : _all.where((x) => x.active && _lookup.toLowerCase().split(RegExp(r'\s+')).every((w) => x.name.toLowerCase().contains(w))).take(30).toList();
    return Column(children: [
      // kolom scan
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
        child: TextField(
          controller: _scan,
          focusNode: _scanFocus,
          autofocus: true,
          keyboardType: _scanKeyboard ? TextInputType.text : TextInputType.none,
          textInputAction: TextInputAction.done,
          onEditingComplete: () {}, // jangan lepas fokus setelah Enter
          onSubmitted: _onScanSubmit,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: 1),
          decoration: InputDecoration(
            hintText: _priceCheck ? 'CEK HARGA: scan barang...' : 'Scan barcode / ketik lalu Enter',
            helperText: '3*kode = 3 barang • 3* = jumlah scan berikutnya • nama barang untuk cari',
            helperStyle: const TextStyle(fontSize: 10.5),
            prefixIcon: Icon(_priceCheck ? Icons.price_check_rounded : Icons.document_scanner_rounded, color: _priceCheck ? Colors.orange : cs.primary),
            filled: true,
            fillColor: _priceCheck ? Colors.orange.withOpacity(0.08) : cs.primaryContainer.withOpacity(0.35),
            suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                tooltip: _scanKeyboard ? 'Sembunyikan keyboard' : 'Ketik manual (keyboard)',
                onPressed: () {
                  setState(() => _scanKeyboard = !_scanKeyboard);
                  _scanFocus.unfocus();
                  _focusScan();
                },
                icon: Icon(_scanKeyboard ? Icons.keyboard_hide_rounded : Icons.keyboard_rounded),
              ),
              IconButton.filled(tooltip: 'Scan kamera', onPressed: _scanCamera, icon: const Icon(Icons.qr_code_scanner_rounded)),
              const SizedBox(width: 4),
            ]),
          ),
        ),
      ),
      // tombol cepat
      SizedBox(
        height: 40,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
          ActionChip(
            avatar: const Icon(Icons.exposure_plus_1_rounded, size: 18),
            label: Text(_nextQty == 1 ? 'Qty (F4)' : 'Qty x${fq(_nextQty)}'),
            onPressed: _askQty,
          ),
          const SizedBox(width: 6),
          FilterChip(
            avatar: const Icon(Icons.price_check_rounded, size: 18),
            label: const Text('Cek harga (F3)'),
            selected: _priceCheck,
            onSelected: (v) {
              setState(() => _priceCheck = v);
              _focusScan();
            },
          ),
          const SizedBox(width: 6),
          ActionChip(
            avatar: const Icon(Icons.undo_rounded, size: 18),
            label: const Text('Batal item (F8)'),
            onPressed: _cart.isEmpty ? null : _voidLast,
          ),
          const SizedBox(width: 6),
          ActionChip(
            avatar: const Icon(Icons.search_rounded, size: 18),
            label: const Text('Cari barang'),
            onPressed: () async {
              final p = await showModalBottomSheet<Product>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                useSafeArea: true,
                builder: (_) => const ProductPicker(),
              );
              if (p != null) await _scanAdd(p, _nextQty);
              _focusScan();
            },
          ),
        ]),
      ),
      // barang terakhir (layar pelanggan)
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: _scanErr ? Colors.red.withOpacity(0.12) : (last == null ? cs.surfaceContainerHigh : cs.primary),
          ),
          child: _scanErr || last == null
              ? Row(children: [
                  Icon(_scanErr ? Icons.error_rounded : Icons.document_scanner_rounded, color: _scanErr ? Colors.red : cs.onSurfaceVariant, size: 34),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(_scanMsg.isEmpty ? 'Siap scan. Arahkan scanner ke barcode barang.' : _scanMsg,
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: _scanErr ? Colors.red.shade800 : null)),
                  ),
                ])
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    ProductAvatar(last.product.name, size: 40, photo: last.product.photo),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(last.product.name,
                          maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onPrimary, fontSize: 17, fontWeight: FontWeight.w800)),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Expanded(
                      child: Text('${fq(last.qty)} ${last.product.unit} x ${rp(last.price)}${last.specialPrice ? ' (harga khusus)' : ''}',
                          style: TextStyle(color: cs.onPrimary.withOpacity(0.9), fontWeight: FontWeight.w600)),
                    ),
                    Text(rp(last.subtotal), style: TextStyle(color: cs.onPrimary, fontSize: 26, fontWeight: FontWeight.w900)),
                  ]),
                  if (_scanMsg.isNotEmpty) Text(_scanMsg, style: TextStyle(color: cs.onPrimary, fontSize: 12)),
                ]),
        ),
      ),
      if (!tablet && _lookup.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Row(children: [
            Text('${_cart.length} jenis • ${fq(_items)} item', style: TextStyle(color: cs.onSurfaceVariant)),
            const Spacer(),
            Text('TOTAL ${rp(_total)}', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: cs.primary)),
          ]),
        ),
      Expanded(
        child: _lookup.isNotEmpty
            ? ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 90), children: [
                Row(children: [
                  Expanded(child: Text('Hasil cari "$_lookup"', style: const TextStyle(fontWeight: FontWeight.w800))),
                  TextButton(
                      onPressed: () {
                        setState(() => _lookup = '');
                        _focusScan();
                      },
                      child: const Text('Tutup')),
                ]),
                for (final p in lookList)
                  ListTile(
                    dense: true,
                    leading: ProductAvatar(p.name, size: 34, photo: p.photo),
                    title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${p.barcode} • stok ${fq(p.stock)}'),
                    trailing: Text(rp(_priceFor(p)), style: const TextStyle(fontWeight: FontWeight.w800)),
                    onTap: () async {
                      await _scanAdd(p, _nextQty);
                      _focusScan();
                    },
                  ),
              ])
            : tablet
                ? _scanTips(cs)
                : (_cart.isEmpty
                    ? _scanTips(cs)
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 90),
                        itemCount: _cart.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final l = _cart[i];
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                            leading: CircleAvatar(radius: 14, child: Text('${_cart.length - i}', style: const TextStyle(fontSize: 11))),
                            title: Text(l.product.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text('${fq(l.qty)} x ${rp(l.price)}${l.discount > 0 ? ' • disk ${rp(l.discount)}' : ''}'),
                            trailing: Text(rp(l.subtotal), style: const TextStyle(fontWeight: FontWeight.w800)),
                            onTap: () async {
                              await _editLine(l);
                              _focusScan();
                            },
                          );
                        },
                      )),
      ),
    ]);
  }

  Widget _scanTips(ColorScheme cs) => ListView(padding: const EdgeInsets.all(16), children: [
        Icon(Icons.document_scanner_rounded, size: 64, color: cs.outlineVariant),
        const SizedBox(height: 8),
        Text('Mode Scan (seperti kasir minimarket)', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurfaceVariant)),
        const SizedBox(height: 8),
        Text(
          '• Scan barcode → barang langsung masuk keranjang (scan lagi = jumlah bertambah)\n'
          '• Ketik 3*kode atau tekan Qty untuk jumlah banyak, 0,5*kode untuk timbangan\n'
          '• Ketik nama barang lalu Enter untuk mencari barang tanpa barcode\n'
          '• Keyboard/tablet: F2 kolom scan • F3 cek harga • F4 qty • F8 batal item • F9 diskon • F12 bayar • Esc hapus',
          style: TextStyle(color: cs.onSurfaceVariant, height: 1.5, fontSize: 12.5),
        ),
      ]);

  Future<void> _onSubmitSearch(String v) async {
    final t = v.trim();
    if (t.isEmpty) return;
    Product? exact;
    for (final x in _all) {
      if (x.barcode.isNotEmpty && x.barcode == t) {
        exact = x;
        break;
      }
    }
    if (exact != null || RegExp(r'^\d{6,}$').hasMatch(t)) {
      await _byCode(t);
      _search.clear();
      setState(() => _q = '');
    } else {
      final f = _filtered;
      if (f.length == 1) {
        _add(f.first);
        _search.clear();
        setState(() => _q = '');
      }
    }
    _searchFocus.requestFocus();
  }

  Future<void> _scanCamera() async {
    await ScannerPage.scanMany(context, _byCode, title: 'Scan Barang');
  }

  Future<void> _quickEdit(Product p) async {
    final changed = await quickEditProduct(context, p);
    if (changed) {
      for (final l in _cart) {
        if (l.product.id == p.id && l.price != p.sellPrice) l.price = p.sellPrice;
      }
      setState(() {});
    }
  }

  // ---------------------------------------------------------------- baris keranjang
  Future<void> _editLine(CartLine l) async {
    final app = context.read<AppState>();
    final p = l.product;
    final qty = TextEditingController(text: qtyText(l.qty));
    final price = TextEditingController(text: nf(l.price));
    final disc = TextEditingController(text: l.discount == 0 ? '' : nf(l.discount));
    var savePrice = false;
    var discPct = false;
    var selUnit = l.unitName; // '' = satuan dasar
    final canPrice = app.can('perm_edit_price');
    final canDisc = app.can('perm_discount');
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(ctx).viewInsets.bottom + 20),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(p.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              Text('Stok: ${fq(p.stock)} ${p.unit}${p.barcode.isEmpty ? '' : ' • ${p.barcode}'}',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
              const SizedBox(height: 16),
              Row(children: [
                IconButton.filledTonal(
                  onPressed: () {
                    final v = parseQty(qty.text) - 1;
                    qty.text = qtyText(v < 1 ? 1 : v);
                  },
                  icon: const Icon(Icons.remove_rounded),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: qty,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: qtyFormatters,
                    decoration: inputDeco('Jumlah', suffix: selUnit.isEmpty ? p.unit : selUnit),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(onPressed: () => qty.text = qtyText(parseQty(qty.text) + 1), icon: const Icon(Icons.add_rounded)),
              ]),
              if (p.units.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  ChoiceChip(
                    label: Text(p.unit),
                    selected: selUnit.isEmpty,
                    onSelected: (_) => setS(() {
                      selUnit = '';
                      price.text = nf(_priceFor(p));
                    }),
                  ),
                  for (final u in p.units)
                    ChoiceChip(
                      label: Text('${u.name} (${fq(u.factor)})'),
                      selected: selUnit == u.name,
                      onSelected: (_) => setS(() {
                        selUnit = u.name;
                        price.text = nf(_unitPriceFor(p, u));
                      }),
                    ),
                ]),
              ],
              if (p.tiers.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Harga grosir: ${p.tiers.map((t) => '≥${fq(t.minQty)} ${p.unit} = ${rp(t.price)}').join(' • ')}',
                      style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.primary)),
                ),
              const SizedBox(height: 12),
              MoneyField(controller: price, label: 'Harga jual', icon: Icons.sell_outlined, enabled: canPrice),
              if (canPrice)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: savePrice,
                  onChanged: (v) => setS(() => savePrice = v ?? false),
                  title: const Text('Simpan sebagai harga jual baru barang ini'),
                ),
              if (canDisc) ...[
                const SizedBox(height: 4),
                Row(children: [
                  Expanded(
                    child: discPct
                        ? TextField(
                            controller: disc,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: inputDeco('Diskon barang ini (%)', icon: Icons.percent_rounded, suffix: '%'),
                          )
                        : MoneyField(controller: disc, label: 'Diskon untuk barang ini (total)', icon: Icons.discount_outlined),
                  ),
                  const SizedBox(width: 8),
                  SegmentedButton<bool>(
                    segments: const [ButtonSegment(value: false, label: Text('Rp')), ButtonSegment(value: true, label: Text('%'))],
                    selected: {discPct},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) => setS(() {
                      discPct = v.first;
                      disc.clear();
                    }),
                  ),
                ]),
              ],
              const SizedBox(height: 16),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
                    onPressed: () => Navigator.pop(ctx, 'delete'),
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: const Text('Hapus'),
                  ),
                ),
                const SizedBox(width: 8),
                if (app.can('perm_edit_stock') || app.can('perm_edit_price'))
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.pop(ctx, 'product'),
                      icon: const Icon(Icons.edit_note_rounded),
                      label: const Text('Ubah stok'),
                    ),
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(ctx, 'ok'),
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('OK'),
                  ),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
    if (r == 'delete') {
      setState(() => _cart.remove(l));
    } else if (r == 'product') {
      await _quickEdit(p);
    } else if (r == 'ok') {
      final q = parseQty(qty.text);
      if (q <= 0) {
        setState(() => _cart.remove(l));
      } else {
        // ganti satuan
        if (selUnit != l.unitName) {
          ProductUnit? u;
          for (final x in p.units) {
            if (x.name == selUnit) u = x;
          }
          l.unitName = u?.name ?? '';
          l.factor = u?.factor ?? 1;
          l.manualPrice = false;
          l.price = u == null ? _priceFor(p) : _unitPriceFor(p, u);
          _reprice(l);
        }
        final otherQty = _inCart(p) - l.baseQty;
        if (q * l.factor + otherQty > p.stock && !app.b('allow_minus_stock')) {
          Notify.error('Stok ${p.name} tinggal ${fq(p.stock)}');
        } else {
          l.qty = q;
          _reprice(l);
        }
        final np = parseNum(price.text);
        if (canPrice && np > 0 && np != l.price) {
          await Activity.log('harga', 'Ubah harga di keranjang', '${p.name}: ${rp(l.price)} -> ${rp(np)}${savePrice ? ' (disimpan permanen)' : ''}');
          l.price = np;
          l.manualPrice = true;
        }
        if (canPrice && savePrice && np > 0 && np != p.sellPrice && p.id != null) {
          await Repo.setSellPrice(p.id!, np);
          await Activity.log('harga', 'Ubah harga jual', '${p.name}: ${rp(p.sellPrice)} -> ${rp(np)} (dari halaman penjualan)');
          p.sellPrice = np;
          Notify.success('Harga jual ${p.name} disimpan');
        }
        if (canDisc) {
          final d = discPct
              ? app.roundDiscount(l.gross * (double.tryParse(disc.text.replaceAll(',', '.')) ?? 0).clamp(0, 100).toDouble() / 100)
              : parseNum(disc.text);
          l.discount = d > l.gross ? l.gross : d;
        }
        setState(() {});
      }
    }
    disposeLater(qty);
    disposeLater(price);
    disposeLater(disc);
  }

  void _changeQty(CartLine l, double delta) {
    final app = context.read<AppState>();
    final nq = l.qty + delta;
    if (nq <= 0) {
      setState(() => _cart.remove(l));
      return;
    }
    if (delta > 0 && _inCart(l.product) + delta * l.factor > l.product.stock && !app.b('allow_minus_stock')) {
      Notify.error('Stok ${l.product.name} tinggal ${fq(l.product.stock)}');
      return;
    }
    setState(() {
      l.qty = nq;
      _reprice(l);
    });
  }

  Future<void> _setDiscount() async {
    final app = context.read<AppState>();
    if (!app.can('perm_discount')) {
      Notify.warning('Anda tidak punya akses memberi diskon');
      return;
    }
    final c = TextEditingController(text: _discount == 0 ? '' : nf(_discount));
    final pct = TextEditingController();
    final r = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Diskon Nota'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          MoneyField(controller: c, label: 'Diskon (Rp)', autofocus: true),
          const SizedBox(height: 10),
          TextField(
            controller: pct,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: inputDeco('atau Diskon (%)', suffix: '%'),
            onChanged: (v) {
              final p = parseQty(v);
              c.text = nf(app.roundDiscount(_subtotal * p / 100));
            },
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 0), child: const Text('Hapus Diskon')),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseNum(c.text)), child: const Text('Simpan')),
        ],
      ),
    );
    if (r != null) {
      final v = r == 0 ? 0 : app.roundDiscount(r);
      setState(() => _discount = v > _subtotal ? _subtotal : v);
    }
    disposeLater(c);
    disposeLater(pct);
  }

  // ---------------------------------------------------------------- simpan sementara
  Future<void> _hold() async {
    if (_cart.isEmpty) return;
    final n = await inputDialog(context, title: 'Simpan sementara', label: 'Nama pelanggan / keterangan', initial: 'Pelanggan ${PosScreen.held.length + 1}');
    if (n == null) return;
    PosScreen.held.add(HeldCart(n.trim().isEmpty ? 'Pelanggan' : n.trim(), DateTime.now(), List.of(_cart), _discount));
    setState(() {
      _cart.clear();
      _discount = 0;
    });
    Notify.info('Keranjang disimpan sementara');
  }

  Future<void> _openHeld() async {
    if (PosScreen.held.isEmpty) {
      Notify.info('Tidak ada keranjang tersimpan');
      return;
    }
    final i = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 20),
        children: [
          const Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text('Keranjang Tersimpan', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
          for (var k = 0; k < PosScreen.held.length; k++)
            ListTile(
              leading: const Icon(Icons.shopping_basket_rounded),
              title: Text(PosScreen.held[k].name),
              subtitle: Text('${fmtTime(PosScreen.held[k].at)} • ${PosScreen.held[k].lines.length} barang'),
              trailing: Text(rp(PosScreen.held[k].total), style: const TextStyle(fontWeight: FontWeight.w800)),
              onTap: () => Navigator.pop(ctx, k),
            ),
        ],
      ),
    );
    if (i == null) return;
    final h = PosScreen.held.removeAt(i);
    if (_cart.isNotEmpty) {
      PosScreen.held.add(HeldCart('Keranjang ${fmtTime(DateTime.now())}', DateTime.now(), List.of(_cart), _discount));
    }
    setState(() {
      _cart
        ..clear()
        ..addAll(h.lines);
      _discount = h.discount;
    });
  }

  // ---------------------------------------------------------------- bayar
  Future<void> _pay() async {
    if (_cart.isEmpty) {
      Notify.warning('Keranjang masih kosong');
      return;
    }
    final app = context.read<AppState>();
    final res = await showModalBottomSheet<_PayResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PaySheet(
        total: _total,
        methods: app.payMethods,
        printerReady: PrinterService.configured(app),
        autoPrint: app.b('pr_auto'),
        customer: _customer,
        allowCredit: app.can('perm_credit'),
        labelDefault: app.get('ship_label') != '0',
        qrisImage: app.get('qris_image'),
        bankInfo: app.get('bank_info'),
      ),
    );
    if (res == null || !mounted) return;
    _applyPromos();
    try {
      final lines = List<CartLine>.of(_cart.reversed);
      final disc = _discount + _custDisc + _credit;
      final promoNames = <String>{for (final l in _cart) if (l.promoLabel.isNotEmpty) l.promoLabel};
      final notes = <String>[
        if (_custDisc > 0) 'Diskon pelanggan ${fq(_customer!.discountPct)}% (${rp(_custDisc)})',
        if (_credit > 0) 'Tukar barang retur ${PosScreen.returCreditNo} (${rp(_credit)})',
        if (promoNames.isNotEmpty) 'Promo: ${promoNames.join(', ')}',
        if (res.note.trim().isNotEmpty) res.note.trim(),
      ];
      final sale = await Repo.createSale(
        lines: lines,
        discount: disc > _subtotal ? _subtotal : disc,
        paid: res.paid,
        method: res.method,
        user: app.userName,
        customer: res.customer,
        note: notes.join(' - '),
        prefix: app.get('invoice_prefix').isEmpty ? 'TK' : app.get('invoice_prefix'),
        customerId: (_customer?.id ?? -1) > 0 ? _customer!.id : null,
        payStatus: res.payStatus,
        paidAmount: res.paidAmount,
        dueDate: res.dueDate,
        delivery: res.delivery,
        address: res.address,
        phone: res.phone,
        shipping: res.shipping,
        tax: _tax,
      );
      await Activity.log('penjualan', 'Transaksi penjualan',
          '${sale.invoiceNo} • ${rp(sale.total)} • ${sale.method}${sale.isCredit ? ' • ${sale.payLabel} (dibayar ${rp(sale.paidNow)})' : ''} • ${sale.items.length} barang'
          '${sale.customer.isEmpty ? '' : ' • ${sale.customer}'}');
      setState(() {
        _cart.clear();
        _discount = 0;
        _customer = null;
        _cprices = {};
        PosScreen.returCredit = 0;
        PosScreen.returCreditNo = '';
      });
      if (res.print) {
        await PrinterService.printSale(app, sale);
      } else if (sale.isCash && app.b('pr_drawer') && PrinterService.configured(app)) {
        PrinterService.openDrawer(app);
      }
      if (res.printLabel && sale.isDelivery) {
        await Future.delayed(const Duration(milliseconds: 800));
        await PrinterService.printItems(app, Receipts.shippingLabel(app, sale), okMsg: 'Label pengiriman dicetak');
      }
      await StockAlert.afterChange(app, lines.map((e) => e.product));
      _load();
      if (!mounted) return;
      _last = null;
      _scanMsg = '';
      await _done(sale);
      _focusScan();
    } catch (e) {
      Notify.error('Gagal menyimpan transaksi: $e');
    }
  }

  Future<void> _done(Sale s) async {
    final app = context.read<AppState>();
    final cs = Theme.of(context).colorScheme;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.check_circle_rounded, color: Colors.green, size: 56),
        title: const Text('Transaksi Berhasil', textAlign: TextAlign.center),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(s.invoiceNo, style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 10),
          Text('Total ${rp(s.total)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          if (s.isCredit) ...[
            const SizedBox(height: 6),
            Text('${s.payLabel} • dibayar ${rp(s.paidNow)}'),
            const Text('Sisa piutang'),
            Text(rp(s.total - s.paidNow), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: Colors.deepOrange)),
            if (s.isCash && s.change > 0) Text('Kembalian ${rp(s.change)}'),
          ] else if (s.isCash) ...[
            const SizedBox(height: 6),
            const Text('Kembalian'),
            Text(rp(s.change), style: TextStyle(fontSize: 34, fontWeight: FontWeight.w900, color: cs.primary)),
          ] else
            Text('Dibayar via ${s.method}'),
        ]),
        actionsAlignment: MainAxisAlignment.center,
        actionsOverflowButtonSpacing: 6,
        actions: [
          OutlinedButton.icon(
            onPressed: () => PrinterService.printSale(app, s),
            icon: const Icon(Icons.print_rounded),
            label: const Text('Cetak'),
          ),
          OutlinedButton.icon(
            onPressed: () => ReceiptPdf.shareSale(app, s),
            icon: const Icon(Icons.share_rounded),
            label: const Text('Bagikan'),
          ),
          if (s.isDelivery)
            OutlinedButton.icon(
              onPressed: () => PrinterService.printItems(app, Receipts.shippingLabel(app, s), okMsg: 'Label dicetak'),
              icon: const Icon(Icons.local_shipping_rounded),
              label: const Text('Label'),
            ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx),
            icon: const Icon(Icons.add_shopping_cart_rounded),
            label: const Text('Transaksi Baru'),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- UI
  @override
  Widget build(BuildContext context) {
    _applyPromos();
    final app = context.watch<AppState>();
    if (_ver != app.dataVersion) {
      if (_ver != -1) WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
      _ver = app.dataVersion;
    }
    final tablet = app.isTablet(context);
    final products = _filtered;

    final productArea = Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
        child: TextField(
          controller: _search,
          focusNode: _searchFocus,
          textInputAction: TextInputAction.search,
          onChanged: (v) => setState(() => _q = v),
          onSubmitted: _onSubmitSearch,
          decoration: InputDecoration(
            hintText: 'Cari nama / ketik barcode lalu Enter',
            prefixIcon: const Icon(Icons.search_rounded),
            isDense: true,
            suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
              if (_q.isNotEmpty)
                IconButton(
                  onPressed: () {
                    _search.clear();
                    setState(() => _q = '');
                  },
                  icon: const Icon(Icons.close_rounded),
                ),
              IconButton.filled(tooltip: 'Scan kamera', onPressed: _scanCamera, icon: const Icon(Icons.qr_code_scanner_rounded)),
              const SizedBox(width: 4),
            ]),
          ),
        ),
      ),
      if (_cats.isNotEmpty)
        SizedBox(
          height: 42,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(label: const Text('Semua'), selected: _cat == null, onSelected: (_) => setState(() => _cat = null)),
              ),
              for (final c in _cats)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(label: Text(c.name), selected: _cat == c.id, onSelected: (_) => setState(() => _cat = c.id)),
                ),
            ],
          ),
        ),
      Expanded(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : products.isEmpty
                ? EmptyState(
                    icon: Icons.inventory_2_outlined,
                    title: _all.isEmpty ? 'Belum ada barang' : 'Barang tidak ditemukan',
                    subtitle: _all.isEmpty ? 'Tambah barang di menu Barang atau import dari Excel' : null,
                  )
                : _productList(app, products, tablet),
      ),
    ]);

    final scanMode = app.get('pos_scan_mode') == '1';
    final area = scanMode ? _scanArea(app, tablet) : productArea;
    final modeBtn = IconButton(
      tooltip: scanMode ? 'Mode katalog (pilih barang)' : 'Mode scan (kasir minimarket)',
      onPressed: () {
        app.set('pos_scan_mode', scanMode ? '0' : '1');
        if (!scanMode) _focusScan();
      },
      icon: Icon(scanMode ? Icons.grid_view_rounded : Icons.document_scanner_rounded),
    );
    final title = Row(children: [
      const Expanded(child: Text('Penjualan')),
      modeBtn,
      if (PosScreen.held.isNotEmpty)
        Badge(
          label: Text('${PosScreen.held.length}'),
          child: IconButton(tooltip: 'Keranjang tersimpan', onPressed: _openHeld, icon: const Icon(Icons.shopping_basket_outlined)),
        )
      else
        IconButton(tooltip: 'Keranjang tersimpan', onPressed: _openHeld, icon: const Icon(Icons.shopping_basket_outlined)),
    ]);

    Widget keys(Widget child) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.f2): () {
              if (scanMode) {
                _scanFocus.requestFocus();
              } else {
                _searchFocus.requestFocus();
              }
            },
            const SingleActivator(LogicalKeyboardKey.f3): () {
              if (!scanMode) return;
              setState(() => _priceCheck = !_priceCheck);
              _focusScan();
            },
            const SingleActivator(LogicalKeyboardKey.f4): () {
              if (scanMode) _askQty();
            },
            const SingleActivator(LogicalKeyboardKey.f8): () {
              if (scanMode) _voidLast();
            },
            const SingleActivator(LogicalKeyboardKey.f9): () async {
              await _setDiscount();
              _focusScan();
            },
            const SingleActivator(LogicalKeyboardKey.f12): () async {
              await _pay();
              _focusScan();
            },
            const SingleActivator(LogicalKeyboardKey.escape): () {
              _scan.clear();
              setState(() {
                _lookup = '';
                _priceCheck = false;
                _nextQty = 1;
              });
            },
          },
          child: Focus(autofocus: !scanMode, child: child),
        );

    if (tablet) {
      return keys(Scaffold(
        appBar: AppBar(title: title, actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded))]),
        body: Row(children: [
          Expanded(child: area),
          Container(
            width: MediaQuery.of(context).size.width >= 1100 ? 420 : 360,
            margin: const EdgeInsets.fromLTRB(0, 4, 12, 12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Theme.of(context).colorScheme.outlineVariant.withOpacity(0.5)),
            ),
            child: _cartPanel(app, inSheet: false),
          ),
        ]),
      ));
    }

    return keys(Scaffold(
      appBar: AppBar(title: title),
      body: area,
      bottomNavigationBar: _cart.isEmpty ? null : _phoneBar(),
    ));
  }

  Widget _productList(AppState app, List<Product> products, bool tablet) {
    final grid = app.get('ui_pos_view') != 'list';
    if (!grid) {
      return ListView.separated(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 90),
        itemCount: products.length,
        separatorBuilder: (_, __) => const SizedBox(height: 6),
        itemBuilder: (_, i) {
          final p = products[i];
          final inCart = _inCart(p);
          return SoftCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            onTap: () => _add(p),
            child: GestureDetector(
              onLongPress: () => _quickEdit(p),
              child: Row(children: [
                inCart > 0
                    ? Badge(label: Text(fq(inCart)), child: ProductAvatar(p.name, size: 42, photo: p.photo))
                    : ProductAvatar(p.name, size: 42, photo: p.photo),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Row(children: [
                      Pill('Stok ${fq(p.stock)}', color: stockColor(context, p.stock, p.minStock)),
                      const SizedBox(width: 6),
                      if (p.barcode.isNotEmpty)
                        Flexible(child: Text(p.barcode, style: const TextStyle(fontSize: 11), overflow: TextOverflow.ellipsis)),
                    ]),
                  ]),
                ),
                Text(rp(p.sellPrice), style: TextStyle(fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.primary)),
              ]),
            ),
          );
        },
      );
    }
    final userCols = app.i('ui_grid_cols', 0);
    return LayoutBuilder(builder: (context, c) {
      final cols = userCols > 0 ? userCols : (c.maxWidth / (tablet ? 170 : 150)).floor().clamp(2, 8).toInt();
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 90),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          mainAxisExtent: 150,
        ),
        itemCount: products.length,
        itemBuilder: (_, i) {
          final p = products[i];
          final inCart = _inCart(p);
          final cs = Theme.of(context).colorScheme;
          return Material(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => _add(p),
              onLongPress: () => _quickEdit(p),
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: inCart > 0 ? cs.primary : cs.outlineVariant.withOpacity(0.45), width: inCart > 0 ? 2 : 1),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ProductAvatar(p.name, size: 34, photo: p.photo),
                    const Spacer(),
                    if (inCart > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(12)),
                        child: Text(fq(inCart), style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w800, fontSize: 12)),
                      ),
                  ]),
                  const SizedBox(height: 4),
                  Expanded(
                    child: Text(p.name, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, height: 1.2)),
                  ),
                  Text(rp(p.sellPrice), style: TextStyle(fontWeight: FontWeight.w900, color: cs.primary, fontSize: 15)),
                  const SizedBox(height: 4),
                  Pill(p.stock <= 0 ? 'Habis' : 'Stok ${fq(p.stock)}', color: stockColor(context, p.stock, p.minStock)),
                ]),
              ),
            ),
          );
        },
      );
    });
  }

  Widget _phoneBar() {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: Material(
          color: cs.primary,
          borderRadius: BorderRadius.circular(20),
          elevation: 4,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: _openCartSheet,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(mainAxisSize: MainAxisSize.max, children: [
                Badge(
                  label: Text(fq(_items)),
                  backgroundColor: cs.onPrimary,
                  textColor: cs.primary,
                  child: Icon(Icons.shopping_cart_rounded, color: cs.onPrimary),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${_cart.length} jenis barang', style: TextStyle(color: cs.onPrimary.withOpacity(0.85), fontSize: 12)),
                    Text(rp(_total), style: TextStyle(color: cs.onPrimary, fontSize: 20, fontWeight: FontWeight.w900)),
                  ]),
                ),
                Text('Lihat & Bayar', style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w800)),
                Icon(Icons.chevron_right_rounded, color: cs.onPrimary),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openCartSheet() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          // panggil setState halaman & sheet sekaligus
          return SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.88,
            child: _CartSheetHost(builder: () => _cartPanel(context.read<AppState>(), inSheet: true, refreshSheet: () => setS(() {}))),
          );
        },
      ),
    );
    setState(() {});
  }

  Widget _cartPanel(AppState app, {required bool inSheet, VoidCallback? refreshSheet}) {
    _applyPromos();
    final cs = Theme.of(context).colorScheme;
    void refresh() {
      setState(() {});
      refreshSheet?.call();
    }

    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Row(children: [
          const Icon(Icons.shopping_cart_rounded),
          const SizedBox(width: 8),
          Expanded(child: Text('Keranjang (${fq(_items)})', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          IconButton(
            tooltip: 'Simpan sementara',
            onPressed: _cart.isEmpty
                ? null
                : () async {
                    await _hold();
                    refresh();
                    if (inSheet && mounted && _cart.isEmpty) Navigator.of(context).maybePop();
                  },
            icon: const Icon(Icons.pause_circle_outline_rounded),
          ),
          IconButton(
            tooltip: 'Kosongkan',
            onPressed: _cart.isEmpty
                ? null
                : () async {
                    final ok = await confirmDialog(context, title: 'Kosongkan keranjang?', message: 'Semua barang di keranjang dihapus.', danger: true);
                    if (!ok) return;
                    _cart.clear();
                    _discount = 0;
                    _customer = null;
                    _cprices = {};
                    refresh();
                  },
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ]),
      ),
      const Divider(height: 1),
      Expanded(
        child: _cart.isEmpty
            ? const EmptyState(icon: Icons.add_shopping_cart_rounded, title: 'Keranjang kosong', subtitle: 'Tap barang atau scan barcode')
            : ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 6),
                itemCount: _cart.length,
                separatorBuilder: (_, __) => const Divider(height: 1, indent: 16, endIndent: 16),
                itemBuilder: (_, i) {
                  final l = _cart[i];
                  return InkWell(
                    onTap: () async {
                      await _editLine(l);
                      refresh();
                    },
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(l.product.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text(
                                '${rp(l.price)}${l.isBaseUnit ? '' : ' /${l.unit} (isi ${fq(l.factor)})'}'
                                '${l.specialPrice ? ' (harga khusus)' : l.manualPrice ? ' (diubah)' : l.isBaseUnit && l.price != l.product.sellPrice ? ' (grosir)' : ''}',
                                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
                            if (l.discount > 0) Text('Diskon -${rp(l.discount)}', style: const TextStyle(color: Colors.red, fontSize: 12)),
                            if (l.promoDisc > 0)
                              Text('🎁 ${l.promoLabel} -${rp(l.promoDisc)}', style: const TextStyle(color: Colors.deepPurple, fontSize: 12, fontWeight: FontWeight.w600)),
                            Text(rp(l.subtotal), style: TextStyle(fontWeight: FontWeight.w800, color: cs.primary)),
                          ]),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            _changeQty(l, -1);
                            refresh();
                          },
                          icon: const Icon(Icons.remove_circle_outline_rounded),
                        ),
                        GestureDetector(
                          onTap: () async {
                            final q = await qtyDialog(context, title: l.product.name, initial: l.qty, unit: l.unit);
                            if (q == null) return;
                            _changeQty(l, q - l.qty);
                            refresh();
                          },
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 34),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                            decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(8)),
                            child: Text(fq(l.qty), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            _changeQty(l, 1);
                            refresh();
                          },
                          icon: const Icon(Icons.add_circle_outline_rounded),
                        ),
                      ]),
                    ),
                  );
                },
              ),
      ),
      const Divider(height: 1),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        child: Row(children: [
          Expanded(
            child: ActionChip(
              avatar: Icon(_customer == null ? Icons.person_add_alt_1_rounded : Icons.person_rounded, size: 18),
              label: Text(_customer == null ? 'Pilih pelanggan' : _customer!.name, overflow: TextOverflow.ellipsis),
              onPressed: () async {
                await _chooseCustomer();
                refresh();
              },
            ),
          ),
          if (_customer != null)
            IconButton(
              tooltip: 'Tanpa pelanggan',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                setState(() {
                  _customer = null;
                  _cprices = {};
                  for (final l in _cart) {
                    if (l.specialPrice) {
                      l.price = l.product.sellPrice;
                      l.specialPrice = false;
                    }
                  }
                });
                refresh();
              },
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        child: Column(children: [
          Row(children: [const Expanded(child: Text('Subtotal')), Text(rp(_subtotal))]),
          if (_custDisc > 0)
            Row(children: [
              Expanded(child: Text('Diskon pelanggan ${fq(_customer!.discountPct)}%', style: const TextStyle(color: Colors.red))),
              Text('-${rp(_custDisc)}', style: const TextStyle(color: Colors.red)),
            ]),
          if (_credit > 0)
            Row(children: [
              Expanded(
                child: Text('Potongan retur ${PosScreen.returCreditNo}',
                    style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
              ),
              Text('-${rp(_credit)}', style: const TextStyle(color: Colors.teal, fontWeight: FontWeight.w700)),
              InkWell(
                onTap: () async {
                  final ok = await confirmDialog(context,
                      title: 'Hapus potongan retur?', message: 'Potongan ${rp(_credit)} tidak dipakai di transaksi ini.', okText: 'Hapus');
                  if (!ok) return;
                  PosScreen.returCredit = 0;
                  PosScreen.returCreditNo = '';
                  refresh();
                },
                child: const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.close_rounded, size: 18)),
              ),
            ]),
          InkWell(
            onTap: () async {
              await _setDiscount();
              refresh();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(child: Text('Diskon nota', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600))),
                Text(_discount == 0 ? '+ Tambah' : '-${rp(_discount)}', style: TextStyle(color: _discount == 0 ? cs.primary : Colors.red)),
              ]),
            ),
          ),
          if (_tax > 0)
            Row(children: [
              Expanded(child: Text('${app.get('tax_name').isEmpty ? 'PPN' : app.get('tax_name')} ${app.get('tax_pct')}%')),
              Text('+${rp(_tax)}'),
            ]),
          Row(children: [
            const Expanded(child: Text('TOTAL', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900))),
            Text(rp(_total), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: cs.primary)),
          ]),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: SizedBox(
          width: double.infinity,
          height: 56,
          child: FilledButton.icon(
            onPressed: _cart.isEmpty
                ? null
                : () async {
                    if (inSheet) Navigator.of(context).pop();
                    await _pay();
                  },
            icon: const Icon(Icons.payments_rounded),
            label: const Text('BAYAR', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          ),
        ),
      ),
    ]);
  }
}

class _CartSheetHost extends StatelessWidget {
  final Widget Function() builder;
  const _CartSheetHost({required this.builder});

  @override
  Widget build(BuildContext context) => builder();
}

// ======================================================================= PEMBAYARAN
class _PayResult {
  final String method;
  final int paid;
  final String customer;
  final String note;
  final bool print;
  final String payStatus;
  final int? paidAmount;
  final String dueDate;
  final String delivery;
  final String address;
  final String phone;
  final int shipping;
  final bool printLabel;
  _PayResult(this.method, this.paid, this.customer, this.note, this.print,
      {this.payStatus = 'lunas',
      this.paidAmount,
      this.dueDate = '',
      this.delivery = 'diambil',
      this.address = '',
      this.phone = '',
      this.shipping = 0,
      this.printLabel = false});
}

class _PaySheet extends StatefulWidget {
  final int total;
  final List<String> methods;
  final bool printerReady;
  final bool autoPrint;
  final Customer? customer;
  final bool allowCredit;
  final bool labelDefault;
  final String qrisImage;
  final String bankInfo;
  const _PaySheet({
    required this.total,
    required this.methods,
    required this.printerReady,
    required this.autoPrint,
    this.customer,
    this.allowCredit = false,
    this.labelDefault = true,
    this.qrisImage = '',
    this.bankInfo = '',
  });

  @override
  State<_PaySheet> createState() => _PaySheetState();
}

class _PaySheetState extends State<_PaySheet> {
  late String _method = widget.methods.first;
  final _paid = TextEditingController();
  late final _customer = TextEditingController(text: widget.customer?.name ?? '');
  final _note = TextEditingController();
  late final _address = TextEditingController(text: widget.customer?.address ?? '');
  late final _phone = TextEditingController(text: widget.customer?.phone ?? '');
  final _ship = TextEditingController();
  final _dp = TextEditingController();
  late bool _print = widget.printerReady && widget.autoPrint;
  late bool _label = widget.labelDefault;
  String _status = 'lunas'; // lunas | sebagian | piutang
  String _delivery = 'diambil';
  DateTime _due = DateTime.now().add(const Duration(days: 30));

  @override
  void dispose() {
    _paid.dispose();
    _customer.dispose();
    _note.dispose();
    _address.dispose();
    _phone.dispose();
    _ship.dispose();
    _dp.dispose();
    super.dispose();
  }

  bool get _hasCustomer => (widget.customer?.id ?? -1) > 0;
  int get _shipping => _delivery == 'dikirim' ? parseNum(_ship.text) : 0;
  int get _grand => widget.total + _shipping;
  bool get _cash => _method.toLowerCase() == 'tunai';

  /// Jumlah yang harus dibayar sekarang
  int get _due0 {
    if (_status == 'lunas') return _grand;
    if (_status == 'piutang') return 0;
    final v = parseNum(_dp.text);
    return v > _grand ? _grand : v;
  }

  int get _paidVal => _cash ? (_status == 'piutang' ? 0 : parseNum(_paid.text)) : _due0;

  List<int> get _quick {
    final t = _due0;
    final s = <int>{t};
    for (final n in [2000, 5000, 10000, 20000, 50000, 100000]) {
      final v = ((t + n - 1) ~/ n) * n;
      if (v >= t) s.add(v);
    }
    final l = s.toList()..sort();
    return l.take(6).toList();
  }

  void _submit({bool? print}) {
    if (_status != 'lunas') {
      if (!_hasCustomer) {
        Notify.warning('Pilih pelanggan terlebih dahulu untuk transaksi piutang');
        return;
      }
      if (_status == 'sebagian' && (_due0 <= 0 || _due0 >= _grand)) {
        Notify.warning('Isi jumlah DP (lebih dari 0 dan kurang dari total)');
        return;
      }
    }
    if (_delivery == 'dikirim' && _address.text.trim().isEmpty) {
      Notify.warning('Alamat pengiriman wajib diisi');
      return;
    }
    if (_cash && _status != 'piutang' && _paidVal < _due0) {
      Notify.warning('Uang yang dibayar kurang ${rp(_due0 - _paidVal)}');
      return;
    }
    Navigator.pop(
        context,
        _PayResult(_method, _paidVal, _customer.text, _note.text, print ?? _print,
            payStatus: _status,
            paidAmount: _status == 'lunas' ? null : _due0,
            dueDate: _status == 'lunas' ? '' : dbDay(_due),
            delivery: _delivery,
            address: _delivery == 'dikirim' ? _address.text.trim() : '',
            phone: _delivery == 'dikirim' ? _phone.text.trim() : '',
            shipping: _shipping,
            printLabel: _delivery == 'dikirim' && widget.printerReady && _label));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final change = _paidVal - _due0;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(context).viewInsets.bottom + 16),
      child: SingleChildScrollView(
        child: MaxWidth(
          width: 560,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Expanded(child: Text('Pembayaran', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
              if (_hasCustomer) Pill(widget.customer!.name, color: cs.primary),
            ]),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(18)),
              child: Column(children: [
                Text(_shipping > 0 ? 'Total + Ongkir ${rp(_shipping)}' : 'Total Belanja', style: TextStyle(color: cs.onPrimaryContainer)),
                Text(rp(_grand), style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: cs.onPrimaryContainer)),
                if (_status != 'lunas')
                  Text('Sisa piutang ${rp(_grand - _due0)}', style: TextStyle(color: cs.onPrimaryContainer, fontWeight: FontWeight.w700)),
              ]),
            ),
            const SizedBox(height: 10),
            // ---- status bayar
            if (widget.allowCredit)
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'lunas', label: Text('Lunas'), icon: Icon(Icons.check_circle_outline_rounded)),
                  ButtonSegment(value: 'sebagian', label: Text('DP/Sebagian')),
                  ButtonSegment(value: 'piutang', label: Text('Piutang')),
                ],
                selected: {_status},
                showSelectedIcon: false,
                onSelectionChanged: (v) {
                  if (v.first != 'lunas' && !_hasCustomer) {
                    Notify.warning('Pilih pelanggan di keranjang terlebih dahulu');
                    return;
                  }
                  setState(() => _status = v.first);
                },
              ),
            if (_status != 'lunas') ...[
              const SizedBox(height: 8),
              if (_status == 'sebagian')
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextField(
                    controller: _dp,
                    keyboardType: TextInputType.number,
                    inputFormatters: [RupiahFormatter()],
                    onChanged: (_) => setState(() {}),
                    decoration: inputDeco('Jumlah DP / dibayar sekarang', icon: Icons.savings_outlined, prefix: 'Rp '),
                  ),
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_rounded),
                title: const Text('Jatuh tempo'),
                subtitle: Text(fmtDate(_due)),
                trailing: const Icon(Icons.edit_calendar_rounded),
                onTap: () async {
                  final d = await showDatePicker(
                      context: context, initialDate: _due, firstDate: DateTime.now().subtract(const Duration(days: 1)), lastDate: DateTime(2100));
                  if (d != null) setState(() => _due = d);
                },
              ),
            ],
            const SizedBox(height: 6),
            if (_status != 'piutang') ...[
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in widget.methods)
                  ChoiceChip(
                    label: Text(m),
                    avatar: Icon(m.toLowerCase() == 'tunai' ? Icons.payments_rounded : Icons.credit_card_rounded, size: 18),
                    selected: _method == m,
                    onSelected: (_) => setState(() => _method = m),
                  ),
              ]),
              if (_method.toLowerCase().contains('qris') && widget.qrisImage.isNotEmpty && File(widget.qrisImage).existsSync())
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(File(widget.qrisImage), height: 260, fit: BoxFit.contain),
                    ),
                  ),
                ),
              if (_method.toLowerCase().contains('transfer') && widget.bankInfo.trim().isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(12)),
                  child: Row(children: [
                    const Icon(Icons.account_balance_rounded),
                    const SizedBox(width: 10),
                    Expanded(child: SelectableText(widget.bankInfo, style: const TextStyle(fontWeight: FontWeight.w700))),
                  ]),
                ),
              if (_cash) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _paid,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [RupiahFormatter()],
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _submit(),
                  decoration: inputDeco('Uang diterima', icon: Icons.payments_outlined, prefix: 'Rp '),
                ),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final q in _quick)
                    ActionChip(
                      label: Text(q == _due0 ? 'Uang pas' : nf(q)),
                      onPressed: () => setState(() => _paid.text = nf(q)),
                    ),
                ]),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: (change >= 0 ? Colors.green : Colors.red).withOpacity(0.1),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(children: [
                    Text(change >= 0 ? 'Kembalian' : 'Kurang', style: const TextStyle(fontWeight: FontWeight.w700)),
                    const Spacer(),
                    Text(rp(change.abs()),
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: change >= 0 ? Colors.green.shade700 : Colors.red)),
                  ]),
                ),
              ],
            ],
            const SizedBox(height: 8),
            // ---- pengiriman
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'diambil', label: Text('Diambil'), icon: Icon(Icons.storefront_rounded)),
                ButtonSegment(value: 'dikirim', label: Text('Dikirim'), icon: Icon(Icons.local_shipping_rounded)),
              ],
              selected: {_delivery},
              showSelectedIcon: false,
              onSelectionChanged: (v) => setState(() => _delivery = v.first),
            ),
            if (_delivery == 'dikirim') ...[
              const SizedBox(height: 8),
              TextField(controller: _address, maxLines: 2, decoration: inputDeco('Alamat pengiriman', icon: Icons.location_on_outlined)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: inputDeco('No. HP', icon: Icons.phone_outlined))),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _ship,
                    keyboardType: TextInputType.number,
                    inputFormatters: [RupiahFormatter()],
                    onChanged: (_) => setState(() {}),
                    decoration: inputDeco('Ongkir', prefix: 'Rp '),
                  ),
                ),
              ]),
              if (widget.printerReady)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: _label,
                  onChanged: (v) => setState(() => _label = v),
                  title: const Text('Cetak label pengiriman'),
                  secondary: const Icon(Icons.local_shipping_outlined),
                ),
            ],
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(_hasCustomer ? 'Catatan (opsional)' : 'Nama pelanggan & catatan (opsional)'),
              children: [
                if (!_hasCustomer) ...[
                  TextField(controller: _customer, decoration: inputDeco('Nama pelanggan', icon: Icons.person_outline_rounded)),
                  const SizedBox(height: 8),
                ],
                TextField(controller: _note, decoration: inputDeco('Catatan', icon: Icons.notes_rounded)),
                const SizedBox(height: 8),
              ],
            ),
            if (widget.printerReady)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _print,
                onChanged: (v) => setState(() => _print = v),
                title: const Text('Cetak struk'),
                secondary: const Icon(Icons.print_rounded),
              ),
            const SizedBox(height: 6),
            SizedBox(
              height: 54,
              child: FilledButton.icon(
                onPressed: () => _submit(),
                icon: const Icon(Icons.check_circle_rounded),
                label: Text(_print ? 'SELESAI & CETAK' : 'SELESAI', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
