import 'catalog_sort.dart';
import 'models.dart';
import 'source_modules.dart';

enum ModuleFilter { all, updates, enabled, disabled, abnormal }

bool moduleIsAbnormal(SourceModule module) =>
    module.error.isNotEmpty || !SourceSite.isKnown(module.id);

bool moduleMatchesSearch(SourceModule module, String query) {
  final term = query.trim();
  if (term.isEmpty) return true;
  return matchesTitle('${module.name} ${module.id}', term);
}

bool moduleMatchesFilter(
  SourceModule module,
  ModuleFilter filter, {
  required bool enabled,
  required bool hasUpdate,
}) => switch (filter) {
  ModuleFilter.all => true,
  ModuleFilter.updates => hasUpdate,
  ModuleFilter.enabled => enabled && !moduleIsAbnormal(module),
  ModuleFilter.disabled => !enabled && !moduleIsAbnormal(module),
  ModuleFilter.abnormal => moduleIsAbnormal(module),
};

Map<ModuleFilter, int> moduleFilterCounts(
  List<SourceModule> modules, {
  required bool Function(SourceModule module) enabledOf,
  required bool Function(SourceModule module) hasUpdate,
}) => {
  for (final filter in ModuleFilter.values)
    filter: modules
        .where(
          (module) => moduleMatchesFilter(
            module,
            filter,
            enabled: enabledOf(module),
            hasUpdate: hasUpdate(module),
          ),
        )
        .length,
};

/// 已装模块的指纹：合并页的本地操作结果后用来避免两个对象实例造成重复。
String moduleBrowserKey(SourceModule module) =>
    '${module.id}|${module.version}';
