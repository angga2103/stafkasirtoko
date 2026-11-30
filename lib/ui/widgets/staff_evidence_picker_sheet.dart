import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/services/staff_evidence_photo_service.dart';
import '../../core/theme/app_theme.dart';

class StaffEvidencePickerHelper {
  /// Lets Staff take a photo with the device camera or pick one from Gallery/Files,
  /// compresses it deterministically, computes its SHA-256 hash, and saves it locally
  /// so it can be uploaded reliably even across connection drops.
  static Future<StaffProcessedEvidence?> pickOrCapture(
    BuildContext context, {
    String prefix = 'staff_ev',
    String title = 'Lampirkan Foto Bukti',
  }) async {
    final source = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Colors.blue.shade50,
                  child: const Icon(Icons.camera_alt_rounded, color: AppTheme.accentBlue),
                ),
                title: const Text('Ambil Foto dari Kamera'),
                subtitle: const Text('Otomatis dikompres & diberi hash SHA-256'),
                onTap: () => Navigator.pop(ctx, 'camera'),
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: AppTheme.primaryGreenSoft,
                  child: Icon(Icons.photo_library_rounded, color: AppTheme.primaryGreen),
                ),
                title: const Text('Pilih dari Galeri'),
                subtitle: const Text('Pilih foto JPG / PNG dari perangkat'),
                onTap: () => Navigator.pop(ctx, 'gallery'),
              ),
            ],
          ),
        ),
      ),
    );
    if (source == null || !context.mounted) return null;

    String? rawPath;
    if (source == 'gallery') {
      final picked = await FilePicker.pickFile(type: FileType.image);
      rawPath = picked?.path;
    } else if (source == 'camera') {
      rawPath = await Navigator.push<String>(
        context,
        MaterialPageRoute(builder: (_) => const StaffCameraCaptureScreen()),
      );
    }
    if (rawPath == null || rawPath.isEmpty) return null;
    return StaffEvidencePhotoService.compressAndSaveFile(
      sourcePath: rawPath,
      prefix: prefix,
    );
  }
}

class StaffCameraCaptureScreen extends StatefulWidget {
  const StaffCameraCaptureScreen({super.key});

  @override
  State<StaffCameraCaptureScreen> createState() => _StaffCameraCaptureScreenState();
}

class _StaffCameraCaptureScreenState extends State<StaffCameraCaptureScreen> {
  CameraController? _controller;
  List<CameraDescription> _cameras = [];
  int _selectedIdx = 0;
  bool _ready = false;
  bool _capturing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        if (mounted) setState(() => _error = 'Kamera tidak tersedia pada perangkat.');
        return;
      }
      await _startController(_cameras[_selectedIdx]);
    } catch (e) {
      if (mounted) setState(() => _error = 'Gagal membuka kamera: $e');
    }
  }

  Future<void> _startController(CameraDescription cam) async {
    await _controller?.dispose();
    final ctrl = CameraController(cam, ResolutionPreset.medium, enableAudio: false);
    _controller = ctrl;
    try {
      await ctrl.initialize();
      if (mounted) setState(() => _ready = true);
    } catch (e) {
      if (mounted) setState(() => _error = 'Kamera tidak dapat dimulai: $e');
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _capture() async {
    if (_capturing || _controller == null || !_controller!.value.isInitialized) return;
    setState(() => _capturing = true);
    try {
      final file = await _controller!.takePicture();
      if (!mounted) return;
      Navigator.pop(context, file.path);
    } catch (e) {
      if (mounted) {
        setState(() => _capturing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal mengambil foto: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Ambil Foto Bukti'),
        actions: [
          if (_cameras.length > 1)
            IconButton(
              icon: const Icon(Icons.cameraswitch_rounded),
              onPressed: () async {
                setState(() {
                  _ready = false;
                  _selectedIdx = (_selectedIdx + 1) % _cameras.length;
                });
                await _startController(_cameras[_selectedIdx]);
              },
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: _error != null
                    ? Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(_error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white)),
                      )
                    : !_ready || _controller == null
                        ? const CircularProgressIndicator(color: Colors.white)
                        : CameraPreview(_controller!),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _ready && !_capturing ? _capture : null,
                  icon: const Icon(Icons.camera_alt_rounded),
                  label: Text(_capturing ? 'Memproses...' : 'Ambil Foto'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
