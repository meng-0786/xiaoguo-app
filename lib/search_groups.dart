import 'app_language.dart';
import 'catalog_sort.dart';
import 'models.dart';

/// 同一部剧在跨源搜索结果里出现的全部站源：主条目第一，其余为 peers。
/// 同一站源只留一条，防止源站重复返回时把“N 源”算高。
List<Drama> aggregateMembers(Drama primary) {
  final seen = <String>{};
  return [
    for (final item in [primary, ...primary.peers])
      if (item.source.isNotEmpty && seen.add(item.source)) item,
  ];
}

/// 聚合卡片的副标题：`N 源 · 最高 M 集 · 主站源`。
String aggregateSubtitle(Drama primary) {
  final members = aggregateMembers(primary);
  final count = members.isEmpty ? 1 : members.length;
  var highest = primary.episodes > 0 ? primary.episodes : 0;
  for (final member in members) {
    if (member.episodes > highest) highest = member.episodes;
  }
  final source = SourceSite.byId(primary.source).name;
  final episodes = highest > 0 ? tr('最高 {0} 集', [highest]) : tr('集数未知');
  return tr('{0} 源 · {1} · {2}', [count, episodes, source]);
}

/// 搜索词与剧名的相关度：0 完全同名，1 标题开头命中，2 标题中间包含，3 其它。
int searchResultRelevance(String title, String query) {
  final term = normalizedSearchText(query);
  if (term.isEmpty) return 3;
  final text = normalizedSearchText(title);
  if (text == term) return 0;
  if (text.startsWith(term)) return 1;
  if (text.contains(term)) return 2;
  return 3;
}

/// 首页/分源/单源搜索结果都按相关度稳定排序：完全同名的剧必须排最前。
/// 同档保持源返回的原始顺序，不改变同名的不同站源版本。
List<Drama> searchResultsByRelevance(Iterable<Drama> items, String query) {
  final indexed = [for (final (index, drama) in items.indexed) (index, drama)];
  indexed.sort((a, b) {
    final byRank = searchResultRelevance(
      a.$2.title,
      query,
    ).compareTo(searchResultRelevance(b.$2.title, query));
    return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
  });
  return [for (final row in indexed) row.$2];
}

/// 聚合详情底部源列表一行的说明：`共 N 集 · 已完结/连载中/状态未知`。
String aggregateSourceDetail(Drama item) {
  final episodes = item.episodes > 0
      ? tr('共 {0} 集', [item.episodes])
      : tr('集数未知');
  return '$episodes · ${item.releaseLabel}';
}

/// 把逐源返回的原始结果按规范化剧名归并成聚合卡片。
///
/// 源分组不会被打散：分源视图继续使用原始逐源列表；这里只构造聚合视图。
/// 同时清理“_第N集 / _1-2集”这类分集标题，把它们归回同一部剧，并用
/// 标题中的集数补全某些源只返回 1 集时的最高集数。
List<Drama> aggregateSearchGroups(Iterable<List<Drama>> groups) {
  final result = <Drama>[];
  final byTitle = <String, Drama>{};
  for (final items in groups) {
    for (final original in items) {
      final parsed = _withoutEpisodeSuffix(original);
      final item = parsed.item;
      final key = normalizedSearchText(item.title.trim());
      if (key.isEmpty) {
        result.add(item);
        continue;
      }
      final root = byTitle[key];
      if (root == null) {
        result.add(item);
        byTitle[key] = item;
        continue;
      }
      final members = [root, ...root.peers];
      final sameSource = members
          .where((member) => member.source == item.source)
          .firstOrNull;
      if (sameSource != null) {
        if (parsed.episodeTitle) {
          // 同源分集条目归并到该源的一个代表条目，只提高最高集数。
          final updatedSame = sameSource.withSearch(
            title: parsed.episodeTitle ? item.title : null,
            episodes: item.episodes > sameSource.episodes
                ? item.episodes
                : sameSource.episodes,
          );
          final updatedMembers = [
            for (final member in members)
              if (member.source == item.source) updatedSame else member,
          ];
          // 同源补全集数后可能变成最完整的主站源，重新推选一次。
          final elected = _electAggregatePrimary(updatedMembers);
          final rootIndex = result.indexOf(root);
          if (rootIndex >= 0) {
            result[rootIndex] = elected;
          }
          byTitle[key] = elected;
        } else {
          // 普通同名重复项保留为独立卡片，避免吞掉同源不同版本。
          result.add(item);
        }
        continue;
      }
      // 主站源不是先到的那个：优先展示集数明确的源，再优先集数更高
      // 的；集数未知的源不能因为排在前面就压住真正的完整源。
      final updated = _electAggregatePrimary([root, ...root.peers, item]);
      final index = result.indexOf(root);
      if (index < 0) {
        result.add(updated);
      } else {
        result[index] = updated;
      }
      byTitle[key] = updated;
    }
  }
  return result;
}

int _aggregatePrimaryScore(Drama drama) {
  var score = drama.episodes > 0 ? 1 << 24 : 0;
  if (drama.episodes > 0) score += drama.episodes * 1024;
  if (drama.cover.isNotEmpty) score += 256;
  if (drama.description.isNotEmpty) score += 128;
  if (drama.score.isNotEmpty) score += 64;
  return score;
}

/// 选最完整的条目当主站源，其余按同样优先级排列；分数相同时保持
/// 原始到达顺序，避免每次刷新主站源乱跳。
Drama _electAggregatePrimary(List<Drama> members) {
  final ranked = [for (final (index, drama) in members.indexed) (index, drama)];
  ranked.sort((a, b) {
    final byScore = _aggregatePrimaryScore(
      b.$2,
    ).compareTo(_aggregatePrimaryScore(a.$2));
    return byScore != 0 ? byScore : a.$1.compareTo(b.$1);
  });
  final ordered = [for (final row in ranked) row.$2];
  return ordered.first.withPeers(ordered.skip(1).toList());
}

/// 识别标题末尾的 “_1-2集 / _第3集 / 第4集 / 更新至8集” 等分集标记，
/// 返回去掉标记后的剧名与可推导的最高集数。普通标题原样返回。
({Drama item, bool episodeTitle}) _withoutEpisodeSuffix(Drama original) {
  final title = original.title.trim();
  final suffix = RegExp(
    r'[\s_\-—–·:：]*[（(\[【]?\s*(?:更新?至|更至)?\s*(?:第\s*)?(\d+)\s*(?:[-~～至到]\s*)?(?:第\s*)?(\d+)?\s*集\s*[)）\]】]?$',
  );
  final match = suffix.firstMatch(title);
  if (match == null) return (item: original, episodeTitle: false);
  final base = title
      .substring(0, match.start)
      .replaceFirst(RegExp(r'[\s_\-—–·:：]+$'), '')
      .trim();
  if (base.isEmpty) return (item: original, episodeTitle: false);
  final first = int.tryParse(match.group(1) ?? '') ?? 0;
  final last = int.tryParse(match.group(2) ?? '') ?? first;
  final highest = last > first ? last : first;
  final episodes = original.episodes > highest ? original.episodes : highest;
  return (
    item: original.withSearch(title: base, episodes: episodes),
    episodeTitle: true,
  );
}
