import 'package:duanju_app/module_subscriptions.dart';
import 'package:duanju_app/ui/modules/module_subscription_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryTokenStore implements ModuleSubscriptionTokenStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String subscriptionId) async => values[subscriptionId];
  @override
  Future<void> write(String subscriptionId, String token) async {
    values[subscriptionId] = token;
  }

  @override
  Future<void> delete(String subscriptionId) async {
    values.remove(subscriptionId);
  }
}

void main() {
  testWidgets('订阅源表单把 token 写入安全存储，不进 SharedPreferences', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final original = moduleSubscriptionTokenStore;
    final tokens = _MemoryTokenStore();
    moduleSubscriptionTokenStore = tokens;
    addTearDown(() => moduleSubscriptionTokenStore = original);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                key: const ValueKey('open-subscriptions'),
                onPressed: () {
                  showModuleSubscriptionManager(context, preferences);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-subscriptions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('module-subscription-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('subscription-name')),
      '私有源',
    );
    await tester.enterText(
      find.byKey(const ValueKey('subscription-url')),
      'https://github.com/acme/private',
    );
    var tokenField = tester.widget<TextField>(
      find.byKey(const ValueKey('subscription-github-token')),
    );
    expect(tokenField.obscureText, isTrue);
    await tester.enterText(
      find.byKey(const ValueKey('subscription-github-token')),
      'github_pat_secret_value',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('subscription-github-token-visibility')),
    );
    await tester.pump();
    tokenField = tester.widget<TextField>(
      find.byKey(const ValueKey('subscription-github-token')),
    );
    expect(tokenField.obscureText, isFalse);
    await tester.tap(find.byKey(const ValueKey('subscription-save')));
    await tester.pumpAndSettle();

    expect(tokens.values.values.single, 'github_pat_secret_value');
    final stored = preferences.getString(moduleSubscriptionsKey) ?? '';
    expect(stored, contains('私有源'));
    expect(stored, isNot(contains('github_pat_secret_value')));
    expect(stored, isNot(contains('githubToken')));
  });
}
