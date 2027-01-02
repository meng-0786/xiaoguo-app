import 'dart:convert';

import 'package:duanju_app/module_subscriptions.dart';
import 'package:duanju_app/source_modules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('订阅源链接规范化：GitHub 文件页转 raw，主页补 HEAD/index.json', () {
    expect(
      normalizeModuleSubscriptionUrl(
        'https://github.com/owner/repo/blob/main/index.json',
      ),
      'https://raw.githubusercontent.com/owner/repo/main/index.json',
    );
    expect(
      normalizeModuleSubscriptionUrl('https://github.com/owner/repo/'),
      'https://raw.githubusercontent.com/owner/repo/HEAD/index.json',
    );
    expect(
      normalizeModuleSubscriptionUrl('https://example.com/index.json'),
      'https://example.com/index.json',
    );
    expect(normalizeModuleSubscriptionUrl('file:///tmp/index.json'), isNull);
    expect(
      normalizeModuleSubscriptionUrl('https://user:pass@example.com/x'),
      isNull,
    );
  });

  test('解析订阅索引：支持相对 zip 地址并绑定订阅源 owner', () {
    const sub = ModuleSubscription(
      id: 'test-repo',
      name: '测试源',
      url: 'https://example.com/mods/index.json',
      priority: 8,
    );
    final parsed = parseModuleSubscriptionIndex(
      jsonEncode({
        'name': '索引里的名字',
        'modules': [
          {
            'id': 'hanime1',
            'name': 'Hanime1',
            'version': '1.1.4',
            'url': 'hanime1-1.1.4.zip',
            'adult': true,
          },
          {'id': 'bad'},
        ],
      }),
      sub.url,
    );
    final bound = bindSubscriptionIndex(sub, parsed);
    expect(parsed.name, '索引里的名字');
    expect(bound.entries, hasLength(1));
    final entry = bound.entries.single;
    expect(entry.owner, 'subscription:test-repo');
    expect(entry.downloadUrl, 'https://example.com/mods/hanime1-1.1.4.zip');
    expect(entry.adult, isTrue);
  });

  test('订阅源表单：重名、重复链接、优先级越界会被拦截', () {
    const old = ModuleSubscription(
      id: 'a',
      name: '已有源',
      url: 'https://example.com/index.json',
    );
    expect(
      validateModuleSubscription(
        name: '',
        url: old.url,
        priority: 0,
        note: '',
        existing: [old],
      ),
      isNotNull,
    );
    expect(
      validateModuleSubscription(
        name: '重复',
        url: old.url,
        priority: 0,
        note: '',
        existing: [old],
      ),
      isNotNull,
    );
    expect(
      validateModuleSubscription(
        name: '可以的',
        url: 'https://example.com/new.json',
        priority: 0,
        note: '',
        existing: [old],
      ),
      isNull,
    );
  });

  test('标准 format 1 索引保留 repo/tag/path/sha256，供更新器按子目录取文件', () {
    final parsed = parseModuleSubscriptionIndex(
      jsonEncode({
        'format': 1,
        'modules': [
          {
            'id': 'juzhi4k',
            'name': '橘汁4K',
            'version': '1.1.0',
            'api': 1,
            'adult': false,
            'repo': 'meng-0786/guoapp-mods',
            'tag': 'juzhi4k-v1.1.0',
            'path': 'juzhi4k',
            'sha256': {'manifest.json': 'abc', 'main.js': 'def'},
          },
        ],
      }),
      'https://raw.githubusercontent.com/meng-0786/guoapp-mods/main/index.json',
    );
    final entry = bindSubscriptionIndex(
      const ModuleSubscription(
        id: 'mine',
        name: '个人仓库',
        url: 'https://example.com',
      ),
      parsed,
    ).entries.single;
    expect(entry.downloadUrl, isEmpty);
    expect(entry.repoTag, 'juzhi4k-v1.1.0');
    expect(entry.repoPath, 'juzhi4k');
    expect(entry.sha256['manifest.json'], 'abc');
    expect(entry.toJson()['repoTag'], 'juzhi4k-v1.1.0');
    final restored = ModuleIndexEntry.fromJson(
      Map<String, dynamic>.from(entry.toJson()),
    );
    expect(restored.repoPath, 'juzhi4k');
    expect(restored.sha256['main.js'], 'def');
  });

  test('单模块 GitHub 仓库：manifest.json + main.js 合成一条带校验的订阅索引', () {
    final manifest = utf8.encode(
      jsonEncode({
        'id': 'huangguo-sanyuan',
        'name': '黄果短剧',
        'version': '1.0.2',
        'description': 'AI站 + 视频站 + App源',
        'adult': true,
      }),
    );
    final code = utf8.encode('function main(host) {}');
    final entry = parseSingleModuleSubscription(
      manifest: manifest,
      code: code,
      repo: 'Mnyyds/huangguo-sanyuan',
      ref: 'HEAD',
    );
    expect(entry, isNotNull);
    expect(entry!.id, 'huangguo-sanyuan');
    expect(entry.name, '黄果短剧');
    expect(entry.version, '1.0.2');
    expect(entry.repo, 'Mnyyds/huangguo-sanyuan');
    expect(entry.repoTag, 'HEAD');
    expect(entry.repoPath, isEmpty);
    expect(entry.adult, isTrue);
    expect(entry.sha256['manifest.json'], matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(entry.sha256['main.js'], matches(RegExp(r'^[0-9a-f]{64}$')));

    final bound = bindSubscriptionIndex(
      const ModuleSubscription(
        id: 'huangguo-repo',
        name: '黄果仓库',
        url: 'https://github.com/Mnyyds/huangguo-sanyuan',
      ),
      ModuleSubscriptionIndex(entry.name, [entry]),
    ).entries.single;
    expect(bound.owner, 'subscription:huangguo-repo');
    final restored = ModuleIndexEntry.fromJson(
      Map<String, dynamic>.from(bound.toJson()),
    );
    expect(restored.repoTag, 'HEAD');
    expect(restored.sha256, bound.sha256);
  });

  test('单模块 GitHub 仓库：不是模块 manifest 时不生成订阅索引', () {
    final manifest = utf8.encode(jsonEncode({'name': '只有名字'}));
    final code = utf8.encode('function main(host) {}');
    expect(
      parseSingleModuleSubscription(
        manifest: manifest,
        code: code,
        repo: 'Mnyyds/huangguo-sanyuan',
        ref: 'HEAD',
      ),
      isNull,
    );
    final validManifest = utf8.encode(
      jsonEncode({
        'id': 'huangguo-sanyuan',
        'name': '黄果短剧',
        'version': '1.0.2',
      }),
    );
    expect(
      parseSingleModuleSubscription(
        manifest: validManifest,
        code: const [],
        repo: 'Mnyyds/huangguo-sanyuan',
        ref: 'HEAD',
      ),
      isNull,
    );
  });
}
