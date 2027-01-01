import 'package:duanju_app/channels/channel_models.dart';
import 'package:duanju_app/channels/channel_tdlib.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('TDLib messageVideo maps file ids, thumbnail, caption, links, buttons', () {
    final post = parseTdlibMessage(
      {
        '@type': 'message',
        'id': 42,
        'date': 1700000000,
        'interaction_info': {'view_count': 1234},
        'content': {
          '@type': 'messageVideo',
          'video': {
            'duration': 12,
            'width': 720,
            'height': 1280,
            'file_name': 'clip.mp4',
            'mime_type': 'video/mp4',
            'thumbnail': {
              'file': {'id': 555, 'size': 100},
            },
            'video': {'id': 777, 'size': 123456},
          },
          'caption': {
            'text': 'hello https://example.com',
            'entities': [
              {
                'offset': 6,
                'length': 19,
                'type': {'@type': 'textEntityTypeUrl'},
              },
            ],
          },
        },
        'reply_markup': {
          '@type': 'replyMarkupInlineKeyboard',
          'rows': [
            [
              {
                'text': 'Join promo',
                'type': {
                  '@type': 'inlineKeyboardButtonTypeUrl',
                  'url': 'https://promo.example.com/x',
                },
              },
            ],
          ],
        },
      },
      username: 'demo',
      channelTitle: 'Demo 频道',
    )!;

    expect(post.fromTdlib, isTrue);
    expect(post.channelUsername, 'demo');
    expect(post.channelTitle, 'Demo 频道');
    expect(post.messageId, 42);
    expect(post.text, 'hello https://example.com');
    expect(post.views, 1234);
    expect(post.date?.toUtc(), DateTime.fromMillisecondsSinceEpoch(1700000000000, isUtc: true));
    expect(post.videos, hasLength(1));
    final video = post.videos.single;
    expect(video.isTdlib, isTrue);
    expect(video.fileId, 777);
    expect(video.thumbnailFileId, 555);
    expect(video.size, 123456);
    expect(video.durationSeconds, 12);
    expect(video.width, 720);
    expect(video.height, 1280);
    expect(video.mimeType, 'video/mp4');
    expect(video.fileName, 'clip.mp4');
    expect(video.hasDirectUrl, isFalse);
    expect(post.buttons, hasLength(1));
    expect(post.buttons.single.text, 'Join promo');
    expect(post.links, contains('https://example.com'));
    expect(post.links, contains('https://promo.example.com/x'));
    expect(post.linkHosts, contains('example.com'));
    expect(post.adSignals(), contains('外链按钮'));
    expect(
      const ChannelRule(type: ChannelRuleType.domain, pattern: 'example.com').matches(post),
      isTrue,
    );
  });

  test('TDLib messagePhoto picks the largest photo and keeps its caption', () {
    final post = parseTdlibMessage(
      {
        '@type': 'message',
        'id': 7,
        'date': 1700000100,
        'content': {
          '@type': 'messagePhoto',
          'caption': {'text': '照片说明', 'entities': []},
          'photo': {
            'sizes': [
              {
                'width': 90,
                'height': 60,
                'photo': {'id': 5, 'size': 100},
              },
              {
                'width': 1280,
                'height': 720,
                'photo': {'id': 9, 'size': 5000},
              },
            ],
          },
        },
      },
      username: 'demo',
      channelTitle: 'Demo',
    )!;
    expect(post.photoFileIds, [9]);
    expect(post.text, '照片说明');
    expect(post.videos, isEmpty);
    expect(post.views, 0);
  });

  test('TDLib document video and text messages are mapped; service messages skip', () {
    final documentVideo = parseTdlibMessage(
      {
        '@type': 'message',
        'id': 8,
        'date': 1700000200,
        'content': {
          '@type': 'messageDocument',
          'caption': {'text': 'doc caption', 'entities': []},
          'document': {
            'file_name': 'movie.mp4',
            'mime_type': 'video/mp4',
            'thumbnail': {
              'file': {'id': 31},
            },
            'document': {'id': 30, 'size': 999},
          },
        },
      },
      username: 'demo',
      channelTitle: 'Demo',
    )!;
    expect(documentVideo.videos.single.fileId, 30);
    expect(documentVideo.videos.single.fileName, 'movie.mp4');
    expect(documentVideo.videos.single.thumbnailFileId, 31);
    expect(documentVideo.text, 'doc caption');

    final text = parseTdlibMessage(
      {
        '@type': 'message',
        'id': 9,
        'date': 1700000300,
        'content': {
          '@type': 'messageText',
          'text': {'text': '纯文字', 'entities': []},
        },
      },
      username: 'demo',
      channelTitle: 'Demo',
    )!;
    expect(text.text, '纯文字');
    expect(text.videos, isEmpty);

    expect(
      parseTdlibMessage(
        {
          '@type': 'message',
          'id': 10,
          'date': 1700000400,
          'content': {'@type': 'messageChatDeletePhoto'},
        },
        username: 'demo',
        channelTitle: 'Demo',
      ),
      isNull,
    );
    expect(parseTdlibMessage(const {}, username: 'demo', channelTitle: 'Demo'), isNull);
  });
}
