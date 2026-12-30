import 'package:duanju_app/models.dart';
import 'package:duanju_app/source_share.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  test('站源备注名 / 归档写入本机设置，重载后还在，可清除恢复', () async {
    SourceSite.install(const [
      SourceSite('alpha', '阿尔法站源', ''),
      SourceSite('beta', '贝塔站源', ''),
    ]);
    final store = await openStore();
    expect(store.sourceRemark('alpha'), '');
    expect(store.sourceLabel('alpha'), '阿尔法站源');

    await store.setSourceRemark('alpha', '  我的小站  ');
    expect(store.sourceRemark('alpha'), '我的小站');
    expect(store.sourceLabel('alpha'), '我的小站');
    await store.setSourceArchived('alpha', true);
    expect(store.isSourceArchived('alpha'), isTrue);
    expect(store.isSourceArchived('beta'), isFalse);

    final restarted = await restartStore(store);
    expect(restarted.sourceRemark('alpha'), '我的小站');
    expect(restarted.sourceLabel('alpha'), '我的小站');
    expect(restarted.isSourceArchived('alpha'), isTrue);

    await restarted.setSourceRemark('alpha', '');
    expect(restarted.sourceRemark('alpha'), '');
    expect(restarted.sourceLabel('alpha'), '阿尔法站源');
    await restarted.setSourceArchived('alpha', false);
    expect(restarted.isSourceArchived('alpha'), isFalse);

    expect(
      () => restarted.setSourceRemark('alpha', 'x' * 25),
      throwsA(isA<StateError>()),
    );
    expect(
      () => restarted.setSourceArchived('not valid source id!', true),
      throwsA(isA<StateError>()),
    );
  });

  test('分享文本只含名称 / 版本 / 标识 / 下载链接，可被粘贴端识别', () {
    final text = buildSourceShareText(
      name: '贝塔站源',
      version: '1.2.0',
      id: 'beta',
      downloadUrl: 'https://example.com/beta-1.2.0.zip',
    );
    expect(text, contains('小果影视站源分享'));
    expect(text, contains('名称：贝塔站源'));
    expect(text, contains('版本：1.2.0'));
    expect(text, contains('标识：beta'));
    expect(text, contains('下载：https://example.com/beta-1.2.0.zip'));
    final info = parseSourceShareText(text)!;
    expect(info.id, 'beta');
    expect(info.name, '贝塔站源');
    expect(info.version, '1.2.0');
    expect(info.downloadUrl, 'https://example.com/beta-1.2.0.zip');
    expect(info.local, isFalse);

    final local = buildSourceShareText(name: '本地源', version: '', id: 'local');
    expect(local, contains('ZIP'));
    final localInfo = parseSourceShareText(local)!;
    expect(localInfo.id, 'local');
    expect(localInfo.downloadUrl, isEmpty);
    expect(localInfo.local, isTrue);
    expect(localInfo.version, '未标注');

    // 普通网址 / 文本不会被误当成分享内容。
    expect(parseSourceShareText('https://example.com/a.zip'), isNull);
    expect(parseSourceShareText('随便一段话'), isNull);
  });
}
