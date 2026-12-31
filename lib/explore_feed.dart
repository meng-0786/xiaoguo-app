import 'dart:async';

import 'package:flutter/foundation.dart';

import 'core_bridge.dart';
import 'drama_feed.dart';
import 'local_store.dart';
import 'models.dart';
import 'ranking_models.dart';
import 'restricted_mode.dart';
import 'source_catalog.dart';

const recommendTab = CatalogCategory('app:recommend', '推荐');

CatalogCategory rankingTab(RankingBoard board) =>
    CatalogCategory('app:rank:${board.id}', board.name);

class _ExploreSignal extends ChangeNotifier {
  void emit() => notifyListeners();
}

class ExploreFeed extends ChangeNotifier {
  // 启动动画期间提前创建并加载主页数据，淡入主页时列表与
  // 封面已就绪，不出现骨架。同一 store 复用同一实例。
  static ExploreFeed? _shared;
  static ExploreFeed shared(AppRepository repository, LocalStore store) {
    final existing = _shared;
    if (existing != null && identical(existing.store, store)) {
      return existing;
    }
    return _shared = ExploreFeed(repository, store);
  }

  ExploreFeed(this.repository, this.store) {
    restrictedEnabled.addListener(_storeChanged);
    store.addListener(_storeChanged);
    repository.catalogUpdates.addListener(_metadataChanged);
    repository.moduleUpdates.addListener(_moduleUpdated);
    _open();
    _storeSignature = _captureStoreSignature();
  }
  final AppRepository repository;
  final LocalStore store;
  final _structure = _ExploreSignal();
  SourceCatalog? _catalog;
  CatalogCategory _tab = CatalogCategory.all;
  DramaFeed? _feed;
  final _feeds = <String, DramaFeed>{};
  final _staleSources = <String>{};
  final _rankings = <String, Map<String, int>>{};
  Object? _storeSignature;
  List<CatalogCategory>? _tabsCache;
  int _tabsRevision = -1;
  String? _resumeSource;
  String? _resumeTab;
  int _resumeRevision = -1;
  String _resumeFilter = '';
  WatchEntry? _resumeEntry;
  bool _disposed = false;

  Listenable get structure => _structure;
  SourceSite? get source => _catalog?.source;
  DramaFeed? get feed => _feed;
  CatalogCategory get tab => _tab;
  bool get recommending => _tab.id == recommendTab.id;

  Object _captureStoreSignature() {
    final currentSource = store.source;
    final banner = store.exploreBanner;
    WatchEntry? resume;
    if (banner && currentSource.isNotEmpty) {
      for (final entry in store.history) {
        if (entry.drama.source == currentSource) {
          resume = entry;
          break;
        }
      }
    }
    return (
      currentSource,
      banner,
      store.libraryRevision,
      resume?.drama.id,
      resume?.episode,
      resume?.finished,
      resume?.drama.episodes,
      resume?.drama.title,
      resume?.drama.cover,
      store.contentFilterSignature,
      SourceSite.values,
    );
  }

  List<CatalogCategory> get tabs {
    final catalog = _catalog;
    if (catalog == null) return const [];
    final cached = _tabsCache;
    if (cached != null && _tabsRevision == catalog.revision) return cached;
    final [all, ...genres] = catalog.categories;
    _tabsRevision = catalog.revision;
    return _tabsCache = [
      if (catalog.recommends) recommendTab,
      all,
      for (final board in catalog.boards) rankingTab(board),
      ...genres,
    ];
  }

  int? rankOf(Drama drama) => rankIn(_tab, drama);
  WatchEntry? get resume => resumeIn(_tab);
  Drama? get featured => featuredIn(_tab);
  List<Drama> get items => itemsIn(_tab);

  DramaFeed feedOf(CatalogCategory tab) => _feeds[tab.id] ?? _create(tab);

  int? rankIn(CatalogCategory tab, Drama drama) => _rankings[tab.id]?[drama.id];

  WatchEntry? resumeIn(CatalogCategory tab) {
    if (!store.exploreBanner) return null;
    final source = this.source;
    if (source == null || tab.id != tabs.first.id) return null;
    final revision = store.libraryRevision;
    final filter = store.contentFilterSignature;
    if (_resumeSource == source.id &&
        _resumeTab == tab.id &&
        _resumeRevision == revision &&
        _resumeFilter == filter) {
      return _resumeEntry;
    }
    _resumeSource = source.id;
    _resumeTab = tab.id;
    _resumeRevision = revision;
    _resumeFilter = filter;
    for (final entry in store.history) {
      if (entry.drama.source != source.id) continue;
      if (store.isDramaBlockedByTags(entry.drama)) continue;
      return _resumeEntry = entry;
    }
    return _resumeEntry = null;
  }

  Drama? featuredIn(CatalogCategory tab) {
    if (!store.exploreBanner ||
        tab.id != recommendTab.id ||
        resumeIn(tab) != null) {
      return null;
    }
    for (final drama in _feeds[tab.id]?.items ?? const <Drama>[]) {
      if (!store.isDramaBlockedByTags(drama)) return drama;
    }
    return null;
  }

  List<Drama> itemsIn(CatalogCategory tab) {
    final items = _feeds[tab.id]?.items ?? const <Drama>[];
    final visible = store.visibleDramas(items);
    final featured = featuredIn(tab);
    if (featured == null) return visible;
    final at = visible.indexWhere(
      (drama) => drama.id == featured.id && drama.source == featured.source,
    );
    if (at < 0) return visible;
    return [...visible.sublist(0, at), ...visible.sublist(at + 1)];
  }

  void select(String id) {
    if (id == _tab.id) return;
    final tab = tabs.where((tab) => tab.id == id).firstOrNull;
    if (tab != null) _select(tab);
  }

  Future<void> refresh() async {
    final catalog = _catalog;
    if (catalog == null) return;
    if (catalog.categories.length == 1) {
      unawaited(_loadCategories(catalog, force: true));
    }
    await _feed?.reload(force: true);
  }

  void _open({bool force = false}) {
    // 限制级没开：首页只有红果。
    final id = restrictedEnabled.value ? store.source : hongguoSourceId;
    if (id == _catalog?.source.id && !force) return;
    final stale = _staleSources.remove(id);
    final refresh = force || stale;
    unawaited(repository.cancelCatalog());
    unawaited(repository.cancelRecommendations());
    _dropFeeds();
    _tabsCache = null;
    _tabsRevision = -1;
    _resumeSource = null;
    _resumeTab = null;
    _resumeRevision = -1;
    _resumeEntry = null;
    if (id.isEmpty) {
      _catalog = null;
      return;
    }
    final catalog = _catalog = SourceCatalog(repository, SourceSite.byId(id));
    _select(
      catalog.recommends ? recommendTab : CatalogCategory.all,
      force: refresh,
    );
    unawaited(_loadCategories(catalog, force: refresh));
  }

  Future<void> _loadCategories(
    SourceCatalog catalog, {
    bool force = false,
  }) async {
    try {
      await catalog.loadCategories(force: force);
    } catch (_) {}
    if (_disposed || catalog != _catalog) return;
    _tabsCache = null;
    _prefetch();
    _notify(structural: true);
  }

  void _select(CatalogCategory tab, {bool force = false}) {
    if (recommending) unawaited(repository.cancelRecommendations());
    _tab = tab;
    final kept = _feeds[tab.id];
    final feed = _feed = kept ?? _create(tab, force: force);
    if (feed.items.isEmpty && !feed.loading) unawaited(feed.reload());
    _prefetch();
    _notify(structural: true);
  }

  DramaFeed _create(CatalogCategory tab, {bool force = false}) {
    final catalog = _catalog!;
    final board = catalog.boards
        .where((board) => rankingTab(board).id == tab.id)
        .firstOrNull;
    final ranks = _rankings[tab.id] = <String, int>{};
    final feed = _feeds[tab.id] = tab.id == recommendTab.id
        ? DramaFeed(
            cumulative: true,
            load: (page, force) =>
                _saved(catalog.recommendations(more: page > 1, force: force)),
          )
        : board != null
        ? DramaFeed(
            load: (page, force) =>
                _saved(_ranking(catalog, board, ranks, page, force)),
          )
        : DramaFeed(
            cached: () => catalog.cached(tab),
            load: (page, force) => _saved(
              catalog.fetch(tab, page: page, lane: _lane(tab), force: force),
            ),
          );
    unawaited(feed.reload(force: force));
    feed.addListener(() => _feedChanged(feed));
    return feed;
  }

  String _lane(CatalogCategory tab) {
    if (tab.id == _tab.id) return '';
    final tabs = this.tabs;
    final index = tabs.indexWhere((item) => item.id == tab.id);
    final current = tabs.indexWhere((item) => item.id == _tab.id);
    return index < current ? 'behind' : 'ahead';
  }

  void _feedChanged(DramaFeed changed) {
    if (identical(changed, _feed)) _prefetch();
    _notify();
  }

  void _prefetch() {
    final feed = _feed;
    if (feed == null ||
        feed.loading ||
        feed.loadingMore ||
        feed.items.isEmpty ||
        feed.error.isNotEmpty) {
      return;
    }
    final tabs = this.tabs;
    final index = tabs.indexWhere((tab) => tab.id == _tab.id);
    if (index < 0) return;
    // 首页预加载：少分类的源仍左右各两个；分类很多的源（JAVHD 78 个）
    // 不再一边滑一边并发四路预取——模块脚本单线程排队，会把用户刚点的
    // 分类卡在预取后面，看起来一直骨架。大分类源只预取紧邻的后一项。
    final neighbors = tabs.length > 16
        ? [index + 1]
        : [index - 2, index - 1, index + 1, index + 2];
    for (final neighbor in neighbors) {
      if (neighbor < 0 || neighbor >= tabs.length) continue;
      final tab = tabs[neighbor];
      // 带排序的标签由二级筛选页按所选排序单独取数，不在首页偷偷预取。
      if (tab.sorts.isNotEmpty) continue;
      if (_feeds.containsKey(tab.id)) continue;
      _create(tab);
    }
  }

  Future<CatalogPage> _ranking(
    SourceCatalog catalog,
    RankingBoard board,
    Map<String, int> ranks,
    int page,
    bool force,
  ) async {
    final result = await catalog.ranking(board, page: page, force: force);
    for (final item in result.items) {
      ranks[item.drama.id] = item.rank;
    }
    return CatalogPage(
      [for (final item in result.items) item.drama],
      hasMore: result.hasMore,
      warning: result.warning,
      page: result.page,
    );
  }

  Future<CatalogPage> _saved(Future<CatalogPage> request) async {
    final page = await request;
    unawaited(store.refreshDramas(page.items).catchError((Object _) {}));
    return page;
  }

  void _storeChanged() {
    final beforeSource = _catalog?.source.id;
    _open();
    final nextSignature = _captureStoreSignature();
    if (_catalog?.source.id != beforeSource ||
        nextSignature != _storeSignature) {
      _storeSignature = nextSignature;
      _notify(structural: true);
    }
  }

  void _metadataChanged() {
    final drama = repository.catalogUpdates.latest;
    if (drama == null || drama.source != source?.id) return;
    _catalog?.remember([drama]);
    for (final feed in _feeds.values) {
      feed.update(drama);
    }
    unawaited(store.refreshDrama(drama).catchError((Object _) {}));
  }

  void _moduleUpdated() {
    final updated = repository.moduleUpdates.latestSource;
    if (updated == null || updated.isEmpty) return;
    _staleSources.add(updated);
    if (_catalog?.source.id != updated) return;
    _open(force: true);
  }

  void _dropFeeds() {
    for (final feed in _feeds.values) {
      feed.dispose();
    }
    _feeds.clear();
    _rankings.clear();
    _feed = null;
  }

  void _notify({bool structural = false}) {
    if (_disposed) return;
    notifyListeners();
    if (structural) _structure.emit();
  }

  @override
  void dispose() {
    _disposed = true;
    store.removeListener(_storeChanged);
    repository.catalogUpdates.removeListener(_metadataChanged);
    repository.moduleUpdates.removeListener(_moduleUpdated);
    _dropFeeds();
    _structure.dispose();
    unawaited(repository.cancelCatalog());
    unawaited(repository.cancelRecommendations());
    super.dispose();
  }
}
