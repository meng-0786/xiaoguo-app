import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../channels/channel_controller.dart';
import '../../channels/channel_models.dart';
import '../../channels/channel_store.dart';
import '../widgets/app_switch.dart';
import '../widgets/hg_settings_ui.dart';
import 'channel_page.dart';
import 'channel_tdlib_login_page.dart';

class ChannelManagePage extends StatefulWidget {
  const ChannelManagePage({super.key, required this.controller});
  final ChannelController controller;

  @override
  State<ChannelManagePage> createState() => _ChannelManagePageState();
}

class _ChannelManagePageState extends State<ChannelManagePage> {
  final _channelInput = TextEditingController();
  late final TextEditingController _baseUrlInput;
  final _ruleInput = TextEditingController();
  ChannelRuleType _ruleType = ChannelRuleType.keyword;
  bool _restricted = false;
  bool _addingChannel = false;
  bool _addingRule = false;
  String? _channelError;
  String? _ruleError;

  ChannelController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _baseUrlInput = TextEditingController(text: _controller.store.prefs.baseUrl);
    _controller.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    _channelInput.dispose();
    _baseUrlInput.dispose();
    _ruleInput.dispose();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _addChannel() async {
    if (_addingChannel) return;
    final text = _channelInput.text.trim();
    if (text.isEmpty) {
      setState(() => _channelError = '请输入频道用户名 / t.me 链接');
      return;
    }
    setState(() {
      _addingChannel = true;
      _channelError = null;
    });
    try {
      final added = await _controller.subscribe(text, restricted: _restricted);
      if (!mounted) return;
      _channelInput.clear();
      setState(() => _restricted = false);
      _snack(added ? '已订阅，正在读取频道内容…' : '这个频道已订阅，正在刷新');
    } on ChannelException catch (error) {
      if (mounted) setState(() => _channelError = error.message);
    } catch (_) {
      if (mounted) setState(() => _channelError = '订阅失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _addingChannel = false);
    }
  }

  Future<void> _deleteChannel(ChannelSubscription sub) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('删除频道'),
        content: Text('从频道列表移除「${sub.displayName}」？\n不会退出或影响 Telegram 账号。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _controller.removeSubscription(sub.key);
    _snack('已删除频道「${sub.displayName}」');
  }

  Future<void> _chooseHideMode() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final current = _controller.store.prefs.hideMode;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    '屏蔽方式',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                for (final mode in ChannelHideMode.values)
                  ListTile(
                    key: ValueKey('channel-hide-mode-${mode.name}'),
                    leading: Icon(
                      mode == current
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                    ),
                    title: Text(mode.label),
                    onTap: () async {
                      await _controller.store.setHideMode(mode);
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                    },
                  ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 4, 20, 0),
                  child: Text(
                    '命中的帖子会计入「已屏蔽」：折叠时可在频道页底部点开查看，直接隐藏则不展示。',
                    style: TextStyle(fontSize: 12, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _addRule() async {
    if (_addingRule) return;
    final value = _ruleInput.text.trim();
    if (value.isEmpty) {
      setState(() => _ruleError = '规则不能为空');
      return;
    }
    setState(() {
      _addingRule = true;
      _ruleError = null;
    });
    try {
      await _controller.store.addRule(
        ChannelRule(type: _ruleType, pattern: value),
      );
      if (!mounted) return;
      _ruleInput.clear();
      _snack('已添加${_ruleType.label}规则');
    } on ChannelException catch (error) {
      if (mounted) setState(() => _ruleError = error.message);
    } catch (_) {
      if (mounted) setState(() => _ruleError = '添加规则失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _addingRule = false);
    }
  }

  Future<void> _saveBaseUrl() async {
    try {
      await _controller.saveBaseUrl(_baseUrlInput.text);
      if (!mounted) return;
      _baseUrlInput.text = _controller.store.prefs.baseUrl;
      _baseUrlInput.selection = TextSelection.collapsed(offset: _baseUrlInput.text.length);
      _snack('已保存 t.me 网页访问地址，请到频道页刷新');
    } on ChannelException catch (error) {
      _snack(error.message);
    } catch (_) {
      _snack('保存网页访问地址失败');
    }
  }

  Future<void> _openTdlibLogin() async {
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => ChannelTdlibLoginPage(controller: _controller),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _exportClipboard() async {
    final text = _controller.exportClipboard();
    await Clipboard.setData(ClipboardData(text: text));
    _snack('已导出频道、屏蔽规则与偏好到剪贴板（不含 API 凭据和 TDLib 会话）');
  }

  Future<void> _importClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final result = await _controller.importClipboard(data?.text ?? '');
      _snack('已从剪贴板导入：新增 ${result.channels} 个频道、${result.rules} 条规则');
    } on ChannelException catch (error) {
      _snack(error.message);
    } catch (_) {
      _snack('从剪贴板导入失败');
    }
  }

  Future<void> _clearEverything() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('彻底清除'),
        content: const Text(
          '将删除全部频道订阅、屏蔽规则、本机 TDLib 数据库和 api_id / api_hash 凭据。此操作不可恢复，确定继续？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialog).colorScheme.error,
              foregroundColor: Theme.of(dialog).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('彻底清除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _controller.clearEverything();
      if (!mounted) return;
      _channelInput.clear();
      _ruleInput.clear();
      _snack('已彻底清除频道订阅、屏蔽规则与 TDLib 登录数据');
    } catch (_) {
      _snack('清除失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = HgPalette.of(context);
    final store = _controller.store;
    final tdlib = _controller.tdlib;
    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        title: const Text('频道管理'),
        centerTitle: false,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          key: const ValueKey('channel-manage-back'),
          tooltip: '返回',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.maybePop(context),
        ),
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              scheme.primary.withValues(alpha: .05),
              scheme.surface,
              scheme.tertiary.withValues(alpha: .04),
            ],
          ),
        ),
        child: SafeArea(
          top: false,
          child: ListView(
            key: const ValueKey('channel-manage-list'),
            padding: EdgeInsets.fromLTRB(
              14,
              8,
              14,
              32 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              _Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '添加公开频道',
                      style: TextStyle(
                        color: p.on,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('channel-manage-input'),
                      controller: _channelInput,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => unawaited(_addChannel()),
                      decoration: channelFieldDecoration(
                        context,
                        hint: '频道用户名 / t.me 链接',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '限制级频道',
                            style: TextStyle(color: p.on, fontSize: 14),
                          ),
                        ),
                        AppSwitch(
                          key: const ValueKey('channel-restricted-switch'),
                          value: _restricted,
                          onChanged: (value) => setState(() => _restricted = value),
                        ),
                      ],
                    ),
                    if (_channelError != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _channelError!,
                        style: TextStyle(color: scheme.error, fontSize: 13),
                      ),
                    ],
                    const SizedBox(height: 8),
                    FilledButton(
                      key: const ValueKey('channel-manage-subscribe'),
                      style: channelPrimaryButtonStyle(),
                      onPressed: _addingChannel ? null : _addChannel,
                      child: Text(_addingChannel ? '正在订阅…' : '订阅'),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '通过 t.me/s/<频道> 网页预览读取，无需登录。',
                      style: TextStyle(color: p.mut, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _Card(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
                      child: Text(
                        '已订阅频道 · ${store.subscriptions.length}',
                        style: TextStyle(
                          color: p.on,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (store.subscriptions.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                        child: Text(
                          '还没有订阅频道，请在上面的输入框添加。',
                          style: TextStyle(color: p.mut, fontSize: 13),
                        ),
                      ),
                    for (final sub in store.subscriptions)
                      ListTile(
                        key: ValueKey('channel-manage-sub-${sub.key}'),
                        contentPadding: const EdgeInsets.only(left: 14, right: 4),
                        dense: true,
                        leading: Icon(
                          sub.username.isNotEmpty
                              ? Icons.public_rounded
                              : Icons.lock_outline_rounded,
                          size: 20,
                        ),
                        title: Row(
                          children: [
                            Flexible(
                              child: Text(
                                sub.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (sub.restricted) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.errorContainer.withValues(alpha: .7),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '限制级',
                                  style: TextStyle(
                                    color: scheme.onErrorContainer,
                                    fontSize: 10,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          sub.username.isNotEmpty
                              ? '@${sub.username}'
                              : (sub.inviteLink.isNotEmpty
                                    ? '私有邀请链接 · 需 TDLib 登录后读取'
                                    : '私有频道 · chat ${sub.chatId ?? ''}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.dim, fontSize: 12),
                        ),
                        trailing: IconButton(
                          key: ValueKey('channel-manage-delete-${sub.key}'),
                          tooltip: '删除频道',
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () => unawaited(_deleteChannel(sub)),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _Card(
                padding: EdgeInsets.zero,
                child: ListTile(
                  key: const ValueKey('channel-hide-mode'),
                  title: Text('屏蔽方式', style: TextStyle(color: p.on, fontSize: 14)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        store.prefs.hideMode == ChannelHideMode.collapse
                            ? '折叠为「已屏蔽」'
                            : '直接隐藏',
                        style: TextStyle(color: p.mut, fontSize: 13),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.chevron_right_rounded, color: p.mut),
                    ],
                  ),
                  onTap: _chooseHideMode,
                ),
              ),
              const SizedBox(height: 12),
              _Card(
                padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '内置广告识别',
                            style: TextStyle(color: p.on, fontSize: 14),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '广告标记 / 推广词 / 外链按钮',
                            style: TextStyle(color: p.mut, fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                    AppSwitch(
                      key: const ValueKey('channel-ad-detection-switch'),
                      value: store.prefs.adDetection,
                      onChanged: (value) =>
                          unawaited(_controller.store.setAdDetection(value)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '添加规则',
                      style: TextStyle(
                        color: p.on,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final type in ChannelRuleType.values)
                          ChoiceChip(
                            key: ValueKey('channel-rule-type-${type.name}'),
                            label: Text(type.label),
                            selected: _ruleType == type,
                            onSelected: (_) => setState(() {
                              _ruleType = type;
                              _ruleError = null;
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const ValueKey('channel-rule-input'),
                      controller: _ruleInput,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => unawaited(_addRule()),
                      decoration: channelFieldDecoration(
                        context,
                        hint: switch (_ruleType) {
                          ChannelRuleType.keyword => '关键词',
                          ChannelRuleType.regex => '正则表达式',
                          ChannelRuleType.domain => '链接域名，例如 example.com',
                        },
                      ),
                    ),
                    if (_ruleError != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _ruleError!,
                        style: TextStyle(color: scheme.error, fontSize: 13),
                      ),
                    ],
                    const SizedBox(height: 10),
                    FilledButton(
                      key: const ValueKey('channel-rule-add'),
                      style: channelPrimaryButtonStyle(),
                      onPressed: _addingRule ? null : _addRule,
                      child: Text(_addingRule ? '正在添加…' : '添加'),
                    ),
                    if (store.rules.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      for (final rule in store.rules)
                        ListTile(
                          key: ValueKey('channel-rule-${rule.key}'),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          leading: Icon(
                            switch (rule.type) {
                              ChannelRuleType.keyword => Icons.text_fields_rounded,
                              ChannelRuleType.regex => Icons.code_rounded,
                              ChannelRuleType.domain => Icons.link_rounded,
                            },
                            size: 19,
                          ),
                          title: Text(rule.pattern, style: const TextStyle(fontSize: 13.5)),
                          subtitle: Text(
                            rule.type.label,
                            style: TextStyle(color: p.dim, fontSize: 11.5),
                          ),
                          trailing: IconButton(
                            tooltip: '删除规则',
                            icon: const Icon(Icons.close_rounded, size: 20),
                            onPressed: () async {
                              await _controller.store.removeRule(rule);
                              _snack('已删除规则');
                            },
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _Card(
                padding: EdgeInsets.zero,
                child: ListTile(
                  key: const ValueKey('channel-tdlib-login-entry'),
                  title: Text(
                    'TDLib 登录与私有频道',
                    style: TextStyle(color: p.on, fontSize: 14),
                  ),
                  subtitle: Text(
                    tdlib.isLoggedIn
                        ? '已登录 TDLib${tdlib.meName.isNotEmpty ? '：${tdlib.meName}' : ''}'
                        : tdlib.credentialSummary,
                    style: TextStyle(color: p.mut, fontSize: 12.5),
                  ),
                  trailing: Icon(Icons.chevron_right_rounded, color: p.mut),
                  onTap: _openTdlibLogin,
                ),
              ),
              const SizedBox(height: 12),
              _Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      't.me 网页访问地址',
                      style: TextStyle(
                        color: p.on,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('channel-base-url-input'),
                      controller: _baseUrlInput,
                      keyboardType: TextInputType.url,
                      decoration: channelFieldDecoration(
                        context,
                        hint: 'https://t.me',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '这里只填网站地址（https://t.me）；频道链接/用户名请填到上方「添加公开频道」。',
                      style: TextStyle(color: p.mut, fontSize: 12),
                    ),
                    const SizedBox(height: 10),
                    FilledButton(
                      key: const ValueKey('channel-base-url-save'),
                      style: channelPrimaryButtonStyle(),
                      onPressed: _saveBaseUrl,
                      child: const Text('保存'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _Card(
                padding: EdgeInsets.zero,
                child: InkWell(
                  key: const ValueKey('channel-export-clipboard'),
                  borderRadius: BorderRadius.circular(18),
                  onTap: _exportClipboard,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                    child: Text('导出到剪贴板', style: TextStyle(fontSize: 14)),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _Card(
                padding: EdgeInsets.zero,
                child: InkWell(
                  key: const ValueKey('channel-import-clipboard'),
                  borderRadius: BorderRadius.circular(18),
                  onTap: _importClipboard,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                    child: Text('从剪贴板导入', style: TextStyle(fontSize: 14)),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _Card(
                padding: EdgeInsets.zero,
                child: InkWell(
                  key: const ValueKey('channel-clear-all'),
                  borderRadius: BorderRadius.circular(18),
                  onTap: _clearEverything,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.delete_forever_rounded, color: scheme.error),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '彻底清除',
                                style: TextStyle(
                                  color: scheme.error,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '删除全部频道订阅、屏蔽规则与 TDLib 登录数据',
                                style: TextStyle(color: p.mut, fontSize: 12.5),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding = const EdgeInsets.all(14)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    // Use Material (not a colored DecoratedBox) so ListTile ink/ripples stay
    // visible and Flutter's ListTile debug assertion is not triggered.
    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: p.edge),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}
