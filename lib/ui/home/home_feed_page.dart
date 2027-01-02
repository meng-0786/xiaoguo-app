import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';
import '../../app_device.dart';
import '../../core_bridge.dart';
import '../../feed_playback_prefetch.dart';
import '../../home_feed_snapshot_cache.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../../picture_in_picture.dart';
import '../app_scope.dart';
import '../detail/detail_page.dart';
import '../explore/source_actions.dart' show openSearch;
import '../player/playback_handle.dart';
import '../live/live_launch.dart';
import '../player/player_video.dart';
import '../player/cast_page.dart';
import '../shell/app_shell.dart';
import '../shell/dock_glass.dart';
import 'playback_settings_panel.dart';

final _feedDetailFutures = <String, Future<DramaDetail>>{};

Future<DramaDetail> _feedDetail(AppRepository repository, Drama drama) {
  final key = '${drama.source}:${drama.id}';
  final existing = _feedDetailFutures[key];
  if (existing != null) return existing;
  final future = repository.detail(drama);
  _feedDetailFutures[key] = future;
  unawaited(
    future.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_feedDetailFutures[key], future)) {
          _feedDetailFutures.remove(key);
        }
      },
    ),
  );
  return future;
}

/// 海角社区等站源的图文帖子（不是视频）：解析后只会黑屏，统一在 Feed/频道预览里过滤。
bool isImageOnlyDrama(Drama drama) {
  final text = '${drama.badge} ${drama.category} ${drama.tags.join(' ')}';
  return text.contains('图文帖子') || text.contains('图文');
}

/// 2026-12-31：抖音式首页 Feed（MVP）。
/// 首页 tab 改成竖滑全屏 Feed；原「发现」页通过左上角「发现频道」仍可进入。
/// 每个视频按需拉详情 + 创建现有 PlaybackHandle，复用现有播放内核；
/// 不替换现有详情播放器。
/// 从列表（分类预览/二级列表等）直接进入全屏 Feed 播放。
Future<void> openFeedPlayer(
  BuildContext context,
  LocalStore store,
  List<Drama> items,
  int index,
) async {
  if (items.isEmpty) return;
  final target = index.clamp(0, items.length - 1);
  // 带「直播中」角标的条目先问模块有没有可开的直播间；没有就保持原 Feed 逻辑。
  if (await openLiveRoomIfAvailable(context, items[target])) return;
  if (!context.mounted) return;
  await openPage<void>(
    context,
    (_) => HomeFeedPage(
      store: store,
      initialItems: List.of(items),
      initialIndex: target,
      showTopBar: false,
    ),
  );
}

class HomeFeedPage extends StatefulWidget {
  const HomeFeedPage({
    super.key,
    required this.store,
    this.initialItems,
    this.initialIndex = 0,
    this.showTopBar = true,
  });
  final LocalStore store;
  final List<Drama>? initialItems;
  final int initialIndex;
  final bool showTopBar;

  @override
  State<HomeFeedPage> createState() => _HomeFeedPageState();
}

class _HomeFeedPageState extends State<HomeFeedPage>
    with WidgetsBindingObserver {
  late final PageController _page;
  late AppRepository _repository;
  List<Drama>? _items;
  String _error = '';
  bool _loading = true;
  int _index = 0;
  bool _homeVisible = homeFeedTabActive.value;
  String _source = '';
  bool _started = false;
  int _generation = 0;
  int _pageNumber = 1;
  bool _hasMore = false;
  bool _loadingMore = false;
  bool _appVisible = true;
  String _filterSignature = '';
  FeedPlaybackPrefetch? _planPrefetch;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _source = widget.store.source;
    // 推入的 Feed（从分类/搜索点进来，showTopBar:false）不属于首页 tab，
    // 不能受 homeFeedTabActive=false 影响，否则从分类点视频会一直加载不出来。
    _homeVisible = widget.showTopBar ? homeFeedTabActive.value : true;
    homeFeedTabActive.addListener(_onHomeVisibility);
    PictureInPicture.instance.addListener(_onPipVisibility);
    if (widget.initialItems != null) {
      final original = widget.initialItems!;
      if (original.isEmpty) {
        _items = const [];
        _loading = false;
        _page = PageController();
        return;
      }
      final targetIndex = widget.initialIndex.clamp(0, original.length - 1);
      final filtered = [
        for (final drama in original)
          if (!isImageOnlyDrama(drama) &&
              !widget.store.isDramaBlockedByTags(drama))
            drama,
      ];
      _items = filtered;
      final foundTarget = filtered.indexWhere(
        (drama) =>
            drama.id == original[targetIndex].id &&
            drama.source == original[targetIndex].source,
      );
      _index = filtered.isEmpty
          ? 0
          : foundTarget >= 0
          ? foundTarget
          : targetIndex.clamp(0, filtered.length - 1);
      _loading = false;
    }
    // 从列表点进来时必须直接从 initialIndex 开始（之前 PageController 固定 0，
    // 导致点第 2 条却从第 1 条开始，且第 1 条 inactive 一直转圈）。
    _page = PageController(initialPage: _index);
  }

  void _onHomeVisibility() {
    if (!mounted || !widget.showTopBar) return;
    final visible = homeFeedTabActive.value;
    if (visible == _homeVisible) return;
    if (!visible) {
      unawaited(AppDevice.setPlayerOrientation(PlayerOrientation.portrait));
    }
    setState(() => _homeVisible = visible);
  }

  void _onPipVisibility() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = state == AppLifecycleState.resumed;
    if (visible == _appVisible || !mounted) return;
    setState(() => _appVisible = visible);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _filterSignature = widget.store.contentFilterSignature;
    feedPlaybackSettings.applyJson(widget.store.feedPlaybackSettings);
    // 首页 tab：设置「启动时静音」开启时每次启动默认静音；关闭则沿用上次
    // 保存的静音状态（没有保存过时不静音），不再写死每次启动静音。
    // 从分类/搜索等推入的 Feed 默认不静音。
    if (widget.showTopBar) {
      feedPlaybackSettings.muted = widget.store.homeFeedStartsMuted;
    } else {
      feedPlaybackSettings.muted = false;
    }
    _repository = AppScope.of(context).repository;
    _planPrefetch ??= FeedPlaybackPrefetch(_repository);
    widget.store.addListener(_onStore);
    if (_items == null) {
      unawaited(_load());
    } else {
      _preloadAround(_index);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.store.removeListener(_onStore);
    homeFeedTabActive.removeListener(_onHomeVisibility);
    PictureInPicture.instance.removeListener(_onPipVisibility);
    _planPrefetch?.dispose();
    _page.dispose();
    super.dispose();
  }

  void _onStore() {
    if (!mounted) return;
    final signature = widget.store.contentFilterSignature;
    if (signature != _filterSignature) {
      _filterSignature = signature;
      if (widget.initialItems == null) {
        unawaited(_load());
        return;
      }
      final filtered = [
        for (final drama in widget.initialItems!)
          if (!isImageOnlyDrama(drama) &&
              !widget.store.isDramaBlockedByTags(drama))
            drama,
      ];
      final current = _items != null && _index < _items!.length
          ? _items![_index]
          : null;
      var nextIndex = current == null
          ? 0
          : filtered.indexWhere(
              (drama) =>
                  drama.id == current.id && drama.source == current.source,
            );
      if (nextIndex < 0) nextIndex = 0;
      setState(() {
        _items = filtered;
        _index = filtered.isEmpty ? 0 : nextIndex.clamp(0, filtered.length - 1);
      });
      if (_page.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _page.hasClients) _page.jumpToPage(_index);
        });
      }
      return;
    }
    if (widget.initialItems == null &&
        widget.store.source.isNotEmpty &&
        widget.store.source != _source) {
      unawaited(_load());
      return;
    }
    setState(() {});
  }

  Future<void> _load() async {
    final source = widget.store.source;
    _source = source;
    final generation = ++_generation;
    if (_page.hasClients) _page.jumpToPage(0);
    // 跨源内存快照：切回刚看过的源先同步出画面，不等 cached/catalog。
    final snapshot = widget.initialItems == null
        ? homeFeedSnapshots.get(source)
        : null;
    final restored = snapshot == null
        ? null
        : [
            for (final drama in snapshot.items)
              if (!isImageOnlyDrama(drama) &&
                  !widget.store.isDramaBlockedByTags(drama))
                drama,
          ];
    final useSnapshot = restored != null && restored.isNotEmpty;
    setState(() {
      _loading = !useSnapshot;
      _error = '';
      _items = useSnapshot ? restored : null;
      _index = 0;
      _pageNumber = useSnapshot ? snapshot?.page ?? 1 : 1;
      _hasMore = useSnapshot ? snapshot?.hasMore ?? false : false;
      _loadingMore = false;
    });
    if (useSnapshot) _preloadAround(0);
    // 先用本地缓存秒开（有缓存时不再从空白转圈开始）。
    if (widget.initialItems == null) {
      try {
        final cached = await _repository.cached(source);
        if (!mounted || generation != _generation) return;
        final cachedItems = [
          for (final drama in cached.items)
            if (!isImageOnlyDrama(drama) &&
                !widget.store.isDramaBlockedByTags(drama))
              drama,
        ];
        if (cachedItems.isNotEmpty) {
          setState(() {
            _items = cachedItems;
            _loading = false;
            _pageNumber = cached.page > 0 ? cached.page : 1;
            _hasMore = true;
          });
          _preloadAround(0);
          homeFeedSnapshots.put(
            source,
            items: cachedItems,
            page: _pageNumber,
            hasMore: _hasMore,
          );
        }
      } catch (_) {}
    }
    try {
      final page = await _repository.catalog(source, page: 1);
      if (!mounted || generation != _generation) return;
      final pageItems = [
        for (final drama in page.items)
          if (!isImageOnlyDrama(drama) &&
              !widget.store.isDramaBlockedByTags(drama))
            drama,
      ];
      setState(() {
        _items = pageItems;
        _loading = false;
        _pageNumber = page.page > 0 ? page.page : 1;
        _hasMore = page.hasMore;
      });
      _preloadAround(0);
      homeFeedSnapshots.put(
        source,
        items: pageItems,
        page: _pageNumber,
        hasMore: _hasMore,
      );
    } catch (error) {
      if (!mounted || generation != _generation) return;
      if (_items == null || _items!.isEmpty) {
        setState(() {
          _error = '$error';
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (widget.initialItems != null ||
        _loading ||
        _loadingMore ||
        !_hasMore ||
        _items == null) {
      return;
    }
    final source = _source;
    final generation = _generation;
    final nextPage = _pageNumber + 1;
    _loadingMore = true;
    try {
      final page = await _repository.catalog(source, page: nextPage);
      if (!mounted || generation != _generation || source != _source) return;
      final existing = {
        for (final drama in _items ?? const <Drama>[])
          '${drama.source}:${drama.id}',
      };
      final fresh = <Drama>[];
      for (final drama in page.items) {
        if (isImageOnlyDrama(drama)) continue;
        if (widget.store.isDramaBlockedByTags(drama)) continue;
        if (existing.add('${drama.source}:${drama.id}')) fresh.add(drama);
      }
      setState(() {
        if (page.items.isEmpty) {
          _hasMore = false;
        } else {
          _pageNumber = page.page > 0 ? page.page : nextPage;
          _hasMore = page.hasMore;
          _items = [...?_items, ...fresh];
        }
        _loadingMore = false;
      });
      homeFeedSnapshots.put(
        source,
        items: _items ?? const [],
        page: _pageNumber,
        hasMore: _hasMore,
      );
      _preloadAround(_index);
    } catch (_) {
      _loadingMore = false;
    }
  }

  /// 当前的下一条提前拉详情（让下一滑尽快进入播放）。
  void _preloadAround(int index) {
    final items = _items;
    if (items == null) return;
    // 当前条 + 下一条预取（3 条详情并发会拖慢整体，不再预取下下条）。
    for (final next in [index, index + 1]) {
      if (next < 0 || next >= items.length) continue;
      final drama = items[next];
      unawaited(
        _feedDetail(
          _repository,
          drama,
        ).then<void>((_) {}, onError: (Object _) {}),
      );
    }
    if (widget.initialItems == null &&
        _hasMore &&
        !_loadingMore &&
        index >= items.length - 3) {
      unawaited(_loadMore());
    }
  }

  /// 当前视频出画后，提前解析下一条视频首集的播放计划。
  /// 只 resolve，不抢当前视频带宽；划过去时 PlaybackSession 直接用这个 plan。
  void _warmNextPlayback(int index) {
    final items = _items;
    final prefetch = _planPrefetch;
    if (items == null || prefetch == null || index + 1 >= items.length) return;
    final drama = items[index + 1];
    unawaited(
      _feedDetail(_repository, drama).then<void>(
        (detail) {
          if (!mounted || _index != index || detail.episodes.isEmpty) return;
          final preferred = widget.store.playbackPreferences.quality;
          prefetch.prefetch(
            drama,
            detail.episodes.first,
            quality: preferred == 0 ? 1080 : preferred,
          );
        },
        onError: (Object _) {},
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final top = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error.isNotEmpty
                ? _FeedMessage(
                    message: _error,
                    action: tr('重试'),
                    onAction: _load,
                  )
                : items == null || items.isEmpty
                ? _FeedMessage(
                    message: tr('这个站源还没有可播放的内容'),
                    action: tr('刷新'),
                    onAction: _load,
                  )
                : PageView.builder(
                    key: const ValueKey('home-feed-pages'),
                    controller: _page,
                    scrollDirection: Axis.vertical,
                    // 竖向滑动由当前页处理：划切集开且有下一集→切集；否则切下一个视频。
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: items.length,
                    onPageChanged: (index) {
                      _index = index;
                      _preloadAround(index);
                      setState(() {});
                    },
                    itemBuilder: (context, index) => _FeedVideoPage(
                      key: ValueKey(
                        'home-feed-${items[index].source}-${items[index].id}',
                      ),
                      drama: items[index],
                      store: widget.store,
                      active: index == _index && _homeVisible && _appVisible,
                      playlist: items,
                      playlistIndex: index,
                      defaultMuted: widget.showTopBar,
                      onNextVideo: () {
                        if (index + 1 < items.length) {
                          unawaited(
                            _page.animateToPage(
                              index + 1,
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeOutCubic,
                            ),
                          );
                        } else if (_hasMore) {
                          unawaited(_loadMore());
                        }
                      },
                      onPreviousVideo: () {
                        if (index > 0) {
                          unawaited(
                            _page.animateToPage(
                              index - 1,
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeOutCubic,
                            ),
                          );
                        }
                      },
                      planPrefetch: _planPrefetch,
                      onPlaybackReady: () => _warmNextPlayback(index),
                    ),
                  ),
          ),
          if (!widget.showTopBar)
            Positioned(
              left: 10,
              top: top + 8,
              child: _FeedRoundButton(
                key: const ValueKey('feed-back'),
                icon: Icons.arrow_back_ios_new_rounded,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ),
        ],
      ),
    );
  }
}

class _FeedMessage extends StatelessWidget {
  const _FeedMessage({
    required this.message,
    required this.action,
    required this.onAction,
  });
  final String message;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 14),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: onAction, child: Text(action)),
        ],
      ),
    ),
  );
}

class _FeedRoundButton extends StatelessWidget {
  const _FeedRoundButton({super.key, required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.black.withValues(alpha: 0.38),
    shape: const CircleBorder(),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: SizedBox(
        width: 40,
        height: 40,
        child: Icon(icon, size: 20, color: Colors.white),
      ),
    ),
  );
}

class _FeedVideoPage extends StatefulWidget {
  const _FeedVideoPage({
    super.key,
    required this.drama,
    required this.store,
    required this.active,
    required this.playlist,
    required this.playlistIndex,
    required this.defaultMuted,
    required this.onNextVideo,
    required this.onPreviousVideo,
    this.planPrefetch,
    this.onPlaybackReady,
  });
  final Drama drama;
  final LocalStore store;
  final bool active;
  final List<Drama> playlist;
  final int playlistIndex;
  final bool defaultMuted;
  final VoidCallback onNextVideo;
  final VoidCallback onPreviousVideo;
  final FeedPlaybackPrefetch? planPrefetch;
  final VoidCallback? onPlaybackReady;

  @override
  State<_FeedVideoPage> createState() => _FeedVideoPageState();
}

class _FeedVideoPageState extends State<_FeedVideoPage> {
  PlaybackHandle? _handle;
  final _settings = feedPlaybackSettings;
  bool _loading = false;
  bool _started = false;
  bool _locked = false;
  bool _minimalChrome = false;
  Timer? _autoHideTimer;
  String _continuousAdvancedKey = '';
  double? _seekPreview;
  double _horizontalSeekStart = 0;
  double _horizontalSeekDx = 0;
  String _error = '';
  bool _boostHolding = false;
  bool _warmNotified = false;

  /// 首页 Feed 的底栏由 AppShell 持有：把当前控件显隐传给壳层，让底部
  /// Dock 和选集/进度条/标签等一起 3 秒隐藏、点屏幕一起切换。
  /// 只有首页 tab 的 Feed（defaultMuted == showTopBar）才驱动；从分类/
  /// 搜索推入的 Feed 不影响底栏。
  void _publishHomeChrome({bool? hidden}) {
    if (!widget.defaultMuted || !widget.active) return;
    homeFeedChromeHidden.value = hidden ?? _minimalChrome;
  }

  void _openTag(String tag) {
    final source =
        widget.store.sources
            .where((site) => site.id == widget.drama.source)
            .firstOrNull ??
        SourceSite.byId(widget.drama.source);
    unawaited(
      openSearch(
        context,
        widget.store,
        source,
        query: tag,
        currentSourceOnly: true,
      ),
    );
  }

  Future<void> _blockTag(String tag) async {
    final cleaned = tag.trim();
    if (cleaned.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('屏蔽标签「{0}」？', [cleaned])),
        content: Text(tr('含这个标签的内容会在浏览列表里隐藏，不会删除收藏和观看记录。可在 设置→播放→内容屏蔽 里恢复。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('屏蔽')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final current = widget.store.blockedTags;
    final exists = current.any(
      (item) => item.toLowerCase() == cleaned.toLowerCase(),
    );
    if (!exists) {
      await widget.store.setBlockedTags([...current, cleaned]);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(tr('已屏蔽标签「{0}」', [cleaned]))));
  }

  // 首页 Feed 的长按倍速：长按画面（不是标签胶囊）临时提速，松开恢复。
  // 标签自己的长按由子级 _FeedTag 的 GestureDetector 优先接收，仍然只
  // 用于「长按屏蔽标签」，两种手势互不抢占。
  void _boostPressStart(LongPressStartDetails details) {
    final session = _handle?.session;
    if (_locked ||
        session == null ||
        session.loading ||
        session.error != null ||
        session.paused ||
        _boostHolding) {
      return;
    }
    unawaited(HapticFeedback.selectionClick());
    session.holdBoost();
    setState(() => _boostHolding = true);
  }

  void _boostPressEnd() {
    if (!_boostHolding) return;
    _handle?.session.endBoost();
    if (mounted) {
      setState(() => _boostHolding = false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.active && !_started) {
      _started = true;
      unawaited(_load());
    }
    if (widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active) _publishHomeChrome();
      });
    }
  }

  @override
  void didUpdateWidget(covariant _FeedVideoPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    final handle = _handle;
    if (handle != null) {
      if (widget.active) {
        handle.session.setPlaying(true);
        // 某些机型切回 tab 后第一下 setPlaying 可能被随后到达的 sync 盖掉；
        // 250ms 后再确认一次（仍未离开本页才播）。
        Future<void>.delayed(const Duration(milliseconds: 250), () {
          if (mounted && widget.active && _handle != null) {
            _handle!.session.setPlaying(true);
          }
        });
        PictureInPicture.instance.onAction = _pipAction;
        _syncPip();
      } else {
        handle.session.pause();
      }
    } else if (widget.active) {
      unawaited(_load());
    }
    if (widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active) _publishHomeChrome();
      });
    }
  }

  @override
  void deactivate() {
    // 返回/被移出时立刻停，不等异步 dispose 清理完成。
    _handle?.session.pause();
    super.deactivate();
  }

  @override
  void dispose() {
    _autoHideTimer?.cancel();
    _detach();
    super.dispose();
  }

  void _toggleChrome() {
    final next = !_minimalChrome;
    _autoHideTimer?.cancel();
    _autoHideTimer = null;
    setState(() => _minimalChrome = next);
    _publishHomeChrome(hidden: next);
    if (!next) _scheduleAutoHide();
  }

  void _scheduleAutoHide() {
    _autoHideTimer?.cancel();
    _autoHideTimer = null;
    final value = widget.store.autoHideControls;
    if (value == 'off' || _minimalChrome) return;
    final seconds = int.tryParse(value) ?? 3;
    _autoHideTimer = Timer(Duration(seconds: seconds), () {
      _autoHideTimer = null;
      if (!mounted || !widget.active || _minimalChrome) return;
      if (widget.store.autoHideControls == 'off') return;
      if (_handle == null || _handle!.session.paused) return;
      setState(() => _minimalChrome = true);
      _publishHomeChrome(hidden: true);
    });
  }

  void _detach() {
    _autoHideTimer?.cancel();
    _autoHideTimer = null;
    final handle = _handle;
    _handle = null;
    if (handle == null) return;
    handle.session.removeListener(_changed);
    // dispose 是异步收尾（等 resolve/operations）；先立刻静音暂停，避免返回后还响。
    handle.session.pause();
    // 清掉 PiP 的 autoEnter 状态，返回/离开 Feed 时不要自动弹小窗。
    if (!PictureInPicture.instance.systemWindowActive) {
      PictureInPicture.instance.clear();
    }
    handle.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    _syncPip();
    final handle = _handle;
    if (!_warmNotified &&
        widget.active &&
        handle != null &&
        handle.session.ready) {
      _warmNotified = true;
      widget.onPlaybackReady?.call();
    }
    if (_autoHideTimer == null &&
        !_minimalChrome &&
        widget.active &&
        handle != null &&
        !handle.session.paused &&
        widget.store.autoHideControls != 'off') {
      _scheduleAutoHide();
    }
    if (handle == null ||
        !widget.active ||
        _settings.autoplay != '连续播放' ||
        _settings.sleep != '关') {
      return;
    }
    final session = handle.session;
    if (session.player.state.completed &&
        session.index >= session.detail.episodes.length - 1) {
      final key = '${session.detail.drama.id}:${session.index}';
      if (_continuousAdvancedKey == key) return;
      _continuousAdvancedKey = key;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active) widget.onNextVideo();
      });
    }
  }

  void _applyAutoplay() {
    final handle = _handle;
    if (handle == null || _settings.sleep != '关') return;
    final session = handle.session;
    if (_settings.autoplay == '播完暂停') {
      if (!session.sleepAtEpisodeEnd) {
        session.setSleepTimer(episodeEnd: true);
      }
    } else if (session.sleepAtEpisodeEnd) {
      // 休眠定时被本设置占用过；切回「仅同剧 / 连续播放」时清掉它。
      session.setSleepTimer();
    }
  }

  void _syncPip() {
    final handle = _handle;
    if (handle == null) return;
    final session = handle.session;
    PictureInPicture.instance.update(
      aspectRatio: session.aspectRatio,
      playing: !session.paused && session.player.state.playing,
      hasPrevious: session.hasPrevious,
      hasNext: session.hasNext,
      autoEnter: false,
    );
  }

  void _pipAction(String action) {
    if (!mounted) return;
    final handle = _handle;
    if (handle == null) return;
    final session = handle.session;
    switch (action) {
      case 'play':
        session.setPlaying(true);
      case 'pause':
        session.setPlaying(false);
      case 'toggle':
        session.togglePlayback();
      case 'previous':
        unawaited(session.previous());
      case 'next':
        unawaited(session.next());
    }
  }

  void _toggleMute() {
    final handle = _handle;
    if (handle == null) return;
    final volume = handle.session.toggleMute();
    if (!mounted) return;
    setState(() => _settings.muted = volume == 0);
    unawaited(widget.store.setFeedPlaybackSettings(_settings.toJson()));
  }

  void _toggleSwipeEpisode() {
    setState(() => _settings.swipeEpisode = !_settings.swipeEpisode);
    unawaited(widget.store.setFeedPlaybackSettings(_settings.toJson()));
  }

  Future<void> _load() async {
    if (_loading || _handle != null) return;
    setState(() {
      _loading = true;
      _error = '';
    });
    final repository = AppScope.of(context).repository;
    try {
      final detail = await _feedDetail(repository, widget.drama);
      if (!mounted) return;
      if (detail.episodes.isEmpty) {
        setState(() {
          _loading = false;
          _error = tr('没有可播放的选集');
        });
        return;
      }
      final preferred = widget.store.playbackPreferences.quality;
      final warm = await widget.planPrefetch?.take(
        widget.drama,
        detail.episodes.first,
        quality: preferred == 0 ? 1080 : preferred,
      );
      if (!mounted) {
        if (warm != null) {
          unawaited(
            repository.release(warm.session).catchError((Object _) {}),
          );
        }
        return;
      }
      // 用户要求：Feed 不记进度，自动重头开始（第 1 集 0 秒）。
      const index = 0;
      const position = 0.0;
      final handle = PlaybackHandle(
        repository: repository,
        store: widget.store,
        detail: detail,
        index: index,
        position: position,
        autoplay: widget.active,
        preopen: true,
        preResolvedPlan: warm,
      );
      handle.session.addListener(_changed);
      handle.session.setForeground(true);
      handle.session.setDocked(false);
      if (handle.session.danmakuEnabled != _settings.danmaku) {
        unawaited(handle.session.toggleDanmaku());
      }
      // X 默认静音（muted 默认 true，按钮显示「取消静音」并高亮）。
      if (_settings.muted && handle.session.player.state.volume > 0) {
        handle.session.toggleMute();
      }
      if (widget.active) {
        handle.session.setPlaying(true);
      } else {
        handle.session.pause();
      }
      setState(() {
        _handle = handle;
        _loading = false;
      });
      _applyAutoplay();
      if (widget.active) {
        PictureInPicture.instance.onAction = _pipAction;
        _syncPip();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _openSettings() async {
    final handle = _handle;
    if (handle == null) return;
    final result = await showFeedPlaybackSettings(
      context,
      session: handle.session,
      settings: _settings,
    );
    if (!mounted) return;
    unawaited(
      widget.store.setFeedPlaybackSettings(feedPlaybackSettings.toJson()),
    );
    if (result == 'episodes') await _openEpisodes();
    if (result == 'lock' && mounted) {
      setState(() => _locked = true);
    }
    if (mounted) setState(() {});
    if (mounted) _applyAutoplay();
    if (result == 'pip' && mounted) {
      final pip = PictureInPicture.instance;
      if (!pip.available) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(tr('当前设备不支持小窗播放'))));
      } else {
        try {
          _syncPip();
          await pip.enter(
            handle.session.aspectRatio,
            frame: widget.store.miniWindow,
          );
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.maybeOf(
              context,
            )?.showSnackBar(SnackBar(content: Text(tr('小窗播放打开失败'))));
          }
        }
      }
    }
    if (result == 'cast' && mounted) {
      unawaited(startCast(context, handle.session));
    }
  }

  Future<void> _openFullscreen() async {
    if (_handle == null) return;
    // 竖向 <-> 横屏就地切换，不再推新页面：不重建 PlaybackHandle、不重新加载播放器。
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    await AppDevice.setPlayerOrientation(
      isLandscape
          ? PlayerOrientation.portrait
          : PlayerOrientation.lockedLandscape,
    );
  }

  void _retryPlayback() {
    final handle = _handle;
    if (handle == null) return;
    final session = handle.session;
    unawaited(session.play(session.index, position: session.currentPosition));
  }

  Future<void> _openEpisodes() async {
    final handle = _handle;
    if (handle == null) return;
    final session = handle.session;
    final episodes = session.detail.episodes;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF181818),
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.72,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('选集 · 第 {0} 集/共 {1} 集', [
                          episodes[session.index].number,
                          episodes.length,
                        ]),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(sheet),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: episodes.length,
                  itemBuilder: (context, index) => ListTile(
                    key: ValueKey('feed-episode-$index'),
                    selected: index == session.index,
                    title: Text(
                      episodes[index].title,
                      style: const TextStyle(color: Colors.white),
                    ),
                    selectedColor: const Color(0xFFC9332B),
                    trailing: index == session.index
                        ? const Icon(Icons.equalizer_rounded)
                        : null,
                    onTap: () {
                      Navigator.pop(sheet);
                      unawaited(session.play(index));
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final handle = _handle;
    if (handle == null) {
      return Center(
        child: _error.isNotEmpty
            ? _FeedMessage(message: _error, action: tr('重试'), onAction: _load)
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.6,
                        color: Colors.white70,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      widget.drama.title,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('正在加载选集…'),
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
      );
    }
    final session = handle.session;
    final drama = session.detail.drama;
    final episodes = session.detail.episodes;
    final duration = session.player.state.duration.inMilliseconds / 1000;
    final progress = duration <= 0
        ? 0.0
        : (session.currentPosition / duration).clamp(0.0, 1.0);
    final shownProgress = _seekPreview ?? progress;
    final starred = widget.store.isStarred(drama.id);
    final followed = widget.store.isFavorite(drama.id);
    // 底部给系统手势/导航条留出空间：之前 immersive 时 padding 为 0，控件被裁掉。
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    // Scaffold 已把 4-tab Dock 的整个外框（含 DockGlass.bleed 阴影区 28）算进
    // MediaQuery.padding.bottom；首页底栏可见高度是 58+10，控件下缘只留 10，
    // 不要留出阴影区那 28，否则首页控件和 Dock 之间会空出一大条黑。
    final onHomePhone =
        widget.defaultMuted &&
        AppScope.formFactorOf(context) == FormFactor.phone;
    final bottom = onHomePhone
        ? bottomInset - DockGlass.bleed + 10
        : (bottomInset < 18 ? 22.0 : bottomInset + 6);
    // 系统画中画：只画精简小窗，不把整页竖屏控件挤进小窗。
    // 大播放三角、标题/标签、进度条、选集与当前音量/画质，像 HGhubX 的小窗。
    if (PictureInPicture.instance.active) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: session.togglePlayback,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: PlayerVideo(handle: handle, player: session.player),
            ),
            if (session.paused)
              const Center(
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 54,
                  color: Colors.white70,
                ),
              ),
            Positioned(
              left: 12,
              right: 12,
              top: 10,
              child: Text(
                drama.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  shadows: [Shadow(color: Colors.black87, blurRadius: 6)],
                ),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 8,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (drama.tags.isNotEmpty)
                    Text(
                      drama.tags.take(3).map((tag) => '#$tag').join(' '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 10.5,
                        shadows: [Shadow(color: Colors.black87, blurRadius: 4)],
                      ),
                    ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: shownProgress.clamp(0.0, 1.0),
                      minHeight: 2,
                      backgroundColor: Colors.white24,
                      valueColor: const AlwaysStoppedAnimation(
                        Color(0xFFC9332B),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('选集 · 第 {0} 集/共 {1} 集', [
                            episodes[session.index].number,
                            episodes.length,
                          ]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(
                        _settings.muted
                            ? Icons.volume_off_rounded
                            : Icons.volume_up_rounded,
                        size: 15,
                        color: Colors.white70,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _settings.quality,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 10.5,
                        ),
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
    return PopScope(
      canPop: MediaQuery.orientationOf(context) != Orientation.landscape,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          unawaited(AppDevice.setPlayerOrientation(PlayerOrientation.portrait));
          _handle?.session.pause();
          if (!PictureInPicture.instance.systemWindowActive) {
            PictureInPicture.instance.clear();
          }
        } else if (MediaQuery.orientationOf(context) == Orientation.landscape) {
          // 横屏时返回先回竖屏，不退出到分类。
          unawaited(AppDevice.setPlayerOrientation(PlayerOrientation.portrait));
        }
      },
      child: Column(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleChrome,
              onDoubleTap: session.togglePlayback,
              onLongPressStart: _boostPressStart,
              onLongPressEnd: (_) => _boostPressEnd(),
              onLongPressCancel: _boostPressEnd,
              onHorizontalDragStart: (details) {
                if (session.loading || session.error != null) return;
                _horizontalSeekStart = session.currentPosition;
                _horizontalSeekDx = 0;
              },
              onHorizontalDragUpdate: (details) {
                if (session.loading || session.error != null) return;
                final total =
                    session.player.state.duration.inMilliseconds / 1000;
                if (total <= 0) return;
                _horizontalSeekDx += details.primaryDelta ?? 0;
                final width = MediaQuery.sizeOf(context).width;
                final target =
                    (_horizontalSeekStart + _horizontalSeekDx / width * total)
                        .clamp(0.0, total);
                setState(() => _seekPreview = (target / total).clamp(0.0, 1.0));
              },
              onHorizontalDragEnd: (_) {
                final preview = _seekPreview;
                if (preview == null) return;
                final total =
                    session.player.state.duration.inMilliseconds / 1000;
                setState(() => _seekPreview = null);
                if (total <= 0) return;
                unawaited(
                  session.seekTo(
                    Duration(milliseconds: (preview * total * 1000).round()),
                  ),
                );
              },
              onHorizontalDragCancel: () {
                if (_seekPreview != null) setState(() => _seekPreview = null);
              },
              onVerticalDragEnd: (details) {
                final velocity = details.primaryVelocity ?? 0;
                if (velocity.abs() < 220) return;
                if (velocity < 0) {
                  // 手指往上：先看划切集（默认开）。
                  if (_settings.swipeEpisode &&
                      session.index + 1 < episodes.length) {
                    unawaited(session.play(session.index + 1));
                  } else {
                    widget.onNextVideo();
                  }
                } else {
                  if (_settings.swipeEpisode && session.index > 0) {
                    unawaited(session.play(session.index - 1));
                  } else {
                    widget.onPreviousVideo();
                  }
                }
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: PlayerVideo(handle: handle, player: session.player),
                  ),
                  if (widget.store.ambientGlow)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              center: const Alignment(0, 1.25),
                              radius: 1.05,
                              colors: [
                                Theme.of(
                                  context,
                                ).colorScheme.primary.withValues(alpha: 0.34),
                                Theme.of(
                                  context,
                                ).colorScheme.primary.withValues(alpha: 0.0),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (session.boosting)
                    Positioned(
                      top: MediaQuery.paddingOf(context).top + 76,
                      left: 16,
                      right: 16,
                      child: IgnorePointer(
                        child: Center(
                          child: Container(
                            key: const ValueKey('feed-boost-badge'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: .62),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: .16),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.fast_forward_rounded,
                                  size: 16,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  tr('{0} 播放中 · 松开结束', [
                                    session
                                        .store
                                        .playbackPreferences
                                        .boostLabel,
                                  ]),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (session.paused &&
                      !session.loading &&
                      session.error == null)
                    const Center(
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 76,
                        color: Colors.white70,
                      ),
                    ),
                  if (!_minimalChrome)
                    Positioned(
                      right: 14,
                      top: MediaQuery.paddingOf(context).top + 10,
                      child: _FeedTag(
                        text: _settings.quality,
                        opacity: widget.store.playbackOverlayOpacity,
                      ),
                    ),
                  if (widget.store.showPlaybackInfo && !_minimalChrome)
                    Positioned(
                      left: 14,
                      top: MediaQuery.paddingOf(context).top + 10,
                      child: _FeedTag(
                        key: const ValueKey('feed-playback-info'),
                        text:
                            '${session.qualityLabel} · ${session.routeIndex + 1}/${session.routeCount} · ${session.speed}× · ${session.local ? tr('本地') : tr('在线')}',
                        opacity: widget.store.playbackOverlayOpacity,
                      ),
                    ),
                  if (!_minimalChrome)
                    Positioned(
                      right: 8,
                      bottom: bottom + 82,
                      child: Column(
                        children: [
                          if (widget.store.feedButtonVisible('favorite'))
                            _FeedAction(
                              key: const ValueKey('feed-favorite'),
                              icon: starred
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              label: starred ? tr('已收藏') : tr('收藏'),
                              active: starred,
                              onTap: () async {
                                await widget.store.toggleStarred(drama);
                                if (mounted) setState(() {});
                              },
                            ),
                          const SizedBox(height: 16),
                          if (widget.store.feedButtonVisible('follow'))
                            _FeedAction(
                              key: const ValueKey('feed-follow'),
                              icon: followed
                                  ? Icons.bookmark_add_rounded
                                  : Icons.bookmark_add_outlined,
                              label: followed ? tr('已追剧') : tr('追剧'),
                              active: followed,
                              onTap: () async {
                                await widget.store.toggleFavorite(drama);
                                if (mounted) setState(() {});
                              },
                            ),
                          const SizedBox(height: 16),
                          _FeedAction(
                            key: const ValueKey('feed-more'),
                            icon: Icons.more_horiz_rounded,
                            label: tr('更多'),
                            onTap: () => unawaited(_openSettings()),
                          ),
                        ],
                      ),
                    ),
                  if (!_minimalChrome)
                    Positioned(
                      left: 16,
                      right: 82,
                      bottom: bottom + 70,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            drama.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              height: 1.3,
                              fontWeight: FontWeight.w800,
                              shadows: [
                                Shadow(color: Colors.black54, blurRadius: 6),
                              ],
                            ),
                          ),
                          if (drama.tags.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            // HGhubX feed 的 CurrentVideoTags：标签是一颗颗小胶囊，
                            // 不是一整行 #标签文字。只显示（用户没要求点赞/评论等）。
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final tag
                                    in drama.tags
                                        .take(4)
                                        .map((tag) => tag.trim())
                                        .where((tag) => tag.isNotEmpty))
                                  _FeedTag(
                                    text: '#$tag',
                                    onTap: () => _openTag(tag),
                                    onLongPress: () => _blockTag(tag),
                                    opacity:
                                        widget.store.playbackOverlayOpacity,
                                  ),
                              ],
                            ),
                            if (!widget.store.feedTagHintDismissed) ...[
                              const SizedBox(height: 4),
                              _FeedTagHint(
                                onDismiss: () async {
                                  await widget.store.setFeedTagHintDismissed(
                                    true,
                                  );
                                  if (mounted) setState(() {});
                                },
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  if (!_minimalChrome)
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: bottom,
                      child: Row(
                        children: [
                          if (widget.store.feedButtonVisible('episodes'))
                            Expanded(
                              child: Material(
                                color: Colors.white.withValues(alpha: 0.12),
                                shape: const StadiumBorder(),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  key: ValueKey('feed-episodes-${drama.id}'),
                                  onTap: _openEpisodes,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.format_list_numbered_rounded,
                                          size: 19,
                                          color: Colors.white,
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: Text(
                                            tr('选集 · 第 {0} 集/共 {1} 集', [
                                              episodes[session.index].number,
                                              episodes.length,
                                            ]),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        const Icon(
                                          Icons.expand_less_rounded,
                                          size: 19,
                                          color: Colors.white70,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          const SizedBox(width: 8),
                          if (widget.store.feedButtonVisible('mute'))
                            _FeedControlButton(
                              key: const ValueKey('feed-mute-control'),
                              icon: _settings.muted
                                  ? Icons.volume_off_rounded
                                  : Icons.volume_up_rounded,
                              active: _settings.muted,
                              onTap: _toggleMute,
                            ),
                          const SizedBox(width: 8),
                          if (widget.store.feedButtonVisible('swipe'))
                            _FeedControlButton(
                              key: const ValueKey('feed-swipe-control'),
                              icon: Icons.swap_vert_rounded,
                              active: _settings.swipeEpisode,
                              onTap: _toggleSwipeEpisode,
                            ),
                          const SizedBox(width: 8),
                          if (widget.store.feedButtonVisible('fullscreen'))
                            _FeedControlButton(
                              key: const ValueKey('feed-fullscreen-control'),
                              icon: Icons.fullscreen_rounded,
                              active: false,
                              onTap: () => unawaited(_openFullscreen()),
                            ),
                        ],
                      ),
                    ),
                  if (!_minimalChrome)
                    Positioned(
                      left: 4,
                      right: 4,
                      bottom: bottom + 36,
                      child: SizedBox(
                        height: 32,
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 2,
                            activeTrackColor: const Color(0xFFC9332B),
                            inactiveTrackColor: Colors.white24,
                            thumbColor: Colors.white,
                            overlayColor: Colors.white12,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 5,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 14,
                            ),
                          ),
                          child: Slider(
                            key: ValueKey('feed-progress-slider'),
                            value: shownProgress.clamp(0.0, 1.0),
                            onChanged: duration <= 0
                                ? null
                                : (value) =>
                                      setState(() => _seekPreview = value),
                            onChangeEnd: duration <= 0
                                ? null
                                : (value) {
                                    unawaited(
                                      session.seekTo(
                                        Duration(
                                          milliseconds:
                                              (value * duration * 1000).round(),
                                        ),
                                      ),
                                    );
                                    setState(() => _seekPreview = null);
                                  },
                          ),
                        ),
                      ),
                    ),
                  if (_minimalChrome &&
                      !_locked &&
                      !session.loading &&
                      session.error == null)
                    Positioned(
                      right: 8,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: _FeedControlButton(
                          key: const ValueKey('feed-minimal-lock'),
                          icon: Icons.lock_outline_rounded,
                          active: false,
                          onTap: () => setState(() => _locked = true),
                        ),
                      ),
                    ),
                  if (session.loading || session.error != null)
                    Positioned.fill(
                      child: ColoredBox(
                        color: Colors.black54,
                        child: Center(
                          child: session.error != null
                              ? Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 28,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        tr('播放失败：{0}', [session.error!]),
                                        textAlign: TextAlign.center,
                                        maxLines: 4,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 13,
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      FilledButton(
                                        key: const ValueKey(
                                          'feed-playback-retry',
                                        ),
                                        onPressed: _retryPlayback,
                                        child: Text(tr('重试')),
                                      ),
                                      TextButton(
                                        key: const ValueKey(
                                          'feed-open-old-player',
                                        ),
                                        onPressed: () => unawaited(
                                          openDramaDetail(
                                            context,
                                            widget.store,
                                            widget.drama,
                                            autoplay: true,
                                          ),
                                        ),
                                        child: Text(tr('用原播放器打开')),
                                      ),
                                    ],
                                  ),
                                )
                              : Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const SizedBox(
                                      width: 30,
                                      height: 30,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.6,
                                        color: Colors.white70,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      tr('正在加载播放地址…'),
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  if (_locked)
                    Positioned.fill(
                      child: GestureDetector(
                        key: const ValueKey('feed-locked-overlay'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _locked = false),
                        child: ColoredBox(
                          color: Colors.black45,
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.lock_rounded,
                                  color: Colors.white,
                                  size: 38,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  tr('屏幕已锁定 · 点击解锁'),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// HGhubX 的 MobileTagHint：标签下方的提示字（可点「不再显示」永久关闭）。
/// 文案、字号、颜色、阴影、下划线都照 HGhubX `current-video-tags-hint`。
class _FeedTagHint extends StatelessWidget {
  const _FeedTagHint({required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final shadow = Shadow(
      color: Colors.black.withValues(alpha: .72),
      blurRadius: 8,
    );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 2,
      children: [
        Text(
          tr('点按查看同类 · 长按屏蔽'),
          style: TextStyle(
            color: Colors.white.withValues(alpha: .68),
            fontSize: 11,
            height: 1.4,
            shadows: [shadow],
          ),
        ),
        Semantics(
          button: true,
          label: tr('不再显示'),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onDismiss,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                tr('不再显示'),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: .82),
                  fontSize: 11,
                  height: 1.4,
                  decoration: TextDecoration.underline,
                  decorationColor: Colors.white.withValues(alpha: .82),
                  shadows: [shadow],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _FeedTag extends StatelessWidget {
  const _FeedTag({
    super.key,
    required this.text,
    this.onTap,
    this.onLongPress,
    this.opacity = 1,
  });
  final String text;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double opacity;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: opacity,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ),
  );
}

class _FeedControlButton extends StatelessWidget {
  const _FeedControlButton({
    super.key,
    required this.icon,
    required this.active,
    required this.onTap,
  });
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white.withValues(alpha: 0.12),
    shape: CircleBorder(
      side: BorderSide(
        color: active ? const Color(0xFFE9A23B) : Colors.transparent,
      ),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: SizedBox(
        width: 38,
        height: 38,
        child: Icon(
          icon,
          size: 18,
          color: active ? const Color(0xFFE9A23B) : Colors.white,
        ),
      ),
    ),
  );
}

class _FeedAction extends StatelessWidget {
  const _FeedAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: Semantics(
      button: true,
      label: label,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Icon(
              icon,
              size: 30,
              color: active ? const Color(0xFFF3B94D) : Colors.white,
              shadows: const [Shadow(color: Colors.black54, blurRadius: 6)],
            ),
          ),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11.5,
              shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
            ),
          ),
        ],
      ),
    ),
  );
}
