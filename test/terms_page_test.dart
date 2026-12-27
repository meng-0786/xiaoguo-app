import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/terms_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('首次条款：全选后同意按钮立即可用，不再倒计时', (tester) async {
    tester.view.physicalSize = const Size(500, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = await openStore();
    await tester.pumpWidget(
      AppScope(
        repository: FakeRepository(),
        formFactor: FormFactor.phone,
        child: MaterialApp(home: TermsPage(store: store)),
      ),
    );
    await tester.pump();
    expect(find.textContaining('秒'), findsNothing);
    FilledButton agree() =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, '同意并继续'));
    expect(agree().onPressed, isNull);
    expect(find.text('全选'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('terms-select-all')));
    await tester.pump();
    // 不等待任何秒数，全选后按钮已经可点。
    expect(agree().onPressed, isNotNull);
    expect(tester.widget<Checkbox>(find.byType(Checkbox).last).value, isTrue);
    await tester.tap(find.byKey(const ValueKey('terms-select-all')));
    await tester.pump();
    expect(agree().onPressed, isNull);
    expect(tester.widget<Checkbox>(find.byType(Checkbox).last).value, isFalse);
  });
}
