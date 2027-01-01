import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'lan_module_server.dart' show isPrivateIpv4, localLanAddresses;

/// 局域网互联的发现广播标识与协议版本。
const String lanBeaconApp = 'guoapp-lan';
const int lanBeaconVersion = 1;
const int lanDiscoveryPort = 17656;
const Duration lanPeerStaleAfter = Duration(seconds: 12);

class LanPeer {
  const LanPeer({
    required this.id,
    required this.name,
    required this.address,
    required this.port,
    this.lastSeen,
  });

  final String id;
  final String name;
  final String address;
  final int port;
  final DateTime? lastSeen;

  LanPeer copyWith({String? name, DateTime? lastSeen}) => LanPeer(
    id: id,
    name: name ?? this.name,
    address: address,
    port: port,
    lastSeen: lastSeen ?? this.lastSeen,
  );

  @override
  bool operator ==(Object other) =>
      other is LanPeer &&
      other.id == id &&
      other.address == address &&
      other.port == port;

  @override
  int get hashCode => Object.hash(id, address, port);

  @override
  String toString() => 'LanPeer($id, $name, $address:$port)';
}

String encodeLanBeacon({
  required String id,
  required String name,
  required int port,
}) => jsonEncode({
  'app': lanBeaconApp,
  'v': lanBeaconVersion,
  'id': id,
  'name': name,
  'port': port,
});

/// 解析一块 UDP 广播并校验来源/格式。返回 null 表示不是本 App 的有效设备。
LanPeer? decodeLanBeacon(String raw, String senderAddress) {
  try {
    final value = jsonDecode(raw);
    if (value is! Map) return null;
    if (value['app'] != lanBeaconApp || value['v'] != lanBeaconVersion) {
      return null;
    }
    final id = value['id'];
    final name = value['name'];
    final port = value['port'];
    if (id is! String || id.trim().isEmpty || id.length > 128) return null;
    if (port is! int || port <= 0 || port > 65535) return null;
    if (!isPrivateIpv4(senderAddress) && !senderAddress.startsWith('127.')) {
      return null;
    }
    var safeName = name is String ? name.trim() : '';
    if (safeName.isEmpty) safeName = '小果影视设备';
    if (safeName.length > 48) safeName = safeName.substring(0, 48);
    return LanPeer(
      id: id.trim(),
      name: safeName,
      address: senderAddress,
      port: port,
    );
  } catch (_) {
    return null;
  }
}

/// 局域网互联：同 Wi-Fi 设备互相发现 + 配对。
///
/// MVP 范围：设备名、在线状态、UDP 广播发现、点发现设备配对并记住对方；
/// 「允许已配对设备随时连接」决定离开页面后是否继续监听。
/// 发现端口固定 [lanDiscoveryPort]；控制端口由系统分配，写进广播包。
class LanInterconnectService {
  LanInterconnectService._();
  static final LanInterconnectService instance = LanInterconnectService._();

  RawDatagramSocket? _udp;
  HttpServer? _server;
  Timer? _announceTimer;
  Timer? _pruneTimer;
  String _deviceId = '';
  String _deviceName = '';
  int _controlPort = 0;
  void Function(String id)? _onPeerPaired;

  /// 收到对方发来的同步快照时由页面注册：把 incoming 与本机合并、必要时落地，
  /// 返回合并后的快照内容。null 表示本页未打开、暂不接受同步。
  Future<String> Function(String incoming)? onSyncRequest;

  /// 收到对方「播放投送/接力」时由 App 注册的回调（全局导航弹出确认）。
  void Function(Map<String, dynamic> data)? onHandoffRequest;

  /// 收到对方发来的模块 zip（base64）：页面注册，返回结果说明。
  Future<String> Function(String fileName, String data)? onModuleRequest;
  final Map<String, LanPeer> _peers = {};

  final ValueNotifier<List<LanPeer>> peers = ValueNotifier(const []);
  final ValueNotifier<bool> online = ValueNotifier(false);
  final ValueNotifier<int> port = ValueNotifier(0);

  bool get running => _udp != null && _server != null;
  int get controlPort => _controlPort;
  String get deviceId => _deviceId;
  String get deviceName => _deviceName;

  Future<bool> start({
    required String id,
    required String name,
    void Function(String id)? onPeerPaired,
  }) async {
    _deviceId = id;
    _deviceName = name;
    if (onPeerPaired != null) _onPeerPaired = onPeerPaired;
    if (running) return true;
    try {
      final udp = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        lanDiscoveryPort,
        reuseAddress: true,
      );
      udp.broadcastEnabled = true;
      udp.listen(_onUdpEvent);
      final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      server.listen(_onHttp);
      _udp = udp;
      _server = server;
      _controlPort = server.port;
      port.value = _controlPort;
      online.value = true;
      _announceTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => unawaited(_announce()),
      );
      _pruneTimer = Timer.periodic(
        const Duration(seconds: 3),
        (_) => _prune(),
      );
      unawaited(_announce());
      return true;
    } catch (_) {
      _udp?.close();
      _udp = null;
      await _server?.close(force: true);
      _server = null;
      online.value = false;
      port.value = 0;
      return false;
    }
  }

  void rename(String name) {
    _deviceName = name;
    unawaited(_announce());
  }

  Future<void> _onUdpEvent(RawSocketEvent event) async {
    if (event != RawSocketEvent.read) return;
    final datagram = _udp?.receive();
    if (datagram == null) return;
    final peer = decodeLanBeacon(
      utf8.decode(datagram.data, allowMalformed: true),
      datagram.address.address,
    );
    if (peer == null || peer.id == _deviceId) return;
    _peers[peer.id] = peer.copyWith(lastSeen: DateTime.now());
    _publishPeers();
  }

  void _publishPeers() {
    final list = _peers.values.toList()
      ..sort((a, b) {
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return byName != 0 ? byName : a.id.compareTo(b.id);
      });
    peers.value = List.unmodifiable(list);
  }

  void _prune() {
    final now = DateTime.now();
    final before = _peers.length;
    _peers.removeWhere(
      (_, peer) =>
          peer.lastSeen == null ||
          now.difference(peer.lastSeen!) > lanPeerStaleAfter,
    );
    if (_peers.length != before) _publishPeers();
  }

  Future<void> _announce() async {
    final udp = _udp;
    if (udp == null || _deviceId.isEmpty) return;
    final payload = utf8.encode(
      encodeLanBeacon(id: _deviceId, name: _deviceName, port: _controlPort),
    );
    final targets = <String>{'255.255.255.255'};
    try {
      for (final host in await localLanAddresses()) {
        final parts = host.split('.');
        if (parts.length == 4 && isPrivateIpv4(host)) {
          targets.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
        }
      }
    } catch (_) {}
    for (final host in targets) {
      try {
        udp.send(payload, InternetAddress(host), lanDiscoveryPort);
      } catch (_) {}
    }
  }

  Future<void> _onHttp(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (request.method == 'GET' && path == '/guoapp-lan/identify') {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'app': lanBeaconApp,
            'v': lanBeaconVersion,
            'id': _deviceId,
            'name': _deviceName,
            'port': _controlPort,
          }),
        );
      } else if (request.method == 'POST' && path == '/guoapp-lan/pair') {
        final body = await utf8.decoder.bind(request).join();
        final value = jsonDecode(body);
        final id = value is Map ? value['id'] : null;
        if (id is String && id.trim().isNotEmpty && id != _deviceId) {
          _onPeerPaired?.call(id.trim());
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({'ok': true, 'id': _deviceId, 'name': _deviceName}),
          );
        } else {
          request.response.statusCode = HttpStatus.badRequest;
          request.response.write('{"ok":false}');
        }
      } else if (request.method == 'POST' && path == '/guoapp-lan/sync') {
        final handler = onSyncRequest;
        if (handler == null) {
          request.response.statusCode = HttpStatus.serviceUnavailable;
          request.response.write('{"ok":false,"error":"sync unavailable"}');
        } else {
          final body = await utf8.decoder.bind(request).join();
          final merged = await handler(body);
          request.response.headers.contentType = ContentType(
            'application',
            'json',
            charset: 'utf-8',
          );
          request.response.write(merged);
        }
      } else if (request.method == 'POST' && path == '/guoapp-lan/handoff') {
        final body = await utf8.decoder.bind(request).join();
        final value = jsonDecode(body);
        if (value is! Map || value['source'] is! String || value['title'] is! String) {
          request.response.statusCode = HttpStatus.badRequest;
          request.response.write('{"ok":false}');
        } else {
          final handler = onHandoffRequest;
          if (handler != null) {
            handler(Map<String, dynamic>.from(value));
            request.response.headers.contentType = ContentType.json;
            request.response.write('{"ok":true}');
          } else {
            request.response.statusCode = HttpStatus.serviceUnavailable;
            request.response.write('{"ok":false}');
          }
        }
      } else if (request.method == 'POST' && path == '/guoapp-lan/module') {
        final body = await utf8.decoder.bind(request).join();
        final value = jsonDecode(body);
        if (value is! Map ||
            value['fileName'] is! String ||
            value['data'] is! String) {
          request.response.statusCode = HttpStatus.badRequest;
          request.response.write('{"ok":false}');
        } else {
          final handler = onModuleRequest;
          if (handler == null) {
            request.response.statusCode = HttpStatus.serviceUnavailable;
            request.response.write('{"ok":false}');
          } else {
            final result = await handler(
              value['fileName'] as String,
              value['data'] as String,
            );
            request.response.headers.contentType = ContentType(
              'application',
              'json',
              charset: 'utf-8',
            );
            request.response.write(jsonEncode({'ok': true, 'result': result}));
          }
        }
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.badRequest;
      } catch (_) {}
    }
    try {
      await request.response.close();
    } catch (_) {}
  }

  /// 让对面设备记住本机；成功后本页再把对方加入已配对列表。
  Future<bool> pair(LanPeer peer) async {
    if (!running) return false;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.postUrl(
        Uri(
          scheme: 'http',
          host: peer.address,
          port: peer.port,
          path: '/guoapp-lan/pair',
        ),
      );
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({'id': _deviceId, 'name': _deviceName}));
      final response = await request.close().timeout(const Duration(seconds: 6));
      final text = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 3));
      if (response.statusCode != HttpStatus.ok) return false;
      final value = jsonDecode(text);
      return value is Map && value['ok'] == true;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// 把本机快照发给已配对设备；成功返回对方合并后的快照内容。
  Future<String?> syncWith(LanPeer peer, String content) async {
    if (!running) return null;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.postUrl(
        Uri(
          scheme: 'http',
          host: peer.address,
          port: peer.port,
          path: '/guoapp-lan/sync',
        ),
      );
      request.headers.contentType = ContentType.json;
      request.write(content);
      final response = await request.close().timeout(const Duration(seconds: 30));
      final text = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != HttpStatus.ok) return null;
      return text;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// 把当前播放状态投送到已配对设备（对方会弹确认框「播放接力」）。
  Future<bool> sendHandoff(LanPeer peer, Map<String, dynamic> data) async {
    if (!running) return false;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.postUrl(
        Uri(
          scheme: 'http',
          host: peer.address,
          port: peer.port,
          path: '/guoapp-lan/handoff',
        ),
      );
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(data));
      final response = await request.close().timeout(const Duration(seconds: 8));
      await response.drain<void>().catchError((Object _) {});
      return response.statusCode == HttpStatus.ok;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// 把本机导出的模块 zip（base64）发给已配对设备；对方会展开并安装。
  Future<String?> sendModule(
    LanPeer peer,
    String fileName,
    String data,
  ) async {
    if (!running) return null;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.postUrl(
        Uri(
          scheme: 'http',
          host: peer.address,
          port: peer.port,
          path: '/guoapp-lan/module',
        ),
      );
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({'fileName': fileName, 'data': data}));
      final response = await request
          .close()
          .timeout(const Duration(seconds: 120));
      final text = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 120));
      if (response.statusCode != HttpStatus.ok) return null;
      return text;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> stop() async {
    onSyncRequest = null;
    _announceTimer?.cancel();
    _announceTimer = null;
    _pruneTimer?.cancel();
    _pruneTimer = null;
    final udp = _udp;
    _udp = null;
    udp?.close();
    final server = _server;
    _server = null;
    if (server != null) await server.close(force: true);
    _peers.clear();
    peers.value = const [];
    online.value = false;
    port.value = 0;
  }
}
