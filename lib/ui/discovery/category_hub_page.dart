import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../explore/category_detail_page.dart';
import '../explore/source_actions.dart';
import '../shell/app_shell.dart';
import '../widgets/status_view.dart';
import 'author_directory_page.dart';
import 'discovery_feed_page.dart';
import 'discovery_widgets.dart';
import 'tag_directory_page.dart';

/// 通用「分类」页（2026-12-30 HGhubX 风格）：标题 + 分类数 + 切换站源 +
/// 标签/作者入口（仅模块声明对应能力时显示）+ 全部分类网格。
class CategoryHubPage extends StatefulWidget {
  const CategoryHubPage({
    super.key,
    required this.repository,
    required this.store,
    required this.source,
  });
  final AppRepository repository;
  final LocalStore store;
  final SourceSite source;

  @override
  State<CategoryHubPage> createState() => _CategoryHubPageState();
}

class _CategoryHubPageState extends State<CategoryHubPage> {
  late SourceSite _source = widget.source;
  List<CatalogCategory>? _categories;
  String _error = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _source = _resolveSource(widget.source.id) ?? widget.source;
    unawaited(_load());
  }

  SourceSite? _resolveSource(String id) {
    for (final item in widget.store.sources) {
      if (item.id == id) return item;
    }
    return null;
  }

  Future<void> _load({bool force = false}) async {
    final sourceId = _source.id;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final items = await widget.repository.categories(sourceId, force: force);
      if (!mounted || _source.id != sourceId) return;
      setState(() {
        _categories = items;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || _source.id != sourceId) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _switchSource() async {
    await pickSource(context, widget.store);
    if (!mounted) return;
    final next = _resolveSource(widget.store.source);
    if (next == null || next.id == _source.id) return;
    setState(() {
      _source = next;
      _categories = null;
    });
    await _load();
  }

  void _openCategory(CatalogCategory category) {
    if (category.sorts.isNotEmpty) {
      unawaited(
        openPage<void>(
          context,
          (_) => CategoryDetailPage(
            repository: widget.repository,
            store: widget.store,
            source: _source,
            category: category,
          ),
        ),
      );
      return;
    }
    final source = _source;
    unawaited(
      openPage<void>(
        context,
        (_) => DiscoveryFeedPage(
          repository: widget.repository,
          store: widget.store,
          source: source,
          title: category.name,
          subtitle: tr('分类'),
          load: (page, force) => widget.repository.catalog(
            source.id,
            page: page,
            category: category.id,
            force: force,
          ),
        ),
      ),
    );
  }

  void _openTags() {
    unawaited(
      openPage<void>(
        context,
        (_) => TagDirectoryPage(
          repository: widget.repository,
          store: widget.store,
          source: _source,
        ),
      ),
    );
  }

  void _openAuthors() {
    unawaited(
      openPage<void>(
        context,
        (_) => AuthorDirectoryPage(
          repository: widget.repository,
          store: widget.store,
          source: _source,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _categories ?? const <CatalogCategory>[];
    final subtitle = _categories == null ? '' : tr('{0} 个分类', [items.length]);
    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            HubHeader(
              title: tr('分类'),
              subtitle: subtitle,
              actions: [
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: HubPill(
                    label: _source.name,
                    icon: Icons.layers_outlined,
                    trailing: const Icon(Icons.expand_more_rounded, size: 18),
                    onTap: _switchSource,
                    selected: true,
                  ),
                ),
              ],
            ),
            Expanded(child: _body(items)),
          ],
        ),
      ),
    );
  }

  Widget _body(List<CatalogCategory> items) {
    if (_loading && _categories == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error.isNotEmpty && _categories == null) {
      return StatusView(
        title: tr('分类加载失败'),
        message: _error,
        icon: Icons.cloud_off_rounded,
        action: tr('重试'),
        onAction: () => _load(force: true),
      );
    }
    final pad = 16 + MediaQuery.paddingOf(context).bottom;
    return RefreshIndicator(
      onRefresh: () => _load(force: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + pad),
        children: [
          if (_source.tags || _source.authors) ...[
            Row(
              children: [
                if (_source.tags)
                  Expanded(
                    child: _HubEntryButton(
                      label: tr('标签'),
                      icon: Icons.sell_outlined,
                      onTap: _openTags,
                    ),
                  ),
                if (_source.tags && _source.authors) const SizedBox(width: 10),
                if (_source.authors)
                  Expanded(
                    child: _HubEntryButton(
                      label: tr('作者'),
                      icon: Icons.person_outline_rounded,
                      onTap: _openAuthors,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 18),
          ],
          HubSectionTitle(title: tr('全部分类')),
          const SizedBox(height: 12),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Text(tr('这个站源还没有分类')),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final category in items)
                  HubPill(
                    label: category.name,
                    onTap: () => _openCategory(category),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _HubEntryButton extends StatelessWidget {
  const _HubEntryButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: colors.primaryContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: colors.primary),
              ),
              const SizedBox(width: 10),
              Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }
}
