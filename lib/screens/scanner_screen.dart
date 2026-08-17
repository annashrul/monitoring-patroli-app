import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../services/api_service.dart';
import '../theme.dart';
import 'report_screen.dart';

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    formats: [BarcodeFormat.qrCode],
  );

  bool _processing = false;
  double? _gpsAccuracy;
  DateTime _lastInvalidSnack = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_processing) return;
    final raw = capture.barcodes.isEmpty
        ? null
        : capture.barcodes.first.rawValue;
    if (raw == null || raw.isEmpty) return;

    // Validasi prefix sesuai CONTRACT.md bagian 8: "PATROLI:<qr_token>".
    if (!raw.startsWith('PATROLI:')) {
      // Snackbar dengan jeda agar tidak spam saat kamera terus mendeteksi.
      final now = DateTime.now();
      if (now.difference(_lastInvalidSnack).inSeconds >= 2) {
        _lastInvalidSnack = now;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('QR tidak valid'),
              duration: Duration(seconds: 1),
            ),
          );
        }
      }
      return;
    }

    final qrToken = raw.substring('PATROLI:'.length);
    if (qrToken.isEmpty) {
      return;
    }

    setState(() {
      _processing = true;
      _gpsAccuracy = null;
    });
    await _controller.stop();

    try {
      final position = await _getCurrentPosition();
      final result = await ApiService.instance
          .scan(qrToken, position.latitude, position.longitude);
      if (!mounted) return;
      // Scan sukses → buka form laporan patroli (menggantikan layar scanner,
      // sehingga tombol kembali dari form langsung menuju home).
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => ReportScreen(scan: result)),
      );
      return;
    } catch (e) {
      if (!mounted) return;
      await _showErrorDialog(
        e.toString().replaceFirst('Exception: ', ''),
      );
    }

    // Setelah dialog error ditutup → kembali ke home.
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<Position> _getCurrentPosition() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw Exception(
          'GPS tidak aktif. Nyalakan layanan lokasi lalu coba lagi.');
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      throw Exception('Izin lokasi ditolak. Aplikasi membutuhkan lokasi '
          'untuk mencatat patroli.');
    }
    if (permission == LocationPermission.deniedForever) {
      throw Exception('Izin lokasi ditolak permanen. Aktifkan izin lokasi '
          'melalui Pengaturan aplikasi.');
    }

    try {
      return await _getAccuratePosition();
    } on TimeoutException {
      throw Exception('Gagal mendapatkan lokasi GPS yang akurat (timeout). '
          'Pastikan Anda berada di area terbuka.');
    } catch (e) {
      throw Exception('Gagal mendapatkan lokasi GPS: $e');
    }
  }

  /// Tunggu sampai GPS memberikan akurasi yang cukup baik, lalu pakai posisi
  /// itu untuk validasi radius. `getCurrentPosition` hanya mengembalikan fix
  /// pertama (sering meleset 5-15 m), sehingga radius kecil seperti 10 m bisa
  /// menolak scan walau posisi sebenarnya sudah dekat.
  Future<Position> _getAccuratePosition() async {
    const maxAccuracyM = 8.0;
    const timeout = Duration(seconds: 20);

    final completer = Completer<Position>();
    StreamSubscription<Position>? sub;
    Position? fallback;

    sub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 0,
      ),
    ).listen(
      (pos) {
        // Fix pertama disimpan sebagai cadangan bila akurasi tak pernah cukup.
        fallback ??= pos;
        if (pos.accuracy <= 0) return;
        if (mounted) setState(() => _gpsAccuracy = pos.accuracy);
        if (pos.accuracy <= maxAccuracyM && !completer.isCompleted) {
          completer.complete(pos);
        }
      },
      onError: (Object e) {
        if (!completer.isCompleted) {
          completer.completeError(
            Exception('Gagal mendapatkan lokasi GPS: $e'),
          );
        }
      },
    );

    Timer(timeout, () {
      if (!completer.isCompleted) {
        if (fallback != null) {
          completer.complete(fallback!);
        } else {
          completer.completeError(TimeoutException('Lokasi GPS timeout'));
        }
      }
    });

    try {
      return await completer.future;
    } finally {
      await sub.cancel();
    }
  }

  Future<void> _showErrorDialog(String message) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.cancel, color: Colors.red, size: 56),
        title: const Text(
          'Patroli Gagal',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
        ),
        content: Text(message, textAlign: TextAlign.center),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const double scanArea = 260;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('Scan QR Pos'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: Stack(
        alignment: Alignment.center,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
          ),
          // Overlay gelap dengan lubang kotak bidik.
          ColorFiltered(
            colorFilter:
                ColorFilter.mode(Colors.black.withValues(alpha: 0.5), BlendMode.srcOut),
            child: Stack(
              children: [
                Container(
                  decoration: const BoxDecoration(
                    color: Colors.black,
                    backgroundBlendMode: BlendMode.dstOut,
                  ),
                ),
                Center(
                  child: Container(
                    width: scanArea,
                    height: scanArea,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Bingkai kotak bidik (kuning aksen tema).
          Center(
            child: Container(
              width: scanArea,
              height: scanArea,
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.primary, width: 3),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          // Petunjuk & indikator proses.
          Positioned(
            bottom: 48,
            left: 24,
            right: 24,
            child: Column(
              children: [
                if (_processing) ...[
                  const CircularProgressIndicator(color: AppColors.primary),
                  const SizedBox(height: 12),
                  const Text(
                    'Memproses scan...',
                    style: TextStyle(color: Colors.white),
                  ),
                  if (_gpsAccuracy != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Akurasi GPS: ±${_gpsAccuracy!.round()} m',
                      style: TextStyle(
                        color: _gpsAccuracy! <= 8
                            ? const Color(0xFF4ADE80)
                            : const Color(0xFFFACC15),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ] else
                  const Text(
                    'Arahkan kamera ke QR code pada pos',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 14),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
