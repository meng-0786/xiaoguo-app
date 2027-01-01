import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app_language.dart';
import '../../module_subscriptions.dart';
import '../widgets/app_switch.dart';

Future<bool> showModuleSubscriptionManager(
  BuildContext context,
  SharedPreferences preferences,
) async {
  final changed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => _SubscriptionManager(preferences: preferences),
  );
  return changed == true;
}

class _SubscriptionManager extends StatefulWidget {
  const _SubscriptionManager({required this.preferences});
  final SharedPreferences preferences;
  @override
  State<_SubscriptionManager> createState() => _SubscriptionManagerState();
}

class _SubscriptionManagerState extends State<_SubscriptionManager> {
  late List<ModuleSubscription> _items = loadModuleSubscriptions(
    widget.preferences,
  );
  bool _changed = false;

  Future<void> _persist(List<ModuleSubscription> items) async {
    setState(() {
      _items = items;
      _changed = true;
    });
    await saveModuleSubscriptions(widget.preferences, items);
  }

  Future<void> _add([ModuleSubscription? initial]) async {
    final initialToken = initial == null
        ? ''
        : await loadModuleSubscriptionToken(initial.id);
    if (!mounted) return;
    final saved = await showDialog<ModuleSubscription>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: _SubscriptionEditor(
          initial: initial,
          existing: _items,
          initialToken: initialToken,
        ),
      ),
    );
    if (saved == null || !mounted) return;
    final next = [..._items];
    final index = next.indexWhere((item) => item.id == saved.id);
    if (index >= 0) {
      next[index] = saved;
    } else {
      next.add(saved);
    }
    await _persist(next);
  }

  Future<void> _toggle(ModuleSubscription item, bool enabled) => _persist([
    for (final value in _items)
      if (value.id == item.id) value.copyWith(enabled: enabled) else value,
  ]);

  Future<void> _delete(ModuleSubscription item) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('删除订阅源？')),
        content: Text(tr('将删除“{0}”。已安装的模块不会卸载。', [item.name])),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('删除')),
          ),
        ],
      ),
    );
    if (accepted == true) {
      await _persist([
        for (final value in _items)
          if (value.id != item.id) value,
      ]);
      try {
        await deleteModuleSubscriptionToken(item.id);
      } catch (_) {
        // 订阅源已删除；安全存储暂不可用时下次保存同名 id 也会覆盖旧值。
      }
    }
  }

  Future<void> _edit(ModuleSubscription item) => _add(item);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: colors.onSurfaceVariant.withValues(alpha: .45),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 10, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tr('管理订阅源'),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton.icon(
                  key: const ValueKey('module-subscription-add'),
                  onPressed: () => _add(),
                  icon: const Icon(Icons.add_rounded),
                  label: Text(tr('新增订阅源')),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context, _changed),
                  icon: const Icon(Icons.close_rounded),
                  tooltip: tr('关闭'),
                ),
              ],
            ),
          ),
          if (_items.isEmpty)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.rss_feed_rounded,
                        size: 46,
                        color: colors.primary,
                      ),
                      const SizedBox(height: 14),
                      Text(
                        tr('尚未配置订阅源。请点击「新增订阅源」手动添加。'),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        onPressed: () => _add(),
                        icon: const Icon(Icons.add_rounded),
                        label: Text(tr('新增订阅源')),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                itemCount: _items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final item = _items[index];
                  final detail = [
                    if (item.note.isNotEmpty) item.note,
                    tr('优先级 {0}', [item.priority]),
                    if (item.moduleCount > 0) tr('{0} 个模块', [item.moduleCount]),
                    item.checkUpdates ? tr('参与更新检查') : tr('不参与更新检查'),
                  ].join(' · ');
                  return Material(
                    color: colors.surfaceContainerHighest.withValues(
                      alpha: .55,
                    ),
                    borderRadius: BorderRadius.circular(16),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  item.name,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              AppSwitch(
                                value: item.enabled,
                                onChanged: (value) => _toggle(item, value),
                              ),
                              PopupMenuButton<String>(
                                onSelected: (value) {
                                  if (value == 'edit') _edit(item);
                                  if (value == 'delete') _delete(item);
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: 'edit',
                                    child: Text(tr('编辑')),
                                  ),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text(tr('删除')),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          Text(
                            item.url,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            detail,
                            style: TextStyle(
                              fontSize: 12,
                              color: item.lastError.isEmpty
                                  ? colors.onSurfaceVariant
                                  : colors.error,
                            ),
                          ),
                          if (item.lastError.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(
                                item.lastError,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.error,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _SubscriptionEditor extends StatefulWidget {
  const _SubscriptionEditor({
    required this.initial,
    required this.existing,
    this.initialToken = '',
  });
  final ModuleSubscription? initial;
  final List<ModuleSubscription> existing;
  final String initialToken;
  @override
  State<_SubscriptionEditor> createState() => _SubscriptionEditorState();
}

class _SubscriptionEditorState extends State<_SubscriptionEditor> {
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late final _url = TextEditingController(text: widget.initial?.url ?? '');
  late final _note = TextEditingController(text: widget.initial?.note ?? '');
  late final _priority = TextEditingController(
    text: '${widget.initial?.priority ?? 0}',
  );
  late final _token = TextEditingController(text: widget.initialToken);
  late bool _enabled = widget.initial?.enabled ?? true;
  late bool _checkUpdates = widget.initial?.checkUpdates ?? true;
  bool _showToken = false;
  bool _busy = false;
  String? _message;
  bool _ok = false;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _note.dispose();
    _priority.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    if (_busy) return;
    final normalized = normalizeModuleSubscriptionUrl(_url.text);
    if (normalized == null) {
      setState(() {
        _message = tr('请输入有效的 HTTP 或 HTTPS 订阅源链接');
        _ok = false;
      });
      return;
    }
    setState(() {
      _busy = true;
      _message = tr('正在测试连接…');
      _ok = false;
    });
    try {
      final test = ModuleSubscription(
        id: widget.initial?.id ?? 'test',
        name: _name.text.trim(),
        url: normalized,
        priority: int.tryParse(_priority.text.trim()) ?? 0,
      );
      final tokenError = validateModuleGithubToken(_token.text);
      if (tokenError != null) {
        setState(() {
          _message = tokenError;
          _ok = false;
        });
        return;
      }
      final result = await fetchModuleSubscription(
        test,
        githubToken: _token.text.trim(),
      );
      if (!mounted) return;
      if (_name.text.trim().isEmpty && result.name.isNotEmpty) {
        _name.text = result.name;
      }
      setState(() {
        _message = tr('连接成功，发现 {0} 个可用模块', [result.entries.length]);
        _ok = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _message = tr('连接失败：{0}', ['$error'.replaceFirst('Exception: ', '')]);
        _ok = false;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    final normalized = normalizeModuleSubscriptionUrl(_url.text);
    final priority = int.tryParse(_priority.text.trim());
    final tokenError = validateModuleGithubToken(_token.text);
    final error = priority == null
        ? tr('优先级需为整数')
        : tokenError != null
        ? tokenError
        : validateModuleSubscription(
            name: _name.text,
            url: _url.text,
            priority: priority,
            note: _note.text,
            existing: widget.existing,
            editingId: widget.initial?.id,
          );
    if (error != null || normalized == null || priority == null) {
      setState(() {
        _message = error ?? tr('请输入有效的 HTTP 或 HTTPS 订阅源链接');
        _ok = false;
      });
      return;
    }
    final id = widget.initial?.id ?? newModuleSubscriptionId();
    try {
      await saveModuleSubscriptionToken(id, _token.text);
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        _message = tr('GitHub token 未能保存到安全存储：{0}', [failure]);
        _ok = false;
      });
      return;
    }
    if (!mounted) return;
    Navigator.pop(
      context,
      ModuleSubscription(
        id: id,
        name: _name.text.trim(),
        url: normalized,
        note: _note.text.trim(),
        priority: priority,
        enabled: _enabled,
        checkUpdates: _checkUpdates,
      ),
    );
  }

  InputDecoration _field(String label, {String? hint, Widget? suffix}) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        suffixIcon: suffix,
        filled: true,
        fillColor: Theme.of(
          context,
        ).colorScheme.surfaceContainerHighest.withValues(alpha: .65),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * .88;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: 620),
      child: Material(
        color: colors.surface,
        borderRadius: BorderRadius.circular(28),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.initial == null ? tr('新增订阅源') : tr('编辑订阅源'),
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    TextField(
                      key: const ValueKey('subscription-name'),
                      controller: _name,
                      maxLength: 64,
                      decoration: _field(tr('订阅源名称')).copyWith(counterText: ''),
                    ),
                    TextField(
                      key: const ValueKey('subscription-url'),
                      controller: _url,
                      keyboardType: TextInputType.url,
                      decoration: _field(
                        tr('订阅源链接'),
                        hint: 'https://example.com/index.json',
                        suffix: IconButton(
                          onPressed: () async {
                            final data = await Clipboard.getData(
                              Clipboard.kTextPlain,
                            );
                            if (data?.text != null) _url.text = data!.text!;
                          },
                          icon: const Icon(Icons.content_paste_rounded),
                        ),
                      ),
                    ),
                    TextField(
                      key: const ValueKey('subscription-github-token'),
                      controller: _token,
                      autofillHints: null,
                      autocorrect: false,
                      enableSuggestions: false,
                      obscureText: !_showToken,
                      keyboardType: TextInputType.visiblePassword,
                      onChanged: (_) => setState(() {}),
                      decoration: _field(
                        tr('GitHub token（选填，仅私有仓库）'),
                        hint: 'github_pat_...',
                        suffix: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              key: const ValueKey(
                                'subscription-github-token-clear',
                              ),
                              tooltip: tr('清除 token'),
                              onPressed: _token.text.isEmpty
                                  ? null
                                  : () => setState(_token.clear),
                              icon: const Icon(Icons.clear_rounded),
                            ),
                            IconButton(
                              key: const ValueKey(
                                'subscription-github-token-visibility',
                              ),
                              tooltip: _showToken
                                  ? tr('隐藏 token')
                                  : tr('显示 token'),
                              onPressed: () =>
                                  setState(() => _showToken = !_showToken),
                              icon: Icon(
                                _showToken
                                    ? Icons.visibility_off_rounded
                                    : Icons.visibility_rounded,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Text(
                      tr(
                        '公开订阅可留空。token 只保存在本机安全存储，只发送给 GitHub 域名，不会发给 jsDelivr、gh-proxy 或订阅源服务器。建议在 GitHub 创建 fine-grained token，只授权需要的私有仓库，Contents 权限设为只读。',
                      ),
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: colors.outlineVariant.withValues(alpha: .55),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [
                          const Text(
                            '如何填写订阅源链接',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                          Text(
                            tr(
                              '可填写直接指向 index.json 的 HTTP 或 HTTPS 链接，也支持 GitHub 文件链接（blob / raw）和仓库主页链接。\n\n建议填写具体分支下 index.json 的完整地址。公开 GitHub 订阅会自动转换为原始文件地址，并使用多个镜像加速；填写了 token 的私有订阅只走 GitHub 认证，不经过公开镜像。',
                            ),
                            style: const TextStyle(fontSize: 13, height: 1.45),
                          ),
                          for (final example in const [
                            'https://raw.githubusercontent.com/owner/repo/main/index.json',
                            'https://github.com/owner/repo/blob/main/index.json',
                          ])
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                example,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                          Text(
                            tr(
                              '仅填写仓库主页（如 https://github.com/owner/repo）时，会读取 HEAD/index.json，不使用 CDN 镜像。\n\n填完可先点「测试连接」验证地址。测试会显示可用模块数，并在索引提供名称时自动填入空白名称。',
                            ),
                            style: const TextStyle(fontSize: 13, height: 1.45),
                          ),
                        ],
                      ),
                    ),
                    TextField(
                      controller: _note,
                      maxLength: 200,
                      decoration: _field(
                        tr('备注（选填）'),
                      ).copyWith(counterText: ''),
                    ),
                    TextField(
                      controller: _priority,
                      keyboardType: const TextInputType.numberWithOptions(
                        signed: true,
                      ),
                      decoration: _field(tr('优先级（数值越大越优先）')),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('启用')),
                      value: _enabled,
                      onChanged: (value) => setState(() => _enabled = value),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('参与更新检查')),
                      value: _checkUpdates,
                      onChanged: (value) =>
                          setState(() => _checkUpdates = value),
                    ),
                    if (_message != null)
                      Text(
                        _message!,
                        key: const ValueKey('subscription-test-result'),
                        style: TextStyle(
                          color: _ok ? colors.primary : colors.error,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    child: Text(tr('取消')),
                  ),
                  OutlinedButton(
                    key: const ValueKey('subscription-test'),
                    onPressed: _busy ? null : _test,
                    child: Text(tr('测试连接')),
                  ),
                  FilledButton(
                    key: const ValueKey('subscription-save'),
                    onPressed: _busy ? null : _save,
                    child: Text(tr('保存')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
