import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../models.dart';
import '../../playback_session.dart';
import '../widgets/app_switch.dart';
import '../widgets/hg_settings_ui.dart';

/// HGhubX 3.10.4 的「选择播放线路」底部面板。
///
/// 小果的线路由当前站源模块在解析时给出（PlaybackPlan.routeCount /
/// routeIndex），没有 HGhubX 的固定域名列表、自定义镜像地址或独立测速接口；
/// 这里用实际存在的线路列表 + 自动选择线路开关，不再只是循环切下一条。
Future<void> showPlaybackLineSelector(
  BuildContext context, {
  required PlaybackSession session,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  useRootNavigator: true,
  backgroundColor: Colors.transparent,
  builder: (_) => PlaybackLineSelectorSheet(session: session),
);

class PlaybackLineSelectorSheet extends StatefulWidget {
  const PlaybackLineSelectorSheet({super.key, required this.session});

  final PlaybackSession session;

  @override
  State<PlaybackLineSelectorSheet> createState() =>
      _PlaybackLineSelectorSheetState();
}

class _PlaybackLineSelectorSheetState extends State<PlaybackLineSelectorSheet> {
  int? _switching;

  PlaybackSession get session => widget.session;

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pick(int index) async {
    if (_switching != null) return;
    if (index == session.routeIndex) return;
    setState(() => _switching = index);
    try {
      await session.switchLine(index);
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) {
        _toast(error is StateError ? error.message : tr('切换线路失败，请稍后重试'));
      }
    } finally {
      if (mounted) setState(() => _switching = null);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final palette = HgPalette.of(context);
      final source = SourceSite.byId(session.detail.drama.source).name;
      final currentLabel = tr('线路 {0}', [session.routeIndex + 1]);
      final size = MediaQuery.sizeOf(context);
      return Container(
        constraints: BoxConstraints(maxHeight: size.height * 0.86),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 6, 6),
              child: Row(
                children: [
                  HgSettingIcon(
                    icon: Icons.settings_rounded,
                    size: 36,
                    iconSize: 18,
                    background: palette.pc,
                    foreground: palette.onPc,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('选择播放线路'),
                          style: TextStyle(
                            fontSize: 18,
                            height: 1.3,
                            fontWeight: FontWeight.w700,
                            color: palette.on,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          '$source · $currentLabel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: palette.mut),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('line-selector-close'),
                    tooltip: tr('关闭'),
                    onPressed: _switching == null
                        ? () => Navigator.pop(context)
                        : null,
                    icon: Icon(Icons.close_rounded, color: palette.on),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 18),
                children: [
                  HgSurfaceCard(
                    radius: 14,
                    color: palette.s2,
                    showBorder: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tr('自动选择线路'),
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: palette.on,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  tr('默认线路不可用时检测备选线路；关闭后保留手动选择'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.35,
                                    color: palette.mut,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          AppSwitch(
                            key: const ValueKey('line-selector-auto'),
                            value: session.store.autoSelectRoute,
                            onChanged: _switching != null
                                ? null
                                : (value) async {
                                    try {
                                      await session.store.setAutoSelectRoute(
                                        value,
                                      );
                                      if (!mounted) return;
                                      setState(() {});
                                      _toast(
                                        value
                                            ? tr('已开启自动选择线路')
                                            : tr('已关闭自动选线，可手动选择播放线路'),
                                      );
                                    } catch (_) {
                                      if (mounted) {
                                        _toast(tr('自动选线设置保存失败，请重试'));
                                      }
                                    }
                                  },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
                    child: Row(
                      children: [
                        Text(
                          tr('播放线路'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: palette.dim,
                            letterSpacing: .4,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tr('来自当前视频源'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: palette.dim),
                          ),
                        ),
                        Text(
                          '${session.routeIndex + 1}/${session.routeCount}',
                          style: TextStyle(fontSize: 12, color: palette.dim),
                        ),
                      ],
                    ),
                  ),
                  if (session.routeCount > 1)
                    HgSurfaceCard(
                      radius: 14,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < session.routeCount; i++)
                            _lineRow(i),
                        ],
                      ),
                    )
                  else
                    HgSurfaceCard(
                      radius: 14,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          tr('当前视频源没有提供备选线路'),
                          style: TextStyle(fontSize: 12, color: palette.mut),
                        ),
                      ),
                    ),
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      tr(
                        '切换后立即生效。自动选线只在本条线路失败时检测下一条；也可以在 设置 → 播放 → 自动选择线路 关闭自动选线。',
                      ),
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: palette.dim,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _lineRow(int index) {
    final palette = HgPalette.of(context);
    final current = index == session.routeIndex;
    final busy = _switching == index;
    final total = session.routeCount;
    final name = tr('线路 {0}', [index + 1]);
    final status = current
        ? tr('当前线路 · {0} 集', [session.detail.episodes.length])
        : tr('备用线路 · {0} 集', [session.detail.episodes.length]);
    return Container(
      key: ValueKey('line-selector-option-$index'),
      padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
      decoration: BoxDecoration(
        color: current ? palette.s3.withValues(alpha: .7) : Colors.transparent,
        border: index == total - 1
            ? null
            : Border(bottom: BorderSide(color: palette.edge)),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: current || _switching != null
                  ? null
                  : () => unawaited(_pick(index)),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: palette.on,
                            ),
                          ),
                        ),
                        if (current) ...[
                          const SizedBox(width: 5),
                          Icon(
                            Icons.check_rounded,
                            size: 14,
                            color: const Color(0xFF2BB673),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: palette.mut),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (current)
            Text(
              tr('当前'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF2BB673),
              ),
            )
          else
            HgButton(
              label: busy ? tr('切换中…') : tr('切换'),
              minHeight: 38,
              onTap: _switching != null ? null : () => unawaited(_pick(index)),
            ),
        ],
      ),
    );
  }
}
