import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../models.dart';
import '../../slider_captcha_solver.dart';
import '../../source_account.dart';
import '../app_scope.dart';
import '../widgets/focus_ring.dart';
import '../widgets/form_text_field.dart';
import 'source_qr_scan.dart';
import 'source_web_login.dart';

String _resolveSourceName(String source, String? sourceName) {
  final given = sourceName?.trim() ?? '';
  if (given.isNotEmpty) return given;
  final siteName = SourceSite.byId(source).name.trim();
  return siteName.isNotEmpty ? siteName : source;
}

/// 字段可扫码：模块显式声明 scan:true 优先；没声明但字段标签/提示里带
/// 「二维码」「账号凭证」「扫码」「QR」等字样时也自动显示扫码按钮。
/// 这样 91porn 这类旧模块不补 scan 字段也能在 App 里扫码。
bool _accountFieldSupportsScan(SourceAccountField field) {
  if (field.scan) return true;
  final text = '${field.label} ${field.hint}'.toLowerCase();
  return text.contains('二维码') ||
      text.contains('账号凭证') ||
      text.contains('扫码') ||
      text.contains('扫描') ||
      text.contains('qr');
}

Future<SourceAccount?> showSourceAccountLogin(
  BuildContext context, {
  required String source,
  String? sourceName,
}) => showDialog<SourceAccount>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _SourceLoginDialog(
    repository: AppScope.of(context).repository,
    source: source,
    sourceName: _resolveSourceName(source, sourceName),
  ),
);

/// 「账号管理」入口：未登录时打开登录弹窗；已登录时显示管理弹框，
/// 查看状态不会登出，只有明确点「退出登录」才调用模块退出。
Future<SourceAccount?> showSourceAccountManager(
  BuildContext context, {
  required String source,
  String? sourceName,
  SourceAccount? initial,
}) async {
  final repository = AppScope.of(context).repository;
  SourceAccount? account = initial;
  if (account == null) {
    try {
      account = await repository.sourceAccount(source);
    } catch (_) {
      // 读取失败仍打开原登录弹窗，由它显示模块错误和重试。
      if (context.mounted) {
        return showSourceAccountLogin(
          context,
          source: source,
          sourceName: sourceName,
        );
      }
      return null;
    }
  }
  if (!context.mounted) return null;
  if (!account.loggedIn) {
    return showSourceAccountLogin(
      context,
      source: source,
      sourceName: sourceName,
    );
  }
  final result = await showDialog<_AccountManagerResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _SourceAccountManagerDialog(
      repository: repository,
      source: source,
      sourceName: _resolveSourceName(source, sourceName),
      initial: account!,
    ),
  );
  if (result == null || !context.mounted || result.source != source)
    return null;
  if (result.logout) {
    try {
      final account = await repository.sourceAccountLogout(source);
      if (source.toLowerCase().startsWith('hanime')) {
        await clearHanimeWebSession();
      }
      return account;
    } catch (failure) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text('$failure')));
      }
      return result.account;
    }
  }
  return result.account;
}

class SourceAccountButton extends StatefulWidget {
  const SourceAccountButton({
    super.key,
    required this.source,
    this.sourceName,
    required this.admin,
    this.revision = 0,
    this.style,
  });
  final String source;
  final String? sourceName;
  final bool admin;
  final int revision;
  final ButtonStyle? style;

  @override
  State<SourceAccountButton> createState() => _SourceAccountButtonState();
}

class _SourceAccountButtonState extends State<SourceAccountButton>
    with WidgetsBindingObserver {
  SourceAccount? _account;
  var _busy = false;

  AppRepository get _repository => AppScope.of(context).repository;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 后台返回/进程重建后重新向模块读取状态，Cookie 仍有效就保持已登录。
    if (state == AppLifecycleState.resumed) _load();
  }

  @override
  void didUpdateWidget(SourceAccountButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _account = null;
      _busy = false;
      _load();
    } else if (oldWidget.revision != widget.revision) {
      _load();
    }
  }

  Future<void> _load() async {
    final source = widget.source;
    final account = await _repository
        .sourceAccount(source)
        .catchError((_) => const SourceAccount());
    if (mounted && widget.source == source) setState(() => _account = account);
  }

  Future<void> _login() async {
    final source = widget.source;
    final account = await showSourceAccountLogin(
      context,
      source: source,
      sourceName: widget.sourceName,
    );
    if (account != null && mounted && widget.source == source) {
      setState(() => _account = account);
      if (account.loggedIn) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              account.name.isEmpty ? tr('已登录') : tr('已登录（{0}）', [account.name]),
            ),
          ),
        );
      }
    }
  }

  Future<void> _toggle() async {
    final account = _account;
    if (account == null || _busy) return;
    SourceAccount fresh;
    try {
      fresh = await _repository.sourceAccount(widget.source);
    } catch (_) {
      fresh = account;
    }
    if (!mounted) return;
    setState(() => _account = fresh);
    if (fresh.loggedIn) {
      await _manage(fresh);
    } else {
      await _login();
    }
  }

  Future<void> _manage(SourceAccount initial) async {
    final source = widget.source;
    final account = await showSourceAccountManager(
      context,
      source: source,
      sourceName: widget.sourceName,
      initial: initial,
    );
    if (account != null && mounted && widget.source == source) {
      setState(() => _account = account);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = _account?.loggedIn ?? false;
    final accountName = _account?.name.trim() ?? '';
    return FocusRing(
      radius: 20,
      child: FilledButton.tonalIcon(
        style: widget.style,
        onPressed: widget.admin && _account != null && !_busy ? _toggle : null,
        icon: Icon(loggedIn ? Icons.logout_rounded : Icons.login_rounded),
        label: Text(
          loggedIn
              ? (accountName.isEmpty
                    ? tr('已登录 · 退出登录')
                    : tr('已登录（{0}） · 退出登录', [accountName]))
              : tr('登录'),
          maxLines: 1,
          softWrap: false,
        ),
      ),
    );
  }
}

class _AccountManagerResult {
  const _AccountManagerResult(this.source, this.account, {this.logout = false});
  final String source;
  final SourceAccount account;
  final bool logout;
}

class _SourceAccountManagerDialog extends StatefulWidget {
  const _SourceAccountManagerDialog({
    required this.repository,
    required this.source,
    required this.sourceName,
    required this.initial,
  });
  final AppRepository repository;
  final String source;
  final String sourceName;
  final SourceAccount initial;

  @override
  State<_SourceAccountManagerDialog> createState() =>
      _SourceAccountManagerDialogState();
}

class _SourceAccountManagerDialogState
    extends State<_SourceAccountManagerDialog> {
  late SourceAccount _account = widget.initial;
  bool _checking = false;
  String _message = '';

  Future<void> _refreshStatus() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _message = '';
    });
    try {
      final fresh = await widget.repository.sourceAccount(widget.source);
      if (!mounted) return;
      setState(() {
        _account = fresh;
        _message = fresh.loggedIn ? tr('状态已刷新') : tr('当前未登录');
      });
    } catch (failure) {
      if (!mounted) return;
      setState(() => _message = '$failure');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _close() =>
      Navigator.pop(context, _AccountManagerResult(widget.source, _account));

  void _logout() => Navigator.pop(
    context,
    _AccountManagerResult(widget.source, _account, logout: true),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accountName = _account.name.trim();
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(tr('登录管理 · {0}', [widget.sourceName]))),
          IconButton(
            onPressed: _checking ? null : _close,
            icon: const Icon(Icons.close_rounded),
            tooltip: tr('关闭'),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Row(
            spacing: 8,
            children: [
              Icon(
                _account.loggedIn
                    ? Icons.verified_user_rounded
                    : Icons.person_off_rounded,
                color: _account.loggedIn ? colors.primary : colors.error,
              ),
              Expanded(
                child: Text(
                  _account.loggedIn ? tr('当前状态：已登录') : tr('当前状态：未登录'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          if (_account.loggedIn && accountName.isNotEmpty)
            Text(tr('账号：{0}', [accountName])),
          if (_account.guest && _account.loggedIn)
            Text(
              tr('游客账号（可在登录弹窗中切换/登录）'),
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
          if (_account.hint.isNotEmpty)
            Text(_account.hint, maxLines: 4, overflow: TextOverflow.ellipsis),
          if (_message.isNotEmpty)
            Text(
              _message,
              key: const ValueKey('source-account-manager-message'),
              style: TextStyle(
                fontSize: 12,
                color: _message == tr('状态已刷新')
                    ? colors.primary
                    : colors.onSurfaceVariant,
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('source-account-status-refresh'),
          onPressed: _checking ? null : _refreshStatus,
          child: _checking
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(tr('查看状态')),
        ),
        if (_account.loggedIn)
          FilledButton.tonalIcon(
            key: const ValueKey('source-account-logout-confirm'),
            onPressed: _checking ? null : _logout,
            icon: const Icon(Icons.logout_rounded),
            label: Text(tr('退出登录')),
          )
        else
          FilledButton(
            key: const ValueKey('source-account-manager-close'),
            onPressed: _checking ? null : _close,
            child: Text(tr('关闭')),
          ),
      ],
    );
  }
}

class _SourceLoginDialog extends StatefulWidget {
  const _SourceLoginDialog({
    required this.repository,
    required this.source,
    required this.sourceName,
  });
  final AppRepository repository;
  final String source;
  final String sourceName;

  @override
  State<_SourceLoginDialog> createState() => _SourceLoginDialogState();
}

class _SourceLoginDialogState extends State<_SourceLoginDialog> {
  static const _autoSolveAttempts = 3;

  SourceAccount? _config;
  String? _loadError;
  List<SourceAccountField> _fields = const [];
  final _controllers = <TextEditingController>[];
  final _focusNodes = <FocusNode>[];
  var _verifying = false;
  var _busy = false;
  // 扫码返回后自动登录期间隐藏表单，只显示「正在登录…」；
  // 需要滑块验证时切到 _verification，失败后再回到表单显示错误。
  var _scanAuto = false;
  var _reloading = false;
  var _captchaGeneration = 0;
  SliderCaptcha? _captcha;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  @override
  void dispose() {
    _clearFieldInputs();
    super.dispose();
  }

  void _clearFieldInputs() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    for (final node in _focusNodes) {
      node.dispose();
    }
    _controllers.clear();
    _focusNodes.clear();
  }

  void _installFields(SourceAccount config) {
    _clearFieldInputs();
    final fields = config.effectiveFields;
    _fields = fields;
    for (var i = 0; i < fields.length; i++) {
      _controllers.add(TextEditingController());
      _focusNodes.add(FocusNode());
    }
    _config = config;
  }

  Future<void> _loadConfig() async {
    setState(() {
      _config = null;
      _loadError = null;
    });
    try {
      final config = await widget.repository.sourceAccount(widget.source);
      if (!mounted) return;
      // 模块缓存里仍有有效登录态时直接返回它，不把账号密码表单重新展示。
      if (config.loggedIn) {
        Navigator.pop(context, config);
        return;
      }
      setState(() => _installFields(config));
    } catch (failure) {
      if (mounted) setState(() => _loadError = '$failure');
    }
  }

  Map<String, Object?>? _collectPayload() {
    final payload = <String, Object?>{};
    for (var i = 0; i < _fields.length; i++) {
      final field = _fields[i];
      final raw = _controllers[i].text;
      final value = field.obscure ? raw : raw.trim();
      if (field.required && value.isEmpty) {
        setState(() => _error = tr('请输入{0}', [field.label]));
        _focusNodes[i].requestFocus();
        return null;
      }
      payload[field.key] = value;
    }
    return payload;
  }

  Future<void> _scanInto(int index) async {
    final value = await scanSourceQrText(context);
    if (!mounted ||
        value == null ||
        index < 0 ||
        index >= _controllers.length) {
      return;
    }
    final controller = _controllers[index];
    controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    setState(() {
      _error = null;
      _scanAuto = true;
    });
    // 2026-12-30：扫码后不再只填入文字，直接走登录流程（单字段凭证会立刻提交；
    // 多字段缺项时和手动点登录一样提示补全，滑块验证照旧自动处理）。
    _next();
    // 多字段缺项等没真正开始登录时，恢复表单让用户补齐。
    if (mounted && _scanAuto && !_busy && !_verifying) {
      setState(() => _scanAuto = false);
    }
  }

  void _next() {
    final config = _config;
    if (config == null || _busy) return;
    final payload = _collectPayload();
    if (payload == null) return;
    if (config.usesSliderCaptcha) {
      setState(() {
        _verifying = true;
        _error = null;
        _captcha = null;
      });
      _autoSolve(payload, 1);
      return;
    }
    _submit(payload);
  }

  Future<void> _autoSolve(Map<String, Object?> payload, int attempt) async {
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final captcha = await widget.repository.sourceAccountCaptcha(
        widget.source,
      );
      if (!mounted) return;
      setState(() => _captcha = captcha);
      final track = await solveSliderCaptcha(captcha);
      if (!mounted) return;
      final body = Map<String, Object?>.from(payload);
      body['captchaId'] = captcha.id;
      body['track'] = track.toJson();
      final account = await widget.repository.sourceAccountLogin(
        widget.source,
        body,
      );
      if (mounted) Navigator.pop(context, account);
    } catch (failure) {
      if (!mounted) return;
      final message = '$failure';
      final retryable = message.contains('安全验证') || message.contains('验证码');
      if (retryable && attempt < _autoSolveAttempts) {
        await _autoSolve(payload, attempt + 1);
        return;
      }
      setState(() {
        _busy = false;
        _error = message;
        if (!retryable) _verifying = false;
      });
      if (retryable) await _reloadCaptcha();
    }
  }

  Future<void> _reloadCaptcha({bool clearError = false}) async {
    final generation = ++_captchaGeneration;
    setState(() {
      _reloading = true;
      _captcha = null;
      if (clearError) _error = null;
    });
    try {
      final captcha = await widget.repository.sourceAccountCaptcha(
        widget.source,
      );
      if (mounted && _verifying && generation == _captchaGeneration) {
        setState(() {
          _captcha = captcha;
          _reloading = false;
        });
      }
    } catch (failure) {
      if (mounted && _verifying && generation == _captchaGeneration) {
        setState(() {
          _reloading = false;
          _error = '$failure';
        });
      }
    }
  }

  Future<void> _submitSlider(SliderCaptchaTrack track) async {
    final captcha = _captcha;
    if (captcha == null || _busy) return;
    final payload = _collectPayload();
    if (payload == null) {
      setState(() => _verifying = false);
      return;
    }
    payload['captchaId'] = captcha.id;
    payload['track'] = track.toJson();
    await _submit(payload, fromCaptcha: true);
  }

  Future<void> _submit(
    Map<String, Object?> payload, {
    bool fromCaptcha = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final account = await widget.repository.sourceAccountLogin(
        widget.source,
        payload,
      );
      if (mounted) Navigator.pop(context, account);
    } catch (failure) {
      if (!mounted) return;
      final message = '$failure';
      final captchaFailure =
          message.contains('安全验证') || message.contains('验证码');
      setState(() {
        _busy = false;
        _error = message;
        _scanAuto = false;
        if (fromCaptcha && !captchaFailure) _verifying = false;
      });
      if (_verifying) await _reloadCaptcha();
    }
  }

  Future<void> _register(String url) async {
    final opened = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (opened) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('无法打开浏览器，链接已复制'))));
    }
  }

  Widget _loadingBody() {
    if (_loadError case final error?) {
      return Text(
        error,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      );
    }
    return const SizedBox(
      height: 120,
      child: Center(child: CircularProgressIndicator()),
    );
  }

  Widget _scanLoginBody() => SizedBox(
    height: 120,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const CircularProgressIndicator(),
        const SizedBox(height: 14),
        Text(
          _verifying ? tr('请完成安全验证') : tr('正在登录…'),
          style: TextStyle(
            fontSize: 14,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );

  Future<void> _webLogin() async {
    if (_busy || _verifying) return;
    final account = await Navigator.of(context).push<SourceAccount>(
      MaterialPageRoute(
        builder: (_) => SourceWebLoginPage(
          repository: widget.repository,
          source: widget.source,
          sourceName: widget.sourceName,
          webLoginUrl: _config?.webLoginUrl ?? '',
        ),
      ),
    );
    if (account != null && mounted && account.loggedIn) {
      Navigator.pop(context, account);
    }
  }

  Widget _form(SourceAccount config) {
    final colors = Theme.of(context).colorScheme;
    final registerUrl = validAccountRegisterUrl(config.registerUrl)
        ? config.registerUrl
        : '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (config.hint.isNotEmpty)
          Text(
            config.hint,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        for (var i = 0; i < _fields.length; i++)
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 2),
                child: Text(
                  _fields[i].label,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              FormTextField(
                controller: _controllers[i],
                focusNode: _focusNodes[i],
                autofocus: i == 0,
                enabled: !_busy,
                obscure: _fields[i].obscure,
                url: _fields[i].url,
                multiline: _fields[i].multiline,
                maxLength: _fields[i].effectiveMaxLength,
                onSubmitted: _fields[i].multiline
                    ? null
                    : (_) {
                        if (i + 1 < _focusNodes.length) {
                          _focusNodes[i + 1].requestFocus();
                        } else {
                          _next();
                        }
                      },
                decoration: InputDecoration(
                  hintText: _fields[i].hint.isEmpty
                      ? _fields[i].label
                      : _fields[i].hint,
                ),
              ),
              if (_accountFieldSupportsScan(_fields[i]))
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: ValueKey('source-account-scan-$i'),
                    onPressed: _busy ? null : () => _scanInto(i),
                    icon: const Icon(Icons.qr_code_scanner_rounded, size: 19),
                    label: Text(tr('扫码填入')),
                  ),
                ),
            ],
          ),
        if (sourceSupportsWebLogin(
          widget.source,
          webLoginUrl: config.webLoginUrl,
        ))
          OutlinedButton.icon(
            key: const ValueKey('source-web-login-button'),
            onPressed: _busy ? null : _webLogin,
            icon: const Icon(Icons.public_rounded),
            label: Text(tr('网页登录（在站点页面完成验证）')),
          ),
        if (_error case final error?)
          Text(error, style: TextStyle(color: colors.error)),
        if (!config.webLoginOnly && registerUrl.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: FocusRing(
              radius: 20,
              child: TextButton(
                onPressed: _busy ? null : () => _register(registerUrl),
                child: Text(tr('没有账号？在浏览器中注册')),
              ),
            ),
          ),
      ],
    );
  }

  Widget _verification() {
    final captcha = _captcha;
    final error = _error;
    final television = AppScope.of(context).television;
    if (_busy) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          Text(tr('正在完成安全验证')),
          const SizedBox(
            height: 180,
            child: Center(child: CircularProgressIndicator()),
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        Text(television ? tr('按左右方向键移动拼图块，对齐后按确定键') : tr('拖动下方滑块，让拼图块与缺口重合')),
        if (_reloading || (captcha == null && error == null))
          const SizedBox(
            height: 180,
            child: Center(child: CircularProgressIndicator()),
          )
        else if (captcha != null)
          _SliderCaptcha(
            key: ValueKey(captcha.id),
            captcha: captcha,
            enabled: !_busy && !_reloading,
            onTrack: _submitSlider,
          ),
        if (error != null)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final config = _config;
    return AlertDialog(
      title: Text(_verifying ? tr('安全验证') : tr('登录{0}', [widget.sourceName])),
      content: SizedBox(
        width: 352,
        child: SingleChildScrollView(
          child: config == null
              ? _loadingBody()
              : _verifying
              ? _verification()
              : _scanAuto
              ? _scanLoginBody()
              : _form(config),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      actions: [
        FocusRing(
          radius: 20,
          child: TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(96, 52),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              textStyle: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            onPressed: _busy
                ? null
                : _verifying
                ? () {
                    ++_captchaGeneration;
                    setState(() {
                      _verifying = false;
                      _scanAuto = false;
                      _reloading = false;
                      _error = null;
                    });
                  }
                : () => Navigator.pop(context),
            child: Text(_verifying ? tr('返回') : tr('取消')),
          ),
        ),
        if (config == null && _loadError != null)
          FocusRing(
            radius: 20,
            child: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(112, 52),
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 14,
                ),
                textStyle: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: _loadConfig,
              child: Text(tr('重试')),
            ),
          )
        else if (_verifying)
          FocusRing(
            radius: 20,
            child: TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(96, 52),
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 14,
                ),
                textStyle: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: _busy || _reloading
                  ? null
                  : () => _reloadCaptcha(clearError: true),
              child: Text(tr('换一张')),
            ),
          )
        else if (config != null && !config.webLoginOnly)
          FocusRing(
            radius: 20,
            child: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(112, 52),
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 14,
                ),
                textStyle: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: _busy ? null : _next,
              child: Text(config.usesSliderCaptcha ? tr('下一步') : tr('登录')),
            ),
          ),
      ],
    );
  }
}

class _SliderCaptcha extends StatefulWidget {
  const _SliderCaptcha({
    super.key,
    required this.captcha,
    required this.enabled,
    required this.onTrack,
  });
  final SliderCaptcha captcha;
  final bool enabled;
  final ValueChanged<SliderCaptchaTrack> onTrack;

  @override
  State<_SliderCaptcha> createState() => _SliderCaptchaState();
}

class _SliderCaptchaState extends State<_SliderCaptcha> {
  static const _maxPoints = 4000;
  static const _keyStep = 4.0;
  final _points = <SliderCaptchaPoint>[];
  final _focus = FocusNode();
  Offset? _origin;
  DateTime? _started;
  double _offset = 0;
  bool _keyboard = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && AppScope.of(context).television) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _keyMove(double delta, double limit) {
    if (_origin == null) {
      _keyboard = true;
      _points.clear();
      _origin = Offset.zero;
      _started = DateTime.now();
      _record(Offset.zero, 'down', limit);
    } else if (!_keyboard) {
      return;
    }
    final x = (_offset + delta).clamp(0.0, limit);
    setState(() => _record(Offset(x, 0), 'move', limit));
  }

  KeyEventResult _keyEvent(
    KeyEvent event,
    Size background,
    Size template,
    double limit,
  ) {
    if (!widget.enabled || event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      _keyMove(
        key == LogicalKeyboardKey.arrowRight ? _keyStep : -_keyStep,
        limit,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.gameButtonA) {
      if (_origin != null && _keyboard) {
        _up(Offset(_offset, 0), background, template, limit);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _record(Offset position, String type, double limit) {
    final origin = _origin!;
    final delta = position - origin;
    final x = delta.dx.clamp(0.0, limit);
    _offset = x;
    if (_points.length < _maxPoints || type == 'up') {
      _points.add(
        SliderCaptchaPoint(
          x.round(),
          delta.dy.round(),
          type,
          DateTime.now().difference(_started!).inMilliseconds,
        ),
      );
    }
  }

  void _down(PointerDownEvent event, double limit) {
    if (!widget.enabled || _origin != null) return;
    _keyboard = false;
    _points.clear();
    _origin = event.position;
    _started = DateTime.now();
    setState(() => _record(event.position, 'down', limit));
  }

  void _move(PointerMoveEvent event, double limit) {
    if (_origin == null || _keyboard) return;
    setState(() => _record(event.position, 'move', limit));
  }

  void _pointerUp(
    PointerUpEvent event,
    Size background,
    Size template,
    double limit,
  ) {
    if (_keyboard) return;
    _up(event.position, background, template, limit);
  }

  void _pointerCancel() {
    if (_origin == null || _keyboard) return;
    setState(() {
      _origin = null;
      _offset = 0;
    });
  }

  void _up(Offset position, Size background, Size template, double limit) {
    if (_origin == null) return;
    _record(position, 'up', limit);
    final started = _started!;
    _origin = null;
    if (_offset < 2 || _points.length < 2) {
      setState(() => _offset = 0);
      return;
    }
    setState(() {});
    widget.onTrack(
      SliderCaptchaTrack(
        backgroundWidth: background.width.round(),
        backgroundHeight: background.height.round(),
        templateWidth: template.width.round(),
        templateHeight: template.height.round(),
        startTime: started.millisecondsSinceEpoch,
        stopTime: DateTime.now().millisecondsSinceEpoch,
        points: List.of(_points),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final captcha = widget.captcha;
      final width = math.min(300.0, constraints.maxWidth).floorToDouble();
      final scale = width / captcha.backgroundWidth;
      final background = Size(width, captcha.backgroundHeight * scale);
      final template = Size(
        captcha.templateWidth * scale,
        captcha.templateHeight * scale,
      );
      final limit = width - template.width;
      final colors = Theme.of(context).colorScheme;
      return FocusRing(
        radius: 12,
        scale: 1,
        child: Focus(
          focusNode: _focus,
          onKeyEvent: (_, event) =>
              _keyEvent(event, background, template, limit),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox.fromSize(
                  size: background,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Image.memory(
                          captcha.background,
                          fit: BoxFit.fill,
                          gaplessPlayback: true,
                        ),
                      ),
                      Positioned(
                        left: _offset,
                        top: 0,
                        width: template.width,
                        height: template.height,
                        child: Image.memory(
                          captcha.template,
                          fit: BoxFit.fill,
                          gaplessPlayback: true,
                        ),
                      ),
                      if (!widget.enabled)
                        const Positioned.fill(
                          child: ColoredBox(
                            color: Color(0x66000000),
                            child: Center(child: CircularProgressIndicator()),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: width,
                height: 44,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(22),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: _offset + template.width,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.primaryContainer,
                          borderRadius: BorderRadius.circular(22),
                        ),
                      ),
                    ),
                    Positioned(
                      left: _offset,
                      top: 0,
                      bottom: 0,
                      width: template.width,
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: (event) => _down(event, limit),
                        onPointerMove: (event) => _move(event, limit),
                        onPointerUp: (event) =>
                            _pointerUp(event, background, template, limit),
                        onPointerCancel: (_) => _pointerCancel(),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: widget.enabled
                                ? colors.primary
                                : colors.onSurface.withValues(alpha: 0.38),
                            borderRadius: BorderRadius.circular(22),
                          ),
                          child: Icon(
                            Icons.arrow_forward_rounded,
                            color: colors.onPrimary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
