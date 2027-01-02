import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  test('启动时静音开：每次启动强制静音（不受上次静音状态影响）', () async {
    final store = await openStore();
    expect(store.startMuted, isTrue);
    await store.setFeedPlaybackSettings({'muted': false});
    expect(store.homeFeedStartsMuted, isTrue);
  });

  test('关闭启动时静音：沿用上次保存的静音状态，没有保存过则不静音', () async {
    final store = await openStore();
    await store.setStartMuted(false);

    // 没有保存过 muted 时默认不静音。
    expect(store.homeFeedStartsMuted, isFalse);

    // 上次手动静音过 → 下次启动仍保持静音（记住上次状态）。
    await store.setFeedPlaybackSettings({'muted': true});
    expect(store.homeFeedStartsMuted, isTrue);

    // 上次手动取消静音 → 下次启动不静音。
    await store.setFeedPlaybackSettings({'muted': false});
    expect(store.homeFeedStartsMuted, isFalse);
  });

  test('关闭启动时静音会清掉旧的强制静音，之后手动静音仍会被记住', () async {
    final store = await openStore();
    await store.setFeedPlaybackSettings({'muted': true});
    await store.setStartMuted(false);
    expect(store.feedPlaybackSettings['muted'], isFalse);
    expect(store.homeFeedStartsMuted, isFalse);

    await store.setFeedPlaybackSettings({'muted': true});
    expect(store.homeFeedStartsMuted, isTrue);
  });
}
