import 'models.dart';

/// 首页竖屏 Feed 最近一次显示的快照。只放内存，进程重启后自然消失。
class HomeFeedSnapshot {
  HomeFeedSnapshot({
    required List<Drama> items,
    required this.page,
    required this.hasMore,
  }) : items = List.unmodifiable(items);

  final List<Drama> items;
  final int page;
  final bool hasMore;
}

/// 跨源首页秒开缓存：最多留最近用过的 [maxEntries] 个源。
/// 切回旧源时先同步复用这份快照（不等 native/platform 消息），随后照常
/// 走 cached / catalog 刷新；超过容量的旧源直接丢弃，不占磁盘。
class HomeFeedSnapshotCache {
  HomeFeedSnapshotCache({this.maxEntries = 12}) : assert(maxEntries > 0);

  final int maxEntries;
  final Map<String, HomeFeedSnapshot> _entries = {};

  int get length => _entries.length;

  Iterable<String> get sources => _entries.keys;

  HomeFeedSnapshot? get(String source) {
    final value = _entries.remove(source);
    if (value == null) return null;
    _entries[source] = value;
    return value;
  }

  void put(
    String source, {
    required List<Drama> items,
    required int page,
    required bool hasMore,
  }) {
    if (source.isEmpty) return;
    _entries.remove(source);
    _entries[source] = HomeFeedSnapshot(
      items: items,
      page: page,
      hasMore: hasMore,
    );
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  bool remove(String source) => _entries.remove(source) != null;

  void clear() => _entries.clear();
}

/// 首页竖屏 Feed 共用一份很小的内存快照，不存文件、不进备份。
final homeFeedSnapshots = HomeFeedSnapshotCache();
