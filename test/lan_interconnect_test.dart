import 'dart:convert';
import 'dart:io';

import 'package:duanju_app/lan_interconnect.dart';
import 'package:duanju_app/lan_sync.dart';
import 'package:duanju_app/webdav_sync_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('service receives UDP discovery on loopback', () async {
    final service = LanInterconnectService.instance;
    await service.stop();
    final started = await service.start(id: 'self', name: '自己');
    expect(started, isTrue);
    final sender = await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    try {
      sender.send(
        utf8.encode(encodeLanBeacon(id: 'peer-1', name: '邻居', port: 34567)),
        InternetAddress.loopbackIPv4,
        lanDiscoveryPort,
      );
      for (var i = 0; i < 50; i++) {
        if (service.peers.value.any((peer) => peer.id == 'peer-1')) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(service.peers.value.any((peer) => peer.id == 'peer-1'), isTrue);
    } finally {
      sender.close();
      await service.stop();
    }
  });

  test('service sync endpoint posts to registered handler', () async {
    // flutter_test 默认把 HttpClient 换成拒绝一切的 mock；这个用例要真实
    // 走本机 HTTP 回环，因此临时恢复真实 HttpClient。
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final service = LanInterconnectService.instance;
    await service.stop();
    final started = await service.start(id: 'self', name: '自己');
    expect(started, isTrue);
    service.onSyncRequest = (incoming) async => 'merged:$incoming';
    try {
      final peer = LanPeer(
        id: 'peer-1',
        name: '邻居',
        address: '127.0.0.1',
        port: service.controlPort,
      );
      final response = await service.syncWith(peer, 'snapshot');
      expect(response, 'merged:snapshot');
      service.onSyncRequest = null;
      expect(await service.syncWith(peer, 'snapshot'), isNull);
    } finally {
      await service.stop();
      HttpOverrides.global = previousOverrides;
    }
  });

  test('service module endpoint posts fileName/data to handler', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final service = LanInterconnectService.instance;
    await service.stop();
    final started = await service.start(id: 'self', name: '自己');
    expect(started, isTrue);
    String? gotName;
    String? gotData;
    service.onModuleRequest = (name, data) async {
      gotName = name;
      gotData = data;
      return '安装 1 个模块';
    };
    try {
      final peer = LanPeer(
        id: 'peer-1',
        name: '邻居',
        address: '127.0.0.1',
        port: service.controlPort,
      );
      final response = await service.sendModule(peer, 'mod.zip', 'AQID');
      expect(response, contains('安装 1 个模块'));
      expect(gotName, 'mod.zip');
      expect(gotData, 'AQID');
      service.onModuleRequest = null;
      expect(await service.sendModule(peer, 'mod.zip', 'AQID'), isNull);
    } finally {
      await service.stop();
      HttpOverrides.global = previousOverrides;
    }
  });

  test('service handoff endpoint reaches handler', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final service = LanInterconnectService.instance;
    await service.stop();
    final started = await service.start(id: 'self', name: '自己');
    expect(started, isTrue);
    Map<String, dynamic>? received;
    service.onHandoffRequest = (data) => received = data;
    try {
      final peer = LanPeer(
        id: 'peer-1',
        name: '邻居',
        address: '127.0.0.1',
        port: service.controlPort,
      );
      final ok = await service.sendHandoff(peer, {
        'source': 'tangxin',
        'title': '测试',
        'index': 2,
        'position': 12.5,
      });
      expect(ok, isTrue);
      expect(received?['title'], '测试');
      service.onHandoffRequest = null;
      expect(await service.sendHandoff(peer, {'title': 'x'}), isFalse);
    } finally {
      await service.stop();
      HttpOverrides.global = previousOverrides;
    }
  });

  test('LAN sync payload carries content preferences and merges them', () {
    final payload = LanSyncPayload(
      snapshot: SyncSnapshot.empty(),
      blockTaggedContent: true,
      hideUntaggedContent: true,
      blockedTags: const ['恐怖'],
      appSettings: const {'fontWeightMode': 'on'},
    );
    final encoded = payload.encode();
    final decoded = LanSyncPayload.decode(encoded);
    expect(decoded.blockedTags, ['恐怖']);
    expect(decoded.blockTaggedContent, isTrue);
    expect(decoded.hideUntaggedContent, isTrue);
    expect(decoded.appSettings['fontWeightMode'], 'on');
    expect(decoded.snapshot.favorites, isEmpty);

    final remote = LanSyncPayload(
      snapshot: SyncSnapshot.empty(),
      blockTaggedContent: false,
      hideUntaggedContent: false,
      blockedTags: const ['恐怖', '惊悚'],
    );
    final merged = LanSyncPayload.mergePrefs(payload, remote);
    expect(merged.blockTaggedContent, isTrue);
    expect(merged.hideUntaggedContent, isTrue);
    expect(merged.blockedTags, ['恐怖', '惊悚']);

    // 535 的旧纯 SyncSnapshot 内容也能解码（偏好取默认）。
    final legacy = LanSyncPayload.decode(SyncSnapshot.empty().encode());
    expect(legacy.blockTaggedContent, isTrue);
    expect(legacy.hideUntaggedContent, isFalse);
    expect(legacy.blockedTags, isEmpty);
  });

  test('beacon round trip and validation', () {
    final packet = encodeLanBeacon(id: 'abc', name: '小埋的手机', port: 41234);
    final peer = decodeLanBeacon(packet, '192.168.1.23');
    expect(peer, isNotNull);
    expect(peer!.id, 'abc');
    expect(peer.name, '小埋的手机');
    expect(peer.address, '192.168.1.23');
    expect(peer.port, 41234);

    expect(decodeLanBeacon(packet, '8.8.8.8'), isNull);
    expect(decodeLanBeacon('not-json', '192.168.1.23'), isNull);
    expect(
      decodeLanBeacon(
        jsonEncode({'app': 'other', 'v': 1, 'id': 'a', 'port': 1}),
        '192.168.1.23',
      ),
      isNull,
    );
    expect(
      decodeLanBeacon(
        jsonEncode({
          'app': 'guoapp-lan',
          'v': 1,
          'id': 'a',
          'name': 'x',
          'port': 70000,
        }),
        '192.168.1.23',
      ),
      isNull,
    );
  });

  test('LAN name and paired device ids persist in LocalStore', () async {
    final store = await openStore();
    expect(store.lanDeviceName, isNotEmpty);
    await store.setLanDeviceName('客厅手机');
    expect(store.lanDeviceName, '客厅手机');
    expect(store.lanPairedDeviceIds, isEmpty);
    await store.addLanPairedDevice('peer-a');
    await store.addLanPairedDevice('peer-a');
    await store.addLanPairedDevice('peer-b');
    expect(store.lanPairedDeviceIds, ['peer-a', 'peer-b']);
    await store.removeLanPairedDevice('peer-a');
    expect(store.lanPairedDeviceIds, ['peer-b']);
  });
}
