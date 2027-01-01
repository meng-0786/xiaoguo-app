import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tdlib/td_raw.dart' as td;

import 'channel_models.dart';
import 'channel_store.dart';

/// 安全存储抽象：真实实现走 flutter_secure_storage，测试可注入内存实现。
abstract class ChannelSecretStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterChannelSecretStorage implements ChannelSecretStorage {
  const FlutterChannelSecretStorage();

  static const _storage = FlutterSecureStorage();
  static const _prefix = 'xiaoguo.channel.tdlib.';

  @override
  Future<String?> read(String key) => _storage.read(key: '$_prefix$key');
  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: '$_prefix$key', value: value);
  @override
  Future<void> delete(String key) => _storage.delete(key: '$_prefix$key');
}

class MemoryChannelSecretStorage implements ChannelSecretStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

class ChannelDownloadCancelled implements Exception {
  @override
  String toString() => '已取消下载';
}

class ChannelDownloadProgress {
  const ChannelDownloadProgress({this.downloaded = 0, this.total = 0});
  final int downloaded;
  final int total;
  double get fraction =>
      total > 0 ? (downloaded / total).clamp(0.0, 1.0) : 0.0;
}

class _ActiveDownload {
  _ActiveDownload(this.progress, this.expectedSize);
  final ValueNotifier<ChannelDownloadProgress> progress;
  int expectedSize;
  bool cancelled = false;
}

class ChannelTdlibFetch {
  const ChannelTdlibFetch({
    required this.chatId,
    required this.title,
    required this.username,
    required this.posts,
  });
  final int chatId;
  final String title;
  final String username;
  final List<ChannelPost> posts;
}

/// TDLib 接入层：凭据只从本机安全存储读写，TDLib 数据库/文件只在应用私有目录。
/// 任何日志、异常文本都不会带上 api_id/api_hash、手机号、验证码或 2FA 密码。
class ChannelTdlibService extends ChangeNotifier {
  ChannelTdlibService({
    ChannelSecretStorage? secrets,
    Future<Directory> Function()? supportDirectory,
  }) : _secrets = secrets ?? const FlutterChannelSecretStorage(),
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  static const _apiIdKey = 'api_id';
  static const _apiHashKey = 'api_hash';
  static const _dbKeyKey = 'db_encryption_key';
  static const _rootFolder = 'tdlib_channels';

  final ChannelSecretStorage _secrets;
  final Future<Directory> Function() _supportDirectory;

  String? _apiId;
  String? _apiHash;
  String? _dbKey;
  bool _secretsLoaded = false;
  bool _disposed = false;
  td.TdClient? _client;
  StreamSubscription<td.TdJson>? _updates;
  StreamSubscription<Object>? _tdlibErrors;
  Future<void>? _starting;
  int _generation = 0;

  ChannelTdlibStage _stage = ChannelTdlibStage.notConfigured;
  String _error = '';
  String _detail = '';
  String _meName = '';
  String _meUsername = '';
  String _phoneHint = '';
  String _codeHint = '';
  String _passwordHint = '';
  String _emailHint = '';
  String _connection = '';
  final Map<int, _ActiveDownload> _activeDownloads = {};
  final Map<int, Future<String?>> _thumbnailFutures = {};

  ChannelTdlibStage get stage => _stage;
  String get error => _error;
  String get detail => _detail;
  String get meName => _meName;
  String get meUsername => _meUsername;
  String get phoneHint => _phoneHint;
  String get codeHint => _codeHint;
  String get passwordHint => _passwordHint;
  String get emailHint => _emailHint;
  String get connectionState => _connection;
  bool get hasCredentials =>
      _apiId != null && _apiId!.isNotEmpty && _apiHash != null && _apiHash!.isNotEmpty;
  bool get secretsLoaded => _secretsLoaded;
  bool get isLoggedIn => _stage == ChannelTdlibStage.ready;
  bool get isRunning =>
      _stage != ChannelTdlibStage.notConfigured &&
      _stage != ChannelTdlibStage.saved &&
      _stage != ChannelTdlibStage.closed &&
      _stage != ChannelTdlibStage.error;

  String get credentialSummary =>
      hasCredentials ? '已填写 api_id / api_hash（仅本机）' : '未填写 api_id / api_hash';

  String get statusText {
    if (_error.isNotEmpty) return _error;
    if (_detail.isNotEmpty) return _detail;
    return _stage.statusText;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> init() async {
    if (_secretsLoaded) return;
    try {
      _apiId = await _secrets.read(_apiIdKey);
      _apiHash = await _secrets.read(_apiHashKey);
      _dbKey = await _secrets.read(_dbKeyKey);
    } catch (_) {
      _apiId = null;
      _apiHash = null;
      _dbKey = null;
    }
    _secretsLoaded = true;
    _stage = hasCredentials
        ? ChannelTdlibStage.saved
        : ChannelTdlibStage.notConfigured;
    _notify();
  }

  bool _validApiId(String value) {
    final parsed = int.tryParse(value.trim());
    return parsed != null && parsed > 0;
  }

  bool _validApiHash(String value) =>
      RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(value.trim());

  /// 保存到本机安全存储。校验失败只返回中文原因，不回显输入内容。
  Future<void> saveCredentials(String apiId, String apiHash) async {
    await init();
    final id = apiId.trim();
    final hash = apiHash.trim().toLowerCase();
    if (!_validApiId(id)) {
      throw ChannelException('api_id 必须是数字（从 my.telegram.org 申请）');
    }
    if (!_validApiHash(hash)) {
      throw ChannelException('api_hash 必须是 32 位十六进制字符');
    }
    final changed = id != _apiId || hash != _apiHash;
    if (!changed && _client != null && !_client!.isClosed) {
      // 同一组凭据且客户端正在运行/已登录：只更新提示，不把状态重置成「仅保存」。
      _detail = '凭据已保存到本机（不会进入备份、WebDAV 或日志）';
      _notify();
      return;
    }
    if (changed && _client != null) {
      await _closeClient(deleteDatabase: true);
    }
    await _secrets.write(_apiIdKey, id);
    await _secrets.write(_apiHashKey, hash);
    _apiId = id;
    _apiHash = hash;
    _stage = ChannelTdlibStage.saved;
    _error = '';
    _detail = '凭据已保存到本机（不会进入备份、WebDAV 或日志）';
    _notify();
  }

  Future<String> _ensureDbKey() async {
    if (_dbKey != null && _dbKey!.isNotEmpty) return _dbKey!;
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    final key = base64Encode(bytes);
    await _secrets.write(_dbKeyKey, key);
    _dbKey = key;
    return key;
  }

  Future<({String db, String files, String root})> _directories() async {
    final support = await _supportDirectory();
    final root = p.join(support.path, _rootFolder);
    final db = p.join(root, 'db');
    final files = p.join(root, 'files');
    await Directory(db).create(recursive: true);
    await Directory(files).create(recursive: true);
    return (db: db, files: files, root: root);
  }

  /// 启动 TDLib 客户端。凭据缺失时明确报错，不会尝试匿名启动。
  Future<void> start() async {
    await init();
    if (!hasCredentials) {
      _stage = ChannelTdlibStage.notConfigured;
      _error = '请先填写 api_id 和 api_hash';
      _notify();
      return;
    }
    if (_starting != null) return _starting;
    final existing = _client;
    if (existing != null && !existing.isClosed && _stage != ChannelTdlibStage.error) {
      return;
    }
    if (existing != null && !existing.isClosed) {
      await _closeClient();
    }
    final future = _startClient();
    _starting = future;
    try {
      await future;
    } finally {
      if (identical(_starting, future)) _starting = null;
    }
  }

  Future<void> _startClient() async {
    final generation = ++_generation;
    _stage = ChannelTdlibStage.starting;
    _error = '';
    _detail = '正在启动 TDLib…';
    _notify();
    try {
      final dirs = await _directories();
      final key = await _ensureDbKey();
      if (generation != _generation) return;
      final tdlib = await td.Tdlib.start(logVerbosityLevel: 0);
      if (generation != _generation) return;
      final client = tdlib.createClient();
      _client = client;
      _updates = client.raw.updates.listen(_onUpdate);
      _tdlibErrors ??= tdlib.errors.listen((Object _) {
        if (_client == null || _disposed) return;
        _error = 'TDLib 连接出现异常，请重试';
        _stage = ChannelTdlibStage.error;
        _notify();
      });
      final state = await client.raw.invoke({
        '@type': 'getAuthorizationState',
      });
      if (generation != _generation) return;
      if (state['@type'] == 'error') {
        throw ChannelException(_tdError(state));
      }
      await _applyAuthorizationState(state, generation, dirs: dirs, key: key);
    } catch (error) {
      if (generation != _generation) return;
      _stage = ChannelTdlibStage.error;
      _error = error is ChannelException
          ? error.message
          : 'TDLib 启动失败，请检查网络或稍后重试';
      _detail = '';
      _notify();
    }
  }

  void _onUpdate(td.TdJson update) {
    final type = update['@type'];
    if (type == 'updateAuthorizationState') {
      final state = _asMap(update['authorization_state']);
      if (state != null) {
        unawaited(_applyAuthorizationState(state, _generation));
      }
      return;
    }
    if (type == 'updateFile') {
      final file = _asMap(update['file']);
      if (file != null) _onFileUpdate(file);
      return;
    }
    if (type == 'updateConnectionState') {
      final state = _asMap(update['state']);
      final next = (state?['@type'] ?? '').toString();
      if (next != _connection) {
        _connection = next;
        _notify();
      }
    }
  }

  Future<void> _applyAuthorizationState(
    Map<String, dynamic> state,
    int generation, {
    ({String db, String files, String root})? dirs,
    String? key,
  }) async {
    if (generation != _generation) return;
    final type = (state['@type'] ?? '').toString();
    final stage = ChannelTdlibStage.fromAuthorizationType(type);
    if (stage == ChannelTdlibStage.needParameters) {
      if (_parametersPending) return;
      _parametersPending = true;
      _stage = ChannelTdlibStage.needParameters;
      _detail = '正在初始化 TDLib 本机数据库…';
      _notify();
      try {
        final d = dirs ?? await _directories();
        final encryptionKey = key ?? await _ensureDbKey();
        if (generation != _generation) return;
        await _call('setTdlibParameters', {
          'use_test_dc': false,
          'database_directory': d.db,
          'files_directory': d.files,
          'database_encryption_key': encryptionKey,
          'use_file_database': true,
          'use_chat_info_database': true,
          'use_message_database': true,
          'use_secret_chats': false,
          'api_id': int.parse(_apiId!),
          'api_hash': _apiHash!,
          'system_language_code': 'zh-hans',
          'device_model': 'Xiaoguo Android',
          'system_version': 'Linux',
          'application_version': '3.9.0',
        });
      } catch (error) {
        if (generation == _generation) {
          _stage = ChannelTdlibStage.error;
          _error = error is ChannelException
              ? error.message
              : 'TDLib 参数设置失败';
          _detail = '';
          _notify();
        }
      } finally {
        _parametersPending = false;
      }
      return;
    }
    if (stage == ChannelTdlibStage.ready) {
      _stage = ChannelTdlibStage.ready;
      _error = '';
      _detail = '';
      _notify();
      unawaited(_loadMe(generation));
      return;
    }
    _stage = stage;
    _error = '';
    switch (stage) {
      case ChannelTdlibStage.waitPhoneNumber:
        _detail = '请输入手机号（国际区号开头，例如 +8613800000000）';
        _phoneHint = '';
        _codeHint = '';
        _passwordHint = '';
        _emailHint = '';
      case ChannelTdlibStage.waitCode:
        final info = _asMap(state['code_info']);
        final phone = (info?['phone_number'] ?? '').toString();
        final length = _asInt(info?['code_length'] ?? 0);
        _codeHint = phone.isEmpty
            ? '验证码已发送'
            : '验证码已发送到 $phone${length > 0 ? '（$length 位）' : ''}';
        _detail = _codeHint;
      case ChannelTdlibStage.waitPassword:
        _passwordHint = (state['password_hint'] ?? '').toString();
        _detail = _passwordHint.isEmpty
            ? '请输入 Telegram 两步验证密码'
            : '两步验证密码提示：$_passwordHint';
      case ChannelTdlibStage.waitOtherDeviceConfirmation:
        _detail = '请在已登录的 Telegram 设备上确认这次登录';
      case ChannelTdlibStage.waitEmailAddress:
        _detail = 'Telegram 要求先填写登录邮箱';
      case ChannelTdlibStage.waitEmailCode:
        _emailHint = '邮箱验证码已发送';
        _detail = _emailHint;
      case ChannelTdlibStage.waitRegistration:
        _detail = '这是新账号：请先在官方 Telegram 注册，再回来登录';
      case ChannelTdlibStage.closed:
        _client = null;
        _detail = 'TDLib 已关闭';
        _meName = '';
        _meUsername = '';
      case ChannelTdlibStage.closing:
        _detail = '正在关闭 TDLib…';
      default:
        _detail = stage.statusText;
    }
    _notify();
  }

  bool _parametersPending = false;

  Future<void> _loadMe(int generation) async {
    try {
      final me = await _call('getMe');
      if (generation != _generation) return;
      final first = (me['first_name'] ?? '').toString();
      final last = (me['last_name'] ?? '').toString();
      final username = (me['username'] ?? '').toString();
      _meName = [first, last].where((s) => s.isNotEmpty).join(' ');
      _meUsername = username;
      _phoneHint = (me['phone_number'] ?? '').toString();
      _detail = _meName.isEmpty ? '已登录 TDLib' : '已登录 TDLib：$_meName';
      _notify();
    } catch (_) {
      // getMe 失败不影响授权状态；不打印可能包含账号的原文。
    }
  }

  Map<String, dynamic>? _asMap(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : null;

  int _asInt(Object? value) => value is int
      ? value
      : value is num
      ? value.toInt()
      : int.tryParse('$value') ?? 0;

  String _tdError(Map<String, dynamic> reply) {
    final code = _asInt(reply['code']);
    final message = (reply['message'] ?? '').toString();
    if (message.toLowerCase().contains('api_id_invalid') ||
        message.toLowerCase().contains('api id invalid')) {
      return 'api_id 或 api_hash 不正确';
    }
    if (message.contains('PHONE_NUMBER_INVALID')) return '手机号格式不正确';
    if (message.contains('PHONE_CODE_INVALID')) return '验证码不正确';
    if (message.contains('PHONE_CODE_EXPIRED')) return '验证码已过期，请重新发送';
    if (message.contains('PASSWORD_HASH_INVALID')) return '两步验证密码不正确';
    if (message.contains('FLOOD_WAIT')) {
      final seconds = RegExp(r'(\d+)').firstMatch(message)?.group(1) ?? '';
      return '请求过于频繁${seconds.isEmpty ? '' : '，请 $seconds 秒后再试'}';
    }
    if (message.contains('CHANNEL_PRIVATE')) return '这是私有频道，需要先加入或登录';
    if (message.contains('USERNAME_NOT_OCCUPIED') ||
        message.contains('USERNAME_INVALID')) {
      return '找不到这个频道用户名';
    }
    if (code == 404) return '找不到这个频道';
    if (message.isEmpty) return 'Telegram 返回错误（$code）';
    return 'Telegram 返回错误：$message';
  }

  Future<Map<String, dynamic>> _call(
    String type, [
    Map<String, dynamic> fields = const {},
  ]) async {
    final client = _client;
    if (client == null || client.isClosed) {
      throw ChannelException('TDLib 尚未启动或已关闭');
    }
    final reply = await client.raw.invoke({
      '@type': type,
      ...fields,
    });
    if (reply['@type'] == 'error') {
      throw ChannelException(_tdError(Map<String, dynamic>.from(reply)));
    }
    return reply;
  }

  Future<void> _submit(String type, Map<String, dynamic> fields) async {
    try {
      await _call(type, fields);
    } on ChannelException catch (error) {
      _error = error.message;
      _notify();
      rethrow;
    }
  }

  /// 提交手机号。TDLib 官方要求含国家区号，可带空格/横线。
  Future<void> submitPhoneNumber(String phone) async {
    final cleaned = phone.replaceAll(RegExp(r'[\s\-()]'), '');
    if (!RegExp(r'^\+\d{6,20}$').hasMatch(cleaned)) {
      throw ChannelException('请输入含国家区号的手机号，例如 +8613800000000');
    }
    _error = '';
    await _submit('setAuthenticationPhoneNumber', {
      'phone_number': cleaned,
    });
  }

  Future<void> submitCode(String code) async {
    final value = code.trim();
    if (value.isEmpty) throw ChannelException('请输入验证码');
    _error = '';
    await _submit('checkAuthenticationCode', {'code': value});
  }

  Future<void> submitPassword(String password) async {
    if (password.isEmpty) throw ChannelException('请输入两步验证密码');
    _error = '';
    await _submit('checkAuthenticationPassword', {'password': password});
  }

  Future<void> submitEmailAddress(String email) async {
    final value = email.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value)) {
      throw ChannelException('请输入正确的邮箱地址');
    }
    _error = '';
    await _submit('setAuthenticationEmailAddress', {'email_address': value});
  }

  Future<void> submitEmailCode(String code) async {
    final value = code.trim();
    if (value.isEmpty) throw ChannelException('请输入邮箱验证码');
    _error = '';
    await _submit('checkAuthenticationEmailCode', {
      'code': {'@type': 'emailAddressAuthenticationCode', 'code': value},
    });
  }

  Future<void> resendCode() async {
    try {
      await _call('resendAuthenticationCode');
    } on ChannelException catch (error) {
      _error = error.message;
      _notify();
      rethrow;
    }
  }

  Future<void> _closeClient({bool deleteDatabase = false}) async {
    final client = _client;
    _client = null;
    await _updates?.cancel();
    _updates = null;
    _activeDownloads.clear();
    _thumbnailFutures.clear();
    if (client != null && !client.isClosed) {
      try {
        await client.close().timeout(const Duration(seconds: 12));
      } catch (_) {}
    }
    if (deleteDatabase) {
      try {
        final support = await _supportDirectory();
        final root = p.join(support.path, _rootFolder);
        if (await Directory(root).exists()) {
          await Directory(root).delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  /// 退出 TDLib 登录并删除本机 TDLib 数据库、文件与 API 凭据（彻底清除用）。
  Future<void> logoutAndClear() async {
    ++_generation;
    final client = _client;
    if (client != null && isLoggedIn) {
      try {
        await client.raw
            .invoke({'@type': 'logOut'})
            .timeout(const Duration(seconds: 10));
      } catch (_) {}
    }
    await _closeClient(deleteDatabase: true);
    try {
      await _secrets.delete(_apiIdKey);
      await _secrets.delete(_apiHashKey);
      await _secrets.delete(_dbKeyKey);
    } catch (_) {}
    _apiId = null;
    _apiHash = null;
    _dbKey = null;
    _meName = '';
    _meUsername = '';
    _detail = '';
    _error = '';
    _phoneHint = '';
    _codeHint = '';
    _passwordHint = '';
    _emailHint = '';
    _connection = '';
    _parametersPending = false;
    _stage = ChannelTdlibStage.notConfigured;
    _notify();
  }

  /// 仅关闭当前客户端，保留本机数据库和凭据，下次可续用登录会话。
  Future<void> closeClient() async {
    ++_generation;
    await _closeClient();
    _stage = hasCredentials
        ? ChannelTdlibStage.saved
        : ChannelTdlibStage.notConfigured;
    _detail = '';
    _notify();
  }

  /// 下载 TDLib 视频到本机（TDLib files_directory 缓存），返回可直接播放的本地路径。
  Future<String> downloadVideo(
    int fileId, {
    required ValueNotifier<ChannelDownloadProgress> progress,
    int expectedSize = 0,
  }) async {
    final existing = await _localPathIfReady(fileId);
    if (existing != null) return existing;
    if (fileId <= 0) throw ChannelException('视频文件 id 无效');
    final task = _ActiveDownload(progress, expectedSize);
    _activeDownloads[fileId] = task;
    try {
      await _call('downloadFile', {
        'file_id': fileId,
        'priority': 16,
        'offset': 0,
        'limit': 0,
        'synchronous': true,
      });
      if (task.cancelled) throw ChannelDownloadCancelled();
      final file = await _call('getFile', {'file_id': fileId});
      final local = _asMap(file['local']);
      final path = (local?['path'] ?? '').toString();
      final completed = local?['is_downloading_completed'] == true;
      if (!completed || path.isEmpty || !await File(path).exists()) {
        throw ChannelException('视频下载未完成，请重试');
      }
      progress.value = ChannelDownloadProgress(
        downloaded: await File(path).length(),
        total: expectedSize > 0 ? expectedSize : await File(path).length(),
      );
      return path;
    } on ChannelException {
      if (task.cancelled) throw ChannelDownloadCancelled();
      rethrow;
    } catch (_) {
      if (task.cancelled) throw ChannelDownloadCancelled();
      throw ChannelException('视频下载失败，请检查网络后重试');
    } finally {
      if (identical(_activeDownloads[fileId], task)) {
        _activeDownloads.remove(fileId);
      }
    }
  }

  void cancelDownload(int fileId) {
    final task = _activeDownloads[fileId];
    if (task != null) task.cancelled = true;
    final client = _client;
    if (client != null && !client.isClosed) {
      unawaited(
        client.raw
            .invoke({
              '@type': 'cancelDownloadFile',
              'file_id': fileId,
              'only_if_pending': false,
            })
            .catchError((Object _) => <String, dynamic>{'@type': 'ok'}),
      );
    }
  }

  Future<String?> _localPathIfReady(int fileId) async {
    try {
      final file = await _call('getFile', {'file_id': fileId});
      final local = _asMap(file['local']);
      final path = (local?['path'] ?? '').toString();
      if (local?['is_downloading_completed'] == true &&
          path.isNotEmpty &&
          await File(path).exists()) {
        return path;
      }
    } catch (_) {}
    return null;
  }

  void _onFileUpdate(Map<String, dynamic> file) {
    final id = _asInt(file['id']);
    final task = _activeDownloads[id];
    if (task == null) return;
    final local = _asMap(file['local']);
    final size = _asInt(file['size']);
    if (task.expectedSize <= 0 && size > 0) task.expectedSize = size;
    final downloaded = _asInt(local?['downloaded_prefix_size']) +
        _asInt(local?['downloaded_size']);
    task.progress.value = ChannelDownloadProgress(
      downloaded: downloaded,
      total: task.expectedSize,
    );
  }

  /// 取得 TDLib 文件的本机缓存路径（缩略图 / 图片）；按需下载。
  Future<String?> localFile(int fileId) {
    if (fileId <= 0) return Future.value(null);
    return _thumbnailFutures.putIfAbsent(fileId, () async {
      final ready = await _localPathIfReady(fileId);
      if (ready != null) return ready;
      try {
        await _call('downloadFile', {
          'file_id': fileId,
          'priority': 1,
          'offset': 0,
          'limit': 0,
          'synchronous': true,
        });
        return await _localPathIfReady(fileId);
      } catch (_) {
        _thumbnailFutures.remove(fileId);
        return null;
      }
    });
  }

  /// 读取频道帖子（登录后的完整历史）。公开频道用 searchPublicChat，
  /// 邀请链接 / 已加入私有频道用 chatId。
  Future<ChannelTdlibFetch> fetchPosts(
    ChannelSubscription subscription, {
    int limit = 30,
  }) async {
    if (!isLoggedIn) throw ChannelException('需要先完成 TDLib 登录');
    var chatId = subscription.chatId;
    var title = subscription.title;
    var username = subscription.username;
    Map<String, dynamic>? chat;
    if (chatId == null) {
      if (username.isNotEmpty) {
        chat = await _call('searchPublicChat', {'username': username});
        chatId = _asInt(chat['id']);
        title = (chat['title'] ?? title).toString();
      } else if (subscription.inviteLink.isNotEmpty) {
        final joined = await _call('joinChatByInviteLink', {
          'invite_link': subscription.inviteLink,
        });
        final joinedType = joined['@type'];
        if (joinedType == 'chatJoinResultSuccess') {
          chatId = _asInt(joined['chat_id']);
          chat = await _call('getChat', {'chat_id': chatId});
          title = (chat['title'] ?? title).toString();
        } else if (joinedType == 'chatJoinResultRequestSent') {
          throw ChannelException('已发送加入申请，请在 Telegram 里通过后再刷新');
        } else {
          throw ChannelException('加入私有频道需要先在 Telegram 里完成验证');
        }
      }
    }
    if (chatId == null || chatId == 0) {
      throw ChannelException('无法确定这个频道的 chat_id');
    }
    if (chat == null) {
      try {
        chat = await _call('getChat', {'chat_id': chatId});
        title = (chat['title'] ?? title).toString();
      } catch (_) {}
    }
    username = _channelUsernameFromChat(chat) ?? username;
    final history = await _call('getChatHistory', {
      'chat_id': chatId,
      'from_message_id': 0,
      'offset': 0,
      'limit': limit.clamp(1, 100),
      'only_local': false,
    });
    final messages = history['messages'];
    final posts = <ChannelPost>[];
    if (messages is List) {
      for (final raw in messages) {
        final map = _asMap(raw);
        if (map == null) continue;
        final post = parseTdlibMessage(
          map,
          username: username,
          channelTitle: title,
        );
        if (post != null) posts.add(post);
      }
    }
    posts.sort((a, b) => b.messageId.compareTo(a.messageId));
    return ChannelTdlibFetch(
      chatId: chatId,
      title: title,
      username: username,
      posts: List.unmodifiable(posts),
    );
  }

  String? _channelUsernameFromChat(Map<String, dynamic>? chat) {
    if (chat == null) return null;
    final type = _asMap(chat['type']);
    if (type?['@type'] != 'chatTypeSupergroup') return null;
    // Chat 本身通常不带用户名；这里最多能从 type 里拿不到，返回 null 让调用方继续尝试。
    final direct = chat['username'];
    if (direct is String && direct.isNotEmpty) return direct;
    return null;
  }

  /// 登录后列出账号已加入的广播频道（用于挑私有/受限频道订阅）。
  Future<List<ChannelTdlibChat>> listJoinedChannels() async {
    if (!isLoggedIn) throw ChannelException('需要先完成 TDLib 登录');
    try {
      await _call('loadChats', {'limit': 100});
    } catch (_) {
      // 404 表示聊天列表已经全部加载，继续 getChats。
    }
    final result = await _call('getChats', {'limit': 100});
    final ids = result['chat_ids'];
    final channels = <ChannelTdlibChat>[];
    if (ids is! List) return channels;
    for (final raw in ids) {
      final chatId = _asInt(raw);
      if (chatId == 0) continue;
      try {
        final chat = await _call('getChat', {'chat_id': chatId});
        final type = _asMap(chat['type']);
        if (type?['@type'] != 'chatTypeSupergroup' ||
            type?['is_channel'] != true) {
          continue;
        }
        final supergroupId = _asInt(type?['supergroup_id']);
        var username = '';
        var memberCount = 0;
        if (supergroupId != 0) {
          try {
            final group = await _call('getSupergroup', {
              'supergroup_id': supergroupId,
            });
            memberCount = _asInt(group['member_count']);
            final usernames = _asMap(group['usernames']);
            final active = usernames?['active_usernames'];
            if (active is List && active.isNotEmpty) {
              username = active.first.toString().toLowerCase();
            }
          } catch (_) {}
        }
        channels.add(
          ChannelTdlibChat(
            chatId: chatId,
            title: (chat['title'] ?? '').toString(),
            username: username,
            supergroupId: supergroupId,
            memberCount: memberCount,
          ),
        );
      } catch (_) {
        // 单个 chat 读取失败不影响其它频道。
      }
    }
    channels.sort((a, b) => a.title.compareTo(b.title));
    return channels;
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    unawaited(_updates?.cancel());
    unawaited(_tdlibErrors?.cancel());
    final client = _client;
    _client = null;
    if (client != null && !client.isClosed) {
      unawaited(client.close().timeout(const Duration(seconds: 8)).catchError((Object _) {}));
    }
    super.dispose();
  }
}

/// 把一条 TDLib message 转成统一的频道帖子模型。
ChannelPost? parseTdlibMessage(
  Map<String, dynamic> message, {
  required String username,
  required String channelTitle,
}) {
  Map<String, dynamic>? map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : null;
  int asInt(Object? value) => value is int
      ? value
      : value is num
      ? value.toInt()
      : int.tryParse('$value') ?? 0;
  final content = map(message['content']);
  if (content == null) return null;
  final type = (content['@type'] ?? '').toString();
  var text = '';
  final photoFileIds = <int>[];
  final videos = <ChannelVideo>[];
  String readCaption(Object? raw) {
    final f = map(raw);
    return (f?['text'] ?? '').toString();
  }

  int? fileIdOf(Object? fileObject) {
    final f = map(fileObject);
    final id = asInt(f?['id']);
    return id > 0 ? id : null;
  }

  int? thumbnailIdOf(Object? container) {
    final c = map(container);
    final thumb = map(c?['thumbnail']);
    return fileIdOf(thumb?['file']);
  }

  switch (type) {
    case 'messageText':
      text = readCaption(content['text']);
    case 'messagePhoto':
      text = readCaption(content['caption']);
      final photo = map(content['photo']);
      final sizes = photo?['sizes'];
      if (sizes is List) {
        var bestWidth = -1;
        var bestHeight = -1;
        int? bestId;
        for (final raw in sizes) {
          final size = map(raw);
          if (size == null) continue;
          final width = asInt(size['width']);
          final height = asInt(size['height']);
          final id = fileIdOf(size['photo']);
          if (id != null && width * height > bestWidth * bestHeight) {
            bestWidth = width;
            bestHeight = height;
            bestId = id;
          }
        }
        if (bestId != null) photoFileIds.add(bestId);
      }
    case 'messageVideo':
      text = readCaption(content['caption']);
      final video = map(content['video']);
      if (video != null) {
        final file = map(video['video']);
        final id = fileIdOf(file);
        if (id != null) {
          final thumb = thumbnailIdOf(video);
          int? coverId;
          final cover = map(content['cover']);
          final coverSizes = cover?['sizes'];
          if (coverSizes is List) {
            var bestArea = -1;
            for (final raw in coverSizes) {
              final size = map(raw);
              if (size == null) continue;
              final area = asInt(size['width']) * asInt(size['height']);
              final candidate = fileIdOf(size['photo']);
              if (candidate != null && area > bestArea) {
                bestArea = area;
                coverId = candidate;
              }
            }
          }
          videos.add(
            ChannelVideo(
              fileId: id,
              thumbnailFileId: thumb ?? coverId,
              size: asInt(file?['size']),
              durationSeconds: asInt(video['duration']),
              width: asInt(video['width']),
              height: asInt(video['height']),
              mimeType: (video['mime_type'] ?? '').toString(),
              fileName: (video['file_name'] ?? '').toString(),
            ),
          );
        }
      }
    case 'messageVideoNote':
      final note = map(content['video_note']);
      final file = map(note?['video']);
      final id = fileIdOf(file);
      if (id != null) {
        videos.add(
          ChannelVideo(
            fileId: id,
            thumbnailFileId: thumbnailIdOf(note),
            size: asInt(file?['size']),
            durationSeconds: asInt(note?['duration']),
            width: asInt(note?['length']),
            height: asInt(note?['length']),
            mimeType: 'video/mp4',
          ),
        );
      }
    case 'messageAnimation':
      text = readCaption(content['caption']);
      final animation = map(content['animation']);
      final id = fileIdOf(animation?['animation']);
      if (id != null) {
        videos.add(
          ChannelVideo(
            fileId: id,
            thumbnailFileId: thumbnailIdOf(animation),
            size: asInt(map(animation?['animation'])?['size']),
            durationSeconds: asInt(animation?['duration']),
            width: asInt(animation?['width']),
            height: asInt(animation?['height']),
            mimeType: (animation?['mime_type'] ?? 'video/mp4').toString(),
            fileName: (animation?['file_name'] ?? '').toString(),
          ),
        );
      }
    case 'messageDocument':
      final document = map(content['document']);
      final mime = (document?['mime_type'] ?? '').toString();
      text = readCaption(content['caption']);
      if (mime.startsWith('video/')) {
        final file = map(document?['document']);
        final id = fileIdOf(file);
        if (id != null) {
          videos.add(
            ChannelVideo(
              fileId: id,
              thumbnailFileId: thumbnailIdOf(document),
              size: asInt(file?['size']),
              mimeType: mime,
              fileName: (document?['file_name'] ?? '').toString(),
            ),
          );
        }
      } else if (text.isEmpty) {
        final name = (document?['file_name'] ?? '').toString();
        if (name.isNotEmpty) text = '[文件] $name';
      }
    case 'messageAlbum':
      text = readCaption(content['caption']);
    default:
      return null;
  }
  if (text.isEmpty && photoFileIds.isEmpty && videos.isEmpty) return null;
  final formatted = map(content['caption']) ?? map(content['text']);
  final links = <String>[];
  final formattedText = (formatted?['text'] ?? '').toString();
  final entities = formatted?['entities'];
  if (formattedText.isNotEmpty && entities is List) {
    for (final raw in entities) {
      final entity = map(raw);
      if (entity == null) continue;
      final entityType = map(entity['type']);
      final kind = (entityType?['@type'] ?? '').toString();
      if (kind == 'textEntityTypeTextUrl') {
        final url = (entityType?['url'] ?? '').toString();
        if (url.isNotEmpty && !links.contains(url)) links.add(url);
      } else if (kind == 'textEntityTypeUrl') {
        final offset = asInt(entity['offset']);
        final length = asInt(entity['length']);
        if (offset >= 0 && length > 0 && offset + length <= formattedText.length) {
          final url = formattedText.substring(offset, offset + length);
          if (!links.contains(url)) links.add(url);
        }
      }
    }
  }
  final buttons = <ChannelLinkButton>[];
  final markup = map(message['reply_markup']);
  if (markup?['@type'] == 'replyMarkupInlineKeyboard') {
    final rows = markup?['rows'];
    if (rows is List) {
      for (final rawRow in rows) {
        if (rawRow is! List) continue;
        for (final rawButton in rawRow) {
          final button = map(rawButton);
          if (button == null) continue;
          final buttonType = map(button['type']);
          final url = (buttonType?['url'] ?? '').toString();
          if (url.isEmpty) continue;
          buttons.add(
            ChannelLinkButton(
              text: (button['text'] ?? url).toString(),
              url: url,
            ),
          );
          if (!links.contains(url)) links.add(url);
        }
      }
    }
  }
  for (final button in buttons) {
    if (!links.contains(button.url)) links.add(button.url);
  }
  final interaction = map(message['interaction_info']);
  return ChannelPost(
    channelUsername: username,
    channelTitle: channelTitle,
    messageId: asInt(message['id']),
    text: text,
    date: DateTime.fromMillisecondsSinceEpoch(
      asInt(message['date']) * 1000,
      isUtc: true,
    ).toLocal(),
    views: asInt(interaction?['view_count']),
    photos: const [],
    photoFileIds: List.unmodifiable(photoFileIds),
    videos: List.unmodifiable(videos),
    buttons: List.unmodifiable(buttons),
    links: List.unmodifiable(links),
    fromTdlib: true,
    tdlibNeedsDownload: videos.any((v) => v.isTdlib),
  );
}
