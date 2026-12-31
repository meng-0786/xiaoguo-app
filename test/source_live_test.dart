import 'package:duanju_app/models.dart';
import 'package:duanju_app/ui/live/live_launch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('SourceLiveRoom accepts a full SDK room', () {
    final room = SourceLiveRoom.fromJson({
      'live': true,
      'title': '测试主播',
      'roomId': 'room-1',
      'appId': 'app-1',
      'hostUid': 'host-1',
      'debuggable': true,
    });
    expect(room.openable, isTrue);
    expect(room.hasSdkRoom, isTrue);
    expect(room.hasUrl, isFalse);
    expect(room.title, '测试主播');
    expect(room.debuggable, isTrue);
  });

  test('SourceLiveRoom accepts a module supplied URL', () {
    final room = SourceLiveRoom.fromJson({
      'live': true,
      'url': 'https://example.invalid/live/room',
    });
    expect(room.openable, isTrue);
    expect(room.hasUrl, isTrue);
    expect(room.hasSdkRoom, isFalse);
  });

  test('SourceLiveRoom rejects offline or incomplete rooms', () {
    expect(
      SourceLiveRoom.fromJson({'live': false, 'reason': '主播当前未开播'}).openable,
      isFalse,
    );
    expect(
      SourceLiveRoom.fromJson({
        'live': true,
        'roomId': 'room-1',
        'appId': 'app-1',
      }).openable,
      isFalse,
    );
    expect(
      SourceLiveRoom.fromJson({
        'live': true,
        'roomId': 'room-1',
        'appId': 'app-1',
        'debuggable': false,
      }).openable,
      isFalse,
    );
  });

  test('SourceLiveAssertion validates the module response', () {
    final ok = SourceLiveAssertion.fromJson({
      'appId': 'app-1',
      'assertion': 'signed-token',
      'expiresIn': 60,
    });
    expect(ok.valid, isTrue);
    expect(
      SourceLiveAssertion.fromJson({
        'appId': 'app-1',
        'assertion': '',
        'expiresIn': 0,
      }).valid,
      isFalse,
    );
  });

  test('only live-badged dramas take the live entry', () {
    const live = Drama(
      id: 'tangxin:creator:1',
      source: 'tangxin',
      title: '主播',
      badge: '直播中',
      category: '直播',
    );
    const normal = Drama(
      id: 'tangxin:1',
      source: 'tangxin',
      title: '视频',
      category: '最新',
    );
    expect(looksLikeLiveDrama(live), isTrue);
    expect(looksLikeLiveDrama(normal), isFalse);
  });
}
