import 'package:duanju_app/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('选集按自然数字排序：第10集紧跟第9集，不再排到8集前面', () {
    final rows = [
      for (final number in [1, 2, 3, 4, 5, 6, 7, 8, 10, 9])
        {'id': '$number', 'title': '第$number集', 'currentEpisode': number},
    ];
    final detail = DramaDetail.fromJson({
      'drama': {'id': 'demo:1', 'source': 'demo', 'title': '测试剧'},
      'chapters': rows,
    });
    expect(detail.episodes.map((e) => e.number), [
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10,
    ]);

    // 模块没给 currentEpisode 时，从“第N集”标题里也能得到自然序号。
    final fallback = DramaDetail.fromJson({
      'drama': {'id': 'demo:2', 'source': 'demo', 'title': '测试剧'},
      'chapters': [
        for (final number in [10, 8, 9, 2, 1, 3, 4, 5, 6, 7])
          {'id': '$number', 'title': '第$number集'},
      ],
    });
    expect(fallback.episodes.map((e) => e.number), [
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10,
    ]);
  });
}
