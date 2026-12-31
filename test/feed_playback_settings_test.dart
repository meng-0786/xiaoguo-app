import 'package:duanju_app/ui/home/playback_settings_panel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Feed 播放设置默认值符合用户特别要求', () {
    final settings = FeedPlaybackSettings();
    expect(settings.swipeEpisode, isTrue);
    expect(settings.muted, isTrue);
    expect(settings.preferHighDefinition, isTrue);
    expect(settings.quality, '高清');
    expect(settings.fit, '适应');
    expect(settings.autoplay, '仅同剧');
    expect(settings.speed, 1.0);
    expect(settings.sleep, '关');
  });
}
