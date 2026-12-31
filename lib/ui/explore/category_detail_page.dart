import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../drama_feed.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../app_scope.dart';
import '../home/home_feed_page.dart';
import '../discovery/discovery_widgets.dart';
import '../widgets/drama_grid.dart';
import '../widgets/follow_button.dart';
import '../widgets/pull_refresh.dart';
import '../widgets/status_view.dart';

/// 带排序的标签二级页：顶部返回 + 标题 + 排序标签，列表按当前排序单独取数。
class CategoryDetailPage extends StatefulWidget {
  const CategoryDetailPage({
    super.key,
    required this.repository,
    required this.store,
    required this.source,
    required this.category,
  });

  final AppRepository repository;
  final LocalStore store;
  final SourceSite source;
  final CatalogCategory category;

  @override
  State<CategoryDetailPage> createState() => _CategoryDetailPageState();
}

class _CategoryDetailPageState extends State<CategoryDetailPage> {
  final _scroll = ScrollController();
  final _refreshKey = GlobalKey<PullRefreshState>();
  final _feeds = <String, DramaFeed>{};
  late String _sortId;
  late DramaFeed _feed;
  String _filterSignature = '';

  @override
  void initState() {
    super.initState();
    _sortId = widget.category.sorts.first.id;
    _filterSignature = widget.store.contentFilterSignature;
    _feed = _createFeed(_sortId);
    unawaited(_feed.reload());
    widget.repository.moduleUpdates.addListener(_moduleUpdated);
    widget.store.addListener(_onStore);
  }

  void _onStore() {
    final signature = widget.store.contentFilterSignature;
    if (signature == _filterSignature || !mounted) return;
    _filterSignature = signature;
    setState(() {});
  }

  DramaFeed _createFeed(String sort) {
    final feed = DramaFeed(
      cached: () => widget.repository.cached(
        widget.source.id,
        category: widget.category.id,
        sort: sort,
      ),
      load: (page, force) => widget.repository.catalog(
        widget.source.id,
        page: page,
        category: widget.category.id,
        sort: sort,
        force: force,
      ),
    );
    _feeds[sort] = feed;
    return feed;
  }

  void _selectSort(String sort) {
    if (sort == _sortId) return;
    final feed = _feeds[sort] ?? _createFeed(sort);
    setState(() {
      _sortId = sort;
      _feed = feed;
    });
    if (feed.items.isEmpty && !feed.loading) unawaited(feed.reload());
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _moduleUpdated() {
    if (widget.repository.moduleUpdates.latestSource != widget.source.id) {
      return;
    }
    for (final feed in _feeds.values) {
      if (!feed.loading) unawaited(feed.reload(force: true));
    }
  }

  @override
  void dispose() {
    widget.repository.moduleUpdates.removeListener(_moduleUpdated);
    widget.store.removeListener(_onStore);
    _scroll.dispose();
    for (final feed in _feeds.values) {
      feed.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final form = AppScope.formFactorOf(context);
    final inset = switch (form) {
      FormFactor.phone => 16.0,
      FormFactor.pad || FormFactor.window => 32.0,
      FormFactor.television => 58.0,
    };
    final p = HubPalette.of(context);
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        top: false,
        bottom: false,
        child: ListenableBuilder(
          listenable: _feed,
          builder: (context, _) => Column(
            children: [
              _header(context),
              Expanded(child: _body(form, inset)),
            ],
          ),
        ),
      ),
    );
  }

  void _openSortMenu(BuildContext anchor) async {
    final sorts = widget.category.sorts;
    if (sorts.isEmpty) return;
    final p = HubPalette.of(anchor);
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
        for (final sort in sorts)
          PopupMenuItem<String>(
            value: sort.id,
            height: 42,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    sort.name,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: sort.id == _sortId
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: p.on,
                    ),
                  ),
                ),
                if (sort.id == _sortId)
                  Icon(Icons.check_rounded, size: 18, color: p.accent),
              ],
            ),
          ),
      ],
    );
    if (picked != null && mounted) _selectSort(picked);
  }

  Widget _header(BuildContext context) {
    final p = HubPalette.of(context);
    final sorts = widget.category.sorts;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 14, 4),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('category-detail-back'),
            tooltip: tr('返回'),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: Icon(Icons.arrow_back_ios_new_rounded, size: 20, color: p.on),
          ),
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: p.pc,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(Icons.video_library_outlined, size: 20, color: p.onPc),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.category.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 21,
                    height: 1.15,
                    fontWeight: FontWeight.w800,
                    color: p.on,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  tr('已加载 {0} 部', [
                    widget.store.visibleDramas(_feed.items).length,
                  ]),
                  key: const ValueKey('category-detail-count'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: p.mut,
                  ),
                ),
              ],
            ),
          ),
          if (sorts.isNotEmpty)
            Builder(
              builder: (anchor) => Material(
                color: p.s3,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('category-detail-sort'),
                  customBorder: const CircleBorder(),
                  onTap: () => _openSortMenu(anchor),
                  child: SizedBox(
                    width: 46,
                    height: 46,
                    child: Icon(Icons.sort_rounded, size: 22, color: p.on),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _body(FormFactor form, double inset) {
    final feed = _feed;
    final visible = widget.store.visibleDramas(feed.items);
    if (visible.isEmpty && feed.loading) {
      return DramaGridSkeleton(
        moduleKey: widget.source.id,
        padding: EdgeInsets.fromLTRB(inset, 12, inset, 0),
      );
    }
    if (visible.isEmpty && feed.error.isNotEmpty) {
      return StatusView(
        title: tr('暂时无法加载'),
        message: feed.error,
        icon: Icons.cloud_off_rounded,
        action: tr('重试'),
        onAction: () => feed.reload(force: true),
      );
    }
    if (visible.isEmpty && !feed.loading) {
      return StatusView(
        title: tr('这里还没有剧'),
        message: tr('换一个分类看看'),
        icon: Icons.inbox_outlined,
        action: tr('刷新'),
        onAction: () => feed.reload(force: true),
      );
    }
    final list = CustomScrollView(
      controller: _scroll,
      dragStartBehavior: AppScope.dragStartOf(context),
      physics: const AlwaysScrollableScrollPhysics(),
      scrollCacheExtent: const ScrollCacheExtent.pixels(700),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 12, inset, 0),
          sliver: DramaSliverGrid(
            moduleKey: widget.source.id,
            // 图四：分类二级页是 2 列横版大卡（跟首页 3 列海报区分开）。
            columnsOverride: 2,
            landscapeOverride: true,
            items: visible,
            watchedOf: (drama) => widget.store.watched(drama.id) != null,
            showScore: true,
            exploreBlur: true,
            onOpen: (drama) => openFeedPlayer(
              context,
              widget.store,
              visible,
              visible.indexOf(drama),
            ),
            onMore: (tile, drama) => quickFollow(tile, widget.store, drama),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            inset,
            8,
            inset,
            form == FormFactor.television
                ? 27
                : 16 + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverToBoxAdapter(child: FeedFooter(feed: feed)),
        ),
      ],
    );
    return Stack(
      children: [
        AutoLoadMore(
          feed: feed,
          child: form == FormFactor.television
              ? list
              : PullRefresh(
                  key: _refreshKey,
                  onRefresh: () => feed.reload(force: true),
                  child: list,
                ),
        ),
        if (feed.loading && feed.items.isNotEmpty)
          const Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: LinearProgressIndicator(minHeight: 2),
          ),
      ],
    );
  }
}
