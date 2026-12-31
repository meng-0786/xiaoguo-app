import 'package:duanju_app/ui/home/playback_settings_panel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Feed 播放设置默认值符合用户特别要求', () {
    final settings = FeedPlaybackSettings();
    expect(settings.swipeEpisode, isTrue);
    expect(settings.muted, isTrue);
    expect(settings.danmaku, isFalse);
    expect(settings.preferHighDefinition, isTrue);
    expect(settings.quality, '高清');
    expect(settings.fit, '适应');
    expect(settings.autoplay, '仅同剧');
    expect(settings.speed, 1.0);
    expect(settings.sleep, '关');
  });

  test('Feed 设置 JSON 可完整保存并读回', () {
    final settings = FeedPlaybackSettings()
      ..swipeEpisode = false
      ..muted = false
      ..preferHighDefinition = false
      ..quality = '标清'
      ..fit = '铺满'
      ..autoplay = '连续播放'
      ..speed = 1.5
      ..sleep = '30分';
    final restored = FeedPlaybackSettings()..applyJson(settings.toJson());
    expect(restored.swipeEpisode, isFalse);
    expect(restored.muted, isFalse);
    expect(restored.preferHighDefinition, isFalse);
    expect(restored.quality, '标清');
    expect(restored.fit, '铺满');
    expect(restored.autoplay, '连续播放');
    expect(restored.speed, 1.5);
    expect(restored.sleep, '30分');
  });
}
