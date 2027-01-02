import 'dart:async';

import 'core_bridge.dart';
import 'models.dart';

/// 首页 Feed 的「下一个视频」首集播放计划预解析。
///
/// 只调用 resolve（不调用 preload，因此不占用 PlaybackPreloader 的
/// `preload` 读请求 scope，也不预取媒体字节抢当前视频带宽）。当前视频
/// 出画后开始解析下一条；用户划过去时 PlaybackSession 直接使用
/// preResolvedPlan，少等一次站源 `resolve` 网络往返。
class FeedPlaybackPrefetch {
  FeedPlaybackPrefetch(this.repository, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final AppRepository repository;
  final DateTime Function() _now;
  final Map<String, Future<PlaybackPlan?>> _pending = {};
  final Map<String, PlaybackPlan> _ready = {};
  bool _closed = false;

  static String _key(Drama drama, Episode episode, int quality) =>
      '${drama.source}\u0000${drama.id}\u0000${episode.number}\u0000$quality';

  bool _expired(PlaybackPlan plan) =>
      plan.expiresAt > 0 &&
      _now().millisecondsSinceEpoch >= plan.expiresAt - 5000;

  Future<void> _release(PlaybackPlan plan) async {
    try {
      await repository.release(plan.session);
    } catch (_) {}
  }

  /// 开始解析（同一剧/集/清晰度已经解析过或正在解析时不重复请求）。
  void prefetch(Drama drama, Episode episode, {int quality = 0}) {
    if (_closed) return;
    final key = _key(drama, episode, quality);
    if (_ready.containsKey(key) || _pending.containsKey(key)) return;
    final future = repository
        .resolve(drama, episode, quality: quality)
        .then<PlaybackPlan?>((plan) async {
          if (plan.url.isEmpty || _closed || _expired(plan)) {
            await _release(plan);
            return null;
          }
          _ready[key] = plan;
          return plan;
        })
        .catchError((Object _) => null);
    late final Future<PlaybackPlan?> tracked;
    tracked = future.whenComplete(() {
      if (identical(_pending[key], tracked)) _pending.remove(key);
    });
    _pending[key] = tracked;
  }

  /// 取走预解析好的 plan：还在解析就等同一个请求，不会再次 resolve。
  Future<PlaybackPlan?> take(
    Drama drama,
    Episode episode, {
    required int quality,
  }) async {
    final key = _key(drama, episode, quality);
    final pending = _pending.remove(key);
    if (pending != null) await pending;
    final plan = _ready.remove(key);
    if (plan == null) return null;
    if (_closed || _expired(plan)) {
      await _release(plan);
      return null;
    }
    return plan;
  }

  /// 页面销毁：释放已解析但没用到的 session，晚到的结果也自动释放。
  void dispose() {
    if (_closed) return;
    _closed = true;
    for (final plan in _ready.values) {
      unawaited(_release(plan));
    }
    _ready.clear();
    final pending = List<Future<PlaybackPlan?>>.of(_pending.values);
    _pending.clear();
    for (final future in pending) {
      unawaited(
        future.then((plan) async {
          if (plan != null) await _release(plan);
        }),
      );
    }
  }
}
