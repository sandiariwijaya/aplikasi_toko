import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../db/database.dart';
import '../models.dart';
import '../services/off_lookup.dart';
import '../services/photo.dart';
import '../utils/notify.dart';
import '../widgets/common.dart';

/// Lengkapi nama & foto barang dari database barcode Open Food Facts (lewat API, butuh internet)
class OffScreen extends StatefulWidget {
  const OffScreen({super.key});

  @override
  State<OffScreen> createState() => _OffScreenState();
}

class _Found {
  final Product product;
  final OffProduct off;
  bool applyName;
  bool applyPhoto;
  _Found(this.product, this.off, this.applyName, this.applyPhoto);
}

class _OffScreenState extends State<OffScreen> {
  List<Product> _all = [];
  bool _onlyNoPhoto = false;
  bool _running = false;
  bool _stop = false;
  int _done = 0;
  int _total = 0;
  int _notFound = 0;
  final List<_Found> _found = [];

  @override
  void initState() {
    super.initState();
    Repo.products(onlyActive: false).then((p) {
      if (mounted) setState(() => _all = p.where((x) => OffLookup.validCode(x.barcode)).toList());
    });
  }

  /// Nama dianggap "belum diisi" bila kosong, sama dengan barcode, atau masih nama sementara
  bool _weakName(Product p) {
    final n = p.name.trim().toLowerCase();
    return n.isEmpty || n == p.barcode || n.startsWith('barang ') || n.startsWith('item ') || RegExp(r'^\d+$').hasMatch(n);
  }

  List<Product> get _targets => _all.where((p) => !_onlyNoPhoto || p.photo.isEmpty).toList();

  Future<void> _run() async {
    final list = _targets;
    setState(() {
      _running = true;
      _stop = false;
      _done = 0;
      _notFound = 0;
      _total = list.length;
      _found.clear();
    });
    for (final p in list) {
      if (_stop || !mounted) break;
      final r = await OffLookup.lookup(p.barcode);
      if (!mounted) return;
      setState(() {
        _done++;
        if (r == null) {
          _notFound++;
        } else {
          _found.add(_Found(p, r, _weakName(p), p.photo.isEmpty && r.imageUrl.isNotEmpty));
        }
      });
      // batas wajar API publik: jangan terlalu cepat
      await Future.delayed(const Duration(milliseconds: 650));
    }
    if (mounted) setState(() => _running = false);
  }

  Future<void> _apply() async {
    final app = context.read<AppState>();
    final sel = _found.where((f) => f.applyName || f.applyPhoto).toList();
    if (sel.isEmpty) {
      Notify.info('Tidak ada yang dicentang');
      return;
    }
    setState(() => _running = true);
    var nName = 0, nPhoto = 0;
    for (final f in sel) {
      final p = await Repo.productById(f.product.id!);
      if (p == null) continue;
      if (f.applyName && f.off.fullName.isNotEmpty) {
        p.name = f.off.fullName.toUpperCase();
        nName++;
      }
      if (f.applyPhoto) {
        final b = await OffLookup.downloadImage(f.off.imageUrl);
        if (b != null) {
          try {
            p.photo = await PhotoService.saveBytes(b);
            nPhoto++;
          } catch (_) {}
        }
      }
      await Repo.saveProduct(p, user: app.userName, note: 'Open Food Facts');
    }
    await Activity.log('barang', 'Lengkapi dari Open Food Facts', '$nName nama, $nPhoto foto');
    if (!mounted) return;
    setState(() {
      _running = false;
      _found.removeWhere((f) => f.applyName || f.applyPhoto);
    });
    Notify.success('Diperbarui: $nName nama, $nPhoto foto');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Open Food Facts')),
      body: MaxWidth(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          SoftCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Lengkapi nama & foto barang dari barcode', style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(
                'Barcode barang (EAN/UPC 8–14 digit) dicocokkan ke database terbuka Open Food Facts, Open Beauty Facts '
                'dan Open Products Facts lewat internet. Data Indonesia belum lengkap, jadi hasilnya dicek dulu sebelum disimpan.',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
              ),
              const SizedBox(height: 8),
              Text('${_all.length} barang punya barcode EAN/UPC • akan dicek: ${_targets.length}', style: const TextStyle(fontWeight: FontWeight.w600)),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Hanya barang yang belum ada foto'),
                value: _onlyNoPhoto,
                onChanged: _running ? null : (v) => setState(() => _onlyNoPhoto = v),
              ),
              Row(children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _running || _targets.isEmpty ? null : _run,
                    icon: const Icon(Icons.travel_explore_rounded),
                    label: const Text('Mulai cek'),
                  ),
                ),
                if (_running) ...[
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: () => setState(() => _stop = true), child: const Text('Berhenti')),
                ],
              ]),
              if (_total > 0) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(value: _total == 0 ? 0 : _done / _total),
                const SizedBox(height: 4),
                Text('$_done / $_total dicek • ditemukan ${_found.length} • tidak ada $_notFound', style: const TextStyle(fontSize: 12.5)),
              ],
            ]),
          ),
          if (_found.isNotEmpty) ...[
            const SectionTitle('HASIL (CENTANG YANG MAU DIPAKAI)'),
            for (final f in _found)
              Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(f.product.barcode, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    Text('Sekarang: ${f.product.name}', style: const TextStyle(fontSize: 13)),
                    Text('${f.off.source}: ${f.off.fullName}', style: TextStyle(fontWeight: FontWeight.w700, color: cs.primary)),
                    Row(children: [
                      Expanded(
                        child: CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: f.applyName,
                          onChanged: (v) => setState(() => f.applyName = v ?? false),
                          title: const Text('Pakai nama'),
                        ),
                      ),
                      Expanded(
                        child: CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: f.applyPhoto,
                          onChanged: f.off.imageUrl.isEmpty ? null : (v) => setState(() => f.applyPhoto = v ?? false),
                          title: Text(f.off.imageUrl.isEmpty ? 'Tidak ada foto' : 'Pakai foto'),
                        ),
                      ),
                    ]),
                  ]),
                ),
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _running ? null : _apply,
              icon: const Icon(Icons.save_rounded),
              label: Text('Simpan ${_found.where((f) => f.applyName || f.applyPhoto).length} barang'),
            ),
          ],
          const SizedBox(height: 16),
          Text('Sumber data: Open Food Facts (openfoodfacts.org), lisensi ODbL.', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}
