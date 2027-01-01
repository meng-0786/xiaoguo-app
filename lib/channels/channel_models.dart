import 'dart:convert';

/// Telegram 频道模块的纯数据模型。这里不依赖 Flutter / TDLib，便于单元测试。
enum ChannelRuleType {
  keyword('关键词'),
  regex('正则'),
  domain('链接域名');

  const ChannelRuleType(this.label);
  final String label;

  static ChannelRuleType parse(Object? value) => switch ('$value') {
    'regex' => ChannelRuleType.regex,
    'domain' => ChannelRuleType.domain,
    _ => ChannelRuleType.keyword,
  };
}

enum ChannelHideMode {
  hide('直接隐藏'),
  collapse('折叠为「已屏蔽」');

  const ChannelHideMode(this.label);
  final String label;

  static ChannelHideMode parse(Object? value) =>
      '$value' == 'hide' ? ChannelHideMode.hide : ChannelHideMode.collapse;
}

class ChannelSubscription {
  const ChannelSubscription({
    this.username = '',
    this.title = '',
    this.inviteLink = '',
    this.chatId,
    this.restricted = false,
    this.addedAt = 0,
  });

  /// 公开频道用户名（小写、不带 @ / 链接）。私密邀请订阅时可能为空。
  final String username;
  final String title;

  /// 私密频道邀请链接；公开频道为空。
  final String inviteLink;

  /// TDLib 解析后的 chat id。公开预览频道可能为空。
  final int? chatId;

  /// 添加时的「限制级频道」标记。
  final bool restricted;
  final int addedAt;

  String get key => username.isNotEmpty
      ? username
      : chatId != null
      ? 'chat:$chatId'
      : inviteLink;

  String get displayName =>
      title.trim().isNotEmpty ? title.trim() : username.isNotEmpty
      ? '@$username'
      : (inviteLink.isNotEmpty ? inviteLink : '频道');

  String get webUrl => username.isNotEmpty
      ? 'https://t.me/$username'
      : (inviteLink.isNotEmpty ? inviteLink : '');

  ChannelSubscription copyWith({
    String? username,
    String? title,
    String? inviteLink,
    int? chatId,
    bool? restricted,
    int? addedAt,
    bool clearChatId = false,
  }) => ChannelSubscription(
    username: username ?? this.username,
    title: title ?? this.title,
    inviteLink: inviteLink ?? this.inviteLink,
    chatId: clearChatId ? null : (chatId ?? this.chatId),
    restricted: restricted ?? this.restricted,
    addedAt: addedAt ?? this.addedAt,
  );

  Map<String, Object?> toJson() => {
    'username': username,
    'title': title,
    if (inviteLink.isNotEmpty) 'inviteLink': inviteLink,
    if (chatId != null) 'chatId': chatId,
    'restricted': restricted,
    'addedAt': addedAt,
  };

  factory ChannelSubscription.fromJson(Map<String, Object?> json) =>
      ChannelSubscription(
        username: (json['username'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        inviteLink: (json['inviteLink'] ?? '').toString(),
        chatId: int.tryParse('${json['chatId'] ?? ''}'),
        restricted: json['restricted'] == true,
        addedAt: int.tryParse('${json['addedAt'] ?? 0}') ?? 0,
      );
}

class ChannelRule {
  const ChannelRule({required this.type, required this.pattern});

  final ChannelRuleType type;
  final String pattern;

  Map<String, Object?> toJson() => {'type': type.name, 'pattern': pattern};

  factory ChannelRule.fromJson(Map<String, Object?> json) => ChannelRule(
    type: ChannelRuleType.parse(json['type']),
    pattern: (json['pattern'] ?? '').toString(),
  );

  String get key => '${type.name}:$pattern';

  /// 保存规则前校验。返回空串表示通过，否则是给用户的中文原因。
  String validate() {
    final value = pattern.trim();
    if (value.isEmpty) return '规则不能为空';
    if (type == ChannelRuleType.regex) {
      try {
        RegExp(value);
      } on FormatException {
        return '正则表达式格式不正确';
      }
    }
    if (type == ChannelRuleType.domain) {
      if (value.contains('://') ||
          value.contains('/') ||
          value.contains(' ') ||
          !value.contains('.')) {
        return '链接域名只填域名，例如 example.com';
      }
    }
    return '';
  }

  bool matches(ChannelPost post) {
    final value = pattern.trim();
    if (value.isEmpty) return false;
    switch (type) {
      case ChannelRuleType.keyword:
        final needle = value.toLowerCase();
        return post.searchableText.contains(needle);
      case ChannelRuleType.regex:
        try {
          return RegExp(value, caseSensitive: false, multiLine: true)
              .hasMatch(post.searchableText);
        } on FormatException {
          return false;
        }
      case ChannelRuleType.domain:
        return post.linkHosts.any((host) => domainMatches(host, value));
    }
  }

  static bool domainMatches(String host, String domain) {
    final h = host.toLowerCase();
    final d = domain
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^https?://'), '')
        .replaceFirst(RegExp(r'^www\.'), '')
        .replaceFirst(RegExp(r'/.*$'), '');
    if (d.isEmpty) return false;
    return h == d || h == 'www.$d' || h.endsWith('.$d');
  }
}

class ChannelLinkButton {
  const ChannelLinkButton({required this.text, required this.url});

  final String text;
  final String url;

  Map<String, Object?> toJson() => {'text': text, 'url': url};

  factory ChannelLinkButton.fromJson(Map<String, Object?> json) =>
      ChannelLinkButton(
        text: (json['text'] ?? '').toString(),
        url: (json['url'] ?? '').toString(),
      );
}

class ChannelVideo {
  const ChannelVideo({
    this.url = '',
    this.thumbnail = '',
    this.fileId,
    this.thumbnailFileId,
    this.size = 0,
    this.durationSeconds = 0,
    this.width = 0,
    this.height = 0,
    this.mimeType = '',
    this.fileName = '',
    this.needsLogin = false,
  });

  /// 公开网页预览给出的直链；TDLib 媒体为空。
  final String url;
  final String thumbnail;

  /// TDLib 主视频文件 id；公开预览为空。
  final int? fileId;
  final int? thumbnailFileId;
  final int size;
  final int durationSeconds;
  final int width;
  final int height;
  final String mimeType;
  final String fileName;

  /// 公开预览里看到了视频，但没有可播放直链（需要 TDLib 登录）。
  final bool needsLogin;

  bool get hasDirectUrl => url.trim().isNotEmpty;
  bool get isTdlib => fileId != null && fileId! > 0;
  bool get hasSource => hasDirectUrl || isTdlib;

  ChannelVideo copyWith({String? thumbnail}) => ChannelVideo(
    url: url,
    thumbnail: thumbnail ?? this.thumbnail,
    fileId: fileId,
    thumbnailFileId: thumbnailFileId,
    size: size,
    durationSeconds: durationSeconds,
    width: width,
    height: height,
    mimeType: mimeType,
    fileName: fileName,
    needsLogin: needsLogin,
  );

  Map<String, Object?> toJson() => {
    if (url.isNotEmpty) 'url': url,
    if (thumbnail.isNotEmpty) 'thumbnail': thumbnail,
    if (fileId != null) 'fileId': fileId,
    if (thumbnailFileId != null) 'thumbnailFileId': thumbnailFileId,
    if (size > 0) 'size': size,
    if (durationSeconds > 0) 'durationSeconds': durationSeconds,
    if (width > 0) 'width': width,
    if (height > 0) 'height': height,
    if (mimeType.isNotEmpty) 'mimeType': mimeType,
    if (fileName.isNotEmpty) 'fileName': fileName,
    if (needsLogin) 'needsLogin': true,
  };

  factory ChannelVideo.fromJson(Map<String, Object?> json) => ChannelVideo(
    url: (json['url'] ?? '').toString(),
    thumbnail: (json['thumbnail'] ?? '').toString(),
    fileId: int.tryParse('${json['fileId'] ?? ''}'),
    thumbnailFileId: int.tryParse('${json['thumbnailFileId'] ?? ''}'),
    size: int.tryParse('${json['size'] ?? 0}') ?? 0,
    durationSeconds: int.tryParse('${json['durationSeconds'] ?? 0}') ?? 0,
    width: int.tryParse('${json['width'] ?? 0}') ?? 0,
    height: int.tryParse('${json['height'] ?? 0}') ?? 0,
    mimeType: (json['mimeType'] ?? '').toString(),
    fileName: (json['fileName'] ?? '').toString(),
    needsLogin: json['needsLogin'] == true,
  );
}

class ChannelPost {
  const ChannelPost({
    required this.channelUsername,
    required this.messageId,
    this.channelTitle = '',
    this.text = '',
    this.date,
    this.views = 0,
    this.photos = const [],
    this.photoFileIds = const [],
    this.videos = const [],
    this.buttons = const [],
    this.links = const [],
    this.fromTdlib = false,
    this.tdlibNeedsDownload = false,
  });

  final String channelUsername;
  final int messageId;
  final String channelTitle;
  final String text;
  final DateTime? date;
  final int views;

  /// 公开预览图片的直链。
  final List<String> photos;

  /// TDLib 图片文件 id（通过本机下载/缓存后用 Image.file 显示）。
  final List<int> photoFileIds;
  final List<ChannelVideo> videos;
  final List<ChannelLinkButton> buttons;

  /// 消息里出现过的所有链接（正文超链接、外链按钮等）。
  final List<String> links;
  final bool fromTdlib;
  final bool tdlibNeedsDownload;

  String get id => '$channelUsername/$messageId';
  String get displayChannel =>
      channelTitle.trim().isNotEmpty ? channelTitle.trim() : '@$channelUsername';

  bool get hasVideo => videos.isNotEmpty;
  ChannelVideo? get primaryVideo => videos.isEmpty ? null : videos.first;

  /// 供关键词 / 正则规则匹配：正文 + 按钮文字。
  String get searchableText =>
      '${text.toLowerCase()}\n${buttons.map((b) => b.text).join('\n').toLowerCase()}';

  /// 链接域名集合（外链按钮 + 正文链接 + 正文里的裸链接）。
  Set<String> get linkHosts {
    final hosts = <String>{};
    for (final link in [...links, ...buttons.map((b) => b.url)]) {
      final uri = Uri.tryParse(link.trim());
      final host = uri?.host.toLowerCase() ?? '';
      if (host.isNotEmpty) hosts.add(host);
    }
    for (final match in RegExp(
      r'https?://[^\s<>"\u3000]+',
      caseSensitive: false,
    ).allMatches(text)) {
      final uri = Uri.tryParse(match.group(0)!);
      if (uri != null && uri.host.isNotEmpty) hosts.add(uri.host.toLowerCase());
    }
    return hosts;
  }

  /// 消息自带文字里的外链域名（排除 Telegram 自身）。
  Set<String> get externalHosts => {
    for (final host in linkHosts)
      if (host != 't.me' &&
          host != 'telegram.me' &&
          host != 'telegram.dog' &&
          !host.endsWith('.telegram.org'))
        host,
  };

  /// 内置广告识别的命中原因；空列表表示没有识别为广告。
  List<String> adSignals() {
    final signals = <String>[];
    final body = '${text.toLowerCase()}\n${buttons.map((b) => b.text).join('\n').toLowerCase()}';
    if (RegExp(
      r'(^|[\s#【\[（(])(广告|推广|赞助|广告位|赞助内容|商务合作|合作推广|sponsored|advertisement|promoted)(?=$|[\s】\]）)，。.!！:：#])',
      caseSensitive: false,
      multiLine: true,
    ).hasMatch(body)) {
      signals.add('广告标记');
    }
    const promoWords = [
      '加微信',
      '加v',
      '加vx',
      '加 wx',
      '微信号',
      'vx：',
      'vx:',
      'v信',
      '扫码领取',
      '扫码加',
      '优惠券',
      '返利',
      '限时优惠',
      '限时折扣',
      '点击购买',
      '立即抢购',
      '招商代理',
      '诚招代理',
      '低价代充',
    ];
    if (promoWords.any(body.contains)) signals.add('推广词');
    final buttonHosts = <String>{};
    for (final b in buttons) {
      final host = Uri.tryParse(b.url.trim())?.host.toLowerCase() ?? '';
      if (host.isNotEmpty &&
          host != 't.me' &&
          host != 'telegram.me' &&
          host != 'telegram.dog' &&
          !host.endsWith('.telegram.org')) {
        buttonHosts.add(host);
      }
    }
    if (buttonHosts.isNotEmpty) signals.add('外链按钮');
    return signals;
  }

  bool isAd() => adSignals().isNotEmpty;

  ChannelPost copyWith({
    String? channelTitle,
    List<ChannelVideo>? videos,
    List<String>? photos,
    List<int>? photoFileIds,
    bool? tdlibNeedsDownload,
    String? text,
  }) => ChannelPost(
    channelUsername: channelUsername,
    messageId: messageId,
    channelTitle: channelTitle ?? this.channelTitle,
    text: text ?? this.text,
    date: date,
    views: views,
    photos: photos ?? this.photos,
    photoFileIds: photoFileIds ?? this.photoFileIds,
    videos: videos ?? this.videos,
    buttons: buttons,
    links: links,
    fromTdlib: fromTdlib,
    tdlibNeedsDownload: tdlibNeedsDownload ?? this.tdlibNeedsDownload,
  );

  Map<String, Object?> toJson() => {
    'channelUsername': channelUsername,
    'messageId': messageId,
    if (channelTitle.isNotEmpty) 'channelTitle': channelTitle,
    'text': text,
    if (date != null) 'date': date!.toIso8601String(),
    'views': views,
    'photos': photos,
    if (photoFileIds.isNotEmpty) 'photoFileIds': photoFileIds,
    'videos': [for (final v in videos) v.toJson()],
    'buttons': [for (final b in buttons) b.toJson()],
    'links': links,
    'fromTdlib': fromTdlib,
    if (tdlibNeedsDownload) 'tdlibNeedsDownload': true,
  };

  factory ChannelPost.fromJson(Map<String, Object?> json) => ChannelPost(
    channelUsername: (json['channelUsername'] ?? '').toString(),
    messageId: int.tryParse('${json['messageId'] ?? 0}') ?? 0,
    channelTitle: (json['channelTitle'] ?? '').toString(),
    text: (json['text'] ?? '').toString(),
    date: DateTime.tryParse('${json['date'] ?? ''}'),
    views: int.tryParse('${json['views'] ?? 0}') ?? 0,
    photos: [for (final p in json['photos'] as List? ?? const []) '$p'],
    photoFileIds: [
      for (final p in json['photoFileIds'] as List? ?? const [])
        if (int.tryParse('$p') case final id?) id,
    ],
    videos: [
      for (final v in json['videos'] as List? ?? const [])
        if (v is Map) ChannelVideo.fromJson(Map<String, Object?>.from(v)),
    ],
    buttons: [
      for (final b in json['buttons'] as List? ?? const [])
        if (b is Map) ChannelLinkButton.fromJson(Map<String, Object?>.from(b)),
    ],
    links: [for (final l in json['links'] as List? ?? const []) '$l'],
    fromTdlib: json['fromTdlib'] == true,
    tdlibNeedsDownload: json['tdlibNeedsDownload'] == true,
  );
}

class ChannelFeed {
  const ChannelFeed({
    required this.username,
    this.title = '',
    this.avatar = '',
    this.description = '',
    this.posts = const [],
    this.nextBefore,
    this.fetchedAt,
    this.recognized = true,
    this.webPreviewUnavailable = false,
    this.fromTdlib = false,
    this.error = '',
  });

  final String username;
  final String title;
  final String avatar;
  final String description;
  final List<ChannelPost> posts;
  final int? nextBefore;
  final DateTime? fetchedAt;
  final bool recognized;

  /// 频道公开主页存在（t.me/<name> 能看到频道名/订阅数），但 Telegram
  /// 没有开放 t.me/s 的帖子网页预览（会 302 回频道介绍页）。这不是“找不到”。
  final bool webPreviewUnavailable;
  final bool fromTdlib;
  final String error;

  String get displayName => title.trim().isNotEmpty ? title.trim() : '@$username';

  ChannelFeed copyWith({
    String? title,
    String? avatar,
    String? description,
    List<ChannelPost>? posts,
    int? nextBefore,
    bool clearNextBefore = false,
    DateTime? fetchedAt,
    bool? recognized,
    bool? webPreviewUnavailable,
    bool? fromTdlib,
    String? error,
  }) => ChannelFeed(
    username: username,
    title: title ?? this.title,
    avatar: avatar ?? this.avatar,
    description: description ?? this.description,
    posts: posts ?? this.posts,
    nextBefore: clearNextBefore ? null : (nextBefore ?? this.nextBefore),
    fetchedAt: fetchedAt ?? this.fetchedAt,
    recognized: recognized ?? this.recognized,
    webPreviewUnavailable: webPreviewUnavailable ?? this.webPreviewUnavailable,
    fromTdlib: fromTdlib ?? this.fromTdlib,
    error: error ?? this.error,
  );
}

class ChannelPrefs {
  const ChannelPrefs({
    this.baseUrl = 'https://t.me',
    this.adDetection = true,
    this.hideMode = ChannelHideMode.collapse,
  });

  final String baseUrl;
  final bool adDetection;
  final ChannelHideMode hideMode;

  ChannelPrefs copyWith({
    String? baseUrl,
    bool? adDetection,
    ChannelHideMode? hideMode,
  }) => ChannelPrefs(
    baseUrl: baseUrl ?? this.baseUrl,
    adDetection: adDetection ?? this.adDetection,
    hideMode: hideMode ?? this.hideMode,
  );

  Map<String, Object?> toJson() => {
    'baseUrl': baseUrl,
    'adDetection': adDetection,
    'hideMode': hideMode.name,
  };

  factory ChannelPrefs.fromJson(Map<String, Object?> json) {
    final raw = (json['baseUrl'] ?? 'https://t.me').toString().trim();
    final normalized = _normalizeBaseUrl(raw);
    return ChannelPrefs(
      baseUrl: normalized.isEmpty ? 'https://t.me' : normalized,
      adDetection: json['adDetection'] != false,
      hideMode: ChannelHideMode.parse(json['hideMode']),
    );
  }
}

String _normalizeBaseUrl(String input) {
  var value = input.trim();
  if (value.isEmpty) return '';
  if (RegExp(r'\s').hasMatch(value)) return '';
  if (!value.contains('://')) value = 'https://$value';
  value = value.replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !uri.hasAuthority ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.userInfo.isNotEmpty ||
      uri.path.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return '';
  }
  return value;
}

/// 校验并规范化 t.me 网页访问地址。返回空串表示不合法。
String normalizeChannelBaseUrl(String input) {
  final value = _normalizeBaseUrl(input);
  if (value.isEmpty) return '';
  final uri = Uri.parse(value);
  if (uri.host.isEmpty) return '';
  return value;
}

class ChannelStateSnapshot {
  const ChannelStateSnapshot({
    this.subscriptions = const [],
    this.rules = const [],
    this.prefs = const ChannelPrefs(),
  });

  final List<ChannelSubscription> subscriptions;
  final List<ChannelRule> rules;
  final ChannelPrefs prefs;

  Map<String, Object?> toJson() => {
    'version': 1,
    'subscriptions': [for (final s in subscriptions) s.toJson()],
    'rules': [for (final r in rules) r.toJson()],
    'prefs': prefs.toJson(),
  };

  factory ChannelStateSnapshot.fromJson(Map<String, Object?> json) =>
      ChannelStateSnapshot(
        subscriptions: [
          for (final s in json['subscriptions'] as List? ?? const [])
            if (s is Map)
              ChannelSubscription.fromJson(Map<String, Object?>.from(s)),
        ],
        rules: [
          for (final r in json['rules'] as List? ?? const [])
            if (r is Map) ChannelRule.fromJson(Map<String, Object?>.from(r)),
        ],
        prefs: json['prefs'] is Map
            ? ChannelPrefs.fromJson(
                Map<String, Object?>.from(json['prefs'] as Map),
              )
            : const ChannelPrefs(),
      );

  String encode({bool pretty = false}) => pretty
      ? const JsonEncoder.withIndent('  ').convert(toJson())
      : jsonEncode(toJson());
}

/// 把用户输入（@name、name、t.me/name、https://t.me/s/name?before=1）规范成用户名。
/// 私密邀请链接返回空串，由 [extractInviteLink] 处理。
String normalizeChannelUsername(String input) {
  var value = input.trim();
  if (value.isEmpty) return '';
  value = value.replaceAll(RegExp(r'\s+'), '');
  if (value.startsWith('@')) value = value.substring(1);
  if (RegExp(
    r'^(https?://)?([a-z0-9-]+\.)?(t\.me|telegram\.me|telegram\.dog)/',
    caseSensitive: false,
  ).hasMatch(value)) {
    final uri = Uri.tryParse(
      value.contains('://') ? value : 'https://$value',
    );
    if (uri == null) return '';
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return '';
    if (segments.first == 's' && segments.length > 1) {
      return segments[1].toLowerCase();
    }
    final first = segments.first.toLowerCase();
    if (first == 'joinchat' || first.startsWith('+')) return '';
    return first;
  }
  return value.toLowerCase().replaceAll(RegExp(r'/+$'), '');
}

/// 识别 t.me/+hash、t.me/joinchat/hash 邀请链接，返回完整 https 链接或空串。
String extractChannelInviteLink(String input) {
  var value = input.trim();
  if (value.isEmpty) return '';
  if (!value.contains('://')) {
    if (value.startsWith('t.me/') || value.startsWith('telegram.me/')) {
      value = 'https://$value';
    } else if (value.startsWith('+') || value.startsWith('joinchat/')) {
      return 'https://t.me/${value.startsWith('+') ? value : 'joinchat/${value.substring(9)}'}';
    } else {
      return '';
    }
  }
  final uri = Uri.tryParse(value);
  if (uri == null || uri.host.isEmpty) return '';
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) return '';
  final first = segments.first.toLowerCase();
  final isInvite =
      first.startsWith('+') || (first == 'joinchat' && segments.length > 1);
  if (!isInvite) return '';
  return 'https://t.me/${segments.join('/')}';
}

bool isValidChannelUsername(String username) =>
    RegExp(r'^[a-z0-9_]{3,64}$', caseSensitive: false).hasMatch(username);

/// TDLib 里已加入的频道（用于登录后挑选私有/受限频道订阅）。
class ChannelTdlibChat {
  const ChannelTdlibChat({
    required this.chatId,
    required this.title,
    this.username = '',
    this.supergroupId = 0,
    this.memberCount = 0,
  });

  final int chatId;
  final String title;
  final String username;
  final int supergroupId;
  final int memberCount;

  String get displayName => title.trim().isNotEmpty ? title.trim() : '@$username';
}

/// 把 TDLib 的权限状态原文归类，供 UI 选择对应登录步骤。
enum ChannelTdlibStage {
  notConfigured('未填写 api_id / api_hash'),
  saved('凭据已保存到本机'),
  starting('正在启动 TDLib'),
  needParameters('等待初始化 TDLib'),
  waitPhoneNumber('等待填写手机号'),
  waitCode('等待 Telegram 验证码'),
  waitPassword('等待两步验证密码'),
  waitOtherDeviceConfirmation('请在已登录设备上确认登录'),
  waitEmailAddress('等待填写邮箱'),
  waitEmailCode('等待邮箱验证码'),
  waitRegistration('需要先注册 Telegram 账号'),
  ready('已登录 TDLib'),
  closing('正在关闭 TDLib'),
  closed('TDLib 已关闭'),
  error('TDLib 发生错误');

  const ChannelTdlibStage(this.statusText);
  final String statusText;

  static ChannelTdlibStage fromAuthorizationType(String type) =>
      switch (type) {
        'authorizationStateWaitTdlibParameters' =>
          ChannelTdlibStage.needParameters,
        'authorizationStateWaitPhoneNumber' => ChannelTdlibStage.waitPhoneNumber,
        'authorizationStateWaitCode' => ChannelTdlibStage.waitCode,
        'authorizationStateWaitPassword' => ChannelTdlibStage.waitPassword,
        'authorizationStateWaitOtherDeviceConfirmation' =>
          ChannelTdlibStage.waitOtherDeviceConfirmation,
        'authorizationStateWaitEmailAddress' =>
          ChannelTdlibStage.waitEmailAddress,
        'authorizationStateWaitEmailCode' => ChannelTdlibStage.waitEmailCode,
        'authorizationStateWaitRegistration' =>
          ChannelTdlibStage.waitRegistration,
        'authorizationStateReady' => ChannelTdlibStage.ready,
        'authorizationStateClosing' => ChannelTdlibStage.closing,
        'authorizationStateClosed' => ChannelTdlibStage.closed,
        'authorizationStateLoggingOut' => ChannelTdlibStage.closing,
        _ => ChannelTdlibStage.error,
      };
}
