import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../app_scope.dart';
import '../home/home_feed_page.dart';
import '../explore/category_detail_page.dart';
import '../explore/source_actions.dart';
import '../sections/section_switcher.dart' show coverLandscapeFor;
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
  final Map<String, List<Drama>> _previews = {};
  final Set<String> _previewFailed = {};
  final Map<String, String> _previewErrors = {};
  final Set<String> _previewRetried = {};
  final List<CatalogCategory> _previewQueue = [];
  final Set<String> _queuedPreviewIds = {};
  final Set<String> _previewRefreshIds = {};
  bool _previewDraining = false;
  String _error = '';
  bool _loading = true;
  bool _allExpanded = true;
  String _filterSignature = '';

  double _heroDrag = 0;
  List<_HeroSlide> _hero = const [];
  int _heroIndex = 0;
  bool? _heroLandscape;
  bool _heroDetectTried = false;

  @override
  void initState() {
    super.initState();
    _source = _resolveSource(widget.source.id) ?? widget.source;
    _filterSignature = widget.store.contentFilterSignature;
    widget.store.addListener(_onStore);
    unawaited(_load());
  }

  void _onStore() {
    final signature = widget.store.contentFilterSignature;
    if (signature == _filterSignature || !mounted) return;
    _filterSignature = signature;
    setState(() {
      for (final entry in _previews.entries) {
        _previews[entry.key] = widget.store.visibleDramas(entry.value);
      }
    });
    // 重新拉一遍，取消屏蔽时才能把之前被过滤掉的频道内容找回来。
    unawaited(_load(force: true));
  }

  @override
  void didUpdateWidget(covariant CategoryHubPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 在「我的」用顶部胶囊切源后 AppShell 会重建本页并换 widget.source；
    // 之前这里没有 didUpdateWidget，_source 还是旧源，分类页就不跟着切。
    if (widget.source.id != _source.id) {
      _source = _resolveSource(widget.source.id) ?? widget.source;
      _categories = null;
      _hero = const [];
      _heroIndex = 0;
      _heroDetectTried = false;
      _previews.clear();
      _previewFailed.clear();
      _previewErrors.clear();
      _previewRetried.clear();
      _previewQueue.clear();
      _queuedPreviewIds.clear();
      _previewRefreshIds.clear();
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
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
    final keepPreviews = force && _previews.isNotEmpty;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final allItems = await widget.repository.categories(
        sourceId,
        force: force,
      );
      final items = [
        for (final item in allItems)
          if (!_isHiddenCategory(item)) item,
      ];
      if (!mounted || _source.id != sourceId) return;
      setState(() {
        _categories = items;
        _loading = false;
        _previewFailed.clear();
        _previewErrors.clear();
        _previewRetried.clear();
        if (!keepPreviews) {
          _previews.clear();
          _previewRefreshIds.clear();
          _hero = const [];
          _heroIndex = 0;
        } else {
          // 下拉刷新：不把已显示的频道卡片打成转圈。保留旧预览，同时
          // 把它们重新入队，后台用新结果逐个替换（刷新瞬间就可见）。
          _previewQueue.clear();
          _queuedPreviewIds.clear();
          _previewRefreshIds.addAll(_previews.keys);
        }
      });
      if (keepPreviews) {
        for (final channel in items.where(_isChannel)) {
          if (!_previewRefreshIds.contains(channel.id)) continue;
          if (_queuedPreviewIds.add(channel.id)) _previewQueue.add(channel);
        }
        unawaited(_drainPreviewQueue());
      }
    } catch (error) {
      if (!mounted || _source.id != sourceId) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  // 501 真机错误里其它源出现大量 `context canceled`（同一源多个预览同时发请求
  // 被取消）；没法拿到 HGhubX 的 networkMode，所以可见板块统一串行加载。
  // 现在只加载进入视口的板块，串行不会把全部分类页拖慢。
  bool get _serialPreviews => true;

  /// HGhubX 的 browser 源预览串行：可见板块先入队，一次只跑一组。
  void _onChannelVisible(CatalogCategory channel) {
    if (!_serialPreviews) {
      unawaited(_loadChannel(channel));
      return;
    }
    if ((_previews.containsKey(channel.id) &&
            !_previewRefreshIds.contains(channel.id)) ||
        _previewFailed.contains(channel.id) ||
        !_queuedPreviewIds.add(channel.id)) {
      return;
    }
    _previewQueue.add(channel);
    unawaited(_drainPreviewQueue());
  }

  Future<void> _drainPreviewQueue() async {
    if (_previewDraining) return;
    _previewDraining = true;
    final sourceId = _source.id;
    Future<void> worker() async {
      while (_previewQueue.isNotEmpty && _source.id == sourceId) {
        final channel = _previewQueue.removeAt(0);
        _queuedPreviewIds.remove(channel.id);
        if (_previews.containsKey(channel.id)) continue;
        await _loadChannel(channel);
      }
    }

    try {
      // 一次只 1 个会等很久（6 组每组几秒）；1 个时出现 context canceled 是
      // 6 组同时发。限 2 路取中间值，既快也避免同源请求取消。
      await Future.wait([worker(), worker()]);
    } finally {
      _previewDraining = false;
      if (_previewQueue.isNotEmpty && _source.id == sourceId) {
        unawaited(_drainPreviewQueue());
      }
    }
  }

  Future<void> _loadChannel(CatalogCategory channel) async {
    final sourceId = _source.id;
    if (_previews.containsKey(channel.id) &&
        !_previewRefreshIds.contains(channel.id)) {
      return;
    }
    try {
      final page = await widget.repository.catalog(
        sourceId,
        page: 1,
        // HGhubX: channel.preview.cate 优先；没提供时回退频道 id。
        category: channel.previewCate.isNotEmpty
            ? channel.previewCate
            : channel.id,
        // 带排序的分类（人人视频等）请求必须带 sort，否则会全部失败；
        // 「全部」页就是用 sorts.first，这里对齐。
        sort: channel.sorts.isNotEmpty ? channel.sorts.first.id : '',
      );
      if (!mounted || _source.id != sourceId) return;
      final playable = [
        for (final drama in page.items)
          if (!isImageOnlyDrama(drama) &&
              !widget.store.isDramaBlockedByTags(drama))
            drama,
      ];
      setState(() {
        _previewFailed.remove(channel.id);
        _previewErrors.remove(channel.id);
        _previewRefreshIds.remove(channel.id);
        _previews[channel.id] = playable;
      });
      _rebuildHero();
    } catch (error) {
      if (!mounted || _source.id != sourceId) return;
      if (_previewRetried.add(channel.id)) {
        Future<void>.delayed(const Duration(milliseconds: 700), () {
          if (mounted &&
              _source.id == sourceId &&
              !_previews.containsKey(channel.id)) {
            _loadChannel(channel);
          }
        });
      } else if (_previewRefreshIds.remove(channel.id)) {
        // 刷新失败时保留旧卡片，不把已有内容打成失败态。
      } else {
        setState(() {
          _previewFailed.add(channel.id);
          _previewErrors[channel.id] = error.toString();
        });
      }
    }
  }

  void _rebuildHero() {
    final channels = (_categories ?? const <CatalogCategory>[])
        .where(_isChannel)
        .toList();
    final picked = <_HeroSlide>[];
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
        picked.add(_HeroSlide(item, channel.name));
        progressed = true;
        if (picked.length >= 7) break;
      }
      round++;
    }
    final next = picked.length >= 3 ? picked : const <_HeroSlide>[];
    if (!mounted) return;
    final same =
        next.length == _hero.length &&
        next.every((d) => _hero.any((e) => e.drama.id == d.drama.id));
    if (same) return;
    setState(() {
      _hero = next;
      if (_heroIndex >= next.length) _heroIndex = 0;
    });
    if (next.isNotEmpty && !_heroDetectTried) {
      _heroDetectTried = true;
      unawaited(_detectHeroOrientation(next.first.drama));
    }
  }

  /// 自适应：读取第一张轮播封面的真实宽高，宽>高用横版卡，高>宽用竖版卡。
  /// 读不到时退回该源自己的封面横竖设置（coverLandscapeFor）。
  Future<void> _detectHeroOrientation(Drama drama) async {
    try {
      final asset = await widget.repository.cover(drama);
      var bytes = asset.bytes;
      if (bytes == null) {
        final assetPath = asset.path;
        if (assetPath == null) return;
        bytes = await File(assetPath).readAsBytes();
      }
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 96);
      final frame = await codec.getNextFrame();
      final landscape = frame.image.width > frame.image.height;
      frame.image.dispose();
      codec.dispose();
      if (!mounted) return;
      setState(() => _heroLandscape = landscape);
    } catch (_) {
      // 没有封面（或测试替身）时保持 fallback。
    }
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
      _heroLandscape = null;
      _heroDetectTried = false;
      _previews.clear();
      _previewFailed.clear();
      _previewErrors.clear();
      _previewRetried.clear();
      _previewQueue.clear();
      _queuedPreviewIds.clear();
      _previewRefreshIds.clear();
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

  /// 频道识别按实际模块的 categories id 修正（2026-12-31）：
  /// - 女优库 53 项全部是 `tag:<key>`：`tag:t-…`/`tag:g-…` 是 41 个标签，其余
  ///   `tag:tuijian` 等才是 11 个频道（之前把所有 tag: 都当标签 → 频道 0 个）；
  /// - 红果标签是 `tag:cate_数字`，`short_play`/`listen` 等才是频道；
  /// - MissAV 旧式 `tag-编号` 仍按标签；`local:` 是本地虚拟分类。
  bool _isChannel(CatalogCategory category) {
    final id = category.id;
    // Hanime1 分类页用户要求：「全部」也做成和新番预告一样的频道卡片板块。
    if (id.isEmpty || id == 'all') return _source.id == 'hanime1';
    if (id.startsWith('local:')) return false;
    if (id.startsWith('tag-')) return false;
    if (id.startsWith('tag:')) {
      final key = id.substring(4).toLowerCase();
      if (key.startsWith('t-') || key.startsWith('g-')) return false;
      if (key.startsWith('cate_')) return false;
    }
    return true;
  }

  bool _isHiddenCategory(CatalogCategory category) {
    final name = category.name.trim();
    return name == '新闻' ||
        name == '新聞' ||
        name.contains('图文') ||
        name.contains('圖文');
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
    // 用 HGhubX 的 ios-page 底色 token：light --p-bg #f3f5f8（带一点玻璃冷白），不是暖黄。
    final bg = p.bg;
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
          const SizedBox(width: 6),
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
          // 对齐 HGhubX .ios-source-pill 的浅色液态玻璃：
          // 999 / 36 / padding 6×12 / 13w600 / gap 8 / 图标18 / chevron13。
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: (MediaQuery.sizeOf(context).width * 0.46).clamp(
                120.0,
                180.0,
              ),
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
                        key: const ValueKey('category-hub-source'),
                        borderRadius: BorderRadius.circular(999),
                        onTap: _switchSource,
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 32),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.layers_outlined,
                                size: 16,
                                color: p.on,
                              ),
                              const SizedBox(width: 6),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 110,
                                ),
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
                              Icon(
                                Icons.expand_more_rounded,
                                size: 12,
                                color: p.on,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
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
                items: _previews[channel.id],
                failed: _previewFailed.contains(channel.id),
                errorText: _previewErrors[channel.id],
                onVisible: () => _onChannelVisible(channel),
                onRetry: () => _loadChannel(channel),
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

  void _stepHero(int delta) {
    if (_hero.length < 2) return;
    setState(() {
      _heroIndex = (_heroIndex + delta + _hero.length) % _hero.length;
    });
  }

  int _heroPosition(int index) {
    final n = _hero.length;
    var diff = index - _heroIndex;
    if (n >= 3) {
      if (diff > n / 2) diff -= n;
      if (diff < -n / 2) diff += n;
    }
    return diff.clamp(-2, 2);
  }

  Widget _heroCarousel(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: coverLandscapeFor(widget.source.id),
    builder: (context, setting, _) =>
        _heroCarouselFor(context, _heroLandscape ?? setting),
  );

  Widget _heroCarouselFor(BuildContext context, bool landscape) {
    final p = HubPalette.of(context);
    final slide = _hero[_heroIndex.clamp(0, _hero.length - 1)];
    final current = slide.drama;
    final channel = slide.channel.trim();
    final tags = [
      for (final tag in current.tags)
        if (tag.trim().isNotEmpty &&
            tag.trim().toLowerCase() != channel.toLowerCase())
          tag.trim(),
    ].take(2).toList();
    final meta = [
      if (current.episodes > 0) tr('全 {0} 集', [current.episodes]),
      ...tags,
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // HGhubX .category-hero 的手机横版（landscape）封面堆叠：
        // 中心 250×146 圆角 24 的大圆角卡，两侧 translate ±86、scale .82、
        // rotate ±4°、opacity .72；下面标题 19、频道胶囊 + 集数/标签/年份。
        SizedBox(
          height: landscape ? 190 : 242,
          child: LayoutBuilder(
            builder: (context, constraints) {
              return GestureDetector(
                key: const ValueKey('category-hub-hero'),
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => _heroDrag = 0,
                onHorizontalDragUpdate: (details) =>
                    _heroDrag += details.delta.dx,
                onHorizontalDragEnd: (details) {
                  final velocity = details.primaryVelocity ?? 0;
                  final dx = _heroDrag;
                  _heroDrag = 0;
                  if (dx < -36 || velocity < -280) {
                    _stepHero(1);
                  } else if (dx > 36 || velocity > 280) {
                    _stepHero(-1);
                  }
                },
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              center: const Alignment(0, -0.12),
                              radius: 0.9,
                              colors: [
                                p.accent.withValues(alpha: p.dark ? 0.2 : 0.1),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    for (final i
                        in ([...List<int>.generate(_hero.length, (i) => i)]
                          ..sort((a, b) {
                            // X 的 z-index：中心 z4 最高、两侧 z2、外圈 z1。
                            // Flutter 的 Stack 后画的在上，所以按离中心从远到近排。
                            return _heroPosition(
                              b,
                            ).abs().compareTo(_heroPosition(a).abs());
                          })))
                      _heroCard(context, i, constraints.maxWidth, landscape),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Text(
            current.title,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 19,
              height: 1.3,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
              color: p.on,
            ),
          ),
        ),
        if (channel.isNotEmpty || meta.isNotEmpty) ...[
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (channel.isNotEmpty)
                Container(
                  height: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.pc,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    channel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: p.onPc,
                    ),
                  ),
                ),
              if (channel.isNotEmpty && meta.isNotEmpty)
                const SizedBox(width: 8),
              if (meta.isNotEmpty)
                Flexible(
                  child: Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: p.mut,
                    ),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < _hero.length; i++)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _heroIndex = i),
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: i == _heroIndex ? 22 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: i == _heroIndex
                            ? p.accent
                            : p.mut.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _heroCard(
    BuildContext context,
    int index,
    double stageWidth,
    bool landscape,
  ) {
    final p = HubPalette.of(context);
    final target = _heroPosition(index).toDouble();
    final drama = _hero[index].drama;
    // 图标方向自适应：横版源（女优库）用 250×146 宽卡，
    // 竖版源（红果短剧）用 164×218 竖卡，尺寸跟随该源封面的横竖设置。
    final width = landscape ? 250.0 : 164.0;
    final height = landscape ? 146.0 : 218.0;
    final radius = landscape ? 24.0 : 18.0;
    final card = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (index == _heroIndex) {
          openFeedPlayer(context, widget.store, [
            for (final slide in _hero) slide.drama,
          ], index);
        } else {
          setState(() => _heroIndex = index);
        }
      },
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: p.dark ? 0.5 : 0.2),
              blurRadius: 24,
              offset: const Offset(0, 16),
            ),
            BoxShadow(
              color: Colors.white.withValues(alpha: p.dark ? 0.08 : 0.55),
              spreadRadius: -1,
              blurRadius: 0,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: DramaCover(
            drama: drama,
            radius: radius,
            details: false,
            decodeWidth: landscape ? 480 : 360,
          ),
        ),
      ),
    );
    return TweenAnimationBuilder<double>(
      key: ValueKey('hero-card-${drama.id}'),
      tween: Tween(end: target),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      child: card,
      builder: (context, pos, child) {
        final a = pos.abs();
        final opacity = a > 1 ? (2 - a).clamp(0.0, 1.0) * 0.72 : 1 - a * 0.28;
        final baseOffset = landscape ? 86.0 : 90.0;
        final baseAngle = landscape ? 4.0 : 5.5;
        final scale = a <= 1
            ? 1 - a * (landscape ? 0.18 : 0.16)
            : (landscape ? 0.82 - (a - 1) * 0.10 : 0.84 - (a - 1) * 0.12);
        final dx = a <= 1
            ? pos * baseOffset
            : pos.sign * (baseOffset + (a - 1) * (landscape ? 48 : 44));
        final angle =
            (a <= 1
                    ? pos * baseAngle
                    : pos.sign * (baseAngle + (a - 1) * (landscape ? 5 : 3.5)))
                .toDouble();
        return IgnorePointer(
          ignoring: a > 1,
          child: Opacity(
            opacity: opacity.clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(dx, 0),
              child: Transform.rotate(
                angle: angle * math.pi / 180,
                child: Transform.scale(scale: scale, child: child),
              ),
            ),
          ),
        );
      },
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

class _HeroSlide {
  const _HeroSlide(this.drama, this.channel);
  final Drama drama;
  final String channel;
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
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(color: p.edge),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        // HGhubX .ios-category-links：分类入口 42 高、999 胶囊、18 粉底图标。
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Row(
            children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: p.pc,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(icon, size: 16, color: p.onPc),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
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
    this.items,
    this.failed = false,
    this.errorText,
    required this.onVisible,
    required this.onRetry,
  });
  final AppRepository repository;
  final LocalStore store;
  final SourceSite source;
  final CatalogCategory category;
  final VoidCallback onOpenAll;
  final List<Drama>? items;
  final bool failed;
  final String? errorText;
  final VoidCallback onVisible;
  final VoidCallback onRetry;

  @override
  State<_CategoryChannelSection> createState() =>
      _CategoryChannelSectionState();
}

class _CategoryChannelSectionState extends State<_CategoryChannelSection> {
  ScrollPosition? _position;
  bool _seen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pos = Scrollable.maybeOf(context)?.position;
    if (pos != _position) {
      _position?.removeListener(_onScroll);
      _position = pos;
      _position?.addListener(_onScroll);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _onScroll());
  }

  @override
  void dispose() {
    _position?.removeListener(_onScroll);
    super.dispose();
  }

  // HGhubX 的 IntersectionObserver 等价：板块进入可视范围才加载预览。
  void _onScroll() {
    if (!mounted || _seen) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    final screen = MediaQuery.sizeOf(context).height;
    if (top < screen + 240 && top + box.size.height > 0) {
      _seen = true;
      widget.onVisible();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = HubPalette.of(context);
    final all = widget.items;
    final items = all?.take(20).toList();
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
          if (items == null && !widget.failed)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (widget.failed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      (widget.errorText?.trim().isNotEmpty ?? false)
                          ? widget.errorText!.trim()
                          : tr('这一组暂时没加载出来'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: p.mut),
                    ),
                  ),
                  TextButton(
                    key: ValueKey(
                      'category-channel-retry-${widget.category.id}',
                    ),
                    onPressed: widget.onRetry,
                    child: Text(tr('重试')),
                  ),
                ],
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
            Builder(
              builder: (context) {
                // 图二 X：频道预览是**横向滑动的卡片行**，不是只有两张的网格。
                final width = (MediaQuery.sizeOf(context).width * 0.44)
                    .clamp(150.0, 190.0)
                    .toDouble();
                final height = DramaTile.extentForMetrics(
                  width,
                  textScaler: MediaQuery.textScalerOf(context),
                  television: AppScope.of(context).television,
                  landscape: true,
                );
                return SizedBox(
                  height: height,
                  child: ListView.separated(
                    key: ValueKey('category-channel-row-${widget.category.id}'),
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(right: 16),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (context, index) {
                      final drama = items[index];
                      return SizedBox(
                        width: width,
                        child: DramaTile(
                          drama: drama,
                          landscape: true,
                          watched: widget.store.watched(drama.id) != null,
                          onTap: () => openFeedPlayer(
                            context,
                            widget.store,
                            items,
                            index,
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
