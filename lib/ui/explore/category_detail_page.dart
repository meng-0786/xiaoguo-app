import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../drama_feed.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../app_scope.dart';
import '../detail/detail_page.dart';
import '../widgets/category_tabs.dart';
import '../widgets/choice_panel.dart';
import '../widgets/drama_grid.dart';
import '../widgets/follow_button.dart';
import '../widgets/page_header.dart';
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

  @override
  void initState() {
    super.initState();
    _sortId = widget.category.sorts.first.id;
    _feed = _createFeed(_sortId);
    unawaited(_feed.reload());
    widget.repository.moduleUpdates.addListener(_moduleUpdated);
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
    return Scaffold(
      appBar: GlassAppBar(
        title: Align(alignment: Alignment.centerLeft, child: Text(widget.category.name)),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            CategoryTabs<String>(
              startInset: inset,
              options: [
                for (final sort in widget.category.sorts)
                  ChoiceOption(sort.id, sort.name),
              ],
              selected: _sortId,
              onSelected: _selectSort,
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: _feed,
                builder: (context, _) => _body(form, inset),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(FormFactor form, double inset) {
    final feed = _feed;
    if (feed.items.isEmpty && feed.loading) {
      return DramaGridSkeleton(
        moduleKey: widget.source.id,
        padding: EdgeInsets.fromLTRB(inset, 12, inset, 0),
      );
    }
    if (feed.items.isEmpty && feed.error.isNotEmpty) {
      return StatusView(
        title: tr('暂时无法加载'),
        message: feed.error,
        icon: Icons.cloud_off_rounded,
        action: tr('重试'),
        onAction: () => feed.reload(force: true),
      );
    }
    if (feed.items.isEmpty && !feed.loading) {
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
            items: feed.items,
            watchedOf: (drama) => widget.store.watched(drama.id) != null,
            showScore: true,
            exploreBlur: true,
            onOpen: (drama) =>
                openDramaDetail(context, widget.store, drama),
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
