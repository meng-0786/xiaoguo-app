import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../drama_feed.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../app_scope.dart';
import '../home/home_feed_page.dart';
import '../widgets/author_avatar.dart';
import '../widgets/drama_grid.dart';
import '../widgets/follow_button.dart';
import '../widgets/page_header.dart';
import '../widgets/pull_refresh.dart';
import '../widgets/status_view.dart';

/// 作者主页：资料头部 + TA 发布的帖子列表（独立分页，与原目录互不影响）。
class AuthorPage extends StatefulWidget {
  const AuthorPage({
    super.key,
    required this.repository,
    required this.store,
    required this.source,
    required this.initial,
  });

  final AppRepository repository;
  final LocalStore store;
  final SourceSite source;
  final AuthorProfile initial;

  @override
  State<AuthorPage> createState() => _AuthorPageState();
}

class _AuthorPageState extends State<AuthorPage> {
  final _scroll = ScrollController();
  final _refreshKey = GlobalKey<PullRefreshState>();
  late AuthorProfile _profile;
  late final DramaFeed _feed;
  String _profileError = '';
  String _filterSignature = '';

  @override
  void initState() {
    super.initState();
    _profile = widget.initial;
    _filterSignature = widget.store.contentFilterSignature;
    _feed = DramaFeed(
      cached: () => widget.repository.authorPage(
        widget.source.id,
        widget.initial.id,
        page: 1,
      ),
      load: (page, force) => widget.repository.authorPage(
        widget.source.id,
        widget.initial.id,
        page: page,
        force: force,
      ),
    );
    unawaited(_loadProfile());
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

  Future<void> _loadProfile({bool force = false}) async {
    try {
      final fresh = await widget.repository.authorInfo(
        widget.source.id,
        widget.initial.id,
        force: force,
      );
      if (!mounted) return;
      setState(() {
        _profile = fresh.merge(_profile);
        _profileError = '';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _profileError = error.toString());
    }
  }

  Future<void> _refresh() async {
    await Future.wait([_feed.reload(force: true), _loadProfile(force: true)]);
  }

  void _moduleUpdated() {
    if (widget.repository.moduleUpdates.latestSource != widget.source.id) {
      return;
    }
    unawaited(_feed.reload(force: true));
    unawaited(_loadProfile(force: true));
  }

  @override
  void dispose() {
    widget.repository.moduleUpdates.removeListener(_moduleUpdated);
    widget.store.removeListener(_onStore);
    _feed.dispose();
    _scroll.dispose();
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
        title: Align(
          alignment: Alignment.centerLeft,
          child: Text(_profile.name),
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: ListenableBuilder(
          listenable: _feed,
          builder: (context, _) => _body(form, inset),
        ),
      ),
    );
  }

  Widget _body(FormFactor form, double inset) {
    final feed = _feed;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return AutoLoadMore(
      feed: feed,
      child: form == FormFactor.television
          ? _list(form, inset, bottom)
          : PullRefresh(
              key: _refreshKey,
              onRefresh: _refresh,
              child: _list(form, inset, bottom),
            ),
    );
  }

  Widget _list(FormFactor form, double inset, double bottom) {
    final feed = _feed;
    final items = widget.store.visibleDramas(feed.items);
    return CustomScrollView(
      controller: _scroll,
      dragStartBehavior: AppScope.dragStartOf(context),
      physics: const AlwaysScrollableScrollPhysics(),
      scrollCacheExtent: const ScrollCacheExtent.pixels(700),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(inset, 12, inset, 6),
            child: _header(),
          ),
        ),
        if (items.isEmpty && feed.loading)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator()),
          )
        else if (items.isEmpty && feed.error.isNotEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: StatusView(
              title: tr('暂时无法加载'),
              message: feed.error,
              icon: Icons.cloud_off_rounded,
              action: tr('重试'),
              onAction: () => feed.reload(force: true),
            ),
          )
        else if (items.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: StatusView(
              title: tr('TA 还没有发布内容'),
              message: tr('过段时间再来看看'),
              icon: Icons.article_outlined,
              action: tr('刷新'),
              onAction: () => _refresh(),
            ),
          )
        else ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(inset, 8, inset, 0),
            sliver: DramaSliverGrid(
              moduleKey: widget.source.id,
              items: items,
              watchedOf: (drama) => widget.store.watched(drama.id) != null,
              showScore: false,
              exploreBlur: true,
              onOpen: (drama) => openFeedPlayer(
                context,
                widget.store,
                items,
                items.indexOf(drama),
              ),
              onMore: (tile, drama) => quickFollow(tile, widget.store, drama),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              inset,
              8,
              inset,
              form == FormFactor.television ? 27 : 16 + bottom,
            ),
            sliver: SliverToBoxAdapter(child: FeedFooter(feed: feed)),
          ),
        ],
        if (feed.loading && items.isNotEmpty)
          const SliverToBoxAdapter(
            child: LinearProgressIndicator(minHeight: 2),
          ),
      ],
    );
  }

  Widget _header() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final author = _profile;
    return Container(
      key: const ValueKey('author-profile-header'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 14,
            children: [
              AuthorAvatar(
                repository: widget.repository,
                source: widget.source.id,
                author: author,
                size: 72,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 5,
                  children: [
                    Text(
                      author.name,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (author.id.isNotEmpty)
                      Text(
                        tr('ID：{0}', [author.id]),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    if (author.bio.isNotEmpty)
                      Text(author.bio, style: theme.textTheme.bodyMedium),
                    if (_profileError.isNotEmpty)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _profileError,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.error,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => _loadProfile(force: true),
                            child: Text(tr('重试')),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (author.stats.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final stat in author.stats)
                  if (stat.label.isNotEmpty && stat.value.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${stat.label}  ${stat.value}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
