import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../catalog_sort.dart';
import '../../models.dart';
import '../../search_groups.dart';
import '../../source_catalog.dart';
import '../search/global_search.dart';
import '../../playback_session.dart';

/// 图三“线路与换源”底部弹层：本原线路列出当前解析会话中的线路，
/// 跨源换源只查同名的其它站源，选中后由播放页负责接管新站源。
class PlaybackLineSheet extends StatefulWidget {
  const PlaybackLineSheet({super.key, required this.session});
  final PlaybackSession session;

  @override
  State<PlaybackLineSheet> createState() => _PlaybackLineSheetState();
}

class _PlaybackLineSheetState extends State<PlaybackLineSheet> {
  bool _cross = true;
  bool _loading = false;
  String? _error;
  List<Drama> _peers = const [];
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPeers());
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  Future<void> _loadPeers() async {
    if (_loading || _peers.isNotEmpty) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    final detail = widget.session.detail;
    final drama = detail.drama;
    final title = drama.title.trim();
    final term = normalizedSearchText(title);
    final current = drama.withSearch(
      episodes: detail.episodes.isNotEmpty
          ? detail.episodes.length
          : drama.episodes,
    );
    try {
      final outcome = await runGlobalSearch(
        sources: List.of(widget.session.store.sources),
        query: title,
        perSourceTimeout: const Duration(seconds: 7),
        search: (source) async {
          final page = await SourceCatalog(
            widget.session.repository,
            source,
          ).search(title);
          return [
            for (final item in page.items)
              if (term.isEmpty ||
                  normalizedSearchText(item.title).contains(term))
                item,
          ];
        },
        isCancelled: () => !mounted || generation != _generation,
      );
      if (!mounted || generation != _generation) return;
      final aggregated = aggregateSearchGroups(outcome.groups.values);
      final currentSource = drama.source;
      final others = <Drama>[];
      for (final item in aggregated) {
        final matches = aggregateMembers(item).where(
          (member) =>
              normalizedSearchText(member.title) == term &&
              member.source != currentSource,
        );
        others.addAll(matches);
      }
      // 同一站源只留集数更完整的条目；当前源固定排第一。
      final bySource = <String, Drama>{};
      for (final item in others) {
        final previous = bySource[item.source];
        if (previous == null || item.episodes > previous.episodes) {
          bySource[item.source] = item;
        }
      }
      final ordered = bySource.values.toList()
        ..sort((a, b) {
          final byEpisodes = b.episodes.compareTo(a.episodes);
          if (byEpisodes != 0) return byEpisodes;
          return SourceSite.byId(
            a.source,
          ).name.compareTo(SourceSite.byId(b.source).name);
        });
      setState(() {
        _peers = [current, ...ordered];
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      // 即使跨源搜索全失败，当前源仍可显示。
      setState(() {
        _peers = [current];
        _error = '$error';
        _loading = false;
      });
    }
  }

  Future<void> _switchNative(int index) async {
    if (index == widget.session.routeIndex || _loading) return;
    setState(() => _loading = true);
    try {
      await widget.session.switchLine(index);
    } catch (error) {
      if (mounted) {
        final message = error is StateError ? error.message : '$error';
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final muted = colors.onSurfaceVariant;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tr('线路与换源'),
                    style: const TextStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('playback-lines-close'),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
            child: Row(
              children: [
                for (final cross in [false, true])
                  Expanded(
                    child: InkWell(
                      key: ValueKey(
                        cross
                            ? 'playback-lines-cross'
                            : 'playback-lines-native',
                      ),
                      onTap: () => setState(() => _cross = cross),
                      child: Container(
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: _cross == cross
                                  ? colors.primary
                                  : Colors.transparent,
                              width: 3,
                            ),
                          ),
                        ),
                        child: Text(
                          cross ? tr('跨源换源') : tr('本原线路'),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: _cross == cross
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: _cross == cross ? colors.primary : muted,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(child: _cross ? _crossBody(context) : _nativeBody(context)),
        ],
      );
    },
  );

  Widget _nativeBody(BuildContext context) {
    final session = widget.session;
    final count = session.routeCount;
    return ListView.separated(
      key: const ValueKey('playback-native-lines'),
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
      itemCount: count,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final current = index == session.routeIndex;
        return ListTile(
          key: ValueKey('playback-line-$index'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 2),
          leading: Icon(
            current ? Icons.check_circle_rounded : Icons.swap_horiz_rounded,
          ),
          title: Text(
            tr('线路 {0}', [index + 1]),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            current
                ? tr('当前线路 · {0} 集', [session.detail.episodes.length])
                : tr('可切换 · {0} 集', [session.detail.episodes.length]),
          ),
          trailing: current
              ? Text(
                  tr('当前'),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                )
              : const Icon(Icons.chevron_right_rounded),
          onTap: current || _loading ? null : () => _switchNative(index),
        );
      },
    );
  }

  Widget _crossBody(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (_loading && _peers.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 14),
            Text(tr('正在查找其它站源…')),
          ],
        ),
      );
    }
    if (_peers.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _error == null ? tr('没有找到其它同名站源') : tr('跨源查找失败，请稍后重试'),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final currentSource = widget.session.detail.drama.source;
    return Column(
      children: [
        Expanded(
          child: ListView.separated(
            key: const ValueKey('playback-cross-sources'),
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
            itemCount: _peers.length,
            separatorBuilder: (_, _) => Divider(
              height: 1,
              color: colors.outlineVariant.withValues(alpha: .35),
            ),
            itemBuilder: (context, index) {
              final item = _peers[index];
              final current = item.source == currentSource;
              final episodes = item.episodes > 0
                  ? tr('共 {0} 集', [item.episodes])
                  : tr('集数未知');
              return ListTile(
                key: ValueKey('playback-cross-${item.source}'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 2),
                title: Text(
                  SourceSite.byId(item.source).name,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  '$episodes · ${item.releaseLabel}${current ? ' · ${tr('当前站源')}' : ''}',
                ),
                trailing: Text(
                  current ? tr('当前') : tr('未测速'),
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
                onTap: current ? null : () => Navigator.pop(context, item),
              );
            },
          ),
        ),
        if (_loading)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
            child: LinearProgressIndicator(
              minHeight: 3,
              value: _peers.isEmpty ? null : 0.55,
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
          child: Text(
            tr('跨源换源会从同名剧的其它站源重新开始播放当前集，进度可能略有差异'),
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}
