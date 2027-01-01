import 'dart:async';

import 'package:flutter/material.dart';
import '../../app_language.dart';
import '../../playback_preferences.dart';
import '../../playback_session.dart';
import '../player/danmaku_settings.dart';

/// Feed 的播放设置（只给 Feed 的「更多」用；不动现有详情播放器的设置）。
class FeedPlaybackSettings {
  bool swipeEpisode = true; // X swipeEp 默认开
  bool muted = true; // X muted 默认 true
  bool danmaku = false; // Feed 默认关弹幕（不一直高亮）
  bool preferHighDefinition = true; // X preferHevc/preferHd 默认开
  String quality = '高清';
  String fit = '适应';
  String autoplay = '仅同剧';
  double speed = 1.0;
  String sleep = '关';

  Map<String, Object?> toJson() => {
    'swipeEpisode': swipeEpisode,
    'muted': muted,
    'danmaku': danmaku,
    'preferHighDefinition': preferHighDefinition,
    'quality': quality,
    'fit': fit,
    'autoplay': autoplay,
    'speed': speed,
    'sleep': sleep,
  };

  void applyJson(Map<String, Object?> value) {
    final bool? swipe = value['swipeEpisode'] is bool
        ? value['swipeEpisode'] as bool
        : null;
    if (swipe != null) swipeEpisode = swipe;
    if (value['muted'] is bool) muted = value['muted'] as bool;
    if (value['danmaku'] is bool) danmaku = value['danmaku'] as bool;
    if (value['preferHighDefinition'] is bool) {
      preferHighDefinition = value['preferHighDefinition'] as bool;
    }
    if (value['quality'] is String) quality = value['quality'] as String;
    if (value['fit'] is String) fit = value['fit'] as String;
    if (value['autoplay'] is String) autoplay = value['autoplay'] as String;
    if (value['speed'] is num) speed = (value['speed'] as num).toDouble();
    if (value['sleep'] is String) sleep = value['sleep'] as String;
  }
}

/// 进程内共享的 Feed 设置（切换视频仍保留当前选择；不是持久化）。
final feedPlaybackSettings = FeedPlaybackSettings();

/// 返回 'episodes' 表示用户点了「选集」，由外层关闭弹层后去打开选集列表。
Future<String?> showFeedPlaybackSettings(
  BuildContext context, {
  required PlaybackSession session,
  required FeedPlaybackSettings settings,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Theme.of(context).colorScheme.surface,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
  ),
  builder: (_) =>
      _FeedPlaybackSettingsPanel(session: session, settings: settings),
);

class _FeedPlaybackSettingsPanel extends StatefulWidget {
  const _FeedPlaybackSettingsPanel({
    required this.session,
    required this.settings,
  });
  final PlaybackSession session;
  final FeedPlaybackSettings settings;

  @override
  State<_FeedPlaybackSettingsPanel> createState() =>
      _FeedPlaybackSettingsPanelState();
}

class _FeedPlaybackSettingsPanelState
    extends State<_FeedPlaybackSettingsPanel> {
  FeedPlaybackSettings get s => widget.settings;
  PlaybackSession get session => widget.session;

  void _toast(String text) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _toggleMute() {
    final volume = session.toggleMute();
    setState(() => s.muted = volume == 0);
  }

  void _setSpeed(double value) {
    setState(() => s.speed = value);
    unawaited(session.setSpeed(value));
  }

  void _setFit(String value) {
    setState(() => s.fit = value);
    final fit = switch (value) {
      '铺满' => VideoFit.crop,
      '拉伸' => VideoFit.stretch,
      _ => VideoFit.auto,
    };
    unawaited(session.setVideoFit(fit));
  }

  Future<void> _setSleep(String value) async {
    if (value == '自定义') {
      final controller = TextEditingController();
      final minutes = await showDialog<int>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('自定义定时退出'),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              hintText: '分钟（例如 20）',
              suffixText: '分钟',
            ),
            onSubmitted: (_) =>
                Navigator.pop(dialog, int.tryParse(controller.text.trim())),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialog, int.tryParse(controller.text.trim())),
              child: Text(tr('确定')),
            ),
          ],
        ),
      );
      controller.dispose();
      if (!mounted || minutes == null || minutes <= 0) return;
      setState(() => s.sleep = '$minutes分');
      session.setSleepTimer(minutes: minutes);
      _toast(tr('已设置定时退出：{0} 分钟后', [minutes]));
      return;
    }
    setState(() => s.sleep = value);
    if (value == '关') {
      session.setSleepTimer();
    } else if (value == '本集') {
      session.setSleepTimer(episodeEnd: true);
    } else {
      final minutes = int.tryParse(value.replaceAll('分', ''));
      if (minutes != null) session.setSleepTimer(minutes: minutes);
    }
  }

  Future<void> _setQuality(String value) async {
    final available = [...session.qualities]..sort();
    final target = available.isEmpty
        ? 0
        : value == '高清'
        ? available.last
        : available.first;
    try {
      await session.setQuality(target);
      if (!mounted) return;
      setState(() => s.quality = value);
      _toast(
        target == 0
            ? tr('已切换为{0}', [value])
            : tr('已切换为{0}·{1}P', [value, target]),
      );
    } catch (_) {
      _toast(tr('这部片源没有可切换的画质'));
    }
  }

  Future<void> _switchLine() async {
    if (session.routeCount <= 1) {
      _toast(tr('该集没有其他可用播放线路'));
      return;
    }
    try {
      await session.switchLine();
      if (!mounted) return;
      setState(() {});
      _toast(tr('已切换线路 {0}/{1}', [session.routeIndex + 1, session.routeCount]));
    } catch (_) {
      _toast(tr('该集没有其他可用播放线路'));
    }
  }

  Future<void> _openDanmakuSettings() async {
    if (!session.danmakuSupported) {
      _toast(tr('这部片源没有弹幕'));
      return;
    }
    // HGhubX 3.10.4：首页「更多 → 弹幕」打开完整弹幕设置（显示弹幕、样式、
    // 合并重复、显示区域、屏蔽词）；设置页里只留一个弹幕开关。
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      useRootNavigator: true,
      builder: (sheet) {
        final height = MediaQuery.sizeOf(sheet).height * 0.86;
        return SizedBox(
          height: height,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('弹幕'),
                        style: Theme.of(sheet).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: tr('关闭'),
                      onPressed: () => Navigator.pop(sheet),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: DanmakuSettingsList(
                  session: session,
                  onFailure: () => _toast(tr('弹幕设置保存失败')),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: TextButton.icon(
                  key: const ValueKey('home-danmaku-server'),
                  onPressed: () => showDialog<void>(
                    context: sheet,
                    builder: (dialog) => AlertDialog(
                      title: Text(tr('弹幕管理服务器')),
                      content: Text(
                        tr(
                          '小果影视的弹幕由各站源模块直接提供，不连接单独的弹幕服务器，所以这里没有服务器地址可配置。\n\n弹幕显示、字号、颜色、透明度等请在上面的弹幕设置里调整；不支持弹幕的站源本身就没有弹幕。',
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialog),
                          child: Text(tr('知道了')),
                        ),
                      ],
                    ),
                  ),
                  icon: const Icon(Icons.dns_outlined),
                  label: Text(tr('弹幕管理服务器 · 未配置独立弹幕服务器（弹幕由站源模块提供）')),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted) return;
    setState(() => s.danmaku = session.danmakuEnabled);
  }

  String _trackLabel(Object track) {
    final dynamic value = track;
    final id = value.id as String;
    if (id == 'auto') return tr('自动');
    if (id == 'no') return tr('关闭');
    final title = (value.title as String?)?.trim() ?? '';
    final language = (value.language as String?)?.trim() ?? '';
    final name = title.isNotEmpty
        ? title
        : (language.isNotEmpty ? language : 'und');
    return '$name ($id)';
  }

  Future<void> _openTracks() async {
    final audio = session.audioTracks;
    final subtitles = session.subtitleTracks;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheet) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          children: [
            Text(
              tr('音轨、字幕与章节'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(tr('音轨'), style: const TextStyle(fontWeight: FontWeight.w700)),
            if (audio.isEmpty)
              ListTile(dense: true, title: Text(tr('没有可选音轨')))
            else
              for (final track in audio)
                ListTile(
                  dense: true,
                  title: Text(_trackLabel(track)),
                  trailing: track.id == session.currentAudioTrack.id
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () {
                    Navigator.pop(sheet);
                    unawaited(session.setAudioTrack(track));
                  },
                ),
            const Divider(),
            Text(tr('字幕'), style: const TextStyle(fontWeight: FontWeight.w700)),
            if (subtitles.isEmpty)
              ListTile(dense: true, title: Text(tr('没有内封字幕')))
            else
              for (final track in subtitles)
                ListTile(
                  dense: true,
                  title: Text(_trackLabel(track)),
                  trailing: track.id == session.currentSubtitleTrack.id
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () {
                    Navigator.pop(sheet);
                    unawaited(session.setSubtitleTrack(track));
                  },
                ),
            const Divider(),
            Text(tr('章节'), style: const TextStyle(fontWeight: FontWeight.w700)),
            ListTile(dense: true, title: Text(tr('该源没有章节信息'))),
          ],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const accent = Color(0xFFC9332B);
    final selectedBg = colors.onSurface;
    final selectedFg = colors.surface;
    final chipBg = colors.surfaceContainerHighest;
    final mutedText = colors.onSurfaceVariant;

    Widget chip(String text, bool active, VoidCallback onTap, {Key? key}) =>
        Material(
          key: key,
          color: active ? selectedBg : chipBg,
          shape: StadiumBorder(
            side: BorderSide(
              color: colors.outlineVariant.withValues(alpha: .6),
              width: .8,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 28, minHeight: 34),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: active ? selectedFg : colors.onSurface,
                  ),
                ),
              ),
            ),
          ),
        );

    Widget quickTile(
      String id,
      IconData icon,
      String label, {
      bool active = false,
      VoidCallback? onTap,
      bool enabled = true,
    }) {
      final fg = active ? const Color(0xFF8E1F19) : colors.onSurface;
      return Semantics(
        button: true,
        selected: active,
        label: label,
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          child: Material(
            key: ValueKey('feed-setting-$id'),
            color: active
                ? const Color(0xFFFDEBE9)
                : colors.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: active ? accent : colors.outlineVariant,
                width: active ? 1.3 : 0.8,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: enabled ? onTap : null,
              child: SizedBox(
                height: 60,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 19, color: fg),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    Widget quickRow(List<Widget> tiles) => Row(
      children: [
        for (var i = 0; i < tiles.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: tiles[i]),
        ],
      ],
    );

    Widget optionWrap(
      List<String> values,
      String current,
      ValueChanged<String> onPick, {
      String prefix = 'feed-setting',
    }) => Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final value in values)
          chip(
            value,
            current == value,
            () => onPick(value),
            key: ValueKey('$prefix-$value'),
          ),
      ],
    );

    Widget settingCard({
      required IconData icon,
      required String title,
      String? subtitle,
      Widget? trailing,
      VoidCallback? onTap,
      required Widget child,
    }) {
      final card = Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(
            color: colors.outlineVariant.withValues(alpha: .7),
          ),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .05),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: const BoxDecoration(
                color: Color(0xFFFDEBE9),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 18, color: const Color(0xFF8E1C18)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (trailing != null) trailing,
                    ],
                  ),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        subtitle,
                        style: TextStyle(fontSize: 12, color: mutedText),
                      ),
                    ),
                  if (child is! SizedBox) ...[const SizedBox(height: 8), child],
                ],
              ),
            ),
          ],
        ),
      );
      if (onTap == null) return card;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: card,
      );
    }

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.88,
      minChildSize: 0.55,
      maxChildSize: 0.96,
      builder: (context, scrollController) => ListView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('播放设置'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('feed-settings-close'),
                tooltip: tr('关闭'),
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 4),
          quickRow([
            quickTile(
              'episodes',
              Icons.format_list_numbered_rounded,
              tr('选集'),
              onTap: () => Navigator.pop(context, 'episodes'),
              enabled: session.detail.episodes.isNotEmpty,
            ),
            quickTile(
              'swipe-episode',
              Icons.swap_vert_rounded,
              tr('划切集'),
              active: s.swipeEpisode,
              onTap: () => setState(() => s.swipeEpisode = !s.swipeEpisode),
            ),
            quickTile(
              'replay',
              Icons.replay_rounded,
              tr('重播本集'),
              onTap: () {
                unawaited(session.play(session.index, position: 0));
                Navigator.pop(context);
              },
            ),
            quickTile(
              'mute',
              s.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
              s.muted ? tr('取消静音') : tr('静音'),
              active: s.muted,
              onTap: _toggleMute,
            ),
          ]),
          const SizedBox(height: 6),
          quickRow([
            quickTile(
              'line',
              Icons.public_rounded,
              tr('切换线路'),
              onTap: () => unawaited(_switchLine()),
            ),
            quickTile(
              'danmaku',
              Icons.subtitles_outlined,
              tr('弹幕'),
              active: session.danmakuEnabled,
              onTap: () => unawaited(_openDanmakuSettings()),
            ),
            quickTile(
              'pip',
              Icons.picture_in_picture_alt_rounded,
              tr('小窗播放'),
              onTap: () => Navigator.pop(context, 'pip'),
            ),
            quickTile(
              'lock',
              Icons.lock_outline_rounded,
              tr('锁定屏幕'),
              onTap: () => Navigator.pop(context, 'lock'),
            ),
          ]),
          if (s.quality == '高清' || s.quality == '标清')
            settingCard(
              icon: Icons.high_quality_rounded,
              title: tr('画质'),
              child: optionWrap(
                const ['高清', '标清'],
                s.quality,
                (value) => unawaited(_setQuality(value)),
                prefix: 'feed-setting-quality',
              ),
            ),
          settingCard(
            icon: Icons.hd_outlined,
            title: tr('优先高清'),
            subtitle: tr('开启后默认高清，关闭后默认标清'),
            trailing: Switch(
              key: const ValueKey('feed-setting-prefer-hd'),
              value: s.preferHighDefinition,
              onChanged: (value) {
                setState(() => s.preferHighDefinition = value);
                unawaited(_setQuality(value ? '高清' : '标清'));
              },
            ),
            child: const SizedBox.shrink(),
          ),
          settingCard(
            icon: Icons.aspect_ratio_rounded,
            title: tr('画面尺寸'),
            child: optionWrap(
              const ['适应', '铺满', '拉伸'],
              s.fit,
              _setFit,
              prefix: 'feed-setting-fit',
            ),
          ),
          settingCard(
            icon: Icons.play_circle_outline_rounded,
            title: tr('自动连播'),
            child: optionWrap(
              const ['播完暂停', '仅同剧', '连续播放'],
              s.autoplay,
              (value) => setState(() => s.autoplay = value),
              prefix: 'feed-setting-autoplay',
            ),
          ),
          settingCard(
            icon: Icons.subtitles_outlined,
            title: tr('音轨、字幕与章节'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => unawaited(_openTracks()),
            child: const SizedBox.shrink(),
          ),
          settingCard(
            icon: Icons.speed_rounded,
            title: tr('倍速'),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final value in const [
                    0.5,
                    0.75,
                    1.0,
                    1.25,
                    1.5,
                    2.0,
                    2.5,
                    3.0,
                    4.0,
                    5.0,
                  ]) ...[
                    chip(
                      '${value}x',
                      s.speed == value,
                      () => _setSpeed(value),
                      key: ValueKey('feed-setting-speed-$value'),
                    ),
                    const SizedBox(width: 7),
                  ],
                ],
              ),
            ),
          ),
          settingCard(
            icon: Icons.timer_outlined,
            title: tr('定时退出'),
            child: optionWrap(
              const ['关', '本集', '15分', '30分', '45分', '60分', '90分', '自定义'],
              s.sleep,
              _setSleep,
              prefix: 'feed-setting-sleep',
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 46,
            child: OutlinedButton.icon(
              key: const ValueKey('feed-setting-cast'),
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: colors.outlineVariant),
                ),
                textStyle: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: () => Navigator.pop(context, 'cast'),
              icon: const Icon(Icons.cast_rounded, size: 18),
              label: Text(tr('投送到其他设备')),
            ),
          ),
        ],
      ),
    );
  }
}
