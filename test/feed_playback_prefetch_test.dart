import 'dart:async';

import 'package:duanju_app/feed_playback_prefetch.dart';
import 'package:duanju_app/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _PrefetchRepository extends FakeRepository {
  final calls = <String>[];
  final released = <String>[];
  final gate = Completer<PlaybackPlan>();

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) {
    calls.add('${drama.id}/${episode.number}/$quality');
    return gate.future;
  }

  @override
  Future<void> release(String session) async {
    released.add(session);
  }
}

void main() {
  final episode = Episode({'currentEpisode': 1}, 1);
  final show = drama('feed-show');

  test('下一条视频只解析一次，取走后不再重复或误释放', () async {
    final repository = _PrefetchRepository();
    final prefetch = FeedPlaybackPrefetch(repository);
    prefetch.prefetch(show, episode, quality: 1080);
    prefetch.prefetch(show, episode, quality: 1080);
    expect(repository.calls, ['${show.id}/1/1080']);
    repository.gate.complete(
      const PlaybackPlan(url: 'https://media.test/1', session: 's1'),
    );
    final plan = await prefetch.take(show, episode, quality: 1080);
    expect(plan?.session, 's1');
    expect(repository.released, isEmpty);
    expect(await prefetch.take(show, episode, quality: 1080), isNull);
    expect(repository.calls, hasLength(1));
  });

  test('预解析还在进行时 take 会等同一个请求，不再次 resolve', () async {
    final repository = _PrefetchRepository();
    final prefetch = FeedPlaybackPrefetch(repository);
    prefetch.prefetch(show, episode, quality: 1080);
    final taking = prefetch.take(show, episode, quality: 1080);
    await Future<void>.delayed(Duration.zero);
    expect(repository.calls, hasLength(1));
    repository.gate.complete(
      const PlaybackPlan(url: 'https://media.test/1', session: 's1'),
    );
    expect((await taking)?.session, 's1');
    expect(repository.calls, hasLength(1));
  });

  test('快过期的预解析 plan 不使用，取用时释放', () async {
    var now = DateTime.utc(2027, 1, 2);
    final repository = _PrefetchRepository();
    final prefetch = FeedPlaybackPrefetch(repository, now: () => now);
    prefetch.prefetch(show, episode, quality: 1080);
    repository.gate.complete(
      PlaybackPlan(
        url: 'https://media.test/1',
        session: 's-expiring',
        expiresAt: now.add(const Duration(seconds: 6)).millisecondsSinceEpoch,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    now = now.add(const Duration(seconds: 2));
    expect(await prefetch.take(show, episode, quality: 1080), isNull);
    expect(repository.released, ['s-expiring']);
  });

  test('页面销毁会释放已准备和晚到的 plan', () async {
    final repository = _PrefetchRepository();
    final prefetch = FeedPlaybackPrefetch(repository);
    prefetch.prefetch(show, episode, quality: 1080);
    prefetch.dispose();
    repository.gate.complete(
      const PlaybackPlan(url: 'https://media.test/1', session: 's-late'),
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(repository.released, ['s-late']);
  });
}
