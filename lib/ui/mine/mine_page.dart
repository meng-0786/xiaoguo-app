import 'dart:io';
import 'dart:ui' as ui;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';
import '../../catalog_sort.dart';
import '../../download_converter.dart';
import '../../merge_queue.dart';
import '../../download_overview.dart';
import '../../dock_preferences.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../../source_account.dart';
import '../app_scope.dart';
import '../home/home_feed_page.dart';
import '../theme/app_theme.dart';
import '../detail/detail_page.dart';
import '../explore/source_actions.dart';
import '../downloads/downloads_page.dart';
import '../history/history_page.dart';
import '../modules/modules_page.dart';
import '../sections/section_page.dart';
import '../shell/app_shell.dart';
import '../settings/settings_page.dart';
import '../settings/appearance_settings.dart' show themeModes;
import '../settings/source_account_view.dart';
import '../settings/source_qr_scan.dart';
import '../discovery/discovery_widgets.dart';
import '../widgets/cover_image.dart';
import '../widgets/drama_tile.dart';
import '../widgets/focus_ring.dart';
import '../widgets/page_header.dart';
import '../widgets/group_card.dart';
import '../../vpn/vpn_page.dart';

class MinePage extends StatelessWidget {
  const MinePage({
    super.key,
    required this.store,
    required this.downloads,
    required this.converter,
    required this.merges,
    required this.entryFocus,
    required this.onExitUp,
    this.section = 0,
  });
  final int section; // 0短剧 1漫画 2动漫，最近观看各区独立
  final LocalStore store;
  final DownloadOverview downloads;
  final DownloadConverter converter;
  final MergeQueue merges;
  final FocusNode entryFocus;
  final VoidCallback onExitUp;

  @override
  Widget build(BuildContext context) {
    final palette = HubPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    // HGhubX 3.10.4：我的页和设置页一样有淡淡的氛围渐变底。
    return Scaffold(
      backgroundColor: palette.bg,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(
                colors.primary.withValues(alpha: 0.08),
                palette.bg,
              ),
              palette.bg,
              Color.alphaBlend(
                colors.tertiary.withValues(alpha: 0.06),
                palette.bg,
              ),
            ],
          ),
        ),
        child: SafeArea(
          top: false,
          bottom: false,
          child: ListenableBuilder(
            listenable: store,
            builder: (context, _) => switch (AppScope.formFactorOf(context)) {
              FormFactor.phone => _phone(context),
              FormFactor.pad || FormFactor.window => _wide(context),
              FormFactor.television => _television(context),
            },
          ),
        ),
      ),
    );
  }

  void _openHistory(BuildContext context) =>
      openPage<void>(context, (_) => HistoryPage(store: store));

  void _openDownloads(BuildContext context) => openPage<void>(
    context,
    (_) => DownloadsPage(
      store: store,
      downloads: downloads,
      converter: converter,
      merges: merges,
    ),
  );

  Widget _userCard(BuildContext context) =>
      _UserCard(store: store, onTap: () => openUsers(context, store));

  void _openModules(BuildContext context) =>
      openPage<void>(context, (_) => ModulesPage(store: store));

  void _openSettings(BuildContext context) => openSettings(context, store);

  Future<void> _scanTvQr(BuildContext context) async {
    final repo = AppScope.of(context).repository;
    final text = await scanSourceQrText(
      context,
      tvDeviceSearch: () async => [
        for (final device in await repo.castDevices()) device.name,
      ],
    );
    if (text == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('扫一扫')),
        content: SingleChildScrollView(child: SelectableText(text)),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: text));
              Navigator.pop(dialog);
            },
            child: Text(tr('复制内容')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(tr('关闭')),
          ),
        ],
      ),
    );
  }

  Widget _mineSourcePill(BuildContext context, SourceSite source) {
    final p = HubPalette.of(context);
    final label = store.sourceLabel(source.id);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: math.min(MediaQuery.sizeOf(context).width * 0.62, 240),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1A101624),
              blurRadius: 14,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xD1FFFFFF), Color(0x8FFFFFFF)],
                ),
                border: Border.all(color: const Color(0x1F121826)),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: const ValueKey('mine-source-pill'),
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => pickSource(context, store),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 32),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.layers_outlined, size: 16, color: p.on),
                        const SizedBox(width: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 110),
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: p.on,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(Icons.expand_more_rounded, size: 12, color: p.on),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // 入口说具体事：下载带实时数量，不再是光秃秃三个名字排排站。
  Widget _entries(BuildContext context) => ListenableBuilder(
    listenable: downloads,
    builder: (context, _) => GroupCard(
      children: [
        if (store.canDownload)
          SettingsTile(
            icon: Icons.download_rounded,
            title: tr('下载'),
            subtitle: downloads.active > 0
                ? tr('正在下载 {0} 个 · 已完成 {1} 个', [
                    downloads.active,
                    downloads.completed,
                  ])
                : downloads.completed > 0
                ? tr('已完成 {0} 个', [downloads.completed])
                : tr('下载好的剧在这里看'),
            onTap: () => _openDownloads(context),
          ),
        if (store.profile.admin)
          SettingsTile(
            icon: Icons.extension_outlined,
            title: tr('模块'),
            subtitle: tr('站源模块的安装与开关'),
            onTap: () => _openModules(context),
          ),
        SettingsTile(
          icon: Icons.lan_outlined,
          title: tr('节点代理'),
          subtitle: tr('订阅节点 · 按模块勾选走代理'),
          onTap: () => openVpnPage(context),
        ),
        SettingsTile(
          icon: Icons.settings_outlined,
          title: tr('设置'),
          subtitle: tr('外观、播放、隐私与数据'),
          onTap: () => _openSettings(context),
        ),
      ],
    ),
  );

  Widget _poster(
    BuildContext context,
    WatchEntry entry,
    double? width, {
    FocusNode? focusNode,
  }) {
    final drama = entry.drama;
    final total = drama.episodes;
    return ProgressPoster(
      drama: drama,
      width: width,
      focusNode: focusNode,
      progress: total > 0 ? entry.episode / total : 0,
      caption: total > 0 && entry.episode >= total && entry.finished
          ? tr('已看完')
          : tr('看到第 {0} 集', [entry.episode]),
      tag: SourceSite.byId(drama.source).name,
      onTap: () => openDramaDetail(context, store, drama),
    );
  }

  Widget _phone(BuildContext context) {
    if (section == 0) return _phoneHome(context);
    return ListView(
      dragStartBehavior: AppScope.dragStartOf(context),
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 96,
      ),
      children: [
        PageHeader(title: tr('我的'), frosted: false),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _phoneUserCard(context),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: _SourceLoginCard(store: store),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _entries(context),
        ),
        SectionHeader(
          title: tr('最近观看'),
          action: tr('全部'),
          onAction: () => _openHistory(context),
        ),
        const SizedBox(height: 2),
        SectionRecentRow(store: store, anime: section == 2),
      ],
    );
  }

  /// 2026-12-30：按 HGhubX 的「我的」页改版：顶栏右侧齿轮设置、站源胶囊、
  /// 按源登录卡、我的收藏/观看历史分段页。原四宫格中
  /// 「下载中心 / 观看记录 / 站源模块」三张卡按用户要求删除；
  /// 「应用设置」收到顶栏齿轮里（仍然可以进去）。
  Widget _phoneHome(BuildContext context) {
    final p = HubPalette.of(context);
    final source = SourceSite.byId(store.source);
    return ListView(
      dragStartBehavior: AppScope.dragStartOf(context),
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 96,
      ),
      children: [
        PageHeader(
          title: tr('我的'),
          frosted: false,
          actions: [
            Material(
              color: p.s1,
              shape: CircleBorder(side: BorderSide(color: p.edge)),
              child: IconButton(
                key: const ValueKey('mine-scan'),
                tooltip: tr('扫一扫'),
                iconSize: 20,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 42,
                  height: 42,
                ),
                color: p.on,
                onPressed: () => _scanTvQr(context),
                icon: const Icon(Icons.qr_code_scanner_rounded),
              ),
            ),
            const SizedBox(width: 8),
            Material(
              color: p.s1,
              shape: CircleBorder(side: BorderSide(color: p.edge)),
              child: IconButton(
                tooltip: tr('设置'),
                iconSize: 20,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 42,
                  height: 42,
                ),
                color: p.on,
                onPressed: () => _openSettings(context),
                icon: const Icon(Icons.settings_rounded),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _mineSourcePill(context, source),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _SourceLoginCard(store: store),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: _MineTabs(store: store),
        ),
      ],
    );
  }

  Widget _phoneUserCard(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name = store.profile.name.trim().isEmpty
        ? tr('用户')
        : store.profile.name.trim();
    final initial = name.characters.first;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            colors.primaryContainer.withValues(alpha: 0.72),
            colors.surfaceContainerLow,
          ],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
        borderRadius: BorderRadius.circular(21),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 23,
            backgroundColor: colors.primary,
            foregroundColor: colors.onPrimary,
            child: Text(
              initial,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 15,
                    height: 1.2,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (store.profile.admin)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      tr('管理员'),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FocusRing(
            radius: 12,
            child: TextButton(
              key: const ValueKey('mine-switch-user'),
              onPressed: () => openUsers(context, store),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: Text(tr('切换用户')),
            ),
          ),
        ],
      ),
    );
  }

  String _downloadSize(int bytes) {
    if (bytes <= 0) return '0 KB';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String _glassLabel(DockMaterial material) => switch (material) {
    DockMaterial.solid => tr('关闭'),
    DockMaterial.frosted => tr('毛玻璃'),
    // Mnyyds 默认的液态玻璃就是“自动”玻璃效果，与官方截图文案一致。
    DockMaterial.liquidGlass => tr('自动'),
    DockMaterial.clearGlass => tr('液态玻璃'),
    DockMaterial.particleDots => tr('自动'),
  };

  // 2026-12-30：四宫格（下载中心 / 观看记录 / 站源模块）已从我的页删除，
  // 应用设置收到顶栏齿轮；这里保留旧实现但不再入口。
  // ignore: unused_element
  Widget _featureGrid(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // 图一风格：四张卡统一淡紫灰圆角图标底 + 深色图标，卡高一致。
    final iconBackground = Color.alphaBlend(
      colors.primary.withValues(alpha: 0.11),
      colors.surface,
    );
    final iconForeground = colors.primary;
    final downloadCard = _MineFeatureCard(
      icon: Icons.download_rounded,
      title: tr('下载中心'),
      subtitle: downloads.available
          ? tr('下载中 {0} · 已完成 {1} · {2}', [
              downloads.active,
              downloads.completed,
              _downloadSize(downloads.completedBytes),
            ])
          : tr('当前用户或设备不可用'),
      iconBackground: iconBackground,
      iconForeground: iconForeground,
      onTap: downloads.available ? () => _openDownloads(context) : null,
    );
    final historyCard = _MineFeatureCard(
      icon: Icons.history_rounded,
      title: tr('观看记录'),
      subtitle: tr('{0} 条观看记录', [store.history.length]),
      iconBackground: iconBackground,
      iconForeground: iconForeground,
      onTap: () => _openHistory(context),
    );
    final modulesCard = _MineFeatureCard(
      icon: Icons.extension_rounded,
      title: tr('站源模块'),
      subtitle: tr('已启用 {0} 个站源', [store.sources.length]),
      iconBackground: iconBackground,
      iconForeground: iconForeground,
      onTap: () => _openModules(context),
    );
    final settingsCard = _MineFeatureCard(
      icon: Icons.settings_rounded,
      title: tr('应用设置'),
      subtitle:
          '${themeModes[store.themeMode] ?? store.themeMode} · ${tr('玻璃效果：{0}', [_glassLabel(store.dockPreferences.material)])}',
      iconBackground: iconBackground,
      iconForeground: iconForeground,
      onTap: () => _openSettings(context),
    );
    return Column(
      spacing: 8,
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Expanded(child: downloadCard),
              Expanded(child: historyCard),
            ],
          ),
        ),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Expanded(child: modulesCard),
              Expanded(child: settingsCard),
            ],
          ),
        ),
      ],
    );
  }

  // ignore: unused_element
  Widget _countPill(BuildContext context, String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        fontWeight: FontWeight.w700,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  Widget _wide(BuildContext context) {
    final desktop = AppScope.formFactorOf(context) == FormFactor.window;
    final side = desktop ? 360.0 : 340.0;
    final gap = desktop ? 32.0 : 28.0;
    final minimum = desktop ? 140.0 : 120.0;
    final columnGap = desktop ? 18.0 : 16.0;
    final body = _MineWideBody(
      page: this,
      desktop: desktop,
      side: side,
      gap: gap,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth - 48;
        final split = width >= side + gap + 400;
        final gridWidth = split ? width - side - gap : width;
        final columns = ((gridWidth + columnGap) / (minimum + columnGap))
            .floor()
            .clamp(1, 99);
        return _MineLayoutScope(split: split, columns: columns, child: body);
      },
    );
  }

  Widget _television(BuildContext context) {
    const columns = 7;
    const gap = 20.0;
    const padding = EdgeInsets.fromLTRB(
      televisionInset,
      14,
      televisionInset,
      27,
    );
    final history = store.history;
    final recent = history.take(columns - 1).toList();
    return LayoutBuilder(
      builder: (context, constraints) {
        final tile =
            (constraints.maxWidth - padding.horizontal - gap * (columns - 1)) /
            columns;
        final page = SingleChildScrollView(
          padding: padding,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight - padding.vertical,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              spacing: 22,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        tr('最近观看'),
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (recent.isEmpty)
                      const _EmptyHistory(height: 200)
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: gap,
                        children: [
                          for (final (index, entry) in recent.indexed)
                            _poster(
                              context,
                              entry,
                              tile,
                              focusNode: index == 0 ? entryFocus : null,
                            ),
                          SizedBox(
                            width: tile,
                            child: _AllHistoryTile(
                              count: history.length,
                              onTap: () => _openHistory(context),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                Row(
                  spacing: 20,
                  children: [
                    Expanded(
                      child: _TelevisionEntry(
                        icon: Icons.person_rounded,
                        primary: true,
                        focusNode: recent.isEmpty ? entryFocus : null,
                        title: store.profile.name,
                        subtitle: tr('{0} · 切换用户', [
                          store.profile.admin ? tr('管理员') : tr('普通用户'),
                        ]),
                        onTap: () => openUsers(context, store),
                      ),
                    ),
                    if (store.profile.admin)
                      Expanded(
                        child: _TelevisionEntry(
                          icon: Icons.extension_outlined,
                          title: tr('模块'),
                          subtitle: tr('安装与管理站源模块'),
                          onTap: () => _openModules(context),
                        ),
                      ),
                    Expanded(
                      child: _TelevisionEntry(
                        icon: Icons.settings_outlined,
                        title: tr('设置'),
                        subtitle: tr('外观、播放、隐私与数据'),
                        onTap: () => _openSettings(context),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
        return Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (_, event) {
            if (event is KeyUpEvent ||
                event.logicalKey != LogicalKeyboardKey.arrowUp) {
              return KeyEventResult.ignored;
            }
            final moved = FocusManager.instance.primaryFocus?.focusInDirection(
              TraversalDirection.up,
            );
            if (moved != true) onExitUp();
            return KeyEventResult.handled;
          },
          child: page,
        );
      },
    );
  }

  Widget _historyGrid(
    BuildContext context,
    int columns, {
    required bool desktop,
  }) {
    final columnGap = desktop ? 18.0 : 16.0;
    final rowGap = desktop ? 22.0 : 20.0;
    final history = store.history.take(columns * 2).toList();
    if (history.isEmpty) return const _EmptyHistory(height: 240);
    return Column(
      spacing: rowGap,
      children: [
        for (var start = 0; start < history.length; start += columns)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: columnGap,
            children: [
              for (var index = start; index < start + columns; index++)
                Expanded(
                  child: index < history.length
                      ? _poster(context, history[index], null)
                      : const SizedBox.shrink(),
                ),
            ],
          ),
      ],
    );
  }
}

class _MineLayoutScope extends InheritedWidget {
  const _MineLayoutScope({
    required this.split,
    required this.columns,
    required super.child,
  });
  final bool split;
  final int columns;

  static _MineLayoutScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_MineLayoutScope>()!;

  @override
  bool updateShouldNotify(_MineLayoutScope oldWidget) =>
      split != oldWidget.split || columns != oldWidget.columns;
}

class _MineWideBody extends StatelessWidget {
  const _MineWideBody({
    required this.page,
    required this.desktop,
    required this.side,
    required this.gap,
  });
  final MinePage page;
  final bool desktop;
  final double side;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final layout = _MineLayoutScope.of(context);
    final split = layout.split;
    const sectionPadding = EdgeInsets.fromLTRB(4, 12, 0, 0);
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        page._userCard(context),
        const SizedBox(height: 16),
        page._entries(context),
      ],
    );
    final recent = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: tr('最近观看'),
          action: tr('全部'),
          onAction: () => page._openHistory(context),
          padding: split ? const EdgeInsets.only(left: 4) : sectionPadding,
        ),
        const SizedBox(height: 10),
        page._historyGrid(context, layout.columns, desktop: desktop),
      ],
    );
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        PageHeader(title: tr('我的'), frosted: false),
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 8, 32, 0),
          child: split
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: gap,
                  children: [
                    SizedBox(width: side, child: summary),
                    Expanded(child: recent),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [summary, recent],
                ),
        ),
      ],
    );
  }
}

class _UserCard extends StatelessWidget {
  const _UserCard({required this.store, required this.onTap});
  final LocalStore store;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final profile = store.profile;
    final fallback = Text(
      profile.name.characters.firstOrNull ?? '?',
      style: TextStyle(
        fontSize: 40,
        fontWeight: FontWeight.w700,
        color: colors.primary,
      ),
    );
    return Semantics(
      button: true,
      label: tr('{0} · 点按登录或切换账号', [profile.name]),
      child: FocusRing(
        radius: 24,
        child: Material(
          color: Colors.transparent,
          shape: smoothShape(24),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 104,
                    height: 104,
                    alignment: Alignment.center,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainer.withValues(
                        alpha: capsuleAlpha,
                      ),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: colors.shadow.withValues(alpha: .12),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: profile.avatar.isNotEmpty
                        ? Image.file(
                            File(profile.avatar),
                            width: 108,
                            height: 108,
                            fit: BoxFit.cover,
                            cacheWidth: 312,
                            errorBuilder: (_, _, _) => fallback,
                          )
                        : fallback,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    profile.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    tr('{0} · 点按登录或切换账号', [
                      profile.admin ? tr('管理员') : tr('普通用户'),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.onSurfaceVariant,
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
}

/// 手机端「我的」2×2 功能卡：柔和圆角方形图标 + 标题 + 实际状态副标题。
// ignore: unused_element
class _MineFeatureCard extends StatelessWidget {
  const _MineFeatureCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.iconBackground,
    required this.iconForeground,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final Color iconBackground;
  final Color iconForeground;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return FocusRing(
      radius: 22,
      child: Material(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 112),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(13, 11, 11, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: iconBackground,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(icon, size: 20, color: iconForeground),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontSize: 14,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontSize: 11.5,
                      height: 1.25,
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
}

class _AllHistoryTile extends StatelessWidget {
  const _AllHistoryTile({required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FocusRing(
      radius: 12,
      child: Material(
        color: colors.surfaceContainer.withValues(alpha: capsuleAlpha),
        shape: smoothShape(AppRadius.item),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: AspectRatio(
            aspectRatio: 2 / 3,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: colors.secondaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    color: colors.onSecondaryContainer,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  tr('全部'),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  tr('{0} 部', [count]),
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TelevisionEntry extends StatelessWidget {
  const _TelevisionEntry({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.primary = false,
    this.focusNode,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool primary;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FocusRing(
      radius: 20,
      scale: 1,
      child: Material(
        color: colors.surfaceContainer.withValues(alpha: capsuleAlpha),
        shape: smoothShape(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          focusNode: focusNode,
          focusColor: Colors.transparent,
          onTap: onTap,
          child: SizedBox(
            height: 84,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                spacing: 16,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: primary
                          ? colors.primaryContainer
                          : colors.secondaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      icon,
                      size: primary ? 26 : 24,
                      color: primary
                          ? colors.onPrimaryContainer
                          : colors.onSecondaryContainer,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 2,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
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
}

class _EmptyHistory extends StatelessWidget {
  const _EmptyHistory({required this.height});
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // 空状态裸图标+一句话，不套大胶囊盒子。
    return SizedBox(
      height: height,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 8,
        children: [
          Icon(Icons.history_rounded, size: 28, color: colors.onSurfaceVariant),
          Text(
            tr('还没有观看记录'),
            style: TextStyle(fontSize: 14, color: colors.onSurfaceVariant),
          ),
          Text(
            tr('看过的剧会出现在这里，接着上次继续看'),
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// 2026-12-30：我的页「按源登录卡」。有 account 能力的源显示登录状态 / 登录入口，
/// 复用现有账号登录弹窗和账号管理弹窗（和「站源模块 → 账号管理」共用同一套数据）。
class _SourceLoginCard extends StatefulWidget {
  const _SourceLoginCard({required this.store});
  final LocalStore store;

  @override
  State<_SourceLoginCard> createState() => _SourceLoginCardState();
}

class _SourceLoginCardState extends State<_SourceLoginCard>
    with WidgetsBindingObserver {
  SourceAccount? _account;
  String _source = '';
  bool _loading = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _source = widget.store.source;
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didUpdateWidget(covariant _SourceLoginCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.store.source != _source) {
      _source = widget.store.source;
      _account = null;
      _load();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load() async {
    final source = widget.store.source;
    if (source.isEmpty) return;
    final site = SourceSite.byId(source);
    if (!site.account) {
      if (mounted) {
        setState(() {
          _account = null;
          _loading = false;
        });
      }
      return;
    }
    if (mounted) setState(() => _loading = true);
    try {
      final repo = AppScope.of(context).repository;
      final account = await repo.sourceAccount(source);
      if (!mounted || widget.store.source != source) return;
      setState(() {
        _account = account;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || widget.store.source != source) return;
      setState(() {
        _account = null;
        _loading = false;
      });
    }
  }

  Future<void> _openAccount() async {
    final source = widget.store.source;
    final site = SourceSite.byId(source);
    if (!site.account || _busy) return;
    setState(() => _busy = true);
    try {
      final account = _account?.loggedIn == true
          ? await showSourceAccountManager(
              context,
              source: source,
              sourceName: site.name,
              initial: _account,
            )
          : await showSourceAccountLogin(
              context,
              source: source,
              sourceName: site.name,
            );
      if (account != null && mounted && widget.store.source == source) {
        setState(() => _account = account);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = HubPalette.of(context);
    final site = SourceSite.byId(widget.store.source);
    final avatar = Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: p.s2,
        border: Border.all(color: p.accent.withValues(alpha: 0.55), width: 2),
      ),
      alignment: Alignment.center,
      child: Icon(Icons.person_outline_rounded, size: 28, color: p.mut),
    );
    if (!site.account) {
      return HubCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            avatar,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('本机片库'),
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: p.on,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    tr('仅本地收藏与观看记录'),
                    style: TextStyle(fontSize: 12, color: p.mut),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    final loggedIn = _account?.loggedIn == true;
    final name = _account?.name.trim() ?? '';
    final title = loggedIn ? (name.isEmpty ? tr('已登录') : name) : tr('未登录');
    final subtitle = loggedIn
        ? tr('已登录 · 点击管理或退出登录')
        : (_loading && _account == null
              ? tr('正在读取登录状态…')
              : tr('登录后查看账号收藏、关注和观看记录'));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openAccount,
      child: HubCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          children: [
            avatar,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: p.on,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, height: 1.35, color: p.mut),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (_busy)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              HubPill(
                label: loggedIn ? tr('管理') : tr('登录'),
                selected: true,
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: p.onPrimary,
                ),
                onTap: _openAccount,
              ),
          ],
        ),
      ),
    );
  }
}

/// 2026-12-30 晚：我的页「我的收藏 / 观看历史」按 HGhubX 的收藏 / 历史页改成小海报网格。
/// 手机一排 4 个（宽屏更多），并带「筛选已加载条目 / 收藏筛选 / 管理多选 / 清空」。
/// 只显示当前站源的收藏与观看记录；全部观看记录仍可从底部「历史」进入。
enum _MineWatchFilter { any, unfinished, finished }

enum _MineRunFilter { any, ongoing, finished }

class _MineTabs extends StatefulWidget {
  const _MineTabs({required this.store});
  final LocalStore store;

  @override
  State<_MineTabs> createState() => _MineTabsState();
}

class _MineTabsState extends State<_MineTabs> {
  bool _historyTab = false;
  bool _allSources = false;
  final TextEditingController _search = TextEditingController();
  String _query = '';
  bool _managing = false;
  final Set<String> _selected = {};
  _MineWatchFilter _watchFilter = _MineWatchFilter.any;
  _MineRunFilter _runFilter = _MineRunFilter.any;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _isFinished(WatchEntry? entry) {
    if (entry == null) return false;
    final total = entry.drama.episodes;
    return entry.finished && (total <= 0 || entry.episode >= total);
  }

  String? _runState(Drama drama) {
    final raw = drama.releaseStatus.trim().toLowerCase();
    if (raw == 'finished' || raw == 'completed') return 'finished';
    if (raw == 'ongoing') return 'ongoing';
    return null;
  }

  String get _watchFilterLabel => switch (_watchFilter) {
    _MineWatchFilter.any => tr('不限'),
    _MineWatchFilter.unfinished => tr('未看完'),
    _MineWatchFilter.finished => tr('已看完'),
  };

  String get _runFilterLabel => switch (_runFilter) {
    _MineRunFilter.any => tr('不限'),
    _MineRunFilter.ongoing => tr('连载中'),
    _MineRunFilter.finished => tr('已完结'),
  };

  void _switchTab(bool history) {
    if (_historyTab == history) return;
    setState(() {
      _historyTab = history;
      _managing = false;
      _selected.clear();
      _query = '';
      _search.clear();
      _watchFilter = _MineWatchFilter.any;
      _runFilter = _MineRunFilter.any;
    });
  }

  void _setQuery(String value) {
    setState(() {
      _query = value;
      _selected.clear();
    });
  }

  void _toggleManaging() {
    setState(() {
      _managing = !_managing;
      _selected.clear();
    });
  }

  void _toggleSelected(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final source = widget.store.source;
        final favorites = _allSources
            ? List.of(widget.store.starred)
            : [
                for (final drama in widget.store.starred)
                  if (drama.source == source) drama,
              ];
        final history = _allSources
            ? List.of(widget.store.history)
            : [
                for (final entry in widget.store.history)
                  if (entry.drama.source == source) entry,
              ];
        final historyById = <String, WatchEntry>{
          for (final entry in widget.store.history) entry.drama.id: entry,
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 48,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: HubPalette.of(context).s3,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _tab(context, tr('我的收藏'), !_historyTab, () {
                      _switchTab(false);
                    }),
                  ),
                  Expanded(
                    child: _tab(context, tr('观看历史'), _historyTab, () {
                      _switchTab(true);
                    }),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const ValueKey('mine-all-sources-toggle'),
                onPressed: () => setState(() {
                  _allSources = !_allSources;
                  _selected.clear();
                  _managing = false;
                }),
                icon: Icon(
                  _allSources ? Icons.check_circle_rounded : Icons.public_rounded,
                  size: 18,
                ),
                label: Text(
                  _allSources
                      ? tr('全部视图：所有站源')
                      : tr('全部视图：仅当前站源'),
                ),
              ),
            ),
            if (_historyTab)
              ..._historyView(context, history)
            else
              ..._favoriteView(context, favorites, historyById),
          ],
        );
      },
    );
  }

  Widget _tab(
    BuildContext context,
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
    final p = HubPalette.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? p.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: selected ? p.onPrimary : p.mut,
          ),
        ),
      ),
    );
  }

  Widget _searchField(BuildContext context) => HubFilterField(
    key: const ValueKey('mine-filter-field'),
    hint: tr('筛选已加载条目…'),
    controller: _search,
    onChanged: _setQuery,
  );

  Widget _managePill(BuildContext context) => HubPill(
    key: const ValueKey('mine-manage-toggle'),
    label: _managing ? tr('完成') : tr('管理'),
    selected: _managing,
    onTap: _toggleManaging,
  );

  Widget _filterIconButton(BuildContext context, VoidCallback onTap) {
    final p = HubPalette.of(context);
    return IconButton(
      key: const ValueKey('mine-favorite-filter'),
      tooltip: tr('收藏筛选'),
      onPressed: onTap,
      iconSize: 18,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      style: IconButton.styleFrom(
        backgroundColor: p.s3,
        foregroundColor: p.mut,
        shape: const StadiumBorder(),
      ),
      icon: const Icon(Icons.tune_rounded),
    );
  }

  List<Widget> _favoriteView(
    BuildContext context,
    List<Drama> favorites,
    Map<String, WatchEntry> historyById,
  ) {
    final filtered = [
      for (final drama in favorites)
        if (_favoriteVisible(drama, historyById[drama.id])) drama,
    ];
    final selected = filtered.where((d) => _selected.contains(d.id)).length;
    return [
      Row(
        children: [
          Expanded(child: _searchField(context)),
          const SizedBox(width: 8),
          if (!_managing) ...[
            _filterIconButton(
              context,
              () => _openFavoriteFilter(context, favorites, historyById),
            ),
            const SizedBox(width: 6),
          ],
          _managePill(context),
        ],
      ),
      if (_managing)
        _selectionBar(
          context,
          selected: selected,
          total: filtered.length,
          onSelectAll: () => setState(
            () => _selected.addAll(filtered.map((drama) => drama.id)),
          ),
          onRemove: () => _removeSelected(history: false),
        ),
      const SizedBox(height: 12),
      if (favorites.isEmpty)
        _MineEmpty(
          icon: Icons.star_border_rounded,
          title: tr('还没有收藏'),
          message: tr('在视频页面点收藏，之后就能在这里找到'),
        )
      else if (filtered.isEmpty)
        _MineEmpty(
          icon: Icons.search_off_rounded,
          title: tr('没有匹配的收藏'),
          message: tr('换一个关键词或筛选条件试试'),
        )
      else
        _posterGrid(context, [
          for (final drama in filtered)
            _MinePosterCard(
              key: ValueKey('mine-card-${drama.id}'),
              drama: drama,
              entry: historyById[drama.id],
              selected: _managing ? _selected.contains(drama.id) : null,
              onTap: _managing
                  ? () => _toggleSelected(drama.id)
                  : () => openFeedPlayer(
                      context,
                      widget.store,
                      filtered,
                      filtered.indexOf(drama),
                    ),
            ),
        ]),
    ];
  }

  List<Widget> _historyView(BuildContext context, List<WatchEntry> history) {
    final filtered = [
      for (final entry in history)
        if (matchesTitle(entry.drama.title, _query)) entry,
    ];
    final selected = filtered
        .where((entry) => _selected.contains(entry.drama.id))
        .length;
    return [
      Row(
        children: [
          Expanded(child: _searchField(context)),
          const SizedBox(width: 8),
          _managePill(context),
          const SizedBox(width: 6),
          HubPill(
            key: const ValueKey('mine-clear-history'),
            label: tr('清空'),
            onTap: history.isEmpty ? null : () => _clearHistory(history),
          ),
        ],
      ),
      if (_managing)
        _selectionBar(
          context,
          selected: selected,
          total: filtered.length,
          onSelectAll: () => setState(
            () => _selected.addAll(filtered.map((entry) => entry.drama.id)),
          ),
          onRemove: () => _removeSelected(history: true),
        ),
      const SizedBox(height: 12),
      if (history.isEmpty)
        _MineEmpty(
          icon: Icons.history_rounded,
          title: tr('还没有观看记录'),
          message: tr('看过的剧会出现在这里，接着上次继续看'),
        )
      else if (filtered.isEmpty)
        _MineEmpty(
          icon: Icons.search_off_rounded,
          title: tr('没有匹配的观看记录'),
          message: tr('换一个关键词试试'),
        )
      else
        _posterGrid(context, [
          for (final entry in filtered)
            _MinePosterCard(
              key: ValueKey('mine-card-${entry.drama.id}'),
              drama: entry.drama,
              entry: entry,
              selected: _managing ? _selected.contains(entry.drama.id) : null,
              onTap: _managing
                  ? () => _toggleSelected(entry.drama.id)
                  : () => openFeedPlayer(context, widget.store, [
                      for (final entry in filtered) entry.drama,
                    ], filtered.indexOf(entry)),
            ),
        ]),
      const SizedBox(height: 14),
      Center(
        child: TextButton.icon(
          key: const ValueKey('mine-all-history'),
          onPressed: () =>
              openPage<void>(context, (_) => HistoryPage(store: widget.store)),
          icon: const Icon(Icons.history_rounded, size: 18),
          label: Text(tr('全部站源的观看记录')),
        ),
      ),
    ];
  }

  Widget _selectionBar(
    BuildContext context, {
    required int selected,
    required int total,
    required VoidCallback onSelectAll,
    required VoidCallback onRemove,
  }) {
    final p = HubPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Text(
            tr('已选 {0} 项', [selected]),
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: p.mut,
            ),
          ),
          const Spacer(),
          TextButton(
            key: const ValueKey('mine-select-all'),
            onPressed: total == 0 || selected >= total ? null : onSelectAll,
            style: TextButton.styleFrom(
              foregroundColor: p.accent,
              minimumSize: const Size(44, 34),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: Text(tr('全选')),
          ),
          TextButton(
            key: const ValueKey('mine-cancel-selection'),
            onPressed: _selected.isEmpty
                ? null
                : () => setState(_selected.clear),
            style: TextButton.styleFrom(
              foregroundColor: p.accent,
              minimumSize: const Size(44, 34),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: Text(tr('取消')),
          ),
          const SizedBox(width: 2),
          FilledButton(
            key: const ValueKey('mine-remove-selected'),
            onPressed: _selected.isEmpty ? null : onRemove,
            style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: Colors.white,
              disabledBackgroundColor: p.pc,
              disabledForegroundColor: p.onPc,
              minimumSize: const Size(52, 34),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              textStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: Text(tr('移除')),
          ),
        ],
      ),
    );
  }

  bool _favoriteVisible(Drama drama, WatchEntry? entry) {
    if (!matchesTitle(drama.title, _query)) return false;
    final finished = _isFinished(entry);
    if (_watchFilter == _MineWatchFilter.finished && !finished) return false;
    if (_watchFilter == _MineWatchFilter.unfinished && finished) return false;
    final run = _runState(drama);
    if (_runFilter == _MineRunFilter.ongoing && run != 'ongoing') return false;
    if (_runFilter == _MineRunFilter.finished && run != 'finished') {
      return false;
    }
    return true;
  }

  /// 小海报网格：手机竖屏一排 4 个（宽度更大时自适应更多列），不是原来的大列表卡。
  Widget _posterGrid(BuildContext context, List<Widget> children) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        final columns = math.max(4, (constraints.maxWidth / 90).floor());
        final tile = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: 12,
          children: [
            for (final child in children) SizedBox(width: tile, child: child),
          ],
        );
      },
    );
  }

  Future<void> _openFavoriteFilter(
    BuildContext context,
    List<Drama> favorites,
    Map<String, WatchEntry> historyById,
  ) async {
    final base = HubPalette.of(context);
    final watched = favorites
        .where((d) => _isFinished(historyById[d.id]))
        .length;
    final ongoing = favorites.where((d) => _runState(d) == 'ongoing').length;
    final finished = favorites.where((d) => _runState(d) == 'finished').length;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: base.s1,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final p = HubPalette.of(context);
          void pick(VoidCallback change) {
            setState(change);
            setSheetState(() {});
          }

          Widget option(
            String label,
            int count,
            bool selected,
            VoidCallback onTap,
          ) {
            return InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 13,
                  horizontal: 4,
                ),
                child: Row(
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: p.on,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: p.mut,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          Widget sectionHeader(String label, String value, int count) {
            return Row(
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: p.mut,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: p.pc,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$value $count',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: p.onPc,
                    ),
                  ),
                ),
              ],
            );
          }

          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(
                      tr('收藏筛选'),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: p.on,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Divider(height: 1, color: p.edge),
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: sectionHeader(
                      tr('观看状态'),
                      _watchFilterLabel,
                      switch (_watchFilter) {
                        _MineWatchFilter.finished => watched,
                        _MineWatchFilter.unfinished =>
                          favorites.length - watched,
                        _MineWatchFilter.any => favorites.length,
                      },
                    ),
                  ),
                  option(
                    tr('不限'),
                    favorites.length,
                    _watchFilter == _MineWatchFilter.any,
                    () => pick(() => _watchFilter = _MineWatchFilter.any),
                  ),
                  option(
                    tr('未看完'),
                    favorites.length - watched,
                    _watchFilter == _MineWatchFilter.unfinished,
                    () =>
                        pick(() => _watchFilter = _MineWatchFilter.unfinished),
                  ),
                  option(
                    tr('已看完'),
                    watched,
                    _watchFilter == _MineWatchFilter.finished,
                    () => pick(() => _watchFilter = _MineWatchFilter.finished),
                  ),
                  const SizedBox(height: 8),
                  Divider(height: 1, color: p.edge),
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: sectionHeader(
                      tr('连载状态'),
                      _runFilterLabel,
                      switch (_runFilter) {
                        _MineRunFilter.ongoing => ongoing,
                        _MineRunFilter.finished => finished,
                        _MineRunFilter.any => favorites.length,
                      },
                    ),
                  ),
                  option(
                    tr('不限'),
                    favorites.length,
                    _runFilter == _MineRunFilter.any,
                    () => pick(() => _runFilter = _MineRunFilter.any),
                  ),
                  option(
                    tr('连载中'),
                    ongoing,
                    _runFilter == _MineRunFilter.ongoing,
                    () => pick(() => _runFilter = _MineRunFilter.ongoing),
                  ),
                  option(
                    tr('已完结'),
                    finished,
                    _runFilter == _MineRunFilter.finished,
                    () => pick(() => _runFilter = _MineRunFilter.finished),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const ValueKey('mine-filter-done'),
                    onPressed: () => Navigator.pop(sheetContext),
                    style: FilledButton.styleFrom(
                      backgroundColor: p.primary,
                      foregroundColor: p.onPrimary,
                      minimumSize: const Size.fromHeight(46),
                      shape: const StadiumBorder(),
                      textStyle: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: Text(tr('完成')),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<bool> _confirm(String title, String message) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            key: const ValueKey('mine-confirm-ok'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('确定')),
          ),
        ],
      ),
    );
    return accepted == true;
  }

  Future<void> _removeSelected({required bool history}) async {
    final ids = Set<String>.of(_selected);
    if (ids.isEmpty) return;
    final accepted = await _confirm(
      history
          ? tr('移除所选的 {0} 条观看记录？', [ids.length])
          : tr('移除所选的 {0} 项收藏？', [ids.length]),
      history
          ? tr('只移除本机记录，不影响已下载的内容。')
          : tr('只移除收藏，不影响追剧和已下载的内容。'),
    );
    if (!accepted || !mounted) return;
    if (history) {
      await widget.store.removeHistory(ids);
    } else {
      await widget.store.removeStarred(ids);
    }
    if (!mounted) return;
    setState(() => _selected.removeAll(ids));
  }

  Future<void> _clearHistory(List<WatchEntry> history) async {
    if (history.isEmpty) return;
    final name = SourceSite.byId(widget.store.source).name;
    final accepted = await _confirm(
      tr('清空全部观看记录？'),
      tr('只清除「{0}」的观看记录，收藏和其他站源不受影响。', [name]),
    );
    if (!accepted || !mounted) return;
    await widget.store.removeHistory({
      for (final entry in history) entry.drama.id,
    });
    if (!mounted) return;
    setState(_selected.clear);
  }
}

/// 我的页收藏 / 历史的小海报卡：2:3 封面 + 集数 / 评分 / 观看进度角标，下面标题 + 一行说明。
class _MinePosterCard extends StatelessWidget {
  const _MinePosterCard({
    super.key,
    required this.drama,
    required this.entry,
    required this.onTap,
    this.selected,
  });
  final Drama drama;
  final WatchEntry? entry;
  final VoidCallback onTap;

  /// null = 普通模式；非 null = 管理模式（显示选择圈）。
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final p = HubPalette.of(context);
    final total = drama.episodes;
    final w = entry;
    final finished =
        w != null && w.finished && (total <= 0 || w.episode >= total);
    final category = drama.category.trim();
    final caption = w == null
        ? (category.isNotEmpty
              ? category
              : (total > 0 ? tr('共 {0} 集', [total]) : tr('收藏')))
        : finished
        ? tr('已看完')
        : tr('看到第 {0} 集', [w.episode]);
    final progress = w == null || total <= 0
        ? 0.0
        : (w.episode / total).clamp(0.0, 1.0).toDouble();
    final selecting = selected != null;
    final isSelected = selected == true;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 2 / 3,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    DramaCover(
                      drama: drama,
                      radius: 12,
                      details: false,
                      decodeWidth: 220,
                    ),
                    if (total > 0)
                      Positioned(
                        left: 4,
                        top: 4,
                        child: _overlayBadge(tr('全 {0} 集', [total])),
                      ),
                    if (!selecting && drama.score.trim().isNotEmpty)
                      Positioned(
                        right: 4,
                        top: 4,
                        child: _overlayBadge('★ ${drama.score.trim()}'),
                      ),
                    if (w != null)
                      Positioned(
                        left: 4,
                        bottom: progress > 0 ? 6 : 4,
                        child: _overlayBadge('▶ ${tr('第 {0} 集', [w.episode])}'),
                      ),
                    if (progress > 0)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 3,
                          backgroundColor: Colors.black.withValues(alpha: 0.3),
                          color: p.accent,
                        ),
                      ),
                    if (isSelected)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ColoredBox(
                            color: p.accent.withValues(alpha: 0.18),
                          ),
                        ),
                      ),
                    if (selecting)
                      Positioned(
                        right: 4,
                        top: 4,
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: isSelected
                                ? p.accent
                                : Colors.black.withValues(alpha: 0.35),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.6),
                          ),
                          child: isSelected
                              ? const Icon(
                                  Icons.check_rounded,
                                  size: 14,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              drama.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.25,
                fontWeight: FontWeight.w600,
                color: p.on,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.2,
                fontWeight: FontWeight.w500,
                color: p.mut,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _overlayBadge(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.58),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 9.5,
        height: 1.15,
        color: Colors.white,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _MineEmpty extends StatelessWidget {
  const _MineEmpty({
    required this.icon,
    required this.title,
    required this.message,
  });
  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final p = HubPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: p.s2,
              borderRadius: BorderRadius.circular(20),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 28, color: p.on),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: p.on,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, height: 1.5, color: p.mut),
          ),
        ],
      ),
    );
  }
}
