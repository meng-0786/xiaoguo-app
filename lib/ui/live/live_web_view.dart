import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../app_language.dart';

/// 糖心直播 App 侧支持的第一步：通用的 WebView 直播页。
///
/// 由模块/直播入口传入真实直播 URL；WebView 直接加载站点的 LiveSDK 页面，
/// 不携带额外 token、不注入脚本。当前仅提供页面能力，尚未接模块接口和入口。
class LiveWebViewPage extends StatefulWidget {
  const LiveWebViewPage({super.key, required this.url, this.title = ''});

  final String url;
  final String title;

  @override
  State<LiveWebViewPage> createState() => _LiveWebViewPageState();
}

class _LiveWebViewPageState extends State<LiveWebViewPage> {
  late final WebViewController _controller;
  bool _loading = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _loading = true);
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            if (!mounted || error.isForMainFrame == false) return;
            setState(() {
              _loading = false;
              _error = error.description;
            });
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.url));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: SafeArea(
      child: Stack(
        children: [
          WebViewWidget(controller: _controller),
          if (_loading) const Center(child: CircularProgressIndicator()),
          if (_error.isNotEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tr('直播页面加载失败：{0}', [_error]),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () {
                        setState(() => _error = '');
                        _controller.reload();
                      },
                      child: Text(tr('重试')),
                    ),
                  ],
                ),
              ),
            ),
          Positioned(
            top: 8,
            left: 8,
            child: Material(
              color: Colors.black54,
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: tr('返回'),
                color: Colors.white,
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
          if (widget.title.isNotEmpty)
            Positioned(
              top: 12,
              left: 64,
              right: 64,
              child: IgnorePointer(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
