import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';
import '../../app_update.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../../resource_settings_editor.dart';
import '../../source_modules.dart';
import '../app_scope.dart';
import '../shell/app_shell.dart';
import '../shell/page_transition.dart';
import '../../page_animation.dart';
import '../users/users_view.dart';
import '../widgets/bar_button.dart';
import '../widgets/focus_ring.dart';
import '../widgets/hg_settings_ui.dart';
import '../modules/modules_page.dart';
import 'lan_interconnect_page.dart';
import 'settings_rows.dart';
import 'settings_sections.dart';
import 'storage_view.dart';
import '../widgets/page_header.dart';
import '../discovery/discovery_widgets.dart';

Future<void> openSettings(BuildContext context, LocalStore store) =>
    Navigator.of(
      context,
      rootNavigator: true,
    ).push<void>(MaterialPageRoute(builder: (_) => SettingsPage(store: store)));

typedef _Subpage = ({String title, WidgetBuilder body});

void openUsers(BuildContext context, LocalStore store) => openPage<void>(
  context,
  (context) => settingsSplit(context)
      ? SettingsPage(store: store, initialGroup: SettingsGroup.users)
      : Scaffold(
          appBar: GlassAppBar(
            frosted: false,
            title: Text(SettingsGroup.users.label),
          ),
          body: ListView(
            dragStartBehavior: AppScope.dragStartOf(context),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              UsersView(
                store: store,
                open: (title, body) => _openFullPage(context, title, body),
              ),
            ],
          ),
        ),
);

Future<void> openNetworkSettings(BuildContext context, LocalStore store) =>
    openPage<void>(context, (_) => _NetworkSettingsPage(store: store));

class _NetworkSettingsPage extends StatefulWidget {
  const _NetworkSettingsPage({required this.store});
  final LocalStore store;

  @override
  State<_NetworkSettingsPage> createState() => _NetworkSettingsPageState();
}

class _NetworkSettingsPageState extends State<_NetworkSettingsPage> {
  ResourceSettingsEditor? _editor;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _editor ??= ResourceSettingsEditor(
      AppScope.of(context).repository,
      widget.store,
    )..load();
  }

  @override
  void dispose() {
    _editor?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: GlassAppBar(
      frosted: false,
      title: Text(SettingsGroup.network.label),
    ),
    body: ListView(
      dragStartBehavior: AppScope.dragStartOf(context),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        SettingsSection(
          group: SettingsGroup.network,
          store: widget.store,
          editor: _editor!,
          open: (title, body) => _openFullPage(context, title, body),
        ),
      ],
    ),
  );
}

BoxDecoration _settingsAmbientDecoration(BuildContext context) {
  final colors = Theme.of(context).colorScheme;
  return BoxDecoration(
    color: colors.surface,
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Color.alphaBlend(
          colors.primary.withValues(alpha: 0.10),
          colors.surface,
        ),
        colors.surface,
        Color.alphaBlend(
          colors.tertiary.withValues(alpha: 0.08),
          colors.surface,
        ),
      ],
    ),
  );
}

/// HGhubX 3.10.4 设置首页每组图标的语义色：浅色用源码里的浅色值，
/// 深色用源码 `rgb(... / .17~.18)` 叠在 --p-s1 上的效果色。
({Color bg, Color fg}) _hgHomeIconColors(SettingsGroup group, HgPalette p) {
  Color tint(Color color, double alpha) =>
      Color.alphaBlend(color.withValues(alpha: alpha), p.surface);
  return switch (group) {
    SettingsGroup.appearance =>
      p.dark
          ? (
              bg: tint(const Color(0xFF38BDF8), .17),
              fg: const Color(0xFF7DD3FC),
            )
          : (bg: const Color(0xFFE0F2FE), fg: const Color(0xFF0369A1)),
    SettingsGroup.playback =>
      p.dark
          ? (
              bg: tint(const Color(0xFF34D399), .17),
              fg: const Color(0xFF6EE7B7),
            )
          : (bg: const Color(0xFFD1FAE5), fg: const Color(0xFF047857)),
    SettingsGroup.content =>
      p.dark
          ? (
              bg: tint(const Color(0xFFE879F9), .17),
              fg: const Color(0xFFF0ABFC),
            )
          : (bg: const Color(0xFFFAE8FF), fg: const Color(0xFFA21CAF)),
    SettingsGroup.sources =>
      p.dark
          ? (
              bg: tint(const Color(0xFF818CF8), .18),
              fg: const Color(0xFFA5B4FC),
            )
          : (bg: const Color(0xFFE0E7FF), fg: const Color(0xFF4338CA)),
    SettingsGroup.lan =>
      p.dark
          ? (
              bg: tint(const Color(0xFF22D3EE), .17),
              fg: const Color(0xFF67E8F9),
            )
          : (bg: const Color(0xFFCFFAFE), fg: const Color(0xFF0E7490)),
    SettingsGroup.network =>
      p.dark
          ? (
              bg: tint(const Color(0xFFFBBF24), .17),
              fg: const Color(0xFFFCD34D),
            )
          : (bg: const Color(0xFFFEF3C7), fg: const Color(0xFFB45309)),
    SettingsGroup.storage =>
      p.dark
          ? (
              bg: tint(const Color(0xFF94A3B8), .18),
              fg: const Color(0xFFCBD5E1),
            )
          : (bg: const Color(0xFFE2E8F0), fg: const Color(0xFF334155)),
    SettingsGroup.about => (bg: p.pc, fg: p.accent),
    _ => (bg: p.pc, fg: p.onPc),
  };
}

void _openFullPage(BuildContext context, String title, WidgetBuilder body) =>
    openPage<void>(
      context,
      (context) => Scaffold(
        appBar: GlassAppBar(frosted: false, title: Text(title)),
        body: DecoratedBox(
          decoration: _settingsAmbientDecoration(context),
          child: body(context),
        ),
      ),
    );

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.store,
    this.initialGroup = SettingsGroup.appearance,
  });
  final LocalStore store;
  final SettingsGroup initialGroup;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  ResourceSettingsEditor? _editor;
  final _groupsScope = FocusScopeNode(
    debugLabel: 'settings-groups',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
  final _detailScope = FocusScopeNode(
    debugLabel: 'settings-detail',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
  final _groupFocus = [for (final _ in SettingsGroup.values) FocusNode()];
  late var _group = widget.initialGroup;
  _Subpage? _subpage;
  FocusNode? _opener;
  var _detailFocused = false;
  final _settingsFilter = TextEditingController();
  String _settingsQuery = '';
  final Set<SettingsGroup> _openGroups = {};
  final Set<SettingsGroup> _searchCollapsed = {};
  List<SourceModule>? _modules;
  bool _modulesRequested = false;
  int? _cacheBytes;
  bool _cacheRequested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _editor ??= ResourceSettingsEditor(
      AppScope.of(context).repository,
      widget.store,
    )..load();
    if (!_modulesRequested) {
      _modulesRequested = true;
      _loadModules();
    }
    if (!_cacheRequested) {
      _cacheRequested = true;
      _loadCacheBytes();
    }
  }

  Future<void> _loadModules() async {
    try {
      final modules = await AppScope.of(context).repository.modules();
      if (mounted) setState(() => _modules = modules);
    } catch (_) {
      // 摘要读取失败时仍显示当前站源名。
    }
  }

  Future<void> _loadCacheBytes() async {
    try {
      final bytes = await AppScope.of(context).repository.cacheBytes();
      if (mounted) setState(() => _cacheBytes = bytes);
    } catch (_) {
      // 读不到缓存占用时仍显示缓存上限。
    }
  }

  @override
  void dispose() {
    _editor?.dispose();
    _settingsFilter.dispose();
    _groupsScope.dispose();
    _detailScope.dispose();
    for (final node in _groupFocus) {
      node.dispose();
    }
    super.dispose();
  }

  String? _summary(SettingsGroup group) {
    final store = widget.store;
    final scope = AppScope.of(context);
    final settings = _editor?.settings;
    final playback = store.playbackPreferences;
    final download = store.downloadPreferences;
    final downloadQuality = download.quality == 0
        ? tr('自动（优先高清）')
        : download.qualityLabel;
    final themeSummary = switch (store.themeMode) {
      'dark' => '深色',
      'light' => '浅色',
      _ => '跟随',
    };
    final languageSummary = store.language == 'system'
        ? tr('跟随')
        : (appLanguages[store.language] ?? store.language);
    final startSummary =
        LocalStore.startPageLabels[store.startPage] ?? tr('首页');
    final sourceName = SourceSite.byId(store.source).name;
    String? moduleVersion;
    for (final module in _modules ?? const <SourceModule>[]) {
      if (module.id == store.source) {
        moduleVersion = module.version;
        break;
      }
    }
    final sourceSummary = (moduleVersion ?? '').isNotEmpty
        ? '$sourceName v$moduleVersion'
        : sourceName;
    final speedSummary = playback.speed % 1 == 0
        ? '${playback.speed.toInt()}×'
        : '${playback.speed}×';
    final playbackSummary = [
      if (playback.speed != 1) speedSummary,
      if (playback.preferHighDefinition) tr('优先高清'),
      if (playback.backgroundPlayback) tr('后台播放'),
      if (playback.autoPictureInPicture) tr('自动画中画'),
      if (store.defaultIntroSkipSeconds > 0)
        tr('片头{0}秒', [store.defaultIntroSkipSeconds]),
      if (store.defaultOutroSkipSeconds > 0)
        tr('片尾{0}秒', [store.defaultOutroSkipSeconds]),
    ].join(' · ');
    return switch (group) {
      SettingsGroup.appearance => [
        themeSummary,
        if (store.fontWeightMode == 'on') tr('字体加粗'),
        languageSummary,
        startSummary,
      ].join(' · '),
      SettingsGroup.playback => playbackSummary,
      SettingsGroup.content =>
        store.blockedTags.isEmpty
            ? tr('未设置屏蔽')
            : tr('已屏蔽 {0} 个标签', [store.blockedTags.length]),
      SettingsGroup.danmaku =>
        '${playback.danmaku ? tr('开启') : tr('关闭')} · ${(playback.danmakuOpacity * 100).round()}%',
      SettingsGroup.bindings => tr('播放器键位与鼠标控制'),
      SettingsGroup.privacy =>
        Platform.isWindows ? tr('无痕浏览与贴边隐藏') : tr('无痕浏览'),
      SettingsGroup.download => [
        downloadQuality,
        settings == null
            ? tr('并发数读取中')
            : tr('同时下载 {0} 集', [settings.downloadConcurrency]),
      ].join(' · '),
      SettingsGroup.storage => _storageSummary(store),
      SettingsGroup.network =>
        store.strictSecurityMode ? tr('严格安全模式') : tr('兼容模式'),
      SettingsGroup.sources => sourceSummary,
      SettingsGroup.lan => null,
      SettingsGroup.data =>
        scope.webDavSync?.configured == true
            ? tr('WebDAV 已配置 · 导出与恢复备份')
            : tr('WebDAV · 导出与恢复备份'),
      SettingsGroup.users => tr('当前：{0}', [store.profile.name]),
      SettingsGroup.about =>
        scope.version.isEmpty
            ? tr('版本未知')
            : 'v${formatDisplayVersion(scope.version)}',
      SettingsGroup.diagnostics => tr('播放调试日记'),
    };
  }

  String _storageSummary(LocalStore store) {
    final limit = store.cacheLimitMb == 0
        ? tr('无上限')
        : '${store.cacheLimitMb} MB';
    final bytes = _cacheBytes;
    if (bytes == null || bytes < 0) return limit;
    return '${storageSize(bytes)} / $limit';
  }

  Widget _section(SettingsGroup group) => SettingsSection(
    group: group,
    store: widget.store,
    editor: _editor!,
    open: _open,
  );

  void _open(String title, WidgetBuilder body) {
    if (!settingsSplit(context)) {
      _openFullPage(context, title, body);
      return;
    }
    _opener = FocusManager.instance.primaryFocus;
    setState(() => _subpage = (title: title, body: body));
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusDetail());
  }

  void _closeSubpage() {
    final opener = _opener;
    _opener = null;
    setState(() => _subpage = null);
    if (!AppScope.of(context).television) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (opener != null && opener.context != null) revealFocus(opener);
    });
  }

  void _select(SettingsGroup group) {
    if (group == _group && _subpage == null) return;
    setState(() {
      _group = group;
      _subpage = null;
      _opener = null;
    });
  }

  FocusNode? _detailTarget({required bool resume}) {
    final last = _detailScope.focusedChild;
    if (resume && last != null && last.canRequestFocus) return last;
    final first = FocusTraversalGroup.of(
      context,
    ).findFirstFocus(_detailScope, ignoreCurrentFocus: true);
    return first == _detailScope ? null : first;
  }

  void _focusDetail() {
    if (!mounted || !AppScope.of(context).television) return;
    if (_detailTarget(resume: false) case final target?) revealFocus(target);
  }

  KeyEventResult _onGroupsKey(KeyEvent event) {
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    final target = _detailTarget(resume: true);
    if (target == null) return KeyEventResult.ignored;
    revealFocus(target);
    return KeyEventResult.handled;
  }

  KeyEventResult _onDetailKey(KeyEvent event) {
    if (!AppScope.of(context).television ||
        event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowLeft ||
        textFieldKeepsKey(event.logicalKey)) {
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus;
    if (focus != null && focus.focusInDirection(TraversalDirection.left)) {
      return KeyEventResult.handled;
    }
    revealFocus(_groupFocus[_group.index]);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) =>
      settingsSplit(context) ? _split(context) : _phone(context);

  Widget _phone(BuildContext context) {
    final scope = AppScope.of(context);
    final colors = Theme.of(context).colorScheme;
    // HGhubX 3.10.4：设置页有淡淡的氛围渐变背景，卡片是半透明玻璃。
    return Scaffold(
      appBar: GlassAppBar(frosted: false, title: Text(tr('设置'))),
      body: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(
                colors.primary.withValues(alpha: 0.10),
                colors.surface,
              ),
              colors.surface,
              Color.alphaBlend(
                colors.tertiary.withValues(alpha: 0.08),
                colors.surface,
              ),
            ],
          ),
        ),
        child: ListenableBuilder(
          listenable: Listenable.merge([
            widget.store,
            ?scope.webDavSync,
            // 核心设置异步读回后，画质 / 并发 / 代理副标题要随之刷新。
            ?_editor,
          ]),
          builder: (context, _) {
            final query = _settingsQuery.trim().toLowerCase();
            bool matches(SettingsGroup group) {
              if (query.isEmpty) return true;
              final summary = _summary(group);
              return group.label.toLowerCase().contains(query) ||
                  (summary != null && summary.toLowerCase().contains(query)) ||
                  settingsSearchAliases(group).toLowerCase().contains(query);
            }

            final experience = [
              SettingsGroup.appearance,
              SettingsGroup.playback,
              SettingsGroup.content,
            ].where(matches).toList();
            final sources = [
              SettingsGroup.sources,
              SettingsGroup.lan,
              SettingsGroup.network,
            ].where(matches).toList();
            final content = [SettingsGroup.storage].where(matches).toList();
            final account = [SettingsGroup.about].where(matches).toList();
            final any =
                experience.isNotEmpty ||
                sources.isNotEmpty ||
                content.isNotEmpty ||
                account.isNotEmpty;
            return ListView(
              dragStartBehavior: AppScope.dragStartOf(context),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: HubFilterField(
                    key: const ValueKey('settings-search-field'),
                    hint: tr('搜索设置…'),
                  controller: _settingsFilter,
                  onChanged: (value) => setState(() {
                    _settingsQuery = value;
                    _searchCollapsed.clear();
                  }),
                  ),
                ),
                if (experience.isNotEmpty)
                  _homeGroup(
                    context,
                    tr('基础体验'),
                    experience,
                    searchQuery: _settingsQuery,
                  ),
                if (sources.isNotEmpty)
                  _homeGroup(
                    context,
                    tr('源与连接'),
                    sources,
                    searchQuery: _settingsQuery,
                  ),
                if (content.isNotEmpty)
                  _homeGroup(
                    context,
                    tr('数据与诊断'),
                    content,
                    searchQuery: _settingsQuery,
                  ),
                if (account.isNotEmpty)
                  _homeGroup(
                    context,
                    tr('应用'),
                    account,
                    searchQuery: _settingsQuery,
                  ),
                if (!any)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 36),
                    child: Center(child: Text(tr('没有找到相关设置'))),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _homeGroup(
    BuildContext context,
    String title,
    List<SettingsGroup> groups, {
    String searchQuery = '',
  }) {
    final p = HgPalette.of(context);
    final searching = searchQuery.trim().isNotEmpty;
    final children = <Widget>[];
    for (var index = 0; index < groups.length; index++) {
      final group = groups[index];
      final expanded = searching
          ? !_searchCollapsed.contains(group)
          : _openGroups.contains(group);
      if (index > 0) {
        final previousExpanded =
            searching
                ? !_searchCollapsed.contains(groups[index - 1])
                : _openGroups.contains(groups[index - 1]);
        children.add(
          Divider(
            height: 1,
            thickness: 1,
            indent: expanded || previousExpanded ? 0 : 60,
            endIndent: 0,
            color: p.edge,
          ),
        );
      }
      children.add(_homeTile(context, group, expanded: expanded));
      if (expanded) {
        children.add(_inlineSection(group, searchQuery: searchQuery));
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 20, 2, 8),
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.35,
                  fontWeight: FontWeight.w500,
                  color: p.mut,
                ),
              ),
            ),
          ),
          // HGhubX 3.10.4：每个分组是一张连续白色圆角卡（--p-s1 / 细边），
          // 点一行原地展开，不是跳去另一个页面。
          HgSurfaceCard(child: Column(children: children)),
        ],
      ),
    );
  }

  /// 设置首页点开一组后在原卡片里直接显示的内容；展开时去掉子卡的圆角外框。
  Widget _inlineSection(SettingsGroup group, {String searchQuery = ''}) {
    final shown = switch (group) {
      SettingsGroup.storage => const [
        SettingsGroup.storage,
        SettingsGroup.download,
        SettingsGroup.data,
        SettingsGroup.diagnostics,
        SettingsGroup.privacy,
      ],
      _ => [group],
    };
    return Column(
      key: ValueKey('settings-inline-${group.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final item in shown)
          SettingsSection(
            group: item,
            store: widget.store,
            editor: _editor!,
            open: _open,
            embedded: true,
            searchQuery: searchQuery,
          ),
      ],
    );
  }

  Widget _homeTile(
    BuildContext context,
    SettingsGroup group, {
    required bool expanded,
  }) {
    final p = HgPalette.of(context);
    final iconColors = _hgHomeIconColors(group, p);
    final bg = iconColors.bg;
    final fg = iconColors.fg;
    final summary = _summary(group);
    return InkWell(
      key: ValueKey('settings-home-${group.name}'),
      onTap: () => _openGroup(group),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 62),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 14, 10),
          child: Row(
            children: [
              HgSettingIcon(
                icon: group.icon,
                size: 36,
                iconSize: 18,
                background: bg,
                foreground: fg,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Row(
                  children: [
                    Text(
                      group.label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                        color: p.on,
                      ),
                    ),
                    if (!expanded && summary != null) ...[
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.4,
                            color: p.mut,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              AnimatedRotation(
                turns: expanded ? 0.25 : 0,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: p.mut,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openGroup(SettingsGroup group) {
    // HGhubX 首页的「视频源」「局域网互联」是直接打开的入口（弹出管理页）；
    // 其余分组都在当前设置页原地展开 / 收起，不再跳到另一页。
    if (group == SettingsGroup.sources) {
      openPage<void>(context, (_) => ModulesPage(store: widget.store));
      return;
    }
    if (group == SettingsGroup.lan) {
      openPage<void>(context, (_) => LanInterconnectPage(store: widget.store));
      return;
    }
    setState(() {
      if (_settingsQuery.trim().isNotEmpty) {
        // 搜索结果里的分组默认展开，点一次收起来，再点展开。
        if (!_searchCollapsed.remove(group)) _searchCollapsed.add(group);
      } else if (!_openGroups.remove(group)) {
        _openGroups.add(group);
      }
    });
  }

  Widget _split(BuildContext context) {
    final television = AppScope.of(context).television;
    return PopScope(
      canPop: _subpage == null && !(television && _detailFocused),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_subpage != null) {
          _closeSubpage();
        } else {
          revealFocus(_groupFocus[_group.index]);
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: !television
              ? _desktop()
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 280,
                      child: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onKeyEvent: (_, event) => _onGroupsKey(event),
                        child: FocusScope(
                          node: _groupsScope,
                          child: _televisionGroups(),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onFocusChange: (focused) =>
                            setState(() => _detailFocused = focused),
                        onKeyEvent: (_, event) => _onDetailKey(event),
                        child: FocusScope(
                          node: _detailScope,
                          child: _detail(television),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _desktop() {
    final groups = SettingsGroup.values
        .where((g) => g.visibleFor(television: false))
        .toList();
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
          child: Row(
            spacing: 12,
            children: [
              BarButton(
                icon: Icons.arrow_back_rounded,
                tooltip: tr('返回'),
                onPressed: () => Navigator.maybePop(context),
              ),
              Text(tr('设置'), style: Theme.of(context).textTheme.titleLarge),
              Expanded(
                child: DefaultTabController(
                  length: groups.length,
                  initialIndex: groups.indexOf(_group),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final scale =
                          MediaQuery.textScalerOf(context).scale(14) / 14;
                      final labelWidth = (englishActive ? 94 : 32) * scale;
                      final compact =
                          box.maxWidth < groups.length * (labelWidth + 52);
                      final radius = BorderRadius.circular(14);
                      const inset = 4.0;
                      const weight = 2.0;
                      final scrollable =
                          box.maxWidth < groups.length * (labelWidth + 16);
                      return TabBar(
                        splashBorderRadius: radius,
                        overlayColor: WidgetStateProperty.resolveWith(
                          (states) => states.contains(WidgetState.focused)
                              ? colors.primary.withValues(alpha: .10)
                              : Colors.transparent,
                        ),
                        isScrollable: scrollable,
                        dividerHeight: 0,
                        labelPadding: const EdgeInsets.symmetric(
                          horizontal: inset,
                        ),
                        indicatorSize: TabBarIndicatorSize.tab,
                        indicatorWeight: weight,
                        indicatorPadding: const EdgeInsets.fromLTRB(
                          inset,
                          0,
                          inset,
                          weight,
                        ),
                        indicator: BoxDecoration(
                          color: colors.primaryContainer,
                          borderRadius: radius,
                        ),
                        labelColor: colors.onPrimaryContainer,
                        unselectedLabelColor: colors.onSurfaceVariant,
                        onTap: (index) => _select(groups[index]),
                        tabs: [
                          for (final group in groups)
                            Tab(
                              key: ValueKey('settings-${group.name}'),
                              height: compact ? 44 + 18 * scale : 46,
                              child: _SettingsTabLabel(
                                group: group,
                                selected: _group == group,
                                compact: compact,
                                scrollable: scrollable,
                                radius: radius,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: _detail(false)),
      ],
    );
  }

  Widget _televisionGroups() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(televisionInset + 8, 27, 12, 0),
          child: SizedBox(
            height: 48,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                tr('设置'),
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(televisionInset, 4, 16, 27),
              children: _groupItems(),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _groupItems() => [
    for (final group in SettingsGroup.values)
      if (group.visibleFor(television: true))
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: SettingsGroupItem(
            key: ValueKey('settings-${group.name}'),
            icon: group.icon,
            label: group.label,
            selected: group == _group,
            focusNode: _groupFocus[group.index],
            autofocus: group == _group,
            onTap: () => _select(group),
            onFocus: () => _select(group),
          ),
        ),
  ];

  Widget _detail(bool television) {
    final subpage = _subpage;
    final top = television ? 27.0 : 20.0;
    final right = television ? televisionInset : 24.0;
    Widget content(SettingsGroup group) => SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(24, 8, right, television ? 27 : 32),
      child: _section(group),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: subpage != null,
          child: ExcludeFocus(
            excluding: subpage != null,
            child: AnimatedPageStack(
              animation: television
                  ? PageAnimation.none
                  : PageAnimationScope.of(context),
              keepAlive: false,
              fullWidthSlide:
                  AppScope.formFactorOf(context) == FormFactor.window,
              index: _group.index,
              children: [
                for (final group in SettingsGroup.values)
                  Builder(
                    builder: (_) => Column(
                      key: ValueKey(group),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _DetailHeader(
                          title: group.label,
                          top: top,
                          right: right,
                        ),
                        Expanded(child: content(group)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (subpage != null)
          Column(
            key: ValueKey(subpage.title),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _DetailHeader(
                title: subpage.title,
                top: top,
                right: right,
                onBack: television ? null : _closeSubpage,
              ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(left: 8, right: right - 16),
                  child: subpage.body(context),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _SettingsTabLabel extends StatefulWidget {
  const _SettingsTabLabel({
    required this.group,
    required this.selected,
    required this.compact,
    required this.scrollable,
    required this.radius,
  });

  final SettingsGroup group;
  final bool selected;
  final bool compact;
  final bool scrollable;
  final BorderRadius radius;

  @override
  State<_SettingsTabLabel> createState() => _SettingsTabLabelState();
}

class _SettingsTabLabelState extends State<_SettingsTabLabel> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Container(
        width: widget.scrollable ? null : double.infinity,
        height: double.infinity,
        padding: EdgeInsets.symmetric(horizontal: widget.scrollable ? 10 : 0),
        decoration: BoxDecoration(
          color: _hovered && !widget.selected
              ? colors.onSurface.withValues(alpha: .08)
              : null,
          borderRadius: widget.radius,
        ),
        child: Flex(
          direction: widget.compact ? Axis.vertical : Axis.horizontal,
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: widget.compact ? 3 : 7,
          children: [
            Icon(widget.group.icon, size: 19),
            Text(widget.group.label, maxLines: 1),
          ],
        ),
      ),
    );
  }
}

class _DetailHeader extends StatelessWidget {
  const _DetailHeader({
    required this.title,
    required this.top,
    required this.right,
    this.onBack,
  });
  final String title;
  final double top;
  final double right;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(onBack == null ? 24 : 16, top, right, 0),
    child: SizedBox(
      height: 48,
      child: Row(
        spacing: 4,
        children: [
          if (onBack != null)
            BarButton(
              icon: Icons.arrow_back_rounded,
              tooltip: tr('返回'),
              onPressed: onBack,
            ),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
