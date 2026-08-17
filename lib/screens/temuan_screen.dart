import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api_service.dart';
import '../theme.dart';

class TemuanScreen extends StatefulWidget {
  final String? siteId;
  final double? lat;
  final double? lng;

  const TemuanScreen({super.key, this.siteId, this.lat, this.lng});

  @override
  State<TemuanScreen> createState() => _TemuanScreenState();
}

class _TemuanScreenState extends State<TemuanScreen> {
  final _descCtl = TextEditingController();
  String _category = 'general';
  bool _loading = false;
  File? _photo;
  String? _error;
  String? _success;

  final _categories = ['general', 'security', 'cleanliness', 'damage', 'other'];
  final _catLabels = {'general': 'Umum', 'security': 'Keamanan', 'cleanliness': 'Kebersihan', 'damage': 'Kerusakan', 'other': 'Lainnya'};

  Future<void> _pickPhoto() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.camera, maxWidth: 1024);
    if (picked != null) setState(() => _photo = File(picked.path));
  }

  Future<void> _pickGallery() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.gallery, maxWidth: 1024);
    if (picked != null) setState(() => _photo = File(picked.path));
  }

  Future<void> _submit() async {
    if (_descCtl.text.trim().isEmpty) {
      setState(() => _error = 'Deskripsi wajib diisi');
      return;
    }
    setState(() { _loading = true; _error = null; _success = null; });
    try {
      final result = await ApiService.instance.createFinding(
        siteId: widget.siteId,
        lat: widget.lat,
        lng: widget.lng,
        category: _category,
        description: _descCtl.text.trim(),
      );
      final findingId = result['id']?.toString() ?? '';

      if (_photo != null) {
        await ApiService.instance.uploadFindingPhoto(findingId, _photo!.path);
      }

      setState(() { _loading = false; _success = 'Laporan berhasil dikirim!'; });

      // Cek apakah WhatsApp terinstall
      final waInstalled = await canLaunchUrl(Uri.parse('whatsapp://send?text=test'));
      if (!mounted) return;

      if (waInstalled) {
        final share = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: AppColors.card,
            title: const Text('Share ke WhatsApp?'),
            content: const Text('Temuan berhasil disimpan. Apakah ingin membagikannya ke WhatsApp?'),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Tidak')),
              TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Ya, Share')),
            ],
          ),
        );
        if (share == true) {
          final waUrl = await ApiService.instance.getFindingWhatsAppUrl(findingId);
          if (await canLaunchUrl(Uri.parse(waUrl))) {
            await launchUrl(Uri.parse(waUrl), mode: LaunchMode.externalApplication);
          }
        }
      }

      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() { _loading = false; _error = e.toString().replaceFirst('Exception: ', ''); });
    }
  }

  @override
  void dispose() {
    _descCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0F1C),
      appBar: AppBar(title: const Text('LAPOR TEMUAN')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null)
              Container(
                padding: const EdgeInsets.all(12), margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.red.withValues(alpha: 0.5))),
                child: Text(_error!, style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
              ),
            if (_success != null)
              Container(
                padding: const EdgeInsets.all(12), margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(color: Colors.green.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.green.withValues(alpha: 0.5))),
                child: Text(_success!, style: const TextStyle(color: Colors.green, fontWeight: FontWeight.w600)),
              ),
            const Text('Kategori', style: TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: _categories.map((k) => ChoiceChip(
              label: Text(_catLabels[k] ?? k, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _category == k ? Colors.black : AppColors.textPrimary)),
              selected: _category == k,
              selectedColor: AppColors.primary,
              backgroundColor: AppColors.card,
              side: const BorderSide(color: AppColors.border),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              onSelected: (_) => setState(() => _category = k),
            )).toList()),
            const SizedBox(height: 16),
            const Text('Deskripsi', style: TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(height: 8),
            TextFormField(
              controller: _descCtl, maxLines: 5,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Jelaskan temuan yang ditemukan...', hintStyle: const TextStyle(color: AppColors.textMuted),
                filled: true, fillColor: AppColors.card,
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.border)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.primary)),
              ),
            ),
            const SizedBox(height: 16),
            const Text('Foto (opsional)', style: TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: OutlinedButton.icon(icon: const Icon(Icons.camera_alt, size: 18), label: const Text('Kamera'), onPressed: _pickPhoto)),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(icon: const Icon(Icons.photo_library, size: 18), label: const Text('Galeri'), onPressed: _pickGallery)),
            ]),
            if (_photo != null) ...[
              const SizedBox(height: 12),
              ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.file(_photo!, height: 200, width: double.infinity, fit: BoxFit.cover)),
            ],
            const SizedBox(height: 24),
            SizedBox(height: 54, child: ElevatedButton.icon(
              onPressed: _loading ? null : _submit,
              icon: _loading ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : const Icon(Icons.send),
              label: Text(_loading ? 'Mengirim...' : 'KIRIM LAPORAN'),
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            )),
          ],
        ),
      ),
    );
  }
}
