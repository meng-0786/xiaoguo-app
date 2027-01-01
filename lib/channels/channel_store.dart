import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'channel_models.dart';

class ChannelException implements Exception {
  ChannelException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Local storage for channel subscriptions / rules.
///
/// Kept separate from LocalStore settings/favorites on purpose: this data is
/// not part of App backup, WebDAV sync or exported snapshots. API credentials
/// never live here (they are in secure storage).
class ChannelStore extends ChangeNotifier {
  ChannelStore._(this._file, this._state);

  final File _file;
  ChannelStateSnapshot _state;
  Future<void> _queue = Future<void>.value();

  List<ChannelSubscription> get subscriptions => _state.subscriptions;
  List<ChannelRule> get rules => _state.rules;
  ChannelPrefs get prefs => _state.prefs;
  ChannelStateSnapshot get snapshot => _state;
  String get filePath => _file.path;

  static Future<ChannelStore> open({String profileId = ''}) async {
    final support = await getApplicationSupportDirectory();
    final safeProfile = profileId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final dir = Directory(
      path.join(
        support.path,
        'channels',
        safeProfile.isEmpty ? 'default' : safeProfile,
      ),
    );
    final file = File(path.join(dir.path, 'channels.json'));
    await dir.create(recursive: true);
    var state = const ChannelStateSnapshot();
    if (await file.exists()) {
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          state = ChannelStateSnapshot.fromJson(
            Map<String, Object?>.from(decoded),
          );
        }
      } catch (_) {
        // Corrupt file: keep a copy for troubleshooting instead of treating
        // garbage as subscribed channels.
        try {
          await file.copy('${file.path}.corrupt');
        } catch (_) {}
      }
    }
    return ChannelStore._(file, _dedupe(state));
  }

  /// Test helper with an injected file.
  @visibleForTesting
  static ChannelStore forFile(File file, {ChannelStateSnapshot? initial}) =>
      ChannelStore._(file, _dedupe(initial ?? const ChannelStateSnapshot()));

  @visibleForTesting
  static Future<ChannelStore> loadForFile(File file) async {
    var state = const ChannelStateSnapshot();
    if (await file.exists()) {
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          state = ChannelStateSnapshot.fromJson(
            Map<String, Object?>.from(decoded),
          );
        }
      } catch (_) {}
    }
    return ChannelStore._(file, _dedupe(state));
  }

  static ChannelStateSnapshot _dedupe(ChannelStateSnapshot state) {
    final subscriptions = <String, ChannelSubscription>{};
    for (final s in state.subscriptions) {
      if (s.key.isEmpty) continue;
      subscriptions[s.key] = s;
    }
    final rules = <String, ChannelRule>{};
    for (final r in state.rules) {
      if (r.pattern.trim().isEmpty) continue;
      rules[r.key] = ChannelRule(type: r.type, pattern: r.pattern.trim());
    }
    return ChannelStateSnapshot(
      subscriptions: List.unmodifiable(subscriptions.values),
      rules: List.unmodifiable(rules.values),
      prefs: state.prefs,
    );
  }

  Future<void> _mutate(void Function() change) {
    final completer = Completer<void>();
    _queue = _queue.then((_) async {
      try {
        final previous = _state;
        try {
          change();
          await _file.parent.create(recursive: true);
          await _file.writeAsString(_state.encode(), flush: true);
        } catch (error, stack) {
          _state = previous;
          completer.completeError(error, stack);
          return;
        }
        notifyListeners();
        completer.complete();
      } catch (error, stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  ChannelSubscription? findSubscription(String key) {
    for (final s in _state.subscriptions) {
      if (s.key == key) return s;
    }
    return null;
  }

  /// Add a public username or t.me link (also accepts private invite links,
  /// which require TDLib login to read). Returns true when newly added.
  Future<bool> addFromInput(String input, {bool restricted = false}) async {
    final text = input.trim();
    if (text.isEmpty) throw ChannelException('请输入频道用户名或链接');
    final invite = extractChannelInviteLink(text);
    if (invite.isNotEmpty) {
      final existing = _state.subscriptions
          .where((s) => s.inviteLink == invite)
          .firstOrNull;
      if (existing != null) {
        await updateSubscription(existing.key, restricted: restricted);
        return false;
      }
      await _mutate(() {
        _state = _withSubscriptions([
          ..._state.subscriptions,
          ChannelSubscription(
            inviteLink: invite,
            title: '',
            restricted: restricted,
            addedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        ]);
      });
      return true;
    }
    final username = normalizeChannelUsername(text);
    if (username.isEmpty || !isValidChannelUsername(username)) {
      throw ChannelException('频道用户名格式不正确，例如 telegram 或 t.me/durov');
    }
    final existing = _state.subscriptions
        .where((s) => s.username == username)
        .firstOrNull;
    if (existing != null) {
      await updateSubscription(existing.key, restricted: restricted);
      return false;
    }
    await _mutate(() {
      _state = _withSubscriptions([
        ..._state.subscriptions,
        ChannelSubscription(
          username: username,
          restricted: restricted,
          addedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      ]);
    });
    return true;
  }

  /// Add a channel resolved from TDLib (possibly a private channel with chatId).
  Future<bool> addTdlibChannel({
    required int chatId,
    String username = '',
    required String title,
    String inviteLink = '',
    bool restricted = false,
  }) async {
    final cleanUsername = normalizeChannelUsername(username);
    final existing = _state.subscriptions
        .where(
          (s) =>
              (cleanUsername.isNotEmpty && s.username == cleanUsername) ||
              (s.chatId != null && s.chatId == chatId) ||
              (inviteLink.isNotEmpty && s.inviteLink == inviteLink),
        )
        .firstOrNull;
    if (existing != null) {
      await updateSubscription(
        existing.key,
        username: cleanUsername.isEmpty ? null : cleanUsername,
        title: title,
        chatId: chatId,
        restricted: restricted,
      );
      return false;
    }
    await _mutate(() {
      _state = _withSubscriptions([
        ..._state.subscriptions,
        ChannelSubscription(
          username: cleanUsername,
          title: title,
          inviteLink: inviteLink,
          chatId: chatId,
          restricted: restricted,
          addedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      ]);
    });
    return true;
  }

  Future<void> updateSubscription(
    String key, {
    String? username,
    String? title,
    int? chatId,
    bool? restricted,
  }) async {
    final index = _state.subscriptions.indexWhere((s) => s.key == key);
    if (index < 0) return;
    final old = _state.subscriptions[index];
    final updated = old.copyWith(
      username: username,
      title: title,
      chatId: chatId,
      restricted: restricted,
    );
    final next = [..._state.subscriptions];
    next[index] = updated;
    final duplicate = next.indexWhere((s) => s.key != old.key && s.key == updated.key);
    if (duplicate >= 0) next.removeAt(duplicate);
    await _mutate(() {
      _state = _withSubscriptions(next);
    });
  }

  Future<void> removeSubscription(String key) async {
    if (!_state.subscriptions.any((s) => s.key == key)) return;
    await _mutate(() {
      _state = _withSubscriptions(
        _state.subscriptions.where((s) => s.key != key).toList(),
      );
    });
  }

  Future<void> addRule(ChannelRule rule) async {
    final value = ChannelRule(type: rule.type, pattern: rule.pattern.trim());
    final invalid = value.validate();
    if (invalid.isNotEmpty) throw ChannelException(invalid);
    if (_state.rules.any((r) => r.key == value.key)) return;
    await _mutate(() {
      _state = ChannelStateSnapshot(
        subscriptions: _state.subscriptions,
        rules: List.unmodifiable([..._state.rules, value]),
        prefs: _state.prefs,
      );
    });
  }

  Future<void> removeRule(ChannelRule rule) async {
    await _mutate(() {
      _state = ChannelStateSnapshot(
        subscriptions: _state.subscriptions,
        rules: List.unmodifiable(
          _state.rules.where((r) => r.key != rule.key).toList(),
        ),
        prefs: _state.prefs,
      );
    });
  }

  Future<void> setPrefs(ChannelPrefs prefs) async {
    await _mutate(() {
      _state = ChannelStateSnapshot(
        subscriptions: _state.subscriptions,
        rules: _state.rules,
        prefs: prefs,
      );
    });
  }

  Future<void> setAdDetection(bool value) =>
      setPrefs(_state.prefs.copyWith(adDetection: value));

  Future<void> setHideMode(ChannelHideMode value) =>
      setPrefs(_state.prefs.copyWith(hideMode: value));

  Future<void> setBaseUrl(String raw) async {
    final normalized = normalizeChannelBaseUrl(raw);
    if (normalized.isEmpty) {
      throw ChannelException(
        '网页访问地址不正确：这里只填网站地址，例如 https://t.me；'
        '频道用户名/链接请填到上方「添加公开频道」。',
      );
    }
    await setPrefs(_state.prefs.copyWith(baseUrl: normalized));
  }

  Future<void> clearSubscriptionsAndRules() async {
    await _mutate(() {
      _state = ChannelStateSnapshot(prefs: _state.prefs);
    });
  }

  ChannelStateSnapshot _withSubscriptions(List<ChannelSubscription> list) =>
      ChannelStateSnapshot(
        subscriptions: List.unmodifiable(list),
        rules: _state.rules,
        prefs: _state.prefs,
      );

  /// JSON for the clipboard: only channels/rules/prefs, never API credentials
  /// or TDLib session data.
  String exportClipboard() => jsonEncode({
    'format': 'xiaoguo-channels',
    'version': 1,
    'subscriptions': [for (final s in _state.subscriptions) s.toJson()],
    'rules': [for (final r in _state.rules) r.toJson()],
    'prefs': _state.prefs.toJson(),
  });

  /// Merge clipboard JSON into local state. Returns added channel/rule counts.
  Future<({int channels, int rules})> importClipboard(String raw) async {
    final text = raw.trim();
    if (text.isEmpty) throw ChannelException('剪贴板里没有导入内容');
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      throw ChannelException('剪贴板内容不是有效的频道导出数据');
    }
    if (decoded is! Map) {
      throw ChannelException('剪贴板内容不是有效的频道导出数据');
    }
    final map = Map<String, Object?>.from(decoded);
    final imported = ChannelStateSnapshot.fromJson(map);
    final subscriptions = [..._state.subscriptions];
    final existingSubs = {for (final s in subscriptions) s.key};
    var addedChannels = 0;
    for (final s in imported.subscriptions) {
      if (s.key.isEmpty) continue;
      if (s.username.isEmpty && s.inviteLink.isEmpty && s.chatId == null) {
        continue;
      }
      if (s.username.isNotEmpty && !isValidChannelUsername(s.username)) continue;
      if (existingSubs.add(s.key)) {
        subscriptions.add(s);
        addedChannels++;
      }
    }
    final rules = [..._state.rules];
    final existingRules = {for (final r in rules) r.key};
    var addedRules = 0;
    for (final r in imported.rules) {
      if (r.validate().isNotEmpty) continue;
      if (existingRules.add(r.key)) {
        rules.add(r);
        addedRules++;
      }
    }
    final importedPrefs = imported.prefs;
    final baseUrl = normalizeChannelBaseUrl(importedPrefs.baseUrl);
    final prefs = baseUrl.isEmpty
        ? _state.prefs
        : ChannelPrefs(
            baseUrl: baseUrl,
            adDetection: importedPrefs.adDetection,
            hideMode: importedPrefs.hideMode,
          );
    await _mutate(() {
      _state = ChannelStateSnapshot(
        subscriptions: List.unmodifiable(subscriptions),
        rules: List.unmodifiable(rules),
        prefs: prefs,
      );
    });
    return (channels: addedChannels, rules: addedRules);
  }
}
