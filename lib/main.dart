import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'app_device.dart';
import 'app_language.dart';
import 'core_bridge.dart';
import 'diary_service.dart';
import 'explore_feed.dart';
import 'local_files.dart';
import 'lan_interconnect.dart';
import 'local_store.dart';
import 'mini_edge_snap.dart';
import 'models.dart';
import 'picture_in_picture.dart';
import 'playback_session.dart';
import 'portable_data.dart';
import 'resource_settings.dart';
import 'ui/app.dart';
import 'ui/detail/detail_page.dart' show openDramaDetail;
import 'vpn/subscription_manager.dart';
import 'ui/sections/section_page.dart' show initSectionCoverCache;
import 'ui/sections/section_switcher.dart' show preloadCustomBackground;
import 'ui/player/playback_handle.dart';
import 'ui/theme/app_theme.dart';
import 'window_frame.dart';
import 'window_on_top.dart';
import 'windows_data_migration.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 解码缓存扩容（2.0.91）：原 200 张/64MB 三分区共用，预热封面
  // 很快被挤出导致滑回来重下。现 600 张/96MB，封面另有磁盘
  // 字节缓存兜底，被挤出也只读盘解码不走网络。
  PaintingBinding.instance.imageCache.maximumSizeBytes = 192 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 1200;
  if (Platform.isMacOS || Platform.isLinux) {
    AppLifecycleListener(
      onExitRequested: () async {
        await PlaybackSession.disposeForAppExit();
        return AppExitResponse.exit;
      },
    );
  }
  final Future<void>? edgeToEdge = Platform.isAndroid
      ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)
      : null;
  if (Platform.isAndroid) {
    SystemChrome.setSystemUIOverlayStyle(AppTheme.systemBars(Brightness.dark));
  }
  if (Platform.isWindows) {
    enablePortableData();
    if (portableDataPath == null) await migrateWindowsData();
    await windowManager.ensureInitialized();
    await rememberWindowFrame(rememberMaximized: true);
  }
  if (Platform.isMacOS || Platform.isLinux) {
    await windowManager.ensureInitialized();
    try {
      await windowManager.waitUntilReadyToShow(
        const WindowOptions(
          size: Size(1280, 800),
          minimumSize: desktopMinimumSize,
          center: true,
        ),
        () async {
          if (Platform.isMacOS) await rememberWindowFrame();
          await windowManager.show();
        },
      );
    } catch (_) {}
    if (Platform.isLinux) {
      await _installLinuxExitGuard();
    }
  }
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    await restoreWindowOnTop();
    if (Platform.isWindows) await restoreMiniEdgeSnap();
  }
  if (!Platform.isAndroid) {
    ensureMediaKitInitialized();
  }
  final deviceFuture = AppDevice.detect();
  if (edgeToEdge != null) await edgeToEdge;
  final device = await deviceFuture;
  final rendering = Platform.isAndroid
      ? ', 渲染: ${device.usesCompatibleRendering ? 'skia' : 'impeller'}'
      : '';
  DiaryService.add(
    '[App] 应用启动，版本: ${device.version}, '
    '平台: ${Platform.operatingSystem}$rendering',
  );
  // 首帧前解析封面持久目录+索引（旧缓存迁移），重进直接读盘；
  // 同时预载自定义背景设置并预解码，首帧直接带背景不闪白。
  await Future.wait([
    initSectionCoverCache(),
    preloadCustomBackground(),
  ]).timeout(const Duration(milliseconds: 250), onTimeout: () => []);
  runApp(AppBootstrap(device: device));
}

Future<void> _installLinuxExitGuard() async {
  try {
    await windowManager.setPreventClose(true);
    windowManager.addListener(_LinuxExitGuard());
  } catch (_) {}
}

class _LinuxExitGuard with WindowListener {
  bool _closing = false;

  @override
  Future<void> onWindowClose() async {
    if (_closing) return;
    _closing = true;
    try {
      await PlaybackSession.disposeForAppExit();
    } finally {
      windowManager.removeListener(this);
      await windowManager.destroy();
    }
  }
}

class AppBootstrap extends StatefulWidget {
  const AppBootstrap({super.key, this.device = const AppDevice()});
  final AppDevice device;
  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap>
    with WidgetsBindingObserver {
  final repository = NativeRepository();
  // 启动动画只在冷启动（后台划掉后）播一次：进程内重建
  // 直接恢复主页，不重播动画、不等 0.9 秒。
  static LocalStore? _cachedStore;
  LocalStore? store = _cachedStore;
  var booting = _cachedStore == null;
  Object? error;
  late AppDevice device = widget.device;
  LocalStore? _limitsStore;
  int? _sentCacheLimitMb;
  int? _sentLogLimitMb;
  bool? _sentStrictSecurity;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initialize();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _limitsStore?.removeListener(_onLimitsStoreChanged);
    _limitsStore = null;
    store?.dispose();
    super.dispose();
  }

  void _applyStorageLimits(LocalStore local, {bool force = false}) {
    final cache = local.cacheLimitMb;
    final log = local.logLimitMb;
    final strict = local.strictSecurityMode;
    if (!force &&
        cache == _sentCacheLimitMb &&
        log == _sentLogLimitMb &&
        strict == _sentStrictSecurity) {
      return;
    }
    _sentCacheLimitMb = cache;
    _sentLogLimitMb = log;
    _sentStrictSecurity = strict;
    unawaited(
      repository
          .setStorageLimits(cacheLimitMb: cache, logLimitMb: log)
          .catchError((Object _) {}),
    );
    unawaited(
      repository.setStrictSecurity(strict).catchError((Object _) {}),
    );
  }

  void _onLimitsStoreChanged() {
    final local = _limitsStore;
    if (local != null) _applyStorageLimits(local);
  }

  void _bindStorageLimits(LocalStore local) {
    if (!identical(_limitsStore, local)) {
      _limitsStore?.removeListener(_onLimitsStoreChanged);
      _limitsStore = local;
      local.addListener(_onLimitsStoreChanged);
    }
    _applyStorageLimits(local, force: true);
    LanInterconnectService.instance.onHandoffRequest = _onLanHandoff;
    _ensureLanBackground(local);
  }

  /// 收到配对设备的播放投送：弹确认框；同意后把发送端的集数/进度写进本机
  /// 观看记录并用现有详情页自动起播（能继续播就续播）。
  void _onLanHandoff(Map<String, dynamic> data) {
    final local = store;
    final context = guoAppNavigatorKey.currentContext;
    if (local == null || context == null) return;
    final title = (data['title'] as String? ?? '').trim();
    final source = (data['source'] as String? ?? '').trim();
    final dramaId = (data['dramaId'] as String? ?? '').trim();
    final fromName = (data['fromName'] as String? ?? '').trim();
    final index = (data['index'] as num?)?.toInt() ?? 1;
    if (source.isEmpty || dramaId.isEmpty) return;
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('收到播放投送')),
        content: Text(
          tr('{0} 想把「{1}」第 {2} 集投送到这台设备。', [
            fromName.isEmpty ? '局域网设备' : fromName,
            title.isEmpty ? dramaId : title,
            index,
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(tr('忽略')),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(dialog);
              final position = (data['position'] as num?)?.toDouble() ?? 0;
              final durationMs = (data['durationMs'] as num?)?.toInt() ?? 0;
              final drama = Drama(
                id: dramaId,
                source: source,
                title: title.isEmpty ? '局域网投送' : title,
              );
              if (position > 0 && durationMs > 0) {
                await local.saveWatch(
                  WatchEntry(
                    drama: drama,
                    episode: index,
                    position: position,
                    duration: durationMs / 1000,
                    updatedAt: DateTime.now(),
                  ),
                );
              }
              final target = guoAppNavigatorKey.currentContext;
              if (target != null && target.mounted) {
                unawaited(
                  openDramaDetail(target, local, drama, autoplay: true),
                );
              }
            },
            child: Text(tr('播放')),
          ),
        ],
      ),
    );
  }

  /// 「允许已配对设备随时连接」开启且已有配对设备时，App 启动就恢复
  /// 局域网发现监听（进程活着期间）；关闭或没有配对设备时不开。
  void _ensureLanBackground(LocalStore local) {
    if (!local.lanAllowPairedDevices || local.lanPairedDeviceIds.isEmpty) return;
    unawaited(() async {
      try {
        final id = await repository.installId();
        await LanInterconnectService.instance.start(
          id: id,
          name: local.lanDeviceName,
          onPeerPaired: (peerId) =>
              unawaited(local.addLanPairedDevice(peerId)),
        );
      } catch (_) {}
    }());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    DiaryService.add('[App] 生命周期：${state.name}');
    if (state == AppLifecycleState.resumed) {
      if (Platform.isAndroid) {
        unawaited(_refreshDevice());
      }
      if (Platform.isAndroid || Platform.isIOS) {
        unawaited(repository.resetNetwork().catchError((Object _) {}));
      }
    }
    if (!Platform.isIOS) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(
        NativeRepository(
          background: true,
        ).controlDownloads('pauseAll').catchError((Object _) {}),
      );
    }
  }

  Future<void> _refreshDevice() async {
    final detected = await AppDevice.detect(fallback: device);
    if (!mounted ||
        (device.television == detected.television &&
            device.version == detected.version)) {
      return;
    }
    setState(() => device = detected);
  }

  /// 订阅代理残留恢复：期望状态为开启时（用户手动打开后一直保持，
  /// 只有手动关闭才停）不恢复快照，改由 VpnController 自动拉起核心
  /// 并按新端口重写分流；期望关闭时若留有快照（异常退出残留），
  /// 立刻恢复原设置并清快照。旧版 subProxy.* 残留一并清理。
  Future<void> _restoreProxySettingsIfNeeded(
    SharedPreferences preferences,
  ) async {
    final desiredRunning = preferences.getBool('vpn.desiredRunning') ?? false;
    for (final key in ['vpn.snapshot', 'subProxy.snapshot']) {
      if (desiredRunning && key == 'vpn.snapshot') continue;
      final snapshot = preferences.getString(key);
      if (snapshot == null) continue;
      try {
        await repository.saveResourceSettings(
          ResourceSettings.fromJson(
            Map<String, dynamic>.from(jsonDecode(snapshot) as Map),
          ),
        );
        await preferences.remove(key);
      } catch (_) {}
    }
    final legacyKeys = preferences
        .getKeys()
        .where((key) => key.startsWith('subProxy.'))
        .toList();
    for (final key in legacyKeys) {
      await preferences.remove(key);
    }
  }

  Future<void> _initialize() async {
    // 进程内重建：主页已直接显示，初始化在后台补跑，不播动画。
    if (_cachedStore == null) setState(() => error = null);
    // 开启动画播满 0.9 秒再进主页（B 卡片飞入，用户定）：
    // 初始化与动画并行，初始化慢则动画继续呼吸不截断。
    try {
      final (preferences, support, cache, external) = await (
        SharedPreferences.getInstance(),
        getApplicationSupportDirectory(),
        getApplicationCacheDirectory(),
        Platform.isAndroid
            ? getExternalStorageDirectory()
            : Future<Directory?>.value(null),
      ).wait;
      final local = await LocalStore.open(
        preferences,
        LocalFiles(Directory(path.join(support.path, 'store'))),
      );
      // 动漫/漫画不做开机预加载：没进的模块不拉数据不下封面，
      // 不耗订阅流量。进分区时靠本地缓存秒显+当场刷新。
      await repository.initialize(
        supportDirectory: support,
        cacheDirectory: cache,
        externalDirectory: external,
      );
      repository.access = local;
      _bindStorageLimits(local);
      // 主页数据在启动动画期间就开始加载（缓存页先到），
      // 淡入主页时列表与封面已就绪，不出现骨架。
      ExploreFeed.shared(repository, local);
      local.sourcesChanged();
      // 订阅代理：绑定连接设置读写（开启前备份/关闭恢复），
      // 并恢复上次异常退出可能残留的分流设置。
      VpnController.instance.bindSettingsGateway(
        load: repository.resourceSettings,
        save: repository.saveResourceSettings,
      );
      await _restoreProxySettingsIfNeeded(
        preferences,
      ).catchError((Object _) {});
      // 保活：期望开启时启动即自动恢复核心与分流，不等用户进节点页。
      unawaited(VpnController.instance.ensureLoaded());
      // 动画 1.2 秒：前半段专心播动画不抢帧，后半段主页在
      // 遮罩下建好，动画结束淡出遮罩丝滑进主页。
      _cachedStore = local;
      repository.access = local;
      if (!mounted) return;
      // 不再强制等待 0.75s/1.2s 的启动动画：初始化完成立即显示主页。
      setState(() {
        store = local;
        booting = false;
      });
    } catch (failure) {
      if (mounted) setState(() => error = failure);
    }
  }

  @override
  Widget build(BuildContext context) => DuanjuApp(
    repository: repository,
    store: store,
    bootstrapError: error?.toString(),
    onRetry: _initialize,
    booting: booting,
    television: device.television,
    version: device.version,
  );
}
