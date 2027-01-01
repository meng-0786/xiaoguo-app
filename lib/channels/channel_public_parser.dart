import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'channel_models.dart';

/// 解析 `t.me/s/<频道>` 公开网页预览。只做纯解析，不发起网络请求。
ChannelFeed parsePublicChannelPage(
  String source, {
  required String username,
  String baseUrl = 'https://t.me',
}) {
  final doc = html_parser.parse(source);
  final channel = username.trim().toLowerCase();
  final info = doc.querySelector('.tgme_channel_info');
  final history = doc.querySelector('.tgme_channel_history') ??
      doc.querySelector('.tgme_widget_message_wrap');
  final hasMessages = doc.querySelector('.tgme_widget_message[data-post]') != null;
  final headerTitle = _cleanText(
    doc.querySelector('.tgme_channel_info_header_title')?.text ?? '',
  );
  final landingTitle = _cleanText(doc.querySelector('.tgme_page_title')?.text ?? '');
  final pageExtra = _cleanText(doc.querySelector('.tgme_page_extra')?.text ?? '');
  final contextLink = doc.querySelector('.tgme_page_context_link[href*="/s/"]');
  var landingUsername = '';
  if (contextLink != null) {
    final segments = Uri.tryParse(contextLink.attributes['href'] ?? '')
            ?.pathSegments
            .where((s) => s.isNotEmpty)
            .toList() ??
        const <String>[];
    if (segments.isNotEmpty) landingUsername = segments.last.toLowerCase();
  }
  // 有些公开频道存在公开主页（t.me/<name> 能看到频道名/订阅数），但
  // Telegram 没有开放 t.me/s 帖子预览：/s 会 302 回 t.me/<name> 介绍页
  // （页面有「Preview channel」链回 /s）。这不是找不到频道。
  final isChannelLanding =
      info == null &&
      history == null &&
      !hasMessages &&
      landingTitle.isNotEmpty &&
      contextLink != null &&
      (landingUsername == channel ||
          pageExtra.toLowerCase().contains('subscriber') ||
          pageExtra.contains('订阅') ||
          pageExtra.contains('成员'));
  final recognized = info != null || history != null || hasMessages || isChannelLanding;
  var title = _cleanText(
    headerTitle.isNotEmpty ? headerTitle : _meta(doc, 'og:title'),
  ).replaceFirst(RegExp(r'\s*[–-]\s*Telegram$'), '');
  if (isChannelLanding && landingTitle.isNotEmpty) title = landingTitle;
  final description = _cleanText(
    doc.querySelector('.tgme_channel_info_description')?.text ?? '',
  );
  final avatar = _absoluteUrl(
    doc.querySelector('.tgme_page_photo_image img')?.attributes['src'] ??
        doc.querySelector('img.tgme_page_photo_image')?.attributes['src'] ??
        doc.querySelector('.tgme_channel_info_header .tgme_page_photo_image')
            ?.attributes['src'] ??
        '',
    baseUrl,
  );
  int? nextBefore;
  final more = doc.querySelector('.tme_messages_more');
  if (more != null) {
    nextBefore =
        int.tryParse(more.attributes['data-before'] ?? '') ??
        int.tryParse(
          Uri.tryParse(more.attributes['href'] ?? '')
                  ?.queryParameters['before'] ??
              '',
        );
  }
  final posts = <ChannelPost>[];
  for (final message in doc.querySelectorAll(
    '.tgme_widget_message[data-post]',
  )) {
    final parsed = _parseMessage(
      message,
      username: channel,
      channelTitle: title,
      baseUrl: baseUrl,
    );
    if (parsed != null) posts.add(parsed);
  }
  // 网页是从旧到新展示；App 以最新在前。
  posts.sort((a, b) => b.messageId.compareTo(a.messageId));
  final headerUsername = _cleanText(
    doc.querySelector('.tgme_channel_info_header_username')?.text ?? '',
  ).replaceFirst(RegExp(r'^@'), '');
  return ChannelFeed(
    username: channel.isNotEmpty ? channel : headerUsername.toLowerCase(),
    title: title,
    avatar: avatar,
    description: description,
    posts: List.unmodifiable(posts),
    nextBefore: nextBefore,
    fetchedAt: DateTime.now(),
    recognized: recognized,
    webPreviewUnavailable: isChannelLanding,
  );
}

String _meta(dom.Document doc, String property) =>
    doc.querySelector('meta[property="$property"]')?.attributes['content'] ?? '';

String _cleanText(String value) => value
    .replaceAll('\u00a0', ' ')
    .replaceAll('\u200b', '')
    .replaceAll('\ufeff', '')
    .replaceAll(RegExp(r'[ \t]+\n'), '\n')
    .replaceAll(RegExp(r'\n[ \t]+'), '\n')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

String _absoluteUrl(String raw, String baseUrl) {
  final value = raw.trim();
  if (value.isEmpty) return '';
  if (value.startsWith('//')) return 'https:$value';
  final uri = Uri.tryParse(value);
  if (uri != null && uri.hasScheme) return value;
  final base = Uri.tryParse(baseUrl);
  if (base == null) return value;
  return base.resolve(value).toString();
}

String? _styleBackgroundUrl(String? style) {
  if (style == null || style.isEmpty) return null;
  final match = RegExp(
    r'''background(?:-image)?\s*:\s*url\(\s*['"]?([^'")]+?)['"]?\s*\)''',
    caseSensitive: false,
  ).firstMatch(style);
  return match?.group(1)?.trim();
}

String _richText(dom.Element? element) {
  if (element == null) return '';
  final buffer = StringBuffer();
  void newline() {
    if (buffer.isNotEmpty && !buffer.toString().endsWith('\n')) {
      buffer.write('\n');
    }
  }

  void walk(dom.Node node) {
    if (node is dom.Text) {
      buffer.write(node.data);
      return;
    }
    if (node is! dom.Element) return;
    final tag = node.localName;
    if (tag == 'br') {
      buffer.write('\n');
      return;
    }
    if (tag == 'img') return;
    if (tag == 'script' || tag == 'style') return;
    final block = tag == 'div' || tag == 'p' || tag == 'blockquote';
    if (block) newline();
    for (final child in node.nodes) {
      walk(child);
    }
    if (block) newline();
  }

  walk(element);
  return _cleanText(
    buffer
        .toString()
        .replaceAll('\u00a0', ' ')
        .replaceAll(RegExp(r'[ \t]+\n'), '\n'),
  );
}

int _parseViews(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return 0;
  final match = RegExp(
    r'^([\d.,]+)\s*([KkMmBb]?)$',
  ).firstMatch(value.replaceAll(' ', ''));
  if (match == null) return int.tryParse(value) ?? 0;
  final number = double.tryParse(match.group(1)!.replaceAll(',', '')) ?? 0;
  final multiplier = switch (match.group(2)!.toUpperCase()) {
    'K' => 1000.0,
    'M' => 1000000.0,
    'B' => 1000000000.0,
    _ => 1.0,
  };
  return (number * multiplier).round();
}

int? _parseDuration(String raw) {
  final parts = raw.trim().split(':');
  if (parts.isEmpty) return null;
  var seconds = 0;
  for (final part in parts) {
    final value = int.tryParse(part.trim());
    if (value == null) return null;
    seconds = seconds * 60 + value;
  }
  return seconds;
}

ChannelPost? _parseMessage(
  dom.Element message, {
  required String username,
  required String channelTitle,
  required String baseUrl,
}) {
  final dataPost = message.attributes['data-post'] ?? '';
  final slash = dataPost.lastIndexOf('/');
  final postUsername = slash >= 0 ? dataPost.substring(0, slash) : username;
  final messageId = int.tryParse(
    slash >= 0 ? dataPost.substring(slash + 1) : dataPost,
  );
  if (messageId == null) return null;
  final textElement = message.querySelector('.tgme_widget_message_text');
  final text = _richText(textElement);
  final dateText =
      message.querySelector('time[datetime]')?.attributes['datetime'] ?? '';
  final date = DateTime.tryParse(dateText);
  final viewsRaw =
      message.querySelector('.tgme_widget_message_views')?.text.trim() ?? '';
  final photos = <String>[];
  for (final photo in message.querySelectorAll(
    '.tgme_widget_message_photo_wrap',
  )) {
    final url =
        _styleBackgroundUrl(photo.attributes['style']) ??
        _styleBackgroundUrl(
          photo.querySelector('.tgme_widget_message_photo') == null
              ? null
              : photo
                    .querySelector('.tgme_widget_message_photo')
                    ?.attributes['style'],
        ) ??
        photo.querySelector('img')?.attributes['src'] ??
        '';
    final absolute = _absoluteUrl(url, baseUrl);
    if (absolute.isNotEmpty && !photos.contains(absolute)) photos.add(absolute);
  }
  final buttons = <ChannelLinkButton>[];
  final seenButtons = <String>{};
  final buttonCandidates = <dom.Element>{
    ...message.querySelectorAll('a[class*="button"]'),
    ...message.querySelectorAll(
      '.tgme_widget_message_inline_keyboard a, .tgme_widget_message_keyboard a, .tgme_widget_message_reply_markup a',
    ),
  };
  for (final anchor in buttonCandidates) {
    final cls = anchor.attributes['class'] ?? '';
    if (cls.contains('video_player') ||
        cls.contains('photo_wrap') ||
        cls.contains('tgme_widget_message_date') ||
        cls.contains('tgme_widget_message_user_photo')) {
      continue;
    }
    final href = anchor.attributes['href'] ?? '';
    if (href.isEmpty || href.startsWith('#') || href.startsWith('javascript:')) {
      continue;
    }
    final url = _absoluteUrl(href, baseUrl);
    final label = _cleanText(anchor.text);
    if (!seenButtons.add(url)) continue;
    buttons.add(ChannelLinkButton(text: label.isEmpty ? url : label, url: url));
  }
  final links = <String>[];
  void addLink(String href) {
    if (href.isEmpty || href.startsWith('#') || href.startsWith('javascript:')) {
      return;
    }
    final url = _absoluteUrl(href, baseUrl);
    if (url.isNotEmpty && !links.contains(url)) links.add(url);
  }

  for (final anchor in textElement?.querySelectorAll('a[href]') ?? const <dom.Element>[]) {
    addLink(anchor.attributes['href'] ?? '');
  }
  for (final anchor in message.querySelectorAll(
    '.tgme_widget_message_link_preview[href]',
  )) {
    addLink(anchor.attributes['href'] ?? '');
  }
  for (final button in buttons) {
    addLink(button.url);
  }
  final videos = <ChannelVideo>[];
  final players = message.querySelectorAll(
    '.tgme_widget_message_video_player, .tgme_widget_message_roundvideo_player, .tgme_widget_message_autoplay_video_player',
  );
  if (players.isNotEmpty) {
    for (final player in players) {
      final videoElement =
          player.querySelector('video') ??
          (player.localName == 'video' ? player : null);
      var direct = videoElement?.attributes['src'] ??
          videoElement?.attributes['data-src'] ??
          '';
      if (direct.isEmpty) {
        direct = videoElement
                ?.querySelector('source[src]')
                ?.attributes['src'] ??
            player.querySelector('source[src]')?.attributes['src'] ??
            '';
      }
      final thumbnail =
          _styleBackgroundUrl(
            player
                .querySelector('.tgme_widget_message_video_thumb')
                ?.attributes['style'],
          ) ??
          _styleBackgroundUrl(
            player.querySelector('video')?.attributes['style'],
          ) ??
          player.querySelector('video')?.attributes['poster'] ??
          '';
      final durationText =
          player
              .querySelector('.message_video_duration, .tgme_widget_message_video_duration')
              ?.text ??
          '';
      final thumbFinal = _absoluteUrl(thumbnail, baseUrl);
      videos.add(
        ChannelVideo(
          url: direct.isEmpty ? '' : _absoluteUrl(direct, baseUrl),
          thumbnail: thumbFinal,
          durationSeconds: _parseDuration(durationText) ?? 0,
          needsLogin: direct.isEmpty,
        ),
      );
    }
  } else {
    for (final videoElement in message.querySelectorAll('video')) {
      var direct = videoElement.attributes['src'] ??
          videoElement.attributes['data-src'] ??
          videoElement.querySelector('source[src]')?.attributes['src'] ??
          '';
      final poster = videoElement.attributes['poster'] ?? '';
      videos.add(
        ChannelVideo(
          url: direct.isEmpty ? '' : _absoluteUrl(direct, baseUrl),
          thumbnail: _absoluteUrl(poster, baseUrl),
          needsLogin: direct.isEmpty,
        ),
      );
    }
  }
  final unsupported = message.querySelector('.message_media_not_supported_wrap');
  if (videos.isEmpty && unsupported != null) {
    final card = message.querySelector('.tgme_widget_message_video_player');
    final looksLikeVideo = card != null ||
        message.querySelector('.tgme_widget_message_video_wrap') != null ||
        message.querySelector('.tgme_widget_message_video_thumb') != null;
    if (looksLikeVideo) {
      videos.add(const ChannelVideo(needsLogin: true));
    }
  }
  return ChannelPost(
    channelUsername: postUsername.toLowerCase(),
    messageId: messageId,
    channelTitle: channelTitle,
    text: text,
    date: date,
    views: _parseViews(viewsRaw),
    photos: List.unmodifiable(photos),
    videos: List.unmodifiable(videos),
    buttons: List.unmodifiable(buttons),
    links: List.unmodifiable(links),
  );
}

/// 小工具：把频道网页预览里的帖子正文整理成便于复制/调试的纯文本。
String channelPostPlainText(ChannelPost post) {
  final buffer = StringBuffer();
  if (post.text.isNotEmpty) buffer.writeln(post.text);
  for (final v in post.videos) {
    if (v.hasDirectUrl) buffer.writeln('视频: ${v.url}');
  }
  for (final p in post.photos) {
    buffer.writeln('图片: $p');
  }
  for (final b in post.buttons) {
    buffer.writeln('按钮: ${b.text} -> ${b.url}');
  }
  return buffer.toString().trim();
}

String channelStateToPrettyJson(ChannelStateSnapshot state) =>
    const JsonEncoder.withIndent('  ').convert(state.toJson());
