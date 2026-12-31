import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../app_scope.dart';
import '../explore/explore_page.dart';
import '../explore/source_actions.dart';
import '../player/playback_handle.dart';
import '../player/player_video.dart';
import '../shell/app_shell.dart';
import 'playback_settings_panel.dart';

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
) {
  if (items.isEmpty) return Future.value();
  return openPage<void>(
    context,
    (_) => HomeFeedPage(
      store: store,
      initialItems: List.of(items),
      initialIndex: index.clamp(0, items.length - 1),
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

class _HomeFeedPageState extends State<HomeFeedPage> {
  final _page = PageController();
  late AppRepository _repository;
  List<Drama>? _items;
  String _error = '';
  bool _loading = true;
  int _index = 0;
  String _source = '';
  bool _started = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _source = widget.store.source;
    if (widget.initialItems != null) {
      _items = widget.initialItems;
      _index = widget.initialIndex.clamp(0, widget.initialItems!.length - 1);
      _loading = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    feedPlaybackSettings.applyJson(widget.store.feedPlaybackSettings);
    _repository = AppScope.of(context).repository;
    widget.store.addListener(_onStore);
    if (_items == null) {
      unawaited(_load());
    } else {
      _preloadAround(_index);
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    _page.dispose();
    super.dispose();
  }

  void _onStore() {
    if (!mounted) return;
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
    setState(() {
      _loading = true;
      _error = '';
      _items = null;
      _index = 0;
    });
    try {
      final page = await _repository.catalog(source, page: 1);
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = page.items;
        _loading = false;
      });
      if (_page.hasClients) _page.jumpToPage(0);
      _preloadAround(0);
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  /// 当前的下一条提前拉详情（让下一滑尽快进入播放）。
  void _preloadAround(int index) {
    final items = _items;
    if (items == null) return;
    for (final next in [index + 1, index + 2]) {
      if (next < 0 || next >= items.length) continue;
      final drama = items[next];
      unawaited(
        _repository.detail(drama).then<void>((_) {}, onError: (Object _) {}),
      );
    }
  }

  Future<void> _openDiscover() =>
      openPage<void>(context, (_) => ExplorePage(store: widget.store));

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
                      active: index == _index,
                      onNextVideo: () {
                        if (index + 1 < items.length) {
                          unawaited(
                            _page.animateToPage(
                              index + 1,
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeOutCubic,
                            ),
                          );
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
                    ),
                  ),
          ),
          Positioned(
            left: 10,
            right: 10,
            top: top + 8,
            child: Row(
              children: [
                if (widget.showTopBar)
                  _FeedChromeButton(
                    key: const ValueKey('home-open-discover'),
                    icon: Icons.explore_outlined,
                    label: tr('发现频道'),
                    onTap: _openDiscover,
                  )
                else
                  _FeedRoundButton(
                    key: const ValueKey('feed-back'),
                    icon: Icons.arrow_back_ios_new_rounded,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                const Spacer(),
                _FeedChromeButton(
                  key: const ValueKey('home-source-pill'),
                  icon: Icons.layers_outlined,
                  label: widget.store.sourceLabel(widget.store.source),
                  onTap: () async {
                    await pickSource(context, widget.store);
                  },
                ),
                const SizedBox(width: 6),
                _FeedRoundButton(
                  key: const ValueKey('home-feed-refresh'),
                  icon: Icons.refresh_rounded,
                  onTap: _load,
                ),
              ],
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

class _FeedChromeButton extends StatelessWidget {
  const _FeedChromeButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.black.withValues(alpha: 0.38),
    shape: const StadiumBorder(),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: Colors.white),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 110),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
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
    required this.onNextVideo,
    required this.onPreviousVideo,
  });
  final Drama drama;
  final LocalStore store;
  final bool active;
  final VoidCallback onNextVideo;
  final VoidCallback onPreviousVideo;

  @override
  State<_FeedVideoPage> createState() => _FeedVideoPageState();
}

class _FeedVideoPageState extends State<_FeedVideoPage> {
  PlaybackHandle? _handle;
  final _settings = feedPlaybackSettings;
  bool _loading = false;
  bool _started = false;
  String _error = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.active && !_started) {
      _started = true;
      unawaited(_load());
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
      } else {
        handle.session.pause();
      }
    } else if (widget.active) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  void _detach() {
    final handle = _handle;
    _handle = null;
    if (handle == null) return;
    handle.session.removeListener(_changed);
    handle.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    if (_loading || _handle != null) return;
    setState(() {
      _loading = true;
      _error = '';
    });
    final repository = AppScope.of(context).repository;
    try {
      final detail = await repository.detail(widget.drama);
      if (!mounted) return;
      if (detail.episodes.isEmpty) {
        setState(() {
          _loading = false;
          _error = tr('没有可播放的选集');
        });
        return;
      }
      final watched = widget.store.watched(widget.drama.id);
      var index = 0;
      var position = 0.0;
      if (watched != null && !watched.finished) {
        final found = detail.episodes.indexWhere(
          (episode) => episode.number == watched.episode,
        );
        if (found >= 0) {
          index = found;
          position = watched.position;
        }
      }
      final handle = PlaybackHandle(
        repository: repository,
        store: widget.store,
        detail: detail,
        index: index,
        position: position,
        autoplay: widget.active,
        preopen: true,
      );
      handle.session.addListener(_changed);
      handle.session.setForeground(true);
      handle.session.setDocked(false);
      // X 默认静音（muted 默认 true，按钮显示「取消静音」并高亮）。
      if (_settings.muted && handle.session.player.state.volume > 0) {
        handle.session.toggleMute();
      }
      if (!widget.active) handle.session.pause();
      setState(() {
        _handle = handle;
        _loading = false;
      });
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
    if (mounted) setState(() {});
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
            : const CircularProgressIndicator(),
      );
    }
    final session = handle.session;
    final drama = session.detail.drama;
    final episodes = session.detail.episodes;
    final duration = session.player.state.duration.inMilliseconds / 1000;
    final progress = duration <= 0
        ? 0.0
        : (session.currentPosition / duration).clamp(0.0, 1.0);
    final favourite = widget.store.isFavorite(drama.id);
    final bottom = MediaQuery.paddingOf(context).bottom + 84;
    return Column(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: session.togglePlayback,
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
                if (session.paused)
                  const Center(
                    child: Icon(
                      Icons.play_arrow_rounded,
                      size: 76,
                      color: Colors.white70,
                    ),
                  ),
                Positioned(
                  left: 16,
                  top: MediaQuery.paddingOf(context).top + 58,
                  child: _FeedTag(text: tr('高清')),
                ),
                Positioned(
                  right: 8,
                  bottom: bottom + 28,
                  child: Column(
                    children: [
                      _FeedAction(
                        key: const ValueKey('feed-favorite'),
                        icon: favourite
                            ? Icons.bookmark_rounded
                            : Icons.bookmark_border_rounded,
                        label: favourite ? tr('已收藏') : tr('收藏'),
                        active: favourite,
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
                Positioned(
                  left: 16,
                  right: 84,
                  bottom: bottom,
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
                        const SizedBox(height: 4),
                        Text(
                          drama.tags.take(3).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12.5,
                            shadows: [
                              Shadow(color: Colors.black54, blurRadius: 5),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Material(
                        color: Colors.black.withValues(alpha: 0.42),
                        shape: const StadiumBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: ValueKey('feed-episodes-${drama.id}'),
                          onTap: _openEpisodes,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            child: Text(
                              tr('选集 · 第 {0} 集/共 {1} 集', [
                                episodes[session.index].number,
                                episodes.length,
                              ]),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: bottom - 22,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 2,
                        backgroundColor: Colors.white24,
                        valueColor: const AlwaysStoppedAnimation(
                          Color(0xFFC9332B),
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
    );
  }
}

class _FeedTag extends StatelessWidget {
  const _FeedTag({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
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
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.38),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              size: 22,
              color: active ? const Color(0xFFC9332B) : Colors.white,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
            ),
          ),
        ],
      ),
    ),
  );
}
