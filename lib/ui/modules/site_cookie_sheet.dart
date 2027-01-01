import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../local_store.dart';
import '../../source_modules.dart';

/// 站点 Cookie 管理（2026-12-31）：视频源页「站点 Cookie」按钮打开。
/// 本地保存；列表脱敏显示；可添加 / 编辑 / 删除。Cookie 不参与备份导出。
Future<void> showSiteCookieSheet(
  BuildContext context,
  LocalStore store,
  List<SourceModule> modules,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Colors.transparent,
  builder: (_) => _SiteCookieSheet(store: store, modules: modules),
);

class _SiteCookieSheet extends StatelessWidget {
  const _SiteCookieSheet({required this.store, required this.modules});
  final LocalStore store;
  final List<SourceModule> modules;

  List<String> get _moduleIds {
    final ids = <String>[];
    for (final module in modules) {
      if (!ids.contains(module.id)) ids.add(module.id);
    }
    for (final id in store.siteCookies.keys) {
      if (!ids.contains(id)) ids.add(id);
    }
    return ids;
  }

  String _name(String id) => store.sourceLabel(id);

  static String _mask(String value) {
    final parts = value.split(';');
    final masked = <String>[];
    for (final raw in parts) {
      final part = raw.trim();
      if (part.isEmpty) continue;
      final eq = part.indexOf('=');
      if (eq <= 0) {
        masked.add('••••');
      } else {
        masked.add('${part.substring(0, eq).trim()}=••••');
      }
    }
    return masked.isEmpty ? '••••' : masked.join('; ');
  }

  static String _time(int ms) {
    if (ms <= 0) return '';
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}/${two(t.month)}/${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  Future<void> _edit(BuildContext context, {String? sourceId}) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _CookieEditorDialog(
        store: store,
        moduleIds: _moduleIds,
        initialSource: sourceId,
      ),
    );
  }

  Future<void> _delete(BuildContext context, String sourceId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('删除站点 Cookie？')),
        content: Text(
          tr('删除「{0}」的 Cookie 后，该站源的网页登录状态可能需要重新登录。', [_name(sourceId)]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            key: const ValueKey('cookie-delete-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('删除')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await store.removeSiteCookie(sourceId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.86,
      ),
      child: Material(
        key: const ValueKey('site-cookie-sheet'),
        color: Colors.transparent,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        clipBehavior: Clip.antiAlias,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface,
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
          child: ListenableBuilder(
            listenable: store,
            builder: (context, _) {
              final cookies = store.siteCookies;
              final ids = cookies.keys.toList()
                ..sort((a, b) => _name(a).compareTo(_name(b)));
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.outlineVariant,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 8, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr('站点 Cookie'),
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                              color: colors.onSurface,
                            ),
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('cookie-sheet-close'),
                          tooltip: tr('关闭'),
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 15,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            tr(
                              'Cookie 只保存在这台手机的本地设置里；不写日志，不参与备份导出。列表里只显示脱敏后的名称。',
                            ),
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
                  const Divider(height: 1),
                  if (ids.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
                      child: Text(
                        tr('还没有保存过站点 Cookie。\n点下面的「添加 Cookie」，粘贴某个站源的 Cookie。'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.6,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                        itemCount: ids.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final id = ids[index];
                          final cookie = cookies[id]!;
                          return Container(
                            key: ValueKey('cookie-row-$id'),
                            padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _name(id),
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: colors.onSurface,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        _mask(cookie.value),
                                        key: ValueKey('cookie-mask-$id'),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontFamily: 'monospace',
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                      if (_time(
                                        cookie.updatedAt,
                                      ).isNotEmpty) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          tr('更新于 {0}', [
                                            _time(cookie.updatedAt),
                                          ]),
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                TextButton(
                                  key: ValueKey('cookie-edit-$id'),
                                  onPressed: () => _edit(context, sourceId: id),
                                  child: Text(tr('编辑')),
                                ),
                                TextButton(
                                  key: ValueKey('cookie-delete-$id'),
                                  onPressed: () => _delete(context, id),
                                  style: TextButton.styleFrom(
                                    foregroundColor: colors.error,
                                  ),
                                  child: Text(tr('删除')),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        key: const ValueKey('cookie-add-button'),
                        onPressed: () => _edit(context),
                        icon: const Icon(Icons.add_rounded),
                        label: Text(tr('添加 Cookie')),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _CookieEditorDialog extends StatefulWidget {
  const _CookieEditorDialog({
    required this.store,
    required this.moduleIds,
    this.initialSource,
  });
  final LocalStore store;
  final List<String> moduleIds;
  final String? initialSource;

  @override
  State<_CookieEditorDialog> createState() => _CookieEditorDialogState();
}

class _CookieEditorDialogState extends State<_CookieEditorDialog> {
  late final TextEditingController _text;
  String _source = '';
  String _error = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(
      text: widget.initialSource == null
          ? ''
          : widget.store.siteCookies[widget.initialSource!]?.value ?? '',
    );
    _source =
        widget.initialSource ??
        (widget.moduleIds.isNotEmpty ? widget.moduleIds.first : '');
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    if (_source.isEmpty) {
      setState(() => _error = tr('请选择站源'));
      return;
    }
    if (_text.text.trim().isEmpty) {
      setState(() => _error = tr('请粘贴 Cookie 内容'));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await widget.store.setSiteCookie(_source, _text.text);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(tr('站点 Cookie')),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('选择站源'),
                style: TextStyle(
                  fontSize: 12.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              InputDecorator(
                decoration: const InputDecoration(
                  contentPadding: EdgeInsets.symmetric(horizontal: 12),
                  border: OutlineInputBorder(),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    key: const ValueKey('cookie-source-picker'),
                    value: widget.moduleIds.contains(_source) ? _source : null,
                    isExpanded: true,
                    hint: Text(tr('请选择站源')),
                    items: [
                      for (final id in widget.moduleIds)
                        DropdownMenuItem(
                          value: id,
                          child: Text(
                            widget.store.sourceLabel(id),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _source = value);
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                tr('Cookie 内容'),
                style: TextStyle(
                  fontSize: 12.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              TextField(
                key: const ValueKey('cookie-text-field'),
                controller: _text,
                minLines: 3,
                maxLines: 6,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  hintText: 'name=value; name2=value2',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                tr('Cookie 可能等同于登录凭据；请只保存自己账号的 Cookie，不要发给别人。'),
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.4,
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _error,
                  key: const ValueKey('cookie-editor-error'),
                  style: TextStyle(fontSize: 12.5, color: colors.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('cookie-cancel'),
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        FilledButton(
          key: const ValueKey('cookie-save'),
          onPressed: _busy ? null : _save,
          child: Text(tr('保存')),
        ),
      ],
    );
  }
}
