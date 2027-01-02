import 'package:duanju_app/catalog_sort.dart';
import 'package:duanju_app/models.dart';
import 'package:duanju_app/search_groups.dart';
import 'package:duanju_app/ui/search/global_search.dart';
import 'package:flutter_test/flutter_test.dart';

Drama drama(String source, String id, String title) =>
    Drama(id: id, source: source, title: title);

void main() {
  group('全局搜索合并', () {
    test('同名不同源并列保留，同源同 id 去重，相关性排序', () {
      final merged = mergeGlobalResults(
        [drama('a', '1', '霸总归来'), drama('b', '9', '霸总归来')],
        [
          drama('a', '1', '霸总归来'), // 同源重复，去掉
          drama('c', '2', '霸总'),
          drama('d', '3', '其他剧'),
          drama('e', '4', '霸总归来大结局'),
        ],
        '霸总归来',
      );
      expect(merged.map((d) => '${d.source}/${d.id}'), [
        'a/1',
        'b/9',
        'e/4',
        'c/2',
        'd/3',
      ]);
    });

    test('搜索相关度：完全同名的剧排最前，开头命中其次、包含其次', () {
      final items = [
        drama('a', 'noise', '老师和她女儿'),
        drama('a', 'prefix', '女儿的奶 第二季'),
        drama('a', 'noise2', '姐姐的奶味'),
        drama('a', 'exact', '女儿的奶'),
        drama('a', 'middle', '我的女儿的奶水'),
      ];
      final sorted = searchResultsByRelevance(items, ' 女儿的奶 ');
      expect(sorted.map((d) => d.id), [
        'exact',
        'prefix',
        'middle',
        'noise',
        'noise2',
      ]);
    });

    test('集数未知的源不做主站源，完整源和高集数源排前面', () {
      final unknown = Drama(
        id: 'unknown/1',
        source: 'unknown',
        title: '母子同欢第二季',
      );
      final low = Drama(
        id: 'low/1',
        source: 'low',
        title: '母子同欢第二季',
        episodes: 3,
      );
      final high = Drama(
        id: 'high/1',
        source: 'high',
        title: '母子同欢第二季',
        episodes: 8,
      );
      final result = aggregateSearchGroups([
        [unknown],
        [low],
        [high],
      ]);
      expect(result, hasLength(1));
      expect(result.single.id, 'high/1');
      expect(result.single.episodes, 8);
      expect(result.single.peers.map((d) => d.source), ['low', 'unknown']);
      expect(aggregateSubtitle(result.single), contains('最高 8 集'));
    });

    test('单源失败/超时不中断其他源，进度陆续回调', () async {
      final sources = [
        const SourceSite('a', '源A', ''),
        const SourceSite('bad', '源B', ''),
        const SourceSite('slow', '源C', ''),
        const SourceSite('d', '源D', ''),
      ];
      final progress = <int>[];
      final outcome = await runGlobalSearch(
        sources: sources,
        query: '霸总',
        perSourceTimeout: const Duration(milliseconds: 50),
        search: (source) async {
          switch (source.id) {
            case 'bad':
              throw Exception('源挂了');
            case 'slow':
              await Future<void>.delayed(const Duration(seconds: 1));
              return [drama('slow', '1', '霸总')];
            default:
              return [drama(source.id, '1', '霸总')];
          }
        },
        onBatch: (results, done, total) => progress.add(done),
      );
      expect(outcome.results.map((d) => d.source), containsAll(['a', 'd']));
      expect(outcome.results, hasLength(2));
      expect(outcome.failedSources, 2);
      expect(progress.last, 4);
    });

    test('取消后丢弃后续结果', () async {
      var cancelled = false;
      final outcome = await runGlobalSearch(
        sources: const [SourceSite('a', '源A', '')],
        query: '霸总',
        search: (source) async {
          cancelled = true;
          return [drama('a', '1', '霸总')];
        },
        isCancelled: () => cancelled,
      );
      expect(outcome.results, isEmpty);
    });
  });

  group('跨源结果聚合', () {
    test('同名剧归并成一张卡片，保留每个站源副本并统计最高集数', () {
      final a = Drama(
        id: 'a/1',
        source: 'a',
        title: '霸总 归来',
        episodes: 8,
        releaseStatus: 'ongoing',
      );
      final b = Drama(
        id: 'b/2',
        source: 'b',
        title: '霸总归来',
        episodes: 12,
        releaseStatus: 'finished',
      );
      final c = Drama(id: 'c/3', source: 'c', title: '霸总归来！', episodes: 10);
      final result = aggregateSearchGroups([
        [a],
        [b],
        [c],
      ]);
      expect(result, hasLength(1));
      // 集数最完整的 B 做主站源，其余按集数从高到低。
      expect(result.single.id, 'b/2');
      expect(result.single.peers.map((d) => d.id), ['c/3', 'a/1']);
      expect(aggregateMembers(result.single), hasLength(3));
      expect(aggregateSubtitle(result.single), contains('3 源'));
      expect(aggregateSubtitle(result.single), contains('最高 12 集'));
      // 原始结果不被改写，分源视图仍能看到 B/C 各自的数据。
      expect(a.peers, isEmpty);
      expect(b.peers, isEmpty);
    });

    test('同源同名重复条目保留为独立卡片，不重复计入站源数', () {
      final first = Drama(id: 'a/1', source: 'a', title: '同名剧', episodes: 3);
      final second = Drama(id: 'a/2', source: 'a', title: '同名剧', episodes: 5);
      final other = Drama(id: 'b/1', source: 'b', title: '同名剧', episodes: 9);
      final result = aggregateSearchGroups([
        [first, second],
        [other],
      ]);
      expect(result.map((d) => d.id), ['b/1', 'a/2']);
      expect(result.first.peers.map((d) => d.id), ['a/1']);
      expect(result.last.peers, isEmpty);
      expect(aggregateMembers(result.first), hasLength(2));
    });

    test('分集标题归回同一部剧：清理标题、补最高集数，同源多集也只算一个源', () {
      final groups = [
        [
          Drama(id: 'a/1', source: 'a', title: '母子同淫第二季_1-2集', episodes: 1),
          Drama(id: 'a/2', source: 'a', title: '母子同淫第二季_第3集', episodes: 1),
        ],
        [Drama(id: 'b/1', source: 'b', title: '母子同淫第二季 第10集', episodes: 1)],
      ];
      final result = aggregateSearchGroups(groups);
      expect(result, hasLength(1));
      expect(result.single.title, '母子同淫第二季');
      // 10 集的 B 成为主站源；A 合并到同源代表的 3 集后作为 peer。
      expect(result.single.source, 'b');
      expect(result.single.episodes, 10);
      expect(result.single.peers.map((d) => d.source), ['a']);
      expect(result.single.peers.single.episodes, 3);
      expect(result.single.peers.single.title, '母子同淫第二季');
      expect(aggregateMembers(result.single), hasLength(2));
      expect(aggregateSubtitle(result.single), contains('2 源'));
      expect(aggregateSubtitle(result.single), contains('最高 10 集'));
      // 分源原始条目不被改写。
      expect(groups.first.first.title, '母子同淫第二季_1-2集');
      expect(groups.first.first.episodes, 1);
    });

    test('分批返回逐步聚合，同时保留逐源原始列表和失败数', () async {
      final sources = const [
        SourceSite('a', '源A', ''),
        SourceSite('b', '源B', ''),
        SourceSite('bad', '坏源', ''),
      ];
      final snapshots = <Map<String, List<Drama>>>[];
      final outcome = await runGlobalSearch(
        sources: sources,
        query: '同名',
        search: (source) async {
          if (source.id == 'bad') throw Exception('失败');
          return [
            Drama(
              id: '${source.id}/1',
              source: source.id,
              title: '同名剧',
              episodes: source.id == 'a' ? 4 : 10,
            ),
          ];
        },
        onGroups: (groups, done, total) {
          snapshots.add(groups);
        },
      );
      expect(outcome.failedSources, 1);
      expect(outcome.groups.keys, containsAll(['a', 'b']));
      expect(outcome.groups['a']!.single.id, 'a/1');
      expect(outcome.groups['b']!.single.id, 'b/1');
      expect(snapshots.last.length, 2);
      final aggregated = aggregateSearchGroups(outcome.groups.values);
      expect(aggregated, hasLength(1));
      expect(aggregated.single.source, 'b');
      expect(aggregated.single.peers.single.source, 'a');
      expect(aggregateSubtitle(aggregated.single), contains('最高 10 集'));
    });

    test('“第二季”和“第2季”归为同一部剧，第1季仍独立', () {
      final groups = [
        [Drama(id: 'a/one', source: 'a', title: '母子同欢', episodes: 16)],
        [Drama(id: 'a/two', source: 'a', title: '母子同欢第2季', episodes: 4)],
        [Drama(id: 'b/two', source: 'b', title: '母子同欢第二季', episodes: 8)],
      ];
      expect(normalizedSearchText('母子同欢第2季'), normalizedSearchText('母子同欢第二季'));
      final result = aggregateSearchGroups(groups);
      expect(result, hasLength(2));
      final second = result.singleWhere((d) => d.title.contains('季'));
      expect(second.title, '母子同欢第二季');
      expect(second.episodes, 8);
      expect(aggregateMembers(second), hasLength(2));
      expect(aggregateMembers(second).map((d) => d.source), ['b', 'a']);
    });
  });
}
