import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../app_device.dart';
import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../models.dart';

/// 模块直接给出直播页地址时的通用 WebView 直播页。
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
    unawaited(AppDevice.setPlayerOrientation(PlayerOrientation.auto));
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
      );
    _allowMediaAutoplay();
    unawaited(_controller.loadRequest(Uri.parse(widget.url)));
  }

  void _allowMediaAutoplay() {
    final platform = _controller.platform;
    if (platform is AndroidWebViewController) {
      unawaited(platform.setMediaPlaybackRequiresUserGesture(false));
    }
  }

  @override
  void dispose() {
    unawaited(AppDevice.releaseOrientation());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LiveScaffold(
    title: widget.title,
    error: _error,
    onRetry: _error.isEmpty
        ? null
        : () {
            setState(() {
              _error = '';
              _loading = true;
            });
            unawaited(_controller.reload());
          },
    loading: _loading,
    child: WebViewWidget(controller: _controller),
  );
}

/// 糖心直播（LiveSDK）宿主页：本地 HTTP 页面加载官方 LiveSDK，
/// 登录断言通过模块 `liveAssertion(runtimeOrigin)` 实时获取。
class LiveRoomPage extends StatefulWidget {
  const LiveRoomPage({
    super.key,
    required this.repository,
    required this.source,
    required this.drama,
    required this.room,
  });

  final AppRepository repository;
  final String source;
  final Drama drama;
  final SourceLiveRoom room;

  @override
  State<LiveRoomPage> createState() => _LiveRoomPageState();
}

class _LiveRoomPageState extends State<LiveRoomPage> {
  @override
  void initState() {
    super.initState();
    unawaited(AppDevice.setPlayerOrientation(PlayerOrientation.auto));
  }

  @override
  void dispose() {
    unawaited(AppDevice.releaseOrientation());
    super.dispose();
  }

  String get _title {
    final roomTitle = widget.room.title.trim();
    return roomTitle.isEmpty ? widget.drama.title : roomTitle;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.room.hasUrl) {
      return LiveWebViewPage(url: widget.room.url, title: _title);
    }
    return _LiveSdkView(
      repository: widget.repository,
      source: widget.source,
      drama: widget.drama,
      room: widget.room,
      title: _title,
    );
  }
}

class _LiveSdkView extends StatefulWidget {
  const _LiveSdkView({
    required this.repository,
    required this.source,
    required this.drama,
    required this.room,
    required this.title,
  });

  final AppRepository repository;
  final String source;
  final Drama drama;
  final SourceLiveRoom room;
  final String title;

  @override
  State<_LiveSdkView> createState() => _LiveSdkViewState();
}

class _LiveSdkViewState extends State<_LiveSdkView> {
  late final WebViewController _controller;
  HttpServer? _server;
  bool _loading = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..addJavaScriptChannel('GuoLive', onMessageReceived: _onMessage)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (mounted && _error.isEmpty) setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            if (!mounted || error.isForMainFrame == false) return;
            setState(() {
              _loading = false;
              _error = error.description;
            });
          },
        ),
      );
    final platform = _controller.platform;
    if (platform is AndroidWebViewController) {
      unawaited(platform.setMediaPlaybackRequiresUserGesture(false));
    }
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final template = await rootBundle.loadString('assets/live/live_host.html');
      final config = jsonEncode({
        'appId': widget.room.appId,
        'hostUid': widget.room.hostUid,
        'debuggable': widget.room.debuggable,
        'roomId': widget.room.roomId,
        'title': widget.title,
      }).replaceAll('<', '\\u003c');
      final body = template.replaceFirst('/*__LIVE_CONFIG__*/{}', config);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (!mounted) {
        await server.close(force: true);
        return;
      }
      _server = server;
      unawaited(_serve(server, body));
      await _controller.loadRequest(
        Uri.parse('http://127.0.0.1:${server.port}/live-host.html'),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _friendlyError(error);
      });
    }
  }

  Future<void> _serve(HttpServer server, String body) async {
    try {
      await for (final request in server) {
        final path = request.uri.path;
        if (path == '/' || path == '/live-host.html') {
          request.response.headers.contentType = ContentType(
            'text',
            'html',
            charset: 'utf-8',
          );
          request.response.headers.set('Cache-Control', 'no-store');
          request.response.write(body);
        } else if (path == '/favicon.ico') {
          request.response.statusCode = HttpStatus.noContent;
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      }
    } catch (_) {
      // 页面销毁时关闭本地服务会打断 await for，正常忽略。
    }
  }

  String _friendlyError(Object error) {
    final text = error.toString();
    if (text.startsWith('AppFailure: ')) return text.substring(12);
    if (text.startsWith('Exception: ')) return text.substring(11);
    return text;
  }

  void _onMessage(dynamic raw) {
    if (!mounted) return;
    Map<String, dynamic> message;
    try {
      final decoded = jsonDecode(raw is String ? raw : raw.toString());
      if (decoded is! Map) return;
      message = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return;
    }
    switch (message['type']) {
      case 'assertion':
        unawaited(
          _replyAssertion(
            message['id'],
            message['runtimeOrigin'] as String? ?? '',
          ),
        );
      case 'ready':
        if (mounted) {
          setState(() {
            _loading = false;
            _error = '';
          });
        }
      case 'error':
        final text = message['message'] as String? ?? '';
        if (mounted) {
          setState(() {
            _loading = false;
            _error = text.trim().isEmpty ? tr('直播加载失败') : text.trim();
          });
        }
    }
  }

  Future<void> _replyAssertion(Object? id, String runtimeOrigin) async {
    try {
      final assertion = await widget.repository.sourceLiveAssertion(
        widget.source,
        runtimeOrigin,
      );
      if (!assertion.valid) throw AppFailure(tr('直播登录凭证无效'));
      await _controller.runJavaScript(
        'window.__guoLiveAssertion(${jsonEncode(id)}, '
        '${jsonEncode({
          'appId': assertion.appId,
          'assertion': assertion.assertion,
          'expiresIn': assertion.expiresIn,
        })})',
      );
    } catch (error) {
      try {
        await _controller.runJavaScript(
          'window.__guoLiveAssertion(${jsonEncode(id)}, null, '
          '${jsonEncode(_friendlyError(error))})',
        );
      } catch (_) {}
    }
  }

  void _retry() {
    setState(() {
      _error = '';
      _loading = true;
    });
    unawaited(_controller.reload());
  }

  @override
  void dispose() {
    try {
      _controller
          .runJavaScript('window.__guoLiveDestroy && window.__guoLiveDestroy()')
          .catchError((Object _) {});
    } catch (_) {}
    final server = _server;
    _server = null;
    if (server != null) unawaited(server.close(force: true));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LiveScaffold(
    title: widget.title,
    error: _error,
    onRetry: _retry,
    loading: _loading,
    child: WebViewWidget(controller: _controller),
  );
}

/// 直播页统一外壳：全屏黑色、覆盖底栏/搜索钮，左上角返回。
class LiveScaffold extends StatelessWidget {
  const LiveScaffold({
    super.key,
    required this.title,
    required this.error,
    required this.onRetry,
    required this.loading,
    required this.child,
  });

  final String title;
  final String error;
  final VoidCallback? onRetry;
  final bool loading;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          child,
          if (loading)
            const Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
            ),
          if (error.isNotEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tr('直播加载失败：{0}', [error]),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                    ),
                    if (onRetry != null) ...[
                      const SizedBox(height: 14),
                      FilledButton(
                        onPressed: onRetry,
                        child: Text(tr('重试')),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          Positioned(
            top: top + 6,
            left: 8,
            child: Material(
              color: Colors.black54,
              shape: const CircleBorder(),
              child: IconButton(
                key: const ValueKey('live-back'),
                tooltip: tr('返回'),
                color: Colors.white,
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
          if (title.isNotEmpty)
            Positioned(
              top: top + 16,
              left: 60,
              right: 60,
              child: IgnorePointer(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    shadows: [Shadow(blurRadius: 6, color: Colors.black87)],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
