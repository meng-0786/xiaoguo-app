import 'dart:async';

import 'package:flutter/material.dart';

import '../../channels/channel_controller.dart';
import '../../channels/channel_models.dart';
import '../../channels/channel_store.dart';
import '../../channels/channel_tdlib.dart';
import '../widgets/hg_settings_ui.dart';
import 'channel_page.dart';

/// TDLib 登录页：API 凭据只存本机安全存储，不回显 api_hash、不写日志。
class ChannelTdlibLoginPage extends StatefulWidget {
  const ChannelTdlibLoginPage({super.key, required this.controller});
  final ChannelController controller;

  @override
  State<ChannelTdlibLoginPage> createState() => _ChannelTdlibLoginPageState();
}

class _ChannelTdlibLoginPageState extends State<ChannelTdlibLoginPage> {
  final _apiId = TextEditingController();
  final _apiHash = TextEditingController();
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _email = TextEditingController();
  final _emailCode = TextEditingController();
  bool _busy = false;
  bool _obscureHash = true;
  String? _localError;
  List<ChannelTdlibChat>? _joined;
  bool _loadingJoined = false;
  String? _joinedError;

  ChannelTdlibService get _tdlib => widget.controller.tdlib;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _apiId.dispose();
    _apiHash.dispose();
    _phone.dispose();
    _code.dispose();
    _password.dispose();
    _email.dispose();
    _emailCode.dispose();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() action, {String? success}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _localError = null;
    });
    try {
      await action();
      if (success != null) _snack(success);
    } on ChannelException catch (error) {
      if (mounted) setState(() => _localError = error.message);
    } catch (_) {
      if (mounted) setState(() => _localError = '操作失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveCredentials() async {
    await _run(() async {
      await _tdlib.saveCredentials(_apiId.text, _apiHash.text);
      // 保存后不在输入框里继续保留凭据；状态卡会显示「已填写」。
      _apiId.clear();
      _apiHash.clear();
    }, success: 'API 凭据已保存到本机（不会进入备份、WebDAV 或日志）');
  }

  Future<void> _startTdlib() async {
    if (_busy) return;
    final typedId = _apiId.text.trim();
    final typedHash = _apiHash.text.trim();
    setState(() {
      _busy = true;
      _localError = null;
    });
    try {
      if (typedId.isNotEmpty || typedHash.isNotEmpty) {
        if (typedId.isEmpty || typedHash.isEmpty) {
          setState(() => _localError = '请把 api_id 和 api_hash 都填写完整');
          return;
        }
        await _tdlib.saveCredentials(typedId, typedHash);
        _apiId.clear();
        _apiHash.clear();
      } else if (!_tdlib.hasCredentials) {
        setState(() => _localError = '请先填写 api_id 和 api_hash（从 my.telegram.org 自行申请）');
        return;
      }
      if (!mounted) return;
      setState(() => _localError = null);
      await _tdlib.start();
    } on ChannelException catch (error) {
      if (mounted) setState(() => _localError = error.message);
    } catch (_) {
      if (mounted) setState(() => _localError = 'TDLib 启动失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadJoined() async {
    if (_loadingJoined) return;
    setState(() {
      _loadingJoined = true;
      _joinedError = null;
    });
    try {
      final list = await _tdlib.listJoinedChannels();
      if (!mounted) return;
      setState(() => _joined = list);
    } on ChannelException catch (error) {
      if (mounted) setState(() => _joinedError = error.message);
    } catch (_) {
      if (mounted) setState(() => _joinedError = '读取已加入频道失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _loadingJoined = false);
    }
  }

  bool _isSubscribed(ChannelTdlibChat chat) {
    return widget.controller.store.subscriptions.any(
      (s) =>
          (s.chatId != null && s.chatId == chat.chatId) ||
          (chat.username.isNotEmpty && s.username == chat.username),
    );
  }

  Future<void> _subscribeJoined(ChannelTdlibChat chat) async {
    try {
      await widget.controller.store.addTdlibChannel(
        chatId: chat.chatId,
        username: chat.username,
        title: chat.title,
      );
      final sub = widget.controller.store.subscriptions
          .where(
            (s) =>
                (s.chatId != null && s.chatId == chat.chatId) ||
                (chat.username.isNotEmpty && s.username == chat.username),
          )
          .firstOrNull;
      if (sub != null) unawaited(widget.controller.refreshOne(sub.key));
      if (mounted) setState(() {});
      _snack('已订阅「${chat.title}」，正在读取频道内容…');
    } on ChannelException catch (error) {
      _snack(error.message);
    } catch (_) {
      _snack('订阅失败，请稍后重试');
    }
  }

  Future<void> _logoutAndClear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text(
          '将退出 TDLib 并删除本机 TDLib 数据库、文件、api_id / api_hash 凭据和数据库加密密钥。频道订阅与屏蔽规则保留。确定继续？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('退出并清除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run(() async {
      await _tdlib.logoutAndClear();
      _joined = null;
      _joinedError = null;
      _code.clear();
      _password.clear();
      _emailCode.clear();
      _apiHash.clear();
    }, success: '已退出 TDLib 并清除本机 TDLib 数据与凭据');
  }

  String _maskPhone(String phone) {
    final value = phone.trim();
    if (value.length <= 5) return value;
    return '${value.substring(0, 3)}****${value.substring(value.length - 2)}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        title: const Text('TDLib 登录'),
        centerTitle: false,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          key: const ValueKey('tdlib-login-back'),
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
            key: const ValueKey('tdlib-login-list'),
            padding: EdgeInsets.fromLTRB(
              14,
              8,
              14,
              32 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              _LoginCard(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
                child: Text(
                  _localError ?? _tdlib.statusText,
                  key: const ValueKey('tdlib-status-text'),
                  style: TextStyle(
                    color: _localError != null ? scheme.error : null,
                    fontSize: 14,
                    height: 1.45,
                  ),
                ),
              ),
              if (_tdlib.isLoggedIn) ...[
                const SizedBox(height: 12),
                _readyCard(context),
              ],
              const SizedBox(height: 12),
              _LoginCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'API 凭据',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('tdlib-api-id-input'),
                      controller: _apiId,
                      keyboardType: TextInputType.number,
                      decoration: channelFieldDecoration(
                        context,
                        hint: 'api_id（数字）',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const ValueKey('tdlib-api-hash-input'),
                      controller: _apiHash,
                      obscureText: _obscureHash,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: channelFieldDecoration(
                        context,
                        hint: 'api_hash（32 位十六进制）',
                        suffixIcon: IconButton(
                          tooltip: _obscureHash ? '显示 api_hash' : '隐藏 api_hash',
                          icon: Icon(
                            _obscureHash
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () =>
                              setState(() => _obscureHash = !_obscureHash),
                        ),
                      ),
                    ),
                    if (_tdlib.hasCredentials) ...[
                      const SizedBox(height: 8),
                      Text(
                        '已保存 api_id / api_hash（仅本机，不回显 api_hash）',
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    FilledButton(
                      key: const ValueKey('tdlib-save-credentials'),
                      style: channelPrimaryButtonStyle(),
                      onPressed: _busy ? null : _saveCredentials,
                      child: const Text('仅保存到本机'),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '前往 my.telegram.org → API development tools 使用你自己的账号申请。'
                      '应用不内置任何人的 api_id / api_hash。凭据和 TDLib 会话只存本机安全存储/应用私有目录，'
                      '不会进入源码、备份、WebDAV、导出或日志。',
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 12.5,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (!_tdlib.isRunning)
                _LoginCard(
                  padding: const EdgeInsets.all(14),
                  child: FilledButton(
                    key: const ValueKey('tdlib-start'),
                    style: channelPrimaryButtonStyle(),
                    onPressed: _busy ? null : _startTdlib,
                    child: Text(_busy ? '请稍候…' : '启动 TDLib'),
                  ),
                ),
              if (_tdlib.isRunning)
                _LoginCard(
                  child: Text(
                    _tdlib.isLoggedIn ? 'TDLib 正在运行，已登录。' : 'TDLib 正在运行。',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              _stageCard(context),
              const SizedBox(height: 12),
              _LoginCard(
                child: Text(
                  '本页没有代理输入框，网络走系统 VPN/代理；应用不会检查或限制节点类型。'
                  '当前没有可用的 API 凭据时无法进入手机号/验证码/2FA 步骤，'
                  '登录功能需用你自己的凭据在真机验证。',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _readyCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = _tdlib.meName.isNotEmpty ? _tdlib.meName : 'Telegram 用户';
    final username = _tdlib.meUsername.isNotEmpty ? '@${_tdlib.meUsername}' : '';
    return _LoginCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '已登录 TDLib',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: scheme.primary),
          ),
          const SizedBox(height: 8),
          Text(name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          if (username.isNotEmpty)
            Text(username, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
          if (_tdlib.phoneHint.isNotEmpty)
            Text(
              _maskPhone(_tdlib.phoneHint),
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
          const SizedBox(height: 8),
          Text(
            'TDLib 会话仅保存在本机。登录后，已订阅频道会优先通过 TDLib 读取更完整的历史；'
            '私有频道请从下方已加入的频道选择，或在频道管理粘贴私有邀请链接。',
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5, height: 1.45),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const ValueKey('tdlib-load-joined'),
            onPressed: _loadingJoined ? null : _loadJoined,
            icon: _loadingJoined
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.forum_outlined),
            label: Text(_loadingJoined ? '正在读取已加入的频道…' : '读取已加入的频道（含私有频道）'),
          ),
          if (_joinedError != null) ...[
            const SizedBox(height: 8),
            Text(_joinedError!, style: TextStyle(color: scheme.error, fontSize: 12.5)),
          ],
          if (_joined != null) ...[
            const SizedBox(height: 8),
            if (_joined!.isEmpty)
              Text(
                '这个账号的聊天列表里没有找到已加入的广播频道。',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
              ),
            for (final chat in _joined!)
              ListTile(
                key: ValueKey('tdlib-joined-${chat.chatId}'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(
                  chat.username.isNotEmpty ? Icons.public_rounded : Icons.lock_outline_rounded,
                  size: 20,
                ),
                title: Text(chat.title, style: const TextStyle(fontSize: 14)),
                subtitle: Text(
                  [
                    if (chat.username.isNotEmpty) '@${chat.username}' else '私有 / 未公开用户名',
                    if (chat.memberCount > 0) '${chat.memberCount} 位成员',
                  ].join(' · '),
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
                trailing: _isSubscribed(chat)
                    ? Text(
                        '已订阅',
                        style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                      )
                    : OutlinedButton(
                        onPressed: () => unawaited(_subscribeJoined(chat)),
                        child: const Text('订阅'),
                      ),
              ),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const ValueKey('tdlib-logout'),
            onPressed: _busy ? null : _logoutAndClear,
            style: OutlinedButton.styleFrom(
              foregroundColor: scheme.error,
              side: BorderSide(color: scheme.error.withValues(alpha: .5)),
              minimumSize: const Size(0, 46),
            ),
            icon: const Icon(Icons.logout_rounded, size: 18),
            label: const Text('退出登录并清除本机 TDLib 数据'),
          ),
        ],
      ),
    );
  }

  Widget _stageCard(BuildContext context) {
    final stage = _tdlib.stage;
    switch (stage) {
      case ChannelTdlibStage.waitPhoneNumber:
        return _inputStep(
          context,
          title: '手机号登录',
          description: _tdlib.detail,
          controller: _phone,
          hint: '+8613800000000',
          keyboardType: TextInputType.phone,
          button: '提交手机号',
          keyPrefix: 'tdlib-phone',
          onSubmit: () async {
            await _tdlib.submitPhoneNumber(_phone.text);
            _phone.clear();
          },
        );
      case ChannelTdlibStage.waitCode:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _inputStep(
              context,
              title: 'Telegram 验证码',
              description: _tdlib.codeHint.isNotEmpty ? _tdlib.codeHint : _tdlib.detail,
              controller: _code,
              hint: '验证码',
              keyboardType: TextInputType.number,
              button: '提交验证码',
              keyPrefix: 'tdlib-code',
              onSubmit: () async {
                await _tdlib.submitCode(_code.text);
                _code.clear();
              },
            ),
            const SizedBox(height: 6),
            Center(
              child: TextButton(
                key: const ValueKey('tdlib-resend-code'),
                onPressed: _busy ? null : () => _run(_tdlib.resendCode, success: '已请求重新发送验证码'),
                child: const Text('重新发送验证码'),
              ),
            ),
          ],
        );
      case ChannelTdlibStage.waitPassword:
        return _inputStep(
          context,
          title: '两步验证密码',
          description: _tdlib.detail,
          controller: _password,
          hint: '两步验证密码',
          obscure: true,
          button: '提交两步验证密码',
          keyPrefix: 'tdlib-password',
          onSubmit: () async {
            await _tdlib.submitPassword(_password.text);
            _password.clear();
          },
        );
      case ChannelTdlibStage.waitEmailAddress:
        return _inputStep(
          context,
          title: '登录邮箱',
          description: _tdlib.detail,
          controller: _email,
          hint: '邮箱地址',
          keyboardType: TextInputType.emailAddress,
          button: '提交邮箱',
          keyPrefix: 'tdlib-email',
          onSubmit: () async {
            await _tdlib.submitEmailAddress(_email.text);
            _email.clear();
          },
        );
      case ChannelTdlibStage.waitEmailCode:
        return _inputStep(
          context,
          title: '邮箱验证码',
          description: _tdlib.emailHint,
          controller: _emailCode,
          hint: '邮箱验证码',
          keyboardType: TextInputType.number,
          button: '提交邮箱验证码',
          keyPrefix: 'tdlib-email-code',
          onSubmit: () async {
            await _tdlib.submitEmailCode(_emailCode.text);
            _emailCode.clear();
          },
        );
      case ChannelTdlibStage.waitOtherDeviceConfirmation:
        return _LoginCard(
          child: Text(
            _tdlib.detail,
            style: const TextStyle(fontSize: 14, height: 1.45),
          ),
        );
      case ChannelTdlibStage.waitRegistration:
        return _LoginCard(
          child: Text(
            _tdlib.detail,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.45,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _inputStep(
    BuildContext context, {
    required String title,
    required String description,
    required TextEditingController controller,
    required String hint,
    required String button,
    required String keyPrefix,
    required Future<void> Function() onSubmit,
    TextInputType? keyboardType,
    bool obscure = false,
  }) {
    return _LoginCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              description,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            key: ValueKey('$keyPrefix-input'),
            controller: controller,
            keyboardType: keyboardType,
            obscureText: obscure,
            autocorrect: false,
            enableSuggestions: false,
            decoration: channelFieldDecoration(context, hint: hint),
            onSubmitted: (_) => unawaited(_run(onSubmit)),
          ),
          const SizedBox(height: 10),
          FilledButton(
            key: ValueKey('$keyPrefix-submit'),
            style: channelPrimaryButtonStyle(),
            onPressed: _busy ? null : () => _run(onSubmit),
            child: Text(_busy ? '请稍候…' : button),
          ),
        ],
      ),
    );
  }
}

class _LoginCard extends StatelessWidget {
  const _LoginCard({
    required this.child,
    this.padding = const EdgeInsets.all(14),
  });
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    // Material parent lets ListTile ripples paint and avoids the debug
    // assertion about a colored DecoratedBox between ListTile and Material.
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
