import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../drama_feed.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../app_scope.dart';
import '../home/home_feed_page.dart';
import '../widgets/drama_grid.dart';
import '../widgets/follow_button.dart';
import '../widgets/pull_refresh.dart';
import '../widgets/status_view.dart';
import 'discovery_widgets.dart';

/// 通用的主题列表页：标签视频（tags 能力）或分类频道作品列表共用。
/// 2026-12-30 新增，外观按 HGhubX 圆角卡片 + 胶囊风格。
class DiscoveryFeedPage extends StatefulWidget {
  const DiscoveryFeedPage({
    super.key,
    required this.repository,
    required this.store,
    required this.source,
    required this.title,
    required this.load,
    this.subtitle = '',
  });
  final AppRepository repository;
  final LocalStore store;
  final SourceSite source;
  final String title;
  final String subtitle;
  final Future<CatalogPage> Function(int page, bool force) load;

  @override
  State<DiscoveryFeedPage> createState() => _DiscoveryFeedPageState();
}

class _DiscoveryFeedPageState extends State<DiscoveryFeedPage> {
  final _scroll = ScrollController();
  final _refreshKey = GlobalKey<PullRefreshState>();
  late final DramaFeed _feed;
  String _sortId = 'default';
  String _filterSignature = '';

  @override
  void initState() {
    super.initState();
    _filterSignature = widget.store.contentFilterSignature;
    _feed = DramaFeed(load: widget.load)..addListener(_changed);
    unawaited(_feed.reload());
    widget.store.addListener(_onStore);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _onStore() {
    final signature = widget.store.contentFilterSignature;
    if (signature == _filterSignature || !mounted) return;
    _filterSignature = signature;
    setState(() {});
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    _feed.removeListener(_changed);
    _feed.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final form = AppScope.formFactorOf(context);
    final palette = HubPalette.of(context);
    final inset = switch (form) {
      FormFactor.phone => 18.0,
      FormFactor.pad || FormFactor.window => 32.0,
      FormFactor.television => 58.0,
    };
    return Scaffold(
      backgroundColor: palette.bg,
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: _feed,
          builder: (context, _) => Column(
            children: [
              _header(context, palette),
              Expanded(child: _body(form, inset)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, HubPalette p) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 14, 4),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('discovery-feed-back'),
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
            child: Icon(Icons.sell_outlined, size: 20, color: p.onPc),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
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
                  key: const ValueKey('discovery-feed-count'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: p.mut,
                  ),
                ),
              ],
            ),
          ),
          Builder(
            builder: (anchor) => Material(
              color: p.s3,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const ValueKey('discovery-feed-sort-button'),
                customBorder: const CircleBorder(),
                onTap: () => _openSortMenu(anchor),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Icon(Icons.sort_rounded, size: 21, color: p.on),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static double _number(String raw) {
    final text = raw.replaceAll(',', '').trim();
    final match = RegExp(
      r'([0-9]+(?:\.[0-9]+)?)\s*([万亿wWkK]?)',
    ).firstMatch(text);
    if (match == null) return 0;
    final value = double.tryParse(match.group(1)!) ?? 0;
    return switch (match.group(2)) {
      '万' || 'w' || 'W' => value * 10000,
      '亿' => value * 100000000,
      'k' || 'K' => value * 1000,
      _ => value,
    };
  }

  List<Drama> _sortedItems(List<Drama> items) {
    if (_sortId == 'default') return items;
    final next = List<Drama>.of(items);
    int by(num Function(Drama) value) {
      next.sort((a, b) => value(b).compareTo(value(a)));
      return 0;
    }

    switch (_sortId) {
      case 'views':
        by((d) => _number(d.views));
      case 'heat':
        by((d) => _number(d.heat));
      case 'score':
        by((d) => _number(d.score));
      case 'latest':
        by((d) => _number(d.onlineDate));
    }
    return next;
  }

  Future<void> _openSortMenu(BuildContext anchor) async {
    final p = HubPalette.of(anchor);
    const options = [
      ('default', '默认排序'),
      ('views', '播放数'),
      ('heat', '热度'),
      ('score', '评分'),
      ('latest', '最新'),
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

  Widget _body(FormFactor form, double inset) {
    final feed = _feed;
    final visible = _sortedItems(widget.store.visibleDramas(feed.items));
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
        title: tr('这里还没有内容'),
        message: tr('换一个标签看看'),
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
