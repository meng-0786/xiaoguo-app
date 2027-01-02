import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../lan_interconnect.dart';
import '../../lan_sync.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../../webdav_sync_data.dart';
import '../app_scope.dart';
import '../modules/module_install.dart' show applyModuleInstall;

/// 设置 → 网络与安全 → 局域网互联。
/// 打开本页即可被同一 Wi-Fi 的其他小果设备发现；点「配对」后记住对方。
class LanInterconnectPage extends StatefulWidget {
  const LanInterconnectPage({super.key, required this.store});
  final LocalStore store;

  @override
  State<LanInterconnectPage> createState() => _LanInterconnectPageState();
}

class _LanInterconnectPageState extends State<LanInterconnectPage> {
  LanInterconnectService get _service => LanInterconnectService.instance;
  AppRepository? _repository;
  bool _started = false;
  bool _starting = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStore);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final repository = AppScope.of(context).repository;
      _repository = repository;
      final id = await repository.installId();
      final ok = await _service.start(
        id: id,
        name: widget.store.lanDeviceName,
        onPeerPaired: _onPairedByPeer,
      );
      _service.onSyncRequest = _mergeIncoming;
      _service.onModuleRequest = _receiveModule;
      if (mounted) {
        setState(() {
          _starting = false;
          _failed = !ok;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _starting = false;
          _failed = true;
        });
      }
    }
  }

  void _onPairedByPeer(String id) {
    unawaited(widget.store.addLanPairedDevice(id));
  }

  /// 对方发来同步快照：和本机合并（收藏、追剧状态、观看记录、最近搜索），
  Map<String, dynamic> _appSettingsSnapshot() {
    final store = widget.store;
    return {
      'activeSource': store.source,
      'sourceSwitches': {
        for (final site in SourceSite.values)
          if (site.id != 'hongguo') site.id: store.sourceEnabled(site.id),
      },
      'fontWeightMode': store.fontWeightMode,
      'hapticFeedbackLevel': store.hapticFeedbackLevel,
      'ambientGlow': store.ambientGlow,
      'showPlaybackInfo': store.showPlaybackInfo,
      'autoHideControls': store.autoHideControls,
      'autoSelectRoute': store.autoSelectRoute,
      'oledBurnInProtection': store.oledBurnInProtection,
      'playbackOverlayOpacity': store.playbackOverlayOpacity,
      'feedButtons': {
        for (final key in const [
          'favorite',
          'follow',
          'episodes',
          'mute',
          'swipe',
          'fullscreen',
          'landscape_episodes',
          'landscape_quality',
          'landscape_speed',
          'landscape_mini',
          'landscape_lock',
        ])
          key: store.feedButtonVisible(key),
      },
    };
  }

  Future<void> _applyAppSettings(Map<String, dynamic> settings) async {
    final store = widget.store;
    final switches = settings['sourceSwitches'];
    if (switches is Map) {
      for (final entry in switches.entries) {
        if (entry.key is String && entry.value is bool) {
          final key = entry.key as String;
          if (key == 'hongguo') continue;
          if (store.sourceEnabled(key) == entry.value) continue;
          if (!SourceSite.isAvailable(key)) continue;
          try {
            await store.setSourceEnabled(key, entry.value as bool);
          } catch (_) {}
        }
      }
    }
    final activeSource = settings['activeSource'];
    if (activeSource is String &&
        activeSource.isNotEmpty &&
        activeSource != store.source &&
        store.sources.any((site) => site.id == activeSource)) {
      try {
        await store.setSource(activeSource);
      } catch (_) {}
    }
    final font = settings['fontWeightMode'];
    if (font is String && font != store.fontWeightMode) {
      await store.setFontWeightMode(font);
    }
    final haptic = settings['hapticFeedbackLevel'];
    if (haptic is String && haptic != store.hapticFeedbackLevel) {
      await store.setHapticFeedbackLevel(haptic);
    }
    final glow = settings['ambientGlow'];
    if (glow is bool && glow != store.ambientGlow) {
      await store.setAmbientGlow(glow);
    }
    final info = settings['showPlaybackInfo'];
    if (info is bool && info != store.showPlaybackInfo) {
      await store.setShowPlaybackInfo(info);
    }
    final autoHide = settings['autoHideControls'];
    if (autoHide is String && autoHide != store.autoHideControls) {
      await store.setAutoHideControls(autoHide);
    }
    final autoRoute = settings['autoSelectRoute'];
    if (autoRoute is bool && autoRoute != store.autoSelectRoute) {
      await store.setAutoSelectRoute(autoRoute);
    }
    final oled = settings['oledBurnInProtection'];
    if (oled is bool && oled != store.oledBurnInProtection) {
      await store.setOledBurnInProtection(oled);
    }
    final opacity = settings['playbackOverlayOpacity'];
    if (opacity is num && opacity != store.playbackOverlayOpacity) {
      await store.setPlaybackOverlayOpacity(opacity.toDouble());
    }
    final buttons = settings['feedButtons'];
    if (buttons is Map) {
      for (final entry in buttons.entries) {
        if (entry.key is String && entry.value is bool) {
          final key = entry.key as String;
          if (store.feedButtonVisible(key) != entry.value) {
            await store.setFeedButtonVisible(key, entry.value as bool);
          }
        }
      }
    }
  }

  LanSyncPayload _outgoing(SyncSnapshot snapshot) => LanSyncPayload(
    snapshot: snapshot,
    blockTaggedContent: widget.store.blockTaggedContent,
    hideUntaggedContent: widget.store.hideUntaggedContent,
    blockedTags: widget.store.blockedTags,
    appSettings: _appSettingsSnapshot(),
  );

  Future<void> _applyContentPrefs({
    required bool blockTaggedContent,
    required bool hideUntaggedContent,
    required List<String> blockedTags,
  }) async {
    final store = widget.store;
    if (store.blockedTags.join('\u0001') != blockedTags.join('\u0001')) {
      await store.setBlockedTags(blockedTags);
    }
    if (store.blockTaggedContent != blockTaggedContent) {
      await store.setBlockTaggedContent(blockTaggedContent);
    }
    if (store.hideUntaggedContent != hideUntaggedContent) {
      await store.setHideUntaggedContent(hideUntaggedContent);
    }
  }

  /// 把合并结果落地并把合并后的快照回给对方。
  Future<String> _mergeIncoming(String incoming) async {
    final local = await widget.store.exportSyncSnapshot();
    final outgoing = _outgoing(local);
    final remote = LanSyncPayload.decode(incoming);
    final merged = mergeSyncSnapshots(
      local,
      remote.snapshot,
      now: DateTime.now(),
    );
    if (merged.localChanged) {
      await widget.store.applySyncSnapshot(
        merged.merged,
        epoch: widget.store.profileEpoch,
      );
    }
    final prefs = LanSyncPayload.mergePrefs(outgoing, remote);
    await _applyContentPrefs(
      blockTaggedContent: prefs.blockTaggedContent,
      hideUntaggedContent: prefs.hideUntaggedContent,
      blockedTags: prefs.blockedTags,
    );
    final mergedSettings = {
      ...outgoing.appSettings,
      ...remote.appSettings,
    };
    await _applyAppSettings(mergedSettings);
    return LanSyncPayload(
      snapshot: merged.merged,
      blockTaggedContent: prefs.blockTaggedContent,
      hideUntaggedContent: prefs.hideUntaggedContent,
      blockedTags: prefs.blockedTags,
      appSettings: mergedSettings,
    ).encode();
  }

  Future<void> _sync(LanPeer peer) async {
    if (!widget.store.lanPairedDeviceIds.contains(peer.id)) return;
    final local = await widget.store.exportSyncSnapshot();
    final outgoing = _outgoing(local);
    final mergedContent = await _service.syncWith(peer, outgoing.encode());
    if (mergedContent == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('同步失败：对方没有打开「局域网互联」或网络不通'))),
        );
      }
      return;
    }
    final remote = LanSyncPayload.decode(mergedContent);
    final merged = mergeSyncSnapshots(
      local,
      remote.snapshot,
      now: DateTime.now(),
    );
    if (merged.localChanged) {
      await widget.store.applySyncSnapshot(
        merged.merged,
        epoch: widget.store.profileEpoch,
      );
    }
    final prefs = LanSyncPayload.mergePrefs(outgoing, remote);
    await _applyContentPrefs(
      blockTaggedContent: prefs.blockTaggedContent,
      hideUntaggedContent: prefs.hideUntaggedContent,
      blockedTags: prefs.blockedTags,
    );
    final mergedSettings = {
      ...outgoing.appSettings,
      ...remote.appSettings,
    };
    await _applyAppSettings(mergedSettings);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('已与 {0} 同步收藏、观看记录、追剧状态和内容偏好', [peer.name])),
      ),
    );
    setState(() {});
  }

  /// 对方发来模块 zip：写到临时文件 → 展开 → 逐个准备并安装。
  Future<String> _receiveModule(String fileName, String data) async {
    final repository = _repository;
    if (repository == null) return tr('本机还没准备好');
    final bytes = base64Decode(data);
    final directory = await getTemporaryDirectory();
    final safeName = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final file = File(
      '${directory.path}${Platform.pathSeparator}lan-module-$safeName',
    );
    await file.writeAsBytes(bytes, flush: true);
    final expanded = await repository.expandModuleArchive(file.path);
    final names = <String>[];
    final failures = [...expanded.failures];
    for (final package in expanded.packages) {
      try {
        final module = await repository.prepareModule(file: package.file);
        final warning = await applyModuleInstall(
          repository,
          widget.store,
          module,
        );
        names.add(module.name);
        if (warning != null && warning.isNotEmpty) failures.add(warning);
      } catch (error) {
        failures.add('${package.name}: $error');
      }
    }
    try {
      await file.delete();
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('已接收模块：{0}', [names.isEmpty ? '无' : names.join('、')]),
          ),
        ),
      );
      setState(() {});
    }
    final failText = failures.isEmpty ? '' : '；问题：${failures.join('；')}';
    return tr('安装 {0} 个模块{1}', [names.length, failText]);
  }

  Future<void> _syncModules(LanPeer peer) async {
    if (!widget.store.lanPairedDeviceIds.contains(peer.id)) return;
    final repository = _repository;
    if (repository == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('把模块发送给 {0}？', [peer.name])),
        content: Text(
          tr(
            '会把本机已安装的模块打包发给对方，对方会展开并安装（同 id 的模块会被更新）。接收端会收到之前请确认对方就在旁边。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('发送模块')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final exported = await repository.exportModule();
      final file = File(exported.file);
      if (!await file.exists()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr('没有可导出的模块'))),
          );
        }
        return;
      }
      final data = base64Encode(await file.readAsBytes());
      final response = await _service.sendModule(peer, exported.fileName, data);
      if (!mounted) return;
      if (response == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('模块发送失败：对方没有打开局域网互联或连接中断')),
          ),
        );
        return;
      }
      var result = '';
      try {
        final decoded = jsonDecode(response);
        if (decoded is Map) result = '${decoded['result'] ?? ''}';
      } catch (_) {}
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.isEmpty
                ? tr('已把模块发给 {0}', [peer.name])
                : tr('已把模块发给 {0}：{1}', [peer.name, result]),
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('模块发送失败：{0}', ['$error']))),
      );
    }
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    // 关闭本页 = 不再可被发现；只有开启「允许已配对设备随时连接」且已有
    // 配对设备时才保持监听。
    final keep =
        widget.store.lanAllowPairedDevices &&
        widget.store.lanPairedDeviceIds.isNotEmpty;
    if (!keep) unawaited(_service.stop());
    super.dispose();
  }

  Future<void> _rename() async {
    final controller = TextEditingController(text: widget.store.lanDeviceName);
    final next = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('修改设备名称')),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 24,
          decoration: InputDecoration(hintText: tr('例如：小埋的手机')),
          onSubmitted: (value) => Navigator.pop(dialog, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, controller.text),
            child: Text(tr('保存')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (next == null || !mounted) return;
    await widget.store.setLanDeviceName(next);
    _service.rename(widget.store.lanDeviceName);
    if (mounted) setState(() {});
  }

  Future<void> _pair(LanPeer peer) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('与 {0} 配对？', [peer.name])),
        content: Text(tr('配对后两台设备会被记住；对方打开本页时即可发现并配对。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('配对')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final paired = await _service.pair(peer);
    if (paired) await widget.store.addLanPairedDevice(peer.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          paired ? tr('已与 {0} 配对', [peer.name]) : tr('配对失败：请确认对方也打开了「局域网互联」'),
        ),
      ),
    );
    setState(() {});
  }

  Future<void> _unpair(LanPeer peer) async {
    await widget.store.removeLanPairedDevice(peer.id);
    if (mounted) setState(() {});
  }

  void _help() {
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('找不到设备？')),
        content: Text(
          tr(
            '1. 两台设备要连同一个 Wi-Fi（访客网络、AP 隔离会互相看不到）\n'
            '2. 另一台设备也要打开「局域网互联」本页\n'
            '3. 关掉手机上的 VPN / 分流后再试，或确认路由器没有禁止局域网广播\n'
            '4. 杀掉两边 App 重开，再进本页',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(tr('知道了')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = widget.store.lanDeviceName;
    final platformLabel = Platform.isAndroid
        ? tr('Android 手机')
        : Platform.isIOS
        ? tr('iPhone')
        : tr('桌面设备');
    final status = _starting
        ? tr('正在启动…')
        : _failed
        ? tr('离线（局域网端口监听失败，可能被其他应用占用）')
        : tr('在线');
    return Scaffold(
      appBar: AppBar(title: Text(tr('局域网互联'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.smartphone_rounded),
                  title: Text(tr('设备')),
                  subtitle: Text('$name · $platformLabel'),
                  trailing: TextButton(
                    onPressed: _rename,
                    child: Text(tr('修改名称')),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    _failed ? Icons.wifi_off_rounded : Icons.wifi_rounded,
                    color: _failed ? scheme.error : null,
                  ),
                  title: Text(tr('状态')),
                  subtitle: Text(status),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                tr('请让另一台设备也打开「局域网互联」，并连接同一 Wi-Fi。'),
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _help,
              child: Text(tr('找不到设备？')),
            ),
          ),
          ValueListenableBuilder<List<LanPeer>>(
            valueListenable: _service.peers,
            builder: (context, peers, _) {
              final pairedIds = widget.store.lanPairedDeviceIds;
              return Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                      child: Text(
                        tr('发现的设备（{0}）', [peers.length]),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    if (peers.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
                        child: Text(
                          tr('暂未发现其他设备；请让对方也打开这个页面，并保持同一 Wi-Fi。'),
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      )
                    else
                      for (final peer in peers)
                        ListTile(
                          key: ValueKey('lan-peer-${peer.id}'),
                          leading: Icon(
                            pairedIds.contains(peer.id)
                                ? Icons.link_rounded
                                : Icons.devices_other_rounded,
                          ),
                          title: Text(peer.name),
                          subtitle: Text(
                            '${peer.address} · ${pairedIds.contains(peer.id) ? tr('已配对') : tr('未配对')}',
                          ),
                          trailing: pairedIds.contains(peer.id)
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    FilledButton(
                                      onPressed: () => _sync(peer),
                                      child: Text(tr('同步')),
                                    ),
                                    IconButton(
                                      tooltip: tr('发送模块'),
                                      onPressed: () => _syncModules(peer),
                                      icon: const Icon(Icons.extension_outlined),
                                    ),
                                    IconButton(
                                      tooltip: tr('取消配对'),
                                      onPressed: () => _unpair(peer),
                                      icon: const Icon(Icons.link_off_rounded),
                                    ),
                                  ],
                                )
                              : FilledButton(
                                  onPressed: () => _pair(peer),
                                  child: Text(tr('配对')),
                                ),
                        ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          Card(
            child: SwitchListTile(
              key: const ValueKey('lan-page-allow-paired'),
              title: Text(tr('允许已配对设备随时连接')),
              subtitle: Text(
                tr('关闭时仅打开本页可被发现和连接；开启且已有配对设备时，离开本页后 App 存活期间仍保持监听'),
              ),
              value: widget.store.lanAllowPairedDevices,
              onChanged: (value) => widget.store.setLanAllowPairedDevices(value),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            tr('当前版本已支持：同一 Wi-Fi 下互相发现、配对；已配对设备间点「同步」可双向合并收藏、观看记录、追剧状态、最近搜索和内容屏蔽偏好；在播放页的「投屏/投送」里可选已配对的局域网设备投送当前剧集。模块及其它设置同步、投送后的精确续播还在完善。离开本页后，只有「允许已配对设备随时连接」开启且存在已配对设备时才会继续监听。'),
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
          ),
        ],
      ),
    );
  }
}
