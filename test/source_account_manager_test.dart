import 'package:duanju_app/models.dart';
import 'package:duanju_app/source_account.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/settings/source_account_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _AccountRepository extends FakeRepository {
  SourceAccount current = const SourceAccount(
    loggedIn: true,
    name: '测试账号',
    hint: '这是模块登录说明',
  );
  int reads = 0;
  int logouts = 0;

  @override
  Future<SourceAccount> sourceAccount(String source) async {
    reads++;
    return current;
  }

  @override
  Future<SourceAccount> sourceAccountLogout(String source) async {
    logouts++;
    current = const SourceAccount(hint: '这是模块登录说明');
    return current;
  }
}

void main() {
  testWidgets('已登录按钮先进入登录管理，可查看状态并明确退出登录', (tester) async {
    final repository = _AccountRepository();
    final store = await openStore();
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SourceAccountButton(
                source: 'tangxin',
                sourceName: '糖心Vlog',
                admin: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('已登录（测试账号）'), findsOneWidget);
    await tester.tap(find.textContaining('已登录（测试账号）'));
    await tester.pumpAndSettle();
    expect(find.text('登录管理 · 糖心Vlog'), findsOneWidget);
    expect(find.text('当前状态：已登录'), findsOneWidget);
    expect(find.text('账号：测试账号'), findsOneWidget);
    expect(find.text('这是模块登录说明'), findsOneWidget);
    expect(repository.logouts, 0);

    final beforeRefresh = repository.reads;
    await tester.tap(
      find.byKey(const ValueKey('source-account-status-refresh')),
    );
    await tester.pumpAndSettle();
    expect(repository.reads, beforeRefresh + 1);
    expect(find.text('状态已刷新'), findsOneWidget);
    expect(repository.logouts, 0);

    await tester.tap(
      find.byKey(const ValueKey('source-account-logout-confirm')),
    );
    await tester.pumpAndSettle();
    expect(repository.logouts, 1);
    expect(find.text('登录管理 · 糖心Vlog'), findsNothing);
    expect(find.text('登录'), findsOneWidget);
  });

  testWidgets('模块菜单的账号管理入口对已登录账号打开管理框', (tester) async {
    final repository = _AccountRepository();
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                key: const ValueKey('open-account-management'),
                onPressed: () {
                  showSourceAccountManager(
                    context,
                    source: 'tangxin',
                    sourceName: '糖心Vlog',
                  );
                },
                child: const Text('账号管理'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-account-management')));
    await tester.pumpAndSettle();
    expect(find.text('登录管理 · 糖心Vlog'), findsOneWidget);
    expect(find.text('当前状态：已登录'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('source-account-logout-confirm')),
      findsOneWidget,
    );
    expect(repository.logouts, 0);
  });
}
