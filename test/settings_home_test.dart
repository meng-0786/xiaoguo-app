import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/settings/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('设置首页三组圆角卡片：十项功能、彩色图标与实际状态摘要', (tester) async {
    tester.view.physicalSize = const Size(500, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = await openStore();
    final repository = FakeRepository();
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        version: '3.0.0',
        child: MaterialApp(home: SettingsPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();

    for (final heading in ['基础体验', '源与连接', '数据与诊断', '应用']) {
      expect(find.text(heading), findsOneWidget);
    }
    // 对齐 HGhubX 3.10.4：设置首页四个分组共 8 项，组内连续圆角卡。
    expect(find.byType(Divider), findsNWidgets(4));
    for (final group in [
      'appearance',
      'playback',
      'content',
      'sources',
      'lan',
      'network',
      'storage',
      'about',
    ]) {
      expect(
        find.byKey(ValueKey('settings-home-$group')),
        findsOneWidget,
        reason: '设置首页缺少 $group',
      );
    }
    for (final hidden in [
      'danmaku',
      'download',
      'data',
      'diagnostics',
      'privacy',
      'users',
    ]) {
      expect(
        find.byKey(ValueKey('settings-home-$hidden')),
        findsNothing,
        reason: '$hidden 应该并入其它项',
      );
    }
    expect(find.text('网络与安全'), findsOneWidget);
    expect(find.text('视频源'), findsOneWidget);
    expect(find.text('局域网互联'), findsOneWidget);
    expect(find.text('存储与诊断'), findsOneWidget);
    expect(find.text('更新与关于'), findsOneWidget);
    expect(find.text('内容偏好'), findsOneWidget);
    expect(find.text('未设置屏蔽'), findsOneWidget);
    expect(find.textContaining('玻璃效果：'), findsNothing);
    // 摘要按 HGhubX 3.10.4 收短，在同一行右对齐，不再被省略号截断。
    expect(find.text('优先高清'), findsOneWidget);
    expect(find.text('跟随 · 简体中文 · 首页'), findsOneWidget);
    expect(find.textContaining('/ ${store.cacheLimitMb} MB'), findsOneWidget);
  });

  testWidgets('手机外观页按 HGhubX 3.10.4 精简为五项，旧功能入口已移除', (tester) async {
    tester.view.physicalSize = const Size(500, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = await openStore();
    expect(store.playbackPreferences.quality, 0);
    await tester.pumpWidget(
      AppScope(
        repository: FakeRepository(),
        formFactor: FormFactor.phone,
        version: '3.0.0',
        child: MaterialApp(home: SettingsPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-home-appearance')));
    await tester.pumpAndSettle();
    // 设置首页改成原地展开，不再跳到另一个页面。
    expect(
      find.byKey(const ValueKey('settings-inline-appearance')),
      findsOneWidget,
    );
    for (final label in ['外观模式', '字体加粗', '按键震动反馈', '启动时打开的页面', '语言']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // HGhubX 没有的这些外观旧设置全部移除了入口。
    for (final label in [
      '纯黑深色模式',
      '关怀大字模式',
      '玻璃效果',
      '跟随系统取色',
      '预设色板',
      '手机列表布局',
      '发现页显示横幅卡片',
      '界面模式',
      'OLED 防烧屏',
      '在主页显示模糊封面按钮',
      '模糊所有界面的封面',
      '开屏自动模糊封面',
    ]) {
      expect(find.text(label), findsNothing, reason: label);
    }
    expect(find.byKey(const ValueKey('appearance-glass-effect')), findsNothing);
    expect(find.byKey(const ValueKey('appearance-theme-mode')), findsOneWidget);
    expect(find.text('跟随'), findsNWidgets(2));
    expect(find.text('浅色'), findsOneWidget);
    expect(find.text('深色'), findsOneWidget);
  });
}
