import 'package:duanju_app/home_feed_snapshot_cache.dart';
import 'package:duanju_app/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  HomeFeedSnapshot snap(String source) => HomeFeedSnapshot(
    items: [Drama(id: '$source:1', source: source, title: source)],
    page: 2,
    hasMore: true,
  );

  test('跨源首页快照只保留最近 12 个源，旧源被淘汰', () {
    final cache = HomeFeedSnapshotCache();
    for (var i = 0; i <= 12; i++) {
      cache.put('source$i', items: snap('source$i').items, page: 2, hasMore: true);
    }
    expect(cache.length, 12);
    expect(cache.sources.first, 'source1');
    expect(cache.get('source0'), isNull);
    expect(cache.get('source12')!.items.single.id, 'source12:1');
  });

  test('取用会把源移到最近使用，超过上限时先淘汰最久没用的', () {
    final cache = HomeFeedSnapshotCache(maxEntries: 3);
    for (final source in ['a', 'b', 'c']) {
      cache.put(source, items: snap(source).items, page: 1, hasMore: false);
    }
    expect(cache.get('a')!.items.single.source, 'a');
    cache.put('d', items: snap('d').items, page: 1, hasMore: false);
    // a 刚被取用，应淘汰 b。
    expect(cache.get('b'), isNull);
    expect(cache.sources.toList(), ['c', 'a', 'd']);
  });

  test('快照保存的是列表副本，空源名不占坑，可清空', () {
    final cache = HomeFeedSnapshotCache(maxEntries: 2);
    final items = [Drama(id: 'a:1', source: 'a', title: 'a')];
    cache.put('', items: items, page: 1, hasMore: false);
    expect(cache.length, 0);
    cache.put('a', items: items, page: 1, hasMore: true);
    items.clear();
    expect(cache.get('a')!.items, hasLength(1));
    expect(cache.get('a')!.hasMore, isTrue);
    cache.clear();
    expect(cache.length, 0);
  });
}
