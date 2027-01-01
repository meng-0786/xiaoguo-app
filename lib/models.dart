import 'dart:convert';

import 'app_language.dart';

const hongguoSourceId = 'hongguo';

final _sourceIdPattern = RegExp(r'^[a-z0-9_-]{1,64}$');

bool validSourceId(String id) => _sourceIdPattern.hasMatch(id);

class SourceSite {
  const SourceSite(
    this.id,
    this.name,
    this.description, {
    this.group = '',
    this.groupLabel = '',
    this.entryLabel = '',
    this.available = true,
    this.pagedSearch = false,
    this.searchCategories = const [],
    this.searchSuggestions = false,
    this.recommends = false,
    this.danmaku = false,
    this.devices = false,
    this.account = false,
    this.tags = false,
    this.searchHot = false,
    this.authors = false,
    this.metadata = false,
    this.seasons = false,
    this.adult = false,
    this.vipPrompt = true,
  });
  factory SourceSite.fromJson(Map<String, dynamic> json) => SourceSite(
    json['id'] as String? ?? '',
    json['name'] as String? ?? '',
    json['description'] as String? ?? '',
    group: json['group'] as String? ?? '',
    groupLabel: json['groupName'] as String? ?? '',
    entryLabel: json['entryName'] as String? ?? '',
    available: json['available'] == true,
    pagedSearch: json['search'] == true,
    searchCategories: List.unmodifiable(
      [
        for (final raw in json['searchCategories'] as List? ?? const [])
          if (raw is Map) CatalogCategory.fromJson(_jsonMap(raw)),
      ].where((item) => item.id.isNotEmpty && item.name.isNotEmpty),
    ),
    searchSuggestions: json['suggestions'] == true,
    recommends: json['recommendations'] == true,
    danmaku: json['danmaku'] == true,
    devices: json['devices'] == true,
    account: json['account'] == true,
    tags: json['tags'] == true,
    searchHot: json['searchHot'] == true,
    authors: json['authors'] == true,
    metadata: json['metadata'] == true,
    seasons: json['seasons'] == true,
    adult: json['adult'] == true,
    vipPrompt: json['vipPrompt'] != false,
  );
  final String id;
  final String name;
  final String description;
  final String group;
  final String groupLabel;
  final String entryLabel;
  final bool available;
  final bool pagedSearch;
  final List<CatalogCategory> searchCategories;
  final bool searchSuggestions;
  final bool recommends;
  final bool danmaku;
  final bool devices;
  final bool account;
  final bool tags;
  final bool searchHot;
  final bool authors;
  final bool metadata;
  final bool seasons;
  final bool adult;
  final bool vipPrompt;
  String get groupId => group.isEmpty ? id : group;
  String get groupName => groupLabel.isEmpty ? name : groupLabel;
  String get entryName => entryLabel.isEmpty ? name : entryLabel;

  static List<SourceSite> _installed = const [];
  static List<String> _order = const [];
  static List<SourceSite> _all = const [];
  static List<SourceSite> _available = const [];
  static Map<String, SourceSite> _byId = const {};
  static Set<String> _availableIds = const {};

  static void install(Iterable<SourceSite> sites) {
    _installed = List.unmodifiable(sites.where((site) => site.id.isNotEmpty));
    _arrange();
  }

  static void arrange(Iterable<String> order) {
    _order = List.unmodifiable(order);
    _arrange();
  }

  static void _arrange() {
    final orderIndex = <String, int>{
      for (var i = 0; i < _order.length; i++) _order[i]: i,
    };
    final installedIndex = <SourceSite, int>{
      for (var i = 0; i < _installed.length; i++) _installed[i]: i,
    };
    int rank(SourceSite site) =>
        orderIndex[site.id] ?? _order.length + (installedIndex[site] ?? 0);

    _all = List.unmodifiable(
      [..._installed]..sort((a, b) => rank(a).compareTo(rank(b))),
    );
    _available = List.unmodifiable(_all.where((site) => site.available));
    _byId = {for (final site in _all) site.id: site};
    _availableIds = {for (final site in _available) site.id};
  }

  static List<SourceSite> get allValues => _all;
  static List<SourceSite> get values => _available;
  static bool isAvailable(String id) => _availableIds.contains(id);
  static bool isKnown(String id) => _byId.containsKey(id);
  static bool isAdult(String id) => _byId[id]?.adult ?? false;
  static SourceSite byId(String id) =>
      _byId[id] ?? SourceSite(id, id, '', available: false);
}

class CatalogSort {
  const CatalogSort(this.id, this.name);
  final String id;
  final String name;
  factory CatalogSort.fromJson(Map<String, dynamic> json) =>
      CatalogSort(json['id'] as String? ?? '', json['name'] as String? ?? '');
}

class CatalogCategory {
  const CatalogCategory(
    this.id,
    this.name, {
    this.local = false,
    this.sorts = const [],
    this.previewCate = '',
  });
  static const all = CatalogCategory('', '全部');
  final String id;
  final String name;
  final bool local;
  final List<CatalogSort> sorts;

  /// HGhubX 的 `channel.preview.cate`：频道卡片可映射到另一个请求分类。
  final String previewCate;
  factory CatalogCategory.fromJson(Map<String, dynamic> json) =>
      CatalogCategory(
        json['id'] as String? ?? '',
        json['name'] as String? ?? '全部',
        sorts: [
          for (final row in json['sorts'] as List? ?? const [])
            if (row is Map)
              CatalogSort.fromJson(Map<String, dynamic>.from(row)),
        ],
        previewCate: () {
          final p = json['preview'];
          if (p is Map) return (p['cate'] as String? ?? '').trim();
          return (json['previewCate'] ?? json['preview_cate'] ?? '')
              .toString()
              .trim();
        }(),
      );
}

/// 模块 tags() 返回的标签（2026-12-30 通用发现能力）。
class CatalogTag {
  const CatalogTag({required this.id, required this.name, this.count = 0});
  final String id;
  final String name;
  final int count;
  factory CatalogTag.fromJson(Map<String, dynamic> json) => CatalogTag(
    id: (json['id'] ?? json['name'] ?? '').toString().trim(),
    name: (json['name'] ?? json['id'] ?? '').toString().trim(),
    count: intValue(json['count']),
  );
}

/// 模块 authorList() 返回的作者目录条目。
class AuthorSummary {
  const AuthorSummary({
    required this.id,
    required this.name,
    this.avatar = '',
    this.count = 0,
  });
  final String id;
  final String name;
  final String avatar;
  final int count;
  factory AuthorSummary.fromJson(Map<String, dynamic> json) => AuthorSummary(
    id: (json['id'] ?? json['name'] ?? '').toString().trim(),
    name: (json['name'] ?? json['id'] ?? '').toString().trim(),
    avatar: (json['avatar'] ?? json['avatarUrl'] ?? json['avatar_url'] ?? '')
        .toString()
        .trim(),
    count: intValue(json['count'] ?? json['works'] ?? json['total']),
  );
  AuthorProfile toProfile() =>
      AuthorProfile(id: id, name: name, avatar: avatar);
}

int intValue(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

Map<String, dynamic> _jsonMap(Object? value) => value is Map<String, dynamic>
    ? value
    : Map<String, dynamic>.from(value as Map);

class AuthorStat {
  const AuthorStat(this.label, this.value);
  final String label;
  final String value;
  factory AuthorStat.fromJson(Map<String, dynamic> json) => AuthorStat(
    (json['label'] ?? json['name'] ?? json['title'] ?? '').toString().trim(),
    (json['value'] ?? json['count'] ?? json['num'] ?? json['number'] ?? '')
        .toString()
        .trim(),
  );
}

class AuthorProfile {
  const AuthorProfile({
    required this.id,
    required this.name,
    this.avatar = '',
    this.bio = '',
    this.stats = const [],
  });
  final String id;
  final String name;
  final String avatar;
  final String bio;
  final List<AuthorStat> stats;
  bool get hasIdentity => id.trim().isNotEmpty;
  bool get isEmpty => id.trim().isEmpty && name.trim().isEmpty;

  /// 兼容旧模块把 drama.author 写成昵称字符串；那种情况只有名字，不能点开主页。
  static AuthorProfile? tryParse(Object? value) {
    if (value is String) {
      final name = value.trim();
      return name.isEmpty ? null : AuthorProfile(id: '', name: name);
    }
    if (value is! Map) return null;
    final json = Map<String, dynamic>.from(value);
    String first(List<String> keys) {
      for (final key in keys) {
        final text = json[key]?.toString().trim() ?? '';
        if (text.isNotEmpty) return text;
      }
      return '';
    }

    final profile = AuthorProfile(
      id: first(const [
        'id',
        'userId',
        'user_id',
        'uid',
        'memberId',
        'member_id',
      ]),
      name: first(const [
        'name',
        'nickname',
        'nickName',
        'username',
        'userName',
      ]),
      avatar: first(const [
        'avatar',
        'avatarUrl',
        'avatar_url',
        'headico',
        'head_icon',
        'face',
      ]),
      bio: first(const ['bio', 'signature', 'description', 'intro']),
      stats: [
        for (final row in json['stats'] as List? ?? const [])
          if (row is Map) AuthorStat.fromJson(Map<String, dynamic>.from(row)),
      ],
    );
    return profile.isEmpty ? null : profile;
  }

  factory AuthorProfile.fromJson(Map<String, dynamic> json) =>
      tryParse(json) ?? const AuthorProfile(id: '', name: '');

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'avatar': avatar,
    'bio': bio,
    'stats': [
      for (final stat in stats) {'label': stat.label, 'value': stat.value},
    ],
  };

  AuthorProfile merge(AuthorProfile? previous) {
    if (previous == null) return this;
    return AuthorProfile(
      id: id.isEmpty ? previous.id : id,
      name: name.isEmpty ? previous.name : name,
      avatar: avatar.isEmpty ? previous.avatar : avatar,
      bio: bio.isEmpty ? previous.bio : bio,
      stats: stats.isEmpty ? previous.stats : stats,
    );
  }
}

class Drama {
  const Drama({
    required this.id,
    required this.source,
    required this.title,
    this.sourceId = '',
    this.description = '',
    this.cover = '',
    this.episodes = 0,
    this.category = '',
    bool? vip,
    this.heat = '',
    this.views = '',
    this.onlineDate = '',
    this.score = '',
    this.tags = const [],
    this.releaseStatus = '',
    this.badge = '',
    this.author,
    this.peers = const [],
  }) : vipStatus = vip;
  final String id;
  final String source;
  final String sourceId;
  final String title;
  final String description;
  final String cover;
  final int episodes;
  final String category;
  final bool? vipStatus;
  bool get vip => vipStatus == true;
  final String heat;
  final String views;
  final String onlineDate;
  final String score;
  final List<String> tags;
  final String releaseStatus;
  final String badge;
  final AuthorProfile? author;

  /// 仅搜索聚合卡片携带：同一部剧在其他站源的副本，不写入本地记录。
  final List<Drama> peers;
  String get releaseLabel => switch (releaseStatus) {
    'finished' || 'completed' => tr('已完结'),
    'ongoing' => tr('连载中'),
    _ => tr('状态未知'),
  };

  factory Drama.fromJson(Map<String, dynamic> json) => Drama(
    id: json['id'] as String? ?? '',
    source: json['source'] as String? ?? 'hongguo',
    sourceId: json['sourceId'] as String? ?? '',
    title: json['title'] as String? ?? '短剧',
    description: json['description'] as String? ?? '',
    cover: json['cover'] as String? ?? '',
    episodes: intValue(json['episodes']),
    category: json['category'] as String? ?? '',
    vip: json['vip'] == true
        ? true
        : json['vip'] == false &&
              (json['source'] != 'huangdou' ||
                  intValue(json['metadataSchema']) >= 1)
        ? false
        : null,
    heat: json['heat']?.toString() ?? '',
    views: json['views']?.toString() ?? '',
    onlineDate: json['onlineDate'] as String? ?? '',
    score: json['score'] as String? ?? '',
    tags: (json['tags'] as List? ?? const []).whereType<String>().toList(),
    releaseStatus: json['releaseStatus'] as String? ?? '',
    badge: json['badge'] as String? ?? '',
    author: AuthorProfile.tryParse(json['author']),
    peers: [
      for (final peer in json['peers'] as List? ?? const [])
        if (peer is Map) Drama.fromJson(Map<String, dynamic>.from(peer)),
    ],
  );
  Map<String, dynamic> toJson() => {
    'metadataSchema': 1,
    'id': id,
    'source': source,
    'sourceId': sourceId,
    'title': title,
    'description': description,
    'cover': cover,
    'episodes': episodes,
    'category': category,
    'vip': vipStatus,
    'heat': heat,
    'views': views,
    'onlineDate': onlineDate,
    'score': score,
    'tags': tags,
    'releaseStatus': releaseStatus,
    'badge': badge,
    if (author != null) 'author': author!.toJson(),
  };

  Drama merge(Drama fresh) {
    if (id != fresh.id) return fresh;
    const genericCategories = {
      '短剧',
      '真人剧',
      '漫剧',
      'AI剧',
      'AI 剧',
      'AI短剧',
      'AI 短剧',
      'AI漫剧',
      'AI 漫剧',
    };
    return Drama(
      id: id,
      source: fresh.source.isEmpty ? source : fresh.source,
      sourceId: fresh.sourceId.isEmpty ? sourceId : fresh.sourceId,
      title: fresh.title.isEmpty || fresh.title == '短剧' ? title : fresh.title,
      description: fresh.description.isEmpty ? description : fresh.description,
      cover: fresh.cover.isEmpty || _sameImage(cover, fresh.cover)
          ? cover
          : fresh.cover,
      episodes: fresh.episodes > 0 ? fresh.episodes : episodes,
      category:
          fresh.category.isEmpty ||
              genericCategories.contains(fresh.category) &&
                  category.isNotEmpty &&
                  !genericCategories.contains(category)
          ? category
          : fresh.category,
      vip: fresh.vipStatus ?? vipStatus,
      heat: fresh.heat.isEmpty ? heat : fresh.heat,
      views: fresh.views.isEmpty ? views : fresh.views,
      onlineDate: fresh.onlineDate.isEmpty ? onlineDate : fresh.onlineDate,
      score: fresh.score.isEmpty ? score : fresh.score,
      tags: fresh.tags.isEmpty ? tags : fresh.tags,
      releaseStatus:
          fresh.releaseStatus.isEmpty || fresh.releaseStatus == 'unknown'
          ? releaseStatus
          : fresh.releaseStatus,
      badge: fresh.badge.isEmpty ? badge : fresh.badge,
      author: fresh.author?.merge(author) ?? author,
    );
  }

  /// 返回仅替换跨源 peers 的副本，其余元数据保持不变。
  Drama withPeers(List<Drama> value) => Drama(
    id: id,
    source: source,
    sourceId: sourceId,
    title: title,
    description: description,
    cover: cover,
    episodes: episodes,
    category: category,
    vip: vipStatus,
    heat: heat,
    views: views,
    onlineDate: onlineDate,
    score: score,
    tags: tags,
    releaseStatus: releaseStatus,
    badge: badge,
    author: author,
    peers: List.unmodifiable(value),
  );

  /// 搜索聚合时清理分集标题、补全可推导的集数，不写回原始记录。
  Drama withSearch({String? title, int? episodes}) => Drama(
    id: id,
    source: source,
    sourceId: sourceId,
    title: title ?? this.title,
    description: description,
    cover: cover,
    episodes: episodes ?? this.episodes,
    category: category,
    vip: vipStatus,
    heat: heat,
    views: views,
    onlineDate: onlineDate,
    score: score,
    tags: tags,
    releaseStatus: releaseStatus,
    badge: badge,
    author: author,
    peers: peers,
  );
}

bool _sameImage(String a, String b) {
  if (a.isEmpty) return false;
  final left = Uri.tryParse(a);
  final right = Uri.tryParse(b);
  return left != null &&
      right != null &&
      left.hasAuthority &&
      left.host == right.host &&
      left.path == right.path;
}

class Episode {
  Episode(this.raw, int fallback)
    : id = raw['id'] as String? ?? '',
      title = raw['title'] as String? ?? tr('第{0}集', [fallback]),
      number = intValue(raw['currentEpisode']) > 0
          ? intValue(raw['currentEpisode'])
          : _episodeOrdinalFromTitle(raw['title'] as String?, fallback),
      vip = raw['vip'] == true,
      vertical = raw['vertical'] as bool?,
      audio = raw['mediaType'] == 'audio';
  final Map<String, dynamic> raw;
  final String id;
  final String title;
  final int number;
  final bool vip;
  final bool? vertical;
  final bool audio;

  static final _numbered = RegExp(
    r'^(第|ep\.?|e)?\s*\d+\s*[集章话話回期节節]?$',
    caseSensitive: false,
  );

  bool get named {
    final text = title.trim();
    return text.isNotEmpty && !_numbered.hasMatch(text);
  }

  String get label => named ? title.trim() : tr('第 {0} 集', [number]);
}

final _episodesNamedCache = Expando<bool>();

bool episodesNamed(List<Episode> episodes) {
  if (episodes.isEmpty) return false;
  if (_episodesNamedCache[episodes] case final cached?) return cached;
  final threshold = episodes.length ~/ 2;
  var named = 0;
  var remaining = episodes.length;
  for (final episode in episodes) {
    if (episode.named && ++named > threshold) {
      return _episodesNamedCache[episodes] = true;
    }
    remaining--;
    if (named + remaining <= threshold) {
      return _episodesNamedCache[episodes] = false;
    }
  }
  return _episodesNamedCache[episodes] = named * 2 > episodes.length;
}

class DramaDetail {
  DramaDetail(
    this.drama,
    this.episodes, {
    this.warning = '',
    this.seasons = const [],
  });
  final Drama drama;
  final List<Episode> episodes;
  final String warning;
  final List<DramaSeason> seasons;

  DramaSeason? get nextSeason {
    final index = seasons.indexWhere((season) => season.drama.id == drama.id);
    return index < 0 || index + 1 >= seasons.length ? null : seasons[index + 1];
  }

  factory DramaDetail.fromJson(Map<String, dynamic> json) {
    final rows = json['chapters'] as List? ?? const [];
    final episodes = [
      for (var i = 0; i < rows.length; i++) Episode(_jsonMap(rows[i]), i + 1),
    ];
    // 有些站源返回的章节顺序是 1..8,10,9；只要编号正好覆盖 1..N，
    // 就按自然数字顺序展示，第10集必须排在8/9集后面。
    final numbers = {for (final episode in episodes) episode.number};
    if (episodes.length > 1 &&
        numbers.length == episodes.length &&
        numbers.every((number) => number >= 1 && number <= episodes.length)) {
      episodes.sort((a, b) => a.number.compareTo(b.number));
    }
    return DramaDetail(
      Drama.fromJson(_jsonMap(json['drama'])),
      episodes,
      warning: json['warning'] as String? ?? '',
    );
  }
}

int _episodeOrdinalFromTitle(String? rawTitle, int fallback) {
  final title = rawTitle?.trim() ?? '';
  if (title.isEmpty) return fallback;
  final matches = RegExp(r'第\s*(\d+)\s*[集话話章回期]').allMatches(title).toList();
  if (matches.isNotEmpty) {
    final value = int.tryParse(matches.last.group(1) ?? '');
    if (value != null && value > 0) return value;
  }
  return fallback;
}

class DramaSeason {
  const DramaSeason({required this.number, required this.drama});
  final int number;
  final Drama drama;

  String get label => tr('第{0}季', [number]);

  bool get upcoming {
    final date = DateTime.tryParse(drama.onlineDate);
    if (date == null) return drama.episodes == 0;
    final now = DateTime.now();
    return date.isAfter(DateTime(now.year, now.month, now.day));
  }

  String? get onlineLabel {
    final date = DateTime.tryParse(drama.onlineDate);
    if (date == null) return null;
    String two(int value) => value.toString().padLeft(2, '0');
    final day = '${two(date.month)}-${two(date.day)}';
    return upcoming ? tr('{0} 待上线', [day]) : tr('{0} 上线', [day]);
  }

  factory DramaSeason.fromJson(Map<String, dynamic> json) => DramaSeason(
    number: json['number'] as int? ?? 0,
    drama: Drama.fromJson(_jsonMap(json['drama'])),
  );
}

class CatalogPage {
  CatalogPage(
    this.items, {
    this.hasMore = false,
    this.warning = '',
    this.page = 1,
    this.fresh = false,
  });
  final List<Drama> items;
  final bool hasMore;
  final String warning;
  final int page;
  final bool fresh;
  factory CatalogPage.fromJson(Map<String, dynamic> json) => CatalogPage(
    [
      for (final row in json['items'] as List? ?? const [])
        Drama.fromJson(_jsonMap(row)),
    ],
    hasMore: json['hasMore'] == true,
    warning: json['warning'] as String? ?? '',
    page: intValue(json['page']) > 0 ? intValue(json['page']) : 1,
    fresh: json['fresh'] == true,
  );
}

class PlaybackPlan {
  const PlaybackPlan({
    required this.url,
    this.decryptedUrl = '',
    this.headers = const {},
    this.decryptionKey = '',
    this.quality = 0,
    this.qualities = const [],
    this.session = '',
    this.danmakuId = '',
    this.danmakuLocal = false,
    this.prefetchedBytes = 0,
    this.expiresAt = 0,
    this.routeIndex = 0,
    this.routeCount = 1,
    this.local = false,
    this.proxyUrl = '',
  });
  final String url;
  final String decryptedUrl;
  final Map<String, String> headers;
  final String decryptionKey;
  final int quality;
  final List<int> qualities;
  final String session;
  final String danmakuId;
  final bool danmakuLocal;
  final int prefetchedBytes;
  final int expiresAt;
  final int routeIndex;
  final int routeCount;
  final bool local;

  /// 可选：这一条播放计划专用的 HTTP 代理（如 xiaoguo://channel 的公开视频走
  /// App 自带本地代理）。空串=沿用原来的直连/模块分流逻辑。
  final String proxyUrl;
  bool get hasDanmaku => session.isNotEmpty && danmakuId.isNotEmpty;
  bool get hasAlternative => session.isNotEmpty && routeIndex + 1 < routeCount;
  String get decryptedOrRawUrl => decryptedUrl.isNotEmpty ? decryptedUrl : url;
  factory PlaybackPlan.fromJson(Map<String, dynamic> json) => PlaybackPlan(
    url: json['url'] as String? ?? '',
    decryptedUrl: json['decryptedUrl'] as String? ?? '',
    local: json['local'] == true,
    headers: (json['headers'] as Map? ?? {}).map(
      (key, value) => MapEntry(key.toString(), value.toString()),
    ),
    decryptionKey: json['decryptionKey'] as String? ?? '',
    quality: intValue(json['quality']),
    qualities: (json['qualities'] as List? ?? []).map(intValue).toSet().toList()
      ..sort((a, b) => b.compareTo(a)),
    session: json['session'] as String? ?? '',
    danmakuId: json['danmakuId'] as String? ?? '',
    danmakuLocal: json['danmakuLocal'] == true,
    prefetchedBytes: intValue(json['prefetchedBytes']),
    expiresAt: intValue(json['expiresAt']),
    routeIndex: intValue(json['routeIndex']),
    routeCount: intValue(json['routeCount']) > 0
        ? intValue(json['routeCount'])
        : 1,
    proxyUrl: json['proxyUrl'] as String? ?? '',
  );
}

class WatchEntry {
  WatchEntry({
    required this.drama,
    required this.episode,
    required this.position,
    required this.duration,
    required this.updatedAt,
  });
  final Drama drama;
  final int episode;
  final double position;
  final double duration;
  final DateTime updatedAt;
  bool get finished => duration > 1 && position >= duration - 1;
  Map<String, dynamic> toJson() => {
    'drama': drama.toJson(),
    'episode': episode,
    'position': position,
    'duration': duration,
    'updatedAt': updatedAt.toIso8601String(),
  };
  factory WatchEntry.fromJson(Map<String, dynamic> json) => WatchEntry(
    drama: Drama.fromJson(Map<String, dynamic>.from(json['drama'] as Map)),
    episode: intValue(json['episode']),
    position: (json['position'] as num?)?.toDouble() ?? 0,
    duration: (json['duration'] as num?)?.toDouble() ?? 0,
    updatedAt:
        DateTime.tryParse(json['updatedAt'].toString()) ?? DateTime(2000),
  );
}

class DownloadJob {
  const DownloadJob({
    required this.id,
    required this.drama,
    required this.episode,
    required this.state,
    this.bytes = 0,
    this.total = 0,
    this.progress = 0,
    this.quality = 0,
    this.actualQuality = 0,
    this.error = '',
    this.created = 0,
    this.revision = 0,
    this.archived = false,
    this.durationMs = 0,
    this.danmakuCached = false,
    this.danmakuCount = 0,
  });
  final int created;
  final int revision;
  final bool archived;
  final int durationMs;
  final bool danmakuCached;
  final int danmakuCount;
  final String id;
  final Drama drama;
  final Episode episode;
  final String state;
  final int bytes;
  final int total;
  final double progress;
  final int quality;
  final int actualQuality;
  final String error;
  bool get completed => state == 'completed';
  bool get active => state == 'queued' || state == 'downloading';
  bool get resumable => state == 'paused' || state == 'failed';
  bool get converting => state == 'converting';
  String get stateLabel => switch (state) {
    'queued' => tr('等待下载'),
    'downloading' => tr('正在下载'),
    'converting' => tr('正在处理'),
    'paused' => tr('已暂停'),
    'failed' => tr('下载失败'),
    'completed' => tr('已下载'),
    'removing' => tr('正在取消'),
    _ => tr('等待更新'),
  };
  factory DownloadJob.fromJson(Map<String, dynamic> value) => DownloadJob(
    id: value['id'] as String? ?? '',
    drama: Drama.fromJson(Map<String, dynamic>.from(value['drama'] as Map)),
    episode: Episode(
      Map<String, dynamic>.from(value['chapter'] as Map),
      intValue(value['index']),
    ),
    state: value['state'] as String? ?? 'failed',
    bytes: intValue(value['bytes']),
    total: intValue(value['total']),
    progress: ((value['progress'] as num?)?.toDouble() ?? 0).clamp(0, 1),
    quality: intValue(value['quality']),
    actualQuality: intValue(value['actualQuality']),
    error: value['error'] as String? ?? '',
    created: intValue(value['created']),
    revision: intValue(value['revision']),
    archived: value['archived'] == true,
    durationMs: intValue(value['durationMs']),
    danmakuCached: value['danmakuCached'] == true,
    danmakuCount: intValue(value['danmakuCount']),
  );
}

typedef DownloadConversion = ({String input, String key, String output});
typedef CastDevice = ({String id, String name});
typedef CastStatus = ({String state, double position, double duration});

/// 模块给出的直播间入口（直播能力，不走 manifest capability 声明，兼容旧模块）。
class SourceLiveRoom {
  const SourceLiveRoom({
    this.live = false,
    this.title = '',
    this.roomId = '',
    this.appId = '',
    this.hostUid = '',
    this.debuggable = false,
    this.url = '',
    this.reason = '',
  });

  factory SourceLiveRoom.fromJson(Map<String, dynamic> json) => SourceLiveRoom(
    live: json['live'] == true,
    title: json['title'] as String? ?? '',
    roomId: json['roomId'] as String? ?? '',
    appId: json['appId'] as String? ?? '',
    hostUid: json['hostUid'] as String? ?? '',
    debuggable: json['debuggable'] == true,
    url: json['url'] as String? ?? '',
    reason: json['reason'] as String? ?? '',
  );

  final bool live;
  final String title;
  final String roomId;
  final String appId;
  final String hostUid;
  final bool debuggable;

  /// 模块直接给出的可播放直播页地址（可空）。
  final String url;
  final String reason;

  bool get hasUrl => url.trim().isNotEmpty;
  bool get hasSdkRoom =>
      roomId.trim().isNotEmpty && appId.trim().isNotEmpty && hostUid.trim().isNotEmpty;
  bool get openable => live && (hasUrl || hasSdkRoom);
}

class SourceLiveAssertion {
  const SourceLiveAssertion({
    this.appId = '',
    this.assertion = '',
    this.expiresIn = 0,
  });

  factory SourceLiveAssertion.fromJson(Map<String, dynamic> json) =>
      SourceLiveAssertion(
        appId: json['appId'] as String? ?? '',
        assertion: json['assertion'] as String? ?? '',
        expiresIn: intValue(json['expiresIn']),
      );

  final String appId;
  final String assertion;
  final int expiresIn;

  bool get valid => appId.isNotEmpty && assertion.isNotEmpty && expiresIn > 0;
}

List<Map<String, dynamic>> readJsonList(String? value) {
  try {
    return (jsonDecode(value ?? '[]') as List)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  } catch (_) {
    return [];
  }
}
