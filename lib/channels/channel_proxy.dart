import '../vpn/subscription_manager.dart';

/// 仅本地验收构建可传 --dart-define=CHANNEL_TEST_PROXY=127.0.0.1:7897；
/// 正常发布构建为空，不会影响用户网络设置。
const String channelTestProxy = String.fromEnvironment('CHANNEL_TEST_PROXY');

/// HttpClient.findProxy 回调：与模块订阅/安装的公共网络请求一致，
/// App 自带本地代理运行中时走本地代理；否则交给环境默认（手机上是系统 VPN）。
String channelFindProxy(Uri uri) {
  if (channelTestProxy.isNotEmpty) return 'PROXY $channelTestProxy';
  try {
    return VpnController.instance.findProxyForUtility(uri);
  } catch (_) {
    return 'DIRECT';
  }
}

/// 给现有 ExoPlayer / mpv 的 http-proxy 参数用；没开本地代理时返回 null（直连）。
String? channelTransportProxyUrl() {
  if (channelTestProxy.isNotEmpty) return 'http://$channelTestProxy';
  try {
    final vpn = VpnController.instance;
    if (vpn.mode != 'direct' && vpn.running && vpn.port > 0) {
      return 'http://127.0.0.1:${vpn.port}';
    }
  } catch (_) {}
  return null;
}
