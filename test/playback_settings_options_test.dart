import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/settings/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('设置→播放：少选项控件改为名称在上、两列按钮选项在下，并可点选', (tester) async {
    tester.view.physicalSize = const Size(500, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = await openStore();
    await tester.pumpWidget(
      AppScope(
        repository: FakeRepository(),
        formFactor: FormFactor.phone,
        version: '3.9.0',
        child: MaterialApp(home: SettingsPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-home-playback')));
    await tester.pumpAndSettle();

    // 自动连播：3 个选项以每行两个的网格显示在标题下方。
    final autoplayOff = find.byKey(
      const ValueKey('settings-autoplay-option-播完暂停'),
    );
    final autoplayContinue = find.byKey(
      const ValueKey('settings-autoplay-option-连续播放'),
    );
    expect(autoplayOff, findsOneWidget);
    expect(autoplayContinue, findsOneWidget);
    expect(
      tester.getTopLeft(autoplayOff).dy,
      greaterThan(tester.getTopLeft(find.text('自动连播').first).dy),
    );
    final autoplaySame = find.byKey(
      const ValueKey('settings-autoplay-option-仅同剧'),
    );
    // 前两个选项同一行（每行两个），第三个自动换到第二行。
    expect(
      tester.getTopLeft(autoplayOff).dy,
      tester.getTopLeft(autoplaySame).dy,
    );
    expect(
      tester.getTopLeft(autoplayOff).dx,
      lessThan(tester.getTopLeft(autoplaySame).dx),
    );
    expect(
      tester.getTopLeft(autoplayContinue).dy,
      greaterThan(tester.getTopLeft(autoplayOff).dy),
    );
    await tester.tap(autoplayOff);
    await tester.pumpAndSettle();
    expect(store.playbackPreferences.autoAdvance, isFalse);
    await tester.tap(autoplayContinue);
    await tester.pumpAndSettle();
    expect(store.playbackPreferences.autoAdvance, isTrue);
    expect(store.feedPlaybackSettings['autoplay'], '连续播放');

    // 分类：引擎与缓冲默认收起，点分类标题后展开。
    final engineCategory = find.byKey(
      const ValueKey('settings-playback-category-engine'),
    );
    expect(engineCategory, findsOneWidget);
    expect(
      find.byKey(
        const ValueKey('settings-buffer-mode-option-PlaybackBufferMode.large'),
      ),
      findsNothing,
    );
    await tester.ensureVisible(engineCategory);
    await tester.tap(engineCategory);
    await tester.pumpAndSettle();

    // 播放缓冲：标准 / 大缓冲 两个按钮，选大缓冲写回偏好。
    final largeBuffer = find.byKey(
      const ValueKey('settings-buffer-mode-option-PlaybackBufferMode.large'),
    );
    expect(largeBuffer, findsOneWidget);
    await tester.scrollUntilVisible(
      largeBuffer,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(largeBuffer);
    await tester.pumpAndSettle();
    expect(store.playbackPreferences.bufferMode.name, 'large');

    final controlsCategory = find.byKey(
      const ValueKey('settings-playback-category-controls'),
    );
    await tester.ensureVisible(controlsCategory);
    await tester.tap(controlsCategory);
    await tester.pumpAndSettle();

    // 闲置时自动隐藏控件：关 / 3秒 / 5秒 / 10秒 四项网格。
    final hideFive = find.byKey(
      const ValueKey('settings-auto-hide-option-5'),
    );
    await tester.scrollUntilVisible(
      hideFive,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const ValueKey('settings-auto-hide-option-off')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-auto-hide-option-3')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-auto-hide-option-10')), findsOneWidget);
    await tester.tap(hideFive);
    await tester.pumpAndSettle();
    expect(store.autoHideControls, '5');

    // 大量选项（固定倍速 10 项等）保持原有下拉，不改。
    expect(find.byKey(const ValueKey('settings-default-speed')), findsOneWidget);
  });
}
