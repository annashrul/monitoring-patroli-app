import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../models.dart';
import '../services/api_service.dart';
import '../theme.dart';

class _ChecklistItem {
  final String item;
  bool ok = true;
  _ChecklistItem(this.item);
}

/// Form laporan patroli yang muncul SETELAH scan QR berhasil.
/// Pola standar guard-tour: status kondisi area, checklist pemeriksaan,
/// catatan kejadian, dan foto bukti.
class ReportScreen extends StatefulWidget {
  final ScanResult scan;
  const ReportScreen({super.key, required this.scan});

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  final ApiService _api = ApiService.instance;
  final TextEditingController _catatanCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  List<_ChecklistItem> _checklist = [];
  bool _loadingChecklist = true;

  String _kondisi = 'aman';
  XFile? _foto;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetchChecklist();
  }

  Future<void> _fetchChecklist() async {
    final postId = widget.scan.postId;
    try {
      final items = await _api.getChecklistItems(postId);
      if (!mounted) return;
      setState(() {
        _checklist = items.map((e) => _ChecklistItem((e['item'] ?? '').toString())).toList();
        _loadingChecklist = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingChecklist = false);
    }
  }

  @override
  void dispose() {
    _catatanCtrl.dispose();
    super.dispose();
  }

  Future<void> _ambilFoto() async {
    try {
      final x = await _picker.pickImage(
        source: ImageSource.camera,
        maxWidth: 1280,
        imageQuality: 70,
      );
      if (x != null && mounted) {
        final watermarked = await _applyWatermark(x.path);
        if (watermarked != null && mounted) {
          setState(() => _foto = XFile(watermarked));
        }
      }
    } catch (_) {
      // kamera dibatalkan / gagal dibuka: abaikan
    }
  }

  /// Tambahkan watermark (nama site, nama pos, koordinat, jam) ke foto bukti.
  Future<String?> _applyWatermark(String inputPath) async {
    try {
      final bytes = await File(inputPath).readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return null;

      final now = DateTime.now();
      final timeText = DateFormat('dd/MM/yyyy HH:mm:ss').format(now);
      final siteText = 'Site: ${widget.scan.siteName ?? '-'}';
      final postText = 'Pos: ${widget.scan.postName}';
      final coordText = (widget.scan.latitude != null &&
              widget.scan.longitude != null)
          ? '${widget.scan.latitude!.toStringAsFixed(6)}, ${widget.scan.longitude!.toStringAsFixed(6)}'
          : '';

      final image = decoded.convert(numChannels: 4);
      final font = img.arial14;
      const margin = 8;
      final lineHeight = (font.characters[0x41]?.height ?? 14) + 4;

      // Kotak semi-transparan hitam di kanan bawah.
      final lines = [siteText, postText, coordText, timeText];
      final maxWidth = lines
          .map(_measureText)
          .reduce((a, b) => a > b ? a : b);
      final boxW = maxWidth + margin * 2;
      final boxH = lineHeight * lines.length + margin * 2;
      final boxX = image.width - boxW - margin;
      final boxY = image.height - boxH - margin;

      img.fillRect(
        image,
        x1: boxX,
        y1: boxY,
        x2: boxX + boxW,
        y2: boxY + boxH,
        color: img.ColorRgba8(0, 0, 0, 150),
        radius: 6,
      );

      var y = boxY + margin;
      for (final line in lines) {
        img.drawString(
          image,
          line,
          font: font,
          x: boxX + margin,
          y: y,
          color: img.ColorRgba8(255, 255, 255, 255),
        );
        y += lineHeight;
      }

      final out = File(
        '${inputPath}_wm.jpg',
      );
      await out.writeAsBytes(img.encodeJpg(image, quality: 85));
      return out.path;
    } catch (_) {
      return null;
    }
  }

  /// Lebar teks (piksel) memakai font bitmap arial14.
  int _measureText(String text) {
    final font = img.arial14;
    var width = 0;
    for (final c in text.codeUnits) {
      width += font.characterXAdvance(String.fromCharCode(c));
    }
    return width;
  }

  void _onToggleChecklist(_ChecklistItem item, bool? value) {
    setState(() {
      item.ok = value ?? true;
      // Jika ada item yang diceklis bermasalah → otomatis jadi "temuan".
      if (!item.ok && _kondisi == 'aman') _kondisi = 'temuan';
    });
  }

  Future<void> _submit() async {
    final catatan = _catatanCtrl.text.trim();
    if (_kondisi != 'aman' && catatan.isEmpty) {
      setState(
          () => _error = 'Catatan wajib diisi jika kondisi bukan "Aman".');
      return;
    }
    if (_foto == null) {
      setState(() => _error = 'Foto bukti wajib diambil.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      String? fotoUrl;
      if (_foto != null) {
        fotoUrl = await _api.uploadFoto(_foto!.path);
      }
      await _api.submitReport(
        scanLogId: widget.scan.scanLogId,
        kondisi: _kondisi,
        checklist: _checklist.map((c) => {'item': c.item, 'ok': c.ok}).toList(),
        catatan: catatan.isEmpty ? null : catatan,
        fotoUrl: fotoUrl,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Laporan patroli terkirim'),
          backgroundColor: AppColors.success,
        ),
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scan = widget.scan;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Laporan Patroli'),
        automaticallyImplyLeading: false,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildSuccessBanner(scan),
            const SizedBox(height: 20),
            _buildKondisiSelector(),
            const SizedBox(height: 20),
            _buildChecklist(),
            const SizedBox(height: 20),
            _buildCatatan(),
            const SizedBox(height: 20),
            _buildFoto(),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: AppColors.danger.withValues(alpha: 0.5)),
                ),
                child: Text(_error!,
                    style: const TextStyle(
                        color: AppColors.danger, fontWeight: FontWeight.w600),
                    textAlign: TextAlign.center),
              ),
            ],
            const SizedBox(height: 24),
            BrutalButton(
              onPressed: _submitting ? null : _submit,
              child: _submitting
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.5, color: Colors.black),
                    )
                  : const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.send, size: 20),
                        SizedBox(width: 8),
                        Text('KIRIM LAPORAN'),
                      ],
                    ),
            ),
            TextButton(
              onPressed:
                  _submitting ? null : () => Navigator.of(context).pop(false),
              child: const Text('Lewati (isi laporan nanti)'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSuccessBanner(ScanResult scan) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.success.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.success.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          const Icon(Icons.check_circle, color: AppColors.success, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Scan berhasil dicatat',
                    style: TextStyle(
                        color: AppColors.success,
                        fontWeight: FontWeight.bold)),
                Text(scan.postName,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
                Text(
                  'Jarak ke pos: ${scan.distanceM.toStringAsFixed(0)} m'
                  '${scan.alreadyScanned ? ' • sudah dipatroli shift ini' : ''}',
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKondisiSelector() {
    const options = [
      ('aman', 'Aman', Icons.check_circle_outline, AppColors.success),
      ('temuan', 'Temuan', Icons.warning_amber_outlined, AppColors.warning),
      ('darurat', 'Darurat', Icons.report_outlined, AppColors.danger),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('KONDISI AREA *',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final (value, label, icon, color) in options)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() => _kondisi = value),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        color: _kondisi == value
                            ? color.withValues(alpha: 0.12)
                            : AppColors.sidebar,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _kondisi == value
                              ? color
                              : AppColors.border,
                          width: _kondisi == value ? 2 : 1,
                        ),
                      ),
                      child: Column(
                        children: [
                          Icon(icon,
                              color: _kondisi == value
                                  ? color
                                  : AppColors.textMuted),
                          const SizedBox(height: 4),
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: _kondisi == value
                                  ? color
                                  : AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildChecklist() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('CHECKLIST PEMERIKSAAN',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        const SizedBox(height: 4),
        const Text('Hilangkan centang jika ada masalah',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
        Card(
          margin: const EdgeInsets.only(top: 8),
          child: Column(
            children: [
              for (final item in _checklist)
                CheckboxListTile(
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(item.item, style: const TextStyle(fontSize: 14)),
                  value: item.ok,
                  onChanged:
                      _submitting ? null : (v) => _onToggleChecklist(item, v),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCatatan() {
    final wajib = _kondisi != 'aman';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('CATATAN ${wajib ? '*' : '(opsional)'}',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        const SizedBox(height: 8),
        TextField(
          controller: _catatanCtrl,
          enabled: !_submitting,
          maxLines: 3,
          maxLength: 500,
          decoration: InputDecoration(
            hintText: wajib
                ? 'Jelaskan temuan/kejadian di pos ini...'
                : 'Catatan tambahan (jika ada)...',
          ),
        ),
      ],
    );
  }

  Widget _buildFoto() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('FOTO BUKTI *',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        const SizedBox(height: 8),
        if (_foto != null)
          Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.file(
                  File(_foto!.path),
                  height: 180,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: IconButton.filled(
                  style: IconButton.styleFrom(backgroundColor: Colors.black54),
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed:
                      _submitting ? null : () => setState(() => _foto = null),
                ),
              ),
            ],
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _submitting ? null : _ambilFoto,
          icon: const Icon(Icons.photo_camera),
          label: Text(_foto == null ? 'Ambil Foto' : 'Ambil Ulang Foto'),
        ),
      ],
    );
  }
}
