import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../app_language.dart';
import '../../catalog_sort.dart';
import '../../core_bridge.dart';
import '../../lan_module_server.dart';
import '../../local_store.dart';
import '../../module_browser.dart';
import '../../module_share_link.dart';
import '../../module_subscriptions.dart';
import '../../models.dart';
import '../../restricted_mode.dart';
import '../../source_account.dart';
import '../../source_modules.dart';
import '../../source_health.dart';
import '../../source_share.dart';
import '../app_scope.dart';
import '../settings/settings_rows.dart';
import '../settings/source_web_login.dart';
import 'lan_transfer_dialog.dart';
import 'module_install.dart';
import 'module_subscription_sheet.dart';
import 'source_import_panel.dart';
import 'site_cookie_sheet.dart';
import '../settings/source_account_view.dart';
import '../widgets/app_switch.dart';
import '../widgets/bar_button.dart';
import '../widgets/focus_ring.dart';
import '../widgets/group_card.dart';
import '../widgets/notice_bar.dart';
import '../widgets/page_header.dart';
import '../widgets/pull_refresh.dart';
import '../widgets/search_field.dart';
import '../widgets/soft_tag.dart';
import '../theme/app_theme.dart';
import '../sections/section_switcher.dart';

class ModulesPage extends StatefulWidget {
  const ModulesPage({
    super.key,
    required this.store,
    this.updateSource,
    this.onlineSync,
    this.shareUpload,
    this.shareDownload,
    this.shareTemporaryDirectory,
  });
  final LocalStore store;
  // 只用于已装模块的上游更新检查；在线仓库目录保持清空。
  final Future<List<ModuleIndexEntry>> Function()? updateSource;
  // 测试替身：替代真实订阅网络请求，正式运行保持 null。
  final Future<ModuleSubscriptionSync> Function()? onlineSync;
  // 测试替身：正式运行用匿名粘贴站上传/下载模块分享链接。
  final Future<String> Function(String payload)? shareUpload;
  final Future<Uint8List?> Function(String address)? shareDownload;
  final Future<Directory> Function()? shareTemporaryDirectory;

  @override
  State<ModulesPage> createState() => _ModulesPageState();
}

// 只有仓库版本号严格高于已装版本才显示更新；相同或更低不显示，
// 已装模块仍留在在线仓库里显示，不用卸载。
ModuleIndexEntry? _updateFor(SourceModule module, ModuleIndexEntry? entry) =>
    entry != null &&
        module.error.isEmpty &&
        isNewerModuleVersion(entry.version, module.version)
    ? entry
    : null;

Map<String, String> _missingSources(
  LocalStore store,
  AppRepository repository,
) {
  final records = store.missingSourceRecords();
  final downloads = repository.missingSourceDownloads();
  final sources = {
    ...records.follows.keys,
    ...records.history.keys,
    ...downloads.keys,
  }.toList()..sort();
  String describe(String source) => [
    if (records.follows[source] case final count?) tr('追剧 {0} 部', [count]),
    if (records.history[source] case final count?) tr('观看记录 {0} 条', [count]),
    if (downloads[source] case final count?) tr('下载 {0} 集', [count]),
  ].join(tr('，'));
  return {for (final source in sources) source: describe(source)};
}

List<SourceModule> _arranged(List<SourceModule> modules, List<String> order) {
  final byId = {for (final module in modules) module.id: module};
  return [for (final id in order) ?byId.remove(id), ...byId.values];
}

List<String> get _tabLabels => [tr('已安装'), tr('在线仓库')];

class _ModulesPageState extends State<ModulesPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _tabs = TabController(length: _tabLabels.length, vsync: this)
    ..addListener(_tabChanged);
  // 已装模块列表进程内缓存：来回进出模块页直接复用，
  // 不再每次进入都调核心重拉+整页重建（进出卡顿主因）。
  static List<SourceModule>? _cachedModules;
  List<SourceModule>? _modules = _cachedModules;
  bool _modulesRefreshQueued = false;
  Map<String, ModuleIndexEntry> _directUpdates = const {};
  bool _directUpdatesLoading = false;
  String _directUpdateWarning = '';
  List<String>? _moving;
  String? _error;
  // 在线仓库索引缓存（原仓库+Mnyyds 共存）：首次进页面自动加载显示
  // 有哪些模块（不空白），之后进页面直接显示上次缓存的列表，
  // 点刷新才实时拉两边最新、只查有没有模块更新。
  static const _indexCacheKey = 'moduleIndexCacheV1';
  static ModuleStore? _cachedIndex;
  ModuleStore? _index = _cachedIndex;
  List<ModuleSubscription> _subscriptions = const [];
  String? _indexError;
  bool _indexLoading = false;
  bool _bundledLoading = false;
  String? _bundledError;
  bool _modulesLoading = false;
  bool _busy = false;
  bool _selectingRepo = false;
  final _selectedRepo = <String>{};
  String _busyLabel = '';
  var _revision = 0;
  final _groupsScope = FocusScopeNode(
    debugLabel: 'modules-groups',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
  final _detailScope = FocusScopeNode(
    debugLabel: 'modules-detail',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
  final _groupFocus = [for (final _ in _tabLabels) FocusNode()];
  var _detailFocused = false;
  final _moduleSearch = TextEditingController();
  ModuleFilter _moduleFilter = ModuleFilter.all;
  bool _showArchived = false;
  String _sourceFilter = '';
  bool _sorting = false;
  bool _organizing = false;
  List<SourceModule>? _organizePool;
  bool _speedChecking = false;
  final Set<String> _selectedForRemoval = {};
  // 每次进入模块页，限制级和普通站源都先收起，避免一进来就被很长的
  // 普通站源列表铺满；用户点组头展开，状态只在本次页面内保留。
  final Set<String> _collapsedGroups = {'__restricted__', '__normal__'};
  // 在线仓库里每个订阅仓库的折叠状态（按订阅 id 记，本次页面内保留）。
  // 默认全部展开；点仓库标题可收起/展开，收起上面一个仓库就能看到
  // 下面其他仓库的标题，不用滚过一长串模块卡片。
  final Set<String> _collapsedRepos = {};
  final Map<String, SourceCheckResult> _checks = {};
  AppRepository? _pageRepository;

  LocalStore get _store => widget.store;

  AppRepository get _repository => AppScope.of(context).repository;

  bool get _canInstall => _store.profile.admin && !_store.locked && !_busy;

  void _restrictedChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscriptions = loadModuleSubscriptions(_store.preferences);
    restrictedEnabled.addListener(_restrictedChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 恢复备份、手动导入或模块页被关闭期间都可能改变已装列表；
      // 先用进程内缓存即时显示，同时强制向后端核对，避免缓存为空时
      // 页面一直停在“还没有安装模块”。
      _refresh(force: true);
      _restoreIndex();
      // 缓存已有内置条目就不再种子合并/联网拉清单；
      // 此前每次进入都 bundledIndex+写缓存+重建，且与
      // _loadBundledIfMissing 竞态导致反复联网拉清单。
      if (!(_index?.entries.any((e) => e.bundled) ?? false)) {
        _seedBundled().then((_) {
          if (mounted && !(_index?.entries.any((e) => e.bundled) ?? false)) {
            _loadBundledIfMissing();
          }
        });
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pageRepository = AppScope.of(context).repository;
  }

  Future<void> _manageSubscriptions() async {
    final changed = await showModuleSubscriptionManager(
      context,
      _store.preferences,
    );
    if (!mounted) return;
    setState(() {
      _subscriptions = loadModuleSubscriptions(_store.preferences);
    });
    if (changed) await _loadIndex();
  }

  @override
  void dispose() {
    // 从模块管理返回后，页面外也要立刻看到最新模块能力（如新出现的
    // account/search 入口）；失败不打扰离开页面的用户。
    final repository = _pageRepository;
    if (repository != null) {
      unawaited(repository.refreshSources().catchError((Object _) {}));
    }
    WidgetsBinding.instance.removeObserver(this);
    restrictedEnabled.removeListener(_restrictedChanged);
    _tabs.dispose();
    _groupsScope.dispose();
    _detailScope.dispose();
    for (final node in _groupFocus) {
      node.dispose();
    }
    _moduleSearch.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 在浏览器 / 仓库页面新增或更新模块后回到 App，当前就在在线仓库时
    // 自动重拉，不用再手动点右上角刷新。缓存先留在屏幕上，不闪空。
    if (state == AppLifecycleState.resumed && mounted && _tabs.index == 1) {
      unawaited(_loadIndex());
    }
  }

  void _tabChanged() {
    if (_tabs.indexIsChanging) return;
    setState(() {});
    // 每次点进在线仓库都先显示缓存、同时自动联网刷新；新加进仓库的模块
    // 会直接出现，不再要求用户先找到右上角刷新按钮。
    if (_tabs.index == 1) {
      if (_index == null && !_indexLoading) _restoreIndex();
      unawaited(_loadIndex());
    } else if (_tabs.index == 2 && _index == null && !_indexLoading) {
      _restoreIndex();
    }
    if (_tabs.index == 2 && !(_index?.entries.any((e) => e.bundled) ?? false)) {
      _seedBundled();
    }
    if (_tabs.index == 0 && !_busy) {
      // 从在线仓库/手动导入切回“已安装”时重新核对后端，不沿用
      // 安装前的旧数量；缓存仍先显示，不会清空闪屏。
      _refresh(force: true);
    }
  }

  // 内置模块清单在安装包里，本地直读不联网：进页面立刻合并进
  // 索引显示，缓存里缺内置条目、在线索引拉失败都不再让内置区
  // 空白。已有更新的内置条目（右上角刷新拉的上游版）不降级。
  Future<void> _seedBundled() async {
    try {
      final seeded = await _repository.bundledIndex();
      if (!mounted || seeded.isEmpty) return;
      final existing = _index?.entries ?? const <ModuleIndexEntry>[];
      final keep = <ModuleIndexEntry>[];
      final seededIds = <String>{};
      for (final entry in seeded) {
        final id = canonicalModuleId(entry.id);
        seededIds.add(id);
        final current = existing
            .where((e) => e.bundled && canonicalModuleId(e.id) == id)
            .firstOrNull;
        keep.add(
          current != null &&
                  isNewerModuleVersion(current.version, entry.version)
              ? current
              : entry,
        );
      }
      final entries = [
        for (final e in existing)
          if (!(e.bundled && seededIds.contains(canonicalModuleId(e.id)))) e,
        ...keep,
      ];
      final index = ModuleStore(entries, warning: _index?.warning ?? '');
      _cachedIndex = index;
      _store.preferences.setString(
        _indexCacheKey,
        jsonEncode([for (final e in entries) e.toJson()]),
      );
      if (mounted) setState(() => _index = index);
    } catch (_) {
      // 本地直读失败不打扰：在线索引/手动刷新仍可补上。
    }
  }

  // 内置区条目来源：安装包未内嵌模块时，清单只能实时拉上游
  // （红果 Triner/hg_module）。以前只有右上角手动刷新才拉，
  // 缓存里又没有内置条目，进内置区就是空白。改为进模块页/
  // 切到内置页签时缺条目就自动拉清单合并显示（只拉清单，
  // 不自动安装、不弹提示；手动刷新保留查更新+安装流程）。
  Future<void> _loadBundledIfMissing() async {
    if (_bundledLoading) return;
    if (_index?.entries.any((e) => e.bundled) ?? false) return;
    _bundledLoading = true;
    try {
      final fetched = await fetchBundledEntries();
      if (!mounted) return;
      final fetchedIds = {for (final e in fetched) e.id};
      final entries = [
        for (final e in _index?.entries ?? const <ModuleIndexEntry>[])
          if (!(e.bundled &&
              (fetchedIds.contains(e.id) ||
                  e.id == 'hanime1' ||
                  e.id == 'mh18')))
            e,
        ...fetched,
      ];
      final index = ModuleStore(entries, warning: _index?.warning ?? '');
      _cachedIndex = index;
      _store.preferences.setString(
        _indexCacheKey,
        jsonEncode([for (final e in entries) e.toJson()]),
      );
      setState(() {
        _index = index;
        _bundledError = null;
      });
    } catch (failure) {
      if (mounted) {
        setState(() => _bundledError = tr('内置模块清单加载失败：{0}', [failure]));
      }
    } finally {
      _bundledLoading = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _refresh({bool force = false}) async {
    if (_modulesLoading) {
      // 安装结束时恰好有旧刷新在途，不能丢掉这次强制刷新；等旧请求
      // 结束再查一次，新装模块才会立刻出现。
      if (force) _modulesRefreshQueued = true;
      return;
    }
    if (!force && _cachedModules != null) return;
    _modulesLoading = true;
    try {
      final modules = await _repository.modules();
      _cachedModules = modules;
      if (mounted) {
        setState(() {
          _modules = modules;
          _error = null;
          _revision++;
        });
      }
      unawaited(_refreshDirectUpdates(modules, force: force));
    } catch (failure) {
      if (mounted && _modules == null) setState(() => _error = '$failure');
    } finally {
      _modulesLoading = false;
      if (_modulesRefreshQueued && mounted) {
        _modulesRefreshQueued = false;
        unawaited(_refresh(force: true));
      }
    }
  }

  Future<void> _refreshDirectUpdates(
    List<SourceModule> installed, {
    bool force = false,
  }) async {
    if (_directUpdatesLoading || installed.isEmpty) return;
    var warning = '';
    final source =
        widget.updateSource ??
        () async {
          final result = await syncModuleSubscriptions(
            _store.preferences,
            force: true,
          );
          warning = result.warnings.join(tr('；'));
          if (mounted) {
            setState(() => _subscriptions = result.subscriptions);
          }
          return [
            for (final entry in result.entries)
              if (result.subscriptions.any(
                (item) =>
                    item.enabled &&
                    item.checkUpdates &&
                    item.owner == entry.owner,
              ))
                entry,
          ];
        };
    _directUpdatesLoading = true;
    try {
      final keys = {
        for (final module in installed) canonicalModuleId(module.id),
      };
      final entries = await source();
      final latest = <String, ModuleIndexEntry>{};
      for (final entry in entries) {
        final key = canonicalModuleId(entry.id);
        if (!keys.contains(key)) continue;
        final current = latest[key];
        if (current == null ||
            isNewerModuleVersion(entry.version, current.version)) {
          latest[key] = entry;
        }
      }
      if (mounted) {
        setState(() {
          _directUpdates = latest;
          _directUpdateWarning = warning;
        });
      }
    } catch (_) {
      // 离线或上游不可达时保留已装卡片，不显示误报更新。
    } finally {
      _directUpdatesLoading = false;
    }
  }

  // 首次进页面就要显示模块：先读上次存下的列表直接显示（冷启动也不空白），
  // 从没存过才自动加载一次；之后不再自动请求，点刷新才查更新。
  void _restoreIndex() {
    if (_index != null) return;
    try {
      final raw = _store.preferences.getString(_indexCacheKey);
      if (raw != null) {
        final entries = <ModuleIndexEntry>[];
        for (final row in jsonDecode(raw) as List) {
          final entry = ModuleIndexEntry.fromJson(
            Map<String, dynamic>.from(row as Map),
          );
          if (_keptIndexEntry(entry)) entries.add(entry);
        }
        if (entries.isNotEmpty) {
          _cachedIndex = ModuleStore(entries);
          if (mounted) setState(() => _index = _cachedIndex);
          return;
        }
      }
    } catch (_) {
      // 缓存坏了就当首次，重新加载。
    }
    _loadIndex();
  }

  Future<void> _loadIndex() async {
    if (_indexLoading) return;
    _indexLoading = true;
    if (mounted) setState(() {});
    try {
      _subscriptions = loadModuleSubscriptions(_store.preferences);
      final sync =
          await widget.onlineSync?.call() ??
          await syncModuleSubscriptions(_store.preferences, force: true);
      final warnings = [...sync.warnings];
      final entries = <ModuleIndexEntry>[...sync.entries];
      if (mounted) {
        setState(() => _subscriptions = sync.subscriptions);
      }
      // 在线刷新不冲掉已有内置条目：拉回的集合里没有的内置条目
      // 原样保留并一起存缓存，免得下次进内置区又空白。
      final fetchedIds = {for (final e in entries) canonicalModuleId(e.id)};
      entries.addAll([
        for (final e in _index?.entries ?? const <ModuleIndexEntry>[])
          if (e.bundled && !fetchedIds.contains(canonicalModuleId(e.id))) e,
      ]);
      final index = ModuleStore(entries, warning: warnings.join(tr('；')));
      _cachedIndex = index;
      // 存下列表，下次进页面直接显示，不空白；刷新只负责查更新。
      _store.preferences.setString(
        _indexCacheKey,
        jsonEncode([for (final entry in entries) entry.toJson()]),
      );
      if (mounted) {
        setState(() {
          _index = index;
          _indexError = null;
        });
      }
    } catch (failure) {
      // 有旧列表就继续显示旧的，不因一次刷新失败变空白/报错页。
      if (mounted && _index == null) {
        setState(() => _indexError = '$failure');
      }
    } finally {
      _indexLoading = false;
      if (mounted) setState(() {});
    }
  }

  bool _keptIndexEntry(ModuleIndexEntry entry) =>
      (entry.bundled && canonicalModuleId(entry.id) == 'hongguo') ||
      entry.owner.startsWith('subscription:');

  void _show(String message, {NoticeKind kind = NoticeKind.info}) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(noticeBar(message, kind: kind));
    }
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } catch (failure) {
      _show('$failure', kind: NoticeKind.error);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = '';
        });
      }
      await _refresh(force: true);
    }
  }

  Future<void> _installIndexed(ModuleIndexEntry entry) =>
      _run(() async => _install(await prepareIndexEntry(_repository, entry)));

  Future<void> _updateAllModules(List<ModuleIndexEntry> updates) async {
    if (updates.isEmpty || _busy || !_store.profile.admin || _store.locked) {
      return;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('更新全部 {0} 个模块？', [updates.length])),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(tr('这些模块会逐个更新，完成后显示结果。')),
              for (final entry in updates)
                Text('${entry.name}  ${entry.version}', maxLines: 1),
            ],
          ),
        ),
        actions: [
          FocusRing(
            radius: 20,
            child: TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(tr('取消')),
            ),
          ),
          FocusRing(
            radius: 20,
            child: FilledButton(
              key: const ValueKey('modules-update-all-confirm'),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(tr('更新')),
            ),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final epoch = _store.profileEpoch;
    await _run(() async {
      if (mounted) {
        setState(() => _busyLabel = tr('正在更新 {0} 个站源', [updates.length]));
      }
      final result = await installIndexedModules(
        _repository,
        _store,
        updates,
        enable: false,
        verb: tr('更新'),
        canContinue: () =>
            _store.profile.admin &&
            !_store.locked &&
            _store.profileEpoch == epoch,
      );
      if (!mounted) return;
      final text = result.succeeded == 0 && result.failed > 0
          ? result.message
          : tr('更新完成：{0}', [result.message]);
      _show(
        text,
        kind: result.failed == 0
            ? NoticeKind.success
            : result.succeeded == 0
            ? NoticeKind.error
            : NoticeKind.info,
      );
    });
  }

  // 内置区右上角刷新：实时拉上游红果最新版，比已装新才
  // 更新（手动确认），已是最新只提示不重装；漫画/动漫分区（内置分区，
  // 非模块）查上游 Breeze / Han1meViewer 最新版，有新版提示手动更新。
  Future<void> _refreshBundled() async {
    if (_indexLoading || _busy) return;
    _indexLoading = true;
    if (mounted) setState(() {});
    try {
      final fetched = await fetchBundledEntries();
      if (!mounted) return;
      final fetchedIds = {for (final e in fetched) e.id};
      final entries = [
        for (final e in _index?.entries ?? const <ModuleIndexEntry>[])
          // 旧版缓存里的 Hanime1 内置模块条目一并清掉：动漫是分区不是模块。
          if (!(e.bundled &&
              (fetchedIds.contains(e.id) ||
                  (e.id == 'hanime1' || e.id == 'mh18'))))
            e,
        ...fetched,
      ];
      final index = ModuleStore(entries, warning: _index?.warning ?? '');
      _cachedIndex = index;
      _store.preferences.setString(
        _indexCacheKey,
        jsonEncode([for (final e in entries) e.toJson()]),
      );
      setState(() => _index = index);
      final latest = <String>[];
      for (final entry in fetched) {
        final installed = (_modules ?? const <SourceModule>[])
            .where(
              (m) => canonicalModuleId(m.id) == canonicalModuleId(entry.id),
            )
            .firstOrNull;
        if (installed != null &&
            !isNewerModuleVersion(entry.version, installed.version)) {
          latest.add(tr('{0} 已是最新版 {1}', [entry.name, entry.version]));
          continue;
        }
        await _installIndexed(entry);
        if (!mounted) return;
      }
      if (latest.isNotEmpty) _show(latest.join('；'));
    } catch (failure) {
      _show(tr('刷新内置模块失败：{0}', [failure]), kind: NoticeKind.error);
    } finally {
      _indexLoading = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _install(SourceModule module) async {
    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (_) => _ModuleDialog(module: module, install: true),
    );
    if (accepted != true) return;
    final warning = await _applyInstall(module);
    _show(
      warning ?? tr('{0} 已安装', [module.name]),
      kind: warning == null ? NoticeKind.success : NoticeKind.info,
    );
  }

  Future<String?> _applyInstall(SourceModule module) =>
      applyModuleInstall(_repository, _store, module);

  Future<void> _installAll(List<ModuleIndexEntry> entries) async {
    final chosen = await showDialog<List<ModuleIndexEntry>>(
      context: context,
      builder: (_) => BatchInstallDialog(
        entries: entries,
        title: tr('安装 {0} 个站源？', [entries.length]),
        message: tr('这些站源会逐个安装并启用。'),
      ),
    );
    if (chosen == null || chosen.isEmpty) return;
    final epoch = _store.profileEpoch;
    await _run(
      () async => _show(
        (await installIndexedModules(
          _repository,
          _store,
          chosen,
          canContinue: () =>
              _store.profile.admin &&
              !_store.locked &&
              _store.profileEpoch == epoch,
        )).message,
      ),
    );
  }

  Future<void> _installSelected(List<ModuleIndexEntry> entries) async {
    if (entries.isEmpty) return;
    final epoch = _store.profileEpoch;
    await _run(
      () async => _show(
        (await installIndexedModules(
          _repository,
          _store,
          entries,
          canContinue: () =>
              _store.profile.admin &&
              !_store.locked &&
              _store.profileEpoch == epoch,
        )).message,
      ),
    );
    if (mounted) {
      setState(() {
        _selectedRepo.clear();
        _selectingRepo = false;
      });
    }
  }

  Future<void> _installFile() => _run(() async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
    } on PlatformException catch (error) {
      if (error.code == 'explorer_not_found') {
        throw AppFailure(tr('当前设备没有系统文件管理器，请使用「局域网传输安装」或「输入下载地址」'));
      }
      rethrow;
    }
    if (files.isEmpty) return;
    final modules = <SourceModule>[];
    final failures = <String>[];
    for (var i = 0; i < files.length; i++) {
      final file = files[i];
      if (mounted && files.length > 1) {
        setState(
          () => _busyLabel = tr('正在准备第 {0}/{1} 个：{2}', [
            i + 1,
            files.length,
            file.name,
          ]),
        );
      }
      try {
        var location = file.path;
        if (location == null) {
          final size = await file.length();
          // 批量包（几百个模块套娃）远超单模块 8MB，按展开端
          // 的 128MB 上限放行。
          if (size == null || size > 128 * 1024 * 1024) {
            throw AppFailure(tr('安装包过大或无法读取'));
          }
          location = path.join(
            (await getApplicationCacheDirectory()).path,
            'module-picked-$i.zip',
          );
          await File(location).writeAsBytes(await file.readAsBytes());
        }
        // 全部导出的 zip 内含多个模块 zip，先展开逐个准备。
        // 单个模块失败（冲突/损坏）只跳过它自己并记录，绝不
        // 中断后面几百个——之前第 5 个红果别名冲突就把其余
        // 240 个全挡住了。
        final expanded = await _repository.expandModuleArchive(location);
        failures.addAll(expanded.failures);
        for (var j = 0; j < expanded.packages.length; j++) {
          final package = expanded.packages[j];
          if (mounted && expanded.packages.length > 1) {
            setState(
              () => _busyLabel = tr('正在检查第 {0}/{1} 个：{2}', [
                j + 1,
                expanded.packages.length,
                package.name,
              ]),
            );
          }
          try {
            modules.add(await _repository.prepareModule(file: package.file));
          } catch (failure) {
            failures.add(tr('{0}：{1}', [package.name, failure]));
          }
        }
      } catch (failure) {
        failures.add(tr('{0}：{1}', [file.name, failure]));
      }
    }
    // 同一模块在包里出现多次（重复打包）只留最高版本，
    // 不重复安装互相覆盖。
    final deduped = <String, SourceModule>{};
    for (final module in modules) {
      final existing = deduped[module.id];
      if (existing == null ||
          isNewerModuleVersion(module.version, existing.version)) {
        deduped[module.id] = module;
      }
    }
    modules
      ..clear()
      ..addAll(deduped.values);
    if (modules.isEmpty) {
      throw AppFailure(failures.join(tr('；')));
    }
    if (modules.length == 1 && failures.isEmpty) {
      await _install(modules.single);
      return;
    }
    if (!mounted) return;
    final chosen = await showDialog<List<SourceModule>>(
      context: context,
      builder: (_) => _LocalModulesDialog(modules: modules, failures: failures),
    );
    if (chosen == null || chosen.isEmpty) return;
    final epoch = _store.profileEpoch;
    final batch = await installSequentially<SourceModule>(
      chosen,
      nameOf: (module) => module.name,
      install: _applyInstall,
      canContinue: () =>
          _store.profile.admin &&
          !_store.locked &&
          _store.profileEpoch == epoch,
      onProgress: (index, total, module) {
        if (mounted) {
          setState(
            () => _busyLabel = tr('正在安装第 {0}/{1} 个：{2}', [
              index + 1,
              total,
              module.name,
            ]),
          );
        }
      },
    );
    final succeeded = batch.succeeded;
    final warnings = batch.warnings;
    failures.addAll(batch.failures);
    _show(
      [
        tr('已{0} {1} 个站源', [tr('安装'), succeeded]),
        if (failures.isNotEmpty)
          tr('{0} 个失败：{1}', [failures.length, failures.join(tr('；'))]),
        ...warnings,
      ].join(tr('，')),
      kind: failures.isEmpty ? NoticeKind.success : NoticeKind.info,
    );
  });

  Future<void> _installLan() async {
    final payload = await showLanTransferDialog(context);
    if (payload == null || !mounted) return;
    await _run(() async {
      switch (payload) {
        case LanModuleUrl(:final url):
          await _install(await _repository.prepareModule(url: url));
        case LanModuleFile(:final path):
          try {
            await _install(await _repository.prepareModule(file: path));
          } finally {
            try {
              await File(path).delete();
            } catch (_) {}
          }
      }
    });
  }

  Future<void> _uninstall(SourceModule module) async {
    if (await _confirmUninstall(module)) await _remove(module);
  }

  Future<bool> _confirmUninstall(SourceModule module) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('卸载 {0}？', [module.name])),
        content: Text(tr('该站源的追剧、观看记录和已下载视频会保留，但在重新安装前不再显示，正在下载的集会暂停。')),
        actions: [
          FocusRing(
            radius: 20,
            child: TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消')),
            ),
          ),
          FocusRing(
            radius: 20,
            child: FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('卸载')),
            ),
          ),
        ],
      ),
    );
    return accepted == true;
  }

  Future<void> _remove(SourceModule module) => _run(() async {
    if (_repository.supportsDownloads && SourceSite.isAvailable(module.id)) {
      await _repository.controlDownloads('pauseSource', id: module.id);
    }
    await _repository.uninstallModule(module.id);
    await _repository.refreshSources();
    _show(tr('{0} 已卸载', [module.name]), kind: NoticeKind.success);
  });

  Future<void> _toggle(SourceModule module, bool value) {
    final repository = _repository;
    return saveSetting(context, () async {
      await _store.setSourceEnabled(module.id, value);
      await repository.refreshSources();
      if (!value && repository.supportsDownloads) {
        await repository.controlDownloads('pauseSource', id: module.id);
      }
    });
  }

  ValueChanged<bool>? _toggleFor(SourceModule module) =>
      _store.profile.admin &&
          module.error.isEmpty &&
          SourceSite.isAvailable(module.id)
      ? (value) => _toggle(module, value)
      : null;

  Future<void> _details(SourceModule module) => showDialog<void>(
    context: context,
    builder: (_) => _ModuleDialog(module: module, install: false),
  );

  Future<void> _clearModuleCache(SourceModule module) => _run(() async {
    await _repository.clearSourceCache(module.id);
    // 让发现页丢掉旧的分类/剧库并重新向模块读取。
    _repository.moduleUpdates.publish(module.id);
    _show(
      tr('{0} 的分类与目录缓存已清理；登录、追剧和下载记录保留', [module.name]),
      kind: NoticeKind.success,
    );
  });

  Future<void> _menu(SourceModule module, ModuleIndexEntry? update) =>
      showDialog<void>(
        context: context,
        builder: (menu) => ListenableBuilder(
          listenable: _store,
          builder: (menu, _) {
            final enabled = _canInstall;
            return _ModuleMenu(
              module: module,
              update: update,
              enabled: _store.sourceEnabled(module.id),
              onToggle: _toggleFor(module),
              admin: _store.profile.admin,
              onClearCache: enabled
                  ? () {
                      Navigator.pop(menu);
                      _clearModuleCache(module);
                    }
                  : null,
              onUninstall: enabled
                  ? () async {
                      if (!await _confirmUninstall(module) || !menu.mounted) {
                        return;
                      }
                      Navigator.pop(menu);
                      await _remove(module);
                    }
                  : null,
            );
          },
        ),
      );

  Widget _list(List<Widget> children, {Future<void> Function()? onRefresh}) {
    final list = ListView.separated(
      physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
      padding: AppScope.of(context).television
          ? const EdgeInsets.fromLTRB(24, 8, televisionInset, 27)
          : const EdgeInsets.fromLTRB(16, 8, 16, 24),
      // 与其他列表页一致的预构建范围：行懒构建后滚动不现建卡。
      scrollCacheExtent: const ScrollCacheExtent.pixels(800),
      itemCount: children.length,
      itemBuilder: (_, index) => children[index],
      // 卡行自带与下一项的间距（见 _rowItems），其余项固定 12，
      // 与改懒构建前 Column spacing + 列表 separator 完全一致。
      separatorBuilder: (_, index) => SizedBox(
        height: children[index] is _Spaced
            ? (children[index] as _Spaced).spacing
            : 12,
      ),
    );
    if (onRefresh == null) return list;
    return PullRefresh(
      key: const ValueKey('modules-online-pull-refresh'),
      onRefresh: onRefresh,
      child: list,
    );
  }

  /// 模块卡横向一排 2/3 个（外观设置 moduleColumns），开关在卡右上对齐。
  /// 返回逐行列表项供 [_list] 真懒构建：此前整面卡墙是一个
  /// Column 塞进列表单项，全部卡片一次建完+排版，模块多时
  /// 进页与每次重建都全量付账。卡片本身、顺序、间距不变，
  /// 只是屏外行不再提前构建。[trailing] 是本组最后一行与
  /// 下一组之间的间距（默认行距；分组之间传 12 与原样一致）。
  List<Widget> _rowItems(
    int columns,
    List<Widget> header,
    List<Widget> cards, {
    double? trailing,
  }) {
    final spacing = columns == 3 ? 8.0 : 12.0;
    final rows = <Widget>[
      for (var i = 0; i < header.length; i++)
        _Spaced(
          // 本组无卡时组尾间距落在最后一个标题项上。
          cards.isEmpty && i == header.length - 1
              ? (trailing ?? spacing)
              : spacing,
          header[i],
        ),
    ];
    for (var i = 0; i < cards.length; i += columns) {
      final last = i + columns >= cards.length;
      rows.add(
        _Spaced(
          last ? (trailing ?? spacing) : spacing,
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              // 三格间距收窄，方框能大一点，按钮不被挤出框外。
              spacing: columns == 3 ? 6 : 10,
              children: [
                for (var j = 0; j < columns; j++)
                  Expanded(
                    // 每卡独立重绘层：滚动/按钮状态变化只重绘
                    // 本卡，不牵连整面模块卡墙。
                    child: i + j < cards.length
                        ? RepaintBoundary(child: cards[i + j])
                        : const SizedBox.shrink(),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    return rows;
  }

  Future<void> _probeModules(List<SourceModule> modules) async {
    if (_speedChecking) return;
    final sources = [
      for (final module in modules)
        if (SourceSite.isAvailable(module.id)) SourceSite.byId(module.id),
    ];
    if (sources.isEmpty) return;
    setState(() {
      _speedChecking = true;
      _checks.clear();
    });
    try {
      await _runProbeWorkers(sources);
    } finally {
      if (mounted) setState(() => _speedChecking = false);
    }
  }

  Future<void> _runProbeWorkers(List<SourceSite> sources) async {
    var next = 0;
    Future<void> worker() async {
      while (next < sources.length) {
        final source = sources[next++];
        final result = await probeSource(_repository, source);
        if (!mounted) return;
        setState(() => _checks[source.id] = result);
      }
    }

    await Future.wait([
      for (var i = 0; i < sources.length && i < 8; i++) worker(),
    ]);
  }

  Future<void> _retryFailedChecks(List<SourceModule> allModules) async {
    if (_speedChecking) return;
    final sources = [
      for (final module in allModules)
        if (_checks[module.id]?.ok == false &&
            SourceSite.isAvailable(module.id))
          SourceSite.byId(module.id),
    ];
    if (sources.isEmpty) return;
    setState(() {
      _speedChecking = true;
      for (final source in sources) {
        _checks.remove(source.id);
      }
    });
    try {
      await _runProbeWorkers(sources);
    } finally {
      if (mounted) setState(() => _speedChecking = false);
    }
  }

  Future<void> _cleanFailedChecks(List<SourceModule> allModules) async {
    if (_speedChecking || _busy) return;
    final failed = [
      for (final module in allModules)
        if (_checks[module.id]?.ok == false) module,
    ];
    if (failed.isEmpty) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('清理未通过的 {0} 个站源？', [failed.length])),
        content: Text(tr('只移除未通过的站源；已通过的、其它站源和追剧 / 观看记录 / 已下载内容都会保留。')),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            key: const ValueKey('modules-clean-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('清理未通过')),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    await _run(() async {
      for (final module in failed) {
        await _repository.uninstallModule(module.id);
        if (mounted) setState(() => _checks.remove(module.id));
      }
    });
  }

  Future<void> _editRemark(SourceModule module) async {
    if (!_store.profile.admin || _store.locked) return;
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _RemarkDialog(
        initial: _store.sourceRemark(module.id),
        hint: module.name,
      ),
    );
    if (value == null || !mounted) return;
    try {
      await _store.setSourceRemark(module.id, value);
      if (mounted) {
        setState(() {});
        _show(tr('已保存备注名'), kind: NoticeKind.success);
      }
    } catch (failure) {
      if (mounted) _show('$failure', kind: NoticeKind.error);
    }
  }

  Future<void> _toggleArchive(SourceModule module) async {
    final archived = _store.isSourceArchived(module.id);
    if (!archived && _store.source == module.id) {
      _show(tr('当前使用中的站源不能归档，请先切换到其他站源'), kind: NoticeKind.error);
      return;
    }
    try {
      await _store.setSourceArchived(module.id, !archived);
      if (!mounted) return;
      setState(() {});
      _show(
        archived
            ? tr('已恢复站源「{0}」', [module.name])
            : tr('已归档「{0}」，可在「归档」里恢复', [module.name]),
        kind: NoticeKind.success,
      );
    } catch (failure) {
      if (mounted) _show('$failure', kind: NoticeKind.error);
    }
  }

  Future<void> _shareModule(SourceModule module) => _run(() async {
    final exported = await _repository.exportModule(module.id);
    late String link;
    try {
      final zip = await File(exported.file).readAsBytes();
      final payload = encodeModuleSharePayload(zip);
      link = await (widget.shareUpload ?? uploadModuleSharePayload)(payload);
    } finally {
      try {
        await File(exported.file).delete();
      } catch (_) {}
    }
    await Clipboard.setData(ClipboardData(text: link));
    if (!mounted) return;
    _show(tr('分享链接已复制，约 24 小时后失效'), kind: NoticeKind.success);
  });

  /// 把已安装模块的原始 ZIP 交给系统保存对话框。
  /// 和「分享链接」（上传临时短链）不同，这个得到可以直接发的本地文件。
  Future<void> _exportModule(SourceModule module) => _run(() async {
    final exported = await _repository.exportModule(module.id);
    try {
      final bytes = await File(exported.file).readAsBytes();
      final saved = await FilePicker.saveFile(
        fileName: exported.fileName,
        bytes: bytes,
        mimeType: 'application/zip',
        dialogTitle: tr('导出模块'),
      );
      if (saved == null) return;
      _show(
        tr('已导出 {0}：{1}', [module.name, exported.fileName]),
        kind: NoticeKind.success,
      );
    } finally {
      try {
        await File(exported.file).delete();
      } catch (_) {}
    }
  });

  Future<void> _verifyModule(SourceModule module) async {
    if (!SourceSite.isAvailable(module.id)) {
      _show(tr('站源不可用，无法验证'), kind: NoticeKind.error);
      return;
    }
    final site = SourceSite.byId(module.id);
    await showDialog<void>(
      context: context,
      builder: (_) => SourceVerifyDialog(
        repository: _repository,
        store: _store,
        site: site,
        title: _store.sourceRemark(module.id).isEmpty
            ? module.name
            : _store.sourceRemark(module.id),
      ),
    );
  }

  Future<void> _pinModule(SourceModule module) async {
    if (!_store.profile.admin || _store.locked || _busy) return;
    final order = [
      module.id,
      for (final item in _arranged(
        _modules ?? const [],
        _moving ?? [for (final site in SourceSite.allValues) site.id],
      ))
        if (item.id != module.id) item.id,
    ];
    setState(() => _moving = order);
    try {
      await _store.setSourceOrder(order);
      if (mounted) {
        _show(tr('已将 {0} 置顶', [module.name]), kind: NoticeKind.success);
      }
    } catch (failure) {
      if (mounted) _show('$failure', kind: NoticeKind.error);
    }
  }

  void _startOrganize() {
    if (_busy || !_store.profile.admin || _store.locked) return;
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    setState(() {
      _organizing = true;
      _sorting = false;
      _organizePool = null;
      _moduleSearch.clear();
      _selectedForRemoval.clear();
    });
  }

  List<String> get _customGroupNames {
    return _store.moduleGroupNames;
  }

  Future<void> _openSiteCookies() async {
    if (_busy) return;
    await showSiteCookieSheet(
      context,
      _store,
      _modules ?? const <SourceModule>[],
    );
    if (mounted) setState(() {});
  }

  Future<void> _openGroupManager() async {
    if (_busy) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (sheet) {
        final colors = Theme.of(sheet).colorScheme;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(
                  colors.primary.withValues(alpha: 0.08),
                  colors.surface,
                ),
                colors.surface,
                Color.alphaBlend(
                  colors.tertiary.withValues(alpha: 0.06),
                  colors.surface,
                ),
              ],
            ),
          ),
          child: _GroupManagerSheet(store: _store),
        );
      },
    );
    if (mounted) setState(() {});
  }

  Future<void> _openImportSheet() async {
    if (_busy) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: SourceImportPanel(
              groups: _customGroupNames,
              onImportText: _importFromText,
              onPickFile: _importFileWithGroup,
              onLan: _importLanWithGroup,
              onCancel: () => Navigator.pop(sheet),
            ),
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<Set<String>> _installedIdsSnapshot() async {
    try {
      return {for (final module in await _repository.modules()) module.id};
    } catch (_) {
      return {
        for (final module in _modules ?? const <SourceModule>[]) module.id,
      };
    }
  }

  Future<void> _applyImportGroup(String group, Set<String> before) async {
    if (group.isEmpty || !mounted) return;
    try {
      final after = await _repository.modules();
      var changed = false;
      for (final module in after) {
        if (before.contains(module.id)) continue;
        await _store.setModuleGroupOverride(module.id, group);
        changed = true;
      }
      if (changed && mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _importFileWithGroup(String group) async {
    final before = await _installedIdsSnapshot();
    await _installFile();
    await _applyImportGroup(group, before);
  }

  Future<void> _importLanWithGroup(String group) async {
    final before = await _installedIdsSnapshot();
    await _installLan();
    await _applyImportGroup(group, before);
  }

  Future<bool> _importByUrl(String url, String group) async {
    final before = await _installedIdsSnapshot();
    await _run(() async {
      final module = await _repository.prepareModule(url: url);
      await _install(module);
    });
    await _applyImportGroup(group, before);
    final after = await _installedIdsSnapshot();
    return after.length > before.length;
  }

  Future<bool> _importSharedZip(Uint8List zip, String group) async {
    final before = await _installedIdsSnapshot();
    await _run(() async {
      final directory =
          await (widget.shareTemporaryDirectory ?? getTemporaryDirectory)();
      final file = File(
        '${directory.path}/xiaoguo-share-${DateTime.now().microsecondsSinceEpoch}.zip',
      );
      await file.writeAsBytes(zip, flush: true);
      try {
        final module = await _repository.prepareModule(file: file.path);
        await _install(module);
      } finally {
        try {
          await file.delete();
        } catch (_) {}
      }
    });
    await _applyImportGroup(group, before);
    final after = await _installedIdsSnapshot();
    return after.length > before.length;
  }

  Future<void> _offerSubscription(String url) async {
    final existing = loadModuleSubscriptions(_store.preferences);
    final normalized = normalizeModuleSubscriptionUrl(url);
    if (normalized == null) {
      _show(tr('订阅地址格式无效'));
      return;
    }
    if (existing.any(
      (item) => normalizeModuleSubscriptionUrl(item.url) == normalized,
    )) {
      _show(tr('这个订阅地址已经在在线订阅源里了'), kind: NoticeKind.info);
      return;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('这是订阅地址')),
        content: Text(tr('是否把它加入在线订阅源？加入后到「在线仓库」刷新即可查看。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            key: const ValueKey('import-subscription-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('加入订阅源')),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final host = Uri.tryParse(url)?.host ?? '';
    final next = [
      ...existing,
      ModuleSubscription(
        id: newModuleSubscriptionId(),
        name: host.isEmpty ? tr('导入的订阅') : host,
        url: url,
      ),
    ];
    await saveModuleSubscriptions(_store.preferences, next);
    if (!mounted) return;
    setState(() => _subscriptions = next);
    _show(tr('已加入在线订阅源，去「在线仓库」刷新即可查看'), kind: NoticeKind.success);
  }

  Future<bool> _importFromText(String raw, String group) async {
    final text = raw.trim();
    if (text.isEmpty) return false;
    if (!_canInstall) {
      _show(tr('当前无法导入站源'));
      return false;
    }
    if (text.contains('小果影视站源分享')) {
      final share = parseSourceShareText(text);
      if (share == null) {
        _show(tr('没有识别到这份站源分享'), kind: NoticeKind.error);
        return false;
      }
      if (share.downloadUrl.isEmpty) {
        _show(tr('本地安装的站源分享没有在线下载链接，请让对方发送模块 ZIP 文件'), kind: NoticeKind.info);
        return false;
      }
      return _importByUrl(share.downloadUrl, group);
    }
    if (text.startsWith(moduleSharePayloadPrefix)) {
      final zip = decodeModuleSharePayload(text);
      if (zip == null) {
        _show(tr('没有识别到这份站源分享'), kind: NoticeKind.error);
        return false;
      }
      return _importSharedZip(zip, group);
    }
    final uri = Uri.tryParse(text);
    final isHttp =
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
    if (isHttp) {
      if (uri.path.toLowerCase().endsWith('.json')) {
        await _offerSubscription(text);
        return false;
      }
      if (isModuleShareLink(uri)) {
        final zip = await (widget.shareDownload ?? downloadModuleSharePayload)(
          text,
        );
        if (zip != null) return _importSharedZip(zip, group);
      }
      return _importByUrl(text, group);
    }
    if (text.startsWith('{') || text.startsWith('[')) {
      _show(tr('HGhubX 的 JSON 暂不支持，需先转换为小果模块 ZIP'), kind: NoticeKind.info);
      return false;
    }
    _show(tr('没有识别到站源分享、ZIP 下载地址或订阅地址'));
    return false;
  }

  Future<void> _batchSetGroup(List<SourceModule> selected) async {
    if (selected.isEmpty) return;
    final names = _customGroupNames;
    final choice = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(tr('批量设置分组')),
        children: [
          SimpleDialogOption(
            key: const ValueKey('batch-group-default'),
            onPressed: () => Navigator.pop(dialog, ''),
            child: Text(tr('默认分组（限制级站源 / 普通站源）')),
          ),
          for (final name in names)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, name),
              child: Text(name),
            ),
          SimpleDialogOption(
            key: const ValueKey('batch-group-new'),
            onPressed: () => Navigator.pop(dialog, '\u0000new'),
            child: Text(tr('新建分组…')),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    var name = choice;
    if (name == '\u0000new') {
      final typed = await showDialog<String>(
        context: context,
        builder: (_) => const _GroupNameDialog(initial: ''),
      );
      if (typed == null) return;
      name = typed.trim();
      if (name.isEmpty) return;
    }
    try {
      for (final module in selected) {
        await _store.setModuleGroupOverride(module.id, name);
      }
      if (mounted) {
        setState(() {});
        _show(
          tr('已把 {0} 个站源设置到分组', [selected.length]),
          kind: NoticeKind.success,
        );
      }
    } catch (failure) {
      if (mounted) _show('$failure', kind: NoticeKind.error);
    }
  }

  /// 已安装页顶部：HGhubX 视频源页的头一行（已安装 / 导入视频源 / 批量管理）、
  /// 第二行工具（管理分组 / 多选整理全部模块）和整条「一键检测」。
  String get _sourceFilterLabel {
    final filter = _sourceFilter;
    if (filter.isEmpty) return tr('全部');
    if (filter == 'ungrouped') return tr('未分组');
    if (filter == 'check_failed') return tr('检测未通过');
    if (filter == 'check_passed') return tr('检测通过');
    if (filter.startsWith('group:')) return filter.substring(6);
    return tr('全部');
  }

  bool _sourceFilterMatches(SourceModule module) {
    final filter = _sourceFilter;
    if (filter.isEmpty) return true;
    if (filter == 'ungrouped') {
      return _store.moduleGroupOverrides[module.id] == null;
    }
    if (filter == 'check_failed') {
      final check = _checks[module.id];
      return check != null && !check.ok;
    }
    if (filter == 'check_passed') {
      final check = _checks[module.id];
      return check != null && check.ok;
    }
    if (filter.startsWith('group:')) {
      return _store.moduleGroupOverrides[module.id] == filter.substring(6);
    }
    return true;
  }

  Future<void> _openSourceFilter(List<SourceModule> allModules) async {
    final groups = _store.moduleGroupNames;
    final selected = _sourceFilter;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (sheet) {
        final colors = Theme.of(sheet).colorScheme;
        Widget section(String label) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: colors.onSurfaceVariant,
            ),
          ),
        );
        Widget option(String value, String label, {Key? key}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
          child: Material(
            color: selected == value
                ? colors.primaryContainer.withValues(alpha: 0.55)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            child: ListTile(
              key: key,
              shape: const StadiumBorder(),
              dense: true,
              title: Text(
                label,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: selected == value
                      ? FontWeight.w700
                      : FontWeight.w500,
                ),
              ),
              trailing: selected == value
                  ? Icon(Icons.check_rounded, color: colors.primary)
                  : null,
              onTap: () => Navigator.pop(sheet, value),
            ),
          ),
        );
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 12, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('筛选视频源'),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('source-filter-close'),
                        onPressed: () => Navigator.pop(sheet),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: colors.outlineVariant),
                const SizedBox(height: 4),
                option('', tr('全部'), key: const ValueKey('source-filter-all')),
                option(
                  'ungrouped',
                  tr('未分组'),
                  key: const ValueKey('source-filter-ungrouped'),
                ),
                option(
                  'archived',
                  tr('已归档'),
                  key: const ValueKey('source-filter-archived'),
                ),
                section(tr('检测状态')),
                option(
                  'check_failed',
                  tr('检测未通过'),
                  key: const ValueKey('source-filter-check-failed'),
                ),
                option(
                  'check_passed',
                  tr('检测通过'),
                  key: const ValueKey('source-filter-check-passed'),
                ),
                section(tr('自定义分组')),
                if (groups.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
                    child: Text(
                      tr('还没有分组'),
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  for (final group in groups)
                    option(
                      'group:$group',
                      group,
                      key: ValueKey('source-filter-group-$group'),
                    ),
              ],
            ),
          ),
        );
      },
    );
    if (choice == null || !mounted) return;
    setState(() {
      if (choice == 'archived') {
        _showArchived = true;
        _sourceFilter = '';
      } else {
        _showArchived = false;
        _sourceFilter = choice;
      }
      _moduleFilter = ModuleFilter.all;
      _selectedForRemoval.clear();
      if (_showArchived) {
        _collapsedGroups.clear();
      }
    });
  }

  Widget _checkSummary(List<SourceModule> allModules) {
    final colors = Theme.of(context).colorScheme;
    final checked = [
      for (final module in allModules)
        if (_checks.containsKey(module.id)) module,
    ];
    final passed = checked
        .where((module) => _checks[module.id]?.ok == true)
        .length;
    final failed = checked.length - passed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('已检测 {0}/{1} · 通过 {2} · 未通过 {3}', [
            checked.length,
            allModules.length,
            passed,
            failed,
          ]),
          key: const ValueKey('modules-check-summary'),
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: colors.onSurfaceVariant,
          ),
        ),
        if (failed > 0 && !_speedChecking)
          Row(
            children: [
              TextButton(
                key: const ValueKey('modules-retry-failed'),
                onPressed: () => _retryFailedChecks(allModules),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 34),
                ),
                child: Text(tr('重试未通过')),
              ),
              TextButton(
                key: const ValueKey('modules-clean-failed'),
                onPressed: () => _cleanFailedChecks(allModules),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 34),
                  foregroundColor: colors.error,
                ),
                child: Text(tr('清理未通过 ({0})', [failed])),
              ),
            ],
          ),
      ],
    );
  }

  /// 已安装页顶部：HGhubX 视频源页的头一行（已安装 / 导入视频源 / 批量管理）、
  /// 工具行（筛选 / 管理分组 / 多选整理全部模块）和整条「一键检测」。
  ButtonStyle _installedToolStyle({double height = 40, double fontSize = 13}) {
    final colors = Theme.of(context).colorScheme;
    return OutlinedButton.styleFrom(
      minimumSize: Size.fromHeight(height),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      shape: const StadiumBorder(),
      side: BorderSide(color: colors.outlineVariant),
      foregroundColor: colors.onSurface,
      disabledForegroundColor: colors.onSurfaceVariant,
      textStyle: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }

  Widget _installedCookieButton() => OutlinedButton(
    key: const ValueKey('modules-cookie-button'),
    onPressed: _busy ? null : _openSiteCookies,
    style: _installedToolStyle(height: 40, fontSize: 12.5),
    child: Text(tr('站点 Cookie'), maxLines: 1),
  );

  Widget _installedCheckButton(List<SourceModule> allModules) => OutlinedButton(
    key: const ValueKey('modules-check-all'),
    onPressed: _speedChecking ? null : () => _probeModules(allModules),
    style: _installedToolStyle(height: 40),
    child: _speedChecking
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Text(tr('一键检测')),
  );

  Widget _installedGroupButton() => OutlinedButton(
    key: const ValueKey('modules-groups-button'),
    onPressed: _busy ? null : _openGroupManager,
    style: _installedToolStyle(height: 40, fontSize: 12.5),
    child: Text(tr('管理分组'), maxLines: 1),
  );

  Widget _installedOrganizeButton() {
    final admin = _store.profile.admin && !_store.locked;
    return OutlinedButton(
      key: const ValueKey('modules-organize-top'),
      onPressed: _busy || !admin ? null : _startOrganize,
      style: _installedToolStyle(height: 40, fontSize: 11.5),
      child: Text(tr('多选整理全部模块'), maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }

  /// X 的 SourceSelect 触发器：不是胶囊，而是和搜索框一样的 .ios-input 外观——
  /// 高 48、圆角 16、白底、1px 边、左字右箭头。点开的筛选内容仍和原来一样。
  Widget _installedFilterButton(List<SourceModule> allModules) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 48,
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('modules-filter-button'),
          onTap: _busy ? null : () => _openSourceFilter(allModules),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _sourceFilterLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15.5,
                      height: 1.4,
                      color: colors.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Icon(
                  Icons.expand_more_rounded,
                  size: 20,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 图一（没分组）顶部：站点 Cookie | 管理分组 | 多选整理；没有「全部 ▾」，
  /// 一键检测单独一行。图二（有分组）则是 站点 Cookie | 一键检测，
  /// 搜索框下面才有 [全部 ▾][管理分组]（见 _installedGroupTools）。
  Widget _installedHeaderActions(List<SourceModule> allModules) {
    final colors = Theme.of(context).colorScheme;
    const pillText = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);
    final hasGroups = _store.moduleGroupNames.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${tr('已安装')} (${allModules.length})',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            FilledButton(
              key: const ValueKey('modules-import-button'),
              onPressed: _busy ? null : _openImportSheet,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 38),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: const StadiumBorder(),
                textStyle: pillText,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(tr('导入视频源')),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              key: const ValueKey('modules-batch-button'),
              onPressed: _busy || !_store.profile.admin || _store.locked
                  ? null
                  : _startOrganize,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 38),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: const StadiumBorder(),
                side: BorderSide(color: colors.outlineVariant),
                foregroundColor: colors.onSurface,
                textStyle: pillText,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(tr('批量管理')),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (hasGroups)
          Row(
            children: [
              Expanded(child: _installedCookieButton()),
              const SizedBox(width: 6),
              Expanded(child: _installedCheckButton(allModules)),
              const SizedBox(width: 6),
              Expanded(child: _installedOrganizeButton()),
            ],
          )
        else ...[
          Row(
            children: [
              Expanded(child: _installedCookieButton()),
              const SizedBox(width: 6),
              Expanded(child: _installedGroupButton()),
              const SizedBox(width: 6),
              Expanded(child: _installedOrganizeButton()),
            ],
          ),
          const SizedBox(height: 6),
          _installedCheckButton(allModules),
        ],
        if (_checks.isNotEmpty) ...[
          const SizedBox(height: 6),
          _checkSummary(allModules),
        ],
      ],
    );
  }

  /// 搜索框下方的那一行，只有存在自定义分组时才出现（图三的样子）。
  Widget _installedGroupTools(List<SourceModule> allModules) => Row(
    children: [
      Expanded(child: _installedFilterButton(allModules)),
      const SizedBox(width: 8),
      SizedBox(width: 116, height: 48, child: _installedGroupButton()),
    ],
  );

  Future<void> _finishSorting(List<SourceModule> modules) async {
    final ids = [for (final module in modules) module.id];
    try {
      await _store.setSourceOrder(ids);
      if (mounted) {
        setState(() {
          _sorting = false;
          _moving = ids;
        });
      }
    } catch (failure) {
      if (mounted) _show('$failure', kind: NoticeKind.error);
    }
  }

  List<
    ({String key, String label, bool restricted, List<SourceModule> modules})
  >
  _groupModules(List<SourceModule> modules) {
    final overrides = _store.moduleGroupOverrides;
    final groups = <String, List<SourceModule>>{};
    final labels = <String, String>{};
    for (final module in modules) {
      final custom = overrides[module.id];
      final String key;
      final String label;
      if (custom != null) {
        key = 'custom:$custom';
        label = custom;
      } else if (module.adult) {
        key = '__restricted__';
        label = tr('限制级站源');
      } else {
        key = '__normal__';
        label = tr('普通站源');
      }
      labels[key] = label;
      (groups[key] ??= []).add(module);
    }
    int priority(String key) => key == '__restricted__'
        ? 0
        : key == '__normal__'
        ? 1
        : 2;
    final entries = groups.entries.toList()
      ..sort((a, b) => priority(a.key).compareTo(priority(b.key)));
    return [
      for (final entry in entries)
        (
          key: entry.key,
          label: labels[entry.key]!,
          restricted: entry.key == '__restricted__',
          modules: entry.value,
        ),
    ];
  }

  Future<void> _setModuleGroup(SourceModule module) async {
    if (!_store.profile.admin || _store.locked || _busy) return;
    final overrides = _store.moduleGroupOverrides;
    final names = _store.moduleGroupNames;
    var choice = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(tr('设置分组 · {0}', [module.name])),
        children: [
          SimpleDialogOption(
            key: const ValueKey('module-group-default'),
            onPressed: () => Navigator.pop(dialog, ''),
            child: Text(tr('默认分组（限制级站源 / 普通站源）')),
          ),
          for (final name in names)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, name),
              child: Text(name),
            ),
          SimpleDialogOption(
            key: const ValueKey('module-group-new'),
            onPressed: () => Navigator.pop(dialog, '\u0000new'),
            child: Text(tr('新建分组…')),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == '\u0000new') {
      final name = await showDialog<String>(
        context: context,
        builder: (_) => _GroupNameDialog(initial: overrides[module.id] ?? ''),
      );
      if (name == null) return;
      choice = name.trim();
      if (choice.isEmpty) return;
    }
    final current = overrides[module.id] ?? '';
    if (choice == current) return;
    try {
      await _store.setModuleGroupOverride(module.id, choice);
      if (mounted) setState(() {});
    } catch (failure) {
      if (mounted) _show('$failure', kind: NoticeKind.error);
    }
  }

  Future<void> _moduleActions(SourceModule module) async {
    final enabled = _store.sourceEnabled(module.id);
    final admin = _store.profile.admin && !_store.locked;
    final available = SourceSite.isAvailable(module.id);
    final manageable = _canInstall && available && module.error.isEmpty;
    final compact = AppScope.formFactorOf(context) == FormFactor.phone;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) {
        final colors = Theme.of(sheet).colorScheme;
        final remark = _store.sourceRemark(module.id);
        final shownName = remark.isEmpty ? module.name : remark;
        final archived = _store.isSourceArchived(module.id);
        return SafeArea(
          top: false,
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              ListTile(
                leading: CircleAvatar(
                  child: Text(
                    shownName.characters.firstOrNull ?? '?',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                title: Text(
                  shownName,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(
                  remark.isEmpty
                      ? 'v${module.version} · ${module.id}'
                      : '${module.name} · v${module.version} · ${module.id}',
                ),
              ),
              const Divider(height: 1),
              if (admin && !compact)
                ListTile(
                  key: const ValueKey('module-action-toggle'),
                  enabled: manageable && _toggleFor(module) != null,
                  leading: Icon(
                    enabled
                        ? Icons.block_rounded
                        : Icons.check_circle_outline_rounded,
                  ),
                  title: Text(enabled ? tr('停用站源') : tr('启用站源')),
                  onTap: manageable && _toggleFor(module) != null
                      ? () {
                          Navigator.pop(sheet);
                          _toggleFor(module)!(!enabled);
                        }
                      : null,
                ),
              if (admin)
                ListTile(
                  key: const ValueKey('module-action-pin'),
                  enabled: !_busy,
                  leading: const Icon(Icons.push_pin_outlined),
                  title: Text(tr('置顶站源')),
                  subtitle: Text(tr('移到已安装列表最前面')),
                  onTap: !_busy
                      ? () {
                          Navigator.pop(sheet);
                          _pinModule(module);
                        }
                      : null,
                ),
              if (admin)
                ListTile(
                  key: const ValueKey('module-action-group'),
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(tr('设置分组')),
                  subtitle: Text(
                    _store.moduleGroupOverrides[module.id] ??
                        (module.adult ? tr('限制级站源') : tr('普通站源')),
                  ),
                  onTap: !_busy
                      ? () {
                          Navigator.pop(sheet);
                          _setModuleGroup(module);
                        }
                      : null,
                ),
              if (admin)
                ListTile(
                  key: const ValueKey('module-action-remark'),
                  leading: const Icon(Icons.edit_note_rounded),
                  title: Text(tr('编辑备注名')),
                  subtitle: Text(remark.isEmpty ? tr('给这个站源起个本机显示名') : remark),
                  onTap: () {
                    Navigator.pop(sheet);
                    _editRemark(module);
                  },
                ),
              if (admin)
                ListTile(
                  key: const ValueKey('module-action-archive'),
                  enabled: !_busy && (archived || _store.source != module.id),
                  leading: Icon(
                    archived
                        ? Icons.unarchive_outlined
                        : Icons.archive_outlined,
                  ),
                  title: Text(archived ? tr('恢复到已安装') : tr('归档站源')),
                  subtitle: Text(
                    archived
                        ? tr('重新显示在已安装列表，不丢数据')
                        : _store.source == module.id
                        ? tr('当前使用中的站源不能归档，请先切换')
                        : tr('从已安装列表隐藏，不卸载、不删追剧 / 历史 / 下载'),
                  ),
                  onTap: !_busy && (archived || _store.source != module.id)
                      ? () {
                          Navigator.pop(sheet);
                          _toggleArchive(module);
                        }
                      : null,
                ),
              if (available)
                ListTile(
                  key: const ValueKey('module-action-verify'),
                  leading: const Icon(Icons.verified_user_outlined),
                  title: Text(tr('站点验证')),
                  subtitle: Text(tr('检查站点连接与登录状态，不改设置')),
                  onTap: () {
                    Navigator.pop(sheet);
                    _verifyModule(module);
                  },
                ),
              ListTile(
                key: const ValueKey('module-action-share'),
                leading: const Icon(Icons.share_outlined),
                title: Text(tr('分享链接')),
                subtitle: Text(tr('生成约 24 小时临时链接，对方粘贴即可导入')),
                onTap: () {
                  Navigator.pop(sheet);
                  _shareModule(module);
                },
              ),
              if (admin && !compact)
                ListTile(
                  key: const ValueKey('module-action-clear-cache'),
                  enabled: !_busy,
                  leading: const Icon(Icons.cleaning_services_outlined),
                  title: Text(tr('清理本站缓存')),
                  subtitle: Text(tr('重新读取分类和目录；保留登录、追剧和下载')),
                  onTap: !_busy
                      ? () {
                          Navigator.pop(sheet);
                          _clearModuleCache(module);
                        }
                      : null,
                ),
              if (admin)
                ListTile(
                  key: const ValueKey('module-action-uninstall'),
                  enabled: !_busy && available,
                  textColor: colors.error,
                  iconColor: colors.error,
                  leading: const Icon(Icons.delete_outline_rounded),
                  title: Text(tr('卸载模块')),
                  onTap: !_busy && available
                      ? () {
                          Navigator.pop(sheet);
                          _uninstall(module);
                        }
                      : null,
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _sortingView(List<SourceModule> modules) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 14, 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('拖动调整顺序'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      tr('按住右侧手柄拖动，完成后点保存'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              FilledButton(
                key: const ValueKey('modules-sort-done'),
                onPressed: _busy ? null : () => _finishSorting(modules),
                child: Text(tr('完成')),
              ),
            ],
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            buildDefaultDragHandles: false,
            itemCount: modules.length,
            onReorder: (oldIndex, newIndex) {
              if (newIndex > oldIndex) newIndex--;
              final ids = [for (final module in modules) module.id];
              final id = ids.removeAt(oldIndex);
              ids.insert(newIndex, id);
              setState(() => _moving = ids);
            },
            itemBuilder: (context, index) {
              final module = modules[index];
              return Padding(
                key: ValueKey('module-sort-${module.id}'),
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: theme.colorScheme.surfaceContainer,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: BorderSide(color: theme.colorScheme.outlineVariant),
                  ),
                  child: ListTile(
                    leading: CircleAvatar(
                      radius: 15,
                      child: Text('${index + 1}'),
                    ),
                    title: Text(
                      module.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text('${module.version} · ${module.id}'),
                    trailing: ReorderableDragStartListener(
                      index: index,
                      child: const Padding(
                        padding: EdgeInsets.all(8),
                        child: Icon(Icons.drag_handle_rounded),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _uninstallSelectedModules() async {
    if (_selectedForRemoval.isEmpty || _busy) return;
    final modules = [
      for (final module in _modules ?? const <SourceModule>[])
        if (_selectedForRemoval.contains(module.id)) module,
    ];
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('卸载所选的 {0} 个模块？', [modules.length])),
        content: Text(tr('卸载后这些站源不再显示，相关追剧、观看记录和已下载视频会保留；正在下载的集会暂停。')),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            key: const ValueKey('modules-organize-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('卸载')),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    setState(() => _busy = true);
    final removed = <String>[];
    final failures = <String>[];
    for (final module in modules) {
      try {
        if (_repository.supportsDownloads &&
            _store.sourceEnabled(module.id) &&
            SourceSite.isAvailable(module.id)) {
          try {
            await _repository.controlDownloads('pauseSource', id: module.id);
          } catch (_) {}
        }
        await _repository.uninstallModule(module.id);
        removed.add(module.id);
        _checks.remove(module.id);
      } catch (_) {
        failures.add(module.name);
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selectedForRemoval.clear();
      if (failures.isEmpty) {
        _organizing = false;
        _organizePool = null;
      }
    });
    _show(
      [
        tr('已卸载 {0} 个模块', [removed.length]),
        if (failures.isNotEmpty) tr('失败：{0}', [failures.join('、')]),
      ].join('，'),
      kind: failures.isEmpty ? NoticeKind.success : NoticeKind.error,
    );
    await _refresh(force: true);
  }

  Widget _organizingView(List<SourceModule> modules) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('批量管理'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      tr('选择要操作的站源'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                key: const ValueKey('modules-organize-done'),
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _organizing = false;
                        _selectedForRemoval.clear();
                        _organizePool = null;
                      }),
                child: Text(tr('完成')),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            itemCount: modules.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, index) {
              final module = modules[index];
              final selected = _selectedForRemoval.contains(module.id);
              return Material(
                color: selected
                    ? colors.secondaryContainer
                    : colors.surfaceContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(
                    color: selected ? colors.primary : colors.outlineVariant,
                  ),
                ),
                child: ListTile(
                  key: ValueKey('modules-organize-${module.id}'),
                  onTap: _busy
                      ? null
                      : () => setState(() {
                          if (!_selectedForRemoval.remove(module.id)) {
                            _selectedForRemoval.add(module.id);
                          }
                        }),
                  leading: CircleAvatar(
                    child: Text(module.name.characters.firstOrNull ?? '?'),
                  ),
                  title: Text(
                    module.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text('v${module.version} · ${module.id}'),
                  trailing: Checkbox(
                    value: selected,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() {
                            if (value == true) {
                              _selectedForRemoval.add(module.id);
                            } else {
                              _selectedForRemoval.remove(module.id);
                            }
                          }),
                  ),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Builder(
            builder: (context) {
              final allSelected =
                  modules.isNotEmpty &&
                  modules.every(
                    (module) => _selectedForRemoval.contains(module.id),
                  );
              return Row(
                children: [
                  TextButton(
                    key: const ValueKey('modules-organize-select-all'),
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            if (allSelected) {
                              _selectedForRemoval.removeAll(
                                modules.map((module) => module.id),
                              );
                            } else {
                              _selectedForRemoval.addAll(
                                modules.map((module) => module.id),
                              );
                            }
                          }),
                    child: Text(allSelected ? tr('取消全选') : tr('全选')),
                  ),
                  TextButton(
                    onPressed: _selectedForRemoval.isEmpty || _busy
                        ? null
                        : () => setState(_selectedForRemoval.clear),
                    child: Text(tr('清空')),
                  ),
                  const Spacer(),
                  OutlinedButton(
                    key: const ValueKey('modules-organize-group'),
                    onPressed: _selectedForRemoval.isEmpty || _busy
                        ? null
                        : () => _batchSetGroup([
                            for (final module in modules)
                              if (_selectedForRemoval.contains(module.id))
                                module,
                          ]),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      shape: const StadiumBorder(),
                    ),
                    child: Text(tr('分组')),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.icon(
                    key: const ValueKey('modules-organize-uninstall'),
                    onPressed: _selectedForRemoval.isEmpty || _busy
                        ? null
                        : _uninstallSelectedModules,
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: Text(tr('卸载所选 ({0})', [_selectedForRemoval.length])),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _moduleGroupHeader({
    required String key,
    required String label,
    required bool restricted,
    required int count,
  }) {
    final colors = Theme.of(context).colorScheme;
    final collapsed = _collapsedGroups.contains(key);
    return Material(
      key: ValueKey('module-group-header-$key'),
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => setState(() {
          if (!_collapsedGroups.remove(key)) _collapsedGroups.add(key);
        }),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
          child: Row(
            children: [
              Icon(
                collapsed
                    ? Icons.chevron_right_rounded
                    : Icons.expand_more_rounded,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              if (restricted) ...[
                Icon(
                  Icons.warning_amber_rounded,
                  size: 20,
                  color: colors.error,
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: restricted ? colors.error : colors.onSurface,
                  ),
                ),
              ),
              Text(
                '$count',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: colors.onSurfaceVariant,
                ),
              ),
              // 2026-12-30 晚：限制级组头的「…」菜单已按用户要求取消；
              // 一键检测 / 多选整理全部模块都移到已安装页顶部。
              const SizedBox(width: 12),
            ],
          ),
        ),
      ),
    );
  }

  Widget _installedTab() {
    final allModules = switch (_modules) {
      final loaded? => _arranged(
        // 用户要求：模块页不再显示内置的红果。
        [
          for (final module in loaded)
            if (module.id != hongguoSourceId &&
                (restrictedEnabled.value || module.id == hongguoSourceId))
              module,
        ],
        _moving ?? [for (final site in SourceSite.allValues) site.id],
      ),
      null => null,
    };
    final archivedIds = _store.archivedSources;
    final archivedCount = allModules == null
        ? 0
        : allModules.where((module) => archivedIds.contains(module.id)).length;
    final modules = allModules == null
        ? null
        : [
            for (final module in allModules)
              if (archivedIds.contains(module.id) == _showArchived) module,
          ];
    final enabled = _canInstall;
    final latest = <String, ModuleIndexEntry>{};
    for (final entry in [...?_index?.entries, ..._directUpdates.values]) {
      final current = latest[canonicalModuleId(entry.id)];
      // 同 id 多来源取最高版本判定更新；同版本时我的仓库优先。
      if (current == null ||
          isNewerModuleVersion(entry.version, current.version) ||
          (!isNewerModuleVersion(current.version, entry.version) &&
              entry.owner == 'Mnyyds' &&
              current.owner != 'Mnyyds')) {
        latest[canonicalModuleId(entry.id)] = entry;
      }
    }
    final pendingUpdates = <ModuleIndexEntry>[
      for (final module in modules ?? const <SourceModule>[])
        ?_updateFor(module, latest[canonicalModuleId(module.id)]),
    ];
    final listMode = AppScope.formFactorOf(context) == FormFactor.phone;
    Widget card(SourceModule module) {
      final update = _updateFor(module, latest[canonicalModuleId(module.id)]);
      if (listMode) {
        return _InstalledListCard(
          key: ValueKey('module-card-${module.id}'),
          module: module,
          update: update,
          enabled: _store.sourceEnabled(module.id),
          check: _checks[module.id],
          remark: _store.sourceRemark(module.id),
          active: _store.source == module.id,
          onToggle: _toggleFor(module),
          onTest: SourceSite.isAvailable(module.id)
              ? () => _probeModules([module])
              : null,
          onClearCache: _store.profile.admin && !_store.locked
              ? () => _clearModuleCache(module)
              : null,
          onExport: _store.profile.admin && !_store.locked
              ? () => _exportModule(module)
              : null,
          onTap: () => _details(module),
          onMore: () => _moduleActions(module),
        );
      }
      return _InstalledCard(
        key: ValueKey(module.id),
        module: module,
        update: update,
        enabled: _store.sourceEnabled(module.id),
        remark: _store.sourceRemark(module.id),
        onToggle: _toggleFor(module),
        admin: _store.profile.admin,
        revision: _revision,
        onDetails: AppScope.of(context).television
            ? () => _menu(module, update)
            : () => _details(module),
        onUninstall: enabled ? () => _uninstall(module) : null,
        check: _checks[module.id],
        onMore: AppScope.of(context).television
            ? null
            : () => _moduleActions(module),
      );
    }

    bool hasUpdate(SourceModule module) =>
        _updateFor(module, latest[canonicalModuleId(module.id)]) != null;
    final filterCounts = modules == null
        ? const <ModuleFilter, int>{}
        : moduleFilterCounts(
            modules,
            enabledOf: (module) => _store.sourceEnabled(module.id),
            hasUpdate: hasUpdate,
          );
    final visible = modules == null
        ? const <SourceModule>[]
        : [
            for (final module in modules)
              if ((moduleMatchesSearch(module, _moduleSearch.text) ||
                      (_store.sourceRemark(module.id).isNotEmpty &&
                          matchesTitle(
                            _store.sourceRemark(module.id),
                            _moduleSearch.text,
                          ))) &&
                  _sourceFilterMatches(module) &&
                  moduleMatchesFilter(
                    module,
                    _moduleFilter,
                    enabled: _store.sourceEnabled(module.id),
                    hasUpdate: hasUpdate(module),
                  ))
                module,
          ];
    final header = [
      if (_error case final error?) _Note(error),
      if (_directUpdateWarning.isNotEmpty) _Note(_directUpdateWarning),
      if (allModules != null && allModules.isNotEmpty) ...[
        if (listMode) ...[_Spaced(6, _installedHeaderActions(allModules))],
        if (listMode)
          Row(
            children: [
              Expanded(
                child: SearchField(
                  controller: _moduleSearch,
                  hint: tr('搜索已安装视频源'),
                  onSubmitted: (_) {},
                  onChanged: (_) => setState(() {}),
                ),
              ),
              if (!_showArchived &&
                  _store.profile.admin &&
                  !_store.locked &&
                  allModules.length >= 2) ...[
                const SizedBox(width: 8),
                SizedBox.square(
                  dimension: 44,
                  child: IconButton.outlined(
                    key: const ValueKey('modules-sort-button'),
                    tooltip: tr('排序'),
                    onPressed: _busy
                        ? null
                        : () {
                            ScaffoldMessenger.maybeOf(
                              context,
                            )?.hideCurrentSnackBar();
                            setState(() {
                              _sorting = true;
                              _organizing = false;
                              _selectedForRemoval.clear();
                              _organizePool = null;
                            });
                          },
                    icon: const Icon(Icons.menu_rounded),
                  ),
                ),
              ],
            ],
          )
        else
          SearchField(
            controller: _moduleSearch,
            hint: tr('搜索站源模块名称或标识'),
            onSubmitted: (_) {},
            onChanged: (_) => setState(() {}),
          ),
        if (_store.moduleGroupNames.isNotEmpty)
          _Spaced(6, _installedGroupTools(allModules)),
        SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              if (archivedCount > 0 || _showArchived) ...[
                Center(
                  child: SoftTag(
                    key: const ValueKey('module-filter-archived'),
                    padding: 8,
                    fontSize: 13,
                    radius: 999,
                    label: tr('归档 ({0})', [archivedCount]),
                    selected: _showArchived,
                    onTap: () => setState(() {
                      _showArchived = !_showArchived;
                      _sourceFilter = '';
                      _moduleFilter = ModuleFilter.all;
                      _sorting = false;
                      _organizing = false;
                      _selectedForRemoval.clear();
                      if (_showArchived) {
                        _collapsedGroups.clear();
                      }
                    }),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              for (final filter in ModuleFilter.values) ...[
                Center(
                  child: SoftTag(
                    key: ValueKey('module-filter-${filter.name}'),
                    padding: 8,
                    fontSize: 13,
                    radius: 999,
                    label:
                        '${switch (filter) {
                          ModuleFilter.all => tr('全部'),
                          ModuleFilter.updates => tr('有更新'),
                          ModuleFilter.enabled => tr('已启用'),
                          ModuleFilter.disabled => tr('已停用'),
                          ModuleFilter.abnormal => tr('异常'),
                        }} (${filterCounts[filter] ?? 0})',
                    selected: _moduleFilter == filter,
                    onTap: () => setState(() => _moduleFilter = filter),
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        if (!_showArchived && _moduleFilter == ModuleFilter.updates)
          Align(
            alignment: Alignment.centerRight,
            child: FocusRing(
              radius: 20,
              child: FilledButton.tonalIcon(
                key: const ValueKey('modules-update-all'),
                onPressed: enabled && pendingUpdates.isNotEmpty
                    ? () => _updateAllModules(pendingUpdates)
                    : null,
                icon: const Icon(Icons.system_update_alt_rounded),
                label: Text(tr('全部更新')),
              ),
            ),
          ),
        if (!listMode)
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('共 {0} 个模块', [visible.length]),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (!_showArchived)
                IconButton(
                  key: const ValueKey('modules-speed-button'),
                  tooltip: tr('测速体检'),
                  onPressed: _speedChecking
                      ? null
                      : () => _probeModules(allModules),
                  icon: _speedChecking
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.speed_rounded),
                ),
              if (!_showArchived &&
                  _store.profile.admin &&
                  !_store.locked &&
                  allModules.length >= 2)
                IconButton(
                  key: const ValueKey('modules-sort-button'),
                  tooltip: tr('排序'),
                  onPressed: _busy
                      ? null
                      : () {
                          ScaffoldMessenger.maybeOf(
                            context,
                          )?.hideCurrentSnackBar();
                          setState(() {
                            _sorting = true;
                            _organizing = false;
                            _selectedForRemoval.clear();
                            _organizePool = null;
                          });
                        },
                  icon: const Icon(Icons.swap_vert_rounded),
                ),
              if (!_showArchived && _store.profile.admin && !_store.locked)
                IconButton(
                  key: const ValueKey('modules-organize-button'),
                  tooltip: tr('整理站源'),
                  onPressed: _busy
                      ? null
                      : () {
                          ScaffoldMessenger.maybeOf(
                            context,
                          )?.hideCurrentSnackBar();
                          setState(() {
                            _organizing = true;
                            _sorting = false;
                            _organizePool = null;
                            _moduleSearch.clear();
                            _selectedForRemoval.clear();
                          });
                        },
                  icon: const Icon(Icons.checklist_rounded),
                ),
            ],
          ),
      ],
    ];
    if (allModules == null && _error == null) {
      return _list([...header, const _Loading()]);
    }
    if (allModules == null) return _list([...header, const _Loading()]);
    if (allModules.isEmpty) {
      return _list([
        ...header,
        const SizedBox(height: 20),
        Icon(
          Icons.link_rounded,
          size: 52,
          color: Theme.of(context).colorScheme.error,
        ),
        const SizedBox(height: 12),
        Text(
          tr('导入视频源'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        _Note(tr('还没有安装模块。点下面的「导入视频源」，粘贴源链接、局域网接收、扫码或从文件导入；也可以到在线仓库安装。')),
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const ValueKey('modules-import-empty'),
          onPressed: _busy ? null : _openImportSheet,
          icon: const Icon(Icons.add_link_rounded),
          label: Text(tr('导入视频源')),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            shape: const StadiumBorder(),
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          key: const ValueKey('modules-online-empty'),
          onPressed: () => _select(1),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(46),
            shape: const StadiumBorder(),
          ),
          child: Text(tr('去在线仓库')),
        ),
      ]);
    }
    if (modules!.isEmpty) {
      return _list([
        ...header,
        _Note(
          _showArchived ? tr('还没有归档的站源') : tr('已安装的站源都在归档里了，点「归档」可以查看或恢复。'),
        ),
      ]);
    }
    if (_sorting && !_showArchived && _store.profile.admin && !_store.locked) {
      return _sortingView(modules);
    }
    if (_organizing &&
        !_showArchived &&
        _store.profile.admin &&
        !_store.locked) {
      return _organizingView(_organizePool ?? modules);
    }
    if (visible.isEmpty) {
      return _list([...header, _Note(tr('没有匹配的模块，换个关键词或筛选条件试试。'))]);
    }
    if (listMode) {
      // 手机端按分组显示单列圆角卡：限制级固定在前面并默认收起，
      // 用户可分到自定义分组；卡片本身只保留名称、状态、开关和更多。
      final children = <Widget>[...header];
      for (final group in _groupModules(visible)) {
        children.add(
          _moduleGroupHeader(
            key: group.key,
            label: group.label,
            restricted: group.restricted,
            count: group.modules.length,
          ),
        );
        if (_collapsedGroups.contains(group.key)) continue;
        for (final module in group.modules) {
          children.add(card(module));
        }
      }
      return _list(children);
    }
    // 长按拖动自定义顺序：拖到目标卡片上松手即插入该位置并保存，
    // 顺序存 sourceOrder，重启/切页回来保持。
    Widget draggable(SourceModule module) {
      if (!enabled) return card(module);
      final columns = moduleColumns.value;
      final cardWidth =
          (MediaQuery.sizeOf(context).width - 32 - (columns - 1) * 10) /
          columns;
      return DragTarget<String>(
        onWillAcceptWithDetails: (d) => d.data != module.id,
        onAcceptWithDetails: (d) async {
          final ids = [for (final m in modules) m.id];
          final from = ids.indexOf(d.data);
          final to = ids.indexOf(module.id);
          if (from < 0 || to < 0 || from == to) return;
          ids.removeAt(from);
          ids.insert(to, d.data);
          setState(() => _moving = ids);
          try {
            await _store.setSourceOrder(ids);
          } catch (_) {
            // 保存失败不打扰，当前顺序仍在本页显示。
          }
        },
        builder: (context, candidates, _) => LongPressDraggable<String>(
          data: module.id,
          feedback: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: cardWidth,
              child: Opacity(opacity: .92, child: card(module)),
            ),
          ),
          childWhenDragging: Opacity(opacity: .35, child: card(module)),
          child: candidates.isEmpty
              ? card(module)
              : Transform.scale(scale: 1.03, child: card(module)),
        ),
      );
    }

    return ValueListenableBuilder<int>(
      valueListenable: moduleColumns,
      builder: (context, columns, _) => _list(
        _rowItems(columns, header, [
          for (final module in visible) draggable(module),
        ]),
      ),
    );
  }

  // 分组标题：标题与仓库名各自 Flexible 省略、基线对齐，底下垫
  // 一层半透明底色——滚动到页签栏下方时不与页签指示线/背景图
  // 文字叠影重叠（真机截图「我的仓库模块 Mnyyds」叠字）。
  // 2027-01-02：每个订阅仓库标题右端加折叠三角（用户图五），点组头
  // 展开/收起本仓库；之后每新增一个订阅仓库都会自动有同样的开关。
  Widget _sectionTitle(
    String title,
    String owner, {
    Key? key,
    required bool collapsed,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 2),
      child: Material(
        key: key,
        color: colors.surfaceContainerHighest.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Row(
                    spacing: 8,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Flexible(
                        child: Text(
                          owner,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  collapsed
                      ? Icons.chevron_right_rounded
                      : Icons.expand_more_rounded,
                  size: 22,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _catalogTab({required bool bundled}) {
    final enabled = _canInstall;
    if (!bundled && _subscriptions.isEmpty) {
      return _list([
        GroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 14,
                children: [
                  Text(tr('还没有配置在线订阅源，请先手动添加订阅源。')),
                  FilledButton.icon(
                    key: const ValueKey('module-empty-manage-subscriptions'),
                    onPressed: _manageSubscriptions,
                    icon: const Icon(Icons.rss_feed_rounded),
                    label: Text(tr('管理订阅源')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ]);
    }
    final installed = {
      for (final module in _modules ?? const []) canonicalModuleId(module.id),
    };
    final installedVersions = {
      for (final module in _modules ?? const [])
        canonicalModuleId(module.id): module.version,
    };
    final missing = _missingSources(_store, _repository);
    final warning = bundled ? '' : _index?.warning ?? '';
    // 同一来源同 id 只留最高版本条目，避免低版本条目盖住更新。
    final byOwnerId = <String, ModuleIndexEntry>{};
    for (final entry in _index?.entries ?? const <ModuleIndexEntry>[]) {
      if (entry.bundled != bundled) continue;
      // 没开限制级：在线/内置里面只有红果，其他条目不可见。
      if (!restrictedEnabled.value &&
          canonicalModuleId(entry.id) != hongguoSourceId) {
        continue;
      }
      // mh18 / Hanime1 模块已撤出内置：漫画、动漫是内置分区，不是模块。
      if (bundled && (entry.id == 'hanime1' || entry.id == 'mh18')) continue;
      final key = '${entry.owner}|${entry.id}';
      final current = byOwnerId[key];
      if (current == null ||
          isNewerModuleVersion(entry.version, current.version)) {
        byOwnerId[key] = entry;
      }
    }
    final listed = byOwnerId.values.toList();
    final uninstalled = [
      for (final entry in listed)
        if (!installed.contains(canonicalModuleId(entry.id))) entry,
    ];
    // 已装模块也留在在线仓库里便于核对版本，但不再提供单独更新入口；
    // 模块更新统一在「已安装 → 有更新 → 全部更新」里完成。
    // 自动排序三档（原仓库/我的仓库分组内各自生效，内置区同理）：
    // 有更新（已装但上游有新版）最前面，未安装其次，
    // 已安装且最新沉最后面。稳定分区保持同档原有相对顺序；
    // 缺失来源的未装模块在未安装档内仍靠前。
    // 安装/更新/卸载后 _modules 刷新重建本页，顺序自动重排，
    // 更新完的沉到已安装档，不用手动刷新。
    bool isInstalled(ModuleIndexEntry entry) =>
        installed.contains(canonicalModuleId(entry.id));
    bool hasUpdate(ModuleIndexEntry entry) {
      final version = installedVersions[canonicalModuleId(entry.id)];
      return version != null && isNewerModuleVersion(entry.version, version);
    }

    int rankOf(ModuleIndexEntry entry) =>
        hasUpdate(entry) ? 0 : (isInstalled(entry) ? 2 : 1);
    final entries = [
      for (final e in listed)
        if (rankOf(e) == 0) e,
      for (final e in listed)
        if (rankOf(e) == 1 && missing.containsKey(e.id)) e,
      for (final e in listed)
        if (rankOf(e) == 1 && !missing.containsKey(e.id)) e,
      for (final e in listed)
        if (rankOf(e) == 2) e,
    ];
    // 内置区卡片（模块条目 + 漫画/动漫分区卡）连同排序档位，
    // 供三档稳定分区排序。分区卡无更新概念：未装 1 档、已装 2 档。
    final bundledCards = <(int, Widget)>[
      if (bundled) ...[
        for (final entry in entries)
          (
            rankOf(entry),
            _IndexCard(
              entry: entry,
              records: missing[canonicalModuleId(entry.id)],
              installedVersion: installedVersions[canonicalModuleId(entry.id)],
              onInstall: enabled ? () => _installIndexed(entry) : null,
            ),
          ),
      ],
    ];
    return ValueListenableBuilder<int>(
      valueListenable: moduleColumns,
      builder: (context, columns, _) => _list([
        if (warning.isNotEmpty) _Note(warning),
        if (!bundled && uninstalled.isNotEmpty)
          SettingsCard(
            children: [
              if (!_selectingRepo) ...[
                SettingsTile(
                  icon: Icons.download_rounded,
                  title: tr('安装全部站源'),
                  subtitle: tr('在线仓库里还有 {0} 个未安装', [uninstalled.length]),
                  enabled: enabled,
                  onTap: enabled ? () => _installAll(uninstalled) : null,
                ),
                SettingsTile(
                  icon: Icons.checklist_rounded,
                  title: tr('选择安装'),
                  subtitle: tr('勾选要装的模块，一键安装'),
                  enabled: enabled,
                  onTap: enabled
                      ? () => setState(() => _selectingRepo = true)
                      : null,
                ),
              ] else
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Row(
                    spacing: 8,
                    children: [
                      Text(tr('已选 {0} 个', [_selectedRepo.length])),
                      const Spacer(),
                      TextButton(
                        onPressed: () => setState(() {
                          if (_selectedRepo.length >= uninstalled.length) {
                            _selectedRepo.clear();
                          } else {
                            _selectedRepo
                              ..clear()
                              ..addAll([
                                for (final e in uninstalled)
                                  '${e.owner}/${e.id}',
                              ]);
                          }
                        }),
                        child: Text(
                          tr(
                            _selectedRepo.length >= uninstalled.length
                                ? '取消全选'
                                : '全选',
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          _selectingRepo = false;
                          _selectedRepo.clear();
                        }),
                        child: Text(tr('取消')),
                      ),
                      FilledButton(
                        onPressed: enabled && _selectedRepo.isNotEmpty
                            ? () => _installSelected([
                                for (final e in uninstalled)
                                  if (_selectedRepo.contains(
                                    '${e.owner}/${e.id}',
                                  ))
                                    e,
                              ])
                            : null,
                        child: Text(tr('安装选中')),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        // 报错只作提示条，不遮住已有内容：内置条目本地直读、在线
        // 条目有缓存时，首屏先显示内容，失败原因附在上面。
        if (_indexError ?? _error case final error?) _Note(error),
        if (bundled && _bundledError != null) _Note(_bundledError!),
        if (_modules == null ||
            (_index == null && _indexLoading) ||
            (bundled && _bundledLoading && listed.isEmpty))
          const _Loading()
        else if (_index == null)
          _Note(tr('点「在线仓库」右上角刷新获取最新模块。'))
        else if (!bundled && listed.isEmpty && warning.isEmpty)
          _Note(
            _subscriptions.every((item) => !item.enabled)
                ? tr('已配置的订阅源均已停用，请在管理订阅源中启用。')
                : tr('订阅源里还没有模块。'),
          )
        else if (entries.isEmpty && listed.isNotEmpty && !bundled)
          _Note(bundled ? tr('内置模块都已安装。') : tr('在线仓库里的模块都已安装。'))
        else if (bundled)
          ..._rowItems(columns, const [], [
            // 内置区同样三档排序：有更新在前、未安装其次、
            // 已安装在后（含漫画/动漫分区卡），稳定分区保持
            // 原相对顺序；装/更新/卸后重建自动重排。
            for (final card in bundledCards)
              if (card.$1 == 0) card.$2,
            for (final card in bundledCards)
              if (card.$1 == 1) card.$2,
            for (final card in bundledCards)
              if (card.$1 == 2) card.$2,
          ])
        else ...[
          // 按订阅源独立分组；优先级大的排前面。已停用/删除源的历史缓存不显示。
          // 每个仓库标题可点开/收起（右端小三角），收起时只隐藏本仓库卡片。
          for (final subscription in ([
            ..._subscriptions,
          ]..sort((a, b) => b.priority.compareTo(a.priority))))
            if (subscription.enabled) ...[
              ..._rowItems(
                columns,
                [
                  _sectionTitle(
                    subscription.name,
                    subscription.note.isNotEmpty
                        ? subscription.note
                        : tr('{0} 个模块', [subscription.moduleCount]),
                    key: ValueKey('module-repo-header-${subscription.id}'),
                    collapsed: _collapsedRepos.contains(subscription.id),
                    onTap: () => setState(() {
                      if (!_collapsedRepos.remove(subscription.id)) {
                        _collapsedRepos.add(subscription.id);
                      }
                    }),
                  ),
                ],
                _collapsedRepos.contains(subscription.id)
                    ? const []
                    : [
                        for (final entry in entries)
                          if (entry.owner == subscription.owner)
                            _IndexCard(
                              entry: entry,
                              records: missing[canonicalModuleId(entry.id)],
                              installedVersion:
                                  installedVersions[canonicalModuleId(
                                    entry.id,
                                  )],
                              onInstall: enabled
                                  ? () => _installIndexed(entry)
                                  : null,
                              selecting: _selectingRepo,
                              selected: _selectedRepo.contains(
                                '${entry.owner}/${entry.id}',
                              ),
                              onToggleSelect: () => setState(() {
                                final key = '${entry.owner}/${entry.id}';
                                if (!_selectedRepo.remove(key)) {
                                  _selectedRepo.add(key);
                                }
                              }),
                            ),
                      ],
                trailing: 12,
              ),
            ],
        ],
      ], onRefresh: bundled ? null : _loadIndex),
    );
  }

  // 刷新在在线仓库与内置出现：无底色同色图标，淡入缩放显隐并预留位置，
  // 切页签时不突然冒出来、也不挤动标题。
  Widget _refreshButton() => AnimatedSwitcher(
    duration: const Duration(milliseconds: 150),
    switchInCurve: Curves.easeOut,
    switchOutCurve: Curves.easeIn,
    transitionBuilder: (child, animation) => FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        scale: Tween(begin: 0.92, end: 1.0).animate(animation),
        child: child,
      ),
    ),
    child: BarButton(
      key: ValueKey('refresh-${_tabs.index}'),
      appearance: BarAppearance.plain,
      icon: Icons.refresh_rounded,
      tooltip: tr(_tabs.index == 2 ? '刷新内置模块' : '刷新'),
      onPressed: _indexLoading || _busy
          ? null
          : () => switch (_tabs.index) {
              0 => _refresh(force: true),
              2 => _refreshBundled(),
              _ => _loadIndex(),
            },
    ),
  );

  Widget _tabBar() {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Container(
        height: 46,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(15),
        ),
        child: TabBar(
          controller: _tabs,
          dividerHeight: 0,
          dividerColor: Colors.transparent,
          indicatorSize: TabBarIndicatorSize.tab,
          labelPadding: EdgeInsets.zero,
          indicator: BoxDecoration(
            color: colors.secondaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          labelColor: colors.onSecondaryContainer,
          unselectedLabelColor: colors.onSurfaceVariant,
          labelStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
          unselectedLabelStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
          tabs: [for (final label in _tabLabels) Tab(text: label, height: 40)],
        ),
      ),
    );
  }

  Widget _body() => Column(
    children: [
      if (_busy || _indexLoading) const LinearProgressIndicator(),
      if (_busy && _busyLabel.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          child: Text(
            _busyLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      Expanded(
        child: TabBarView(
          controller: _tabs,
          children: [_installedTab(), _catalogTab(bundled: false)],
        ),
      ),
    ],
  );

  Widget _content() => switch (_tabs.index) {
    0 => _installedTab(),
    1 => _catalogTab(bundled: false),
    2 => _catalogTab(bundled: true),
    _ => _installedTab(),
  };

  void _select(int index) => _tabs.index = index;

  FocusNode? _detailTarget({required bool resume}) {
    final last = _detailScope.focusedChild;
    if (resume && last != null && last.canRequestFocus) return last;
    final first = FocusTraversalGroup.of(
      context,
    ).findFirstFocus(_detailScope, ignoreCurrentFocus: true);
    return first == _detailScope ? null : first;
  }

  KeyEventResult _onGroupsKey(KeyEvent event) {
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    final target = _detailTarget(resume: true);
    if (target == null) return KeyEventResult.ignored;
    revealFocus(target);
    return KeyEventResult.handled;
  }

  KeyEventResult _onDetailKey(KeyEvent event) {
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus;
    if (focus != null && focus.focusInDirection(TraversalDirection.left)) {
      return KeyEventResult.handled;
    }
    revealFocus(_groupFocus[_tabs.index]);
    return KeyEventResult.handled;
  }

  Widget _groupList() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(televisionInset, 27, 12, 0),
        child: SizedBox(
          height: 48,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                tr('站源模块'),
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ),
      Expanded(
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(televisionInset, 4, 16, 27),
            children: [
              for (final (index, label) in _tabLabels.indexed)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: SettingsGroupItem(
                    label: label,
                    selected: index == _tabs.index,
                    focusNode: _groupFocus[index],
                    autofocus: index == _tabs.index,
                    onTap: () => _select(index),
                    onFocus: () => _select(index),
                  ),
                ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _detail() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 27, televisionInset, 0),
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    _tabLabels[_tabs.index],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              _refreshButton(),
            ],
          ),
        ),
      ),
      if (_busy) const LinearProgressIndicator(),
      Expanded(
        child: KeyedSubtree(key: ValueKey(_tabs.index), child: _content()),
      ),
    ],
  );

  Widget _television() => PopScope(
    canPop: !_detailFocused,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) revealFocus(_groupFocus[_tabs.index]);
    },
    child: Scaffold(
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 280,
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (_, event) => _onGroupsKey(event),
                child: FocusScope(node: _groupsScope, child: _groupList()),
              ),
            ),
            Expanded(
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (focused) =>
                    setState(() => _detailFocused = focused),
                onKeyEvent: (_, event) => _onDetailKey(event),
                child: FocusScope(node: _detailScope, child: _detail()),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _store,
    builder: (context, _) {
      if (AppScope.of(context).television) return _television();
      final colors = Theme.of(context).colorScheme;
      return Scaffold(
        appBar: GlassAppBar(
          title: Text(tr('站源模块')),
          actions: [
            IconButton(
              key: const ValueKey('module-manage-subscriptions'),
              onPressed: _tabs.index == 0 ? null : _manageSubscriptions,
              tooltip: tr('管理订阅源'),
              icon: const Icon(Icons.rss_feed_rounded),
            ),
            _refreshButton(),
            const SizedBox(width: 8),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(48),
            child: _tabBar(),
          ),
        ),
        // HGhubX 3.10.4：模块页同样用淡氛围渐变底。
        body: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(
                  colors.primary.withValues(alpha: 0.10),
                  colors.surface,
                ),
                colors.surface,
                Color.alphaBlend(
                  colors.tertiary.withValues(alpha: 0.08),
                  colors.surface,
                ),
              ],
            ),
          ),
          child: _body(),
        ),
      );
    },
  );
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({
    required this.name,
    required this.adult,
    required this.version,
    required this.id,
    required this.body,
    this.trailing,
    this.leading = const [],
    this.actions = const [],
    this.onTap,
    this.active = false,
  });
  final String name;
  final bool adult;
  final String version;
  final String id;
  final List<Widget> body;
  final Widget? trailing;
  final List<Widget> leading;
  final List<Widget> actions;
  final VoidCallback? onTap;
  final bool active;

  void _reveal(BuildContext context) {
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      box.showOnScreen(rect: (Offset.zero & box.size).inflate(16));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final television = AppScope.of(context).television;
    final meta = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.35,
    );
    if (!television) {
      // 三格走正方形紧凑卡，两格走原来的等高卡；卡自己监听列数变化。
      return ValueListenableBuilder<int>(
        valueListenable: moduleColumns,
        builder: (context, columns, _) =>
            columns == 3 ? _squareCard(context) : _phoneCard(context),
      );
    }
    final footer = leading.isNotEmpty || actions.isNotEmpty;
    final bottom = footer ? 10.0 : 14.0;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DefaultTextStyle.merge(
          style: theme.textTheme.titleMedium?.copyWith(fontSize: 18),
          child: _ModuleTitle(name, adult: adult),
        ),
        const SizedBox(height: 2),
        Text(
          tr('版本：{0}', [version.isEmpty ? tr('未标注') : version]),
          style: meta,
        ),
        Text(tr('标识：{0}', [id]), style: meta),
        if (body.isNotEmpty) ...[const SizedBox(height: 6), ...body],
      ],
    );
    final header = television
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _televisionDetails(details, bottom)),
              if (trailing case final trailing?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 14, 12, 0),
                  child: trailing,
                ),
            ],
          )
        : Padding(
            padding: EdgeInsets.fromLTRB(18, 14, 12, bottom),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: details),
                ?trailing,
              ],
            ),
          );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (focused && television) _reveal(context);
      },
      child: GroupCard(
        children: [
          InkWell(
            onTap: television ? null : onTap,
            child: Column(
              children: [
                header,
                if (footer) ...[
                  Divider(
                    height: 1,
                    indent: 18,
                    endIndent: 18,
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.6,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                    child: Row(
                      spacing: 8,
                      children: [...leading, const Spacer(), ...actions],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 手机端两格：等高。层级靠字号/间距，少圆角少色块：
  /// 标题+开关一行，版本标识一行小字，简介两三行，按钮分主次。
  Widget _phoneCard(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final buttons = [...leading, ...actions];
    final meta = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12,
      color: colors.onSurfaceVariant,
      height: 1.3,
    );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      child: Material(
        color: colors.surfaceContainer.withValues(alpha: capsuleAlpha),
        shape: smoothShape(
          14,
          side: BorderSide(color: colors.outlineVariant.withValues(alpha: .3)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 12, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 26,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              name,
                              maxLines: 1,
                              softWrap: false,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -.2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    ?trailing,
                  ],
                ),
                const SizedBox(height: 3),
                SizedBox(
                  height: 17,
                  child: Row(
                    spacing: 6,
                    children: [
                      if (trailing != null)
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: active
                                ? colors.primary
                                : colors.outlineVariant,
                          ),
                        ),
                      if (adult)
                        Text(
                          tr('限制级'),
                          style: meta?.copyWith(
                            color: colors.error,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      Expanded(
                        child: Text(
                          'v${version.isEmpty ? tr('未标注') : version} · $id',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: meta,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 62,
                  child: ClipRect(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8, right: 4),
                      child: DefaultTextStyle.merge(
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.45,
                          color: colors.onSurfaceVariant,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: body,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                // 两格卡宽约 159，登录/卸载并排会挤，上下整宽、靠底对齐。
                SizedBox(
                  height: 76,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      for (final button in buttons)
                        SizedBox(height: 34, child: button),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 手机端三格：正方形方框（高=宽），标题/开关/按钮都调小，
  /// 简介只留一行，标识和全文点卡进详情看。
  Widget _squareCard(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final buttons = [...leading, ...actions];
    // 卡高约 (屏宽-页边距32-格间距12)/3/0.9；太矮时藏简介行保按钮完整。
    final cardHeight = (MediaQuery.sizeOf(context).width - 44) / 3 / 0.9;
    final showBody = body.isNotEmpty && cardHeight >= 115;
    final smallButtons = theme.copyWith(
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 23),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          textStyle: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
          ),
          iconSize: 13,
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(23, 23),
          padding: EdgeInsets.zero,
          iconSize: 13,
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      child: AspectRatio(
        aspectRatio: 0.9,
        child: Material(
          color: colors.surfaceContainer.withValues(alpha: capsuleAlpha),
          shape: smoothShape(
            12,
            side: BorderSide(
              color: colors.outlineVariant.withValues(alpha: .35),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 17,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                name,
                                maxLines: 1,
                                softWrap: false,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (trailing case final trailing?)
                        SizedBox(
                          width: 34,
                          height: 20,
                          child: FittedBox(
                            fit: BoxFit.contain,
                            alignment: Alignment.centerRight,
                            child: trailing,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  SizedBox(
                    height: 13,
                    child: Row(
                      spacing: 4,
                      children: [
                        if (adult)
                          Text(
                            tr('限制级'),
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 9.5,
                              color: colors.error,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        Expanded(
                          child: Text(
                            'v${version.isEmpty ? tr('未标注') : version}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 10.5,
                              height: 1.2,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (showBody) ...[
                    const SizedBox(height: 2),
                    SizedBox(
                      height: buttons.length < 2 ? 28 : 14,
                      child: ClipRect(
                        child: DefaultTextStyle.merge(
                          style: const TextStyle(fontSize: 10.5, height: 1.25),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: body,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  Theme(
                    data: smallButtons,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 4,
                      children: [
                        for (final button in buttons)
                          SizedBox(height: 23, child: button),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _televisionDetails(Widget details, double bottom) {
    final padded = Padding(
      padding: EdgeInsets.fromLTRB(18, 14, 12, bottom),
      child: details,
    );
    final tap = onTap;
    if (tap == null) return padded;
    return TileFocus(
      builder: (focusNode) =>
          InkWell(focusNode: focusNode, onTap: tap, child: padded),
    );
  }
}

ButtonStyle _cardButton(ColorScheme colors, {bool primary = false}) =>
    FilledButton.styleFrom(
      visualDensity: VisualDensity.compact,
      // 三格卡按钮很窄，字号/图标/内边距都调小，避免「更新」
      // 被右边图标挤到换行挡住。
      padding: const EdgeInsets.symmetric(horizontal: 6),
      textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
      iconSize: 14,
      minimumSize: const Size(0, 0),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      backgroundColor: primary ? colors.primary : Colors.transparent,
      foregroundColor: primary ? colors.onPrimary : colors.onSurfaceVariant,
      side: primary
          ? null
          : BorderSide(color: colors.outlineVariant.withValues(alpha: .55)),
    );

/// 与卸载行右侧图标按钮等宽的隐形占位，让登录按钮和
/// 卸载/更新按钮左右边缘对齐。
class _ButtonRowSpacer extends StatelessWidget {
  const _ButtonRowSpacer();

  @override
  Widget build(BuildContext context) => const IgnorePointer(
    child: Opacity(
      opacity: 0,
      child: IconButton.filledTonal(
        visualDensity: VisualDensity.compact,
        onPressed: null,
        icon: Icon(Icons.ios_share_rounded),
      ),
    ),
  );
}

/// 官方手机列表卡：站源名、版本/限制级标、说明、连接状态、开关和更多。
class _InstalledListCard extends StatelessWidget {
  const _InstalledListCard({
    super.key,
    required this.module,
    this.remark = '',
    required this.update,
    required this.enabled,
    required this.check,
    required this.onToggle,
    required this.onTap,
    required this.onMore,
    this.active = false,
    this.onTest,
    this.onClearCache,
    this.onExport,
  });
  final SourceModule module;
  final String remark;
  final ModuleIndexEntry? update;
  final bool enabled;
  final bool active;
  final SourceCheckResult? check;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onTest;
  final VoidCallback? onClearCache;
  final VoidCallback? onExport;
  final VoidCallback onTap;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = check;
    final title = remark.isEmpty ? module.name : remark;
    final version = module.version.isEmpty ? tr('未标注') : module.version;
    return Material(
      color: active
          ? Color.alphaBlend(
              colors.primary.withValues(alpha: 0.06),
              colors.surfaceContainer,
            )
          : colors.surfaceContainer.withValues(alpha: capsuleAlpha),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(
          color: active
              ? colors.primary.withValues(alpha: 0.55)
              : colors.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: active ? colors.primary : colors.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      title.characters.firstOrNull ?? '?',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: active
                            ? colors.onPrimary
                            : colors.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            _miniBadge(context, 'v$version'),
                            if (active) _activeBadge(context),
                            if (module.adult)
                              Icon(
                                Icons.lock_outline_rounded,
                                size: 13,
                                color: colors.error,
                              ),
                          ],
                        ),
                        if (update case final update?) ...[
                          const SizedBox(height: 3),
                          Text(
                            tr('可更新到 {0}', [update.version]),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (module.error.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  module.error,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.error, fontSize: 13),
                ),
              ],
              if (status != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest.withValues(
                      alpha: .55,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              status.ok
                                  ? '测试通过 · ${status.elapsed}ms${status.count > 0 ? ' · ${status.count}条' : ''}'
                                  : '测试未通过 · ${status.elapsed}ms',
                              key: ValueKey('module-health-${module.id}'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: status.ok
                                    ? colors.primary
                                    : colors.error,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (status.checkedAt != null) ...[
                            const SizedBox(width: 8),
                            Text(
                              _checkTimeText(status.checkedAt!),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (!status.ok && status.error.trim().isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            status.error.trim(),
                            key: ValueKey('module-health-error-${module.id}'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.error,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  const Spacer(),
                  _actionPill(
                    context,
                    key: ValueKey('module-toggle-${module.id}'),
                    label: enabled ? tr('停用') : tr('启用'),
                    onTap: onToggle == null ? null : () => onToggle!(!enabled),
                    primary: !enabled,
                  ),
                  const SizedBox(width: 6),
                  _actionPill(
                    context,
                    key: ValueKey('module-test-${module.id}'),
                    label: tr('测试'),
                    onTap: onTest,
                  ),
                  if (onClearCache != null) ...[
                    const SizedBox(width: 6),
                    _actionPill(
                      context,
                      key: ValueKey('module-clear-cache-${module.id}'),
                      label: tr('清理缓存'),
                      onTap: onClearCache,
                    ),
                  ],
                  if (onExport != null) ...[
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 36,
                      height: 34,
                      child: IconButton.outlined(
                        key: ValueKey('module-export-${module.id}'),
                        tooltip: tr('导出模块'),
                        padding: EdgeInsets.zero,
                        onPressed: onExport,
                        icon: const Icon(Icons.ios_share_rounded, size: 18),
                      ),
                    ),
                  ],
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 36,
                    height: 34,
                    child: IconButton.outlined(
                      key: ValueKey('module-more-${module.id}'),
                      tooltip: tr('更多操作'),
                      padding: EdgeInsets.zero,
                      onPressed: onMore,
                      icon: const Icon(Icons.more_horiz_rounded, size: 18),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _checkTimeText(DateTime time) {
    final local = time.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year}/${two(local.month)}/${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }

  Widget _miniBadge(BuildContext context, String text) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: colors.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _activeBadge(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_rounded, size: 12, color: colors.primary),
          const SizedBox(width: 2),
          Text(
            tr('使用中'),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: colors.primary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionPill(
    BuildContext context, {
    required Key key,
    required String label,
    required VoidCallback? onTap,
    bool primary = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    final textStyle = const TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
    );
    if (primary) {
      return FilledButton(
        key: key,
        onPressed: onTap,
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: const StadiumBorder(),
          textStyle: textStyle,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        child: Text(label),
      );
    }
    return OutlinedButton(
      key: key,
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 34),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        shape: const StadiumBorder(),
        side: BorderSide(color: colors.outlineVariant),
        foregroundColor: colors.onSurface,
        textStyle: textStyle,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      child: Text(label),
    );
  }
}

class _InstalledCard extends StatelessWidget {
  const _InstalledCard({
    super.key,
    required this.module,
    this.remark = '',
    required this.update,
    required this.enabled,
    required this.onToggle,
    required this.admin,
    required this.revision,
    required this.onDetails,
    required this.onUninstall,
    this.check,
    this.onMore,
  });
  final SourceModule module;
  final String remark;
  final ModuleIndexEntry? update;
  final bool enabled;
  final ValueChanged<bool>? onToggle;
  final bool admin;
  final int revision;
  final VoidCallback onDetails;
  final VoidCallback? onUninstall;
  final SourceCheckResult? check;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final television = AppScope.of(context).television;
    final card = _ModuleCard(
      name: remark.isEmpty ? module.name : remark,
      adult: module.adult,
      version: module.version,
      id: module.id,
      body: [
        if (check case final check?)
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: check.ok
                        ? (check.elapsed > 1000 ? Colors.orange : Colors.green)
                        : colors.error,
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    check.ok
                        ? '${sourceHealthLabel(check)} · ${check.elapsed} ms'
                        : sourceHealthLabel(check),
                    key: ValueKey('module-health-${module.id}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: check.ok ? colors.onSurfaceVariant : colors.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (module.error.isNotEmpty)
          Text(module.error, style: TextStyle(color: colors.error))
        else ...[
          if (module.description.isNotEmpty)
            Text(
              module.description,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          if (update case final update?)
            Text(
              tr('可更新到 {0}', [update.version]),
              style: TextStyle(color: colors.primary),
            ),
        ],
      ],
      active: enabled,
      trailing: television
          ? null
          : FocusRing(
              radius: 20,
              child: SizedBox(
                width: 64,
                height: 44,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: AppSwitch(value: enabled, onChanged: onToggle),
                ),
              ),
            ),
      onTap: onDetails,
      leading: [
        if (!television && sourceAccountAvailable(module.id))
          // 登录行右边留出和卸载行图标等宽的占位，两个按钮
          // 左右边缘对齐，不再一个整宽一个靠左错位。
          Row(
            spacing: 6,
            children: [
              Expanded(
                child: SourceAccountButton(
                  key: ValueKey(module.id),
                  source: module.id,
                  sourceName: module.name,
                  admin: admin,
                  revision: revision,
                  style: _cardButton(colors),
                ),
              ),
              const _ButtonRowSpacer(),
            ],
          ),
      ],
      actions: television
          ? const []
          : [
              Row(
                spacing: 6,
                children: [
                  Expanded(
                    child: FocusRing(
                      radius: 20,
                      // 窄到放不下图标+文字时只留文字单行显示。
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final showIcon = constraints.maxWidth >= 62;
                          // 窄到不显示图标时用无图标按钮：tonalIcon
                          // 配 SizedBox.shrink 仍留图标-文字间距，
                          // 文字被顶偏、左边空得多右边空得少。
                          return showIcon
                              ? FilledButton.tonalIcon(
                                  style: _cardButton(colors),
                                  onPressed: onUninstall,
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                  ),
                                  label: Text(
                                    tr('卸载'),
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                )
                              : FilledButton.tonal(
                                  style: _cardButton(colors),
                                  onPressed: onUninstall,
                                  child: Text(
                                    tr('卸载'),
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                );
                        },
                      ),
                    ),
                  ),
                  FocusRing(
                    radius: 20,
                    child: IconButton.filledTonal(
                      key: ValueKey('module-more-${module.id}'),
                      visualDensity: VisualDensity.compact,
                      tooltip: tr('更多操作'),
                      onPressed: onMore,
                      icon: const Icon(Icons.more_horiz_rounded),
                    ),
                  ),
                ],
              ),
            ],
    );
    return television && !enabled ? Opacity(opacity: 0.4, child: card) : card;
  }
}

class _IndexCard extends StatelessWidget {
  const _IndexCard({
    required this.entry,
    required this.records,
    required this.onInstall,
    this.installedVersion,
    this.selecting = false,
    this.selected = false,
    this.onToggleSelect,
  });
  final ModuleIndexEntry entry;
  final String? records;
  final VoidCallback? onInstall;
  final String? installedVersion;
  final bool selecting;
  final bool selected;
  final VoidCallback? onToggleSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final installable = installedVersion == null;
    final hasNewer =
        installedVersion != null &&
        isNewerModuleVersion(entry.version, installedVersion!);
    final card = _ModuleCard(
      name: entry.name,
      adult: entry.adult,
      version: entry.version,
      id: entry.id,
      body: [
        Text(
          entry.owner == 'Mnyyds' ? tr('xiaoguo-app 的自定义模块') : tr('原仓库的模块'),
          style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
        ),
        if (entry.description.isNotEmpty)
          Text(entry.description, maxLines: 3, overflow: TextOverflow.ellipsis),
        if (hasNewer)
          Text(
            tr('可更新到 {0}，请在已安装的「有更新」里全部更新', [entry.version]),
            style: TextStyle(color: colors.primary),
          ),
        if (records != null)
          Text(
            tr('待恢复：{0}', [records]),
            style: TextStyle(color: colors.primary),
          ),
      ],
      actions: [
        FocusRing(
          radius: 20,
          child: FilledButton.tonalIcon(
            style: _cardButton(colors, primary: !installable),
            // 模块更新统一走「已安装 → 有更新 → 全部更新」，这里只负责安装新模块。
            onPressed: installable ? onInstall : null,
            icon: Icon(
              installable
                  ? Icons.download_rounded
                  : Icons.check_circle_outline_rounded,
            ),
            label: Text(installable ? tr('安装') : tr('已安装')),
          ),
        ),
      ],
    );
    if (!selecting) return card;
    return Stack(
      children: [
        card,
        Positioned.fill(
          child: Material(
            color: selected
                ? colors.primary.withValues(alpha: .12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: installable ? onToggleSelect : null,
            ),
          ),
        ),
        Positioned(
          top: 6,
          right: 6,
          child: IgnorePointer(
            child: Icon(
              !installable
                  ? Icons.check_circle_rounded
                  : selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: selected || !installable
                  ? colors.primary
                  : colors.onSurfaceVariant,
              size: 26,
            ),
          ),
        ),
      ],
    );
  }
}

class _ModuleTitle extends StatelessWidget {
  const _ModuleTitle(this.text, {required this.adult});
  final String text;
  final bool adult;

  @override
  Widget build(BuildContext context) {
    if (!adult) return Text(text);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      spacing: 8,
      children: [
        Flexible(child: Text(text)),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: colors.errorContainer,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            tr('限制级'),
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.onErrorContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

List<(String, String, int, bool, bool)> _moduleFacts(
  SourceModule module, {
  required bool install,
}) {
  final version = module.version.isEmpty ? tr('未标注') : module.version;
  final dynamicHosts = module.dynamicHosts;
  return [
    (
      tr('版本'),
      install && module.installed
          ? '${module.previous.isEmpty ? tr('未标注') : module.previous} → $version'
          : version,
      1,
      false,
      false,
    ),
    (tr('标识'), module.id, 1, false, false),
    (tr('内容分级'), module.adult ? tr('限制级') : tr('非限制级'), 1, false, false),
    (
      tr('可访问的域名'),
      module.hosts.isEmpty ? tr('无') : module.hosts.join('\n'),
      1,
      false,
      true,
    ),
    if (dynamicHosts != null)
      (
        tr('动态域名'),
        describeDynamicHostPolicy(module),
        3,
        isDynamicHostWarning(module),
        false,
      ),
    if (!install && dynamicHosts != null)
      (
        tr('当前动态域名'),
        dynamicHosts.active.isEmpty
            ? tr('尚未获取')
            : dynamicHosts.active.join('\n'),
        1,
        false,
        true,
      ),
    (
      tr('提供的功能'),
      [
        tr('目录、详情和播放'),
        for (final name in module.capabilities)
          moduleCapabilityNames[name] ?? name,
      ].join(tr('、')),
      2,
      false,
      false,
    ),
  ];
}

class _ModuleFact extends StatelessWidget {
  const _ModuleFact(this.title, this.body, {this.warning = false});
  final String title;
  final String body;
  final bool warning;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        Text(
          body,
          style: warning
              ? TextStyle(color: Theme.of(context).colorScheme.error)
              : null,
        ),
      ],
    ),
  );
}

class _ModuleDetails extends StatelessWidget {
  const _ModuleDetails({
    required this.module,
    required this.install,
    this.notes = const [],
  });
  final SourceModule module;
  final bool install;
  final List<Widget> notes;

  @override
  Widget build(BuildContext context) {
    final television = AppScope.of(context).television;
    final theme = Theme.of(context);
    final label = theme.textTheme.labelLarge;
    final facts = _moduleFacts(module, install: install);
    final content = SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: television ? 4 : 0,
        children: [
          ...notes,
          if (module.description.isNotEmpty)
            television
                ? _FoldedText(module.description, maxLines: 3)
                : Text(module.description),
          if (television)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Table(
                columnWidths: const {0: IntrinsicColumnWidth()},
                defaultVerticalAlignment: TableCellVerticalAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  for (final (title, body, lines, warning, list) in facts)
                    TableRow(
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 24, bottom: 12),
                          child: Text(title, style: label),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: DefaultTextStyle.merge(
                            style: warning
                                ? TextStyle(color: theme.colorScheme.error)
                                : null,
                            child: _FoldedText(
                              body,
                              maxLines: lines,
                              list: list && body.contains('\n'),
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            )
          else
            for (final (title, body, _, warning, _) in facts)
              _ModuleFact(title, body, warning: warning),
        ],
      ),
    );
    return television ? SizedBox(width: 600, child: content) : content;
  }
}

class _FoldedText extends StatelessWidget {
  const _FoldedText(this.text, {required this.maxLines, this.list = false});
  final String text;
  final int maxLines;
  final bool list;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final items = list ? text.split('\n') : [text];
      final shown = items.first;
      final suffix = items.length > 1 ? ' +${items.length - 1}' : null;
      final painter = TextPainter(
        text: TextSpan(text: shown, style: DefaultTextStyle.of(context).style),
        maxLines: maxLines,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: constraints.maxWidth);
      final folded = suffix != null || painter.didExceedMaxLines;
      painter.dispose();
      final label = Text(
        shown,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      );
      final content = suffix == null
          ? label
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: label),
                Text(suffix),
              ],
            );
      if (!folded) return content;
      return FocusRing(
        radius: 8,
        scale: 1,
        child: InkWell(
          focusColor: Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => _FullTextDialog(text),
          ),
          child: content,
        ),
      );
    },
  );
}

class _FullTextDialog extends StatefulWidget {
  const _FullTextDialog(this.text);
  final String text;

  @override
  State<_FullTextDialog> createState() => _FullTextDialogState();
}

class _FullTextDialogState extends State<_FullTextDialog> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(KeyEvent event) {
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -120.0,
      LogicalKeyboardKey.arrowDown => 120.0,
      _ => null,
    };
    if (event is KeyUpEvent || step == null || !_scroll.hasClients) {
      return KeyEventResult.ignored;
    }
    final position = _scroll.position;
    _scroll.animateTo(
      (position.pixels + step).clamp(0, position.maxScrollExtent),
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    content: SizedBox(
      width: 600,
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, event) => _onKey(event),
        child: SingleChildScrollView(
          controller: _scroll,
          child: Text(widget.text),
        ),
      ),
    ),
  );
}

class _LocalModulesDialog extends StatefulWidget {
  const _LocalModulesDialog({required this.modules, required this.failures});
  final List<SourceModule> modules;
  final List<String> failures;

  @override
  State<_LocalModulesDialog> createState() => _LocalModulesDialogState();
}

class _LocalModulesDialogState extends State<_LocalModulesDialog> {
  // 默认全选，取消勾选的就是不安装的。
  late final _selected = {for (final module in widget.modules) module.id};

  List<SourceModule> get _chosen => [
    for (final module in widget.modules)
      if (_selected.contains(module.id)) module,
  ];

  Widget _row(SourceModule module, ColorScheme colors, {bool bold = false}) {
    final checked = _selected.contains(module.id);
    return Row(
      spacing: 4,
      children: [
        Checkbox(
          value: checked,
          visualDensity: VisualDensity.compact,
          onChanged: (value) => setState(() {
            if (value == true) {
              _selected.add(module.id);
            } else {
              _selected.remove(module.id);
            }
          }),
        ),
        Expanded(
          child: InkWell(
            onTap: () => setState(() {
              if (checked) {
                _selected.remove(module.id);
              } else {
                _selected.add(module.id);
              }
            }),
            child: Text(
              '${module.name} · ${module.version}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: bold ? FontWeight.w700 : null,
                color: checked ? null : colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
        if (module.installed) Text(tr('更新')),
        if (module.adult)
          Text(tr('限制级'), style: TextStyle(color: colors.error)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final modules = widget.modules;
    final failures = widget.failures;
    final adult = _chosen.where((module) => module.adult).length;
    return AlertDialog(
      title: Text(tr('安装 {0} 个站源？', [_selected.length])),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Text(tr('勾选的会逐个安装并启用，取消勾选的不安装。')),
            Row(
              spacing: 8,
              children: [
                Text(tr('已选 {0}/{1}', [_selected.length, modules.length])),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(
                    () => _selected.addAll(modules.map((m) => m.id)),
                  ),
                  child: Text(tr('全选')),
                ),
                TextButton(
                  onPressed: () => setState(_selected.clear),
                  child: Text(tr('全不选')),
                ),
              ],
            ),
            // 大批量（几百个）只列名称一行一个，不铺每个的域名，
            // 否则确认框长到没法看；少量时保持域名明细。
            if (modules.length > 20)
              for (final module in modules) _row(module, colors)
            else
              for (final module in modules) ...[
                _row(module, colors, bold: true),
                Text(
                  module.hosts.isEmpty ? tr('无') : module.hosts.join('\n'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (describeDynamicHostPolicy(module) case final policy
                    when policy.isNotEmpty)
                  Text(policy, style: TextStyle(color: colors.error)),
              ],
            if (adult > 0)
              Text(
                tr('包含 {0} 个限制级站源。', [adult]),
                style: TextStyle(color: colors.error),
              ),
            if (failures.isNotEmpty)
              Text(
                tr('{0} 个失败：{1}', [
                  failures.length,
                  [
                    ...failures.take(20),
                    if (failures.length > 20) tr('…等 {0} 个', [failures.length]),
                  ].join(tr('；')),
                ]),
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
              _selected.length == modules.length
                  ? tr('全部安装')
                  : tr('安装所选 {0} 个', [_selected.length]),
            ),
          ),
        ),
      ],
    );
  }
}

class _ModuleDialog extends StatelessWidget {
  const _ModuleDialog({required this.module, required this.install});
  final SourceModule module;
  final bool install;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      !install
          ? module.name
          : module.installed
          ? tr('更新 {0}？', [module.name])
          : tr('安装 {0}？', [module.name]),
    ),
    content: _ModuleDetails(module: module, install: install),
    actions: [
      if (install) ...[
        FocusRing(
          radius: 20,
          child: TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
        ),
        FocusRing(
          radius: 20,
          child: FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(module.installed ? tr('更新') : tr('安装')),
          ),
        ),
      ] else ...[
        FocusRing(
          radius: 20,
          child: TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: Text(tr('关闭')),
          ),
        ),
      ],
    ],
  );
}

class _ModuleMenu extends StatelessWidget {
  const _ModuleMenu({
    required this.module,
    required this.update,
    required this.enabled,
    required this.onToggle,
    required this.admin,
    required this.onClearCache,
    required this.onUninstall,
  });
  final SourceModule module;
  final ModuleIndexEntry? update;
  final bool enabled;
  final ValueChanged<bool>? onToggle;
  final bool admin;
  final VoidCallback? onClearCache;
  final VoidCallback? onUninstall;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final toggle = onToggle;
    return AlertDialog(
      title: Text(module.name),
      content: _ModuleDetails(
        module: module,
        install: false,
        notes: [
          if (module.error.isNotEmpty)
            Text(module.error, style: TextStyle(color: colors.error)),
          if (update case final update?)
            Text(
              tr('可更新到 {0}', [update.version]),
              style: TextStyle(color: colors.primary),
            ),
        ],
      ),
      actions: [
        if (sourceAccountAvailable(module.id))
          SourceAccountButton(
            source: module.id,
            sourceName: module.name,
            admin: admin,
          ),
        if (onClearCache case final clear?)
          FocusRing(
            radius: 20,
            child: FilledButton.tonalIcon(
              onPressed: clear,
              icon: const Icon(Icons.cleaning_services_outlined),
              label: Text(tr('清理缓存')),
            ),
          ),
        FocusRing(
          radius: 20,
          child: FilledButton.tonalIcon(
            autofocus: toggle == null,
            onPressed: onUninstall,
            icon: const Icon(Icons.delete_outline_rounded),
            label: Text(tr('卸载')),
          ),
        ),
        FocusRing(
          radius: 20,
          child: FilledButton.tonalIcon(
            autofocus: true,
            onPressed: toggle == null ? null : () => toggle(!enabled),
            icon: Icon(
              enabled
                  ? Icons.block_rounded
                  : Icons.check_circle_outline_rounded,
            ),
            label: Text(enabled ? tr('禁用') : tr('启用')),
          ),
        ),
      ],
    );
  }
}

class _GroupNameDialog extends StatefulWidget {
  const _GroupNameDialog({required this.initial});
  final String initial;

  @override
  State<_GroupNameDialog> createState() => _GroupNameDialogState();
}

class _GroupNameDialogState extends State<_GroupNameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('新建分组')),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: 24,
      decoration: InputDecoration(hintText: tr('输入分组名称')),
      onSubmitted: (value) => Navigator.pop(context, value.trim()),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
      FilledButton(
        key: const ValueKey('module-group-save'),
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: Text(tr('保存')),
      ),
    ],
  );
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(24),
    child: Center(child: CircularProgressIndicator()),
  );
}

/// 列表项间距标记：[_ModulesPageState._list] 的 separator
/// 按此值取与下一项的间距，自身不改变子级布局。
class _Spaced extends StatelessWidget {
  const _Spaced(this.spacing, this.child);
  final double spacing;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        height: 1.6,
      ),
    ),
  );
}

/// 打开「站点验证」窗口（已安装源菜单、切换视频源弹窗的盾牌按钮共用）。
Future<void> showSourceVerifyDialog(
  BuildContext context, {
  required AppRepository repository,
  required LocalStore store,
  required SourceSite site,
  required String title,
}) => showDialog<void>(
  context: context,
  builder: (_) => SourceVerifyDialog(
    repository: repository,
    store: store,
    site: site,
    title: title,
  ),
);

/// 站点验证：检查站点连通（目录探测）与账号 / 登录态；不自动删源、不改设置。
class SourceVerifyDialog extends StatefulWidget {
  const SourceVerifyDialog({
    super.key,
    required this.repository,
    required this.store,
    required this.site,
    required this.title,
  });
  final AppRepository repository;
  final LocalStore store;
  final SourceSite site;
  final String title;

  @override
  State<SourceVerifyDialog> createState() => SourceVerifyDialogState();
}

class SourceVerifyDialogState extends State<SourceVerifyDialog> {
  bool _running = true;
  SourceCheckResult? _probe;
  SourceAccount? _account;
  String _accountError = '';
  final _cookieInput = TextEditingController();
  String _cookieMessage = '';
  bool _webLoginBusy = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void dispose() {
    _cookieInput.dispose();
    super.dispose();
  }

  Future<void> _clearCookie() async {
    await widget.store.removeSiteCookie(widget.site.id);
    if (mounted) setState(() => _cookieMessage = '已清除站点 Cookie');
  }

  Future<void> _browserLogin() async {
    if (_webLoginBusy) return;
    setState(() => _webLoginBusy = true);
    try {
      SourceAccount? config = _account;
      if (config == null) {
        try {
          config = await widget.repository.sourceAccount(widget.site.id);
        } catch (_) {}
      }
      if (!mounted) return;
      final url = config?.webLoginUrl ?? '';
      if (!sourceSupportsWebLogin(widget.site.id, webLoginUrl: url)) {
        setState(() => _cookieMessage = '该站源没有网页登录地址；请用站源账号密码登录');
        return;
      }
      final account = await Navigator.of(context).push<SourceAccount>(
        MaterialPageRoute(
          builder: (_) => SourceWebLoginPage(
            repository: widget.repository,
            source: widget.site.id,
            sourceName: widget.title,
            webLoginUrl: url,
            onCookieSaved: (cookie) async {
              await widget.store.setSiteCookie(widget.site.id, cookie);
            },
          ),
        ),
      );
      if (!mounted) return;
      if (account != null && account.loggedIn) {
        setState(() => _cookieMessage = '网页登录完成，Cookie 已保存');
      }
      await _run();
    } finally {
      if (mounted) setState(() => _webLoginBusy = false);
    }
  }

  Future<void> _pasteCookie() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.isEmpty || !mounted) return;
    _cookieInput.text = text;
    setState(() => _cookieMessage = '已粘贴，点「导入 Cookie」保存');
  }

  Future<void> _importCookie() async {
    final value = _cookieInput.text.trim();
    if (value.isEmpty) {
      setState(() => _cookieMessage = '请先粘贴 Cookie 内容');
      return;
    }
    try {
      await widget.store.setSiteCookie(widget.site.id, value);
      if (!mounted) return;
      _cookieInput.clear();
      setState(() => _cookieMessage = '站点 Cookie 已保存');
    } catch (error) {
      if (mounted) setState(() => _cookieMessage = '$error');
    }
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _probe = null;
      _account = null;
      _accountError = '';
    });
    final probe = await probeSource(widget.repository, widget.site);
    if (!mounted) return;
    setState(() => _probe = probe);
    if (widget.site.account) {
      try {
        final account = await widget.repository.sourceAccount(widget.site.id);
        if (!mounted) return;
        setState(() => _account = account);
      } catch (error) {
        if (!mounted) return;
        setState(() => _accountError = '$error');
      }
    }
    if (mounted) setState(() => _running = false);
  }

  Widget _row(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String text,
    String detail = '',
  }) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (detail.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      detail.trim(),
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cookieSection(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hasCookie = widget.store.siteCookies.containsKey(widget.site.id);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            hasCookie ? tr('已保存站点 Cookie') : tr('尚未保存站点 Cookie'),
            key: const ValueKey('module-verify-cookie-state'),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  key: const ValueKey('module-verify-run'),
                  onPressed: _webLoginBusy ? null : _browserLogin,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 42),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text(tr('浏览器登录 / 验证'), maxLines: 1),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: const ValueKey('module-verify-clear-cookie'),
                onPressed: hasCookie ? _clearCookie : null,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 42),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: Text(tr('清除全部')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _cookieImportSection(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('手动导入 Cookie'),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              OutlinedButton(
                key: const ValueKey('module-verify-paste'),
                onPressed: _pasteCookie,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: Text(tr('粘贴')),
              ),
            ],
          ),
          const SizedBox(height: 6),
          TextField(
            key: const ValueKey('module-verify-cookie-field'),
            controller: _cookieInput,
            minLines: 3,
            maxLines: 5,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              hintText: tr(
                '粘贴 key=value;、Cookie JSON 数组或 Netscape cookies.txt',
              ),
              filled: true,
              fillColor: colors.surfaceContainerLow,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (_cookieMessage.isNotEmpty)
                Expanded(
                  child: Text(
                    _cookieMessage,
                    key: const ValueKey('module-verify-cookie-message'),
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                )
              else
                const Spacer(),
              FilledButton.tonal(
                key: const ValueKey('module-verify-import'),
                onPressed: _importCookie,
                child: Text(tr('导入 Cookie')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final probe = _probe;
    final account = _account;
    final name = account?.name.trim() ?? '';
    final rows = <Widget>[];
    if (probe == null) {
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Text(tr('正在验证站点…')),
            ],
          ),
        ),
      );
    } else {
      rows.add(
        _row(
          context,
          icon: probe.ok
              ? Icons.check_circle_rounded
              : Icons.error_outline_rounded,
          color: probe.ok ? colors.primary : colors.error,
          text: probe.ok
              ? tr('站点：可访问（{0} ms）', [probe.elapsed])
              : tr('站点：无法访问'),
          detail: probe.ok ? '' : probe.error,
        ),
      );
    }
    if (!widget.site.account) {
      rows.add(
        _row(
          context,
          icon: Icons.info_outline_rounded,
          color: colors.onSurfaceVariant,
          text: tr('登录态：该站源不支持账号登录'),
        ),
      );
    } else if (account != null) {
      rows.add(
        _row(
          context,
          icon: account.loggedIn
              ? Icons.verified_user_rounded
              : Icons.person_off_outlined,
          color: account.loggedIn ? colors.primary : colors.onSurfaceVariant,
          text: account.loggedIn
              ? (name.isEmpty ? tr('登录态：已登录') : tr('登录态：已登录（{0}）', [name]))
              : tr('登录态：未登录'),
          detail: account.loggedIn ? account.hint : '',
        ),
      );
    } else if (_accountError.isNotEmpty) {
      rows.add(
        _row(
          context,
          icon: Icons.error_outline_rounded,
          color: colors.error,
          text: tr('登录态：检查失败'),
          detail: _accountError,
        ),
      );
    } else if (!_running) {
      rows.add(
        _row(
          context,
          icon: Icons.info_outline_rounded,
          color: colors.onSurfaceVariant,
          text: tr('登录态：未能读取'),
        ),
      );
    }
    return AlertDialog(
      title: Text('${widget.title} · 站点验证'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _cookieSection(context),
            const SizedBox(height: 10),
            _cookieImportSection(context),
            const SizedBox(height: 14),
            ...rows,
            Text(
              tr('只做检查，不会自动删源或改动任何设置。'),
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('module-verify-close'),
          onPressed: () => Navigator.pop(context),
          child: Text(tr('关闭')),
        ),
        FilledButton(
          key: const ValueKey('module-verify-rerun'),
          onPressed: _running ? null : _run,
          child: Text(tr('重新验证')),
        ),
      ],
    );
  }
}

class _RemarkDialog extends StatefulWidget {
  const _RemarkDialog({required this.initial, required this.hint});
  final String initial;
  final String hint;

  @override
  State<_RemarkDialog> createState() => _RemarkDialogState();
}

class _RemarkDialogState extends State<_RemarkDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('编辑备注名')),
    content: TextField(
      key: const ValueKey('module-remark-field'),
      controller: _controller,
      autofocus: true,
      maxLength: 24,
      decoration: InputDecoration(
        hintText: widget.hint,
        helperText: tr('只是本机显示名，不改模块名；留空保存即清除'),
      ),
      onSubmitted: (value) => Navigator.pop(context, value.trim()),
    ),
    actions: [
      TextButton(
        autofocus: true,
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
      FilledButton(
        key: const ValueKey('module-remark-save'),
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: Text(tr('保存')),
      ),
    ],
  );
}

class _GroupManagerSheet extends StatefulWidget {
  const _GroupManagerSheet({required this.store});
  final LocalStore store;

  @override
  State<_GroupManagerSheet> createState() => _GroupManagerSheetState();
}

class _GroupManagerSheetState extends State<_GroupManagerSheet> {
  bool _busy = false;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _create() async {
    if (_busy) return;
    final typed = await showDialog<String>(
      context: context,
      builder: (_) => const _GroupNameDialog(initial: ''),
    );
    if (typed == null || !mounted) return;
    final name = typed.trim();
    if (name.isEmpty) return;
    final names = widget.store.moduleGroupNames;
    if (names.contains(name)) {
      _snack(tr('已经有叫这个名字的分组了'));
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.store.setModuleGroupNames([...names, name]);
      if (mounted) setState(() {});
    } catch (failure) {
      _snack('$failure');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rename(String oldName) async {
    if (_busy) return;
    final typed = await showDialog<String>(
      context: context,
      builder: (_) => _GroupNameDialog(initial: oldName),
    );
    if (typed == null) return;
    final name = typed.trim();
    if (name.isEmpty || name == oldName || !mounted) return;
    if (widget.store.moduleGroupNames.contains(name)) {
      _snack(tr('已经有叫这个名字的分组了'));
      return;
    }
    setState(() => _busy = true);
    try {
      final names = widget.store.moduleGroupNames;
      await widget.store.setModuleGroupNames([
        for (final n in names)
          if (n == oldName) name else n,
      ]);
      final targets = [
        for (final entry in widget.store.moduleGroupOverrides.entries)
          if (entry.value == oldName) entry.key,
      ];
      for (final id in targets) {
        await widget.store.setModuleGroupOverride(id, name);
      }
      if (mounted) setState(() {});
    } catch (failure) {
      _snack('$failure');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(String name) async {
    if (_busy) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('删除分组「{0}」？', [name])),
        content: Text(tr('组里的站源会回到默认分组，不会卸载，也不删追剧 / 历史 / 下载数据。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            key: const ValueKey('group-delete-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('删除')),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final names = widget.store.moduleGroupNames;
      await widget.store.setModuleGroupNames([
        for (final n in names)
          if (n != name) n,
      ]);
      final targets = [
        for (final entry in widget.store.moduleGroupOverrides.entries)
          if (entry.value == name) entry.key,
      ];
      for (final id in targets) {
        await widget.store.setModuleGroupOverride(id, '');
      }
      if (mounted) setState(() {});
    } catch (failure) {
      _snack('$failure');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final overrides = widget.store.moduleGroupOverrides;
    final counts = <String, int>{};
    for (final name in overrides.values) {
      counts[name] = (counts[name] ?? 0) + 1;
    }
    final names = widget.store.moduleGroupNames;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  key: const ValueKey('group-manager-close'),
                  tooltip: tr('返回'),
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(
                    Icons.arrow_back_ios_new_rounded,
                    size: 20,
                    color: colors.onSurface,
                  ),
                ),
                Text(
                  tr('管理分组'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                IconButton(
                  key: const ValueKey('group-manager-x'),
                  tooltip: tr('关闭'),
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 22,
                    color: colors.onSurface,
                  ),
                ),
              ],
            ),
            Divider(height: 1, color: colors.outlineVariant),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                key: const ValueKey('group-new-button'),
                onPressed: _busy ? null : _create,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  shape: const StadiumBorder(),
                  side: BorderSide(color: colors.outlineVariant),
                  foregroundColor: colors.onSurface,
                  textStyle: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: Text(tr('新建分组')),
              ),
            ),
            const SizedBox(height: 8),
            if (names.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 14,
                  horizontal: 8,
                ),
                child: Text(
                  tr('还没有自定义分组，点「新建分组」创建一个。'),
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            else
              for (final name in names)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Material(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(18),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            '${counts[name] ?? 0}',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          TextButton(
                            key: ValueKey('group-rename-$name'),
                            onPressed: _busy ? null : () => _rename(name),
                            child: Text(tr('重命名')),
                          ),
                          TextButton(
                            key: ValueKey('group-delete-$name'),
                            onPressed: _busy ? null : () => _delete(name),
                            child: Text(tr('删除')),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
