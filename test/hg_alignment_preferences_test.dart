import 'package:duanju_app/playback_preferences.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('HGhubX 对齐的新增偏好可保存并读回', () {
    const preferences = PlaybackPreferences(
      speed: 5.0,
      preferHighDefinition: false,
      playbackEngineMode: PlaybackEngineMode.compat,
      danmakuAutoLoad: false,
      danmakuMaxOnScreen: 120,
      danmakuBlockTop: true,
      danmakuBlockBottom: true,
      danmakuBlockScroll: true,
      danmakuBlockColor: true,
      danmakuOffsetMs: 1500,
      danmakuCoverage: DanmakuCoverage.threeQuarters,
    );
    final restored = PlaybackPreferences.fromJson(preferences.toJson());
    expect(restored.speed, 5.0);
    expect(restored.preferHighDefinition, isFalse);
    expect(restored.playbackEngineMode, PlaybackEngineMode.compat);
    expect(restored.danmakuAutoLoad, isFalse);
    expect(restored.danmakuMaxOnScreen, 120);
    expect(restored.danmakuBlockTop, isTrue);
    expect(restored.danmakuBlockBottom, isTrue);
    expect(restored.danmakuBlockScroll, isTrue);
    expect(restored.danmakuBlockColor, isTrue);
    expect(restored.danmakuOffsetMs, 1500);
    expect(restored.danmakuCoverage, DanmakuCoverage.threeQuarters);
  });

  test('旧的偏好默认值不变，非法的同屏上限回退 50', () {
    final defaults = PlaybackPreferences.fromJson(const {});
    expect(defaults.preferHighDefinition, isTrue);
    expect(defaults.playbackEngineMode, PlaybackEngineMode.auto);
    expect(defaults.danmakuAutoLoad, isTrue);
    expect(defaults.danmakuMaxOnScreen, 50);
    expect(defaults.danmakuBlockTop, isFalse);
    expect(defaults.danmakuOffsetMs, 0);
    expect(
      PlaybackPreferences.fromJson(const {
        'danmakuMaxOnScreen': 999,
      }).danmakuMaxOnScreen,
      50,
    );
  });
}
