import 'dart:convert';
import 'dart:io';

import 'package:duanju_app/core_bridge.dart';
import 'package:duanju_app/module_subscriptions.dart';
import 'package:duanju_app/source_modules.dart';
import 'package:duanju_app/ui/modules/module_install.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _MemoryTokenStore implements ModuleSubscriptionTokenStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String subscriptionId) async => values[subscriptionId];
  @override
  Future<void> write(String subscriptionId, String token) async {
    values[subscriptionId] = token;
  }

  @override
  Future<void> delete(String subscriptionId) async {
    values.remove(subscriptionId);
  }
}

class _CaptureRepository extends FakeRepository {
  String? preparedUrl;
  String? preparedToken;
  @override
  Future<SourceModule> prepareModule({
    String file = '',
    String url = '',
    String indexed = '',
    bool bundled = false,
    String githubToken = '',
  }) async {
    preparedUrl = url;
    preparedToken = githubToken;
    return const SourceModule(id: 'private', name: '私有模块');
  }
}

ModuleIndexEntry _entry(String url, {String owner = 'subscription:private1'}) =>
    ModuleIndexEntry(
      id: 'private',
      name: '私有模块',
      version: '1.0.0',
      repo: 'acme/mods',
      owner: owner,
      downloadUrl: url,
    );

void main() {
  late ModuleSubscriptionTokenStore originalStore;
  late _MemoryTokenStore tokens;

  setUp(() {
    originalStore = moduleSubscriptionTokenStore;
    tokens = _MemoryTokenStore();
    moduleSubscriptionTokenStore = tokens;
  });

  tearDown(() {
    moduleSubscriptionTokenStore = originalStore;
  });

  test('token 不进入订阅源 JSON，且可单独保存和清除', () async {
    const subscription = ModuleSubscription(
      id: 'private1',
      name: '私有源',
      url: 'https://github.com/acme/mods',
    );
    expect(subscription.toJson().containsKey('githubToken'), isFalse);
    expect(subscription.toJson().containsKey('token'), isFalse);
    await saveModuleSubscriptionToken('private1', ' fine_tuned_token ');
    expect(tokens.values['private1'], 'fine_tuned_token');
    expect(await loadModuleSubscriptionToken('private1'), 'fine_tuned_token');
    await saveModuleSubscriptionToken('private1', '');
    expect(tokens.values.containsKey('private1'), isFalse);
  });

  test('GitHub raw 转 API 原始内容地址，HEAD 不传 ref', () {
    final api = githubRawApiUri(
      Uri.parse('https://raw.githubusercontent.com/acme/mods/main/mods/a.zip'),
    );
    expect(api?.host, 'api.github.com');
    expect(api?.path, '/repos/acme/mods/contents/mods/a.zip');
    expect(api?.queryParameters['ref'], 'main');
    final head = githubRawApiUri(
      Uri.parse('https://raw.githubusercontent.com/acme/mods/HEAD/index.json'),
    );
    expect(head?.path, '/repos/acme/mods/contents/index.json');
    expect(head?.hasQuery, isFalse);
  });

  test('token 只认 GitHub 域名，格式校验拒绝换行和超长内容', () {
    expect(
      isGitHubAuthHost(Uri.parse('https://raw.githubusercontent.com/a/b')),
      isTrue,
    );
    expect(
      isGitHubAuthHost(Uri.parse('https://api.github.com/repos/a/b')),
      isTrue,
    );
    expect(
      isGitHubAuthHost(Uri.parse('https://codeload.github.com/a/b/zip/main')),
      isTrue,
    );
    expect(
      isGitHubAuthHost(
        Uri.parse('https://gh-proxy.org/https://github.com/a/b'),
      ),
      isFalse,
    );
    expect(isGitHubAuthHost(Uri.parse('https://evil-github.com/a/b')), isFalse);
    expect(isGitHubAuthHost(Uri.parse('https://example.com/a')), isFalse);
    expect(validateModuleGithubToken(''), isNull);
    expect(validateModuleGithubToken('github_pat_abc123'), isNull);
    expect(validateModuleGithubToken('bad token'), isNotNull);
    expect(validateModuleGithubToken('bad\nheader'), isNotNull);
    expect(validateModuleGithubToken('x' * 513), isNotNull);
  });

  test('私有订阅的 ZIP 下载使用 API raw 地址并只携带该订阅源的 token', () async {
    await tokens.write('private1', 'private_token_123');
    final repository = _CaptureRepository();
    await prepareIndexEntry(
      repository as AppRepository,
      _entry('https://raw.githubusercontent.com/acme/mods/main/private.zip'),
    );
    expect(
      repository.preparedUrl,
      'https://api.github.com/repos/acme/mods/contents/private.zip?ref=main',
    );
    expect(repository.preparedToken, 'private_token_123');
  });

  test('公开订阅保持原下载地址，非 GitHub 地址绝不附带 token', () async {
    final repository = _CaptureRepository();
    await prepareIndexEntry(
      repository,
      _entry(
        'https://raw.githubusercontent.com/acme/mods/main/public.zip',
        owner: 'subscription:public1',
      ),
    );
    expect(
      repository.preparedUrl,
      'https://raw.githubusercontent.com/acme/mods/main/public.zip',
    );
    expect(repository.preparedToken, isEmpty);

    await tokens.write('private1', 'private_token_123');
    await prepareIndexEntry(
      repository,
      _entry('https://cdn.example.com/mods/private.zip'),
    );
    expect(repository.preparedToken, isEmpty);
    expect(repository.preparedUrl, 'https://cdn.example.com/mods/private.zip');
  });

  test('普通 HTTP 订阅即使配置 token 也不向非 GitHub 主机发送 Authorization', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    String? receivedAuthorization;
    server.listen((request) async {
      receivedAuthorization = request.headers.value(
        HttpHeaders.authorizationHeader,
      );
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'name': '本地公开源', 'modules': []}));
      await request.response.close();
    });
    const subscription = ModuleSubscription(
      id: 'local',
      name: '本地源',
      url: 'http://127.0.0.1:9/index.json',
    );
    final actual = ModuleSubscription(
      id: subscription.id,
      name: subscription.name,
      url: 'http://127.0.0.1:${server.port}/index.json',
    );
    final result = await fetchModuleSubscription(actual, githubToken: 'secret');
    expect(result.name, '本地公开源');
    expect(receivedAuthorization, isNull);
  });
}
