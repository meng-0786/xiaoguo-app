import 'dart:async';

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
Future<String?> scanSourceQrText(
  BuildContext context, {
  Future<List<String>> Function()? tvDeviceSearch,
}) async {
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
    // rootNavigator: 扫码页要盖住 AppShell 的底部导航（X 的扫码页没有底栏）。
    return Navigator.of(context, rootNavigator: true).push<String>(
      MaterialPageRoute(
        builder: (_) => _QrCameraPage(tvDeviceSearch: tvDeviceSearch),
      ),
    );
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
  const _QrCameraPage({this.tvDeviceSearch});
  final Future<List<String>> Function()? tvDeviceSearch;

  @override
  State<_QrCameraPage> createState() => _QrCameraPageState();
}

class _QrCameraPageState extends State<_QrCameraPage> {
  late final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _returned = false;
  bool _torching = false;
  bool _searchingTv = false;
  String _tvStatus = '';

  bool get _tvMode => widget.tvDeviceSearch != null;

  @override
  void initState() {
    super.initState();
    if (_tvMode) unawaited(_refreshTv());
  }

  Future<void> _refreshTv() async {
    final search = widget.tvDeviceSearch;
    if (search == null || _searchingTv) return;
    setState(() {
      _searchingTv = true;
      _tvStatus = tr('正在搜索同 Wi-Fi 电视…');
    });
    try {
      final names = await search();
      if (!mounted) return;
      setState(() {
        _searchingTv = false;
        _tvStatus = names.isEmpty
            ? tr('暂未发现可配对电视，请对准电视二维码')
            : tr('已发现 {0} 台：{1}', [names.length, names.join('、')]);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _searchingTv = false;
        _tvStatus = tr('搜索失败，请确认和电视在同一个 Wi-Fi');
      });
    }
  }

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

  Future<void> _pickFromGallery() async {
    if (_returned) return;
    _returned = true;
    final text = await _scanQrFromGallery(context);
    if (!mounted) return;
    if (text != null) {
      Navigator.of(context).pop(text);
      return;
    }
    _returned = false;
  }

  Future<void> _toggleTorch() async {
    try {
      await _controller.toggleTorch();
      if (mounted) setState(() => _torching = !_torching);
    } catch (_) {}
  }

  String _errorText(MobileScannerException error) {
    return switch (error.errorCode) {
      MobileScannerErrorCode.permissionDenied => tr('相机权限未开启，请在系统设置中允许相机权限'),
      MobileScannerErrorCode.unsupported => tr('当前设备不支持相机扫码'),
      _ => tr('相机不可用，请改用相册选择二维码图片'),
    };
  }

  Widget _roundButton({
    required Widget child,
    required VoidCallback onTap,
    String? tooltip,
  }) {
    final button = Material(
      color: Colors.black.withValues(alpha: 0.58),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(width: 48, height: 48, child: Center(child: child)),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }

  Widget _galleryButton() => _roundButton(
    onTap: _pickFromGallery,
    tooltip: null,
    child: Text(
      tr('相册'),
      style: const TextStyle(
        color: Colors.white,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _corner({
    required Alignment alignment,
    required BorderRadius radius,
    required Border border,
  }) => Align(
    alignment: alignment,
    child: Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(border: border, borderRadius: radius),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      backgroundColor: Colors.black,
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
          // 顶部：关闭 / 相册 / 手动（HGhubX 扫码页布局）
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(
                  children: [
                    _roundButton(
                      tooltip: tr('关闭'),
                      onTap: () => Navigator.of(context).pop(),
                      child: const Icon(
                        Icons.close_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                    const Spacer(),
                    _galleryButton(),
                  ],
                ),
              ),
            ),
          ),
          // 四角取景框 + 横向扫描线
          IgnorePointer(
            child: Center(
              child: SizedBox(
                width: 260,
                height: 260,
                child: Stack(
                  children: [
                    _corner(
                      alignment: Alignment.topLeft,
                      radius: const BorderRadius.only(
                        topLeft: Radius.circular(14),
                      ),
                      border: const Border(
                        top: BorderSide(color: Colors.white, width: 4),
                        left: BorderSide(color: Colors.white, width: 4),
                      ),
                    ),
                    _corner(
                      alignment: Alignment.topRight,
                      radius: const BorderRadius.only(
                        topRight: Radius.circular(14),
                      ),
                      border: const Border(
                        top: BorderSide(color: Colors.white, width: 4),
                        right: BorderSide(color: Colors.white, width: 4),
                      ),
                    ),
                    _corner(
                      alignment: Alignment.bottomLeft,
                      radius: const BorderRadius.only(
                        bottomLeft: Radius.circular(14),
                      ),
                      border: const Border(
                        bottom: BorderSide(color: Colors.white, width: 4),
                        left: BorderSide(color: Colors.white, width: 4),
                      ),
                    ),
                    _corner(
                      alignment: Alignment.bottomRight,
                      radius: const BorderRadius.only(
                        bottomRight: Radius.circular(14),
                      ),
                      border: const Border(
                        bottom: BorderSide(color: Colors.white, width: 4),
                        right: BorderSide(color: Colors.white, width: 4),
                      ),
                    ),
                    Align(
                      alignment: Alignment.center,
                      child: Container(
                        height: 1.5,
                        margin: const EdgeInsets.symmetric(horizontal: 14),
                        color: Colors.white.withValues(alpha: 0.9),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // 底部说明面板
          Positioned(
            left: 16,
            right: 16,
            bottom: 16 + bottomInset,
            child: Container(
              padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.58),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _tvMode ? tr('同局域网电视') : tr('扫描二维码'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _tvMode ? _tvStatus : tr('将二维码放入框内，识别后会自动登录'),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.86),
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_tvMode)
                    IconButton(
                      key: const ValueKey('qr-tv-refresh'),
                      tooltip: tr('刷新搜索'),
                      onPressed: _searchingTv ? null : _refreshTv,
                      icon: _searchingTv
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(
                              Icons.refresh_rounded,
                              color: Colors.white,
                            ),
                    )
                  else
                    IconButton(
                      tooltip: tr('相机补光'),
                      onPressed: _toggleTorch,
                      icon: Icon(
                        _torching
                            ? Icons.flashlight_on_rounded
                            : Icons.flashlight_off_rounded,
                        color: Colors.white,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
