import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../app_language.dart';
import '../../local_store.dart';

/// Hanime1 的收藏页需要使用和登录完全相同的一份 WebView 会话。
/// 不再把 Cookie 复制给模块的独立网络层去猜账号状态或解析收藏 HTML；
/// 直接在已登录的 WebView 中打开站点自己的收藏页。
class HanimeWebFavoritesPage extends StatefulWidget {
  const HanimeWebFavoritesPage({
    super.key,
    required this.store,
    this.embedded = false,
  });

  final LocalStore store;
  final bool embedded;

  @override
  State<HanimeWebFavoritesPage> createState() => _HanimeWebFavoritesPageState();
}

class _HanimeWebFavoritesPageState extends State<HanimeWebFavoritesPage> {
  static const _knownOrigins = [
    'https://hanime1.me',
    'https://www.hanime123.one',
    'https://hanime123.one',
    'https://www.hanime1.me',
  ];
  static const _allowedHosts = ['hanime1.me', 'hanime123.one'];

  late final WebViewController _controller;
  late final List<String> _origins;
  var _originIndex = 0;
  var _checksOnPage = 0;
  var _resolved = false;
  var _loading = true;
  Timer? _timer;
  String _url = '';
  String _message = '';

  @override
  void initState() {
    super.initState();
    final prefs = widget.store.preferences;
    final savedOrigin = _normalizeOrigin(prefs.getString('hanime.web.origin'));
    final savedId = prefs.getString('hanime.web.userId') ?? '';
    _origins = [
      if (savedOrigin.isNotEmpty) savedOrigin,
      ..._knownOrigins,
    ].toSet().toList();
    final validId = RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(savedId);
    final initial = savedOrigin.isNotEmpty && validId
        ? '$savedOrigin/user/$savedId/saves?page=1'
        : '${_origins.first}/';
    if (savedOrigin.isNotEmpty && validId) {
      _resolved = true;
      _loading = false;
    } else {
      _message = tr('正在查找 Hanime1 登录状态…');
    }
    _url = initial;
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF000000))
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            _timer?.cancel();
            if (mounted) setState(() => _url = url);
          },
          onPageFinished: (url) {
            if (!mounted) return;
            _checksOnPage = 0;
            setState(() => _url = url);
            _scheduleInspect(url);
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            if (uri.scheme == 'about') return NavigationDecision.navigate;
            final host = uri.host.toLowerCase();
            final allowed =
                uri.scheme == 'https' &&
                _allowedHosts.any(
                  (domain) => host == domain || host.endsWith('.$domain'),
                );
            return allowed
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
        ),
      )
      ..loadRequest(Uri.parse(initial));
  }

  String _normalizeOrigin(String? raw) {
    final uri = Uri.tryParse((raw ?? '').trim());
    if (uri == null || uri.scheme != 'https') return '';
    final host = uri.host.toLowerCase();
    if (!_allowedHosts.any(
      (domain) => host == domain || host.endsWith('.$domain'),
    )) {
      return '';
    }
    return uri.origin;
  }

  void _scheduleInspect(String url) {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 650), () {
      if (mounted && _url == url) unawaited(_inspect(url));
    });
  }

  void _tryNextOrigin() {
    if (_originIndex + 1 >= _origins.length) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = tr('尚未检测到 Hanime1 登录，请先回账号管理完成网页登录');
      });
      return;
    }
    _originIndex++;
    _resolved = false;
    _timer?.cancel();
    if (mounted) {
      setState(() {
        _loading = true;
        _message = tr('正在查找 Hanime1 登录状态…');
      });
    }
    unawaited(_controller.loadRequest(Uri.parse('${_origins[_originIndex]}/')));
  }

  Future<void> _inspect(String url) async {
    if (!mounted || _url != url) return;
    if ((Uri.tryParse(url)?.path ?? '').contains('/saves')) {
      _timer?.cancel();
      if (mounted) {
        setState(() {
          _resolved = true;
          _loading = false;
          _message = '';
        });
      }
      return;
    }
    Map<String, Object?> data = const {};
    try {
      final raw = await _controller.runJavaScriptReturningResult(
        "(function(){try{"
        "var node=document.getElementById('user-modal-name');"
        "var name=node?String(node.innerText||node.textContent||node.value||node.getAttribute('data-name')||'').trim():'';"
        "var trigger=document.getElementById('user-modal-trigger');"
        "var triggerHref=trigger?(trigger.getAttribute('href')||''):'';"
        "var userId='';var match=/\\/user\\/(\\d+)/.exec(triggerHref);"
        "if(match)userId=match[1];"
        "if(!userId){var links=document.querySelectorAll('a[href*=\"/user/\"]');"
        "for(var i=0;i<links.length;i++){var m=/\\/user\\/(\\d+)(?:[\\/?#]|\$)/.exec(links[i].getAttribute('href')||'');if(m){userId=m[1];break;}}}"
        "var loggedIn=name!==''||(!!trigger&&/\\/user\\/\\d+/.test(triggerHref));"
        "return JSON.stringify({loggedIn:loggedIn,name:name,userId:userId,origin:location.origin,path:location.pathname||''});"
        "}catch(e){return JSON.stringify({});}})()",
      );
      var text = '$raw'.trim();
      if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
        try {
          text = (jsonDecode(text) as String).trim();
        } catch (_) {}
      }
      final decoded = jsonDecode(text);
      if (decoded is Map) data = Map<String, Object?>.from(decoded);
    } catch (_) {}
    if (!mounted || _url != url) return;
    final userName = '${data['name'] ?? ''}'.trim();
    final userId = '${data['userId'] ?? ''}'.trim();
    final loggedIn = data['loggedIn'] == true;
    final origin = _normalizeOrigin('${data['origin'] ?? ''}');
    final path = '${data['path'] ?? ''}';
    if (path.contains('/saves')) {
      if (userName.isNotEmpty) {
        await widget.store.preferences.setString('hanime.web.name', userName);
      }
      if (userId.isNotEmpty && origin.isNotEmpty) {
        await widget.store.preferences.setString('hanime.web.origin', origin);
        await widget.store.preferences.setString('hanime.web.userId', userId);
      }
      if (!mounted) return;
      setState(() {
        _resolved = true;
        _loading = false;
        _message = '';
      });
      return;
    }
    if (loggedIn && origin.isNotEmpty && userId.isNotEmpty) {
      try {
        await widget.store.preferences.setString('hanime.web.origin', origin);
        await widget.store.preferences.setString('hanime.web.userId', userId);
        if (userName.isNotEmpty) {
          await widget.store.preferences.setString('hanime.web.name', userName);
        }
      } catch (_) {}
      if (!mounted) return;
      _resolved = true;
      _timer?.cancel();
      setState(() {
        _loading = true;
        _message = tr('正在打开 Hanime1 收藏…');
      });
      unawaited(
        _controller.loadRequest(Uri.parse('$origin/user/$userId/saves?page=1')),
      );
      return;
    }
    _checksOnPage++;
    if (_checksOnPage < 3) {
      _scheduleInspect(url);
      return;
    }
    _tryNextOrigin();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = Column(
      children: [
        if (widget.embedded)
          Material(
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 4, 2),
              child: Row(
                children: [
                  const Icon(Icons.bookmarks_outlined, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Hanime1 ${tr('网页收藏')}')),
                  IconButton(
                    key: const ValueKey('hanime-web-favorites-refresh'),
                    onPressed: _controller.reload,
                    icon: const Icon(Icons.refresh_rounded),
                    tooltip: tr('刷新网页'),
                  ),
                ],
              ),
            ),
          ),
        if (_message.isNotEmpty)
          Material(
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
              child: Row(
                children: [
                  Icon(
                    _loading ? Icons.sync_rounded : Icons.error_outline_rounded,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_message)),
                ],
              ),
            ),
          ),
        if (_loading) const LinearProgressIndicator(),
        Expanded(
          child: Stack(
            children: [
              WebViewWidget(controller: _controller),
              if (_loading)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(
                    value: _resolved ? null : 0.15,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    if (widget.embedded) return content;
    return Scaffold(
      appBar: AppBar(
        title: Text('Hanime1 ${tr('收藏')}'),
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded),
          tooltip: tr('关闭'),
        ),
        actions: [
          IconButton(
            key: const ValueKey('hanime-web-favorites-refresh'),
            onPressed: _controller.reload,
            icon: const Icon(Icons.refresh_rounded),
            tooltip: tr('刷新网页'),
          ),
        ],
      ),
      body: content,
    );
  }
}
