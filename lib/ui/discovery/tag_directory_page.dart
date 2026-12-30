import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../shell/app_shell.dart';
import '../widgets/status_view.dart';
import 'discovery_feed_page.dart';
import 'discovery_widgets.dart';

/// 通用「标签」目录页（模块声明 tags 能力时才显示入口）。
/// 2026-12-30 新增：筛选、置顶（长按、本地保存）、全部标签、点进可翻页列表。
class TagDirectoryPage extends StatefulWidget {
  const TagDirectoryPage({
    super.key,
    required this.repository,
    required this.store,
    required this.source,
  });
  final AppRepository repository;
  final LocalStore store;
  final SourceSite source;

  @override
  State<TagDirectoryPage> createState() => _TagDirectoryPageState();
}

class _TagDirectoryPageState extends State<TagDirectoryPage> {
  final _filter = TextEditingController();
  List<CatalogTag>? _tags;
  String _error = '';
  bool _loading = true;
  String _sortId = 'default';

  @override
  void initState() {
    super.initState();
    _filter.addListener(_changed);
    unawaited(_load());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _filter.removeListener(_changed);
    _filter.dispose();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final items = await widget.repository.tags(
        widget.source.id,
        force: force,
      );
      if (!mounted) return;
      setState(() {
        _tags = items;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  void _openTag(CatalogTag tag) {
    unawaited(
      openPage<void>(
        context,
        (_) => DiscoveryFeedPage(
          repository: widget.repository,
          store: widget.store,
          source: widget.source,
          title: tag.name,
          subtitle: tag.count > 0 ? tr('{0} 部作品', [tag.count]) : tr('标签'),
          load: (page, force) => widget.repository.tagVideos(
            widget.source.id,
            tag.id,
            page: page,
            force: force,
          ),
        ),
      ),
    );
  }

  Future<void> _togglePin(CatalogTag tag) async {
    unawaited(HapticFeedback.selectionClick());
    await widget.store.togglePinnedTag(widget.source.id, tag.id);
    if (mounted) setState(() {});
  }

  Future<void> _openSortMenu(BuildContext anchor) async {
    final p = HubPalette.of(anchor);
    const options = [
      ('default', '默认排序'),
      ('most', '作品最多'),
      ('least', '作品最少'),
      ('name', '按名字'),
    ];
    final picked = await showMenu<String>(
      context: anchor,
      color: p.s1,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      position: RelativeRect.fromLTRB(
        MediaQuery.sizeOf(anchor).width - 12,
        96,
        12,
        0,
      ),
      items: [
        PopupMenuItem<String>(
          enabled: false,
          height: 30,
          child: Text(
            tr('排序方式'),
            style: TextStyle(fontSize: 12.5, color: p.mut),
          ),
        ),
        for (final (id, label) in options)
          PopupMenuItem<String>(
            value: id,
            height: 42,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tr(label),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: id == _sortId
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: p.on,
                    ),
                  ),
                ),
                if (id == _sortId)
                  Icon(Icons.check_rounded, size: 18, color: p.accent),
              ],
            ),
          ),
      ],
    );
    if (picked != null && mounted) setState(() => _sortId = picked);
  }

  @override
  Widget build(BuildContext context) {
    final tags = _tags ?? const <CatalogTag>[];
    final query = _filter.text.trim().toLowerCase();
    final visible = query.isEmpty
        ? List<CatalogTag>.of(tags)
        : tags
              .where(
                (tag) =>
                    tag.name.toLowerCase().contains(query) ||
                    tag.id.toLowerCase().contains(query),
              )
              .toList();
    if (_sortId == 'most') {
      visible.sort((a, b) => b.count.compareTo(a.count));
    } else if (_sortId == 'least') {
      visible.sort((a, b) => a.count.compareTo(b.count));
    } else if (_sortId == 'name') {
      visible.sort((a, b) => a.name.compareTo(b.name));
    }
    final pinned = widget.store.pinnedTagIds(widget.source.id);
    final pinnedTags = <CatalogTag>[
      for (final id in pinned) ...tags.where((tag) => tag.id == id).take(1),
    ];
    final byId = {for (final tag in tags) tag.id: tag};
    final p = HubPalette.of(context);

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            HubHeader(
              title: tr('标签'),
              icon: Icons.sell_outlined,
              subtitle: _tags == null ? '' : tr('{0} 个标签', [tags.length]),
              actions: [
                Builder(
                  builder: (anchor) => Material(
                    color: p.s3,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const ValueKey('tag-sort-button'),
                      customBorder: const CircleBorder(),
                      onTap: () => _openSortMenu(anchor),
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: Icon(Icons.sort_rounded, size: 20, color: p.on),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Expanded(child: _body(tags, visible, pinnedTags, byId)),
          ],
        ),
      ),
    );
  }

  Widget _body(
    List<CatalogTag> tags,
    List<CatalogTag> visible,
    List<CatalogTag> pinnedTags,
    Map<String, CatalogTag> byId,
  ) {
    final p = HubPalette.of(context);
    if (_loading && _tags == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error.isNotEmpty && _tags == null) {
      return StatusView(
        title: tr('标签加载失败'),
        message: _error,
        icon: Icons.cloud_off_rounded,
        action: tr('重试'),
        onAction: () => _load(force: true),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _load(force: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          18,
          12,
          18,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          HubFilterField(
            hint: tr('筛选标签…'),
            controller: _filter,
            onChanged: (_) {},
          ),
          const SizedBox(height: 14),
          HubCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HubSectionTitle(
                  title: tr('置顶标签'),
                  icon: Icons.push_pin_outlined,
                  trailing: Text(
                    tr('{0} 个', [pinnedTags.length]),
                    style: TextStyle(fontSize: 12, color: p.dim),
                  ),
                ),
                const SizedBox(height: 10),
                if (pinnedTags.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      tr('长按下方标签可置顶'),
                      style: TextStyle(fontSize: 12, height: 1.5, color: p.mut),
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final tag in pinnedTags)
                        HubPill(
                          label: tag.name,
                          selected: true,
                          icon: Icons.push_pin_rounded,
                          onTap: () => _openTag(tag),
                          onLongPress: () => _togglePin(tag),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          HubCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HubSectionTitle(
                  title: tr('全部标签'),
                  trailing: Text(
                    tr('{0} 个', [visible.length]),
                    style: TextStyle(fontSize: 12, color: p.dim),
                  ),
                ),
                const SizedBox(height: 12),
                if (visible.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      tr('没有找到「{0}」', [_filter.text.trim()]),
                      style: TextStyle(fontSize: 13, color: p.mut),
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final tag in visible)
                        HubPill(
                          label: tag.name,
                          selected:
                              byId[tag.id] != null &&
                              widget.store
                                  .pinnedTagIds(widget.source.id)
                                  .contains(tag.id),
                          onTap: () => _openTag(tag),
                          onLongPress: () => _togglePin(tag),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
