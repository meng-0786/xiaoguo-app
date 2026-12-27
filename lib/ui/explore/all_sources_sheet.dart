import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../../source_health.dart';
import '../app_scope.dart';
import '../modules/modules_page.dart';
import '../shell/app_shell.dart';
import '../widgets/focus_ring.dart';
import '../widgets/source_speed_sheet.dart';

/// 全部站源面板：圆角站源卡、分组折叠、测速排行、管理入口和批量整理卸载。
Future<String?> showAllSourcesSheet(BuildContext anchor, LocalStore store) {
  final repository = AppScope.of(anchor).repository;
  return showModalBottomSheet<String>(
    context: anchor,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) =>
        _AllSourcesSheet(anchor: anchor, store: store, repository: repository),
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
  final Map<String, SourceCheckResult> _checks = {};
  final Set<String> _collapsed = {};
  final Set<String> _selected = {};
  bool _checking = false;
  bool _organizing = false;
  bool _removing = false;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStore);
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    super.dispose();
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  bool get _canManage => widget.store.profile.admin && widget.store.canBrowse;

  Future<void> _test() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      await showSourceSpeedRanking(
        context,
        sources: List<SourceSite>.of(widget.store.sources),
        repository: widget.repository,
        initial: Map<String, SourceCheckResult>.of(_checks),
        onChanged: (checks) {
          if (mounted) setState(() => _checks.addAll(checks));
        },
      );
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _toggleOrganizing() {
    if (!_canManage || _removing) return;
    setState(() {
      _organizing = !_organizing;
      _selected.clear();
    });
  }

  void _manage() {
    Navigator.pop(context);
    openPage<void>(widget.anchor, (_) => ModulesPage(store: widget.store));
  }

  void _tap(SourceSite source) {
    if (_organizing) {
      setState(() {
        if (!_selected.remove(source.id)) _selected.add(source.id);
      });
      return;
    }
    Navigator.pop(context, source.id);
  }

  Future<void> _uninstallSelected() async {
    if (_selected.isEmpty || _removing) return;
    final ids = [
      for (final source in widget.store.sources)
        if (_selected.contains(source.id)) source.id,
    ];
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('卸载所选的 {0} 个站源？', [ids.length])),
        content: Text(tr('卸载后这些站源不再显示，相关观看记录和已下载视频会保留；正在下载的集会暂停。')),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            key: const ValueKey('all-sources-uninstall-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('卸载')),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    setState(() => _removing = true);
    final removed = <String>[];
    final failures = <String>[];
    for (final id in ids) {
      try {
        if (widget.repository.supportsDownloads &&
            widget.store.sourceEnabled(id) &&
            SourceSite.isAvailable(id)) {
          try {
            await widget.repository.controlDownloads('pauseSource', id: id);
          } catch (_) {}
        }
        await widget.repository.uninstallModule(id);
        removed.add(id);
      } catch (_) {
        failures.add(SourceSite.byId(id).name);
      }
    }
    try {
      await widget.store.reload();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _removing = false;
      _selected.clear();
      for (final id in removed) {
        _checks.remove(id);
      }
      if (failures.isEmpty) _organizing = false;
    });
    final message = failures.isEmpty
        ? tr('已卸载 {0} 个站源', [removed.length])
        : tr('已卸载 {0} 个，失败：{1}', [removed.length, failures.join('、')]);
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }

  Map<String, List<SourceSite>> _groups(List<SourceSite> sources) {
    final groups = <String, List<SourceSite>>{};
    for (final source in sources) {
      final restricted = source.adult;
      final key = restricted ? '__restricted__' : 'group:${source.group}';
      (groups[key] ??= []).add(source);
    }
    return groups;
  }

  String _groupLabel(String key) {
    if (key == '__restricted__') return tr('限制级站源');
    for (final site in widget.store.sources) {
      if (!site.adult && 'group:${site.group}' == key) {
        return site.group.isEmpty ? tr('普通站源') : site.groupName;
      }
    }
    return tr('普通站源');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final sources = widget.store.sources;
    final groups = _groups(sources);
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.82,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 10, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _organizing ? tr('整理站源') : tr('全部站源'),
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          _organizing
                              ? tr('选择要卸载的站源')
                              : tr('{0} 个已启用站源', [sources.length]),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!_organizing)
                    IconButton(
                      key: const ValueKey('all-sources-speed'),
                      tooltip: tr('站源测速'),
                      onPressed: sources.isEmpty || _checking ? null : _test,
                      icon: _checking
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.speed_rounded),
                    ),
                  IconButton(
                    key: const ValueKey('all-sources-close'),
                    tooltip: tr('关闭'),
                    onPressed: _removing ? null : () => Navigator.pop(context),
                    icon: Icon(
                      _organizing ? Icons.check_rounded : Icons.close_rounded,
                    ),
                  ),
                ],
              ),
            ),
            if (_canManage)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Row(
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('all-sources-organize'),
                      onPressed: _removing ? null : _toggleOrganizing,
                      icon: Icon(
                        _organizing
                            ? Icons.check_rounded
                            : Icons.checklist_rounded,
                        size: 18,
                      ),
                      label: Text(_organizing ? tr('完成') : tr('整理')),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      key: const ValueKey('all-sources-manage'),
                      onPressed: _removing ? null : _manage,
                      icon: const Icon(Icons.tune_rounded, size: 18),
                      label: Text(tr('管理站源')),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: sources.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          tr('当前没有已启用站源，可在管理站源中启用。'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 20),
                      children: [
                        for (final group in groups.entries) ...[
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => setState(() {
                              if (!_collapsed.remove(group.key)) {
                                _collapsed.add(group.key);
                              }
                            }),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
                              child: Row(
                                children: [
                                  if (group.key == '__restricted__') ...[
                                    Icon(
                                      Icons.warning_amber_rounded,
                                      size: 19,
                                      color: colors.error,
                                    ),
                                    const SizedBox(width: 5),
                                  ],
                                  Expanded(
                                    child: Text(
                                      '${_groupLabel(group.key)}  ${group.value.length}',
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                            color: group.key == '__restricted__'
                                                ? colors.error
                                                : null,
                                          ),
                                    ),
                                  ),
                                  Icon(
                                    _collapsed.contains(group.key)
                                        ? Icons.expand_more_rounded
                                        : Icons.expand_less_rounded,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (!_collapsed.contains(group.key))
                            LayoutBuilder(
                              builder: (context, box) {
                                const gap = 10.0;
                                final width = ((box.maxWidth - gap * 2) / 3)
                                    .clamp(88.0, 180.0);
                                return Wrap(
                                  spacing: gap,
                                  runSpacing: gap,
                                  children: [
                                    for (final source in group.value)
                                      SizedBox(
                                        width: width,
                                        child: _sourceTile(source),
                                      ),
                                  ],
                                );
                              },
                            ),
                        ],
                      ],
                    ),
            ),
            if (_organizing)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    TextButton(
                      key: const ValueKey('all-sources-clear'),
                      onPressed: _selected.isEmpty || _removing
                          ? null
                          : () => setState(_selected.clear),
                      child: Text(tr('清空')),
                    ),
                    const Spacer(),
                    FilledButton.icon(
                      key: const ValueKey('all-sources-uninstall'),
                      onPressed: _selected.isEmpty || _removing
                          ? null
                          : _uninstallSelected,
                      icon: _removing
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.delete_outline_rounded, size: 18),
                      label: Text(tr('卸载所选 ({0})', [_selected.length])),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _sourceTile(SourceSite source) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final check = _checks[source.id];
    final selected = _organizing
        ? _selected.contains(source.id)
        : widget.store.source == source.id;
    final statusColor = check == null
        ? colors.onSurfaceVariant
        : check.ok
        ? (check.elapsed > 1000 ? Colors.orange : Colors.green)
        : colors.error;
    return FocusRing(
      radius: 16,
      child: Material(
        color: selected
            ? colors.secondaryContainer
            : colors.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
            width: selected ? 1.4 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('all-source-${source.id}'),
          onTap: _removing ? null : () => _tap(source),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 70),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(11, 9, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          source.name,
                          key: ValueKey('all-source-name-${source.id}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: selected
                                ? colors.onSecondaryContainer
                                : colors.onSurface,
                          ),
                        ),
                      ),
                      if (_organizing)
                        Icon(
                          selected
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 18,
                          color: selected
                              ? colors.primary
                              : colors.onSurfaceVariant,
                        )
                      else if (source.adult)
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 15,
                          color: colors.error,
                        )
                      else if (selected)
                        Icon(
                          Icons.check_circle_rounded,
                          size: 16,
                          color: colors.primary,
                        ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      if (check != null) ...[
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: statusColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                      ],
                      Expanded(
                        child: Text(
                          check == null
                              ? tr('未测速')
                              : check.ok
                              ? '${sourceHealthLabel(check)} · ${check.elapsed} ms'
                              : sourceHealthLabel(check),
                          key: ValueKey('all-source-latency-${source.id}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: check == null || check.ok
                                ? colors.onSurfaceVariant
                                : colors.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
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
