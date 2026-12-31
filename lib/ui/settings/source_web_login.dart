import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';

/// 使用站点自己的真实登录页完成 hCaptcha / reCAPTCHA 等验证；App 不绕过
/// 验证，只在用户完成登录后读取包含 HttpOnly 的 Cookie 并交给模块校验。
class SourceWebLoginPage extends StatefulWidget {
  const SourceWebLoginPage({
    super.key,
    required this.repository,
    required this.source,
    required this.sourceName,
    this.webLoginUrl = '',
    this.onCookieSaved,
  });
  final AppRepository repository;
  final String source;
  final String sourceName;
  // 可选：由模块账号配置提供当前可用的登录页，适配站点域名变化时无需改 App。
  final String webLoginUrl;

  /// 登录成功后拿到 WebView 的完整 Cookie（含 HttpOnly）时回调（站点验证存本地用）。
  final Future<void> Function(String cookie)? onCookieSaved;

  @override
  State<SourceWebLoginPage> createState() => _SourceWebLoginPageState();
}

class _WebLoginSite {
  const _WebLoginSite(
    this.startUrl,
    this.cookieOrigins,
    this.allowedHosts, {
    required this.guardAds,
    this.patchMissavLogin = false,
    this.mirrors = const [],
  });
  final String startUrl;
  final List<String> cookieOrigins;
  final List<String> allowedHosts;
  final bool guardAds;
  final bool patchMissavLogin;
  final List<String> mirrors;

  bool allows(Uri uri) {
    if (uri.scheme != 'https' && uri.scheme != 'http') return false;
    final host = uri.host.toLowerCase();
    return allowedHosts.any(
      (allowed) => host == allowed || host.endsWith('.$allowed'),
    );
  }
}

_WebLoginSite? _builtInSiteFor(String source) {
  final id = source.toLowerCase();
  if (id.startsWith('hanime')) {
    return const _WebLoginSite(
      // 2026-12-31：Hanime1 登录页只有主站 https://hanime1.me/ 有头像/登录态；
      // 镜像页（hanime123.one / www.hanime1.me 等）没有头像也登不上，统一从主站进。
      'https://hanime1.me/',
      [
        'https://www.hanime1.me/',
        'https://hanime1.me/',
        'https://www.hanime123.one/',
        'https://hanime123.one/',
      ],
      ['hanime1.me', 'hanime123.one'],
      guardAds: true,
      mirrors: ['https://hanime1.me/'],
    );
  }
  if (id.startsWith('badnews')) {
    // bad.news 的 403 是 Cloudflare Turnstile。先让站点验证能打开真站完成
    // 真人验证；Cookie 到模块 host.fetch 的注入仍需后续接入。
    return const _WebLoginSite(
      'https://bad.news/',
      ['https://bad.news/', 'https://www.bad.news/'],
      ['bad.news', 'www.bad.news'],
      guardAds: false,
      mirrors: ['https://bad.news/'],
    );
  }
  if (id.startsWith('missav')) {
    return const _WebLoginSite(
      'https://missav.ws/cn/saved',
      [
        'https://missav.ws/cn/saved',
        'https://www.missav.ws/cn/saved',
        'https://www.thisav66.com/cn/saved',
        'https://thisav66.com/cn/saved',
        'https://www.thisav33.com/cn/saved',
        'https://thisav33.com/cn/saved',
        'https://www.thisav.pw/cn/saved',
        'https://www.missav.art/cn/saved',
        'https://missav.watch/cn/saved',
        'https://missav.wtf/cn/saved',
        'https://www.missav.watch/cn/saved',
      ],
      [
        'thisav66.com',
        'thisav33.com',
        'thisav.pw',
        'missav.art',
        'missav.watch',
        'missav.wtf',
        'missav.ws',
      ],
      guardAds: true,
      patchMissavLogin: true,
      mirrors: [
        'https://missav.ws/cn/saved',
        'https://www.missav.ws/cn/saved',
        'https://www.thisav66.com/cn/saved',
        'https://thisav66.com/cn/saved',
        'https://www.thisav33.com/cn/saved',
        'https://thisav33.com/cn/saved',
        'https://missav.watch/cn/saved',
        'https://www.missav.watch/cn/saved',
        'https://www.missav.art/cn/saved',
        'https://missav.wtf/cn/saved',
      ],
    );
  }
  return null;
}

Uri? _webLoginUrl(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

_WebLoginSite? _siteFor(String source, {String webLoginUrl = ''}) {
  final builtIn = _builtInSiteFor(source);
  final override = _webLoginUrl(webLoginUrl);
  if (override == null) return builtIn;
  final host = override.host.toLowerCase();
  final allowed = {
    ...?builtIn?.allowedHosts,
    host,
    if (host.startsWith('www.')) host.substring(4),
  }.toList();
  if (builtIn == null) {
    return _WebLoginSite(
      override.toString(),
      ['${override.origin}/'],
      allowed,
      guardAds: false,
    );
  }
  return _WebLoginSite(
    override.toString(),
    builtIn.cookieOrigins,
    allowed,
    guardAds: builtIn.guardAds,
    patchMissavLogin: builtIn.patchMissavLogin,
    mirrors: builtIn.mirrors,
  );
}

/// App 只为已经适配的站点提供内置网页登录页。其他模块仍可使用自己的
/// 账号字段（例如账号凭证输入/扫码），不能再显示无实现的「网页登录」。
bool sourceSupportsWebLogin(String source, {String webLoginUrl = ''}) =>
    _siteFor(source, webLoginUrl: webLoginUrl) != null;

String? sourceWebLoginStartUrl(String source, {String webLoginUrl = ''}) =>
    _siteFor(source, webLoginUrl: webLoginUrl)?.startUrl;

/// 退出 Hanime1 时清除它在 WebView 里的会话及收藏页记住的入口。
/// 只清这两个站点域，不影响其它模块或其它站点的 WebView 登录。
Future<void> clearHanimeWebSession() async {
  try {
    await const MethodChannel('duanju/device').invokeMethod<bool>(
      'clearWebViewCookies',
      {
        'urls': [
          'https://hanime1.me/',
          'https://www.hanime1.me/',
          'https://hanime123.one/',
          'https://www.hanime123.one/',
        ],
      },
    );
  } catch (_) {}
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('hanime.web.origin');
    await prefs.remove('hanime.web.userId');
    await prefs.remove('hanime.web.name');
  } catch (_) {}
}

class _SourceWebLoginPageState extends State<SourceWebLoginPage> {
  static const _cookiesChannel = MethodChannel('duanju/device');
  late final WebViewController _controller;
  late final _site = _siteFor(widget.source, webLoginUrl: widget.webLoginUrl);
  Timer? _autoVerify;
  Timer? _cookieWatch;
  Timer? _loginRetry;
  Timer? _mirrorTimer;
  int _mirrorIndex = 0;
  int _mirrorFailures = 0;
  final Set<String> _unavailableHosts = {};
  bool _hanimeLoginFormSeen = false;
  bool _hanimeRecoveryTried = false;
  String _lastVerifiedCookie = '';
  String _siteLoginSignal = '';
  String _siteJsonKeys = '';
  String _siteHtmlDiag = '';
  String _siteOrigin = '';
  String _siteUserAgent = '';
  String _siteUserName = '';
  double _progress = 0;
  String _url = '';
  String _message = '';
  bool _verifying = false;
  bool _verifyInFlight = false;
  bool _webError = false;

  // 站点移动版点击输入框时会用 window.open / target=_blank 弹广告，部分
  // 广告还会整页跳去外部域名。只抑制新窗口和站外主文档导航，不动登录
  // 表单、reCAPTCHA iframe、XHR 和本站请求。
  static const _adGuardScript = r'''
(function () {
  if (window.__guoLoginAdGuard) return;
  window.__guoLoginAdGuard = true;
  try {
    window.open = function () { return null; };
  } catch (e) {}
  function neutralizeTargets() {
    try {
      document.querySelectorAll('a[target], form[target]').forEach(function (el) {
        el.removeAttribute('target');
      });
    } catch (e) {}
  }
  neutralizeTargets();
  document.addEventListener('DOMContentLoaded', neutralizeTargets, true);
  // 登录页自己的站内链接允许正常走；外部广告链直接取消点击。
  document.addEventListener('click', function (event) {
    var node = event.target;
    var link = node && node.closest ? node.closest('a[href]') : null;
    if (!link) return;
    var raw = link.getAttribute('href') || '';
    if (!raw || raw.charAt(0) === '#' || raw.indexOf('javascript:') === 0) return;
    try {
      var target = new URL(raw, location.href);
      var allowed = target.hostname.indexOf('missav') >= 0 ||
          target.hostname.indexOf('thisav') >= 0 ||
          target.hostname.indexOf('hanime1.me') >= 0 ||
          target.hostname.indexOf('hanime123.one') >= 0;
      if (!allowed) {
        event.preventDefault();
        event.stopImmediatePropagation();
      }
    } catch (e) {}
  }, true);
})();
''';

  // MissAV 的登录按钮提交到 /cn/api/login。密码错误等被站点拒绝时，
  // 服务器 302 到拼错的主机 www.www.<域名>，该地址 TLS 证书不匹配，
  // axios 拿不到 response；站点自己的 catch 又直接读 error.response.data
  // 再次抛错，loading.login 永远不归位，按钮就一直转圈，用户也看不到
  // 真正的失败原因。这里在网络错误后回站内确认是否已登录；更重要的是，
  // 站点登录成功时会自己立刻 reload（http 200 或错误分支都是），在 WebView
  // 里会闪一下又回到登录框。现在把登录成功的那次请求挂起并通知 Flutter 立刻
  // 读 Cookie 交模块复核：成功就直接返回 App，不再刷新；失败就把原因交给
  // 站点显示并停止转圈。2026-12-27 用无头 Chrome 实测：错误密码会得到
  // 302 -> www.www.thisav66.com 的证书错误。
  static const _missavLoginGuardScript = r'''
(function () {
  if (window.__guoMissavLoginGuard) return;
  window.__guoMissavLoginGuard = true;
  var held = [];

  function notifyFlutter(message) {
    try {
      if (window.GuoMissavLogin && window.GuoMissavLogin.postMessage) {
        window.GuoMissavLogin.postMessage(message);
      }
    } catch (e) {}
  }

  function notifyLoginEnv(user) {
    try {
      var name = user && (user.name || user.username) ? String(user.name || user.username) : '';
      notifyFlutter('login-env:' + encodeURIComponent(JSON.stringify({
        origin: location.origin, userAgent: navigator.userAgent, name: name
      })));
    } catch (e) {}
  }

  var htmlDiagStarted = false;
  function diagnoseHtml() {
    if (htmlDiagStarted) return;
    htmlDiagStarted = true;
    try {
      fetch('/cn/saved?__guo_htmlcheck=' + Date.now(), {
        credentials: 'include', cache: 'no-store', headers: { 'Accept': 'text/html' }
      }).then(function (checked) {
        if (!checked.ok) throw new Error('HTTP ' + checked.status);
        return checked.text();
      }).then(function (t) {
        var idx = t.search(/\buser\s*:/);
        var raw = idx >= 0 ? t.slice(idx, idx + 4000) : '';
        var strict = /\buser:\s*\{[^{}]*\}/.test(t);
        var loose = /\buser:\s*\{/.test(t);
        var keyText = '';
        var start = raw.indexOf('{');
        if (start >= 0) {
          var depth = 0, end = -1;
          for (var p = start; p < raw.length; p++) {
            if (raw.charAt(p) === '{') depth++;
            else if (raw.charAt(p) === '}') { depth--; if (depth === 0) { end = p; break; } }
          }
          if (end > start && end - start < 1600) {
            var objNorm = raw.slice(start, end + 1).replace(/&quot;/g, '"').replace(/&#0?34;/g, '"');
            var keys = [], re = /["']?([A-Za-z_][A-Za-z0-9_]*)["']?\s*:/g, m;
            while ((m = re.exec(objNorm)) !== null && keys.length < 24) keys.push(m[1]);
            keyText = ',userKeys=' + keys.join('.') + ',userSpan=' + (end - start + 1);
          }
        }
        notifyFlutter('login-diag:htmlLen=' + t.length + ',userAt=' + idx +
          ',null=' + (/\buser:\s*null\b/.test(t)) + ',strict=' + strict + ',loose=' + loose +
          ',entity=' + (raw.indexOf('&quot;') >= 0) + ',curly=' + ((raw.match(/\{/g) || []).length) +
          '/' + ((raw.match(/\}/g) || []).length) + keyText);
      }).catch(function (e) { notifyFlutter('login-diag:htmlFetchFailed=' + String(e)); });
    } catch (e) { notifyFlutter('login-diag:callFailed'); }
  }

  function loggedInUser(html) {
    var text = String(html || '');
    var marker = /\buser:\s*\{/.exec(text);
    if (!marker) return null;
    var tail = text.slice(marker.index, marker.index + 4000);
    var name = /["']?name["']?\s*:\s*["']([^"']*)["']/.exec(tail);
    return { name: name ? name[1] : '' };
  }

  // 已登录过的会话再次打开网页登录时不会产生新的 /api/login 请求。
  // 页面本身出现账号资料/登出入口时也通知 Flutter 按“站点已确认登录”处理，
  // 避免要求用户先登出再登录一次。只认明确的账号标记，未登录页不触发。
  function detectExistingLogin() {
    if (window.__guoMissavExistingNotified || window.__guoMissavHookSignaled) return;
    try {
      var html = document.documentElement ? (document.documentElement.innerHTML || '') : '';
      var user = loggedInUser(html);
      var text = '';
      var rawText = '';
      try {
        text = document.body ? (document.body.innerText || '') : '';
        rawText = document.body ? (document.body.textContent || '') : '';
      } catch (ignored) {}
      var hasSaved = /我的影片收藏|我的收藏|My Favorites/i.test(text);
      var hasLogout = /登出|登出帳號|退出登录|退出登錄|Logout|Log out/i.test(rawText) ||
        /logout/i.test(html);
      // 收藏页的账号菜单收起时“登出”不在 innerText 里，但“我的帐户”仍可见。
      var hasAccountLabel = /我的帳戶|我的账户|我的帐户|登入[为為]|登录为|登錄為|Logged in as|My Account/i.test(text);
      if (!user && !(hasSaved && (hasLogout || hasAccountLabel))) return;
      window.__guoMissavExistingNotified = true;
      var name = user && user.name ? String(user.name).trim() : '';
      if (!name) {
        var m = text.match(/(?:登入[为為]|登录为|登錄為|Logged in as)\s*([^\n\r]{1,120})/i);
        if (m) name = String(m[1]).trim();
      }
      notifyLoginEnv({ name: name });
      notifyFlutter('login-existing@' + location.hostname);
    } catch (ignored) {}
  }

  function makeLoginError(message) {
    var error = new Error(message);
    error.response = {
      status: 422,
      data: { errors: { email: [message] } }
    };
    return error;
  }

  function loginError(message) {
    return Promise.reject(makeLoginError(message));
  }

  // 站点收到 200，或 axios 因坏跳转报网络错误时，先挂起这次登录，
  // 不让站点立即 reload 回登录页。通知 Flutter 立刻读取 Cookie、交模块
  // 复核；成功就直接返回 App。失败时由 Flutter 调用 __guoMissavFinish，
  // 把原因显示在登录表单里并停止转圈。
  function holdForApp(successFactory) {
    return new Promise(function (resolve, reject) {
      held.push({ resolve: function () { resolve(successFactory()); }, reject: reject });
    });
  }

  window.__guoMissavFinish = function (ok, message) {
    var waiting = held.splice(0, held.length);
    for (var i = 0; i < waiting.length; i++) {
      if (ok) waiting[i].resolve();
      else waiting[i].reject(makeLoginError(String(message || '登录校验失败')));
    }
    return waiting.length;
  }

  function install() {
    if (window.__guoMissavLoginGuardInstalled) return true;
    if (!window.axios || !window.axios.interceptors || !window.axios.interceptors.response) return false;
    window.__guoMissavLoginGuardInstalled = true;
    window.axios.interceptors.response.use(function (response) {
      var okConfig = response && response.config ? response.config : {};
      if (String(okConfig.url || '').indexOf('/api/login') >= 0) {
        var hasUser = !!(response && response.data && response.data.user);
        if (hasUser) window.__guoMissavHookSignaled = true;
        notifyLoginEnv(hasUser ? response.data.user : null);
        notifyFlutter('login-success:' + (hasUser ? 'json' : 'other') + '@' + location.hostname);
        if (hasUser) {
          try {
            notifyFlutter('login-jsonkeys:user=' + Object.keys(response.data.user).join('.') +
              ';data=' + Object.keys(response.data).join('.'));
          } catch (e) {}
          diagnoseHtml();
        }
        return holdForApp(function () { return response; });
      }
      return response;
    }, function (error) {
      var config = error && error.config ? error.config : {};
      var url = String(config.url || '');
      if (url.indexOf('/api/login') < 0 && url.indexOf('/api/forget') < 0) {
        return Promise.reject(error);
      }
      var response = error && error.response;
      if (response) {
        var data = response.data || {};
        if (response.status === 422 && data.errors && typeof data.errors === 'object') {
          return Promise.reject(error);
        }
        var message = response.status === 419
          ? '登录页面已过期，请刷新网页后重试。'
          : response.status === 429
            ? '尝试次数过多，请稍后再试。'
            : '站点登录没有成功（HTTP ' + response.status + '），请稍后重试。';
        return loginError(message);
      }
      // 站点把登录失败重定向到拼错的主机名，TLS 证书不匹配会让 axios
      // 拿不到 response。此时先回站内确认服务器是否其实已经登录成功。
      return fetch('/cn/saved?__guo_check=' + Date.now(), {
        credentials: 'include',
        cache: 'no-store',
        headers: { 'Accept': 'text/html' }
      }).then(function (checked) {
        if (!checked.ok) throw new Error('HTTP ' + checked.status);
        return checked.text();
      }).then(function (html) {
        var user = loggedInUser(html);
        if (user) {
          window.__guoMissavHookSignaled = true;
          notifyLoginEnv(user);
          notifyFlutter('login-success:redirect-auth@' + location.hostname);
          diagnoseHtml();
          return holdForApp(function () {
            return { data: { user: user }, status: 200, statusText: 'OK', headers: {}, config: config };
          });
        }
        return loginError('登录没有成功：邮箱或密码不正确，或该账号还没有在当前站点注册。请核对后重试。');
      }).catch(function (checkedError) {
        if (checkedError && checkedError.response && checkedError.response.status === 422) {
          return Promise.reject(checkedError);
        }
        return loginError('站点登录请求失败，请检查网络或 VPN 节点后重试。');
      });
    });
    return true;
  }

  var tries = 0;
  var timer = setInterval(function () {
    tries++;
    if (install() || tries > 200) clearInterval(timer);
  }, 120);
  install();
  // 已有登录态的页面可能没有全局 axios / 没有新的登录请求；环境上报和
  // 页面账号检测必须独立启动，不能等 install() 成功后才开始。
  try { notifyLoginEnv(null); } catch (e) {}
  var existingTries = 0;
  var existingTimer = setInterval(function () {
    existingTries++;
    if (window.__guoMissavHookSignaled || window.__guoMissavExistingNotified) {
      clearInterval(existingTimer);
      return;
    }
    detectExistingLogin();
    if (existingTries > 300) clearInterval(existingTimer);
  }, 700);
})();
''';

  void _injectPageScripts() {
    if (_site?.guardAds != true) return;
    unawaited(_controller.runJavaScript(_adGuardScript));
    if (_site?.patchMissavLogin == true) {
      unawaited(_controller.runJavaScript(_missavLoginGuardScript));
    }
  }

  void _scheduleSiteVerify() {
    _loginRetry?.cancel();
    // 站点确认后的自动核对可能还在用旧 Cookie，等它结束后马上重试。
    _loginRetry = Timer.periodic(const Duration(milliseconds: 350), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_verifyInFlight) return;
      timer.cancel();
      unawaited(_verify(manual: true, siteConfirmed: true));
    });
  }

  void _onMissavLoginMessage(JavaScriptMessage message) {
    if (!mounted) return;
    final text = message.message;
    if (text.startsWith('login-diag:')) {
      _siteHtmlDiag = text.substring('login-diag:'.length);
      return;
    }
    if (text.startsWith('login-jsonkeys:')) {
      _siteJsonKeys = text.substring('login-jsonkeys:'.length);
      return;
    }
    if (text.startsWith('login-env:')) {
      try {
        final info =
            jsonDecode(Uri.decodeComponent(text.substring('login-env:'.length)))
                as Map<String, Object?>;
        _siteOrigin = '${info['origin'] ?? ''}'.trim();
        _siteUserAgent = '${info['userAgent'] ?? ''}'.trim();
        _siteUserName = '${info['name'] ?? ''}'.trim();
      } catch (_) {}
      return;
    }
    if (text.startsWith('login-existing@')) {
      if (_siteLoginSignal.isNotEmpty) return;
      _siteLoginSignal = text;
      setState(() => _message = tr('页面已显示登录账号，正在读取 Cookie 核对…'));
      _scheduleSiteVerify();
      return;
    }
    if (!text.startsWith('login-success')) return;
    _siteLoginSignal = text;
    setState(() => _message = tr('站点已确认登录，正在读取 Cookie 核对…'));
    _scheduleSiteVerify();
  }

  Future<void> _releaseHeldSiteLogin(String reason) async {
    if (!mounted || _site?.patchMissavLogin != true) return;
    try {
      await _controller.runJavaScript(
        'window.__guoMissavFinish && window.__guoMissavFinish(false, ${jsonEncode(reason)});',
      );
    } catch (_) {}
  }

  void _switchMirror() {
    final mirrors = _site?.mirrors ?? const <String>[];
    if (mirrors.length < 2) return;
    _mirrorTimer?.cancel();
    _mirrorFailures = 0;
    _unavailableHosts.clear();
    _hanimeLoginFormSeen = false;
    _hanimeRecoveryTried = false;
    _mirrorIndex = (_mirrorIndex + 1) % mirrors.length;
    if (mounted) {
      setState(() {
        _webError = false;
        _message = tr('正在切换登录线路…');
      });
    }
    unawaited(_controller.loadRequest(Uri.parse(mirrors[_mirrorIndex])));
  }

  bool _tryNextMirrorOnError() {
    final mirrors = _site?.mirrors ?? const <String>[];
    if (mirrors.length < 2 || _mirrorFailures >= mirrors.length - 1) {
      return false;
    }
    _mirrorFailures++;
    _mirrorIndex = (_mirrorIndex + 1) % mirrors.length;
    final target = mirrors[_mirrorIndex];
    if (mounted) {
      setState(() {
        _webError = false;
        _message = tr('当前域名打不开，正在换下一个线路…');
      });
    }
    _mirrorTimer?.cancel();
    _mirrorTimer = Timer(const Duration(milliseconds: 600), () {
      if (mounted) unawaited(_controller.loadRequest(Uri.parse(target)));
    });
    return true;
  }

  void _scheduleAutoVerify() {
    _autoVerify?.cancel();
    _autoVerify = Timer(
      const Duration(milliseconds: 1800),
      () => unawaited(_verify(manual: false)),
    );
  }

  Future<bool> _hanimeUnavailableVisible() async {
    try {
      final raw = await _controller.runJavaScriptReturningResult(
        "(function(){try{var t=document.body?document.body.innerText:'';"
        "return t.indexOf('站点维护中')>=0||t.indexOf('站點維護中')>=0||"
        "t.indexOf('找不到網頁')>=0||t.indexOf('找不到网页')>=0;}"
        'catch(e){return false;}})()',
      );
      final text = '$raw';
      return raw == true || text == 'true' || text == '"true"' || text == '1';
    } catch (_) {
      return false;
    }
  }

  /// Hanime1 的镜像可能 HTTP 200 却返回“站点维护中”或站点自己的 404
  /// 页面。这种情况不是网络错误，需读页面文案后自动换另一条登录线路。
  bool _isHanimeLoginForm(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final path = uri.path.toLowerCase().replaceFirst(RegExp(r'/+$'), '');
    return path.endsWith('/login') || path.endsWith('/register');
  }

  /// 从 WebView 正在显示的页面读取真实登录状态。
  /// 只有账号名节点有文字，或账号按钮指向用户主页，才算已登录；
  /// 白头像、空占位节点、维护页和 404 页都不算。
  Future<Map<String, String>?> _readHanimeDomAccount() async {
    try {
      final raw = await _controller.runJavaScriptReturningResult(
        "(function(){try{"
        "var node=document.getElementById('user-modal-name');"
        "var name=node?String(node.innerText||node.textContent||node.value||node.getAttribute('data-name')||'').trim():'';"
        "var trigger=document.getElementById('user-modal-trigger');"
        "var triggerHref=trigger?(trigger.getAttribute('href')||''):'';"
        "var userId='';var match=/\\/user\\/(\\d+)/.exec(triggerHref);"
        "if(match)userId=match[1];"
        "if(!userId){var links=document.querySelectorAll('a[href]');"
        "for(var i=0;i<links.length;i++){var m=/\\/user\\/(\\d+)(?:[\\/?#]|\$)/.exec(links[i].getAttribute('href')||'');if(m){userId=m[1];break;}}}"
        "var loggedIn=name!==''||(!!trigger&&/\\/user\\/\\d+/.test(triggerHref));"
        "return JSON.stringify({loggedIn:loggedIn,name:name,userId:userId,origin:location.origin,"
        "userAgent:navigator.userAgent});"
        "}catch(e){return JSON.stringify({loggedIn:false});}})()",
      );
      var text = '$raw'.trim();
      if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
        try {
          text = (jsonDecode(text) as String).trim();
        } catch (_) {}
      }
      final data = jsonDecode(text);
      if (data is! Map || data['loggedIn'] != true) return null;
      final name = '${data['name'] ?? ''}'.trim();
      final userId = '${data['userId'] ?? ''}'.trim();
      if (name.isEmpty && userId.isEmpty) return null;
      return {
        'name': name,
        'userId': userId,
        'origin': '${data['origin'] ?? ''}'.trim(),
        'userAgent': '${data['userAgent'] ?? ''}'.trim(),
      };
    } catch (_) {
      return null;
    }
  }

  Future<void> _handleFinishedPage(String url) async {
    if (!mounted || _url != url) return;
    final isHanime = widget.source.toLowerCase().startsWith('hanime');
    if (isHanime) {
      // 有些维护页是脚本稍后才写入文案，分几次读，避免刚加载完就误判。
      for (var attempt = 0; attempt < 3; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
        if (!mounted || _url != url) return;
        if (await _hanimeUnavailableVisible()) {
          // 登录提交后站点可能把成功页重定向到维护/404，或者会话仍有效但
          // 登录表单本身不可用。先向模块核对当前 Cookie，不能直接切走；
          // 刚登录的会话只在原来源域名有效，贸然切线路会丢掉刚写入的登录态。
          while (_verifyInFlight && mounted) {
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
          if (!mounted || _url != url) return;
          final loggedIn = await _verify(manual: true);
          if (!mounted || _url != url) return;
          if (loggedIn) return;
          if (isHanime && _hanimeLoginFormSeen) {
            // 已经从登录表单提交过：维护/404 可能是站点登录后的坏跳转。
            // 不切走原域名；在同一域名重新打开首页，用 WebView 的真实
            // DOM 与 Cookie 判断是否登录成功（不在坏页面上猜状态）。
            final origin = Uri.tryParse(url)?.origin ?? '';
            if (!_hanimeRecoveryTried && origin.isNotEmpty) {
              _hanimeRecoveryTried = true;
              _autoVerify?.cancel();
              if (mounted) {
                setState(() => _message = tr('登录已提交，正在确认账号状态…'));
              }
              unawaited(_controller.loadRequest(Uri.parse('$origin/')));
              return;
            }
            _autoVerify?.cancel();
            if (mounted) {
              setState(() => _message = tr('还不能确认登录，请点「完成登录」重试，或点右上角换线路'));
            }
            return;
          }
          final host = (Uri.tryParse(url)?.host ?? '').toLowerCase();
          final mirrors = _site?.mirrors ?? const <String>[];
          final tried = {..._unavailableHosts, host};
          String? next;
          for (final candidate in mirrors) {
            final candidateHost = (Uri.tryParse(candidate)?.host ?? '')
                .toLowerCase();
            if (candidateHost.isNotEmpty && !tried.contains(candidateHost)) {
              next = candidate;
              break;
            }
          }
          _unavailableHosts.add(host);
          if (next == null) {
            if (mounted) {
              setState(() => _message = tr('当前登录线路打不开登录页，请点击右上角换线路或稍后刷新'));
            }
            return;
          }
          _mirrorTimer?.cancel();
          _mirrorIndex = mirrors.indexOf(next);
          if (mounted) {
            setState(() => _message = tr('当前登录线路不可用，正在切换线路…'));
          }
          unawaited(_controller.loadRequest(Uri.parse(next)));
          return;
        }
      }
      if (!mounted || _url != url) return;
      _unavailableHosts.clear();
      // 访客还在填账号密码/点人机验证时不要定时触发“正在核对登录状态”。
      // 真正登录成功离开 /login、/register 后才自动校验；也可手动点完成登录。
      if (_isHanimeLoginForm(url)) {
        _hanimeLoginFormSeen = true;
        _hanimeRecoveryTried = false;
        return;
      }
    }
    _scheduleAutoVerify();
  }

  @override
  void initState() {
    super.initState();
    final site = _site!;
    _url = site.startUrl;
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'GuoMissavLogin',
        onMessageReceived: _onMissavLoginMessage,
      )
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (value) {
            if (mounted) setState(() => _progress = value / 100);
          },
          onPageStarted: (url) {
            _autoVerify?.cancel();
            final parsed = Uri.tryParse(url);
            final mirrors = site.mirrors;
            final mirrorAt = parsed == null
                ? -1
                : mirrors.indexWhere(
                    (item) => Uri.tryParse(item)?.host == parsed.host,
                  );
            if (mirrorAt >= 0) _mirrorIndex = mirrorAt;
            _lastVerifiedCookie = '';
            _siteLoginSignal = '';
            _siteJsonKeys = '';
            _siteHtmlDiag = '';
            _siteOrigin = '';
            _siteUserAgent = '';
            _siteUserName = '';
            _injectPageScripts();
            if (mounted) {
              setState(() {
                _url = url;
                _webError = false;
                _message = tr('请在站点页面完成登录和验证');
              });
            }
          },
          onPageFinished: (url) {
            if (!mounted) return;
            _mirrorFailures = 0;
            _injectPageScripts();
            setState(() => _url = url);
            _autoVerify?.cancel();
            unawaited(_handleFinishedPage(url));
          },
          onWebResourceError: (error) {
            if (!mounted || !error.isForMainFrame.orTrue) return;
            if (_tryNextMirrorOnError()) return;
            setState(() {
              _webError = true;
              _message = tr('网页加载失败：{0}', [error.description]);
            });
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            if (uri.scheme == 'about' || _site.allows(uri)) {
              return NavigationDecision.navigate;
            }
            if (mounted) {
              setState(() {
                _webError = false;
                _message = tr('已拦截站外广告跳转，请继续在当前页面登录');
              });
            }
            return NavigationDecision.prevent;
          },
        ),
      )
      ..loadRequest(Uri.parse(site.startUrl));
    if (site.patchMissavLogin) {
      // XHR 登录成功不会触发 onPageFinished；持续观察 Cookie 变化，登录态
      // 一落地就交给模块复核并自动返回，不必再等用户点“完成登录”。
      _cookieWatch = Timer.periodic(const Duration(seconds: 2), (_) {
        if (!_verifyInFlight && mounted) unawaited(_verify(manual: false));
      });
    }
  }

  @override
  void dispose() {
    _autoVerify?.cancel();
    _cookieWatch?.cancel();
    _loginRetry?.cancel();
    _mirrorTimer?.cancel();
    super.dispose();
  }

  Future<String> _cookies() async {
    // 只取当前真实页面的 Cookie。以前把所有允许镜像的 Cookie 按名字合并，
    // 同名 missav_session / XSRF-TOKEN 会被别的镜像覆盖，模块拿到的就不是
    // 刚登录那一份。currentUrl 优先；同主机才补充。
    String? current;
    try {
      current = await _controller.currentUrl();
    } catch (_) {}
    final primary = current != null && current.isNotEmpty ? current : _url;
    final primaryUri = Uri.tryParse(primary);
    final primaryHost = primaryUri?.host.toLowerCase() ?? '';
    final urls = <String>[];
    void add(String value) {
      if (value.isEmpty || urls.contains(value)) return;
      final uri = Uri.tryParse(value);
      if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
        return;
      }
      urls.add(value);
    }

    add(primary);
    for (final value in _site!.cookieOrigins) {
      final uri = Uri.tryParse(value);
      if (uri != null && uri.host.toLowerCase() == primaryHost) add(value);
    }
    if (urls.isEmpty) add(_site.cookieOrigins.first);
    final cookies = <String, String>{};
    for (final url in urls) {
      try {
        final raw =
            await _cookiesChannel.invokeMethod<String>('webViewCookies', {
              'url': url,
            }) ??
            '';
        for (final part in raw.split(';')) {
          final item = part.trim();
          final equals = item.indexOf('=');
          if (equals <= 0) continue;
          final name = item.substring(0, equals).trim();
          cookies.putIfAbsent(name, () => item);
        }
      } catch (_) {}
    }
    return cookies.values.join('; ');
  }

  String _cookieSummary(String cookie) {
    final names = cookie
        .split(';')
        .map((part) => part.split('=').first.trim())
        .where((name) => name.isNotEmpty)
        .toSet();
    final flags = <String>[];
    if (names.any((name) => name.toLowerCase().contains('remember'))) {
      flags.add('含记住登录 Cookie');
    }
    if (names.contains('missav_session')) flags.add('含 missav_session');
    if (names.any((name) => name.toLowerCase() == 'cf_clearance')) {
      flags.add('含 cf_clearance');
    }
    return '${names.length} 个 Cookie${flags.isEmpty ? '' : '，${flags.join('、')}'}';
  }

  String _cookieDiagnostic(String cookie) {
    final host = Uri.tryParse(_url)?.host ?? '';
    final signal = _siteLoginSignal.isEmpty
        ? '无'
        : _siteLoginSignal.replaceFirst('login-success:', '');
    final parts = <String>[
      'signal=$signal',
      'host=$host',
      _cookieSummary(cookie),
      if (_siteJsonKeys.isNotEmpty) 'json:$_siteJsonKeys',
      if (_siteHtmlDiag.isNotEmpty) 'htmlDiag=($_siteHtmlDiag)',
    ];
    return parts.join('，');
  }

  Future<bool> _verify({
    required bool manual,
    bool siteConfirmed = false,
  }) async {
    if (_verifyInFlight || !mounted) return false;
    _verifyInFlight = true;
    try {
      final cookie = await _cookies();
      if (!mounted) return false;
      if (cookie.isEmpty) {
        if (manual) {
          setState(() => _message = tr('还没有检测到站点登录 Cookie，请先在页面里完成登录'));
        }
        if (siteConfirmed) {
          await _releaseHeldSiteLogin('没有读到站点登录 Cookie，请重新登录');
        }
        return false;
      }
      if (!manual && cookie == _lastVerifiedCookie) return false;
      _lastVerifiedCookie = cookie;
      var webUserAgent = _siteUserAgent;
      if (webUserAgent.isEmpty) {
        try {
          final raw = await _controller.runJavaScriptReturningResult(
            'navigator.userAgent',
          );
          var text = '$raw'.trim();
          if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
            try {
              text = (jsonDecode(text) as String).trim();
            } catch (_) {}
          }
          if (text.isNotEmpty &&
              text.length <= 1000 &&
              !text.contains('\n') &&
              !text.contains('\r')) {
            webUserAgent = text;
            if (mounted) _siteUserAgent = text;
          }
        } catch (_) {}
        if (!mounted) return false;
      }
      final isHanime = widget.source.toLowerCase().startsWith('hanime');
      Map<String, String>? hanimeDom;
      if (isHanime) {
        // Hanime 的登录态以 WebView 当前真实页面为准；不再让模块凭独立
        // 网络请求猜状态。白头像/维护页/404 页都拿不到账号标记。
        hanimeDom = await _readHanimeDomAccount();
        if (!mounted) return false;
        if (hanimeDom == null) {
          _lastVerifiedCookie = '';
          if (manual) {
            setState(() => _message = tr('还没有检测到已登录账号，请先在站点页面完成登录'));
          }
          return false;
        }
        final domUa = hanimeDom['userAgent'] ?? '';
        if (domUa.isNotEmpty) {
          webUserAgent = domUa;
          _siteUserAgent = domUa;
        }
      }
      setState(() {
        _verifying = true;
        _message = tr('正在核对登录状态…');
      });
      try {
        if (widget.source.toLowerCase().startsWith('badnews')) {
          // bad.news 模块没有 account 能力：页面已拿到登录/Cookie 就保存到
          // 站点 Cookie 并结束验证，不再调 sourceAccountLogin（会报“不包含”）。
          await widget.onCookieSaved?.call(cookie);
          rememberNativeSiteVerification(widget.source, cookie, _siteUserAgent);
          if (!mounted) return false;
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text(tr('bad.news 验证已保存：{0}', [_cookieSummary(cookie)])),
            ),
          );
          Navigator.pop(context);
          return true;
        }
        if (siteConfirmed) {
          // missavLoginWithCookie 会先试 account:origin 缓存里的旧镜像；旧镜像
          // 不认新 Cookie 时可能回写一份游客会话覆盖掉刚登录的 Cookie。
          // 站点登录确认后先用模块登出清掉旧 origin / 旧 Cookie，再优先用
          // 网页实际 origin（如 missav.ws）+ WebView UA 校验刚抓到的 Cookie。
          try {
            await widget.repository.sourceAccountLogout(widget.source);
          } catch (_) {}
          if (!mounted) return false;
        }
        final payload = <String, Object?>{'cookie': cookie};
        final webOrigin = _siteOrigin.isNotEmpty
            ? _siteOrigin
            : (Uri.tryParse(_url)?.origin ?? '');
        // 即使不是新提交的登录请求，手动「完成登录」也带上网页真实
        // origin 和 UA，模块才能按当前镜像校验 WebView 的 Cookie。
        if (webOrigin.isNotEmpty) payload['origin'] = webOrigin;
        if (webUserAgent.isNotEmpty) {
          payload['userAgent'] = webUserAgent;
        }
        if (hanimeDom != null) {
          final domOrigin = hanimeDom['origin'] ?? '';
          final domName = hanimeDom['name'] ?? '';
          final domUserId = hanimeDom['userId'] ?? '';
          if (domOrigin.isNotEmpty) payload['origin'] = domOrigin;
          payload['verified'] = true;
          if (domName.isNotEmpty) payload['userName'] = domName;
          if (domUserId.isNotEmpty) payload['userId'] = domUserId;
          // 收藏页在 WebView 中继续使用同一份站点 Cookie；这里记住实际
          // 登录来源和用户 ID，供网页收藏页直接打开。
          try {
            final prefs = await SharedPreferences.getInstance();
            if (domOrigin.isNotEmpty) {
              await prefs.setString('hanime.web.origin', domOrigin);
            }
            if (domName.isNotEmpty) {
              await prefs.setString('hanime.web.name', domName);
            }
            if (domUserId.isNotEmpty) {
              await prefs.setString('hanime.web.userId', domUserId);
            }
          } catch (_) {}
        }
        if (siteConfirmed) {
          payload['verified'] = true;
          if (_siteUserName.isNotEmpty) payload['userName'] = _siteUserName;
        }
        final account = await widget.repository.sourceAccountLogin(
          widget.source,
          payload,
        );
        if (!mounted) return false;
        if (account.loggedIn) {
          try {
            await widget.onCookieSaved?.call(cookie);
          } catch (_) {}
          if (!mounted) return false;
          Navigator.pop(context, account);
          return true;
        }
        if (siteConfirmed) {
          final reason = tr('站点已确认登录，但模块没有识别到登录态（{0}）', [
            _cookieDiagnostic(cookie),
          ]);
          if (mounted) setState(() => _message = reason);
          await _releaseHeldSiteLogin(reason);
        } else {
          setState(() => _message = tr('尚未检测到登录，完成站点登录后会自动进入'));
        }
      } catch (error) {
        if (!mounted) return false;
        final detail = '$error'.replaceFirst('Exception: ', '');
        if (siteConfirmed) {
          final reason = tr('站点已确认登录，但 App 校验失败：{0}（{1}）', [
            detail,
            _cookieDiagnostic(cookie),
          ]);
          setState(() => _message = reason);
          await _releaseHeldSiteLogin(reason);
          return false;
        }
        setState(() {
          _message = manual
              ? tr('还不能确认登录：{0}', [detail])
              : tr('尚未完成登录，完成站点验证后会自动检测');
        });
      }
      return false;
    } finally {
      _verifyInFlight = false;
      if (mounted && _verifying) setState(() => _verifying = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(
        onPressed: () => Navigator.pop(context),
        icon: const Icon(Icons.close_rounded),
        tooltip: tr('关闭'),
      ),
      title: Text(tr('{0} 网页登录', [widget.sourceName])),
      actions: [
        if ((_site?.mirrors.length ?? 0) > 1)
          IconButton(
            key: const ValueKey('source-web-login-switch-mirror'),
            onPressed: _switchMirror,
            icon: const Icon(Icons.swap_horiz_rounded),
            tooltip: tr('换一个域名'),
          ),
        IconButton(
          onPressed: () {
            _mirrorTimer?.cancel();
            _mirrorFailures = 0;
            _unavailableHosts.clear();
            _controller.reload();
          },
          icon: const Icon(Icons.refresh_rounded),
          tooltip: tr('刷新网页'),
        ),
      ],
    ),
    body: Column(
      children: [
        if (_progress < 1 || _verifying)
          LinearProgressIndicator(value: _verifying ? null : _progress),
        Material(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
            child: Row(
              children: [
                Icon(
                  _webError
                      ? Icons.error_outline_rounded
                      : _verifying
                      ? Icons.sync_rounded
                      : Icons.security_rounded,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _message.isEmpty ? tr('请在站点页面完成登录和验证') : _message,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                TextButton(
                  key: const ValueKey('source-web-login-verify'),
                  onPressed: _verifying ? null : () => _verify(manual: true),
                  child: Text(tr('完成登录')),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              WebViewWidget(controller: _controller),
              if (_verifying)
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

extension on bool? {
  // webview_flutter 不同小版本 isForMainFrame 可能为 null。
  bool get orTrue => this ?? true;
}
