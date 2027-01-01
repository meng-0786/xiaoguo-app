import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' show AudioTrack, SubtitleTrack;

import '../../app_language.dart';
import '../../drama_skip_range.dart';
import '../../media_controls.dart';
import '../../models.dart';
import '../../playback_preferences.dart';
import '../../playback_session.dart';
import '../app_scope.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import 'cast_page.dart';
import 'danmaku_settings.dart';
import 'skip_settings.dart';
import 'playback_speed_slider.dart';
import 'playback_line_sheet.dart';

(Color, ThemeData)? _darkPlayerTheme;
(Color, ThemeData)? _darkTvPlayerTheme;

ThemeData playerTheme(BuildContext context, {bool television = false}) {
  final theme = Theme.of(context);
  if (theme.brightness == Brightness.dark) return theme;
  final seed = theme.colorScheme.primary;
  final cached = television ? _darkTvPlayerTheme : _darkPlayerTheme;
  if (cached case (final cachedSeed, final dark) when cachedSeed == seed) {
    return dark;
  }
  final dark = AppTheme.build(seed, Brightness.dark, television: television);
  if (television) {
    _darkTvPlayerTheme = (seed, dark);
  } else {
    _darkPlayerTheme = (seed, dark);
  }
  return dark;
}

Future<T?> showPlayerSheet<T>(
  BuildContext context,
  WidgetBuilder builder, {
  bool dark = true,
  bool fitContent = false,
  Color? barrierColor,
}) {
  final theme = dark ? playerTheme(context) : Theme.of(context);
  final height = MediaQuery.sizeOf(context).height * .6;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    // 只留下面自定义手柄：主题 bottomSheetTheme 已开
    // showDragHandle，不关会叠出两个横杠。
    showDragHandle: false,
    barrierColor: barrierColor,
    backgroundColor: Colors.transparent,
    elevation: 0,
    clipBehavior: Clip.antiAlias,
    constraints: fitContent
        ? BoxConstraints(maxHeight: height)
        : BoxConstraints.tightFor(height: height),
    // 以 WYKDJ `AndroidPlayerGlass` / `showAndroidPlayerSheet` 为蓝本：
    // 透明路由 + 背景模糊 + 深色染色玻璃；内部继续使用我们的业务组件。
    builder: (context) {
      final content = Theme(
        data: theme,
        child: DefaultTextStyle.merge(
          style: TextStyle(color: theme.colorScheme.onSurface),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(top: 12, bottom: 2),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .38),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Flexible(child: Builder(builder: builder)),
            ],
          ),
        ),
      );
      if (!dark) return content;
      return ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xD9181B22), Color(0xED111318)],
              ),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
              border: Border(
                top: BorderSide(
                  color: Colors.white.withValues(alpha: .24),
                  width: .8,
                ),
              ),
            ),
            child: content,
          ),
        ),
      );
    },
  );
}

class SheetHeader extends StatelessWidget {
  const SheetHeader({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
      child: Row(spacing: 8, children: children),
    ),
  );
}

const sheetTitle = TextStyle(fontSize: 20, fontWeight: FontWeight.w700);

class DanmakuSettingsSheet extends StatelessWidget {
  const DanmakuSettingsSheet({
    super.key,
    required this.session,
    required this.onFailure,
  });

  final PlaybackSession session;
  final VoidCallback onFailure;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SheetHeader(
        children: [
          Expanded(child: Text(tr('弹幕设置'), style: sheetTitle)),
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close_rounded),
            tooltip: tr('关闭'),
          ),
        ],
      ),
      Expanded(
        child: DanmakuSettingsList(session: session, onFailure: onFailure),
      ),
    ],
  );
}

Future<void> showDanmakuSettingsDrawer(
  BuildContext context, {
  required PlaybackSession session,
  required VoidCallback onFailure,
}) {
  final theme = playerTheme(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: const Color(0x4D000000),
    transitionDuration: Motion.of(context, Motion.long),
    pageBuilder: (context, _, _) {
      final padding = MediaQuery.viewPaddingOf(context);
      return Align(
        alignment: Alignment.centerRight,
        child: Theme(
          data: theme,
          child: Material(
            color: theme.colorScheme.surfaceContainerLow.withValues(alpha: .94),
            elevation: 2,
            child: SizedBox(
              width: math.min(360.0, MediaQuery.sizeOf(context).width),
              height: double.infinity,
              child: Padding(
                padding: EdgeInsets.only(
                  top: math.max(padding.top, 8),
                  right: padding.right,
                  bottom: padding.bottom,
                ),
                child: DanmakuSettingsSheet(
                  session: session,
                  onFailure: onFailure,
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, _, child) {
      if (Motion.reduced(context)) return child;
      final curved = CurvedAnimation(
        parent: animation,
        curve: Motion.enter,
        reverseCurve: Motion.exit,
      );
      return SlideTransition(
        position: Tween(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}

class PlaybackSettings extends StatelessWidget {
  const PlaybackSettings({
    super.key,
    required this.session,
    required this.onFailure,
    this.onMiniWindow,
    this.onSwitchSource,
  });
  final PlaybackSession session;
  final VoidCallback onFailure;
  final VoidCallback? onMiniWindow;
  final ValueChanged<Drama>? onSwitchSource;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SheetHeader(
        children: [
          Expanded(child: Text(tr('播放设置'), style: sheetTitle)),
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close_rounded),
            tooltip: tr('关闭'),
          ),
        ],
      ),
      Expanded(
        child: PlaybackSettingsList(
          session: session,
          onFailure: onFailure,
          onMiniWindow: onMiniWindow,
          onSwitchSource: onSwitchSource,
          onCast: () {
            final navigator = Navigator.of(context);
            navigator.pop();
            unawaited(startCast(navigator.context, session));
          },
        ),
      ),
    ],
  );
}

/// WYKDJ 风格播放设置：线路与换源入口、片头片尾、音轨字幕、画质与
/// 音量增益、循环播放四组可折叠；倍速/清晰度/比例/定时停止及后台
/// 小窗投屏顺序与参考图一致。
class PlaybackSettingsList extends StatelessWidget {
  const PlaybackSettingsList({
    super.key,
    required this.session,
    required this.onFailure,
    this.onMiniWindow,
    required this.onCast,
    this.onSwitchSource,
  });
  final PlaybackSession session;
  final VoidCallback onFailure;
  final VoidCallback? onMiniWindow;
  final VoidCallback onCast;
  final ValueChanged<Drama>? onSwitchSource;

  Future<void> _run(
    BuildContext context,
    Future<void> Function() change, {
    String? success,
  }) async {
    try {
      await change();
      if (success != null && context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(success)));
      }
    } catch (error) {
      onFailure();
      if (context.mounted) {
        final message = error is StateError
            ? error.message
            : error.toString().replaceFirst('Bad state: ', '');
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  Future<T?> _pick<T>(
    BuildContext context, {
    required String title,
    required List<(T value, String label)> options,
    required T current,
  }) => showDialog<T>(
    context: context,
    builder: (dialog) => SimpleDialog(
      title: Text(title),
      children: [
        for (final (value, label) in options)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog, value),
            child: Row(
              children: [
                Icon(
                  value == current
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(label)),
              ],
            ),
          ),
      ],
    ),
  );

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

  Widget _switch({
    Key? key,
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) => SwitchListTile(
    key: key,
    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    value: value,
    onChanged: onChanged,
  );

  Future<void> _showLines(BuildContext context) async {
    final picked = await showPlayerSheet<Drama>(
      context,
      (_) => PlaybackLineSheet(session: session),
      fitContent: true,
    );
    if (picked == null || !context.mounted) return;
    if (onSwitchSource case final switchSource?) {
      Navigator.of(context).pop();
      WidgetsBinding.instance.addPostFrameCallback((_) => switchSource(picked));
    } else if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(tr('请返回播放页后选择跨源换源'))));
    }
  }

  Future<void> _pickAudio(BuildContext context) async {
    final tracks = session.audioTracks;
    final option = await _pick<AudioTrack>(
      context,
      title: tr('音轨'),
      options: [for (final track in tracks) (track, _trackLabel(track))],
      current: session.currentAudioTrack,
    );
    if (option == null || !context.mounted) return;
    await _run(context, () => session.setAudioTrack(option));
  }

  Future<void> _pickSubtitle(BuildContext context) async {
    final tracks = session.subtitleTracks;
    final option = await _pick<SubtitleTrack>(
      context,
      title: tr('内封字幕'),
      options: [for (final track in tracks) (track, _trackLabel(track))],
      current: session.currentSubtitleTrack,
    );
    if (option == null || !context.mounted) return;
    await _run(context, () => session.setSubtitleTrack(option));
  }

  Future<void> _importSubtitle(BuildContext context) async {
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['srt', 'ass', 'vtt'],
      );
      final path = picked?.path;
      if (path == null || !context.mounted) return;
      await _run(
        context,
        () => session.importExternalSubtitle(path),
        success: tr('外挂字幕已加载'),
      );
    } catch (error) {
      onFailure();
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  Future<void> _pickEnhance(BuildContext context) async {
    final option = await _pick<VideoEnhancement>(
      context,
      title: tr('画质增强'),
      options: [for (final mode in VideoEnhancement.values) (mode, mode.label)],
      current: session.videoEnhance,
    );
    if (option == null || !context.mounted) return;
    await _run(context, () => session.setVideoEnhance(option));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final muted = TextStyle(fontSize: 12, color: colors.onSurfaceVariant);
      final mpv = session.mpvExtras;
      Widget expansion({
        required String key,
        required IconData icon,
        required String title,
        String? subtitle,
        required List<Widget> children,
      }) => Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey(key),
          initiallyExpanded: false,
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 10),
          shape: const Border(),
          collapsedShape: const Border(),
          leading: Icon(icon, color: colors.primary),
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle, style: muted),
          children: children,
        ),
      );
      return ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          4,
          16,
          24 + MediaQuery.viewPaddingOf(context).bottom,
        ),
        children: [
          if (!session.channelMedia) ...[
            ListTile(
              key: const ValueKey('playback-group-lines'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.swap_horiz_rounded),
              title: Text(tr('线路与换源')),
              onTap: session.ready ? () => _showLines(context) : null,
            ),
            expansion(
              key: 'playback-group-skip',
              icon: Icons.skip_next_rounded,
              title: tr('片头片尾'),
              children: [
                _switch(
                  key: const ValueKey('playback-auto-skip'),
                  title: tr('自动跳过片头片尾'),
                  subtitle: tr('第 {0} 集', [session.episode.number]),
                  value: session.autoSkip && session.skipRange.enabled,
                  onChanged: (value) =>
                      _run(context, () => session.setAutoSkip(value)),
                ),
                SkipSettingsPanel(session: session, onFailure: onFailure),
              ],
            ),
          ],
          expansion(
            key: 'playback-group-tracks',
            icon: Icons.subtitles_rounded,
            title: tr('音轨与字幕'),
            children: [
              if (!mpv)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Text(
                    tr('音轨与字幕选择需切换至 mpv 内核（应用设置 → 播放 → 播放内核）'),
                    style: muted,
                  ),
                ),
              ListTile(
                key: const ValueKey('playback-audio-track'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text(tr('音轨')),
                trailing: Text(
                  mpv ? _trackLabel(session.currentAudioTrack) : tr('自动'),
                ),
                enabled: mpv,
                onTap: mpv ? () => _pickAudio(context) : null,
              ),
              ListTile(
                key: const ValueKey('playback-subtitle-track'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text(tr('内封字幕')),
                trailing: Text(
                  mpv ? _trackLabel(session.currentSubtitleTrack) : tr('自动'),
                ),
                enabled: mpv,
                onTap: mpv ? () => _pickSubtitle(context) : null,
              ),
              ListTile(
                key: const ValueKey('playback-import-subtitle'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: const Icon(Icons.note_add_outlined),
                title: Text(tr('导入外挂字幕')),
                subtitle: Text(
                  session.externalSubtitleName.isNotEmpty
                      ? tr('{0} · SRT / ASS / VTT', [
                          session.externalSubtitleName,
                        ])
                      : 'SRT / ASS / VTT',
                  style: muted,
                ),
                enabled: mpv,
                onTap: mpv ? () => _importSubtitle(context) : null,
              ),
            ],
          ),
          expansion(
            key: 'playback-group-enhance',
            icon: Icons.tune_rounded,
            title: tr('画质与音量增益'),
            children: [
              ListTile(
                key: const ValueKey('playback-video-enhance'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text(tr('画质增强')),
                trailing: Text(session.videoEnhance.label),
                enabled: mpv,
                onTap: mpv ? () => _pickEnhance(context) : null,
              ),
              if (!mpv)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                  child: Text(tr('画质增强需切换至 mpv 内核'), style: muted),
                ),
              ListTile(
                key: const ValueKey('playback-rotate'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text(tr('画面旋转 · {0}°', [session.rotationQuarter * 90])),
                trailing: const Icon(Icons.rotate_right_rounded),
                onTap: () => _run(
                  context,
                  () => session.setRotationQuarter(session.rotationQuarter + 1),
                ),
              ),
              _switch(
                key: const ValueKey('playback-mirror'),
                title: tr('水平镜像'),
                value: session.horizontalMirror,
                onChanged: (value) =>
                    _run(context, () => session.setHorizontalMirror(value)),
              ),
              _switch(
                key: const ValueKey('playback-volume-gain'),
                title: tr('允许 200% 音量增益'),
                subtitle: 'mpv',
                value: mpv && session.volumeGain200,
                onChanged: mpv
                    ? (value) =>
                          _run(context, () => session.setVolumeGain200(value))
                    : null,
              ),
            ],
          ),
          expansion(
            key: 'playback-group-loop',
            icon: Icons.repeat_one_rounded,
            title: tr('循环播放'),
            children: [
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text(tr('循环播放')),
                trailing: DropdownButton<PlaybackLoopMode>(
                  key: const ValueKey('playback-loop-mode'),
                  value: session.loopMode,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final mode in PlaybackLoopMode.values)
                      DropdownMenuItem(value: mode, child: Text(mode.label)),
                  ],
                  onChanged: (mode) {
                    if (mode == null) return;
                    _run(context, () => session.setLoopMode(mode));
                  },
                ),
              ),
              if (session.loopMode == PlaybackLoopMode.ab) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
                  child: Text(
                    session.loopA == null
                        ? tr('先播放到起点，再点“设为 A 点”')
                        : session.loopB == null
                        ? tr('A 点 {0} · 播放到终点后设为 B 点', [
                            formatSkipClock(session.loopA!.round()),
                          ])
                        : tr('A 点 {0} · B 点 {1}', [
                            formatSkipClock(session.loopA!.round()),
                            formatSkipClock(session.loopB!.round()),
                          ]),
                    style: muted,
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      key: const ValueKey('playback-loop-set-a'),
                      onPressed: session.ready ? session.setLoopAPoint : null,
                      child: Text(tr('设为 A 点')),
                    ),
                    OutlinedButton(
                      key: const ValueKey('playback-loop-set-b'),
                      onPressed: session.ready && session.loopA != null
                          ? session.setLoopBPoint
                          : null,
                      child: Text(tr('设为 B 点')),
                    ),
                    TextButton(
                      key: const ValueKey('playback-loop-clear'),
                      onPressed: session.loopA == null && session.loopB == null
                          ? null
                          : session.clearLoopRange,
                      child: Text(tr('清除区间')),
                    ),
                  ],
                ),
              ],
            ],
          ),
          _PlaybackGroup(
            icon: Icons.speed_rounded,
            title: tr('倍速'),
            choices: [
              for (final speed in playbackSpeedOptions(session.speed))
                _Choice(
                  label: '${speed}x',
                  selected: speed == session.speed,
                  onSelected: () =>
                      _run(context, () => session.setSpeed(speed)),
                ),
            ],
          ),
          _PlaybackGroup(
            icon: Icons.high_quality_outlined,
            title: tr('清晰度'),
            choices: [
              if (session.local)
                _Choice(
                  label: session.qualityLabel,
                  selected: true,
                  onSelected: null,
                )
              else
                for (final quality in {...session.qualities, 0})
                  _Choice(
                    label: quality == 0 ? tr('自动') : '${quality}P',
                    selected: quality == session.quality,
                    onSelected: session.ready
                        ? () => _run(context, () => session.setQuality(quality))
                        : null,
                  ),
            ],
          ),
          if (!session.audio)
            _PlaybackGroup(
              icon: Icons.aspect_ratio_rounded,
              title: tr('画面比例'),
              choices: [
                for (final fit in VideoFit.values)
                  _Choice(
                    label: fit.label,
                    selected: fit == session.videoFit,
                    onSelected: () =>
                        _run(context, () => session.setVideoFit(fit)),
                  ),
              ],
            ),
          _PlaybackGroup(
            icon: Icons.bedtime_outlined,
            title: tr('定时停止'),
            choices: [
              for (final choice in sleepChoices)
                _Choice(
                  label: choice.label,
                  selected: choice.selected(session),
                  onSelected: () => choice.apply(session),
                ),
            ],
          ),
          if (session.danmakuSupported) ...[
            _switch(
              title: tr('弹幕'),
              value: session.danmakuEnabled,
              onChanged: (_) => _run(context, session.toggleDanmaku),
            ),
            expansion(
              key: 'playback-group-danmaku',
              icon: Icons.text_fields_rounded,
              title: tr('弹幕样式'),
              subtitle: tr('字号、颜色、透明度、合并与显示区域'),
              children: [
                DanmakuSettings(
                  session: session,
                  onFailure: onFailure,
                  dense: true,
                ),
              ],
            ),
          ],
          if (MediaControls.backgroundToggleSupported ||
              !AppScope.of(context).television) ...[
            if (MediaControls.backgroundToggleSupported)
              _switch(
                title: tr('后台播放'),
                subtitle: Platform.isAndroid || Platform.isIOS
                    ? tr('离开应用或锁屏后继续播放')
                    : tr('最小化后继续播放'),
                value: session.backgroundPlayback,
                onChanged: (value) =>
                    _run(context, () => session.setBackgroundPlayback(value)),
              ),
            if (!AppScope.of(context).television)
              _switch(
                title: tr('退出播放页后继续播放'),
                subtitle: tr('播放中返回主界面时继续播放'),
                value: session.keepPlayingOnExit,
                onChanged: (value) =>
                    _run(context, () => session.setKeepPlayingOnExit(value)),
              ),
          ],
          if (onMiniWindow case final onMiniWindow?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.picture_in_picture_alt_rounded),
              title: Text(tr('小窗播放')),
              onTap: onMiniWindow,
            ),
          if (castSupported)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.cast_rounded),
              title: Text(tr('投屏')),
              onTap: onCast,
            ),
          const SizedBox(height: 12),
        ],
      );
    },
  );
}

class LegacyPlaybackSettingsList extends StatelessWidget {
  const LegacyPlaybackSettingsList({
    super.key,
    required this.session,
    required this.onFailure,
    this.onMiniWindow,
    required this.onCast,
  });
  final PlaybackSession session;
  final VoidCallback onFailure;
  final VoidCallback? onMiniWindow;
  final VoidCallback onCast;

  Future<void> _change(Future<void> Function() change) async {
    try {
      await change();
    } catch (_) {
      onFailure();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final label = TextStyle(fontSize: 14, color: colors.onSurfaceVariant);
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          PlaybackSpeedSlider(
            title: tr('倍速'),
            speed: session.speed,
            onCommit: (speed) => _change(() => session.setSpeed(speed)),
          ),
          const SizedBox(height: 10),
          _PlaybackGroup(
            icon: Icons.high_quality_outlined,
            title: tr('清晰度'),
            choices: [
              if (session.local)
                _Choice(
                  label: session.qualityLabel,
                  selected: true,
                  onSelected: null,
                )
              else
                for (final quality in {...session.qualities, 0})
                  _Choice(
                    label: quality == 0 ? tr('自动') : '${quality}P',
                    selected: quality == session.quality,
                    onSelected: session.ready
                        ? () => _change(() => session.setQuality(quality))
                        : null,
                  ),
            ],
          ),
          if (!session.audio)
            _PlaybackGroup(
              icon: Icons.aspect_ratio_rounded,
              title: tr('画面比例'),
              choices: [
                for (final fit in VideoFit.values)
                  _Choice(
                    label: fit.label,
                    selected: fit == session.videoFit,
                    onSelected: () => _change(() => session.setVideoFit(fit)),
                  ),
              ],
            ),
          _PlaybackGroup(
            icon: Icons.bedtime_outlined,
            title: sleepTimerLabel(session),
            choices: [
              for (final choice in sleepChoices)
                _Choice(
                  label: choice.label,
                  selected: choice.selected(session),
                  onSelected: () => choice.apply(session),
                ),
            ],
          ),
          const Divider(height: 1),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(top: 4, bottom: 8),
            shape: const Border(),
            collapsedShape: const Border(),
            leading: Icon(
              Icons.double_arrow_rounded,
              color: session.skipRange.enabled ? colors.primary : null,
            ),
            title: Text(tr('跳过片头片尾')),
            subtitle: Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: session.skipRange.enabled
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: .16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          skipRangeSummary(session.skipRange),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: colors.primary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      )
                    : Text(
                        tr('未设置'),
                        style: TextStyle(fontSize: 12, color: label.color),
                      ),
              ),
            ),
            children: [
              SkipSettingsPanel(session: session, onFailure: onFailure),
            ],
          ),
          if (session.danmakuSupported) ...[
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('弹幕')),
              value: session.danmakuEnabled,
              onChanged: (_) => _change(session.toggleDanmaku),
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              shape: const Border(),
              collapsedShape: const Border(),
              leading: const Icon(Icons.text_fields_rounded),
              title: Text(tr('弹幕样式')),
              subtitle: Text(
                tr('字号、颜色、透明度、合并与显示区域'),
                style: TextStyle(fontSize: 12, color: label.color),
              ),
              children: [
                DanmakuSettings(
                  session: session,
                  onFailure: onFailure,
                  dense: true,
                ),
              ],
            ),
          ],
          if (MediaControls.backgroundToggleSupported ||
              !AppScope.of(context).television) ...[
            if (!session.danmakuSupported) const SizedBox(height: 8),
            if (MediaControls.backgroundToggleSupported)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('后台播放')),
                subtitle: Text(
                  Platform.isAndroid || Platform.isIOS
                      ? tr('离开应用或锁屏后继续播放')
                      : tr('最小化后继续播放'),
                  style: TextStyle(fontSize: 12, color: label.color),
                ),
                value: session.backgroundPlayback,
                onChanged: (value) =>
                    _change(() => session.setBackgroundPlayback(value)),
              ),
            if (!AppScope.of(context).television)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('退出播放页后继续播放')),
                subtitle: Text(
                  tr('播放中返回主界面时继续播放'),
                  style: TextStyle(fontSize: 12, color: label.color),
                ),
                value: session.keepPlayingOnExit,
                onChanged: (value) =>
                    _change(() => session.setKeepPlayingOnExit(value)),
              ),
          ],
          if (onMiniWindow case final onMiniWindow?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.picture_in_picture_alt_rounded),
              title: Text(tr('小窗播放')),
              onTap: onMiniWindow,
            ),
          if (castSupported)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.cast_rounded),
              title: Text(tr('投屏')),
              onTap: onCast,
            ),
        ],
      );
    },
  );
}

typedef SleepChoice = ({
  String label,
  bool Function(PlaybackSession) selected,
  void Function(PlaybackSession) apply,
});

final List<SleepChoice> sleepChoices = [
  (
    label: tr('关闭'),
    selected: (session) =>
        session.sleepMinutes == 0 && !session.sleepAtEpisodeEnd,
    apply: (session) => session.setSleepTimer(),
  ),
  (
    label: tr('播完本集'),
    selected: (session) => session.sleepAtEpisodeEnd,
    apply: (session) => session.setSleepTimer(episodeEnd: true),
  ),
  for (final minutes in const [15, 30, 60, 90])
    (
      label: tr('{0} 分钟', [minutes]),
      selected: (session) => session.sleepMinutes == minutes,
      apply: (session) => session.setSleepTimer(minutes: minutes),
    ),
];

String sleepTimerLabel(PlaybackSession session) {
  if (session.sleepAtEpisodeEnd) return tr('定时停止 · 本集播完后暂停');
  final at = session.sleepAt;
  if (at == null) return tr('定时停止');
  final time =
      '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
  return tr('定时停止 · {0} 暂停', [time]);
}

class _PlaybackGroup extends StatelessWidget {
  const _PlaybackGroup({
    required this.icon,
    required this.title,
    required this.choices,
  });

  final IconData icon;
  final String title;
  final List<_Choice> choices;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // 对应 WYKDJ v3.0.13 的 `_SettingsGroup` + `AndroidPlayerGlass`：
    // 每组是带细亮边的深色玻璃卡，而不是裸露在背景上的标题。
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .035),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.white.withValues(alpha: .17),
          width: .75,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            spacing: 8,
            children: [
              Icon(icon, size: 19, color: colors.onSurface),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ],
          ),
          LayoutBuilder(
            builder: (context, box) {
              const gap = 8.0;
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final minimum = (englishActive ? 86.0 : 64.0) * scale;
              final capacity = ((box.maxWidth + gap) / (minimum + gap))
                  .floor()
                  .clamp(1, 4);
              final rows = (choices.length / capacity).ceil();
              final columns = (choices.length / rows).ceil();
              final width = (box.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final choice in choices)
                    SizedBox(width: width, child: choice),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onSelected,
  });
  final String label;
  final bool selected;
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final highlight = colors.primaryFixedDim;
    final foreground = selected ? highlight : colors.onSurface;
    return Semantics(
      selected: selected,
      button: true,
      enabled: onSelected != null,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(11),
        clipBehavior: Clip.antiAlias,
        animationDuration: Duration.zero,
        child: InkWell(
          onTap: onSelected,
          overlayColor: AppTheme.overlay(foreground),
          child: Container(
            decoration: BoxDecoration(
              color: selected
                  ? highlight.withValues(alpha: .13)
                  : const Color(0x66000000),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: selected
                    ? highlight
                    : Colors.white.withValues(alpha: .15),
                width: selected ? 1 : .75,
              ),
            ),
            constraints: const BoxConstraints(minHeight: 42),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
            alignment: Alignment.center,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: onSelected == null && !selected
                    ? colors.onSurfaceVariant
                    : foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
