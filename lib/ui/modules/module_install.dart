import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:path_provider/path_provider.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../local_store.dart';
import '../../module_subscriptions.dart';
import '../../models.dart';
import '../../source_modules.dart';
import '../../vpn/subscription_manager.dart';
import '../app_scope.dart';
import '../widgets/focus_ring.dart';

Future<String?> applyModuleInstall(
  AppRepository repository,
  LocalStore store,
  SourceModule module, {
  bool enable = true,
}) async {
  final id = await repository.installModule(module.token);
  // 安装完成立刻重新核对站源描述；新模块的 account/search 等能力
  // 不能等重启才出现在按钮和筛选项里。
  await repository.refreshSources();
  String? cacheWarning;
  try {
    // 模块版本变了，旧脚本返回的分类、目录和推荐都不再可信。
    // 淘汰这个站源的原生剧库缓存；封面、追剧和下载不受影响。
    await repository.clearSourceCache(id);
  } catch (failure) {
    cacheWarning = tr('自动清理该站源缓存失败：{0}', [failure]);
  }
  // 即使清缓存那一步失败也通知页面强制刷新，避免界面继续停在旧内容。
  repository.moduleUpdates.publish(id);
  String? withCacheWarning(String? warning) =>
      warning == null || warning.isEmpty
      ? cacheWarning
      : cacheWarning == null
      ? warning
      : '$warning；$cacheWarning';
  if (enable && !module.installed) {
    await store.setSourceEnabled(id, true);
  }
  final site = SourceSite.byId(id);
  if (site.devices && !await repository.sourceDevices(id)) {
    try {
      if (!await repository.sourceDevices(id, register: true)) {
        throw AppFailure(tr('设备注册未完成'));
      }
    } catch (failure) {
      return withCacheWarning(
        tr('{0} 已安装，但{1}；下次打开应用时会再次注册', [module.name, failure]),
      );
    }
  }
  if (site.account) {
    try {
      final account = await repository.sourceAccount(id);
      if (account.guest && !account.loggedIn) {
        final result = await repository.ensureGuestSourceAccount(id);
        if (!result.loggedIn) {
          throw AppFailure(tr('游客账号注册未完成'));
        }
      }
    } catch (failure) {
      return withCacheWarning(
        tr('{0} 已安装，但{1}；稍后可在模块页手动登录', [module.name, failure]),
      );
    }
  }
  return withCacheWarning(null);
}

/// 逐个顺序安装一批条目（本地文件多选无上限时用）：单个失败不中断
/// 其余，[onProgress] 报告第几个/共几个，汇总成功数、失败明细与
/// 安装警告。[install] 返回警告文本或 null，抛错记为该条失败。
Future<({int succeeded, List<String> failures, List<String> warnings})>
installSequentially<T>(
  List<T> items, {
  required String Function(T item) nameOf,
  required Future<String?> Function(T item) install,
  bool Function()? canContinue,
  void Function(int index, int total, T item)? onProgress,
}) async {
  var succeeded = 0;
  final failures = <String>[];
  final warnings = <String>[];
  for (var i = 0; i < items.length; i++) {
    if (canContinue != null && !canContinue()) break;
    final item = items[i];
    onProgress?.call(i, items.length, item);
    try {
      final warning = await install(item);
      succeeded++;
      if (warning != null) warnings.add(warning);
    } catch (failure) {
      failures.add(tr('{0}：{1}', [nameOf(item), failure]));
    }
  }
  return (succeeded: succeeded, failures: failures, warnings: warnings);
}

Future<({int succeeded, int failed, String message})> installIndexedModules(
  AppRepository repository,
  LocalStore store,
  List<ModuleIndexEntry> entries, {
  bool enable = true,
  String? verb,
  bool Function()? canContinue,
}) async {
  final failures = <String>[];
  final notices = <String>[];
  var succeeded = 0;
  for (final entry in entries) {
    if (canContinue != null && !canContinue()) break;
    try {
      final warning = await applyModuleInstall(
        repository,
        store,
        await prepareIndexEntry(repository, entry),
        enable: enable,
      );
      succeeded++;
      if (warning != null) notices.add(warning);
    } catch (failure) {
      failures.add(tr('{0}：{1}', [entry.name, failure]));
    }
  }
  final message = succeeded == 0 && failures.isNotEmpty
      ? tr('站源{0}失败：{1}', [verb ?? tr('安装'), failures.join(tr('；'))])
      : [
          tr('已{0} {1} 个站源', [verb ?? tr('安装'), succeeded]),
          if (failures.isNotEmpty)
            tr('{0} 个失败：{1}', [failures.length, failures.join(tr('；'))]),
          ...notices,
        ].join(tr('，'));
  return (succeeded: succeeded, failed: failures.length, message: message);
}

/// 备份只保存模块清单；把清单按 manifest 归一 id 匹配本机已装与两处仓库。
/// 旧备份的 `xxx-guoapp` 与安装后的 `xxx` 视为同一模块。
({List<ModuleIndexEntry> entries, List<String> unknown}) matchRestoredModules({
  required Iterable<String> wanted,
  required Iterable<String> installed,
  required Iterable<ModuleIndexEntry> index,
}) {
  final installedKeys = {for (final id in installed) canonicalModuleId(id)};
  final latest = <String, ModuleIndexEntry>{};
  for (final entry in index) {
    final key = canonicalModuleId(entry.id);
    final current = latest[key];
    if (current == null ||
        isNewerModuleVersion(entry.version, current.version)) {
      latest[key] = entry;
    }
  }
  final missing = [
    for (final id in wanted)
      if (!installedKeys.contains(canonicalModuleId(id))) id,
  ];
  final chosenKeys = <String>{};
  final entries = <ModuleIndexEntry>[];
  final unknown = <String>[];
  for (final id in missing) {
    final key = canonicalModuleId(id);
    final entry = latest[key];
    if (entry == null) {
      unknown.add(id);
    } else if (chosenKeys.add(key)) {
      entries.add(entry);
    }
  }
  return (entries: entries, unknown: unknown);
}

Future<void> offerRestoredModules(
  BuildContext context,
  LocalStore store,
) async {
  // 只有当前确实有管理员权限且未锁定时才消费待恢复清单；否则（例如备份
  // 要求重新登录）保留到解锁后的下一次通知，不能静默丢掉原始 ZIP。
  if (!store.hasPendingRestoredModules ||
      !store.profile.admin ||
      store.locked) {
    return;
  }
  final wanted = store.takeRestoredModules();
  final archives = store.takeRestoredModuleArchives();
  if (wanted.isEmpty) return;
  final epoch = store.profileEpoch;
  final repository = AppScope.of(context).repository;
  final messenger = ScaffoldMessenger.of(context);
  var remaining = <String>[
    for (final id in wanted)
      if (!archives.containsKey(id)) id,
  ];

  // 新版备份附带原模块 ZIP：优先按备份时的原始文件恢复，不能拿仓库里的
  // 其他版本顶替，否则用户恢复出来的模块行为/封面可能与备份时不同。
  if (archives.isNotEmpty) {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('恢复备份时的原始模块？')),
        content: Text(
          tr('备份自带 {0} 个模块的原始 ZIP 文件，将按备份时的版本逐个恢复，不会从在线仓库下载替代版本。', [
            archives.length,
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('恢复原始模块')),
          ),
        ],
      ),
    );
    if (accepted != true ||
        !context.mounted ||
        !store.profile.admin ||
        store.locked ||
        store.profileEpoch != epoch) {
      return;
    }
    messenger.showSnackBar(
      SnackBar(content: Text(tr('正在恢复 {0} 个原始模块', [archives.length]))),
    );
    var restored = 0;
    final failed = <String>[];
    for (final entry in archives.entries) {
      Directory? temporary;
      try {
        final bytes = base64Decode(entry.value);
        temporary = await Directory.systemTemp.createTemp(
          'guoapp-backup-module-',
        );
        final file = File('${temporary.path}/${entry.key}.zip');
        await file.writeAsBytes(bytes, flush: true);
        final module = await repository.prepareModule(file: file.path);
        await applyModuleInstall(repository, store, module, enable: false);
        restored++;
      } catch (failure) {
        failed.add(entry.key);
      } finally {
        try {
          await temporary?.delete(recursive: true);
        } catch (_) {}
      }
    }
    if (context.mounted && store.profileEpoch == epoch) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            failed.isEmpty
                ? tr('已按备份恢复 {0} 个原始模块', [restored])
                : tr('已恢复 {0} 个原始模块，{1} 个失败：{2}', [
                    restored,
                    failed.length,
                    failed.join('、'),
                  ]),
          ),
        ),
      );
    }
  }

  if (remaining.isEmpty) return;
  if (!onlineModuleRepositoryEnabled) {
    if (context.mounted) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr('在线仓库已清空。旧备份只记录了 {0} 个模块名称，没有原始文件；请用「手动」导入模块 ZIP。', [
              remaining.length,
            ]),
          ),
        ),
      );
    }
    return;
  }
  var entries = <ModuleIndexEntry>[];
  var unknown = <String>[];
  try {
    final installed = [
      for (final module in await repository.modules()) module.id,
    ];
    final indexed = [...(await repository.moduleIndex()).entries];
    try {
      // 旧备份只记录了模块名：两处仓库都查，但仍明确告诉用户这只是替代版。
      indexed.addAll(await fetchMnyydsModuleIndex());
    } catch (_) {}
    final matched = matchRestoredModules(
      wanted: remaining,
      installed: installed,
      index: indexed,
    );
    entries = matched.entries;
    unknown = matched.unknown;
  } catch (failure) {
    messenger.showSnackBar(
      SnackBar(content: Text(tr('无法读取模块仓库，备份里的模块未安装：{0}', [failure]))),
    );
    return;
  }
  if (entries.isEmpty) {
    if (unknown.isNotEmpty && context.mounted) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr('备份提到的 {0} 个模块既不在仓库中，也没有附带模块文件，需要手动安装。', [unknown.length]),
          ),
        ),
      );
    }
    return;
  }
  final modulesOnlyNames = archives.isEmpty;
  if (entries.isEmpty ||
      !context.mounted ||
      !store.profile.admin ||
      store.locked ||
      store.profileEpoch != epoch) {
    return;
  }
  final chosen = await showDialog<List<ModuleIndexEntry>>(
    context: context,
    builder: (_) => BatchInstallDialog(
      entries: entries,
      title: modulesOnlyNames
          ? tr('备份未包含模块文件，是否从仓库安装？')
          : tr('安装备份里其余仅记录了名称的模块？'),
      message: [
        modulesOnlyNames
            ? tr('这份备份只记录了模块名称，没有原始模块文件。下面 {0} 个将从当前仓库下载替代版本，可能与备份时的模块不同。', [
                entries.length,
              ])
            : tr('其余有 {0} 个模块只有名称，可从当前仓库下载替代版本，可能与备份时不同。', [entries.length]),
        if (unknown.isNotEmpty) tr('另有 {0} 个模块不在仓库里，需要手动安装。', [unknown.length]),
      ].join(''),
    ),
  );
  if (chosen == null ||
      chosen.isEmpty ||
      !context.mounted ||
      !store.profile.admin ||
      store.locked ||
      store.profileEpoch != epoch) {
    return;
  }
  messenger.showSnackBar(
    SnackBar(content: Text(tr('正在安装 {0} 个模块', [chosen.length]))),
  );
  final result = await installIndexedModules(
    repository,
    store,
    chosen,
    enable: false,
    canContinue: () =>
        store.profile.admin && !store.locked && store.profileEpoch == epoch,
  );
  if (context.mounted && store.profileEpoch == epoch) {
    messenger.showSnackBar(SnackBar(content: Text(result.message)));
  }
}

class BatchInstallDialog extends StatefulWidget {
  const BatchInstallDialog({
    super.key,
    required this.entries,
    required this.title,
    required this.message,
  });
  final List<ModuleIndexEntry> entries;
  final String title;
  final String message;

  @override
  State<BatchInstallDialog> createState() => _BatchInstallDialogState();
}

class _BatchInstallDialogState extends State<BatchInstallDialog> {
  // 默认全选，取消勾选的就是不安装的。
  late final _selected = {for (final entry in widget.entries) entry.id};

  List<ModuleIndexEntry> get _chosen => [
    for (final entry in widget.entries)
      if (_selected.contains(entry.id)) entry,
  ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final entries = widget.entries;
    final adult = _chosen.where((entry) => entry.adult).length;
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Text(widget.message),
            Text(tr('勾选的会逐个安装，取消勾选的不安装。')),
            Row(
              spacing: 8,
              children: [
                Text(tr('已选 {0}/{1}', [_selected.length, entries.length])),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(
                    () => _selected.addAll(entries.map((e) => e.id)),
                  ),
                  child: Text(tr('全选')),
                ),
                TextButton(
                  onPressed: () => setState(_selected.clear),
                  child: Text(tr('全不选')),
                ),
              ],
            ),
            for (final entry in entries)
              Row(
                spacing: 4,
                children: [
                  Checkbox(
                    value: _selected.contains(entry.id),
                    visualDensity: VisualDensity.compact,
                    onChanged: (value) => setState(() {
                      if (value == true) {
                        _selected.add(entry.id);
                      } else {
                        _selected.remove(entry.id);
                      }
                    }),
                  ),
                  Expanded(
                    child: Text(
                      '${entry.name} · ${entry.version}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _selected.contains(entry.id)
                            ? null
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (entry.adult)
                    Text(tr('限制级'), style: TextStyle(color: colors.error)),
                ],
              ),
            if (adult > 0)
              Text(
                tr('包含 {0} 个限制级站源。', [adult]),
                style: TextStyle(color: colors.error),
              ),
            Text(tr('安装失败的会跳过，完成后提示结果。')),
          ],
        ),
      ),
      actions: [
        FocusRing(
          radius: 20,
          child: TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消')),
          ),
        ),
        FocusRing(
          radius: 20,
          child: FilledButton(
            onPressed: _selected.isEmpty
                ? null
                : () => Navigator.pop(context, _chosen),
            child: Text(
              _selected.length == entries.length
                  ? tr('全部安装')
                  : tr('安装所选 {0} 个', [_selected.length]),
            ),
          ),
        ),
      ],
    );
  }
}

/// 原仓库条目走原生索引下载；带仓库的条目（Mnyyds / 内置红果上游）
/// 实时拉仓库 main 分支的 manifest.json + main.js 打包后走本地文件
/// 安装，装的永远是最新版。
Future<SourceModule> prepareIndexEntry(
  AppRepository repository,
  ModuleIndexEntry entry,
) async {
  if (entry.owner.isEmpty || entry.repo.isEmpty) {
    return repository.prepareModule(indexed: entry.id, bundled: entry.bundled);
  }
  if (entry.downloadUrl.isNotEmpty) {
    final token = await moduleSubscriptionTokenForOwner(entry.owner);
    final uri = Uri.tryParse(entry.downloadUrl);
    if (token.isNotEmpty && uri != null && isGitHubAuthHost(uri)) {
      final address = githubRawApiUri(uri) ?? uri;
      return repository.prepareModule(
        url: address.toString(),
        githubToken: token,
      );
    }
    // 非 GitHub 地址（例如公开 CDN / 自建索引）绝不携带订阅源 token。
    return repository.prepareModule(url: entry.downloadUrl);
  }
  // 标准订阅索引格式（format 1）：repo/tag/path 指定模块目录，sha256
  // 校验 manifest.json 与 main.js；不能把 tag 整仓源码 zip 盲当模块包。
  if (entry.repoTag.isNotEmpty) {
    return _prepareSubscriptionFiles(
      repository,
      entry,
      githubToken: await moduleSubscriptionTokenForOwner(entry.owner),
    );
  }
  final manifest = await _fetchRepoFile(entry.repo, 'manifest.json');
  final code = await _fetchRepoFile(entry.repo, 'main.js');
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/repo-${entry.id}-${entry.version}.zip');
  await file.writeAsBytes(
    _storedZip([('manifest.json', manifest), ('main.js', code)]),
  );
  return repository.prepareModule(file: file.path);
}

Future<SourceModule> _prepareSubscriptionFiles(
  AppRepository repository,
  ModuleIndexEntry entry, {
  String githubToken = '',
}) async {
  final repo = entry.repo;
  final tag = Uri.encodeComponent(entry.repoTag);
  final folder = entry.repoPath.trim();
  if (folder.split('/').any((part) => part == '..' || part == '\\')) {
    throw const FormatException('订阅索引 path 无效');
  }
  final encodedFolder = folder.isEmpty
      ? ''
      : '${folder.split('/').map(Uri.encodeComponent).join('/')}/';
  Future<List<int>> readVerified(String name) async {
    final rawAddress =
        'https://raw.githubusercontent.com/$repo/$tag/$encodedFolder$name';
    final addresses = githubToken.isNotEmpty
        ? [
            if (githubRawApiUri(Uri.parse(rawAddress)) case final api?)
              api.toString(),
            rawAddress,
          ]
        : [
            'https://raw.githubusercontent.com/$repo/$tag/$encodedFolder$name',
            'https://cdn.jsdelivr.net/gh/$repo@$tag/$encodedFolder$name',
            'https://fastly.jsdelivr.net/gh/$repo@$tag/$encodedFolder$name',
            'https://gh-proxy.org/https://raw.githubusercontent.com/$repo/$tag/$encodedFolder$name',
          ];
    Object? last;
    for (final address in addresses) {
      try {
        final uri = Uri.parse(address);
        final raw = githubToken.isNotEmpty
            ? await fetchAuthenticatedModuleResource(
                uri,
                githubToken: githubToken,
              )
            : await _get(address);
        final expected = entry.sha256[name]?.trim().toLowerCase() ?? '';
        if (expected.isNotEmpty) {
          final actual = crypto.sha256.convert(raw).toString().toLowerCase();
          if (actual != expected) {
            throw FormatException('$name SHA-256 校验失败');
          }
        }
        if (raw.isEmpty) throw FormatException('$name 为空');
        return raw;
      } catch (failure) {
        last = failure;
      }
    }
    throw StateError('读取模块文件 $name 失败：${last ?? '无可用地址'}');
  }

  final manifest = await readVerified('manifest.json');
  final code = await readVerified('main.js');
  final manifestJson =
      jsonDecode(utf8.decode(manifest)) as Map<String, dynamic>;
  if ((manifestJson['id'] as String? ?? '').trim().isEmpty ||
      (manifestJson['name'] as String? ?? '').trim().isEmpty) {
    throw StateError('manifest.json 缺少模块 id 或名称');
  }
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/repo-${entry.id}-${entry.version}.zip');
  await file.writeAsBytes(
    _storedZip([('manifest.json', manifest), ('main.js', code)]),
    flush: true,
  );
  return repository.prepareModule(file: file.path);
}

/// 内置模块上游：实时拉 main 分支 manifest，供内置区右上角刷新
/// 比版本、拉最新版更新内置模块。只有红果 Triner/hg_module 是
/// 内置模块；漫画、动漫不是模块，是内置的漫画/动漫分区源
/// （见下方分区检查），不再内置 mh18 / Hanime1 仓库模块。
Future<ModuleIndexEntry> fetchBundledEntry(String repo, String owner) async {
  final raw = await _fetchRepoFile(repo, 'manifest.json');
  final json = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
  final id = json['id'] as String? ?? '';
  final name = json['name'] as String? ?? '';
  if (id.isEmpty || name.isEmpty) {
    throw Exception('上游内置模块清单无效');
  }
  return ModuleIndexEntry(
    id: id,
    name: name,
    version: json['version'] as String? ?? '',
    description: json['description'] as String? ?? '',
    repo: repo,
    owner: owner,
    adult: json['adult'] == true,
    bundled: true,
  );
}

Future<List<ModuleIndexEntry>> fetchBundledEntries() async {
  final results = await Future.wait([
    fetchBundledEntry('Triner/hg_module', 'Triner'),
  ]);
  return results;
}

/// 本分支已取消在线仓库入口，只保留内置红果；手动导入仍可用。
const onlineModuleRepositoryEnabled = false;

/// 漫画分区（内置分区，非模块）：源禁漫天堂 JM 接口，
/// 分区/解析参考 Breeze。当前参考版本随 APP 内置，
/// 右上角刷新时查上游 Breeze 最新 Release 比版本，
/// 有新版提示手动更新（分区随 APP 更新，不装模块）。
const mangaSectionVersion = '3.1.4';
const mangaSectionSource = '禁漫天堂 JM';

Future<String> fetchMangaSectionLatestVersion() =>
    _fetchLatestReleaseVersion('breeze-project-org/Breeze');

/// 动漫分区（内置分区，非模块）：源 hanime123.one 直连，
/// 界面与解析参考 Han1meViewer。当前参考版本随 APP 内置，
/// 右上角刷新时查上游 Han1meViewer 最新 Release 比版本，
/// 有新版提示手动更新（分区随 APP 更新，不装模块）。
const animeSectionVersion = '1.7.0';
const animeSectionSource = 'hanime123.one';

Future<String> fetchAnimeSectionLatestVersion() =>
    _fetchLatestReleaseVersion('anglesgirl/Han1meViewer');

Future<String> _fetchLatestReleaseVersion(String repo) async {
  final raw = await _get('https://api.github.com/repos/$repo/releases/latest');
  final json = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
  final tag = json['tag_name'] as String? ?? '';
  final match = RegExp(r'(\d+\.\d+\.\d+)').firstMatch(tag);
  if (match == null) {
    throw Exception('上游分区版本无效');
  }
  return match.group(1)!;
}

/// 实时列 Mnyyds 的公开仓库（除 guoapp 本身），逐个读 manifest.json；
/// 没有 manifest 的仓库自动跳过，新建模块仓库刷新后自动出现。
Future<List<ModuleIndexEntry>> fetchMnyydsModuleIndex() async {
  var names = _mnyydsKnownRepos;
  try {
    final raw = await _get(
      'https://api.github.com/users/Mnyyds/repos?per_page=100',
    );
    final repos = jsonDecode(utf8.decode(raw)) as List;
    final live = [
      for (final row in repos)
        if (row is Map && row['name'] is String && row['name'] != 'guoapp')
          row['name'] as String,
    ];
    if (live.isNotEmpty) names = live;
  } catch (_) {
    // GitHub API 限流时用已知仓库名单，manifest 仍实时拉最新版。
  }
  final entries = await Future.wait([
    for (final name in names) _mnyydsEntry(name),
  ]);
  return [for (final entry in entries) ?entry]
    ..sort((a, b) => a.name.compareTo(b.name));
}

Future<ModuleIndexEntry?> _mnyydsEntry(String repo) async {
  try {
    final raw = await _fetchRepoFile('Mnyyds/$repo', 'manifest.json');
    final json = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
    final id = json['id'] as String? ?? '';
    final name = json['name'] as String? ?? '';
    if (id.isEmpty || name.isEmpty) return null;
    return ModuleIndexEntry(
      id: id,
      name: name,
      version: json['version'] as String? ?? '',
      description: json['description'] as String? ?? '',
      repo: 'Mnyyds/$repo',
      owner: 'Mnyyds',
      adult: json['adult'] == true,
    );
  } catch (_) {
    // 仓库根目录只有 zip、没有 manifest/main.js 时，列 zip 直接装。
    try {
      final raw = await _get(
        'https://data.jsdelivr.com/v1/packages/gh/Mnyyds/$repo@main',
      );
      final json = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
      final zips = [
        for (final row in json['files'] as List? ?? const [])
          if (row is Map &&
              row['name'] is String &&
              (row['name'] as String).endsWith('.zip'))
            row['name'] as String,
      ]..sort();
      if (zips.isEmpty) return null;
      final zip = zips.last;
      final match = RegExp(r'^(.*)-(\d+\.\d+\.\d+)\.zip$').firstMatch(zip);
      return ModuleIndexEntry(
        id: match?.group(1) ?? repo,
        name: match?.group(1) ?? repo,
        version: match?.group(2) ?? '',
        repo: 'Mnyyds/$repo',
        owner: 'Mnyyds',
        adult: true,
        downloadUrl:
            'https://cdn.jsdelivr.net/gh/Mnyyds/$repo@main/${Uri.encodeComponent(zip)}',
      );
    } catch (_) {
      return null;
    }
  }
}

Future<List<int>> _fetchRepoFile(String repo, String name) async {
  Object? last;
  // 带时间戳绕 CDN 缓存，仓库刚更新也能拉到最新 manifest/main.js。
  final bust = DateTime.now().millisecondsSinceEpoch;
  for (final address in [
    'https://raw.githubusercontent.com/$repo/main/$name?v=$bust',
    'https://cdn.jsdelivr.net/gh/$repo@main/$name?v=$bust',
    'https://fastly.jsdelivr.net/gh/$repo@main/$name?v=$bust',
    'https://gh-proxy.org/https://raw.githubusercontent.com/$repo/main/$name',
  ]) {
    try {
      return await _get(address);
    } catch (failure) {
      last = failure;
    }
  }
  throw last ?? Exception('下载 $name 失败');
}

Future<List<int>> _get(String address) async {
  // 模块包下载（GitHub 等）：代理运行中走本地代理，未运行恢复环境默认。
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..findProxy = VpnController.instance.findProxyForUtility;
  try {
    final request = await client.getUrl(Uri.parse(address));
    request.headers.set(HttpHeaders.userAgentHeader, 'guoapp');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception('HTTP ${response.statusCode}');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      bytes.add(chunk);
      if (bytes.length > 8 << 20) throw Exception('文件过大');
    }
    return bytes.takeBytes();
  } finally {
    client.close(force: true);
  }
}

/// 最小 stored（不压缩）zip，够原生 archive/zip 读取 manifest+main.js。
List<int> _storedZip(List<(String, List<int>)> files) {
  final out = BytesBuilder(copy: false);
  final central = BytesBuilder(copy: false);
  void u16(BytesBuilder b, int v) => b.add([v & 0xff, (v >> 8) & 0xff]);
  void u32(BytesBuilder b, int v) =>
      b.add([v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff]);
  for (final (name, data) in files) {
    final nameBytes = utf8.encode(name);
    final crc = _crc32(data);
    final offset = out.length;
    u32(out, 0x04034b50);
    u16(out, 20);
    u16(out, 0x800); // UTF-8 文件名
    u16(out, 0); // stored
    u16(out, 0);
    u16(out, 0x21); // 1980-01-01
    u32(out, crc);
    u32(out, data.length);
    u32(out, data.length);
    u16(out, nameBytes.length);
    u16(out, 0);
    out.add(nameBytes);
    out.add(data);
    u32(central, 0x02014b50);
    u16(central, 20);
    u16(central, 20);
    u16(central, 0x800);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0x21);
    u32(central, crc);
    u32(central, data.length);
    u32(central, data.length);
    u16(central, nameBytes.length);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, offset);
    central.add(nameBytes);
  }
  final centralBytes = central.takeBytes();
  final centralOffset = out.length;
  out.add(centralBytes);
  u32(out, 0x06054b50);
  u16(out, 0);
  u16(out, 0);
  u16(out, files.length);
  u16(out, files.length);
  u32(out, centralBytes.length);
  u32(out, centralOffset);
  u16(out, 0);
  return out.takeBytes();
}

int _crc32(List<int> data) {
  var crc = 0xffffffff;
  for (final byte in data) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc >> 1) ^ (0xedb88320 & -(crc & 1));
    }
  }
  return crc ^ 0xffffffff;
}

const _mnyydsKnownRepos = [
  'ai2048',
  'aigo',
  'airugutv',
  'chaoliuav',
  'chengguo',
  'hanime1',
  'hongguo',
  'hongguonew2',
  'hsck123',
  'huadu',
  'jable',
  'lvguo-duanju',
  'mh18',
  'missav',
  'youzi',
  'zh-asmr-merged',
];
