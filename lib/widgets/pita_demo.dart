import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/demo.dart';

/// Pita "Aplikasi Demo" yang menempel di paling bawah SEMUA halaman.
/// Dipasang sekali di MaterialApp.builder (main.dart).
class PitaDemo extends StatelessWidget {
  final Widget child;
  const PitaDemo({super.key, required this.child});

  static const double tinggi = 22;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final bawah = mq.padding.bottom; // area tombol navigasi HP
    final total = tinggi + bawah;
    // Halaman di atas pita tidak perlu lagi memberi jarak untuk area bawah,
    // dan keyboard tidak dihitung dua kali (pita ikut tertutup keyboard).
    final dataAnak = mq.copyWith(
      padding: mq.padding.copyWith(bottom: 0),
      viewPadding: mq.viewPadding.copyWith(bottom: 0),
      viewInsets: mq.viewInsets.copyWith(
          bottom: math.max(0.0, mq.viewInsets.bottom - total)),
    );
    return Column(children: [
      Expanded(child: MediaQuery(data: dataAnak, child: child)),
      Material(
        color: const Color(0xFFB71C1C),
        child: Padding(
          padding: EdgeInsets.only(bottom: bawah),
          child: SizedBox(
            height: tinggi,
            width: double.infinity,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    Demo.teksPita,
                    maxLines: 1,
                    textScaler: TextScaler.noScaling,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.3),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}
