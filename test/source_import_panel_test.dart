import 'package:duanju_app/ui/modules/source_import_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('导入面板：四宫格、粘贴、选分组、提交后清空', (tester) async {
    tester.view.physicalSize = const Size(500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') {
          return {'text': '【小果影视站源分享】\n标识：beta'};
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    String? gotText;
    String? gotGroup;
    String? lanGroup;
    String? fileGroup;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SourceImportPanel(
              groups: const ['我的组'],
              onImportText: (text, group) async {
                gotText = text;
                gotGroup = group;
                return true;
              },
              onPickFile: (group) async => fileGroup = group,
              onLan: (group) async => lanGroup = group,
              onCancel: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('导入视频源'), findsOneWidget);
    expect(find.text('局域网互传'), findsOneWidget);
    expect(find.text('扫码'), findsOneWidget);
    expect(find.text('粘贴'), findsOneWidget);
    expect(find.text('文件'), findsOneWidget);
    expect(find.text('不指定'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('import-paste-button')));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('import-text-field')),
    );
    expect(field.controller!.text, startsWith('【小果影视站源分享】'));

    await tester.tap(find.byKey(const ValueKey('import-group-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-group-我的组')));
    await tester.pumpAndSettle();
    expect(find.text('我的组'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('import-submit')));
    await tester.pumpAndSettle();
    expect(gotText, contains('标识：beta'));
    expect(gotGroup, '我的组');
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('import-text-field')))
          .controller!
          .text,
      isEmpty,
    );

    await tester.tap(find.byKey(const ValueKey('import-file-button')));
    await tester.pumpAndSettle();
    expect(fileGroup, '我的组');
    await tester.tap(find.byKey(const ValueKey('import-lan-button')));
    await tester.pumpAndSettle();
    expect(lanGroup, '我的组');
  });
}
