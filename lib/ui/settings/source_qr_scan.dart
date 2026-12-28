import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../app_language.dart';

/// 只从二维码结果里取文本；忽略空码、二进制码和空内容。
String? decodedQrText(Iterable<Barcode> barcodes) {
  for (final barcode in barcodes) {
    final text = (barcode.rawValue ?? barcode.displayValue)?.trim() ?? '';
    if (text.isNotEmpty) return text;
  }
  return null;
}

/// 让用户二选一：相机扫码或从相册选一张二维码图片。返回 null 表示取消，
/// 不修改原有输入。图片和解码文本只在本机内存中流转，不上传也不写日志。
Future<String?> scanSourceQrText(BuildContext context) async {
  final choice = await showModalBottomSheet<_QrSource>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const ValueKey('qr-source-camera'),
            leading: const Icon(Icons.camera_alt_rounded),
            title: Text(tr('相机扫码')),
            subtitle: Text(tr('打开相机，对准二维码')),
            onTap: () => Navigator.pop(sheet, _QrSource.camera),
          ),
          ListTile(
            key: const ValueKey('qr-source-gallery'),
            leading: const Icon(Icons.photo_library_rounded),
            title: Text(tr('从相册选择二维码图片')),
            subtitle: Text(tr('只在本机解码，不会保存或上传图片')),
            onTap: () => Navigator.pop(sheet, _QrSource.gallery),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return null;
  if (choice == _QrSource.camera) {
    return Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const _QrCameraPage()));
  }
  return _scanQrFromGallery(context);
}

enum _QrSource { camera, gallery }

Future<String?> _scanQrFromGallery(BuildContext context) async {
  PlatformFile? picked;
  try {
    picked = await FilePicker.pickFile(type: FileType.image);
  } catch (_) {
    if (context.mounted) _showNoResult(context, tr('无法打开相册，请检查存储权限后重试'));
    return null;
  }
  final path = picked?.path ?? '';
  if (path.isEmpty) {
    if (picked != null && context.mounted) {
      _showNoResult(context, tr('无法读取所选图片，请重新选择'));
    }
    return null;
  }
  final controller = MobileScannerController(
    autoStart: false,
    formats: const [BarcodeFormat.qrCode],
  );
  try {
    final capture = await controller.analyzeImage(
      path,
      formats: const [BarcodeFormat.qrCode],
    );
    final text = decodedQrText(capture?.barcodes ?? const []);
    if (text == null && context.mounted) {
      _showNoResult(context, tr('未在图片中识别到二维码'));
    }
    return text;
  } catch (_) {
    if (context.mounted) _showNoResult(context, tr('图片识别失败，请换一张清晰的二维码图片'));
    return null;
  } finally {
    await controller.dispose();
  }
}

void _showNoResult(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(message)));
}

class _QrCameraPage extends StatefulWidget {
  const _QrCameraPage();

  @override
  State<_QrCameraPage> createState() => _QrCameraPageState();
}

class _QrCameraPageState extends State<_QrCameraPage> {
  late final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _returned = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _detected(BarcodeCapture capture) {
    if (_returned) return;
    final text = decodedQrText(capture.barcodes);
    if (text == null) return;
    _returned = true;
    Navigator.of(context).pop(text);
  }

  String _errorText(MobileScannerException error) {
    return switch (error.errorCode) {
      MobileScannerErrorCode.permissionDenied => tr('相机权限未开启，请在系统设置中允许相机权限'),
      MobileScannerErrorCode.unsupported => tr('当前设备不支持相机扫码'),
      _ => tr('相机不可用，请改用从相册选择二维码图片'),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(tr('扫码填入')),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _detected,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Text(
                  _errorText(error),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: Center(
              child: Container(
                width: 232,
                height: 232,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white, width: 3),
                ),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 44,
            child: Text(
              tr('将二维码放入框内，识别后会自动填入'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
