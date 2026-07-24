import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models.dart';
import '../services/api_service.dart';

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
  static const List<String> _defaultChecklist = [
    'Penerangan/lampu normal',
    'Pintu, jendela & pagar aman',
    'Tidak ada kebocoran/kerusakan',
    'Peralatan & APAR kondisi baik',
    'Tidak ada orang/barang mencurigakan',
    'Area bersih & rapi',
  ];

  final ApiService _api = ApiService.instance;
  final TextEditingController _catatanCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  late final List<_ChecklistItem> _checklist =
      _defaultChecklist.map((e) => _ChecklistItem(e)).toList();

  String _kondisi = 'aman';
  XFile? _foto;
  bool _submitting = false;
  String? _error;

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
      if (x != null && mounted) setState(() => _foto = x);
    } catch (_) {
      // kamera dibatalkan / gagal dibuka: abaikan
    }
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
          backgroundColor: Colors.green,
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
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: Text(_error!,
                    style: TextStyle(color: Colors.red.shade800),
                    textAlign: TextAlign.center),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _submitting ? null : _submit,
              icon: _submitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.send),
              label: Text(_submitting ? 'Mengirim...' : 'KIRIM LAPORAN'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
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
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.green.shade300),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle, color: Colors.green.shade700, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Scan berhasil dicatat',
                    style: TextStyle(
                        color: Colors.green.shade800,
                        fontWeight: FontWeight.bold)),
                Text(scan.postName,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
                Text(
                  'Jarak ke pos: ${scan.distanceM.toStringAsFixed(0)} m'
                  '${scan.alreadyScanned ? ' • sudah dipatroli shift ini' : ''}',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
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
      ('aman', 'Aman', Icons.check_circle_outline, Colors.green),
      ('temuan', 'Temuan', Icons.warning_amber_outlined, Colors.orange),
      ('darurat', 'Darurat', Icons.report_outlined, Colors.red),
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
                            : Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _kondisi == value
                              ? color
                              : Colors.grey.shade300,
                          width: _kondisi == value ? 2 : 1,
                        ),
                      ),
                      child: Column(
                        children: [
                          Icon(icon,
                              color: _kondisi == value
                                  ? color
                                  : Colors.grey.shade500),
                          const SizedBox(height: 4),
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: _kondisi == value
                                  ? color
                                  : Colors.grey.shade600,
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
        Text('Hilangkan centang jika ada masalah',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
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
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ],
    );
  }

  Widget _buildFoto() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('FOTO BUKTI (opsional)',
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
