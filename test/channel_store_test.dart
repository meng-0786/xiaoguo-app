import 'dart:convert';
import 'dart:io';

import 'package:duanju_app/channels/channel_models.dart';
import 'package:duanju_app/channels/channel_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('xiaoguo-channel-store-');
    file = File('${dir.path}/channels.json');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
  });

  test('adds/normalizes public channels, dedupes and validates', () async {
    final store = ChannelStore.forFile(file);
    expect(await store.addFromInput('@Telegram'), isTrue);
    expect(store.subscriptions.single.username, 'telegram');
    expect(store.subscriptions.single.restricted, isFalse);

    expect(await store.addFromInput('t.me/telegram', restricted: true), isFalse);
    expect(store.subscriptions, hasLength(1));
    expect(store.subscriptions.single.restricted, isTrue);

    await expectLater(
      store.addFromInput('t.me/+AbCd'),
      completes,
    );
    expect(store.subscriptions, hasLength(2));
    expect(store.subscriptions.last.inviteLink, 'https://t.me/+AbCd');

    await expectLater(store.addFromInput('bad name!'), throwsA(isA<ChannelException>()));
    expect(store.subscriptions, hasLength(2));
  });

  test('persists subscriptions, rules and preferences to a local file', () async {
    final store = ChannelStore.forFile(file);
    await store.addFromInput('telegram', restricted: true);
    await store.addRule(
      const ChannelRule(type: ChannelRuleType.keyword, pattern: '广告'),
    );
    await store.addRule(
      const ChannelRule(type: ChannelRuleType.domain, pattern: 'spam.example.com'),
    );
    await store.addRule(
      const ChannelRule(type: ChannelRuleType.domain, pattern: 'spam.example.com'),
    );
    await store.setAdDetection(false);
    await store.setHideMode(ChannelHideMode.hide);
    await store.setBaseUrl('https://mirror.example/');

    final reloaded = await ChannelStore.loadForFile(file);
    expect(reloaded.subscriptions, hasLength(1));
    expect(reloaded.subscriptions.single.username, 'telegram');
    expect(reloaded.subscriptions.single.restricted, isTrue);
    expect(reloaded.rules, hasLength(2));
    expect(reloaded.prefs.adDetection, isFalse);
    expect(reloaded.prefs.hideMode, ChannelHideMode.hide);
    expect(reloaded.prefs.baseUrl, 'https://mirror.example');

    final raw = await file.readAsString();
    expect(raw, isNot(contains('api_hash')));
    expect(raw, isNot(contains('apiHash')));
    expect(raw, isNot(contains('api_id')));
  });

  test('rejects invalid rules and base urls', () async {
    final store = ChannelStore.forFile(file);
    await expectLater(
      store.addRule(const ChannelRule(type: ChannelRuleType.regex, pattern: '([a-z')),
      throwsA(isA<ChannelException>()),
    );
    await expectLater(
      store.addRule(const ChannelRule(type: ChannelRuleType.domain, pattern: 'https://x.com')),
      throwsA(isA<ChannelException>()),
    );
    await expectLater(store.setBaseUrl('ftp://x'), throwsA(isA<ChannelException>()));
    expect(store.rules, isEmpty);
    expect(store.prefs.baseUrl, 'https://t.me');
  });

  test('TDLib-resolved private channels can be added and deduped by chatId', () async {
    final store = ChannelStore.forFile(file);
    expect(
      await store.addTdlibChannel(chatId: -1001234, title: '私有频道'),
      isTrue,
    );
    expect(await store.addTdlibChannel(chatId: -1001234, title: '改名后的频道'), isFalse);
    expect(store.subscriptions, hasLength(1));
    expect(store.subscriptions.single.chatId, -1001234);
    expect(store.subscriptions.single.title, '改名后的频道');
    expect(store.subscriptions.single.username, isEmpty);
  });

  test('clipboard export merges subscriptions/rules and never carries secrets', () async {
    final source = ChannelStore.forFile(file);
    await source.addFromInput('telegram');
    await source.addRule(
      const ChannelRule(type: ChannelRuleType.keyword, pattern: 'spoiler'),
    );
    await source.setHideMode(ChannelHideMode.hide);
    final exported = source.exportClipboard();
    expect(exported.toLowerCase(), isNot(contains('api_hash')));
    expect(exported.toLowerCase(), isNot(contains('api_hash'.replaceAll('_', ''))));
    expect(exported.toLowerCase(), isNot(contains('apihash')));
    expect(exported, isNot(contains('api_id')));
    expect(exported, isNot(contains('session')));
    expect(exported, isNot(contains('encryption_key')));
    final decoded = jsonDecode(exported) as Map<String, dynamic>;
    expect(decoded['format'], 'xiaoguo-channels');
    expect((decoded['subscriptions'] as List), hasLength(1));

    final target = ChannelStore.forFile(File('${dir.path}/target.json'));
    await target.addFromInput('durov');
    await target.addRule(
      const ChannelRule(type: ChannelRuleType.keyword, pattern: 'spoiler'),
    );
    final result = await target.importClipboard(exported);
    expect(result.channels, 1);
    expect(result.rules, 0);
    expect(target.subscriptions.map((s) => s.username), containsAll(['durov', 'telegram']));
    expect(target.prefs.hideMode, ChannelHideMode.hide);
  });

  test('clipboard import rejects empty and invalid payloads', () async {
    final store = ChannelStore.forFile(file);
    await expectLater(store.importClipboard(''), throwsA(isA<ChannelException>()));
    await expectLater(store.importClipboard('not json'), throwsA(isA<ChannelException>()));
    await expectLater(store.importClipboard('[]'), throwsA(isA<ChannelException>()));
    expect(store.subscriptions, isEmpty);
  });

  test('remove and clear keep the intended scope', () async {
    final store = ChannelStore.forFile(file);
    await store.addFromInput('telegram');
    await store.addFromInput('durov');
    await store.addRule(const ChannelRule(type: ChannelRuleType.keyword, pattern: 'x'));
    await store.setAdDetection(false);
    await store.removeSubscription('telegram');
    expect(store.subscriptions.map((s) => s.username), ['durov']);
    await store.clearSubscriptionsAndRules();
    expect(store.subscriptions, isEmpty);
    expect(store.rules, isEmpty);
    // 彻底清除频道/规则时保留网页地址与广告识别偏好。
    expect(store.prefs.adDetection, isFalse);
    expect(File(file.path).existsSync(), isTrue);
  });
}
