import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import 'app_language.dart';
import 'source_modules.dart';
import 'vpn/subscription_manager.dart';

const moduleSubscriptionsKey = 'moduleSubscriptionsV1';
const moduleSubscriptionLimit = 50;

final _repositoryAuthority = RegExp(
  r'^https?://([^/?#]*)',
  caseSensitive: false,
);
final _githubRepo = RegExp(r'^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$');

/// 图三规则：普通 HTTP(S) 直链原样保留；GitHub 文件页转 raw，仓库主页
/// 自动补 HEAD/index.json。空白、带账号信息或非 HTTP(S) 全部拒绝。
String? normalizeModuleSubscriptionUrl(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty ||
      utf8.encode(trimmed).length > 2048 ||
      RegExp(r'[\\\s]').hasMatch(trimmed)) {
    return null;
  }
  final authority = _repositoryAuthority.firstMatch(trimmed)?.group(1);
  if (authority == null || authority.contains('@') || authority.endsWith(':')) {
    return null;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.host.isEmpty || uri.port < 1 || uri.port > 65535) {
    return null;
  }
  final host = uri.host.toLowerCase();
  final normalized = uri.replace(host: host).removeFragment();
  if (normalized.hasPort ||
      (host != 'github.com' && host != 'www.github.com')) {
    return normalized.toString();
  }
  final parts = normalized.path
      .replaceFirst(RegExp(r'^/+'), '')
      .replaceFirst(RegExp(r'/+$'), '')
      .split('/');
  if (parts.length < 2) return null;
  final repo = '${parts[0]}/${parts[1].replaceFirst(RegExp(r'\.git$'), '')}';
  if (!_githubRepo.hasMatch(repo) ||
      repo.endsWith('/.') ||
      repo.endsWith('/..')) {
    return null;
  }
  final String path;
  if (parts.length == 2) {
    path = 'HEAD/index.json';
  } else if (parts.length >= 5 && (parts[2] == 'raw' || parts[2] == 'blob')) {
    path = parts.skip(3).join('/');
  } else {
    return null;
  }
  return 'https://raw.githubusercontent.com/$repo/$path';
}

List<String> moduleSubscriptionAddresses(String normalized) {
  final uri = Uri.tryParse(normalized);
  if (uri == null ||
      uri.host != 'raw.githubusercontent.com' ||
      uri.pathSegments.length < 4) {
    return [normalized];
  }
  final repo = '${uri.pathSegments[0]}/${uri.pathSegments[1]}';
  final ref = uri.pathSegments[2];
  final path = uri.pathSegments.skip(3).join('/');
  final bust = DateTime.now().millisecondsSinceEpoch;
  return [
    '$normalized?v=$bust',
    'https://cdn.jsdelivr.net/gh/$repo@$ref/$path?v=$bust',
    'https://fastly.jsdelivr.net/gh/$repo@$ref/$path?v=$bust',
    'https://gh-proxy.org/https://raw.githubusercontent.com/$repo/$ref/$path',
  ];
}

class ModuleSubscription {
  const ModuleSubscription({
    this.id = '',
    required this.name,
    required this.url,
    this.note = '',
    this.priority = 0,
    this.enabled = true,
    this.checkUpdates = true,
    this.lastSyncedAt,
    this.lastError = '',
    this.moduleCount = 0,
  });

  factory ModuleSubscription.fromJson(Map<String, dynamic> json) =>
      ModuleSubscription(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        url: json['url'] as String? ?? '',
        note: json['note'] as String? ?? '',
        priority: json['priority'] as int? ?? 0,
        enabled: json['enabled'] != false,
        checkUpdates: json['checkUpdates'] != false,
        lastSyncedAt: switch (json['lastSyncedAt']) {
          final int millis when millis > 0 =>
            DateTime.fromMillisecondsSinceEpoch(millis),
          _ => null,
        },
        lastError: json['lastError'] as String? ?? '',
        moduleCount: json['moduleCount'] as int? ?? 0,
      );

  final String id;
  final String name;
  final String url;
  final String note;
  final int priority;
  final bool enabled;
  final bool checkUpdates;
  final DateTime? lastSyncedAt;
  final String lastError;
  final int moduleCount;

  String get owner => 'subscription:$id';

  ModuleSubscription copyWith({
    String? id,
    String? name,
    String? url,
    String? note,
    int? priority,
    bool? enabled,
    bool? checkUpdates,
    DateTime? lastSyncedAt,
    String? lastError,
    int? moduleCount,
  }) => ModuleSubscription(
    id: id ?? this.id,
    name: name ?? this.name,
    url: url ?? this.url,
    note: note ?? this.note,
    priority: priority ?? this.priority,
    enabled: enabled ?? this.enabled,
    checkUpdates: checkUpdates ?? this.checkUpdates,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    lastError: lastError ?? this.lastError,
    moduleCount: moduleCount ?? this.moduleCount,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'note': note,
    'priority': priority,
    'enabled': enabled,
    'checkUpdates': checkUpdates,
    if (lastSyncedAt != null)
      'lastSyncedAt': lastSyncedAt!.millisecondsSinceEpoch,
    'lastError': lastError,
    'moduleCount': moduleCount,
  };
}

List<ModuleSubscription> readModuleSubscriptions(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) return const [];
  try {
    final values = jsonDecode(raw);
    if (values is! List) return const [];
    final out = <ModuleSubscription>[];
    final ids = <String>{};
    for (final row in values) {
      if (row is! Map) continue;
      final item = ModuleSubscription.fromJson(Map<String, dynamic>.from(row));
      if (item.id.isEmpty ||
          item.name.trim().isEmpty ||
          normalizeModuleSubscriptionUrl(item.url) == null ||
          !ids.add(item.id)) {
        continue;
      }
      out.add(item);
    }
    return List.unmodifiable(out);
  } catch (_) {
    return const [];
  }
}

List<ModuleSubscription> loadModuleSubscriptions(
  SharedPreferences preferences,
) => readModuleSubscriptions(preferences.getString(moduleSubscriptionsKey));

Future<void> saveModuleSubscriptions(
  SharedPreferences preferences,
  List<ModuleSubscription> subscriptions,
) => preferences.setString(
  moduleSubscriptionsKey,
  jsonEncode([for (final item in subscriptions) item.toJson()]),
);

String newModuleSubscriptionId() =>
    'repo-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

String? validateModuleSubscription({
  required String name,
  required String url,
  required int priority,
  required String note,
  List<ModuleSubscription> existing = const [],
  String? editingId,
}) {
  final cleanName = name.trim();
  if (cleanName.isEmpty || cleanName.runes.length > 64) {
    return tr('请输入 1 至 64 字符的订阅源名称');
  }
  final normalized = normalizeModuleSubscriptionUrl(url);
  if (normalized == null) {
    return tr('请输入有效的 HTTP 或 HTTPS 订阅源链接');
  }
  if (existing.any((item) => item.id != editingId && item.url == normalized)) {
    return tr('这个订阅源链接已经添加过了');
  }
  if (priority < -9999 || priority > 9999) return tr('优先级需在 -9999 到 9999 之间');
  if (note.runes.length > 200) return tr('备注不能超过 200 字');
  return null;
}

class ModuleSubscriptionIndex {
  const ModuleSubscriptionIndex(this.name, this.entries);
  final String name;
  final List<ModuleIndexEntry> entries;
}

Future<Uint8List> _downloadSubscription(Uri uri) async {
  final addresses = moduleSubscriptionAddresses(uri.toString());
  Object? last;
  for (final address in addresses) {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..findProxy = VpnController.instance.findProxyForUtility;
    try {
      final request = await client.getUrl(Uri.parse(address));
      request.headers.set(HttpHeaders.userAgentHeader, 'guoapp');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode != 200) {
        await response.drain<void>();
        throw Exception('HTTP ${response.statusCode}');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        bytes.add(chunk);
        if (bytes.length > 2 << 20) throw Exception(tr('订阅索引过大'));
      }
      return bytes.takeBytes();
    } catch (error) {
      last = error;
    } finally {
      client.close(force: true);
    }
  }
  throw Exception(last ?? tr('读取订阅索引失败'));
}

String? _text(Map row, List<String> keys) {
  for (final key in keys) {
    final value = row[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
    if (value is num) return '$value';
  }
  return null;
}

ModuleSubscriptionIndex parseModuleSubscriptionIndex(
  String raw,
  String baseUrl,
) {
  final decoded = jsonDecode(raw);
  final Map<Object?, Object?> root;
  final List<Object?> rows;
  if (decoded is List) {
    root = const {};
    rows = decoded;
  } else if (decoded is Map) {
    root = decoded;
    final modules =
        decoded['modules'] ?? decoded['items'] ?? decoded['packages'];
    if (modules is! List) throw const FormatException('索引缺少 modules 列表');
    rows = modules;
  } else {
    throw const FormatException('订阅索引不是有效的 JSON 对象或列表');
  }
  final base = Uri.parse(baseUrl);
  final entries = <ModuleIndexEntry>[];
  final seen = <String>{};
  for (final rawRow in rows) {
    if (rawRow is! Map) continue;
    final row = Map<String, dynamic>.from(rawRow);
    final id = _text(row, ['id', 'module', 'slug']);
    if (id == null) continue;
    final name = _text(row, ['name', 'title']) ?? id;
    final version = _text(row, ['version', 'ver']) ?? '';
    final repo = _text(row, ['repo', 'repository']) ?? '';
    final tag = _text(row, ['tag', 'ref', 'branch']) ?? '';
    final modulePath = (_text(row, ['path', 'dir', 'folder']) ?? '')
        .replaceFirst(RegExp(r'^/+|/+$'), '');
    final digests = <String, String>{
      if (row['sha256'] case final Map values)
        for (final item in values.entries)
          if (item.value is String) '${item.key}': item.value as String,
    };
    var download = _text(row, [
      'downloadUrl',
      'download_url',
      'zipUrl',
      'zip_url',
      'url',
      'packageURL',
      'packageUrl',
      'zip',
    ]);
    if (download != null) {
      final parsed = Uri.tryParse(download);
      if (parsed != null && !parsed.hasScheme) {
        download = base.resolveUri(parsed).toString();
      }
    } else if (_githubRepo.hasMatch(repo) && tag.isEmpty) {
      // 旧式仓库只有 main，没有写 tag：退回整仓源码 zip。
      download = 'https://codeload.github.com/$repo/zip/main';
    }
    final repoFiles =
        download == null && _githubRepo.hasMatch(repo) && tag.isNotEmpty;
    if (download == null && !repoFiles) continue;
    final parsed = download == null ? null : Uri.tryParse(download);
    if (download != null &&
        (parsed == null ||
            (parsed.scheme != 'http' && parsed.scheme != 'https'))) {
      continue;
    }
    if (!seen.add(id)) continue;
    entries.add(
      ModuleIndexEntry(
        id: id,
        name: name,
        version: version,
        description: _text(row, ['description', 'desc']) ?? '',
        repo: repo.isNotEmpty ? repo : 'subscription/$id',
        owner: 'pending:${baseUrl.hashCode}',
        downloadUrl: download ?? '',
        repoTag: repoFiles ? tag : '',
        repoPath: repoFiles ? modulePath : '',
        sha256: repoFiles ? digests : const {},
        adult:
            row['adult'] == true ||
            row['nsfw'] == true ||
            row['restricted'] == true,
      ),
    );
  }
  final name = root['name'] ?? root['title'];
  return ModuleSubscriptionIndex(
    name is String ? name.trim() : '',
    List.unmodifiable(entries),
  );
}

/// 所有者是订阅源的稳定 id；解析时先临时占位，再统一改写成最终 owner。
ModuleSubscriptionIndex bindSubscriptionIndex(
  ModuleSubscription subscription,
  ModuleSubscriptionIndex index,
) => ModuleSubscriptionIndex(index.name, [
  for (final entry in index.entries)
    ModuleIndexEntry(
      id: entry.id,
      name: entry.name,
      version: entry.version,
      description: entry.description,
      repo: entry.repo,
      owner: subscription.owner,
      downloadUrl: entry.downloadUrl,
      repoTag: entry.repoTag,
      repoPath: entry.repoPath,
      sha256: entry.sha256,
      adult: entry.adult,
    ),
]);

Future<ModuleSubscriptionIndex> fetchModuleSubscription(
  ModuleSubscription subscription,
) async {
  final normalized = normalizeModuleSubscriptionUrl(subscription.url);
  if (normalized == null) throw FormatException(tr('订阅源链接无效'));
  final raw = await _downloadSubscription(Uri.parse(normalized));
  final parsed = parseModuleSubscriptionIndex(
    utf8.decode(raw, allowMalformed: true),
    normalized,
  );
  return bindSubscriptionIndex(subscription, parsed);
}

typedef ModuleSubscriptionSync = ({
  List<ModuleIndexEntry> entries,
  List<String> warnings,
  List<ModuleSubscription> subscriptions,
});

Future<ModuleSubscriptionSync> syncModuleSubscriptions(
  SharedPreferences preferences, {
  required bool force,
}) async {
  final original = loadModuleSubscriptions(preferences);
  final ordered = [...original]
    ..sort((a, b) => b.priority.compareTo(a.priority));
  final updated = {for (final item in original) item.id: item};
  final entries = <ModuleIndexEntry>[];
  final warnings = <String>[];
  for (final item in ordered) {
    if (!item.enabled) continue;
    try {
      final result = await fetchModuleSubscription(item);
      entries.addAll(result.entries);
      updated[item.id] = item.copyWith(
        lastSyncedAt: DateTime.now(),
        lastError: '',
        moduleCount: result.entries.length,
      );
    } catch (error) {
      final message = '$error'.replaceFirst('Exception: ', '');
      updated[item.id] = item.copyWith(lastError: message);
      warnings.add(tr('{0}：{1}', [item.name, message]));
    }
  }
  final next = [for (final item in original) updated[item.id] ?? item];
  await saveModuleSubscriptions(preferences, next);
  return (entries: entries, warnings: warnings, subscriptions: next);
}
