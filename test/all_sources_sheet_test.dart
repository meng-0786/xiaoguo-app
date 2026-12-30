import 'package:duanju_app/core_bridge.dart';
import 'package:duanju_app/models.dart';
import 'package:duanju_app/source_health.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/explore/source_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _SourcesRepository extends FakeRepository {
  final removed = <String>[];
  final probes = <String>[];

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
    if (force) probes.add(source);
    if (source == 'slow') {
      await Future<void>.delayed(const Duration(milliseconds: 70));
    }
    if (source == 'bad') throw AppFailure('连接被拒绝');
    return CatalogPage([drama('probe', source: source)]);
  }

  @override
  Future<void> uninstallModule(String id) async {
    removed.add(id);
  }

  @override
  Future<void> controlDownloads(String command, {String id = ''}) async {}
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

  testWidgets('全部站源面板：限制级分组、真实测速排行、保留延迟与整理卸载', (tester) async {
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
    expect(find.text('全部站源'), findsOneWidget);
    expect(find.textContaining('限制级站源'), findsOneWidget);
    expect(find.textContaining('普通站源'), findsOneWidget);
    expect(find.byKey(const ValueKey('all-source-fast')), findsOneWidget);
    expect(find.byKey(const ValueKey('all-source-adult')), findsOneWidget);
    expect(find.byKey(const ValueKey('all-sources-organize')), findsOneWidget);
    expect(find.byKey(const ValueKey('all-sources-manage')), findsOneWidget);

    // 顶部测速 → 真实探测传入的站源；排行中成功升序、失败殿后。
    await tester.tap(find.byKey(const ValueKey('all-sources-speed')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('站源测速排行'), findsOneWidget);
    final fastY = tester
        .getTopLeft(find.byKey(const ValueKey('speed-row-fast')))
        .dy;
    final slowY = tester
        .getTopLeft(find.byKey(const ValueKey('speed-row-slow')))
        .dy;
    final badY = tester
        .getTopLeft(find.byKey(const ValueKey('speed-row-bad')))
        .dy;
    expect(fastY, lessThan(slowY));
    expect(slowY, lessThan(badY));
    expect(find.byKey(const ValueKey('speed-latency-fast')), findsOneWidget);
    expect(find.byKey(const ValueKey('speed-latency-bad')), findsOneWidget);
    expect(find.text('连接失败'), findsWidgets);
    final nameRect = tester.getRect(
      find.byKey(const ValueKey('speed-name-fast')),
    );
    final latencyRect = tester.getRect(
      find.byKey(const ValueKey('speed-latency-fast')),
    );
    expect(nameRect.right, lessThanOrEqualTo(latencyRect.left));
    await tester.tap(find.byKey(const ValueKey('speed-rank-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('speed-rank-close')), findsNothing);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('all-source-latency-fast')))
          .data,
      contains('ms'),
    );

    // 整理：选择限制级示例并卸载，确认后退出整理模式。
    final repository =
        tester.widget<AppScope>(find.byType(AppScope)).repository
            as _SourcesRepository;
    await tester.tap(find.byKey(const ValueKey('all-sources-organize')));
    await tester.pumpAndSettle();
    expect(find.text('整理站源'), findsOneWidget);
    expect(find.text('选择要卸载的站源'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('all-source-adult')),
      150,
    );
    await tester.tap(find.byKey(const ValueKey('all-source-adult')));
    await tester.pump();
    expect(find.text('卸载所选 (1)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('all-sources-uninstall')));
    await tester.pumpAndSettle();
    expect(find.text('卸载所选的 1 个站源？'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('all-sources-uninstall-confirm')),
    );
    await tester.pumpAndSettle();
    expect(repository.removed, ['adult']);
    expect(find.text('选择要卸载的站源'), findsNothing);
    expect(find.text('全部站源'), findsOneWidget);
  });
}
