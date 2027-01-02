import 'dart:convert';
import 'dart:io';

import 'package:duanju_app/models.dart';
import 'package:duanju_app/module_browser.dart';
import 'package:duanju_app/module_share_link.dart';
import 'package:duanju_app/module_subscriptions.dart';
import 'package:duanju_app/restricted_mode.dart';
import 'package:duanju_app/source_account.dart';
import 'package:duanju_app/source_modules.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/modules/module_install.dart';
import 'package:duanju_app/ui/modules/modules_page.dart';
import 'package:duanju_app/ui/widgets/pull_refresh.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _SavingFilePicker extends FilePickerPlatform {
  String? savedName;
  String? savedMime;
  List<int>? savedBytes;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    savedName = fileName;
    savedMime = mimeType;
    savedBytes = List<int>.of(bytes);
    return Uri.file('/exports/$fileName');
  }
}

class _ModulesRepository extends FakeRepository {
  _ModulesRepository(List<SourceModule> installed)
    : installed = List<SourceModule>.of(installed);
  final List<SourceModule> installed;
  final removed = <String>[];
  final probes = <String>[];
  final prepared = <String>[];
  final installedTokens = <String>[];
  final clearedSources = <String>[];
  final failing = <String>{};
  final exportedIds = <String>[];
  final importedFiles = <String>[];
  String? lastExportFile;
  int indexCalls = 0;

  @override
  Future<List<SourceModule>> modules() async => List.of(installed);

  @override
  Future<ModuleStore> moduleIndex() async {
    indexCalls++;
    return const ModuleStore([]);
  }

  @override
  Future<SourceAccount> sourceAccount(String source) async => source == 'acc'
      ? const SourceAccount(loggedIn: true, name: '测试用户')
      : const SourceAccount();

  @override
  Future<List<ModuleIndexEntry>> bundledIndex() async => const [];

  @override
  Future<void> uninstallModule(String id) async {
    removed.add(id);
    installed.removeWhere((module) => module.id == id);
  }

  @override
  Future<SourceModule> prepareModule({
    String file = '',
    String url = '',
    String indexed = '',
    bool bundled = false,
    String githubToken = '',
  }) async {
    if (file.isNotEmpty) {
      importedFiles.add(file);
      await File(file).readAsBytes();
      final current = installed.first;
      return SourceModule(
        id: current.id,
        name: current.name,
        version: current.version,
        adult: current.adult,
        installed: false,
        token: 'token-${current.id}',
      );
    }
    prepared.add(indexed);
    final current = installed.firstWhere((module) => module.id == indexed);
    return SourceModule(
      id: current.id,
      name: current.name,
      version: '9.0.0',
      adult: current.adult,
      installed: true,
      token: 'token-$indexed',
    );
  }

  @override
  Future<String> installModule(String token) async {
    installedTokens.add(token);
    final id = token.replaceFirst('token-', '');
    final index = installed.indexWhere((module) => module.id == id);
    final current = installed[index];
    installed[index] = SourceModule(
      id: current.id,
      name: current.name,
      version: '9.0.0',
      adult: current.adult,
      installed: true,
      description: current.description,
    );
    return id;
  }

  @override
  Future<void> clearSourceCache(String source) async {
    clearedSources.add(source);
  }

  @override
  Future<({String file, String fileName, int count, List<String> skipped})>
  exportModule([String id = '']) async {
    exportedIds.add(id);
    final file = File(
      '${Directory.systemTemp.path}/xiaoguo-module-export-$id-${DateTime.now().microsecondsSinceEpoch}.zip',
    );
    file.writeAsBytesSync(utf8.encode('zip:$id'));
    lastExportFile = file.path;
    return (
      file: file.path,
      fileName: '$id-1.0.0.zip',
      count: 1,
      skipped: const <String>[],
    );
  }

  @override
  Future<void> controlDownloads(String command, {String id = ''}) async {}

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    String sort = '',
    String lane = '',
    bool force = false,
  }) async {
    if (force) probes.add(source);
    if (failing.contains(source)) {
      throw StateError('连接被拒绝：$source');
    }
    return CatalogPage([drama('probe', source: source)]);
  }
}

void main() {
  test('模块浏览器纯逻辑：拼音搜索、五种筛选计数与异常识别', () {
    SourceSite.install(const [
      SourceSite('alpha', '阿尔法站源', ''),
      SourceSite('beta', '贝塔站源', ''),
      SourceSite('broken', '异常站源', ''),
    ]);
    const modules = [
      SourceModule(id: 'alpha', name: '阿尔法站源', version: '1.0.0'),
      SourceModule(id: 'beta', name: '贝塔站源', version: '1.0.0'),
      SourceModule(id: 'broken', name: '异常站源', error: '模块加载失败'),
    ];
    expect(moduleMatchesSearch(modules.first, 'aef'), isTrue);
    expect(moduleMatchesSearch(modules.first, 'beta'), isFalse);
    expect(moduleIsAbnormal(modules.last), isTrue);
    final counts = moduleFilterCounts(
      modules,
      enabledOf: (m) => m.id != 'beta',
      hasUpdate: (m) => m.id == 'beta',
    );
    expect(counts[ModuleFilter.all], 3);
    expect(counts[ModuleFilter.updates], 1);
    expect(counts[ModuleFilter.enabled], 1);
    expect(counts[ModuleFilter.disabled], 1);
    expect(counts[ModuleFilter.abnormal], 1);
  });

  test('自定义分组写入设置并随存储重载保留，可清空恢复默认分组', () async {
    final store = await openStore();
    await store.setModuleGroupOverride('beta', '我的测试组');
    expect(store.moduleGroupOverrides, {'beta': '我的测试组'});
    final restarted = await restartStore(store);
    expect(restarted.moduleGroupOverrides, {'beta': '我的测试组'});
    await restarted.setModuleGroupOverride('beta', '');
    expect(restarted.moduleGroupOverrides, isEmpty);
  });

  test('恢复备份模块：归一 id、合并两处仓库、已装跳过，未知才列入手动', () {
    const index = [
      ModuleIndexEntry(id: 'alpha-guoapp', name: '阿尔法', version: '1.2.0'),
      ModuleIndexEntry(id: 'beta', name: '贝塔旧版', version: '1.0.0'),
      ModuleIndexEntry(id: 'beta-guoapp', name: '贝塔新版', version: '2.0.0'),
      ModuleIndexEntry(id: 'alpha2', name: '红果', version: '1.0.0'),
    ];
    final result = matchRestoredModules(
      wanted: ['alpha2', 'alpha', 'alpha-guoapp', 'beta-guoapp', 'nowhere'],
      installed: ['alpha2'],
      index: index,
    );
    expect(result.entries.map((e) => e.id), ['alpha-guoapp', 'beta-guoapp']);
    expect(result.entries.last.version, '2.0.0');
    expect(result.unknown, ['nowhere']);
  });

  test('新版备份随附原始模块 ZIP，恢复时取回原文件数据而不是仓库替代版', () async {
    final source = await openStore();
    final backup = await source.exportBackup(
      modules: ['alpha'],
      moduleArchives: {'alpha': 'UEsDBAoAAAAA'},
    );
    final target = await openStore();
    await target.importBackup(backup);
    // 运行中导入备份后应能被 app_shell 的通知监听再次发现，而不是只在冷启动弹出。
    expect(target.hasPendingRestoredModules, isTrue);
    expect(target.takeRestoredModules(), ['alpha']);
    expect(target.hasPendingRestoredModules, isFalse);
    expect(target.takeRestoredModuleArchives(), {'alpha': 'UEsDBAoAAAAA'});
    expect(target.takeRestoredModuleArchives(), isEmpty);
  });

  testWidgets('已装模块：搜索五筛选、全站测速、更多菜单置顶与全局整理', (tester) async {
    tester.view.physicalSize = const Size(500, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SourceSite.install(const [
      SourceSite('alpha2', '阿尔法站源', ''),
      SourceSite('beta', '贝塔站源', ''),
      SourceSite('gamma', '伽马站源', '', adult: true),
      SourceSite('disabled', '停用站源', ''),
      SourceSite('broken', '异常站源', ''),
    ]);
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _ModulesRepository(const [
      SourceModule(id: 'alpha2', name: '阿尔法站源', version: '1.0.0'),
      SourceModule(id: 'beta', name: '贝塔站源', version: '1.0.0'),
      SourceModule(id: 'gamma', name: '伽马站源', version: '1.0.0', adult: true),
      SourceModule(id: 'disabled', name: '停用站源', version: '1.0.0'),
      SourceModule(
        id: 'broken',
        name: '异常站源',
        version: '1.0.0',
        error: '模块加载失败',
      ),
    ]);
    final indexCache = jsonEncode([
      const ModuleIndexEntry(
        id: 'alpha2',
        name: '阿尔法站源',
        version: '1.0.0',
        bundled: true,
      ).toJson(),
    ]);
    final store = await openStore({'moduleIndexCacheV1': indexCache});
    await store.setSourceEnabled('disabled', false);
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: ModulesPage(
            store: store,
            updateSource: () async => const [
              ModuleIndexEntry(id: 'alpha2', name: '阿尔法站源', version: '9.0.0'),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('全部 (5)'), findsOneWidget);
    expect(find.text('有更新 (1)'), findsOneWidget);
    expect(find.text('已启用 (3)'), findsOneWidget);
    expect(find.text('已停用 (1)'), findsOneWidget);
    expect(find.text('异常 (1)'), findsOneWidget);
    // 普通站源也默认收起，不再每次进入都整组展开。
    expect(find.byKey(const ValueKey('module-card-beta')), findsNothing);
    // 普通分组不再有“…”菜单，点组头本身即可展开/收起。
    expect(
      find.byKey(const ValueKey('module-group-more-__normal__')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const ValueKey('module-group-header-__normal__')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-card-beta')), findsOneWidget);

    // “有更新”筛选下有“全部更新”；确认后一次更新所有可更新模块。
    await tester.tap(find.byKey(const ValueKey('module-filter-updates')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('modules-update-all')), findsOneWidget);
    expect(find.text('全部更新'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('modules-update-all')));
    await tester.pumpAndSettle();
    expect(find.text('更新全部 1 个模块？'), findsOneWidget);
    expect(find.text('阿尔法站源  9.0.0'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('modules-update-all-confirm')));
    await tester.pumpAndSettle();
    expect(repository.prepared, ['alpha2']);
    expect(repository.installedTokens, ['token-alpha2']);
    expect(repository.clearedSources, ['alpha2']);
    expect(repository.moduleUpdates.latestSource, 'alpha2');
    expect(find.text('有更新 (0)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('module-filter-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-card-beta')), findsOneWidget);

    // 拼音搜索与筛选叠加，只留下匹配模块。
    await tester.enterText(find.byType(TextField).first, 'bt');
    await tester.pump();
    expect(find.text('贝塔站源'), findsWidgets);
    expect(find.text('阿尔法站源'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('module-filter-disabled')));
    await tester.pump();
    expect(find.text('停用站源'), findsWidgets);
    expect(find.text('贝塔站源'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('module-filter-all')));
    await tester.pump();

    // 手机端为分组单列卡：限制级默认收起。
    // 限制级分组默认收起；组头不再有“…”菜单（一键检测 / 多选整理已移到顶部）。
    expect(
      find.byKey(const ValueKey('module-group-more-__restricted__')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('module-group-more-__normal__')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('modules-import-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('modules-batch-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('modules-groups-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('modules-organize-top')), findsOneWidget);
    expect(find.byKey(const ValueKey('modules-check-all')), findsOneWidget);
    // 还没有自定义分组时，不显示「全部 ▾」筛选，也不和「管理分组」放一起。
    expect(find.byKey(const ValueKey('modules-filter-button')), findsNothing);
    expect(find.widgetWithText(OutlinedButton, '一键检测'), findsOneWidget);
    expect(find.text('多选整理全部模块'), findsOneWidget);
    expect(find.text('测速全部站源'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('module-group-header-__restricted__')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-card-gamma')), findsOneWidget);

    // 顶部「一键检测」作用于全部已安装站源（普通 + 限制级），结果直接留在卡片上。
    await tester.tap(find.byKey(const ValueKey('modules-check-all')));
    await tester.pumpAndSettle();
    expect(repository.probes, containsAll(['alpha2', 'beta', 'gamma']));
    expect(find.text('站源测速排行'), findsNothing);
    expect(find.byKey(const ValueKey('modules-check-summary')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('modules-check-summary')))
          .data,
      '已检测 5/5 · 通过 5 · 未通过 0',
    );
    expect(find.byKey(const ValueKey('module-health-beta')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('module-health-beta')))
          .data,
      startsWith('测试通过 · '),
    );

    // 顶部「多选整理全部模块」就是批量管理：全选 / 分组 / 卸载。
    await tester.tap(find.byKey(const ValueKey('modules-organize-top')));
    await tester.pumpAndSettle();
    expect(find.text('选择要操作的站源'), findsOneWidget);
    expect(find.text('批量管理'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('modules-organize-group')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('modules-organize-select-all')));
    await tester.pump();
    expect(find.text('取消全选'), findsOneWidget);
    expect(find.text('卸载所选 (5)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('modules-organize-done')));
    await tester.pumpAndSettle();
    expect(find.text('选择要操作的站源'), findsNothing);
    expect(find.byKey(const ValueKey('module-card-gamma')), findsOneWidget);

    // 更多菜单的“设置分组”可新建自定义分组并立即重新归组。
    await tester.tap(find.byKey(const ValueKey('module-more-gamma')));
    await tester.pumpAndSettle();
    expect(find.text('设置分组'), findsOneWidget);
    await tester.tap(find.text('设置分组'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('module-group-new')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '我的测试组');
    await tester.tap(find.byKey(const ValueKey('module-group-save')));
    await tester.pumpAndSettle();
    expect(store.moduleGroupOverrides['gamma'], '我的测试组');
    // 有分组之后才出现「全部 ▾」筛选，跟「管理分组」排在一起。
    expect(find.byKey(const ValueKey('modules-filter-button')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('module-group-header-custom:我的测试组')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('module-card-gamma')), findsOneWidget);
    // 普通和自定义分组都只保留可点击的组头，不再有“…”菜单。
    expect(
      find.byKey(const ValueKey('module-group-more-__normal__')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('module-group-more-custom:我的测试组')),
      findsNothing,
    );

    // 搜索右侧仍有排序按钮。
    expect(find.byKey(const ValueKey('modules-sort-button')), findsOneWidget);

    // 「测试 / 清理缓存 / 导出 / 停用」都在卡片外面；清理缓存不用再进菜单。
    expect(find.byKey(const ValueKey('module-toggle-beta')), findsOneWidget);
    expect(find.byKey(const ValueKey('module-test-beta')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('module-clear-cache-beta')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('module-export-beta')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('module-clear-cache-beta')));
    await tester.pumpAndSettle();
    expect(repository.clearedSources, contains('beta'));
    expect(repository.moduleUpdates.latestSource, 'beta');

    // 三横点菜单：账号管理 / 停用 / 清理缓存已挪走；
    // 导出是卡片外面的独立图标，不在菜单里；“模块详情”也已移除。
    await tester.tap(find.byKey(const ValueKey('module-more-beta')));
    await tester.pumpAndSettle();
    expect(find.text('置顶站源'), findsOneWidget);
    expect(find.text('导出模块'), findsNothing);
    expect(find.byKey(const ValueKey('module-action-export')), findsNothing);
    expect(find.text('模块详情'), findsNothing);
    expect(find.byKey(const ValueKey('module-action-details')), findsNothing);
    expect(find.byKey(const ValueKey('module-action-update')), findsNothing);
    expect(find.text('清理本站缓存'), findsNothing);
    expect(
      find.byKey(const ValueKey('module-action-clear-cache')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('module-action-toggle')), findsNothing);
    expect(find.text('账号管理'), findsNothing);
    expect(find.byKey(const ValueKey('module-action-account')), findsNothing);
    expect(find.text('卸载模块'), findsOneWidget);
    await tester.tap(find.text('置顶站源'));
    await tester.pumpAndSettle();
    expect(store.sourceOrder.first, 'beta');

    // 显式排序页使用序号、拖动手柄和完成按钮。
    await tester.tap(find.byKey(const ValueKey('modules-sort-button')));
    await tester.pumpAndSettle();
    expect(find.text('拖动调整顺序'), findsOneWidget);
    expect(find.byKey(const ValueKey('module-sort-beta')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('modules-sort-done')));
    await tester.pumpAndSettle();
    expect(find.text('拖动调整顺序'), findsNothing);

    // 用户要求：内置 tab 和红果都删了，只剩已安装 / 在线仓库两个 tab。
    expect(find.text('内置'), findsNothing);
    await tester.tap(find.text('在线仓库'));
    await tester.pumpAndSettle();
    expect(repository.indexCalls, 0);
    expect(find.byKey(const ValueKey('module-card-beta')), findsNothing);
    expect(find.text('红果'), findsNothing);
    // 回到已安装继续后面的手动导入断言。
    await tester.tap(
      find.descendant(of: find.byType(TabBar), matching: find.text('已安装')),
    );
    await tester.pumpAndSettle();

    // 「手动」页签和它的板块已删；导入入口只剩已安装页顶部的「导入视频源」弹窗。
    expect(find.text('手动'), findsNothing);
    expect(find.byKey(const ValueKey('modules-import-button')), findsOneWidget);
  });

  testWidgets('已装模块卡片的导出图标导出原始 ZIP 并调用系统保存', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SourceSite.install(const [SourceSite('beta', '贝塔站源', '')]);
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _ModulesRepository(const [
      SourceModule(id: 'beta', name: '贝塔站源', version: '1.0.0'),
    ]);
    final previousPicker = FilePickerPlatform.instance;
    final picker = _SavingFilePicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previousPicker);
    final store = await openStore();
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(home: ModulesPage(store: store)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(
      find.byKey(const ValueKey('module-group-header-__normal__')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-export-beta')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('module-export-beta')),
        matching: find.byIcon(Icons.ios_share_rounded),
      ),
      findsOneWidget,
    );
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('module-export-beta')));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    expect(repository.exportedIds, ['beta']);
    expect(picker.savedName, 'beta-1.0.0.zip');
    expect(picker.savedMime, 'application/zip');
    expect(picker.savedBytes, utf8.encode('zip:beta'));
    expect(find.text('已导出 贝塔站源：beta-1.0.0.zip'), findsOneWidget);
    expect(File(repository.lastExportFile!).existsSync(), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('在线仓库每次进入自动刷新，下拉也能手动刷新', (tester) async {
    tester.view.physicalSize = const Size(500, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _ModulesRepository(const []);
    final store = await openStore();
    await saveModuleSubscriptions(store.preferences, const [
      ModuleSubscription(
        id: 'repo',
        name: '测试仓库',
        url: 'https://example.com/index.json',
      ),
    ]);
    var serverEntries = <ModuleIndexEntry>[
      const ModuleIndexEntry(
        id: 'alpha',
        name: '阿尔法站源',
        version: '1.0.0',
        owner: 'subscription:repo',
      ),
    ];
    var syncCalls = 0;
    Future<ModuleSubscriptionSync> sync() async {
      syncCalls++;
      return (
        entries: List<ModuleIndexEntry>.of(serverEntries),
        warnings: const <String>[],
        subscriptions: loadModuleSubscriptions(store.preferences),
      );
    }

    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: ModulesPage(store: store, onlineSync: sync),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(syncCalls, 0);

    // 从其他页签进入在线仓库：无需点右上角，自动拉取服务器最新索引。
    await tester.tap(find.text('在线仓库'));
    await tester.pumpAndSettle();
    expect(syncCalls, 1);
    expect(find.text('阿尔法站源'), findsOneWidget);

    // 仓库新增模块后离开再进入，仍会自动刷新出新条目。
    serverEntries = [
      ...serverEntries,
      const ModuleIndexEntry(
        id: 'beta',
        name: '贝塔站源',
        version: '1.0.0',
        owner: 'subscription:repo',
      ),
    ];
    await tester.tap(find.text('已安装').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('在线仓库'));
    await tester.pumpAndSettle();
    expect(syncCalls, 2);
    expect(find.text('贝塔站源'), findsOneWidget);

    // 下拉刷新复用同一个在线索引拉取，服务器新增第三项后界面能更新。
    serverEntries = [
      ...serverEntries,
      const ModuleIndexEntry(
        id: 'gamma',
        name: '伽马站源',
        version: '1.0.0',
        owner: 'subscription:repo',
      ),
    ];
    final pull = tester.state<PullRefreshState>(
      find.byKey(const ValueKey('modules-online-pull-refresh')),
    );
    final refreshing = pull.show();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await refreshing;
    await tester.pumpAndSettle();
    expect(syncCalls, 3);
    expect(find.text('伽马站源'), findsOneWidget);
  });

  testWidgets('在线仓库：每个订阅仓库标题右端有折叠三角，收起后能看到下面仓库', (tester) async {
    tester.view.physicalSize = const Size(500, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _ModulesRepository(const []);
    final store = await openStore();
    await saveModuleSubscriptions(store.preferences, const [
      ModuleSubscription(
        id: 'repo-a',
        name: '私人仓库',
        url: 'https://example.com/a.json',
        moduleCount: 16,
      ),
      ModuleSubscription(
        id: 'repo-b',
        name: 'mnyyds仓库',
        url: 'https://example.com/b.json',
        moduleCount: 3,
      ),
    ]);
    final entries = <ModuleIndexEntry>[
      for (var i = 0; i < 16; i++)
        ModuleIndexEntry(
          id: 'alpha$i',
          name: '甲仓库模块$i',
          version: '1.0.0',
          owner: 'subscription:repo-a',
        ),
      for (var i = 0; i < 3; i++)
        ModuleIndexEntry(
          id: 'beta$i',
          name: '乙仓库模块$i',
          version: '1.0.0',
          owner: 'subscription:repo-b',
        ),
    ];
    Future<ModuleSubscriptionSync> sync() async => (
      entries: entries,
      warnings: const <String>[],
      subscriptions: loadModuleSubscriptions(store.preferences),
    );
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: ModulesPage(store: store, onlineSync: sync),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('在线仓库'));
    await tester.pumpAndSettle();

    final headerA = find.byKey(const ValueKey('module-repo-header-repo-a'));
    final headerB = find.byKey(const ValueKey('module-repo-header-repo-b'));
    expect(headerA, findsOneWidget);
    // 两个仓库各自独立成组：默认展开时，甲仓库 16 张卡把乙仓库挤到屏外。
    expect(find.text('私人仓库'), findsOneWidget);
    expect(find.text('16 个模块'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('module-repo-header-repo-a')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: headerA,
        matching: find.byIcon(Icons.expand_more_rounded),
      ),
      findsOneWidget,
    );
    expect(find.text('乙仓库模块0'), findsNothing);

    // 点「私人仓库」标题收起：本仓库卡片隐藏，下面的 mnyyds仓库 与它的
    // 模块立刻出现在同一屏里，不用滚过 16 张卡才能看到。
    await tester.tap(headerA);
    await tester.pumpAndSettle();
    expect(find.text('甲仓库模块0'), findsNothing);
    expect(find.text('mnyyds仓库'), findsOneWidget);
    expect(find.text('乙仓库模块0'), findsOneWidget);
    expect(find.text('乙仓库模块2'), findsOneWidget);
    expect(tester.getBottomLeft(find.text('乙仓库模块2')).dy, lessThan(1600));
    expect(
      find.descendant(
        of: headerA,
        matching: find.byIcon(Icons.chevron_right_rounded),
      ),
      findsOneWidget,
    );
    // 别的仓库（mnyyds仓库）同样自带三角，也能单独收起。
    expect(
      find.descendant(
        of: headerB,
        matching: find.byIcon(Icons.expand_more_rounded),
      ),
      findsOneWidget,
    );
    await tester.tap(headerB);
    await tester.pumpAndSettle();
    expect(find.text('乙仓库模块0'), findsNothing);
    expect(
      find.descendant(
        of: headerB,
        matching: find.byIcon(Icons.chevron_right_rounded),
      ),
      findsOneWidget,
    );

    // 再点「私人仓库」展开，卡片回来。
    await tester.tap(headerA);
    await tester.pumpAndSettle();
    expect(find.text('甲仓库模块0'), findsOneWidget);
    expect(
      find.descendant(
        of: headerA,
        matching: find.byIcon(Icons.expand_more_rounded),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('站源备注名 / 归档恢复 / 站点验证 / 分享链接', (tester) async {
    tester.view.physicalSize = const Size(500, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SourceSite.install(const [
      SourceSite('alpha', '阿尔法站源', ''),
      SourceSite('beta', '贝塔站源', ''),
      SourceSite('acc', '账号站源', '', account: true),
    ]);
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _ModulesRepository(const [
      SourceModule(id: 'alpha', name: '阿尔法站源', version: '1.0.0'),
      SourceModule(id: 'beta', name: '贝塔站源', version: '1.0.0'),
      SourceModule(id: 'acc', name: '账号站源', version: '1.0.0'),
    ]);
    final store = await openStore();
    await store.setSource('alpha');
    final clipboard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add(((call.arguments as Map)['text'] ?? '').toString());
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final uploadedPayloads = <String>[];
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: ModulesPage(
            store: store,
            shareUpload: (payload) async {
              uploadedPayloads.add(payload);
              return 'https://shz.al/Test123';
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // 普通分组默认收起，展开后看到站源卡。
    await tester.tap(
      find.byKey(const ValueKey('module-group-header-__normal__')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-card-beta')), findsOneWidget);

    // 编辑备注名：不改模块名，仅本机显示；搜索也认备注名。
    await tester.tap(find.byKey(const ValueKey('module-more-beta')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-action-share')), findsOneWidget);
    expect(find.byKey(const ValueKey('module-action-verify')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('module-action-remark')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('module-remark-field')),
      '小贝',
    );
    await tester.tap(find.byKey(const ValueKey('module-remark-save')));
    await tester.pumpAndSettle();
    expect(store.sourceRemark('beta'), '小贝');
    expect(find.text('小贝'), findsWidgets);
    expect(find.text('贝塔站源'), findsNothing);

    // 用备注名搜索也能命中。
    await tester.enterText(find.byType(TextField).first, '小贝');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-card-beta')), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pumpAndSettle();

    // 归档 → 从安装主列表隐藏 → 归档里能查看并恢复。
    await tester.tap(find.byKey(const ValueKey('module-more-beta')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('module-action-archive')));
    await tester.pumpAndSettle();
    expect(store.isSourceArchived('beta'), isTrue);
    expect(find.byKey(const ValueKey('module-card-beta')), findsNothing);
    expect(
      find.byKey(const ValueKey('module-filter-archived')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('module-filter-archived')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-card-beta')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('module-more-beta')));
    await tester.pumpAndSettle();
    expect(find.text('恢复到已安装'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('module-action-archive')));
    await tester.pumpAndSettle();
    expect(store.isSourceArchived('beta'), isFalse);
    expect(find.byKey(const ValueKey('module-card-beta')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('module-filter-archived')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-card-beta')), findsOneWidget);

    // 当前使用的站源不能归档；顺手测「分享链接」复制。
    await tester.tap(find.byKey(const ValueKey('module-more-alpha')));
    await tester.pumpAndSettle();
    final alphaArchive = tester.widget<ListTile>(
      find.byKey(const ValueKey('module-action-archive')),
    );
    expect(alphaArchive.enabled, isFalse);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('module-action-share')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    expect(clipboard.last, 'https://shz.al/Test123');
    expect(uploadedPayloads, hasLength(1));
    final sharedZip = decodeModuleSharePayload(uploadedPayloads.single);
    expect(utf8.decode(sharedZip!), 'zip:alpha');
    expect(File(repository.lastExportFile!).existsSync(), isFalse);
    await tester.pumpAndSettle();

    // 站点验证：显示站点连通与登录态，不会改动任何设置。
    await tester.tap(find.byKey(const ValueKey('module-more-alpha')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('module-action-verify')));
    await tester.pumpAndSettle();
    expect(find.textContaining('站点：可访问'), findsOneWidget);
    expect(find.text('登录态：该站源不支持账号登录'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('module-verify-close')));
    await tester.pumpAndSettle();

    // 账号源能显示登录态（这里替身返回已登录：测试用户）。
    await tester.tap(find.byKey(const ValueKey('module-more-acc')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('module-action-verify')));
    await tester.pumpAndSettle();
    expect(find.textContaining('站点：可访问'), findsOneWidget);
    expect(find.text('登录态：已登录（测试用户）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('module-verify-close')));
    await tester.pumpAndSettle();
  });
  testWidgets('模块分享短链：粘贴链接后下载并进入安装确认', (tester) async {
    tester.view.physicalSize = const Size(500, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SourceSite.install(const [SourceSite('beta', '贝塔站源', '')]);
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _ModulesRepository(const [
      SourceModule(id: 'beta', name: '贝塔站源', version: '1.0.0'),
    ]);
    final store = await openStore();
    final shared = encodeModuleSharePayload(
      Uint8List.fromList(utf8.encode('shared-beta-zip')),
    );
    final requested = <String>[];
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: ModulesPage(
            store: store,
            shareDownload: (address) async {
              requested.add(address);
              return decodeModuleSharePayload(shared);
            },
            shareTemporaryDirectory: () async => Directory.systemTemp,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('modules-import-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('import-text-field')),
      'https://shz.al/AbCd12',
    );
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('import-submit')));
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(requested, ['https://shz.al/AbCd12']);
    expect(repository.importedFiles, hasLength(1));
    expect(find.text('安装 贝塔站源？'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, '安装'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(repository.installedTokens, ['token-beta']);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    expect(File(repository.importedFiles.single).existsSync(), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('管理分组可重命名 / 删除；批量管理可给所选站源批量分组', (tester) async {
    tester.view.physicalSize = const Size(500, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SourceSite.install(const [
      SourceSite('alpha', '阿尔法站源', ''),
      SourceSite('beta', '贝塔站源', ''),
    ]);
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _ModulesRepository(const [
      SourceModule(id: 'alpha', name: '阿尔法站源', version: '1.0.0'),
      SourceModule(id: 'beta', name: '贝塔站源', version: '1.0.0'),
    ]);
    final store = await openStore();
    await store.setModuleGroupOverride('alpha', '影迷');
    await store.setModuleGroupOverride('beta', '影迷');
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(home: ModulesPage(store: store)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byKey(const ValueKey('modules-groups-button')));
    await tester.pumpAndSettle();
    expect(find.text('影迷'), findsWidgets);
    // 管理分组可以向 X 那样先建一个空分组。
    await tester.tap(find.byKey(const ValueKey('group-new-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '空组');
    await tester.tap(find.byKey(const ValueKey('module-group-save')));
    await tester.pumpAndSettle();
    expect(store.moduleGroupNames, contains('空组'));
    expect(find.text('空组'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('group-rename-影迷')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '电影组');
    await tester.tap(find.byKey(const ValueKey('module-group-save')));
    await tester.pumpAndSettle();
    expect(store.moduleGroupOverrides.values.toSet(), {'电影组'});

    await tester.tap(find.byKey(const ValueKey('group-delete-电影组')));
    await tester.pumpAndSettle();
    expect(find.text('删除分组「电影组」？'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('group-delete-confirm')));
    await tester.pumpAndSettle();
    expect(store.moduleGroupOverrides, isEmpty);
    await tester.tap(find.byKey(const ValueKey('group-manager-close')));
    await tester.pumpAndSettle();

    // 批量管理：全选 → 分组 → 新建分组，应用到所选站源。
    await tester.tap(find.byKey(const ValueKey('modules-batch-button')));
    await tester.pumpAndSettle();
    expect(find.text('选择要操作的站源'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('modules-organize-select-all')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('modules-organize-group')));
    await tester.pumpAndSettle();
    expect(find.text('批量设置分组'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('batch-group-new')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '新收藏组');
    await tester.tap(find.byKey(const ValueKey('module-group-save')));
    await tester.pumpAndSettle();
    expect(store.moduleGroupOverrides, {'alpha': '新收藏组', 'beta': '新收藏组'});
  });

  testWidgets('已安装页顶部「导入视频源」弹出四宫格导入面板', (tester) async {
    tester.view.physicalSize = const Size(500, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SourceSite.install(const [SourceSite('alpha', '阿尔法站源', '')]);
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _ModulesRepository(const [
      SourceModule(id: 'alpha', name: '阿尔法站源', version: '1.0.0'),
    ]);
    final store = await openStore();
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(home: ModulesPage(store: store)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byKey(const ValueKey('modules-import-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('import-text-field')), findsOneWidget);
    expect(find.text('局域网互传'), findsOneWidget);
    expect(find.text('扫码'), findsOneWidget);
    expect(find.text('粘贴'), findsOneWidget);
    expect(find.text('文件'), findsOneWidget);
    expect(find.text('不指定'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('import-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('import-text-field')), findsNothing);
  });
  testWidgets('已安装页新顶部与卡片按钮在 390 宽手机不溢出', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SourceSite.install(const [
      SourceSite('alpha', '阿尔法站源', ''),
      SourceSite('beta', '贝塔站源', ''),
      SourceSite('gamma', '伽马站源', ''),
    ]);
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _ModulesRepository(const [
      SourceModule(id: 'alpha', name: '阿尔法站源', version: '1.0.0'),
      SourceModule(id: 'beta', name: '贝塔站源', version: '1.0.0'),
      SourceModule(id: 'gamma', name: '伽马站源', version: '1.0.0'),
    ]);
    final store = await openStore();
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(home: ModulesPage(store: store)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    await tester.tap(
      find.byKey(const ValueKey('module-group-header-__normal__')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-card-alpha')), findsOneWidget);
    expect(find.byKey(const ValueKey('module-toggle-alpha')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('module-clear-cache-alpha')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('筛选视频源：按自定义分组过滤已安装站源', (tester) async {
    tester.view.physicalSize = const Size(500, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SourceSite.install(const [
      SourceSite('alpha', '阿尔法站源', ''),
      SourceSite('beta', '贝塔站源', ''),
    ]);
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _ModulesRepository(const [
      SourceModule(id: 'alpha', name: '阿尔法站源', version: '1.0.0'),
      SourceModule(id: 'beta', name: '贝塔站源', version: '1.0.0'),
    ]);
    final store = await openStore();
    await store.setModuleGroupNames(['学习组']);
    await store.setModuleGroupOverride('alpha', '学习组');
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(home: ModulesPage(store: store)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(
      find.byKey(const ValueKey('module-group-header-__normal__')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-card-beta')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('modules-filter-button')));
    await tester.pumpAndSettle();
    expect(find.text('筛选视频源'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('source-filter-check-failed')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('source-filter-group-学习组')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-card-alpha')), findsOneWidget);
    expect(find.byKey(const ValueKey('module-card-beta')), findsNothing);

    // 选回「全部」恢复原来的列表。
    await tester.tap(find.byKey(const ValueKey('modules-filter-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('source-filter-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-card-alpha')), findsOneWidget);
    expect(find.byKey(const ValueKey('module-card-beta')), findsOneWidget);
  });

  testWidgets('一键检测结果显示在卡片上：未通过可重试、清理需确认且只卸未通过', (tester) async {
    tester.view.physicalSize = const Size(500, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SourceSite.install(const [
      SourceSite('alpha', '阿尔法站源', ''),
      SourceSite('beta', '贝塔站源', ''),
    ]);
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _ModulesRepository(const [
      SourceModule(id: 'alpha', name: '阿尔法站源', version: '1.0.0'),
      SourceModule(id: 'beta', name: '贝塔站源', version: '1.0.0'),
    ]);
    repository.failing.add('beta');
    final store = await openStore();
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(home: ModulesPage(store: store)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(
      find.byKey(const ValueKey('module-group-header-__normal__')),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('modules-check-all')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('modules-check-summary')))
          .data,
      '已检测 2/2 · 通过 1 · 未通过 1',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('module-health-beta')))
          .data,
      startsWith('测试未通过 · '),
    );
    expect(
      find.byKey(const ValueKey('module-health-error-beta')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('modules-retry-failed')), findsOneWidget);
    expect(find.byKey(const ValueKey('modules-clean-failed')), findsOneWidget);

    // 重试只重测未通过的，结果回到卡片。
    repository.failing.clear();
    await tester.tap(find.byKey(const ValueKey('modules-retry-failed')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('modules-check-summary')))
          .data,
      '已检测 2/2 · 通过 2 · 未通过 0',
    );
    expect(find.byKey(const ValueKey('modules-clean-failed')), findsNothing);

    // 再次检测让 beta 未通过，然后清理未通过（要确认，只卸 beta）。
    repository.failing.add('beta');
    await tester.tap(find.byKey(const ValueKey('modules-check-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('modules-clean-failed')));
    await tester.pumpAndSettle();
    expect(find.text('清理未通过的 1 个站源？'), findsOneWidget);
    expect(repository.removed, isEmpty);
    await tester.tap(find.byKey(const ValueKey('modules-clean-confirm')));
    await tester.pumpAndSettle();
    expect(repository.removed, ['beta']);
    expect(find.byKey(const ValueKey('module-card-beta')), findsNothing);
    expect(find.byKey(const ValueKey('module-card-alpha')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('modules-check-summary')))
          .data,
      '已检测 1/1 · 通过 1 · 未通过 0',
    );
  });

  testWidgets('站点 Cookie：添加后脱敏显示、可编辑、可删除，不进备份', (tester) async {
    tester.view.physicalSize = const Size(500, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SourceSite.install(const [
      SourceSite('alpha', '阿尔法站源', ''),
      SourceSite('beta', '贝塔站源', ''),
    ]);
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _ModulesRepository(const [
      SourceModule(id: 'alpha', name: '阿尔法站源', version: '1.0.0'),
      SourceModule(id: 'beta', name: '贝塔站源', version: '1.0.0'),
    ]);
    final store = await openStore();
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(home: ModulesPage(store: store)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byKey(const ValueKey('modules-cookie-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('modules-cookie-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('site-cookie-sheet')), findsOneWidget);
    expect(
      find.text('还没有保存过站点 Cookie。\n点下面的「添加 Cookie」，粘贴某个站源的 Cookie。'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('cookie-add-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('cookie-text-field')),
      'session=secret-token; theme=dark',
    );
    await tester.tap(find.byKey(const ValueKey('cookie-save')));
    await tester.pumpAndSettle();
    expect(
      store.siteCookies['alpha']?.value,
      'session=secret-token; theme=dark',
    );
    expect(find.byKey(const ValueKey('cookie-row-alpha')), findsOneWidget);
    final mask = tester.widget<Text>(
      find.byKey(const ValueKey('cookie-mask-alpha')),
    );
    expect(mask.data, 'session=••••; theme=••••');
    expect(find.textContaining('secret-token'), findsNothing);

    // Cookie 不进备份。
    final backup = await store.exportBackup();
    expect(backup.contains('secret-token'), isFalse);
    expect(backup.contains('siteCookies'), isFalse);

    // 编辑：自动带出原值，改完覆盖。
    await tester.tap(find.byKey(const ValueKey('cookie-edit-alpha')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('cookie-text-field')))
          .controller
          ?.text,
      'session=secret-token; theme=dark',
    );
    await tester.enterText(
      find.byKey(const ValueKey('cookie-text-field')),
      'session=new-token',
    );
    await tester.tap(find.byKey(const ValueKey('cookie-save')));
    await tester.pumpAndSettle();
    expect(store.siteCookies['alpha']?.value, 'session=new-token');

    // 删除需确认。
    await tester.tap(find.byKey(const ValueKey('cookie-delete-alpha')));
    await tester.pumpAndSettle();
    expect(find.text('删除站点 Cookie？'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('cookie-delete-confirm')));
    await tester.pumpAndSettle();
    expect(store.siteCookies, isEmpty);
    expect(find.byKey(const ValueKey('cookie-row-alpha')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('cookie-sheet-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('site-cookie-sheet')), findsNothing);
  });
}
