import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../author/author_page.dart';
import '../shell/app_shell.dart';
import '../widgets/status_view.dart';
import 'discovery_widgets.dart';

/// 通用「作者」目录页（模块声明 authors 能力时才显示入口）。
/// 2026-12-30 新增：按名字筛选、长按关注（本地保存）、全部作者分页加载、点进作者主页。
class AuthorDirectoryPage extends StatefulWidget {
  const AuthorDirectoryPage({
    super.key,
    required this.repository,
    required this.store,
    required this.source,
  });
  final AppRepository repository;
  final LocalStore store;
  final SourceSite source;

  @override
  State<AuthorDirectoryPage> createState() => _AuthorDirectoryPageState();
}

class _AuthorDirectoryPageState extends State<AuthorDirectoryPage> {
  final _filter = TextEditingController();
  final _scroll = ScrollController();
  final List<AuthorSummary> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _page = 0;
  int _total = 0;
  int _generation = 0;
  String _error = '';
  String _sortId = 'default';
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _filter.addListener(_filterChanged);
    _scroll.addListener(_scrolled);
    unawaited(_loadFirst());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _filter.removeListener(_filterChanged);
    _scroll.removeListener(_scrolled);
    _scroll.dispose();
    _filter.dispose();
    super.dispose();
  }

  void _filterChanged() {
    if (mounted) setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) unawaited(_loadFirst());
    });
  }

  void _scrolled() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - 500) {
      unawaited(_loadMore());
    }
  }

  Future<void> _loadFirst({bool force = false}) async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = '';
      _items.clear();
      _page = 0;
      _hasMore = true;
    });
    try {
      final result = await widget.repository.authorList(
        widget.source.id,
        page: 1,
        query: _filter.text.trim(),
        force: force,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _items.addAll(result.items);
        _page = 1;
        _hasMore = result.hasMore;
        _total = result.total;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    final generation = _generation;
    setState(() {
      _loadingMore = true;
      _error = '';
    });
    try {
      final result = await widget.repository.authorList(
        widget.source.id,
        page: _page + 1,
        query: _filter.text.trim(),
      );
      if (!mounted || generation != _generation) return;
      final seen = {for (final item in _items) item.id};
      setState(() {
        for (final item in result.items) {
          if (seen.add(item.id)) _items.add(item);
        }
        _page++;
        _hasMore = result.hasMore;
        if (result.total > 0) _total = result.total;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error.toString();
        _loadingMore = false;
      });
    }
  }

  void _openAuthor(AuthorSummary author) {
    unawaited(
      openPage<void>(
        context,
        (_) => AuthorPage(
          repository: widget.repository,
          store: widget.store,
          source: widget.source,
          initial: author.toProfile(),
        ),
      ),
    );
  }

  Future<void> _toggleFollow(AuthorSummary author) async {
    unawaited(HapticFeedback.selectionClick());
    await widget.store.toggleFollowedAuthor(widget.source.id, author);
    if (mounted) setState(() {});
  }

  Future<void> _openSortMenu(BuildContext anchor) async {
    final p = HubPalette.of(anchor);
    const options = [('default', '默认排序'), ('works', '作品最多'), ('name', '按名字')];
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

  @override
  Widget build(BuildContext context) {
    final query = _filter.text.trim().toLowerCase();
    final visible = query.isEmpty
        ? List<AuthorSummary>.of(_items)
        : _items
              .where(
                (item) =>
                    item.name.toLowerCase().contains(query) ||
                    item.id.toLowerCase().contains(query),
              )
              .toList();
    if (_sortId == 'works') {
      visible.sort((a, b) => b.count.compareTo(a.count));
    } else if (_sortId == 'name') {
      visible.sort((a, b) => a.name.compareTo(b.name));
    }
    final followed = widget.store.followedAuthors(widget.source.id);
    final followedIds = {for (final item in followed) item.id};
    final subtitle = _total > 0
        ? tr('{0} 位作者', [_total])
        : (_loading ? '' : tr('已加载 {0} 位作者', [_items.length]));
    final p = HubPalette.of(context);
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            HubHeader(
              title: tr('作者'),
              icon: Icons.person_outline_rounded,
              subtitle: subtitle,
              actions: [
                Builder(
                  builder: (anchor) => Material(
                    color: p.s3,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const ValueKey('author-sort-button'),
                      customBorder: const CircleBorder(),
                      onTap: () => _openSortMenu(anchor),
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: Icon(Icons.sort_rounded, size: 20, color: p.on),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => _loadFirst(force: true),
                child: ListView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    18,
                    12,
                    18,
                    24 + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    HubFilterField(hint: tr('筛选作者…'), controller: _filter),
                    const SizedBox(height: 14),
                    HubCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          HubSectionTitle(
                            title: tr('已关注作者'),
                            icon: Icons.favorite_border_rounded,
                            trailing: Text(
                              tr('{0} 位', [followed.length]),
                              style: TextStyle(fontSize: 12, color: p.dim),
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (followed.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Text(
                                tr('长按下方作者可关注'),
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.5,
                                  color: p.mut,
                                ),
                              ),
                            )
                          else
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final author in followed)
                                  HubPill(
                                    label: author.name,
                                    selected: true,
                                    icon: Icons.favorite_rounded,
                                    onTap: () => _openAuthor(author),
                                    onLongPress: () => _toggleFollow(author),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    HubCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          HubSectionTitle(
                            title: tr('全部作者'),
                            trailing: Text(
                              _total > 0
                                  ? tr('{0} 位', [_total])
                                  : tr('{0} 位', [_items.length]),
                              style: TextStyle(fontSize: 12, color: p.dim),
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (_loading && _items.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 28),
                              child: Center(child: CircularProgressIndicator()),
                            )
                          else if (_error.isNotEmpty && _items.isEmpty)
                            StatusView(
                              title: tr('作者加载失败'),
                              message: _error,
                              icon: Icons.cloud_off_rounded,
                              action: tr('重试'),
                              onAction: () => _loadFirst(force: true),
                            )
                          else if (visible.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                tr('没有找到「{0}」', [_filter.text.trim()]),
                              ),
                            )
                          else
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final author in visible)
                                  HubPill(
                                    label: author.count > 0
                                        ? '${author.name} · ${author.count}'
                                        : author.name,
                                    selected: followedIds.contains(author.id),
                                    onTap: () => _openAuthor(author),
                                    onLongPress: () => _toggleFollow(author),
                                  ),
                              ],
                            ),
                          if (_loadingMore)
                            const Padding(
                              padding: EdgeInsets.only(top: 14),
                              child: Center(
                                child: SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              ),
                            )
                          else if (_hasMore && !_loading && _items.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Center(
                                child: TextButton(
                                  onPressed: _loadMore,
                                  style: TextButton.styleFrom(
                                    foregroundColor: p.primary,
                                  ),
                                  child: Text(tr('加载更多作者')),
                                ),
                              ),
                            ),
                          if (_error.isNotEmpty && _items.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Text(
                                _error,
                                style: TextStyle(fontSize: 12, color: p.danger),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
