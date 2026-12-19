import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config.dart';
import '../db/database.dart';
import '../services/activation.dart';
import '../utils/notify.dart';
import 'login_screen.dart';

/// Halaman pertama setelah install: memasukkan alamat server & kode aktivasi (butuh internet sekali).
class ActivationScreen extends StatefulWidget {
  const ActivationScreen({super.key});

  @override
  State<ActivationScreen> createState() => _ActivationScreenState();
}

class _ActivationScreenState extends State<ActivationScreen> {
  final _user = TextEditingController();
  final _kode = TextEditingController();
  bool _proses = false;
  bool _lihat = false;
  String? _error;
  String _id = '';

  @override
  void initState() {
    super.initState();
    Activation.deviceId().then((v) {
      if (mounted) setState(() => _id = v);
    });

  }

  @override
  void dispose() {
    _user.dispose();
    _kode.dispose();
    super.dispose();
  }

  Future<void> _aktifkan() async {
    if (_user.text.trim().isEmpty || _kode.text.isEmpty) {
      setState(() => _error = 'Isi username dan password');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _proses = true;
      _error = null;
    });
    try {
      final info = await Activation.masuk(_user.text, _kode.text);
      Activity.user = 'Sistem';
      await Activity.log('akses', 'Aktivasi aplikasi', 'Akun ${info.kode} • ${info.nama}');
      Activity.user = '';
      Notify.success('Aktivasi berhasil • ${info.nama}');
      final hasUser = await Repo.userCount() > 0;
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => hasUser ? const LoginScreen() : const SetupOwnerScreen()),
      );
    } on AktivasiGagal catch (e) {
      if (mounted) setState(() => _error = e.pesan);
    } finally {
      if (mounted) setState(() => _proses = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [cs.primary, Color.lerp(cs.primary, Colors.black, 0.35)!],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(22),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: Image.asset('assets/logo.png', width: 120, height: 120),
                  ),
                  const SizedBox(height: 12),
                  const Text('AKTIVASI APLIKASI',
                      style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900, height: 1.1)),
                  const SizedBox(height: 4),
                  Text('${AppConfig.appName} • sekali saja',
                      style: TextStyle(color: Colors.white.withAlpha(215), fontSize: 13)),
                  const SizedBox(height: 18),
                  Card(
                    elevation: 8,
                    color: cs.surface,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        const Text('Masuk dengan akun dari admin', style: TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _user,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(labelText: 'Username', prefixIcon: Icon(Icons.person_rounded)),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _kode,
                          obscureText: !_lihat,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: InputDecoration(
                            labelText: 'Password',
                            prefixIcon: const Icon(Icons.lock_rounded),
                            suffixIcon: IconButton(
                              onPressed: () => setState(() => _lihat = !_lihat),
                              icon: Icon(_lihat ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                            ),
                          ),
                          onSubmitted: (_) => _aktifkan(),
                        ),
                        if (_error != null)
                          Container(
                            margin: const EdgeInsets.only(top: 10),
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(10)),
                            child: Row(children: [
                              Icon(Icons.error_outline_rounded, color: Colors.red.shade700, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(_error!, style: TextStyle(color: Colors.red.shade900, fontSize: 12.5, height: 1.15)),
                              ),
                            ]),
                          ),
                        const SizedBox(height: 14),
                        SizedBox(
                          height: 48,
                          child: FilledButton.icon(
                            onPressed: _proses ? null : _aktifkan,
                            icon: _proses
                                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.login_rounded),
                            label: Text(_proses ? 'Memeriksa...' : 'MASUK & AKTIFKAN'),
                          ),
                        ),
                        const SizedBox(height: 10),
                        InkWell(
                          onTap: _id.isEmpty
                              ? null
                              : () {
                                  Clipboard.setData(ClipboardData(text: _id));
                                  Notify.info('ID perangkat disalin');
                                },
                          child: Text('ID perangkat: $_id', textAlign: TextAlign.center, style: TextStyle(fontSize: 10.5, color: cs.outline)),
                        ),
                        if (kKontakAdmin.isNotEmpty)
                          Text('Belum punya password? Hubungi $kKontakAdmin',
                              textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: cs.outline)),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('Hanya sekali di setiap HP. Berikutnya langsung ke login kasir.',
                      style: TextStyle(color: Colors.white.withAlpha(200), fontSize: 11.5)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
