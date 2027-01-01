import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'channel_proxy.dart';

/// 频道公开预览里的图片/视频封面加载：走和频道网页预览相同的代理选择，
/// 这样 App 自带本地代理运行时图片也能加载（普通 Image.network 不吃这个代理）。
class ChannelRemoteImageLoader {
  ChannelRemoteImageLoader._();

  static final LinkedHashMap<String, Future<Uint8List?>> _cache =
      LinkedHashMap<String, Future<Uint8List?>>();

  static Future<Uint8List?> load(String url) {
    final existing = _cache.remove(url);
    if (existing != null) {
      _cache[url] = existing;
      return existing;
    }
    final future = _load(url);
    _cache[url] = future;
    while (_cache.length > 80) {
      _cache.remove(_cache.keys.first);
    }
    return future;
  }

  static Future<Uint8List?> _load(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) return null;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent =
          'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36'
      ..findProxy = channelFindProxy;
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.refererHeader, 'https://t.me/');
      request.headers.set(HttpHeaders.acceptHeader, 'image/avif,image/webp,image/*,*/*;q=0.8');
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        builder.add(chunk);
        if (builder.length > 12 * 1024 * 1024) return null;
      }
      return builder.takeBytes();
    } catch (_) {
      _cache.remove(url);
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
