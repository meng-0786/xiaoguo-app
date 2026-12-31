import 'package:duanju_app/models.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/discovery/category_hub_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('分类页：奶白顶栏、频道/分类数、轮播、可收起全部分类、频道预览', (tester) async {
    tester.view.physicalSize = const Size(500, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const site = SourceSite('alpha', '阿尔法站源', '', tags: true, authors: true);
    SourceSite.install(const [site]);
    final repository = FakeRepository();
    repository.categoryList = const [
      CatalogCategory.all,
      CatalogCategory('c1', '推荐'),
      CatalogCategory('c2', '有码'),
      CatalogCategory('c3', '无码'),
      CatalogCategory('tag:t-teacher', '女教师'),
    ];
    final store = await openStore();
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: CategoryHubPage(
            repository: repository,
            store: store,
            source: site,
            embedded: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 顶栏：标题 + 「几个频道 · 几个分类」；无白色横条、无返回箭头。
    expect(find.text('3 个频道 · 5 个分类'), findsOneWidget);
    expect(find.byKey(const ValueKey('category-hub-source')), findsOneWidget);
    // 轮播卡片（PageView）在最上面，可左右翻。
    expect(find.byKey(const ValueKey('category-hub-hero')), findsOneWidget);
    // 各频道预览都在进页面时提前请求了，不等用户点「全部」。
    expect(
      repository.catalogRequests.any((r) => r.startsWith('alpha|c2|')),
      isTrue,
    );
    expect(
      repository.catalogRequests.any((r) => r.startsWith('alpha|c3|')),
      isTrue,
    );
    expect(find.text('标签'), findsOneWidget);
    expect(find.text('作者'), findsOneWidget);

    // 全部分类前的小三角可以收起/展开。
    expect(find.text('女教师'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('category-all-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('女教师'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('category-all-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('女教师'), findsOneWidget);

    // 往下滑出现频道分组（2 列卡片），点「全部」有入口。
    final listScrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('category-channel-all-c1')),
      300,
      scrollable: listScrollable,
    );
    expect(find.byKey(const ValueKey('category-channel-c1')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('category-channel-row-c1')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('category-channel-c2')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('— 已展示全部频道 —'),
      300,
      scrollable: listScrollable,
    );
    expect(find.text('— 已展示全部频道 —'), findsOneWidget);
    // 频道预览确实请求的是该频道。
    expect(
      repository.catalogRequests.any((r) => r.startsWith('alpha|c1|')),
      isTrue,
    );
  });

  testWidgets('分类页跟随切源（didUpdateWidget 更新 _source 并重新加载）', (tester) async {
    tester.view.physicalSize = const Size(500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const alpha = SourceSite('alpha', '阿尔法站源', '');
    const beta = SourceSite('beta', '贝塔站源', '');
    SourceSite.install(const [alpha, beta]);
    final repository = FakeRepository();
    repository.categoryList = const [
      CatalogCategory.all,
      CatalogCategory('c1', '推荐'),
    ];
    final store = await openStore();
    await store.setSource('alpha');
    Widget build() => AppScope(
      repository: repository,
      formFactor: FormFactor.phone,
      child: MaterialApp(
        home: CategoryHubPage(
          repository: repository,
          store: store,
          source: SourceSite.byId(store.source),
          embedded: true,
        ),
      ),
    );
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    expect(find.text('阿尔法站源'), findsOneWidget);
    // 模拟在「我的」页切源后 AppShell 用新 source 重建分类页。
    await store.setSource('beta');
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    expect(find.text('贝塔站源'), findsOneWidget);
    expect(
      repository.catalogRequests.any((r) => r.startsWith('beta|')),
      isTrue,
    );
  });
}
