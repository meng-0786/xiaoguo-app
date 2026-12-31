import 'package:flutter/material.dart';

import '../../models.dart';
import '../app_scope.dart';
import 'live_web_view.dart';

/// 带“直播中/直播”角标的条目优先尝试直播；其它条目保持原入口逻辑。
bool looksLikeLiveDrama(Drama drama) => drama.badge.contains('直播');

/// 若模块返回了可打开的直播间则打开直播页并返回 true；否则返回 false 走原入口。
Future<bool> openLiveRoomIfAvailable(BuildContext context, Drama drama) async {
  if (!looksLikeLiveDrama(drama)) return false;
  AppScope scope;
  try {
    scope = AppScope.of(context);
  } catch (_) {
    return false;
  }
  SourceLiveRoom? room;
  try {
    room = await scope.repository.sourceLiveRoom(drama);
  } catch (_) {
    return false;
  }
  if (room == null || !room.openable) return false;
  if (!context.mounted) return false;
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => LiveRoomPage(
        repository: scope.repository,
        source: drama.source,
        drama: drama,
        room: room!,
      ),
    ),
  );
  return true;
}
