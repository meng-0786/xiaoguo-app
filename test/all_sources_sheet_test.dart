import 'package:duanju_app/models.dart';
import 'package:duanju_app/source_health.dart';
import 'package:duanju_app/source_modules.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/explore/source_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _SourcesRepository extends FakeRepository {
  @override
  Future<List<SourceModule>> modules() async => const [
    SourceModule(id: 'fast', name: '快站源', version: '1.2.3'),
    SourceModule(id: 'slow', name: '慢站源', version: '2.0.0'),
    SourceModule(id: 'bad', name: '坏站源'),
    SourceModule(id: 'adult', name: '限制级示例', version: '0.9'),
  ];
}

void main() {
  test('测速结果排序、状态与耗时阈值', () {
    final checks = {
      'bad': const SourceCheckResult(ok: false, elapsed: 4),
      'slow': const SourceCheckResult(ok: true, elapsed: 1500),
      'fast': const SourceCheckResult(ok: true, elapsed: 120),
    };
    expect(rankSourceChecks(checks).map((e) => e.key), ['fast', 'slow', 'bad']);
    expect(sourceHealthLabel(checks['fast']!), '连接正常');
    expect(sourceHealthLabel(checks['slow']!), '连接较慢');
    expect(sourceHealthLabel(checks['bad']!), '连接失败');
  });

  testWidgets('切换视频源：图7 紧凑样式、版本/使用中，去掉整理与测速入口', (tester) async {
    SourceSite.install(const [
      SourceSite('fast', '快站源', ''),
      SourceSite('slow', '慢站源', ''),
      SourceSite('bad', '坏站源', ''),
      SourceSite('adult', '限制级示例', '', adult: true),
    ]);
    final store = await openStore();
    expect(store.profile.admin, isTrue);
    await store.setSourceEnabled('adult', true);
    await store.setSource('fast');
    await tester.pumpWidget(
      AppScope(
        repository: _SourcesRepository(),
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => pickSource(context, store),
                  child: const Text('打开站源'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开站源'));
    await tester.pumpAndSettle();
    expect(find.text('切换视频源'), findsOneWidget);
    expect(find.text('使用中'), findsOneWidget);
    expect(find.text('v1.2.3'), findsOneWidget);
    expect(find.text('v2.0.0'), findsOneWidget);
    expect(find.text('v0.9'), findsOneWidget);
    expect(find.text('全部站源'), findsNothing);
    expect(find.textContaining('限制级站源'), findsNothing);
    expect(find.textContaining('普通站源'), findsNothing);
    expect(find.textContaining('个已启用站源'), findsNothing);
    expect(find.text('整理'), findsNothing);
    expect(find.text('整理站源'), findsNothing);
    expect(find.byKey(const ValueKey('all-source-fast')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('all-source-verify-fast')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('all-source-adult')), findsOneWidget);
    expect(find.byKey(const ValueKey('all-sources-organize')), findsNothing);
    expect(find.byKey(const ValueKey('all-sources-speed')), findsNothing);
    expect(find.byKey(const ValueKey('all-sources-edit')), findsNothing);
    expect(find.byKey(const ValueKey('all-sources-manage')), findsOneWidget);
    expect(find.byKey(const ValueKey('all-source-latency-fast')), findsNothing);
    expect(find.byKey(const ValueKey('all-sources-uninstall')), findsNothing);

    // 点非当前源直接切换并关闭弹窗。
    await tester.tap(find.byKey(const ValueKey('all-source-slow')));
    await tester.pumpAndSettle();
    expect(store.source, 'slow');
    expect(find.text('切换视频源'), findsNothing);
  });

  testWidgets('站源多时出现站源搜索，弹窗限高且列表可滚动', (tester) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SourceSite.install([
      for (var i = 0; i < 25; i++) SourceSite('s$i', '源站$i', ''),
    ]);
    final store = await openStore();
    await store.setSource('s0');
    await tester.pumpWidget(
      AppScope(
        repository: _SourcesRepository(),
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => pickSource(context, store),
                  child: const Text('打开站源'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开站源'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('all-sources-search')), findsOneWidget);
    expect(tester.getTopLeft(find.text('切换视频源')).dy, greaterThan(80));
    // 有搜索框时弹层固定高度：搜索后结果变少/变成 0 条，整个弹层也不能
    // 缩到屏幕底部（用户截图：搜「笔盒」后弹层掉下去）。
    final sheet = find.byKey(const ValueKey('all-sources-sheet'));
    final sheetSize = tester.getSize(sheet);
    final sheetTop = tester.getTopLeft(sheet).dy;
    expect(sheetSize.height, closeTo(800 * 0.82, 0.01));
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('all-source-s24')),
      200,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('all-sources-list')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.byKey(const ValueKey('all-source-s24')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('all-sources-search')),
      '源站24',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('all-source-s24')), findsOneWidget);
    expect(find.byKey(const ValueKey('all-source-s0')), findsNothing);
    expect(tester.getSize(sheet).height, sheetSize.height);
    expect(tester.getTopLeft(sheet).dy, sheetTop);
    // 没有匹配结果时弹层也停在原位置，而不是缩成一小条掉到底部。
    await tester.enterText(
      find.byKey(const ValueKey('all-sources-search')),
      '不存在的站源xyz',
    );
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的站源'), findsOneWidget);
    expect(tester.getSize(sheet).height, sheetSize.height);
    expect(tester.getTopLeft(sheet).dy, sheetTop);
    expect(tester.takeException(), isNull);
  });

  testWidgets('切换视频源支持按自定义分组筛选', (tester) async {
    SourceSite.install(const [
      SourceSite('a', '甲源', ''),
      SourceSite('b', '乙源', ''),
    ]);
    final store = await openStore();
    await store.setSource('a');
    await store.setModuleGroupOverride('b', '我的组');
    await tester.pumpWidget(
      AppScope(
        repository: _SourcesRepository(),
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => pickSource(context, store),
                  child: const Text('打开站源'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开站源'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('all-sources-group-all')), findsOneWidget);
    expect(find.byKey(const ValueKey('all-sources-group-我的组')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('all-sources-group-我的组')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('all-source-b')), findsOneWidget);
    expect(find.byKey(const ValueKey('all-source-a')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('all-sources-group-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('all-source-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('all-source-b')), findsOneWidget);
  });
}
