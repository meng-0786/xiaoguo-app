import '../core_bridge.dart';
import '../local_store.dart';
import '../models.dart';
import '../ui/player/playback_handle.dart';
import 'channel_proxy.dart';

/// 频道帖子里的一条可播放媒体（已由公开预览直链或 TDLib 缓存解析）。
class ChannelMediaRequest {
  const ChannelMediaRequest({
    required this.id,
    required this.title,
    required this.url,
    this.channelName = '',
    this.channelUsername = '',
    this.headers = const {},
    this.local = false,
    this.cover = '',
    this.messageId = 0,
  });

  /// 唯一标识，例如 telegram:<channel>/<messageId> 或 tdlib:<fileId>。
  final String id;
  final String title;
  final String channelName;
  final String channelUsername;
  final String url;
  final Map<String, String> headers;
  final bool local;
  final String cover;
  final int messageId;
}

/// 频道媒体 → 现有 PlaybackSession/PlaybackHandle 的适配层。
///
/// 不给频道另写播放器或播放内核：这里只把一条已解析地址包成最小的
/// DramaDetail（1 集）+ 预解析 PlaybackPlan，然后照常走 PlaybackHandle。
class ChannelPlaybackAdapter {
  const ChannelPlaybackAdapter._();

  static const channelSourceId = 'telegram_channel';

  static DramaDetail buildDetail(ChannelMediaRequest request) {
    final title = request.title.trim().isNotEmpty
        ? request.title.trim()
        : (request.channelName.trim().isNotEmpty
              ? request.channelName.trim()
              : '频道视频');
    final drama = Drama(
      id: request.id,
      source: channelSourceId,
      sourceId: request.id,
      title: title,
      description: request.channelName,
      cover: request.cover,
      episodes: 1,
      category: 'Telegram 频道',
      tags: const ['频道'],
      badge: '频道',
    );
    final episode = Episode({
      'id': '${request.id}#video',
      'title': '频道视频',
      'currentEpisode': 1,
      'mediaType': 'video',
    }, 1);
    return DramaDetail(drama, [episode]);
  }

  static PlaybackPlan buildPlan(ChannelMediaRequest request) {
    final url = request.url.trim();
    if (url.isEmpty) {
      throw ArgumentError('频道媒体地址为空');
    }
    return PlaybackPlan(
      url: url,
      headers: request.headers,
      quality: 0,
      qualities: const [],
      session: '',
      danmakuId: '',
      routeIndex: 0,
      routeCount: 1,
      local: request.local,
      proxyUrl: request.local ? '' : (channelTransportProxyUrl() ?? ''),
    );
  }

  static PlaybackHandle buildHandle({
    required AppRepository repository,
    required LocalStore store,
    required ChannelMediaRequest request,
    bool autoplay = true,
  }) {
    return PlaybackHandle(
      repository: repository,
      store: store,
      detail: buildDetail(request),
      index: 0,
      autoplay: autoplay,
      preopen: false,
      television: false,
      preResolvedPlan: buildPlan(request),
      persistProgress: false,
      channelMedia: true,
    );
  }
}
