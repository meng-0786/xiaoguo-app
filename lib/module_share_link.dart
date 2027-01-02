import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'vpn/subscription_manager.dart';

/// 临时分享链接：模块 ZIP 经 gzip+base64url 变成纯文本，上传到匿名粘贴站。
/// 前缀沿用 HGhubX 这类短链分享的格式（但内容是我们的模块 ZIP，不互通源码格式）。
const moduleSharePayloadPrefix = 'xiaoguo-src://';
const maxModuleSharePayloadBytes = 256 * 1024;
const maxModuleShareZipBytes = 16 * 1024 * 1024;

const _shareTimeout = Duration(seconds: 10);
const _maxShareResponseBytes = 16 * 1024;
const _shareLinkHosts = {'shz.al', 'pb.nichi.co', 'bpa.st', 'nullpaste.org'};

class ModuleShareLinkException implements Exception {
  const ModuleShareLinkException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 把模块原始 ZIP 编码成可以贴进粘贴站的一段纯文本。
String encodeModuleSharePayload(Uint8List zipBytes) {
  if (zipBytes.isEmpty) {
    throw const FormatException('模块 ZIP 为空，无法生成分享链接');
  }
  if (zipBytes.length > maxModuleShareZipBytes) {
    throw const FormatException('模块太大，请用「导出」保存 ZIP');
  }
  final payload =
      '$moduleSharePayloadPrefix${base64Url.encode(gzip.encode(zipBytes))}';
  if (utf8.encode(payload).length > maxModuleSharePayloadBytes) {
    throw const FormatException('模块太大，不能生成临时分享链接，请用「导出」保存 ZIP');
  }
  return payload;
}

/// 仅识别我们的 `xiaoguo-src://` 分享文本；不是分享文本返回 null。
Uint8List? decodeModuleSharePayload(String raw) {
  var text = raw.trim();
  if (text.startsWith('\ufeff')) text = text.substring(1).trim();
  if (!text.startsWith(moduleSharePayloadPrefix)) return null;
  if (utf8.encode(text).length > maxModuleSharePayloadBytes) {
    throw const FormatException('分享内容过长或已损坏');
  }
  final compact = text
      .substring(moduleSharePayloadPrefix.length)
      .replaceAll(RegExp(r'\s+'), '');
  if (compact.isEmpty) throw const FormatException('分享内容为空');
  try {
    final compressed = base64Url.decode(base64Url.normalize(compact));
    final zip = gzip.decode(compressed);
    if (zip.isEmpty || zip.length > maxModuleShareZipBytes) {
      throw const FormatException('分享的模块包大小无效');
    }
    return Uint8List.fromList(zip);
  } on FormatException {
    throw const FormatException('分享内容无效或已损坏');
  }
}

bool isModuleShareLink(Uri uri) =>
    uri.scheme == 'https' && _shareLinkHosts.contains(uri.host.toLowerCase());

/// 从分享短链取回原始文本、解出模块 ZIP。不是我们的分享文本时返回 null。
/// 网络错误返回 null，让调用方继续按普通 ZIP 链接处理。
Future<Uint8List?> downloadModuleSharePayload(String address) async {
  final uri = Uri.tryParse(address.trim());
  if (uri == null || !isModuleShareLink(uri)) return null;
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..findProxy = VpnController.instance.findProxyForUtility;
  try {
    final request = await client.getUrl(uri).timeout(_shareTimeout);
    request.headers.set(HttpHeaders.userAgentHeader, 'guoapp');
    final response = await request.close().timeout(_shareTimeout);
    if (response.statusCode != 200) {
      await response.drain<void>().timeout(_shareTimeout);
      return null;
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(_shareTimeout)) {
      if (builder.length + chunk.length > maxModuleSharePayloadBytes + 1024) {
        return null;
      }
      builder.add(chunk);
    }
    final text = utf8.decode(builder.takeBytes(), allowMalformed: true);
    return decodeModuleSharePayload(text);
  } on TimeoutException {
    return null;
  } on SocketException {
    return null;
  } on HttpException {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// 依次尝试 HGhubX 同款的 4 个匿名粘贴站，返回可复制的临时短链。
Future<String> uploadModuleSharePayload(String payload) async {
  if (utf8.encode(payload).length > maxModuleSharePayloadBytes) {
    throw const ModuleShareLinkException('分享内容过长，请用「导出」保存 ZIP');
  }
  Object? last;
  for (final provider in <Future<String> Function(String)>[
    _uploadShzAl,
    _uploadPbNichi,
    _uploadBpaSt,
    _uploadNullpaste,
  ]) {
    try {
      return await provider(payload);
    } catch (failure) {
      last = failure;
    }
  }
  throw ModuleShareLinkException(
    '生成分享链接失败${last == null ? '' : '：$last'}；可以先用「导出」发 ZIP',
  );
}

typedef _ShareResponse = ({int status, String body});

Future<_ShareResponse> _postShare(
  String endpoint,
  Map<String, String> headers,
  String body,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..findProxy = VpnController.instance.findProxyForUtility;
  try {
    Future<_ShareResponse> send() async {
      final request = await client.postUrl(Uri.parse(endpoint));
      request.headers.set(HttpHeaders.userAgentHeader, 'guoapp');
      for (final header in headers.entries) {
        request.headers.set(header.key, header.value);
      }
      final bytes = utf8.encode(body);
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close();
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (builder.length + chunk.length > _maxShareResponseBytes) {
          throw const FormatException('分享服务返回内容过长');
        }
        builder.add(chunk);
      }
      return (
        status: response.statusCode,
        body: utf8.decode(builder.takeBytes(), allowMalformed: true),
      );
    }

    return await send().timeout(_shareTimeout);
  } finally {
    client.close(force: true);
  }
}

void _ensureUploaded(_ShareResponse response) {
  if (response.status != 200 && response.status != 201) {
    throw ModuleShareLinkException('HTTP ${response.status}');
  }
}

Uri _shareUri(String raw, String expectedHost) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.toLowerCase() != expectedHost ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException('分享服务返回了无效链接');
  }
  return uri;
}

String _safeShareLink(String raw, String expectedHost) {
  final uri = _shareUri(raw, expectedHost);
  final segments = uri.pathSegments;
  if (segments.length != 1 ||
      segments.single.isEmpty ||
      segments.single == '.' ||
      segments.single == '..' ||
      !RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(segments.single)) {
    throw const FormatException('分享服务返回了无效链接');
  }
  return uri.toString();
}

Future<String> _uploadShzAl(String payload) async {
  var boundary = '----XGhub.Share.Boundary.v1';
  while (payload.contains(boundary)) {
    boundary += '.x';
  }
  final body =
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="c"\r\n\r\n'
      '$payload\r\n'
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="e"\r\n\r\n'
      '1d\r\n'
      '--$boundary--\r\n';
  final response = await _postShare('https://shz.al/', {
    'Content-Type': 'multipart/form-data; boundary=$boundary',
    'Accept': 'application/json',
  }, body);
  _ensureUploaded(response);
  final decoded = jsonDecode(response.body);
  final link = decoded is Map ? decoded['url'] : null;
  if (link is! String) {
    throw const FormatException('分享服务返回无效');
  }
  return _safeShareLink(link, 'shz.al');
}

Future<String> _uploadPbNichi(String payload) async {
  final response = await _postShare('https://pb.nichi.co/', {
    'Content-Type': 'text/plain; charset=utf-8',
  }, payload);
  _ensureUploaded(response);
  return _safeShareLink(response.body, 'pb.nichi.co');
}

Future<String> _uploadBpaSt(String payload) async {
  final response = await _postShare(
    'https://bpa.st/api/v1/paste',
    {'Content-Type': 'application/json', 'Accept': 'application/json'},
    jsonEncode({
      'expiry': '1day',
      'files': [
        {'lexer': 'text', 'content': payload},
      ],
    }),
  );
  _ensureUploaded(response);
  final decoded = jsonDecode(response.body);
  final link = decoded is Map ? decoded['link'] : null;
  if (link is! String) {
    throw const FormatException('分享服务返回无效');
  }
  final source = _safeShareLink(link, 'bpa.st');
  final slug = Uri.parse(source).pathSegments.single;
  if (slug.toLowerCase() == 'raw') {
    throw const FormatException('分享服务返回无效');
  }
  return 'https://bpa.st/raw/$slug';
}

Future<String> _uploadNullpaste(String payload) async {
  final response = await _postShare('https://nullpaste.org/api/v1/pastes', {
    'Content-Type': 'text/plain; charset=utf-8',
    'Accept': 'application/json',
    'NP-Expiry': '1d',
  }, payload);
  _ensureUploaded(response);
  final decoded = jsonDecode(response.body);
  if (decoded is Map) {
    final rawUrl = decoded['raw_url'];
    if (rawUrl is String) {
      final link = _shareUri(rawUrl, 'nullpaste.org');
      final segments = link.pathSegments;
      if (segments.length == 2 &&
          segments.first == 'raw' &&
          RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(segments.last) &&
          segments.last != '.' &&
          segments.last != '..') {
        return link.toString();
      }
      throw const FormatException('分享服务返回无效');
    }
    final id = decoded['id'];
    if (id is String && RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(id)) {
      return 'https://nullpaste.org/raw/$id';
    }
  }
  throw const FormatException('分享服务返回无效');
}
