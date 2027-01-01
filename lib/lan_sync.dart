import 'dart:convert';

import 'webdav_sync_data.dart';

/// 局域网互联同步的「包裹」：快照（收藏/追剧状态/历史/最近搜索）
/// + 内容偏好（内容屏蔽开关、隐藏无标签、屏蔽标签）。
///
/// 仍兼容把旧的纯 SyncSnapshot 内容直接解出来（偏好给默认值）。
class LanSyncPayload {
  const LanSyncPayload({
    required this.snapshot,
    this.blockTaggedContent = true,
    this.hideUntaggedContent = false,
    this.blockedTags = const [],
    this.appSettings = const {},
  });

  final SyncSnapshot snapshot;
  final bool blockTaggedContent;
  final bool hideUntaggedContent;
  final List<String> blockedTags;

  /// 其它可同步设置（外观/播放界面选项）。以发起方为准，晚到覆盖。
  final Map<String, dynamic> appSettings;

  String encode() => jsonEncode({
    'kind': 'guoapp-lan-sync',
    'version': 1,
    'snapshot': jsonDecode(snapshot.encode()),
    'prefs': {
      'blockTaggedContent': blockTaggedContent,
      'hideUntaggedContent': hideUntaggedContent,
      'blockedTags': blockedTags,
    },
    'appSettings': appSettings,
  });

  static LanSyncPayload decode(String raw) {
    final value = jsonDecode(raw);
    if (value is! Map) {
      throw const FormatException('局域网同步数据格式无效');
    }
    if (value['kind'] != 'guoapp-lan-sync') {
      // 535 的旧格式是 SyncSnapshot 的 JSON 本体。
      return LanSyncPayload(snapshot: SyncSnapshot.decode(raw));
    }
    final snapshot = value['snapshot'];
    if (snapshot is! Map) {
      throw const FormatException('局域网同步快照无效');
    }
    final prefs = value['prefs'];
    final blocked = <String>[];
    if (prefs is Map) {
      final rawTags = prefs['blockedTags'];
      if (rawTags is List) {
        for (final item in rawTags) {
          if (item is String && item.trim().isNotEmpty) {
            blocked.add(item.trim());
          }
        }
      }
    }
    final appSettings = <String, dynamic>{};
    final rawSettings = value['appSettings'];
    if (rawSettings is Map) {
      appSettings.addAll(Map<String, dynamic>.from(rawSettings));
    }
    return LanSyncPayload(
      snapshot: SyncSnapshot.decode(jsonEncode(snapshot)),
      blockTaggedContent: prefs is Map
          ? prefs['blockTaggedContent'] != false
          : true,
      hideUntaggedContent: prefs is Map && prefs['hideUntaggedContent'] == true,
      blockedTags: blocked,
      appSettings: appSettings,
    );
  }

  /// 内容偏好的合并：屏蔽标签取并集（不分大小写去重）；两个开关取「或」。
  static ({bool blockTaggedContent, bool hideUntaggedContent, List<String> blockedTags})
  mergePrefs(LanSyncPayload local, LanSyncPayload remote) {
    final seen = <String>{};
    final tags = <String>[];
    for (final tag in [...local.blockedTags, ...remote.blockedTags]) {
      final key = tag.trim().toLowerCase();
      if (key.isEmpty || !seen.add(key)) continue;
      tags.add(tag.trim());
    }
    return (
      blockTaggedContent: local.blockTaggedContent || remote.blockTaggedContent,
      hideUntaggedContent:
          local.hideUntaggedContent || remote.hideUntaggedContent,
      blockedTags: tags,
    );
  }
}
