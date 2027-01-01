import 'dart:io';

import 'package:duanju_app/channels/channel_controller.dart';
import 'package:duanju_app/channels/channel_models.dart';
import 'package:duanju_app/channels/channel_store.dart';
import 'package:duanju_app/channels/channel_tdlib.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _settle(ChannelController controller) async {
  for (var i = 0; i < 200; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (controller.loadingKeys.isEmpty) {
      await Future<void>.delayed(Duration.zero);
      if (controller.loadingKeys.isEmpty) return;
    }
  }
}

void main() {
  late Directory dir;
  late ChannelStore store;
  late ChannelTdlibService tdlib;
  late ChannelController controller;
  late String html;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('xiaoguo-channel-controller-');
    store = ChannelStore.forFile(File('${dir.path}/channels.json'));
    tdlib = ChannelTdlibService(
      secrets: MemoryChannelSecretStorage(),
      supportDirectory: () async => dir,
    );
    html = File('test/fixtures/tme_telegram_sample.html').readAsStringSync();
    controller = ChannelController(
      store: store,
      tdlib: tdlib,
      fetcher: ChannelPublicFetcher(fetchOverride: (_) async => html),
    );
    addTearDown(() {
      controller.dispose();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
  });

  test('public preview feeds entries and counts blocked posts with rules', () async {
    await controller.initialize();
    expect(controller.initialized, isTrue);
    expect(tdlib.stage, ChannelTdlibStage.notConfigured);

    expect(await controller.subscribe('t.me/telegram'), isTrue);
    await _settle(controller);
    expect(controller.subscriptions.single.username, 'telegram');
    expect(controller.subscriptions.single.title, 'Telegram News');
    final feed = controller.feedFor('telegram');
    expect(feed, isNotNull);
    expect(feed!.posts, hasLength(20));
    expect(feed.fromTdlib, isFalse);
    expect(controller.errors, isEmpty);
    expect(controller.entries(), hasLength(20));
    expect(controller.visibleCount(), 20);
    expect(controller.blockedCount(), 0);

    await store.addRule(
      const ChannelRule(type: ChannelRuleType.keyword, pattern: 'Bot-to-Bot'),
    );
    expect(controller.blockedCount(), greaterThan(0));
    expect(controller.visibleCount(), lessThan(20));
    expect(
      controller.entries().where((e) => e.blocked).every((e) => e.reasons.any((r) => r.contains('Bot-to-Bot'))),
      isTrue,
    );

    await store.setHideMode(ChannelHideMode.hide);
    expect(store.prefs.hideMode, ChannelHideMode.hide);
  });

  test('ad detection can be switched off for rule evaluation', () async {
    final adHtml =
        '<div class="tgme_channel_history"><div class="tgme_widget_message" '
        'data-post="telegram/1"><div class="tgme_widget_message_text">'
        '【广告】加微信领取限时优惠</div></div></div>';
    final adStore = ChannelStore.forFile(File('${dir.path}/ad.json'));
    final adFetcher = ChannelController(
      store: adStore,
      tdlib: ChannelTdlibService(
        secrets: MemoryChannelSecretStorage(),
        supportDirectory: () async => dir,
      ),
      fetcher: ChannelPublicFetcher(fetchOverride: (_) async => adHtml),
    );
    addTearDown(adFetcher.dispose);
    await adFetcher.initialize();
    await adFetcher.subscribe('telegram');
    await _settle(adFetcher);
    expect(adFetcher.entries().single.adSignals, containsAll(['广告标记', '推广词']));
    expect(adFetcher.blockedCount(), 1);
    await adStore.setAdDetection(false);
    expect(adFetcher.blockedCount(), 0);
    expect(adFetcher.visibleCount(), 1);
  });

  test('tangxinapp public landing page is kept with a web-preview-unavailable notice', () async {
    final landingStore = ChannelStore.forFile(File('${dir.path}/landing.json'));
    final landingController = ChannelController(
      store: landingStore,
      tdlib: ChannelTdlibService(
        secrets: MemoryChannelSecretStorage(),
        supportDirectory: () async => dir,
      ),
      fetcher: ChannelPublicFetcher(
        fetchOverride: (_) async => File(
          'test/fixtures/tme_channel_landing_sample.html',
        ).readAsStringSync(),
      ),
    );
    addTearDown(landingController.dispose);
    await landingController.initialize();
    expect(await landingController.subscribe('https://t.me/tangxinapp'), isTrue);
    await _settle(landingController);

    expect(landingController.subscriptions.single.username, 'tangxinapp');
    expect(landingController.subscriptions.single.title, '糖心Vlog');
    final feed = landingController.feedFor('tangxinapp');
    expect(feed, isNotNull);
    expect(feed!.webPreviewUnavailable, isTrue);
    expect(feed.posts, isEmpty);
    expect(feed.title, '糖心Vlog');
    expect(landingController.errorFor('tangxinapp'), contains('糖心Vlog'));
    expect(landingController.errorFor('tangxinapp'), contains('没有为它开启网页预览'));
    expect(landingController.errorFor('tangxinapp'), isNot(contains('找不到')));
  });

  test('private invite links without TDLib login show a clear error', () async {
    await controller.initialize();
    expect(await controller.subscribe('t.me/+SecretInvite'), isTrue);
    await _settle(controller);
    final key = controller.subscriptions.single.key;
    expect(controller.feedFor(key), isNull);
    expect(controller.errorFor(key), contains('私有频道邀请链接'));
    expect(controller.entries(), isEmpty);
  });

  test('removing a channel drops its cached feed', () async {
    await controller.initialize();
    await controller.subscribe('telegram');
    await _settle(controller);
    expect(controller.feedFor('telegram'), isNotNull);
    await controller.removeSubscription('telegram');
    expect(controller.subscriptions, isEmpty);
    expect(controller.feedFor('telegram'), isNull);
  });

  test('clipboard export never includes credentials', () async {
    await controller.initialize();
    await controller.subscribe('telegram');
    await _settle(controller);
    final exported = controller.exportClipboard();
    expect(exported, contains('xiaoguo-channels'));
    expect(exported.toLowerCase(), isNot(contains('api_hash')));
    expect(exported.toLowerCase(), isNot(contains('api_id')));
    expect(exported.toLowerCase(), isNot(contains('database_encryption_key')));
  });
}
