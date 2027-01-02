import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../app_scope.dart';
import '../discovery/discovery_widgets.dart';
import '../modules/modules_page.dart';
import '../shell/app_shell.dart';
import '../widgets/focus_ring.dart';

/// 2026-12-30 晚：按 HGhubX 的「切换视频源」底部弹窗重做（用户图 7）：
/// 紧凑一行一个源（圆角小标 + 名称 + 版本 + 使用中），去掉「整理 / 测速」入口，
/// 底部只保留「管理视频源」。不再显示「全部站源」小标题、数量副标题和分组标题。
Future<String?> showAllSourcesSheet(BuildContext anchor, LocalStore store) {
  final repository = AppScope.of(anchor).repository;
  final palette = HubPalette.of(anchor);
  final colors = Theme.of(anchor).colorScheme;
  return showModalBottomSheet<String>(
    context: anchor,
    // 直接用根 Navigator 弹出：盖住底栏一直贴到屏幕底部，不在下方留一截空白。
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: palette.s1,
    builder: (_) => DecoratedBox(
      // HGhubX 3.10.4 的切换视频源弹层也是淡淡的氛围渐变底。
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              colors.primary.withValues(alpha: 0.08),
              palette.s1,
            ),
            palette.s1,
            Color.alphaBlend(
              colors.tertiary.withValues(alpha: 0.06),
              palette.s1,
            ),
          ],
        ),
      ),
      child: _AllSourcesSheet(
        anchor: anchor,
        store: store,
        repository: repository,
      ),
    ),
  );
}

class _AllSourcesSheet extends StatefulWidget {
  const _AllSourcesSheet({
    required this.anchor,
    required this.store,
    required this.repository,
  });
  final BuildContext anchor;
  final LocalStore store;
  final AppRepository repository;

  @override
  State<_AllSourcesSheet> createState() => _AllSourcesSheetState();
}

class _AllSourcesSheetState extends State<_AllSourcesSheet> {
  final Map<String, String> _versions = {};
  final TextEditingController _search = TextEditingController();
  String _query = '';
  String _group = '';

  @override
  void initState() {
    super.initState();
    _loadVersions();
  }

  Future<void> _loadVersions() async {
    try {
      final modules = await widget.repository.modules();
      if (!mounted) return;
      setState(() {
        for (final module in modules) {
          if (module.version.isNotEmpty) _versions[module.id] = module.version;
        }
      });
    } catch (_) {
      // 没有管理员权限或读不到模块列表时不显示版本号，不影响切换站源。
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _canManage => widget.store.profile.admin && widget.store.canBrowse;

  void _manage() {
    Navigator.pop(context);
    openPage<void>(widget.anchor, (_) => ModulesPage(store: widget.store));
  }

  void _tap(SourceSite source) {
    Navigator.pop(context, source.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = HubPalette.of(context);
    final all = [
      for (final source in widget.store.sources)
        if (!widget.store.isSourceArchived(source.id) && source.id != 'hongguo')
          source,
    ];
    final groupNames = widget.store.moduleGroupNames;
    final grouped = _group.isEmpty
        ? all
        : [
            for (final source in all)
              if (widget.store.moduleGroupOverrides[source.id] == _group)
                source,
          ];
    final query = _query.trim().toLowerCase();
    final sources = query.isEmpty
        ? grouped
        : [
            for (final source in grouped)
              if (widget.store
                      .sourceLabel(source.id)
                      .toLowerCase()
                      .contains(query) ||
                  source.name.toLowerCase().contains(query) ||
                  source.id.toLowerCase().contains(query))
                source,
          ];
    // 2027-01-02：站源多到出现搜索框时，把弹层高度固定成可用高度的 82%。
    // 之前高度跟着结果条数收缩：搜索后结果变少，整个弹层会缩到屏幕底部
    // （用户截图：搜「笔盒」后弹层掉到底部）。固定后搜索/筛选时位置不动；
    // 键盘弹出时窗口变矮，82% 跟着当前高度算，仍然贴在键盘上方。
    final fixedHeight = all.length > 6;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.82;
    final Widget listArea;
    if (all.isEmpty) {
      listArea = Padding(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              tr('当前没有已启用站源，可以导入视频源或到管理站源启用。'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: p.mut),
            ),
            if (_canManage) ...[
              const SizedBox(height: 14),
              FilledButton.icon(
                key: const ValueKey('all-sources-import-empty'),
                onPressed: _manage,
                icon: const Icon(Icons.add_link_rounded, size: 18),
                label: Text(tr('导入视频源')),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  shape: const StadiumBorder(),
                ),
              ),
            ],
          ],
        ),
      );
    } else if (sources.isEmpty) {
      listArea = Padding(
        padding: const EdgeInsets.all(28),
        child: Text(
          tr('没有匹配的站源'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: p.mut),
        ),
      );
    } else {
      listArea = ListView.separated(
        key: const ValueKey('all-sources-list'),
        shrinkWrap: !fixedHeight,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        itemCount: sources.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) => _sourceTile(sources[index]),
      );
    }
    final hasList = all.isNotEmpty && sources.isNotEmpty;
    final content = Column(
      mainAxisSize: fixedHeight ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  tr('切换视频源'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: p.on,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('all-sources-close'),
                tooltip: tr('关闭'),
                onPressed: () => Navigator.pop(context),
                icon: Icon(Icons.close_rounded, size: 22, color: p.on),
              ),
            ],
          ),
        ),
        Divider(height: 1, thickness: 1, color: p.edge),
        if (fixedHeight)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: HubFilterField(
              key: const ValueKey('all-sources-search'),
              hint: tr('搜索站源…'),
              controller: _search,
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
        if (groupNames.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  HubPill(
                    key: const ValueKey('all-sources-group-all'),
                    label: tr('全部'),
                    selected: _group.isEmpty,
                    fontSize: 12,
                    onTap: () => setState(() => _group = ''),
                  ),
                  for (final name in groupNames) ...[
                    const SizedBox(width: 6),
                    HubPill(
                      key: ValueKey('all-sources-group-$name'),
                      label: name,
                      selected: _group == name,
                      fontSize: 12,
                      onTap: () => setState(() => _group = name),
                    ),
                  ],
                ],
              ),
            ),
          ),
        if (hasList)
          Flexible(
            fit: fixedHeight ? FlexFit.tight : FlexFit.loose,
            child: listArea,
          )
        else if (fixedHeight)
          Expanded(child: Center(child: listArea))
        else
          listArea,
        if (_canManage)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: OutlinedButton.icon(
              key: const ValueKey('all-sources-manage'),
              onPressed: _manage,
              icon: const Icon(Icons.link_rounded, size: 17),
              label: Text(tr('管理视频源')),
              style: OutlinedButton.styleFrom(
                foregroundColor: p.on,
                backgroundColor: p.s1,
                minimumSize: const Size.fromHeight(46),
                side: BorderSide(color: p.edge),
                shape: const StadiumBorder(),
                textStyle: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
    );
    return SafeArea(
      top: false,
      child: fixedHeight
          ? SizedBox(
              key: const ValueKey('all-sources-sheet'),
              height: maxHeight,
              child: content,
            )
          : ConstrainedBox(
              key: const ValueKey('all-sources-sheet'),
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: content,
            ),
    );
  }

  Future<void> _verifySource(SourceSite source) async {
    await showSourceVerifyDialog(
      context,
      repository: widget.repository,
      store: widget.store,
      site: source,
      title: widget.store.sourceLabel(source.id),
    );
  }

  Widget _sourceTile(SourceSite source) {
    final p = HubPalette.of(context);
    final active = widget.store.source == source.id;
    final version = _versions[source.id] ?? '';
    final label = widget.store.sourceLabel(source.id);
    final card = FocusRing(
      radius: 16,
      child: Material(
        color: active ? p.pc : p.s2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: active ? p.accent : p.edge,
            width: active ? 1.3 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('all-source-${source.id}'),
          onTap: () => _tap(source),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: active ? p.accent : p.pc,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    label.characters.first,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: active ? Colors.white : p.onPc,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          label,
                          key: ValueKey('all-source-name-${source.id}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: p.on,
                          ),
                        ),
                      ),
                      if (version.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Text(
                          'v$version',
                          key: ValueKey('all-source-version-${source.id}'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: active ? p.onPc : p.dim,
                          ),
                        ),
                      ],
                      if (source.adult) ...[
                        const SizedBox(width: 4),
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 12,
                          color: p.danger,
                        ),
                      ],
                    ],
                  ),
                ),
                if (active) ...[
                  const SizedBox(width: 2),
                  Icon(Icons.check_rounded, size: 15, color: p.accent),
                  const SizedBox(width: 2),
                  Text(
                    tr('使用中'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: p.accent,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    // 2026-12-31：盾牌放在源卡片外面（右边），点它不切源，打开站点验证。
    return Row(
      children: [
        Expanded(child: card),
        const SizedBox(width: 6),
        Material(
          color: p.s2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: p.edge),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('all-source-verify-${source.id}'),
            onTap: () => _verifySource(source),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(Icons.verified_user_outlined, size: 20, color: p.on),
            ),
          ),
        ),
      ],
    );
  }
}
