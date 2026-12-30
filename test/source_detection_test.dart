import 'package:duanju_app/core_bridge.dart';
import 'package:duanju_app/local_store.dart';
import 'package:duanju_app/models.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/widgets/source_speed_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _ProbeRepo extends FakeRepository {
  _ProbeRepo(this.fail);
  final Set<String> fail;
  final probes = <String>[];
  final removed = <String>[];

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
    probes.add(source);
    if (fail.contains(source)) throw AppFailure('连接被拒绝：$source');
    return CatalogPage([]);
  }

  @override
  Future<void> uninstallModule(String id) async {
    removed.add(id);
  }
}

Widget _harness(_ProbeRepo repo, LocalStore store) => AppScope(
  repository: repo,
  formFactor: FormFactor.phone,
  child: MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: FilledButton(
            onPressed: () => showSourceSpeedRanking(
              context,
              sources: [SourceSite.byId('ok'), SourceSite.byId('bad')],
              repository: repo,
              store: store,
            ),
            child: const Text('检测'),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  setUp(() {
    SourceSite.install(const [
      SourceSite('ok', '正常站源', ''),
      SourceSite('bad', '坏站源', ''),
    ]);
  });

  testWidgets('一键检测摘要：已检测 x/y、通过 / 未通过、失败原因，可重试失败项', (tester) async {
    final store = await openStore();
    final repo = _ProbeRepo({'bad'});
    await tester.pumpWidget(_harness(repo, store));
    await tester.tap(find.text('检测'));
    await tester.pumpAndSettle();
    expect(find.text('已检测 2/2 · 通过 1 · 未通过 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('speed-error-bad')), findsOneWidget);
    expect(find.textContaining('连接被拒绝：bad'), findsOneWidget);
    expect(find.byKey(const ValueKey('speed-retry-failed')), findsOneWidget);
    expect(find.byKey(const ValueKey('speed-clean-failed')), findsOneWidget);

    // 重试只重新探测未通过的那个；好了以后失败按钮消失。
    repo.fail.clear();
    repo.probes.clear();
    await tester.tap(find.byKey(const ValueKey('speed-retry-failed')));
    await tester.pumpAndSettle();
    expect(repo.probes, ['bad']);
    expect(find.text('已检测 2/2 · 通过 2 · 未通过 0'), findsOneWidget);
    expect(find.byKey(const ValueKey('speed-retry-failed')), findsNothing);
    expect(find.byKey(const ValueKey('speed-error-bad')), findsNothing);
  });

  testWidgets('清理未通过：要二次确认，只卸未通过的站源', (tester) async {
    final store = await openStore();
    final repo = _ProbeRepo({'bad'});
    await tester.pumpWidget(_harness(repo, store));
    await tester.tap(find.text('检测'));
    await tester.pumpAndSettle();
    expect(find.text('已检测 2/2 · 通过 1 · 未通过 1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('speed-clean-failed')));
    await tester.pumpAndSettle();
    expect(find.text('清理未通过的 1 个站源？'), findsOneWidget);
    expect(repo.removed, isEmpty);
    await tester.tap(find.byKey(const ValueKey('speed-clean-confirm')));
    await tester.pumpAndSettle();
    expect(repo.removed, ['bad']);
    expect(find.byKey(const ValueKey('speed-row-bad')), findsNothing);
    expect(find.byKey(const ValueKey('speed-row-ok')), findsOneWidget);
    expect(find.text('已检测 1/1 · 通过 1 · 未通过 0'), findsOneWidget);
  });
}
