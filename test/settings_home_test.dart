import 'package:duanju_app/models.dart';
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
    // 对齐 HGhubX：设置首页四个分组，组内连续白色圆角卡。
    expect(find.byType(Divider), findsNWidgets(7));
    for (final group in [
      'appearance',
      'playback',
      'danmaku',
      'download',
      'storage',
      'data',
      'network',
      'users',
      'about',
      'diagnostics',
    ]) {
      expect(
        find.byKey(ValueKey('settings-home-$group')),
        findsOneWidget,
        reason: '设置首页缺少 $group',
      );
    }
    // 额外保留 Mnyyds 的无痕隐私入口，不丢原有能力。
    expect(find.byKey(const ValueKey('settings-home-privacy')), findsOneWidget);
    expect(find.text('备份'), findsOneWidget);
    expect(find.text('网络与安全'), findsOneWidget);
    expect(find.textContaining('玻璃效果：'), findsOneWidget);
    final playback = store.playbackPreferences;
    final quality = playback.quality == 0 ? '自动（优先高清）' : '${playback.quality}P';
    expect(find.text('ExoPlayer · 1.0× · $quality'), findsOneWidget);
    expect(
      find.textContaining('· ${(playback.danmakuOpacity * 100).round()}%'),
      findsOneWidget,
    );
    expect(find.textContaining('同时下载 2 集'), findsOneWidget);
    expect(find.text('下载目录、清理缓存、删除全部数据'), findsOneWidget);

    // 分组详情仍保留原功能：诊断里能看到调试日记与兼容规则。
    await tester.tap(find.byKey(const ValueKey('settings-home-diagnostics')));
    await tester.pumpAndSettle();
    expect(find.text('播放调试日记'), findsOneWidget);
    expect(find.text('导出已学兼容规则'), findsOneWidget);
  });

  testWidgets('手机外观页按官方分组，玻璃效果可选自动/液态/毛玻璃/关闭', (tester) async {
    tester.view.physicalSize = const Size(500, 1800);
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
    for (final label in [
      '语言',
      '主题模式',
      '纯黑深色模式',
      '关怀大字模式',
      '玻璃效果',
      '跟随系统取色',
      '预设色板',
      '手机列表布局',
      '发现页显示横幅卡片',
      '界面模式',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // 封面模糊设置已废弃（封面直接显示），不应再出现在外观页。
    expect(find.text('在主页显示模糊封面按钮'), findsNothing);
    expect(find.text('模糊所有界面的封面'), findsNothing);
    expect(find.text('开屏自动模糊封面'), findsNothing);
    expect(find.text('三列海报'), findsOneWidget);
    expect(find.text('自动 · 液态玻璃已启用'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('appearance-glass-effect')));
    await tester.pumpAndSettle();
    for (final key in ['auto', 'liquid', 'frosted', 'off']) {
      expect(find.byKey(ValueKey('glass-effect-$key')), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('glass-effect-frosted')));
    await tester.pumpAndSettle();
    expect(store.dockPreferences.material.name, 'frosted');
    expect(find.text('毛玻璃已启用'), findsOneWidget);
  });
}
