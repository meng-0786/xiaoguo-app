import 'dart:io';

import 'package:duanju_app/channels/channel_models.dart';
import 'package:duanju_app/channels/channel_public_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('public t.me/s parser (real fixture)', () {
    late ChannelFeed feed;
    setUpAll(() {
      final html = File(
        'test/fixtures/tme_telegram_sample.html',
      ).readAsStringSync();
      feed = parsePublicChannelPage(html, username: 'telegram');
    });

    test('reads channel header and page cursor', () {
      expect(feed.recognized, isTrue);
      expect(feed.title, 'Telegram News');
      expect(feed.username, 'telegram');
      expect(feed.avatar, startsWith('https://'));
      expect(feed.description, contains('official Telegram'));
      expect(feed.posts, hasLength(20));
      expect(feed.nextBefore, 441);
    });

    test('parses video direct url, poster, duration, views and date', () {
      final post = feed.posts.firstWhere((p) => p.messageId == 441);
      expect(post.channelUsername, 'telegram');
      expect(post.text, startsWith('Bot-to-Bot Communication.'));
      expect(post.views, 1910000);
      expect(post.date?.toUtc(), DateTime.utc(2026, 5, 14, 16, 8, 31));
      expect(post.videos, hasLength(1));
      final video = post.videos.single;
      expect(video.hasDirectUrl, isTrue);
      expect(video.url, startsWith('https://cdn1.telesco.pe/file/'));
      expect(video.url, contains('.mp4?token='));
      expect(video.thumbnail, startsWith('https://'));
      expect(video.durationSeconds, 6);
      expect(video.needsLogin, isFalse);
      expect(post.links, contains('https://t.me/telegram/440'));
    });

    test('parses photo posts and keeps newest first', () {
      final photoPost = feed.posts.firstWhere((p) => p.messageId == 452);
      expect(photoPost.photos, isNotEmpty);
      expect(photoPost.photos.first, startsWith('https://'));
      expect(photoPost.views, greaterThan(0));
      expect(feed.posts.first.messageId, greaterThan(feed.posts.last.messageId));
    });

    test('unknown/generic page is not recognised as a channel preview', () {
      final parsed = parsePublicChannelPage(
        '<html><head><title>Telegram</title></head><body>'
        '<div>If you have Telegram, you can contact @nobody</div></body></html>',
        username: 'nobody',
      );
      expect(parsed.recognized, isFalse);
      expect(parsed.posts, isEmpty);
    });

    test('tangxinapp landing page is a valid public channel without t.me/s preview', () {
      final html = File(
        'test/fixtures/tme_channel_landing_sample.html',
      ).readAsStringSync();
      final parsed = parsePublicChannelPage(html, username: 'tangxinapp');
      expect(parsed.recognized, isTrue);
      expect(parsed.webPreviewUnavailable, isTrue);
      expect(parsed.title, '糖心Vlog');
      expect(parsed.username, 'tangxinapp');
      expect(parsed.avatar, startsWith('https://'));
      expect(parsed.posts, isEmpty);
    });

    test('a video without a direct src is marked needsLogin', () {
      const html =
          '<div class="tgme_channel_history">'
          '<div class="tgme_widget_message" data-post="demo/7">'
          '<a class="tgme_widget_message_video_player">'
          '<i class="tgme_widget_message_video_thumb" '
          'style="background-image:url(\'https://cdn.test/poster.jpg\')"></i>'
          '<div class="message_media_not_supported_wrap">'
          'This media is not supported in your browser</div>'
          '</a>'
          '<div class="tgme_widget_message_text">Caption</div>'
          '</div></div>';
      final parsed = parsePublicChannelPage(html, username: 'demo');
      expect(parsed.posts, hasLength(1));
      final video = parsed.posts.single.videos.single;
      expect(video.hasDirectUrl, isFalse);
      expect(video.needsLogin, isTrue);
      expect(video.thumbnail, 'https://cdn.test/poster.jpg');
    });

    test('parses text, inline buttons and external link domains', () {
      const html =
          '<div class="tgme_channel_history">'
          '<div class="tgme_widget_message" data-post="demo/8">'
          '<div class="tgme_widget_message_text">hello<br>world '
          '<a href="https://example.com/a">site</a></div>'
          '<a class="tgme_widget_message_inline_button" href="https://promo.example.net/x">'
          '<div>Join promo</div></a>'
          '</div></div>';
      final parsed = parsePublicChannelPage(html, username: 'demo');
      final post = parsed.posts.single;
      expect(post.text, contains('hello\nworld'));
      expect(post.buttons, hasLength(1));
      expect(post.buttons.single.text, 'Join promo');
      expect(post.buttons.single.url, 'https://promo.example.net/x');
      expect(post.linkHosts, containsAll(['example.com', 'promo.example.net']));
      expect(post.externalHosts, contains('example.com'));
    });
  });

  group('input normalisation', () {
    test('username inputs', () {
      expect(normalizeChannelUsername('@Telegram'), 'telegram');
      expect(normalizeChannelUsername('t.me/Telegram'), 'telegram');
      expect(normalizeChannelUsername('https://t.me/s/telegram?before=1'), 'telegram');
      expect(normalizeChannelUsername('telegram.me/telegram/'), 'telegram');
      expect(isValidChannelUsername('telegram'), isTrue);
      expect(isValidChannelUsername('bad name'), isFalse);
      expect(isValidChannelUsername('ab'), isFalse);
    });

    test('invite links are separated from public usernames', () {
      expect(extractChannelInviteLink('t.me/+AbCdEf'), 'https://t.me/+AbCdEf');
      expect(
        extractChannelInviteLink('https://t.me/joinchat/AbCdEf'),
        'https://t.me/joinchat/AbCdEf',
      );
      expect(normalizeChannelUsername('t.me/+AbCdEf'), '');
      expect(extractChannelInviteLink('telegram'), '');
    });

    test('t.me base url validation', () {
      expect(normalizeChannelBaseUrl('https://t.me/'), 'https://t.me');
      expect(normalizeChannelBaseUrl('t.me'), 'https://t.me');
      expect(normalizeChannelBaseUrl('ftp://t.me'), '');
      expect(normalizeChannelBaseUrl('not a url'), '');
      // 频道链接不能填进「t.me 网页访问地址」：这里只接受站点根地址。
      expect(normalizeChannelBaseUrl('https://t.me/tangxinapp'), '');
      expect(normalizeChannelBaseUrl('https://t.me/?before=1'), '');
      expect(normalizeChannelBaseUrl('https://t.me'), 'https://t.me');
    });
  });

  group('rules and ad detection', () {
    ChannelPost post({String text = '', List<ChannelLinkButton> buttons = const []}) =>
        ChannelPost(
          channelUsername: 'demo',
          messageId: 1,
          text: text,
          buttons: buttons,
          links: [for (final b in buttons) b.url],
        );

    test('keyword / regex / domain rules', () {
      final p = post(
        text: 'New episode out now',
        buttons: const [ChannelLinkButton(text: 'more', url: 'https://sub.promo.example.com/a')],
      );
      expect(const ChannelRule(type: ChannelRuleType.keyword, pattern: 'EPISODE').matches(p), isTrue);
      expect(const ChannelRule(type: ChannelRuleType.keyword, pattern: 'missing').matches(p), isFalse);
      expect(const ChannelRule(type: ChannelRuleType.regex, pattern: r'episode\s+out').matches(p), isTrue);
      expect(const ChannelRule(type: ChannelRuleType.domain, pattern: 'example.com').matches(p), isTrue);
      expect(const ChannelRule(type: ChannelRuleType.domain, pattern: 'amp.example.com').matches(p), isFalse);
    });

    test('rule validation', () {
      expect(const ChannelRule(type: ChannelRuleType.keyword, pattern: '').validate(), isNotEmpty);
      expect(const ChannelRule(type: ChannelRuleType.regex, pattern: '([a-z').validate(), isNotEmpty);
      expect(const ChannelRule(type: ChannelRuleType.domain, pattern: 'https://x.com').validate(), isNotEmpty);
      expect(const ChannelRule(type: ChannelRuleType.domain, pattern: 'example.com').validate(), isEmpty);
    });

    test('ads: marker, promo words, external button', () {
      final marked = post(text: '【广告】最新产品');
      expect(marked.isAd(), isTrue);
      expect(marked.adSignals(), contains('广告标记'));

      final promo = post(text: '限时优惠，加微信领取');
      expect(promo.adSignals(), contains('推广词'));

      final external = post(
        text: 'a normal post',
        buttons: const [ChannelLinkButton(text: '打开', url: 'https://shop.example.com/x')],
      );
      expect(external.adSignals(), contains('外链按钮'));

      final normal = post(text: '今天更新了新功能，欢迎查看');
      expect(normal.adSignals(), isEmpty);
      expect(normal.isAd(), isFalse);

      final internal = post(
        text: 'post',
        buttons: const [ChannelLinkButton(text: '打开原帖', url: 'https://t.me/demo/1')],
      );
      expect(internal.adSignals(), isEmpty);
    });
  });

  group('TDLib authorization state mapping', () {
    test('maps phone/code/password/ready/closed', () {
      expect(ChannelTdlibStage.fromAuthorizationType('authorizationStateWaitTdlibParameters'), ChannelTdlibStage.needParameters);
      expect(ChannelTdlibStage.fromAuthorizationType('authorizationStateWaitPhoneNumber'), ChannelTdlibStage.waitPhoneNumber);
      expect(ChannelTdlibStage.fromAuthorizationType('authorizationStateWaitCode'), ChannelTdlibStage.waitCode);
      expect(ChannelTdlibStage.fromAuthorizationType('authorizationStateWaitPassword'), ChannelTdlibStage.waitPassword);
      expect(ChannelTdlibStage.fromAuthorizationType('authorizationStateWaitOtherDeviceConfirmation'), ChannelTdlibStage.waitOtherDeviceConfirmation);
      expect(ChannelTdlibStage.fromAuthorizationType('authorizationStateReady'), ChannelTdlibStage.ready);
      expect(ChannelTdlibStage.fromAuthorizationType('authorizationStateClosed'), ChannelTdlibStage.closed);
    });
  });
}
