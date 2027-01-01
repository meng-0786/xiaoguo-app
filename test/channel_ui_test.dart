import 'dart:io';

import 'package:duanju_app/channels/channel_controller.dart';
import 'package:duanju_app/channels/channel_store.dart';
import 'package:duanju_app/channels/channel_tdlib.dart';
import 'package:duanju_app/ui/channels/channel_manage_page.dart';
import 'package:duanju_app/ui/channels/channel_tdlib_login_page.dart';
import 'package:duanju_app/ui/widgets/app_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late ChannelStore store;
  late ChannelTdlibService tdlib;
  late MemoryChannelSecretStorage secrets;
  late ChannelController controller;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('xiaoguo-channel-ui-');
    store = ChannelStore.forFile(File('${dir.path}/channels.json'));
    secrets = MemoryChannelSecretStorage();
    tdlib = ChannelTdlibService(
      secrets: secrets,
      supportDirectory: () async => dir,
    );
    controller = ChannelController(
      store: store,
      tdlib: tdlib,
      fetcher: ChannelPublicFetcher(
        fetchOverride: (_) async =>
            File('test/fixtures/tme_telegram_sample.html').readAsStringSync(),
      ),
    );
    await controller.initialize();
    addTearDown(() {
      controller.dispose();
      try {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      } catch (_) {
        // Windows may hold a short-lived handle to the temp file; the OS
        // cleans the temp directory later, don't fail the test for it.
      }
    });
  });

  testWidgets('channel manage page has all required sections and capsule switches', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp(home: ChannelManagePage(controller: controller)));
    await tester.pumpAndSettle();

    expect(find.text('频道管理'), findsOneWidget);
    expect(find.text('添加公开频道'), findsOneWidget);
    expect(find.text('限制级频道'), findsOneWidget);
    expect(find.text('通过 t.me/s/<频道> 网页预览读取，无需登录。'), findsOneWidget);

    final restrictedFinder = find.byKey(const ValueKey('channel-restricted-switch'));
    expect(restrictedFinder, findsOneWidget);
    expect(tester.widget<AppSwitch>(restrictedFinder).value, isFalse);
    expect(find.byType(AppSwitch), findsWidgets);
    await tester.tap(restrictedFinder);
    await tester.pump();
    expect(tester.widget<AppSwitch>(restrictedFinder).value, isTrue);

    // Scroll progressively through the management list and verify every card.
    final scrollable = find.byType(Scrollable).first;
    Future<void> reveal(String label) async {
      await tester.scrollUntilVisible(
        find.text(label),
        220,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
    }

    await reveal('屏蔽方式');
    await reveal('内置广告识别');
    expect(find.text('广告标记 / 推广词 / 外链按钮'), findsOneWidget);
    // Ad detection switch is a plain capsule AppSwitch too.
    final adSwitch = find.byKey(const ValueKey('channel-ad-detection-switch'));
    expect(adSwitch, findsOneWidget);
    expect(tester.widget<AppSwitch>(adSwitch).value, isTrue);
    await tester.tap(adSwitch);
    await tester.pump();
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && store.prefs.adDetection; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(store.prefs.adDetection, isFalse);
    await reveal('添加规则');
    await reveal('TDLib 登录与私有频道');
    expect(find.text('未填写 api_id / api_hash'), findsOneWidget);
    await reveal('t.me 网页访问地址');
    await reveal('导出到剪贴板');
    await reveal('从剪贴板导入');
    await reveal('彻底清除');
    expect(find.text('删除全部频道订阅、屏蔽规则与 TDLib 登录数据'), findsOneWidget);
  });

  testWidgets('TDLib login page renders fields and saves credentials locally without echo', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: ChannelTdlibLoginPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.text('TDLib 登录'), findsOneWidget);
    expect(find.text('未填写 api_id / api_hash'), findsOneWidget);
    expect(find.text('API 凭据'), findsOneWidget);
    expect(find.byKey(const ValueKey('tdlib-api-id-input')), findsOneWidget);
    expect(find.byKey(const ValueKey('tdlib-api-hash-input')), findsOneWidget);
    expect(find.text('仅保存到本机'), findsOneWidget);
    expect(find.text('启动 TDLib'), findsOneWidget);
    expect(find.textContaining('my.telegram.org'), findsWidgets);

    // Empty start does not attempt TDLib start and shows a clear message.
    await tester.tap(find.byKey(const ValueKey('tdlib-start')));
    await tester.pumpAndSettle();
    expect(find.textContaining('请先填写 api_id 和 api_hash'), findsOneWidget);
    expect(tdlib.stage.name, 'notConfigured');

    final hash = '0123456789abcdef0123456789abcdef';
    await tester.enterText(find.byKey(const ValueKey('tdlib-api-id-input')), '12345678');
    await tester.enterText(find.byKey(const ValueKey('tdlib-api-hash-input')), hash);
    await tester.tap(find.byKey(const ValueKey('tdlib-save-credentials')));
    await tester.pumpAndSettle();

    expect(secrets.values['api_id'], '12345678');
    expect(secrets.values['api_hash'], hash);
    expect(tdlib.hasCredentials, isTrue);
    expect(find.textContaining(hash), findsNothing);
    expect(controller.exportClipboard().toLowerCase(), isNot(contains('api_hash')));
    expect(controller.exportClipboard().toLowerCase(), isNot(contains('api_id')));
  });
}
