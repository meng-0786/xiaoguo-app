import 'package:duanju_app/download_converter.dart';
import 'package:duanju_app/download_overview.dart';
import 'package:duanju_app/merge_queue.dart';
import 'package:duanju_app/models.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/mine/mine_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

Drama _fav(
  String key, {
  String? title,
  int episodes = 24,
  String category = '',
  String releaseStatus = '',
  String score = '',
}) => Drama(
  id: 'fast:$key',
  source: 'fast',
  title: title ?? key,
  episodes: episodes,
  category: category,
  releaseStatus: releaseStatus,
  score: score,
);

void main() {
  testWidgets('我的页：继续观看已删，收藏 / 历史为四列小海报，可筛选管理移除', (tester) async {
    tester.view.physicalSize = const Size(390, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SourceSite.install(const [SourceSite('fast', '快站源', '')]);
    final store = await openStore();
    await store.setSource('fast');

    final a = _fav('a', title: '收藏甲', episodes: 12, releaseStatus: 'ongoing');
    final b = _fav('b', title: '收藏乙', episodes: 24, releaseStatus: 'finished');
    final c = _fav('c', title: '收藏丙', episodes: 8);
    final d = _fav('d', title: '收藏丁', episodes: 6);
    final e = _fav('e', title: '收藏戊', episodes: 4);
    for (final drama in [a, b, c, d, e]) {
      await store.toggleFavorite(drama);
    }
    await store.saveWatch(watching(a, episode: 3, position: 20));
    await store.saveWatch(watching(b, episode: 24, position: 100));

    final repo = FakeRepository();
    final downloads = DownloadOverview(repo, store);
    addTearDown(downloads.dispose);
    final converter = DownloadConverter(repo, downloads);
    addTearDown(converter.dispose);
    final merges = MergeQueue(repo);
    addTearDown(merges.dispose);
    final entryFocus = FocusNode();

    await tester.pumpWidget(
      AppScope(
        repository: repo,
        formFactor: FormFactor.phone,
        version: '3.5.0',
        child: MaterialApp(
          home: MinePage(
            store: store,
            downloads: downloads,
            converter: converter,
            merges: merges,
            entryFocus: entryFocus,
            onExitUp: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 「继续观看」整个板块已删。
    expect(find.text('继续观看'), findsNothing);

    // 收藏：5 个条目，一排 4 个，第 5 个换到下一行。
    final cardA = find.byKey(const ValueKey('mine-card-fast:a'));
    expect(cardA, findsOneWidget);
    expect(find.byKey(const ValueKey('mine-card-fast:e')), findsOneWidget);
    final tops = <double>[];
    for (final id in ['a', 'b', 'c', 'd', 'e']) {
      tops.add(
        tester.getTopLeft(find.byKey(ValueKey('mine-card-fast:$id'))).dy,
      );
    }
    final firstRowY = tops.reduce((x, y) => x < y ? x : y);
    expect(
      tops.where((y) => y == firstRowY).length,
      4,
      reason: '一行应至少放下 4 个收藏卡',
    );
    expect(tops.toSet().length, 2, reason: '5 个收藏应排成 4 + 1 两行');
    final width = tester.getSize(cardA).width;
    expect(width, lessThanOrEqualTo(84.0), reason: '390 宽手机一排 4 个的小卡片');

    // 历史：同样是小海报网格，有进度文案。
    await tester.tap(find.text('观看历史'));
    await tester.pumpAndSettle();
    // 底部「历史」入口删掉后，完整历史页从「我的 → 观看历史」底部进入。
    expect(find.byKey(const ValueKey('mine-all-history')), findsOneWidget);
    expect(find.byKey(const ValueKey('mine-card-fast:a')), findsOneWidget);
    expect(find.text('看到第 3 集'), findsOneWidget);
    expect(find.text('已看完'), findsWidgets);

    // 管理 → 选中一条 → 移除 → 确认。
    await tester.tap(find.byKey(const ValueKey('mine-manage-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mine-card-fast:a')));
    await tester.pump();
    expect(find.text('已选 1 项'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mine-remove-selected')));
    await tester.pumpAndSettle();
    expect(find.text('移除所选的 1 条观看记录？'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mine-confirm-ok')));
    await tester.pumpAndSettle();
    expect(store.history.any((entry) => entry.drama.id == 'fast:a'), isFalse);
    expect(find.byKey(const ValueKey('mine-card-fast:a')), findsNothing);
    expect(find.byKey(const ValueKey('mine-card-fast:b')), findsOneWidget);

    // 退出管理，清空当前站源观看记录（需确认）。
    await tester.tap(find.byKey(const ValueKey('mine-manage-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mine-clear-history')));
    await tester.pumpAndSettle();
    expect(find.text('清空全部观看记录？'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mine-confirm-ok')));
    await tester.pumpAndSettle();
    expect(store.history, isEmpty);
    expect(find.text('还没有观看记录'), findsOneWidget);

    // 回到收藏：筛选框按关键词筛，收藏筛选面板能按连载状态筛。
    await tester.tap(find.text('我的收藏'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mine-card-fast:a')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('mine-filter-field')),
      '收藏乙',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mine-card-fast:a')), findsNothing);
    expect(find.byKey(const ValueKey('mine-card-fast:b')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('mine-filter-field')), '');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('mine-favorite-filter')));
    await tester.pumpAndSettle();
    expect(find.text('收藏筛选'), findsOneWidget);
    expect(find.text('观看状态'), findsOneWidget);
    expect(find.text('连载状态'), findsOneWidget);
    await tester.tap(find.text('已完结').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mine-filter-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mine-card-fast:b')), findsOneWidget);
    expect(find.byKey(const ValueKey('mine-card-fast:a')), findsNothing);
  });
}
