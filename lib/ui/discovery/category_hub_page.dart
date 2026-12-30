import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../detail/detail_page.dart';
import '../explore/category_detail_page.dart';
import '../explore/source_actions.dart';
import '../shell/app_shell.dart';
import '../widgets/cover_image.dart';
import '../widgets/drama_tile.dart';
import '../widgets/status_view.dart';
import 'author_directory_page.dart';
import 'discovery_feed_page.dart';
import 'discovery_widgets.dart';
import 'tag_directory_page.dart';

/// 2026-12-31：分类页按 HGhubX「奶白圆润」风格重做：
/// 顶部标题 + 频道/分类数 + 奶白来源胶囊（无白色横条背景）；
/// 轮播大图、标签/作者小胶囊；全部分类可收起/展开；往下滑是各频道 2 列预览，
/// 最后一行「已展示全部频道」。频道点「全部」进作品列表。
class CategoryHubPage extends StatefulWidget {
  const CategoryHubPage({
    super.key,
    required this.repository,
    required this.store,
    required this.source,
    this.embedded = false,
  });
  final AppRepository repository;
  final LocalStore store;
  final SourceSite source;
  final bool embedded;

  @override
  State<CategoryHubPage> createState() => _CategoryHubPageState();
}

class _CategoryHubPageState extends State<CategoryHubPage> {
  late SourceSite _source = widget.source;
  List<CatalogCategory>? _categories;
  Set<String> _tagIds = const {};
  Set<String> _tagNames = const {};
  final Map<String, List<Drama>> _previews = {};
  String _error = '';
  bool _loading = true;
  bool _allExpanded = true;

  final _heroController = PageController(viewportFraction: 0.84);
  List<Drama> _hero = const [];
  int _heroIndex = 0;

  @override
  void initState() {
    super.initState();
    _source = _resolveSource(widget.source.id) ?? widget.source;
    unawaited(_load());
  }

  @override
  void dispose() {
    _heroController.dispose();
    super.dispose();
  }

  SourceSite? _resolveSource(String id) {
    for (final item in widget.store.sources) {
      if (item.id == id) return item;
    }
    return null;
  }

  Future<void> _load({bool force = false}) async {
    final sourceId = _source.id;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final items = await widget.repository.categories(sourceId, force: force);
      var tagIds = <String>{};
      var tagNames = <String>{};
      if (_source.tags) {
        try {
          final tags = await widget.repository.tags(sourceId, force: force);
          tagIds = {for (final tag in tags) tag.id};
          tagNames = {for (final tag in tags) tag.name.trim().toLowerCase()};
        } catch (_) {
          // 标签接口拿不到就退回按 id 前缀识别（tag: / tag-）。
        }
      }
      if (!mounted || _source.id != sourceId) return;
      setState(() {
        _categories = items;
        _tagIds = tagIds;
        _tagNames = tagNames;
        _loading = false;
        _previews.clear();
        _hero = const [];
        _heroIndex = 0;
      });
      final channels = items.where(_isChannel).toList();
      unawaited(_primePreviews(channels));
    } catch (error) {
      if (!mounted || _source.id != sourceId) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  /// 像 X 的 buildCrossChannelHero：轮播取自分区预览，而不是发现页第一页。
  /// 先预热前几个频道的第一页，凑够 3 张才显示轮播（X 的 MIN_HERO_SLIDES = 3）。
  Future<void> _primePreviews(List<CatalogCategory> channels) async {
    final sourceId = _source.id;
    for (final channel in channels.take(3)) {
      if (_previews.containsKey(channel.id)) continue;
      try {
        final page = await widget.repository.catalog(
          sourceId,
          page: 1,
          category: channel.id,
        );
        if (!mounted || _source.id != sourceId) return;
        if (page.items.isEmpty) continue;
        _previews[channel.id] = List.of(page.items);
        _rebuildHero();
      } catch (_) {
        // 某个频道预览失败不挡轮播，其它频道照样用。
      }
    }
  }

  void _recordPreview(String channelId, List<Drama> items) {
    if (!mounted) return;
    _previews[channelId] = List.of(items);
    _rebuildHero();
  }

  void _rebuildHero() {
    final channels = (_categories ?? const <CatalogCategory>[])
        .where(_isChannel)
        .toList();
    final picked = <Drama>[];
    final seen = <String>{};
    var round = 0;
    var progressed = true;
    while (picked.length < 7 && progressed) {
      progressed = false;
      for (final channel in channels) {
        final list = _previews[channel.id];
        if (list == null || round >= list.length) continue;
        final item = list[round];
        if (!seen.add(item.id)) continue;
        picked.add(item);
        progressed = true;
        if (picked.length >= 7) break;
      }
      round++;
    }
    final next = picked.length >= 3 ? picked : const <Drama>[];
    if (!mounted) return;
    final same =
        next.length == _hero.length &&
        next.every((d) => _hero.any((e) => e.id == d.id));
    if (same) return;
    setState(() {
      _hero = next;
      if (_heroIndex >= next.length) _heroIndex = 0;
    });
  }

  Future<void> _switchSource() async {
    await pickSource(context, widget.store);
    if (!mounted) return;
    final next = _resolveSource(widget.store.source);
    if (next == null || next.id == _source.id) return;
    setState(() {
      _source = next;
      _categories = null;
      _hero = const [];
      _heroIndex = 0;
      _previews.clear();
      _tagIds = const {};
      _tagNames = const {};
    });
    await _load();
  }

  void _openCategory(CatalogCategory category) {
    if (category.sorts.isNotEmpty) {
      unawaited(
        openPage<void>(
          context,
          (_) => CategoryDetailPage(
            repository: widget.repository,
            store: widget.store,
            source: _source,
            category: category,
          ),
        ),
      );
      return;
    }
    final source = _source;
    unawaited(
      openPage<void>(
        context,
        (_) => DiscoveryFeedPage(
          repository: widget.repository,
          store: widget.store,
          source: source,
          title: category.name,
          subtitle: tr('分类'),
          load: (page, force) => widget.repository.catalog(
            source.id,
            page: page,
            category: category.id,
            force: force,
          ),
        ),
      ),
    );
  }

  void _openTags() {
    unawaited(
      openPage<void>(
        context,
        (_) => TagDirectoryPage(
          repository: widget.repository,
          store: widget.store,
          source: _source,
        ),
      ),
    );
  }

  void _openAuthors() {
    unawaited(
      openPage<void>(
        context,
        (_) => AuthorDirectoryPage(
          repository: widget.repository,
          store: widget.store,
          source: _source,
        ),
      ),
    );
  }

  bool _isChannel(CatalogCategory category) {
    final id = category.id;
    if (id.isEmpty || id == 'all') return false;
    if (id.startsWith('tag:') || id.startsWith('tag-')) return false;
    if (id.startsWith('local:')) return false;
    if (_tagIds.contains(id)) return false;
    if (_tagNames.contains(category.name.trim().toLowerCase())) return false;
    return true;
  }

  String get _subtitle {
    final items = _categories;
    if (items == null) return '';
    final channels = items.where(_isChannel).length;
    if (channels > 0) {
      return tr('{0} 个频道 · {1} 个分类', [channels, items.length]);
    }
    return tr('{0} 个分类', [items.length]);
  }

  @override
  Widget build(BuildContext context) {
    final p = HubPalette.of(context);
    // 2026-12-31：用户确认分类页底色是白色，不是奶黄。
    final bg = p.dark ? p.bg : Colors.white;
    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _topBar(context),
            Expanded(child: _body(context)),
          ],
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context) {
    final p = HubPalette.of(context);
    final label = widget.store.sourceLabel(_source.id);
    return Padding(
      padding: EdgeInsets.fromLTRB(widget.embedded ? 18 : 4, 10, 14, 4),
      child: Row(
        children: [
          if (!widget.embedded)
            IconButton(
              key: const ValueKey('category-hub-back'),
              tooltip: tr('返回'),
              onPressed: () => Navigator.of(context).maybePop(),
              icon: Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 20,
                color: p.on,
              ),
            ),
          Text(
            tr('分类'),
            style: TextStyle(
              fontSize: 24,
              height: 1.1,
              fontWeight: FontWeight.w800,
              color: p.on,
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _subtitle,
              key: const ValueKey('category-hub-counts'),
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: p.mut,
              ),
            ),
          ),
          const Spacer(),
          Material(
            color: p.s1,
            shape: StadiumBorder(side: BorderSide(color: p.edge)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('category-hub-source'),
              onTap: _switchSource,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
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
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: p.on,
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(Icons.expand_more_rounded, size: 18, color: p.on),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context) {
    final p = HubPalette.of(context);
    if (_loading && _categories == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error.isNotEmpty && _categories == null) {
      return StatusView(
        title: tr('分类加载失败'),
        message: _error,
        icon: Icons.cloud_off_rounded,
        action: tr('重试'),
        onAction: () => _load(force: true),
      );
    }
    final items = _categories ?? const <CatalogCategory>[];
    final channels = items.where(_isChannel).toList();
    final pad = 90 + MediaQuery.paddingOf(context).bottom;
    return RefreshIndicator(
      onRefresh: () async {
        await _load(force: true);
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 6, 16, pad),
        children: [
          if (_hero.isNotEmpty) ...[
            _heroCarousel(context),
            const SizedBox(height: 16),
          ],
          if (_source.tags || _source.authors) ...[
            Row(
              children: [
                if (_source.tags)
                  Expanded(
                    child: _HubEntryButton(
                      label: tr('标签'),
                      icon: Icons.sell_outlined,
                      onTap: _openTags,
                    ),
                  ),
                if (_source.tags && _source.authors) const SizedBox(width: 8),
                if (_source.authors)
                  Expanded(
                    child: _HubEntryButton(
                      label: tr('作者'),
                      icon: Icons.person_outline_rounded,
                      onTap: _openAuthors,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          _allCategoriesHeader(context, items.length),
          const SizedBox(height: 8),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Text(
                tr('这个站源还没有分类'),
                style: TextStyle(fontSize: 13, color: p.mut),
              ),
            )
          else if (_allExpanded)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final category in items)
                  HubPill(
                    label: category.name,
                    onTap: () => _openCategory(category),
                  ),
              ],
            ),
          if (channels.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final channel in channels)
              _CategoryChannelSection(
                key: ValueKey('category-channel-${channel.id}'),
                repository: widget.repository,
                store: widget.store,
                source: _source,
                category: channel,
                initialItems: _previews[channel.id],
                onLoaded: (items) => _recordPreview(channel.id, items),
                onOpenAll: () => _openCategory(channel),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Center(
                child: Text(
                  tr('— 已展示全部频道 —'),
                  style: TextStyle(fontSize: 12.5, color: p.mut),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _heroCarousel(BuildContext context) {
    final p = HubPalette.of(context);
    final current = _hero[_heroIndex.clamp(0, _hero.length - 1)];
    final meta = <String>[
      if (current.category.trim().isNotEmpty) current.category.trim(),
      if (current.episodes > 0) tr('全 {0} 集', [current.episodes]),
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 168,
          child: PageView.builder(
            key: const ValueKey('category-hub-hero'),
            controller: _heroController,
            itemCount: _hero.length,
            onPageChanged: (index) => setState(() => _heroIndex = index),
            itemBuilder: (context, index) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: DramaCover(
                  drama: _hero[index],
                  radius: 22,
                  details: false,
                  decodeWidth: 640,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          current.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w800,
            color: p.on,
          ),
        ),
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(meta, style: TextStyle(fontSize: 12.5, color: p.mut)),
        ],
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < _hero.length; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == _heroIndex ? 16 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: i == _heroIndex ? p.accent : p.s4,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _allCategoriesHeader(BuildContext context, int count) {
    final p = HubPalette.of(context);
    return InkWell(
      key: const ValueKey('category-all-toggle'),
      borderRadius: BorderRadius.circular(999),
      onTap: () => setState(() => _allExpanded = !_allExpanded),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Icon(
              _allExpanded
                  ? Icons.arrow_drop_down_rounded
                  : Icons.arrow_right_rounded,
              size: 26,
              color: p.mut,
            ),
            Text(
              tr('全部分类'),
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: p.on,
              ),
            ),
            const Spacer(),
            Text(
              tr('{0} 项', [count]),
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: p.mut,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HubEntryButton extends StatelessWidget {
  const _HubEntryButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = HubPalette.of(context);
    return Material(
      color: p.s1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: p.edge),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: p.pc,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 15, color: p.onPc),
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: p.on,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 分类页往下滑时出现的频道预览：2 列卡片，最多先显示 4 个，右上「全部 ›」。
class _CategoryChannelSection extends StatefulWidget {
  const _CategoryChannelSection({
    super.key,
    required this.repository,
    required this.store,
    required this.source,
    required this.category,
    required this.onOpenAll,
    this.initialItems,
    this.onLoaded,
  });
  final AppRepository repository;
  final LocalStore store;
  final SourceSite source;
  final CatalogCategory category;
  final VoidCallback onOpenAll;
  final List<Drama>? initialItems;
  final ValueChanged<List<Drama>>? onLoaded;

  @override
  State<_CategoryChannelSection> createState() =>
      _CategoryChannelSectionState();
}

class _CategoryChannelSectionState extends State<_CategoryChannelSection> {
  List<Drama>? _items;
  String _error = '';

  @override
  void initState() {
    super.initState();
    final initial = widget.initialItems;
    if (initial != null) {
      _items = initial.take(2).toList();
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final page = await widget.repository.catalog(
        widget.source.id,
        page: 1,
        category: widget.category.id,
      );
      if (!mounted) return;
      setState(() {
        _items = page.items.take(2).toList();
        _error = '';
      });
      widget.onLoaded?.call(page.items);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = HubPalette.of(context);
    final items = _items;
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.category.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: p.on,
                  ),
                ),
              ),
              InkWell(
                key: ValueKey('category-channel-all-${widget.category.id}'),
                borderRadius: BorderRadius.circular(999),
                onTap: widget.onOpenAll,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tr('全部'),
                        style: TextStyle(fontSize: 13, color: p.mut),
                      ),
                      Icon(Icons.chevron_right_rounded, size: 18, color: p.mut),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (items == null && _error.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (_error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                tr('这一组暂时没加载出来，点右上「全部」重试'),
                style: TextStyle(fontSize: 12.5, color: p.mut),
              ),
            )
          else if (items == null || items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                tr('这里还没有内容'),
                style: TextStyle(fontSize: 12.5, color: p.mut),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                const gap = 12.0;
                final width = (constraints.maxWidth - gap) / 2;
                return Wrap(
                  spacing: gap,
                  runSpacing: 18,
                  children: [
                    for (final drama in items)
                      SizedBox(
                        width: width,
                        child: DramaTile(
                          drama: drama,
                          landscape: true,
                          watched: widget.store.watched(drama.id) != null,
                          onTap: () =>
                              openDramaDetail(context, widget.store, drama),
                        ),
                      ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}
