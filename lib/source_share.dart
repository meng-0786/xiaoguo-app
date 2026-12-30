/// 2026-12-30：站源分享文本的生成与识别。
/// 只包含模块名、版本、标识与可公开的下载链接；绝不包含 token、私有地址或用户信息。
const String sourceShareMarker = '【小果影视站源分享】';

String buildSourceShareText({
  required String name,
  required String version,
  required String id,
  String downloadUrl = '',
}) {
  final url = downloadUrl.trim();
  final lines = <String>[
    sourceShareMarker,
    '名称：${name.trim().isEmpty ? id.trim() : name.trim()}',
    '版本：${version.trim().isEmpty ? '未标注' : version.trim()}',
    '标识：${id.trim()}',
    if (url.isNotEmpty) '下载：$url' else '说明：本地安装的站源，没有在线下载链接；请让对方发送该模块的 ZIP 文件。',
  ];
  return lines.join('\n');
}

class SourceShareInfo {
  const SourceShareInfo({
    required this.id,
    this.name = '',
    this.version = '',
    this.downloadUrl = '',
    this.local = false,
  });
  final String id;
  final String name;
  final String version;
  final String downloadUrl;
  final bool local;
}

/// 识别「小果影视站源分享」文本；不是这种分享内容时返回 null。
SourceShareInfo? parseSourceShareText(String raw) {
  final text = raw.trim();
  if (!text.contains('小果影视站源分享') && !text.contains(sourceShareMarker)) {
    return null;
  }
  final fields = <String, String>{};
  for (final line in text.split(RegExp(r'[\r\n]+'))) {
    final trimmed = line.trim();
    final half = trimmed.indexOf(':');
    final full = trimmed.indexOf('：');
    final at = half >= 0 && (full < 0 || half < full) ? half : full;
    if (at <= 0) continue;
    final key = trimmed.substring(0, at).trim();
    final value = trimmed.substring(at + 1).trim();
    if (value.isNotEmpty) fields[key] = value;
  }
  final id = (fields['标识'] ?? fields['id'] ?? fields['ID'] ?? '').trim();
  if (id.isEmpty) return null;
  final url = (fields['下载'] ?? fields['链接'] ?? fields['url'] ?? '').trim();
  final local = url.isEmpty;
  return SourceShareInfo(
    id: id,
    name: (fields['名称'] ?? '').trim(),
    version: (fields['版本'] ?? '').trim(),
    downloadUrl: local ? '' : url,
    local: local,
  );
}
