import 'dart:convert';

import 'package:duanju_app/models.dart';
import 'package:duanju_app/module_browser.dart';
import 'package:duanju_app/module_subscriptions.dart';
import 'package:duanju_app/restricted_mode.dart';
import 'package:duanju_app/source_account.dart';
import 'package:duanju_app/source_modules.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/modules/module_install.dart';
import 'package:duanju_app/ui/modules/modules_page.dart';
import 'package:duanju_app/ui/widgets/pull_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _ModulesRepository extends FakeRepository {
  _ModulesRepository(List<SourceModule> installed)
    : installed = List<SourceModule>.of(installed);
  final List<SourceModule> installed;
  final removed = <String>[];
  final probes = <String>[];
  final prepared = <String>[];
  final installedTokens = <String>[];
  final clearedSources = <String>[];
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
      ModuleIndexEntry(id: 'hongguo', name: '红果', version: '1.0.0'),
    ];
    final result = matchRestoredModules(
      wanted: ['hongguo', 'alpha', 'alpha-guoapp', 'beta-guoapp', 'nowhere'],
      installed: ['hongguo'],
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
      SourceSite('hongguo', '红果站源', ''),
      SourceSite('beta', '贝塔站源', ''),
      SourceSite('gamma', '伽马站源', '', adult: true),
      SourceSite('disabled', '停用站源', ''),
      SourceSite('broken', '异常站源', ''),
    ]);
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _ModulesRepository(const [
      SourceModule(id: 'hongguo', name: '红果站源', version: '1.0.0'),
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
        id: 'hongguo',
        name: '红果站源',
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
              ModuleIndexEntry(id: 'hongguo', name: '红果站源', version: '9.0.0'),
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
    expect(find.text('红果站源  9.0.0'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('modules-update-all-confirm')));
    await tester.pumpAndSettle();
    expect(repository.prepared, ['hongguo']);
    expect(repository.installedTokens, ['token-hongguo']);
    expect(repository.clearedSources, ['hongguo']);
    expect(repository.moduleUpdates.latestSource, 'hongguo');
    expect(find.text('有更新 (0)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('module-filter-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-card-beta')), findsOneWidget);

    // 拼音搜索与筛选叠加，只留下匹配模块。
    await tester.enterText(find.byType(TextField).first, 'bt');
    await tester.pump();
    expect(find.text('贝塔站源'), findsWidgets);
    expect(find.text('红果站源'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('module-filter-disabled')));
    await tester.pump();
    expect(find.text('停用站源'), findsWidgets);
    expect(find.text('贝塔站源'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('module-filter-all')));
    await tester.pump();

    // 手机端为分组单列卡：限制级默认收起，分组“…”可展开/收起。
    expect(
      find.byKey(const ValueKey('module-group-header-__restricted__')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('module-card-gamma')), findsNothing);
    expect(find.byKey(const ValueKey('module-card-beta')), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('module-group-more-__restricted__')),
    );
    await tester.pumpAndSettle();
    expect(find.text('展开本组'), findsOneWidget);
    expect(find.text('一键检测'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, '一键检测'), findsOneWidget);
    expect(find.text('测速全部站源'), findsNothing);
    expect(find.text('多选整理全部模块'), findsOneWidget);
    expect(find.text('批量导出模块'), findsNothing);
    expect(
      find.byKey(const ValueKey('module-group-batch-export')),
      findsNothing,
    );
    expect(find.text('测速本组站源'), findsNothing);
    expect(find.text('整理本组站源'), findsNothing);
    expect(find.byKey(const ValueKey('module-group-organize')), findsNothing);
    await tester.tap(find.text('展开本组'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-card-gamma')), findsOneWidget);

    // 限制级“…”是唯一全局控制入口：测速和整理都作用于全部已安装站源。
    await tester.tap(
      find.byKey(const ValueKey('module-group-more-__restricted__')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('一键检测'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('站源测速排行'), findsOneWidget);
    // 从限制级菜单触发，但普通站源也一起测速。
    expect(repository.probes, containsAll(['hongguo', 'beta', 'gamma']));
    await tester.tap(find.byKey(const ValueKey('speed-rank-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-health-beta')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('module-health-beta')))
          .data,
      startsWith('连接正常'),
    );

    await tester.tap(
      find.byKey(const ValueKey('module-group-more-__restricted__')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('多选整理全部模块'));
    await tester.pumpAndSettle();
    expect(find.text('选择要卸载的站源'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('modules-organize-select-all')));
    await tester.pump();
    expect(find.text('取消全选'), findsOneWidget);
    expect(find.text('卸载所选 (5)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('modules-organize-done')));
    await tester.pumpAndSettle();
    expect(find.text('选择要卸载的站源'), findsNothing);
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

    // 三横点菜单：可置顶、账号管理或卸载；导出和“模块详情”已移除。
    await tester.tap(find.byKey(const ValueKey('module-more-beta')));
    await tester.pumpAndSettle();
    expect(find.text('置顶站源'), findsOneWidget);
    expect(find.text('导出模块'), findsNothing);
    expect(find.byKey(const ValueKey('module-action-export')), findsNothing);
    expect(find.text('模块详情'), findsNothing);
    expect(find.byKey(const ValueKey('module-action-details')), findsNothing);
    expect(find.byKey(const ValueKey('module-action-update')), findsNothing);
    expect(find.text('清理本站缓存'), findsOneWidget);
    expect(find.text('卸载模块'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('module-action-clear-cache')));
    await tester.pumpAndSettle();
    expect(repository.clearedSources, contains('beta'));
    expect(repository.moduleUpdates.latestSource, 'beta');
    await tester.tap(find.byKey(const ValueKey('module-more-beta')));
    await tester.pumpAndSettle();
    expect(find.text('置顶站源'), findsOneWidget);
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

    // 在线仓库目录在这个分支已清空且不再联网；内置只留下红果。
    await tester.tap(find.text('在线仓库'));
    await tester.pumpAndSettle();
    expect(repository.indexCalls, 0);
    expect(find.byKey(const ValueKey('module-card-beta')), findsNothing);
    await tester.tap(find.text('内置'));
    await tester.pumpAndSettle();
    expect(find.text('红果站源'), findsOneWidget);
    expect(find.text('禁漫天堂'), findsNothing);
    expect(find.text('Hanime1'), findsNothing);
    // 回到已安装继续后面的手动导入断言。
    await tester.tap(find.text('已安装').first);
    await tester.pumpAndSettle();

    // 手动导入页：本地 ZIP、多源 ZIP、下载地址、局域网四个入口清晰可辨。
    await tester.tap(find.text('手动'));
    await tester.pumpAndSettle();
    expect(find.text('选择本地文件（.zip）'), findsOneWidget);
    expect(find.text('导入多源 ZIP'), findsOneWidget);
    expect(find.text('输入下载地址'), findsOneWidget);
    expect(find.text('局域网传输安装'), findsOneWidget);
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
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(home: ModulesPage(store: store)),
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
    await tester.tap(find.byKey(const ValueKey('module-action-share')));
    await tester.pumpAndSettle();
    expect(clipboard, isNotEmpty);
    expect(clipboard.last, contains('小果影视站源分享'));
    expect(clipboard.last, contains('标识：alpha'));
    expect(clipboard.last, contains('名称：阿尔法站源'));
    expect(clipboard.last, contains('ZIP'));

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
}
