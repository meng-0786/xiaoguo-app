import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/settings/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('设置搜索能搜到具体设置名：搜「静音」出现播放组的静音项和命中分类', (tester) async {
    tester.view.physicalSize = const Size(500, 5000);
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

    await tester.enterText(
      find.byKey(const ValueKey('settings-search-field')),
      '静音',
    );
    await tester.pumpAndSettle();

    expect(find.text('没有找到相关设置'), findsNothing);
    expect(find.byKey(const ValueKey('settings-home-playback')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-home-appearance')), findsNothing);
    // 命中「启动时静音」的常用播放分类和命中「静音按钮」的界面与控件分类。
    expect(find.byKey(const ValueKey('settings-start-muted')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-playback-category-common')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-playback-category-controls')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-feed-button-mute')),
      findsOneWidget,
    );
    // 没有命中的分类不该显示出来。
    expect(
      find.byKey(const ValueKey('settings-playback-category-engine')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('settings-buffer-mode')),
      findsNothing,
    );

    // 搜索命中时分组默认展开，再点一下能收起来，再点又展开。
    await tester.tap(find.byKey(const ValueKey('settings-home-playback')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-start-muted')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('settings-home-playback')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-start-muted')), findsOneWidget);
    // 命中的分类标题也能收起/展开。
    await tester.tap(
      find.byKey(const ValueKey('settings-playback-category-common')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-start-muted')), findsNothing);
    expect(find.byKey(const ValueKey('settings-feed-button-mute')), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('settings-playback-category-common')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-start-muted')), findsOneWidget);
  });

  testWidgets('设置搜索：搜「硬件解码」只留下命中的引擎与缓冲分类', (tester) async {
    tester.view.physicalSize = const Size(500, 5000);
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

    await tester.enterText(
      find.byKey(const ValueKey('settings-search-field')),
      '硬件解码',
    );
    await tester.pumpAndSettle();

    expect(find.text('没有找到相关设置'), findsNothing);
    expect(find.byKey(const ValueKey('settings-home-playback')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-playback-category-engine')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('settings-decoder')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-playback-category-common')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('settings-playback-category-controls')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const ValueKey('settings-playback-category-engine')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-decoder')), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('settings-playback-category-engine')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-decoder')), findsOneWidget);
  });

  testWidgets('设置→播放：自动连播恢复一排三选项，不再用两列网格', (tester) async {
    tester.view.physicalSize = const Size(500, 5000);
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

    final pause = find.text('播完暂停');
    final sameShow = find.text('仅同剧');
    final continuous = find.text('连续播放');
    expect(pause, findsOneWidget);
    expect(sameShow, findsOneWidget);
    expect(continuous, findsOneWidget);
    final y = tester.getCenter(pause).dy;
    expect(tester.getCenter(sameShow).dy, y);
    expect(tester.getCenter(continuous).dy, y);
    expect(
      find.byKey(const ValueKey('settings-autoplay-option-播完暂停')),
      findsNothing,
    );

    await tester.tap(pause);
    await tester.pumpAndSettle();
    expect(store.playbackPreferences.autoAdvance, isFalse);
    await tester.tap(continuous);
    await tester.pumpAndSettle();
    expect(store.playbackPreferences.autoAdvance, isTrue);
    expect(store.feedPlaybackSettings['autoplay'], '连续播放');
  });
}
