import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../db/database.dart';
import '../models.dart';
import '../services/export.dart';
import '../utils/format.dart';
import '../widgets/common.dart';
import 'customers_screen.dart';

/// Analisis RFM: Recency (kapan terakhir belanja), Frequency (seberapa sering), Monetary (berapa banyak)
class RfmScreen extends StatefulWidget {
  const RfmScreen({super.key});

  @override
  State<RfmScreen> createState() => _RfmScreenState();
}

class _RfmScreenState extends State<RfmScreen> {
  List<RfmRow> _rows = [];
  bool _loading = true;
  String _seg = '';
  int _days = 365;

  static const Map<String, Color> _colors = {
    'Champion': Color(0xFF2E7D32),
    'Loyal': Color(0xFF00897B),
    'Potensial Loyal': Color(0xFF1E88E5),
    'Pelanggan Baru': Color(0xFF5E35B1),
    'Menjanjikan': Color(0xFF8E24AA),
    'Perlu Perhatian': Color(0xFFF9A825),
    'Hampir Hilang': Color(0xFFEF6C00),
    'At-Risk': Color(0xFFD84315),
    'Jangan Sampai Hilang': Color(0xFFC62828),
    'Hibernasi': Color(0xFF6D4C41),
    'Hilang': Color(0xFF757575),
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final r = await Repo4.rfm(days: _days);
    if (mounted) {
      setState(() {
        _rows = r;
        _loading = false;
      });
    }
  }

  Future<void> _export(bool pdf) async {
    final list = _seg.isEmpty ? _rows : _rows.where((e) => e.segment == _seg).toList();
    await TableExport.run(context.read<AppState>(),
        title: 'Analisis RFM Pelanggan${_seg.isEmpty ? '' : ' • $_seg'}',
        subtitle: 'Data $_days hari terakhir • per ${fmtDate(DateTime.now())}',
        headers: ['Pelanggan', 'Telepon', 'Segmen', 'Skor RFM', 'Terakhir (hari)', 'Frekuensi', 'Total belanja'],
        rows: [for (final x in list) [x.customer.name, x.customer.phone, x.segment, x.score, x.recencyDays, x.frequency, x.monetary]],
        numeric: {4, 5, 6},
        flex: [2.4, 1.4, 1.6, 0.9, 1, 1, 1.5],
        pdf: pdf,
        fileBase: 'RFM_Pelanggan');
  }

  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{};
    for (final x in _rows) {
      counts[x.segment] = (counts[x.segment] ?? 0) + 1;
    }
    final list = _seg.isEmpty ? _rows : _rows.where((e) => e.segment == _seg).toList();
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Analisis RFM'), actions: [
        PopupMenuButton<int>(
          tooltip: 'Periode',
          icon: const Icon(Icons.date_range_rounded),
          onSelected: (d) {
            _days = d;
            _load();
          },
          itemBuilder: (_) => [for (final d in const [90, 180, 365, 730]) PopupMenuItem(value: d, child: Text('$d hari terakhir'))],
        ),
        IconButton(tooltip: 'PDF', onPressed: () => _export(true), icon: const Icon(Icons.picture_as_pdf_rounded)),
        IconButton(tooltip: 'Excel', onPressed: () => _export(false), icon: const Icon(Icons.grid_on_rounded)),
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : MaxWidth(
              child: ListView(padding: const EdgeInsets.all(12), children: [
                SoftCard(
                  child: Text(
                    'Pelanggan dinilai 1–5 untuk R (baru belanja), F (sering belanja) dan M (nilai belanja) dari transaksi $_days hari terakhir '
                    'yang memakai data pelanggan. Hanya penjualan yang memilih pelanggan yang dihitung.',
                    style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  ChoiceChip(label: Text('Semua (${_rows.length})'), selected: _seg.isEmpty, onSelected: (_) => setState(() => _seg = '')),
                  for (final s in Repo4.segments)
                    if ((counts[s] ?? 0) > 0)
                      ChoiceChip(
                        avatar: CircleAvatar(backgroundColor: _colors[s], radius: 6),
                        label: Text('$s (${counts[s]})'),
                        selected: _seg == s,
                        onSelected: (_) => setState(() => _seg = s),
                      ),
                ]),
                if (_seg.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: SoftCard(
                      child: Row(children: [
                        Icon(Icons.lightbulb_outline_rounded, color: _colors[_seg]),
                        const SizedBox(width: 8),
                        Expanded(child: Text(Repo4.segmentTips[_seg] ?? '', style: const TextStyle(fontSize: 13))),
                      ]),
                    ),
                  ),
                const SizedBox(height: 8),
                if (list.isEmpty) const SizedBox(height: 260, child: EmptyState(icon: Icons.insights_rounded, title: 'Belum ada data pelanggan')),
                for (final x in list)
                  Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: (_colors[x.segment] ?? Colors.grey).withOpacity(0.15),
                        child: Text(x.score, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _colors[x.segment])),
                      ),
                      title: Text(x.customer.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('${x.segment} • terakhir ${x.recencyDays} hari lalu • ${x.frequency}x belanja'),
                      trailing: Text(rp(x.monetary), style: const TextStyle(fontWeight: FontWeight.w800)),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerDetail(customerId: x.customer.id!))),
                    ),
                  ),
              ]),
            ),
    );
  }
}
