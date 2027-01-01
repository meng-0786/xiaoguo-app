import 'package:duanju_app/channels/channel_playback.dart';
import 'package:duanju_app/core_bridge.dart';
import 'package:duanju_app/models.dart';
import 'package:duanju_app/playback_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_player.dart';
import 'support/fakes.dart';

class _CountingRepository extends FakeRepository {
  int resolves = 0;
  int fallbacks = 0;

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async {
    resolves++;
    return const PlaybackPlan(url: 'https://should-not-be-used.test/x.mp4');
  }

  @override
  Future<PlaybackPlan> fallback(PlaybackPlan current) async {
    fallbacks++;
    return current;
  }
}

void main() {
  test('adapter builds a minimal one-video drama and a pre-resolved plan', () {
    const request = ChannelMediaRequest(
      id: 'telegram:demo/42',
      title: '频道里的新视频',
      channelName: 'Demo 频道',
      channelUsername: 'demo',
      url: 'https://cdn.test/video.mp4?token=x',
      headers: {'Referer': 'https://t.me/'},
      messageId: 42,
    );
    final detail = ChannelPlaybackAdapter.buildDetail(request);
    expect(detail.drama.id, 'telegram:demo/42');
    expect(detail.drama.source, ChannelPlaybackAdapter.channelSourceId);
    expect(detail.drama.title, '频道里的新视频');
    expect(detail.drama.episodes, 1);
    expect(detail.episodes, hasLength(1));
    expect(detail.episodes.single.number, 1);
    expect(detail.seasons, isEmpty);

    final plan = ChannelPlaybackAdapter.buildPlan(request);
    expect(plan.url, 'https://cdn.test/video.mp4?token=x');
    expect(plan.headers['Referer'], 'https://t.me/');
    expect(plan.local, isFalse);
    expect(plan.session, isEmpty);
    expect(plan.hasAlternative, isFalse);
    expect(plan.hasDanmaku, isFalse);
  });

  test('adapter marks local TDLib cache files as local plans', () {
    const request = ChannelMediaRequest(
      id: 'tdlib:demo/42:123',
      title: '缓存视频',
      url: '/data/user/0/com.guoapp.app/files/tdlib_channels/video.mp4',
      local: true,
      messageId: 42,
    );
    final plan = ChannelPlaybackAdapter.buildPlan(request);
    expect(plan.local, isTrue);
    expect(plan.url, endsWith('video.mp4'));
    expect(plan.session, isEmpty);
  });

  test('session uses pre-resolved channel media without touching station resolve', () async {
    final repository = _CountingRepository();
    final store = await openStore();
    const request = ChannelMediaRequest(
      id: 'telegram:demo/42',
      title: '频道视频标题',
      channelName: 'Demo 频道',
      channelUsername: 'demo',
      url: 'https://cdn.test/channel-video.mp4',
      headers: {'Referer': 'https://t.me/'},
      messageId: 42,
    );
    final player = FakePlayer();
    final session = PlaybackSession(
      repository: repository,
      store: store,
      detail: ChannelPlaybackAdapter.buildDetail(request),
      player: player,
      index: 0,
      autoplay: true,
      preResolvedPlan: ChannelPlaybackAdapter.buildPlan(request),
      persistProgress: false,
      channelMedia: true,
    );
    addTearDown(session.dispose);
    await pumpEventQueue();

    expect(repository.resolves, 0);
    expect(player.opened, hasLength(1));
    expect(player.opened.single.uri, 'https://cdn.test/channel-video.mp4');
    expect(player.opened.single.httpHeaders?['Referer'], 'https://t.me/');
    expect(session.ready, isTrue);
    expect(session.channelMedia, isTrue);
    expect(session.persistProgress, isFalse);
    expect(session.hasPrevious, isFalse);
    expect(session.hasNext, isFalse);
    expect(session.danmakuSupported, isFalse);

    player.progress(const Duration(seconds: 7), duration: const Duration(seconds: 60));
    await session.saveProgress();
    expect(store.history, isEmpty);
    expect(store.watched(session.detail.drama.id), isNull);

    await session.retry();
    await pumpEventQueue();
    expect(repository.resolves, 0);
    expect(player.opened, hasLength(2));
    expect(player.opened.last.uri, 'https://cdn.test/channel-video.mp4');
  });
}
