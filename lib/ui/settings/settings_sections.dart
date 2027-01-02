import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app_build.dart';
import '../../app_device.dart';
import '../../app_language.dart';
import '../../app_update.dart';
import '../../core_bridge.dart';
import '../../diary_service.dart';
import '../../download_preferences.dart';
import '../../local_store.dart';
import '../../media_controls.dart';
import '../../mini_edge_snap.dart';
import '../../models.dart';
import '../../playback_preferences.dart';
import '../../playback_session.dart';
import '../../resource_settings.dart';
import '../../resource_settings_editor.dart';
import '../../window_on_top.dart';
import '../app_scope.dart';
import '../home/playback_settings_panel.dart';
import '../users/users_view.dart';
import '../widgets/app_switch.dart';
import '../widgets/focus_ring.dart';
import '../widgets/form_text_field.dart';
import '../widgets/group_card.dart';
import '../widgets/hg_settings_ui.dart';
import 'appearance_settings.dart';
import 'backup_actions.dart';
import 'data_card.dart';
import 'diary_view.dart';
import 'lan_interconnect_page.dart';
import 'settings_rows.dart';
import 'player_bindings_settings.dart';
import 'storage_view.dart';
import 'webdav_card.dart';
import '../../vpn/vpn_page.dart';

enum SettingsGroup {
  appearance('外观与通用', Icons.palette_outlined),
  playback('播放', Icons.play_arrow_rounded),
  content('内容偏好', Icons.tune_rounded),
  danmaku('弹幕', Icons.subtitles_outlined),
  bindings('控制', Icons.keyboard_outlined),
  privacy('隐私', Icons.shield_outlined),
  download('下载', Icons.download_rounded),
  storage('存储与诊断', Icons.sd_storage_outlined),
  data('备份', Icons.backup_outlined),
  network('网络与安全', Icons.route_rounded),
  sources('视频源', Icons.video_library_outlined),
  lan('局域网互联', Icons.devices_other_rounded),
  users('用户', Icons.manage_accounts_outlined),
  about('更新与关于', Icons.info_outline_rounded),
  diagnostics('诊断', Icons.monitor_heart_outlined);

  const SettingsGroup(this._label, this.icon);
  final String _label;
  String get label => tr(_label);
  final IconData icon;

  bool visibleFor({required bool television}) => switch (this) {
    bindings => desktopPlatform && !television,
    _ => true,
  };
}

typedef OpenSubpage = void Function(String title, WidgetBuilder body);

/// 设置搜索用的分类关键词：设置首页只按组名/摘要匹配会搜不到具体选项，
/// 这里补充各组内所有设置标题和常见叫法。播放组另有按分类的关键词，
/// 用来在搜索结果里只显示命中的分类。
String settingsSearchAliases(SettingsGroup group) => switch (group) {
  SettingsGroup.appearance =>
    '外观与通用 外观 主题 深色 浅色 跟随 跟随系统 字体加粗 粗体 粗体字 按键震动反馈 震动 触感 启动时打开的页面 启动页 启动页面 语言 简体中文 English 跟随系统语言',
  SettingsGroup.playback =>
    '播放 固定倍速 倍速 速度 启动时静音 静音 优先高清 高清 自动连播 连播 播完暂停 仅同剧 连续播放 播放引擎 引擎 ExoPlayer Media3 mpv 系统优先 兼容模式 硬件解码 硬解 硬解兼容 硬解直通 纯软解 软解 解码 播放信息浮层 播放信息 实时信息 后台播放 后台 锁屏 自动画中画 画中画 小窗 定时退出 定时 自动选择线路 自动选线 线路 长按倍速 临时倍速 默认清晰度 清晰度 兼容渲染 渲染 Skia Impeller 播放缓冲 缓冲 标准 大缓冲 解析失败自动重试 重试 预加载下一集 预加载 预开下一集 预开 下一集 退出后继续播放 后台播放自定义模块 退出后继续播放自定义模块 窗口置顶 小窗置顶 画面增强 画面 增强 对比度 亮度 微光效果 微光 光晕 OLED 防烧屏 烧屏 默认画面比例 画面比例 比例 横屏视频竖屏看 竖屏 跳过片头 片头 跳过片尾 片尾 过滤 HLS 广告 HLS 广告 弹幕 净化 闲置时自动隐藏控件 自动隐藏 闲置 控件 淡化透明度 透明度 收藏按钮 收藏 选集按钮 选集 静音按钮 上下划切集按钮 划切集 全屏按钮 全屏 极简画面 恢复画面按钮 画面按钮 3秒 5秒 10秒',
  SettingsGroup.content =>
    '内容偏好 内容屏蔽 屏蔽 标签 已屏蔽标签 隐藏无标签视频 无标签 未标注标签',
  SettingsGroup.danmaku => '弹幕 字号 颜色 透明度 滚动速度 合并 重复 屏蔽词',
  SettingsGroup.bindings => '控制 键位 鼠标 播放器 快捷键',
  SettingsGroup.privacy =>
    '隐私 无痕浏览 无痕 小窗贴边隐藏 贴边自动暂停 贴边 隐藏',
  SettingsGroup.download =>
    '下载 默认画质 默认包含 VIP 集 同时缓存弹幕 同时下载数量 按站源分类保存 下载后自动导出 自动导出后删副本 手动导出后删副本',
  SettingsGroup.storage =>
    '存储与诊断 存储 诊断 缓存 缓存上限 日志 日志上限 清理缓存 清理日志 存储占用 存储空间 下载 默认画质 同时下载数量 下载后自动导出 按站源分类保存 同时缓存弹幕 播放调试日记 网络诊断 导出诊断日志 清理日志 日志保存位置 无痕浏览 贴边隐藏 小窗贴边隐藏 贴边自动暂停 WebDAV 备份 恢复备份 导出备份 导入备份',
  SettingsGroup.data => '备份 WebDAV 导出 导入 恢复备份',
  SettingsGroup.network =>
    '网络与安全 网络安全 严格安全模式 兼容模式 节点代理 代理 代理地址 连接方式 自动 直连 手动代理 订阅节点 目录并发数 并发 局域网互联',
  SettingsGroup.sources => '视频源 站源 源 模块 订阅 在线仓库 安装 更新 管理 模块管理',
  SettingsGroup.lan => '局域网互联 局域网 配对 设备 连接设备 局域网传输 局域网投屏',
  SettingsGroup.users => '用户 切换用户 管理员 账号',
  SettingsGroup.about =>
    '更新与关于 更新 关于 版本 检查更新 更新日志 GitHub 开源许可 许可协议 作者 项目仓库',
  SettingsGroup.diagnostics => '诊断 播放调试日记 网络诊断 导出诊断日志 清理日志 日志',
};

String get adminOnly => tr('需要管理员');
String get _noDownload => tr('当前用户没有下载权限');
Map<String, String> get _proxyModes => {
  'auto': tr('自动'),
  'direct': tr('直连'),
  'manual': tr('手动代理'),
};
Map<String, String> get _sourceProxyModes => {
  'follow': tr('跟随全局'),
  ..._proxyModes,
};
const _counts = {1: '1', 2: '2', 3: '3', 4: '4', 5: '5', 6: '6'};
Map<TelevisionDecoder, String> get _decoders => {
  TelevisionDecoder.optimized: tr('默认'),
  TelevisionDecoder.hardware: tr('硬解（兼容）'),
  TelevisionDecoder.software: tr('软解（兼容）'),
};
Map<TelevisionDecoder, String> get _iosDecoders => {
  ..._decoders,
  TelevisionDecoder.hardwareDirect: tr('硬解（直通）'),
};
Map<TelevisionDecoder, String> get _androidDecoders => {
  ..._decoders,
  TelevisionDecoder.hardwareDirect: tr('硬解（直通）'),
};
List<List<(String, String)>> get _links => [
  [(tr('GitHub · 原作者'), 'https://github.com/fish2018')],
  [(tr('项目仓库 · xiaoguo-app'), 'https://github.com/meng-0786/xiaoguo-app')],
];

class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    required this.group,
    required this.store,
    required this.editor,
    required this.open,
    this.embedded = false,
    this.searchQuery = '',
  });
  final SettingsGroup group;
  final LocalStore store;
  final ResourceSettingsEditor editor;
  final OpenSubpage open;

  /// true = 设置首页里原地展开的组（内容直接进组卡片，不再套一层卡）。
  final bool embedded;

  /// 设置搜索正在输入的词；非空时播放设置只展示命中的分类。
  final String searchQuery;

  Future<void> _saveResource(BuildContext context, ResourceSettings settings) =>
      saveSetting(context, () => editor.save(settings));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([store, editor]),
    builder: (context, _) {
      final Widget content = group == SettingsGroup.appearance
          ? AppearanceSettings(store: store)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: switch (group) {
                SettingsGroup.playback => _playback(
                  context,
                  searchQuery: searchQuery,
                ),
                SettingsGroup.content => _content(context),
                SettingsGroup.danmaku => _danmaku(context),
                SettingsGroup.bindings => [
                  PlayerBindingsSettings(store: store),
                ],
                SettingsGroup.privacy => _privacy(context),
                SettingsGroup.download => _download(context),
                SettingsGroup.storage => _storage(context),
                SettingsGroup.network => _network(context),
                SettingsGroup.sources => const [],
                SettingsGroup.lan => const [],
                SettingsGroup.data => _data(context),
                SettingsGroup.users => [UsersView(store: store, open: open)],
                SettingsGroup.about => [
                  UsersView(store: store, open: open),
                  ..._about(context),
                ],
                SettingsGroup.diagnostics => _diagnostics(context),
                SettingsGroup.appearance => const [],
              },
            );
      if (!embedded) return content;
      return HgEmbeddedScope(embedded: true, child: content);
    },
  );

  Widget? _editorError() => switch (editor.error) {
    final error? => SettingsTile(
      title: tr('无法读取网络与下载设置'),
      subtitle: error,
      trailing: const Icon(Icons.refresh_rounded),
      onTap: editor.load,
    ),
    null => null,
  };

  /// HGhubX 3.10.4 的设置→播放里，弹幕只是一个开关；
  /// 字号/透明度/样式/合并重复/屏蔽词等详细设置在首页「更多 → 弹幕」里。
  List<Widget> _danmaku(BuildContext context) {
    final preferences = store.playbackPreferences;
    return [
      SettingsCard(
        children: [
          SwitchTile(
            key: const ValueKey('settings-danmaku'),
            title: tr('弹幕'),
            value: preferences.danmaku,
            onChanged: (value) => saveSetting(
              context,
              () => store.setPlaybackPreferences(
                preferences.copyWith(danmaku: value),
              ),
            ),
          ),
        ],
      ),
    ];
  }

  /// HGhubX 3.10.4 把「内容偏好」独立成组；从播放页挪来这三项。
  List<Widget> _content(BuildContext context) {
    return [
      SettingsCard(
        children: [
          SwitchTile(
            key: const ValueKey('settings-block-tag-content'),
            title: tr('内容屏蔽'),
            subtitle: tr('自动隐藏含已屏蔽标签的内容，不删除收藏和观看记录'),
            value: store.blockTaggedContent,
            onChanged: (value) =>
                saveSetting(context, () => store.setBlockTaggedContent(value)),
          ),
          SwitchTile(
            key: const ValueKey('settings-hide-untagged'),
            title: tr('隐藏无标签视频'),
            subtitle: tr('同时隐藏未标注标签的内容'),
            value: store.hideUntaggedContent,
            onChanged: (value) =>
                saveSetting(context, () => store.setHideUntaggedContent(value)),
          ),
          SettingsTile(
            key: const ValueKey('settings-blocked-tags'),
            title: tr('已屏蔽标签（{0}）', [store.blockedTags.length]),
            subtitle: store.blockedTags.isEmpty
                ? tr('点击添加要屏蔽的标签')
                : store.blockedTags.join('、'),
            onTap: () => _editBlockedTagsDialog(context, store),
          ),
        ],
      ),
    ];
  }

  List<Widget> _playback(BuildContext context, {String searchQuery = ''}) {
    final preferences = store.playbackPreferences;
    final television = AppScope.of(context).television;
    final admin = store.profile.admin;
    final resource = editor.settings;
    final editable = resource != null && !editor.saving;
    final palette = HgPalette.of(context);

    void savePreferences(PlaybackPreferences next) =>
        saveSetting(context, () => store.setPlaybackPreferences(next));

    HgSettingRow switchRow({
      Key? key,
      required IconData icon,
      required String title,
      String? subtitle,
      required bool value,
      ValueChanged<bool>? onChanged,
    }) => HgSettingRow(
      key: key,
      icon: icon,
      title: tr(title),
      subtitle: subtitle == null ? null : tr(subtitle),
      trailing: AppSwitch(value: value, onChanged: onChanged),
      onTap: onChanged == null ? null : () => onChanged(!value),
    );

    HgSettingRow selectRow<T>({
      Key? key,
      required IconData icon,
      required String title,
      String? subtitle,
      required T value,
      required Map<T, String> options,
      required ValueChanged<T>? onChanged,
    }) => HgSettingRow(
      key: key,
      icon: icon,
      title: tr(title),
      subtitle: subtitle == null ? null : tr(subtitle),
      trailing: HgSelect<T>(
        value: value,
        options: options,
        onChanged: onChanged,
      ),
    );

    final autoplay = !preferences.autoAdvance
        ? '播完暂停'
        : (store.feedPlaybackSettings['autoplay'] == '连续播放' ? '连续播放' : '仅同剧');
    final androidDecoderLabels = <TelevisionDecoder, String>{
      ..._androidDecoders,
      TelevisionDecoder.optimized: tr('自动（硬解优先）'),
      TelevisionDecoder.hardware: tr('硬解兼容'),
      TelevisionDecoder.software: tr('纯软解'),
    };
    final engineOptions = <PlaybackEngineMode, String>{
      for (final mode in PlaybackEngineMode.values) mode: mode.label,
    };
    final currentEngineMode = switch (preferences.androidEngine) {
      AndroidPlayerEngine.mpv => PlaybackEngineMode.compat,
      AndroidPlayerEngine.exoplayer =>
        preferences.playbackEngineMode == PlaybackEngineMode.auto
            ? PlaybackEngineMode.auto
            : PlaybackEngineMode.system,
    };
    final decoderValue = preferences.televisionDecoder;
    final decoderOptions = Platform.isAndroid
        ? (preferences.androidEngine == AndroidPlayerEngine.exoplayer
              ? <TelevisionDecoder, String>{
                  TelevisionDecoder.optimized:
                      androidDecoderLabels[TelevisionDecoder.optimized]!,
                  TelevisionDecoder.hardware:
                      androidDecoderLabels[TelevisionDecoder.hardware]!,
                  TelevisionDecoder.software:
                      androidDecoderLabels[TelevisionDecoder.software]!,
                }
              : androidDecoderLabels)
        : Platform.isIOS
        ? _iosDecoders
        : _decoders;

    Widget feedButton(String id, String label, IconData icon) => switchRow(
      key: ValueKey('settings-feed-button-$id'),
      icon: icon,
      title: label,
      subtitle: '关闭后首页竖屏隐藏这个画面按钮；「更多」始终保留',
      value: store.feedButtonVisible(id),
      onChanged: (value) =>
          saveSetting(context, () => store.setFeedButtonVisible(id, value)),
    );

    final categories = <_PlaybackCategorySpec>[
      _PlaybackCategorySpec(
        id: 'common',
        title: tr('常用播放'),
        icon: Icons.play_circle_outline_rounded,
        initiallyExpanded: true,
        keywords: '固定倍速 倍速 速度 播放速度 默认倍速 启动时静音 启动静音 静音 优先高清 高清 优先 画质 自动连播 连播 播完暂停 仅同剧 连续播放 默认清晰度 清晰度 长按倍速 长按 临时倍速 自动选择线路 自动选线 选线 线路 备选线路',
        children: [
                selectRow<double>(
                  key: const ValueKey('settings-default-speed'),
                  icon: Icons.schedule_rounded,
                  title: '固定倍速',
                  subtitle: '跨视频和重启保持此倍速，播放时切换倍速也会同步更新',
                  value: preferences.speed,
                  options: {
                    for (final speed in playbackSpeedOptions(preferences.speed))
                      speed:
                          '${speed == speed.roundToDouble() ? speed.toInt() : speed}×',
                  },
                  onChanged: (speed) =>
                      savePreferences(preferences.copyWith(speed: speed)),
                ),
                switchRow(
                  key: const ValueKey('settings-start-muted'),
                  icon: Icons.volume_off_rounded,
                  title: '启动时静音',
                  subtitle: '默认开启，每次启动均静音；关闭后记住上次静音状态，下次启动生效',
                  value: store.startMuted,
                  onChanged: (value) =>
                      saveSetting(context, () => store.setStartMuted(value)),
                ),
                switchRow(
                  key: const ValueKey('settings-prefer-hd'),
                  icon: Icons.hd_outlined,
                  title: '优先高清',
                  subtitle: '可用时优先播放高清画质，异常时自动切回标准画质',
                  value: preferences.preferHighDefinition,
                  onChanged: (value) => savePreferences(
                    preferences.copyWith(preferHighDefinition: value),
                  ),
                ),
                HgSettingRow(
                  key: const ValueKey('settings-autoplay-mode'),
                  icon: Icons.skip_next_rounded,
                  title: tr('自动连播'),
                  below: _OptionChoiceGrid<String>(
                    value: autoplay,
                    keyPrefix: 'settings-autoplay-option',
                    options: const [
                      (value: '播完暂停', label: '播完暂停'),
                      (value: '仅同剧', label: '仅同剧'),
                      (value: '连续播放', label: '连续播放'),
                    ],
                    onChanged: (value) => saveSetting(context, () async {
                      await store.setPlaybackPreferences(
                        preferences.copyWith(autoAdvance: value != '播完暂停'),
                      );
                      await store.setFeedPlaybackSettings({
                        ...store.feedPlaybackSettings,
                        'autoplay': value,
                      });
                      feedPlaybackSettings.autoplay = value;
                    }),
                  ),
                ),
                selectRow<int>(
                  icon: Icons.high_quality_rounded,
                  title: '默认清晰度',
                  subtitle: '不可用时自动使用源站画质',
                  options: {
                    for (final quality in {
                      ...DownloadPreferences.qualities,
                      preferences.quality,
                    }.toList()..sort((a, b) => b - a))
                      quality: quality == 0
                          ? tr('自动（优先高清）')
                          : quality == 2160
                          ? '4K'
                          : '${quality}P',
                  },
                  value: preferences.quality,
                  onChanged: (quality) =>
                      savePreferences(preferences.copyWith(quality: quality)),
                ),
                selectRow<double>(
                  icon: Icons.fast_forward_rounded,
                  title: '长按倍速',
                  subtitle: '按住画面或方向键时的临时倍速',
                  options: {for (final speed in boostSpeeds) speed: '${speed}x'},
                  value: preferences.boostSpeed,
                  onChanged: (speed) =>
                      savePreferences(preferences.copyWith(boostSpeed: speed)),
                ),
                // 下面是 3.9.0 已有、HGhubX 没有的旧项：用户说先不要擅自删，
                // 保留功能，统一改成 HG 行样式，放在同一张卡里。
                switchRow(
                  key: const ValueKey('settings-auto-select-route'),
                  icon: Icons.autorenew_rounded,
                  title: '自动选择线路',
                  subtitle: '默认线路不可用时检测备选线路；关闭后保留手动选择',
                  value: store.autoSelectRoute,
                  onChanged: (value) =>
                      saveSetting(context, () => store.setAutoSelectRoute(value)),
                ),
        ],
      ),
      _PlaybackCategorySpec(
        id: 'engine',
        title: tr('引擎与缓冲'),
        icon: Icons.memory_rounded,
        initiallyExpanded: false,
        keywords: '播放引擎 引擎 ExoPlayer Media3 mpv 自动 系统优先 兼容模式 硬件解码 解码 硬解 硬解兼容 硬解直通 纯软解 软解 兼容渲染 渲染 Skia Impeller 播放缓冲 缓冲 标准 大缓冲 解析失败自动重试 自动重试 重试 预加载下一集 预加载 预开下一集 预开 下一集',
        children: [
                if (Platform.isAndroid)
                  HgSettingRow(
                    key: const ValueKey('settings-playback-engine'),
                    icon: Icons.bolt_rounded,
                    title: tr('播放引擎'),
                    subtitle: switch (currentEngineMode) {
                      PlaybackEngineMode.auto => '自动选择可用播放引擎',
                      PlaybackEngineMode.system => '系统优先（ExoPlayer / Media3）',
                      PlaybackEngineMode.compat => '兼容模式（mpv）',
                    },
                    below: _OptionChoiceGrid<PlaybackEngineMode>(
                      value: currentEngineMode,
                      keyPrefix: 'settings-playback-engine-option',
                      options: [
                        for (final entry in engineOptions.entries)
                          (value: entry.key, label: entry.value),
                      ],
                      onChanged: (mode) => savePreferences(
                        preferences.copyWith(
                          playbackEngineMode: mode,
                          androidEngine: mode == PlaybackEngineMode.compat
                              ? AndroidPlayerEngine.mpv
                              : AndroidPlayerEngine.exoplayer,
                        ),
                      ),
                    ),
                  ),
                HgSettingRow(
                  key: const ValueKey('settings-decoder'),
                  icon: Icons.auto_awesome_rounded,
                  title: tr(Platform.isAndroid ? '硬件解码' : '解码方式'),
                  subtitle: Platform.isIOS
                      ? tr('默认和硬解直通支持画中画，下次播放生效')
                      : Platform.isAndroid
                      ? tr('画面异常或花屏时可切换兼容模式或纯软解，播放中立即生效')
                      : tr('黑屏或卡顿时可换兼容模式，下次播放生效'),
                  below: _OptionChoiceGrid<TelevisionDecoder>(
                    value: decoderValue,
                    keyPrefix: 'settings-decoder-option',
                    options: [
                      for (final entry in decoderOptions.entries)
                        (value: entry.key, label: entry.value),
                    ],
                    onChanged: (decoder) => savePreferences(
                      preferences.copyWith(televisionDecoder: decoder),
                    ),
                  ),
                ),
                if (Platform.isAndroid) const _RenderingTile(),
                HgSettingRow(
                  key: const ValueKey('settings-buffer-mode'),
                  icon: Icons.storage_rounded,
                  title: tr('播放缓冲'),
                  subtitle: tr('大缓冲更抗线路抖动，下次播放生效'),
                  below: _OptionChoiceGrid<PlaybackBufferMode>(
                    value: preferences.bufferMode,
                    keyPrefix: 'settings-buffer-mode-option',
                    options: [
                      for (final mode in PlaybackBufferMode.values)
                        (value: mode, label: mode.label),
                    ],
                    onChanged: (mode) =>
                        savePreferences(preferences.copyWith(bufferMode: mode)),
                  ),
                ),
                switchRow(
                  icon: Icons.replay_rounded,
                  title: '解析失败自动重试',
                  subtitle: '解析失败或持续缓冲时自动重试/换线',
                  value: preferences.resolveRetry,
                  onChanged: (value) =>
                      savePreferences(preferences.copyWith(resolveRetry: value)),
                ),
                switchRow(
                  icon: Icons.download_for_offline_outlined,
                  title: '预加载下一集',
                  subtitle: '播放中提前解析并缓冲下一集',
                  value: preferences.preload,
                  onChanged: (value) =>
                      savePreferences(preferences.copyWith(preload: value)),
                ),
                if (!Platform.isAndroid ||
                    preferences.androidEngine == AndroidPlayerEngine.mpv)
                  switchRow(
                    icon: Icons.launch_rounded,
                    title: '预开下一集',
                    subtitle: preferences.preload ? '提前就绪下一集，切集更快' : '需先开启预加载下一集',
                    value:
                        preferences.preload &&
                        preferences.preopens(television: television),
                    onChanged: preferences.preload
                        ? (value) =>
                              savePreferences(preferences.copyWith(preopen: value))
                        : null,
                  ),
                ?_editorError(),
        ],
      ),
      _PlaybackCategorySpec(
        id: 'background',
        title: tr('后台与定时'),
        icon: Icons.headphones_rounded,
        initiallyExpanded: false,
        keywords: '后台播放 后台 锁屏 自动画中画 画中画 小窗 定时退出 定时 自定义时间 退出后继续播放 退出后继续 后台播放自定义模块 退出后继续播放自定义模块 窗口置顶 置顶 小窗置顶 自定义模块',
        children: [
                switchRow(
                  icon: Icons.headphones_rounded,
                  title: '后台播放',
                  subtitle: Platform.isAndroid || Platform.isIOS
                      ? '退回桌面或锁屏后继续播放'
                      : '最小化后继续播放',
                  value: preferences.backgroundPlayback,
                  onChanged: MediaControls.backgroundToggleSupported
                      ? (value) => savePreferences(
                          preferences.copyWith(backgroundPlayback: value),
                        )
                      : null,
                ),
                switchRow(
                  icon: Icons.picture_in_picture_alt_rounded,
                  title: '自动画中画',
                  subtitle: '退回桌面时自动进入小窗',
                  value: preferences.autoPictureInPicture,
                  onChanged: (value) => savePreferences(
                    preferences.copyWith(autoPictureInPicture: value),
                  ),
                ),
                const _SettingsSleepTimerRow(),
                if (!television)
                  switchRow(
                    icon: Icons.exit_to_app_rounded,
                    title: '退出后继续播放',
                    subtitle: '返回主页时在底栏继续播音',
                    value: preferences.keepPlayingOnExit,
                    onChanged: (value) => savePreferences(
                      preferences.copyWith(keepPlayingOnExit: value),
                    ),
                  ),
                _SourceChecklistTile(
                  icon: Icons.queue_music_rounded,
                  title: tr('后台播放自定义模块'),
                  selected: preferences.backgroundPlaybackSources,
                  onChanged: (sources) => savePreferences(
                    preferences.copyWith(backgroundPlaybackSources: sources),
                  ),
                ),
                if (!television)
                  _SourceChecklistTile(
                    icon: Icons.format_list_bulleted_rounded,
                    title: tr('退出后继续播放自定义模块'),
                    selected: preferences.keepPlayingOnExitSources,
                    onChanged: (sources) => savePreferences(
                      preferences.copyWith(keepPlayingOnExitSources: sources),
                    ),
                  ),
                ValueListenableBuilder<bool>(
                  valueListenable: windowOnTop,
                  builder: (context, enabled, _) => switchRow(
                    icon: Icons.push_pin_outlined,
                    title: '窗口置顶',
                    subtitle: '始终显示在其他窗口上方',
                    value: enabled,
                    onChanged: (value) =>
                        saveSetting(context, () => setWindowOnTop(value)),
                  ),
                ),
                if (Platform.isWindows)
                  ValueListenableBuilder<bool>(
                    valueListenable: miniWindowOnTop,
                    builder: (context, enabled, _) => switchRow(
                      icon: Icons.push_pin_rounded,
                      title: '小窗置顶',
                      subtitle: '进入小窗时自动置顶',
                      value: enabled,
                      onChanged: (value) =>
                          saveSetting(context, () => setMiniWindowOnTop(value)),
                    ),
                  ),
        ],
      ),
      _PlaybackCategorySpec(
        id: 'picture',
        title: tr('画面与音频'),
        icon: Icons.auto_awesome_rounded,
        initiallyExpanded: false,
        keywords: '画面与音频 画面 音频 画面增强 增强 对比度 亮度 微光效果 微光 光晕 OLED 防烧屏 烧屏 默认画面比例 画面比例 比例 拉伸 裁切 等宽 等高 原始 4:3 16:9 横屏视频竖屏看 横屏 竖屏 竖屏看 上下滑切集',
        children: [
                switchRow(
                  key: const ValueKey('settings-picture-enhance'),
                  icon: Icons.auto_awesome_rounded,
                  title: '画面增强',
                  subtitle: '给视频画面加轻微对比度/亮度增强，关闭省电',
                  value: store.pictureEnhance,
                  onChanged: (value) =>
                      saveSetting(context, () => store.setPictureEnhance(value)),
                ),
                switchRow(
                  key: const ValueKey('settings-ambient-glow'),
                  icon: Icons.wb_sunny_outlined,
                  title: '微光效果',
                  subtitle: '播放画面底部会有一层柔和的主题色光晕；关闭可省电',
                  value: store.ambientGlow,
                  onChanged: (value) =>
                      saveSetting(context, () => store.setAmbientGlow(value)),
                ),
                switchRow(
                  key: const ValueKey('settings-oled-burn-in'),
                  icon: Icons.dark_mode_outlined,
                  title: 'OLED 防烧屏',
                  subtitle: '深色模式下强制纯黑背景，减少 OLED 亮像素',
                  value: store.oledBurnInProtection,
                  onChanged: (value) => saveSetting(
                    context,
                    () => store.setOledBurnInProtection(value),
                  ),
                ),
                selectRow<VideoFit>(
                  icon: Icons.aspect_ratio_rounded,
                  title: '默认画面比例',
                  options: {for (final fit in VideoFit.values) fit: fit.label},
                  value: preferences.videoFit,
                  onChanged: (fit) =>
                      savePreferences(preferences.copyWith(videoFit: fit)),
                ),
                if (!television)
                  switchRow(
                    icon: Icons.stay_current_portrait_rounded,
                    title: '横屏视频竖屏看',
                    subtitle: AppScope.formFactorOf(context) == FormFactor.window
                        ? '竖长窗口居中播放，滚轮切集'
                        : '竖屏居中播放，上下滑切集',
                    value: preferences.portraitStyleForWide,
                    onChanged: (value) => savePreferences(
                      preferences.copyWith(portraitStyleForWide: value),
                    ),
                  ),
        ],
      ),
      _PlaybackCategorySpec(
        id: 'skip',
        title: tr('跳过、弹幕与净化'),
        icon: Icons.filter_alt_outlined,
        initiallyExpanded: false,
        keywords: '跳过、弹幕与净化 跳过 弹幕 净化 跳过片头 片头 跳过片尾 片尾 过滤 HLS 广告 HLS 广告 过滤广告',
        children: [
                _HgSkipSecondsRow(
                  key: const ValueKey('settings-default-intro-skip'),
                  icon: Icons.skip_previous_rounded,
                  title: tr('跳过片头'),
                  subtitle: tr('新剧默认开播跳过，单剧自定义优先；0 秒为关闭'),
                  value: store.defaultIntroSkipSeconds,
                  onChanged: (value) => saveSetting(
                    context,
                    () => store.setDefaultIntroSkipSeconds(value),
                  ),
                ),
                _HgSkipSecondsRow(
                  key: const ValueKey('settings-default-outro-skip'),
                  icon: Icons.skip_next_rounded,
                  title: tr('跳过片尾'),
                  subtitle: tr('距结尾自动切下一集，单剧自定义优先；0 秒为关闭'),
                  value: store.defaultOutroSkipSeconds,
                  onChanged: (value) => saveSetting(
                    context,
                    () => store.setDefaultOutroSkipSeconds(value),
                  ),
                ),
                switchRow(
                  icon: Icons.filter_alt_outlined,
                  title: '过滤 HLS 广告',
                  subtitle: admin ? '跳过插播广告切片，缺段时可关闭' : adminOnly,
                  value: resource?.filterHlsAds ?? true,
                  onChanged: editable
                      ? (value) => _saveResource(
                          context,
                          resource.copyWith(filterHlsAds: value),
                        )
                      : null,
                ),
                switchRow(
                  key: const ValueKey('settings-danmaku'),
                  icon: Icons.subtitles_outlined,
                  title: '弹幕',
                  value: preferences.danmaku,
                  onChanged: (value) => saveSetting(
                    context,
                    () => store.setPlaybackPreferences(
                      preferences.copyWith(danmaku: value),
                    ),
                  ),
                ),
        ],
      ),
      _PlaybackCategorySpec(
        id: 'controls',
        title: tr('界面与控件'),
        icon: Icons.compress_rounded,
        initiallyExpanded: false,
        keywords: '界面与控件 界面 控件 播放信息浮层 播放信息 信息浮层 实时信息 闲置时自动隐藏控件 自动隐藏 闲置 隐藏控件 3秒 5秒 10秒 淡化透明度 透明度 收藏按钮 收藏 选集按钮 选集 静音按钮 上下划切集按钮 上下划 划切集 全屏按钮 全屏 极简画面 恢复画面按钮 画面按钮 更多',
        children: [
                switchRow(
                  key: const ValueKey('settings-playback-info'),
                  icon: Icons.info_outline_rounded,
                  title: '播放信息浮层',
                  subtitle: '首页播放时在左上角显示画质、线路、倍速等实时信息',
                  value: store.showPlaybackInfo,
                  onChanged: (value) =>
                      saveSetting(context, () => store.setShowPlaybackInfo(value)),
                ),
                HgSettingRow(
                  key: const ValueKey('settings-auto-hide-controls'),
                  icon: Icons.compress_rounded,
                  title: tr('闲置时自动隐藏控件'),
                  below: _OptionChoiceGrid<String>(
                    value: store.autoHideControls,
                    keyPrefix: 'settings-auto-hide-option',
                    options: const [
                      (value: 'off', label: '关'),
                      (value: '3', label: '3秒'),
                      (value: '5', label: '5秒'),
                      (value: '10', label: '10秒'),
                    ],
                    onChanged: (value) => saveSetting(
                      context,
                      () => store.setAutoHideControls(value),
                    ),
                  ),
                ),
                HgSettingRow(
                  key: const ValueKey('settings-overlay-opacity'),
                  icon: Icons.opacity_rounded,
                  title: tr('淡化透明度'),
                  subtitle: tr('播放画面上的标签/胶囊浮层的透明度'),
                  trailing: Text(
                    '${(store.playbackOverlayOpacity * 100).round()}%',
                    style: TextStyle(fontSize: 12, color: palette.mut),
                  ),
                  below: HgSlider(
                    value: store.playbackOverlayOpacity.clamp(.4, 1.0).toDouble(),
                    min: .4,
                    max: 1.0,
                    divisions: 60,
                    onChanged: (value) => saveSetting(
                      context,
                      () => store.setPlaybackOverlayOpacity(
                        (value * 100).round() / 100,
                      ),
                    ),
                  ),
                ),
                feedButton('favorite', '收藏按钮', Icons.star_outline_rounded),
                feedButton('episodes', '选集按钮', Icons.format_list_numbered_rounded),
                feedButton('mute', '静音按钮', Icons.volume_off_rounded),
                feedButton('swipe', '上下划切集按钮', Icons.swap_vert_rounded),
                feedButton('fullscreen', '全屏按钮', Icons.fullscreen_rounded),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: HgButton(
                          key: const ValueKey('settings-minimal-controls'),
                          label: tr('极简画面'),
                          onTap: () => saveSetting(context, () async {
                            for (final key in const [
                              'favorite',
                              'episodes',
                              'mute',
                              'swipe',
                              'fullscreen',
                              'landscape_episodes',
                              'landscape_quality',
                              'landscape_speed',
                              'landscape_mini',
                              'landscape_lock',
                            ]) {
                              await store.setFeedButtonVisible(key, false);
                            }
                          }),
                        ),
                      ),
                      Expanded(
                        child: HgButton(
                          key: const ValueKey('settings-restore-controls'),
                          label: tr('恢复画面按钮'),
                          onTap: () => saveSetting(context, () async {
                            for (final key in const [
                              'favorite',
                              'episodes',
                              'mute',
                              'swipe',
                              'fullscreen',
                              'landscape_episodes',
                              'landscape_quality',
                              'landscape_speed',
                              'landscape_mini',
                              'landscape_lock',
                            ]) {
                              await store.setFeedButtonVisible(key, true);
                            }
                          }),
                        ),
                      ),
                    ],
                  ),
                ),
        ],
      ),
    ];
    final keyword = searchQuery.trim().toLowerCase();
    if (keyword.isNotEmpty) {
      final matched = categories
          .where(
            (category) =>
                category.keywords.toLowerCase().contains(keyword),
          )
          .toList();
      return [
        HgSurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final category in matched)
                _PlaybackCategoryCard(
                  key: ValueKey(
                    'settings-playback-category-card-${category.id}-search',
                  ),
                  spec: category,
                  forceExpanded: true,
                ),
            ],
          ),
        ),
      ];
    }
    return [
      HgSurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final category in categories)
              _PlaybackCategoryCard(
                key: ValueKey(
                  'settings-playback-category-card-${category.id}',
                ),
                spec: category,
              ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _privacy(BuildContext context) {
    return [
      SettingsCard(
        children: [
          ValueTile<String>(
            title: tr('无痕浏览'),
            subtitle: tr('不记录观看、搜索与缓存，退出后回到原站源'),
            options: incognitoBrowseModes,
            value: store.incognitoBrowse,
            onChanged: (value) =>
                saveSetting(context, () => store.setIncognitoBrowse(value)),
          ),
        ],
      ),
      if (Platform.isWindows)
        SettingsCard(
          children: [
            if (Platform.isWindows)
              ValueListenableBuilder(
                valueListenable: miniEdgeSnap,
                builder: (context, enabled, _) => SwitchTile(
                  title: tr('小窗贴边隐藏'),
                  subtitle: tr('小窗拖至屏幕边缘自动收起'),
                  value: enabled,
                  onChanged: (value) =>
                      saveSetting(context, () => setMiniEdgeSnap(value)),
                ),
              ),
            if (Platform.isWindows)
              ListenableBuilder(
                listenable: Listenable.merge([miniEdgeSnap, miniEdgePause]),
                builder: (context, _) => SwitchTile(
                  title: tr('贴边自动暂停'),
                  subtitle: miniEdgeSnap.value
                      ? tr('收起时暂停，展开后继续')
                      : tr('需先开启小窗贴边隐藏'),
                  value: miniEdgePause.value,
                  onChanged: miniEdgeSnap.value
                      ? (value) =>
                            saveSetting(context, () => setMiniEdgePause(value))
                      : null,
                ),
              ),
          ],
        ),
    ];
  }

  List<Widget> _download(BuildContext context) {
    final canDownload = store.canDownload;
    final admin = store.profile.admin;
    final preferences = store.downloadPreferences;
    final settings = editor.settings;
    final editable = settings != null && !editor.saving;
    void savePreferences(DownloadPreferences next) =>
        saveSetting(context, () => store.setDownloadPreferences(next));
    return [
      SettingsCard(
        children: [
          ValueTile<int>(
            title: tr('默认画质'),
            subtitle: canDownload ? tr('不可用时自动使用源站画质') : _noDownload,
            options: {
              for (final quality in DownloadPreferences.qualities)
                quality: quality == 0
                    ? tr('自动（优先高清）')
                    : quality == 2160
                    ? '4K'
                    : '${quality}P',
            },
            value: preferences.quality,
            onChanged: canDownload
                ? (quality) =>
                      savePreferences(preferences.copyWith(quality: quality))
                : null,
          ),
          SwitchTile(
            title: tr('默认包含 VIP 集'),
            subtitle: canDownload ? tr('VIP 集可能仅支持试看') : _noDownload,
            value: preferences.includeVip,
            onChanged: canDownload
                ? (value) =>
                      savePreferences(preferences.copyWith(includeVip: value))
                : null,
          ),
          SwitchTile(
            title: tr('同时缓存弹幕'),
            subtitle: canDownload ? tr('离线播放时优先使用缓存弹幕') : _noDownload,
            value: preferences.downloadDanmaku,
            onChanged: canDownload
                ? (value) => savePreferences(
                    preferences.copyWith(downloadDanmaku: value),
                  )
                : null,
          ),
        ],
      ),
      SettingsCard(
        children: [
          ?_editorError(),
          ValueTile<int>(
            title: tr('同时下载数量'),
            subtitle: admin ? null : adminOnly,
            options: _counts,
            value: settings?.downloadConcurrency,
            onChanged: editable
                ? (value) => _saveResource(
                    context,
                    settings.copyWith(downloadConcurrency: value),
                  )
                : null,
          ),
          SwitchTile(
            title: tr('按站源分类保存'),
            subtitle: admin ? tr('新任务按站源分子目录保存') : adminOnly,
            value: settings?.downloadBySource ?? false,
            onChanged: editable
                ? (value) => _saveResource(
                    context,
                    settings.copyWith(downloadBySource: value),
                  )
                : null,
          ),
        ],
      ),
      if (Platform.isAndroid)
        SettingsCard(
          children: [
            SwitchTile(
              title: tr('下载后自动导出'),
              subtitle: canDownload ? tr('导出到 Movies/剧名/，卸载后保留') : _noDownload,
              value: store.autoExport,
              onChanged: canDownload
                  ? (value) => _setAutoExport(context, value)
                  : null,
            ),
            SwitchTile(
              title: tr('自动导出后删副本'),
              subtitle: canDownload ? tr('删除后无法在应用内离线播放') : _noDownload,
              value: store.deleteAfterAutoExport,
              onChanged: canDownload
                  ? (value) => saveSetting(
                      context,
                      () => store.setDeleteAfterAutoExport(value),
                    )
                  : null,
            ),
            SwitchTile(
              title: tr('手动导出后删副本'),
              subtitle: canDownload ? tr('手动导出后清理应用内文件') : _noDownload,
              value: store.deleteAfterManualExport,
              onChanged: canDownload
                  ? (value) => saveSetting(
                      context,
                      () => store.setDeleteAfterManualExport(value),
                    )
                  : null,
            ),
          ],
        ),
      if (Platform.isIOS) _Note(tr('iOS 下载需保持前台运行，切到后台会暂停。')),
    ];
  }

  Future<void> _setAutoExport(BuildContext context, bool value) =>
      saveSetting(context, () async {
        if (value && !await AppDevice.requestVideoExport()) {
          throw AppFailure(tr('未获得存储权限，无法自动导出'));
        }
        await store.setAutoExport(value);
      });

  List<Widget> _data(BuildContext context) => [
    WebDavCard(store: store),
    _BackupCard(store: store),
  ];

  List<Widget> _storage(BuildContext context) => [
    if (store.canDownload) StorageView(store: store),
    SettingsCard(
      children: [
        ValueTile<int>(
          key: const ValueKey('settings-cache-limit'),
          title: tr('缓存上限'),
          subtitle: tr('清理缓存时可释放的空间上限'),
          options: const {
            128: '128 MB',
            256: '256 MB',
            512: '512 MB',
            1024: '1 GB',
            0: '无上限',
          },
          value: store.cacheLimitMb,
          onChanged: (value) =>
              saveSetting(context, () => store.setCacheLimitMb(value)),
        ),
        ValueTile<int>(
          key: const ValueKey('settings-log-limit'),
          title: tr('日志上限'),
          subtitle: tr('超出后自动覆盖最早的日志'),
          options: const {
            4: '4 MB',
            8: '8 MB',
            16: '16 MB',
            32: '32 MB',
            0: '无上限',
          },
          value: store.logLimitMb,
          onChanged: (value) =>
              saveSetting(context, () => store.setLogLimitMb(value)),
        ),
      ],
    ),
    DataCard(store: store),
  ];

  Future<void> _runNetworkDiagnostics(BuildContext context) async {
    final stopwatch = Stopwatch()..start();
    String probe;
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
      final request = await client
          .headUrl(Uri.parse('https://www.baidu.com/'))
          .timeout(const Duration(seconds: 6));
      final response = await request.close().timeout(
        const Duration(seconds: 6),
      );
      await response.drain<void>().catchError((Object _) {});
      probe = tr('成功 · HTTP {0} · {1} ms', [
        response.statusCode,
        stopwatch.elapsedMilliseconds,
      ]);
    } catch (error) {
      probe = tr('失败：{0}', ['$error']);
    } finally {
      client?.close(force: true);
    }
    if (!context.mounted) return;
    final report = [
      tr('小果影视网络诊断'),
      tr('时间：{0}', [DateTime.now().toIso8601String()]),
      tr('设备：{0} {1}', [
        Platform.operatingSystem,
        Platform.operatingSystemVersion,
      ]),
      tr('版本：{0}', [formatDisplayVersion(AppScope.of(context).version)]),
      tr('代理模式：{0}', [editor.settings?.proxyMode ?? 'auto']),
      tr('测试连接 https://www.baidu.com/：{0}', [probe]),
      tr('缓存上限：{0} MB', [store.cacheLimitMb]),
      tr('日志上限：{0} MB', [store.logLimitMb]),
      tr('严格安全模式：{0}', [store.strictSecurityMode ? tr('开') : tr('关')]),
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: report));
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('网络诊断')),
        content: SingleChildScrollView(child: SelectableText(report)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(tr('关闭')),
          ),
        ],
      ),
    );
  }

  Future<void> _copyDiagnosticLogs(BuildContext context) async {
    await DiaryService.refreshNativeLogs();
    final text = DiaryService.fullText.trim();
    if (!context.mounted) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          text.isEmpty ? tr('暂时没有日志') : tr('诊断日志已复制（{0} 字符）', [text.length]),
        ),
      ),
    );
  }

  Future<void> _clearDiagnosticLogs(BuildContext context) async {
    await DiaryService.clear();
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(tr('日志已清理'))));
  }

  Future<void> _showLogLocation(BuildContext context) async {
    final path = DiaryService.nativeLogPath ?? '';
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('日志保存位置')),
        content: SingleChildScrollView(
          child: SelectableText(path.isEmpty ? tr('当前平台没有本地日志文件') : path),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: path));
              Navigator.pop(dialog);
            },
            child: Text(tr('复制路径')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(tr('关闭')),
          ),
        ],
      ),
    );
  }

  List<Widget> _diagnostics(BuildContext context) => [
    SettingsCard(
      children: [
        SettingsTile(
          icon: Icons.monitor_heart_outlined,
          title: tr('播放调试日记'),
          subtitle: tr('查看并复制运行与播放日志'),
          onTap: () => open(tr('播放调试日记'), (_) => const DiaryView()),
        ),
        SettingsTile(
          icon: Icons.wifi_find_outlined,
          title: tr('网络诊断'),
          subtitle: tr('检查连接并复制诊断报告'),
          onTap: () => _runNetworkDiagnostics(context),
        ),
        SettingsTile(
          icon: Icons.assignment_returned_outlined,
          title: tr('导出诊断日志'),
          subtitle: tr('复制完整日志与错误记录'),
          onTap: () => _copyDiagnosticLogs(context),
        ),
        SettingsTile(
          icon: Icons.delete_sweep_outlined,
          title: tr('清理日志'),
          subtitle: tr('清空运行与播放日志'),
          onTap: () => _clearDiagnosticLogs(context),
        ),
        SettingsTile(
          icon: Icons.folder_outlined,
          title: tr('查看日志保存位置'),
          subtitle: DiaryService.nativeLogPath ?? '',
          onTap: () => _showLogLocation(context),
        ),
        SettingsTile(
          icon: Icons.rule_rounded,
          title: tr('导出已学兼容规则'),
          subtitle: tr('复制 App 自动学到的封面兼容规则，可发给维护者写回仓库'),
          onTap: () async {
            final rules = await AppScope.of(
              context,
            ).repository.exportCompatRules();
            await Clipboard.setData(ClipboardData(text: rules));
            if (!context.mounted) return;
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(tr('已学兼容规则已复制'))));
          },
        ),
      ],
    ),
  ];

  List<Widget> _network(BuildContext context) {
    final admin = store.profile.admin;
    final settings = editor.settings;
    final editable = settings != null && !editor.saving;
    final mode = settings?.proxyMode;
    return [
      if (settings != null && settings.warning.isNotEmpty)
        _Note(settings.warning),
      SettingsCard(
        children: [
          SwitchTile(
            key: const ValueKey('settings-strict-security'),
            title: tr('严格安全模式'),
            subtitle: tr('为外部内容和网络请求提供额外保护'),
            value: store.strictSecurityMode,
            onChanged: (value) =>
                saveSetting(context, () => store.setStrictSecurityMode(value)),
          ),
          SettingsTile(
            key: const ValueKey('settings-lan-interconnect'),
            title: tr('局域网互联'),
            subtitle: tr('设备：{0}', [store.lanDeviceName]),
            onTap: () =>
                open(tr('局域网互联'), (_) => LanInterconnectPage(store: store)),
          ),
          SettingsTile(
            icon: Icons.lan_outlined,
            title: tr('节点代理'),
            subtitle: tr('订阅节点 · 按模块勾选走代理，未勾选直连'),
            onTap: () => open(tr('节点代理'), (_) => const VpnView()),
          ),
          ?_editorError(),
          ValueTile<String>(
            title: tr('连接方式'),
            subtitle: !admin
                ? adminOnly
                : switch (mode) {
                    'auto' when settings!.systemProxyStatus.isNotEmpty =>
                      settings.systemProxyStatus,
                    'auto' => tr('跟随系统代理，未配置时直连'),
                    _ => null,
                  },
            options: _proxyModes,
            value: mode,
            onChanged: editable
                ? (value) => value == 'manual'
                      ? _editProxy(context, settings)
                      : _saveResource(
                          context,
                          settings.copyWith(proxyMode: value),
                        )
                : null,
          ),
          if (mode == 'manual')
            SettingsTile(
              title: tr('代理地址'),
              subtitle: tr('支持 HTTP / HTTPS / SOCKS5，仅存本机'),
              value: settings!.proxyUrl.isEmpty ? tr('未设置') : tr('已设置'),
              enabled: editable,
              onTap: () => _editProxy(context, settings),
            ),
          ValueTile<int>(
            title: tr('目录并发数'),
            subtitle: admin ? tr('同时请求站源目录与更新的连接数') : adminOnly,
            options: _counts,
            value: settings?.catalogConcurrency,
            onChanged: editable
                ? (value) => _saveResource(
                    context,
                    settings.copyWith(catalogConcurrency: value),
                  )
                : null,
          ),
        ],
      ),
      if (settings != null) ..._sourceProxies(context, settings, editable),
    ];
  }

  List<Widget> _sourceProxies(
    BuildContext context,
    ResourceSettings settings,
    bool editable,
  ) {
    final groups = <String, String>{
      for (final site in SourceSite.allValues) site.groupId: site.groupName,
    };
    if (groups.isEmpty) return const [];
    return [
      _Note(tr('可为单个站源指定独立连接方式')),
      SettingsCard(
        children: [
          for (final MapEntry(key: group, value: name) in groups.entries) ...[
            ValueTile<String>(
              title: name,
              options: _sourceProxyModes,
              value: settings.sourceProxies[group]?.mode ?? 'follow',
              onChanged: editable
                  ? (value) => switch (value) {
                      'manual' => _editSourceProxy(context, settings, group),
                      'follow' => _saveResource(
                        context,
                        settings.withSourceProxy(group, null),
                      ),
                      _ => _saveResource(
                        context,
                        settings.withSourceProxy(group, SourceProxy(value)),
                      ),
                    }
                  : null,
            ),
            if (settings.sourceProxies[group]?.mode == 'manual')
              SettingsTile(
                title: tr('{0} · 代理地址', [name]),
                value: tr('已设置'),
                enabled: editable,
                onTap: () => _editSourceProxy(context, settings, group),
              ),
          ],
        ],
      ),
    ];
  }

  Future<void> _editSourceProxy(
    BuildContext context,
    ResourceSettings settings,
    String group,
  ) async {
    final address = await showDialog<String>(
      context: context,
      builder: (_) =>
          _ProxyDialog(initial: settings.sourceProxies[group]?.url ?? ''),
    );
    if (address == null || !context.mounted) return;
    await _saveResource(
      context,
      settings.withSourceProxy(group, SourceProxy('manual', address)),
    );
  }

  Future<void> _editProxy(
    BuildContext context,
    ResourceSettings settings,
  ) async {
    final address = await showDialog<String>(
      context: context,
      builder: (_) => _ProxyDialog(initial: settings.proxyUrl),
    );
    if (address == null || !context.mounted) return;
    await _saveResource(
      context,
      settings.copyWith(proxyMode: 'manual', proxyUrl: address),
    );
  }

  List<Widget> _about(BuildContext context) {
    final version = formatDisplayVersion(AppScope.of(context).version);
    return [
      SettingsCard(
        children: [
          SettingsTile(
            title: appName,
            value: version.isEmpty ? tr('版本未知') : tr('版本 {0}', [version]),
          ),
        ],
      ),
      for (final links in _links)
        if (links.any((link) => link.$2.isNotEmpty))
          SettingsCard(
            children: [
              for (final (title, url) in links)
                if (url.isNotEmpty)
                  SettingsTile(
                    title: title,
                    subtitle: url.replaceFirst('https://', ''),
                    onTap: () => _openLink(context, url),
                  ),
            ],
          ),
    ];
  }

  Future<void> _openLink(BuildContext context, String url) async {
    final opened = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (opened) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('无法打开浏览器，链接已复制'))));
    }
  }
}

class _BackupCard extends StatefulWidget {
  const _BackupCard({required this.store});
  final LocalStore store;

  @override
  State<_BackupCard> createState() => _BackupCardState();
}

class _BackupCardState extends State<_BackupCard> {
  var _busy = false;

  Future<void> _run(Future<String?> Function() task) async {
    setState(() => _busy = true);
    String? message;
    try {
      message = await task();
    } catch (failure) {
      message = '$failure';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (message != null && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final admin = widget.store.profile.admin;
    return SettingsCard(
      children: [
        SettingsTile(
          title: tr('导出备份'),
          subtitle: admin ? tr('导出用户、记录、设置与模块清单') : adminOnly,
          enabled: admin && !_busy,
          onTap: () => _run(() => exportBackupFile(context, widget.store)),
        ),
        SettingsTile(
          title: tr('恢复备份'),
          subtitle: admin ? tr('覆盖本地记录与设置，保留视频') : adminOnly,
          enabled: admin && !_busy,
          onTap: () => _run(() => restoreBackupFile(context, widget.store)),
        ),
      ],
    );
  }
}

/// 设置 → 播放的分类：常用播放默认展开，其余点标题展开/收起。
/// 搜索时由外层只传入命中的分类，并强制展开其中的选项。
class _PlaybackCategorySpec {
  const _PlaybackCategorySpec({
    required this.id,
    required this.title,
    required this.icon,
    required this.keywords,
    required this.children,
    this.initiallyExpanded = false,
  });

  final String id;
  final String title;
  final IconData icon;
  final String keywords;
  final List<Widget> children;
  final bool initiallyExpanded;
}

class _PlaybackCategoryCard extends StatefulWidget {
  const _PlaybackCategoryCard({
    super.key,
    required this.spec,
    this.forceExpanded = false,
  });

  final _PlaybackCategorySpec spec;
  final bool forceExpanded;

  @override
  State<_PlaybackCategoryCard> createState() => _PlaybackCategoryCardState();
}

class _PlaybackCategoryCardState extends State<_PlaybackCategoryCard> {
  late bool _expanded = widget.spec.initiallyExpanded;

  @override
  void didUpdateWidget(covariant _PlaybackCategoryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec.id != widget.spec.id) {
      _expanded = widget.spec.initiallyExpanded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    final spec = widget.spec;
    final expanded = widget.forceExpanded || _expanded;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: p.subheadBg,
          child: InkWell(
            key: ValueKey('settings-playback-category-${spec.id}'),
            onTap: widget.forceExpanded
                ? null
                : () => setState(() => _expanded = !_expanded),
            child: Container(
              constraints: const BoxConstraints(minHeight: 40),
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: p.edge)),
              ),
              child: Row(
                children: [
                  HgSettingIcon(
                    icon: spec.icon,
                    size: 24,
                    iconSize: 13,
                    radius: 7,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      spec.title,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.35,
                        letterSpacing: .25,
                        fontWeight: FontWeight.w600,
                        color: p.mut,
                      ),
                    ),
                  ),
                  Text(
                    '${spec.children.length} 项',
                    style: TextStyle(fontSize: 11.5, color: p.mut),
                  ),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: expanded ? .5 : 0,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 19,
                      color: p.mut,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (expanded) ...spec.children,
      ],
    );
  }
}

/// 播放设置里的内联选项网格：名称在上、选项在下，每行两个。
/// 视觉沿用「外观与通用 → 启动时打开的页面」的 2×2 大圆角按钮：
/// 未选浅灰底 + 细边，选中浅粉底 + 粉红边/字；选项多时自动多行。
class _OptionChoiceGrid<T> extends StatelessWidget {
  const _OptionChoiceGrid({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.keyPrefix,
  });

  final T value;
  final List<HgSegment<T>> options;
  final ValueChanged<T>? onChanged;
  final String? keyPrefix;

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    final active = onChanged != null;
    final rows = <Widget>[];
    for (var i = 0; i < options.length; i += 2) {
      final pair = options.skip(i).take(2).toList();
      rows.add(
        Row(
          spacing: 8,
          children: [
            for (final option in pair)
              Expanded(child: _choice(context, p, option, active)),
            if (pair.length == 1) const Expanded(child: SizedBox.shrink()),
          ],
        ),
      );
      if (i + 2 < options.length) rows.add(const SizedBox(height: 8));
    }
    return Opacity(
      opacity: active ? 1 : .45,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      ),
    );
  }

  Widget _choice(
    BuildContext context,
    HgPalette p,
    HgSegment<T> option,
    bool active,
  ) {
    final selected = option.value == value;
    return Material(
      color: selected ? p.pc : p.s2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected ? p.accent.withValues(alpha: .5) : p.edge,
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: keyPrefix == null
            ? null
            : ValueKey('$keyPrefix-${option.value}'),
        onTap: active ? () => onChanged!(option.value) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Text(
                option.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  color: selected ? p.accent : p.on,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RenderingTile extends StatefulWidget {
  const _RenderingTile();

  @override
  State<_RenderingTile> createState() => _RenderingTileState();
}

class _RenderingTileState extends State<_RenderingTile> {
  bool? _compatible;

  @override
  void initState() {
    super.initState();
    AppDevice.compatibleRendering().then((value) {
      if (mounted) setState(() => _compatible = value);
    });
  }

  Future<void> _switch(bool enabled) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(enabled ? tr('开启兼容渲染模式？') : tr('关闭兼容渲染模式？')),
        content: Text(tr('需要重启应用才能生效，正在进行的下载会中断。')),
        actions: [
          FocusRing(
            radius: 20,
            child: TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(tr('取消')),
            ),
          ),
          FocusRing(
            radius: 20,
            child: FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(tr('立即重启')),
            ),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    if (!await AppDevice.setCompatibleRendering(enabled) && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('兼容渲染模式未能保存，请重试'))));
    }
  }

  @override
  Widget build(BuildContext context) => HgSettingRow(
    icon: Icons.memory_rounded,
    title: tr('兼容渲染'),
    subtitle: tr('关闭 Impeller 改用 Skia，需重启生效'),
    trailing: AppSwitch(
      value: _compatible ?? false,
      onChanged: _compatible == null ? null : _switch,
    ),
    onTap: _compatible == null ? null : () => _switch(!(_compatible ?? false)),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _ProxyDialog extends StatefulWidget {
  const _ProxyDialog({required this.initial});
  final String initial;

  @override
  State<_ProxyDialog> createState() => _ProxyDialogState();
}

class _ProxyDialogState extends State<_ProxyDialog> {
  late final _address = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  void _submit() {
    final address = _address.text.trim();
    if (address.isNotEmpty) Navigator.pop(context, address);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('代理地址')),
    content: SizedBox(
      width: 420,
      child: FormTextField(
        controller: _address,
        autofocus: true,
        url: true,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          hintText: 'http://127.0.0.1:7890',
          helperText: tr('支持 HTTP、HTTPS、SOCKS5'),
        ),
      ),
    ),
    actions: [
      FocusRing(
        radius: 20,
        child: TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
      ),
      FocusRing(
        radius: 20,
        child: FilledButton(onPressed: _submit, child: Text(tr('保存'))),
      ),
    ],
  );
}

/// 逐个勾选模块/动漫/漫画：名单为空 = 全部生效；勾了谁就只有谁生效。
class _SourceChecklistTile extends StatelessWidget {
  const _SourceChecklistTile({
    required this.icon,
    required this.title,
    required this.selected,
    required this.onChanged,
  });
  final IconData icon;
  final String title;
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;

  static List<(String, String)> get _entries => [
    ('anime', tr('动漫')),
    ('manga', tr('漫画')),
    for (final site in SourceSite.allValues) (site.id, site.name),
  ];

  @override
  Widget build(BuildContext context) => HgSettingRow(
    icon: icon,
    title: title,
    subtitle: selected.isEmpty ? tr('全部模块') : tr('已选 {0} 个', [selected.length]),
    trailing: Icon(
      Icons.chevron_right_rounded,
      size: 18,
      color: HgPalette.of(context).mut,
    ),
    onTap: () async {
      var current = [...selected];
      await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setState) => AlertDialog(
            title: Text(title),
            content: SizedBox(
              width: 360,
              child: ListView(
                shrinkWrap: true,
                children: [
                  CheckboxListTile(
                    title: Text(tr('全部模块')),
                    value: current.isEmpty,
                    onChanged: (_) {
                      setState(() => current = []);
                      onChanged(current);
                    },
                  ),
                  const Divider(),
                  for (final (id, name) in _entries)
                    CheckboxListTile(
                      title: Text(name),
                      value: current.contains(id),
                      onChanged: (checked) {
                        setState(() {
                          if (checked == true) {
                            if (!current.contains(id)) current.add(id);
                          } else {
                            current.remove(id);
                          }
                        });
                        onChanged([...current]);
                      },
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('完成')),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> _editBlockedTagsDialog(
  BuildContext context,
  LocalStore store,
) async {
  final controller = TextEditingController(text: store.blockedTags.join('、'));
  final raw = await showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(tr('已屏蔽标签')),
      content: TextField(
        key: const ValueKey('settings-blocked-tags-input'),
        controller: controller,
        maxLines: 3,
        decoration: InputDecoration(hintText: tr('输入完整标签，用逗号或顿号分隔，例如：恐怖、猎奇')),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(tr('取消')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialog, controller.text),
          child: Text(tr('保存')),
        ),
      ],
    ),
  );
  if (raw == null || !context.mounted) return;
  final tags = raw
      .split(RegExp(r'[,，、\n]'))
      .map((tag) => tag.trim())
      .where((tag) => tag.isNotEmpty)
      .toSet()
      .toList();
  await saveSetting(context, () => store.setBlockedTags(tags));
}

/// HGhubX 设置→播放的「跳过片头/片尾」：-5/+5 微调、秒数输入框、
/// 关/30/60/90/120 秒 五档分段（同一张 HG 行里）。
class _HgSkipSecondsRow extends StatefulWidget {
  const _HgSkipSecondsRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<_HgSkipSecondsRow> createState() => _HgSkipSecondsRowState();
}

class _HgSkipSecondsRowState extends State<_HgSkipSecondsRow> {
  late final TextEditingController _controller = TextEditingController(
    text: '${widget.value}',
  );
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(_HgSkipSecondsRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && !_focus.hasFocus) {
      _controller.text = '${widget.value}';
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    final parsed = int.tryParse(_controller.text.trim()) ?? 0;
    final clamped = parsed.clamp(0, 600);
    if (_controller.text != '$clamped') _controller.text = '$clamped';
    if (clamped != widget.value) widget.onChanged(clamped);
  }

  void _set(int value) {
    final clamped = value.clamp(0, 600);
    _controller.text = '$clamped';
    if (clamped != widget.value) widget.onChanged(clamped);
  }

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: p.edge),
    );
    return HgSettingRow(
      icon: widget.icon,
      title: widget.title,
      subtitle: widget.subtitle,
      below: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 48),
            child: Row(
              children: [
                HgButton(
                  label: '-5',
                  minHeight: 40,
                  onTap: widget.value <= 0
                      ? null
                      : () => _set(widget.value - 5),
                ),
                const SizedBox(width: 6),
                SizedBox(
                  width: 82,
                  child: TextField(
                    controller: _controller,
                    focusNode: _focus,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(3),
                    ],
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.on,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 11,
                      ),
                      suffixText: tr('秒'),
                      suffixStyle: TextStyle(fontSize: 12, color: p.mut),
                      filled: true,
                      fillColor: p.s2,
                      enabledBorder: fieldBorder,
                      focusedBorder: fieldBorder.copyWith(
                        borderSide: BorderSide(color: p.accent, width: 1.4),
                      ),
                    ),
                    onChanged: (raw) {
                      final digits = raw.replaceAll(RegExp(r'\D'), '');
                      final parsed = digits.isEmpty
                          ? 0
                          : (int.tryParse(digits) ?? 0).clamp(0, 600);
                      if (parsed != widget.value) widget.onChanged(parsed);
                    },
                    onSubmitted: (_) => _commit(),
                  ),
                ),
                const SizedBox(width: 6),
                HgButton(
                  label: '+5',
                  minHeight: 40,
                  onTap: widget.value >= 600
                      ? null
                      : () => _set(widget.value + 5),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          HgSegmented<int>(
            value: widget.value,
            itemHeight: 34,
            fontSize: 12.5,
            options: const [
              (value: 0, label: '关'),
              (value: 30, label: '30秒'),
              (value: 60, label: '60秒'),
              (value: 90, label: '90秒'),
              (value: 120, label: '120秒'),
            ],
            onChanged: _set,
          ),
        ],
      ),
    );
  }
}

/// HGhubX 设置→播放的「定时退出」：关 / 播完当前集 / 15、30、45、60、90 分钟
/// / 自定义，绑定到当前播放会话（PlaybackSession.active）。
class _SettingsSleepTimerRow extends StatefulWidget {
  const _SettingsSleepTimerRow();

  @override
  State<_SettingsSleepTimerRow> createState() => _SettingsSleepTimerRowState();
}

class _SettingsSleepTimerRowState extends State<_SettingsSleepTimerRow> {
  static const _presets = [15, 30, 45, 60, 90];
  final _custom = TextEditingController();
  Timer? _ticker;
  bool _showCustom = false;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final session = PlaybackSession.active;
      if (session?.sleepAt != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _custom.dispose();
    super.dispose();
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }

  String _remaining(DateTime sleepAt) {
    final diff = sleepAt.difference(DateTime.now());
    final total = diff.isNegative ? 0 : diff.inSeconds;
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = total % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return hours > 0
        ? '$hours:${two(minutes)}:${two(seconds)}'
        : '${two(minutes)}:${two(seconds)}';
  }

  void _apply({int minutes = 0, bool episodeEnd = false}) {
    final session = PlaybackSession.active;
    if (session == null) {
      _toast(tr('当前没有正在播放的内容，请先开始播放'));
      return;
    }
    session.setSleepTimer(minutes: minutes, episodeEnd: episodeEnd);
    if (minutes > 0) {
      _toast(tr('已设置定时退出：{0} 分钟后', [minutes]));
    } else if (episodeEnd) {
      _toast(tr('已设置播完当前集后定时退出'));
    } else {
      _toast(tr('已关闭定时退出'));
    }
    setState(() {});
  }

  void _extend() {
    final session = PlaybackSession.active;
    final at = session?.sleepAt;
    if (session == null || at == null) return;
    final remain = at.difference(DateTime.now()).inMilliseconds;
    final minutes = (remain / 60000).ceil().clamp(0, 600) + 15;
    session.setSleepTimer(minutes: minutes.clamp(1, 600));
    _toast(tr('已延长 15 分钟'));
    setState(() {});
  }

  void _applyCustom() {
    final parsed = int.tryParse(_custom.text.trim());
    if (parsed == null || parsed < 1 || parsed > 480) {
      _toast(tr('自定义定时请输入 1–480 分钟'));
      return;
    }
    _apply(minutes: parsed);
    _custom.clear();
    setState(() => _showCustom = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    final session = PlaybackSession.active;
    final countdown = session?.sleepAt != null;
    final episodeEnd = session?.sleepAtEpisodeEnd == true;
    final minutes = session?.sleepMinutes ?? 0;
    String subtitle;
    if (session == null) {
      subtitle = tr('到点自动暂停播放');
    } else if (episodeEnd) {
      subtitle = tr('当前集播完后暂停播放');
    } else if (session.sleepAt case final at?) {
      subtitle = tr('{0} 后暂停播放', [_remaining(at)]);
    } else {
      subtitle = tr('到点自动暂停播放');
    }
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: p.edge),
    );
    return HgSettingRow(
      icon: Icons.nightlight_round,
      title: tr('定时退出'),
      subtitle: subtitle,
      trailing: countdown
          ? HgPillButton(
              label: tr('+15 分钟'),
              active: true,
              minHeight: 30,
              onTap: _extend,
            )
          : null,
      below: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 8,
            children: [
              HgPillButton(
                label: tr('关'),
                active: session == null || (!countdown && !episodeEnd),
                onTap: () => _apply(),
              ),
              HgPillButton(
                label: tr('播完当前集'),
                active: episodeEnd,
                onTap: () => _apply(episodeEnd: true),
              ),
              for (final preset in _presets)
                HgPillButton(
                  label: tr('{0} 分钟', [preset]),
                  active: countdown && minutes == preset,
                  onTap: () => _apply(minutes: preset),
                ),
              HgPillButton(
                label: tr('自定义'),
                active:
                    _showCustom ||
                    (countdown && !_presets.contains(minutes) && minutes > 0),
                onTap: () => setState(() => _showCustom = !_showCustom),
              ),
            ],
          ),
          if (_showCustom)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _custom,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(3),
                      ],
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: p.on,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                        hintText: tr('1–480 分钟'),
                        filled: true,
                        fillColor: p.s2,
                        enabledBorder: fieldBorder,
                        focusedBorder: fieldBorder.copyWith(
                          borderSide: BorderSide(color: p.accent, width: 1.4),
                        ),
                      ),
                      onSubmitted: (_) => _applyCustom(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  HgButton(label: tr('开始'), primary: true, onTap: _applyCustom),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
