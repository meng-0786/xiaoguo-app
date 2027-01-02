import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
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

// GitHub 订阅 token 不进 SharedPreferences / 备份 / 订阅源 JSON；按订阅源
// 稳定 id 分开存放在系统安全存储。读取失败时当作未配置，不泄露异常内容。
const _moduleGithubTokenPrefix = 'xiaoguo.moduleSubscription.githubToken.';

abstract class ModuleSubscriptionTokenStore {
  Future<String?> read(String subscriptionId);
  Future<void> write(String subscriptionId, String token);
  Future<void> delete(String subscriptionId);
}

class SecureModuleSubscriptionTokenStore
    implements ModuleSubscriptionTokenStore {
  const SecureModuleSubscriptionTokenStore();
  static const _storage = FlutterSecureStorage();
  String _key(String id) => '$_moduleGithubTokenPrefix$id';
  @override
  Future<String?> read(String subscriptionId) =>
      _storage.read(key: _key(subscriptionId));
  @override
  Future<void> write(String subscriptionId, String token) =>
      _storage.write(key: _key(subscriptionId), value: token);
  @override
  Future<void> delete(String subscriptionId) =>
      _storage.delete(key: _key(subscriptionId));
}

/// 测试可替换成内存实现；正式始终走系统安全存储。
ModuleSubscriptionTokenStore moduleSubscriptionTokenStore =
    const SecureModuleSubscriptionTokenStore();

String normalizeModuleGithubToken(String raw) => raw.trim();

String? validateModuleGithubToken(String raw) {
  final token = normalizeModuleGithubToken(raw);
  if (token.isEmpty) return null;
  if (token.length > 512 ||
      RegExp(r'[\s\u0000-\u001f\u007f]').hasMatch(token)) {
    return tr('GitHub token 格式无效，请粘贴完整的 fine-grained token');
  }
  return null;
}

Future<String> loadModuleSubscriptionToken(String subscriptionId) async {
  if (subscriptionId.isEmpty) return '';
  try {
    return normalizeModuleGithubToken(
      await moduleSubscriptionTokenStore.read(subscriptionId) ?? '',
    );
  } catch (_) {
    return '';
  }
}

Future<void> saveModuleSubscriptionToken(
  String subscriptionId,
  String rawToken,
) async {
  final token = normalizeModuleGithubToken(rawToken);
  if (token.isEmpty) {
    await moduleSubscriptionTokenStore.delete(subscriptionId);
  } else {
    await moduleSubscriptionTokenStore.write(subscriptionId, token);
  }
}

Future<void> deleteModuleSubscriptionToken(String subscriptionId) =>
    moduleSubscriptionTokenStore.delete(subscriptionId);

bool isGitHubAuthHost(Uri uri) {
  // 只对 HTTPS GitHub 域名附带 token；明文 HTTP 即使同域也不认证。
  if (uri.scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  return host == 'github.com' ||
      host.endsWith('.github.com') ||
      host == 'githubusercontent.com' ||
      host.endsWith('.githubusercontent.com') ||
      host == 'githubassets.com' ||
      host.endsWith('.githubassets.com');
}

/// 把 raw.githubusercontent.com/... 转成 GitHub Contents 原始媒体接口；
/// 私有仓库带 token 时优先走它，避免公开 CDN 拿到私有内容。
Uri? githubRawApiUri(Uri raw) {
  if (raw.host.toLowerCase() != 'raw.githubusercontent.com') return null;
  final parts = raw.pathSegments;
  if (parts.length < 4 || parts[0].isEmpty || parts[1].isEmpty) return null;
  final ref = parts[2];
  return Uri(
    scheme: 'https',
    host: 'api.github.com',
    pathSegments: ['repos', parts[0], parts[1], 'contents', ...parts.skip(3)],
    queryParameters: ref == 'HEAD' ? null : {'ref': ref},
  );
}

class ModuleSubscriptionException implements Exception {
  const ModuleSubscriptionException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}

String _subscriptionHttpError(
  int status, {
  required bool tokenSent,
  required bool githubContext,
}) {
  if (status == 401) return tr('GitHub token 无效或已过期（HTTP 401）');
  if (status == 403) {
    return tokenSent
        ? tr('GitHub token 无权限或访问受限（HTTP 403）')
        : tr('访问被拒绝（HTTP 403）');
  }
  if (status == 404) {
    if (tokenSent) {
      return tr('GitHub 仓库不可见或 token 无权限（HTTP 404）');
    }
    if (githubContext) {
      return tr('无法访问订阅源：仓库不存在或为私有仓库（HTTP 404）；私有仓库请填写 GitHub token');
    }
    return tr('订阅源不存在或无法访问（HTTP 404）');
  }
  return tr('订阅源请求失败（HTTP {0}）', [status]);
}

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

Future<Uint8List> _downloadSubscription(
  Uri uri, {
  String githubToken = '',
}) async {
  final token = normalizeModuleGithubToken(githubToken);
  final authenticated = token.isNotEmpty && isGitHubAuthHost(uri);
  final addresses = <String>[];
  if (authenticated) {
    final api = githubRawApiUri(uri);
    if (api != null) addresses.add(api.toString());
    addresses.add(uri.toString());
  } else {
    addresses.addAll(moduleSubscriptionAddresses(uri.toString()));
  }
  Object? last;
  for (final address in addresses) {
    final current = Uri.parse(address);
    final apiContents =
        current.host == 'api.github.com' && current.path.contains('/contents/');
    try {
      return await _downloadSubscriptionBytes(
        current,
        githubToken: authenticated ? token : '',
        accept: apiContents ? 'application/vnd.github.raw' : 'application/json',
        maxBytes: 2 << 20,
        githubContext: isGitHubAuthHost(uri),
      );
    } catch (error) {
      last = error;
      // API 明确返回 401，说明 token 无效；不再拿同一个 token 试 raw。
      if (error is ModuleSubscriptionException &&
          apiContents &&
          error.statusCode == 401) {
        break;
      }
    }
  }
  if (last is ModuleSubscriptionException) throw last;
  throw ModuleSubscriptionException('${last ?? tr('读取订阅索引失败')}');
}

Future<Uint8List> _downloadSubscriptionBytes(
  Uri uri, {
  required String githubToken,
  required String accept,
  required int maxBytes,
  required bool githubContext,
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..findProxy = VpnController.instance.findProxyForUtility;
  try {
    var current = uri;
    for (var hop = 0; hop <= 5; hop++) {
      final request = await client.getUrl(current);
      request.headers.set(HttpHeaders.userAgentHeader, 'guoapp');
      request.headers.set(HttpHeaders.acceptHeader, accept);
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final tokenSent = githubToken.isNotEmpty && isGitHubAuthHost(current);
      if (tokenSent) {
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer $githubToken',
        );
      }
      // 手动跟重定向：只给 GitHub 域名带 token，绝不把 token 转发到
      // jsDelivr / gh-proxy / 第三方下载站。
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      final status = response.statusCode;
      if (status == 301 ||
          status == 302 ||
          status == 303 ||
          status == 307 ||
          status == 308) {
        await response.drain<void>();
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null || location.isEmpty) {
          throw ModuleSubscriptionException(tr('订阅源重定向地址无效'));
        }
        final next = current.resolve(location);
        if (next.scheme != 'http' && next.scheme != 'https') {
          throw ModuleSubscriptionException(tr('订阅源重定向地址无效'));
        }
        current = next;
        continue;
      }
      if (status != 200) {
        await response.drain<void>();
        throw ModuleSubscriptionException(
          _subscriptionHttpError(
            status,
            tokenSent: tokenSent,
            githubContext: githubContext,
          ),
          statusCode: status,
        );
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        bytes.add(chunk);
        if (bytes.length > maxBytes) {
          throw ModuleSubscriptionException(tr('订阅文件过大'));
        }
      }
      return bytes.takeBytes();
    }
    throw ModuleSubscriptionException(tr('订阅源重定向次数过多'));
  } finally {
    client.close(force: true);
  }
}

/// 订阅条目下载专用：私有 GitHub 源只走认证的 raw/API 地址，不回退公开镜像。
Future<Uint8List> fetchAuthenticatedModuleResource(
  Uri uri, {
  required String githubToken,
  int maxBytes = 8 << 20,
}) async {
  final token = normalizeModuleGithubToken(githubToken);
  if (token.isEmpty) throw const ModuleSubscriptionException('缺少 GitHub token');
  if (!isGitHubAuthHost(uri)) {
    throw ModuleSubscriptionException(tr('这个下载地址不是 GitHub，已拒绝发送 token'));
  }
  final api = githubRawApiUri(uri);
  final addresses = <Uri>[if (api != null) api, uri];
  Object? last;
  for (final current in addresses) {
    final apiContents =
        current.host == 'api.github.com' && current.path.contains('/contents/');
    try {
      return await _downloadSubscriptionBytes(
        current,
        githubToken: token,
        accept: apiContents
            ? 'application/vnd.github.raw'
            : 'application/octet-stream',
        maxBytes: maxBytes,
        githubContext: true,
      );
    } catch (error) {
      last = error;
      if (error is ModuleSubscriptionException &&
          apiContents &&
          error.statusCode == 401) {
        break;
      }
    }
  }
  if (last is ModuleSubscriptionException) throw last;
  throw ModuleSubscriptionException('${last ?? tr('下载订阅文件失败')}');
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

/// 有些模块仓库没有 index.json（例如 Mnyyds/huangguo-sanyuan），
/// 只有根目录的 manifest.json + main.js。把这样的一份模块仓库当作
/// 单模块订阅索引，校验值按本次读到的两个文件生成；安装时仍会重新
/// 下载并按这里记录的 SHA-256 校验。
ModuleIndexEntry? parseSingleModuleSubscription({
  required List<int> manifest,
  required List<int> code,
  required String repo,
  required String ref,
  String path = '',
}) {
  if (manifest.isEmpty ||
      code.isEmpty ||
      ref.trim().isEmpty ||
      !_githubRepo.hasMatch(repo)) {
    return null;
  }
  try {
    final json = jsonDecode(utf8.decode(manifest, allowMalformed: true));
    if (json is! Map) return null;
    final id = (json['id'] as String? ?? '').trim();
    final name = (json['name'] as String? ?? '').trim();
    final version = (json['version'] as String? ?? '').trim();
    final description = json['description'] as String? ?? '';
    if (id.isEmpty || name.isEmpty || version.isEmpty) return null;
    return ModuleIndexEntry(
      id: id,
      name: name,
      version: version,
      description: description,
      repo: repo,
      repoTag: ref,
      repoPath: path,
      sha256: {
        'manifest.json': crypto.sha256.convert(manifest).toString(),
        'main.js': crypto.sha256.convert(code).toString(),
      },
      adult: json['adult'] == true,
    );
  } catch (_) {
    return null;
  }
}

/// GitHub 模块仓库被当作订阅源时，如果没有 index.json，就尝试把同目录
/// 的 manifest.json + main.js 当作一个单模块索引。只接受 GitHub raw
/// 地址；其它索引源保持原来的严格 JSON 订阅格式。
Future<ModuleSubscriptionIndex?> _fetchSingleModuleRepoSubscription(
  Uri uri, {
  String githubToken = '',
}) async {
  if (uri.host.toLowerCase() != 'raw.githubusercontent.com') return null;
  final parts = uri.pathSegments;
  if (parts.length < 4 || parts.last != 'index.json') return null;
  final repo = '${parts[0]}/${parts[1]}';
  if (!_githubRepo.hasMatch(repo)) return null;
  final ref = parts[2];
  final folder = parts.sublist(3, parts.length - 1);
  String sibling(String name) => uri
      .replace(pathSegments: [...parts.take(parts.length - 1), name])
      .toString();
  final manifest = await _downloadSubscription(
    Uri.parse(sibling('manifest.json')),
    githubToken: githubToken,
  );
  final code = await _downloadSubscription(
    Uri.parse(sibling('main.js')),
    githubToken: githubToken,
  );
  final entry = parseSingleModuleSubscription(
    manifest: manifest,
    code: code,
    repo: repo,
    ref: ref,
    path: folder.isEmpty ? '' : folder.join('/'),
  );
  if (entry == null) return null;
  return ModuleSubscriptionIndex(entry.name, [entry]);
}

Future<ModuleSubscriptionIndex> fetchModuleSubscription(
  ModuleSubscription subscription, {
  String githubToken = '',
}) async {
  final normalized = normalizeModuleSubscriptionUrl(subscription.url);
  if (normalized == null) throw FormatException(tr('订阅源链接无效'));
  final uri = Uri.parse(normalized);
  try {
    final raw = await _downloadSubscription(uri, githubToken: githubToken);
    final parsed = parseModuleSubscriptionIndex(
      utf8.decode(raw, allowMalformed: true),
      normalized,
    );
    return bindSubscriptionIndex(subscription, parsed);
  } catch (_) {
    // GitHub 仓库主页会被规范化成 HEAD/index.json。单模块仓库没有
    // index.json，但根目录有 manifest.json/main.js，兼容这种仓库链接。
    try {
      final single = await _fetchSingleModuleRepoSubscription(
        uri,
        githubToken: githubToken,
      );
      if (single != null) {
        return bindSubscriptionIndex(subscription, single);
      }
    } catch (_) {
      // 回退也失败时保留原索引读取错误，便于用户判断链接问题。
    }
    rethrow;
  }
}

Future<String> moduleSubscriptionTokenForOwner(String owner) {
  const prefix = 'subscription:';
  if (!owner.startsWith(prefix)) return Future.value('');
  return loadModuleSubscriptionToken(owner.substring(prefix.length));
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
      final token = await loadModuleSubscriptionToken(item.id);
      final result = await fetchModuleSubscription(item, githubToken: token);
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
