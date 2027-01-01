import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'channel_models.dart';
import 'channel_proxy.dart';
import 'channel_public_parser.dart';
import 'channel_store.dart';
import 'channel_tdlib.dart';

const _channelUserAgent =
    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/131.0.0.0 Mobile Safari/537.36';

/// 公开频道网页预览抓取器。可由测试注入假的实现。
class ChannelPublicFetcher {
  const ChannelPublicFetcher({
    this.timeout = const Duration(seconds: 25),
    this.fetchOverride,
  });

  final Duration timeout;

  /// 测试用：直接返回 HTML。
  final Future<String> Function(Uri uri)? fetchOverride;

  Future<ChannelFeed> fetch({
    required String username,
    required String baseUrl,
    int? before,
  }) async {
    final base = normalizeChannelBaseUrl(baseUrl);
    if (base.isEmpty) throw ChannelException('t.me 网页访问地址不正确');
    final uri = Uri.parse(
      '$base/s/${Uri.encodeComponent(username)}',
    ).replace(queryParameters: before != null ? {'before': '$before'} : null);
    try {
      final html = await _fetchHtml(uri).timeout(timeout);
      final feed = parsePublicChannelPage(
        html,
        username: username,
        baseUrl: base,
      );
      if (!feed.recognized) {
        throw ChannelException('找不到这个公开频道（用户名可能拼错，或它不是公开频道）');
      }
      return feed;
    } on ChannelException {
      rethrow;
    } on TimeoutException {
      throw ChannelException('读取频道预览超时，请检查网络后重试');
    } on HandshakeException {
      throw ChannelException('连接 Telegram 失败，请检查网络/VPN 后重试');
    } on SocketException {
      throw ChannelException('无法连接 Telegram，请检查网络/VPN 后重试');
    } on HttpException {
      throw ChannelException('读取频道预览失败，请稍后重试');
    } catch (_) {
      throw ChannelException('读取频道预览失败，请稍后重试');
    }
  }

  Future<String> _fetchHtml(Uri uri) async {
    if (fetchOverride != null) return fetchOverride!(uri);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = _channelUserAgent
      ..findProxy = channelFindProxy;
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'text/html,application/xhtml+xml');
      request.headers.set(HttpHeaders.acceptLanguageHeader, 'zh-CN,zh;q=0.9,en;q=0.8');
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final response = await request.close();
      final bytes = await _readBytes(response);
      if (response.statusCode == 404) {
        throw ChannelException('找不到这个公开频道');
      }
      if (response.statusCode < 200 || response.statusCode >= 400) {
        throw ChannelException('读取频道预览失败（HTTP ${response.statusCode}）');
      }
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }

  Future<Uint8List> _readBytes(HttpClientResponse response) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
      if (builder.length > 8 * 1024 * 1024) {
        throw ChannelException('频道预览页面过大');
      }
    }
    return builder.takeBytes();
  }
}

class ChannelEntry {
  const ChannelEntry({
    required this.post,
    required this.blocked,
    required this.reasons,
    required this.adSignals,
  });

  final ChannelPost post;
  final bool blocked;
  final List<String> reasons;
  final List<String> adSignals;
}

/// 频道页/管理页共享的控制器：抓取公开预览、TDLib 读取、屏蔽/广告过滤。
class ChannelController extends ChangeNotifier {
  ChannelController({
    required this.store,
    ChannelTdlibService? tdlib,
    ChannelPublicFetcher fetcher = const ChannelPublicFetcher(),
  }) : tdlib = tdlib ?? ChannelTdlibService(),
       fetcher = fetcher {
    this.tdlib.addListener(_onTdlibChanged);
    store.addListener(_onStoreChanged);
  }

  final ChannelStore store;
  final ChannelTdlibService tdlib;
  final ChannelPublicFetcher fetcher;

  final Map<String, ChannelFeed> _feeds = {};
  final Map<String, String> _errors = {};
  final Set<String> _loading = {};
  final Map<String, bool> _loadingMore = {};
  bool _initialized = false;
  bool _disposed = false;
  bool _refreshing = false;
  bool _wasLoggedIn = false;
  String? _selectedKey;
  bool _initializing = false;

  Map<String, ChannelFeed> get feeds => Map.unmodifiable(_feeds);
  Map<String, String> get errors => Map.unmodifiable(_errors);
  bool get isRefreshing => _refreshing;
  String? get selectedKey => _selectedKey;
  bool get initialized => _initialized;
  Set<String> get loadingKeys => Set.unmodifiable(_loading);

  bool isLoading(String key) => _loading.contains(key);
  bool isLoadingMore(String key) => _loadingMore[key] == true;
  String? errorFor(String key) => _errors[key];
  ChannelFeed? feedFor(String key) => _feeds[key];

  Future<void> initialize() async {
    if (_initialized || _initializing) return;
    _initializing = true;
    try {
      await tdlib.init();
      _initialized = true;
      _wasLoggedIn = tdlib.isLoggedIn;
      final sub = store.subscriptions;
      if (sub.isNotEmpty) unawaited(refresh());
      if (tdlib.hasCredentials && !tdlib.isLoggedIn) {
        // 已保存过凭据时自动续用本机 TDLib 会话（不会重新申请凭据）。
        unawaited(tdlib.start());
      }
      _notify();
    } finally {
      _initializing = false;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _onTdlibChanged() {
    final logged = tdlib.isLoggedIn;
    if (logged && !_wasLoggedIn) {
      // 登录成功：把已订阅频道的来源切到 TDLib 并刷新。
      unawaited(refresh());
    }
    _wasLoggedIn = logged;
    _notify();
  }

  void _onStoreChanged() {
    final keys = {for (final s in store.subscriptions) s.key};
    _feeds.removeWhere((key, _) => !keys.contains(key));
    _errors.removeWhere((key, _) => !keys.contains(key));
    if (_selectedKey != null && !keys.contains(_selectedKey)) {
      _selectedKey = null;
    }
    _notify();
  }

  List<ChannelSubscription> get subscriptions => store.subscriptions;

  List<ChannelSubscription> get filteredSubscriptions {
    final selected = _selectedKey;
    if (selected == null) return store.subscriptions;
    return store.subscriptions.where((s) => s.key == selected).toList();
  }

  void selectChannel(String? key) {
    if (_selectedKey == key) return;
    _selectedKey = key;
    _notify();
  }

  /// 某条帖子命中的屏蔽原因（自定义规则 + 内置广告识别）。
  List<String> blockReasons(ChannelPost post) {
    final reasons = <String>[];
    for (final rule in store.rules) {
      if (rule.matches(post)) {
        reasons.add('${rule.type.label}：${rule.pattern}');
      }
    }
    final ads = post.adSignals();
    if (store.prefs.adDetection && ads.isNotEmpty) {
      reasons.add('广告识别：${ads.join(' / ')}');
    }
    return reasons;
  }

  List<String> adSignals(ChannelPost post) =>
      store.prefs.adDetection ? post.adSignals() : const [];

  /// 当前筛选下所有频道的帖子（日期/编号新到旧）。
  List<ChannelEntry> entries() {
    final all = <ChannelPost>[];
    for (final sub in filteredSubscriptions) {
      final feed = _feeds[sub.key];
      if (feed != null) all.addAll(feed.posts);
    }
    all.sort((a, b) {
      final ad = a.date;
      final bd = b.date;
      if (ad != null && bd != null) {
        final byDate = bd.compareTo(ad);
        if (byDate != 0) return byDate;
      }
      final byId = b.messageId.compareTo(a.messageId);
      if (byId != 0) return byId;
      return a.channelUsername.compareTo(b.channelUsername);
    });
    return [
      for (final post in all)
        () {
          final reasons = blockReasons(post);
          return ChannelEntry(
            post: post,
            blocked: reasons.isNotEmpty,
            reasons: List.unmodifiable(reasons),
            adSignals: List.unmodifiable(post.adSignals()),
          );
        }(),
    ];
  }

  int blockedCount() => entries().where((e) => e.blocked).length;

  int visibleCount() => entries().where((e) => !e.blocked).length;

  bool get hasAnyPosts => _feeds.values.any((f) => f.posts.isNotEmpty);

  Future<void> refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    _notify();
    try {
      await Future.wait([
        for (final sub in store.subscriptions) _fetchOne(sub),
      ]);
    } finally {
      _refreshing = false;
      _notify();
    }
  }

  Future<void> refreshOne(String key) async {
    final sub = store.findSubscription(key);
    if (sub == null) return;
    await _fetchOne(sub);
  }

  Future<void> loadMore(String key) async {
    final sub = store.findSubscription(key);
    final feed = _feeds[key];
    if (sub == null || feed == null || feed.nextBefore == null) return;
    if (_loadingMore[key] == true || _loading.contains(key)) return;
    await _fetchOne(sub, before: feed.nextBefore, append: true);
  }

  Future<void> _fetchOne(
    ChannelSubscription sub, {
    int? before,
    bool append = false,
  }) async {
    final key = sub.key;
    if (_loading.contains(key)) return;
    _loading.add(key);
    if (!append) _errors.remove(key);
    _notify();
    try {
      ChannelFeed? fetched;
      String? tdlibFallbackNotice;
      int? resolvedChatId;
      if (tdlib.isLoggedIn) {
        try {
          final td = await tdlib.fetchPosts(sub, limit: 30);
          resolvedChatId = td.chatId;
          var current = sub;
          // 邀请链接 / 公共用户名在 TDLib 里补充 chat_id、标题、用户名。
          await store.updateSubscription(
            current.key,
            username: td.username.isNotEmpty ? td.username : null,
            title: td.title,
            chatId: td.chatId,
          );
          current = _findMatchingSubscription(
                chatId: td.chatId,
                username: td.username,
                fallbackKey: key,
              ) ??
              current;
          fetched = ChannelFeed(
            username: td.username.isNotEmpty ? td.username : current.username,
            title: td.title,
            posts: td.posts,
            fetchedAt: DateTime.now(),
            fromTdlib: true,
            recognized: true,
          );
        } catch (error) {
          if (sub.username.isEmpty) rethrow;
          tdlibFallbackNotice = 'TDLib 读取失败，已显示公开预览';
          fetched = await fetcher.fetch(
            username: sub.username,
            baseUrl: store.prefs.baseUrl,
            before: before,
          );
        }
      } else if (sub.username.isNotEmpty) {
        fetched = await fetcher.fetch(
          username: sub.username,
          baseUrl: store.prefs.baseUrl,
          before: before,
        );
      } else {
        throw ChannelException(
          sub.inviteLink.isNotEmpty
              ? '这是私有频道邀请链接，需要先在「频道管理 → TDLib 登录与私有频道」完成登录'
              : '这个频道需要先登录 Telegram TDLib',
        );
      }
      if (!fetched.recognized) {
        throw ChannelException('找不到这个公开频道（用户名可能拼错，或它不是公开频道）');
      }
      if (!fetched.fromTdlib) {
        final title = fetched.title.trim();
        if (title.isNotEmpty && title != sub.title) {
          await store.updateSubscription(key, title: title);
        }
      }
      final targetKey =
          _findMatchingSubscription(
                chatId: resolvedChatId,
                username: fetched.username,
                fallbackKey: key,
              )?.key ??
          (fetched.username.isNotEmpty ? fetched.username : key);
      final previous = _feeds[targetKey] ?? _feeds[key];
      var next = fetched;
      if (append && previous != null) {
        final byId = <int, ChannelPost>{
          for (final p in previous.posts) p.messageId: p,
          for (final p in fetched.posts) p.messageId: p,
        };
        final merged = byId.values.toList()
          ..sort((a, b) => b.messageId.compareTo(a.messageId));
        next = previous.copyWith(
          title: fetched.title.isNotEmpty ? fetched.title : previous.title,
          posts: merged,
          nextBefore: fetched.nextBefore,
          fetchedAt: DateTime.now(),
          fromTdlib: fetched.fromTdlib,
        );
      }
      _feeds[targetKey] = next;
      _errors.remove(targetKey);
      if (tdlibFallbackNotice != null) _errors[targetKey] = tdlibFallbackNotice;
      if (fetched.webPreviewUnavailable) {
        final name = fetched.title.trim();
        _errors[targetKey] = name.isNotEmpty
            ? '已找到公开频道「$name」，但 Telegram 没有为它开启网页预览'
                  '（t.me/s 会跳到频道介绍页）；需要先完成 TDLib 登录才能读取帖子。'
            : '已找到这个公开频道，但 Telegram 没有为它开启网页预览；'
                  '需要先完成 TDLib 登录才能读取帖子。';
      }
      if (targetKey != key) {
        _feeds.remove(key);
        _errors.remove(key);
      }
    } catch (error) {
      _errors[key] = error is ChannelException
          ? error.message
          : '加载频道内容失败，请稍后重试';
    } finally {
      _loading.remove(key);
      _notify();
    }
  }

  /// 订阅的 key 会随 TDLib 解析结果变化（邀请链接 → chatId / 用户名），
  /// 所以按 chatId / 用户名重新找回当前条目。
  ChannelSubscription? _findMatchingSubscription({
    int? chatId,
    String username = '',
    String? fallbackKey,
  }) {
    for (final s in store.subscriptions) {
      if (chatId != null && s.chatId == chatId) return s;
      if (username.isNotEmpty && s.username == username) return s;
    }
    return fallbackKey == null ? null : store.findSubscription(fallbackKey);
  }

  Future<bool> subscribe(String input, {bool restricted = false}) async {
    final added = await store.addFromInput(input, restricted: restricted);
    final subs = store.subscriptions;
    final match = subs.where((s) {
      final text = input.trim();
      if (s.restricted != restricted) return false;
      final username = normalizeChannelUsername(text);
      if (username.isNotEmpty && s.username == username) return true;
      final invite = extractChannelInviteLink(text);
      return invite.isNotEmpty && s.inviteLink == invite;
    }).firstOrNull;
    if (match != null) {
      unawaited(refreshOne(match.key));
    }
    return added;
  }

  Future<void> removeSubscription(String key) async {
    await store.removeSubscription(key);
    _feeds.remove(key);
    _errors.remove(key);
  }

  Future<void> clearEverything() async {
    await store.clearSubscriptionsAndRules();
    _feeds.clear();
    _errors.clear();
    _loading.clear();
    _loadingMore.clear();
    _selectedKey = null;
    await tdlib.logoutAndClear();
    _notify();
  }

  Future<void> saveBaseUrl(String value) async {
    await store.setBaseUrl(value);
    // 地址变了，旧内容作废，让用户刷新。
    _feeds.clear();
    _errors.clear();
    _notify();
  }

  String exportClipboard() => store.exportClipboard();

  Future<({int channels, int rules})> importClipboard(String raw) async {
    final result = await store.importClipboard(raw);
    unawaited(refresh());
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    store.removeListener(_onStoreChanged);
    tdlib.removeListener(_onTdlibChanged);
    tdlib.dispose();
    store.dispose();
    super.dispose();
  }
}
