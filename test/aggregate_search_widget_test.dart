import 'package:duanju_app/models.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/search/search_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _AggregateRepository extends FakeRepository {
  _AggregateRepository({this.noise = false});
  final bool noise;
  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    String sort = '',
    String lane = '',
    bool force = false,
  }) async {
    if (query.trim() == '同名剧') {
      catalogRequests.add('$source|$category|$query|$page');
      return CatalogPage([
        Drama(
          id: '$source:same',
          source: source,
          title: '同名剧',
          episodes: source == 'hanxiaoquan' ? 12 : 8,
          releaseStatus: 'finished',
        ),
        if (noise)
          Drama(
            id: '$source:unrelated',
            source: source,
            title: '完全无关的另一部剧',
            episodes: 8,
          ),
      ]);
    }
    if (query.trim() == '女儿的奶') {
      return CatalogPage([
        Drama(id: 'noise', source: source, title: '老师和她女儿'),
        Drama(id: 'noise2', source: source, title: '姐姐的奶味'),
        Drama(id: 'exact', source: source, title: '女儿的奶'),
        Drama(id: 'prefix', source: source, title: '女儿的奶 第二季'),
        Drama(id: 'middle', source: source, title: '我的女儿的奶水'),
      ]);
    }
    return super.catalog(
      source,
      page: page,
      query: query,
      category: category,
      lane: lane,
      force: force,
    );
  }
}

void main() {
  testWidgets('搜索站源标签：全部聚合、分源原始列表、点聚合卡看 peers、切单源回普通搜索', (tester) async {
    final repository = _AggregateRepository();
    final store = await openStore();
    await store.setSourceEnabled('hanxiaoquan', true);
    await store.setSourceEnabled('guipian', true);
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: SearchPage(store: store, source: SourceSite.byId('hanxiaoquan')),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('search-scope-current')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-scope-all')), findsOneWidget);
    // 综合搜索/指定源/当前站源三段切换，不堆一排“全部+站源”标签。
    expect(find.byKey(const ValueKey('search-scope-selected')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('search-source-hanxiaoquan')),
      findsNothing,
    );

    await tester.enterText(find.byType(TextField).first, '同名剧');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pumpAndSettle();

    // 默认全部：同时搜多个源，只显示一张聚合卡。
    expect(
      repository.catalogRequests.where((r) => r.contains('|同名剧|')),
      hasLength(greaterThanOrEqualTo(2)),
    );
    expect(find.byKey(const ValueKey('search-mode-aggregate')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-mode-split')), findsOneWidget);
    expect(find.text('同名剧'), findsWidgets);
    expect(find.textContaining('源 · 最高 12 集'), findsOneWidget);
    expect(find.textContaining('已成功搜索'), findsOneWidget);
    expect(find.textContaining('结果仅来自成功返回'), findsOneWidget);

    // 分源：原始逐源标题和逐源区块仍然存在。
    await tester.tap(find.byKey(const ValueKey('search-mode-split')));
    await tester.pump();
    expect(find.textContaining('· 1 条'), findsWidgets);

    // 回到聚合，点卡片打开底部各站源详情。
    await tester.tap(find.byKey(const ValueKey('search-mode-aggregate')).last);
    await tester.pump();
    await tester.tap(find.text('同名剧').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('个站源 · 点一条进入对应站源播放'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('aggregate-peer-hanxiaoquan-hanxiaoquan:same')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('aggregate-peer-hanxiaoquan-hanxiaoquan:same')),
      findsOneWidget,
    );

    // 点具体站源标签 -> 退出跨源聚合，回到该源普通搜索，分类标签出现。
    await tester.tapAt(const Offset(20, 20)); // 关闭底部弹层。
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-scope-current')));
    await tester.pump();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-source-hanxiaoquan')));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-mode-split')), findsNothing);
    expect(repository.catalogRequests.last, startsWith('hanxiaoquan|'));
    expect(find.text('同名剧'), findsWidgets);
    expect(find.textContaining('源 · 最高 12 集'), findsNothing);
  });

  testWidgets('搜索“母子同欢”只保留标题完整包含关键词的结果，不混入沾边推荐', (tester) async {
    final repository = _AggregateRepository(noise: true);
    final store = await openStore();
    await store.setSourceEnabled('hanxiaoquan', true);
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: SearchPage(store: store, source: SourceSite.byId('hanxiaoquan')),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).first, '同名剧');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('同名剧'), findsWidgets);
    expect(find.text('完全无关的另一部剧'), findsNothing);
    expect(find.textContaining('源 · 最高'), findsWidgets);
  });

  testWidgets('当前站源搜索：完全同名“女儿的奶”排第一，不能埋到后面', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _AggregateRepository();
    final store = await openStore();
    await store.setSourceEnabled('hanxiaoquan', true);
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: SearchPage(
            store: store,
            source: SourceSite.byId('hanxiaoquan'),
            query: '女儿的奶',
            currentSourceOnly: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final exact = find.byKey(const ValueKey('hanxiaoquan\u0000exact'));
    final noise = find.byKey(const ValueKey('hanxiaoquan\u0000noise'));
    expect(exact, findsOneWidget);
    expect(noise, findsOneWidget);
    expect(
      tester.getTopLeft(exact).dy,
      lessThan(tester.getTopLeft(noise).dy),
    );
  });

  testWidgets('视频标签搜索只查该视频所在站源，不默认综合搜索', (tester) async {
    final repository = _AggregateRepository();
    final store = await openStore();
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: SearchPage(
            store: store,
            source: SourceSite.byId('hanxiaoquan'),
            query: '同名剧',
            currentSourceOnly: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(repository.catalogRequests, isNotEmpty);
    expect(
      repository.catalogRequests.every((r) => r.startsWith('hanxiaoquan|')),
      isTrue,
    );
    expect(find.text('同名剧'), findsWidgets);
    expect(find.byKey(const ValueKey('search-mode-aggregate')), findsNothing);
  });

  testWidgets('指定多个源搜索：只请求所选源，综合搜索仍可切回', (tester) async {
    final repository = _AggregateRepository();
    final store = await openStore();
    await store.setSourceEnabled('hanxiaoquan', true);
    await store.setSourceEnabled('guipian', true);
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: SearchPage(store: store, source: SourceSite.byId('hanxiaoquan')),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('search-scope-selected')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-source-picker')), findsOneWidget);
    // 默认保留当前源；再勾选两个指定源，取消当前源。
    await tester.tap(
      find.byKey(const ValueKey('search-source-option-hanxiaoquan')),
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('search-source-option-hanxiaoquan')),
    );
    await tester.tap(
      find.byKey(const ValueKey('search-source-option-guipian')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('search-source-confirm')));
    await tester.pumpAndSettle();
    expect(find.textContaining('指定 2 源'), findsOneWidget);

    repository.catalogRequests.clear();
    await tester.enterText(find.byType(TextField).first, '同名剧');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(
      repository.catalogRequests.where((r) => r.contains('|同名剧|')),
      isNotEmpty,
    );
    expect(
      repository.catalogRequests
          .where((r) => r.contains('|同名剧|'))
          .every(
            (r) => r.startsWith('hanxiaoquan|') || r.startsWith('guipian|'),
          ),
      isTrue,
    );
    expect(find.text('同名剧'), findsWidgets);

    // 综合搜索入口保留，切回后仍会查全部已启用源。
    await tester.tap(find.byKey(const ValueKey('search-scope-all')));
    await tester.pumpAndSettle();
    expect(
      repository.catalogRequests.any((r) => r.startsWith('hanxiaoquan|')),
      isTrue,
    );
    expect(find.textContaining('指定 2 源'), findsNothing);
  });
}
