import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../app_language.dart';
import '../../playback_preferences.dart';
import '../../playback_session.dart';
import '../player/danmaku_settings.dart';
import '../player/playback_line_selector.dart';
import '../widgets/app_switch.dart';
import '../widgets/hg_settings_ui.dart';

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
  backgroundColor: HgPalette.of(context).surface,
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

  Future<void> _openDanmakuSettings() async {
    final palette = HgPalette.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      useRootNavigator: true,
      backgroundColor: palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheet) {
        final size = MediaQuery.sizeOf(sheet);
        final height = math.min(640.0, size.height * 0.82);
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: height),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 6, 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('弹幕'),
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: palette.on,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('home-danmaku-close'),
                      tooltip: tr('关闭'),
                      onPressed: () => Navigator.pop(sheet),
                      icon: Icon(Icons.close_rounded, color: palette.on),
                    ),
                  ],
                ),
              ),
              Flexible(
                fit: FlexFit.loose,
                child: DanmakuSettingsList(
                  session: session,
                  shrinkWrap: true,
                  onFailure: () => _toast(tr('弹幕设置保存失败')),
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

  Future<void> _openLineSelector() async {
    await showPlaybackLineSelector(context, session: session);
    if (mounted) setState(() {});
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
    final palette = HgPalette.of(context);
    final selectedBg = palette.pc;
    final selectedFg = palette.onPc;
    final mutedText = palette.mut;

    Widget quickTile(
      String id,
      IconData icon,
      String label, {
      bool active = false,
      VoidCallback? onTap,
      bool enabled = true,
    }) {
      final fg = active ? selectedFg : palette.on;
      return Semantics(
        button: true,
        selected: active,
        label: label,
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          child: Material(
            key: ValueKey('feed-setting-$id'),
            color: active ? selectedBg : palette.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: active
                    ? palette.accent.withValues(alpha: .55)
                    : palette.edge,
                width: 1,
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
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.25,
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
      spacing: 8,
      children: [for (final tile in tiles) Expanded(child: tile)],
    );

    void togglePreferHd() {
      final value = !s.preferHighDefinition;
      setState(() => s.preferHighDefinition = value);
      unawaited(_setQuality(value ? '高清' : '标清'));
    }

    final sleepOptions = const [
      '关',
      '本集',
      '15分',
      '30分',
      '45分',
      '60分',
      '90分',
      '自定义',
    ];
    const playbackRates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0];

    Widget panelRow({
      required IconData icon,
      required String title,
      String? subtitle,
      Widget? trailing,
      Widget? below,
      VoidCallback? onTap,
      bool trailingExpanded = false,
      bool divider = true,
    }) => HgSettingRow(
      icon: icon,
      iconSize: 32,
      iconIconSize: 16,
      iconBackground: palette.pc,
      iconForeground: palette.onPc,
      title: title,
      subtitle: subtitle,
      trailing: trailing,
      trailingExpanded: trailingExpanded,
      below: below,
      onTap: onTap,
      minHeight: 56,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      gap: 10,
      divider: divider,
    );

    return DraggableScrollableSheet(
      expand: false,
      // 用户要求保留 68% 初始高度（不是 HGhubX 的 80dvh）。
      initialChildSize: 0.68,
      minChildSize: 0.5,
      maxChildSize: 0.96,
      builder: (context, scrollController) => ColoredBox(
        color: palette.surface,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('播放设置'),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: palette.on,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('feed-settings-close'),
                    tooltip: tr('关闭'),
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close_rounded, color: palette.on),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                children: [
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
                      onTap: () =>
                          setState(() => s.swipeEpisode = !s.swipeEpisode),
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
                      s.muted
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      s.muted ? tr('取消静音') : tr('静音'),
                      active: s.muted,
                      onTap: _toggleMute,
                    ),
                  ]),
                  const SizedBox(height: 8),
                  quickRow([
                    quickTile(
                      'line',
                      Icons.public_rounded,
                      tr('切换线路'),
                      onTap: () => unawaited(_openLineSelector()),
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
                  const SizedBox(height: 10),
                  HgSurfaceCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (s.quality == '高清' || s.quality == '标清')
                          panelRow(
                            icon: Icons.high_quality_rounded,
                            title: tr('画质'),
                            below: HgSegmented<String>(
                              value: s.quality,
                              itemHeight: 34,
                              fontSize: 12.5,
                              keyFor: (value) =>
                                  ValueKey('feed-setting-quality-$value'),
                              options: const [
                                (value: '高清', label: '高清'),
                                (value: '标清', label: '标清'),
                              ],
                              onChanged: (value) =>
                                  unawaited(_setQuality(value)),
                            ),
                          ),
                        panelRow(
                          icon: Icons.hd_outlined,
                          title: tr('优先高清'),
                          subtitle: tr('开启后默认高清，关闭后默认标清'),
                          trailing: AppSwitch(
                            key: const ValueKey('feed-setting-prefer-hd'),
                            value: s.preferHighDefinition,
                            onChanged: (_) => togglePreferHd(),
                          ),
                          onTap: togglePreferHd,
                        ),
                        panelRow(
                          icon: Icons.aspect_ratio_rounded,
                          title: tr('画面尺寸'),
                          trailingExpanded: true,
                          trailing: HgSegmented<String>(
                            value: s.fit,
                            itemHeight: 34,
                            fontSize: 12.5,
                            itemPadding: const EdgeInsets.symmetric(
                              horizontal: 2,
                            ),
                            keyFor: (value) =>
                                ValueKey('feed-setting-fit-$value'),
                            options: const [
                              (value: '适应', label: '适应'),
                              (value: '铺满', label: '铺满'),
                              (value: '拉伸', label: '拉伸'),
                            ],
                            onChanged: _setFit,
                          ),
                        ),
                        panelRow(
                          icon: Icons.skip_next_rounded,
                          title: tr('自动连播'),
                          trailingExpanded: true,
                          trailing: HgSegmented<String>(
                            value: s.autoplay,
                            itemHeight: 34,
                            fontSize: 12.5,
                            itemPadding: const EdgeInsets.symmetric(
                              horizontal: 2,
                            ),
                            keyFor: (value) =>
                                ValueKey('feed-setting-autoplay-$value'),
                            options: const [
                              (value: '播完暂停', label: '播完暂停'),
                              (value: '仅同剧', label: '仅同剧'),
                              (value: '连续播放', label: '连续播放'),
                            ],
                            onChanged: (value) =>
                                setState(() => s.autoplay = value),
                          ),
                        ),
                        panelRow(
                          icon: Icons.subtitles_outlined,
                          title: tr('音轨、字幕与章节'),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: mutedText,
                          ),
                          onTap: () => unawaited(_openTracks()),
                        ),
                        panelRow(
                          icon: Icons.schedule_rounded,
                          title: tr('倍速'),
                          below: HgSegmented<double>(
                            value: s.speed,
                            itemHeight: 34,
                            fontSize: 11.5,
                            itemPadding: const EdgeInsets.symmetric(
                              horizontal: 2,
                            ),
                            keyFor: (value) =>
                                ValueKey('feed-setting-speed-$value'),
                            options: [
                              for (final rate in playbackRates)
                                (
                                  value: rate,
                                  label:
                                      '${rate == rate.roundToDouble() ? rate.toInt() : rate}×',
                                ),
                            ],
                            onChanged: (value) => _setSpeed(value),
                          ),
                        ),
                        panelRow(
                          icon: Icons.nightlight_round,
                          title: tr('定时退出'),
                          below: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              spacing: 6,
                              children: [
                                for (final option in sleepOptions)
                                  HgPillButton(
                                    key: ValueKey('feed-setting-sleep-$option'),
                                    label: option,
                                    active: s.sleep == option,
                                    onTap: () => unawaited(_setSleep(option)),
                                  ),
                              ],
                            ),
                          ),
                          divider: false,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 46,
                    child: Material(
                      color: palette.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: palette.edge),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: const ValueKey('feed-setting-cast'),
                        onTap: () => Navigator.pop(context, 'cast'),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.cast_rounded,
                              size: 18,
                              color: palette.on,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              tr('投送到其他设备'),
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: palette.on,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
