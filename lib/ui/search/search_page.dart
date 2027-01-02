import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';
import '../../catalog_sort.dart';
import '../../content_translation.dart';
import '../../core_bridge.dart';
import '../../drama_feed.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../../search_groups.dart';
import '../../source_catalog.dart';
import '../app_scope.dart';
import '../home/home_feed_page.dart';
import '../detail/detail_page.dart';
import '../discovery/discovery_widgets.dart';
import '../discovery/tag_directory_page.dart';
import '../shell/app_shell.dart';
import '../theme/motion.dart';
import '../widgets/category_tabs.dart';
import '../widgets/choice_panel.dart';
import '../widgets/drama_grid.dart';
import '../widgets/follow_button.dart';
import '../widgets/focus_ring.dart';
import '../widgets/motion/motion_widgets.dart';
import '../widgets/search_field.dart';
import '../widgets/soft_tag.dart';
import '../widgets/status_view.dart';
import '../widgets/page_header.dart';
import 'global_search.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.store,
    required this.source,
    this.query = '',
    this.currentSourceOnly = false,
  });
  final LocalStore store;
  final SourceSite source;
  final String query;
  // 从视频详情标签点进来时只搜该视频所在站源，不默认跳到综合搜索。
  final bool currentSourceOnly;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late final _controller = TextEditingController(text: widget.query);
  final _focus = FocusNode();
  late final _translationListenable = Listenable.merge([
    contentTranslation.active,
    contentTranslation.revision,
  ]);
  late AppRepository _repository;
  late SourceSite _source;
  late SourceCatalog _catalog;
  List<CatalogCategory> get _categories => _source.searchCategories.isEmpty
      ? const []
      : [CatalogCategory.all, ..._source.searchCategories];
  DramaFeed? _results;
  // 搜索结果缓存：同词/同分类再搜直接显示，不重新等加载。
  final _resultCache = <String, DramaFeed>{};
  String _submitted = '';
  String _category = CatalogCategory.all.id;
  List<String> _suggestions = const [];
  Timer? _debounce;
  int _suggestion = 0;
  final _shownSuggestions = <Object>{};
  bool _ready = false;

  /// 当前选中的是“全部”时跨源搜索；选择单个站源时走该站源普通搜索。
  bool _globalSearch = true;
  // 综合搜索默认查全部源；“指定源”只查用户勾选的多个站源。
  bool _selectedOnly = false;
  Set<String> _selectedSearchIds = const {};
  bool _globalSplit = false;
  List<Drama> _globalResults = const [];
  Map<String, List<Drama>> _globalGroups = const {};
  int _globalDone = 0;
  int _globalTotal = 0;
  int _globalFailed = 0;
  bool _globalSearching = false;
  int _globalGeneration = 0;
  // 通用发现能力（2026-12-30）：空搜索时显示模块给的热搜榜 / 热门题材。
  List<Drama> _hotVideos = const [];
  List<CatalogTag> _hotTags = const [];
  bool _hotLoading = false;
  String _hotError = '';
  int _hotTagOffset = 0;
  // 全局搜索批次合并上屏：多源几乎同时返回时合并 setState，
  // 避免整页结果网格连环重建；首批立即上屏，最终结果立即上屏。
  Timer? _globalFlush;
  (List<Drama>, Map<String, List<Drama>>, int, int)? _globalPending;

  List<SourceSite> get _searchSources => _selectedOnly
      ? [
          for (final source in widget.store.sources)
            if (_selectedSearchIds.contains(source.id)) source,
        ]
      : List<SourceSite>.of(widget.store.sources);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    _repository = AppScope.of(context).repository;
    _source = widget.source;
    _catalog = SourceCatalog(_repository, _source);
    _globalSearch = !widget.currentSourceOnly;
    if (widget.query.trim().isNotEmpty) _submit(widget.query);
    if (_source.searchHot || _source.tags) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadHot());
      });
    }
  }

  Future<void> _loadHot({bool refresh = false}) async {
    final sourceId = _source.id;
    if (!_source.searchHot && !_source.tags) return;
    setState(() {
      _hotLoading = true;
      _hotError = '';
    });
    final videos = <Drama>[];
    final tags = <CatalogTag>[];
    String error = '';
    try {
      if (_source.searchHot) {
        final page = await _repository.hotVideos(sourceId);
        videos.addAll(page.items.take(10));
      }
      if (_source.tags) {
        try {
          tags.addAll(await _repository.hotTags(sourceId));
        } catch (_) {}
        if (tags.isEmpty) {
          final all = await _repository.tags(sourceId, force: refresh);
          tags.addAll(all.take(20));
        }
      }
    } catch (failure) {
      error = failure.toString();
    }
    if (!mounted || _source.id != sourceId) return;
    setState(() {
      _hotVideos = videos;
      _hotTags = tags;
      _hotError = error;
      _hotLoading = false;
      _hotTagOffset = 0;
    });
  }

  void _openTagDirectory() {
    unawaited(
      openPage<void>(
        context,
        (_) => TagDirectoryPage(
          repository: _repository,
          store: widget.store,
          source: _source,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _globalFlush?.cancel();
    _globalGeneration++;
    _suggestion++;
    unawaited(_repository.cancelSuggestions());
    unawaited(_repository.cancelCatalog());
    for (final feed in _resultCache.values) {
      feed.dispose();
    }
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _forget(String query) {
    unawaited(HapticFeedback.selectionClick());
    unawaited(widget.store.forgetSearch(query).catchError((Object _) {}));
  }

  void _loadResults(String query, String category) {
    final key = '${_source.id}\u0000$query\u0000$category';
    final cached = _resultCache[key];
    if (cached != null) {
      _results = cached;
      if (cached.items.isEmpty && !cached.loading) {
        unawaited(cached.reload());
      }
      return;
    }
    final catalog = _catalog;
    final results = _results =
        DramaFeed(
          load: (page, _) =>
              catalog.search(query, page: page, category: category),
        )..addListener(() {
          if (mounted) setState(() {});
        });
    _resultCache[key] = results;
    unawaited(results.reload());
  }

  void _submit(String text) {
    final query = text.trim();
    if (query.isEmpty) return;
    _controller.text = query;
    _focus.unfocus();
    _debounce?.cancel();
    _suggestion++;
    unawaited(
      widget.store
          .rememberSearch(query, source: _source.id)
          .catchError((Object _) {}),
    );
    if (_globalSearch) {
      _runGlobalSearch(query);
    } else {
      _loadResults(query, _category);
    }
    setState(() {
      _submitted = query;
      _suggestions = const [];
    });
  }

  /// 选择“全部”走跨源搜索；选择具体站源回到该源自己的普通搜索和分类。
  void _pickSource(SourceSite? source) {
    if (source == null) {
      if (_globalSearch && !_selectedOnly) return;
      _globalFlush?.cancel();
      _globalFlush = null;
      _globalPending = null;
      _globalSearch = true;
      _selectedOnly = false;
      _globalSplit = false;
      if (_submitted.isNotEmpty) {
        _runGlobalSearch(_submitted);
      } else {
        setState(() {});
      }
      return;
    }
    if (!_globalSearch && _source.id == source.id) return;
    _globalGeneration++;
    unawaited(_repository.cancelCatalog());
    _globalFlush?.cancel();
    _globalFlush = null;
    _globalPending = null;
    _globalSearching = false;
    _globalSearch = false;
    _selectedOnly = false;
    _source = source;
    _hotVideos = const [];
    _hotTags = const [];
    _hotError = '';
    _hotLoading = false;
    _hotTagOffset = 0;
    _catalog = SourceCatalog(_repository, source);
    _category = CatalogCategory.all.id;
    _suggestions = const [];
    if (_submitted.isNotEmpty) _loadResults(_submitted, _category);
    setState(() {});
    if (_source.searchHot || _source.tags) {
      unawaited(_loadHot());
    }
  }

  Future<void> _chooseSpecifiedSources() async {
    final available = List<SourceSite>.of(widget.store.sources);
    if (available.isEmpty) return;
    final initial = _selectedSearchIds.isEmpty
        ? {_source.id}
        : {..._selectedSearchIds};
    final chosen = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) =>
          _SpecifiedSourcePicker(sources: available, initial: initial),
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;
    final valid = {
      for (final source in widget.store.sources)
        if (chosen.contains(source.id)) source.id,
    };
    if (valid.isEmpty) return;
    _globalFlush?.cancel();
    _globalFlush = null;
    _globalPending = null;
    _globalGeneration++;
    unawaited(_repository.cancelCatalog());
    setState(() {
      _selectedSearchIds = Set.unmodifiable(valid);
      _selectedOnly = true;
      _globalSearch = true;
      _globalSplit = false;
      _globalSearching = false;
      _globalResults = const [];
      _globalGroups = const {};
    });
    if (_submitted.isNotEmpty) _runGlobalSearch(_submitted);
  }

  Map<String, List<Drama>> _orderedGroups(
    Map<String, List<Drama>> raw,
    List<SourceSite> sources,
  ) => {
    for (final source in sources)
      if (raw[source.id] case final items?) source.id: items,
  };

  List<Drama> _aggregateFor(Map<String, List<Drama>> groups, String query) {
    final items = aggregateSearchGroups(groups.values);
    final term = normalizedSearchText(query);
    int rank(Drama drama) {
      final title = normalizedSearchText(drama.title);
      if (title == term) return 0;
      if (title.startsWith(term)) return 1;
      return 2;
    }

    return items..sort((a, b) => rank(a).compareTo(rank(b)));
  }

  /// 全局搜索：并发查全部可用站源（各站源请求走 Go 核心按源分流，
  /// 遵守节点代理模块勾选），结果陆续上屏，新搜索取消旧搜索。
  void _runGlobalSearch(String query) {
    _globalFlush?.cancel();
    _globalFlush = null;
    _globalPending = null;
    final generation = ++_globalGeneration;
    // 新搜索先释放旧搜索仍占用的原生读请求，避免多次搜索互相拖慢。
    unawaited(_repository.cancelCatalog());
    final sources = _searchSources;
    setState(() {
      _globalResults = const [];
      _globalGroups = const {};
      _globalDone = 0;
      _globalTotal = sources.length;
      _globalFailed = 0;
      _globalSearching = true;
    });
    unawaited(() async {
      final outcome = await runGlobalSearch(
        sources: sources,
        query: query,
        // 单站最多等 7 秒；慢站列入失败并可一键重试，不能拖住整次搜索。
        perSourceTimeout: const Duration(seconds: 7),
        search: (source) async {
          final page = await SourceCatalog(_repository, source).search(query);
          final term = normalizedSearchText(query);
          // 部分源对中文查询会返回一堆只沾边的推荐。官方搜索只保留
          // 标题确实包含完整关键词的结果，避免“母子同欢”冒出无关剧名。
          if (term.isEmpty) return page.items;
          return [
            for (final item in page.items)
              if (normalizedSearchText(item.title).contains(term)) item,
          ];
        },
        isCancelled: () => generation != _globalGeneration || !mounted,
        onGroups: (groups, done, total) {
          if (!mounted || generation != _globalGeneration) return;
          final ordered = _orderedGroups(groups, sources);
          final aggregate = _aggregateFor(ordered, query);
          if (_globalDone == 0) {
            setState(() {
              _globalGroups = ordered;
              _globalResults = aggregate;
              // 只统计真正返回的站源；失败/超时的站源不混进“已完成”。
              _globalDone = ordered.length;
              _globalTotal = total;
            });
            return;
          }
          _globalPending = (aggregate, ordered, ordered.length, total);
          _globalFlush ??= Timer(const Duration(milliseconds: 150), () {
            _globalFlush = null;
            final pending = _globalPending;
            _globalPending = null;
            if (!mounted ||
                generation != _globalGeneration ||
                pending == null) {
              return;
            }
            setState(() {
              _globalResults = pending.$1;
              _globalGroups = pending.$2;
              _globalDone = pending.$3;
              _globalTotal = pending.$4;
            });
          });
        },
      );
      _globalFlush?.cancel();
      _globalFlush = null;
      _globalPending = null;
      if (!mounted || generation != _globalGeneration) return;
      final ordered = _orderedGroups(outcome.groups, sources);
      setState(() {
        _globalGroups = ordered;
        _globalResults = _aggregateFor(ordered, query);
        _globalDone = ordered.length;
        _globalFailed = outcome.failedSources;
        _globalSearching = false;
      });
    }());
  }

  /// 当前站源模式下选择具体站源的圆角标签。
  Widget _sourceTabs(BuildContext context) {
    final sources = widget.store.sources;
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          for (final source in sources) ...[
            if (source != sources.first) const SizedBox(width: 8),
            Center(
              child: SoftTag(
                key: ValueKey('search-source-${source.id}'),
                label: source.name,
                selected: _source.id == source.id,
                onTap: () => _pickSource(source),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 顶部三段式切换：当前站源 / 指定源 / 综合搜索。
  Widget _scopeBar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget item(String label, String key, bool selected, VoidCallback onTap) {
      return Expanded(
        child: FocusRing(
          radius: 12,
          child: Material(
            color: selected ? colors.secondaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey(key),
              onTap: onTap,
              child: SizedBox(
                height: 42,
                child: Center(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: selected
                          ? colors.onSecondaryContainer
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            item(
              tr('当前站源'),
              'search-scope-current',
              !_globalSearch,
              () => _pickSource(_source),
            ),
            item(
              tr('指定源'),
              'search-scope-selected',
              _globalSearch && _selectedOnly,
              _chooseSpecifiedSources,
            ),
            item(
              tr('综合搜索'),
              'search-scope-all',
              _globalSearch && !_selectedOnly,
              () => _pickSource(null),
            ),
          ],
        ),
      ),
    );
  }

  Widget _specifiedSourcesBar(BuildContext context) {
    if (!_globalSearch || !_selectedOnly) return const SizedBox.shrink();
    final selected = _searchSources;
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 42,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
        children: [
          Center(
            child: Text(
              tr('指定 {0} 源', [selected.length]),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          for (final source in selected) ...[
            const SizedBox(width: 6),
            Center(
              child: SoftTag(
                label: source.name,
                selected: true,
                onTap: _chooseSpecifiedSources,
              ),
            ),
          ],
          const SizedBox(width: 6),
          Center(
            child: TextButton.icon(
              key: const ValueKey('search-sources-edit'),
              onPressed: _chooseSpecifiedSources,
              icon: const Icon(Icons.tune_rounded, size: 17),
              label: Text(tr('更改')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modeBar(BuildContext context) {
    if (!_globalSearch || _submitted.isEmpty) return const SizedBox.shrink();
    return Row(
      children: [
        SoftTag(
          key: const ValueKey('search-mode-aggregate'),
          label: tr('聚合'),
          icon: Icons.check_rounded,
          selected: !_globalSplit,
          onTap: () {
            if (!_globalSplit) return;
            setState(() => _globalSplit = false);
          },
        ),
        const SizedBox(width: 8),
        SoftTag(
          key: const ValueKey('search-mode-split'),
          label: tr('分源'),
          selected: _globalSplit,
          onTap: () {
            if (_globalSplit) return;
            setState(() => _globalSplit = true);
          },
        ),
      ],
    );
  }

  void _selectCategory(String id) {
    if (id == _category) return;
    _category = id;
    if (_submitted.isNotEmpty) {
      _loadResults(_submitted, id);
    }
    setState(() {});
  }

  String _categoryName(CatalogCategory tab) =>
      tab.id == CatalogCategory.all.id ? tr(tab.name) : tab.name;

  String _categoryLabel(CatalogCategory tab) {
    final name = _categoryName(tab);
    final english = contentTranslation.active.value
        ? contentTranslation.lookup(name)
        : null;
    return english == null ? name : '$name · $english';
  }

  Future<void> _pickCategory(BuildContext anchor) async {
    final value = await showChoicePanel<String>(
      context: anchor,
      title: tr('全部分类'),
      options: [
        for (final tab in _categories)
          ChoiceOption(
            tab.id,
            _categoryName(tab),
            translate: contentTranslation.active.value
                ? _categoryName(tab)
                : null,
          ),
      ],
      selected: _category,
      grid: ChoiceGrid.categories,
    );
    if (value != null) _selectCategory(value);
  }

  Widget? _categoryTabs(BuildContext context) {
    if (_categories.isEmpty) return null;
    final form = AppScope.formFactorOf(context);
    final inset = switch (form) {
      FormFactor.phone => 0.0,
      FormFactor.pad || FormFactor.window => 24.0,
      FormFactor.television => televisionInset,
    };
    return ListenableBuilder(
      listenable: _translationListenable,
      builder: (context, _) => Padding(
        padding: EdgeInsets.symmetric(horizontal: inset),
        child: CategoryTabs<String>(
          options: [
            for (final tab in _categories)
              ChoiceOption(tab.id, _categoryLabel(tab)),
          ],
          selected: _category,
          onSelected: _selectCategory,
          onShowAll: _pickCategory,
        ),
      ),
    );
  }

  void _changed(String text) {
    _debounce?.cancel();
    final query = text.trim();
    final generation = ++_suggestion;
    if (!_source.searchSuggestions || query.isEmpty) {
      setState(() => _suggestions = const []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      try {
        final items = await _repository.suggestions(_source.id, query);
        if (mounted && generation == _suggestion) {
          setState(() => _suggestions = items);
        }
      } catch (_) {}
    });
  }

  void _open(Drama drama) {
    final global = widget.store.visibleDramas(_globalResults);
    final list = global.isNotEmpty
        ? global
        : widget.store.visibleDramas(_results?.items ?? const <Drama>[]);
    if (list.isEmpty) {
      openDramaDetail(context, widget.store, drama);
      return;
    }
    final index = list.indexWhere(
      (item) => item.id == drama.id && item.source == drama.source,
    );
    openFeedPlayer(context, widget.store, list, index < 0 ? 0 : index);
  }

  Widget _withSwipe(Widget child) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onHorizontalDragEnd: _onSearchSwipe,
    child: child,
  );

  /// 2026-12-30：搜索页分段页签支持左右滑动切换。
  /// 有结果时滑动切换 聚合/分源；空搜索时滑动切换 当前站源/指定源/综合搜索。
  void _onSearchSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 260) return;
    final forward = velocity < 0;
    if (_globalSearch && _submitted.isNotEmpty) {
      if (_globalSplit != forward) setState(() => _globalSplit = forward);
      return;
    }
    final index = !_globalSearch ? 0 : (_selectedOnly ? 1 : 2);
    final target = (index + (forward ? 1 : -1)).clamp(0, 2);
    if (target == index) return;
    if (target == 0) {
      _pickSource(_source);
    } else if (target == 1) {
      unawaited(_activateSelectedScope());
    } else {
      _pickSource(null);
    }
  }

  Future<void> _activateSelectedScope() async {
    if (_globalSearch && _selectedOnly) return;
    if (_selectedSearchIds.isEmpty) {
      // 左右滑到「指定源」时不弹站源选择器；没有选过就用当前站源作为默认。
      _selectedSearchIds = {_source.id};
    }
    _globalFlush?.cancel();
    _globalFlush = null;
    _globalPending = null;
    _globalGeneration++;
    unawaited(_repository.cancelCatalog());
    setState(() {
      _globalSearch = true;
      _selectedOnly = true;
      _globalSplit = false;
      _globalSearching = false;
      _globalResults = const [];
      _globalGroups = const {};
    });
    if (_submitted.isNotEmpty) _runGlobalSearch(_submitted);
  }

  @override
  Widget build(BuildContext context) {
    final field = SearchField(
      hint: _globalSearch
          ? _selectedOnly
                ? tr('在 {0} 个指定站源中搜索', [_searchSources.length])
                : tr('搜索全部站源')
          : tr('在 {0} 中搜索', [_source.name]),
      controller: _controller,
      focusNode: _focus,
      // 进入搜索页不自动弹键盘：空页先展示最近搜索/热搜/热门题材；
      // 用户点输入框时再弹键盘。
      autofocus: false,
      onChanged: _changed,
      onSubmitted: _submit,
      letterKeyboard: widget.store.televisionKeyboard,
      matches: _source.searchSuggestions
          ? (query) => _repository.suggestions(_source.id, query)
          : null,
    );
    final tabs = _categoryTabs(context);
    final ambientColors = Theme.of(context).colorScheme;
    // HGhubX 3.10.4：搜索页同样有淡淡的氛围渐变底。
    final searchAmbient = BoxDecoration(
      color: ambientColors.surface,
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color.alphaBlend(
            ambientColors.primary.withValues(alpha: 0.10),
            ambientColors.surface,
          ),
          ambientColors.surface,
          Color.alphaBlend(
            ambientColors.tertiary.withValues(alpha: 0.08),
            ambientColors.surface,
          ),
        ],
      ),
    );
    if (AppScope.of(context).television) {
      return Scaffold(
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                televisionInset,
                27,
                televisionInset,
                0,
              ),
              child: field,
            ),
            _scopeBar(context),
            _specifiedSourcesBar(context),
            if (!_globalSearch) _sourceTabs(context),
            if (tabs != null && !_globalSearch) ...[
              const SizedBox(height: 8),
              tabs,
            ],
            Expanded(child: _withSwipe(FadeSwitcher(child: _body(context)))),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: GlassAppBar(
        titleSpacing: 0,
        title: Padding(padding: const EdgeInsets.only(right: 16), child: field),
      ),
      body: DecoratedBox(
        decoration: searchAmbient,
        child: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              _scopeBar(context),
              _specifiedSourcesBar(context),
              if (!_globalSearch) _sourceTabs(context),
              if (tabs != null && !_globalSearch) tabs,
              Expanded(child: _withSwipe(FadeSwitcher(child: _body(context)))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final television = AppScope.of(context).television;
    if (_suggestions.isNotEmpty && _controller.text.trim() != _submitted) {
      return ListView(
        dragStartBehavior: AppScope.dragStartOf(context),
        key: const ValueKey('suggest'),
        padding: television
            ? const EdgeInsets.fromLTRB(televisionInset, 8, televisionInset, 27)
            : const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (final (index, item) in _suggestions.indexed)
            EnterOnce(
              key: ValueKey(index),
              id: item,
              played: _shownSuggestions,
              index: index,
              child: TileFocus(
                builder: (focusNode) => ListTile(
                  focusNode: focusNode,
                  leading: const Icon(Icons.search_rounded),
                  title: Text(item),
                  onTap: () => _submit(item),
                ),
              ),
            ),
        ],
      );
    }
    if (_globalSearch) {
      if (_submitted.isEmpty) {
        return KeyedSubtree(
          key: const ValueKey('recent'),
          child: _recent(context),
        );
      }
      return _globalBody(context);
    }
    final results = _results;
    if (results == null) {
      return KeyedSubtree(
        key: const ValueKey('recent'),
        child: _recent(context),
      );
    }
    if (results.items.isEmpty) {
      if (results.loading) {
        return StatusView.loading(key: ValueKey('loading'), title: tr('正在搜索'));
      }
      if (results.error.isNotEmpty) {
        return StatusView(
          key: const ValueKey('error'),
          title: tr('搜索失败'),
          message: results.error,
          icon: Icons.cloud_off_rounded,
          action: tr('重试'),
          onAction: () => results.reload(),
        );
      }
      return StatusView(
        key: const ValueKey('empty'),
        title: tr('没有找到「{0}」', [_submitted]),
        message: tr('换个关键词试试'),
        icon: Icons.search_off_rounded,
      );
    }
    final inset = television
        ? televisionInset
        : AppScope.formFactorOf(context) == FormFactor.phone
        ? 16.0
        : 24.0;
    return ListenableBuilder(
      key: ValueKey(('results', _submitted, _category)),
      listenable: widget.store,
      builder: (context, _) {
        final visible = searchResultsByRelevance(
          widget.store.visibleDramas(results.items),
          _submitted,
        );
        if (visible.isEmpty) {
          if (results.loading) {
            return StatusView.loading(
              key: const ValueKey('loading'),
              title: tr('正在搜索'),
            );
          }
          if (results.error.isNotEmpty) {
            return StatusView(
              key: const ValueKey('error'),
              title: tr('搜索失败'),
              message: results.error,
              icon: Icons.cloud_off_rounded,
              action: tr('重试'),
              onAction: () => results.reload(),
            );
          }
          return StatusView(
            key: const ValueKey('empty'),
            title: tr('没有找到「{0}」', [_submitted]),
            message: tr('换个关键词试试'),
            icon: Icons.search_off_rounded,
          );
        }
        return AutoLoadMore(
          feed: results,
          child: CustomScrollView(
            scrollCacheExtent: const ScrollCacheExtent.pixels(1000),
            dragStartBehavior: AppScope.dragStartOf(context),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  inset,
                  television ? 16 : 8,
                  inset,
                  0,
                ),
                sliver: DramaSliverGrid(
                  moduleKey: _source.id,
                  items: visible,
                  watchedOf: (drama) => widget.store.watched(drama.id) != null,
                  autofocus: television,
                  onOpen: _open,
                  onMore: (tile, drama) =>
                      quickFollow(tile, widget.store, drama),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  inset,
                  8,
                  inset,
                  television ? 27 : 16,
                ),
                sliver: SliverToBoxAdapter(child: FeedFooter(feed: results)),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _openAggregate(Drama primary) async {
    final members = [
      for (final member in aggregateMembers(primary))
        if (!widget.store.isDramaBlockedByTags(member)) member,
    ];
    if (members.length <= 1) {
      _open(members.isEmpty ? primary : members.first);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheet).height * 0.72,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      primary.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(sheet).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('{0} 个站源 · 点一条进入对应站源播放', [members.length]),
                      style: Theme.of(sheet).textTheme.bodySmall?.copyWith(
                        color: Theme.of(sheet).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 12),
                  itemCount: members.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, index) {
                    final member = members[index];
                    return ListTile(
                      key: ValueKey(
                        'aggregate-peer-${member.source}-${member.id}',
                      ),
                      leading: CircleAvatar(
                        child: Icon(
                          index == 0
                              ? Icons.star_rounded
                              : Icons.public_rounded,
                          size: 20,
                        ),
                      ),
                      title: Text(
                        SourceSite.byId(member.source).name,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(aggregateSourceDetail(member)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.pop(sheet);
                        _open(member);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _globalBody(BuildContext context) {
    final television = AppScope.of(context).television;
    final visibleResults = widget.store.visibleDramas(_globalResults);
    final visibleGroups = <String, List<Drama>>{};
    for (final entry in _globalGroups.entries) {
      final visible = widget.store.visibleDramas(entry.value);
      if (visible.isNotEmpty) visibleGroups[entry.key] = visible;
    }
    if (visibleResults.isEmpty && !_globalSearching) {
      return StatusView(
        key: const ValueKey('global-empty'),
        title: tr('没有找到「{0}」', [_submitted]),
        message: _globalFailed > 0
            ? tr('{0} 个站源搜索失败，换个关键词或稍后再试', [_globalFailed])
            : tr('换个关键词试试'),
        icon: Icons.search_off_rounded,
      );
    }
    final inset = television
        ? televisionInset
        : AppScope.formFactorOf(context) == FormFactor.phone
        ? 16.0
        : 24.0;
    final nonEmptyGroups = visibleGroups.entries.toList();
    final rawCount = nonEmptyGroups.fold<int>(
      0,
      (sum, entry) => sum + entry.value.length,
    );
    final colors = Theme.of(context).colorScheme;
    Widget cards(List<Drama> items, bool split) => SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate((context, index) {
          if (index.isOdd) return const SizedBox(height: 12);
          final item = items[index ~/ 2];
          return _SearchResultCard(
            key: ValueKey(
              '${split ? 'search-split' : 'search-aggregate'}-${item.source}-${item.id}',
            ),
            title: item.title,
            subtitle: split
                ? aggregateSourceDetail(item)
                : aggregateSubtitle(item),
            showArrows: !split && aggregateMembers(item).length > 1,
            onTap: split ? () => _open(item) : () => _openAggregate(item),
          );
        }, childCount: items.isEmpty ? 0 : items.length * 2 - 1),
      ),
    );
    return ListenableBuilder(
      key: ValueKey(('global-results', _submitted, _globalSplit)),
      listenable: widget.store,
      builder: (context, _) => CustomScrollView(
        scrollCacheExtent: const ScrollCacheExtent.pixels(1000),
        dragStartBehavior: AppScope.dragStartOf(context),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(inset, 8, inset, 0),
            sliver: SliverToBoxAdapter(
              child: Container(
                padding: const EdgeInsets.fromLTRB(18, 16, 14, 12),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: colors.outlineVariant.withValues(alpha: 0.45),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _globalSearching
                          ? tr('正在搜索，已从 {0} 个成功站源找到 {1} 个结果', [
                              _globalDone,
                              rawCount,
                            ])
                          : tr('已成功搜索 {0} 个站源，找到 {1} 个结果', [
                              _globalDone,
                              rawCount,
                            ]),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 13),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: _globalTotal <= 0
                            ? 0
                            : (_globalDone / _globalTotal).clamp(0.0, 1.0),
                        minHeight: 4,
                        backgroundColor: colors.surfaceContainerHighest,
                      ),
                    ),
                    const SizedBox(height: 9),
                    Text(
                      _globalSearching
                          ? tr('已成功 {0}/{1} 站源，结果仅来自成功站源', [
                              _globalDone,
                              _globalTotal,
                            ])
                          : tr('结果仅来自成功返回的 {0} 个站源', [_globalDone]),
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
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            sliver: SliverToBoxAdapter(child: _modeBar(context)),
          ),
          if (visibleResults.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              sliver: SliverToBoxAdapter(
                child: Column(
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 14),
                    Text(
                      tr('正在搜索，已成功 {0}/{1} 源…', [_globalDone, _globalTotal]),
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            )
          else if (_globalSplit)
            for (final (groupIndex, entry) in nonEmptyGroups.indexed) ...[
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  inset + 4,
                  groupIndex == 0 ? 0 : 18,
                  inset,
                  10,
                ),
                sliver: SliverToBoxAdapter(
                  child: Text(
                    tr('{0} · {1} 条', [
                      SourceSite.byId(entry.key).name,
                      entry.value.length,
                    ]),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              cards(entry.value, true),
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
            ]
          else
            cards(visibleResults, false),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  Widget _recent(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final recent = widget.store.recentSearches;
      return FadeSwitcher(child: _recentContent(context, recent));
    },
  );

  Widget _recentContent(BuildContext context, List<String> recent) {
    final hasHot = _source.searchHot || _source.tags;
    if (!hasHot) {
      if (recent.isEmpty) {
        return StatusView(
          key: const ValueKey('empty'),
          title: tr('在 {0} 中搜索', [_source.name]),
          message: tr('输入剧名或关键词'),
          icon: Icons.search_rounded,
        );
      }
      final theme = Theme.of(context);
      return ListView(
        dragStartBehavior: AppScope.dragStartOf(context),
        key: const ValueKey('recent'),
        padding: AppScope.of(context).television
            ? const EdgeInsets.fromLTRB(televisionInset, 8, televisionInset, 27)
            : const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('最近搜索'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              FocusRing(
                radius: 999,
                child: TextButton(
                  onPressed: () => widget.store
                      .clearRecentSearches()
                      .catchError((Object _) {}),
                  child: Text(tr('清空')),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          AnimatedSize(
            duration: Motion.of(context, Motion.medium),
            curve: Motion.enter,
            alignment: Alignment.topLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final query in recent)
                  FocusRing(
                    radius: 8,
                    child: GestureDetector(
                      onLongPress: () => _forget(query),
                      onSecondaryTap: () => _forget(query),
                      child: ActionChip(
                        avatar: const Icon(Icons.history_rounded, size: 16),
                        label: Text(query),
                        onPressed: () => _submit(query),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hot = widget.store.visibleDramas(_hotVideos);
    final tagStart = _hotTags.isEmpty ? 0 : _hotTagOffset % _hotTags.length;
    final shownTags = <CatalogTag>[];
    for (var i = 0; i < _hotTags.length && shownTags.length < 8; i++) {
      shownTags.add(_hotTags[(tagStart + i) % _hotTags.length]);
    }
    return ListView(
      dragStartBehavior: AppScope.dragStartOf(context),
      key: const ValueKey('recent'),
      padding: AppScope.of(context).television
          ? const EdgeInsets.fromLTRB(televisionInset, 8, televisionInset, 27)
          : const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        if (recent.isNotEmpty) ...[
          HubSectionTitle(
            title: tr('最近搜索'),
            trailing: TextButton(
              onPressed: () =>
                  widget.store.clearRecentSearches().catchError((Object _) {}),
              child: Text(tr('清空')),
            ),
          ),
          const SizedBox(height: 8),
          AnimatedSize(
            duration: Motion.of(context, Motion.medium),
            curve: Motion.enter,
            alignment: Alignment.topLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final query in recent)
                  HubPill(
                    label: query,
                    icon: Icons.history_rounded,
                    onTap: () => _submit(query),
                    onLongPress: () => _forget(query),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (_source.searchHot)
          HubCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HubSectionTitle(
                  title: tr('热搜榜'),
                  icon: Icons.local_fire_department_rounded,
                  trailing: TextButton.icon(
                    key: const ValueKey('search-hot-refresh'),
                    onPressed: _hotLoading
                        ? null
                        : () => _loadHot(refresh: true),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(tr('刷新')),
                  ),
                ),
                if (_hotLoading && hot.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_hotError.isNotEmpty && hot.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _hotError,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => _loadHot(refresh: true),
                          child: Text(tr('重试')),
                        ),
                      ],
                    ),
                  )
                else if (hot.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      tr('暂时没有热搜内容'),
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  )
                else
                  for (var i = 0; i < hot.length; i++)
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: ValueKey('search-hot-$i'),
                        borderRadius: BorderRadius.circular(14),
                        onTap: () =>
                            openFeedPlayer(context, widget.store, hot, i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 30,
                                child: Text(
                                  '${i + 1}'.padLeft(2, '0'),
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                    color: i < 3
                                        ? colors.error
                                        : colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  hot[i].title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 20,
                                color: colors.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        if (_source.searchHot && _source.tags) const SizedBox(height: 14),
        if (_source.tags)
          HubCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HubSectionTitle(
                  title: tr('热门题材'),
                  icon: Icons.local_fire_department_outlined,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_hotTags.length > 1)
                        TextButton(
                          key: const ValueKey('search-hot-tags-shuffle'),
                          onPressed: () => setState(() {
                            _hotTagOffset =
                                (_hotTagOffset + 8) % _hotTags.length;
                          }),
                          child: Text(tr('换一批')),
                        ),
                      TextButton(
                        key: const ValueKey('search-all-tags'),
                        onPressed: _openTagDirectory,
                        child: Text(tr('全部标签 ›')),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                if (_hotLoading && _hotTags.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (shownTags.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      tr('暂时没有热门题材'),
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final tag in shownTags)
                        HubPill(
                          label: tag.name,
                          onTap: () {
                            _controller.text = tag.name;
                            _submit(tag.name);
                          },
                        ),
                    ],
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 图六风格的聚合结果列表卡：标题 + “N 源 · 最高 M 集 · 主站源”。
/// 多站源条目右侧显示交换箭头，点击后打开底部各站源列表。
class _SpecifiedSourcePicker extends StatefulWidget {
  const _SpecifiedSourcePicker({required this.sources, required this.initial});
  final List<SourceSite> sources;
  final Set<String> initial;

  @override
  State<_SpecifiedSourcePicker> createState() => _SpecifiedSourcePickerState();
}

class _SpecifiedSourcePickerState extends State<_SpecifiedSourcePicker> {
  late final Set<String> _picked = {...widget.initial};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final height = (MediaQuery.sizeOf(context).height * .68).clamp(
      320.0,
      620.0,
    );
    return SafeArea(
      top: false,
      child: SizedBox(
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('选择要搜索的站源'),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          tr('可多选，只在这些指定源里搜索，其他源不会请求。'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: _picked.isEmpty
                        ? null
                        : () => setState(_picked.clear),
                    child: Text(tr('清空')),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                key: const ValueKey('search-source-picker'),
                itemCount: widget.sources.length,
                itemBuilder: (context, index) {
                  final source = widget.sources[index];
                  final checked = _picked.contains(source.id);
                  return CheckboxListTile(
                    key: ValueKey('search-source-option-${source.id}'),
                    value: checked,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(source.name),
                    onChanged: (value) => setState(() {
                      if (value == true) {
                        _picked.add(source.id);
                      } else {
                        _picked.remove(source.id);
                      }
                    }),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('已选 {0} 个站源', [_picked.length]),
                      style: TextStyle(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(tr('取消')),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    key: const ValueKey('search-source-confirm'),
                    onPressed: _picked.isEmpty
                        ? null
                        : () => Navigator.pop(context, Set<String>.of(_picked)),
                    child: Text(tr('搜索所选')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchResultCard extends StatelessWidget {
  const _SearchResultCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.showArrows,
    required this.onTap,
  });
  final String title;
  final String subtitle;
  final bool showArrows;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return FocusRing(
      radius: 22,
      child: Material(
        color: colors.surfaceContainerLowest,
        elevation: 1,
        shadowColor: colors.shadow.withValues(alpha: 0.16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.4)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 17, 16, 17),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 13.5,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (showArrows) ...[
                  const SizedBox(width: 10),
                  Icon(
                    Icons.swap_horiz_rounded,
                    size: 26,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
